import Compression
import Foundation

enum SafariArchiveError: Error, LocalizedError, Equatable {
	case invalidArchive(String)
	case unsupportedCompression(UInt16)
	case entryTooLarge(String)
	case decompressionFailed(String)

	var errorDescription: String? {
		switch self {
		case let .invalidArchive(detail): return "Invalid Safari Export archive: \(detail)"
		case let .unsupportedCompression(method): return "Unsupported ZIP compression method: \(method)"
		case let .entryTooLarge(name): return "Archive entry exceeds maximum allowed size: \(name)"
		case let .decompressionFailed(name): return "Failed to decompress archive entry: \(name)"
		}
	}
}

/// Pure Swift read-only ZIP reader for Safari Export `.zip` archives.
/// Uses Apple's `Compression` framework (no shell/subprocess execution) and
/// rejects path traversal entries and oversized payloads.
enum SafariArchiveReader {
	static let maxEntryUncompressedBytes = 128 * 1024 * 1024 // 128 MiB

	struct CentralDirectoryEntry {
		let name: String
		let compressionMethod: UInt16
		let compressedSize: UInt32
		let uncompressedSize: UInt32
		let localHeaderOffset: UInt32
	}

	static func listEntries(in zipURL: URL) throws -> [String] {
		let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
		return try parseCentralDirectory(from: data).map(\.name)
	}

	static func readAllEntries(in zipURL: URL) throws -> [String: Data] {
		let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
		return try readAllEntries(from: data)
	}

	static func readAllEntries(from archiveData: Data) throws -> [String: Data] {
		let entries = try parseCentralDirectory(from: archiveData)
		var result: [String: Data] = [:]
		for entry in entries {
			if entry.name.hasSuffix("/") { continue }
			guard isSafeRelativePath(entry.name) else {
				throw SafariArchiveError.invalidArchive("Unsafe path in archive: \(entry.name)")
			}
			result[entry.name] = try extractEntry(entry, from: archiveData)
		}
		return result
	}

	private static func isSafeRelativePath(_ path: String) -> Bool {
		guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
		let components = path.split(separator: "/")
		return !components.contains("..")
	}

	private static func parseCentralDirectory(from data: Data) throws -> [CentralDirectoryEntry] {
		let bytes = [UInt8](data)
		guard bytes.count >= 22 else {
			throw SafariArchiveError.invalidArchive("Archive is truncated.")
		}

		// Locate End of Central Directory signature (0x06054b50).
		let minOffset = max(0, bytes.count - 65_557)
		var eocdOffset: Int?
		for offset in stride(from: bytes.count - 22, through: minOffset, by: -1) {
			if readUInt32(bytes, at: offset) == 0x06054b50 {
				eocdOffset = offset
				break
			}
		}
		guard let eocd = eocdOffset else {
			throw SafariArchiveError.invalidArchive("Missing ZIP end-of-central-directory record.")
		}

		let totalEntries = Int(readUInt16(bytes, at: eocd + 10))
		let cdSize = Int(readUInt32(bytes, at: eocd + 12))
		let cdOffset = Int(readUInt32(bytes, at: eocd + 16))
		guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= bytes.count else {
			throw SafariArchiveError.invalidArchive("Central directory bounds exceed archive size.")
		}

		var entries: [CentralDirectoryEntry] = []
		entries.reserveCapacity(totalEntries)
		var cursor = cdOffset

		for _ in 0..<totalEntries {
			guard cursor + 46 <= bytes.count, readUInt32(bytes, at: cursor) == 0x02014b50 else {
				throw SafariArchiveError.invalidArchive("Corrupted ZIP central directory entry.")
			}
			let method = readUInt16(bytes, at: cursor + 10)
			let compressedSize = readUInt32(bytes, at: cursor + 20)
			let uncompressedSize = readUInt32(bytes, at: cursor + 24)
			let nameLen = Int(readUInt16(bytes, at: cursor + 28))
			let extraLen = Int(readUInt16(bytes, at: cursor + 30))
			let commentLen = Int(readUInt16(bytes, at: cursor + 32))
			let localOffset = readUInt32(bytes, at: cursor + 42)
			guard cursor + 46 + nameLen + extraLen + commentLen <= bytes.count else {
				throw SafariArchiveError.invalidArchive("Central directory entry overflows archive.")
			}
			let nameBytes = bytes[(cursor + 46)..<(cursor + 46 + nameLen)]
			let name = String(bytes: nameBytes, encoding: .utf8)
				?? String(bytes: nameBytes, encoding: .isoLatin1)
				?? ""
			entries.append(
				CentralDirectoryEntry(
					name: name,
					compressionMethod: method,
					compressedSize: compressedSize,
					uncompressedSize: uncompressedSize,
					localHeaderOffset: localOffset
				)
			)
			cursor += 46 + nameLen + extraLen + commentLen
		}

		return entries
	}

