import AppKit
import Combine
import Foundation

// MARK: - Injectable Protocols

protocol UpdateTransport: AnyObject {
	func fetchAppcast(from url: URL) async throws -> Data
	func downloadUpdate(
		from url: URL,
		to destinationURL: URL,
		onProgress: @escaping @Sendable (Int64, Int64?) -> Void
	) async throws
	func cancelActiveDownload()
}

protocol UpdateInstallDelegate: AnyObject {
	/// Flushes and closes Chromium profiles and SQLite WAL cleanly before relaunching.
	func prepareApplicationForRelaunch() throws
	/// Stages the verified update archive/bundle and launches the detached relaunch helper.
	func stageAndLaunchInstaller(downloadedFileURL: URL, appBundleURL: URL) throws
	/// Requests clean termination of the running application process.
	func requestApplicationTermination()
}

// MARK: - Update State & Configuration

enum UpdateState: Equatable, Sendable {
	case idle
	case checking
	case upToDate(checkedAt: Date)
	case available(AppcastRelease)
	case downloading(release: AppcastRelease, downloadedBytes: Int64, totalBytes: Int64?)
	case verifying(release: AppcastRelease)
	case readyToInstall(release: AppcastRelease, localFileURL: URL)
	case installing(release: AppcastRelease)
	case failed(message: String)

	var isBusy: Bool {
		switch self {
		case .checking, .downloading, .verifying, .installing:
			return true
		default:
			return false
		}
	}

	var downloadFraction: Double? {
		guard case let .downloading(_, downloaded, total) = self,
		      let total, total > 0 else {
			return nil
		}
		return min(1.0, max(0.0, Double(downloaded) / Double(total)))
	}
}

struct AppUpdaterConfiguration: Equatable, Sendable {
	var feedURLByChannel: [UpdateChannel: URL]
	var verificationPolicy: UpdateVerificationPolicy
	var checkInterval: TimeInterval
	var allowInsecureHTTPForTesting: Bool
	var stagingDirectoryURL: URL
	var currentOSVersion: String
	var appBundleURL: URL

	init(
		feedURLByChannel: [UpdateChannel: URL] = [:],
		verificationPolicy: UpdateVerificationPolicy = UpdateVerificationPolicy(),
		checkInterval: TimeInterval = 24 * 60 * 60,
		allowInsecureHTTPForTesting: Bool = false,
		stagingDirectoryURL: URL? = nil,
		currentOSVersion: String? = nil,
		appBundleURL: URL = Bundle.main.bundleURL
	) {
		self.feedURLByChannel = feedURLByChannel
		self.verificationPolicy = verificationPolicy
		self.checkInterval = checkInterval
		self.allowInsecureHTTPForTesting = allowInsecureHTTPForTesting
		if let stagingDirectoryURL {
			self.stagingDirectoryURL = stagingDirectoryURL
		} else {
			let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
				?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
			self.stagingDirectoryURL = caches
				.appendingPathComponent("com.riarc.browser", isDirectory: true)
				.appendingPathComponent("Updates", isDirectory: true)
		}
		if let currentOSVersion {
			self.currentOSVersion = currentOSVersion
		} else {
			let v = ProcessInfo.processInfo.operatingSystemVersion
			self.currentOSVersion = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
		}
		self.appBundleURL = appBundleURL
	}

	func feedURL(for channel: UpdateChannel) -> URL? {
		if let exact = feedURLByChannel[channel] {
			return exact
		}
		return feedURLByChannel[.stable]
	}

	static func fromBundle(_ bundle: Bundle = .main) -> AppUpdaterConfiguration {
		let info = bundle.infoDictionary ?? [:]
		var feeds: [UpdateChannel: URL] = [:]

		if let rawDefault = (info["RIAppcastFeedURL"] as? String) ?? (info["SUFeedURL"] as? String),
		   let url = URL(string: rawDefault.trimmingCharacters(in: .whitespacesAndNewlines)),
		   url.scheme != nil {
			feeds[.stable] = url
		}
		if let rawBeta = info["RIAppcastBetaFeedURL"] as? String,
		   let url = URL(string: rawBeta.trimmingCharacters(in: .whitespacesAndNewlines)),
		   url.scheme != nil {
			feeds[.beta] = url
		}
		if let rawNightly = info["RIAppcastNightlyFeedURL"] as? String,
		   let url = URL(string: rawNightly.trimmingCharacters(in: .whitespacesAndNewlines)),
		   url.scheme != nil {
			feeds[.nightly] = url
		}

		let edPublicKey = (info["RIUpdateEd25519PublicKey"] as? String)
			?? (info["SUPublicEDKey"] as? String)
		let policy = UpdateVerificationPolicy(
			ed25519PublicKeyBase64: edPublicKey,
			requireEd25519Signature: (edPublicKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false),
			requireSHA256WhenUnsigned: true
		)

		return AppUpdaterConfiguration(
			feedURLByChannel: feeds,
			verificationPolicy: policy,
			appBundleURL: bundle.bundleURL
		)
	}
}

