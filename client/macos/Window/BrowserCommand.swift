import AppKit

enum ImportSource: String, Equatable, CaseIterable {
    case arc
    case chrome
    case safari

    var displayName: String {
        switch self {
        case .arc: return "Arc"
        case .chrome: return "Chrome"
        case .safari: return "Safari"
        }
    }
}

enum BrowserCommandScope: Equatable {
    case application
    case window
    case tab
}

enum BrowserCommand: Equatable {
    case newTab
    case newSplit
    case newWindow
    case editLocation
    case closeTab(ri_handle? = nil)
    case reload(ri_handle? = nil)
    case reloadIgnoringCache(ri_handle? = nil)
    case stop(ri_handle? = nil)
    case back(ri_handle? = nil)
    case forward(ri_handle? = nil)
    case toggleSidebar
    case selectNextTab
    case selectPreviousTab
    case selectTab(Int)
    case selectSpace(Int)
    case selectPreviousSpace
    case selectNextSpace
    case togglePinActiveTab
    case resetPinnedTab
    case clearTodayTabs
    case newFolder
    case newSpace
    case reopenClosedTab
    case undoWorkspace
    case redoWorkspace
    case importWorkspace(ImportSource)
    case find
    case findNext
    case findPrevious
    case zoomIn
    case zoomOut
    case resetZoom
    case toggleMuteTab
    case print
    case toggleDevTools
    case copyCleanURL
    case showHistory
    case showDownloads
    case openLibrary
    case quit

    var title: String {
        switch self {
        case .newTab: return "New Tab"
        case .newSplit: return "New Split"
        case .newWindow: return "New Window"
        case .editLocation: return "Open Location…"
        case .closeTab: return "Close Tab"
        case .reload: return "Reload Page"
        case .reloadIgnoringCache: return "Force Reload Page"
        case .stop: return "Stop Loading"
        case .back: return "Back"
        case .forward: return "Forward"
        case .toggleSidebar: return "Toggle Sidebar"
        case .selectNextTab: return "Select Next Tab"
        case .selectPreviousTab: return "Select Previous Tab"
        case .selectTab(let index): return "Select Tab \(index)"
        case .selectSpace(let index): return "Select Space \(index)"
        case .selectPreviousSpace: return "Previous Space"
        case .selectNextSpace: return "Next Space"
        case .togglePinActiveTab: return "Pin / Unpin Tab"
        case .resetPinnedTab: return "Reset Pinned Tab"
        case .clearTodayTabs: return "Clear Today Tabs"
        case .newFolder: return "New Folder"
        case .newSpace: return "New Space"
        case .reopenClosedTab: return "Reopen Closed Tab"
        case .undoWorkspace: return "Undo Workspace Action"
        case .redoWorkspace: return "Redo Workspace Action"
        case .importWorkspace(let source): return source.displayName
        case .find: return "Find…"
        case .findNext: return "Find Next"
        case .findPrevious: return "Find Previous"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .resetZoom: return "Actual Size"
        case .toggleMuteTab: return "Mute / Unmute Tab"
        case .print: return "Print…"
        case .toggleDevTools: return "Toggle Developer Tools"
        case .copyCleanURL: return "Copy Clean URL"
        case .showHistory: return "Show History"
        case .showDownloads: return "Show Downloads"
        case .openLibrary: return "Open Library"
        case .quit: return "Quit RiArc"
        }
    }

    var keyEquivalent: String {
        switch self {
        case .newTab: return "t"
        case .newSplit: return "="
        case .newWindow: return "n"
        case .editLocation: return "l"
        case .closeTab: return "w"
        case .reload: return "r"
        case .reloadIgnoringCache: return "R"
        case .stop: return "."
        case .back: return "["
        case .forward: return "]"
        case .toggleSidebar: return "s"
        case .selectNextTab: return "\t"
        case .selectPreviousTab: return "\t"
        case .selectTab(let index): return (1...9).contains(index) ? String(index) : ""
        case .selectSpace(let index): return (1...9).contains(index) ? String(index) : ""
        case .selectPreviousSpace: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case .selectNextSpace: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .togglePinActiveTab: return "d"
        case .resetPinnedTab: return ""
        case .clearTodayTabs: return "K"
        case .newFolder: return ""
        case .newSpace: return ""
        case .reopenClosedTab: return "T"
        case .undoWorkspace: return "z"
        case .redoWorkspace: return "Z"
        case .importWorkspace: return ""
        case .find: return "f"
        case .findNext: return "g"
        case .findPrevious: return "G"
        case .zoomIn: return "="
        case .zoomOut: return "-"
        case .resetZoom: return "0"
        case .toggleMuteTab: return ""
        case .print: return "p"
        case .toggleDevTools: return "i"
        case .copyCleanURL: return "C"
        case .showHistory: return "y"
        case .showDownloads: return "J"
        case .openLibrary: return ""
        case .quit: return "q"
        }
    }

