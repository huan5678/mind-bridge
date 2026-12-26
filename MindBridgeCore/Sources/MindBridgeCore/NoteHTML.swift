import Foundation

// Notes of Xmind are the HTML of its editor (Trix): `div` paragraphs, `ul` /
// `ol` with nested lists inside `li`, `strong`, `em`, `u`, `del`, `a`. The
// HTML of a file is untrusted, so only that is understood, a few things are
// carried along as they are, and nothing is ever loaded.

extension RichText {
    /// Links a note may have; anything else is shown as plain text.
    public static func allowedLink(_ text: String) -> String? {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheme = link.prefix { $0 != ":" }.lowercased()
        return ["http", "https", "mailto", "file", "xmind"].contains(scheme) && scheme.count < link.count
            ? link : nil
    }

    /// What was copied elsewhere: without its colours, fonts and images,
    /// which would load from the web.
    public init(pastedHTML html: String) {
        self.init(html: html)
        for paragraph in paragraphs.indices {
            paragraphs[paragraph].runs.removeAll { $0.style.element != nil }
            for run in paragraphs[paragraph].runs.indices {
                paragraphs[paragraph].runs[run].style.css = [:]
                paragraphs[paragraph].runs[run].style.tags = []
            }
            paragraphs[paragraph].runs = paragraphs[paragraph].runs.merged
        }
    }

    public init(html: String) {
        // Older versions stored the plain text here as well.
        if !html.utf8.contains(UInt8(ascii: "<")) {
            self.init(plain: NoteHTMLParser.decoded(html))
        } else {
            var parser = NoteHTMLParser(html)
            self.init(paragraphs: parser.parse())
        }
    }

    // MARK: Writing

    public var html: String {
        let paragraphs = paragraphs.flatMap(\.splitAtBreaks)
        var out = ""
        var lists: [String] = []
        func closeLists(to level: Int) {
            while lists.count > level { out += "</li></\(lists.removeLast())>" }
        }
        var index = 0
        while index < paragraphs.count {
            let paragraph = paragraphs[index]
            index += 1
            if let level = paragraph.kind.listLevel {
                var tag = "ul"
                if case .number = paragraph.kind { tag = "ol" }
                // A list can only be one level deeper than the item it is in.
                let level = min(max(level, 1), lists.count + 1)
                closeLists(to: level)
                if lists.count == level, lists.last != tag { closeLists(to: level - 1) }
                if lists.count == level {
                    out += "</li><li>"
                } else {
                    out += "<\(tag)><li>"
                    lists.append(tag)
                }
                out += paragraph.runs.isEmpty ? "<br>" : paragraph.inlineHTML
                continue
            }
            closeLists(to: 0)
            var lines = [paragraph.inlineHTML]
            if paragraph.kind == .quote || paragraph.kind == .code {
                while index < paragraphs.count, paragraphs[index].kind == paragraph.kind {
                    lines.append(paragraphs[index].inlineHTML)
                    index += 1
                }
            }
            switch paragraph.kind {
            case .code:
                // The first line break after `pre` and the last do not count.
                out += "<pre>" + (lines[0].isEmpty ? "\n" : "") + lines.joined(separator: "\n")
                    + (lines.last == "" ? "\n" : "") + "</pre>"
            case .quote:
                out += "<blockquote>" + lines.joined(separator: "<br>")
                    + (lines.last == "" ? "<br>" : "") + "</blockquote>"
            case .heading(let level):
                out += "<h\(level)>\(lines[0].isEmpty ? "<br>" : lines[0])</h\(level)>"
            default:
                out += "<div>\(lines[0].isEmpty ? "<br>" : lines[0])</div>"
            }
        }
        closeLists(to: 0)
        return out
    }
}

private extension RichText.Paragraph {
    /// Only list items hold several lines; elsewhere each is a paragraph.
    var splitAtBreaks: [Self] {
        guard kind.listLevel == nil, runs.text.contains("\u{2028}") else { return [self] }
        var result = [Self(kind: kind)]
        for run in runs {
            for (index, line) in run.text.components(separatedBy: "\u{2028}").enumerated() {
                if index > 0 { result.append(Self(kind: kind)) }
                result[result.count - 1].runs.append(RichText.Run(text: line, style: run.style))
            }
        }
        return result.map { Self(kind: kind, runs: $0.runs.merged) }
    }

