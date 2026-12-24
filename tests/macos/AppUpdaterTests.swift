import AppKit
import CryptoKit
import Foundation

enum AppUpdaterTests {
	static func runAll() {
		testSemanticVersionComparison()
		testAppVersionInfoResolutionFromSDK()
		testAppcastParserChannelOSAndMinimumSystemFiltering()
		testSignatureAndSHA256Verification()
		testUpdaterCheckDownloadCancelAndInstallLifecycle()
		testUpdaterRejectsTamperedPayloadAndAbortsOnPrepareFailure()
		testRelaunchInstallScriptGeneration()
	}

	private static func makeIsolatedDefaults() -> (UserDefaults, String) {
		let suiteName = "org.riarc.tests.updater.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (defaults, suiteName)
	}

	private static func runAsync(_ body: @escaping @MainActor () async -> Void) {
		var finished = false
		Task { @MainActor in
			await body()
			finished = true
		}
		let deadline = Date().addingTimeInterval(5.0)
		while !finished && Date() < deadline {
			RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
		}
		precondition(finished, "Async updater test timed out")
	}

	// MARK: - 1. SemanticVersion

	static func testSemanticVersionComparison() {
		precondition(SemanticVersion("1.2.3")! < SemanticVersion("1.2.4")!)
		precondition(SemanticVersion("1.2.9")! < SemanticVersion("1.2.10")!)
		precondition(SemanticVersion("1.2")! == SemanticVersion("1.2.0")!)
		precondition(SemanticVersion("v1.2.3+build.99")! == SemanticVersion("1.2.3")!)
		precondition(SemanticVersion("1.2.3-beta.1")! < SemanticVersion("1.2.3-beta.2")!)
		precondition(SemanticVersion("1.2.3-beta.10")! > SemanticVersion("1.2.3-beta.2")!)
		precondition(SemanticVersion("1.2.3-beta.1")! < SemanticVersion("1.2.3")!)
		precondition(SemanticVersion("138.0.7204.49")! < SemanticVersion("138.0.7204.50")!)
		precondition(SemanticVersion("") == nil)
		precondition(SemanticVersion("not-a-version") == nil)
		precondition(SemanticVersion.compareVersionStrings("2.0.0", "1.9.9") == .orderedDescending)
		precondition(SemanticVersion.compareVersionStrings("1.5.0", "1.5.0") == .orderedSame)
	}

	// MARK: - 2. AppVersionInfo from SDK

	private enum VersionInfoMockSDK {
		static let engine = strdup("chromium")!
		static let engineVersion = strdup("138.0.7204.50")!
		static let engineRevision = strdup("abc12345")!
	}

	static func testAppVersionInfoResolutionFromSDK() {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.get_info = { outInfo in
			guard let outInfo else { return RI_INVALID_ARGUMENT }
			outInfo.pointee.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
			outInfo.pointee.api_version = RI_API_VERSION_2
			outInfo.pointee.engine = UnsafePointer(VersionInfoMockSDK.engine)
			outInfo.pointee.engine_version = UnsafePointer(VersionInfoMockSDK.engineVersion)
			outInfo.pointee.engine_revision = UnsafePointer(VersionInfoMockSDK.engineRevision)
			return RI_OK
		}

		let resolved = withUnsafePointer(to: &api) { ptr in
			AppVersionInfo.resolve(api: ptr)
		}
		precondition(resolved.engineName == "Chromium")
		precondition(resolved.chromiumVersion == "138.0.7204.50")
		precondition(resolved.chromiumRevision == "abc12345")
		precondition(resolved.displayChromiumVersion == "Chromium 138.0.7204.50")
		precondition(resolved.combinedVersionSummary.contains("Chromium 138.0.7204.50"))

		let custom = AppVersionInfo(
			appVersion: "1.4.0",
			buildVersion: "140",
			engineName: "Chromium",
			chromiumVersion: "138.0.7204.50"
		)
		precondition(custom.displayAppVersion == "1.4.0 (140)")
		precondition(custom.combinedVersionSummary == "Version 1.4.0 (140) \u{2022} Chromium 138.0.7204.50")
	}

	// MARK: - 3. AppcastParser

