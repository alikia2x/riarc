import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DownloadDateSection: Identifiable, Equatable {
	let id: Date
	let dayStart: Date
	let title: String
	let downloads: [DownloadRecord]
}

enum DownloadFileIcon {
	static func icon(for record: DownloadRecord) -> NSImage {
		let path = record.targetPath.trimmingCharacters(in: .whitespacesAndNewlines)
		if !path.isEmpty && FileManager.default.fileExists(atPath: path) {
			return NSWorkspace.shared.icon(forFile: path)
		}
		let ext = (record.fileName as NSString).pathExtension
		if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
			return NSWorkspace.shared.icon(for: utType)
		}
		if !path.isEmpty {
			return NSWorkspace.shared.icon(forFile: path)
		}
		return NSWorkspace.shared.icon(for: .data)
	}
}

private enum DownloadFormatting {
	static let byteFormatter: ByteCountFormatter = {
		let formatter = ByteCountFormatter()
		formatter.countStyle = .file
		return formatter
	}()

	static let abbreviatedRelativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .abbreviated
		return formatter
	}()

	static let fullRelativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()

	static func byteSummary(for record: DownloadRecord) -> String {
		let received = byteFormatter.string(fromByteCount: max(0, record.receivedBytes))
		if record.totalBytes > 0 {
			let total = byteFormatter.string(fromByteCount: record.totalBytes)
			if record.state == .completed && record.receivedBytes >= record.totalBytes {
				return total
			}
			return "\(received) / \(total)"
		}
		return record.receivedBytes > 0 ? received : ""
	}

	static func hoverTimestamp(for record: DownloadRecord, relativeTo now: Date = Date()) -> String {
		switch record.state {
		case .inProgress:
			let bytes = byteSummary(for: record)
			if record.isPaused {
				return bytes.isEmpty ? "Paused" : "\(bytes) · Paused"
			}
			return bytes.isEmpty ? "Downloading" : bytes
		case .completed:
			let elapsed = now.timeIntervalSince(record.updatedAt)
			if elapsed < 45 {
				return "Just now"
			}
			return fullRelativeFormatter.localizedString(for: record.updatedAt, relativeTo: now)
		case .cancelled:
			return "Cancelled"
		case .failed:
			return "Failed"
		}
	}

	static func statusSummary(for record: DownloadRecord, relativeTo now: Date = Date()) -> String {
		let bytes = byteSummary(for: record)
		switch record.state {
		case .inProgress:
			if record.isPaused {
				return bytes.isEmpty ? "Paused" : "\(bytes) · Paused"
			}
			return bytes.isEmpty ? "Downloading" : bytes
		case .completed:
			let elapsed = now.timeIntervalSince(record.updatedAt)
			let relative = elapsed < 45
				? "Just now"
				: abbreviatedRelativeFormatter.localizedString(for: record.updatedAt, relativeTo: now)
			return bytes.isEmpty ? relative : "\(bytes) · \(relative)"
		case .cancelled:
			return "Cancelled"
		case .failed:
			return "Failed"
		}
	}
}

private struct FinderDragModifier: ViewModifier {
	let record: DownloadRecord

	@ViewBuilder
	func body(content: Content) -> some View {
		if record.finderDragURL != nil {
			content.onDrag {
				SidebarViewModel.finderItemProvider(for: record) ?? NSItemProvider()
			}
		} else {
			content
		}
	}
}

struct SidebarDownloadsStackView: View {
	@ObservedObject var model: SidebarViewModel
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var stackItems: [DownloadRecord] {
		model.snapshot.stackDownloads
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			ForEach(stackItems) { record in
				DownloadStackCardView(
					record: record,
					colors: colors,
					onPause: { model.pauseDownload(record.id) },
					onResume: { model.resumeDownload(record.id) },
					onCancel: { model.cancelDownload(record.id) },
					onOpen: {
						model.openDownload(record.id)
						model.dismissLibraryHoverStack()
					},
					onReveal: {
						model.revealDownload(record.id)
						model.dismissLibraryHoverStack()
					},
					onDismiss: { model.dismissStackDownload(record.id) }
				)
			}
		}
		.padding(.horizontal, 10)
		.padding(.top, 10)
		.padding(.bottom, 6)
		.background(
			LinearGradient(
				colors: [
					Color.clear,
					Color(nsColor: colors.isDark ? NSColor.black.withAlphaComponent(0.32) : NSColor.white.withAlphaComponent(0.45))
				],
				startPoint: .top,
				endPoint: .bottom
			)
		)
		.onHover { model.libraryHoverStackHoverChanged($0) }
		.animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: stackItems.map(\.id))
	}
}