    var inlineHTML: String {
        var out = "", isAfterSpace = true
        let runs = runs.merged, all = Array(runs.text.unicodeScalars)
        var end = 0
        for run in runs {
            let style = run.style, start = end
            var text = ""
            end += run.text.unicodeScalars.count
            if let element = style.element {
                text = String(repeating: element, count: end - start)
                isAfterSpace = false
            } else {
                for index in start..<end {
                    let scalar = all[index], isLast = index == all.count - 1
                    switch scalar {
                    case " " where kind != .code:
                        // Spaces HTML would swallow.
                        let isKept = isAfterSpace || isLast || all[index + 1] == "\u{2028}"
                        text += isKept ? "&nbsp;" : " "
                        isAfterSpace = !isKept
                        continue
                    case "\t" where kind != .code: text += "&nbsp;&nbsp;&nbsp;&nbsp;"
                    case "\u{2028}":
                        // The last one in a block does not count.
                        text += isLast ? "<br><br>" : "<br>"
                        isAfterSpace = true
                        continue
                    case "&": text += "&amp;"
                    case "<": text += "&lt;"
                    case ">": text += "&gt;"
                    case "\u{0}"..<" " where scalar != "\t": continue
                    default: text.unicodeScalars.append(scalar)
                    }
                    isAfterSpace = false
                }
            }
            var tags = style.tags.map { ($0, "") }
            if let link = style.link { tags.insert(("a", " href=\"\(Self.attribute(link))\""), at: 0) }
            if style.isBold { tags.append(("strong", "")) }
            if style.isItalic { tags.append(("em", "")) }
            if style.isUnderlined { tags.append(("u", "")) }
            if style.isStruckThrough { tags.append(("del", "")) }
            if !style.css.isEmpty {
                let css = style.css.sorted { $0.key < $1.key }.map { "\($0): \($1)" }
                tags.append(("span", " style=\"\(Self.attribute(css.joined(separator: "; ")))\""))
            }
            out += tags.map { "<\($0)\($1)>" }.joined() + text
                + tags.reversed().map { "</\($0.0)>" }.joined()
        }
        return out
    }

