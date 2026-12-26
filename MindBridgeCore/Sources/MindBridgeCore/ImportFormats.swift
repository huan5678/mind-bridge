import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum ImportFormatError: Error, Equatable, LocalizedError {
    /// Not a ZIP package, or a damaged one.
    case notAPackage
    case missingPart(String)
    case malformedXML(String)
    /// The XML declares its own entities, which no supported format needs
    /// and which is how entity-expansion attacks work.
    case entityDeclaration
    case unexpectedRoot(expected: String)
    case tooDeep(limit: Int)
    case tooLarge
    case emptyDocument

    public var errorDescription: String? {
        switch self {
        case .notAPackage:
            return "檔案無法解壓縮，可能已損毀、設有密碼，或是舊版格式（例如 .doc）。"
        case .missingPart(let name):
            return "檔案缺少必要的內容（\(name)），可能已損毀或不是正確的格式。"
        case .malformedXML(let detail):
            return "檔案內容格式有誤，無法讀取（\(detail)）。"
        case .entityDeclaration:
            return "檔案含有不允許的 XML 實體宣告，為了安全已停止匯入。"
        case .unexpectedRoot(let expected):
            return "檔案內容不是 \(expected) 格式。"
        case .tooDeep(let limit):
            return "檔案的層級太深，最多支援 \(limit) 層。"
        case .tooLarge:
            return "檔案內容太大，無法匯入。"
        case .emptyDocument:
            return "檔案裡沒有可匯入的內容。"
        }
    }
}

/// Importers for other applications' files. Input is untrusted: files
/// declaring XML entities are refused, external ones are never loaded and
/// nesting is bounded, so bad files throw `ImportFormatError`.
extension Importer {

    /// Deepest topic nesting accepted by these importers. Topics are walked
    /// recursively, and unoptimised builds overflow a 512 KB background
    /// thread stack somewhat above this.
    static let maxTopicDepth = 100

    // MARK: FreeMind

    /// FreeMind / Freeplane map (.mm). Branches on the right side of the
    /// root come first, then the left ones, each side in file order.
    /// Icons without a counterpart are dropped.
    public static func freeMind(_ text: String) throws -> Workbook {
        // The text is already decoded, so a declared encoding no longer
        // applies and would make the parser misread it.
        var source = text[...]
        if source.first == "\u{FEFF}" { source.removeFirst() }
        source = source.drop(while: \.isWhitespace)
        if source.hasPrefix("<?xml"), let end = source.range(of: "?>") {
            source = source[end.upperBound...]
        }
        let map = try ImportXMLParser.parse(Data(source.utf8))
        guard map.name == "map" else {
            throw ImportFormatError.unexpectedRoot(expected: "FreeMind")
        }
        guard let rootNode = map.child("node") else { throw ImportFormatError.emptyDocument }

        var converter = FreeMindConverter()
        let root = try converter.topic(from: rootNode, depth: 0)
        return Workbook(sheets: [Sheet(title: OfficeXML.singleLine(root.title),
                                       rootTopic: converter.resolvingLinks(in: root),
                                       relationships: converter.relationships())])
    }

    // MARK: MindManager

    /// MindManager map (.mmap): titles, hierarchy, floating topics, notes,
    /// web links, task fields, text labels, colours and relationships.
    public static func mindManager(_ data: Data) throws -> Workbook {
        let map = try ImportXMLParser.parse(ImportPackage(data).part("Document.xml"))
        guard map.name == "Map" else {
            throw ImportFormatError.unexpectedRoot(expected: "MindManager")
        }
        guard let rootNode = map.child("OneTopic")?.child("Topic") else {
            throw ImportFormatError.emptyDocument
        }
        var converter = MindManagerConverter()
        let root = try converter.topic(from: rootNode, depth: 0)
        return Workbook(sheets: [Sheet(title: OfficeXML.singleLine(root.title), rootTopic: root,
                                       relationships: converter.relationships(in: map))])
    }

    // MARK: Word