	static func testAppcastParserChannelOSAndMinimumSystemFiltering() {
		let xml = """
		<?xml version="1.0" encoding="utf-8"?>
		<rss version="2.0"
		     xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"
		     xmlns:riarc="https://riarc.app/xml-namespaces/update">
		  <channel>
		    <title>RiArc Updates</title>
		    <item>
		      <title>Version 1.2.0</title>
		      <pubDate>Tue, 01 Apr 2026 12:00:00 GMT</pubDate>
		      <sparkle:version>120</sparkle:version>
		      <sparkle:shortVersionString>1.2.0</sparkle:shortVersionString>
		      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
		      <riarc:chromiumVersion>138.0.7204.50</riarc:chromiumVersion>
		      <description><![CDATA[<ul><li>Faster sidebar animations</li><li>Bug fixes &amp; stability</li></ul>]]></description>
		      <enclosure url="https://updates.riarc.app/RiArc-1.2.0.zip"
		                 length="52428800"
		                 type="application/octet-stream"
		                 sparkle:version="120"
		                 sparkle:shortVersionString="1.2.0"
		                 sparkle:sha256="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
		                 sparkle:edSignature="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="/>
		    </item>
		    <item>
		      <title>Version 1.3.0-beta.1</title>
		      <sparkle:version>130</sparkle:version>
		      <sparkle:shortVersionString>1.3.0-beta.1</sparkle:shortVersionString>
		      <sparkle:channel>beta</sparkle:channel>
		      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
		      <description>Beta preview release</description>
		      <enclosure url="https://updates.riarc.app/RiArc-1.3.0-beta.1.zip" length="53000000"/>
		    </item>
		    <item>
		      <title>Version 2.0.0</title>
		      <sparkle:version>200</sparkle:version>
		      <sparkle:shortVersionString>2.0.0</sparkle:shortVersionString>
		      <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
		      <enclosure url="https://updates.riarc.app/RiArc-2.0.0.zip" length="60000000"/>
		    </item>
		    <item>
		      <title>Windows Build 3.0.0</title>
		      <sparkle:version>300</sparkle:version>
		      <sparkle:shortVersionString>3.0.0</sparkle:shortVersionString>
		      <enclosure url="https://updates.riarc.app/RiArc-3.0.0.exe" sparkle:os="windows"/>
		    </item>
		  </channel>
		</rss>
		"""

		let releases = try! AppcastParser.parse(data: Data(xml.utf8))
		precondition(releases.count == 4, "expected 4 parsed items, got \(releases.count)")

		let stableItem = releases[0]
		precondition(stableItem.shortVersionString == "1.2.0")
		precondition(stableItem.version == "120")
		precondition(stableItem.channel == .stable)
		precondition(stableItem.chromiumVersion == "138.0.7204.50")
		precondition(stableItem.expectedByteLength == 52_428_800)
		precondition(stableItem.releaseNotes.contains("Faster sidebar animations"))
		precondition(stableItem.releaseNotes.contains("Bug fixes & stability"))
		precondition(!stableItem.releaseNotes.contains("<li>"))

		// Stable channel ignores beta, future macOS 99.0, and Windows items.
		let bestStable = AppcastParser.selectBestUpdate(
			from: releases,
			currentVersion: "1.1.0",
			currentBuild: "110",
			channel: .stable,
			currentOSVersion: "14.5"
		)
		precondition(bestStable?.shortVersionString == "1.2.0")

		// Beta channel sees 1.3.0-beta.1 as newer than 1.2.0.
		let bestBeta = AppcastParser.selectBestUpdate(
			from: releases,
			currentVersion: "1.2.0",
			currentBuild: "120",
			channel: .beta,
			currentOSVersion: "14.5"
		)
		precondition(bestBeta?.shortVersionString == "1.3.0-beta.1")

		// Already on 1.2.0 build 120 on stable -> nil (up to date).
		let upToDate = AppcastParser.selectBestUpdate(
			from: releases,
			currentVersion: "1.2.0",
			currentBuild: "120",
			channel: .stable,
			currentOSVersion: "14.5"
		)
		precondition(upToDate == nil)

		// Empty and malformed feeds fail cleanly.
		do {
			_ = try AppcastParser.parse(data: Data())
			preconditionFailure("empty feed must throw")
		} catch let err as AppcastParserError {
			precondition(err == .emptyFeed)
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}

		do {
			_ = try AppcastParser.parse(data: Data("<rss><channel><item>".utf8))
			preconditionFailure("malformed XML must throw")
		} catch is AppcastParserError {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}
	}

	// MARK: - 4. CryptoKit SHA-256 & Ed25519 Verification

