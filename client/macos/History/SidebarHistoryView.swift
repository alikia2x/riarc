import AppKit
import SwiftUI

// MARK: - Sidebar History View

struct SidebarHistoryView: View {
	@ObservedObject var model: SidebarViewModel
	@Binding var isPresented: Bool
	var embedded: Bool = false
	var historyModel: SidebarHistoryViewModel? = nil
	var initialFilterState: HistoryBrowserFilterState? = nil
	var initialFilterPopoverPresented: Bool = false

	static func filteredSections(
		_ sections: [HistoryDaySection],
		timeRanges: Set<HistoryTimeRangeFilter>,
		relativeTo referenceDate: Date = Date(),
		calendar: Calendar = .current
	) -> [HistoryDaySection] {
		guard !timeRanges.isEmpty else { return sections }
		return sections.compactMap { section in
			let matching = section.entries.filter { entry in
				timeRanges.contains {
					$0.matches(entry.visitedAt, relativeTo: referenceDate, calendar: calendar)
				}
			}
			guard !matching.isEmpty else { return nil }
			return HistoryDaySection(
				id: section.id,
				dayStart: section.dayStart,
				title: section.title,
				entries: matching
			)
		}
	}

	var body: some View {
		if let liveModel = historyModel ?? (model.delegate as? SidebarHistoryProvider)?.sidebarHistoryViewModel {
			SidebarHistoryStreamContentView(
				sidebarModel: model,
				historyModel: liveModel,
				isPresented: $isPresented,
				embedded: embedded,
				filterState: initialFilterState ?? HistoryBrowserFilterState(rawSearchText: liveModel.searchQuery),
				initialFilterPopoverPresented: initialFilterPopoverPresented
			)
		} else {
			VStack(spacing: 8) {
				Image(systemName: "clock.arrow.circlepath")
					.font(.system(size: 22))
					.foregroundColor(.secondary.opacity(0.75))
				Text("No Browsing History")
					.font(.system(size: 12.5, weight: .medium))
					.foregroundColor(.secondary)
			}
			.padding(12)
			.frame(width: embedded ? nil : 340)
			.frame(maxWidth: embedded ? .infinity : nil, minHeight: embedded ? nil : 180, maxHeight: embedded ? .infinity : 320)
		}
	}
}