    var keyEquivalentModifierMask: NSEvent.ModifierFlags {
        switch self {
        case .newTab, .newWindow, .editLocation, .closeTab, .reload, .stop, .back, .forward,
             .toggleSidebar, .selectTab, .togglePinActiveTab, .undoWorkspace, .find, .findNext,
             .zoomIn, .zoomOut, .resetZoom, .print, .showHistory, .quit:
            return .command
        case .reloadIgnoringCache, .clearTodayTabs, .reopenClosedTab, .redoWorkspace,
             .findPrevious, .copyCleanURL, .showDownloads:
            return [.command, .shift]
        case .selectPreviousSpace, .selectNextSpace, .toggleDevTools:
            return [.command, .option]
        case .selectNextTab, .selectSpace:
            return .control
        case .selectPreviousTab, .newSplit:
            return [.control, .shift]
        case .resetPinnedTab, .newFolder, .newSpace, .toggleMuteTab, .importWorkspace, .openLibrary:
            return []
        }
    }

    var scope: BrowserCommandScope {
        switch self {
        case .quit, .newWindow, .importWorkspace:
            return .application
        case .newTab, .newSplit, .editLocation, .toggleSidebar, .selectNextTab, .selectPreviousTab,
             .selectTab, .selectSpace, .selectPreviousSpace, .selectNextSpace, .clearTodayTabs,
             .newFolder, .newSpace, .reopenClosedTab, .undoWorkspace, .redoWorkspace,
             .showHistory, .showDownloads, .openLibrary:
            return .window
        case .closeTab, .reload, .reloadIgnoringCache, .stop, .back, .forward,
             .togglePinActiveTab, .resetPinnedTab, .find, .findNext, .findPrevious,
             .zoomIn, .zoomOut, .resetZoom, .toggleMuteTab, .print, .toggleDevTools, .copyCleanURL:
            return .tab
        }
    }

    private static let shortcuts: [Self] = [
        .newTab, .newSplit, .newWindow, .editLocation, .closeTab(), .reload(), .reloadIgnoringCache(),
        .stop(), .back(), .forward(), .toggleSidebar, .togglePinActiveTab,
        .clearTodayTabs, .reopenClosedTab, .undoWorkspace, .redoWorkspace,
        .find, .findNext, .findPrevious, .zoomIn, .zoomOut, .resetZoom,
        .print, .toggleDevTools, .copyCleanURL, .showHistory, .showDownloads,
        .selectNextTab, .selectPreviousTab, .quit
    ]

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags == [.command, .option] {
            switch event.keyCode {
            case 123:
                self = .selectPreviousSpace
                return
            case 124:
                self = .selectNextSpace
                return
            case 125:
                self = .selectNextTab
                return
            case 126:
                self = .selectPreviousTab
                return
            default:
                break
            }
        }
        if flags == .control {
            if let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let digit = Int(chars),
               (1...9).contains(digit) {
                self = .selectSpace(digit)
                return
            }
        }
        if flags == .command {
            if let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let digit = Int(chars),
               (1...9).contains(digit) {
                self = .selectTab(digit)
                return
            }
        }
        let key = event.keyCode == 48 ? "\t" : event.charactersIgnoringModifiers?.lowercased()
        if flags == [.control, .shift] && (key == "=" || key == "+") {
            self = .newSplit
            return
        }
        if (flags == .command || flags == [.command, .shift]) && (key == "=" || key == "+") {
            self = .zoomIn
            return
        }
        guard let command = Self.shortcuts.first(where: {
            $0.keyEquivalentModifierMask == flags && $0.keyEquivalent.lowercased() == key
        }) else { return nil }
        self = command
    }
}

protocol WindowCommandDelegate: AnyObject {
    func perform(_ command: BrowserCommand)
    func handleEscapeKey() -> Bool
    func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool
}

extension WindowCommandDelegate {
    func handleEscapeKey() -> Bool { false }
    func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool { false }
}
