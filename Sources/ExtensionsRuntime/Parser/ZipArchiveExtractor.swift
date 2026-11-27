import Compression
import Foundation

/// Pure-Swift ZIP archive extractor (Stored + Deflate via `Compression`) with path-traversal protection
/// and `/usr/bin/unzip` fallback for non-standard entries.
public enum ZipArchiveExtractor: Sendable {
    public struct Entry: Sendable, Equatable {
        public let relativePath: String
        public let data: Data
        public let isDirectory: Bool
    }

    private static let maxArchiveBytes = 50 * 1024 * 1024
    private static let maxUncompressedTotalBytes = 100 * 1024 * 1024

    /// Extracts all entries from in-memory ZIP archive bytes.
    public static func extractEntries(from archiveData: Data) throws -> [Entry] {
        guard archiveData.count <= maxArchiveBytes else {
            throw ExtensionParserError.invalidArchive("Archive exceeds maximum size limit.")
        }
        guard archiveData.count >= 22 else {
            throw ExtensionParserError.invalidArchive("Archive data is truncated.")
        }

        if let entries = try extractPureSwift(archiveData: archiveData) {
            return entries
        }

        // Fallback to /usr/bin/unzip in an isolated temp directory if archive uses exotic compression
        return try extractUsingSystemUnzip(archiveData: archiveData)
    }

