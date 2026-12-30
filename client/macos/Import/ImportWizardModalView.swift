import AppKit
import SwiftUI

// MARK: - Root Wizard Modal View

struct ImportWizardModalView: View {
	@ObservedObject var viewModel: ImportWizardViewModel
	let onDismiss: () -> Void

	@Environment(\.colorScheme) private var colorScheme
	private var isDark: Bool { colorScheme == .dark }

	private var headerTitle: String {
		switch viewModel.step {
		case .sourceSelection:
			return "Import from another browser"
		case .configure:
			let name = viewModel.selectedBrowser?.displayName ?? "Browser"
			return "Import from \(name)"
		case .importing:
			let name = viewModel.selectedBrowser?.displayName ?? "Browser"
			return "Importing from \(name)…"
		case .summary:
			switch viewModel.summaryMetrics?.outcome {
			case .success:
				if let metrics = viewModel.summaryMetrics, metrics.importedCount == 0 && metrics.skippedDuplicatesCount > 0 {
					return "Already up to date"
				}
				return "Import complete"
			case .nothingImported:
				return "Nothing imported"
			case .partialFailure:
				return "Import completed with warnings"
			case .cancelled:
				return "Import cancelled"
			case .failed:
				return "Import failed"
			case .none:
				return "Import complete"
			}
		}
	}

	private var headerSubtitle: String {
		switch viewModel.step {
		case .sourceSelection:
			return "Pick a browser or choose a file to import."
		case .configure:
			let count = viewModel.selectedProfiles.count
			let profileLabel = count == 1 ? (viewModel.selectedProfiles.first?.displayName ?? "1 profile") : "\(count) profiles"
			return "Choose what to bring in from \(profileLabel)."
		case .importing:
			return viewModel.progress?.message ?? "Keep RiArc open until this finishes."
		case .summary:
			switch viewModel.summaryMetrics?.outcome {
			case .success:
				if let metrics = viewModel.summaryMetrics, metrics.importedCount == 0 && metrics.skippedDuplicatesCount > 0 {
					return "All selected items were already in RiArc."
				}
				return "Here's what was imported."
			case .nothingImported:
				return "No items were found to import."
			case .partialFailure:
				return "Some items couldn't be imported."
			case .cancelled:
				return "Your import was cancelled."
			case .failed:
				return "Check the details below and try again."
			case .none:
				return "Here's what was imported."
			}
		}
	}

	private var headerSymbol: String {
		switch viewModel.step {
		case .sourceSelection, .configure:
			return "square.and.arrow.down.on.square"
		case .importing:
			return "arrow.triangle.2.circlepath"
		case .summary:
			switch viewModel.summaryMetrics?.outcome {
			case .success: return "checkmark.circle.fill"
			case .nothingImported: return "info.circle.fill"
			case .partialFailure: return "exclamationmark.triangle.fill"
			case .cancelled: return "slash.circle.fill"
			case .failed: return "xmark.octagon.fill"
			case .none: return "checkmark.circle.fill"
			}
		}
	}

	private var headerAccentColor: Color {
		switch viewModel.step {
		case .sourceSelection, .configure, .importing:
			return isDark ? Color(red: 0.45, green: 0.50, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92)
		case .summary:
			switch viewModel.summaryMetrics?.outcome {
			case .success: return Color(red: 0.20, green: 0.78, blue: 0.38)
			case .nothingImported: return ArcModalPalette.secondaryText(isDark: isDark)
			case .partialFailure: return Color(red: 0.94, green: 0.62, blue: 0.14)
			case .cancelled: return ArcModalPalette.secondaryText(isDark: isDark)
			case .failed: return Color(red: 0.88, green: 0.26, blue: 0.26)
			case .none: return Color(red: 0.20, green: 0.78, blue: 0.38)
			}
		}
	}

