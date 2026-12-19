import Compression
import Foundation

enum SafariArchiveError: Error, LocalizedError, Equatable {
	case invalidArchive(String)
	case unsupportedCompression(UInt16)
	case entryTooLarge(String)
	case archiveTooLarge(Int)
	case decompressionFailed(String)

	var errorDescription: String? {
		switch self {
		case let .invalidArchive(detail): return "Invalid Safari Export archive: \(detail)"
		case let .unsupportedCompression(method): return "Unsupported ZIP compression method: \(method)"
		case let .entryTooLarge(name): return "Archive entry exceeds maximum allowed size: \(name)"
		case let .archiveTooLarge(limit): return "Archive exceeds maximum total uncompressed size (\(limit) bytes)."
		case let .decompressionFailed(name): return "Failed to decompress archive entry: \(name)"
		}
	}
}

/// Pure Swift read-only ZIP reader for Safari Export `.zip` archives.
/// Uses Apple's `Compression` framework (no shell/subprocess execution) and
/// rejects path traversal entries and oversized payloads.
enum SafariArchiveReader {
	static let maxEntryUncompressedBytes = 128 * 1024 * 1024 // 128 MiB
	static let maxArchiveUncompressedBytes = 512 * 1024 * 1024 // 512 MiB

	struct CentralDirectoryEntry {
		let name: String
		let compressionMethod: UInt16
		let compressedSize: UInt32
		let uncompressedSize: UInt32
		let localHeaderOffset: UInt32
	}

	static func listEntries(in zipURL: URL) throws -> [String] {
		let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
		return try data.withUnsafeBytes { rawBuffer in
			try parseCentralDirectory(from: rawBuffer).map(\.name)
		}
	}

	static func readAllEntries(in zipURL: URL) throws -> [String: Data] {
		let data = try Data(contentsOf: zipURL, options: .mappedIfSafe)
		return try readAllEntries(from: data)
	}

	static func readAllEntries(
		from archiveData: Data,
		maxTotalUncompressedBytes: Int = maxArchiveUncompressedBytes
	) throws -> [String: Data] {
		try archiveData.withUnsafeBytes { rawBuffer in
			let entries = try parseCentralDirectory(from: rawBuffer)
			var result: [String: Data] = [:]
			var totalUncompressedBytes = 0

			for entry in entries {
				if entry.name.hasSuffix("/") { continue }
				guard isSafeRelativePath(entry.name) else {
					throw SafariArchiveError.invalidArchive("Unsafe path in archive: \(entry.name)")
				}
				let remainingBudget = maxTotalUncompressedBytes - totalUncompressedBytes
				guard remainingBudget >= 0 else {
					throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
				}
				let extracted = try extractEntry(
					entry,
					from: rawBuffer,
					remainingArchiveBudget: remainingBudget,
					maxTotalUncompressedBytes: maxTotalUncompressedBytes
				)
				if extracted.count > remainingBudget {
					throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
				}
				totalUncompressedBytes += extracted.count
				result[entry.name] = extracted
			}
			return result
		}
	}

	private static func isSafeRelativePath(_ path: String) -> Bool {
		guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
		let components = path.split(separator: "/")
		return !components.contains("..")
	}