    /// Word document (.docx). Headings form the tree, list items nest under
    /// the current heading and other paragraphs become the note of the
    /// topic before them. The Title (or a lone top heading) is the root.
    /// Files written by `Exporter.docx` also get labels, links, task fields
    /// and free topics back. Images are not imported.
    public static func docx(_ data: Data) throws -> Workbook {
        let package = try ImportPackage(data)
        let rootRelationships = try package.relationships(of: "")
        let documentPart = rootRelationships.first { $0.type.hasSuffix("/officeDocument") }?.target
            ?? "word/document.xml"
        let document = try ImportXMLParser.parse(package.part(documentPart))
        guard document.name == "document", let body = document.child("body") else {
            throw ImportFormatError.unexpectedRoot(expected: "Word")
        }
        let relationships = try package.relationships(of: documentPart)
        let stylesPart = relationships.first { $0.type.hasSuffix("/styles") }?.target
        let styles = try stylesPart.flatMap { try package.optionalPart($0) }
            .map { try ImportXMLParser.parse($0) }

        var reader = DocxReader(
            styles: DocxStyles(styles),
            links: Dictionary(relationships.filter { $0.type.hasSuffix("/hyperlink") }
                .map { ($0.id, $0.target) }, uniquingKeysWith: { first, _ in first }))
        reader.read(body)

        var documentTitle = ""
        if let part = rootRelationships.first(where: { $0.type.hasSuffix("/core-properties") })?.target,
           let core = try package.optionalPart(part) {
            // Metadata only: a damaged part should not block the import.
            documentTitle = (try? ImportXMLParser.parse(core))?.child("title")?.plainText ?? ""
        }
        let root = try reader.makeRoot(fallbackTitle: documentTitle)
        return Workbook(sheets: [Sheet(title: OfficeXML.singleLine(root.title), rootTopic: root)])
    }

    // MARK: Plain text

    /// Outline indented with tabs or spaces, any width per level. A single
    /// top line becomes the root; several are gathered under `title`.
    public static func plainText(_ text: String, title: String) throws -> Workbook {
        let virtualRoot = ImportNode()
        var stack: [(indent: Int, node: ImportNode)] = []
        for line in OfficeXML.clean(text).split(separator: "\n") {
            var indent = 0
            var rest = line.drop(while: { $0 == "\u{FEFF}" })
            while let first = rest.first, first.isWhitespace {
                switch first {
                case "\t": indent += 4 - indent % 4
                case "\u{3000}": indent += 2
                default: indent += 1
                }
                rest.removeFirst()
            }
            // Bullets typed as text: "- item", "• item".
            if let bullet = rest.first, "-*•◦▪‣·".contains(bullet), rest.dropFirst().first == " " {
                rest = rest.dropFirst(2)
            }
            let name = rest.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            while let last = stack.last, last.indent >= indent { stack.removeLast() }
            guard stack.count < maxTopicDepth else {
                throw ImportFormatError.tooDeep(limit: maxTopicDepth)
            }
            let node = ImportNode(title: name)
            (stack.last?.node ?? virtualRoot).children.append(node)
            stack.append((indent, node))
        }
        guard let first = virtualRoot.children.first else { throw ImportFormatError.emptyDocument }
        virtualRoot.title = title.isEmpty ? "匯入文件" : title
        let root = try (virtualRoot.children.count == 1 ? first : virtualRoot).makeTopic()
        return Workbook(sheets: [Sheet(title: title.isEmpty ? root.title : title, rootTopic: root)])
    }
}

// MARK: - Mutable tree

/// Reference-type node for assembling a tree from a flat stream.
private final class ImportNode {
    var title: String
    var children: [ImportNode] = []
    var noteLines: [String] = []
    var labels: [String] = []
    var href: String?
    var task = TaskInfo()

    init(title: String = "") { self.title = title }

    func makeTopic(depth: Int = 0) throws -> Topic {
        guard depth < Importer.maxTopicDepth else {
            throw ImportFormatError.tooDeep(limit: Importer.maxTopicDepth)
        }
        let note = noteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var topic = Topic(title: title,
                          children: try children.map { try $0.makeTopic(depth: depth + 1) },
                          labels: labels.map { Label(title: $0) },
                          note: note.isEmpty ? nil : Note(plainText: note),
                          href: href)
        if !task.isEmpty { topic.taskInfo = task }
        return topic
    }
}

// MARK: - XML

/// XML element (or text run, with an empty `name`) in document order.
/// Names are local names, without the namespace prefix.
private final class ImportXMLNode {
    let name: String
    let attributes: [String: String]
    var text: String
    var children: [ImportXMLNode] = []