private struct DownloadStackCardView: View {
	let record: DownloadRecord
	let colors: BrowserColors
	let onPause: () -> Void
	let onResume: () -> Void
	let onCancel: () -> Void
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onDismiss: () -> Void

	@State private var hovered = false

	private var canOpenOrDrag: Bool {
		record.finderDragURL != nil
	}

	private var cardFill: Color {
		if colors.isDark {
			return Color(nsColor: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: hovered ? 0.96 : 0.90))
		}
		return Color(nsColor: NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: hovered ? 0.98 : 0.92))
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 5) {
			HStack(spacing: 9) {
				Image(nsImage: DownloadFileIcon.icon(for: record))
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: 28, height: 28)
					.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 2) {
					Text(record.fileName)
						.font(.system(size: 12, weight: .medium))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.middle)

					Text(DownloadFormatting.hoverTimestamp(for: record))
						.font(.system(size: 10.5))
						.foregroundColor(Color(nsColor: colors.secondaryText))
						.lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.onTapGesture {
					if canOpenOrDrag {
						onOpen()
					}
				}

				if record.state == .inProgress || hovered {
					HStack(spacing: 2) {
						if record.state == .inProgress {
							Button {
								if record.isPaused {
									onResume()
								} else {
									onPause()
								}
							} label: {
								Image(systemName: record.isPaused ? "play.fill" : "pause.fill")
									.font(.system(size: 10))
									.foregroundColor(Color(nsColor: colors.toolbarIcon))
									.frame(width: 18, height: 18)
							}
							.buttonStyle(.plain)
							.help(record.isPaused ? "Resume Download" : "Pause Download")
							.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

							Button(action: onCancel) {
								Image(systemName: "xmark")
									.font(.system(size: 9.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 18, height: 18)
							}
							.buttonStyle(.plain)
							.help("Cancel Download")
							.accessibilityLabel(Text("Cancel \(record.fileName)"))
						} else {
							if canOpenOrDrag {
								Button(action: onReveal) {
									Image(systemName: "folder")
										.font(.system(size: 10.5))
										.foregroundColor(Color(nsColor: colors.toolbarIcon))
										.frame(width: 18, height: 18)
								}
								.buttonStyle(.plain)
								.help("Reveal in Finder")
								.accessibilityLabel(Text("Reveal \(record.fileName) in Finder"))
							}

							Button(action: onDismiss) {
								Image(systemName: "xmark")
									.font(.system(size: 9.5, weight: .medium))
									.foregroundColor(Color(nsColor: colors.closeIcon))
									.frame(width: 18, height: 18)
							}
							.buttonStyle(.plain)
							.help("Dismiss")
							.accessibilityLabel(Text("Dismiss \(record.fileName)"))
						}
					}
				}
			}

			if record.state == .inProgress {
				if let fraction = record.progressFraction {
					ProgressView(value: fraction, total: 1.0)
						.progressViewStyle(.linear)
						.controlSize(.mini)
				} else {
					ProgressView()
						.progressViewStyle(.linear)
						.controlSize(.mini)
				}
			}
		}
		.padding(.horizontal, 9)
		.padding(.vertical, 7)
		.background(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.fill(cardFill)
		)
		.overlay(
			RoundedRectangle(cornerRadius: 10, style: .continuous)
				.strokeBorder(Color(nsColor: colors.border), lineWidth: 0.5)
		)
		.shadow(color: Color.black.opacity(colors.isDark ? 0.34 : 0.14), radius: 8, x: 0, y: 3)
		.onHover { hovered = $0 }
		.modifier(FinderDragModifier(record: record))
	}
}