    static func attribute(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - Reading

/// Tolerant parser for the HTML of notes. It never fails, does no
/// recursion, and is linear in the size of the text.
struct NoteHTMLParser {
    private struct Context {
        var style = RichText.Style()
        var kind = RichText.Kind.body
        /// Tags of the lists around, outermost first.
        var lists: [String] = []
    }

    private let bytes: [UInt8]
    private var at = 0
    private var context = Context()
    private var open: [(name: String, outer: Context, paragraphs: Int)] = []
    private var paragraphs: [RichText.Paragraph] = []
    private var current: RichText.Paragraph?
    /// The text so far ends with white space that swallows what follows.
    private var isAfterSpace = true
    /// Where searching for a closing character is pointless.
    private let lastOf: [UInt8: Int]
    private var isFigureUnclosed = false

    private static let maxDepth = 256
    private static let skipped: Set = ["script", "style", "title", "template", "noscript", "iframe",
                                       "object", "svg", "math", "textarea", "select"]
    private static let void: Set = ["meta", "link", "input", "col", "area", "base", "embed", "param",
                                    "source", "track", "wbr"]
    private static let blocks: Set = [
        "div", "p", "li", "ul", "ol", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote",
        "address", "article", "aside", "section", "header", "footer", "main", "nav", "figure",
        "figcaption", "form", "dl", "dt", "dd", "table", "tr", "caption", "body", "html",
    ]
    /// Blocks that are a line even without content.
    private static let lines: Set = ["div", "p", "li", "h1", "h2", "h3", "h4", "h5", "h6"]
    private static let keptTags: Set = ["code", "sub", "sup", "mark", "small", "big", "kbd", "xmind-autolink"]

    init(_ html: String) {
        bytes = Array(html.utf8)
        var last: [UInt8: Int] = [:]
        for character in [UInt8(ascii: ">"), UInt8(ascii: "\""), UInt8(ascii: "'")] {
            last[character] = bytes.lastIndex(of: character) ?? -1
        }
        lastOf = last
    }

    mutating func parse() -> [RichText.Paragraph] {
        while at < bytes.count {
            let start = at
            if bytes[at] != UInt8(ascii: "<") {
                while at < bytes.count, bytes[at] != UInt8(ascii: "<") { at += 1 }
                append(string(start..<at))
            } else if matches("<!--") {
                at = find("-->", from: at + 4) ?? bytes.count
            } else if matches("<!") || matches("<?") {
                at = find(">", from: at) ?? bytes.count
            } else if let tag = readTag() {
                if tag.isClosing { close(tag.name) } else { begin(tag.name, tag.attributes, from: start) }
            } else {
                // Not a tag, or one that never ends: it is text.
                at = max(at, start + 1)
                append(string(start..<at))
            }
        }
        finishParagraph()
        return paragraphs
    }

    // MARK: Scanning

    private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    private func matches(_ text: String, at index: Int? = nil) -> Bool {
        var index = index ?? at
        for byte in text.utf8 {
            guard index < bytes.count, bytes[index] | (Self.isUpper(bytes[index]) ? 0x20 : 0) == byte
            else { return false }
            index += 1
        }
        return true
    }

    /// Index after the next occurrence, ignoring case.
    private func find(_ text: String, from start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            if matches(text, at: index) { return index + text.utf8.count }
            index += 1
        }
        return nil
    }

    private static func isUpper(_ byte: UInt8) -> Bool { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }

    private mutating func readTag() -> (name: String, isClosing: Bool, attributes: [String: String])? {
        guard at < lastOf[UInt8(ascii: ">")]! else { return nil }
        at += 1
        let isClosing = bytes[at] == UInt8(ascii: "/")
        if isClosing { at += 1 }
        guard at < bytes.count, (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(bytes[at] | 0x20) else { return nil }
        let ends = { (byte: UInt8) in
            Self.isSpace(byte) || byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/")
        }
        var start = at
        while at < bytes.count, !ends(bytes[at]) { at += 1 }
        let name = string(start..<at).lowercased()
        var attributes: [String: String] = [:]
        while at < bytes.count {
            if bytes[at] == UInt8(ascii: ">") {
                at += 1
                return (name, isClosing, attributes)
            }
            if ends(bytes[at]) { at += 1; continue }
            start = at
            at += 1
            while at < bytes.count, !ends(bytes[at]), bytes[at] != UInt8(ascii: "=") { at += 1 }
            let key = string(start..<at).lowercased()
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count, bytes[at] == UInt8(ascii: "=") else { continue }
            at += 1
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { return nil }
            start = at
            if let last = lastOf[bytes[at]], bytes[at] != UInt8(ascii: ">") {
                let quote = bytes[at]
                guard at < last else { return nil }
                at += 1
                while bytes[at] != quote { at += 1 }
                start += 1
                attributes[key] = attributes[key] ?? Self.decoded(string(start..<at))
                at += 1
            } else {
                while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">") { at += 1 }
                attributes[key] = attributes[key] ?? Self.decoded(string(start..<at))
            }
        }
        return nil
    }

    // MARK: Structure

    private mutating func begin(_ name: String, _ attributes: [String: String], from start: Int) {
        if name == "br" { return breakLine() }
        if name == "img" || name == "hr" { return add(element: string(start..<at)) }
        if name == "figure", !isFigureUnclosed {
            // An attachment of Xmind's editor.
            if let end = find("</figure>", from: at) {
                at = end
                return add(element: string(start..<end))
            }
            isFigureUnclosed = true
        }
        if Self.skipped.contains(name) {
            at = find("</\(name)", from: at).map { find(">", from: $0) ?? bytes.count } ?? bytes.count
            return
        }
        guard !Self.void.contains(name) else { return }
        if Self.blocks.contains(name) { finishParagraph() }
        guard open.count < Self.maxDepth else { return }
        open.append((name, context, paragraphs.count))
        apply(name, attributes)
        // A line break right after the tag is only for the source's looks.
        if name == "pre", at < bytes.count, bytes[at] == 0x0A { at += 1 }
    }

    private mutating func close(_ name: String) {
        if Self.blocks.contains(name) { finishParagraph() }
        guard let index = open.lastIndex(where: { $0.name == name }) else { return }
        if Self.lines.contains(name), paragraphs.count == open[index].paragraphs {
            paragraphs.append(RichText.Paragraph(kind: context.kind))
        }
        context = open[index].outer
        open.removeSubrange(index...)
        // Cells of a table stay apart.
        if name == "td" || name == "th" { append(" ") }
    }

    private mutating func apply(_ name: String, _ attributes: [String: String]) {
        switch name {
        case "b", "strong": context.style.isBold = true
        case "i", "em": context.style.isItalic = true
        case "u", "ins": context.style.isUnderlined = true
        case "s", "strike", "del": context.style.isStruckThrough = true
        case "a": context.style.link = attributes["href"].flatMap(RichText.allowedLink)
        case "h1", "h2", "h3", "h4", "h5", "h6": context.kind = .heading(Int(name.suffix(1))!)
        case "blockquote": context.kind = .quote
        case "pre": context.kind = .code
        case "ul", "ol": context.lists.append(name)
        case "li":
            let level = min(max(context.lists.count, 1), RichText.maxListLevel)
            context.kind = context.lists.last == "ol" ? .number(level) : .bullet(level)
        case "font": setCSS("color", attributes["color"])
        default:
            if Self.keptTags.contains(name), !context.style.tags.contains(name) {
                context.style.tags.append(name)
            }
        }
        for declaration in (attributes["style"] ?? "").split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            switch parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "font-weight": context.style.isBold = FontWeight.isBold(.string(value.lowercased())) ?? context.style.isBold
            case "font-style": context.style.isItalic = value.lowercased() != "normal"
            case "text-decoration", "text-decoration-line":
                if value.contains("underline") { context.style.isUnderlined = true }
                if value.contains("line-through") { context.style.isStruckThrough = true }
            case let key: setCSS(key, value)
            }
        }
    }

    private mutating func setCSS(_ key: String, _ value: String?) {
        guard ["color", "background-color", "font-size", "font-family"].contains(key), let value,
              value.count < 80, !["inherit", "initial", "unset", ""].contains(value.lowercased()),
              value.allSatisfy({ $0.isLetter || $0.isNumber || " #.,%-()'\"".contains($0) }),
              !value.lowercased().contains("url(") else { return }
        context.style.css[key] = value
    }

    // MARK: Text

    private mutating func append(_ raw: String) {
        let text = Self.decoded(raw)
        if context.kind == .code {
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if index > 0 { breakLine() }
                if !line.isEmpty { add(line, context.style) }
            }
            return
        }
        var collapsed = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let isSpace = scalar.isASCII && Self.isSpace(UInt8(scalar.value))
            if !isSpace { collapsed.append(scalar) } else if !isAfterSpace { collapsed.append(" ") }
            isAfterSpace = isSpace
        }
        if !collapsed.isEmpty { add(String(collapsed), context.style) }
    }

    private mutating func add(_ text: String, _ style: RichText.Style) {
        if current == nil { current = RichText.Paragraph(kind: context.kind) }
        current!.runs.append(RichText.Run(text: text, style: style))
    }

    private mutating func add(element: String) {
        var style = RichText.Style()
        style.element = element
        style.link = context.style.link
        add("\u{FFFC}", style)
        isAfterSpace = false
    }

    private mutating func breakLine() {
        if current == nil { current = RichText.Paragraph(kind: context.kind) }
        if context.kind.listLevel != nil {
            add("\u{2028}", RichText.Style())
            isAfterSpace = true
        } else {
            finishParagraph()
        }
    }

    private mutating func finishParagraph() {
        defer { isAfterSpace = true }
        guard var paragraph = current else { return }
        current = nil
        if paragraph.kind != .code, let last = paragraph.runs.indices.last, isAfterSpace {
            // One space or line break at the end does not show.
            let text = paragraph.runs[last].text
            if text.hasSuffix(" ") || text.hasSuffix("\u{2028}") { paragraph.runs[last].text.removeLast() }
        }
        for index in paragraph.runs.indices {
            paragraph.runs[index].text = paragraph.runs[index].text
                .replacingOccurrences(of: "\u{A0}", with: " ", options: .literal)
        }
        paragraph.runs = paragraph.runs.merged
        paragraphs.append(paragraph)
    }

    // MARK: Entities

    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "ndash": "–", "mdash": "—", "hellip": "…", "bull": "•", "middot": "·", "copy": "©",
        "reg": "®", "trade": "™", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "laquo": "«", "raquo": "»", "times": "×", "deg": "°", "rarr": "→", "larr": "←",
    ]

    /// By scalars: a joiner after the semicolon would hide it in a Character.
    static func decoded(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        var out = String.UnicodeScalarView(), rest = text.unicodeScalars[...]
        while let start = rest.firstIndex(of: "&") {
            out += rest[..<start]
            rest = rest[start...]
            let name = rest.dropFirst().prefix(12).prefix { $0 != ";" && $0 != "&" }
            let end = name.endIndex
            guard end < rest.endIndex, rest[end] == ";", let character = character(named: Substring(name)) else {
                out.append("&")
                rest = rest.dropFirst()
                continue
            }
            out += character.unicodeScalars
            rest = rest[rest.index(after: end)...]
        }
        return String(out + rest)
    }

    private static func character(named name: Substring) -> String? {
        guard name.first == "#" else { return entities[String(name)] }
        let digits = name.dropFirst()
        let value = digits.first?.lowercased() == "x" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        guard let value else { return nil }
        guard value != 0, let scalar = Unicode.Scalar(value) else { return "\u{FFFD}" }
        return String(Character(scalar))
    }
}

