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
					.padding(.top, 4)
			}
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
				ScrollView {
					VStack(spacing: 6) {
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
									.padding(.vertical, 9)
									.contentShape(Rectangle())
								}
								.buttonStyle(.plain)

								if isSelected && browser.accessStatus.isAccessible && !browser.profiles.isEmpty {
									Divider()
										.opacity(isDark ? 0.18 : 0.28)
										.padding(.horizontal, 12)

									VStack(alignment: .leading, spacing: 4) {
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
												.padding(.vertical, 3)
												.contentShape(Rectangle())
											}
											.buttonStyle(.plain)
										}
									}
									.padding(.horizontal, 16)
									.padding(.vertical, 8)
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
					.padding(.vertical, 1)
				}
				.frame(maxHeight: 220)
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
		ScrollView {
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
			.padding(.vertical, 1)
		}
		.frame(maxHeight: 330)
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

			ScrollView {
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
			.frame(maxHeight: 240)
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
				ScrollView {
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
					.padding(.vertical, 1)
				}
				.frame(maxHeight: 240)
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
		.arcHoverTransition(value: hovered)
		.accessibilityIdentifier(accessibilityID ?? title)
	}
}

// MARK: - Monochrome Browser Brand Silhouette Icons

enum ImportBrowserBrandGlyphKind: Equatable, Hashable, CaseIterable {
	case arc
	case chrome
	case safari
	case firefox
	case brave
	case edge
	case vivaldi
	case htmlBookmarks
	case customFolder

	init(browserKind: ImportBrowserKind) {
		switch browserKind {
		case .arc:
			self = .arc
		case .chrome, .chromeBeta, .chromeCanary, .chromium:
			self = .chrome
		case .safari, .safariExport:
			self = .safari
		case .firefox:
			self = .firefox
		case .brave:
			self = .brave
		case .edge:
			self = .edge
		case .vivaldi:
			self = .vivaldi
		case .htmlBookmarks:
			self = .htmlBookmarks
		case .custom:
			self = .customFolder
		}
	}
}

struct ImportBrowserBrandShape: Shape {
	let glyph: ImportBrowserBrandGlyphKind

	init(kind: ImportBrowserKind) {
		self.glyph = ImportBrowserBrandGlyphKind(browserKind: kind)
	}

	init(glyph: ImportBrowserBrandGlyphKind) {
		self.glyph = glyph
	}

	func path(in rect: CGRect) -> Path {
		let side = min(rect.width, rect.height)
		guard side > 0 else { return Path() }
		let scale = side / 24.0
		let originX = rect.midX - side * 0.5
		let originY = rect.midY - side * 0.5

		var rawPath: Path
		switch glyph {
		case .arc:
			rawPath = Self.arcPath()
		case .chrome:
			rawPath = Self.chromePath()
		case .safari:
			rawPath = Self.safariPath()
		case .firefox:
			rawPath = Self.firefoxPath()
		case .brave:
			rawPath = Self.bravePath()
		case .edge:
			rawPath = Self.edgePath()
		case .vivaldi:
			rawPath = Self.vivaldiPath()
		case .htmlBookmarks:
			rawPath = Self.htmlBookmarksPath()
		case .customFolder:
			rawPath = Self.customFolderPath()
		}

		let transform = CGAffineTransform(translationX: originX, y: originY)
			.scaledBy(x: scale, y: scale)
		return rawPath.applying(transform)
	}

