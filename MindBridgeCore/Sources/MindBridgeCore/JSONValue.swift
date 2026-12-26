import Foundation

/// A JSON value used for raw passthrough of fields MindBridge does not
/// model explicitly (XMind-specific extensions, theme data, task data…).
/// Keeping these verbatim is what makes write-back lossless.
public enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
    public var numberValue: Double? {
        if case .number(let n) = self { return n }
        return nil
    }
    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }
    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }
}

public enum JSONParseError: Error, Equatable {
    case unexpectedEnd
    case unexpectedCharacter(Character, offset: Int)
    case invalidNumber(offset: Int)
    case invalidEscape(offset: Int)
    case trailingContent(offset: Int)
    case tooDeep(offset: Int)
}

/// Minimal deterministic JSON parser/serializer.
/// Written by hand (instead of JSONSerialization) so behaviour is identical
/// on macOS and Linux and booleans/numbers never get confused via NSNumber.
public enum JSONCodec {
    public static func parse(_ data: Data) throws -> JSONValue {
        var parser = Parser(bytes: [UInt8](data))
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { parser.index = 3 } // byte order mark
        let value = try parser.parseValue()
        parser.skipWhitespace()
        guard parser.atEnd else {
            throw JSONParseError.trailingContent(offset: parser.index)
        }
        return value
    }

    public static func serialize(_ value: JSONValue) -> Data {
        Data(stringify(value).utf8)
    }

    public static func stringify(_ value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            guard n.isFinite else { return "0" }
            if n == n.rounded() && abs(n) < 1e15 {
                return String(Int64(n))
            }
            return String(n)
        case .string(let s):
            return "\"" + escape(s) + "\""
        case .array(let a):
            return "[" + a.map(stringify).joined(separator: ",") + "]"
        case .object(let o):
            let parts = o.keys.sorted().map { key in
                "\"" + escape(key) + "\":" + stringify(o[key]!)
            }
            return "{" + parts.joined(separator: ",") + "}"
        }
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// Works on UTF-8 bytes. On `Character`s a combining mark after a
    /// quote or line break would merge with it and hide it.
    private struct Parser {
        let bytes: [UInt8]
        var index = 0
        private var depth = 0
        var atEnd: Bool { index >= bytes.count }

        /// A topic takes three levels. Deeper than any real map, shallow
        /// enough for the recursion over what is read.
        private static let maxDepth = 1_500

        init(bytes: [UInt8]) { self.bytes = bytes }

        private func isAt(_ character: Unicode.Scalar) -> Bool {
            index < bytes.count && bytes[index] == UInt8(ascii: character)
        }

        private var unexpected: JSONParseError {
            index < bytes.count
                ? .unexpectedCharacter(Character(Unicode.Scalar(bytes[index])), offset: index)
                : .unexpectedEnd
        }

        mutating func skipWhitespace() {
            while isAt(" ") || isAt("\n") || isAt("\r") || isAt("\t") { index += 1 }
        }

        mutating func parseValue() throws -> JSONValue {
            skipWhitespace()
            guard index < bytes.count else { throw JSONParseError.unexpectedEnd }
            switch bytes[index] {
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                guard depth < Self.maxDepth else { throw JSONParseError.tooDeep(offset: index) }
                depth += 1
                defer { depth -= 1 }
                return isAt("{") ? try parseObject() : try parseArray()
            case UInt8(ascii: "\""): return .string(try parseString())
            case UInt8(ascii: "t"): try expect("true"); return .bool(true)
            case UInt8(ascii: "f"): try expect("false"); return .bool(false)
            case UInt8(ascii: "n"): try expect("null"); return .null
            default: return try parseNumber()
            }
        }

        mutating func expect(_ literal: String) throws {
            for byte in literal.utf8 {
                guard index < bytes.count, bytes[index] == byte else { throw unexpected }
                index += 1
            }
        }

        mutating func parseObject() throws -> JSONValue {
            index += 1 // {
            var object: [String: JSONValue] = [:]
            skipWhitespace()
            if isAt("}") { index += 1; return .object(object) }
            while true {
                skipWhitespace()
                guard isAt("\"") else { throw unexpected }
                let key = try parseString()
                skipWhitespace()
                guard isAt(":") else { throw unexpected }
                index += 1
                object[key] = try parseValue()
                skipWhitespace()
                if isAt(",") { index += 1; continue }
                if isAt("}") { index += 1; return .object(object) }
                throw unexpected
            }
        }

        mutating func parseArray() throws -> JSONValue {
            index += 1 // [
            var array: [JSONValue] = []
            skipWhitespace()
            if isAt("]") { index += 1; return .array(array) }
            while true {
                array.append(try parseValue())
                skipWhitespace()
                if isAt(",") { index += 1; continue }
                if isAt("]") { index += 1; return .array(array) }
                throw unexpected
            }
        }

        mutating func parseString() throws -> String {
            index += 1 // opening quote
            var out: [UInt8] = []
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                if byte == UInt8(ascii: "\"") { return String(decoding: out, as: UTF8.self) }
                guard byte == UInt8(ascii: "\\") else { out.append(byte); continue }
                guard index < bytes.count else { throw JSONParseError.unexpectedEnd }
                let escape = bytes[index]
                index += 1
                switch escape {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escape)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "u"): out += Array(String(try parseUnicodeEscape()).utf8)
                default: throw JSONParseError.invalidEscape(offset: index - 1)
                }
            }
            throw JSONParseError.unexpectedEnd
        }

        /// Half a surrogate pair becomes U+FFFD; JavaScript writes those,
        /// and one bad character must not cost the whole file.
        mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
            let first = try parseHex4()
            if (0xD800...0xDBFF).contains(first), isAt("\\"), index + 1 < bytes.count,
               bytes[index + 1] == UInt8(ascii: "u") {
                let afterFirst = index
                index += 2
                let second = try parseHex4()
                if (0xDC00...0xDFFF).contains(second),
                   let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)) {
                    return scalar
                }
                index = afterFirst
            }
            return Unicode.Scalar(first) ?? "\u{FFFD}"
        }

        mutating func parseHex4() throws -> UInt32 {
            guard index + 4 <= bytes.count,
                  bytes[index..<index + 4].allSatisfy({ isxdigit(Int32($0)) != 0 }),
                  let value = UInt32(String(decoding: bytes[index..<index + 4], as: UTF8.self), radix: 16)
            else { throw JSONParseError.invalidEscape(offset: index) }
            index += 4
            return value
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = index
            while index < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[index])
                    || isAt("-") || isAt("+") || isAt(".") || isAt("e") || isAt("E") {
                index += 1
            }
            guard let number = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                throw JSONParseError.invalidNumber(offset: start)
            }
            return .number(number)
        }
    }
}

/// Recursion over a map can go deeper than the 512 KB stack of a
/// background thread allows.
public enum DeepStack {
    private final class Box<Value>: @unchecked Sendable { var result: Result<Value, Error>? }

    public static func run<Value>(_ work: @escaping () throws -> Value) throws -> Value {
        let box = Box<Value>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            box.result = Result(catching: work)
            done.signal()
        }
        thread.stackSize = 64 << 20
        thread.qualityOfService = Thread.current.qualityOfService
        thread.start()
        done.wait()
        guard let result = box.result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
}