struct SidebarFullDownloadsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@Environment(\.colorScheme) private var colorScheme
	@State private var searchQuery = ""

	static func groupByDate(
		_ downloads: [DownloadRecord],
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [DownloadDateSection] {
		guard !downloads.isEmpty else { return [] }
		let referenceDayStart = calendar.startOfDay(for: referenceDate)
		let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: referenceDayStart)
		let referenceYear = calendar.component(.year, from: referenceDate)

		let sameYearFormatter = DateFormatter()
		sameYearFormatter.calendar = calendar
		sameYearFormatter.timeZone = calendar.timeZone
		sameYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		sameYearFormatter.dateFormat = "EEEE, MMM d"

		let priorYearFormatter = DateFormatter()
		priorYearFormatter.calendar = calendar
		priorYearFormatter.timeZone = calendar.timeZone
		priorYearFormatter.locale = Locale(identifier: "en_US_POSIX")
		priorYearFormatter.dateFormat = "MMM d, yyyy"

		var sections: [DownloadDateSection] = []
		var indexByDay: [Date: Int] = [:]

		for record in downloads {
			let dayStart = calendar.startOfDay(for: record.updatedAt)
			if let existingIndex = indexByDay[dayStart] {
				let current = sections[existingIndex]
				var updated = current.downloads
				updated.append(record)
				sections[existingIndex] = DownloadDateSection(
					id: current.id,
					dayStart: current.dayStart,
					title: current.title,
					downloads: updated
				)
			} else {
				let title: String
				if dayStart == referenceDayStart {
					title = "Today"
				} else if let yesterdayStart, dayStart == yesterdayStart {
					title = "Yesterday"
				} else if calendar.component(.year, from: dayStart) == referenceYear {
					title = sameYearFormatter.string(from: dayStart)
				} else {
					title = priorYearFormatter.string(from: dayStart)
				}
				indexByDay[dayStart] = sections.count
				sections.append(
					DownloadDateSection(
						id: dayStart,
						dayStart: dayStart,
						title: title,
						downloads: [record]
					)
				)
			}
		}

		return sections
	}

	private var activeTheme: SpaceTheme {
		model.previewedTheme ?? model.snapshot.activeTheme
	}

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: activeTheme, systemColorScheme: colorScheme)
	}

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	private var filteredDownloads: [DownloadRecord] {
		SidebarViewModel.filteredDownloads(model.snapshot.downloads, matching: searchQuery)
	}

	private var dateSections: [DownloadDateSection] {
		Self.groupByDate(filteredDownloads)
	}

	private var hasClearableDownloads: Bool {
		model.snapshot.downloads.contains { $0.state != .inProgress }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				HStack(spacing: 6) {
					Image(systemName: "magnifyingglass")
						.font(.system(size: 11.5))
						.foregroundColor(secondaryInk)
					TextField("Search Downloads…", text: $searchQuery)
						.textFieldStyle(.plain)
						.font(.system(size: 12.5))
						.foregroundColor(primaryInk)
					if !searchQuery.isEmpty {
						Button {
							searchQuery = ""
						} label: {
							Image(systemName: "xmark.circle.fill")
								.font(.system(size: 11.5))
								.foregroundColor(secondaryInk)
						}
						.buttonStyle(.plain)
						.accessibilityLabel(Text("Clear Search"))
					}
				}
				.padding(.horizontal, 9)
				.padding(.vertical, 6)
				.background(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.location) : Color(nsColor: .controlBackgroundColor))
				)
				.overlay(
					RoundedRectangle(cornerRadius: 8, style: .continuous)
						.strokeBorder(embedded ? Color(nsColor: colors.border) : Color(nsColor: .separatorColor), lineWidth: 0.5)
				)

				Button("Clear") {
					model.clearCompletedDownloads()
				}
				.buttonStyle(.plain)
				.font(.system(size: 11.5, weight: .medium))
				.foregroundColor(hasClearableDownloads ? secondaryInk : secondaryInk.opacity(0.4))
				.padding(.horizontal, 8)
				.padding(.vertical, 5)
				.background(
					RoundedRectangle(cornerRadius: 7, style: .continuous)
						.fill(embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.05))
				)
				.disabled(!hasClearableDownloads)
				.help("Clear Completed Downloads")
			}

			if dateSections.isEmpty {
				VStack(spacing: 8) {
					Image(systemName: "arrow.down.circle")
						.font(.system(size: 24))
						.foregroundColor(secondaryInk.opacity(0.75))
					Text(model.snapshot.downloads.isEmpty ? "No Downloads Yet" : "No Matching Downloads")
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(secondaryInk)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 220)
				.frame(minHeight: 160)
			} else {
				ScrollView(.vertical) {
					LazyVStack(alignment: .leading, spacing: 2) {
						ForEach(Array(dateSections.enumerated()), id: \.element.id) { sectionIndex, section in
							Text(section.title)
								.font(.system(size: 11, weight: .semibold))
								.foregroundColor(secondaryInk)
								.padding(.horizontal, 8)
								.padding(.top, sectionIndex == 0 ? 2 : 12)
								.padding(.bottom, 4)

							ForEach(section.downloads) { record in
								FullDownloadRowView(
									record: record,
									embedded: embedded,
									colors: colors,
									onPause: { model.pauseDownload(record.id) },
									onResume: { model.resumeDownload(record.id) },
									onCancel: { model.cancelDownload(record.id) },
									onOpen: {
										model.openDownload(record.id)
										isPresented = false
									},
									onReveal: { model.revealDownload(record.id) },
									onRemove: { model.removeDownload(record.id) }
								)
							}
						}
					}
					.padding(.bottom, 8)
				}
				.frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : 260)
				.frame(minHeight: 160)
			}
		}
		.padding(.horizontal, 12)
		.padding(.top, embedded ? 12 : 12)
		.padding(.bottom, 12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil)
		.id(model.snapshot.activeProfile?.id)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
		}
	}
}

