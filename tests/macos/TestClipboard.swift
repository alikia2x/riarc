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

enum TestClipboardEnvironment {
	private static var isInstalled = false
	private static var activeClipboards: [IsolatedTestClipboard] = []
	private static var previousFactory: (() -> ClipboardClient)?
	private static var previousForbidden = false

	static var createdCount: Int {
		activeClipboards.count
	}

	static func install() {
		guard !isInstalled else { return }
		isInstalled = true
		previousFactory = DefaultClipboard.factory
		previousForbidden = SystemClipboardClient.isDirectSystemPasteboardForbidden
		SystemClipboardClient.isDirectSystemPasteboardForbidden = true
		DefaultClipboard.factory = {
			let isolated = IsolatedTestClipboard()
			activeClipboards.append(isolated)
			return isolated
		}
	}

	static func teardown() {
		for clipboard in activeClipboards {
			clipboard.release()
		}
		activeClipboards.removeAll()
		guard isInstalled else { return }
		isInstalled = false
		if let previousFactory {
			DefaultClipboard.factory = previousFactory
			self.previousFactory = nil
		}
		SystemClipboardClient.isDirectSystemPasteboardForbidden = previousForbidden
	}
}