	@ViewBuilder
	private var headerLeadingGraphic: some View {
		switch viewModel.step {
		case .sourceSelection:
			ZStack {
				RoundedRectangle(cornerRadius: 11, style: .continuous)
					.fill(headerAccentColor.opacity(isDark ? 0.18 : 0.12))
					.frame(width: 40, height: 40)
				Image(systemName: headerSymbol)
					.font(.system(size: 18, weight: .semibold))
					.foregroundColor(headerAccentColor)
			}
			.accessibilityHidden(true)

		case .configure, .importing:
			if let browser = viewModel.selectedBrowser {
				ZStack {
					RoundedRectangle(cornerRadius: 11, style: .continuous)
						.fill(headerAccentColor.opacity(isDark ? 0.18 : 0.12))
						.frame(width: 40, height: 40)
					ImportBrowserBrandIconView(
						kind: browser.kind,
						glyphSize: 22,
						boxSize: 24,
						foregroundColor: headerAccentColor
					)
				}
				.accessibilityHidden(true)
			} else {
				ZStack {
					RoundedRectangle(cornerRadius: 11, style: .continuous)
						.fill(headerAccentColor.opacity(isDark ? 0.18 : 0.12))
						.frame(width: 40, height: 40)
					Image(systemName: headerSymbol)
						.font(.system(size: 18, weight: .semibold))
						.foregroundColor(headerAccentColor)
				}
				.accessibilityHidden(true)
			}

		case .summary:
			if let browser = viewModel.selectedBrowser {
				ZStack(alignment: .bottomTrailing) {
					ZStack {
						RoundedRectangle(cornerRadius: 11, style: .continuous)
							.fill(headerAccentColor.opacity(isDark ? 0.18 : 0.12))
							.frame(width: 40, height: 40)
						ImportBrowserBrandIconView(
							kind: browser.kind,
							glyphSize: 20,
							boxSize: 24,
							foregroundColor: headerAccentColor
						)
					}

					Image(systemName: headerSymbol)
						.font(.system(size: 13, weight: .semibold))
						.foregroundColor(headerAccentColor)
						.background(
							Circle()
								.fill(isDark ? Color(white: 0.14) : Color.white)
								.frame(width: 14, height: 14)
						)
						.offset(x: 2, y: 2)
				}
				.frame(width: 40, height: 40)
				.accessibilityHidden(true)
			} else {
				ZStack {
					RoundedRectangle(cornerRadius: 11, style: .continuous)
						.fill(headerAccentColor.opacity(isDark ? 0.18 : 0.12))
						.frame(width: 40, height: 40)
					Image(systemName: headerSymbol)
						.font(.system(size: 18, weight: .semibold))
						.foregroundColor(headerAccentColor)
				}
				.accessibilityHidden(true)
			}
		}
	}

	var body: some View {
		ArcModalCard(
			width: 540,
			onBackdropCancel: {
				if viewModel.canDismissOutside {
					viewModel.handleBackdropCancel()
				}
			}
		) {
			VStack(alignment: .leading, spacing: 14) {
				HStack(alignment: .top, spacing: 12) {
					headerLeadingGraphic

					VStack(alignment: .leading, spacing: 3) {
						Text(headerTitle)
							.font(.system(size: 16, weight: .semibold))
							.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
							.fixedSize(horizontal: false, vertical: true)

						Text(headerSubtitle)
							.font(.system(size: 12.5))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
							.lineSpacing(2)
							.fixedSize(horizontal: false, vertical: true)
					}

					Spacer(minLength: 0)
				}

				switch viewModel.step {
				case .sourceSelection:
					ImportWizardSourceStepView(viewModel: viewModel, isDark: isDark)
				case .configure:
					ImportWizardConfigureStepView(viewModel: viewModel, isDark: isDark)
				case .importing:
					ImportWizardProgressStepView(viewModel: viewModel, isDark: isDark)
				case .summary:
					ImportWizardSummaryStepView(viewModel: viewModel, isDark: isDark)
				}

				footerButtons
					.id(viewModel.step)
					.transition(.identity)
					.padding(.top, 4)
			}
			.transaction { $0.animation = nil }
		}
	}

	@ViewBuilder
	private var footerButtons: some View {
		HStack(spacing: 8) {
			switch viewModel.step {
			case .sourceSelection:
				Spacer(minLength: 0)
				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "importWizardCancelButton",
					action: {
						viewModel.cancelAndCleanup()
						onDismiss()
					}
				)
				ArcModalButton(
					title: "Continue",
					role: .primary,
					keycap: .returnKey,
					isEnabled: viewModel.canProceedFromSource,
					accessibilityID: "importWizardContinueButton",
					action: { viewModel.proceedToConfigure() }
				)

			case .configure:
				ArcModalButton(
					title: "Back",
					role: .secondary,
					accessibilityID: "importWizardBackButton",
					action: { viewModel.goBackToSourceSelection() }
				)
				Spacer(minLength: 0)
				ArcModalButton(
					title: "Cancel",
					role: .secondary,
					keycap: .escape,
					accessibilityID: "importWizardCancelButton",
					action: {
						viewModel.cancelAndCleanup()
						onDismiss()
					}
				)
				ArcModalButton(
					title: "Start Import",
					role: .primary,
					keycap: .returnKey,
					isEnabled: viewModel.canStartImport,
					accessibilityID: "importWizardStartButton",
					action: { viewModel.startImport() }
				)

			case .importing:
				Spacer(minLength: 0)
				ArcModalButton(
					title: viewModel.isCancelling ? "Cancelling…" : "Cancel",
					role: .secondary,
					isEnabled: !viewModel.isCancelling,
					accessibilityID: "importWizardCancelImportButton",
					action: { viewModel.cancelImport() }
				)

			case .summary:
				Spacer(minLength: 0)
				ArcModalButton(
					title: "Done",
					role: .primary,
					keycap: .returnKey,
					accessibilityID: "importWizardDoneButton",
					action: {
						viewModel.cancelAndCleanup()
						onDismiss()
					}
				)
			}
		}
	}
}

// MARK: - Step 1: Source Selection & Safari Full Disk Access