    init(name: String, attributes: [String: String] = [:], text: String = "") {
        self.name = name
        self.attributes = attributes
        self.text = text
    }

    func child(_ name: String) -> ImportXMLNode? { children.first { $0.name == name } }
    func children(_ name: String) -> [ImportXMLNode] { children.filter { $0.name == name } }

    /// Attribute by local name, whatever its prefix.
    func attribute(_ name: String) -> String? {
        attributes[name] ?? attributes.keys.sorted()
            .first { $0.hasSuffix(":" + name) }.flatMap { attributes[$0] }
    }

    var plainText: String {
        name.isEmpty ? text : children.map(\.plainText).joined()
    }
}

private final class ImportXMLParser: NSObject, XMLParserDelegate {
    private static let maxDepth = 250
    private static let maxElements = 2_000_000

    private var root: ImportXMLNode?
    private var stack: [ImportXMLNode] = []
    private var elementCount = 0
    private var failure: ImportFormatError?

    static func parse(_ data: Data) throws -> ImportXMLNode {
        // Checked up front: XMLParser does not report external entities it
        // skips, and silently loses the text that follows them.
        for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian] {
            if let keyword = "<!ENTITY".data(using: encoding), data.range(of: keyword) != nil {
                throw ImportFormatError.entityDeclaration
            }
        }
        let delegate = ImportXMLParser()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let succeeded = parser.parse()
        if let failure = delegate.failure { throw failure }
        guard succeeded, let root = delegate.root else {
            throw ImportFormatError.malformedXML("第 \(max(1, parser.lineNumber)) 行")
        }
        return root
    }

    private func fail(_ parser: XMLParser, _ error: ImportFormatError) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        elementCount += 1
        guard elementCount <= Self.maxElements else { return fail(parser, .tooLarge) }
        guard stack.count < Self.maxDepth else {
            return fail(parser, .tooDeep(limit: Importer.maxTopicDepth))
        }
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = ImportXMLNode(name: localName, attributes: attributes)
        if let parent = stack.last { parent.children.append(node) } else { root = root ?? node }
        stack.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let parent = stack.last else { return }
        if let last = parent.children.last, last.name.isEmpty {
            last.text += string
        } else {
            parent.children.append(ImportXMLNode(name: "", text: string))
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }
}

/// Reads parts of a ZIP package on demand.
private struct ImportPackage {
    struct Relationship { var id: String; var type: String; var target: String }

    private let data: Data

    init(_ data: Data) throws { self.data = data }

    func optionalPart(_ name: String) throws -> Data? {
        do {
            return try PureSwiftZip().readEntry(named: name, from: data)
        } catch {
            throw ImportFormatError.notAPackage
        }
    }

    func part(_ name: String) throws -> Data {
        guard let part = try optionalPart(name) else { throw ImportFormatError.missingPart(name) }
        return part
    }

    /// Relationships of a part, or of the package for an empty name.
    /// Internal targets are resolved to entry names.
    func relationships(of part: String) throws -> [Relationship] {
        var folder = part.split(separator: "/").map(String.init)
        let file = folder.popLast() ?? ""
        let name = (folder + ["_rels", file + ".rels"]).joined(separator: "/")
        guard let data = try optionalPart(name) else { return [] }
        return try ImportXMLParser.parse(data).children("Relationship").compactMap { element in
            guard let id = element.attribute("Id"), let type = element.attribute("Type"),
                  var target = element.attribute("Target") else { return nil }
            if element.attribute("TargetMode") != "External" {
                var path = target.hasPrefix("/") ? [] : folder
                for component in target.split(separator: "/") {
                    if component == ".." { _ = path.popLast() }
                    else if component != "." { path.append(String(component)) }
                }
                target = path.joined(separator: "/")
            }
            return Relationship(id: id, type: type, target: target)
        }
    }
}

// MARK: - HTML notes

/// Visible text of an XHTML fragment, one line per block element.
private struct HTMLText {
    private static let blocks: Set<String> = [
        "p", "div", "li", "ul", "ol", "tr", "table", "blockquote", "pre",
        "h1", "h2", "h3", "h4", "h5", "h6", "body",
    ]
    private var lines: [String] = []
    private var current = ""

