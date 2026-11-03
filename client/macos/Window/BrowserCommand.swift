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

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command {
            switch chars {
            case "s": self = .toggleSidebar
            case "t": self = .newTab
            case "l": self = .editLocation
            case "w": self = .closeTab()
            case "r": self = .reload()
            case ".": self = .stop()
            case "[": self = .back()
            case "]": self = .forward()
            case "q": self = .quit
            default: return nil
            }
            return
        }

        if flags == [.command, .shift] {
            if chars == "r" {
                self = .reloadIgnoringCache()
                return
            }
        }

        if flags == .control {
            if event.keyCode == 48 || chars == "\t" {
                self = .selectNextTab
                return
            }
        }

        if flags == [.control, .shift] {
            if event.keyCode == 48 || chars == "\t" {
                self = .selectPreviousTab
                return
            }
        }

        if flags == [.command, .option] {
            if event.keyCode == 124 {
                self = .selectNextTab
                return
            } else if event.keyCode == 123 {
                self = .selectPreviousTab
                return
            }
        }

        return nil
    }
}

protocol WindowCommandDelegate: AnyObject {
    func perform(_ command: BrowserCommand)
}
