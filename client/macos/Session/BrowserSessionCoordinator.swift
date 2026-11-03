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

private struct ActiveContextMenu {
    let tab: ri_handle
    let requestID: UInt64
    weak var menu: NSMenu?
}

private final class ContextMenuReceiver: NSObject {
    var selectedAction: ri_context_menu_action = RI_CONTEXT_ACTION_NONE

    @objc func handleAction(_ sender: NSMenuItem) {
        selectedAction = ri_context_menu_action(rawValue: UInt32(sender.tag))
    }
}

final class BrowserSessionCoordinator: NSObject, WindowCommandDelegate, SidebarActionDelegate, CommandBarDelegate, NSWindowDelegate, NSMenuItemValidation {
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
    private var activeContextMenu: ActiveContextMenu?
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
        MainMenuController.install(with: self)
        refresh()
    }
    func stop() {
        activeContextMenu?.menu?.cancelTracking()
        activeContextMenu = nil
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
        if activeContextMenu != nil {
            activeContextMenu?.menu?.cancelTracking()
            activeContextMenu = nil
        }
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
        if activeContextMenu?.tab == handle {
            activeContextMenu?.menu?.cancelTracking()
            activeContextMenu = nil
        }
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
        case .closeTab(let target):
            if let target, let idx = tabs.firstIndex(where: { $0.handle == target }) {
                closeTab(at: idx)
            } else {
                closeActive()
            }
        case .reload(let target):
            let handle = target ?? activeHandle
            if let handle { report(api.pointee.tab_reload?(handle, 0) ?? RI_FAILED, operation: "reload") }
        case .reloadIgnoringCache(let target):
            let handle = target ?? activeHandle
            if let handle { report(api.pointee.tab_reload?(handle, 1) ?? RI_FAILED, operation: "reload ignoring cache") }
        case .back(let target):
            let handle = target ?? activeHandle
            if let handle { _ = api.pointee.tab_back?(handle) }
        case .forward(let target):
            let handle = target ?? activeHandle
            if let handle { _ = api.pointee.tab_forward?(handle) }
        case .stop(let target):
            let handle = target ?? activeHandle
            if let handle { _ = api.pointee.tab_stop?(handle) }
        case .selectNextTab:
            guard tabs.count > 1 else { return }
            let current = active ?? 0
            let next = (current + 1) % tabs.count
            select(next)
        case .selectPreviousTab:
            guard tabs.count > 1 else { return }
            let current = active ?? 0
            let prev = (current - 1 + tabs.count) % tabs.count
            select(prev)
        case .quit:
            _ = api.pointee.request_quit?()
        }
    }

    func sidebarPerform(_ command: BrowserCommand) {
        perform(command)
    }

    @objc func commandNewTab(_ sender: Any?) { perform(.newTab) }
    @objc func commandEditLocation(_ sender: Any?) { perform(.editLocation) }
    @objc func commandCloseTab(_ sender: Any?) { perform(.closeTab()) }
    @objc func commandReload(_ sender: Any?) { perform(.reload()) }
    @objc func commandReloadIgnoringCache(_ sender: Any?) { perform(.reloadIgnoringCache()) }
    @objc func commandStop(_ sender: Any?) { perform(.stop()) }
    @objc func commandBack(_ sender: Any?) { perform(.back()) }
    @objc func commandForward(_ sender: Any?) { perform(.forward()) }
    @objc func commandToggleSidebar(_ sender: Any?) { perform(.toggleSidebar) }
    @objc func commandSelectNextTab(_ sender: Any?) { perform(.selectNextTab) }
    @objc func commandSelectPreviousTab(_ sender: Any?) { perform(.selectPreviousTab) }
    @objc func commandQuit(_ sender: Any?) { perform(.quit) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(commandNewTab(_:)),
             #selector(commandToggleSidebar(_:)),
             #selector(commandQuit(_:)):
            return true
        case #selector(commandEditLocation(_:)),
             #selector(commandCloseTab(_:)),
             #selector(commandReload(_:)),
             #selector(commandReloadIgnoringCache(_:)):
            return active != nil
        case #selector(commandStop(_:)):
            return active.map { tabs[$0].isLoading } ?? false
        case #selector(commandBack(_:)):
            return active.map { tabs[$0].canGoBack } ?? false
        case #selector(commandForward(_:)):
            return active.map { tabs[$0].canGoForward } ?? false
        case #selector(commandSelectNextTab(_:)),
             #selector(commandSelectPreviousTab(_:)):
            return tabs.count > 1
        default:
            return true
        }
    }

    private func buildContextMenu(data: ri_context_menu_data, receiver: ContextMenuReceiver) -> NSMenu {
        let menu = NSMenu(title: "Context Menu")
        menu.autoenablesItems = false

        let linkURL = data.link_url.map { String(cString: $0) } ?? ""
        let srcURL = data.src_url.map { String(cString: $0) } ?? ""
        let selectionText = data.selection_text.map { String(cString: $0) } ?? ""
        let isEditable = data.is_editable != 0
        let canUndo = data.can_undo != 0
        let canRedo = data.can_redo != 0
        let canCut = data.can_cut != 0
        let canCopy = data.can_copy != 0
        let canPaste = data.can_paste != 0

        func addItem(title: String, action: ri_context_menu_action, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: #selector(ContextMenuReceiver.handleAction(_:)), keyEquivalent: "")
            item.target = receiver
            item.tag = Int(action.rawValue)
            item.isEnabled = enabled
            menu.addItem(item)
        }

        if !linkURL.isEmpty {
            addItem(title: "Open Link in New Tab", action: RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB)
            addItem(title: "Open Link", action: RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB)
            addItem(title: "Copy Link Address", action: RI_CONTEXT_ACTION_COPY_LINK_ADDRESS)
        }

        if !srcURL.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
            addItem(title: "Copy Image Address", action: RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS)
        }

        if isEditable {
            if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
            addItem(title: "Undo", action: RI_CONTEXT_ACTION_UNDO, enabled: canUndo)
            addItem(title: "Redo", action: RI_CONTEXT_ACTION_REDO, enabled: canRedo)
            menu.addItem(NSMenuItem.separator())
            addItem(title: "Cut", action: RI_CONTEXT_ACTION_CUT, enabled: canCut)
            addItem(title: "Copy", action: RI_CONTEXT_ACTION_COPY, enabled: canCopy)
            addItem(title: "Paste", action: RI_CONTEXT_ACTION_PASTE, enabled: canPaste)
            addItem(title: "Paste and Match Style", action: RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE, enabled: canPaste)
            addItem(title: "Delete", action: RI_CONTEXT_ACTION_DELETE, enabled: canCut || canCopy || isEditable)
            menu.addItem(NSMenuItem.separator())
            addItem(title: "Select All", action: RI_CONTEXT_ACTION_SELECT_ALL, enabled: true)
        } else if !selectionText.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
            addItem(title: "Copy", action: RI_CONTEXT_ACTION_COPY, enabled: true)
        }

        if menu.numberOfItems == 0 {
            let canGoBack = active.map { tabs[$0].canGoBack } ?? false
            let canGoForward = active.map { tabs[$0].canGoForward } ?? false
            addItem(title: "Back", action: RI_CONTEXT_ACTION_BACK, enabled: canGoBack)
            addItem(title: "Forward", action: RI_CONTEXT_ACTION_FORWARD, enabled: canGoForward)
            addItem(title: "Reload", action: RI_CONTEXT_ACTION_RELOAD, enabled: true)
            menu.addItem(NSMenuItem.separator())
            addItem(title: "Select All", action: RI_CONTEXT_ACTION_SELECT_ALL, enabled: true)
        }

        return menu
    }

    private var canExecuteContextMenu: Bool {
        api.pointee.struct_size == 0 || api.pointee.struct_size >= MemoryLayout<ri_api_v2>.size
    }

    private func handleContextMenu(event: ri_event) {
        guard canExecuteContextMenu else { return }
        guard let contextData = event.context_menu?.pointee else {
            _ = api.pointee.tab_context_menu_dismiss?(event.tab, event.request_id)
            return
        }
        guard event.tab == activeHandle, window.isVisible, layout.commandBar.isHidden else {
            _ = api.pointee.tab_context_menu_dismiss?(event.tab, event.request_id)
            return
        }

        let tabHandle = event.tab
        let reqID = event.request_id
        let receiver = ContextMenuReceiver()
        let menu = buildContextMenu(data: contextData, receiver: receiver)

        let screenPoint = NSPoint(x: CGFloat(contextData.x), y: CGFloat(contextData.y))
        let windowPoint = window.convertPoint(fromScreen: screenPoint)
        let stagePoint = layout.stage.convert(windowPoint, from: nil)

        activeContextMenu?.menu?.cancelTracking()
        activeContextMenu = ActiveContextMenu(tab: tabHandle, requestID: reqID, menu: menu)

        menu.popUp(positioning: nil, at: stagePoint, in: layout.stage)

        activeContextMenu = nil

        if receiver.selectedAction != RI_CONTEXT_ACTION_NONE {
            var outTab: ri_handle = 0
            let status = api.pointee.tab_context_menu_execute?(tabHandle, reqID, receiver.selectedAction, &outTab) ?? RI_FAILED
            report(status, operation: "execute context menu action")
            if status == RI_OK && receiver.selectedAction == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB && outTab != 0 {
                let linkURL = contextData.link_url.map { String(cString: $0) } ?? ""
                let title = linkURL.isEmpty ? "about:blank" : linkURL
                tabs.append(BrowserTab(handle: outTab, title: title, url: title))
                select(tabs.count - 1)
            }
        } else {
            let status = api.pointee.tab_context_menu_dismiss?(tabHandle, reqID) ?? RI_FAILED
            report(status, operation: "dismiss context menu")
        }
    }
    func sidebarAction(_ action: String) {
        switch action {
        case "sidebar": perform(.toggleSidebar)
        case "new": perform(.newTab)
        case "location": perform(.editLocation)
        case "reload": perform(.reload())
        case "stop": perform(.stop())
        case "back": perform(.back())
        case "forward": perform(.forward())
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
        if event.type == RI_CONTEXT_MENU_REQUESTED {
            handleContextMenu(event: event)
            return
        }
        if let active = activeContextMenu, active.tab == event.tab {
            if event.type == RI_NAVIGATION_STARTED ||
               event.type == RI_RENDERER_TERMINATED ||
               event.type == RI_CLOSE_REQUESTED {
                active.menu?.cancelTracking()
                activeContextMenu = nil
            }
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
          api.pointee.struct_size >= RI_API_V2_MIN_STRUCT_SIZE,
          api.pointee.omnibar_open != nil, api.pointee.omnibar_query != nil,
          api.pointee.omnibar_accept != nil, api.pointee.omnibar_cancel != nil,
          api.pointee.omnibar_close != nil else { return 1 }
    coordinator = BrowserSessionCoordinator(api: api)
    return 0
}
