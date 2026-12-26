import AppKit
import Foundation
import SwiftUI

private final class ParityTestSidebarDelegate: SidebarActionDelegate {
	var selectedSpaceIDs: [UUID] = []

	func sidebarPerform(_ command: BrowserCommand) {}

	func sidebarSelectSpace(_ spaceID: UUID) {
		selectedSpaceIDs.append(spaceID)
	}
}

enum InlineURLAndSidebarParityTests {
	static func runAll() {
		testEmptyInlineURLBarShowsMagnifyingGlassWithoutExplicitSelection()
		testFocusOnSpaceSuggestionIconResolution()
		testTrackpadSpaceSwipeTracksAdjacentIncomingSpaceAndHandlesReversal()
		testFavoritesGridRespectsThreeColumnCapAndNarrowReflow()
	}

	static func testEmptyInlineURLBarShowsMagnifyingGlassWithoutExplicitSelection() {
		let model = CommandBarViewModel()
		let row0Favicon = NSImage(size: NSSize(width: 16, height: 16))
		row0Favicon.lockFocus()
		NSColor.systemBlue.setFill()
		NSRect(x: 0, y: 0, width: 16, height: 16).fill()
		row0Favicon.unlockFocus()

		let row1Favicon = NSImage(size: NSSize(width: 16, height: 16))
		row1Favicon.lockFocus()
		NSColor.systemGreen.setFill()
		NSRect(x: 0, y: 0, width: 16, height: 16).fill()
		row1Favicon.unlockFocus()

		model.show(newTab: false, text: "", favicon: nil, theme: .default)
		model.update([
			CommandBarSuggestion(
				title: "DeepSeek",
				detail: "deepseek.example",
				kind: .switchToTab(spaceName: nil),
				faviconKey: "https://deepseek.example"
			),
			CommandBarSuggestion(
				title: "ChatGPT",
				detail: "chatgpt.example",
				kind: .switchToTab(spaceName: nil),
				faviconKey: "https://chatgpt.example"
			)
		], selected: 0)
		model.setFavicon(row0Favicon, for: "https://deepseek.example")
		model.setFavicon(row1Favicon, for: "https://chatgpt.example")

		precondition(
			model.resolvedLeadingIcon == .symbol("magnifyingglass"),
			"empty inline URL bar (newTab: false) without explicit selection must show magnifyingglass instead of row 0 favicon"
		)

		// Moving selection explicitly reveals the selected suggestion's favicon.
		model.moveSelection(by: 1)
		if case .favicon(let img) = model.resolvedLeadingIcon {
			precondition(img === row1Favicon, "explicitly selected row 1 must mirror row 1 favicon")
		} else {
			preconditionFailure("explicit selection on row 1 must display its favicon")
		}

		// Typing a query mirrors row 0's favicon even without explicit arrow navigation.
		model.textChanged("deep", isDeleting: false)
		model.update([
			CommandBarSuggestion(
				title: "DeepSeek",
				detail: "deepseek.example",
				kind: .switchToTab(spaceName: nil),
				faviconKey: "https://deepseek.example"
			)
		], selected: 0)
		model.setFavicon(row0Favicon, for: "https://deepseek.example")
		if case .favicon(let img) = model.resolvedLeadingIcon {
			precondition(img === row0Favicon, "non-empty query must mirror row 0 favicon")
		} else {
			preconditionFailure("non-empty query must display matching row 0 favicon")
		}

		// Deleting back to empty query must restore magnifyingglass icon.
		model.textChanged("", isDeleting: true)
		model.update([
			CommandBarSuggestion(
				title: "DeepSeek",
				detail: "deepseek.example",
				kind: .switchToTab(spaceName: nil),
				faviconKey: "https://deepseek.example"
			)
		], selected: 0)
		model.setFavicon(row0Favicon, for: "https://deepseek.example")
		precondition(
			model.resolvedLeadingIcon == .symbol("magnifyingglass"),
			"clearing query back to empty in inline URL bar must restore magnifyingglass"
		)
	}

	static func testFocusOnSpaceSuggestionIconResolution() {
		let profileID = UUID()
		let cases: [(icon: String, expectedCustom: ArcCustomSpaceIcon?)] = [
			("arc.planet", .planet),
			("arc.music", .music),
			("arc.terminal", .terminal),
			("arc.copy", .copy),
			("globe", .planet),
			("music.note", .music),
			("terminal", .terminal),
			("doc.on.doc", .copy),
			("🇬🇧", nil),
			("", nil)
		]

		for entry in cases {
			let space = SpaceRecord(
				profileID: profileID,
				name: "Space \(entry.icon)",
				iconName: entry.icon,
				theme: .default
			)
			let key = SidebarInlineURLBarView.encodeFocusSpacePayload(space)
			let decoded = SidebarInlineURLBarView.decodeFocusSpacePayload(from: key)
			precondition(decoded != nil, "focus-space payload must decode for icon '\(entry.icon)'")
			precondition(decoded?.iconName == entry.icon, "icon name must round-trip for '\(entry.icon)'")
			precondition(
				ArcCustomSpaceIcon.resolved(from: decoded?.iconName ?? "") == entry.expectedCustom,
				"ArcCustomSpaceIcon resolution must match expected custom icon for '\(entry.icon)'"
			)
		}
	}

