import AppKit
import Foundation

enum Phase3AEngineAndPartitionerTests {
	static func runAll() {
		testStrictFIFODrainAndMutationScopeReentrancyIncludingImportCallback()
		testRecursiveDeepCopySurvivesStackBufferZeroingAndStructSizeValidation()
		testPostDrainAsyncModalDispatchNeverHoldsIsDraining()
		testTeardownClosesQueuedPopupsAndCancelsAllPendingRequests()
		testWindowTabPartitionerInvariants()
		testAppCoreCoordinatorIntegrationAcrossProfileSwitch()
	}

	// MARK: - 1. Strict FIFO Drain & Re-Entrancy (Including ri_import_callback)

	private static func testStrictFIFODrainAndMutationScopeReentrancyIncludingImportCallback() {
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities | EngineCapabilities.browserImport
		)

		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			precondition(gateway.installEventCallback() == RI_OK)

			var deliveryLog: [String] = []
			var didTriggerReentrancy = false
			var drainImportRef: TestSDKHost.PendingImportCallback?

			gateway.eventHandler = { event in
				deliveryLog.append("event:\(event.text ?? "")")
				// While draining first event, emit a second event AND fire a synchronous
				// `ri_import_callback` — both must queue FIFO behind the active drain step.
				if event.text == "first", !didTriggerReentrancy {
					didTriggerReentrancy = true
					precondition(gateway.isDrainingEvents, "isDrainingEvents must be true inside event handler")
					host.emit(RI_TITLE_CHANGED, profile: 1, tab: 10, text: "reentrant-during-drain")
					if let pending = drainImportRef {
						var res = ri_import_result()
						res.struct_size = UInt32(MemoryLayout<ri_import_result>.size)
						res.profile = pending.profile
						res.request_id = pending.requestID
						res.status = RI_CANCELLED
						withUnsafePointer(to: &res) { ptr in
							pending.callback(pending.context, ptr)
						}
					}
					deliveryLog.append("event:first-end")
				}
			}

			var importDuringMutationCompleted = false
			let statusMut = gateway.sdkBridge.importHistory(
				profile: 1,
				requestID: 43,
				entries: [ImportedHistoryEntry(url: "https://two.example", title: "Two", visitTimeUS: 200)]
			) { result in
				precondition(gateway.mutationDepth == 0, "import callback must not re-enter mid-mutation")
				importDuringMutationCompleted = true
				deliveryLog.append("import-mut:\(result.requestID):\(result.status.rawValue)")
			}
			precondition(statusMut == RI_OK && host.pendingImportCallbacks.count == 1)
			let mutationImport = host.pendingImportCallbacks[0]

			let statusDrain = gateway.sdkBridge.importHistory(
				profile: 1,
				requestID: 44,
				entries: [ImportedHistoryEntry(url: "https://three.example", title: "Three", visitTimeUS: 300)]
			) { result in
				deliveryLog.append("import-drain:\(result.requestID):\(result.status.rawValue)")
			}
			precondition(statusDrain == RI_OK && host.pendingImportCallbacks.count == 2)
			drainImportRef = host.pendingImportCallbacks[1]

			gateway.withMutationScope {
				precondition(gateway.mutationDepth == 1)
				host.emit(RI_TITLE_CHANGED, profile: 1, tab: 10, text: "first")
				// Simulate synchronous `profile_close` -> `DeliverCancelledImports` mid-mutation.
				var res = ri_import_result()
				res.struct_size = UInt32(MemoryLayout<ri_import_result>.size)
				res.profile = mutationImport.profile
				res.request_id = mutationImport.requestID
				res.status = RI_CANCELLED
				withUnsafePointer(to: &res) { ptr in
					mutationImport.callback(mutationImport.context, ptr)
				}
				host.emit(RI_TITLE_CHANGED, profile: 1, tab: 10, text: "second")
				precondition(deliveryLog.isEmpty, "nothing may deliver while mutationDepth > 0")
				precondition(!importDuringMutationCompleted, "import callback must queue while mutationDepth > 0")
			}