// MARK: - Older formats

extension RichText {
    /// Operations of the Quill editor in Xmind until 2020: formatting of
    /// a paragraph is on the line break that ends it.
    init(ops: [JSONValue]) {
        var paragraphs: [Paragraph] = [], runs: [Run] = []
        for op in ops {
            let attributes = op["attributes"]?.objectValue ?? [:]
            var style = Style()
            style.isBold = attributes["bold"]?.boolValue ?? false
            style.isItalic = attributes["italic"]?.boolValue ?? false
            style.isUnderlined = attributes["underline"]?.boolValue ?? false
            style.isStruckThrough = attributes["strike"]?.boolValue ?? false
            style.link = attributes["link"]?.stringValue.flatMap(Self.allowedLink)
            for (key, name) in [("color", "color"), ("background", "background-color")] {
                if let color = attributes[key]?.stringValue.flatMap(Self.safeColor) { style.css[name] = color }
            }
            if let image = op["insert"]?["image"]?.stringValue {
                style.element = "<img src=\"\(Paragraph.attribute(image))\">"
                runs.append(Run(text: "\u{FFFC}", style: style))
            }
            let lines = (op["insert"]?.stringValue ?? "").components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                if index > 0 {
                    paragraphs.append(Paragraph(kind: Self.kind(ofLine: attributes), runs: runs.merged))
                    runs = []
                }
                if !line.isEmpty { runs.append(Run(text: line, style: style)) }
            }
        }
        if !runs.isEmpty { paragraphs.append(Paragraph(runs: runs.merged)) }
        self.init(paragraphs: paragraphs)
    }

    private static func kind(ofLine attributes: [String: JSONValue]) -> Kind {
        func number(_ key: String, _ range: ClosedRange<Double>) -> Int? {
            attributes[key]?.numberValue.map { Int(min(max($0, range.lowerBound), range.upperBound)) }
        }
        let level = 1 + (number("indent", 0...Double(maxListLevel - 1)) ?? 0)
        switch attributes["list"]?.stringValue {
        case "ordered": return .number(level)
        case .some: return .bullet(level)
        case nil: break
        }
        if let heading = number("header", 1...6) { return .heading(heading) }
        if attributes["blockquote"]?.boolValue == true { return .quote }
        return attributes["code-block"]?.boolValue == true ? .code : .body
    }

    private static func safeColor(_ text: String) -> String? {
        text.count < 40 && text.allSatisfy { $0.isLetter || $0.isNumber || "#(),. %".contains($0) } ? text : nil
    }

    /// `html.content.paragraphs` of Xmind until 2020: nested spans with
    /// `fo:` properties.
    init(spanParagraphs: [JSONValue]) {
        func runs(_ span: JSONValue, _ style: Style, depth: Int) -> [Run] {
            var style = style
            let properties = span["style"]?["properties"] ?? .null
            style.isBold = FontWeight.isBold(properties["fo:font-weight"]) ?? style.isBold
            style.isItalic = properties["fo:font-style"]?.stringValue.map { $0 == "italic" } ?? style.isItalic
            if let decoration = properties["fo:text-decoration"]?.stringValue {
                style.isUnderlined = decoration.contains("underline")
                style.isStruckThrough = decoration.contains("line-through")
            }
            if let color = properties["fo:color"]?.stringValue.flatMap(Self.safeColor) { style.css["color"] = color }
            if let link = span["href"]?.stringValue.flatMap(Self.allowedLink) { style.link = link }
            if let image = span["image"]?.stringValue {
                style.element = "<img src=\"\(Paragraph.attribute(image))\">"
                return [Run(text: "\u{FFFC}", style: style)]
            }
            if let spans = span["spans"]?.arrayValue, depth < 16 {
                return spans.flatMap { runs($0, style, depth: depth + 1) }
            }
            return [Run(text: span["text"]?.stringValue ?? "", style: style)]
        }
        self.init(paragraphs: spanParagraphs.map {
            Paragraph(runs: runs($0, Style(), depth: 0).merged)
        })
    }
}