	// Stylized Arc "A" arch brand silhouette on a 24x24 grid.
	private static func arcPath() -> Path {
		var p = Path()

		// Outer arch and sweeping legs
		p.move(to: CGPoint(x: 12.0, y: 2.3))
		p.addCurve(
			to: CGPoint(x: 20.9, y: 19.3),
			control1: CGPoint(x: 15.6, y: 2.3),
			control2: CGPoint(x: 18.8, y: 9.8)
		)
		p.addCurve(
			to: CGPoint(x: 19.6, y: 21.3),
			control1: CGPoint(x: 21.3, y: 20.4),
			control2: CGPoint(x: 20.7, y: 21.3)
		)
		p.addLine(to: CGPoint(x: 17.5, y: 21.3))
		p.addCurve(
			to: CGPoint(x: 16.0, y: 20.1),
			control1: CGPoint(x: 16.7, y: 21.3),
			control2: CGPoint(x: 16.3, y: 20.8)
		)
		p.addCurve(
			to: CGPoint(x: 12.0, y: 15.4),
			control1: CGPoint(x: 15.0, y: 17.1),
			control2: CGPoint(x: 13.7, y: 15.4)
		)
		p.addCurve(
			to: CGPoint(x: 8.0, y: 20.1),
			control1: CGPoint(x: 10.3, y: 15.4),
			control2: CGPoint(x: 9.0, y: 17.1)
		)
		p.addCurve(
			to: CGPoint(x: 6.5, y: 21.3),
			control1: CGPoint(x: 7.7, y: 20.8),
			control2: CGPoint(x: 7.3, y: 21.3)
		)
		p.addLine(to: CGPoint(x: 4.4, y: 21.3))
		p.addCurve(
			to: CGPoint(x: 3.1, y: 19.3),
			control1: CGPoint(x: 3.3, y: 21.3),
			control2: CGPoint(x: 2.7, y: 20.4)
		)
		p.addCurve(
			to: CGPoint(x: 12.0, y: 2.3),
			control1: CGPoint(x: 5.2, y: 9.8),
			control2: CGPoint(x: 8.4, y: 2.3)
		)
		p.closeSubpath()

		// Inner upper arch aperture (cutout via even-odd fill)
		p.move(to: CGPoint(x: 12.0, y: 6.9))
		p.addCurve(
			to: CGPoint(x: 14.8, y: 12.6),
			control1: CGPoint(x: 13.4, y: 6.9),
			control2: CGPoint(x: 14.4, y: 10.2)
		)
		p.addCurve(
			to: CGPoint(x: 9.2, y: 12.6),
			control1: CGPoint(x: 13.2, y: 11.8),
			control2: CGPoint(x: 10.8, y: 11.8)
		)
		p.addCurve(
			to: CGPoint(x: 12.0, y: 6.9),
			control1: CGPoint(x: 9.6, y: 10.2),
			control2: CGPoint(x: 10.6, y: 6.9)
		)
		p.closeSubpath()

		return p
	}

	// Concentric circle + 3-spoke tangent wheel silhouette for Chrome / Chromium family.
	private static func chromePath() -> Path {
		var p = Path()
		let center = CGPoint(x: 12.0, y: 12.0)
		let outerR: CGFloat = 10.2
		let ringR: CGFloat = 5.0
		let dotR: CGFloat = 3.6
		let gap: CGFloat = 1.1

		// Center core dot
		p.addEllipse(in: CGRect(
			x: center.x - dotR,
			y: center.y - dotR,
			width: dotR * 2,
			height: dotR * 2
		))

		// Three 120-degree tangent petals
		let twoPiThirds = CGFloat.pi * 2.0 / 3.0
		let innerShiftAngle = acos((ringR - gap) / ringR)
		let outerLeadAngle = acos((ringR - gap) / outerR)
		let outerTrailAngle = acos(ringR / outerR)

		for k in 0..<3 {
			let thetaTrail = -CGFloat.pi / 2.0 + CGFloat(k) * twoPiThirds
			let thetaLead = thetaTrail - twoPiThirds

			let pInnerStart = CGPoint(
				x: center.x + ringR * cos(thetaLead + innerShiftAngle),
				y: center.y + ringR * sin(thetaLead + innerShiftAngle)
			)
			let pOuterStart = CGPoint(
				x: center.x + outerR * cos(thetaLead + outerLeadAngle),
				y: center.y + outerR * sin(thetaLead + outerLeadAngle)
			)
			let pInnerEnd = CGPoint(
				x: center.x + ringR * cos(thetaTrail),
				y: center.y + ringR * sin(thetaTrail)
			)

			p.move(to: pInnerStart)
			p.addLine(to: pOuterStart)
			p.addArc(
				center: center,
				radius: outerR,
				startAngle: .radians(Double(thetaLead + outerLeadAngle)),
				endAngle: .radians(Double(thetaTrail + outerTrailAngle)),
				clockwise: false
			)
			p.addLine(to: pInnerEnd)
			p.addArc(
				center: center,
				radius: ringR,
				startAngle: .radians(Double(thetaTrail)),
				endAngle: .radians(Double(thetaLead + innerShiftAngle)),
				clockwise: true
			)
			p.closeSubpath()
		}

		return p
	}

