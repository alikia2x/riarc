import AppKit
import Foundation

enum TestSDKHostTests {
	static func runAll() {
		testScopedIsolationAndNestedHostRestoration()
		testProfileTabAndWindowHostCallRecording()
		testEventDeliveryAndCoordinatorIntegration()
	}

	private static func testScopedIsolationAndNestedHostRestoration() {
		precondition(TestSDKHost.current == nil, "no host should be active before withAPI")
		let outer = TestSDKHost(initialHandle: 10)
		let inner = TestSDKHost(initialHandle: 500)

		outer.withAPI { outerAPI in
			precondition(TestSDKHost.current === outer)
			var outerProfile: ri_handle = 0
			let status = outerAPI.pointee.profile_open?("outer", &outerProfile)
			precondition(status == RI_OK && outerProfile == 10)

			inner.withAPI { innerAPI in
				precondition(TestSDKHost.current === inner)
				var innerProfile: ri_handle = 0
				let innerStatus = innerAPI.pointee.profile_open?("inner", &innerProfile)
				precondition(innerStatus == RI_OK && innerProfile == 500)
				precondition(inner.openedProfiles.map(\.key) == ["inner"])
			}

			precondition(TestSDKHost.current === outer, "outer host must be restored after nested scope")
			precondition(outer.openedProfiles.map(\.key) == ["outer"])
		}

		precondition(TestSDKHost.current == nil, "active host must clear after withAPI exits")
		precondition(outer.openProfiles == [10] && inner.openProfiles == [500])
	}

	private static func testProfileTabAndWindowHostCallRecording() {
		let host = TestSDKHost()
		host.withAPI { api in
			var profile: ri_handle = 0
			precondition(api.pointee.profile_open?("personal", &profile) == RI_OK)

			var tab: ri_handle = 0
			precondition(api.pointee.tab_create?(profile, "https://example.com", &tab) == RI_OK)
			precondition(host.liveTabs == [tab])
			precondition(host.createdTabs == [TestSDKHost.CreatedTab(profile: profile, url: "https://example.com", handle: tab)])

			// Profile close must reject with RI_BUSY while tabs remain live.
			precondition(api.pointee.profile_close?(profile) == RI_BUSY)

			let container = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 480))
			let containerPtr = Unmanaged.passUnretained(container).toOpaque()
			precondition(api.pointee.tab_attach?(tab, containerPtr) == RI_OK)
			precondition(host.attachedTabs == [tab] && host.viewsByTab[tab]?.superview === container)
			precondition(api.pointee.tab_set_visible?(tab, 0) == RI_OK)
			precondition(host.viewsByTab[tab]?.isHidden == true)

			var windowHandle: ri_handle = 0
			precondition(api.pointee.window_register?(profile, nil, &windowHandle) == RI_OK)
			precondition(api.pointee.window_set_active?(windowHandle, 1) == RI_OK)
			let synced = [tab]
			synced.withUnsafeBufferPointer { buf in
				precondition(api.pointee.window_sync_tabs?(windowHandle, buf.baseAddress, buf.count, tab) == RI_OK)
			}
			precondition(host.windowSyncCalls == [TestSDKHost.WindowSyncCall(window: windowHandle, tabs: [tab], activeTab: tab)])
			precondition(api.pointee.window_unregister?(windowHandle) == RI_OK)

			precondition(api.pointee.tab_navigate?(tab, "https://example.com/next") == RI_OK)
			precondition(api.pointee.tab_reload?(tab, 1) == RI_OK)
			precondition(host.navigatedCalls == [TestSDKHost.NavigationCall(tab: tab, url: "https://example.com/next")])
			precondition(host.reloadedCalls == [TestSDKHost.ReloadCall(tab: tab, ignoreCache: true)])

			precondition(api.pointee.tab_detach?(tab) == RI_OK)
			precondition(api.pointee.tab_close?(tab) == RI_OK)
			precondition(api.pointee.tab_close?(tab) == RI_INVALID_HANDLE)
			precondition(api.pointee.profile_close?(profile) == RI_OK)
		}
	}

	private static func testEventDeliveryAndCoordinatorIntegration() {
		let host = TestSDKHost()
		host.withAPI { api in
			let session = BrowserSessionCoordinator(api: api, showWindow: false)
			defer { session.stop() }

			guard let profile = host.openedProfiles.first?.handle else {
				preconditionFailure("BrowserSessionCoordinator must open a profile on startup")
			}
			host.emitProfileReady(profile)
			let tabHandle = host.emitPopupCreated(profile: profile, url: "https://riarc.example/start")
			host.emitNavigationCommitted(profile: profile, tab: tabHandle, url: "https://riarc.example/start")
			host.emitTitleChanged(profile: profile, tab: tabHandle, title: "RiArc Test Page")

			precondition(session.displayedItems.count == 1)
			precondition(session.liveHandle(for: session.displayedItems[0].id) == tabHandle)
			precondition(session.displayedItems[0].title == "RiArc Test Page")

			session.perform(.reload())
			precondition(host.reloadedCalls.last?.tab == tabHandle)
		}
	}
}
