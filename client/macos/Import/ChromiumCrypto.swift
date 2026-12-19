import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - Zeroizable Secret Buffer

final class SecureKeyBuffer {
	private var bytes: [UInt8]
	private(set) var isZeroized = false

	var count: Int { bytes.count }

	init(_ bytes: [UInt8]) {
		self.bytes = bytes
	}

	convenience init(_ data: Data) {
		self.init(Array(data))
	}

	deinit {
		zeroize()
	}

	func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
		try bytes.withUnsafeBytes(body)
	}

	func zeroize() {
		guard !isZeroized else { return }
		if !bytes.isEmpty {
			bytes.withUnsafeMutableBytes { ptr in
				if let base = ptr.baseAddress, ptr.count > 0 {
					_ = memset_s(base, ptr.count, 0, ptr.count)
				}
			}
			bytes.removeAll(keepingCapacity: false)
		}
		isZeroized = true
	}
}

// MARK: - Keychain Provider Abstraction

enum KeychainSecretResult {
	case secret(SecureKeyBuffer)
	case denied(String)
	case notFound
	case error(String)
}

protocol KeychainSecretProvider: AnyObject {
	func fetchSecret(service: String, account: String) -> KeychainSecretResult
}

/// Production macOS Keychain secret provider using `SecItemCopyMatching`.
/// Only called when the user explicitly starts an import with Passwords or Cookies selected.
final class SystemKeychainSecretProvider: KeychainSecretProvider {
	static let shared = SystemKeychainSecretProvider()

	private init() {}

	func fetchSecret(service: String, account: String) -> KeychainSecretResult {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account,
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne
		]

		var item: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &item)

		switch status {
		case errSecSuccess:
			guard let data = item as? Data, !data.isEmpty else {
				return .error("Keychain returned an empty secret for \(service).")
			}
			let buffer = SecureKeyBuffer(data)
			return .secret(buffer)
		case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
			return .denied("Keychain access was denied for \(service).")
		case errSecItemNotFound:
			// Fallback query matching service only in case account name differs across browser builds.
			let fallbackQuery: [String: Any] = [
				kSecClass as String: kSecClassGenericPassword,
				kSecAttrService as String: service,
				kSecReturnData as String: true,
				kSecMatchLimit as String: kSecMatchLimitOne
			]
			var fallbackItem: CFTypeRef?
			let fallbackStatus = SecItemCopyMatching(fallbackQuery as CFDictionary, &fallbackItem)
			if fallbackStatus == errSecSuccess, let data = fallbackItem as? Data, !data.isEmpty {
				return .secret(SecureKeyBuffer(data))
			}
			if fallbackStatus == errSecUserCanceled || fallbackStatus == errSecAuthFailed || fallbackStatus == errSecInteractionNotAllowed {
				return .denied("Keychain access was denied for \(service).")
			}
			if fallbackStatus == errSecItemNotFound {
				return .notFound
			}
			return .error("Keychain lookup failed for \(service) (OSStatus \(fallbackStatus)).")
		default:
			return .error("Keychain lookup failed for \(service) (OSStatus \(status)).")
		}
	}
}

// MARK: - Chromium Key Derivation & Per-Run Cache

enum ChromiumCryptoError: Error, Equatable, LocalizedError {
	case invalidCiphertext
	case unsupportedVersion
	case keyDerivationFailed(Int32)
	case decryptionFailed(Int32)
	case hostHashMismatch
	case invalidUTF8

	var errorDescription: String? {
		switch self {
		case .invalidCiphertext: return "Invalid Chromium encrypted blob."
		case .unsupportedVersion: return "Unsupported Chromium encryption version prefix."
		case let .keyDerivationFailed(code): return "PBKDF2 key derivation failed (\(code))."
		case let .decryptionFailed(code): return "AES-128-CBC decryption failed (\(code))."
		case .hostHashMismatch: return "Cookie host SHA-256 verification failed."
		case .invalidUTF8: return "Decrypted value is not valid UTF-8."
		}
	}
}

