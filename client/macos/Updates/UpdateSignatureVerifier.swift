import CryptoKit
import Foundation

struct UpdateVerificationPolicy: Equatable, Sendable {
	let ed25519PublicKeyBase64: String?
	let requireEd25519Signature: Bool
	let requireSHA256WhenUnsigned: Bool

	init(
		ed25519PublicKeyBase64: String? = nil,
		requireEd25519Signature: Bool = false,
		requireSHA256WhenUnsigned: Bool = true
	) {
		let trimmed = ed25519PublicKeyBase64?.trimmingCharacters(in: .whitespacesAndNewlines)
		self.ed25519PublicKeyBase64 = (trimmed?.isEmpty == false) ? trimmed : nil
		self.requireEd25519Signature = requireEd25519Signature
		self.requireSHA256WhenUnsigned = requireSHA256WhenUnsigned
	}
}

enum UpdateVerificationError: Error, Equatable, LocalizedError {
	case fileNotFound
	case missingRequiredIntegrityCheck
	case invalidPublicKey
	case invalidSignatureEncoding
	case missingSignature
	case signatureMismatch
	case sha256Mismatch(expected: String, actual: String)
	case insecureDownloadURL

	var errorDescription: String? {
		switch self {
		case .fileNotFound:
			return "The downloaded update file could not be found."
		case .missingRequiredIntegrityCheck:
			return "The update could not be verified because it has no checksum or signature."
		case .invalidPublicKey:
			return "Update verification is misconfigured."
		case .invalidSignatureEncoding:
			return "The update signature is invalid."
		case .missingSignature:
			return "The update is missing a required cryptographic signature."
		case .signatureMismatch:
			return "The update signature could not be verified."
		case .sha256Mismatch:
			return "The downloaded update did not match its expected checksum."
		case .insecureDownloadURL:
			return "Updates must be downloaded over HTTPS."
		}
	}
}

enum UpdateSignatureVerifier {
	private static let streamChunkSize = 64 * 1024

	static func sha256Hex(of data: Data) -> String {
		let digest = SHA256.hash(data: data)
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	static func sha256Hex(ofFileAt url: URL) throws -> String {
		guard FileManager.default.fileExists(atPath: url.path) else {
			throw UpdateVerificationError.fileNotFound
		}
		let handle = try FileHandle(forReadingFrom: url)
		defer { try? handle.close() }

		var hasher = SHA256()
		while true {
			let chunk = try handle.read(upToCount: streamChunkSize)
			guard let chunk, !chunk.isEmpty else { break }
			hasher.update(data: chunk)
		}
		let digest = hasher.finalize()
		return digest.map { String(format: "%02x", $0) }.joined()
	}

	static func verifyDownloadURL(_ url: URL, allowInsecureHTTP: Bool = false) throws {
		guard let scheme = url.scheme?.lowercased() else {
			throw UpdateVerificationError.insecureDownloadURL
		}
		if scheme == "https" {
			return
		}
		if allowInsecureHTTP && (scheme == "http" || scheme == "file") {
			return
		}
		throw UpdateVerificationError.insecureDownloadURL
	}

	static func verifyFile(
		at fileURL: URL,
		expectedSHA256Hex: String?,
		edSignatureBase64: String?,
		policy: UpdateVerificationPolicy
	) throws {
		guard FileManager.default.fileExists(atPath: fileURL.path) else {
			throw UpdateVerificationError.fileNotFound
		}

		let normalizedExpectedSHA = expectedSHA256Hex?
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.lowercased()
		let normalizedSig = edSignatureBase64?
			.trimmingCharacters(in: .whitespacesAndNewlines)

		var verifiedAnyCheck = false

		// 1. Verify SHA-256 checksum whenever provided.
		if let expected = normalizedExpectedSHA, !expected.isEmpty {
			let actual = try sha256Hex(ofFileAt: fileURL)
			guard actual == expected else {
				throw UpdateVerificationError.sha256Mismatch(expected: expected, actual: actual)
			}
			verifiedAnyCheck = true
		}

		// 2. Verify Ed25519 signature when required or when a public key is configured.
		let shouldVerifyEd25519 = policy.requireEd25519Signature || policy.ed25519PublicKeyBase64 != nil
		if shouldVerifyEd25519 {
			guard let pubKeyBase64 = policy.ed25519PublicKeyBase64,
			      let pubKeyData = Data(base64Encoded: pubKeyBase64),
			      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyData) else {
				throw UpdateVerificationError.invalidPublicKey
			}
			guard let sigBase64 = normalizedSig, !sigBase64.isEmpty else {
				throw UpdateVerificationError.missingSignature
			}
			guard let signatureData = Data(base64Encoded: sigBase64) else {
				throw UpdateVerificationError.invalidSignatureEncoding
			}

			let fileData = try Data(contentsOf: fileURL, options: .mappedIfSafe)
			guard publicKey.isValidSignature(signatureData, for: fileData) else {
				throw UpdateVerificationError.signatureMismatch
			}
			verifiedAnyCheck = true
		}

		if !verifiedAnyCheck && policy.requireSHA256WhenUnsigned {
			throw UpdateVerificationError.missingRequiredIntegrityCheck
		}
	}
}