private struct ImportWizardSourceStepView: View {
	@ObservedObject var viewModel: ImportWizardViewModel
	let isDark: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			if viewModel.isDiscovering {
				HStack(spacing: 10) {
					ProgressView()
						.controlSize(.small)
					Text("Scanning installed browsers…")
						.font(.system(size: 12.5))
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(14)
				.background(surfaceBox)
			} else if viewModel.discoveredBrowsers.isEmpty {
				VStack(alignment: .leading, spacing: 4) {
					Text("No browsers found")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
					Text("Choose a folder, Safari Export, or bookmarks file below.")
						.font(.system(size: 11.5))
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(14)
				.background(surfaceBox)
			} else {
				ImportModalScrollContainer(
					maxHeight: viewModel.isSelectedBrowserBlocked ? 236 : 292,
					isDark: isDark,
					showsBottomDividerWhenOverflowing: true
				) {
					VStack(spacing: 8) {
						ForEach(viewModel.discoveredBrowsers) { browser in
							let isSelected = viewModel.selectedBrowserID == browser.id
							VStack(alignment: .leading, spacing: 0) {
								Button {
									viewModel.selectBrowser(browser.id)
								} label: {
									HStack(spacing: 10) {
										ImportBrowserBrandIconView(
											kind: browser.kind,
											glyphSize: 20,
											boxSize: 24,
											foregroundColor: isSelected
												? (isDark ? Color(red: 0.62, green: 0.68, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92))
												: ArcModalPalette.secondaryText(isDark: isDark)
										)

										VStack(alignment: .leading, spacing: 1) {
											Text(browser.displayName)
												.font(.system(size: 13, weight: isSelected ? .semibold : .medium))
												.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
											Text(Self.subtitle(for: browser))
												.font(.system(size: 11))
												.foregroundColor(
													browser.accessStatus.isBlocked
														? Color.orange
														: ArcModalPalette.mutedText(isDark: isDark)
												)
										}

										Spacer(minLength: 8)

										if browser.accessStatus.isBlocked {
											Text("Permission Needed")
												.font(.system(size: 10.5, weight: .semibold))
												.foregroundColor(Color.orange)
												.padding(.horizontal, 7)
												.padding(.vertical, 3)
												.background(Capsule().fill(Color.orange.opacity(isDark ? 0.18 : 0.12)))
										} else if isSelected {
											Image(systemName: "checkmark.circle.fill")
												.font(.system(size: 15))
												.foregroundColor(isDark ? Color(red: 0.45, green: 0.52, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92))
										}
									}
									.padding(.horizontal, 12)
									.padding(.vertical, 10)
									.contentShape(Rectangle())
								}
								.buttonStyle(.plain)

								if isSelected && browser.accessStatus.isAccessible && browser.profiles.count > 1 {
									Divider()
										.opacity(isDark ? 0.18 : 0.28)
										.padding(.horizontal, 12)

									VStack(alignment: .leading, spacing: 2) {
										ForEach(browser.profiles) { profile in
											let checked = viewModel.selectedProfileIDs.contains(profile.id)
											Button {
												viewModel.toggleProfile(profile.id)
											} label: {
												HStack(spacing: 8) {
													Image(systemName: checked ? "checkmark.square.fill" : "square")
														.font(.system(size: 13))
														.foregroundColor(
															checked
																? (isDark ? Color(red: 0.45, green: 0.52, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92))
																: ArcModalPalette.mutedText(isDark: isDark)
														)
													Text(profile.displayName)
														.font(.system(size: 12))
														.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
													Spacer(minLength: 4)
													if profile.isDefault && browser.profiles.count > 1 {
														Text("Default")
															.font(.system(size: 10, weight: .medium))
															.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
													}
												}
												.padding(.vertical, 2.5)
												.contentShape(Rectangle())
											}
											.buttonStyle(.plain)
										}
									}
									.padding(.horizontal, 14)
									.padding(.vertical, 6)
								}
							}
							.background(
								RoundedRectangle(cornerRadius: 10, style: .continuous)
									.fill(
										isSelected
											? (isDark ? Color(red: 0.20, green: 0.24, blue: 0.44).opacity(0.62) : Color(red: 0.24, green: 0.30, blue: 0.92).opacity(0.08))
											: ArcModalPalette.inputBoxFill(isDark: isDark)
									)
							)
							.overlay(
								RoundedRectangle(cornerRadius: 10, style: .continuous)
									.strokeBorder(
										isSelected
											? (isDark ? Color(red: 0.48, green: 0.54, blue: 1.0).opacity(0.55) : Color(red: 0.24, green: 0.30, blue: 0.92).opacity(0.40))
											: ArcModalPalette.inputBoxBorder(isDark: isDark),
										lineWidth: 0.9
									)
							)
						}
					}
				}
			}

			if viewModel.isSelectedBrowserBlocked {
				browserPermissionCallout
			}

			if let error = viewModel.manualSourceError, !error.isEmpty {
				HStack(spacing: 6) {
					Image(systemName: "exclamationmark.triangle.fill")
						.font(.system(size: 11.5))
						.foregroundColor(Color.orange)
					Text(error)
						.font(.system(size: 11.5))
						.foregroundColor(Color.orange)
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			manualPickersRow
		}
	}

	private var browserPermissionCallout: some View {
		let isSafari = viewModel.selectedBrowser?.kind == .safari
		let browserName = viewModel.selectedBrowser?.displayName ?? "Browser"
		return VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .top, spacing: 8) {
				Image(systemName: "lock.shield")
					.font(.system(size: 14, weight: .semibold))
					.foregroundColor(Color.orange)
				VStack(alignment: .leading, spacing: 2) {
					Text("Allow access to \(browserName)")
						.font(.system(size: 12.5, weight: .semibold))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
					Text(
						isSafari
							? "Grant Full Disk Access in System Settings, or choose a Safari Export (.zip)."
							: "Grant Full Disk Access in System Settings so RiArc can read \(browserName) data."
					)
						.font(.system(size: 11.5))
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
						.lineSpacing(1.5)
						.fixedSize(horizontal: false, vertical: true)
				}
			}

			HStack(spacing: 8) {
				if isSafari {
					ImportCompactPillButton(
						title: "Choose Export (.zip)…",
						symbol: "doc.zipper",
						isDark: isDark,
						isProminent: true,
						accessibilityID: "importWizardSafariExportButton"
					) {
						viewModel.pickCustomSource(.safariExportZip)
					}
				}

				ImportCompactPillButton(
					title: "Open System Settings",
					symbol: "gearshape",
					isDark: isDark,
					isProminent: !isSafari,
					accessibilityID: "importWizardOpenFDAButton"
				) {
					viewModel.openSafariFullDiskAccessSettings()
				}

				Spacer(minLength: 0)

				Button("Try Again") {
					Task { @MainActor in
						await viewModel.recheckSelectedBrowserAccess()
					}
				}
				.buttonStyle(.plain)
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				.accessibilityIdentifier("importWizardRecheckSafariButton")
			}
		}
		.padding(12)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(Color.orange.opacity(isDark ? 0.14 : 0.08))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(Color.orange.opacity(isDark ? 0.36 : 0.28), lineWidth: 0.85)
		)
	}

	private var manualPickersRow: some View {
		HStack(spacing: 8) {
			ImportCompactPillButton(
				title: "Choose Folder…",
				symbol: "folder",
				isDark: isDark,
				isProminent: false,
				accessibilityID: "importWizardPickFolderButton"
			) {
				viewModel.pickCustomSource(.customFolder)
			}

			ImportCompactPillButton(
				title: "Safari Export (.zip)…",
				symbol: "doc.zipper",
				isDark: isDark,
				isProminent: false,
				accessibilityID: "importWizardPickSafariZipButton"
			) {
				viewModel.pickCustomSource(.safariExportZip)
			}

			ImportCompactPillButton(
				title: "Bookmarks (.html)…",
				symbol: "doc.text",
				isDark: isDark,
				isProminent: false,
				accessibilityID: "importWizardPickBookmarksHTMLButton"
			) {
				viewModel.pickCustomSource(.bookmarksHTML)
			}

			Spacer(minLength: 0)
		}
	}

	private var surfaceBox: some View {
		RoundedRectangle(cornerRadius: 10, style: .continuous)
			.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
			)
	}

	private static func subtitle(for browser: DiscoveredBrowser) -> String {
		if browser.accessStatus.isBlocked {
			return browser.kind == .safari
				? "Needs permission or Safari Export (.zip)"
				: "Needs Full Disk Access"
		}
		let count = browser.profiles.count
		if count == 0 {
			return "No profiles found"
		}
		if count == 1 {
			return browser.profiles[0].displayName
		}
		return "\(count) profiles"
	}
}

