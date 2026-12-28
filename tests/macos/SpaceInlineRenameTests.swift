import AppKit
import Foundation
import SwiftUI

private enum InlineRenameMockSDK {
	static var apiTable: ri_api_v2 = {
		var api = ri_api_v2()
		api.struct_size = UInt32(MemoryLayout<ri_api_v2>.size)
		api.api_version = RI_API_VERSION_2
		api.get_info = { outInfo in
			guard let outInfo, Int(outInfo.pointee.struct_size) >= MemoryLayout<ri_sdk_info>.size else {
				return RI_INVALID_ARGUMENT
			}
			outInfo.pointee.api_version = RI_API_VERSION_2
			return RI_OK
		}
		return api
	}()

	static var api: UnsafePointer<ri_api_v2> {
		withUnsafePointer(to: &apiTable) { $0 }
	}
}

private final class InlineRenameTestSidebarDelegate: SidebarActionDelegate {
	var selectedSpaceIDs: [UUID] = []
	var renamedSpaces: [(UUID, String)] = []

	func sidebarPerform(_ command: BrowserCommand) {}

	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaceIDs.append(spaceID)
	}

	func sidebarRenameSpace(_ spaceID: UUID, name: String) {
		renamedSpaces.append((spaceID, name))
	}
}

enum SpaceInlineRenameTests {
	static func runAll() {
		testActiveSpaceRenameTriggerDismissesOverlaysAndSetsPendingTarget()
		testInactiveSpaceRenameTriggerSwitchesFirstAndPreservesPendingTarget()
		testRenameStateCommitCancelEmptyWhitespaceAndIdempotency()
		testInlineRenameCoordinatorReturnEscapeAndBlurLifecycle()
		testCoordinatorSwitchToSpaceResignsInlineRenameAndCommitsToSourceSpace()
		testInlineRenamePersistsTrimmedNameWithUndoRedo()
	}

	private static func makeTempDatabaseURL() -> (dir: URL, dbURL: URL) {
		let dir = FileManager.default.temporaryDirectory
			.appendingPathComponent("riarc-inline-rename-\(UUID().uuidString)")
		try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		return (dir, dir.appendingPathComponent("workspace.sqlite"))
	}

	private static func makeSnapshot(
		profile: ProfileRecord,
		spaces: [SpaceRecord],
		activeSpaceID: UUID
	) -> SidebarSnapshot {
		let activeSpace = spaces.first(where: { $0.id == activeSpaceID })
		let spaceItems = spaces.map { space in
			SidebarSpaceItem(
				id: space.id,
				profileID: space.profileID,
				profileName: profile.name,
				name: space.name,
				iconName: space.iconName,
				theme: space.theme,
				isActive: space.id == activeSpaceID
			)
		}
		return SidebarSnapshot(
			activeSpace: activeSpace,
			activeProfile: profile,
			spaces: spaceItems,
			profiles: [profile],
			activeSpaceID: activeSpaceID,
			activeTheme: activeSpace?.theme ?? .default
		)
	}

