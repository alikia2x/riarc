import AppKit

/// Minimal clipboard abstraction for text and captured image writes.
/// Production uses `NSPasteboard.general`; automated tests inject an isolated pasteboard.
protocol ClipboardClient: AnyObject {
	func writeString(_ text: String)
	func writePNG(_ pngData: Data)
	func releasePendingProviders()
}

extension ClipboardClient {
	func releasePendingProviders() {}
}

final class SystemClipboardClient: ClipboardClient {
	private let pasteboardProvider: () -> NSPasteboard
	private var activeCaptureProvider: LazyCapturePasteboardDataProvider?

	init(pasteboardProvider: @escaping () -> NSPasteboard = { .general }) {
		self.pasteboardProvider = pasteboardProvider
	}

	func writeString(_ text: String) {
		let pasteboard = pasteboardProvider()
		pasteboard.clearContents()
		pasteboard.setString(text, forType: .string)
	}

	func writePNG(_ pngData: Data) {
		let pasteboard = pasteboardProvider()
		activeCaptureProvider = LazyCapturePasteboardDataProvider.writePNG(pngData, to: pasteboard)
	}

	func releasePendingProviders() {
		activeCaptureProvider = nil
	}
}