			precondition(gateway.mutationDepth == 0 && !gateway.isDrainingEvents)
			precondition(importDuringMutationCompleted)
			precondition(
				deliveryLog == [
					"event:first",
					"event:first-end",
					"import-mut:43:\(RI_CANCELLED.rawValue)",
					"event:second",
					"event:reentrant-during-drain",
					"import-drain:44:\(RI_CANCELLED.rawValue)"
				],
				"Unexpected FIFO order: \(deliveryLog)"
			)
		}
	}

	// MARK: - 2. Recursive Deep-Copy Safety & struct_size Validation

	private static func testRecursiveDeepCopySurvivesStackBufferZeroingAndStructSizeValidation() {
		let host = TestSDKHost(
			capabilities: TestSDKHost.defaultCapabilities
				| EngineCapabilities.savePage
				| EngineCapabilities.extensions
				| EngineCapabilities.httpAuth
				| EngineCapabilities.jsDialogs
				| EngineCapabilities.passwordPrompts
				| EngineCapabilities.autofillPrompts
		)

		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			precondition(gateway.installEventCallback() == RI_OK)

			var delivered: [EngineEvent] = []
			gateway.eventHandler = { delivered.append($0) }

			// Queue inside mutation scope so stack C buffers are wiped BEFORE the event is even delivered!
			gateway.withMutationScope {
				// 2a. Context menu with nested dynamic_items tree + icon_png + dictionary_suggestions
				var linkBuf = Array("https://link.example/page".utf8CString)
				var pageBuf = Array("https://page.example/root".utf8CString)
				var misspelledBuf = Array("helo".utf8CString)
				var sugg0Buf = Array("hello".utf8CString)
				var sugg1Buf = Array("help".utf8CString)
				var childLabelBuf = Array("Nested Action".utf8CString)
				var parentLabelBuf = Array("Extension Submenu".utf8CString)
				var iconBytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

				linkBuf.withUnsafeMutableBufferPointer { linkPtr in
					pageBuf.withUnsafeMutableBufferPointer { pagePtr in
						misspelledBuf.withUnsafeMutableBufferPointer { missPtr in
							sugg0Buf.withUnsafeMutableBufferPointer { s0 in
								sugg1Buf.withUnsafeMutableBufferPointer { s1 in
									childLabelBuf.withUnsafeMutableBufferPointer { cLbl in
										parentLabelBuf.withUnsafeMutableBufferPointer { pLbl in
											iconBytes.withUnsafeMutableBufferPointer { iconPtr in
												let suggestions: [UnsafePointer<CChar>?] = [
													UnsafePointer(s0.baseAddress),
													UnsafePointer(s1.baseAddress)
												]
												var childItem = ri_context_menu_item()
												childItem.command_id = 77
												childItem.type = RI_CONTEXT_ITEM_CHECK
												childItem.label = UnsafePointer(cLbl.baseAddress)
												childItem.enabled = 1
												childItem.checked = 1
												childItem.icon_png = UnsafePointer(iconPtr.baseAddress)
												childItem.icon_png_size = iconPtr.count

												withUnsafePointer(to: &childItem) { childPtr in
													var parentItem = ri_context_menu_item()
													parentItem.command_id = 0
													parentItem.type = RI_CONTEXT_ITEM_SUBMENU
													parentItem.label = UnsafePointer(pLbl.baseAddress)
													parentItem.enabled = 1
													parentItem.children = childPtr
													parentItem.child_count = 1

													withUnsafePointer(to: &parentItem) { parentPtr in
														suggestions.withUnsafeBufferPointer { suggPtr in
															var cm = ri_context_menu_data()
															cm.struct_size = UInt32(MemoryLayout<ri_context_menu_data>.size)
															cm.x = 40
															cm.y = 80
															cm.link_url = UnsafePointer(linkPtr.baseAddress)
															cm.dynamic_items = parentPtr
															cm.dynamic_item_count = 1
															cm.page_url = UnsafePointer(pagePtr.baseAddress)
															cm.misspelled_word = UnsafePointer(missPtr.baseAddress)
															cm.dictionary_suggestions = suggPtr.baseAddress
															cm.dictionary_suggestion_count = suggPtr.count

															withUnsafePointer(to: &cm) { cmPtr in
																host.emitEvent { ev in
																	ev.type = RI_CONTEXT_MENU_REQUESTED
																	ev.profile = 1
																	ev.tab = 2
																	ev.request_id = 900
																	ev.context_menu = cmPtr
																}
															}
														}
													}
												}
											}
										}
									}
								}
							}
						}
					}
				}
				// Wipe every C buffer immediately after callback returns!
				for i in linkBuf.indices { linkBuf[i] = 0 }
				for i in pageBuf.indices { pageBuf[i] = 0 }
				for i in misspelledBuf.indices { misspelledBuf[i] = 0 }
				for i in sugg0Buf.indices { sugg0Buf[i] = 0 }
				for i in sugg1Buf.indices { sugg1Buf[i] = 0 }
				for i in childLabelBuf.indices { childLabelBuf[i] = 0 }
				for i in parentLabelBuf.indices { parentLabelBuf[i] = 0 }
				for i in iconBytes.indices { iconBytes[i] = 0xAA }

				// 2b. Extension prompt permission_warnings + icon_png, favicon_png, auth, js, password, autofill
				var warnBuf = Array("Read your browsing history".utf8CString)
				var extIDBuf = Array("abcdefghijklmnopabcdefghijklmnop".utf8CString)
				var favBytes: [UInt8] = [1, 2, 3, 4, 5]
				var realmBuf = Array("Corp Proxy".utf8CString)
				var hostBuf = Array("proxy.corp.local".utf8CString)
				var msgBuf = Array("Proceed with action?".utf8CString)
				var userBuf = Array("alice@example.com".utf8CString)
				var streetBuf = Array("123 Market St".utf8CString)

				warnBuf.withUnsafeMutableBufferPointer { wPtr in
					extIDBuf.withUnsafeMutableBufferPointer { ePtr in
						favBytes.withUnsafeMutableBufferPointer { fPtr in
							let warnings: [UnsafePointer<CChar>?] = [UnsafePointer(wPtr.baseAddress)]
							warnings.withUnsafeBufferPointer { arrPtr in
								var prompt = ri_extension_prompt_data()
								prompt.struct_size = UInt32(MemoryLayout<ri_extension_prompt_data>.size)
								prompt.kind = RI_EXTENSION_PROMPT_INSTALL
								prompt.extension_id = UnsafePointer(ePtr.baseAddress)
								prompt.permission_warnings = arrPtr.baseAddress
								prompt.permission_warning_count = arrPtr.count
								prompt.icon_png = UnsafePointer(fPtr.baseAddress)
								prompt.icon_png_size = fPtr.count
								withUnsafePointer(to: &prompt) { pPtr in
									host.emitEvent { ev in
										ev.type = RI_EXTENSION_PROMPT_REQUESTED
										ev.profile = 1
										ev.request_id = 901
										ev.extension_prompt = pPtr
									}
								}
							}
							host.emitEvent { ev in
								ev.type = RI_FAVICON_CHANGED
								ev.profile = 1
								ev.tab = 2
								ev.favicon_png = UnsafePointer(fPtr.baseAddress)
								ev.favicon_png_size = fPtr.count
							}
						}
					}
				}
				realmBuf.withUnsafeMutableBufferPointer { rPtr in
					hostBuf.withUnsafeMutableBufferPointer { hPtr in
						var auth = ri_auth_challenge_data()
						auth.struct_size = UInt32(MemoryLayout<ri_auth_challenge_data>.size)
						auth.host = UnsafePointer(hPtr.baseAddress)
						auth.realm = UnsafePointer(rPtr.baseAddress)
						auth.port = 8080
						auth.is_proxy = 1
						withUnsafePointer(to: &auth) { aPtr in
							host.emitEvent { ev in
								ev.type = RI_AUTH_REQUESTED
								ev.profile = 1
								ev.tab = 2
								ev.request_id = 902
								ev.auth_challenge = aPtr
							}
						}
					}
				}
				msgBuf.withUnsafeMutableBufferPointer { mPtr in
					var js = ri_js_dialog_data()
					js.struct_size = UInt32(MemoryLayout<ri_js_dialog_data>.size)
					js.type = RI_JS_DIALOG_CONFIRM
					js.message = UnsafePointer(mPtr.baseAddress)
					withUnsafePointer(to: &js) { jPtr in
						host.emitEvent { ev in
							ev.type = RI_JS_DIALOG_REQUESTED
							ev.profile = 1
							ev.tab = 2
							ev.request_id = 903
							ev.js_dialog = jPtr
						}
					}
				}
				userBuf.withUnsafeMutableBufferPointer { uPtr in
					var pw = ri_password_prompt_data()
					pw.struct_size = UInt32(MemoryLayout<ri_password_prompt_data>.size)
					pw.kind = RI_PASSWORD_PROMPT_SAVE
					pw.username = UnsafePointer(uPtr.baseAddress)
					pw.password_length = 12
					withUnsafePointer(to: &pw) { pwPtr in
						host.emitEvent { ev in
							ev.type = RI_PASSWORD_PROMPT_REQUESTED
							ev.profile = 1
							ev.tab = 2
							ev.request_id = 904
							ev.password_prompt = pwPtr
						}
					}
				}
				streetBuf.withUnsafeMutableBufferPointer { stPtr in
					var af = ri_autofill_prompt_data()
					af.struct_size = UInt32(MemoryLayout<ri_autofill_prompt_data>.size)
					af.kind = RI_AUTOFILL_PROMPT_SAVE_ADDRESS
					af.street_address = UnsafePointer(stPtr.baseAddress)
					withUnsafePointer(to: &af) { afPtr in
						host.emitEvent { ev in
							ev.type = RI_AUTOFILL_PROMPT_REQUESTED
							ev.profile = 1
							ev.tab = 2
							ev.request_id = 905
							ev.autofill_prompt = afPtr
						}
					}
				}
				// Truncated ri_event.struct_size must be safely dropped.
				host.emitEvent { ev in
					ev.struct_size = 8
					ev.type = RI_TITLE_CHANGED
				}
				// Truncated sub-struct struct_size must produce nil payload instead of out-of-bounds read.
				var truncatedAuth = ri_auth_challenge_data()
				truncatedAuth.struct_size = 4
				withUnsafePointer(to: &truncatedAuth) { tPtr in
					host.emitEvent { ev in
						ev.type = RI_AUTH_REQUESTED
						ev.request_id = 906
						ev.auth_challenge = tPtr
					}
				}

				for i in warnBuf.indices { warnBuf[i] = 0 }
				for i in extIDBuf.indices { extIDBuf[i] = 0 }
				for i in favBytes.indices { favBytes[i] = 0xFF }
				for i in realmBuf.indices { realmBuf[i] = 0 }
				for i in hostBuf.indices { hostBuf[i] = 0 }
				for i in msgBuf.indices { msgBuf[i] = 0 }
				for i in userBuf.indices { userBuf[i] = 0 }
				for i in streetBuf.indices { streetBuf[i] = 0 }
			}

			precondition(delivered.count == 8, "Expected 7 valid events + 1 event with nil truncated sub-struct; got \(delivered.count)")

			let cm = delivered[0].contextMenu!
			precondition(cm.linkURL == "https://link.example/page")
			precondition(cm.pageURL == "https://page.example/root")
			precondition(cm.misspelledWord == "helo")
			precondition(cm.dictionarySuggestions == ["hello", "help"])
			precondition(cm.dynamicItems.count == 1)
			precondition(cm.dynamicItems[0].label == "Extension Submenu")
			precondition(cm.dynamicItems[0].children.count == 1)
			let child = cm.dynamicItems[0].children[0]
			precondition(child.commandID == 77 && child.label == "Nested Action" && child.checked)
			precondition(child.iconPNGData == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))

			let extPrompt = delivered[1].extensionPrompt!
			precondition(extPrompt.extensionID == "abcdefghijklmnopabcdefghijklmnop")
			precondition(extPrompt.permissionWarnings == ["Read your browsing history"])
			precondition(extPrompt.iconPNGData == Data([1, 2, 3, 4, 5]))

			precondition(delivered[2].faviconPNG == Data([1, 2, 3, 4, 5]))

			let auth = delivered[3].authChallenge!
			precondition(auth.host == "proxy.corp.local" && auth.realm == "Corp Proxy" && auth.port == 8080 && auth.isProxy)

			let js = delivered[4].jsDialog!
			precondition(js.type == .confirm && js.message == "Proceed with action?")

			let pw = delivered[5].passwordPrompt!
			precondition(pw.username == "alice@example.com" && pw.passwordLength == 12)

			let af = delivered[6].autofillPrompt!
			precondition(af.streetAddress == "123 Market St")

			precondition(delivered[7].requestID == 906 && delivered[7].authChallenge == nil,
			             "Undersized sub-struct must safely decode as nil")
		}
	}

	// MARK: - 3. Post-Drain Async Modal Dispatch (isDraining == false)

	private static func testPostDrainAsyncModalDispatchNeverHoldsIsDraining() {
		let host = TestSDKHost()
		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			precondition(gateway.installEventCallback() == RI_OK)

			var modalRan = false
			var drainingDuringModal: Bool?
			var eventDeliveredInsideModal = false

			gateway.eventHandler = { event in
				if event.type == RI_CONTEXT_MENU_REQUESTED {
					precondition(gateway.isDrainingEvents, "isDrainingEvents should be true during event dispatch")
					gateway.enqueuePostDrainModal {
						modalRan = true
						drainingDuringModal = gateway.isDrainingEvents
						// While modal tracking loop is active, incoming lifecycle events MUST drain immediately.
						host.emit(RI_NAVIGATION_STARTED, profile: 1, tab: 10, url: "https://cancel.example/")
					}
				} else if event.type == RI_NAVIGATION_STARTED {
					eventDeliveredInsideModal = true
				}
			}

			host.emit(RI_CONTEXT_MENU_REQUESTED, profile: 1, tab: 10, requestID: 55)
			precondition(!modalRan, "Post-drain modal must not run synchronously inside drain()")
			precondition(!gateway.isDrainingEvents)

			let deadline = Date(timeIntervalSinceNow: 1.0)
			while !modalRan && Date() < deadline {
				RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
			}

			precondition(modalRan, "Post-drain modal must execute on DispatchQueue.main.async")
			precondition(drainingDuringModal == false, "isDrainingEvents MUST be false when modal block runs")
			precondition(eventDeliveredInsideModal, "Events emitted during modal runloop must drain without starvation")
		}
	}

	// MARK: - 4. Teardown Cleanup of Queued Popups & Request IDs

	private static func testTeardownClosesQueuedPopupsAndCancelsAllPendingRequests() {
		let host = TestSDKHost()

		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			precondition(gateway.installEventCallback() == RI_OK)

			var p1: ri_handle = 0
			var p2: ri_handle = 0
			precondition(api.pointee.profile_open?("p1", &p1) == RI_OK)
			precondition(api.pointee.profile_open?("p2", &p2) == RI_OK)

			var deliveredAfterDiscard: [ri_event_type] = []
			gateway.eventHandler = { deliveredAfterDiscard.append($0.type) }

			// 4a. discardPendingEvents(forProfile: p1) must close p1's queued popup and cancel/deny p1's requests,
			// while preserving p2's queued events!
			gateway.beginMutation()
			let popupP1 = host.emitPopupCreated(profile: p1, url: "https://p1.example/popup")
			host.emit(RI_NAVIGATION_POLICY_REQUESTED, profile: p1, tab: 1, requestID: 101)
			host.emit(RI_JS_DIALOG_REQUESTED, profile: p1, tab: 1, requestID: 102)
			host.emit(RI_AUTH_REQUESTED, profile: p1, tab: 1, requestID: 103)
			host.emit(RI_PERMISSION_REQUESTED, profile: p1, tab: 1, requestID: 104)
			host.emit(RI_EXTENSION_PROMPT_REQUESTED, profile: p1, tab: 1, requestID: 105)
			host.emit(RI_TITLE_CHANGED, profile: p2, tab: 2, text: "surviving-p2")

			gateway.discardPendingEvents(forProfile: p1)
			precondition(host.closedTabs == [popupP1], "discardPendingEvents must close unconsumed RI_POPUP_CREATED tab")
			precondition(host.navigationPolicyResponses == [TestSDKHost.NavigationPolicyResponse(requestID: 101, decision: RI_NAV_DECISION_CANCEL)])
			precondition(host.jsDialogResponses == [TestSDKHost.JsDialogResponse(requestID: 102, accept: false, promptText: nil)])
			precondition(host.authResponses == [TestSDKHost.AuthResponse(requestID: 103, accept: false, username: nil)])
			precondition(host.permissionResponses == [TestSDKHost.PermissionResponse(requestID: 104, decision: RI_PERMISSION_DENY)])
			precondition(host.extensionPromptResponses == [TestSDKHost.ExtensionPromptResponse(requestID: 105, decision: RI_EXTENSION_PROMPT_CANCEL)])
			gateway.endMutation()

			precondition(deliveredAfterDiscard == [RI_TITLE_CHANGED], "Only p2's event should drain after discarding p1")

			// 4b. Full gateway.invalidate() must clean up all queued events across every profile.
			gateway.beginMutation()
			let popupP2 = host.emitPopupCreated(profile: p2, url: "https://p2.example/popup")
			host.emit(RI_NAVIGATION_POLICY_REQUESTED, profile: p2, tab: 2, requestID: 201)
			host.emit(RI_JS_DIALOG_REQUESTED, profile: p2, tab: 2, requestID: 202)
			host.emit(RI_AUTH_REQUESTED, profile: p2, tab: 2, requestID: 203)
			host.emit(RI_PERMISSION_REQUESTED, profile: p2, tab: 2, requestID: 204)
			host.emit(RI_EXTENSION_PROMPT_REQUESTED, profile: p2, tab: 2, requestID: 205)

			gateway.invalidate()
			gateway.endMutation()

			precondition(host.closedTabs == [popupP1, popupP2])
			precondition(host.navigationPolicyResponses.map(\.requestID) == [101, 201])
			precondition(host.jsDialogResponses.map(\.requestID) == [102, 202])
			precondition(host.authResponses.map(\.requestID) == [103, 203])
			precondition(host.permissionResponses.map(\.requestID) == [104, 204])
			precondition(host.extensionPromptResponses.map(\.requestID) == [105, 205])
		}
	}

	// MARK: - 5. WindowTabPartitioner Invariants

	private static func testWindowTabPartitionerInvariants() {
		let host = TestSDKHost()
		host.withAPI { api in
			let gateway = EngineGateway(api: api)
			defer { gateway.invalidate() }
			let partitioner = WindowTabPartitioner(gateway: gateway)

			var p1Handle: ri_handle = 0
			var p2Handle: ri_handle = 0
			precondition(api.pointee.profile_open?("personal", &p1Handle) == RI_OK)
			precondition(api.pointee.profile_open?("work", &p2Handle) == RI_OK)

			let p1ID = UUID()
			let p2ID = UUID()
			let winA = WindowID()
			let winB = WindowID()
			let nsWinA = HeadlessTestWindow(
				contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
				styleMask: [.titled],
				backing: .buffered,
				defer: false
			)
			let nsWinB = HeadlessTestWindow(
				contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
				styleMask: [.titled],
				backing: .buffered,
				defer: false
			)

			// Register Window A and Window B in Profile P1.
			let bindA = partitioner.bindWindow(winA, toProfile: p1ID, profileHandle: p1Handle, nativeWindow: nsWinA)
			let bindB = partitioner.bindWindow(winB, toProfile: p1ID, profileHandle: p1Handle, nativeWindow: nsWinB)
			let whA = bindA.handle!
			let whB = bindB.handle!
			precondition(partitioner.registeredHostCount(for: winA) == 1)
			precondition(partitioner.registeredHostCount(for: winB) == 1)

			// 5a. Single active host per profile: activating winB must call set_active(whA, 0) BEFORE set_active(whB, 1).
			host.resetRecordedCalls()
			_ = partitioner.setActiveWindow(winB, forProfile: p1ID)
			precondition(
				host.windowActiveCalls == [
					TestSDKHost.WindowActiveCall(window: whA, active: false),
					TestSDKHost.WindowActiveCall(window: whB, active: true)
				],
				"Other hosts in profile P1 must be deactivated before activating target host: \(host.windowActiveCalls)"
			)

			// 5b. Destination-first window_sync_tabs (explicit syncTransfer AND syncProfilePartition).
			_ = partitioner.syncTabs(for: winA, profileID: p1ID, tabs: [1001, 1002], activeTab: 1001)
			_ = partitioner.syncTabs(for: winB, profileID: p1ID, tabs: [1003], activeTab: 1003)

			host.resetRecordedCalls()
			_ = partitioner.syncTransfer(
				profileID: p1ID,
				destinationWindowID: winB,
				destinationTabs: [1003, 1002],
				destinationActiveTab: 1002,
				sourceWindowID: winA,
				sourceTabs: [1001],
				sourceActiveTab: 1001
			)
			precondition(host.windowSyncCalls.count == 2)
			precondition(host.windowSyncCalls[0].window == whB && host.windowSyncCalls[0].tabs == [1003, 1002],
			             "syncTransfer MUST call destination window_sync_tabs FIRST")
			precondition(host.windowSyncCalls[1].window == whA && host.windowSyncCalls[1].tabs == [1001],
			             "syncTransfer MUST call source window_sync_tabs SECOND")

			// Now move tab 1002 back from winB -> winA via syncProfilePartition (even when source is listed first!).
			host.resetRecordedCalls()
			_ = partitioner.syncProfilePartition(
				profileID: p1ID,
				assignments: [
					WindowTabPartitioner.TabAssignment(windowID: winB, tabs: [1003], activeTab: 1003),
					WindowTabPartitioner.TabAssignment(windowID: winA, tabs: [1001, 1002], activeTab: 1002)
				]
			)
			precondition(host.windowSyncCalls.count == 2)
			precondition(host.windowSyncCalls[0].window == whA && host.windowSyncCalls[0].tabs == [1001, 1002],
			             "syncProfilePartition MUST order gaining destination window FIRST")
			precondition(host.windowSyncCalls[1].window == whB && host.windowSyncCalls[1].tabs == [1003],
			             "syncProfilePartition MUST order losing source window SECOND")

			// 5c. At-most-1 windowHandle per window on profile switch (evicts warm pool, failover-syncs, unregisters old).
			host.resetRecordedCalls()
			var evictedEvents: [(WindowID, UUID)] = []
			let bindAP2 = partitioner.bindWindow(
				winA,
				toProfile: p2ID,
				profileHandle: p2Handle,
				nativeWindow: nsWinA,
				onEvictWarmPool: { wid, pid in evictedEvents.append((wid, pid)) },
				failoverPlanForOldProfile: { _ in
					WindowTabPartitioner.FailoverSyncPlan(
						destinationWindowID: winB,
						tabs: [1003, 1001, 1002],
						activeTab: 1003
					)
				}
			)
			let whAP2 = bindAP2.handle!
			precondition(partitioner.registeredHostCount(for: winA) == 1,
			             "Window A must never hold more than 1 registered Chromium windowHandle")
			precondition(partitioner.windowHandle(for: winA, profileID: p1ID) == nil)
			precondition(partitioner.windowHandle(for: winA, profileID: p2ID) == whAP2)
			precondition(evictedEvents.count == 1 && evictedEvents[0].0 == winA && evictedEvents[0].1 == p1ID)
			precondition(host.windowSyncCalls.first?.window == whB,
			             "Failover sync to remaining window B must happen before unregistering old host")
			precondition(host.unregisteredWindows == [whA])

			// 5d. profile_close(P1) cleanup unregisters all hosts for P1 so profile_close succeeds (not RI_BUSY).
			precondition(api.pointee.profile_close?(p1Handle) == RI_BUSY,
			             "TestSDKHost must return RI_BUSY while windowHandle remains registered for P1")
			var profileCloseEvictions: [(WindowID, UUID)] = []
			partitioner.prepareForProfileClose(profileID: p1ID) { wid, pid in
				profileCloseEvictions.append((wid, pid))
			}
			precondition(profileCloseEvictions.count == 1 && profileCloseEvictions[0].0 == winB && profileCloseEvictions[0].1 == p1ID)
			precondition(host.unregisteredWindows.contains(whB))
			precondition(partitioner.registeredWindowIDs(forProfile: p1ID).isEmpty)
			precondition(api.pointee.profile_close?(p1Handle) == RI_OK,
			             "profile_close(P1) must succeed after WindowTabPartitioner.prepareForProfileClose")

			// Clean up P2 host and close P2.
			partitioner.prepareForProfileClose(profileID: p2ID)
			precondition(api.pointee.profile_close?(p2Handle) == RI_OK)
		}
	}

	// MARK: - 6. AppCore + BrowserSessionCoordinator Integration

	private static func testAppCoreCoordinatorIntegrationAcrossProfileSwitch() {
		let host = TestSDKHost()
		let store = try! WorkspaceStore.inMemory()
		let p1 = ProfileRecord(engineKey: "default", name: "Default", sortOrder: 0)
		let p2 = ProfileRecord(engineKey: "work", name: "Work", sortOrder: 1)
		let s1 = SpaceRecord(profileID: p1.id, name: "Personal", sortOrder: 0)
		let s2 = SpaceRecord(profileID: p2.id, name: "Work", sortOrder: 1)
		try! store.applyImport(profiles: [p1, p2], spaces: [s1, s2], items: [], setActiveSpaceID: s1.id)

		host.withAPI { api in
			let coordinator = BrowserSessionCoordinator(api: api, store: store, showWindow: false)
			defer { coordinator.stop() }

			let p1Handle = coordinator.profileHandle(for: p1.id)!
			host.emitProfileReady(p1Handle)

			let wh1 = coordinator.windowHostHandle(for: p1.id)
			precondition(wh1 != nil)
			precondition(coordinator.windowTabPartitioner.registeredHostCount(for: coordinator.primaryWindowID) == 1)

			// Switch to Space 2 (Profile 2): old P1 host is unregistered immediately, then P2 registers on ready.
			coordinator.switchToSpace(s2.id)
			precondition(host.unregisteredWindows.contains(wh1!),
			             "Switching to another profile must unregister the old profile's windowHandle")
			precondition(coordinator.windowHostHandle(for: p1.id) == nil)
			precondition(coordinator.windowTabPartitioner.registeredHostCount(for: coordinator.primaryWindowID) == 0)

			let p2Handle = coordinator.profileHandle(for: p2.id)!
			host.emitProfileReady(p2Handle)
			let wh2 = coordinator.windowHostHandle(for: p2.id)
			precondition(wh2 != nil && wh2 != wh1)
			precondition(coordinator.windowTabPartitioner.registeredHostCount(for: coordinator.primaryWindowID) == 1)
		}
	}
}