	static func testTrackpadSpaceSwipeTracksAdjacentIncomingSpaceAndHandlesReversal() {
		let profileID = UUID()
		let spaceA = SidebarSpaceItem(id: UUID(), profileID: profileID, profileName: "Main", name: "A", iconName: "arc.planet", theme: .default, isActive: false)
		let spaceB = SidebarSpaceItem(id: UUID(), profileID: profileID, profileName: "Main", name: "B", iconName: "arc.music", theme: .default, isActive: true)
		let spaceC = SidebarSpaceItem(id: UUID(), profileID: profileID, profileName: "Main", name: "C", iconName: "arc.terminal", theme: .default, isActive: false)
		let profile = ProfileRecord(id: profileID, engineKey: "main", name: "Main")

		let delegate = ParityTestSidebarDelegate()
		let container = SidebarContainerView(frame: NSRect(x: 0, y: 0, width: 280, height: 640))
		container.actionDelegate = delegate
		container.update(SidebarSnapshot(
			activeSpace: SpaceRecord(id: spaceB.id, profileID: profileID, name: "B", iconName: "arc.music"),
			activeProfile: profile,
			spaces: [spaceA, spaceB, spaceC],
			profiles: [profile],
			activeSpaceID: spaceB.id,
			activeTheme: .default,
			animated: false
		))

		// Verify adjacent Space incoming snapshot captures non-empty Retina pixels.
		let incomingSnapshot = container.captureAdjacentSpaceBandImage(for: spaceC)
		precondition(incomingSnapshot != nil, "adjacent Space preview must produce a non-nil CGImage")
		if let incomingSnapshot {
			precondition(
				incomingSnapshot.width >= Int(container.bounds.width),
				"incoming Space snapshot width (\(incomingSnapshot.width)) must cover sidebar width"
			)
			precondition(incomingSnapshot.height > 0, "incoming Space snapshot height must be positive")
		}

		// Begin dragging left (towards next Space C).
		_ = container.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 1.0)
		_ = container.processScrollSwipe(deltaX: -24, deltaY: 0, phase: .changed, timestamp: 1.016)
		precondition(container.swipePreviewTargetSpaceID == spaceC.id, "dragging left from B must target Space C")

		// Reverse drag right past zero (towards previous Space A).
		_ = container.processScrollSwipe(deltaX: 60, deltaY: 0, phase: .changed, timestamp: 1.032)
		precondition(container.swipePreviewTargetSpaceID == spaceA.id, "reversing drag right from B must target Space A")

		// Cancelling swipe clears preview state cleanly.
		container.cancelLiveSpaceSwipe(resetController: true)
		precondition(container.swipePreviewTargetSpaceID == nil, "cancel must clear incoming preview target Space")
		precondition(!container.isSwipeIncomingLayerVisible, "cancel must hide incoming preview layer")

		// Boundary check: on leftmost Space A, dragging right must have no incoming target.
		container.update(SidebarSnapshot(
			activeSpace: SpaceRecord(id: spaceA.id, profileID: profileID, name: "A", iconName: "arc.planet"),
			activeProfile: profile,
			spaces: [spaceA, spaceB, spaceC],
			profiles: [profile],
			activeSpaceID: spaceA.id,
			activeTheme: .default,
			animated: false
		))
		_ = container.processScrollSwipe(deltaX: 0, deltaY: 0, phase: .began, timestamp: 2.0)
		_ = container.processScrollSwipe(deltaX: 30, deltaY: 0, phase: .changed, timestamp: 2.016)
		precondition(container.swipePreviewTargetSpaceID == nil, "dragging right past first Space must not target an incoming Space")
		container.cancelLiveSpaceSwipe(resetController: true)
	}

	static func testFavoritesGridRespectsThreeColumnCapAndNarrowReflow() {
		let minInnerWidth = SidebarPresentation.minimumWidth - SidebarFavoritesGridView.horizontalPadding * 2
		for count in 2...12 {
			precondition(
				SidebarFavoritesGridView.columnCount(for: count, containerWidth: minInnerWidth) == 2,
				"minimum sidebar width must reflow Favorites to 2 columns for count \(count)"
			)
		}
		for width: CGFloat in [240, 280, 320, 360, 420] {
			for count in 1...12 {
				precondition(
					SidebarFavoritesGridView.columnCount(for: count, containerWidth: width) <= 3,
					"Favorites grid must never exceed 3 columns at width \(width) for count \(count)"
				)
			}
		}
	}
}