    static func extract(_ node: ImportXMLNode) -> String {
        var text = HTMLText()
        text.visit(node, isPreformatted: false)
        text.flush()
        var out: [String] = []
        for line in text.lines where !(line.isEmpty && out.last?.isEmpty ?? true) { out.append(line) }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private mutating func flush() {
        guard !current.isEmpty else { return }
        lines.append(current.trimmingCharacters(in: .whitespaces))
        current = ""
    }

    private mutating func visit(_ node: ImportXMLNode, isPreformatted: Bool) {
        let name = node.name.lowercased()
        switch name {
        case "" where isPreformatted:
            let parts = node.text.components(separatedBy: .newlines)
            for (index, part) in parts.enumerated() {
                if index > 0 { lines.append(current); current = "" }
                current += part
            }
        case "":
            for character in node.text {
                if !character.isWhitespace {
                    current.append(character)
                } else if !current.isEmpty, current.last != " " {
                    current.append(" ")
                }
            }
        case "head", "style", "script":
            break
        case "br":
            lines.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
        case _ where Self.blocks.contains(name):
            flush()
            let start = lines.count
            if name == "li" { current = "• " }
            // Freeplane stores Markdown notes in a <text> element.
            for child in node.children { visit(child, isPreformatted: name == "pre" || isPreformatted) }
            flush()
            if name == "p", lines.count == start { lines.append("") }
        default:
            if name == "td" || name == "th", !current.isEmpty { current += " " }
            for child in node.children {
                visit(child, isPreformatted: name == "text" || isPreformatted)
            }
        }
    }
}

/// `#RRGGBB` from a CSS-like colour, or nil.
private func importedColor(_ text: String?) -> JSONValue? {
    guard let text, let (r, g, b) = HexColor.components(text) else { return nil }
    return .string(HexColor.string(r: r, g: g, b: b))
}

private func importedStyle(fill: String?, text: String?, font: String?, size: String?,
                           isBold: Bool, isItalic: Bool) -> TopicStyle? {
    var properties: [String: JSONValue] = [:]
    properties["svg:fill"] = importedColor(fill)
    properties["fo:color"] = importedColor(text)
    if let font, !font.isEmpty { properties["fo:font-family"] = .string(font) }
    if let points = size.flatMap(Double.init), (4...200).contains(points) {
        properties["fo:font-size"] = .string("\(Int(points.rounded()))pt")
    }
    if isBold { properties["fo:font-weight"] = .string("bold") }
    if isItalic { properties["fo:font-style"] = .string("italic") }
    return properties.isEmpty ? nil : TopicStyle(id: Topic.makeId(), properties: properties)
}

// MARK: - FreeMind conversion

private struct FreeMindConverter {
    private var topicIds: [String: String] = [:]
    private var arrows: [(from: String, to: String, title: String)] = []

    private static let markers: [String: String] = {
        var map = [
            "0%": "task-start", "25%": "task-quarter", "50%": "task-half", "75%": "task-3quar",
            "100%": "task-done", "button_ok": "task-done", "checked": "task-done",
            "unchecked": "task-start", "flag": "flag-red", "flag-black": "flag-gray",
            "flag-pink": "flag-purple", "bookmark": "star-yellow", "help": "symbol-question",
            "yes": "symbol-exclam", "messagebox_warning": "symbol-exclam", "info": "symbol-info",
            "button_cancel": "symbol-wrong", "ksmiletris": "smiley-smile",
            "smiley-angry": "smiley-angry", "smily_bad": "smiley-cry",
        ]
        for color in ["blue", "green", "orange", "yellow"] { map["flag-\(color)"] = "flag-\(color)" }
        for number in 1...9 { map["full-\(number)"] = "priority-\(number)" }
        return map
    }()

