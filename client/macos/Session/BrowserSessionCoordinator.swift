import AppKit
import AVFoundation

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
    var selectedDynamicCommandID: Int32?
    var speechAction: ((Int) -> Void)?

    @objc func handleAction(_ sender: NSMenuItem) {
        selectedAction = ri_context_menu_action(rawValue: UInt32(sender.tag))
    }

    @objc func handleDynamicAction(_ sender: NSMenuItem) {
        selectedDynamicCommandID = Int32(sender.tag)
    }

    @objc func handleSpeechAction(_ sender: NSMenuItem) {
        speechAction?(sender.tag)
    }
}

private final class ContextSpeechController {
    private let synthesizer = AVSpeechSynthesizer()

    var isSpeaking: Bool { synthesizer.isSpeaking }

    func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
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
    private let speechController = ContextSpeechController()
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
        cancelContextMenu()
        speechController.stop()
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
        cancelContextMenu()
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
    private func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let handle = tabs[index].handle
        if activeContextMenu?.tab == handle { cancelContextMenu() }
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
    private func tabIndex(for target: ri_handle?) -> Int? {
        if let target { return tabs.firstIndex { $0.handle == target } }
        return active
    }

    private func canPerform(_ command: BrowserCommand) -> Bool {
        switch command {
        case .newTab, .editLocation:
            return ready
        case .toggleSidebar, .quit:
            return true
        case .closeTab(let target):
            return (target == nil && !layout.commandBar.isHidden) || tabIndex(for: target) != nil
        case .reload(let target), .reloadIgnoringCache(let target):
            return tabIndex(for: target) != nil
        case .back(let target):
            return tabIndex(for: target).map { tabs[$0].canGoBack } ?? false
        case .forward(let target):
            return tabIndex(for: target).map { tabs[$0].canGoForward } ?? false
        case .stop(let target):
            return tabIndex(for: target).map { tabs[$0].isLoading } ?? false
        case .selectNextTab, .selectPreviousTab:
            return tabs.count > 1
        }
    }

