import AppKit
import SwiftUI

private enum DownloadFormatting {
	static let byteFormatter: ByteCountFormatter = {
		let formatter = ByteCountFormatter()
		formatter.countStyle = .file
		return formatter
	}()

	static let relativeFormatter: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .abbreviated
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

	static func statusSummary(for record: DownloadRecord, relativeTo now: Date = Date()) -> String {
		let bytes = byteSummary(for: record)
		switch record.state {
		case .inProgress:
			if record.isPaused {
				return bytes.isEmpty ? "Paused" : "\(bytes) · Paused"
			}
			return bytes.isEmpty ? "Downloading" : bytes
		case .completed:
			let relative = relativeFormatter.localizedString(for: record.updatedAt, relativeTo: now)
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

	private var colors: BrowserColors {
		SidebarAppearance.adaptiveColors(for: model.snapshot.activeTheme, systemColorScheme: colorScheme)
	}

	private var stackItems: [DownloadRecord] {
		model.snapshot.stackDownloads
	}

	var body: some View {
		VStack(spacing: 4) {
			ForEach(stackItems) { record in
				DownloadStackCardView(
					record: record,
					colors: colors,
					onPause: { model.pauseDownload(record.id) },
					onResume: { model.resumeDownload(record.id) },
					onCancel: { model.cancelDownload(record.id) },
					onOpen: { model.openDownload(record.id) },
					onReveal: { model.revealDownload(record.id) },
					onDismiss: { model.dismissStackDownload(record.id) }
				)
			}
		}
		.padding(.horizontal, 10)
		.padding(.bottom, 4)
		.shadow(color: Color.black.opacity(colors.isDark ? 0.30 : 0.12), radius: 6, x: 0, y: 2)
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

	private var leadingSymbol: String {
		switch record.state {
		case .inProgress:
			return record.isPaused ? "pause.circle.fill" : "arrow.down.circle.fill"
		case .completed:
			return "checkmark.circle.fill"
		case .cancelled, .failed:
			return "exclamationmark.circle"
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 6) {
				Image(systemName: leadingSymbol)
					.font(.system(size: 12))
					.foregroundColor(
						record.state == .inProgress
							? Color.accentColor
							: Color(nsColor: colors.secondaryText)
					)

				VStack(alignment: .leading, spacing: 1) {
					Text(record.fileName)
						.font(.system(size: 11.5, weight: .medium))
						.foregroundColor(Color(nsColor: colors.text))
						.lineLimit(1)
						.truncationMode(.middle)

					Text(DownloadFormatting.statusSummary(for: record))
						.font(.system(size: 10))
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
							Button(action: onOpen) {
								Image(systemName: "arrow.up.forward.app")
									.font(.system(size: 10.5))
									.foregroundColor(Color(nsColor: colors.toolbarIcon))
									.frame(width: 18, height: 18)
							}
							.buttonStyle(.plain)
							.help("Open File")
							.accessibilityLabel(Text("Open \(record.fileName)"))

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
			RoundedRectangle(cornerRadius: 8)
				.fill(Color(nsColor: hovered ? colors.hover : colors.location))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 8)
				.strokeBorder(Color(nsColor: colors.border), lineWidth: 0.5)
		)
		.onHover { hovered = $0 }
		.modifier(FinderDragModifier(record: record))
	}
}

struct SidebarFullDownloadsView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	@State private var searchQuery = ""

	private var filteredDownloads: [DownloadRecord] {
		SidebarViewModel.filteredDownloads(model.snapshot.downloads, matching: searchQuery)
	}

	private var hasClearableDownloads: Bool {
		model.snapshot.downloads.contains { $0.state != .inProgress }
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack {
				Text("Downloads")
					.font(.system(size: 13, weight: .semibold))
				Spacer()
				Button("Clear Completed") {
					model.clearCompletedDownloads()
				}
				.buttonStyle(.borderless)
				.font(.system(size: 11.5))
				.disabled(!hasClearableDownloads)
			}

			HStack(spacing: 6) {
				Image(systemName: "magnifyingglass")
					.font(.system(size: 11.5))
					.foregroundColor(.secondary)
				TextField("Search downloads...", text: $searchQuery)
					.textFieldStyle(.plain)
					.font(.system(size: 12))
				if !searchQuery.isEmpty {
					Button {
						searchQuery = ""
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 11.5))
							.foregroundColor(.secondary)
					}
					.buttonStyle(.plain)
					.accessibilityLabel(Text("Clear Search"))
				}
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5)
			.background(
				RoundedRectangle(cornerRadius: 7)
					.fill(Color(nsColor: .controlBackgroundColor))
			)
			.overlay(
				RoundedRectangle(cornerRadius: 7)
					.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
			)

			if filteredDownloads.isEmpty {
				VStack(spacing: 6) {
					Image(systemName: "arrow.down.circle")
						.font(.system(size: 20))
						.foregroundColor(.secondary)
					Text(model.snapshot.downloads.isEmpty ? "No downloads" : "No matching downloads")
						.font(.system(size: 12))
						.foregroundColor(.secondary)
				}
				.frame(maxWidth: .infinity, minHeight: 160, maxHeight: 260)
			} else {
				ScrollView(.vertical) {
					LazyVStack(spacing: 4) {
						ForEach(filteredDownloads) { record in
							FullDownloadRowView(
								record: record,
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
				.frame(minHeight: 160, maxHeight: 260)
			}
		}
		.padding(12)
		.frame(width: embedded ? nil : 340)
		.frame(maxWidth: embedded ? .infinity : nil)
		.id(model.snapshot.activeProfile?.id)
		.onValueChange(of: model.snapshot.activeProfile?.id) { _ in
			searchQuery = ""
		}
	}
}

private struct FullDownloadRowView: View {
	let record: DownloadRecord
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

	private var leadingSymbol: String {
		switch record.state {
		case .inProgress:
			return record.isPaused ? "pause.circle.fill" : "arrow.down.circle.fill"
		case .completed:
			return "doc.fill"
		case .cancelled, .failed:
			return "exclamationmark.circle"
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack(spacing: 8) {
				Image(systemName: leadingSymbol)
					.font(.system(size: 13))
					.foregroundColor(record.state == .inProgress ? .accentColor : .secondary)

				VStack(alignment: .leading, spacing: 2) {
					Text(record.fileName)
						.font(.system(size: 12.5, weight: .medium))
						.lineLimit(1)
						.truncationMode(.middle)

					Text(DownloadFormatting.statusSummary(for: record))
						.font(.system(size: 10.5))
						.foregroundColor(.secondary)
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
						}
						.buttonStyle(.borderless)
						.help(record.isPaused ? "Resume Download" : "Pause Download")
						.accessibilityLabel(Text(record.isPaused ? "Resume \(record.fileName)" : "Pause \(record.fileName)"))

						Button(action: onCancel) {
							Image(systemName: "xmark.circle")
								.font(.system(size: 13))
								.foregroundColor(.secondary)
						}
						.buttonStyle(.borderless)
						.help("Cancel Download")
						.accessibilityLabel(Text("Cancel \(record.fileName)"))
					} else {
						if canOpenOrDrag {
							Button(action: onOpen) {
								Image(systemName: "arrow.up.forward.app")
									.font(.system(size: 12.5))
							}
							.buttonStyle(.borderless)
							.help("Open File")
							.accessibilityLabel(Text("Open \(record.fileName)"))
						}
						if fileExists {
							Button(action: onReveal) {
								Image(systemName: "folder")
									.font(.system(size: 12))
									.foregroundColor(.secondary)
							}
							.buttonStyle(.borderless)
							.help("Reveal in Finder")
							.accessibilityLabel(Text("Reveal \(record.fileName) in Finder"))
						}
					}

					Button(action: onRemove) {
						Image(systemName: "trash")
							.font(.system(size: 12))
							.foregroundColor(.secondary)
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
			RoundedRectangle(cornerRadius: 7)
				.fill(hovered ? Color.primary.opacity(0.06) : Color.clear)
		)
		.onHover { hovered = $0 }
		.modifier(FinderDragModifier(record: record))
	}
}
