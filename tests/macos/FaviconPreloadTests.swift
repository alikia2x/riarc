import AppKit
import Foundation
import SQLite3

enum FaviconPreloadTests {
	static func runAll() {
		testFaviconDecodePreservesRetinaBackingAndAspectRatio()
		testLocalDiskCachePersistsAcrossColdStartupFrame1()
		testChromiumPersistedFaviconsDBHydratesOnFrame1()
		testClearOriginAndClearAllEvictLocalDiskCache()
		testAliasAssociationPersistsAndUncachedRemainsNil()
	}

	private static func makeTempDir() -> URL {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-favicon-preload-tests-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return dir
	}

	private static func makeIsolatedPreferences() -> BrowserPreferences {
		let suiteName = "com.riarc.tests.favicon-preload.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return BrowserPreferences(userDefaults: defaults)
	}

	private static func makePNG(width: Int, height: Int, color: NSColor) -> Data {
		let rep = NSBitmapImageRep(
			bitmapDataPlanes: nil,
			pixelsWide: width,
			pixelsHigh: height,
			bitsPerSample: 8,
			samplesPerPixel: 4,
			hasAlpha: true,
			isPlanar: false,
			colorSpaceName: .deviceRGB,
			bytesPerRow: 0,
			bitsPerPixel: 0
		)!
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		color.setFill()
		NSRect(x: 0, y: 0, width: width, height: height).fill()
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])!
	}

	private static func createChromiumFaviconsDB(
		at url: URL,
		entries: [(pageURL: String, iconURL: String, width: Int32, pngData: Data)]
	) {
		try! FileManager.default.createDirectory(
			at: url.deletingLastPathComponent(),
			withIntermediateDirectories: true
		)
		var db: OpaquePointer?
		let rc = sqlite3_open_v2(
			url.path,
			&db,
			SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
			nil
		)
		precondition(rc == SQLITE_OK && db != nil, "failed to create test Chromium Favicons DB")
		defer { sqlite3_close_v2(db) }

		let schema = """
		CREATE TABLE favicons (id INTEGER PRIMARY KEY, url TEXT NOT NULL);
		CREATE TABLE favicon_bitmaps (id INTEGER PRIMARY KEY, icon_id INTEGER NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL, image_data BLOB);
		CREATE TABLE icon_mapping (id INTEGER PRIMARY KEY, page_url TEXT NOT NULL, icon_id INTEGER NOT NULL);
		CREATE INDEX icon_mapping_page_url_idx ON icon_mapping(page_url);
		"""
		precondition(sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK, "failed to create Favicons schema")

		let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
		for (index, entry) in entries.enumerated() {
			let iconID = Int64(index + 1)

			var favStmt: OpaquePointer?
			precondition(
				sqlite3_prepare_v2(db, "INSERT INTO favicons (id, url) VALUES (?, ?);", -1, &favStmt, nil) == SQLITE_OK
			)
			sqlite3_bind_int64(favStmt, 1, iconID)
			sqlite3_bind_text(favStmt, 2, entry.iconURL, -1, transient)
			precondition(sqlite3_step(favStmt) == SQLITE_DONE)
			sqlite3_finalize(favStmt)

			var bmpStmt: OpaquePointer?
			precondition(
				sqlite3_prepare_v2(
					db,
					"INSERT INTO favicon_bitmaps (icon_id, width, height, image_data) VALUES (?, ?, ?, ?);",
					-1, &bmpStmt, nil
				) == SQLITE_OK
			)
			sqlite3_bind_int64(bmpStmt, 1, iconID)
			sqlite3_bind_int(bmpStmt, 2, entry.width)
			sqlite3_bind_int(bmpStmt, 3, entry.width)
			_ = entry.pngData.withUnsafeBytes { raw in
				sqlite3_bind_blob(bmpStmt, 4, raw.baseAddress, Int32(raw.count), transient)
			}
			precondition(sqlite3_step(bmpStmt) == SQLITE_DONE)
			sqlite3_finalize(bmpStmt)

			var mapStmt: OpaquePointer?
			precondition(
				sqlite3_prepare_v2(
					db,
					"INSERT INTO icon_mapping (page_url, icon_id) VALUES (?, ?);",
					-1, &mapStmt, nil
				) == SQLITE_OK
			)
			sqlite3_bind_text(mapStmt, 1, entry.pageURL, -1, transient)
			sqlite3_bind_int64(mapStmt, 2, iconID)
			precondition(sqlite3_step(mapStmt) == SQLITE_DONE)
			sqlite3_finalize(mapStmt)
		}
	}

	// MARK: - Test 1: Local disk cache hydrates synchronously on cold startup Frame 1

	static func testLocalDiskCachePersistsAcrossColdStartupFrame1() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)

		let favItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "GitHub",
			anchorURL: "https://github.com/",
			currentURL: "https://github.com/",
			sortOrder: 0
		)
		let pinnedItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Docs",
			anchorURL: "https://docs.example/home",
			currentURL: "https://docs.example/home",
			sortOrder: 0
		)
		let folder = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .folder,
			title: "Reading",
			isCollapsed: false,
			sortOrder: 1
		)
		let nestedPinnedItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			parentFolderID: folder.id,
			section: .pinned,
			kind: .tab,
			title: "Spec",
			anchorURL: "https://spec.example/v1",
			currentURL: "https://spec.example/v1",
			sortOrder: 0
		)
		let todayItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "News",
			currentURL: "https://news.example/article",
			sortOrder: 0
		)
		let uncachedItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Fresh",
			currentURL: "https://never-visited.example/page",
			sortOrder: 1
		)

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [favItem, pinnedItem, folder, nestedPinnedItem, todayItem, uncachedItem],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			// Session 1: ingest favicons and flush local disk cache.
			FaviconPreloadMockSDK.reset()
			var api = FaviconPreloadMockSDK.makeAPI()
			let prefs1 = makeIsolatedPreferences()
			let store1 = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store1,
					showWindow: false,
					preferences: prefs1
				)
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				FaviconPreloadMockSDK.emitProfileReady(profile: profileHandle)

				let favStore = coordinator.faviconStore(for: profile.id)!
				let pngA = makePNG(width: 32, height: 32, color: .systemBlue)
				let pngB = makePNG(width: 32, height: 32, color: .systemGreen)
				let pngC = makePNG(width: 32, height: 32, color: .systemOrange)
				let pngD = makePNG(width: 32, height: 32, color: .systemPurple)

				precondition(favStore.ingest(pngA, pageURL: "https://github.com/", iconURL: "https://github.com/favicon.ico") != nil)
				precondition(favStore.ingest(pngB, pageURL: "https://docs.example/home", iconURL: "https://docs.example/icon.png") != nil)
				precondition(favStore.ingest(pngC, pageURL: "https://spec.example/v1", iconURL: "https://spec.example/icon.png") != nil)
				precondition(favStore.ingest(pngD, pageURL: "https://news.example/article", iconURL: "https://news.example/icon.png") != nil)
				favStore.flushDiskCache()
				coordinator.stop()
			}
			store1.close()

			// Session 2: cold restart — BEFORE RI_PROFILE_READY, frame 1 must already have all cached favicons.
			FaviconPreloadMockSDK.reset()
			var api2 = FaviconPreloadMockSDK.makeAPI()
			let prefs2 = makeIsolatedPreferences()
			let store2 = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api2) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store2,
					showWindow: false,
					preferences: prefs2
				)
				defer { coordinator.stop() }

				precondition(
					FaviconPreloadMockSDK.faviconQueries.isEmpty,
					"cold startup frame-1 favicon hydration must not require async favicon_query calls"
				)

				let sidebarModel = coordinator.layout.sidebar.model
				let renderedFavorite = sidebarModel.favorites.first(where: { $0.id == favItem.id })
				precondition(
					renderedFavorite?.favicon != nil,
					"Favorite tile must have its cached favicon immediately on frame 1 before profile ready"
				)

				let renderedPinned = sidebarModel.pinnedNodes.first(where: { $0.id == pinnedItem.id })
				precondition(
					renderedPinned?.favicon != nil,
					"Pinned tab must have its cached favicon immediately on frame 1 before profile ready"
				)

				let renderedFolder = sidebarModel.pinnedNodes.first(where: { $0.id == folder.id })
				let renderedNested = renderedFolder?.children.first(where: { $0.id == nestedPinnedItem.id })
				precondition(
					renderedNested?.favicon != nil,
					"Folder child tab must have its cached favicon immediately on frame 1 before profile ready"
				)

				let renderedToday = sidebarModel.todayNodes.first(where: { $0.id == todayItem.id })
				precondition(
					renderedToday?.favicon != nil,
					"Today tab must have its cached favicon immediately on frame 1 before profile ready"
				)

				let renderedUncached = sidebarModel.todayNodes.first(where: { $0.id == uncachedItem.id })
				precondition(
					renderedUncached?.favicon == nil,
					"Truly uncached URL must remain nil so the quiet resting icon renders"
				)

				// Once profile becomes ready, only the single uncached URL should need an async query.
				let profileHandle = coordinator.profileHandle(for: profile.id)!
				FaviconPreloadMockSDK.emitProfileReady(profile: profileHandle)
				precondition(
					FaviconPreloadMockSDK.faviconQueries.count == 1
						&& FaviconPreloadMockSDK.faviconQueries[0].pageURL == "https://never-visited.example/page",
					"hydrateDormantFavicons must skip already pre-hydrated exact URLs and only query uncached items"
				)
			}
			store2.close()
		} catch {
			preconditionFailure("testLocalDiskCachePersistsAcrossColdStartupFrame1 failed: \(error)")
		}
	}

	// MARK: - Test 2: Chromium persisted/imported Favicons SQLite DB hydrates synchronously on Frame 1

	static func testChromiumPersistedFaviconsDBHydratesOnFrame1() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let dbURL = tempDir.appendingPathComponent("workspace.sqlite")

		let profile = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let space = SpaceRecord(profileID: profile.id, name: "Main", sortOrder: 0)

		let favItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: nil,
			section: .favorite,
			kind: .tab,
			title: "Imported Fav",
			anchorURL: "https://imported-fav.example/",
			currentURL: "https://imported-fav.example/",
			sortOrder: 0
		)
		let pinnedItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .pinned,
			kind: .tab,
			title: "Imported Pin",
			anchorURL: "https://imported-pin.example/docs",
			currentURL: "https://imported-pin.example/docs",
			sortOrder: 0
		)
		let originFallbackItem = SidebarItemRecord(
			profileID: profile.id,
			spaceID: space.id,
			section: .today,
			kind: .tab,
			title: "Mail Compose",
			currentURL: "https://mail-imported.example/compose",
			sortOrder: 0
		)

		let chromiumFaviconsURL = tempDir
			.appendingPathComponent("Riarc-default", isDirectory: true)
			.appendingPathComponent("Favicons", isDirectory: false)
		createChromiumFaviconsDB(
			at: chromiumFaviconsURL,
			entries: [
				(
					pageURL: "https://imported-fav.example/",
					iconURL: "https://imported-fav.example/favicon.ico",
					width: 32,
					pngData: makePNG(width: 32, height: 32, color: .systemRed)
				),
				(
					pageURL: "https://imported-pin.example/docs",
					iconURL: "https://imported-pin.example/icon.png",
					width: 32,
					pngData: makePNG(width: 32, height: 32, color: .systemTeal)
				),
				(
					pageURL: "https://mail-imported.example/inbox",
					iconURL: "https://mail-imported.example/icon.png",
					width: 32,
					pngData: makePNG(width: 32, height: 32, color: .systemYellow)
				)
			]
		)

		do {
			let seedStore = try WorkspaceStore(databaseURL: dbURL)
			try seedStore.applyImport(
				profiles: [profile],
				spaces: [space],
				items: [favItem, pinnedItem, originFallbackItem],
				setActiveSpaceID: space.id
			)
			seedStore.close()

			FaviconPreloadMockSDK.reset()
			var api = FaviconPreloadMockSDK.makeAPI()
			let prefs = makeIsolatedPreferences()
			let store = try WorkspaceStore(databaseURL: dbURL)
			withUnsafePointer(to: &api) { pointer in
				let coordinator = BrowserSessionCoordinator(
					api: pointer,
					store: store,
					showWindow: false,
					preferences: prefs
				)
				defer { coordinator.stop() }

				let sidebarModel = coordinator.layout.sidebar.model
				let favImage = sidebarModel.favorites.first(where: { $0.id == favItem.id })?.favicon
				precondition(
					favImage != nil && favImage?.size.width == FaviconStore.logicalIconSize,
					"Imported Chromium Favorite favicon must hydrate synchronously on frame 1 at 16pt logical size"
				)
				precondition(
					sidebarModel.pinnedNodes.first(where: { $0.id == pinnedItem.id })?.favicon != nil,
					"Imported Chromium Pinned Tab favicon must hydrate synchronously on frame 1"
				)
				precondition(
					sidebarModel.todayNodes.first(where: { $0.id == originFallbackItem.id })?.favicon != nil,
					"Imported Chromium origin-matched Today Tab favicon must hydrate synchronously on frame 1"
				)

				coordinator.faviconStore(for: profile.id)?.flushDiskCache()
				let localCacheURL = tempDir
					.appendingPathComponent("FaviconCache", isDirectory: true)
					.appendingPathComponent("default", isDirectory: true)
					.appendingPathComponent("favicons.sqlite", isDirectory: false)
				precondition(
					FileManager.default.fileExists(atPath: localCacheURL.path),
					"Chromium preloaded favicons must write through to RiArc's local disk cache"
				)
			}
			store.close()
		} catch {
			preconditionFailure("testChromiumPersistedFaviconsDBHydratesOnFrame1 failed: \(error)")
		}
	}

	// MARK: - Test 3: clearOrigin and clearAllCachedAssociations evict disk cache

	static func testClearOriginAndClearAllEvictLocalDiskCache() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let cacheDir = tempDir.appendingPathComponent("FaviconCache/default", isDirectory: true)

		FaviconPreloadMockSDK.reset()
		var api = FaviconPreloadMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let store1 = FaviconStore(api: pointer, profile: 1, diskCacheDirectory: cacheDir)
			let pngA = makePNG(width: 32, height: 32, color: .systemIndigo)
			let pngB = makePNG(width: 32, height: 32, color: .systemPink)
			precondition(store1.ingest(pngA, pageURL: "https://clearme.example/a", iconURL: "https://clearme.example/icon.png") != nil)
			precondition(store1.ingest(pngB, pageURL: "https://keepme.example/b", iconURL: "https://keepme.example/icon.png") != nil)
			store1.flushDiskCache()

			store1.clearOrigin("https://clearme.example/")
			store1.flushDiskCache()
			store1.close()

			let store2 = FaviconStore(api: pointer, profile: 1, diskCacheDirectory: cacheDir)
			store2.preloadSynchronously(forPageURLs: ["https://clearme.example/a", "https://keepme.example/b"])
			precondition(
				store2.image(forPageURL: "https://clearme.example/a", allowOriginFallback: true) == nil,
				"clearOrigin must evict matching origin from local disk cache"
			)
			precondition(
				store2.image(forPageURL: "https://keepme.example/b", allowOriginFallback: true) != nil,
				"clearOrigin must preserve unrelated origins in local disk cache"
			)

			store2.clearAllCachedAssociations()
			store2.flushDiskCache()
			store2.close()

			let store3 = FaviconStore(api: pointer, profile: 1, diskCacheDirectory: cacheDir)
			store3.preloadSynchronously(forPageURLs: ["https://keepme.example/b"])
			precondition(
				store3.image(forPageURL: "https://keepme.example/b", allowOriginFallback: true) == nil,
				"clearAllCachedAssociations must evict all entries from local disk cache"
			)
			store3.close()
		}
	}

	// MARK: - Test 4: Alias association persists on disk and uncached/blank URLs stay nil

	static func testAliasAssociationPersistsAndUncachedRemainsNil() {
		let tempDir = makeTempDir()
		defer { try? FileManager.default.removeItem(at: tempDir) }
		let cacheDir = tempDir.appendingPathComponent("FaviconCache/default", isDirectory: true)

		FaviconPreloadMockSDK.reset()
		var api = FaviconPreloadMockSDK.makeAPI()
		withUnsafePointer(to: &api) { pointer in
			let store1 = FaviconStore(api: pointer, profile: 1, diskCacheDirectory: cacheDir)
			let png = makePNG(width: 32, height: 32, color: .systemBlue)
			precondition(
				store1.ingest(png, pageURL: "https://app.example/workspace/1", iconURL: "https://app.example/icon.png") != nil
			)
			store1.associate(pageURL: "https://app.example/anchor", withIconFrom: "https://app.example/workspace/1")
			store1.flushDiskCache()
			store1.close()

			let store2 = FaviconStore(api: pointer, profile: 1, diskCacheDirectory: cacheDir)
			let hydrated = store2.preloadSynchronously(forPageURLs: [
				"https://app.example/anchor",
				"https://uncached-site.example/page",
				"about:blank",
				""
			])
			precondition(hydrated == 1, "only the persisted alias URL should hydrate synchronously")
			precondition(
				store2.image(forPageURL: "https://app.example/anchor") != nil,
				"associated anchor URL must hydrate synchronously on cold startup"
			)
			precondition(
				store2.image(forPageURL: "https://uncached-site.example/page", allowOriginFallback: true) == nil,
				"never-visited URL must return nil so the resting fallback icon renders"
			)
			precondition(
				store2.image(forPageURL: "about:blank", allowOriginFallback: true) == nil,
				"about:blank must return nil"
			)
			store2.close()
		}
	}

	static func testFaviconDecodePreservesRetinaBackingAndAspectRatio() {
		let retina32 = FaviconStore.decode(makePNG(width: 32, height: 32, color: .systemBlue))!
		let rep32 = retina32.representations.first as! NSBitmapImageRep
		precondition(retina32.size == NSSize(width: 16, height: 16) && rep32.size == NSSize(width: 16, height: 16),
		             "32x32 PNG favicon must decode to 16x16 pt logical size for 2x Retina rendering")
		precondition(rep32.pixelsWide == 32 && rep32.pixelsHigh == 32,
		             "32x32 PNG favicon must retain 32x32 physical backing pixels")

		let hiRes64 = FaviconStore.decode(makePNG(width: 64, height: 64, color: .systemGreen))!
		let rep64 = hiRes64.representations.first as! NSBitmapImageRep
		precondition(hiRes64.size == NSSize(width: 16, height: 16) && rep64.pixelsWide == 64 && rep64.pixelsHigh == 64,
		             "64x64 PNG favicon must decode to 16x16 pt while preserving 64x64 backing pixels")

		let nonSquare32x24 = FaviconStore.decode(makePNG(width: 32, height: 24, color: .systemOrange))!
		let rep32x24 = nonSquare32x24.representations.first as! NSBitmapImageRep
		precondition(nonSquare32x24.size == NSSize(width: 16, height: 12) &&
		             rep32x24.pixelsWide == 32 && rep32x24.pixelsHigh == 24,
		             "non-square 32x24 Retina favicon must preserve aspect ratio at 2x scale")

		let lowRes16 = FaviconStore.decode(makePNG(width: 16, height: 16, color: .systemRed))!
		let rep16 = lowRes16.representations.first as! NSBitmapImageRep
		precondition(lowRes16.size == NSSize(width: 16, height: 16) && rep16.pixelsWide == 16 && rep16.pixelsHigh == 16,
		             "16x16 1x PNG favicon must stay 16x16 pt with 16x16 pixels")
	}
}