enum ChromiumCrypto {
	static let salt = Array("saltysalt".utf8)
	static let iterations: UInt32 = 1003
	static let keyLength = kCCKeySizeAES128 // 16 bytes
	static let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128) // 16 ASCII spaces
	static let v10Prefix: [UInt8] = [UInt8(ascii: "v"), UInt8(ascii: "1"), UInt8(ascii: "0")]
	static let v11Prefix: [UInt8] = [UInt8(ascii: "v"), UInt8(ascii: "1"), UInt8(ascii: "1")]
	static let cookieHostHashPrefixVersion: Int64 = 24
	static let sha256DigestLength = 32

	static func deriveKey(from password: SecureKeyBuffer) throws -> SecureKeyBuffer {
		var derived = [UInt8](repeating: 0, count: keyLength)
		let status = password.withUnsafeBytes { passPtr -> Int32 in
			let passBytes = passPtr.bindMemory(to: Int8.self)
			return salt.withUnsafeBufferPointer { saltPtr in
				CCKeyDerivationPBKDF(
					CCPBKDFAlgorithm(kCCPBKDF2),
					passBytes.baseAddress,
					passBytes.count,
					saltPtr.baseAddress,
					saltPtr.count,
					CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
					iterations,
					&derived,
					keyLength
				)
			}
		}
		guard status == kCCSuccess else {
			derived.withUnsafeMutableBytes { ptr in
				if let base = ptr.baseAddress, ptr.count > 0 {
					_ = memset_s(base, ptr.count, 0, ptr.count)
				}
			}
			throw ChromiumCryptoError.keyDerivationFailed(status)
		}
		return SecureKeyBuffer(derived)
	}

	static func isVersionedEncryptedBlob(_ data: Data) -> Bool {
		guard data.count >= 3 else { return false }
		let p0 = data[data.startIndex]
		let p1 = data[data.startIndex + 1]
		let p2 = data[data.startIndex + 2]
		return (p0 == v10Prefix[0] && p1 == v10Prefix[1] && p2 == v10Prefix[2])
			|| (p0 == v11Prefix[0] && p1 == v11Prefix[1] && p2 == v11Prefix[2])
	}

	static func decryptBlob(_ encrypted: Data, key: SecureKeyBuffer) throws -> [UInt8] {
		guard !encrypted.isEmpty else { return [] }
		guard isVersionedEncryptedBlob(encrypted) else {
			throw ChromiumCryptoError.unsupportedVersion
		}
		let ciphertext = encrypted.subdata(in: 3..<encrypted.count)
		guard !ciphertext.isEmpty, ciphertext.count % kCCBlockSizeAES128 == 0 else {
			throw ChromiumCryptoError.invalidCiphertext
		}

		var outBuffer = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128)
		var outLength: size_t = 0

		let status: CCCryptorStatus = key.withUnsafeBytes { keyPtr in
			iv.withUnsafeBufferPointer { ivPtr in
				ciphertext.withUnsafeBytes { cipherPtr in
					CCCrypt(
						CCOperation(kCCDecrypt),
						CCAlgorithm(kCCAlgorithmAES),
						CCOptions(kCCOptionPKCS7Padding),
						keyPtr.baseAddress,
						keyLength,
						ivPtr.baseAddress,
						cipherPtr.baseAddress,
						ciphertext.count,
						&outBuffer,
						outBuffer.count,
						&outLength
					)
				}
			}
		}

		guard status == kCCSuccess else {
			outBuffer.withUnsafeMutableBytes { ptr in
				if let base = ptr.baseAddress, ptr.count > 0 {
					_ = memset_s(base, ptr.count, 0, ptr.count)
				}
			}
			throw ChromiumCryptoError.decryptionFailed(status)
		}

		if outLength < outBuffer.count {
			outBuffer.removeSubrange(outLength..<outBuffer.count)
		}
		return outBuffer
	}

	static func decryptString(_ encrypted: Data, key: SecureKeyBuffer) throws -> String {
		var plaintext = try decryptBlob(encrypted, key: key)
		defer { zeroizeBytes(&plaintext) }
		guard let value = String(bytes: plaintext, encoding: .utf8) else {
			throw ChromiumCryptoError.invalidUTF8
		}
		return value
	}

	/// Decrypts a Chromium macOS cookie value. For cookie database schema >= 24,
	/// verifies and strips the leading 32-byte SHA-256 digest of `hostKey`.
	static func decryptCookieValue(
		_ encrypted: Data,
		hostKey: String,
		dbMetaVersion: Int64,
		key: SecureKeyBuffer
	) throws -> String {
		guard !encrypted.isEmpty else { return "" }
		if !isVersionedEncryptedBlob(encrypted) {
			guard let fallback = String(data: encrypted, encoding: .utf8) else {
				throw ChromiumCryptoError.unsupportedVersion
			}
			return fallback
		}

		var plaintext = try decryptBlob(encrypted, key: key)
		defer { zeroizeBytes(&plaintext) }

		let expectedDigest = Array(SHA256.hash(data: Data(hostKey.utf8)))
		let hasPrefixDigest = plaintext.count >= sha256DigestLength
			&& plaintext.prefix(sha256DigestLength).elementsEqual(expectedDigest)

		let valueSlice: ArraySlice<UInt8>
		if dbMetaVersion >= cookieHostHashPrefixVersion {
			guard hasPrefixDigest else {
				throw ChromiumCryptoError.hostHashMismatch
			}
			valueSlice = plaintext.dropFirst(sha256DigestLength)
		} else if hasPrefixDigest {
			valueSlice = plaintext.dropFirst(sha256DigestLength)
		} else {
			valueSlice = plaintext[...]
		}

		guard let value = String(bytes: valueSlice, encoding: .utf8) else {
			throw ChromiumCryptoError.invalidUTF8
		}
		return value
	}

	static func zeroizeBytes(_ bytes: inout [UInt8]) {
		guard !bytes.isEmpty else { return }
		bytes.withUnsafeMutableBytes { ptr in
			if let base = ptr.baseAddress, ptr.count > 0 {
				_ = memset_s(base, ptr.count, 0, ptr.count)
			}
		}
		bytes.removeAll(keepingCapacity: false)
	}
}