    mutating func topic(from node: ImportXMLNode, depth: Int) throws -> Topic {
        guard depth < Importer.maxTopicDepth else {
            throw ImportFormatError.tooDeep(limit: Importer.maxTopicDepth)
        }
        let id = Topic.makeId()
        if let original = node.attribute("ID") { topicIds[original] = id }

        var title = node.attribute("TEXT") ?? ""
        var notes: [String] = []
        for content in node.children("richcontent") {
            let text = HTMLText.extract(content)
            switch content.attribute("TYPE")?.uppercased() {
            case "NODE": if !text.isEmpty { title = text }
            case "DETAILS": notes.insert(text, at: 0)
            default: notes.append(text)
            }
        }
        let note = notes.filter { !$0.isEmpty }.joined(separator: "\n\n")

        var markers: [Marker] = []
        for icon in node.children("icon") {
            guard let marker = icon.attribute("BUILTIN").flatMap({ Self.markers[$0] }) else { continue }
            // XMind keeps one marker per group (priority, task, flag…).
            let group = marker.prefix(while: { $0 != "-" })
            if !markers.contains(where: { $0.markerId.hasPrefix(group + "-") }) {
                markers.append(Marker(markerId: marker))
            }
        }
        for arrow in node.children("arrowlink") {
            if let target = arrow.attribute("DESTINATION") {
                arrows.append((id, target, arrow.attribute("MIDDLE_LABEL") ?? ""))
            }
        }

        var childNodes = node.children("node")
        if depth == 0 {
            func isLeft(_ child: ImportXMLNode) -> Bool {
                (child.attribute("POSITION") ?? child.attribute("SIDE"))?.lowercased()
                    .contains("left") ?? false
            }
            childNodes = childNodes.filter { !isLeft($0) } + childNodes.filter(isLeft)
        }
        let font = node.child("font")
        return Topic(
            id: id,
            title: OfficeXML.clean(title).trimmingCharacters(in: .whitespacesAndNewlines),
            children: try childNodes.map { try topic(from: $0, depth: depth + 1) },
            markers: markers,
            note: note.isEmpty ? nil : Note(plainText: note),
            href: node.attribute("LINK").flatMap { $0.isEmpty ? nil : $0 },
            collapsed: depth > 0 && node.attribute("FOLDED") == "true" && !childNodes.isEmpty,
            style: importedStyle(fill: node.attribute("BACKGROUND_COLOR"), text: node.attribute("COLOR"),
                                 font: font?.attribute("NAME"), size: font?.attribute("SIZE"),
                                 isBold: font?.attribute("BOLD") == "true",
                                 isItalic: font?.attribute("ITALIC") == "true"))
    }

    /// `LINK="#ID_1"` points at another node by its original id.
    func resolvingLinks(in topic: Topic) -> Topic {
        var topic = topic
        if let href = topic.href, href.hasPrefix("#") {
            topic.href = topicIds[String(href.dropFirst())].map { "xmind:#\($0)" }
        }
        topic.children = topic.children.map(resolvingLinks)
        return topic
    }

    func relationships() -> [Relationship] {
        arrows.compactMap { arrow in
            topicIds[arrow.to].map {
                Relationship(id: Topic.makeId(), end1Id: arrow.from, end2Id: $0, title: arrow.title)
            }
        }
    }
}

// MARK: - MindManager conversion

private struct MindManagerConverter {
    private var topicIds: [String: String] = [:]

