import AppKit

final class IsolatedTestClipboard: ClipboardClient {
	let pasteboard: NSPasteboard
	private let delegate: SystemClipboardClient
	private(set) var copiedStrings: [String] = []
	private(set) var copiedPNGs: [Data] = []
	private var didRelease = false

	init() {
		let pasteboard = NSPasteboard.withUniqueName()
		self.pasteboard = pasteboard
		self.delegate = SystemClipboardClient(pasteboardProvider: { pasteboard })
	}

	deinit {
		release()
	}

	func writeString(_ text: String) {
		copiedStrings.append(text)
		delegate.writeString(text)
	}

	func writePNG(_ pngData: Data) {
		copiedPNGs.append(pngData)
		delegate.writePNG(pngData)
	}

	func releasePendingProviders() {
		delegate.releasePendingProviders()
	}

	func release() {
		guard !didRelease else { return }
		didRelease = true
		delegate.releasePendingProviders()
		pasteboard.releaseGlobally()
	}

	var string: String? {
		pasteboard.string(forType: .string)
	}

	var pngData: Data? {
		pasteboard.data(forType: .png)
	}

	var tiffData: Data? {
		pasteboard.data(forType: .tiff)
	}
}