// MARK: - Step 2: Configure Categories, Live Preview, Target Profile & Mode

private struct ImportWizardConfigureStepView: View {
	@ObservedObject var viewModel: ImportWizardViewModel
	let isDark: Bool

	var body: some View {
		ImportModalScrollContainer(
			maxHeight: 330,
			isDark: isDark,
			showsBottomDividerWhenOverflowing: true
		) {
			VStack(alignment: .leading, spacing: 12) {
				if !viewModel.availableWorkspaceCategories.isEmpty {
					categorySection(
						title: "Workspace & Bookmarks",
						categories: viewModel.availableWorkspaceCategories
					)
				}

				if !viewModel.availableBrowserDataCategories.isEmpty {
					categorySection(
						title: "Browser Data",
						categories: viewModel.availableBrowserDataCategories
					)
				}

				if let previewError = viewModel.previewError, !previewError.isEmpty {
					Text(previewError)
						.font(.system(size: 11.5))
						.foregroundColor(Color.orange)
						.fixedSize(horizontal: false, vertical: true)
				}

				mappingAndModeSection
			}
		}
	}

	private func categorySection(title: String, categories: [ImportCategory]) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(title)
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))

			VStack(spacing: 0) {
				ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
					if index > 0 {
						Divider()
							.opacity(isDark ? 0.16 : 0.22)
							.padding(.horizontal, 12)
					}
					VStack(alignment: .leading, spacing: 0) {
						categoryRow(category)
						if category == .extensions && viewModel.isExtensionsListExpanded {
							extensionsPreviewList
						}
					}
				}
			}
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
			)
		}
	}

	private func categoryRow(_ category: ImportCategory) -> some View {
		let isSelected = viewModel.selectedCategories.contains(category)
		let count = viewModel.previewCount(for: category)
		let canExpandExtensions = category == .extensions && !viewModel.previewExtensions.isEmpty

		return HStack(spacing: 8) {
			Button {
				viewModel.toggleCategory(category)
			} label: {
				HStack(spacing: 9) {
					Image(systemName: isSelected ? "checkmark.square.fill" : "square")
						.font(.system(size: 13.5))
						.foregroundColor(
							isSelected
								? (isDark ? Color(red: 0.45, green: 0.52, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92))
								: ArcModalPalette.mutedText(isDark: isDark)
						)

					Text(category.displayName)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

					Spacer(minLength: 8)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

			if canExpandExtensions {
				Button {
					viewModel.isExtensionsListExpanded.toggle()
				} label: {
					HStack(spacing: 3) {
						Text(viewModel.isExtensionsListExpanded ? "Hide" : "Preview")
							.font(.system(size: 11, weight: .medium))
						Image(systemName: viewModel.isExtensionsListExpanded ? "chevron.up" : "chevron.down")
							.font(.system(size: 9.5, weight: .semibold))
					}
					.foregroundColor(isDark ? Color(red: 0.62, green: 0.68, blue: 1.0) : Color(red: 0.24, green: 0.30, blue: 0.92))
				}
				.buttonStyle(.plain)
				.accessibilityIdentifier("importWizardToggleExtensionsPreview")
			}

			Group {
				if viewModel.isPreviewLoading {
					ProgressView()
						.controlSize(.mini)
						.frame(width: 16, height: 14)
				} else if let count {
					Text(count.formatted())
						.font(.system(size: 11.5, weight: .medium).monospacedDigit())
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				} else {
					Text("—")
						.font(.system(size: 11.5))
						.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
				}
			}
			.frame(minWidth: 32, alignment: .trailing)
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
	}

	private var extensionsPreviewList: some View {
		VStack(alignment: .leading, spacing: 4) {
			ForEach(viewModel.previewExtensions, id: \.extensionID) { ext in
				HStack(spacing: 8) {
					Image(systemName: "puzzlepiece.extension")
						.font(.system(size: 11))
						.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
					Text(ext.name ?? ext.extensionID)
						.font(.system(size: 11.5))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
						.lineLimit(1)
						.truncationMode(.tail)
					Spacer(minLength: 4)
					if ext.isPinned {
						Text("Pinned")
							.font(.system(size: 9.5, weight: .semibold))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
							.padding(.horizontal, 5)
							.padding(.vertical, 1.5)
							.background(Capsule().fill(isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
					}
				}
			}
		}
		.padding(.leading, 34)
		.padding(.trailing, 12)
		.padding(.bottom, 8)
	}

	private var mappingAndModeSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Destination")
				.font(.system(size: 11.5, weight: .semibold))
				.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))

			VStack(alignment: .leading, spacing: 10) {
				HStack(spacing: 10) {
					Text("Profile")
						.font(.system(size: 12.5))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
					Spacer(minLength: 8)
					Picker(
						"",
						selection: Binding<UUID?>(
							get: { viewModel.targetProfileID },
							set: { viewModel.setTargetProfileID($0) }
						)
					) {
						Text("Match or create profiles").tag(UUID?.none)
						ForEach(viewModel.existingProfilesSnapshot) { profile in
							Text(profile.name).tag(Optional(profile.id))
						}
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.frame(maxWidth: 240, alignment: .trailing)
				}

				Divider()
					.opacity(isDark ? 0.16 : 0.22)

				HStack(spacing: 10) {
					Text("Duplicates")
						.font(.system(size: 12.5))
						.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))
					Spacer(minLength: 8)
					Picker(
						"",
						selection: Binding<Bool>(
							get: {
								if case .intoNewSpace = viewModel.repeatImportMode { return true }
								return false
							},
							set: { useNewSpace in
								if useNewSpace {
									let trimmed = viewModel.newSpaceName.trimmingCharacters(in: .whitespacesAndNewlines)
									viewModel.setRepeatImportMode(.intoNewSpace(name: trimmed.isEmpty ? nil : trimmed))
								} else {
									viewModel.setRepeatImportMode(.mergeSkipDuplicates)
								}
							}
						)
					) {
						Text("Skip duplicates").tag(false)
						Text("Put in a new Space").tag(true)
					}
					.labelsHidden()
					.pickerStyle(.menu)
					.frame(maxWidth: 240, alignment: .trailing)
				}

				if case .intoNewSpace = viewModel.repeatImportMode {
					HStack(spacing: 8) {
						Text("Space name")
							.font(.system(size: 12))
							.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
						ArcModalTextField(
							text: Binding(
								get: { viewModel.newSpaceName },
								set: { viewModel.setNewSpaceName($0) }
							),
							placeholder: "Imported \(viewModel.selectedBrowser?.displayName ?? "Browser")",
							isDark: isDark,
							textColor: isDark ? NSColor(white: 0.96, alpha: 1.0) : NSColor(white: 0.10, alpha: 1.0),
							placeholderColor: isDark ? NSColor(white: 1.0, alpha: 0.36) : NSColor(white: 0.0, alpha: 0.36),
							fontSize: 12.5,
							accessibilityIdentifier: "importWizardNewSpaceNameField",
							accessibilityLabel: "New Space Name",
							onSubmit: { viewModel.startImport() },
							onCancel: { viewModel.handleEscape() }
						)
						.frame(height: 20)
						.padding(.horizontal, 8)
						.padding(.vertical, 5)
						.background(
							RoundedRectangle(cornerRadius: 6, style: .continuous)
								.fill(isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04))
						)
						.overlay(
							RoundedRectangle(cornerRadius: 6, style: .continuous)
								.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.8)
						)
					}
				}
			}
			.padding(12)
			.background(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 10, style: .continuous)
					.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
			)
		}
	}
}

