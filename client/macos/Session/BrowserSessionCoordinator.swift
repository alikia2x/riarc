import AppKit

private struct BrowserTab {
    let handle: ri_handle
    var title: String
    var url: String
    var favicon: NSImage?
    var faviconRevision: UInt64 = 0
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
}

final class BrowserSessionCoordinator: NSObject, WindowCommandDelegate, SidebarActionDelegate, CommandBarDelegate, NSWindowDelegate {
    private let api: UnsafePointer<ri_api_v2>
    private var omnibar: ri_handle = 0
    private var favicons: FaviconStore?
    private var queryID: UInt64 = 0
    private var snapshotGeneration: UInt64 = 0
    private var presentedQueryID: UInt64?
    private var candidateIDs: [UInt64] = []
    private var candidateKeys: [String] = []
    private var pendingSubmit: Bool?
    private let window = ArcWindow()
    private let layout = ArcLayoutContainerView()
    private var profile: ri_handle = 0
    private var ready = false
    private var tabs: [BrowserTab] = []
    private var activeHandle: ri_handle?
    private var active: Int? {
        activeHandle.flatMap { handle in tabs.firstIndex { $0.handle == handle } }
    }

    init(api: UnsafePointer<ri_api_v2>, showWindow: Bool = true) {
        self.api = api
        super.init()
        window.contentView = layout
        layout.layoutSubtreeIfNeeded()
        window.placeTrafficLights(in: layout.sidebar)
        window.commandDelegate = self
        window.delegate = self
        layout.sidebar.actionDelegate = self
        layout.commandBar.delegate = self
        if let getInfo = api.pointee.get_info {
            var info = ri_sdk_info()
            info.struct_size = UInt32(MemoryLayout<ri_sdk_info>.size)
            let status = getInfo(&info)
            report(status, operation: "read SDK capabilities")
            if status == RI_OK && info.capabilities & UInt64(RI_CAP_FAVICON) == 0 {
                NSLog("Riarc: host SDK lacks RI_CAP_FAVICON; favicon events are unavailable. The host must be built with the current SDK overlay.")
            }
        }
        _ = api.pointee.set_event_callback?(receiveEvent, Unmanaged.passUnretained(self).toOpaque())
        let status = "default".withCString { api.pointee.profile_open?($0, &profile) ?? RI_FAILED }
        report(status, operation: "open profile")
        if showWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        refresh()
    }
    func stop() {
        favicons?.close()
        favicons = nil
        if omnibar != 0 { _ = api.pointee.omnibar_close?(omnibar) }
        _ = api.pointee.set_event_callback?(nil, nil)
        for tab in tabs { _ = api.pointee.tab_close?(tab.handle) }
        activeHandle = nil
        tabs.removeAll()
        if profile != 0 { _ = api.pointee.profile_close?(profile) }
        window.orderOut(nil)
    }
    private func report(_ status: ri_status, operation: String) {
        if status != RI_OK { NSLog("Riarc: %@ failed (%d)", operation, status.rawValue) }
    }
    private func refresh() {
        var p = layout.presentation
        p.hasActiveTab = (active != nil)
        layout.apply(p)
        layout.sidebar.update(items: tabs.map { SidebarTabItem(id: $0.handle, title: $0.title, favicon: $0.favicon) },
                              activeHandle: activeHandle, url: active.map { tabs[$0].url } ?? "",
                              favicon: active.flatMap { tabs[$0].favicon },
                              canGoBack: active.map { tabs[$0].canGoBack } ?? false,
                              canGoForward: active.map { tabs[$0].canGoForward } ?? false,
                              isLoading: active.map { tabs[$0].isLoading } ?? false)
    }
    private func select(_ index: Int?) {
        if let index, !tabs.indices.contains(index) { return }
        let nextHandle = index.map { tabs[$0].handle }
        let previousHandle = activeHandle
        activeHandle = nextHandle
        if previousHandle != nextHandle, let previousHandle {
            _ = api.pointee.tab_detach?(previousHandle)
        }
        if let nextHandle {
            let view = Unmanaged.passUnretained(layout.stage).toOpaque()
            if previousHandle != nextHandle {
                report(api.pointee.tab_attach?(nextHandle, view) ?? RI_FAILED, operation: "attach tab")
            }
            _ = api.pointee.tab_focus?(nextHandle)
        }
        refresh()
    }
    private func closeActive() {
        guard let index = active else { return }
        closeTab(at: index)
    }
    private func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let handle = tabs[index].handle
        let previous = active
        let status = api.pointee.tab_close?(handle) ?? RI_FAILED
        report(status, operation: "close tab")
        guard status == RI_OK else { return }
        tabs.remove(at: index)
        if activeHandle == handle {
            // Closing destroys the attached view; never detach it using a shifted index.
            activeHandle = nil
            select(TabSelection.afterClosing(index, active: previous, remaining: tabs.count))
        } else {
            refresh()
        }
    }
    func commandBarChanged(_ text: String, cursorUTF8: Int) {
        pendingSubmit = nil
        queryID += 1
        snapshotGeneration = 0
        layout.commandBar.markSuggestionsPending()
        guard ready, omnibar != 0 else { return }
        let status = text.withCString { api.pointee.omnibar_query?(omnibar, queryID, $0, cursorUTF8, activeHandle ?? 0) ?? RI_UNSUPPORTED }
        report(status, operation: "query omnibar")
    }
    func commandBarSubmit(_ text: String, newTab: Bool) {
        guard ready, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard presentedQueryID == queryID, let candidate = (candidateIDs.indices.contains(layout.commandBar.selectedSuggestion) ? candidateIDs[layout.commandBar.selectedSuggestion] : nil) else {
            // Enter may arrive before the first queued snapshot.
            pendingSubmit = newTab
            return
        }
        var handle: ri_handle = 0
        let target = newTab ? 0 : (activeHandle ?? 0)
        let status = api.pointee.omnibar_accept?(omnibar, snapshotGeneration, candidate, target, &handle) ?? RI_UNSUPPORTED
        report(status, operation: "accept omnibar candidate")
        guard status == RI_OK else { return }
        if target == 0 {
            tabs.append(BrowserTab(handle: handle, title: text, url: "about:blank"))
            select(tabs.count - 1)
        }
        commandBarDismiss()
    }
    func commandBarDismiss() {
        pendingSubmit = nil
        queryID += 1
        candidateIDs = []
        candidateKeys = []
        presentedQueryID = nil
        if omnibar != 0 { _ = api.pointee.omnibar_cancel?(omnibar) }
        layout.commandBar.isHidden = true
        if let active { _ = api.pointee.tab_focus?(tabs[active].handle) }
    }
    fileprivate func receiveCompletion(_ snapshot: ri_omnibar_snapshot) {
        guard snapshot.session == omnibar, snapshot.request_id == queryID,
              snapshot.generation > snapshotGeneration, !layout.commandBar.isHidden else { return }
        snapshotGeneration = snapshot.generation
        let candidates = snapshot.candidates.map { Array(UnsafeBufferPointer(start: $0, count: snapshot.count)) } ?? []
        // An empty intermediate pass must not collapse the visible list while
        // asynchronous providers are still working on the current query.
        if candidates.isEmpty && snapshot.done == 0 {
            presentedQueryID = nil
            layout.commandBar.markSuggestionsPending()
            return
        }
        let previousIndex = layout.commandBar.selectedSuggestion
        let selectedKey = presentedQueryID == queryID && layout.commandBar.hasExplicitSelection && candidateKeys.indices.contains(previousIndex) ? candidateKeys[previousIndex] : nil
        candidateKeys = candidates.prefix(6).map {
            ($0.url.map { String(cString: $0) } ?? "") + "\n" + ($0.fill_into_edit.map { String(cString: $0) } ?? "")
        }
        let selectedIndex = selectedKey.flatMap { candidateKeys.firstIndex(of: $0) } ?? 0
        presentedQueryID = queryID
        candidateIDs = candidates.prefix(6).map { $0.candidate_id }
        let suggestions = candidates.prefix(6).map {
            let contents = $0.contents.map { String(cString: $0) } ?? ""
            let description = $0.description.map { String(cString: $0) } ?? ""
            let isSearch = $0.is_search != 0
            let address = $0.url.map { String(cString: $0) } ?? ""
            let url = URL(string: address)
            return CommandBarSuggestion(title: isSearch || description.isEmpty ? contents : description,
                                        detail: isSearch ? "" : (url?.host ?? ""), isSearch: isSearch,
                                        faviconKey: isSearch ? nil : FaviconStore.canonicalURL(address))
        }
        layout.commandBar.updateSuggestions(suggestions, selectedIndex: selectedIndex)
        resolveFavicons(for: suggestions)
        if let newTab = pendingSubmit, !candidateIDs.isEmpty {
            pendingSubmit = nil
            commandBarSubmit(layout.commandBar.queryText, newTab: newTab)
        } else if snapshot.done != 0 && candidateIDs.isEmpty {
            pendingSubmit = nil
        }
    }
    private func resolveFavicons(for suggestions: [CommandBarSuggestion]) {
        guard let favicons else { return }
        for suggestion in suggestions {
            guard let key = suggestion.faviconKey else { continue }
            if let image = favicons.image(forPageURL: key) {
                layout.commandBar.setFavicon(image, for: key)
                continue
            }
            favicons.requestImage(forPageURL: key) { [weak self] image in
                guard let self, let image else { return }
                self.layout.commandBar.setFavicon(image, for: key)
            }
        }
    }
    private func requestCachedFavicon(for tab: BrowserTab) {
        guard let favicons, let key = FaviconStore.canonicalURL(tab.url) else { return }
        if let image = favicons.image(forPageURL: key) {
            guard let index = tabs.firstIndex(where: { $0.handle == tab.handle }),
                  tabs[index].faviconRevision == tab.faviconRevision else { return }
            tabs[index].favicon = image
            return
        }
        let handle = tab.handle
        let revision = tab.faviconRevision
        favicons.requestImage(forPageURL: key) { [weak self] image in
            guard let self, let image,
                  let index = self.tabs.firstIndex(where: { $0.handle == handle }),
                  self.tabs[index].faviconRevision == revision,
                  FaviconStore.canonicalURL(self.tabs[index].url) == key else { return }
            self.tabs[index].favicon = image
            self.refresh()
        }
    }
    func perform(_ command: BrowserCommand) {
        switch command {
        case .toggleSidebar:
            var p = layout.presentation
            p.togglePinned()
            layout.apply(p)
        case .newTab:
            layout.commandBar.show(newTab: true, value: "")
        case .editLocation:
            let url = active.map { tabs[$0].url } ?? ""
            let cached = favicons?.image(forPageURL: url)
            layout.commandBar.show(newTab: false, value: url,
                                   favicon: cached ?? active.flatMap { tabs[$0].favicon })
        case .closeTab:
            closeActive()
        case .reload:
            if let active { report(api.pointee.tab_reload?(tabs[active].handle, 0) ?? RI_FAILED, operation: "reload") }
        case .back:
            if let active { _ = api.pointee.tab_back?(tabs[active].handle) }
        case .forward:
            if let active { _ = api.pointee.tab_forward?(tabs[active].handle) }
        case .stop:
            if let active { _ = api.pointee.tab_stop?(tabs[active].handle) }
        case .quit:
            _ = api.pointee.request_quit?()
        }
    }
    func sidebarAction(_ action: String) {
        switch action {
        case "sidebar": perform(.toggleSidebar)
        case "new": perform(.newTab)
        case "location": perform(.editLocation)
        case "reload": perform(.reload)
        case "stop": perform(.stop)
        case "back": perform(.back)
        case "forward": perform(.forward)
        default: break
        }
    }
    func sidebarSelectTab(_ index: Int) { select(index) }
    func sidebarCloseTab(_ index: Int) {
        closeTab(at: index)
    }
    func sidebarMoveTab(_ handle: ri_handle, before next: ri_handle?) {
        guard handle != next, let source = tabs.firstIndex(where: { $0.handle == handle }) else { return }
        if let next, !tabs.contains(where: { $0.handle == next }) { return }
        let tab = tabs.remove(at: source)
        let destination = next.flatMap { next in tabs.firstIndex { $0.handle == next } } ?? tabs.endIndex
        tabs.insert(tab, at: destination)
        refresh()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        _ = api.pointee.request_quit?()
        return false
    }
    fileprivate func receive(_ event: ri_event) {
        if event.type == RI_PROFILE_READY && event.profile == profile {
            ready = event.code == Int32(RI_OK.rawValue)
            if ready {
                let store = FaviconStore(api: api, profile: profile)
                store.open()
                favicons = store
                report(api.pointee.omnibar_open?(profile, receiveOmnibar, Unmanaged.passUnretained(self).toOpaque(), &omnibar) ?? RI_UNSUPPORTED, operation: "open omnibar")
                if !layout.commandBar.isHidden {
                    let text = layout.commandBar.queryText
                    commandBarChanged(text, cursorUTF8: text.utf8.count)
                }
            }
            if !ready { NSLog("Riarc: profile initialization failed (%d)", event.code) }
            return
        }
        if event.type == RI_NEW_TAB_REQUESTED { perform(.newTab); return }
        if event.type == RI_POPUP_CREATED {
            let url = event.url.map { String(cString: $0) } ?? "about:blank"
            tabs.append(BrowserTab(handle: event.related_tab, title: url, url: url))
            select(tabs.count - 1)
            return
        }
        guard let index = tabs.firstIndex(where: { $0.handle == event.tab }) else { return }
        if event.type == RI_NAV_STATE_CHANGED {
            tabs[index].canGoBack = event.code & Int32(RI_NAV_CAN_GO_BACK) != 0
            tabs[index].canGoForward = event.code & Int32(RI_NAV_CAN_GO_FORWARD) != 0
            tabs[index].isLoading = event.code & Int32(RI_NAV_IS_LOADING) != 0
        }
        if event.type == RI_NAVIGATION_STARTED { tabs[index].isLoading = true }
        if event.type == RI_NAVIGATION_FINISHED || event.type == RI_RENDERER_TERMINATED { tabs[index].isLoading = false }
        if event.type == RI_FAVICON_CHANGED {
            guard event.struct_size >= MemoryLayout<ri_event>.size else { return }
            tabs[index].faviconRevision &+= 1
            let pageURL = tabs[index].url
            let iconURL = event.url.map { String(cString: $0) }
            if let bytes = event.favicon_png, event.favicon_png_size > 0 {
                let data = Data(bytes: bytes, count: event.favicon_png_size)
                tabs[index].favicon = favicons?.ingest(data, pageURL: pageURL, iconURL: iconURL)
                    ?? NSImage(data: data)
                if let image = tabs[index].favicon,
                   let key = FaviconStore.canonicalURL(pageURL) {
                    layout.commandBar.setFavicon(image, for: key)
                }
            } else {
                favicons?.clear(pageURL: pageURL)
                tabs[index].favicon = nil
            }
        }
        if event.type == RI_TITLE_CHANGED, let text = event.text { tabs[index].title = String(cString: text) }
        if event.type == RI_NAVIGATION_STARTED || event.type == RI_NAVIGATION_FINISHED {
            if let url = event.url {
                let value = String(cString: url)
                if value != tabs[index].url {
                    tabs[index].url = value
                    tabs[index].faviconRevision &+= 1
                }
            }
            requestCachedFavicon(for: tabs[index])
        }
        if event.type == RI_CLOSE_REQUESTED {
            closeTab(at: index)
            return
        }
        refresh()
    }
}

private let receiveEvent: ri_event_callback = { context, event in
    guard let context, let event else { return }
    Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receive(event.pointee)
}
private var coordinator: BrowserSessionCoordinator?

@_cdecl("riarc_client_stop")
public func riarcClientStop() {
    coordinator?.stop()
    coordinator = nil
}

private let receiveOmnibar: ri_omnibar_callback = { context, snapshot in
    guard let context, let snapshot else { return }
    Unmanaged<BrowserSessionCoordinator>.fromOpaque(context).takeUnretainedValue().receiveCompletion(snapshot.pointee)
}

@_cdecl("riarc_client_start_v2")
public func riarcClientStart(_ api: UnsafePointer<ri_api_v2>?) -> Int32 {
    guard let api, api.pointee.api_version == RI_API_VERSION_2,
          api.pointee.struct_size >= MemoryLayout<ri_api_v2>.size,
          api.pointee.omnibar_open != nil, api.pointee.omnibar_query != nil,
          api.pointee.omnibar_accept != nil, api.pointee.omnibar_cancel != nil,
          api.pointee.omnibar_close != nil else { return 1 }
    coordinator = BrowserSessionCoordinator(api: api)
    return 0
}