// MARK: - Default URLSession Transport

final class URLSessionUpdateTransport: NSObject, UpdateTransport, URLSessionDownloadDelegate {
	private let lock = NSLock()
	private var activeSession: URLSession?
	private var activeDownloadTask: URLSessionDownloadTask?
	private var activeDestinationURL: URL?
	private var activeProgressHandler: (@Sendable (Int64, Int64?) -> Void)?
	private var activeContinuation: CheckedContinuation<Void, Error>?

	func fetchAppcast(from url: URL) async throws -> Data {
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
		request.setValue("application/rss+xml, application/xml, text/xml", forHTTPHeaderField: "Accept")
		let (data, response) = try await URLSession.shared.data(for: request)
		if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
			throw NSError(
				domain: "org.riarc.updater",
				code: http.statusCode,
				userInfo: [NSLocalizedDescriptionKey: "Update server returned status \(http.statusCode)."]
			)
		}
		return data
	}

	func downloadUpdate(
		from url: URL,
		to destinationURL: URL,
		onProgress: @escaping @Sendable (Int64, Int64?) -> Void
	) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			let config = URLSessionConfiguration.ephemeral
			config.waitsForConnectivity = false
			let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
			let task = session.downloadTask(with: url)

			lock.lock()
			activeSession = session
			activeDownloadTask = task
			activeDestinationURL = destinationURL
			activeProgressHandler = onProgress
			activeContinuation = continuation
			lock.unlock()

			task.resume()
		}
	}

	func cancelActiveDownload() {
		lock.lock()
		let task = activeDownloadTask
		lock.unlock()
		task?.cancel()
	}

	func urlSession(
		_ session: URLSession,
		downloadTask: URLSessionDownloadTask,
		didWriteData bytesWritten: Int64,
		totalBytesWritten: Int64,
		totalBytesExpectedToWrite: Int64
	) {
		lock.lock()
		let handler = activeProgressHandler
		lock.unlock()
		let total: Int64? = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
		handler?(totalBytesWritten, total)
	}

	func urlSession(
		_ session: URLSession,
		downloadTask: URLSessionDownloadTask,
		didFinishDownloadingTo location: URL
	) {
		lock.lock()
		let destination = activeDestinationURL
		let continuation = activeContinuation
		activeContinuation = nil
		activeProgressHandler = nil
		activeDownloadTask = nil
		activeDestinationURL = nil
		let sessionToInvalidate = activeSession
		activeSession = nil
		lock.unlock()

		sessionToInvalidate?.finishTasksAndInvalidate()
		guard let continuation else { return }

		guard let destination else {
			continuation.resume(throwing: CancellationError())
			return
		}

		do {
			let fm = FileManager.default
			try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
			if fm.fileExists(atPath: destination.path) {
				try fm.removeItem(at: destination)
			}
			try fm.moveItem(at: location, to: destination)
			continuation.resume()
		} catch {
			continuation.resume(throwing: error)
		}
	}

	func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
		guard let error else { return }
		lock.lock()
		let continuation = activeContinuation
		activeContinuation = nil
		activeProgressHandler = nil
		activeDownloadTask = nil
		activeDestinationURL = nil
		let sessionToInvalidate = activeSession
		activeSession = nil
		lock.unlock()

		sessionToInvalidate?.finishTasksAndInvalidate()
		if (error as NSError).code == NSURLErrorCancelled {
			continuation?.resume(throwing: CancellationError())
		} else {
			continuation?.resume(throwing: error)
		}
	}
}

// MARK: - Default macOS Install & Relaunch Delegate

final class MacOSUpdateInstallDelegate: UpdateInstallDelegate {
	private let onPrepareForRelaunch: () throws -> Void
	private let onRequestTermination: () -> Void