    mutating func topic(from node: ImportXMLNode, depth: Int) throws -> Topic {
        guard depth < Importer.maxTopicDepth else {
            throw ImportFormatError.tooDeep(limit: Importer.maxTopicDepth)
        }
        let id = Topic.makeId()
        if let original = node.attribute("OId") { topicIds[original] = id }

        let text = node.child("Text")
        let font = text?.child("Font")
        let notes = node.child("NotesGroup")?.child("NotesXhtmlData")
        var note = notes.map(HTMLText.extract) ?? ""
        if note.isEmpty { note = notes?.attribute("PreviewPlainText") ?? "" }
        let link = node.child("Hyperlink") ?? node.child("HyperlinkGroup")?.child("Hyperlink")
        let children = node.child("SubTopics")?.children("Topic") ?? []
        let floating = node.child("FloatingTopics")?.children("Topic") ?? []

        var topic = Topic(
            id: id,
            title: OfficeXML.clean(text?.attribute("PlainText") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            children: try children.map { try self.topic(from: $0, depth: depth + 1) },
            detachedChildren: try floating.map { try self.topic(from: $0, depth: depth + 1) },
            labels: (node.child("TextLabels")?.children("TextLabel") ?? [])
                .compactMap { $0.attribute("TextLabelName") }.filter { !$0.isEmpty }
                .map { Label(title: $0) },
            note: note.isEmpty ? nil : Note(plainText: OfficeXML.clean(note)),
            href: link?.attribute("Url").flatMap { $0.isEmpty ? nil : $0 },
            style: importedStyle(fill: Self.rgb(node.child("Color")?.attribute("FillColor")),
                                 text: Self.rgb(font?.attribute("Color")),
                                 font: font?.attribute("Name"), size: font?.attribute("Size"),
                                 isBold: font?.attribute("Bold") == "true",
                                 isItalic: font?.attribute("Italic") == "true"))
        if let task = node.child("Task") {
            let info = TaskInfo(
                priority: task.attribute("TaskPriority")
                    .flatMap { $0.components(separatedBy: "Prio").last }.flatMap(Int.init),
                progress: task.attribute("TaskPercentage").flatMap(Double.init)
                    .flatMap { (0...100).contains($0) ? Int($0) : nil },
                startDate: task.attribute("StartDate").flatMap(Self.date),
                dueDate: task.attribute("DeadlineDate").flatMap(Self.date))
            if !info.isEmpty { topic.taskInfo = info }
        }
        return topic
    }

    func relationships(in map: ImportXMLNode) -> [Relationship] {
        (map.child("Relationships")?.children("Relationship") ?? []).compactMap { element in
            let ends = element.children("ConnectionGroup").compactMap {
                $0.child("Connection")?.child("ObjectReference")?.attribute("OIdRef")
            }.compactMap { topicIds[$0] }
            guard ends.count == 2 else { return nil }
            return Relationship(id: Topic.makeId(), end1Id: ends[0], end2Id: ends[1])
        }
    }

    /// Colours are stored as `aarrggbb`.
    private static func rgb(_ text: String?) -> String? {
        guard let text, text.count == 8, !text.hasPrefix("00") else { return nil }
        return "#" + text.suffix(6)
    }

    /// Local time without a zone, e.g. `2026-01-05T08:00:00`.
    private static func date(_ text: String) -> Date? {
        ImportDates.day(String(text.prefix(10)))
    }
}

private enum ImportDates {
    /// Start of a `yyyy-MM-dd` day in the user's time zone.
    static func day(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: text)
    }
}

// MARK: - Word reading

private struct DocxStyles {
    enum Role: Equatable { case title, heading(Int), list(Int), ignored, body }

    private struct Style {
        var name: String
        var parent: String?
        var outlineLevel: Int?
        var numbering: ImportXMLNode?
    }
    private var styles: [String: Style] = [:]

    init(_ root: ImportXMLNode?) {
        for element in root?.children("style") ?? [] {
            guard let id = element.attribute("styleId") else { continue }
            let paragraph = element.child("pPr")
            styles[id] = Style(
                name: element.child("name")?.attribute("val")?.lowercased() ?? id.lowercased(),
                parent: element.child("basedOn")?.attribute("val"),
                outlineLevel: Self.integer(paragraph?.child("outlineLvl")),
                numbering: paragraph?.child("numPr"))
        }
    }

    private static func integer(_ element: ImportXMLNode?) -> Int? {
        element?.attribute("val").flatMap(Int.init)
    }

    /// Style ids are no use here: Word rewrites them when it saves.
    func name(of properties: ImportXMLNode?) -> String? {
        properties?.child("pStyle")?.attribute("val").flatMap { styles[$0]?.name }
    }

    /// Paragraph formatting wins over its style, and a heading that is
    /// also numbered stays a heading.
    func role(of properties: ImportXMLNode?) -> Role {
        let styleId = properties?.child("pStyle")?.attribute("val")
        let chain = self.chain(from: styleId)
        if chain.contains(where: { $0.name.hasPrefix("toc ") || $0.name == "table of contents" }) {
            return .ignored
        }
        if let level = Self.integer(properties?.child("outlineLvl")), (0...8).contains(level) {
            return .heading(level + 1)
        }
        for style in chain {
            if style.name == "title" { return .title }
            if let level = Self.trailingNumber(style.name, after: "heading ") { return .heading(level) }
            if let level = style.outlineLevel {
                if (0...8).contains(level) { return .heading(level + 1) }
                break
            }
        }
        // A bare ilvl is no list (Word's own Subtitle style has one), and
        // numId 0 switches the style's numbering off.
        let numbering = [properties?.child("numPr")] + chain.map(\.numbering)
        guard let list = numbering.lazy.compactMap({ Self.integer($0?.child("numId")) }).first,
              list != 0 else { return .body }
        let level = numbering.lazy.compactMap { Self.integer($0?.child("ilvl")) }.first ?? 0
        // "List Bullet 3" has its own numbering definition starting at 0.
        let nameLevel = chain.lazy.compactMap { style in
            Self.trailingNumber(style.name, after: "list bullet ")
                ?? Self.trailingNumber(style.name, after: "list number ")
        }.first ?? 1
        return .list(min(8, max(0, level, nameLevel - 1)))
    }

