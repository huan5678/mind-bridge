import Foundation

/// A stretch of text with one formatting.
public protocol StyledRun: Equatable {
    var text: String { get set }
    init(text: String)
}

extension Array where Element: StyledRun {
    public var text: String { map(\.text).joined() }

    /// Without empty runs, and neighbours that look the same as one.
    public var merged: [Element] {
        reduce(into: []) { result, run in
            guard !run.text.isEmpty else { return }
            if var last = result.last {
                let text = last.text
                last.text = run.text
                if last == run {
                    result[result.count - 1].text = text + run.text
                    return
                }
            }
            result.append(run)
        }
    }

    /// The runs of a part of the text, counted in Unicode scalars.
    private func slice(_ range: Range<Int>) -> [Element] {
        var start = 0
        return compactMap { run in
            let scalars = run.text.unicodeScalars, end = start + scalars.count
            let part = Swift.max(range.lowerBound, start)..<Swift.max(range.lowerBound, start, Swift.min(range.upperBound, end))
            defer { start = end }
            guard !part.isEmpty else { return nil }
            var copy = run
            copy.text = String(String.UnicodeScalarView(
                scalars.dropFirst(part.lowerBound - start).prefix(part.count)))
            return copy
        }
    }

    /// The same runs with other text. Everything before and after the
    /// edited part keeps its formatting; new text looks like the text it
    /// replaces or follows, as when typing.
    public func replacingText(with newText: String) -> [Element] {
        let old = Array<Unicode.Scalar>(text.unicodeScalars), new = Array<Unicode.Scalar>(newText.unicodeScalars)
        let shorter = Swift.min(old.count, new.count)
        var head = 0, tail = 0
        while head < shorter, old[head] == new[head] { head += 1 }
        while tail < shorter - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        guard head + tail > 0 else { return [Element(text: newText)].merged }
        let model = head + tail < old.count ? head : Swift.max(head - 1, 0)
        var inserted = slice(model..<model + 1).first ?? Element(text: "")
        inserted.text = String(String.UnicodeScalarView(new[head..<new.count - tail]))
        return (slice(0..<head) + [inserted] + slice(old.count - tail..<old.count)).merged
    }
}

/// The formatted text of a note: what Xmind's notes editor knows, plus
/// markup of the file that MindBridge only carries along.
public struct RichText: Equatable, Sendable {
    public struct Style: Hashable, Sendable {
        public var isBold = false
        public var isItalic = false
        public var isUnderlined = false
        public var isStruckThrough = false
        public var link: String?
        /// Colours and fonts. Xmind's own editor has none, older notes do.
        public var css: [String: String] = [:]
        /// Other inline tags, such as `sub`.
        public var tags: [String] = []
        /// Source of an element (an image) that one U+FFFC stands for.
        public var element: String?
        public init() {}

        /// The text colour as "#RRGGBB".
        public var color: String? {
            guard let css = css["color"]?.lowercased() else { return nil }
            if css.hasPrefix("rgb") {
                let parts = css.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
                return parts.count < 3 ? nil
                    : HexColor.string(r: parts[0] / 255, g: parts[1] / 255, b: parts[2] / 255)
            }
            return HexColor.components(css.count == 9 ? String(css.prefix(7)) : css)
                .map { HexColor.string(r: $0.r, g: $0.g, b: $0.b) }
        }
    }

    public struct Run: StyledRun, Hashable, Sendable {
        /// U+2028 is a line break within a list item.
        public var text: String
        public var style: Style
        public init(text: String) { self.init(text: text, style: Style()) }
        public init(text: String, style: Style) { self.text = text; self.style = style }
    }

    public enum Kind: Hashable, Sendable {
        case body, heading(Int), quote, code
        /// Level 1 is the outermost list.
        case bullet(Int), number(Int)

        public var listLevel: Int? {
            switch self {
            case .bullet(let level), .number(let level): level
            default: nil
            }
        }
    }

    public struct Paragraph: Hashable, Sendable {
        public var kind: Kind
        public var runs: [Run]
        public init(kind: Kind = .body, runs: [Run] = []) { self.kind = kind; self.runs = runs }
        var lines: [String] { runs.text.components(separatedBy: CharacterSet(charactersIn: "\n\u{2028}")) }
    }

    public static let maxListLevel = 8

    public var paragraphs: [Paragraph]

    public init(paragraphs: [Paragraph] = []) { self.paragraphs = paragraphs }

    public init(plain text: String) {
        paragraphs = text.isEmpty ? [] : Self.lines(text).map { Paragraph(runs: [Run(text: $0)].merged) }
    }

    public var text: String { paragraphs.flatMap(\.lines).joined(separator: "\n") }
    public var isEmpty: Bool { paragraphs.allSatisfy(\.runs.isEmpty) }

    private static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    /// The same note with other text, for changes made without the editor:
    /// untouched paragraphs keep their formatting.
    public func replacingText(with newText: String) -> RichText {
        var lines = Self.lines(newText)[...], rest = paragraphs[...]
        var head: [Paragraph] = [], tail: [Paragraph] = []
        while let next = rest.first, lines.starts(with: next.lines) {
            head.append(next)
            lines.removeFirst(next.lines.count)
            rest.removeFirst()
        }
        while let next = rest.last, lines.reversed().starts(with: next.lines.reversed()) {
            tail.insert(next, at: 0)
            lines.removeLast(next.lines.count)
            rest.removeLast()
        }
        if rest.count == 1, lines.count == 1, let changed = rest.first, let line = lines.first {
            head.append(Paragraph(kind: changed.kind, runs: changed.runs.replacingText(with: line)))
        } else {
            head += lines.map { Paragraph(runs: [Run(text: $0)].merged) }
        }
        return RichText(paragraphs: newText.isEmpty ? [] : head + tail)
    }
}

// MARK: - In a note

extension Note {
    /// `notes` object of a topic. The text comes from the formatted
    /// variants when the plain one is missing.
    init(raw: [String: JSONValue]) {
        self.init(plainText: "", rawNotes: raw)
        plainText = storedText
    }

    /// The best variant in the file, in the order Xmind prefers them.
    private var stored: RichText {
        if let html = rawNotes["realHTML"]?["content"]?.stringValue, !html.isEmpty {
            return RichText(html: html)
        }
        if let ops = rawNotes["ops"]?["ops"]?.arrayValue { return RichText(ops: ops) }
        if let paragraphs = rawNotes["html"]?["content"]?["paragraphs"]?.arrayValue {
            return RichText(spanParagraphs: paragraphs)
        }
        return RichText(plain: rawNotes["plain"]?["content"]?.stringValue ?? "")
    }

    private var storedText: String { rawNotes["plain"]?["content"]?.stringValue ?? stored.text }

    /// The note with its formatting. When `plainText` was changed in code,
    /// the formatting of the rest is kept.
    public var richText: RichText {
        get { plainText == storedText ? stored : stored.replacingText(with: plainText) }
        set {
            plainText = newValue.text
            // `ops` and `html` would still say what the note was before.
            rawNotes = ["plain": .object(["content": .string(plainText)]),
                        "realHTML": .object(["content": .string(newValue.html)])]
        }
    }

    /// As in the file, or in the form current Xmind reads after a change.
    var json: JSONValue {
        guard plainText != storedText else { return .object(rawNotes) }
        var copy = self
        copy.richText = richText
        return .object(copy.rawNotes)
    }
}