	static func testSignatureAndSHA256Verification() {
		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-updater-sig-\(UUID().uuidString)", isDirectory: true)
		try! FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let payload = Data("RiArc update archive bytes v1.2.0".utf8)
		let fileURL = tempDir.appendingPathComponent("RiArc-1.2.0.zip")
		try! payload.write(to: fileURL)

		let privateKey = Curve25519.Signing.PrivateKey()
		let publicKeyBase64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
		let signatureBase64 = try! privateKey.signature(for: payload).base64EncodedString()
		let sha256 = UpdateSignatureVerifier.sha256Hex(of: payload)

		let strictPolicy = UpdateVerificationPolicy(
			ed25519PublicKeyBase64: publicKeyBase64,
			requireEd25519Signature: true,
			requireSHA256WhenUnsigned: true
		)

		// Valid SHA-256 + Ed25519 signature passes.
		try! UpdateSignatureVerifier.verifyFile(
			at: fileURL,
			expectedSHA256Hex: sha256,
			edSignatureBase64: signatureBase64,
			policy: strictPolicy
		)

		// Mismatched SHA-256 fails.
		do {
			try UpdateSignatureVerifier.verifyFile(
				at: fileURL,
				expectedSHA256Hex: String(repeating: "0", count: 64),
				edSignatureBase64: signatureBase64,
				policy: strictPolicy
			)
			preconditionFailure("SHA-256 mismatch must throw")
		} catch UpdateVerificationError.sha256Mismatch {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}

		// Tampered Ed25519 signature fails.
		let otherKey = Curve25519.Signing.PrivateKey()
		let wrongSignature = try! otherKey.signature(for: payload).base64EncodedString()
		do {
			try UpdateSignatureVerifier.verifyFile(
				at: fileURL,
				expectedSHA256Hex: sha256,
				edSignatureBase64: wrongSignature,
				policy: strictPolicy
			)
			preconditionFailure("wrong Ed25519 signature must throw")
		} catch UpdateVerificationError.signatureMismatch {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}

		// Missing required Ed25519 signature fails.
		do {
			try UpdateSignatureVerifier.verifyFile(
				at: fileURL,
				expectedSHA256Hex: sha256,
				edSignatureBase64: nil,
				policy: strictPolicy
			)
			preconditionFailure("missing signature must throw")
		} catch UpdateVerificationError.missingSignature {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}

		// Missing both SHA-256 and Ed25519 fails when requireSHA256WhenUnsigned is true.
		do {
			try UpdateSignatureVerifier.verifyFile(
				at: fileURL,
				expectedSHA256Hex: nil,
				edSignatureBase64: nil,
				policy: UpdateVerificationPolicy(requireEd25519Signature: false, requireSHA256WhenUnsigned: true)
			)
			preconditionFailure("missing integrity check must throw")
		} catch UpdateVerificationError.missingRequiredIntegrityCheck {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}

		// Non-HTTPS URL rejected unless explicitly allowed for testing.
		let httpURL = URL(string: "http://updates.riarc.app/RiArc.zip")!
		do {
			try UpdateSignatureVerifier.verifyDownloadURL(httpURL, allowInsecureHTTP: false)
			preconditionFailure("HTTP download URL must be rejected")
		} catch UpdateVerificationError.insecureDownloadURL {
			// Expected.
		} catch {
			preconditionFailure("unexpected error: \(error)")
		}
		try! UpdateSignatureVerifier.verifyDownloadURL(httpURL, allowInsecureHTTP: true)
	}

	// MARK: - 5. End-to-End Headless Updater Lifecycle

	private final class MockUpdateTransport: UpdateTransport {
		var appcastDataByURL: [URL: Data] = [:]
		var downloadPayload = Data()
		var progressSteps: [(Int64, Int64?)] = []
		var shouldCancelDownload = false
		var cancelCount = 0

		func fetchAppcast(from url: URL) async throws -> Data {
			guard let data = appcastDataByURL[url] else {
				throw NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist)
			}
			return data
		}

		func downloadUpdate(
			from url: URL,
			to destinationURL: URL,
			onProgress: @escaping @Sendable (Int64, Int64?) -> Void
		) async throws {
			for (written, total) in progressSteps {
				onProgress(written, total)
			}
			if shouldCancelDownload {
				throw CancellationError()
			}
			try FileManager.default.createDirectory(
				at: destinationURL.deletingLastPathComponent(),
				withIntermediateDirectories: true
			)
			try downloadPayload.write(to: destinationURL)
		}