    private func chain(from id: String?) -> [Style] {
        var chain: [Style] = []
        var next = id
        while let id = next, chain.count < 20 {
            guard let style = styles[id] else {
                // No styles part: built-in ids are the name without spaces.
                let name = id.lowercased()
                chain.append(Style(name: name.hasPrefix("heading") ? "heading " + name.dropFirst(7) : name))
                break
            }
            chain.append(style)
            next = style.parent
        }
        return chain
    }

    private static func trailingNumber(_ name: String, after prefix: String) -> Int? {
        guard name.hasPrefix(prefix), let number = Int(name.dropFirst(prefix.count)),
              (1...9).contains(number) else { return nil }
        return number
    }
}

private struct DocxReader {
    let styles: DocxStyles
    let links: [String: String]

    private let root = ImportNode()
    private var hasTitle = false
    private var last: ImportNode
    /// Open ancestors; list items rank below every heading.
    private var stack: [(rank: Int, node: ImportNode)] = []
    private var freeTopicsNode: ImportNode?
    private var bookmarkNodes: [String: ImportNode] = [:]

    init(styles: DocxStyles, links: [String: String]) {
        self.styles = styles
        self.links = links
        last = root
    }

    private struct Content {
        var text = ""
        var link: String?
        var bookmarks: [String] = []
    }

    mutating func read(_ container: ImportXMLNode) {
        for element in container.children {
            switch element.name {
            case "p":
                readParagraph(element)
            case "tbl":
                for row in element.children("tr") {
                    let cells = row.children("tc").map { cell in
                        cell.children("p").map { content(of: $0).text }
                            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
                    }
                    last.noteLines.append(cells.joined(separator: " | "))
                }
            case "sdt", "sdtContent", "ins", "moveTo", "customXml", "smartTag":
                read(element)
            default:
                break
            }
        }
    }

    private mutating func readParagraph(_ paragraph: ImportXMLNode) {
        let properties = paragraph.child("pPr")
        let content = self.content(of: paragraph)
        let text = content.text.trimmingCharacters(in: .whitespacesAndNewlines)

        switch styles.name(of: properties) {
        case DocxVocabulary.labelsStyle.name where text.hasPrefix(DocxVocabulary.labels):
            last.labels = text.dropFirst(DocxVocabulary.labels.count)
                .components(separatedBy: DocxVocabulary.labelSeparator).filter { !$0.isEmpty }
            return
        case DocxVocabulary.taskStyle.name:
            last.task = taskInfo(from: text)
            return
        case DocxVocabulary.linkStyle.name where content.link != nil:
            last.href = content.link
            return
        default:
            break
        }

        let role = styles.role(of: properties)
        switch role {
        case .ignored:
            break
        case .body:
            // Blank paragraphs separate, but never pile up.
            if !text.isEmpty || !(last.noteLines.last?.isEmpty ?? true) { last.noteLines.append(text) }
        case _ where text.isEmpty:
            break
        case .title where !hasTitle && root.children.isEmpty:
            root.title = text
            hasTitle = true
            register(root, content)
        case .title where last === root && root.noteLines.isEmpty:
            root.title += "\n" + text
        case .title:
            add(text, rank: 1, content)
        case .heading(let level):
            add(text, rank: level, content)
        case .list(let level):
            add(text, rank: 100 + level, content)
        }
    }

    private mutating func add(_ title: String, rank: Int, _ content: Content) {
        while let top = stack.last, top.rank >= rank { stack.removeLast() }
        let node = ImportNode(title: title)
        (stack.last?.node ?? root).children.append(node)
        stack.append((rank, node))
        last = node
        register(node, content)
    }

    private mutating func register(_ node: ImportNode, _ content: Content) {
        node.href = content.link
        for name in content.bookmarks { bookmarkNodes[name] = node }
        if content.bookmarks.contains(DocxVocabulary.freeTopicsBookmark) { freeTopicsNode = node }
    }