	init(
		onPrepareForRelaunch: @escaping () throws -> Void,
		onRequestTermination: @escaping () -> Void
	) {
		self.onPrepareForRelaunch = onPrepareForRelaunch
		self.onRequestTermination = onRequestTermination
	}

	func prepareApplicationForRelaunch() throws {
		try onPrepareForRelaunch()
	}

	func stageAndLaunchInstaller(downloadedFileURL: URL, appBundleURL: URL) throws {
		guard FileManager.default.fileExists(atPath: downloadedFileURL.path) else {
			throw UpdateVerificationError.fileNotFound
		}

		let pid = ProcessInfo.processInfo.processIdentifier
		let script = Self.makeRelaunchInstallScript(
			parentPID: pid,
			downloadedArchivePath: downloadedFileURL.path,
			targetAppBundlePath: appBundleURL.path
		)

		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/sh")
		process.arguments = ["-c", script]
		process.standardInput = FileHandle.nullDevice
		process.standardOutput = FileHandle.nullDevice
		process.standardError = FileHandle.nullDevice
		try process.run()
	}

	func requestApplicationTermination() {
		onRequestTermination()
	}

	static func makeRelaunchInstallScript(
		parentPID: Int32,
		downloadedArchivePath: String,
		targetAppBundlePath: String
	) -> String {
		let escapedArchive = shellSingleQuote(downloadedArchivePath)
		let escapedTarget = shellSingleQuote(targetAppBundlePath)
		return """
		while kill -0 \(parentPID) 2>/dev/null; do sleep 0.2; done
		ARCHIVE=\(escapedArchive)
		TARGET=\(escapedTarget)
		WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/riarc-update.XXXXXX")"
		trap 'rm -rf "$WORK_DIR"' EXIT
		case "$ARCHIVE" in
		  *.zip)
		    /usr/bin/ditto -xk "$ARCHIVE" "$WORK_DIR" || exit 1
		    ;;
		  *.tar.gz|*.tgz)
		    /usr/bin/tar -xzf "$ARCHIVE" -C "$WORK_DIR" || exit 1
		    ;;
		  *.dmg)
		    MOUNT_DIR="$WORK_DIR/dmg-mount"
		    mkdir -p "$MOUNT_DIR"
		    /usr/bin/hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT_DIR" "$ARCHIVE" >/dev/null || exit 1
		    DMG_APP="$(find "$MOUNT_DIR" -maxdepth 2 -name "*.app" -type d | head -n 1)"
		    if [ -d "$DMG_APP" ]; then
		      /usr/bin/ditto "$DMG_APP" "$WORK_DIR/$(basename "$DMG_APP")" || { /usr/bin/hdiutil detach "$MOUNT_DIR" -quiet; exit 1; }
		    fi
		    /usr/bin/hdiutil detach "$MOUNT_DIR" -quiet || true
		    ;;
		  *.app)
		    /usr/bin/ditto "$ARCHIVE" "$WORK_DIR/$(basename "$ARCHIVE")" || exit 1
		    ;;
		  *)
		    exit 1
		    ;;
		esac
		NEW_APP="$(find "$WORK_DIR" -maxdepth 2 -name "*.app" -type d | head -n 1)"
		[ -d "$NEW_APP" ] || exit 1
		BACKUP="${TARGET}.previous"
		rm -rf "$BACKUP"
		if [ -d "$TARGET" ]; then
		  mv "$TARGET" "$BACKUP" || exit 1
		fi
		if mv "$NEW_APP" "$TARGET"; then
		  rm -rf "$BACKUP"
		  /usr/bin/open -n "$TARGET"
		else
		  [ -d "$BACKUP" ] && mv "$BACKUP" "$TARGET"
		  exit 1
		fi
		"""
	}

	private static func shellSingleQuote(_ value: String) -> String {
		"'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
	}
}

// MARK: - AppUpdaterController

final class AppUpdaterController: ObservableObject {
	static let shared = AppUpdaterController()

	@Published private(set) var state: UpdateState = .idle
	@Published private(set) var versionInfo: AppVersionInfo
	@Published private(set) var lastCheckedAt: Date?

	let preferences: BrowserPreferences
	private(set) var configuration: AppUpdaterConfiguration
	private let transport: UpdateTransport
	private var installDelegate: UpdateInstallDelegate?
	private let now: () -> Date