		func cancelActiveDownload() {
			cancelCount += 1
		}
	}

	private final class MockUpdateInstallDelegate: UpdateInstallDelegate {
		var events: [String] = []
		var prepareError: Error?
		var stagedArchiveURL: URL?
		var stagedAppBundleURL: URL?

		func prepareApplicationForRelaunch() throws {
			events.append("prepare")
			if let prepareError {
				throw prepareError
			}
		}

		func stageAndLaunchInstaller(downloadedFileURL: URL, appBundleURL: URL) throws {
			events.append("stage")
			stagedArchiveURL = downloadedFileURL
			stagedAppBundleURL = appBundleURL
		}

		func requestApplicationTermination() {
			events.append("terminate")
		}
	}

	private static func makeAppcastXML(
		version: String,
		shortVersion: String,
		downloadURL: String,
		sha256: String,
		edSignature: String,
		length: Int,
		notes: String = "Performance improvements"
	) -> Data {
		let xml = """
		<?xml version="1.0" encoding="utf-8"?>
		<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
		  <channel>
		    <title>RiArc Updates</title>
		    <item>
		      <title>Version \(shortVersion)</title>
		      <sparkle:version>\(version)</sparkle:version>
		      <sparkle:shortVersionString>\(shortVersion)</sparkle:shortVersionString>
		      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
		      <description>\(notes)</description>
		      <enclosure url="\(downloadURL)"
		                 length="\(length)"
		                 sparkle:sha256="\(sha256)"
		                 sparkle:edSignature="\(edSignature)"/>
		    </item>
		  </channel>
		</rss>
		"""
		return Data(xml.utf8)
	}

	static func testUpdaterCheckDownloadCancelAndInstallLifecycle() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-updater-flow-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let feedURL = URL(string: "https://updates.riarc.app/appcast.xml")!
		let payload = Data("verified-riarc-1.2.0-zip-bytes".utf8)
		let privateKey = Curve25519.Signing.PrivateKey()
		let pubKeyB64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
		let sigB64 = try! privateKey.signature(for: payload).base64EncodedString()
		let sha = UpdateSignatureVerifier.sha256Hex(of: payload)

		let transport = MockUpdateTransport()
		transport.appcastDataByURL[feedURL] = makeAppcastXML(
			version: "120",
			shortVersion: "1.2.0",
			downloadURL: "https://updates.riarc.app/RiArc-1.2.0.zip",
			sha256: sha,
			edSignature: sigB64,
			length: payload.count
		)
		transport.downloadPayload = payload
		transport.progressSteps = [(Int64(payload.count / 2), Int64(payload.count)), (Int64(payload.count), Int64(payload.count))]

		let installDelegate = MockUpdateInstallDelegate()
		let fixedDate = Date(timeIntervalSince1970: 1_750_000_000)
		let config = AppUpdaterConfiguration(
			feedURLByChannel: [.stable: feedURL],
			verificationPolicy: UpdateVerificationPolicy(
				ed25519PublicKeyBase64: pubKeyB64,
				requireEd25519Signature: true,
				requireSHA256WhenUnsigned: true
			),
			stagingDirectoryURL: tempDir,
			currentOSVersion: "14.5",
			appBundleURL: tempDir.appendingPathComponent("RiArc.app")
		)

		let updater = AppUpdaterController(
			preferences: prefs,
			versionInfo: AppVersionInfo(appVersion: "1.1.0", buildVersion: "110", chromiumVersion: "138.0.7204.50"),
			configuration: config,
			transport: transport,
			installDelegate: installDelegate,
			now: { fixedDate }
		)

		// 1. Check finds 1.2.0 available.
		runAsync {
			await updater.performCheckForUpdates(userInitiated: true)
		}
		precondition(updater.lastCheckedAt == fixedDate)
		guard case let .available(release) = updater.state else {
			preconditionFailure("expected .available state, got \(updater.state)")
		}
		precondition(release.shortVersionString == "1.2.0")

		// 2. Cancelled download returns cleanly to .available without leaving staged file.
		transport.shouldCancelDownload = true
		runAsync {
			await updater.performDownload(release: release)
		}
		precondition(updater.state == .available(release), "cancelled download must return to .available")

		// 3. Full download verifies SHA-256 + Ed25519 and transitions to .readyToInstall.
		transport.shouldCancelDownload = false
		runAsync {
			await updater.performDownload(release: release)
		}
		guard case let .readyToInstall(readyRelease, localFileURL) = updater.state else {
			preconditionFailure("expected .readyToInstall, got \(updater.state)")
		}
		precondition(readyRelease == release)
		precondition(FileManager.default.fileExists(atPath: localFileURL.path))

		// 4. installAndRelaunch runs prepare -> stage -> terminate in exact order.
		precondition(updater.installAndRelaunch())
		precondition(installDelegate.events == ["prepare", "stage", "terminate"])
		precondition(installDelegate.stagedArchiveURL == localFileURL)
		precondition(installDelegate.stagedAppBundleURL == config.appBundleURL)
	}

	// MARK: - 6. Tampered Payload & Prepare Failure Safety

	static func testUpdaterRejectsTamperedPayloadAndAbortsOnPrepareFailure() {
		let (defaults, suiteName) = makeIsolatedDefaults()
		defer { defaults.removePersistentDomain(forName: suiteName) }
		let prefs = BrowserPreferences(userDefaults: defaults)

		let tempDir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-updater-tamper-\(UUID().uuidString)", isDirectory: true)
		defer { try? FileManager.default.removeItem(at: tempDir) }

		let feedURL = URL(string: "https://updates.riarc.app/appcast.xml")!
		let goodPayload = Data("legitimate-archive".utf8)
		let tamperedPayload = Data("tampered-archive!!".utf8)
		let privateKey = Curve25519.Signing.PrivateKey()
		let pubKeyB64 = privateKey.publicKey.rawRepresentation.base64EncodedString()
		let sigB64 = try! privateKey.signature(for: goodPayload).base64EncodedString()
		let sha = UpdateSignatureVerifier.sha256Hex(of: goodPayload)

		let transport = MockUpdateTransport()
		transport.appcastDataByURL[feedURL] = makeAppcastXML(
			version: "121",
			shortVersion: "1.2.1",
			downloadURL: "https://updates.riarc.app/RiArc-1.2.1.zip",
			sha256: sha,
			edSignature: sigB64,
			length: goodPayload.count
		)
		transport.downloadPayload = tamperedPayload

		let installDelegate = MockUpdateInstallDelegate()
		let config = AppUpdaterConfiguration(
			feedURLByChannel: [.stable: feedURL],
			verificationPolicy: UpdateVerificationPolicy(
				ed25519PublicKeyBase64: pubKeyB64,
				requireEd25519Signature: true,
				requireSHA256WhenUnsigned: true
			),
			stagingDirectoryURL: tempDir,
			currentOSVersion: "14.5",
			appBundleURL: tempDir.appendingPathComponent("RiArc.app")
		)

		let updater = AppUpdaterController(
			preferences: prefs,
			versionInfo: AppVersionInfo(appVersion: "1.2.0", buildVersion: "120"),
			configuration: config,
			transport: transport,
			installDelegate: installDelegate
		)

		runAsync {
			await updater.performCheckForUpdates(userInitiated: true)
		}
		guard case let .available(release) = updater.state else {
			preconditionFailure("expected .available")
		}

		// Tampered download fails verification and cleans up staged file.
		runAsync {
			await updater.performDownload(release: release)
		}
		guard case .failed = updater.state else {
			preconditionFailure("tampered payload must fail verification, got \(updater.state)")
		}
		let stagedContents = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
		precondition(stagedContents.isEmpty, "failed download must remove staged file")

		// Now serve legitimate payload, but simulate prepareApplicationForRelaunch failure.
		transport.downloadPayload = goodPayload
		runAsync {
			await updater.performDownload(release: release)
		}
		guard case .readyToInstall = updater.state else {
			preconditionFailure("expected .readyToInstall after valid download")
		}
		installDelegate.prepareError = NSError(
			domain: "org.riarc.tests",
			code: 1,
			userInfo: [NSLocalizedDescriptionKey: "Database checkpoint failed"]
		)
		precondition(!updater.installAndRelaunch(), "install must abort when prepareApplicationForRelaunch fails")
		precondition(installDelegate.events == ["prepare"], "stage and terminate must not run when prepare fails")
		guard case .failed = updater.state else {
			preconditionFailure("expected .failed state after prepare error")
		}
	}

	// MARK: - 7. Relaunch Install Script

	static func testRelaunchInstallScriptGeneration() {
		let script = MacOSUpdateInstallDelegate.makeRelaunchInstallScript(
			parentPID: 4242,
			downloadedArchivePath: "/tmp/RiArc Update's/RiArc-1.2.0.zip",
			targetAppBundlePath: "/Applications/RiArc.app"
		)
		precondition(script.contains("kill -0 4242"))
		precondition(script.contains("/usr/bin/ditto -xk"))
		precondition(script.contains("/usr/bin/hdiutil attach"))
		precondition(script.contains("/usr/bin/open -n \"$TARGET\""))
		precondition(script.contains("RiArc Update'\"'\"'s/RiArc-1.2.0.zip"))
	}
}