    private func content(of paragraph: ImportXMLNode) -> Content {
        var content = Content()
        // Explicit stack: runs can be wrapped to any depth.
        var pending = Array(paragraph.children.reversed())
        while let element = pending.popLast() {
            switch element.name {
            case "t": content.text += element.plainText
            case "tab": content.text += "\t"
            case "cr": content.text += "\n"
            case "br" where [nil, "textWrapping"].contains(element.attribute("type")):
                content.text += "\n"
            case "noBreakHyphen": content.text += "-"
            case "bookmarkStart":
                if let name = element.attribute("name") { content.bookmarks.append(name) }
            case "hyperlink", "r", "ins", "moveTo", "smartTag", "sdt", "sdtContent", "fldSimple", "customXml":
                if element.name == "hyperlink", content.link == nil {
                    content.link = element.attribute("id").flatMap { links[$0] }
                        ?? element.attribute("anchor").map { "#" + $0 }
                }
                pending.append(contentsOf: element.children.reversed())
            default:
                break
            }
        }
        return content
    }

    private func taskInfo(from text: String) -> TaskInfo {
        typealias Words = DocxVocabulary
        var info = TaskInfo()
        for field in text.components(separatedBy: Words.fieldSeparator) {
            func value(_ prefix: String) -> String? {
                field.hasPrefix(prefix) ? String(field.dropFirst(prefix.count)) : nil
            }
            if let priority = value(Words.priority).flatMap(Int.init) { info.priority = min(9, max(1, priority)) }
            if let progress = value(Words.progress).flatMap({ Int($0.replacingOccurrences(of: "%", with: "")) }) {
                info.progress = min(100, max(0, progress))
            }
            if let start = value(Words.start).flatMap(ImportDates.day) { info.startDate = start }
            if let due = value(Words.due).flatMap(ImportDates.day) { info.dueDate = due }
            if let assignee = value(Words.assignee) { info.assignee = assignee }
            if field == Words.milestone { info.isMilestone = true }
        }
        return info
    }

    func makeRoot(fallbackTitle: String) throws -> Topic {
        var root = self.root
        let title = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hasTitle {
            let hasNote = root.noteLines.contains { !$0.isEmpty }
            if root.children.count == 1, !hasNote {
                root = root.children[0]
            } else {
                root.title = title.isEmpty ? "匯入文件" : title
                if root.children.isEmpty {
                    guard hasNote else { throw ImportFormatError.emptyDocument }
                    // Nothing but body text: one topic per paragraph is
                    // more useful than a single topic with a long note.
                    root.children = root.noteLines.filter { !$0.isEmpty }.map { ImportNode(title: $0) }
                    root.noteLines = []
                }
            }
        }

        var freeTopics: [Topic] = []
        if let node = freeTopicsNode, let index = root.children.firstIndex(where: { $0 === node }) {
            freeTopics = try node.children.map { try $0.makeTopic(depth: 1) }
            root.children.remove(at: index)
        }
        var topic = try root.makeTopic()
        topic.detachedChildren = freeTopics
        return resolvingBookmarks(in: topic, root: root, free: freeTopicsNode)
    }

    /// Turns `#bookmark` links into topic links once ids are known.
    private func resolvingBookmarks(in topic: Topic, root: ImportNode, free: ImportNode?) -> Topic {
        var ids: [ObjectIdentifier: String] = [:]
        func collect(_ node: ImportNode, _ topic: Topic) {
            ids[ObjectIdentifier(node)] = topic.id
            for (child, childTopic) in zip(node.children, topic.children) { collect(child, childTopic) }
        }
        collect(root, topic)
        for (child, childTopic) in zip(free?.children ?? [], topic.detachedChildren) {
            collect(child, childTopic)
        }
        func resolve(_ topic: Topic) -> Topic {
            var topic = topic
            if let href = topic.href, href.hasPrefix("#") {
                topic.href = bookmarkNodes[String(href.dropFirst())]
                    .flatMap { ids[ObjectIdentifier($0)] }.map { "xmind:#\($0)" }
            }
            topic.children = topic.children.map(resolve)
            topic.detachedChildren = topic.detachedChildren.map(resolve)
            return topic
        }
        return resolve(topic)
    }
}
