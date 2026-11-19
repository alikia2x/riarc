import AppKit

enum BrowserCommandScope: Equatable {
    case application
    case window
    case tab
}

enum BrowserCommand: Equatable {
    case newTab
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
    case quit

    var title: String {
        switch self {
        case .newTab: return "New Tab"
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
        case .quit: return "Quit RiArc"
        }
    }

    var keyEquivalent: String {
        switch self {
        case .newTab: return "t"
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
        case .quit: return "q"
        }
    }

    var keyEquivalentModifierMask: NSEvent.ModifierFlags {
        switch self {
        case .newTab, .editLocation, .closeTab, .reload, .stop, .back, .forward, .toggleSidebar, .quit:
            return .command
        case .reloadIgnoringCache:
            return [.command, .shift]
        case .selectNextTab:
            return .control
        case .selectPreviousTab:
            return [.control, .shift]
        }
    }

    var scope: BrowserCommandScope {
        switch self {
        case .quit:
            return .application
        case .newTab, .editLocation, .toggleSidebar, .selectNextTab, .selectPreviousTab:
            return .window
        case .closeTab, .reload, .reloadIgnoringCache, .stop, .back, .forward:
            return .tab
        }
    }

    private static let shortcuts: [Self] = [
        .newTab, .editLocation, .closeTab(), .reload(), .reloadIgnoringCache(),
        .stop(), .back(), .forward(), .toggleSidebar, .selectNextTab, .selectPreviousTab, .quit
    ]

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if flags == [.command, .option] {
            if event.keyCode == 124 {
                self = .selectNextTab
                return
            } else if event.keyCode == 123 {
                self = .selectPreviousTab
                return
            }
        }
        let key = event.keyCode == 48 ? "\t" : event.charactersIgnoringModifiers?.lowercased()
        guard let command = Self.shortcuts.first(where: {
            $0.keyEquivalentModifierMask == flags && $0.keyEquivalent.lowercased() == key
        }) else { return nil }
        self = command
    }
}

protocol WindowCommandDelegate: AnyObject {
    func perform(_ command: BrowserCommand)
}