// MARK: - Step 3: Live Progress & Cancellation

private struct ImportWizardProgressStepView: View {
	@ObservedObject var viewModel: ImportWizardViewModel
	let isDark: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			VStack(alignment: .leading, spacing: 6) {
				ProgressView(value: viewModel.progress?.overallFraction ?? 0.0, total: 1.0)
					.progressViewStyle(.linear)

				HStack {
					if let profileName = viewModel.progress?.currentProfileName, !profileName.isEmpty {
						Text("Profile: \(profileName)")
							.font(.system(size: 11.5))
							.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
					}
					Spacer()
					Text("\(Int(((viewModel.progress?.overallFraction ?? 0.0) * 100.0).rounded()))%")
						.font(.system(size: 11.5, weight: .semibold).monospacedDigit())
						.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				}
			}

			ImportModalScrollContainer(
				maxHeight: 280,
				isDark: isDark,
				showsBottomDividerWhenOverflowing: true
			) {
				VStack(spacing: 0) {
					ForEach(Array(viewModel.orderedProgressCategories.enumerated()), id: \.element.id) { index, category in
						if index > 0 {
							Divider()
								.opacity(isDark ? 0.16 : 0.22)
								.padding(.horizontal, 12)
						}
						let status = viewModel.progress?.categoryStatuses[category] ?? .pending
						ImportCategoryStatusRowView(category: category, status: status, isDark: isDark)
					}
				}
				.background(
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 10, style: .continuous)
						.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
				)
			}
		}
	}
}

