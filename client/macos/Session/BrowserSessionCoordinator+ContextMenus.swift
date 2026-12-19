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
	var selectedMisspellingIndex: Int32?
	var selectedOpenInPeek = false
	var selectedOpenInSplit = false
	var speechAction: ((Int) -> Void)?

	@objc func handleAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedOpenInSplit = false
		selectedMisspellingIndex = nil
		selectedAction = ri_context_menu_action(rawValue: UInt32(sender.tag))
	}

	@objc func handlePeekLinkAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = true
		selectedOpenInSplit = false
		selectedMisspellingIndex = nil
		selectedAction = RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB
	}

	@objc func handleOpenLinkInSplitAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedOpenInSplit = true
		selectedMisspellingIndex = nil
		selectedAction = RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB
	}

	@objc func handleReplaceMisspellingAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedOpenInSplit = false
		selectedMisspellingIndex = Int32(sender.tag)
		selectedAction = RI_CONTEXT_ACTION_REPLACE_MISSPELLING
	}

	@objc func handleDynamicAction(_ sender: NSMenuItem) {
		selectedOpenInPeek = false
		selectedOpenInSplit = false
		selectedMisspellingIndex = nil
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

struct ResolvedContextMenuData {
	let x: Int32
	let y: Int32
	let flags: UInt64
	let linkURL: String
	let srcURL: String
	let selectionText: String
	let searchProviderName: String
	let dynamicItems: UnsafePointer<ri_context_menu_item>?
	let dynamicItemCount: Int
	let pageURL: String
	let frameURL: String
	let misspelledWord: String
	let dictionarySuggestions: [String]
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

	static func contextMenuDataHasField<T>(
		_ data: ri_context_menu_data,
		_ keyPath: KeyPath<ri_context_menu_data, T>,
		hasExtendedFields: Bool = true
	) -> Bool {
		guard hasExtendedFields,
		      let structSizeOffset = MemoryLayout<ri_context_menu_data>.offset(of: \.struct_size),
		      Int(data.struct_size) >= structSizeOffset + MemoryLayout<UInt32>.size,
		      let offset = MemoryLayout<ri_context_menu_data>.offset(of: keyPath) else {
			return false
		}
		return Int(data.struct_size) >= offset + MemoryLayout<T>.size
	}

	static func readContextMenuData(
		from pointer: UnsafePointer<ri_context_menu_data>,
		hasExtendedFields: Bool
	) -> ResolvedContextMenuData {
		let raw = UnsafeRawPointer(pointer)
		func load<T>(_ keyPath: KeyPath<ri_context_menu_data, T>) -> T {
			let offset = MemoryLayout<ri_context_menu_data>.offset(of: keyPath)!
			return raw.load(fromByteOffset: offset, as: T.self)
		}

		let x = load(\.x)
		let y = load(\.y)
		let flags = load(\.flags)
		let linkURL = load(\.link_url).map { String(cString: $0) } ?? ""
		let srcURL = load(\.src_url).map { String(cString: $0) } ?? ""
		let selectionText = load(\.selection_text).map { String(cString: $0) } ?? ""
		let providerName = load(\.search_provider_name).map { String(cString: $0) } ?? ""
		let dynamicItems = load(\.dynamic_items)
		let dynamicItemCount = load(\.dynamic_item_count)

		var pageURL = ""
		var frameURL = ""
		var misspelledWord = ""
		var dictionarySuggestions: [String] = []

		if hasExtendedFields {
			let structSize = Int(load(\.struct_size))
			let structSizeEnd = MemoryLayout<ri_context_menu_data>.offset(of: \.struct_size)! + MemoryLayout<UInt32>.size
			if structSize >= structSizeEnd {
				func hasField<T>(_ keyPath: KeyPath<ri_context_menu_data, T>) -> Bool {
					let offset = MemoryLayout<ri_context_menu_data>.offset(of: keyPath)!
					return structSize >= offset + MemoryLayout<T>.size
				}
				if hasField(\.page_url) {
					pageURL = load(\.page_url).map { String(cString: $0) } ?? ""
				}
				if hasField(\.frame_url) {
					frameURL = load(\.frame_url).map { String(cString: $0) } ?? ""
				}
				if hasField(\.misspelled_word) {
					misspelledWord = load(\.misspelled_word).map { String(cString: $0) } ?? ""
				}
				if hasField(\.dictionary_suggestions),
				   hasField(\.dictionary_suggestion_count),
				   let suggestionsPtr = load(\.dictionary_suggestions) {
					let count = load(\.dictionary_suggestion_count)
					if count > 0 {
						dictionarySuggestions.reserveCapacity(count)
						for index in 0..<count {
							if let rawWord = suggestionsPtr[index] {
								dictionarySuggestions.append(String(cString: rawWord))
							}
						}
					}
				}
			}
		}

		return ResolvedContextMenuData(
			x: x,
			y: y,
			flags: flags,
			linkURL: linkURL,
			srcURL: srcURL,
			selectionText: selectionText,
			searchProviderName: providerName,
			dynamicItems: dynamicItems,
			dynamicItemCount: dynamicItemCount,
			pageURL: pageURL,
			frameURL: frameURL,
			misspelledWord: misspelledWord,
			dictionarySuggestions: dictionarySuggestions
		)
	}

	func buildContextMenu(
		data: ri_context_menu_data,
		receiver: ContextMenuReceiver,
		tabHandle: ri_handle = 0
	) -> NSMenu {
		let hasExtended = sdkBridge.hasSavePageAPI
		return withUnsafePointer(to: data) { ptr in
			buildContextMenu(
				data: Self.readContextMenuData(from: ptr, hasExtendedFields: hasExtended),
				receiver: receiver,
				tabHandle: tabHandle
			)
		}
	}

	func buildContextMenu(
		data: ResolvedContextMenuData,
		receiver: ContextMenuReceiver,
		tabHandle: ri_handle = 0
	) -> NSMenu {
		let menu = NSMenu(title: "Context Menu")
		menu.autoenablesItems = false

		let linkURL = data.linkURL
		let srcURL = data.srcURL
		let selectionText = data.selectionText
		let providerName = data.searchProviderName
		let misspelledWord = data.misspelledWord
		let dictionarySuggestions = data.dictionarySuggestions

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
		let canSaveImage = flags & UInt64(RI_CONTEXT_FLAG_CAN_SAVE_IMAGE) != 0
		let canCopyImage = flags & UInt64(RI_CONTEXT_FLAG_CAN_COPY_IMAGE) != 0
		let canSaveLink = flags & UInt64(RI_CONTEXT_FLAG_CAN_SAVE_LINK) != 0
		let canSaveMedia = flags & UInt64(RI_CONTEXT_FLAG_CAN_SAVE_MEDIA) != 0
		let isMedia = flags & UInt64(RI_CONTEXT_FLAG_IS_MEDIA) != 0
		let mediaIsVideo = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_IS_VIDEO) != 0
		let mediaIsAudio = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_IS_AUDIO) != 0
		let mediaPaused = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_PAUSED) != 0
		let mediaMuted = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_MUTED) != 0
		let mediaLoop = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_LOOP) != 0
		let mediaControls = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_CONTROLS) != 0
		let mediaCanLoop = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_LOOP) != 0
		let mediaCanToggleControls = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_TOGGLE_CONTROLS) != 0
		let mediaCanPiP = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_CAN_PIP) != 0
		let mediaIsPiP = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_IS_PIP) != 0
		let mediaInError = flags & UInt64(RI_CONTEXT_FLAG_MEDIA_IN_ERROR) != 0
		let isSubframe = flags & UInt64(RI_CONTEXT_FLAG_IS_SUBFRAME) != 0
		let canViewSource = flags & UInt64(RI_CONTEXT_FLAG_CAN_VIEW_SOURCE) != 0
		let shortSelection = Self.truncatedSelectionTitle(selectionText)

		@discardableResult
		func addItem(
			title: String,
			action: ri_context_menu_action,
			enabled: Bool = true,
			checked: Bool = false
		) -> NSMenuItem {
			let item = NSMenuItem(title: title, action: #selector(ContextMenuReceiver.handleAction(_:)), keyEquivalent: "")
			item.target = receiver
			item.tag = Int(action.rawValue)
			item.isEnabled = enabled
			item.state = checked ? .on : .off
			menu.addItem(item)
			return item
		}

		if isEditable && !misspelledWord.isEmpty {
			if !dictionarySuggestions.isEmpty {
				for (index, suggestion) in dictionarySuggestions.enumerated() {
					let item = NSMenuItem(
						title: suggestion,
						action: #selector(ContextMenuReceiver.handleReplaceMisspellingAction(_:)),
						keyEquivalent: ""
					)
					item.target = receiver
					item.tag = index
					item.isEnabled = true
					item.representedObject = "replaceMisspelling"
					menu.addItem(item)
				}
			} else {
				let noGuesses = NSMenuItem(title: "No Guesses Found", action: nil, keyEquivalent: "")
				noGuesses.isEnabled = false
				menu.addItem(noGuesses)
			}
			menu.addItem(NSMenuItem.separator())
			addItem(title: "Add to Dictionary", action: RI_CONTEXT_ACTION_ADD_TO_DICTIONARY)
		}

		if canLookUp && !shortSelection.isEmpty {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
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
			let splitItem = NSMenuItem(
				title: "Open Link in Split View",
				action: #selector(ContextMenuReceiver.handleOpenLinkInSplitAction(_:)),
				keyEquivalent: ""
			)
			splitItem.target = receiver
			splitItem.tag = Int(RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB.rawValue)
			splitItem.representedObject = "openLinkInSplit"
			menu.addItem(splitItem)
			addItem(title: "Open Link", action: RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB)
			if canSaveLink {
				addItem(title: "Save Link As…", action: RI_CONTEXT_ACTION_SAVE_LINK_AS)
			}
			addItem(title: "Copy Link Address", action: RI_CONTEXT_ACTION_COPY_LINK_ADDRESS)
		}

		if isMedia {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			let mediaKindLabel = mediaIsAudio && !mediaIsVideo ? "Audio" : "Video"
			addItem(
				title: mediaPaused ? "Play" : "Pause",
				action: RI_CONTEXT_ACTION_MEDIA_PLAY_PAUSE,
				enabled: !mediaInError
			)
			addItem(
				title: mediaMuted ? "Unmute" : "Mute",
				action: RI_CONTEXT_ACTION_MEDIA_MUTE,
				enabled: !mediaInError
			)
			if mediaCanLoop {
				addItem(
					title: "Loop",
					action: RI_CONTEXT_ACTION_MEDIA_LOOP,
					enabled: !mediaInError,
					checked: mediaLoop
				)
			}
			if mediaCanToggleControls {
				addItem(
					title: mediaControls ? "Hide Controls" : "Show Controls",
					action: RI_CONTEXT_ACTION_MEDIA_CONTROLS,
					enabled: !mediaInError
				)
			}
			if mediaCanPiP {
				addItem(
					title: mediaIsPiP ? "Exit Picture in Picture" : "Picture in Picture",
					action: RI_CONTEXT_ACTION_MEDIA_TOGGLE_PIP,
					enabled: !mediaInError,
					checked: mediaIsPiP
				)
			}
			if !srcURL.isEmpty {
				menu.addItem(NSMenuItem.separator())
				addItem(
					title: "Open \(mediaKindLabel) in New Tab",
					action: RI_CONTEXT_ACTION_OPEN_MEDIA_NEW_TAB
				)
				if canSaveMedia {
					addItem(title: "Save \(mediaKindLabel) As…", action: RI_CONTEXT_ACTION_SAVE_MEDIA_AS)
				}
				addItem(
					title: "Copy \(mediaKindLabel) Address",
					action: RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS
				)
			}
		} else if !srcURL.isEmpty || canSaveImage || canCopyImage {
			if menu.numberOfItems > 0 { menu.addItem(NSMenuItem.separator()) }
			if canOpenImage && !srcURL.isEmpty {
				addItem(title: "Open Image in New Tab", action: RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB)
			}
			if canSaveImage {
				addItem(title: "Save Image As…", action: RI_CONTEXT_ACTION_SAVE_IMAGE_AS)
			}
			if canCopyImage {
				addItem(title: "Copy Image", action: RI_CONTEXT_ACTION_COPY_IMAGE)
			}
			if !srcURL.isEmpty {
				addItem(
					title: canOpenImage ? "Copy Image Address" : "Copy Media Address",
					action: RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS
				)
			}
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

		if isSubframe || canViewSource {
			menu.addItem(NSMenuItem.separator())
			if isSubframe {
				addItem(title: "Reload Frame", action: RI_CONTEXT_ACTION_RELOAD_FRAME)
				addItem(title: "View Frame Source", action: RI_CONTEXT_ACTION_VIEW_FRAME_SOURCE)
			}
			if canViewSource {
				addItem(title: "View Page Source", action: RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE)
			}
		}

		if let dynamicItems = data.dynamicItems, data.dynamicItemCount > 0 {
			menu.addItem(NSMenuItem.separator())
			populateDynamicItems(dynamicItems, count: data.dynamicItemCount, into: menu, receiver: receiver)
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
		guard let contextDataPtr = event.context_menu else {
			dismissContextMenuRequest(event.tab, requestID: event.request_id)
			return
		}
		guard isEligibleContextMenuTab(event.tab), window.isVisible, !isAnyOmnibarOpen else {
			dismissContextMenuRequest(event.tab, requestID: event.request_id)
			return
		}

		let tabHandle = event.tab
		let reqID = event.request_id
		let contextData = Self.readContextMenuData(
			from: contextDataPtr,
			hasExtendedFields: sdkBridge.hasSavePageAPI
		)
		let linkURL = contextData.linkURL
		let mediaURL = contextData.srcURL
		let pageURL = contextData.pageURL
		let frameURL = contextData.frameURL
		let selectionText = contextData.selectionText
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
		} else if let suggestionIndex = receiver.selectedMisspellingIndex {
			action = RI_CONTEXT_ACTION_REPLACE_MISSPELLING
			dynamicID = suggestionIndex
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
			pageURL: pageURL,
			frameURL: frameURL,
			selectionText: selectionText,
			openInPeek: receiver.selectedOpenInPeek,
			openInSplit: receiver.selectedOpenInSplit
		)
	}

	func executeContextMenuAction(
		tabHandle: ri_handle,
		requestID: UInt64,
		action: ri_context_menu_action,
		dynamicCommandID: Int32 = 0,
		linkURL: String = "",
		mediaURL: String = "",
		pageURL: String = "",
		frameURL: String = "",
		selectionText: String = "",
		openInPeek: Bool = false,
		openInSplit: Bool = false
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
			case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB, RI_CONTEXT_ACTION_OPEN_MEDIA_NEW_TAB:
				url = mediaURL
				title = mediaURL
			case RI_CONTEXT_ACTION_VIEW_FRAME_SOURCE:
				let source = frameURL.isEmpty ? "" : "view-source:\(frameURL)"
				url = source
				title = source.isEmpty ? "Frame Source" : source
			case RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE:
				let source = pageURL.isEmpty ? "" : "view-source:\(pageURL)"
				url = source
				title = source.isEmpty ? "Page Source" : source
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
				} else if openInSplit && action == RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB {
					if !adoptTabIntoSplitView(
						handle: outTab,
						profileID: profileID,
						sourceItem: sourceItem,
						url: url,
						title: title
					) {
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