private enum FaviconPreloadMockSDK {
	static var callback: ri_event_callback?
	static var context: UnsafeMutableRawPointer?
	static var nextHandle: ri_handle = 100
	static var faviconQueries: [(session: ri_handle, requestID: UInt64, pageURL: String)] = []

	static func reset() {
		callback = nil
		context = nil
		nextHandle = 100
		faviconQueries.removeAll()
	}

	static func emitProfileReady(profile: ri_handle) {
		var event = ri_event()
		event.struct_size = UInt32(MemoryLayout<ri_event>.size)
		event.type = RI_PROFILE_READY
		event.profile = profile
		event.code = Int32(RI_OK.rawValue)
		withUnsafePointer(to: &event) { ptr in
			callback?(context, ptr)
		}
	}

	static func makeAPI() -> ri_api_v2 {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.set_event_callback = { cb, ctx in
			FaviconPreloadMockSDK.callback = cb
			FaviconPreloadMockSDK.context = ctx
			return RI_OK
		}
		api.profile_open = { _, outHandle in
			FaviconPreloadMockSDK.nextHandle += 1
			outHandle?.pointee = FaviconPreloadMockSDK.nextHandle
			return RI_OK
		}
		api.profile_close = { _ in RI_OK }
		api.omnibar_open = { _, _, _, outHandle in
			FaviconPreloadMockSDK.nextHandle += 1
			outHandle?.pointee = FaviconPreloadMockSDK.nextHandle
			return RI_OK
		}
		api.omnibar_close = { _ in RI_OK }
		api.favicon_open = { _, _, _, outHandle in
			FaviconPreloadMockSDK.nextHandle += 1
			outHandle?.pointee = FaviconPreloadMockSDK.nextHandle
			return RI_OK
		}
		api.favicon_close = { _ in RI_OK }
		api.favicon_cancel = { _ in RI_OK }
		api.favicon_query = { session, requestID, pageURLPtr in
			let url = pageURLPtr.map { String(cString: $0) } ?? ""
			FaviconPreloadMockSDK.faviconQueries.append((session, requestID, url))
			return RI_OK
		}
		return api
	}
}