// MARK: - Step 4: Summary

private struct ImportWizardSummaryStepView: View {
	@ObservedObject var viewModel: ImportWizardViewModel
	let isDark: Bool

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			if let metrics = viewModel.summaryMetrics {
				HStack(spacing: 10) {
					summaryStatTile(
						label: "Imported",
						value: metrics.importedCount.formatted(),
						tint: Color(red: 0.20, green: 0.78, blue: 0.38)
					)
					summaryStatTile(
						label: "Skipped",
						value: metrics.skippedDuplicatesCount.formatted(),
						tint: ArcModalPalette.secondaryText(isDark: isDark)
					)
					summaryStatTile(
						label: "Issues",
						value: (metrics.issueCategoriesCount + metrics.failedItemsCount).formatted(),
						tint: (metrics.issueCategoriesCount + metrics.failedItemsCount) > 0
							? Color.orange
							: ArcModalPalette.mutedText(isDark: isDark)
					)
				}
			}

			if let result = viewModel.result {
				ImportModalScrollContainer(
					maxHeight: 280,
					isDark: isDark,
					showsBottomDividerWhenOverflowing: true
				) {
					VStack(alignment: .leading, spacing: 10) {
						let ordered = (ImportWizardViewModel.workspaceCategoryOrder + ImportWizardViewModel.browserDataCategoryOrder)
							.filter { result.categoryStatuses[$0] != nil }

						VStack(spacing: 0) {
							ForEach(Array(ordered.enumerated()), id: \.element.id) { index, category in
								if index > 0 {
									Divider()
										.opacity(isDark ? 0.16 : 0.22)
										.padding(.horizontal, 12)
								}
								if let status = result.categoryStatuses[category] {
									ImportCategoryStatusRowView(category: category, status: status, isDark: isDark)
								}
							}
						}
						.background(
							RoundedRectangle(cornerRadius: 10, style: .continuous)
								.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
						)
						.overlay(
							RoundedRectangle(cornerRadius: 10, style: .continuous)
								.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.85)
						)

						if !result.warnings.isEmpty {
							VStack(alignment: .leading, spacing: 4) {
								Text("Details")
									.font(.system(size: 11.5, weight: .semibold))
									.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
								ForEach(Array(result.warnings.enumerated()), id: \.offset) { _, warning in
									Text("• \(warning)")
										.font(.system(size: 11))
										.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
										.fixedSize(horizontal: false, vertical: true)
								}
							}
							.padding(10)
							.frame(maxWidth: .infinity, alignment: .leading)
							.background(
								RoundedRectangle(cornerRadius: 8, style: .continuous)
									.fill(Color.orange.opacity(isDark ? 0.12 : 0.08))
							)
						}
					}
				}
			}
		}
	}

	private func summaryStatTile(label: String, value: String, tint: Color) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(value)
				.font(.system(size: 19, weight: .bold).monospacedDigit())
				.foregroundColor(tint)
			Text(label)
				.font(.system(size: 11))
				.foregroundColor(ArcModalPalette.secondaryText(isDark: isDark))
				.lineLimit(1)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.horizontal, 12)
		.padding(.vertical, 9)
		.background(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.fill(ArcModalPalette.inputBoxFill(isDark: isDark))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.strokeBorder(ArcModalPalette.inputBoxBorder(isDark: isDark), lineWidth: 0.8)
		)
	}
}