	private var activeTask: Task<Void, Never>?
	private var automaticCheckTimer: Timer?
	private var cancellables: Set<AnyCancellable> = []

	init(
		preferences: BrowserPreferences = .shared,
		versionInfo: AppVersionInfo = AppVersionInfo.resolve(api: nil),
		configuration: AppUpdaterConfiguration = AppUpdaterConfiguration.fromBundle(),
		transport: UpdateTransport = URLSessionUpdateTransport(),
		installDelegate: UpdateInstallDelegate? = nil,
		now: @escaping () -> Date = Date.init
	) {
		self.preferences = preferences
		self.versionInfo = versionInfo
		self.configuration = configuration
		self.transport = transport
		self.installDelegate = installDelegate
		self.now = now

		preferences.$automaticallyChecksForUpdates
			.dropFirst()
			.sink { [weak self] enabled in
				guard let self else { return }
				if enabled {
					self.startAutomaticChecksIfNeeded()
				} else {
					self.stopAutomaticChecks()
				}
			}
			.store(in: &cancellables)
	}

	deinit {
		stopAutomaticChecks()
		activeTask?.cancel()
	}

	func configure(
		versionInfo: AppVersionInfo? = nil,
		configuration: AppUpdaterConfiguration? = nil,
		installDelegate: UpdateInstallDelegate? = nil
	) {
		if let versionInfo {
			self.versionInfo = versionInfo
		}
		if let configuration {
			self.configuration = configuration
		}
		if let installDelegate {
			self.installDelegate = installDelegate
		}
	}

	var updateChannel: UpdateChannel {
		get { preferences.updateChannel }
		set { preferences.updateChannel = newValue }
	}

	var automaticallyChecksForUpdates: Bool {
		get { preferences.automaticallyChecksForUpdates }
		set { preferences.automaticallyChecksForUpdates = newValue }
	}

	func startAutomaticChecksIfNeeded() {
		stopAutomaticChecks()
		guard preferences.automaticallyChecksForUpdates else { return }
		guard NSApp?.activationPolicy() != .prohibited else { return }
		guard configuration.feedURL(for: preferences.updateChannel) != nil else { return }
		guard configuration.checkInterval > 0 else { return }

		let timer = Timer.scheduledTimer(
			withTimeInterval: configuration.checkInterval,
			repeats: true
		) { [weak self] _ in
			self?.checkForUpdates(userInitiated: false)
		}
		timer.tolerance = min(300, configuration.checkInterval * 0.1)
		automaticCheckTimer = timer
	}

	func stopAutomaticChecks() {
		automaticCheckTimer?.invalidate()
		automaticCheckTimer = nil
	}

	func checkForUpdates(userInitiated: Bool = true) {
		guard !state.isBusy else { return }
		activeTask?.cancel()
		activeTask = Task { @MainActor [weak self] in
			guard let self else { return }
			await self.performCheckForUpdates(userInitiated: userInitiated)
		}
	}

	@MainActor
	func performCheckForUpdates(userInitiated: Bool = true) async {
		guard !state.isBusy else { return }

		let channel = preferences.updateChannel
		guard let feedURL = configuration.feedURL(for: channel) else {
			if userInitiated {
				state = .failed(message: "Update checks are not configured for this build.")
			} else {
				state = .idle
			}
			return
		}

		state = .checking
		do {
			let data = try await transport.fetchAppcast(from: feedURL)
			try Task.checkCancellation()
			let releases = try AppcastParser.parse(data: data)
			let checkedAt = now()
			lastCheckedAt = checkedAt

			if let best = AppcastParser.selectBestUpdate(
				from: releases,
				currentVersion: versionInfo.appVersion,
				currentBuild: versionInfo.buildVersion,
				channel: channel,
				currentOSVersion: configuration.currentOSVersion
			) {
				state = .available(best)
			} else {
				state = .upToDate(checkedAt: checkedAt)
			}
		} catch is CancellationError {
			state = .idle
		} catch {
			if userInitiated {
				state = .failed(message: userFriendlyErrorMessage(for: error))
			} else {
				state = .idle
			}
		}
	}

	func downloadAvailableUpdate() {
		guard case let .available(release) = state else { return }
		activeTask?.cancel()
		activeTask = Task { @MainActor [weak self] in
			guard let self else { return }
			await self.performDownload(release: release)
		}
	}

