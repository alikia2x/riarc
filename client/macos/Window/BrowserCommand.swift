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
    case newLittleArc
    case newSplit
    case closeSplitPane
    case separateFromSplit
    case expandCurrentSplit
    case editLocation
    case closeTab(EngineTabHandle? = nil)
    case reload(EngineTabHandle? = nil)
    case reloadIgnoringCache(EngineTabHandle? = nil)
    case clearCookiesAndRefresh
    case clearCacheAndRefresh
    case stop(EngineTabHandle? = nil)
    case back(EngineTabHandle? = nil)
    case forward(EngineTabHandle? = nil)
    case toggleSidebar
    case togglePinnedTabsCollapsed
    case selectNextTab
    case selectPreviousTab
    case tabSwitcherForward
    case tabSwitcherBackward
    case selectTab(Int)
    case revealTabInSidebar
    case selectSpace(Int)
    case selectPreviousSpace
    case selectNextSpace
    case togglePinActiveTab
    case resetPinnedTab
    case resetAllTabsInSpace
    case clearTodayTabs
    case newFolder
    case expandAllFolders
    case collapseAllFolders
    case duplicateTab
    case renameCurrentItem
    case openPeekOrLittleArc
    case newSpace
    case editActiveSpaceTheme
    case reopenClosedTab
    case undoWorkspace
    case redoWorkspace
    case importWorkspace(ImportSource)
    case openImportWizard
    case find
    case findNext
    case findPrevious
    case zoomIn
    case zoomOut
    case resetZoom
    case toggleMuteTab
    case sleepTab
    case savePage
    case print
    case viewSource
    case toggleDevTools
    case toggleConsole
    case showNetworkInspector
    case inspectElement
    case toggleDeveloperMode
    case capturePortion
    case captureFullPage
    case capturePortrait
    case copyCleanURL
    case copyURLAsMarkdown
    case copyURLAsQuote
    case toggleSplitOrientation
    case showHistory
    case showDownloads
    case openLibrary
    case openSettings
    case openAirTrafficControl
    case openShortcutsSettings
    case manageExtensions
    case revealDataDirectory
    case quit

    var title: String {
        switch self {
        case .newTab: return "New Tab"
        case .newLittleArc: return "New Little Arc Window"
        case .newSplit: return "New Split"
        case .closeSplitPane: return "Close this Split Pane"
        case .separateFromSplit: return "Separate Page from Split View"
        case .expandCurrentSplit: return "Expand Current Split"
        case .editLocation: return "Open Location…"
        case .closeTab: return "Close Tab"
        case .reload: return "Reload Page"
        case .reloadIgnoringCache: return "Force Reload Page"
        case .clearCookiesAndRefresh: return "Clear Cookies and Refresh"
        case .clearCacheAndRefresh: return "Clear Cache and Refresh"
        case .stop: return "Stop Loading"
        case .back: return "Back"
        case .forward: return "Forward"
        case .toggleSidebar: return "Toggle Sidebar"
        case .togglePinnedTabsCollapsed: return "Collapse Pinned Tabs"
        case .selectNextTab: return "Select Next Tab"
        case .selectPreviousTab: return "Select Previous Tab"
        case .tabSwitcherForward: return "Tab Switcher (Forward)"
        case .tabSwitcherBackward: return "Tab Switcher (Backward)"
        case .selectTab(let index): return "Select Tab \(index)"
        case .revealTabInSidebar: return "Reveal Tab in Sidebar"
        case .selectSpace(let index): return "Select Space \(index)"
        case .selectPreviousSpace: return "Previous Space"
        case .selectNextSpace: return "Next Space"
        case .togglePinActiveTab: return "Pin / Unpin Tab"
        case .resetPinnedTab: return "Reset Pinned Tab"
        case .resetAllTabsInSpace: return "Reset all tabs in this Space"
        case .clearTodayTabs: return "Clear Today Tabs"
        case .newFolder: return "New Folder"
        case .expandAllFolders: return "Expand All Folders"
        case .collapseAllFolders: return "Collapse All Folders"
        case .duplicateTab: return "Duplicate"
        case .renameCurrentItem: return "Rename Current Item"
        case .openPeekOrLittleArc: return "Open Little Arc or Peek in…"
        case .newSpace: return "New Space"
        case .editActiveSpaceTheme: return "Edit Theme…"
        case .reopenClosedTab: return "Reopen Closed Tab"
        case .undoWorkspace: return "Undo"
        case .redoWorkspace: return "Redo"
        case .importWorkspace(let source): return source.displayName
        case .openImportWizard: return "Import from Browser…"
        case .find: return "Find…"
        case .findNext: return "Find Next"
        case .findPrevious: return "Find Previous"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .resetZoom: return "Actual Size"
        case .toggleMuteTab: return "Mute / Unmute Tab"
        case .sleepTab: return "Sleep Tab"
        case .savePage: return "Save Page As…"
        case .print: return "Print…"
        case .viewSource: return "View Source"
        case .toggleDevTools: return "Toggle Developer Tools"
        case .toggleConsole: return "JavaScript Console"
        case .showNetworkInspector: return "Network Inspector"
        case .inspectElement: return "Inspect Element"
        case .toggleDeveloperMode: return "Turn on Developer Mode for this site"
        case .capturePortion: return "Capture Portion of Page"
        case .captureFullPage: return "Capture Full Page"
        case .capturePortrait: return "Capture in Portrait Mode"
        case .copyCleanURL: return "Copy Clean URL"
        case .copyURLAsMarkdown: return "Copy URL as Markdown"
        case .copyURLAsQuote: return "Copy URL as Quote"
        case .toggleSplitOrientation: return "Toggle Split Orientation"
        case .showHistory: return "Show History"
        case .showDownloads: return "Show Downloads"
        case .openLibrary: return "Open Library"
        case .openSettings: return "Settings…"
        case .openAirTrafficControl: return "Air Traffic Control…"
        case .openShortcutsSettings: return "Keyboard Shortcuts…"
        case .manageExtensions: return "Manage Extensions…"
        case .revealDataDirectory: return "Reveal RiArc Data"
        case .quit: return "Quit RiArc"
        }
    }

    var keyEquivalent: String {
        switch self {
        case .newTab: return "t"
        case .newLittleArc: return "n"
        case .newSplit: return "="
        case .closeSplitPane: return "-"
        case .separateFromSplit, .expandCurrentSplit: return ""
        case .editLocation: return "l"
        case .closeTab: return "w"
        case .reload: return "r"
        case .reloadIgnoringCache: return "R"
        case .clearCookiesAndRefresh, .clearCacheAndRefresh: return ""
        case .stop: return "."
        case .back: return "["
        case .forward: return "]"
        case .toggleSidebar: return "s"
        case .togglePinnedTabsCollapsed: return ""
        case .selectNextTab: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .selectPreviousTab: return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .tabSwitcherForward: return "\t"
        case .tabSwitcherBackward: return "\t"
        case .selectTab(let index): return (1...9).contains(index) ? String(index) : ""
        case .revealTabInSidebar: return ""
        case .selectSpace(let index): return (1...9).contains(index) ? String(index) : ""
        case .selectPreviousSpace: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case .selectNextSpace: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .togglePinActiveTab: return "d"
        case .resetPinnedTab, .resetAllTabsInSpace: return ""
        case .clearTodayTabs: return "K"
        case .newFolder, .expandAllFolders, .collapseAllFolders, .duplicateTab, .renameCurrentItem: return ""
        case .openPeekOrLittleArc: return "o"
        case .newSpace, .editActiveSpaceTheme: return ""
        case .reopenClosedTab: return "T"
        case .undoWorkspace: return "z"
        case .redoWorkspace: return "Z"
        case .importWorkspace, .openImportWizard: return ""
        case .find: return "f"
        case .findNext: return "g"
        case .findPrevious: return "G"
        case .zoomIn: return "="
        case .zoomOut: return "-"
        case .resetZoom: return "0"
        case .toggleMuteTab: return ""
        case .sleepTab: return ""
        case .savePage: return "S"
        case .print: return "p"
        case .viewSource: return "u"
        case .toggleDevTools: return "i"
        case .toggleConsole: return "j"
        case .showNetworkInspector: return ""
        case .inspectElement: return "c"
        case .toggleDeveloperMode: return "d"
        case .capturePortion: return "2"
        case .captureFullPage, .capturePortrait: return ""
        case .copyCleanURL: return "C"
        case .copyURLAsMarkdown: return "C"
        case .copyURLAsQuote: return "C"
        case .toggleSplitOrientation: return ""
        case .showHistory: return "y"
        case .showDownloads: return "J"
        case .openLibrary: return "L"
        case .openSettings: return ","
        case .openAirTrafficControl, .openShortcutsSettings, .manageExtensions, .revealDataDirectory: return ""
        case .quit: return "q"
        }
    }

    var keyEquivalentModifierMask: NSEvent.ModifierFlags {
        switch self {
        case .newTab, .editLocation, .closeTab, .reload, .stop, .back, .forward,
             .toggleSidebar, .selectTab, .togglePinActiveTab, .openPeekOrLittleArc,
             .undoWorkspace, .find, .findNext,
             .zoomIn, .zoomOut, .resetZoom, .print, .showHistory, .openSettings, .quit:
            return .command
        case .reloadIgnoringCache, .clearTodayTabs, .reopenClosedTab, .redoWorkspace,
             .findPrevious, .capturePortion, .copyCleanURL, .savePage, .showDownloads, .openLibrary:
            return [.command, .shift]
        case .copyURLAsMarkdown:
            return [.command, .option, .shift]
        case .copyURLAsQuote:
            return [.command, .control, .shift]
        case .newLittleArc, .selectPreviousSpace, .selectNextSpace, .selectPreviousTab, .selectNextTab,
             .viewSource, .toggleDevTools, .toggleConsole, .inspectElement:
            return [.command, .option]
        case .tabSwitcherForward, .selectSpace, .toggleDeveloperMode:
            return .control
        case .tabSwitcherBackward, .newSplit, .closeSplitPane:
            return [.control, .shift]
        case .separateFromSplit, .expandCurrentSplit, .clearCookiesAndRefresh, .clearCacheAndRefresh,
             .togglePinnedTabsCollapsed, .revealTabInSidebar, .resetPinnedTab, .resetAllTabsInSpace,
             .newFolder, .expandAllFolders, .collapseAllFolders, .duplicateTab, .renameCurrentItem,
             .newSpace, .editActiveSpaceTheme, .toggleMuteTab, .sleepTab, .importWorkspace, .openImportWizard,
             .showNetworkInspector, .captureFullPage, .capturePortrait, .toggleSplitOrientation,
             .openAirTrafficControl, .openShortcutsSettings, .manageExtensions, .revealDataDirectory:
            return []
        }
    }

    var scope: BrowserCommandScope {
        switch self {
        case .quit, .importWorkspace, .openImportWizard, .openSettings,
             .openAirTrafficControl, .openShortcutsSettings, .manageExtensions, .revealDataDirectory:
            return .application
        case .newTab, .newLittleArc, .newSplit, .toggleSplitOrientation, .editLocation, .toggleSidebar,
             .togglePinnedTabsCollapsed, .selectNextTab, .selectPreviousTab, .tabSwitcherForward, .tabSwitcherBackward,
             .selectTab, .revealTabInSidebar, .selectSpace, .selectPreviousSpace, .selectNextSpace,
             .resetAllTabsInSpace, .clearTodayTabs, .newFolder, .expandAllFolders, .collapseAllFolders,
             .openPeekOrLittleArc, .newSpace, .editActiveSpaceTheme, .reopenClosedTab,
             .undoWorkspace, .redoWorkspace, .showHistory, .showDownloads, .openLibrary:
            return .window
        case .closeTab, .closeSplitPane, .separateFromSplit, .expandCurrentSplit,
             .duplicateTab, .renameCurrentItem,
             .reload, .reloadIgnoringCache, .clearCookiesAndRefresh, .clearCacheAndRefresh,
             .stop, .back, .forward, .togglePinActiveTab, .resetPinnedTab,
             .find, .findNext, .findPrevious, .zoomIn, .zoomOut, .resetZoom,
             .toggleMuteTab, .sleepTab, .savePage, .print, .viewSource, .toggleDevTools,
             .toggleConsole, .showNetworkInspector, .inspectElement, .toggleDeveloperMode,
             .capturePortion, .captureFullPage, .capturePortrait, .copyCleanURL, .copyURLAsMarkdown, .copyURLAsQuote:
            return .tab
        }
    }

    private static let shortcuts: [Self] = [
        .newTab, .newLittleArc, .newSplit, .closeSplitPane, .editLocation, .closeTab(), .reload(), .reloadIgnoringCache(),
        .stop(), .back(), .forward(), .toggleSidebar, .togglePinActiveTab, .openPeekOrLittleArc,
        .clearTodayTabs, .reopenClosedTab, .undoWorkspace, .redoWorkspace,
        .find, .findNext, .findPrevious, .zoomIn, .zoomOut, .resetZoom,
        .savePage, .print, .viewSource, .toggleDevTools, .toggleConsole, .inspectElement, .toggleDeveloperMode,
        .capturePortion, .copyCleanURL, .copyURLAsMarkdown, .copyURLAsQuote,
        .showHistory, .showDownloads, .openLibrary, .openSettings,
        .selectNextTab, .selectPreviousTab, .tabSwitcherForward, .tabSwitcherBackward, .quit
    ]

    private static func ansiKey(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 0: return "a"
        case 1: return "s"
        case 2: return "d"
        case 3: return "f"
        case 4: return "h"
        case 5: return "g"
        case 6: return "z"
        case 7: return "x"
        case 8: return "c"
        case 9: return "v"
        case 11: return "b"
        case 12: return "q"
        case 13: return "w"
        case 14: return "e"
        case 15: return "r"
        case 16: return "y"
        case 17: return "t"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "o"
        case 32: return "u"
        case 33: return "["
        case 34: return "i"
        case 35: return "p"
        case 37: return "l"
        case 38: return "j"
        case 40: return "k"
        case 43: return ","
        case 45: return "n"
        case 46: return "m"
        case 47: return "."
        case 48: return "\t"
        case 69: return "+"
        case 78: return "-"
        default: return nil
        }
    }

    private static func resolvedKey(for event: NSEvent) -> String? {
        if event.keyCode == 48 {
            return "\t"
        }
        if let chars = event.charactersIgnoringModifiers, !chars.isEmpty {
            let isPrintableASCII = chars.unicodeScalars.allSatisfy { scalar in
                scalar.value >= 0x20 && scalar.value < 0x7F
            }
            if isPrintableASCII {
                return chars.lowercased()
            }
        }
        return ansiKey(for: event.keyCode)
    }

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
                if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first {
                    switch Int(scalar.value) {
                    case NSLeftArrowFunctionKey:
                        self = .selectPreviousSpace
                        return
                    case NSRightArrowFunctionKey:
                        self = .selectNextSpace
                        return
                    case NSDownArrowFunctionKey:
                        self = .selectNextTab
                        return
                    case NSUpArrowFunctionKey:
                        self = .selectPreviousTab
                        return
                    default:
                        break
                    }
                }
            }
        }
        let key = Self.resolvedKey(for: event)
        if flags == .control {
            if let key, key.count == 1, let digit = Int(key), (1...9).contains(digit) {
                self = .selectSpace(digit)
                return
            }
            if key == "+" {
                self = .newSplit
                return
            }
        }
        if flags == .command {
            if event.keyCode == 123 {
                self = .back()
                return
            }
            if event.keyCode == 124 {
                self = .forward()
                return
            }
            if let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first {
                switch Int(scalar.value) {
                case NSLeftArrowFunctionKey:
                    self = .back()
                    return
                case NSRightArrowFunctionKey:
                    self = .forward()
                    return
                default:
                    break
                }
            }
            if let key, key.count == 1, let digit = Int(key), (1...9).contains(digit) {
                self = .selectTab(digit)
                return
            }
        }
        if flags == [.control, .shift] && (key == "=" || key == "+" || event.keyCode == 24) {
            self = .newSplit
            return
        }
        if flags == [.control, .shift] && (key == "-" || key == "_" || event.keyCode == 27 || event.keyCode == 78) {
            self = .closeSplitPane
            return
        }
        if (flags == .command || flags == [.command, .shift]) && (key == "=" || key == "+" || event.keyCode == 24 || event.keyCode == 69) {
            self = .zoomIn
            return
        }
        if flags == .command && (key == "-" || event.keyCode == 27 || event.keyCode == 78) {
            self = .zoomOut
            return
        }
        if flags == [.command, .shift] && (key == "2" || key == "@" || event.keyCode == 19) {
            self = .capturePortion
            return
        }
        guard let key, let command = Self.shortcuts.first(where: {
            $0.keyEquivalentModifierMask == flags && $0.keyEquivalent.lowercased() == key
        }) else { return nil }
        self = command
    }
}

protocol WindowCommandDelegate: AnyObject {
    func canPerform(_ command: BrowserCommand) -> Bool
    func perform(_ command: BrowserCommand)
    func handleEscapeKey() -> Bool
    func handleTabSwitcherEvent(_ event: NSEvent) -> Bool
    func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool
    func handleExtensionShortcutEvent(_ event: NSEvent) -> Bool
}

extension WindowCommandDelegate {
    func canPerform(_ command: BrowserCommand) -> Bool { true }
    func handleEscapeKey() -> Bool { false }
    func handleTabSwitcherEvent(_ event: NSEvent) -> Bool { false }
    func shouldRouteKeyEquivalentToWebView(_ command: BrowserCommand) -> Bool { false }
    func handleExtensionShortcutEvent(_ event: NSEvent) -> Bool { false }
}