// MARK: - Shared Category Status Row

private struct ImportCategoryStatusRowView: View {
	let category: ImportCategory
	let status: ImportCategoryStatus
	let isDark: Bool

	var body: some View {
		HStack(spacing: 9) {
			statusIcon
				.frame(width: 16, height: 16)

			Text(category.displayName)
				.font(.system(size: 12.5, weight: .medium))
				.foregroundColor(ArcModalPalette.primaryText(isDark: isDark))

			Spacer(minLength: 8)

			Text(statusLabel)
				.font(.system(size: 11.5))
				.foregroundColor(statusTextColor)
				.lineLimit(1)
				.truncationMode(.tail)
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 7.5)
	}

	@ViewBuilder
	private var statusIcon: some View {
		switch status {
		case .pending:
			Image(systemName: "circle")
				.font(.system(size: 11))
				.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
		case .inProgress:
			ProgressView()
				.controlSize(.mini)
		case .completed(_, _, let failed):
			Image(systemName: failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
				.font(.system(size: 12.5))
				.foregroundColor(failed > 0 ? Color.orange : Color(red: 0.20, green: 0.78, blue: 0.38))
		case .skipped:
			Image(systemName: "minus.circle.fill")
				.font(.system(size: 12.5))
				.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
		case .blocked, .keychainDenied:
			Image(systemName: "lock.trianglebadge.exclamationmark")
				.font(.system(size: 12.5))
				.foregroundColor(Color.orange)
		case .failed:
			Image(systemName: "xmark.circle.fill")
				.font(.system(size: 12.5))
				.foregroundColor(Color(red: 0.88, green: 0.26, blue: 0.26))
		case .cancelled:
			Image(systemName: "slash.circle")
				.font(.system(size: 12.5))
				.foregroundColor(ArcModalPalette.mutedText(isDark: isDark))
		}
	}

	private var statusLabel: String {
		switch status {
		case .pending:
			return "Pending"
		case let .inProgress(completed, total):
			return total > 0 ? "\(completed.formatted()) / \(total.formatted())" : "In progress…"
		case let .completed(imported, skipped, failed):
			var parts: [String] = []
			if imported > 0 || (skipped == 0 && failed == 0) {
				parts.append("\(imported.formatted()) imported")
			}
			if skipped > 0 {
				parts.append("\(skipped.formatted()) skipped")
			}
			if failed > 0 {
				parts.append("\(failed.formatted()) failed")
			}
			return parts.joined(separator: ", ")
		case .skipped(let reason):
			return "Skipped: \(reason)"
		case .blocked:
			return "Needs permission"
		case .keychainDenied:
			return "Keychain declined"
		case .failed(let message):
			return message.isEmpty ? "Failed" : "Failed: \(message)"
		case .cancelled:
			return "Cancelled"
		}
	}

	private var statusTextColor: Color {
		switch status {
		case .completed(_, _, let failed):
			return failed > 0 ? Color.orange : ArcModalPalette.secondaryText(isDark: isDark)
		case .blocked, .keychainDenied:
			return Color.orange
		case .failed:
			return Color(red: 0.88, green: 0.26, blue: 0.26)
		default:
			return ArcModalPalette.mutedText(isDark: isDark)
		}
	}
}

// MARK: - Compact Pill Button

private struct ImportCompactPillButton: View {
	let title: String
	let symbol: String
	let isDark: Bool
	let isProminent: Bool
	var accessibilityID: String? = nil
	let action: () -> Void

	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 5) {
				Image(systemName: symbol)
					.font(.system(size: 11, weight: .medium))
				Text(title)
					.font(.system(size: 11.5, weight: isProminent ? .semibold : .medium))
					.lineLimit(1)
			}
			.foregroundColor(
				isProminent
					? Color.white.opacity(0.96)
					: ArcModalPalette.primaryText(isDark: isDark).opacity(0.90)
			)
			.padding(.horizontal, 10)
			.frame(height: 27)
			.background(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.fill(
						isProminent
							? ArcModalPalette.primaryButtonFill(isDark: isDark, hovered: hovered)
							: ArcModalPalette.secondaryButtonFill(isDark: isDark, hovered: hovered)
					)
			)
			.overlay(
				RoundedRectangle(cornerRadius: 7, style: .continuous)
					.strokeBorder(
						isProminent
							? ArcModalPalette.primaryButtonBorder(isDark: isDark, enabled: true)
							: ArcModalPalette.secondaryButtonBorder(isDark: isDark, hovered: hovered),
						lineWidth: 0.75
					)
			)
			.contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.transaction { $0.animation = nil }
		.accessibilityIdentifier(accessibilityID ?? title)
	}
}