    /// Extracts ZIP archive data to a unique isolated temporary directory and returns its URL.
    public static func extractToTempDirectory(from archiveData: Data) throws -> URL {
        let entries = try extractEntries(from: archiveData)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BobClipExt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        for entry in entries {
            let targetURL = tempRoot.appendingPathComponent(entry.relativePath, isDirectory: entry.isDirectory)
            if entry.isDirectory {
                try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(
                    at: targetURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try entry.data.write(to: targetURL, options: .atomic)
            }
        }
        return tempRoot
    }

    /// Creates a valid uncompressed or deflate-compressed ZIP archive from `(relativePath, data)` pairs.
    public static func createArchive(entries: [(relativePath: String, data: Data)], compress: Bool = true) throws -> Data {
        try createArchiveInternal(entries: entries, compress: compress, validatePaths: true)
    }

    static func createArchiveInternal(
        entries: [(relativePath: String, data: Data)],
        compress: Bool,
        validatePaths: Bool
    ) throws -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for item in entries {
            let sanitized = validatePaths ? try sanitizePath(item.relativePath) : item.relativePath
            let nameData = Data(sanitized.utf8)
            let rawData = item.data
            let crc = crc32(rawData)

            var method: UInt16 = 0
            var payload = rawData
            if compress && rawData.count > 16, let deflated = deflateRaw(rawData), deflated.count < rawData.count {
                method = 8
                payload = deflated
            }

            let localOffset = UInt32(archive.count)

            // Local file header (30 bytes + name)
            archive.appendUInt32LE(0x04034b50)
            archive.appendUInt16LE(20) // version needed
            archive.appendUInt16LE(0x0800) // UTF-8 filename flag
            archive.appendUInt16LE(method)
            archive.appendUInt16LE(0) // mod time
            archive.appendUInt16LE(0) // mod date
            archive.appendUInt32LE(crc)
            archive.appendUInt32LE(UInt32(payload.count))
            archive.appendUInt32LE(UInt32(rawData.count))
            archive.appendUInt16LE(UInt16(nameData.count))
            archive.appendUInt16LE(0) // extra length
            archive.append(nameData)
            archive.append(payload)

            // Central directory header (46 bytes + name)
            centralDirectory.appendUInt32LE(0x02014b50)
            centralDirectory.appendUInt16LE(20) // version made by
            centralDirectory.appendUInt16LE(20) // version needed
            centralDirectory.appendUInt16LE(0x0800) // UTF-8 flag
            centralDirectory.appendUInt16LE(method)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt16LE(0)
            centralDirectory.appendUInt32LE(crc)
            centralDirectory.appendUInt32LE(UInt32(payload.count))
            centralDirectory.appendUInt32LE(UInt32(rawData.count))
            centralDirectory.appendUInt16LE(UInt16(nameData.count))
            centralDirectory.appendUInt16LE(0) // extra
            centralDirectory.appendUInt16LE(0) // comment
            centralDirectory.appendUInt16LE(0) // disk start
            centralDirectory.appendUInt16LE(0) // internal attrs
            centralDirectory.appendUInt32LE(0) // external attrs
            centralDirectory.appendUInt32LE(localOffset)
            centralDirectory.append(nameData)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory (22 bytes)
        archive.appendUInt32LE(0x06054b50)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(0)
        archive.appendUInt16LE(UInt16(entries.count))
        archive.appendUInt16LE(UInt16(entries.count))
        archive.appendUInt32LE(cdSize)
        archive.appendUInt32LE(cdOffset)
        archive.appendUInt16LE(0)

        return archive
    }

    // MARK: - Pure Swift ZIP Reader

    private static func extractPureSwift(archiveData: Data) throws -> [Entry]? {
        guard let eocdOffset = findEOCD(in: archiveData) else {
            throw ExtensionParserError.invalidArchive("End of central directory not found.")
        }

        let totalEntries = Int(archiveData.readUInt16LE(at: eocdOffset + 10))
        let cdSize = Int(archiveData.readUInt32LE(at: eocdOffset + 12))
        let cdOffset = Int(archiveData.readUInt32LE(at: eocdOffset + 16))

        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= eocdOffset else {
            throw ExtensionParserError.invalidArchive("Central directory bounds are invalid.")
        }

        var cursor = cdOffset
        var entries: [Entry] = []
        var totalUncompressed = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= archiveData.count else {
                throw ExtensionParserError.invalidArchive("Truncated central directory entry.")
            }
            let sig = archiveData.readUInt32LE(at: cursor)
            guard sig == 0x02014b50 else {
                throw ExtensionParserError.invalidArchive("Invalid central directory header signature.")
            }

            let method = archiveData.readUInt16LE(at: cursor + 10)
            let expectedCRC = archiveData.readUInt32LE(at: cursor + 16)
            let compressedSize = Int(archiveData.readUInt32LE(at: cursor + 20))
            let uncompressedSize = Int(archiveData.readUInt32LE(at: cursor + 24))
            let nameLen = Int(archiveData.readUInt16LE(at: cursor + 28))
            let extraLen = Int(archiveData.readUInt16LE(at: cursor + 30))
            let commentLen = Int(archiveData.readUInt16LE(at: cursor + 32))
            let localOffset = Int(archiveData.readUInt32LE(at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd + extraLen + commentLen <= archiveData.count else {
                throw ExtensionParserError.invalidArchive("Central directory entry exceeds archive size.")
            }

            let nameData = archiveData.subdata(in: nameStart..<nameEnd)
            let rawName = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            cursor = nameEnd + extraLen + commentLen

            // Skip AppleDouble resource fork noise
            if rawName.hasPrefix("__MACOSX/") || rawName == "__MACOSX" {
                continue
            }

            let isDirectory = rawName.hasSuffix("/")
            let cleanPath = try sanitizePath(rawName)
            guard !cleanPath.isEmpty else { continue }

            if isDirectory {
                entries.append(Entry(relativePath: cleanPath, data: Data(), isDirectory: true))
                continue
            }

            totalUncompressed += uncompressedSize
            guard totalUncompressed <= maxUncompressedTotalBytes else {
                throw ExtensionParserError.invalidArchive("Decompressed content exceeds safety limit.")
            }

            guard localOffset + 30 <= archiveData.count,
                  archiveData.readUInt32LE(at: localOffset) == 0x04034b50 else {
                throw ExtensionParserError.invalidArchive("Invalid local file header for \(cleanPath).")
            }
            let localNameLen = Int(archiveData.readUInt16LE(at: localOffset + 26))
            let localExtraLen = Int(archiveData.readUInt16LE(at: localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize

            guard dataStart >= 0, dataEnd <= archiveData.count else {
                throw ExtensionParserError.invalidArchive("Compressed payload out of bounds for \(cleanPath).")
            }

            let compressedSlice = archiveData.subdata(in: dataStart..<dataEnd)
            let fileData: Data
            switch method {
            case 0:
                fileData = compressedSlice
            case 8:
                guard let inflated = inflateRaw(compressedSlice, expectedSize: uncompressedSize) else {
                    throw ExtensionParserError.invalidArchive("Deflate decompression failed for \(cleanPath).")
                }
                fileData = inflated
            default:
                // Unsupported method in pure Swift -> allow fallback to /usr/bin/unzip
                return nil
            }

            guard fileData.count == uncompressedSize else {
                throw ExtensionParserError.invalidArchive("Size mismatch after decompressing \(cleanPath).")
            }
            if expectedCRC != 0 && crc32(fileData) != expectedCRC {
                throw ExtensionParserError.invalidArchive("CRC32 verification failed for \(cleanPath).")
            }

            entries.append(Entry(relativePath: cleanPath, data: fileData, isDirectory: false))
        }

        return entries
    }

    private static func findEOCD(in data: Data) -> Int? {
        let minOffset = max(0, data.count - (22 + 65535))
        var offset = data.count - 22
        while offset >= minOffset {
            if data.readUInt32LE(at: offset) == 0x06054b50 {
                let commentLength = Int(data.readUInt16LE(at: offset + 20))
                if offset + 22 + commentLength == data.count {
                    return offset
                }
            }
            offset -= 1
        }
        return nil
    }

    private static func inflateRaw(_ compressed: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 {
            return Data()
        }
        let destinationCapacity = max(expectedSize, 1)
        var destination = Data(count: destinationCapacity)
        let decodedSize = compressed.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destination.withUnsafeMutableBytes { dstPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    destinationCapacity,
                    srcBase,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedSize > 0 else { return nil }
        destination.count = decodedSize
        return destination
    }

    private static func deflateRaw(_ raw: Data) -> Data? {
        guard !raw.isEmpty else { return Data() }
        let capacity = max(raw.count + 64, 128)
        var destination = Data(count: capacity)
        let encodedSize = raw.withUnsafeBytes { srcPtr -> Int in
            guard let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return destination.withUnsafeMutableBytes { dstPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(
                    dstBase,
                    capacity,
                    srcBase,
                    raw.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard encodedSize > 0 else { return nil }
        destination.count = encodedSize
        return destination
    }

    // MARK: - /usr/bin/unzip Fallback

    private static func extractUsingSystemUnzip(archiveData: Data) throws -> [Entry] {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("BobClipUnzip-\(UUID().uuidString)", isDirectory: true)
        let zipURL = tempRoot.appendingPathComponent("archive.zip")
        let destURL = tempRoot.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: destURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        try archiveData.write(to: zipURL, options: .atomic)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", zipURL.path, "-d", destURL.path]
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw ExtensionParserError.invalidArchive("/usr/bin/unzip exited with status \(process.terminationStatus).")
        }

        var entries: [Entry] = []
        if let enumerator = fm.enumerator(at: destURL, includingPropertiesForKeys: [.isDirectoryKey]) {
            while let item = enumerator.nextObject() as? URL {
                let rel = item.path.replacingOccurrences(of: destURL.path + "/", with: "")
                if rel.hasPrefix("__MACOSX") || rel.isEmpty { continue }
                let clean = try sanitizePath(rel)
                let values = try item.resourceValues(forKeys: [.isDirectoryKey])
                let isDir = values.isDirectory ?? false
                let data = isDir ? Data() : try Data(contentsOf: item)
                entries.append(Entry(relativePath: clean, data: data, isDirectory: isDir))
            }
        }
        return entries
    }

    private static func sanitizePath(_ raw: String) throws -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if path.hasPrefix("/") {
            throw ExtensionParserError.pathTraversalDetected(raw)
        }
        let components = path.split(separator: "/").map(String.init)
        for comp in components {
            if comp == ".." || comp == "." || comp.isEmpty {
                if comp == ".." {
                    throw ExtensionParserError.pathTraversalDetected(raw)
                }
            }
        }
        return components.filter { $0 != "." && !$0.isEmpty }.joined(separator: "/")
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        UInt32(self[offset])
            | (UInt32(self[offset + 1]) << 8)
            | (UInt32(self[offset + 2]) << 16)
            | (UInt32(self[offset + 3]) << 24)
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