	private static func parseCentralDirectory(from buffer: UnsafeRawBufferPointer) throws -> [CentralDirectoryEntry] {
		guard buffer.count >= 22 else {
			throw SafariArchiveError.invalidArchive("Archive is truncated.")
		}

		// Locate End of Central Directory signature (0x06054b50).
		let minOffset = max(0, buffer.count - 65_557)
		var eocdOffset: Int?
		for offset in stride(from: buffer.count - 22, through: minOffset, by: -1) {
			if readUInt32(buffer, at: offset) == 0x06054b50 {
				eocdOffset = offset
				break
			}
		}
		guard let eocd = eocdOffset else {
			throw SafariArchiveError.invalidArchive("Missing ZIP end-of-central-directory record.")
		}

		let totalEntries = Int(readUInt16(buffer, at: eocd + 10))
		let cdSize = Int(readUInt32(buffer, at: eocd + 12))
		let cdOffset = Int(readUInt32(buffer, at: eocd + 16))
		guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= buffer.count else {
			throw SafariArchiveError.invalidArchive("Central directory bounds exceed archive size.")
		}

		var entries: [CentralDirectoryEntry] = []
		entries.reserveCapacity(totalEntries)
		var cursor = cdOffset

		for _ in 0..<totalEntries {
			guard cursor + 46 <= buffer.count, readUInt32(buffer, at: cursor) == 0x02014b50 else {
				throw SafariArchiveError.invalidArchive("Corrupted ZIP central directory entry.")
			}
			let method = readUInt16(buffer, at: cursor + 10)
			let compressedSize = readUInt32(buffer, at: cursor + 20)
			let uncompressedSize = readUInt32(buffer, at: cursor + 24)
			let nameLen = Int(readUInt16(buffer, at: cursor + 28))
			let extraLen = Int(readUInt16(buffer, at: cursor + 30))
			let commentLen = Int(readUInt16(buffer, at: cursor + 32))
			let localOffset = readUInt32(buffer, at: cursor + 42)
			guard cursor + 46 + nameLen + extraLen + commentLen <= buffer.count else {
				throw SafariArchiveError.invalidArchive("Central directory entry overflows archive.")
			}
			let nameBuffer = UnsafeRawBufferPointer(rebasing: buffer[(cursor + 46)..<(cursor + 46 + nameLen)])
			let name = String(decoding: nameBuffer, as: UTF8.self)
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

	private static func extractEntry(
		_ entry: CentralDirectoryEntry,
		from buffer: UnsafeRawBufferPointer,
		remainingArchiveBudget: Int,
		maxTotalUncompressedBytes: Int
	) throws -> Data {
		let declaredSize = Int(entry.uncompressedSize)
		guard declaredSize <= maxEntryUncompressedBytes else {
			throw SafariArchiveError.entryTooLarge(entry.name)
		}
		guard declaredSize <= remainingArchiveBudget else {
			throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
		}
		let offset = Int(entry.localHeaderOffset)
		guard offset + 30 <= buffer.count, readUInt32(buffer, at: offset) == 0x04034b50 else {
			throw SafariArchiveError.invalidArchive("Missing local header for \(entry.name).")
		}
		let nameLen = Int(readUInt16(buffer, at: offset + 26))
		let extraLen = Int(readUInt16(buffer, at: offset + 28))
		let dataStart = offset + 30 + nameLen + extraLen
		let dataEnd = dataStart + Int(entry.compressedSize)
		guard dataStart >= 0, dataEnd <= buffer.count else {
			throw SafariArchiveError.invalidArchive("Payload bounds exceed archive for \(entry.name).")
		}

		let compressedSlice = UnsafeRawBufferPointer(rebasing: buffer[dataStart..<dataEnd])
		switch entry.compressionMethod {
		case 0: // STORE
			guard compressedSlice.count <= maxEntryUncompressedBytes else {
				throw SafariArchiveError.entryTooLarge(entry.name)
			}
			guard compressedSlice.count <= remainingArchiveBudget else {
				throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
			}
			guard !compressedSlice.isEmpty, let baseAddress = compressedSlice.baseAddress else {
				return Data()
			}
			return Data(bytes: baseAddress, count: compressedSlice.count)
		case 8: // DEFLATE (raw)
			if entry.uncompressedSize == 0 && compressedSlice.isEmpty {
				return Data()
			}
			let destCapacity = max(declaredSize, max(compressedSlice.count * 4, 1024))
			return try inflateRawDeflate(
				compressedSlice,
				expectedSize: destCapacity,
				remainingArchiveBudget: remainingArchiveBudget,
				maxTotalUncompressedBytes: maxTotalUncompressedBytes,
				entryName: entry.name
			)
		default:
			throw SafariArchiveError.unsupportedCompression(entry.compressionMethod)
		}
	}

	private static func inflateRawDeflate(
		_ source: UnsafeRawBufferPointer,
		expectedSize: Int,
		remainingArchiveBudget: Int,
		maxTotalUncompressedBytes: Int,
		entryName: String
	) throws -> Data {
		let maxAllowed = min(maxEntryUncompressedBytes, remainingArchiveBudget)
		guard maxAllowed >= 0 else {
			throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
		}
		guard let srcBase = source.bindMemory(to: UInt8.self).baseAddress, !source.isEmpty else {
			return Data()
		}

		// Use streaming decode so valid empty raw-deflate streams (e.g. [0x03, 0x00])
		// and arbitrary output growth stop immediately at the entry or archive cap.
		var dummyByte: UInt8 = 0
		var scratch = [UInt8](repeating: 0, count: min(max(expectedSize, 1024), 64 * 1024))
		let chunkCapacity = scratch.count
		var output = Data()

		return try withUnsafeMutablePointer(to: &dummyByte) { dummyPtr in
			var stream = compression_stream(
				dst_ptr: dummyPtr,
				dst_size: 0,
				src_ptr: srcBase,
				src_size: source.count,
				state: nil
			)
			guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
				throw SafariArchiveError.decompressionFailed(entryName)
			}
			defer { compression_stream_destroy(&stream) }
			// compression_stream_init clears src/dst pointers; assign source bounds afterward.
			stream.src_ptr = srcBase
			stream.src_size = source.count

			while true {
				let status = scratch.withUnsafeMutableBufferPointer { dstPtr -> compression_status in
					guard let dstBase = dstPtr.baseAddress else {
						return COMPRESSION_STATUS_ERROR
					}
					stream.dst_ptr = dstBase
					stream.dst_size = dstPtr.count
					return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
				}
				let produced = chunkCapacity - stream.dst_size
				if produced > 0 {
					if output.count + produced > maxAllowed {
						if maxAllowed == maxEntryUncompressedBytes {
							throw SafariArchiveError.entryTooLarge(entryName)
						}
						throw SafariArchiveError.archiveTooLarge(maxTotalUncompressedBytes)
					}
					output.append(contentsOf: scratch.prefix(produced))
				}
				switch status {
				case COMPRESSION_STATUS_END:
					return output
				case COMPRESSION_STATUS_OK:
					if produced == 0 && stream.src_size == 0 {
						throw SafariArchiveError.decompressionFailed(entryName)
					}
				default:
					throw SafariArchiveError.decompressionFailed(entryName)
				}
			}
		}
	}

	private static func readUInt16(_ buffer: UnsafeRawBufferPointer, at offset: Int) -> UInt16 {
		UInt16(buffer[offset]) | (UInt16(buffer[offset + 1]) << 8)
	}

	private static func readUInt32(_ buffer: UnsafeRawBufferPointer, at offset: Int) -> UInt32 {
		UInt32(buffer[offset])
			| (UInt32(buffer[offset + 1]) << 8)
			| (UInt32(buffer[offset + 2]) << 16)
			| (UInt32(buffer[offset + 3]) << 24)
	}
}
