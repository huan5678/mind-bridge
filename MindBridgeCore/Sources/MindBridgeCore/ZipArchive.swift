import Foundation

public struct ZipEntry: Equatable, Sendable {
    public var name: String
    public var data: Data
    public init(name: String, data: Data) { self.name = name; self.data = data }
}

public enum ZipError: Error, Equatable {
    case notAZipArchive
    case truncated
    case unsupportedCompressionMethod(UInt16, entry: String)
    case crcMismatch(entry: String)
    case corruptDeflateStream
}

/// Archive access is behind protocols so the macOS app can inject a
/// Compression-framework / ZIPFoundation implementation if it wants,
/// while the core stays dependency-free and testable on Linux.
public protocol ArchiveReading: Sendable {
    func readEntries(from data: Data) throws -> [ZipEntry]
    /// Read a single entry by name without inflating the rest of the
    /// archive (used for package thumbnails on the home screen).
    /// Returns nil when the archive has no such entry.
    func readEntry(named name: String, from data: Data) throws -> Data?
}

extension ArchiveReading {
    public func readEntry(named name: String, from data: Data) throws -> Data? {
        try readEntries(from: data).first(where: { $0.name == name })?.data
    }
}
public protocol ArchiveWriting: Sendable {
    func writeEntries(_ entries: [ZipEntry]) throws -> Data
}

/// Pure-Swift ZIP reader (stored + deflate) and writer (stored).
/// Stored entries are valid ZIP; XMind opens them fine, files are just
/// a bit larger than deflated ones.
public struct PureSwiftZip: ArchiveReading, ArchiveWriting {
    public init() {}

    // MARK: Reading

    public func readEntries(from data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        return try centralDirectory(in: bytes).map { entry in
            ZipEntry(name: entry.name, data: try payload(of: entry, in: bytes))
        }
    }

    /// Selective read: parses the central directory, then inflates only
    /// the matching entry. Other entries are never decompressed, so a
    /// corrupt or huge sibling entry does not affect the result.
    public func readEntry(named name: String, from data: Data) throws -> Data? {
        let bytes = [UInt8](data)
        guard let entry = try centralDirectory(in: bytes)
            .first(where: { $0.name == name }) else { return nil }
        return try payload(of: entry, in: bytes)
    }

    private struct CentralEntry {
        var name: String
        var method: UInt16
        var expectedCRC: UInt32
        var compressedSize: Int
        var localOffset: Int
    }

