import AppKit

final class MainMenuController {
    static func install(with coordinator: BrowserSessionCoordinator) {
        let mainMenu = NSMenu(title: "MainMenu")

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "RiArc")
        appMenu.addItem(withTitle: "About RiArc", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let hideItem = appMenu.addItem(withTitle: "Hide RiArc", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hideItem.keyEquivalentModifierMask = .command
        let hideOthersItem = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = appMenu.addItem(withTitle: "Quit RiArc", action: #selector(BrowserSessionCoordinator.commandQuit(_:)), keyEquivalent: "q")
        quitItem.target = coordinator
        quitItem.keyEquivalentModifierMask = .command
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let newTabItem = fileMenu.addItem(withTitle: "New Tab", action: #selector(BrowserSessionCoordinator.commandNewTab(_:)), keyEquivalent: "t")
        newTabItem.target = coordinator
        newTabItem.keyEquivalentModifierMask = .command
        let openLocationItem = fileMenu.addItem(withTitle: "Open Location…", action: #selector(BrowserSessionCoordinator.commandEditLocation(_:)), keyEquivalent: "l")
        openLocationItem.target = coordinator
        openLocationItem.keyEquivalentModifierMask = .command
        let closeTabItem = fileMenu.addItem(withTitle: "Close Tab", action: #selector(BrowserSessionCoordinator.commandCloseTab(_:)), keyEquivalent: "w")
        closeTabItem.target = coordinator
        closeTabItem.keyEquivalentModifierMask = .command
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Edit Menu (nil target for responder chain routing)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        let undoItem = editMenu.addItem(withTitle: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = .command
        let redoItem = editMenu.addItem(withTitle: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        let cutItem = editMenu.addItem(withTitle: "Cut", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
        cutItem.keyEquivalentModifierMask = .command
        let copyItem = editMenu.addItem(withTitle: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        copyItem.keyEquivalentModifierMask = .command
        let pasteItem = editMenu.addItem(withTitle: "Paste", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
        pasteItem.keyEquivalentModifierMask = .command
        let pasteMatchItem = editMenu.addItem(withTitle: "Paste and Match Style", action: NSSelectorFromString("pasteAsPlainText:"), keyEquivalent: "V")
        pasteMatchItem.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(withTitle: "Delete", action: NSSelectorFromString("delete:"), keyEquivalent: "")
        let selectAllItem = editMenu.addItem(withTitle: "Select All", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        selectAllItem.keyEquivalentModifierMask = .command
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let toggleSidebarItem = viewMenu.addItem(withTitle: "Toggle Sidebar", action: #selector(BrowserSessionCoordinator.commandToggleSidebar(_:)), keyEquivalent: "s")
        toggleSidebarItem.target = coordinator
        toggleSidebarItem.keyEquivalentModifierMask = .command
        viewMenu.addItem(NSMenuItem.separator())
        let stopItem = viewMenu.addItem(withTitle: "Stop Loading", action: #selector(BrowserSessionCoordinator.commandStop(_:)), keyEquivalent: ".")
        stopItem.target = coordinator
        stopItem.keyEquivalentModifierMask = .command
        let reloadItem = viewMenu.addItem(withTitle: "Reload Page", action: #selector(BrowserSessionCoordinator.commandReload(_:)), keyEquivalent: "r")
        reloadItem.target = coordinator
        reloadItem.keyEquivalentModifierMask = .command
        let forceReloadItem = viewMenu.addItem(withTitle: "Force Reload Page", action: #selector(BrowserSessionCoordinator.commandReloadIgnoringCache(_:)), keyEquivalent: "R")
        forceReloadItem.target = coordinator
        forceReloadItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 5. History Menu
        let historyMenuItem = NSMenuItem()
        let historyMenu = NSMenu(title: "History")
        let backItem = historyMenu.addItem(withTitle: "Back", action: #selector(BrowserSessionCoordinator.commandBack(_:)), keyEquivalent: "[")
        backItem.target = coordinator
        backItem.keyEquivalentModifierMask = .command
        let forwardItem = historyMenu.addItem(withTitle: "Forward", action: #selector(BrowserSessionCoordinator.commandForward(_:)), keyEquivalent: "]")
        forwardItem.target = coordinator
        forwardItem.keyEquivalentModifierMask = .command
        historyMenuItem.submenu = historyMenu
        mainMenu.addItem(historyMenuItem)

        // 6. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        let minItem = windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        minItem.keyEquivalentModifierMask = .command
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        let nextTabItem = windowMenu.addItem(withTitle: "Select Next Tab", action: #selector(BrowserSessionCoordinator.commandSelectNextTab(_:)), keyEquivalent: "\t")
        nextTabItem.target = coordinator
        nextTabItem.keyEquivalentModifierMask = .control
        let prevTabItem = windowMenu.addItem(withTitle: "Select Previous Tab", action: #selector(BrowserSessionCoordinator.commandSelectPreviousTab(_:)), keyEquivalent: "\t")
        prevTabItem.target = coordinator
        prevTabItem.keyEquivalentModifierMask = [.control, .shift]
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
