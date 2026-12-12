import AppKit

final class MainMenuController {
    static func install(with coordinator: BrowserSessionCoordinator) {
        let mainMenu = NSMenu(title: "MainMenu")
        func add(_ command: BrowserCommand, to menu: NSMenu) {
            let item = menu.addItem(withTitle: command.title,
                                    action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
                                    keyEquivalent: command.keyEquivalent)
            item.target = coordinator
            item.representedObject = command
            item.keyEquivalentModifierMask = command.keyEquivalentModifierMask
        }

        func addAlternate(
            _ command: BrowserCommand,
            keyEquivalent: String,
            modifierMask: NSEvent.ModifierFlags,
            to menu: NSMenu
        ) {
            let item = menu.addItem(withTitle: command.title,
                                    action: #selector(BrowserSessionCoordinator.performMenuCommand(_:)),
                                    keyEquivalent: keyEquivalent)
            item.target = coordinator
            item.representedObject = command
            item.keyEquivalentModifierMask = modifierMask
            item.isAlternate = true
        }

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
        add(.quit, to: appMenu)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        add(.newTab, to: fileMenu)
        add(.newSplit, to: fileMenu)
        addAlternate(.newSplit, keyEquivalent: "+", modifierMask: .control, to: fileMenu)
        add(.newWindow, to: fileMenu)
        add(.newFolder, to: fileMenu)
        add(.newSpace, to: fileMenu)
        add(.editLocation, to: fileMenu)
        fileMenu.addItem(NSMenuItem.separator())

        let importItem = NSMenuItem(title: "Import From", action: nil, keyEquivalent: "")
        let importMenu = NSMenu(title: "Import From")
        for source in ImportSource.allCases {
            add(.importWorkspace(source), to: importMenu)
        }
        importItem.submenu = importMenu
        fileMenu.addItem(importItem)

        fileMenu.addItem(NSMenuItem.separator())
        add(.closeTab(), to: fileMenu)
        fileMenu.addItem(NSMenuItem.separator())
        add(.print, to: fileMenu)
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        add(.undoWorkspace, to: editMenu)
        add(.redoWorkspace, to: editMenu)
        add(.reopenClosedTab, to: editMenu)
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
        editMenu.addItem(NSMenuItem.separator())
        add(.copyCleanURL, to: editMenu)
        editMenu.addItem(NSMenuItem.separator())
        add(.find, to: editMenu)
        add(.findNext, to: editMenu)
        add(.findPrevious, to: editMenu)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        add(.toggleSidebar, to: viewMenu)
        viewMenu.addItem(NSMenuItem.separator())
        add(.stop(), to: viewMenu)
        add(.reload(), to: viewMenu)
        add(.reloadIgnoringCache(), to: viewMenu)
        viewMenu.addItem(NSMenuItem.separator())
        add(.zoomIn, to: viewMenu)
        add(.zoomOut, to: viewMenu)
        add(.resetZoom, to: viewMenu)
        viewMenu.addItem(NSMenuItem.separator())
        add(.toggleDevTools, to: viewMenu)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 5. History Menu
        let historyMenuItem = NSMenuItem()
        let historyMenu = NSMenu(title: "History")
        add(.back(), to: historyMenu)
        add(.forward(), to: historyMenu)
        historyMenu.addItem(NSMenuItem.separator())
        add(.showHistory, to: historyMenu)
        historyMenuItem.submenu = historyMenu
        mainMenu.addItem(historyMenuItem)

        // 6. Tab Menu
        let tabMenuItem = NSMenuItem()
        let tabMenu = NSMenu(title: "Tab")
        add(.togglePinActiveTab, to: tabMenu)
        add(.resetPinnedTab, to: tabMenu)
        add(.clearTodayTabs, to: tabMenu)
        tabMenu.addItem(NSMenuItem.separator())
        add(.toggleMuteTab, to: tabMenu)
        tabMenu.addItem(NSMenuItem.separator())
        add(.selectPreviousSpace, to: tabMenu)
        add(.selectNextSpace, to: tabMenu)

        let switchSpaceItem = NSMenuItem(title: "Switch Space", action: nil, keyEquivalent: "")
        let switchSpaceMenu = NSMenu(title: "Switch Space")
        for index in 1...9 {
            add(.selectSpace(index), to: switchSpaceMenu)
        }
        switchSpaceItem.submenu = switchSpaceMenu
        tabMenu.addItem(switchSpaceItem)

        tabMenuItem.submenu = tabMenu
        mainMenu.addItem(tabMenuItem)

        // 7. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        let minItem = windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        minItem.keyEquivalentModifierMask = .command
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        add(.selectNextTab, to: windowMenu)
        addAlternate(
            .selectNextTab,
            keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            modifierMask: [.command, .option],
            to: windowMenu
        )
        add(.selectPreviousTab, to: windowMenu)
        addAlternate(
            .selectPreviousTab,
            keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!),
            modifierMask: [.command, .option],
            to: windowMenu
        )

        let selectTabItem = NSMenuItem(title: "Select Tab", action: nil, keyEquivalent: "")
        let selectTabMenu = NSMenu(title: "Select Tab")
        for index in 1...9 {
            add(.selectTab(index), to: selectTabMenu)
        }
        selectTabItem.submenu = selectTabMenu
        windowMenu.addItem(selectTabItem)

        windowMenu.addItem(NSMenuItem.separator())
        add(.showDownloads, to: windowMenu)
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