// MARK: - Bounded Scroll Container

private struct ImportModalScrollContentHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 0

	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

private struct ImportModalScrollContainer<Content: View>: View {
	let maxHeight: CGFloat
	let isDark: Bool
	var showsBottomDividerWhenOverflowing: Bool = false
	@ViewBuilder let content: () -> Content

	@State private var measuredContentHeight: CGFloat = 0

	private var isOverflowing: Bool {
		measuredContentHeight > maxHeight + 0.5
	}

	private var resolvedHeight: CGFloat? {
		guard measuredContentHeight > 0 else { return nil }
		return min(measuredContentHeight, maxHeight)
	}

	var body: some View {
		VStack(spacing: 0) {
			ScrollView(.vertical, showsIndicators: isOverflowing) {
				content()
					.padding(.top, 2)
					.padding(.bottom, isOverflowing ? 16 : 4)
					.background(
						GeometryReader { proxy in
							Color.clear.preference(
								key: ImportModalScrollContentHeightKey.self,
								value: proxy.size.height
							)
						}
					)
					.arcOverlayScrollbars(isDark: isDark, subtleSidebarScroller: true)
			}
			.frame(height: resolvedHeight)
			.frame(maxHeight: maxHeight)
			.mask(
				VStack(spacing: 0) {
					Color.black
					if isOverflowing {
						LinearGradient(
							colors: [.black, .clear],
							startPoint: .top,
							endPoint: .bottom
						)
						.frame(height: 18)
					}
				}
			)
			.onPreferenceChange(ImportModalScrollContentHeightKey.self) { height in
				let rounded = ceil(height)
				if abs(rounded - measuredContentHeight) > 0.5 {
					var transaction = Transaction()
					transaction.disablesAnimations = true
					withTransaction(transaction) {
						measuredContentHeight = rounded
					}
				}
			}

			if showsBottomDividerWhenOverflowing && isOverflowing {
				Rectangle()
					.fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
					.frame(height: 0.75)
					.padding(.top, 2)
			}
		}
	}
}

// MARK: - Presenter

enum ImportWizardModalPresenter {
	@discardableResult
	static func present(
		in window: NSWindow,
		viewModel: ImportWizardViewModel,
		onDismiss: (() -> Void)? = nil
	) -> ArcModalOverlayHostView? {
		var dismissClosure: (() -> Void)?
		let overlay = ArcModalPresenter.present(
			in: window,
			id: .importWizard,
			accessibilityIdentifier: "importWizardModalOverlay",
			focusOverlayImmediately: true
		) { dismissOverlay in
			var didDismiss = false
			dismissClosure = {
				guard !didDismiss else { return }
				didDismiss = true
				dismissOverlay()
				onDismiss?()
			}
			viewModel.onRequestDismiss = dismissClosure
			return ImportWizardModalView(
				viewModel: viewModel,
				onDismiss: {
					dismissClosure?()
				}
			)
		}

		// Override Escape/Return/DisplacedCancel so Escape cannot accidentally dismiss
		// an active import run and Return advances/confirms the current wizard step.
		if let overlay {
			overlay.onEscape = { [weak viewModel] in
				guard let viewModel else { return }
				if viewModel.canDismissOutside {
					viewModel.handleEscape()
				}
			}
			overlay.canConfirm = { [weak viewModel] in
				viewModel?.canConfirmWithReturn ?? false
			}
			overlay.onConfirm = { [weak viewModel] in
				viewModel?.handlePrimaryAction()
			}
			overlay.onDisplacedCancel = { [weak viewModel] in
				viewModel?.cancelAndCleanup()
				onDismiss?()
			}
		}
		return overlay
	}

	static func dismiss(in window: NSWindow, animated: Bool = true) {
		if ArcModalPresenter.activeModalID(in: window) == .importWizard {
			ArcModalPresenter.dismiss(in: window, animated: animated)
		}
	}

	static func isPresented(in window: NSWindow) -> Bool {
		ArcModalPresenter.activeModalID(in: window) == .importWizard
	}
}