    func perform(_ command: BrowserCommand) {
        guard canPerform(command) else { return }
        switch command {
        case .toggleSidebar:
            var p = layout.presentation
            p.togglePinned()
            layout.apply(p)
        case .newTab:
            cancelContextMenu()
            layout.commandBar.show(newTab: true, value: "")
        case .editLocation:
            cancelContextMenu()
            let url = active.map { tabs[$0].url } ?? ""
            let cached = favicons?.image(forPageURL: url)
            layout.commandBar.show(newTab: false, value: url,
                                   favicon: cached ?? active.flatMap { tabs[$0].favicon })
        case .closeTab(let target):
            if target == nil && !layout.commandBar.isHidden {
                layout.commandBar.dismiss()
            } else if let index = tabIndex(for: target) {
                closeTab(at: index)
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
            let current = active ?? 0
            let next = (current + 1) % tabs.count
            select(next)
        case .selectPreviousTab:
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

    @objc func performMenuCommand(_ item: NSMenuItem) {
        if let command = item.representedObject as? BrowserCommand { perform(command) }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = menuItem.representedObject as? BrowserCommand else { return false }
        return canPerform(command)
    }

    private static func truncatedSelectionTitle(_ text: String, maxLength: Int = 25) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }

    private func populateDynamicItems(_ items: UnsafePointer<ri_context_menu_item>,
                                      count: Int,
                                      into menu: NSMenu,
                                      receiver: ContextMenuReceiver) {
        for index in 0..<count {
            let entry = items[index]
            switch entry.type {
            case RI_CONTEXT_ITEM_SEPARATOR:
                menu.addItem(NSMenuItem.separator())
            case RI_CONTEXT_ITEM_SUBMENU:
                let title = entry.label.map { String(cString: $0) } ?? ""
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.isEnabled = entry.enabled != 0
                let submenu = NSMenu(title: title)
                submenu.autoenablesItems = false
                if let children = entry.children, entry.child_count > 0 {
                    populateDynamicItems(children, count: entry.child_count, into: submenu, receiver: receiver)
                }
                item.submenu = submenu
                menu.addItem(item)
            default:
                let title = entry.label.map { String(cString: $0) } ?? ""
                let item = NSMenuItem(title: title,
                                      action: #selector(ContextMenuReceiver.handleDynamicAction(_:)),
                                      keyEquivalent: "")
                item.target = receiver
                item.tag = Int(entry.command_id)
                item.isEnabled = entry.enabled != 0
                if entry.type == RI_CONTEXT_ITEM_CHECK || entry.type == RI_CONTEXT_ITEM_RADIO {
                    item.state = entry.checked != 0 ? .on : .off
                }
                if let png = entry.icon_png, entry.icon_png_size > 0 {
                    let data = Data(bytes: png, count: entry.icon_png_size)
                    if let image = NSImage(data: data) {
                        image.size = NSSize(width: 16, height: 16)
                        item.image = image
                    }
                }
                menu.addItem(item)
            }
        }
    }

    private func buildContextMenu(data: ri_context_menu_data, receiver: ContextMenuReceiver) -> NSMenu {
        let menu = NSMenu(title: "Context Menu")
        menu.autoenablesItems = false

        let linkURL = data.link_url.map { String(cString: $0) } ?? ""
        let srcURL = data.src_url.map { String(cString: $0) } ?? ""
        let selectionText = data.selection_text.map { String(cString: $0) } ?? ""
        let providerName = data.search_provider_name.map { String(cString: $0) } ?? ""
        let flags = data.flags
        let isEditable = flags & UInt64(RI_CONTEXT_FLAG_EDITABLE) != 0
        let canUndo = flags & UInt64(RI_CONTEXT_FLAG_CAN_UNDO) != 0
        let canRedo = flags & UInt64(RI_CONTEXT_FLAG_CAN_REDO) != 0
        let canCut = flags & UInt64(RI_CONTEXT_FLAG_CAN_CUT) != 0
        let canCopy = flags & UInt64(RI_CONTEXT_FLAG_CAN_COPY) != 0
        let canPaste = flags & UInt64(RI_CONTEXT_FLAG_CAN_PASTE) != 0
        let canOpenImage = flags & UInt64(RI_CONTEXT_FLAG_CAN_OPEN_IMAGE) != 0
        let canLookUp = flags & UInt64(RI_CONTEXT_FLAG_CAN_LOOK_UP) != 0
        let canSearchWeb = flags & UInt64(RI_CONTEXT_FLAG_CAN_SEARCH_WEB) != 0
        let canCopyHighlight = flags & UInt64(RI_CONTEXT_FLAG_CAN_COPY_LINK_TO_HIGHLIGHT) != 0
        let canPrint = flags & UInt64(RI_CONTEXT_FLAG_CAN_PRINT) != 0
        let canInspect = flags & UInt64(RI_CONTEXT_FLAG_CAN_INSPECT) != 0
        let shortSelection = Self.truncatedSelectionTitle(selectionText)

        func addItem(title: String, action: ri_context_menu_action, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: #selector(ContextMenuReceiver.handleAction(_:)), keyEquivalent: "")
            item.target = receiver
            item.tag = Int(action.rawValue)
            item.isEnabled = enabled
            menu.addItem(item)
        }

        if canLookUp && !shortSelection.isEmpty {
            addItem(title: "Look Up “\(shortSelection)”", action: RI_CONTEXT_ACTION_LOOK_UP)
        }

        if !linkURL.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
            addItem(title: "Open Link in New Tab", action: RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB)
            addItem(title: "Open Link", action: RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB)
            addItem(title: "Copy Link Address", action: RI_CONTEXT_ACTION_COPY_LINK_ADDRESS)
        }

        if !srcURL.isEmpty {
            if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
            if canOpenImage {
                addItem(title: "Open Image in New Tab", action: RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB)
            }
            addItem(title: canOpenImage ? "Copy Image Address" : "Copy Media Address",
                    action: RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS)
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
            if canSearchWeb && !shortSelection.isEmpty {
                let engine = providerName.isEmpty ? "Web" : providerName
                addItem(title: "Search \(engine) for “\(shortSelection)”", action: RI_CONTEXT_ACTION_SEARCH_WEB)
            }
            addItem(title: "Copy", action: RI_CONTEXT_ACTION_COPY, enabled: true)
            if canCopyHighlight {
                addItem(title: "Copy Link to Highlight", action: RI_CONTEXT_ACTION_COPY_LINK_TO_HIGHLIGHT)
            }
            if canPrint {
                addItem(title: "Print…", action: RI_CONTEXT_ACTION_PRINT)
            }
        }

        if menu.numberOfItems == 0 {
            let canGoBack = active.map { tabs[$0].canGoBack } ?? false
            let canGoForward = active.map { tabs[$0].canGoForward } ?? false
            addItem(title: "Back", action: RI_CONTEXT_ACTION_BACK, enabled: canGoBack)
            addItem(title: "Forward", action: RI_CONTEXT_ACTION_FORWARD, enabled: canGoForward)
            addItem(title: "Reload", action: RI_CONTEXT_ACTION_RELOAD, enabled: true)
            menu.addItem(NSMenuItem.separator())
            addItem(title: "Select All", action: RI_CONTEXT_ACTION_SELECT_ALL, enabled: true)
            if canPrint {
                addItem(title: "Print…", action: RI_CONTEXT_ACTION_PRINT)
            }
        }

        if let dynamicItems = data.dynamic_items, data.dynamic_item_count > 0 {
            menu.addItem(NSMenuItem.separator())
            populateDynamicItems(dynamicItems, count: data.dynamic_item_count, into: menu, receiver: receiver)
        }

        if canInspect {
            menu.addItem(NSMenuItem.separator())
            addItem(title: "Inspect", action: RI_CONTEXT_ACTION_INSPECT)
        }

        if !selectionText.isEmpty {
            menu.addItem(NSMenuItem.separator())
            let speechParent = NSMenuItem(title: "Speech", action: nil, keyEquivalent: "")
            let speechMenu = NSMenu(title: "Speech")
            speechMenu.autoenablesItems = false
            let startItem = NSMenuItem(title: "Start Speaking",
                                       action: #selector(ContextMenuReceiver.handleSpeechAction(_:)),
                                       keyEquivalent: "")
            startItem.target = receiver
            startItem.tag = 0
            let stopItem = NSMenuItem(title: "Stop Speaking",
                                      action: #selector(ContextMenuReceiver.handleSpeechAction(_:)),
                                      keyEquivalent: "")
            stopItem.target = receiver
            stopItem.tag = 1
            stopItem.isEnabled = speechController.isSpeaking
            let speechText = selectionText
            let controller = speechController
            receiver.speechAction = { tag in
                if tag == 1 {
                    controller.stop()
                } else {
                    controller.speak(speechText)
                }
            }
            speechMenu.addItem(startItem)
            speechMenu.addItem(stopItem)
            speechParent.submenu = speechMenu
            menu.addItem(speechParent)
        }

        return menu
    }

    private func cancelContextMenu() {
        guard let active = activeContextMenu else { return }
        activeContextMenu = nil
        active.menu?.cancelTracking()
        _ = api.pointee.tab_context_menu_dismiss?(active.tab, active.requestID)
    }

    private func contextMenuAnchorEvent(windowPoint: NSPoint) -> NSEvent? {
        if let current = NSApp.currentEvent, current.window === window {
            switch current.type {
            case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
                return current
            default:
                break
            }
        }
        return NSEvent.mouseEvent(with: .rightMouseDown,
                                  location: windowPoint,
                                  modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: window.windowNumber,
                                  context: nil,
                                  eventNumber: 0,
                                  clickCount: 1,
                                  pressure: 0)
    }

    private func handleContextMenu(event: ri_event) {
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
        let linkURL = contextData.link_url.map { String(cString: $0) } ?? ""
        let mediaURL = contextData.src_url.map { String(cString: $0) } ?? ""
        let selectionText = contextData.selection_text.map { String(cString: $0) } ?? ""
        let receiver = ContextMenuReceiver()
        let menu = buildContextMenu(data: contextData, receiver: receiver)

        let webView = layout.stage.subviews.first ?? layout.stage
        let localPoint = webView.isFlipped
            ? NSPoint(x: CGFloat(contextData.x), y: CGFloat(contextData.y))
            : NSPoint(x: CGFloat(contextData.x), y: webView.bounds.height - CGFloat(contextData.y))
        let windowPoint = webView.convert(localPoint, to: nil)

        cancelContextMenu()
        activeContextMenu = ActiveContextMenu(tab: tabHandle, requestID: reqID, menu: menu)

        let targetView: NSView
        if let responderView = window.firstResponder as? NSView, responderView.isDescendant(of: layout.stage) {
            targetView = responderView
        } else {
            targetView = webView
        }

        if let anchorEvent = contextMenuAnchorEvent(windowPoint: windowPoint) {
            NSMenu.popUpContextMenu(menu, with: anchorEvent, for: targetView)
        } else {
            let stagePoint = layout.stage.convert(windowPoint, from: nil)
            menu.popUp(positioning: nil, at: stagePoint, in: layout.stage)
        }

        guard activeContextMenu?.requestID == reqID else { return }
        activeContextMenu = nil

        let action: ri_context_menu_action
        let dynamicID: Int32
        if let selectedDynamic = receiver.selectedDynamicCommandID {
            action = RI_CONTEXT_ACTION_DYNAMIC
            dynamicID = selectedDynamic
        } else {
            action = receiver.selectedAction
            dynamicID = 0
        }

        if action == RI_CONTEXT_ACTION_NONE {
            _ = api.pointee.tab_context_menu_dismiss?(tabHandle, reqID)
            return
        }

        var outTab: ri_handle = 0
        let status = api.pointee.tab_context_menu_execute?(tabHandle, reqID, action, dynamicID, &outTab) ?? RI_FAILED
        if status != RI_CANCELLED { report(status, operation: "execute context menu action") }
        if status == RI_OK && outTab != 0 && outTab != tabHandle {
            let url: String
            let title: String
            switch action {
            case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB:
                url = mediaURL
                title = mediaURL
            case RI_CONTEXT_ACTION_SEARCH_WEB:
                url = ""
                title = Self.truncatedSelectionTitle(selectionText)
            case RI_CONTEXT_ACTION_DYNAMIC:
                url = ""
                title = Self.truncatedSelectionTitle(selectionText)
            default:
                url = linkURL
                title = linkURL
            }
            tabs.append(BrowserTab(handle: outTab, title: title, url: url))
            select(tabs.count - 1)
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
        if activeContextMenu?.tab == event.tab {
            if event.type == RI_NAVIGATION_STARTED ||
               event.type == RI_RENDERER_TERMINATED ||
               event.type == RI_CLOSE_REQUESTED {
                cancelContextMenu()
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
          api.pointee.omnibar_open != nil, api.pointee.omnibar_query != nil,
          api.pointee.omnibar_accept != nil, api.pointee.omnibar_cancel != nil,
          api.pointee.omnibar_close != nil else { return 1 }
    coordinator = BrowserSessionCoordinator(api: api)
    return 0
}
