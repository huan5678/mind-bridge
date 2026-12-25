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
}

/// Minimal deterministic JSON parser/serializer.
/// Written by hand (instead of JSONSerialization) so behaviour is identical
/// on macOS and Linux and booleans/numbers never get confused via NSNumber.
public enum JSONCodec {
    public static func parse(_ data: Data) throws -> JSONValue {
        guard let text = String(data: data, encoding: .utf8) else {
            throw JSONParseError.unexpectedEnd
        }
        var parser = Parser(chars: Array(text))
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

    private struct Parser {
        let chars: [Character]
        var index = 0
        var atEnd: Bool { index >= chars.count }

        mutating func skipWhitespace() {
            while index < chars.count && (chars[index] == " " || chars[index] == "\n"
                    || chars[index] == "\r" || chars[index] == "\t") {
                index += 1
            }
        }

        mutating func parseValue() throws -> JSONValue {
            skipWhitespace()
            guard index < chars.count else { throw JSONParseError.unexpectedEnd }
            switch chars[index] {
            case "{": return try parseObject()
            case "[": return try parseArray()
            case "\"": return .string(try parseString())
            case "t":
                try expect("true"); return .bool(true)
            case "f":
                try expect("false"); return .bool(false)
            case "n":
                try expect("null"); return .null
            default:
                return try parseNumber()
            }
        }

        mutating func expect(_ literal: String) throws {
            for c in literal {
                guard index < chars.count, chars[index] == c else {
                    throw JSONParseError.unexpectedCharacter(
                        index < chars.count ? chars[index] : "?", offset: index)
                }
                index += 1
            }
        }

        mutating func parseObject() throws -> JSONValue {
            index += 1 // {
            var object: [String: JSONValue] = [:]
            skipWhitespace()
            if index < chars.count && chars[index] == "}" {
                index += 1
                return .object(object)
            }
            while true {
                skipWhitespace()
                guard index < chars.count, chars[index] == "\"" else {
                    throw JSONParseError.unexpectedCharacter(
                        index < chars.count ? chars[index] : "?", offset: index)
                }
                let key = try parseString()
                skipWhitespace()
                guard index < chars.count, chars[index] == ":" else {
                    throw JSONParseError.unexpectedCharacter(
                        index < chars.count ? chars[index] : "?", offset: index)
                }
                index += 1
                object[key] = try parseValue()
                skipWhitespace()
                guard index < chars.count else { throw JSONParseError.unexpectedEnd }
                if chars[index] == "," { index += 1; continue }
                if chars[index] == "}" { index += 1; break }
                throw JSONParseError.unexpectedCharacter(chars[index], offset: index)
            }
            return .object(object)
        }

        mutating func parseArray() throws -> JSONValue {
            index += 1 // [
            var array: [JSONValue] = []
            skipWhitespace()
            if index < chars.count && chars[index] == "]" {
                index += 1
                return .array(array)
            }
            while true {
                array.append(try parseValue())
                skipWhitespace()
                guard index < chars.count else { throw JSONParseError.unexpectedEnd }
                if chars[index] == "," { index += 1; continue }
                if chars[index] == "]" { index += 1; break }
                throw JSONParseError.unexpectedCharacter(chars[index], offset: index)
            }
            return .array(array)
        }

        mutating func parseString() throws -> String {
            index += 1 // opening quote
            var out = ""
            while index < chars.count {
                let c = chars[index]
                index += 1
                if c == "\"" { return out }
                if c == "\\" {
                    guard index < chars.count else { throw JSONParseError.unexpectedEnd }
                    let esc = chars[index]
                    index += 1
                    switch esc {
                    case "\"": out.append("\"")
                    case "\\": out.append("\\")
                    case "/": out.append("/")
                    case "b": out.append("\u{08}")
                    case "f": out.append("\u{0C}")
                    case "n": out.append("\n")
                    case "r": out.append("\r")
                    case "t": out.append("\t")
                    case "u":
                        let scalar = try parseUnicodeEscape()
                        out.unicodeScalars.append(scalar)
                    default:
                        throw JSONParseError.invalidEscape(offset: index - 1)
                    }
                } else {
                    out.append(c)
                }
            }
            throw JSONParseError.unexpectedEnd
        }

        mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
            let first = try parseHex4()
            if (0xD800...0xDBFF).contains(first) {
                // High surrogate; expect \uXXXX low surrogate.
                guard index + 1 < chars.count, chars[index] == "\\", chars[index + 1] == "u" else {
                    throw JSONParseError.invalidEscape(offset: index)
                }
                index += 2
                let second = try parseHex4()
                guard (0xDC00...0xDFFF).contains(second) else {
                    throw JSONParseError.invalidEscape(offset: index)
                }
                let combined = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                guard let scalar = Unicode.Scalar(combined) else {
                    throw JSONParseError.invalidEscape(offset: index)
                }
                return scalar
            }
            guard let scalar = Unicode.Scalar(first) else {
                throw JSONParseError.invalidEscape(offset: index)
            }
            return scalar
        }

        mutating func parseHex4() throws -> UInt32 {
            var value: UInt32 = 0
            for _ in 0..<4 {
                guard index < chars.count, let digit = chars[index].hexDigitValue else {
                    throw JSONParseError.invalidEscape(offset: index)
                }
                value = value * 16 + UInt32(digit)
                index += 1
            }
            return value
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = index
            if index < chars.count && chars[index] == "-" { index += 1 }
            while index < chars.count && (chars[index].isNumber || chars[index] == "."
                    || chars[index] == "e" || chars[index] == "E"
                    || chars[index] == "+" || chars[index] == "-") {
                index += 1
            }
            let text = String(chars[start..<index])
            guard let number = Double(text) else {
                throw JSONParseError.invalidNumber(offset: start)
            }
            return .number(number)
        }
    }
}