/// Caches derived Chromium AES-128 keys per source browser during a single import
/// run so macOS Keychain is queried at most once per browser across all profiles.
/// Call `zeroize()` unconditionally in `defer` when the import finishes or cancels.
final class ChromiumKeyCache: @unchecked Sendable {
	enum CacheEntry {
		case ready(SecureKeyBuffer)
		case denied(String)
		case notFound
		case failed(String)
	}

	private let provider: KeychainSecretProvider
	private let lock = NSLock()
	private var entries: [ImportBrowserKind: CacheEntry] = [:]
	private(set) var lookupCountByBrowser: [ImportBrowserKind: Int] = [:]

	init(provider: KeychainSecretProvider = SystemKeychainSecretProvider.shared) {
		self.provider = provider
	}

	deinit {
		zeroize()
	}

	func key(for browser: ImportBrowserKind) -> CacheEntry {
		lock.lock()
		defer { lock.unlock() }

		if let cached = entries[browser] {
			return cached
		}

		guard let credentials = browser.keychainCredentials else {
			let entry = CacheEntry.failed("\(browser.displayName) does not use Chromium Keychain encryption.")
			entries[browser] = entry
			return entry
		}

		lookupCountByBrowser[browser, default: 0] += 1
		let fetched = provider.fetchSecret(service: credentials.service, account: credentials.account)
		let entry: CacheEntry
		switch fetched {
		case let .secret(secretBuffer):
			defer { secretBuffer.zeroize() }
			do {
				let derived = try ChromiumCrypto.deriveKey(from: secretBuffer)
				entry = .ready(derived)
			} catch {
				entry = .failed(error.localizedDescription)
			}
		case let .denied(reason):
			entry = .denied(reason)
		case .notFound:
			entry = .notFound
		case let .error(message):
			entry = .failed(message)
		}

		entries[browser] = entry
		return entry
	}

	func zeroize() {
		lock.lock()
		defer { lock.unlock() }
		for entry in entries.values {
			if case let .ready(buffer) = entry {
				buffer.zeroize()
			}
		}
		entries.removeAll(keepingCapacity: false)
	}
}
