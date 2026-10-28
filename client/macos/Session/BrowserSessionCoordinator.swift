import AppKit

private struct BrowserTab {
    let handle: ri_handle
    var title: String
    var url: String
}

final class BrowserSessionCoordinator: NSObject, WindowCommandDelegate, SidebarActionDelegate, CommandBarDelegate, NSWindowDelegate {
    private let api: UnsafePointer<ri_api_v2>
    private let window = ArcWindow()
    private let layout = ArcLayoutContainerView()
    private var profile: ri_handle = 0
    private var ready = false
    private var tabs: [BrowserTab] = []
    private var active: Int?

    init(api: UnsafePointer<ri_api_v2>) {
        self.api = api
        super.init()
        window.contentView = layout
        layout.layoutSubtreeIfNeeded()
        window.placeTrafficLights(in: layout.sidebar.header)
        window.commandDelegate = self
        window.delegate = self
        layout.sidebar.header.delegate = self
        layout.sidebar.tabs.delegate = self
        layout.commandBar.delegate = self
        _ = api.pointee.set_event_callback?(receiveEvent, Unmanaged.passUnretained(self).toOpaque())
        let status = "default".withCString { api.pointee.profile_open?($0, &profile) ?? RI_FAILED }
        report(status, operation: "open profile")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refresh()
    }
    func stop() {
        _ = api.pointee.set_event_callback?(nil, nil)
        for tab in tabs { _ = api.pointee.tab_close?(tab.handle) }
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
        layout.sidebar.header.update(url: active.map { tabs[$0].url } ?? "")
        layout.sidebar.tabs.update(titles: tabs.map { $0.title }, active: active)
    }
    private func select(_ index: Int?) {
        if let active { _ = api.pointee.tab_detach?(tabs[active].handle) }
        active = index
        if let index {
            let view = Unmanaged.passUnretained(layout.stage).toOpaque()
            report(api.pointee.tab_attach?(tabs[index].handle, view) ?? RI_FAILED, operation: "attach tab")
            _ = api.pointee.tab_focus?(tabs[index].handle)
        }
        refresh()
    }
    private func closeActive() {
        guard let index = active else { return }
        let handle = tabs[index].handle
        let previous = active
        active = nil
        report(api.pointee.tab_close?(handle) ?? RI_FAILED, operation: "close tab")
        tabs.remove(at: index)
        select(TabSelection.afterClosing(index, active: previous, remaining: tabs.count))
    }
    private func address(_ input: String) -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains("://") || value.hasPrefix("about:") { return value }
        if !value.contains(" ") && (value.contains(".") || value.hasPrefix("localhost")) { return "https://" + value }
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: value)]
        return components.url!.absoluteString
    }
    func commandBarSubmit(_ text: String, newTab: Bool) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard ready else { return }
        let url = address(text)
        if newTab || active == nil {
            var handle: ri_handle = 0
            let status = url.withCString { api.pointee.tab_create?(profile, $0, &handle) ?? RI_FAILED }
            report(status, operation: "create tab")
            guard status == RI_OK else { return }
            tabs.append(BrowserTab(handle: handle, title: url, url: url))
            select(tabs.count - 1)
        } else if let active {
            let status = url.withCString { api.pointee.tab_navigate?(tabs[active].handle, $0) ?? RI_FAILED }
            report(status, operation: "navigate")
        }
        layout.commandBar.isHidden = true
    }
    func commandBarDismiss() {
        layout.commandBar.isHidden = true
        if let active { _ = api.pointee.tab_focus?(tabs[active].handle) }
    }
    func perform(_ command: BrowserCommand) {
        switch command {
        case .toggleSidebar:
            var p = layout.presentation
            p.pinned.toggle()
            layout.apply(p)
        case .newTab:
            layout.commandBar.show(newTab: true, value: "")
        case .editLocation:
            layout.commandBar.show(newTab: false, value: active.map { tabs[$0].url } ?? "")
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
        case "back": perform(.back)
        case "forward": perform(.forward)
        default: break
        }
    }
    func sidebarSelectTab(_ index: Int) { select(index) }
    func sidebarCloseTab(_ index: Int) {
        guard index < tabs.count else { return }
        let handle = tabs[index].handle
        let previous = active
        report(api.pointee.tab_close?(handle) ?? RI_FAILED, operation: "close tab")
        tabs.remove(at: index)
        select(TabSelection.afterClosing(index, active: previous, remaining: tabs.count))
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        _ = api.pointee.request_quit?()
        return false
    }
    fileprivate func receive(_ event: ri_event) {
        if event.type == RI_PROFILE_READY && event.profile == profile {
            ready = event.code == Int32(RI_OK.rawValue)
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
        if event.type == RI_TITLE_CHANGED, let text = event.text { tabs[index].title = String(cString: text) }
        if event.type == RI_NAVIGATION_STARTED || event.type == RI_NAVIGATION_FINISHED {
            if let url = event.url { tabs[index].url = String(cString: url) }
        }
        if event.type == RI_CLOSE_REQUESTED {
            if index == active { closeActive() }
            else {
                _ = api.pointee.tab_close?(tabs[index].handle)
                tabs.remove(at: index)
                active = TabSelection.afterClosing(index, active: active, remaining: tabs.count)
                refresh()
            }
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

@_cdecl("riarc_client_start_v2")
public func riarcClientStart(_ api: UnsafePointer<ri_api_v2>?) -> Int32 {
    guard let api, api.pointee.api_version == RI_API_VERSION_2,
          api.pointee.struct_size >= MemoryLayout<ri_api_v2>.size else { return 1 }
    coordinator = BrowserSessionCoordinator(api: api)
    return 0
}

@_cdecl("riarc_client_stop")
public func riarcClientStop() {
    coordinator?.stop()
    coordinator = nil
}