	private static func extractEntry(_ entry: CentralDirectoryEntry, from data: Data) throws -> Data {
		guard Int(entry.uncompressedSize) <= maxEntryUncompressedBytes else {
			throw SafariArchiveError.entryTooLarge(entry.name)
		}
		let bytes = [UInt8](data)
		let offset = Int(entry.localHeaderOffset)
		guard offset + 30 <= bytes.count, readUInt32(bytes, at: offset) == 0x04034b50 else {
			throw SafariArchiveError.invalidArchive("Missing local header for \(entry.name).")
		}
		let nameLen = Int(readUInt16(bytes, at: offset + 26))
		let extraLen = Int(readUInt16(bytes, at: offset + 28))
		let dataStart = offset + 30 + nameLen + extraLen
		let dataEnd = dataStart + Int(entry.compressedSize)
		guard dataStart >= 0, dataEnd <= bytes.count else {
			throw SafariArchiveError.invalidArchive("Payload bounds exceed archive for \(entry.name).")
		}

		let compressedSlice = Data(bytes[dataStart..<dataEnd])
		switch entry.compressionMethod {
		case 0: // STORE
			return compressedSlice
		case 8: // DEFLATE (raw)
			if entry.uncompressedSize == 0 && compressedSlice.isEmpty {
				return Data()
			}
			let destCapacity = max(Int(entry.uncompressedSize), max(compressedSlice.count * 4, 1024))
			return try inflateRawDeflate(compressedSlice, expectedSize: destCapacity, entryName: entry.name)
		default:
			throw SafariArchiveError.unsupportedCompression(entry.compressionMethod)
		}
	}

	private static func inflateRawDeflate(_ source: Data, expectedSize: Int, entryName: String) throws -> Data {
		var capacity = min(max(expectedSize, 1024), maxEntryUncompressedBytes)
		while capacity <= maxEntryUncompressedBytes {
			var output = [UInt8](repeating: 0, count: capacity)
			let decodedCount = source.withUnsafeBytes { srcPtr -> Int in
				guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
				return output.withUnsafeMutableBufferPointer { dstPtr in
					guard let dstBase = dstPtr.baseAddress else { return 0 }
					return compression_decode_buffer(
						dstBase,
						capacity,
						srcBase,
						source.count,
						nil,
						COMPRESSION_ZLIB
					)
				}
			}
			if decodedCount == 0 {
				throw SafariArchiveError.decompressionFailed(entryName)
			}
			if decodedCount < capacity {
				return Data(output.prefix(decodedCount))
			}
			if capacity == maxEntryUncompressedBytes {
				throw SafariArchiveError.entryTooLarge(entryName)
			}
			capacity = min(capacity * 2, maxEntryUncompressedBytes)
		}
		throw SafariArchiveError.entryTooLarge(entryName)
	}

	private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
		UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
	}

	private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
		UInt32(bytes[offset])
			| (UInt32(bytes[offset + 1]) << 8)
			| (UInt32(bytes[offset + 2]) << 16)
			| (UInt32(bytes[offset + 3]) << 24)
	}
}
