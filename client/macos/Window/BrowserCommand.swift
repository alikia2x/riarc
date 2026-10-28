import AppKit

enum BrowserCommand {
    case toggleSidebar, newTab, editLocation, closeTab, reload, back, forward, stop, quit

    init?(event: NSEvent) {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return nil }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "s": self = .toggleSidebar
        case "t": self = .newTab
        case "l": self = .editLocation
        case "w": self = .closeTab
        case "r": self = .reload
        default: return nil
        }
    }
}

protocol WindowCommandDelegate: AnyObject {
    func perform(_ command: BrowserCommand)
}
