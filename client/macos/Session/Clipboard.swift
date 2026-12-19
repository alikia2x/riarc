import AppKit

/// Minimal clipboard abstraction for text and captured image writes.
/// Production uses `NSPasteboard.general`; automated tests redirect `DefaultClipboard.factory`
/// to an isolated pasteboard and forbid direct `SystemClipboardClient()` construction.
protocol ClipboardClient: AnyObject {
	func writeString(_ text: String)
	func writePNG(_ pngData: Data)
	func releasePendingProviders()
}

extension ClipboardClient {
	func releasePendingProviders() {}
}

enum DefaultClipboard {
	static var factory: () -> ClipboardClient = {
		SystemClipboardClient()
	}

	static func make() -> ClipboardClient {
		factory()
	}
}

final class SystemClipboardClient: ClipboardClient {
	static var isDirectSystemPasteboardForbidden = false

	private let pasteboardProvider: () -> NSPasteboard
	private var activeCaptureProvider: LazyCapturePasteboardDataProvider?

	init(pasteboardProvider: (() -> NSPasteboard)? = nil) {
		if pasteboardProvider == nil && Self.isDirectSystemPasteboardForbidden {
			fatalError(
				"Direct construction of SystemClipboardClient with NSPasteboard.general is forbidden during automated tests. Use DefaultClipboard.make() or inject an isolated pasteboard."
			)
		}
		self.pasteboardProvider = pasteboardProvider ?? { .general }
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
