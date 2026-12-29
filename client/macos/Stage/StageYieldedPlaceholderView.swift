import AppKit
import Foundation

/// AppKit placeholder rendered inside a specific yielded `StageWebHostView` when its tab
/// is currently active in another window, leaving sibling Split panes live and interactive.
final class StageYieldedPlaceholderView: NSView {
	let itemID: UUID
	let splitGroupID: UUID?

	private let stackView = NSStackView()
	private let titleLabel = NSTextField(labelWithString: "Active in Another Window")
	private let bringHereButton = NSButton(title: "Bring Here", target: nil, action: nil)
	private let bringAllButton = NSButton(title: "Bring All Panes Here", target: nil, action: nil)

	var onBringHere: ((UUID) -> Void)?
	var onBringAllPanesHere: ((UUID) -> Void)?

	var titleText: String { titleLabel.stringValue }
	var showsBringAllButton: Bool { !bringAllButton.isHidden }

	init(itemID: UUID, splitGroupID: UUID?) {
		self.itemID = itemID
		self.splitGroupID = splitGroupID
		super.init(frame: .zero)
		wantsLayer = true
		autoresizingMask = [.width, .height]
		setAccessibilityIdentifier("stageYieldedPlaceholderView")

		titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
		titleLabel.alignment = .center
		titleLabel.lineBreakMode = .byTruncatingTail

		bringHereButton.bezelStyle = .rounded
		bringHereButton.target = self
		bringHereButton.action = #selector(handleBringHereClicked)
		bringHereButton.setAccessibilityIdentifier("yieldedPlaceholderBringHereButton")

		bringAllButton.bezelStyle = .rounded
		bringAllButton.target = self
		bringAllButton.action = #selector(handleBringAllClicked)
		bringAllButton.setAccessibilityIdentifier("yieldedPlaceholderBringAllButton")
		bringAllButton.isHidden = (splitGroupID == nil)

		let buttonsRow = NSStackView(views: [bringHereButton, bringAllButton])
		buttonsRow.orientation = .horizontal
		buttonsRow.spacing = 10
		buttonsRow.alignment = .centerY

		stackView.orientation = .vertical
		stackView.spacing = 12
		stackView.alignment = .centerX
		stackView.translatesAutoresizingMaskIntoConstraints = false
		stackView.addArrangedSubview(titleLabel)
		stackView.addArrangedSubview(buttonsRow)

		addSubview(stackView)
		NSLayoutConstraint.activate([
			stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
			stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
			stackView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -32),
		])
		updateAppearance()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

	func update(splitGroupID: UUID?) {
		bringAllButton.isHidden = (splitGroupID == nil)
	}

	func triggerBringHere() {
		onBringHere?(itemID)
	}

	func triggerBringAllPanesHere() {
		guard let splitGroupID else { return }
		onBringAllPanesHere?(splitGroupID)
	}

	@objc private func handleBringHereClicked() {
		triggerBringHere()
	}

	@objc private func handleBringAllClicked() {
		triggerBringAllPanesHere()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		updateAppearance()
	}

	private func updateAppearance() {
		let colors = BrowserAppearance.colors(for: effectiveAppearance)
		layer?.backgroundColor = colors.stage.cgColor
		titleLabel.textColor = colors.text
	}
}

extension StageReconciler {
	func showYieldedPlaceholder(
		for itemID: UUID,
		splitGroupID: UUID?,
		in hostView: StageWebHostView,
		onBringHere: ((UUID) -> Void)?,
		onBringAllPanesHere: ((UUID) -> Void)?
	) {
		let placeholder = yieldedPlaceholdersByItemID[itemID]
			?? StageYieldedPlaceholderView(itemID: itemID, splitGroupID: splitGroupID)
		yieldedPlaceholdersByItemID[itemID] = placeholder
		placeholder.update(splitGroupID: splitGroupID)
		placeholder.onBringHere = onBringHere
		placeholder.onBringAllPanesHere = onBringAllPanesHere
		if placeholder.superview !== hostView {
			placeholder.removeFromSuperview()
			placeholder.frame = hostView.bounds
			hostView.addSubview(placeholder)
		} else if placeholder.frame != hostView.bounds {
			placeholder.frame = hostView.bounds
		}
		placeholder.isHidden = false
	}

	func removeYieldedPlaceholder(for itemID: UUID) {
		yieldedPlaceholdersByItemID.removeValue(forKey: itemID)?.removeFromSuperview()
	}

	func pruneYieldedPlaceholders(keeping activeIDs: Set<UUID>) {
		for itemID in Array(yieldedPlaceholdersByItemID.keys) where !activeIDs.contains(itemID) {
			removeYieldedPlaceholder(for: itemID)
		}
	}

	func clearAllYieldedPlaceholders() {
		for placeholder in yieldedPlaceholdersByItemID.values {
			placeholder.removeFromSuperview()
		}
		yieldedPlaceholdersByItemID.removeAll()
	}
}