private struct FullDownloadRowView: View {
	let record: DownloadRecord
	let embedded: Bool
	let colors: BrowserColors
	let onPause: () -> Void
	let onResume: () -> Void
	let onCancel: () -> Void
	let onOpen: () -> Void
	let onReveal: () -> Void
	let onRemove: () -> Void

	@State private var hovered = false

	private var fileExists: Bool {
		!record.targetPath.isEmpty && FileManager.default.fileExists(atPath: record.targetPath)
	}

	private var canOpenOrDrag: Bool {
		record.finderDragURL != nil
	}

	private var primaryInk: Color {
		embedded ? Color(nsColor: colors.text) : .primary
	}

	private var secondaryInk: Color {
		embedded ? Color(nsColor: colors.secondaryText) : .secondary
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 5) {
			HStack(spacing: 10) {
				Image(nsImage: DownloadFileIcon.icon(for: record))
					.renderingMode(.original)
					.resizable()
					.interpolation(.high)
					.scaledToFit()
					.frame(width: 26, height: 26)
					.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 2) {
					Text(record.fileName)
						.font(.system(size: 12.5, weight: .medium))
						.foregroundColor(primaryInk)
						.lineLimit(1)
						.truncationMode(.middle)

					Text(DownloadFormatting.statusSummary(for: record))
						.font(.system(size: 10.5))
						.foregroundColor(secondaryInk)
						.lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.onTapGesture {
					if canOpenOrDrag {
						onOpen()
					}
				}

				HStack(spacing: 4) {
					if record.state == .inProgress {
						Button {
							if record.isPaused {
								onResume()
							} else {
								onPause()
							}
						} label: {
							Image(systemName: record.isPaused ? "play.circle" : "pause.circle")
								.font(.system(size: 13))
								.foregroundColor(primaryInk)
						}
						.buttonStyle(.borderless)
						.help(record.isPaused ? "Resume Download" : "Pause Download")
						.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

						Button(action: onCancel) {
							Image(systemName: "xmark.circle")
								.font(.system(size: 13))
								.foregroundColor(secondaryInk)
						}
						.buttonStyle(.borderless)
						.help("Cancel Download")
						.accessibilityLabel(Text("Cancel \(record.fileName)"))
					} else {
						if canOpenOrDrag {
							Button(action: onOpen) {
								Image(systemName: "arrow.up.forward.app")
									.font(.system(size: 12.5))
									.foregroundColor(primaryInk)
							}
							.buttonStyle(.borderless)
							.help("Open File")
							.accessibilityLabel(Text("Open \(record.fileName)"))
						}
						if fileExists {
							Button(action: onReveal) {
								Image(systemName: "folder")
									.font(.system(size: 12))
									.foregroundColor(secondaryInk)
							}
							.buttonStyle(.borderless)
							.help("Reveal in Finder")
							.accessibilityLabel(Text("Reveal \(record.fileName) in Finder"))
						}
					}

					Button(action: onRemove) {
						Image(systemName: "trash")
							.font(.system(size: 12))
							.foregroundColor(secondaryInk)
							.opacity(hovered ? 1.0 : 0.55)
					}
					.buttonStyle(.borderless)
					.help("Remove Download")
					.accessibilityLabel(Text("Remove \(record.fileName)"))
				}
			}

			if record.state == .inProgress {
				if let fraction = record.progressFraction {
					ProgressView(value: fraction, total: 1.0)
						.progressViewStyle(.linear)
						.controlSize(.mini)
				} else {
					ProgressView()
						.progressViewStyle(.linear)
						.controlSize(.mini)
				}
			}
		}
		.padding(.horizontal, 8)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 8, style: .continuous)
				.fill(hovered ? (embedded ? Color(nsColor: colors.hover) : Color.primary.opacity(0.06)) : Color.clear)
		)
		.onHover { hovered = $0 }
		.modifier(FinderDragModifier(record: record))
	}
}