	// Monochrome Safari compass dial and tilted two-tone needle silhouette.
	private static func safariPath() -> Path {
		var p = Path()
		let center = CGPoint(x: 12.0, y: 12.0)

		// Outer compass ring (even-odd hollow ring)
		let outerR: CGFloat = 10.2
		let innerR: CGFloat = 8.65
		p.addEllipse(in: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2))
		p.addEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))

		// Four crisp cardinal ticks protruding inward
		p.addRect(CGRect(x: 11.45, y: 3.1, width: 1.1, height: 1.85))
		p.addRect(CGRect(x: 11.45, y: 19.05, width: 1.1, height: 1.85))
		p.addRect(CGRect(x: 3.1, y: 11.45, width: 1.85, height: 1.1))
		p.addRect(CGRect(x: 19.05, y: 11.45, width: 1.85, height: 1.1))

		// Tilted diamond compass needle pointing NE
		p.move(to: CGPoint(x: 17.35, y: 6.65))
		p.addLine(to: CGPoint(x: 13.75, y: 13.75))
		p.addLine(to: CGPoint(x: 6.65, y: 17.35))
		p.addLine(to: CGPoint(x: 10.25, y: 10.25))
		p.closeSubpath()

		// Hollow SW half of the needle for Safari's iconic contrast
		p.move(to: CGPoint(x: 8.6, y: 15.4))
		p.addLine(to: CGPoint(x: 11.0, y: 11.0))
		p.addLine(to: CGPoint(x: 13.0, y: 13.0))
		p.closeSubpath()

		return p
	}

	// Recognizable Firefox curling fox-and-globe silhouette.
	private static func firefoxPath() -> Path {
		var p = Path()

		// Outer sweeping fox tail, tufted right flame, and curling head with ears & snout
		p.move(to: CGPoint(x: 20.9, y: 8.6))
		p.addCurve(
			to: CGPoint(x: 19.3, y: 4.5),
			control1: CGPoint(x: 20.5, y: 6.9),
			control2: CGPoint(x: 19.9, y: 5.5)
		)
		p.addCurve(
			to: CGPoint(x: 16.4, y: 2.3),
			control1: CGPoint(x: 18.4, y: 3.4),
			control2: CGPoint(x: 17.5, y: 2.7)
		)
		// Sweeping flame tail tip curving inward
		p.addCurve(
			to: CGPoint(x: 17.2, y: 6.4),
			control1: CGPoint(x: 17.1, y: 3.8),
			control2: CGPoint(x: 17.5, y: 5.1)
		)
		p.addCurve(
			to: CGPoint(x: 14.8, y: 8.6),
			control1: CGPoint(x: 16.9, y: 7.5),
			control2: CGPoint(x: 16.0, y: 8.2)
		)
		// Inner curve around the globe on the right and bottom
		p.addCurve(
			to: CGPoint(x: 16.9, y: 12.5),
			control1: CGPoint(x: 16.1, y: 9.5),
			control2: CGPoint(x: 16.9, y: 10.9)
		)
		p.addCurve(
			to: CGPoint(x: 11.9, y: 17.2),
			control1: CGPoint(x: 16.9, y: 15.2),
			control2: CGPoint(x: 14.7, y: 17.2)
		)
		p.addCurve(
			to: CGPoint(x: 7.5, y: 12.4),
			control1: CGPoint(x: 9.2, y: 17.2),
			control2: CGPoint(x: 7.5, y: 15.1)
		)
		// Fox snout reaching inward over the globe
		p.addCurve(
			to: CGPoint(x: 10.4, y: 9.3),
			control1: CGPoint(x: 7.5, y: 10.6),
			control2: CGPoint(x: 8.8, y: 9.6)
		)
		p.addCurve(
			to: CGPoint(x: 13.4, y: 7.9),
			control1: CGPoint(x: 11.6, y: 9.0),
			control2: CGPoint(x: 12.8, y: 8.5)
		)
		p.addCurve(
			to: CGPoint(x: 10.2, y: 5.4),
			control1: CGPoint(x: 12.6, y: 6.7),
			control2: CGPoint(x: 11.5, y: 5.8)
		)
		// Pointed left ear and head crown
		p.addCurve(
			to: CGPoint(x: 8.3, y: 2.5),
			control1: CGPoint(x: 9.4, y: 4.5),
			control2: CGPoint(x: 8.8, y: 3.4)
		)
		p.addCurve(
			to: CGPoint(x: 5.1, y: 4.8),
			control1: CGPoint(x: 6.8, y: 2.9),
			control2: CGPoint(x: 5.8, y: 3.8)
		)
		p.addCurve(
			to: CGPoint(x: 2.3, y: 12.2),
			control1: CGPoint(x: 3.2, y: 6.9),
			control2: CGPoint(x: 2.3, y: 9.4)
		)
		p.addCurve(
			to: CGPoint(x: 12.1, y: 21.8),
			control1: CGPoint(x: 2.3, y: 17.6),
			control2: CGPoint(x: 6.6, y: 21.8)
		)
		p.addCurve(
			to: CGPoint(x: 21.7, y: 12.2),
			control1: CGPoint(x: 17.6, y: 21.8),
			control2: CGPoint(x: 21.7, y: 17.5)
		)
		p.addCurve(
			to: CGPoint(x: 20.9, y: 8.6),
			control1: CGPoint(x: 21.7, y: 10.9),
			control2: CGPoint(x: 21.4, y: 9.6)
		)
		p.closeSubpath()

		// Inner globe nestled inside the curling fox
		p.addEllipse(in: CGRect(x: 9.3, y: 10.1, width: 5.6, height: 5.6))

		return p
	}

	// Recognizable Brave faceted lion-shield silhouette.
	private static func bravePath() -> Path {
		var p = Path()

		// Symmetrical outer lion-shield contour
		p.move(to: CGPoint(x: 12.0, y: 2.4))
		p.addLine(to: CGPoint(x: 15.4, y: 3.4))
		p.addLine(to: CGPoint(x: 18.3, y: 2.9))
		p.addLine(to: CGPoint(x: 19.4, y: 5.6))
		p.addLine(to: CGPoint(x: 20.8, y: 7.7))
		p.addLine(to: CGPoint(x: 19.6, y: 13.8))
		p.addLine(to: CGPoint(x: 17.4, y: 17.8))
		p.addLine(to: CGPoint(x: 12.0, y: 21.7))
		p.addLine(to: CGPoint(x: 6.6, y: 17.8))
		p.addLine(to: CGPoint(x: 4.4, y: 13.8))
		p.addLine(to: CGPoint(x: 3.2, y: 7.7))
		p.addLine(to: CGPoint(x: 4.6, y: 5.6))
		p.addLine(to: CGPoint(x: 5.7, y: 2.9))
		p.addLine(to: CGPoint(x: 8.6, y: 3.4))
		p.closeSubpath()

		// Left geometric brow and eye cutout
		p.move(to: CGPoint(x: 6.8, y: 8.6))
		p.addLine(to: CGPoint(x: 10.6, y: 9.9))
		p.addLine(to: CGPoint(x: 9.7, y: 11.6))
		p.addLine(to: CGPoint(x: 7.3, y: 10.4))
		p.closeSubpath()

		// Right geometric brow and eye cutout
		p.move(to: CGPoint(x: 17.2, y: 8.6))
		p.addLine(to: CGPoint(x: 16.7, y: 10.4))
		p.addLine(to: CGPoint(x: 14.3, y: 11.6))
		p.addLine(to: CGPoint(x: 13.4, y: 9.9))
		p.closeSubpath()

		// Nose bridge and triangular lion snout cutout
		p.move(to: CGPoint(x: 12.0, y: 11.4))
		p.addLine(to: CGPoint(x: 14.2, y: 14.2))
		p.addLine(to: CGPoint(x: 12.0, y: 17.4))
		p.addLine(to: CGPoint(x: 9.8, y: 14.2))
		p.closeSubpath()

		return p
	}

	// Recognizable Microsoft Edge wave-swirl silhouette.
	private static func edgePath() -> Path {
		var p = Path()

		// Sweeping modern Edge wave cresting over the top and curling clockwise
		p.move(to: CGPoint(x: 20.8, y: 16.4))
		p.addCurve(
			to: CGPoint(x: 11.7, y: 21.8),
			control1: CGPoint(x: 19.1, y: 19.9),
			control2: CGPoint(x: 15.7, y: 21.8)
		)
		p.addCurve(
			to: CGPoint(x: 2.2, y: 12.1),
			control1: CGPoint(x: 6.2, y: 21.8),
			control2: CGPoint(x: 2.2, y: 17.6)
		)
		p.addCurve(
			to: CGPoint(x: 12.1, y: 2.2),
			control1: CGPoint(x: 2.2, y: 6.5),
			control2: CGPoint(x: 6.6, y: 2.2)
		)
		p.addCurve(
			to: CGPoint(x: 21.8, y: 11.4),
			control1: CGPoint(x: 17.6, y: 2.2),
			control2: CGPoint(x: 21.8, y: 6.2)
		)
		// Breaking wave crest curling inward on the right
		p.addCurve(
			to: CGPoint(x: 17.4, y: 15.2),
			control1: CGPoint(x: 21.8, y: 13.7),
			control2: CGPoint(x: 19.9, y: 15.2)
		)
		p.addCurve(
			to: CGPoint(x: 13.0, y: 13.6),
			control1: CGPoint(x: 15.6, y: 15.2),
			control2: CGPoint(x: 14.0, y: 14.5)
		)
		// Vortex center curl sweeping up-left and down-right
		p.addCurve(
			to: CGPoint(x: 15.2, y: 10.9),
			control1: CGPoint(x: 14.2, y: 13.1),
			control2: CGPoint(x: 15.2, y: 12.1)
		)
		p.addCurve(
			to: CGPoint(x: 11.7, y: 7.8),
			control1: CGPoint(x: 15.2, y: 9.1),
			control2: CGPoint(x: 13.7, y: 7.8)
		)
		p.addCurve(
			to: CGPoint(x: 7.6, y: 12.1),
			control1: CGPoint(x: 9.3, y: 7.8),
			control2: CGPoint(x: 7.6, y: 9.6)
		)
		p.addCurve(
			to: CGPoint(x: 12.7, y: 17.5),
			control1: CGPoint(x: 7.6, y: 15.3),
			control2: CGPoint(x: 9.8, y: 17.5)
		)
		p.addCurve(
			to: CGPoint(x: 19.3, y: 15.7),
			control1: CGPoint(x: 15.2, y: 17.5),
			control2: CGPoint(x: 17.5, y: 16.8)
		)
		p.addCurve(
			to: CGPoint(x: 20.8, y: 16.4),
			control1: CGPoint(x: 20.1, y: 15.2),
			control2: CGPoint(x: 21.1, y: 15.8)
		)
		p.closeSubpath()

		return p
	}

	// Recognizable Vivaldi rounded-squircle badge with stylized "V" cutout.
	private static func vivaldiPath() -> Path {
		var p = Path()

		// Outer rounded squircle
		p.addRoundedRect(
			in: CGRect(x: 2.5, y: 2.5, width: 19.0, height: 19.0),
			cornerSize: CGSize(width: 5.2, height: 5.2)
		)

		// Stylized curved "V" cutout (even-odd fill)
		p.move(to: CGPoint(x: 7.4, y: 7.2))
		p.addCurve(
			to: CGPoint(x: 9.5, y: 8.2),
			control1: CGPoint(x: 8.3, y: 7.0),
			control2: CGPoint(x: 9.1, y: 7.4)
		)
		p.addLine(to: CGPoint(x: 12.1, y: 13.8))
		p.addCurve(
			to: CGPoint(x: 14.8, y: 10.8),
			control1: CGPoint(x: 13.6, y: 13.4),
			control2: CGPoint(x: 14.9, y: 12.2)
		)
		p.addCurve(
			to: CGPoint(x: 14.3, y: 8.1),
			control1: CGPoint(x: 14.7, y: 9.8),
			control2: CGPoint(x: 14.1, y: 9.0)
		)
		p.addCurve(
			to: CGPoint(x: 16.6, y: 7.1),
			control1: CGPoint(x: 14.6, y: 7.2),
			control2: CGPoint(x: 15.7, y: 6.7)
		)
		p.addCurve(
			to: CGPoint(x: 17.5, y: 9.8),
			control1: CGPoint(x: 17.5, y: 7.6),
			control2: CGPoint(x: 17.9, y: 8.7)
		)
		p.addLine(to: CGPoint(x: 13.4, y: 17.4))
		p.addCurve(
			to: CGPoint(x: 10.6, y: 17.4),
			control1: CGPoint(x: 12.8, y: 18.4),
			control2: CGPoint(x: 11.2, y: 18.4)
		)
		p.addLine(to: CGPoint(x: 6.4, y: 9.4))
		p.addCurve(
			to: CGPoint(x: 7.4, y: 7.2),
			control1: CGPoint(x: 5.9, y: 8.4),
			control2: CGPoint(x: 6.5, y: 7.4)
		)
		p.closeSubpath()

		return p
	}

	// Clean monochrome bookmark-document glyph for Bookmarks HTML imports.
	private static func htmlBookmarksPath() -> Path {
		var p = Path()

		// Rounded bookmark ribbon silhouette
		p.move(to: CGPoint(x: 6.2, y: 3.0))
		p.addLine(to: CGPoint(x: 17.8, y: 3.0))
		p.addCurve(
			to: CGPoint(x: 19.6, y: 4.8),
			control1: CGPoint(x: 18.8, y: 3.0),
			control2: CGPoint(x: 19.6, y: 3.8)
		)
		p.addLine(to: CGPoint(x: 19.6, y: 20.5))
		p.addCurve(
			to: CGPoint(x: 18.0, y: 21.1),
			control1: CGPoint(x: 19.6, y: 21.2),
			control2: CGPoint(x: 18.7, y: 21.6)
		)
		p.addLine(to: CGPoint(x: 12.0, y: 16.8))
		p.addLine(to: CGPoint(x: 6.0, y: 21.1))
		p.addCurve(
			to: CGPoint(x: 4.4, y: 20.5),
			control1: CGPoint(x: 5.3, y: 21.6),
			control2: CGPoint(x: 4.4, y: 21.2)
		)
		p.addLine(to: CGPoint(x: 4.4, y: 4.8))
		p.addCurve(
			to: CGPoint(x: 6.2, y: 3.0),
			control1: CGPoint(x: 4.4, y: 3.8),
			control2: CGPoint(x: 5.2, y: 3.0)
		)
		p.closeSubpath()

		// Clean horizontal bookmark lines cutout
		p.addRoundedRect(
			in: CGRect(x: 8.0, y: 7.4, width: 8.0, height: 1.5),
			cornerSize: CGSize(width: 0.75, height: 0.75)
		)
		p.addRoundedRect(
			in: CGRect(x: 8.0, y: 10.6, width: 5.4, height: 1.5),
			cornerSize: CGSize(width: 0.75, height: 0.75)
		)

		return p
	}

	// Clean monochrome folder glyph for custom directory imports.
	private static func customFolderPath() -> Path {
		var p = Path()

		p.move(to: CGPoint(x: 4.2, y: 4.8))
		p.addLine(to: CGPoint(x: 9.4, y: 4.8))
		p.addCurve(
			to: CGPoint(x: 11.0, y: 5.6),
			control1: CGPoint(x: 10.1, y: 4.8),
			control2: CGPoint(x: 10.6, y: 5.1)
		)
		p.addLine(to: CGPoint(x: 12.2, y: 7.1))
		p.addLine(to: CGPoint(x: 19.8, y: 7.1))
		p.addCurve(
			to: CGPoint(x: 21.6, y: 8.9),
			control1: CGPoint(x: 20.8, y: 7.1),
			control2: CGPoint(x: 21.6, y: 7.9)
		)
		p.addLine(to: CGPoint(x: 21.6, y: 17.8))
		p.addCurve(
			to: CGPoint(x: 19.8, y: 19.6),
			control1: CGPoint(x: 21.6, y: 18.8),
			control2: CGPoint(x: 20.8, y: 19.6)
		)
		p.addLine(to: CGPoint(x: 4.2, y: 19.6))
		p.addCurve(
			to: CGPoint(x: 2.4, y: 17.8),
			control1: CGPoint(x: 3.2, y: 19.6),
			control2: CGPoint(x: 2.4, y: 18.8)
		)
		p.addLine(to: CGPoint(x: 2.4, y: 6.6))
		p.addCurve(
			to: CGPoint(x: 4.2, y: 4.8),
			control1: CGPoint(x: 2.4, y: 5.6),
			control2: CGPoint(x: 3.2, y: 4.8)
		)
		p.closeSubpath()

		return p
	}
}

struct ImportBrowserBrandIconView: View {
	let kind: ImportBrowserKind
	var glyphSize: CGFloat = 20
	var boxSize: CGFloat = 24
	let foregroundColor: Color

	var body: some View {
		ImportBrowserBrandShape(kind: kind)
			.fill(foregroundColor, style: FillStyle(eoFill: true, antialiased: true))
			.frame(width: glyphSize, height: glyphSize)
			.frame(width: boxSize, height: boxSize)
			.accessibilityHidden(true)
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
