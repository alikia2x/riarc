import AppKit
import AVFoundation

struct ActiveContextMenu {
	let tab: ri_handle
	let requestID: UInt64
	weak var menu: NSMenu?
}

final class ContextMenuReceiver: NSObject {
	var selectedAction: ri_context_menu_action = RI_CONTEXT_ACTION_NONE
	var selectedDynamicCommandID: Int32?
	var selectedOpenInPeek = false
	var speechAction: ((Int) -> Void)?

	@objc func handleAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedAction = ri_context_menu_action(rawValue: UInt32(sender.tag))
	}

	@objc func handlePeekLinkAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = true
		selectedAction = RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB
	}

	@objc func handleDynamicAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedDynamicCommandID = Int32(sender.tag)
	}

	@objc func handleSpeechAction(_ sender: NSMenuItem) {
		speechAction?(sender.tag)
	}
}

final class ContextSpeechController {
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

extension BrowserSessionCoordinator {
	// MARK: - Context Menus

	static func truncatedSelectionTitle(_ text: String, maxLength: Int = 25) -> String {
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

	func navigationCapabilities(forContextMenuTab tabHandle: ri_handle) -> (canGoBack: Bool, canGoForward: Bool) {
		if tabHandle != 0 {
			if let peek = state.activePeek, peek.handle == tabHandle {
				return (peek.canGoBack, peek.canGoForward)
			}
			if let runtime = state.tabRuntime.runtime(forHandle: tabHandle) {
				return (runtime.canGoBack, runtime.canGoForward)
			}
		}
		if let activeItem = state.activeItem,
		   let runtime = state.tabRuntime.runtime(forItemID: activeItem.id) {
			return (runtime.canGoBack, runtime.canGoForward)
		}
		return (false, false)
	}

	func buildContextMenu(
		data: ri_context_menu_data,
		receiver: ContextMenuReceiver,
		tabHandle: ri_handle = 0
	) -> NSMenu {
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
			let peekItem = NSMenuItem(
				title: "Peek Link",
				action: #selector(ContextMenuReceiver.handlePeekLinkAction(_:)),
				keyEquivalent: ""
			)
			peekItem.target = receiver
			peekItem.tag = Int(RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB.rawValue)
			peekItem.representedObject = "peekLink"
			menu.addItem(peekItem)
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
				let engine = preferences.usesCustomSearchURLRouting
					? preferences.activeSearchEngineDisplayName
					: (providerName.isEmpty ? "Web" : providerName)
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
			let navCaps = navigationCapabilities(forContextMenuTab: tabHandle)
			addItem(title: "Back", action: RI_CONTEXT_ACTION_BACK, enabled: navCaps.canGoBack)
			addItem(title: "Forward", action: RI_CONTEXT_ACTION_FORWARD, enabled: navCaps.canGoForward)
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

	private func dismissContextMenuRequest(_ tabHandle: ri_handle, requestID: UInt64) {
		guard hasAPIField(\.tab_context_menu_dismiss) else { return }
		_ = api.pointee.tab_context_menu_dismiss?(tabHandle, requestID)
	}

	func cancelContextMenu() {
		guard let active = activeContextMenu else { return }
		activeContextMenu = nil
		active.menu?.cancelTracking()
		dismissContextMenuRequest(active.tab, requestID: active.requestID)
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

	func isEligibleContextMenuTab(_ tabHandle: ri_handle) -> Bool {
		guard tabHandle != 0 else { return false }
		return tabHandle == state.activePeekTabHandle
			|| tabHandle == state.activeAttachedHandle
			|| state.tabRuntime.isAttached(tabHandle)
	}

	func contextMenuAnchorHostView(for tabHandle: ri_handle) -> NSView {
		if tabHandle != 0 && tabHandle == state.activePeekTabHandle {
			return layout.stage.peekHostView
		}
		if let itemID = state.tabRuntime.itemID(forHandle: tabHandle) {
			return layout.stage.webHostView(for: itemID)
		}
		return layout.stage.webHostView
	}

	func contextMenuAnchorViewportView(for tabHandle: ri_handle) -> NSView {
		let anchorHostView = contextMenuAnchorHostView(for: tabHandle)
		if let stageHost = anchorHostView as? StageWebHostView {
			return stageHost.activePageViewportView
		}
		return anchorHostView.subviews.last(where: { !$0.isHidden })
			?? anchorHostView.subviews.first
			?? anchorHostView
	}

	func contextMenuAnchorWindowPoint(
		for tabHandle: ri_handle,
		x: CGFloat,
		y: CGFloat
	) -> (viewportView: NSView, windowPoint: NSPoint) {
		let viewportView = contextMenuAnchorViewportView(for: tabHandle)
		let localPoint = viewportView.isFlipped
			? NSPoint(x: x, y: y)
			: NSPoint(x: x, y: viewportView.bounds.height - y)
		return (viewportView, viewportView.convert(localPoint, to: nil))
	}

	func handleContextMenu(event: ri_event) {
		guard let contextData = event.context_menu?.pointee else {
			dismissContextMenuRequest(event.tab, requestID: event.request_id)
			return
		}
		guard isEligibleContextMenuTab(event.tab), window.isVisible, !isAnyOmnibarOpen else {
			dismissContextMenuRequest(event.tab, requestID: event.request_id)
			return
		}

		let tabHandle = event.tab
		let reqID = event.request_id
		let linkURL = contextData.link_url.map { String(cString: $0) } ?? ""
		let mediaURL = contextData.src_url.map { String(cString: $0) } ?? ""
		let selectionText = contextData.selection_text.map { String(cString: $0) } ?? ""
		let receiver = ContextMenuReceiver()
		let menu = buildContextMenu(data: contextData, receiver: receiver, tabHandle: tabHandle)

		let anchor = contextMenuAnchorWindowPoint(
			for: tabHandle,
			x: CGFloat(contextData.x),
			y: CGFloat(contextData.y)
		)
		let viewportView = anchor.viewportView
		let windowPoint = anchor.windowPoint

		cancelContextMenu()
		activeContextMenu = ActiveContextMenu(tab: tabHandle, requestID: reqID, menu: menu)

		let targetView: NSView
		if let responderView = window.firstResponder as? NSView, responderView.isDescendant(of: viewportView) {
			targetView = responderView
		} else {
			targetView = viewportView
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
			dismissContextMenuRequest(tabHandle, requestID: reqID)
			return
		}

		executeContextMenuAction(
			tabHandle: tabHandle,
			requestID: reqID,
			action: action,
			dynamicCommandID: dynamicID,
			linkURL: linkURL,
			mediaURL: mediaURL,
			selectionText: selectionText,
			openInPeek: receiver.selectedOpenInPeek
		)
	}

	func executeContextMenuAction(
		tabHandle: ri_handle,
		requestID: UInt64,
		action: ri_context_menu_action,
		dynamicCommandID: Int32 = 0,
		linkURL: String = "",
		mediaURL: String = "",
		selectionText: String = "",
		openInPeek: Bool = false
	) {
		if action == RI_CONTEXT_ACTION_SEARCH_WEB,
		   preferences.usesCustomSearchURLRouting,
		   let searchURL = preferences.searchURL(for: selectionText) {
			dismissContextMenuRequest(tabHandle, requestID: requestID)
			let sourceItem = state.item(forHandle: tabHandle)
			let profileID = sourceItem?.profileID
				?? (tabHandle == state.activePeekTabHandle ? state.activePeek?.profileID : nil)
				?? state.activeSpace?.profileID
			if let profileID,
			   state.isProfileReady(profileID),
			   let profileHandle = state.profileRuntime.handle(forProfileID: profileID) {
				var outTab: ri_handle = 0
				let status = searchURL.withCString { api.pointee.tab_create?(profileHandle, $0, &outTab) ?? RI_FAILED }
				report(status, operation: "search selected text in new tab")
				if status == RI_OK, outTab != 0 {
					_ = insertTodayTab(
						handle: outTab,
						profileID: profileID,
						sourceItem: sourceItem,
						url: searchURL,
						title: Self.truncatedSelectionTitle(selectionText),
						insertAtTopByDefault: false,
						inBackground: false
					)
				}
			}
			return
		}

		var outTab: ri_handle = 0
		let status: ri_status
		if hasAPIField(\.tab_context_menu_execute), let execute = api.pointee.tab_context_menu_execute {
			status = execute(tabHandle, requestID, action, dynamicCommandID, &outTab)
		} else {
			status = RI_UNSUPPORTED
		}
		if status != RI_CANCELLED { report(status, operation: "execute context menu action") }
		if status == RI_OK && action == RI_CONTEXT_ACTION_INSPECT {
			state.tabRuntime.setLegacyDevToolsOpen(true, forHandle: tabHandle)
		}
		if status == RI_OK && outTab != 0 && outTab != tabHandle {
			let url: String
			let title: String
			switch action {
			case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB:
				url = mediaURL
				title = mediaURL
			case RI_CONTEXT_ACTION_SEARCH_WEB, RI_CONTEXT_ACTION_DYNAMIC:
				url = ""
				title = Self.truncatedSelectionTitle(selectionText)
			default:
				url = linkURL
				title = linkURL
			}
			let sourceItem = state.item(forHandle: tabHandle)
			let profileID = sourceItem?.profileID
				?? (tabHandle == state.activePeekTabHandle ? state.activePeek?.profileID : nil)
				?? state.activeSpace?.profileID
			if let profileID {
				if openInPeek && action == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB {
					presentPeek(
						handle: outTab,
						profileID: profileID,
						sourceItemID: sourceItem?.id,
						url: url,
						title: title
					)
				} else {
					_ = insertTodayTab(
						handle: outTab,
						profileID: profileID,
						sourceItem: sourceItem,
						url: url,
						title: title,
						insertAtTopByDefault: true,
						inBackground: false
					)
				}
			} else {
				closeUncommittedHandle(outTab, operation: "close context menu tab with unknown profile")
			}
		}
	}
}