    private func centralDirectory(in bytes: [UInt8]) throws -> [CentralEntry] {
        guard bytes.count >= 22 else { throw ZipError.notAZipArchive }
        // Find End Of Central Directory record (scan from the end).
        var eocd: Int? = nil
        let scanStart = max(0, bytes.count - 22 - 65536)
        var i = bytes.count - 22
        while i >= scanStart {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard let eocdOffset = eocd else { throw ZipError.notAZipArchive }
        func u16(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
                | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        let entryCount = u16(eocdOffset + 10)
        var cursor = u32(eocdOffset + 16) // central directory offset
        var entries: [CentralEntry] = []
        for _ in 0..<entryCount {
            guard cursor + 46 <= bytes.count,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02
            else { throw ZipError.truncated }
            let nameLength = u16(cursor + 28)
            let extraLength = u16(cursor + 30)
            let commentLength = u16(cursor + 32)
            let nameStart = cursor + 46
            guard nameStart + nameLength <= bytes.count else { throw ZipError.truncated }
            let name = String(bytes: bytes[nameStart..<(nameStart + nameLength)], encoding: .utf8) ?? ""
            entries.append(CentralEntry(
                name: name,
                method: UInt16(u16(cursor + 10)),
                expectedCRC: UInt32(u32(cursor + 16)),
                compressedSize: u32(cursor + 20),
                localOffset: u32(cursor + 42)))
            cursor = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    private func payload(of entry: CentralEntry, in bytes: [UInt8]) throws -> Data {
        func u16(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
        // Local header: skip to data.
        let localOffset = entry.localOffset
        guard localOffset + 30 <= bytes.count,
              bytes[localOffset] == 0x50, bytes[localOffset + 1] == 0x4B,
              bytes[localOffset + 2] == 0x03, bytes[localOffset + 3] == 0x04
        else { throw ZipError.truncated }
        let localNameLength = u16(localOffset + 26)
        let localExtraLength = u16(localOffset + 28)
        let dataStart = localOffset + 30 + localNameLength + localExtraLength
        guard dataStart + entry.compressedSize <= bytes.count else {
            throw ZipError.truncated
        }
        let compressed = Array(bytes[dataStart..<(dataStart + entry.compressedSize)])
        let payload: [UInt8]
        switch entry.method {
        case 0:
            payload = compressed
        case 8:
            payload = try Inflate.decompress(compressed)
        default:
            throw ZipError.unsupportedCompressionMethod(entry.method, entry: entry.name)
        }
        guard CRC32.checksum(payload) == entry.expectedCRC else {
            throw ZipError.crcMismatch(entry: entry.name)
        }
        return Data(payload)
    }

    // MARK: Writing (stored, no compression)

    public func writeEntries(_ entries: [ZipEntry]) throws -> Data {
        var out: [UInt8] = []
        var central: [UInt8] = []
        func appendU16(_ value: Int, to array: inout [UInt8]) {
            array.append(UInt8(value & 0xFF))
            array.append(UInt8((value >> 8) & 0xFF))
        }
        func appendU32(_ value: UInt32, to array: inout [UInt8]) {
            array.append(UInt8(value & 0xFF))
            array.append(UInt8((value >> 8) & 0xFF))
            array.append(UInt8((value >> 16) & 0xFF))
            array.append(UInt8((value >> 24) & 0xFF))
        }
        for entry in entries {
            let nameBytes = [UInt8](entry.name.utf8)
            let payload = [UInt8](entry.data)
            let crc = CRC32.checksum(payload)
            let localOffset = out.count
            // Local file header
            appendU32(0x04034B50, to: &out)
            appendU16(20, to: &out)          // version needed
            appendU16(0x0800, to: &out)      // UTF-8 filename flag
            appendU16(0, to: &out)           // stored
            appendU16(0, to: &out)           // mod time
            appendU16(0x21, to: &out)        // mod date (1980-01-01)
            appendU32(crc, to: &out)
            appendU32(UInt32(payload.count), to: &out)
            appendU32(UInt32(payload.count), to: &out)
            appendU16(nameBytes.count, to: &out)
            appendU16(0, to: &out)           // extra length
            out.append(contentsOf: nameBytes)
            out.append(contentsOf: payload)
            // Central directory record
            appendU32(0x02014B50, to: &central)
            appendU16(20, to: &central)      // version made by
            appendU16(20, to: &central)      // version needed
            appendU16(0x0800, to: &central)
            appendU16(0, to: &central)
            appendU16(0, to: &central)
            appendU16(0x21, to: &central)
            appendU32(crc, to: &central)
            appendU32(UInt32(payload.count), to: &central)
            appendU32(UInt32(payload.count), to: &central)
            appendU16(nameBytes.count, to: &central)
            appendU16(0, to: &central)       // extra
            appendU16(0, to: &central)       // comment
            appendU16(0, to: &central)       // disk number
            appendU16(0, to: &central)       // internal attrs
            appendU32(0, to: &central)       // external attrs
            appendU32(UInt32(localOffset), to: &central)
            central.append(contentsOf: nameBytes)
        }
        let centralOffset = out.count
        out.append(contentsOf: central)
        // End of central directory
        appendU32(0x06054B50, to: &out)
        appendU16(0, to: &out)
        appendU16(0, to: &out)
        appendU16(entries.count, to: &out)
        appendU16(entries.count, to: &out)
        appendU32(UInt32(central.count), to: &out)
        appendU32(UInt32(centralOffset), to: &out)
        appendU16(0, to: &out)
        return Data(out)
    }
}

public enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var crc = UInt32(i)
        for _ in 0..<8 {
            crc = (crc & 1) != 0 ? (0xEDB88320 ^ (crc >> 1)) : (crc >> 1)
        }
        return crc
    }
    public static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

/// RFC 1951 DEFLATE decompression (raw stream, as used inside ZIP).
enum Inflate {
    /// Files come from anywhere; a few KB can unpack to gigabytes.
    static let maximumSize = 512 * 1024 * 1024

    static func decompress(_ input: [UInt8]) throws -> [UInt8] {
        var reader = BitReader(bytes: input)
        var output: [UInt8] = []
        while true {
            let isFinal = try reader.bits(1) == 1
            let blockType = try reader.bits(2)
            switch blockType {
            case 0:
                reader.alignToByte()
                let length = try reader.byte() | (try reader.byte() << 8)
                _ = try reader.byte(); _ = try reader.byte() // NLEN
                for _ in 0..<length { output.append(UInt8(try reader.byte())) }
            case 1:
                let (literal, distance) = fixedTables()
                try inflateBlock(reader: &reader, output: &output,
                                 literalTable: literal, distanceTable: distance)
            case 2:
                let (literal, distance) = try dynamicTables(reader: &reader)
                try inflateBlock(reader: &reader, output: &output,
                                 literalTable: literal, distanceTable: distance)
            default:
                throw ZipError.corruptDeflateStream
            }
            if isFinal { break }
        }
        return output
    }

    private static func inflateBlock(reader: inout BitReader, output: inout [UInt8],
                                     literalTable: Huffman, distanceTable: Huffman) throws {
        let lengthBases = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                           35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
        let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                           3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
        let distanceBases = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                             257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                             8193, 12289, 16385, 24577]
        let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                             7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
        while true {
            let symbol = try literalTable.decode(reader: &reader)
            if symbol < 256 {
                output.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < lengthBases.count else { throw ZipError.corruptDeflateStream }
                var length = lengthBases[lengthIndex]
                if lengthExtra[lengthIndex] > 0 {
                    length += try reader.bits(lengthExtra[lengthIndex])
                }
                let distanceSymbol = try distanceTable.decode(reader: &reader)
                guard distanceSymbol < distanceBases.count else { throw ZipError.corruptDeflateStream }
                var distance = distanceBases[distanceSymbol]
                if distanceExtra[distanceSymbol] > 0 {
                    distance += try reader.bits(distanceExtra[distanceSymbol])
                }
                guard distance <= output.count, output.count < maximumSize
                else { throw ZipError.corruptDeflateStream }
                var copyIndex = output.count - distance
                for _ in 0..<length {
                    output.append(output[copyIndex])
                    copyIndex += 1
                }
            }
        }
    }

    private static func fixedTables() -> (Huffman, Huffman) {
        var literalLengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { literalLengths[i] = 9 }
        for i in 256..<280 { literalLengths[i] = 7 }
        let distanceLengths = [Int](repeating: 5, count: 32)
        return (Huffman(lengths: literalLengths), Huffman(lengths: distanceLengths))
    }

    private static func dynamicTables(reader: inout BitReader) throws -> (Huffman, Huffman) {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeLengthCount = try reader.bits(4) + 4
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var codeLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeLengthCount {
            codeLengths[order[i]] = try reader.bits(3)
        }
        let codeTable = Huffman(lengths: codeLengths)
        var lengths: [Int] = []
        while lengths.count < literalCount + distanceCount {
            let symbol = try codeTable.decode(reader: &reader)
            switch symbol {
            case 0...15:
                lengths.append(symbol)
            case 16:
                guard let previous = lengths.last else { throw ZipError.corruptDeflateStream }
                let repeatCount = try reader.bits(2) + 3
                lengths.append(contentsOf: [Int](repeating: previous, count: repeatCount))
            case 17:
                let repeatCount = try reader.bits(3) + 3
                lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
            case 18:
                let repeatCount = try reader.bits(7) + 11
                lengths.append(contentsOf: [Int](repeating: 0, count: repeatCount))
            default:
                throw ZipError.corruptDeflateStream
            }
        }
        guard lengths.count == literalCount + distanceCount else {
            throw ZipError.corruptDeflateStream
        }
        return (Huffman(lengths: Array(lengths[..<literalCount])),
                Huffman(lengths: Array(lengths[literalCount...])))
    }

    struct BitReader {
        let bytes: [UInt8]
        var byteIndex = 0
        var bitBuffer: UInt32 = 0
        var bitCount = 0

        mutating func bits(_ count: Int) throws -> Int {
            while bitCount < count {
                guard byteIndex < bytes.count else { throw ZipError.corruptDeflateStream }
                bitBuffer |= UInt32(bytes[byteIndex]) << UInt32(bitCount)
                byteIndex += 1
                bitCount += 8
            }
            let value = Int(bitBuffer & UInt32((1 << count) - 1))
            bitBuffer >>= UInt32(count)
            bitCount -= count
            return value
        }

        mutating func alignToByte() {
            let drop = bitCount % 8
            bitBuffer >>= UInt32(drop)
            bitCount -= drop
        }

        mutating func byte() throws -> Int { try bits(8) }
    }

    struct Huffman {
        // Canonical Huffman decoding via (length, code) lookup built once.
        private var table: [Int: Int] = [:] // key: (length << 16) | code -> symbol
        private var maxLength = 0

        init(lengths: [Int]) {
            maxLength = lengths.max() ?? 0
            var nextCode: [Int: Int] = [:]
            var code = 0
            for length in 1...max(1, maxLength) {
                code <<= 1
                nextCode[length] = code
                code += lengths.filter { $0 == length }.count
            }
            var counters: [Int: Int] = [:]
            for (symbol, length) in lengths.enumerated() where length > 0 {
                let assigned = (nextCode[length] ?? 0) + (counters[length] ?? 0)
                counters[length] = (counters[length] ?? 0) + 1
                table[(length << 16) | assigned] = symbol
            }
        }

        func decode(reader: inout BitReader) throws -> Int {
            var code = 0
            for length in 1...max(1, maxLength) {
                code = (code << 1) | (try reader.bits(1))
                if let symbol = table[(length << 16) | code] {
                    return symbol
                }
            }
            throw ZipError.corruptDeflateStream
        }
    }
}