	static func testActiveSpaceRenameTriggerDismissesOverlaysAndSetsPendingTarget() {
		let profile = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 0)
		let activeSpace = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "globe", theme: .forest, sortOrder: 0)
		let delegate = InlineRenameTestSidebarDelegate()
		let model = SidebarViewModel()
		model.delegate = delegate
		model.update(makeSnapshot(profile: profile, spaces: [activeSpace], activeSpaceID: activeSpace.id))
		model.isLibraryPresented = true
		model.isPlusPopoverPresented = true
		model.isCreatingSpace = true

		let beforeToken = model.renameSpaceRequestToken
		model.requestRenameActiveSpace()

		precondition(!model.isLibraryPresented, "requestRenameActiveSpace must close Library")
		precondition(!model.isPlusPopoverPresented, "requestRenameActiveSpace must close Plus popover")
		precondition(!model.isCreatingSpace, "requestRenameActiveSpace must exit Create Space flow")
		precondition(model.pendingRenameSpaceID == activeSpace.id,
		             "requestRenameActiveSpace must set pendingRenameSpaceID for freshly mounted headers")
		precondition(model.renameSpaceRequestToken == beforeToken + 1,
		             "requestRenameActiveSpace must increment renameSpaceRequestToken")
		precondition(delegate.selectedSpaceIDs.isEmpty,
		             "requestRenameActiveSpace must not re-select the already active space")
	}

	static func testInactiveSpaceRenameTriggerSwitchesFirstAndPreservesPendingTarget() {
		let profile = ProfileRecord(engineKey: "personal", name: "Personal", sortOrder: 0)
		let spaceA = SpaceRecord(profileID: profile.id, name: "Explore", iconName: "globe", theme: .forest, sortOrder: 0)
		let spaceB = SpaceRecord(profileID: profile.id, name: "Music", iconName: "music.note", theme: .ocean, sortOrder: 1)
		let spaceC = SpaceRecord(profileID: profile.id, name: "Dev", iconName: "terminal", theme: .slate, sortOrder: 2)

		let delegate = InlineRenameTestSidebarDelegate()
		let model = SidebarViewModel()
		model.delegate = delegate
		model.update(makeSnapshot(profile: profile, spaces: [spaceA, spaceB, spaceC], activeSpaceID: spaceA.id))
		model.isLibraryPresented = true

		let beforeToken = model.renameSpaceRequestToken
		model.requestRenameSpace(spaceB.id)

		precondition(!model.isLibraryPresented, "requestRenameSpace on inactive space must close Library")
		precondition(model.pendingRenameSpaceID == spaceB.id,
		             "requestRenameSpace must retain pendingRenameSpaceID across space switch")
		precondition(delegate.selectedSpaceIDs == [spaceB.id],
		             "requestRenameSpace on inactive space must switch to that space first")
		precondition(model.renameSpaceRequestToken == beforeToken,
		             "requestRenameSpace on inactive space must rely on pendingRenameSpaceID rather than firing token on the outgoing space")

		// Switching normally to a different space must clear any stale pending rename target.
		model.selectSpace(spaceC.id)
		precondition(model.pendingRenameSpaceID == nil,
		             "normal space switch to another space must clear stale pendingRenameSpaceID")

		// Unknown space IDs must be safely ignored.
		let beforeUnknown = delegate.selectedSpaceIDs
		model.requestRenameSpace(UUID())
		precondition(delegate.selectedSpaceIDs == beforeUnknown && model.pendingRenameSpaceID == nil,
		             "requestRenameSpace with unknown space ID must be a no-op")

		// Triggering on already-active space increments rename token and sets pendingRenameSpaceID.
		let activeBefore = model.renameSpaceRequestToken
		model.requestRenameSpace(spaceA.id)
		precondition(model.pendingRenameSpaceID == spaceA.id)
		precondition(model.renameSpaceRequestToken == activeBefore + 1)
	}

	static func testRenameStateCommitCancelEmptyWhitespaceAndIdempotency() {
		let profileID = UUID()
		let space = SpaceRecord(
			id: UUID(),
			profileID: profileID,
			name: "Explore",
			iconName: "globe",
			theme: .forest,
			sortOrder: 0
		)

		// Commit trims surrounding whitespace and is idempotent across Done + blur double-fire.
		var state = SidebarSpaceRenameState()
		state.begin(space: space)
		precondition(state.isRenaming && state.editingSpaceID == space.id && state.draftName == "Explore")
		state.draftName = "  Reading List  "
		let firstCommit = state.commitName(for: space)
		precondition(firstCommit == "Reading List", "commitName must trim whitespace around valid name")
		precondition(!state.isRenaming && state.editingSpaceID == nil && state.draftName.isEmpty)
		let secondCommit = state.commitName(for: space)
		precondition(secondCommit == nil, "repeated commit after Done must be a no-op")

		// Empty and whitespace-only drafts revert without persisting.
		state.begin(space: space)
		state.draftName = ""
		precondition(state.commitName(for: space) == nil && !state.isRenaming,
		             "empty draft must revert without emitting a rename")

		state.begin(space: space)
		state.draftName = "   \t\n  "
		precondition(state.commitName(for: space) == nil && !state.isRenaming,
		             "whitespace-only draft must revert without emitting a rename")

		// Unchanged trimmed name does not emit a redundant rename mutation.
		state.begin(space: space)
		state.draftName = "  Explore  "
		precondition(state.commitName(for: space) == nil && !state.isRenaming,
		             "unchanged trimmed name must not trigger a rename mutation")

		// Cancel resets state cleanly without persisting.
		state.begin(space: space)
		state.draftName = "Discarded Name"
		state.cancel()
		precondition(!state.isRenaming && state.editingSpaceID == nil && state.draftName.isEmpty,
		             "cancel must clear rename draft and state")
	}

	static func testInlineRenameCoordinatorReturnEscapeAndBlurLifecycle() {
		let window = ArcWindow()
		let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
		window.contentView = content

		func makeHarness(initial: String) -> (
			field: SidebarInlineRenameTextField.InlineRenameNSTextField,
			coordinator: SidebarInlineRenameTextField.Coordinator,
			readDraft: () -> String,
			counts: () -> (commits: Int, cancels: Int)
		) {
			var draft = initial
			var commits = 0
			var cancels = 0
			let representable = SidebarInlineRenameTextField(
				text: Binding(get: { draft }, set: { draft = $0 }),
				placeholder: "Space Name",
				font: .systemFont(ofSize: SidebarSpaceHeaderView.titleFontSize, weight: .semibold),
				textColor: NSColor(white: 0, alpha: 0.88),
				selectionFillColor: SidebarSpaceHeaderView.inlineSelectionFillColor(for: BrowserColors(isDark: false)),
				selectionTextColor: NSColor(white: 0, alpha: 0.88),
				isBordered: false,
				commitOnFocusLoss: true,
				onCommit: { commits += 1 },
				onCancel: { cancels += 1 }
			)
			let coordinator = representable.makeCoordinator()
			let field = SidebarInlineRenameTextField.InlineRenameNSTextField(
				frame: NSRect(x: 20, y: 40, width: 180, height: 18)
			)
			field.isBordered = false
			field.drawsBackground = false
			field.focusRingType = .none
			field.isEditable = true
			field.isSelectable = true
			field.stringValue = draft
			field.delegate = coordinator
			content.addSubview(field)
			precondition(
				SidebarInlineRenameTextField.focusAndStyle(
					field,
					textColor: NSColor(white: 0, alpha: 0.88),
					selectionFillColor: SidebarSpaceHeaderView.inlineSelectionFillColor(for: BrowserColors(isDark: false)),
					selectionTextColor: NSColor(white: 0, alpha: 0.88),
					selectAll: true
				)
			)
			return (field, coordinator, { draft }, { (commits, cancels) })
		}

		// 1. Entering rename selects all text with no border or focus ring.
		let returnCase = makeHarness(initial: "Explore")
		precondition(!returnCase.field.isBordered && !returnCase.field.drawsBackground && returnCase.field.focusRingType == .none)
		let returnEditor = returnCase.field.currentEditor() as! NSTextView
		precondition(returnEditor.selectedRange == NSRange(location: 0, length: ("Explore" as NSString).length),
		             "entering inline Space rename must select all text")

		// 2. Pressing Return commits once, and subsequent blur does not double-commit.
		returnCase.field.stringValue = "Research"
		let handledReturn = returnCase.coordinator.control(
			returnCase.field,
			textView: returnEditor,
			doCommandBy: #selector(NSResponder.insertNewline(_:))
		)
		precondition(handledReturn)
		window.makeFirstResponder(nil)
		precondition(returnCase.readDraft() == "Research")
		precondition(returnCase.counts() == (1, 0), "Return must commit once without double-commit on blur")
		returnCase.field.removeFromSuperview()

		// 3. Pressing Escape cancels once without committing, even after blur.
		let escapeCase = makeHarness(initial: "Explore")
		let escapeEditor = escapeCase.field.currentEditor() as! NSTextView
		escapeCase.field.stringValue = "Should Cancel"
		let handledEscape = escapeCase.coordinator.control(
			escapeCase.field,
			textView: escapeEditor,
			doCommandBy: #selector(NSResponder.cancelOperation(_:))
		)
		precondition(handledEscape)
		window.makeFirstResponder(nil)
		precondition(escapeCase.counts() == (0, 1), "Escape must cancel once without committing on blur")
		escapeCase.field.removeFromSuperview()

		// 4. Focus loss (blur) commits once.
		let blurCase = makeHarness(initial: "Explore")
		blurCase.field.stringValue = "Travel"
		window.makeFirstResponder(nil)
		precondition(blurCase.readDraft() == "Travel")
		precondition(blurCase.counts() == (1, 0), "blurring inline Space rename must commit once")
		blurCase.field.removeFromSuperview()
	}

	private static func makeIsolatedPreferences() -> (suiteName: String, defaults: UserDefaults, prefs: BrowserPreferences) {
		let suiteName = "org.riarc.tests.inlinerename.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suiteName)!
		defaults.removePersistentDomain(forName: suiteName)
		return (suiteName, defaults, BrowserPreferences(userDefaults: defaults))
	}

	static func testCoordinatorSwitchToSpaceResignsInlineRenameAndCommitsToSourceSpace() {
		let paths = makeTempDatabaseURL()
		let isolated = makeIsolatedPreferences()
		defer {
			isolated.defaults.removePersistentDomain(forName: isolated.suiteName)
			try? FileManager.default.removeItem(at: paths.dir)
		}

		let store = try! WorkspaceStore(databaseURL: paths.dbURL)
		let coordinator = BrowserSessionCoordinator(
			api: InlineRenameMockSDK.api,
			store: store,
			showWindow: false,
			preferences: isolated.prefs
		)
		let profile = coordinator.activeProfile!
		let spaceA = coordinator.activeSpace!
		let spaceB = try! coordinator.createSpace(profileID: profile.id, name: "Music", iconName: "music.note", theme: .ocean)

		var draft = spaceA.name
		var commitCount = 0
		var cancelCount = 0
		let representable = SidebarInlineRenameTextField(
			text: Binding(get: { draft }, set: { draft = $0 }),
			placeholder: "Space Name",
			font: .systemFont(ofSize: SidebarSpaceHeaderView.titleFontSize, weight: .semibold),
			textColor: .labelColor,
			selectionFillColor: SidebarSpaceHeaderView.inlineSelectionFillColor(for: BrowserColors(isDark: false)),
			selectionTextColor: .labelColor,
			isBordered: false,
			commitOnFocusLoss: true,
			onCommit: {
				commitCount += 1
				let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
				if !trimmed.isEmpty, trimmed != spaceA.name {
					try? coordinator.renameSpace(spaceA.id, name: trimmed)
				}
			},
			onCancel: { cancelCount += 1 }
		)
		let fieldCoordinator = representable.makeCoordinator()
		let field = SidebarInlineRenameTextField.InlineRenameNSTextField(
			frame: NSRect(x: 20, y: 500, width: 180, height: 18)
		)
		field.isBordered = false
		field.drawsBackground = false
		field.focusRingType = .none
		field.isEditable = true
		field.isSelectable = true
		field.stringValue = draft
		field.delegate = fieldCoordinator
		coordinator.layout.sidebar.addSubview(field)
		defer { field.removeFromSuperview() }

		precondition(
			SidebarInlineRenameTextField.focusAndStyle(
				field,
				textColor: .labelColor,
				selectionFillColor: SidebarSpaceHeaderView.inlineSelectionFillColor(for: BrowserColors(isDark: false)),
				selectionTextColor: .labelColor,
				selectAll: true
			)
		)
		field.stringValue = "Renamed Source"
		draft = "Renamed Source"

		coordinator.switchToSpace(spaceB.id)

		precondition(coordinator.activeSpace?.id == spaceB.id, "switchToSpace must activate Space B")
		precondition((coordinator.window.firstResponder as? NSText)?.isEditable != true,
		             "switchToSpace must resign inline rename field editor cleanly")
		precondition(commitCount == 1 && cancelCount == 0,
		             "switchToSpace mid-rename must commit Space A draft once")
		precondition(coordinator.state.space(for: spaceA.id)?.name == "Renamed Source",
		             "Space A must receive its committed inline rename")
		precondition(coordinator.state.space(for: spaceB.id)?.name == "Music",
		             "Space B must remain unaffected by Space A's rename")
	}

	static func testInlineRenamePersistsTrimmedNameWithUndoRedo() {
		let paths = makeTempDatabaseURL()
		let isolated = makeIsolatedPreferences()
		defer {
			isolated.defaults.removePersistentDomain(forName: isolated.suiteName)
			try? FileManager.default.removeItem(at: paths.dir)
		}

		let store = try! WorkspaceStore(databaseURL: paths.dbURL)
		let coordinator = BrowserSessionCoordinator(
			api: InlineRenameMockSDK.api,
			store: store,
			showWindow: false,
			preferences: isolated.prefs
		)
		let space = coordinator.activeSpace!
		let originalName = space.name

		var state = SidebarSpaceRenameState()
		state.begin(space: space)
		state.draftName = "  Explore Renamed  "
		let committed = state.commitName(for: space)!
		coordinator.sidebarView.model.renameSpace(space.id, name: committed)

		precondition(coordinator.activeSpace?.name == "Explore Renamed",
		             "inline Space rename must persist trimmed name")
		precondition(coordinator.undoWorkspaceAction(), "Space rename must be undoable")
		precondition(coordinator.activeSpace?.name == originalName,
		             "undo must restore previous Space name")
		precondition(coordinator.redoWorkspaceAction(), "Space rename must be redoable")
		precondition(coordinator.activeSpace?.name == "Explore Renamed",
		             "redo must reapply renamed Space name")

		let reloaded = try! WorkspaceStore(databaseURL: paths.dbURL).loadSnapshot()
		let reloadedActive = reloaded.spaces.first(where: { $0.id == reloaded.activeSpaceID })
		precondition(reloadedActive?.name == "Explore Renamed",
		             "inline Space rename must persist across store reload")
	}
}