	@MainActor
	func performDownload(release: AppcastRelease) async {
		do {
			try UpdateSignatureVerifier.verifyDownloadURL(
				release.downloadURL,
				allowInsecureHTTP: configuration.allowInsecureHTTPForTesting
			)
		} catch {
			state = .failed(message: userFriendlyErrorMessage(for: error))
			return
		}

		let filename = sanitizedFilename(for: release)
		let destinationURL = configuration.stagingDirectoryURL.appendingPathComponent(filename)
		state = .downloading(
			release: release,
			downloadedBytes: 0,
			totalBytes: release.expectedByteLength
		)

		do {
			try FileManager.default.createDirectory(
				at: configuration.stagingDirectoryURL,
				withIntermediateDirectories: true
			)
			try await transport.downloadUpdate(
				from: release.downloadURL,
				to: destinationURL
			) { [weak self] downloaded, total in
				Task { @MainActor [weak self] in
					guard let self else { return }
					if case let .downloading(activeRelease, _, _) = self.state,
					   activeRelease == release {
						self.state = .downloading(
							release: release,
							downloadedBytes: downloaded,
							totalBytes: total ?? release.expectedByteLength
						)
					}
				}
			}
			try Task.checkCancellation()

			state = .verifying(release: release)
			try UpdateSignatureVerifier.verifyFile(
				at: destinationURL,
				expectedSHA256Hex: release.sha256Hex,
				edSignatureBase64: release.edSignatureBase64,
				policy: configuration.verificationPolicy
			)
			try Task.checkCancellation()

			state = .readyToInstall(release: release, localFileURL: destinationURL)
		} catch is CancellationError {
			try? FileManager.default.removeItem(at: destinationURL)
			state = .available(release)
		} catch {
			try? FileManager.default.removeItem(at: destinationURL)
			state = .failed(message: userFriendlyErrorMessage(for: error))
		}
	}

	func cancelDownload() {
		guard case let .downloading(release, _, _) = state else { return }
		transport.cancelActiveDownload()
		activeTask?.cancel()
		activeTask = nil
		state = .available(release)
	}

	@discardableResult
	func installAndRelaunch() -> Bool {
		guard case let .readyToInstall(release, localFileURL) = state else {
			return false
		}
		guard let installDelegate else {
			state = .failed(message: "Unable to install the update right now.")
			return false
		}

		state = .installing(release: release)
		do {
			try UpdateSignatureVerifier.verifyFile(
				at: localFileURL,
				expectedSHA256Hex: release.sha256Hex,
				edSignatureBase64: release.edSignatureBase64,
				policy: configuration.verificationPolicy
			)
			try installDelegate.prepareApplicationForRelaunch()
			try installDelegate.stageAndLaunchInstaller(
				downloadedFileURL: localFileURL,
				appBundleURL: configuration.appBundleURL
			)
			installDelegate.requestApplicationTermination()
			return true
		} catch {
			state = .failed(message: userFriendlyErrorMessage(for: error))
			return false
		}
	}

	func resetForTesting() {
		stopAutomaticChecks()
		transport.cancelActiveDownload()
		activeTask?.cancel()
		activeTask = nil
		installDelegate = nil
		lastCheckedAt = nil
		state = .idle
		versionInfo = AppVersionInfo.resolve(api: nil)
		configuration = AppUpdaterConfiguration.fromBundle()
	}

	private func sanitizedFilename(for release: AppcastRelease) -> String {
		let candidate = release.downloadURL.lastPathComponent
		if !candidate.isEmpty && candidate != "/" {
			return "RiArc-\(release.version)-\(candidate)"
		}
		return "RiArc-\(release.version).zip"
	}

	private func userFriendlyErrorMessage(for error: Error) -> String {
		if let verificationError = error as? UpdateVerificationError {
			return verificationError.localizedDescription
		}
		if let parserError = error as? AppcastParserError {
			return parserError.localizedDescription
		}
		let nsError = error as NSError
		if nsError.domain == NSURLErrorDomain {
			switch nsError.code {
			case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
				return "You appear to be offline. Connect to the internet and try again."
			case NSURLErrorTimedOut:
				return "The update check timed out. Try again later."
			default:
				return "Could not connect to the update server."
			}
		}
		return error.localizedDescription
	}
}
