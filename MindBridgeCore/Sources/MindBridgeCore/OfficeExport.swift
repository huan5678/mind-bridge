import Foundation

public enum OfficeExportError: Error, Equatable, LocalizedError {
    case noSheets
    case tooManyRows(sheet: String)

    public var errorDescription: String? {
        switch self {
        case .noSheets:
            return "文件裡沒有可匯出的工作表。"
        case .tooManyRows(let sheet):
            return "「\(sheet)」的主題數超過 Excel 單一工作表的列數上限。"
        }
    }
}

/// Word, Excel and PowerPoint exporters (Office Open XML packages).
/// Collapsed branches are exported in full.
extension Exporter {

    /// Word document: the root topic is the Title, depth 1–6 are real
    /// Heading 1–6 paragraphs and deeper topics an indented bullet list.
    /// Labels, task fields, links, the topic image and the note follow
    /// their topic; free topics get their own section at the end.
    ///
    /// - Parameter resources: package entries holding topic images, i.e.
    ///   `workbook.extraEntries`. Without it images are left out.
    public static func docx(sheet: Sheet, resources: [String: Data] = [:]) throws -> Data {
        var builder = DocxBuilder(sheet: sheet, resources: resources)
        return try PureSwiftZip().writeEntries(builder.makeEntries())
    }

    /// Excel workbook: one worksheet per sheet, one row per topic with the
    /// title in the column of its depth, followed by the topic's details.
    public static func xlsx(workbook: Workbook) throws -> Data {
        try PureSwiftZip().writeEntries(XlsxBuilder(workbook: workbook).makeEntries())
    }

    /// 16:9 PowerPoint deck: title slide, agenda, then every main branch
    /// with its subtree as bullets, split over several slides when long.
    /// Notes and labels go to the speaker notes.
    public static func pptx(sheet: Sheet) throws -> Data {
        var builder = PptxBuilder(sheet: sheet)
        return try PureSwiftZip().writeEntries(builder.makeEntries())
    }
}

// MARK: - Shared helpers

enum OfficeXML {
    static let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    static let relationshipsNamespace =
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    /// Chinese typeface present on every Mac; `windowsFont` and the
    /// charset hints let Office on Windows pick a similar one.
    static let mainFont = "PingFang TC"
    static let windowsFont = "Microsoft JhengHei"

    /// Newlines normalised to `\n`, characters XML 1.0 forbids removed.
    static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var previousWasCR = false
        for scalar in text.unicodeScalars {
            defer { previousWasCR = scalar == "\r" }
            switch scalar.value {
            case 0x0A:
                if !previousWasCR { out.append("\n") }
            case 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029:
                out.append("\n")
            case 0x09, 0x20...0x7E, 0xA0...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                out.append(scalar)
            default:
                break
            }
        }
        return String(out)
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in clean(text).unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    /// Cleaned text on a single line.
    static func singleLine(_ text: String) -> String {
        clean(text).split(whereSeparator: { $0 == "\n" || $0 == "\t" })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func title(of topic: Topic) -> String {
        let title = clean(topic.title).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "未命名主題" : title
    }

    /// A web, mail or file address as a valid URI for a relationship
    /// target, or nil. Office reports a damaged file for malformed ones.
    static func linkTarget(_ href: String) -> String? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let scheme = trimmed[..<colon].lowercased()
        guard ["http", "https", "mailto", "ftp", "file"].contains(scheme) else { return nil }
        let scalars = Array(trimmed.unicodeScalars)
        let legal = Set("-._~:/?#@!$&'()*+,;=".unicodeScalars)
        func isHex(_ index: Int) -> Bool {
            index < scalars.count && scalars[index].isASCII
                && scalars[index].properties.isASCIIHexDigit
        }
        var out = ""
        for (index, scalar) in scalars.enumerated() {
            let isAlphanumeric = scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
            let isEscape = scalar == "%" && isHex(index + 1) && isHex(index + 2)
            if isAlphanumeric || legal.contains(scalar) || isEscape {
                out.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 { out += String(format: "%%%02X", byte) }
            }
        }
        guard out.utf8.count <= 2_000, let components = URLComponents(string: out) else { return nil }
        if ["http", "https", "ftp"].contains(scheme), (components.host ?? "").isEmpty { return nil }
        return components.path.isEmpty && (components.host ?? "").isEmpty ? nil : out
    }

    /// Rough text width in em units: CJK glyphs are full width.
    static func displayWidth(_ text: String) -> Double {
        text.unicodeScalars.reduce(0) { width, scalar in
            switch scalar.value {
            case 0x300...0x36F, 0x200B...0x200F, 0xFE00...0xFE0F: return width
            case 0x41...0x5A: return width + 0.68
            case ..<0x1100: return width + 0.54
            default: return width + 1
            }
        }
    }

    static func contentTypes(defaults: [String: String], overrides: [(String, String)]) -> String {
        declaration
            + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + defaults.sorted { $0.key < $1.key }
                .map { "<Default Extension=\"\($0.key)\" ContentType=\"\($0.value)\"/>" }.joined()
            + overrides
                .map { "<Override PartName=\"\($0.0)\" ContentType=\"\($0.1)\"/>" }.joined()
            + "</Types>"
    }

    static let defaultContentTypes = [
        "rels": "application/vnd.openxmlformats-package.relationships+xml",
        "xml": "application/xml",
    ]
    static let corePropertiesContentType =
        "application/vnd.openxmlformats-package.core-properties+xml"

    static func coreProperties(title: String) -> String {
        declaration
            + "<cp:coreProperties "
            + "xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" "
            + "xmlns:dc=\"http://purl.org/dc/elements/1.1/\">"
            + "<dc:title>\(escape(singleLine(title)))</dc:title>"
            + "<dc:creator>MindBridge</dc:creator></cp:coreProperties>"
    }

    static func packageRelationships(mainPart: String) -> String {
        var relationships = OfficeRelationships()
        relationships.add("officeDocument", target: mainPart)
        relationships.add(
            type: "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties",
            target: "docProps/core.xml")
        return relationships.xml
    }

    static func entry(_ name: String, _ xml: String) -> ZipEntry {
        ZipEntry(name: name, data: Data(xml.utf8))
    }
}

struct OfficeRelationships {
    private var items: [String] = []
    var count: Int { items.count }

    /// `name` is the last path component of a standard relationship type.
    @discardableResult
    mutating func add(_ name: String, target: String, external: Bool = false) -> String {
        add(type: OfficeXML.relationshipsNamespace + "/" + name, target: target, external: external)
    }

    @discardableResult
    mutating func add(type: String, target: String, external: Bool = false) -> String {
        let id = "rId\(items.count + 1)"
        items.append("<Relationship Id=\"\(id)\" Type=\"\(type)\" "
                     + "Target=\"\(OfficeXML.escape(target))\""
                     + (external ? " TargetMode=\"External\"/>" : "/>"))
        return id
    }

    var xml: String {
        OfficeXML.declaration
            + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + items.joined() + "</Relationships>"
    }
}

/// Document colours (`RRGGBB`), taken from the map's theme when it has one.
struct OfficePalette {
    static let ink = "1F2430"
    static let muted = "667085"
    static let rule = "D9DEE7"
    static let link = "1D5FBF"
    private static let fallback = ["2C5C8F", "C8663A", "3F8064", "8A5A9E", "B08A2E", "4B6A88"]

    /// Strong brand colour: fills behind text and rules.
    let accent: String
    /// Text colour readable on `accent`.
    let onAccent: String
    /// `accent` when it is dark enough for text on white, else ink.
    let heading: String
    /// Exactly six accents for the Office theme.
    let themeAccents: [String]

    init(sheet: Sheet) {
        func usable(_ hex: String?) -> String? {
            guard let hex, let (r, g, b) = HexColor.components(hex),
                  0.2126 * r + 0.7152 * g + 0.0722 * b < 0.85 else { return nil }
            return String(HexColor.string(r: r, g: g, b: b).dropFirst())
        }
        let branches = (sheet.theme?["branchColors"]?.arrayValue ?? [])
            .compactMap { usable($0.stringValue) }
        let accent = usable(sheet.theme?["centralColor"]?.stringValue)
            ?? usable(sheet.rootTopic.style?.fillColor) ?? branches.first ?? Self.fallback[0]
        self.accent = accent
        let isDark = HexColor.contrastingTextColor(forFill: accent) == "#FFFFFF"
        onAccent = isDark ? "FFFFFF" : Self.ink
        heading = isDark ? accent : Self.ink
        themeAccents = Array(([accent] + branches + Self.fallback).prefix(6))
    }
}

// MARK: - Word

/// Styles and field prefixes shared by the Word exporter and importer.
enum DocxVocabulary {
    static let labelsStyle = (id: "TopicLabels", name: "主題標籤")
    static let taskStyle = (id: "TopicTask", name: "主題任務")
    static let linkStyle = (id: "TopicLink", name: "主題連結")
    static let noteStyle = (id: "TopicNote", name: "主題備註")
    static let freeTopicsBookmark = "_FreeTopics"
    static let labels = "標籤："
    static let link = "連結："
    static let priority = "優先級："
    static let progress = "進度："
    static let start = "開始："
    static let due = "截止："
    static let assignee = "負責人："
    static let milestone = "里程碑"
    static let predecessors = "前置任務："
    static let labelSeparator = "、"
    static let fieldSeparator = "　"
}

private struct DocxBuilder {
    let sheet: Sheet
    let resources: [String: Data]
    let palette: OfficePalette

    private var body = ""
    private var relationships = OfficeRelationships()
    private var media: [ZipEntry] = []
    private var mediaExtensions: Set<String> = []
    private var bookmarkCount = 0
    /// Topics other topics link to → bookmark name.
    private var bookmarks: [String: String] = [:]
    private var titles: [String: String] = [:]

    init(sheet: Sheet, resources: [String: Data]) {
        self.sheet = sheet
        self.resources = resources
        palette = OfficePalette(sheet: sheet)
    }

    mutating func makeEntries() -> [ZipEntry] {
        relationships.add("styles", target: "styles.xml")
        relationships.add("numbering", target: "numbering.xml")
        relationships.add("settings", target: "settings.xml")
        relationships.add("fontTable", target: "fontTable.xml")
        let footerId = relationships.add("footer", target: "footer1.xml")

        var linked: Set<String> = []
        sheet.rootTopic.walk { topic in
            titles[topic.id] = OfficeXML.singleLine(OfficeXML.title(of: topic))
            if let link = topic.topicLink { linked.insert(link.targetTopicId) }
        }
        for (index, id) in linked.filter({ titles[$0] != nil }).sorted().enumerated() {
            bookmarks[id] = "_Topic\(index + 1)"
        }

        appendHeading(sheet.rootTopic, style: "Title")
        appendDetails(of: sheet.rootTopic)
        for topic in sheet.rootTopic.children { append(topic, depth: 1) }
        if !sheet.freeTopics.isEmpty {
            appendParagraph(style: "Heading1",
                            content: bookmarked(DocxVocabulary.freeTopicsBookmark, run("自由主題")))
            for topic in sheet.freeTopics { append(topic, depth: 2) }
        }

        let wordNamespace = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        let document = OfficeXML.declaration
            + "<w:document xmlns:w=\"\(wordNamespace)\" "
            + "xmlns:r=\"\(OfficeXML.relationshipsNamespace)\" "
            + "xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\">"
            + "<w:body>\(body)<w:sectPr>"
            + "<w:footerReference w:type=\"default\" r:id=\"\(footerId)\"/>"
            + "<w:pgSz w:w=\"11906\" w:h=\"16838\"/>"
            + "<w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" "
            + "w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/>"
            + "</w:sectPr></w:body></w:document>"

        var defaults = OfficeXML.defaultContentTypes
        for name in mediaExtensions { defaults[name] = "image/\(name)" }
        let word = "application/vnd.openxmlformats-officedocument.wordprocessingml."
        return [
            OfficeXML.entry("[Content_Types].xml", OfficeXML.contentTypes(defaults: defaults, overrides: [
                ("/word/document.xml", word + "document.main+xml"),
                ("/word/styles.xml", word + "styles+xml"),
                ("/word/numbering.xml", word + "numbering+xml"),
                ("/word/settings.xml", word + "settings+xml"),
                ("/word/fontTable.xml", word + "fontTable+xml"),
                ("/word/footer1.xml", word + "footer+xml"),
                ("/docProps/core.xml", OfficeXML.corePropertiesContentType),
            ])),
            OfficeXML.entry("_rels/.rels", OfficeXML.packageRelationships(mainPart: "word/document.xml")),
            OfficeXML.entry("docProps/core.xml",
                            OfficeXML.coreProperties(title: OfficeXML.title(of: sheet.rootTopic))),
            OfficeXML.entry("word/document.xml", document),
            OfficeXML.entry("word/_rels/document.xml.rels", relationships.xml),
            OfficeXML.entry("word/styles.xml", stylesXML(namespace: wordNamespace)),
            OfficeXML.entry("word/numbering.xml", numberingXML(namespace: wordNamespace)),
            OfficeXML.entry("word/settings.xml", OfficeXML.declaration
                + "<w:settings xmlns:w=\"\(wordNamespace)\"><w:zoom w:percent=\"100\"/>"
                + "<w:defaultTabStop w:val=\"480\"/><w:compat><w:compatSetting "
                + "w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" "
                + "w:val=\"15\"/></w:compat></w:settings>"),
            OfficeXML.entry("word/fontTable.xml", OfficeXML.declaration
                + "<w:fonts xmlns:w=\"\(wordNamespace)\"><w:font w:name=\"\(OfficeXML.mainFont)\">"
                + "<w:altName w:val=\"\(OfficeXML.windowsFont)\"/><w:charset w:val=\"88\"/>"
                + "<w:family w:val=\"swiss\"/><w:pitch w:val=\"variable\"/></w:font></w:fonts>"),
            OfficeXML.entry("word/footer1.xml", OfficeXML.declaration
                + "<w:ftr xmlns:w=\"\(wordNamespace)\"><w:p><w:pPr><w:pStyle w:val=\"Footer\"/></w:pPr>"
                + "<w:fldSimple w:instr=\" PAGE \"><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:ftr>"),
        ] + media
    }

    // MARK: Content

    private mutating func append(_ topic: Topic, depth: Int) {
        if depth <= 6 {
            appendHeading(topic, style: "Heading\(depth)")
        } else {
            appendHeading(topic, style: "ListParagraph", listLevel: min(depth - 7, 8))
        }
        appendDetails(of: topic)
        for child in topic.children { append(child, depth: depth + 1) }
    }

    private mutating func appendHeading(_ topic: Topic, style: String, listLevel: Int? = nil) {
        var content = run(OfficeXML.title(of: topic))
        if let name = bookmarks[topic.id] { content = bookmarked(name, content) }
        appendParagraph(style: style, listLevel: listLevel, content: content)
    }

    private mutating func appendDetails(of topic: Topic) {
        typealias Words = DocxVocabulary
        if !topic.labels.isEmpty {
            let labels = topic.labels.map { OfficeXML.singleLine($0.title) }
            appendParagraph(style: Words.labelsStyle.id,
                            content: run(Words.labels + labels.joined(separator: Words.labelSeparator)))
        }
        let info = topic.taskInfo
        let predecessors = Exporter.predecessors(of: topic, titles: titles)
        let fields = [
            info.priority.map { Words.priority + String($0) },
            info.progress.map { Words.progress + "\($0)%" },
            info.startDate.map { Words.start + CalendarDay($0).iso },
            info.dueDate.map { Words.due + CalendarDay($0).iso },
            info.assignee.map { Words.assignee + OfficeXML.singleLine($0) },
            info.isMilestone ? Words.milestone : nil,
            predecessors.isEmpty ? nil
                : Words.predecessors + predecessors.joined(separator: Words.labelSeparator),
        ].compactMap { $0 }
        if !fields.isEmpty {
            appendParagraph(style: Words.taskStyle.id,
                            content: run(fields.joined(separator: Words.fieldSeparator)))
        }
        if let href = topic.href, !href.isEmpty {
            appendParagraph(style: Words.linkStyle.id,
                            content: run(Words.link) + hyperlink(href, topicLink: topic.topicLink))
        }
        appendImage(of: topic)
        if let note = topic.note?.plainText {
            let lines = OfficeXML.clean(note).trimmingCharacters(in: .newlines)
                .components(separatedBy: "\n")
            if lines != [""] {
                for line in lines { appendParagraph(style: Words.noteStyle.id, content: run(line)) }
            }
        }
    }

    private mutating func hyperlink(_ href: String, topicLink: TopicLink?) -> String {
        if let topicLink {
            guard let name = bookmarks[topicLink.targetTopicId],
                  let title = titles[topicLink.targetTopicId] else { return run("（連結的主題已不存在）") }
            return "<w:hyperlink w:anchor=\"\(name)\">\(run(title, style: "Hyperlink"))</w:hyperlink>"
        }
        guard let target = OfficeXML.linkTarget(href) else { return run(href) }
        let id = relationships.add("hyperlink", target: target, external: true)
        return "<w:hyperlink r:id=\"\(id)\">\(run(href, style: "Hyperlink"))</w:hyperlink>"
    }

    private mutating func appendParagraph(style: String, listLevel: Int? = nil, content: String) {
        body += "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/>"
        if let listLevel {
            body += "<w:numPr><w:ilvl w:val=\"\(listLevel)\"/><w:numId w:val=\"1\"/></w:numPr>"
        }
        body += "</w:pPr>\(content)</w:p>"
    }

    private mutating func bookmarked(_ name: String, _ content: String) -> String {
        bookmarkCount += 1
        return "<w:bookmarkStart w:id=\"\(bookmarkCount)\" w:name=\"\(name)\"/>\(content)"
            + "<w:bookmarkEnd w:id=\"\(bookmarkCount)\"/>"
    }

    private func run(_ text: String, style: String? = nil) -> String {
        let properties = style.map { "<w:rPr><w:rStyle w:val=\"\($0)\"/></w:rPr>" } ?? ""
        let content = OfficeXML.clean(text).components(separatedBy: "\n").map { line in
            line.components(separatedBy: "\t").map { part in
                part.isEmpty ? "" : "<w:t xml:space=\"preserve\">\(OfficeXML.escape(part))</w:t>"
            }.joined(separator: "<w:tab/>")
        }.joined(separator: "<w:br/>")
        return content.isEmpty ? "" : "<w:r>\(properties)\(content)</w:r>"
    }

    private mutating func appendImage(of topic: Topic) {
        guard let source = topic.image?.src else { return }
        let name = source.hasPrefix("xap:") ? String(source.dropFirst(4)) : source
        guard let data = resources[name], let image = OfficeImage(data: data) else { return }
        // Fit the A4 text column; 9525 EMU per pixel at 96 dpi.
        let width = Double(image.width) * 9525
        let height = Double(image.height) * 9525
        let scale = min(1, 5_400_000 / width, 6_000_000 / height)
        let size = "cx=\"\(max(1, Int(width * scale)))\" cy=\"\(max(1, Int(height * scale)))\""
        let number = media.count + 1
        let file = "image\(number).\(image.format)"
        media.append(ZipEntry(name: "word/media/\(file)", data: data))
        mediaExtensions.insert(image.format)
        let id = relationships.add("image", target: "media/\(file)")
        let drawing = "http://schemas.openxmlformats.org/drawingml/2006"
        let description = OfficeXML.escape(OfficeXML.singleLine(OfficeXML.title(of: topic)))
        appendParagraph(style: "Normal", content: "<w:r><w:drawing>"
            + "<wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent \(size)/>"
            + "<wp:docPr id=\"\(number)\" name=\"圖片 \(number)\" descr=\"\(description)\"/>"
            + "<a:graphic xmlns:a=\"\(drawing)/main\"><a:graphicData uri=\"\(drawing)/picture\">"
            + "<pic:pic xmlns:pic=\"\(drawing)/picture\"><pic:nvPicPr>"
            + "<pic:cNvPr id=\"\(number)\" name=\"\(file)\"/><pic:cNvPicPr/></pic:nvPicPr>"
            + "<pic:blipFill><a:blip r:embed=\"\(id)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>"
            + "<pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext \(size)/></a:xfrm>"
            + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>"
            + "</a:graphicData></a:graphic></wp:inline></w:drawing></w:r>")
    }

    // MARK: Styles

    private func stylesXML(namespace: String) -> String {
        func style(_ id: String, _ name: String, type: String = "paragraph", basedOn: String? = "Normal",
                   next: String? = nil, attributes: String = "", quickFormat: Bool = true,
                   paragraph: String = "", character: String = "") -> String {
            "<w:style w:type=\"\(type)\"\(attributes) w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/>"
                + (basedOn.map { "<w:basedOn w:val=\"\($0)\"/>" } ?? "")
                + (next.map { "<w:next w:val=\"\($0)\"/>" } ?? "")
                + (quickFormat ? "<w:qFormat/>" : "")
                + (paragraph.isEmpty ? "" : "<w:pPr>\(paragraph)</w:pPr>")
                + (character.isEmpty ? "" : "<w:rPr>\(character)</w:rPr>")
                + "</w:style>"
        }
        func size(_ points: Double) -> String {
            let half = Int(points * 2)
            return "<w:sz w:val=\"\(half)\"/><w:szCs w:val=\"\(half)\"/>"
        }
        func spacing(before: Int, after: Int, line: Int = 300) -> String {
            "<w:spacing w:before=\"\(before)\" w:after=\"\(after)\" w:line=\"\(line)\" w:lineRule=\"auto\"/>"
        }
        let fonts = "<w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" "
            + "w:eastAsia=\"\(OfficeXML.mainFont)\" w:cs=\"Arial\"/>"
        let custom = " w:customStyle=\"1\""
        let bold = "<w:b/><w:bCs/>"
        let headings: [(points: Double, before: Int, color: String)] = [
            (18, 400, palette.heading), (14, 280, OfficePalette.ink), (12.5, 200, OfficePalette.ink),
            (11.5, 160, OfficePalette.ink), (11, 120, OfficePalette.ink), (11, 120, OfficePalette.muted),
        ]

        var xml = OfficeXML.declaration + "<w:styles xmlns:w=\"\(namespace)\"><w:docDefaults>"
            + "<w:rPrDefault><w:rPr>\(fonts)<w:color w:val=\"\(OfficePalette.ink)\"/>\(size(11))"
            + "<w:lang w:val=\"en-US\" w:eastAsia=\"zh-TW\"/></w:rPr></w:rPrDefault>"
            + "<w:pPrDefault><w:pPr>\(spacing(before: 0, after: 80))</w:pPr></w:pPrDefault></w:docDefaults>"
        // Apple's importers ignore the defaults' fonts, so repeat them here.
        xml += style("Normal", "Normal", basedOn: nil, attributes: " w:default=\"1\"", character: fonts)
        xml += style("Title", "Title", next: "Normal",
                     paragraph: "<w:keepNext/><w:pBdr><w:bottom w:val=\"single\" w:sz=\"12\" "
                        + "w:space=\"10\" w:color=\"\(palette.accent)\"/></w:pBdr>"
                        + spacing(before: 0, after: 280, line: 264),
                     character: bold + size(26))
        for (index, heading) in headings.enumerated() {
            xml += style("Heading\(index + 1)", "heading \(index + 1)", next: "Normal",
                         paragraph: "<w:keepNext/><w:keepLines/>"
                            + spacing(before: heading.before, after: 60)
                            + "<w:outlineLvl w:val=\"\(index)\"/>",
                         character: bold + "<w:color w:val=\"\(heading.color)\"/>" + size(heading.points))
        }
        xml += style("ListParagraph", "List Paragraph",
                     paragraph: spacing(before: 0, after: 40) + "<w:ind w:left=\"420\"/>")
        let detail = spacing(before: 0, after: 60, line: 276)
        let muted = "<w:color w:val=\"\(OfficePalette.muted)\"/>" + size(9.5)
        xml += style(DocxVocabulary.labelsStyle.id, DocxVocabulary.labelsStyle.name, attributes: custom,
                     paragraph: detail, character: muted)
        xml += style(DocxVocabulary.taskStyle.id, DocxVocabulary.taskStyle.name, attributes: custom,
                     paragraph: detail, character: muted)
        xml += style(DocxVocabulary.linkStyle.id, DocxVocabulary.linkStyle.name, attributes: custom,
                     paragraph: detail, character: muted)
        xml += style(DocxVocabulary.noteStyle.id, DocxVocabulary.noteStyle.name, attributes: custom,
                     paragraph: spacing(before: 0, after: 80, line: 336))
        xml += style("Footer", "footer", quickFormat: false,
                     paragraph: "<w:jc w:val=\"center\"/>", character: muted)
        xml += style("Hyperlink", "Hyperlink", type: "character", basedOn: nil, quickFormat: false,
                     character: "<w:color w:val=\"\(OfficePalette.link)\"/><w:u w:val=\"single\"/>")
        return xml + "</w:styles>"
    }

    private func numberingXML(namespace: String) -> String {
        let levels = (0...8).map { level in
            "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"bullet\"/>"
                + "<w:lvlText w:val=\"\(level % 2 == 0 ? "•" : "–")\"/><w:lvlJc w:val=\"left\"/>"
                + "<w:pPr><w:ind w:left=\"\(420 * (level + 1))\" w:hanging=\"300\"/></w:pPr>"
                + "<w:rPr><w:rFonts w:ascii=\"Arial\" w:hAnsi=\"Arial\" w:cs=\"Arial\" w:hint=\"default\"/>"
                + "</w:rPr></w:lvl>"
        }.joined()
        return OfficeXML.declaration + "<w:numbering xmlns:w=\"\(namespace)\">"
            + "<w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"hybridMultilevel\"/>"
            + "\(levels)</w:abstractNum>"
            + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"
    }
}

/// Format and pixel size read from an image file header.
struct OfficeImage {
    /// File extension, also the `image/…` subtype.
    let format: String
    let width: Int
    let height: Int

    init?(data: Data) {
        let bytes = [UInt8](data)
        func u16(_ offset: Int) -> Int { Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) }
        if bytes.count >= 24, bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            format = "png"
            width = u16(16) << 16 | u16(18)
            height = u16(20) << 16 | u16(22)
        } else if bytes.count >= 10, bytes.starts(with: Array("GIF8".utf8)) {
            format = "gif"
            width = Int(bytes[6]) | Int(bytes[7]) << 8
            height = Int(bytes[8]) | Int(bytes[9]) << 8
        } else if bytes.starts(with: [0xFF, 0xD8]) {
            var size: (width: Int, height: Int)?
            var cursor = 2
            // Walk the segments up to the first start-of-frame marker.
            while size == nil, cursor + 9 < bytes.count, bytes[cursor] == 0xFF {
                let marker = bytes[cursor + 1]
                if marker == 0xFF { cursor += 1; continue }
                if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                    size = (u16(cursor + 7), u16(cursor + 5))
                }
                cursor += 2 + u16(cursor + 2)
            }
            guard let size else { return nil }
            format = "jpeg"
            (width, height) = size
        } else {
            return nil
        }
        guard width > 0, height > 0 else { return nil }
    }
}

// MARK: - Excel

private struct XlsxBuilder {
    let workbook: Workbook

    /// Indexes into `cellXfs` in `stylesXML`.
    private enum Style: Int {
        case normal, header, topic, mainTopic, date, percent, number, link, section
    }

    private static let maxRows = 1_048_576
    private static let maxCellLength = 32_767
    private static let maxLinksPerSheet = 65_530
    private static let detailHeaders = ["標籤", "標記", "優先級", "進度", "開始", "截止",
                                        "負責人", "里程碑", "前置任務", "備註", "連結"]

    func makeEntries() throws -> [ZipEntry] {
        guard !workbook.sheets.isEmpty else { throw OfficeExportError.noSheets }
        let names = Self.worksheetNames(workbook.sheets.map(\.title))
        let activeTab = workbook.sheets.firstIndex { $0.id == workbook.activeSheetId } ?? 0

        var workbookRelationships = OfficeRelationships()
        var sheetElements = ""
        var definedNames = ""
        var overrides: [(String, String)] = []
        var worksheets: [ZipEntry] = []
        let spreadsheet = "application/vnd.openxmlformats-officedocument.spreadsheetml."
        for (index, sheet) in workbook.sheets.enumerated() {
            let part = "worksheets/sheet\(index + 1).xml"
            let id = workbookRelationships.add("worksheet", target: part)
            let name = OfficeXML.escape(names[index])
            sheetElements += "<sheet name=\"\(name)\" sheetId=\"\(index + 1)\" r:id=\"\(id)\"/>"
            definedNames += "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"\(index)\">"
                + "\(OfficeXML.escape(Self.quoted(names[index])))!$1:$1</definedName>"
            overrides.append(("/xl/\(part)", spreadsheet + "worksheet+xml"))
            let (xml, relationships) = try worksheet(sheet, name: names[index], isActive: index == activeTab)
            worksheets.append(OfficeXML.entry("xl/\(part)", xml))
            if relationships.count > 0 {
                worksheets.append(OfficeXML.entry("xl/worksheets/_rels/sheet\(index + 1).xml.rels",
                                                  relationships.xml))
            }
        }
        workbookRelationships.add("styles", target: "styles.xml")

        let title = workbook.sheets.first.map { OfficeXML.title(of: $0.rootTopic) } ?? ""
        return [
            OfficeXML.entry("[Content_Types].xml", OfficeXML.contentTypes(
                defaults: OfficeXML.defaultContentTypes,
                overrides: [
                    ("/xl/workbook.xml", spreadsheet + "sheet.main+xml"),
                    ("/xl/styles.xml", spreadsheet + "styles+xml"),
                    ("/docProps/core.xml", OfficeXML.corePropertiesContentType),
                ] + overrides)),
            OfficeXML.entry("_rels/.rels", OfficeXML.packageRelationships(mainPart: "xl/workbook.xml")),
            OfficeXML.entry("docProps/core.xml", OfficeXML.coreProperties(title: title)),
            OfficeXML.entry("xl/workbook.xml", OfficeXML.declaration
                + "<workbook xmlns=\"\(Self.namespace)\" xmlns:r=\"\(OfficeXML.relationshipsNamespace)\">"
                + "<bookViews><workbookView activeTab=\"\(activeTab)\"/></bookViews>"
                + "<sheets>\(sheetElements)</sheets>"
                + "<definedNames>\(definedNames)</definedNames></workbook>"),
            OfficeXML.entry("xl/_rels/workbook.xml.rels", workbookRelationships.xml),
            OfficeXML.entry("xl/styles.xml", stylesXML()),
        ] + worksheets
    }

    private static let namespace = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

    // MARK: Worksheet

    private struct Row {
        var topic: Topic?
        var depth: Int
        var title: String
    }

    private func worksheet(_ sheet: Sheet, name: String,
                           isActive: Bool) throws -> (String, OfficeRelationships) {
        var rows: [Row] = []
        func visit(_ topic: Topic, depth: Int) {
            rows.append(Row(topic: topic, depth: depth, title: OfficeXML.title(of: topic)))
            topic.children.forEach { visit($0, depth: depth + 1) }
        }
        visit(sheet.rootTopic, depth: 0)
        if !sheet.freeTopics.isEmpty {
            rows.append(Row(topic: nil, depth: 0, title: "自由主題"))
            sheet.freeTopics.forEach { visit($0, depth: 1) }
        }
        guard rows.count < Self.maxRows else { throw OfficeExportError.tooManyRows(sheet: name) }

        let titleColumns = (rows.map(\.depth).max() ?? 0) + 1
        let headers = (0..<titleColumns).map { $0 == 0 ? "中心主題" : "第 \($0) 層" } + Self.detailHeaders
        // Row 1 is the header.
        var cellOfTopic: [String: (reference: String, title: String)] = [:]
        for (index, row) in rows.enumerated() {
            guard let id = row.topic?.id else { continue }
            cellOfTopic[id] = (Self.reference(row.depth, index + 2), OfficeXML.singleLine(row.title))
        }

        let titles = cellOfTopic.mapValues(\.title)

        var widths = headers.map(Self.width)
        var data = "<row r=\"1\" ht=\"24\" customHeight=\"1\">"
        for (column, header) in headers.enumerated() {
            data += Self.textCell(header, Self.reference(column, 1), .header)
        }
        data += "</row>"

        var relationships = OfficeRelationships()
        var hyperlinks: [String] = []
        for (index, row) in rows.enumerated() {
            let number = index + 2
            data += "<row r=\"\(number)\">"
            guard let topic = row.topic else {
                for column in headers.indices {
                    data += Self.textCell(column == 0 ? row.title : "", Self.reference(column, number), .section)
                }
                data += "</row>"
                continue
            }
            for column in 0..<titleColumns {
                let style: Style = row.depth <= 1 ? .mainTopic : .topic
                data += Self.textCell(column == row.depth ? row.title : "",
                                      Self.reference(column, number), style)
            }
            widths[row.depth] = max(widths[row.depth], Self.width(row.title))

            let info = topic.taskInfo
            let labels = topic.labels.map { OfficeXML.singleLine($0.title) }.joined(separator: "、")
            let note = topic.note?.plainText ?? ""
            var linkText = topic.href ?? ""
            let linkReference = Self.reference(titleColumns + 10, number)
            var hyperlink: String?
            if let link = topic.topicLink {
                let target = cellOfTopic[link.targetTopicId]
                linkText = target.map { "→ " + $0.title } ?? "（連結的主題已不存在）"
                hyperlink = target.map {
                    "location=\"\(OfficeXML.escape("\(Self.quoted(name))!\($0.reference)"))\""
                }
            } else if hyperlinks.count < Self.maxLinksPerSheet,
                      let target = topic.href.flatMap(OfficeXML.linkTarget) {
                hyperlink = "r:id=\"\(relationships.add("hyperlink", target: target, external: true))\""
            }
            if let hyperlink, hyperlinks.count < Self.maxLinksPerSheet {
                hyperlinks.append("<hyperlink ref=\"\(linkReference)\" \(hyperlink)/>")
            }

            func appendText(_ texts: [String], at first: Int) {
                for (column, text) in texts.enumerated().map({ (titleColumns + first + $0, $1) }) {
                    data += Self.textCell(text, Self.reference(column, number), .topic)
                    widths[column] = max(widths[column], Self.width(text))
                }
            }
            appendText([labels, MarkerNames.describe(topic)], at: 0)
            data += Self.numberCell(info.priority.map(Double.init),
                                    Self.reference(titleColumns + 2, number), .number)
            data += Self.numberCell(info.progress.map { Double($0) / 100 },
                                    Self.reference(titleColumns + 3, number), .percent)
            data += Self.dateCell(info.startDate, Self.reference(titleColumns + 4, number))
            data += Self.dateCell(info.dueDate, Self.reference(titleColumns + 5, number))
            let predecessors = Exporter.predecessors(of: topic, titles: titles)
            appendText([info.assignee ?? "", info.isMilestone ? "是" : "",
                        predecessors.joined(separator: "、"), note], at: 6)
            data += Self.textCell(linkText, linkReference, .link)
            widths[titleColumns + 10] = max(widths[titleColumns + 10], Self.width(linkText))
            data += "</row>"
        }
        widths[titleColumns + 4] = 13
        widths[titleColumns + 5] = 13

        let columns = widths.enumerated().map { index, width in
            "<col min=\"\(index + 1)\" max=\"\(index + 1)\" "
                + "width=\"\(String(format: "%.1f", width))\" customWidth=\"1\"/>"
        }.joined()
        let last = Self.reference(headers.count - 1, rows.count + 1)
        let xml = OfficeXML.declaration
            + "<worksheet xmlns=\"\(Self.namespace)\" xmlns:r=\"\(OfficeXML.relationshipsNamespace)\">"
            + "<sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr><dimension ref=\"A1:\(last)\"/>"
            + "<sheetViews><sheetView showGridLines=\"0\"\(isActive ? " tabSelected=\"1\"" : "") "
            + "workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" "
            + "state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"A2\" sqref=\"A2\"/>"
            + "</sheetView></sheetViews><sheetFormatPr defaultRowHeight=\"18\"/>"
            + "<cols>\(columns)</cols><sheetData>\(data)</sheetData>"
            + (hyperlinks.isEmpty ? "" : "<hyperlinks>\(hyperlinks.joined())</hyperlinks>")
            + "<pageMargins left=\"0.5\" right=\"0.5\" top=\"0.6\" bottom=\"0.6\" header=\"0.3\" footer=\"0.3\"/>"
            + "<pageSetup paperSize=\"9\" orientation=\"landscape\" fitToHeight=\"0\"/></worksheet>"
        return (xml, relationships)
    }

    // MARK: Cells

    private static func textCell(_ text: String, _ reference: String, _ style: Style) -> String {
        guard !text.isEmpty else { return "<c r=\"\(reference)\" s=\"\(style.rawValue)\"/>" }
        var value = OfficeXML.clean(text)
        if value.utf16.count > maxCellLength {
            value = String(decoding: Array(value.utf16.prefix(maxCellLength - 2)), as: UTF16.self) + "…"
        }
        // Excel decodes _xHHHH_ inside strings; escape literal occurrences.
        value = value.replacingOccurrences(of: "_(?=x[0-9A-Fa-f]{4}_)", with: "_x005F_",
                                           options: .regularExpression)
        return "<c r=\"\(reference)\" s=\"\(style.rawValue)\" t=\"inlineStr\"><is>"
            + "<t xml:space=\"preserve\">\(OfficeXML.escape(value))</t></is></c>"
    }

    private static func numberCell(_ value: Double?, _ reference: String, _ style: Style) -> String {
        guard let value else { return "<c r=\"\(reference)\" s=\"\(style.rawValue)\"/>" }
        let text = value == value.rounded() ? String(Int(value)) : String(value)
        return "<c r=\"\(reference)\" s=\"\(style.rawValue)\"><v>\(text)</v></c>"
    }

    private static func dateCell(_ date: Date?, _ reference: String) -> String {
        guard let day = date.map({ CalendarDay($0) }) else {
            return numberCell(nil, reference, .date)
        }
        // Serial 25569 is 1970-01-01; serials before 1900-03-01 are off by
        // one in Excel's calendar, so such dates stay text.
        let serial = day.ordinal + 25_569
        guard (61...2_958_465).contains(serial) else { return textCell(day.iso, reference, .topic) }
        return numberCell(Double(serial), reference, .date)
    }

    private static func reference(_ column: Int, _ row: Int) -> String {
        var letters = ""
        var index = column + 1
        while index > 0 {
            letters = String(UnicodeScalar(UInt8(65 + (index - 1) % 26))) + letters
            index = (index - 1) / 26
        }
        return letters + String(row)
    }

    /// Column width in characters for the longest line, within limits that
    /// keep long text wrapping instead of stretching the sheet.
    private static func width(_ text: String) -> Double {
        let longest = OfficeXML.clean(text).split(separator: "\n")
            .map { OfficeXML.displayWidth(String($0)) }.max() ?? 0
        return min(44, max(9, longest * 2 + 3))
    }

    private static func quoted(_ name: String) -> String {
        "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// Excel names: 1–31 UTF-16 units, no `:\/?*[]`, no apostrophe at
    /// either end, not "History", unique ignoring case.
    static func worksheetNames(_ titles: [String]) -> [String] {
        func trimmed(_ text: String, limit: Int) -> String {
            var out = ""
            for character in text {
                guard out.utf16.count + character.utf16.count <= limit else { break }
                out.append(character)
            }
            return out.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
        }
        var used: Set<String> = ["history"]
        return titles.enumerated().map { index, title in
            let legal = OfficeXML.singleLine(title).map { ":\\/?*[]".contains($0) ? "-" : $0 }
            var base = trimmed(String(legal), limit: 31)
            if base.isEmpty { base = "工作表 \(index + 1)" }
            var name = base
            var suffix = 2
            while used.contains(name.lowercased()) {
                let ending = " (\(suffix))"
                name = trimmed(base, limit: 31 - ending.count) + ending
                suffix += 1
            }
            used.insert(name.lowercased())
            return name
        }
    }

    private func stylesXML() -> String {
        let accent = OfficePalette(sheet: workbook.sheets[0])
        func font(_ extra: String = "", color: String = OfficePalette.ink) -> String {
            "<font>\(extra)<sz val=\"11\"/><color rgb=\"FF\(color)\"/>"
                + "<name val=\"\(OfficeXML.mainFont)\"/><family val=\"2\"/><charset val=\"136\"/></font>"
        }
        func fill(_ color: String) -> String {
            "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF\(color)\"/>"
                + "<bgColor indexed=\"64\"/></patternFill></fill>"
        }
        func format(font: Int = 0, fill: Int = 0, border: Int = 1, numberFormat: Int = 0,
                    horizontal: String? = nil, vertical: String = "top", wrap: Bool = true) -> String {
            "<xf numFmtId=\"\(numberFormat)\" fontId=\"\(font)\" fillId=\"\(fill)\" borderId=\"\(border)\" "
                + "xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" "
                + "applyAlignment=\"1\"><alignment "
                + (horizontal.map { "horizontal=\"\($0)\" " } ?? "")
                + "vertical=\"\(vertical)\"\(wrap ? " wrapText=\"1\"" : "")/></xf>"
        }
        let formats = [
            format(border: 0, wrap: false),                                     // normal
            format(font: 2, fill: 2, border: 0, vertical: "center", wrap: false), // header
            format(),                                                           // topic
            format(font: 1),                                                    // mainTopic
            format(numberFormat: 164, horizontal: "center", wrap: false),       // date
            format(numberFormat: 9, horizontal: "center", wrap: false),         // percent
            format(horizontal: "center", wrap: false),                          // number
            format(font: 3),                                                    // link
            format(font: 1, fill: 3),                                           // section
        ]
        return OfficeXML.declaration + "<styleSheet xmlns=\"\(Self.namespace)\">"
            + "<numFmts count=\"1\"><numFmt numFmtId=\"164\" formatCode=\"yyyy\\-mm\\-dd\"/></numFmts>"
            + "<fonts count=\"4\">\(font())\(font("<b/>"))\(font("<b/>", color: accent.onAccent))"
            + "\(font("<u/>", color: OfficePalette.link))</fonts>"
            + "<fills count=\"4\"><fill><patternFill patternType=\"none\"/></fill>"
            + "<fill><patternFill patternType=\"gray125\"/></fill>\(fill(accent.accent))\(fill("F1F3F7"))</fills>"
            + "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border>"
            + "<border><left/><right/><top/><bottom style=\"thin\"><color rgb=\"FF\(OfficePalette.rule)\"/>"
            + "</bottom><diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(formats.count)\">\(formats.joined())</cellXfs>"
            + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
            + "</styleSheet>"
    }
}

/// Readable names for the markers that have no column of their own.
enum MarkerNames {
    private static let colors = [
        "red": "紅", "orange": "橘", "yellow": "黃", "green": "綠", "blue": "藍", "purple": "紫",
        "gray": "灰", "black": "黑", "pink": "粉紅", "dark-green": "深綠", "dark-blue": "深藍",
        "dark-gray": "深灰",
    ]
    private static let kinds = ["flag-": "旗", "star-": "星", "people-": "色人像"]

    /// Priority 1–3 and task progress are left out: `taskInfo` covers them.
    static func describe(_ topic: Topic) -> String {
        topic.markers.map(\.markerId).filter { id in
            !["priority-1", "priority-2", "priority-3"].contains(id)
                && TaskInfo.progress(forMarker: id) == nil
        }.map(name).joined(separator: "、")
    }

    private static func name(_ id: String) -> String {
        if id.hasPrefix("priority-") { return "優先級 " + id.dropFirst("priority-".count) }
        for (prefix, noun) in kinds where id.hasPrefix(prefix) {
            if let color = colors[String(id.dropFirst(prefix.count))] { return color + noun }
        }
        return id
    }
}

// MARK: - PowerPoint

private struct PptxBuilder {
    let sheet: Sheet
    let palette: OfficePalette
    private var slides: [Slide] = []

    private enum Layout: Int { case title = 1, content, heading }

    private struct Slide {
        var layout: Layout
        var title: String
        var subtitle: String?
        var lines: [Line] = []
        var notes: [String] = []
    }

    private struct Line {
        enum Marker { case bullet, continuation, plain }
        var text: String
        var level: Int
        var isStrong = false
        /// `continuation` is the rest of a split bullet, `plain` body text.
        var marker = Marker.bullet
        /// An ancestor shown again at the top of a continuation slide.
        var isRepeated = false
        var href: String?
        var notes: [String] = []
    }

    // Geometry in EMU (12700 per point); the slide is 13.33 × 7.5 inch.
    private static let slideWidth = 12_192_000
    private static let slideHeight = 6_858_000
    private static let panelWidth = 4_000_000
    private static let bodyFrame = (x: 4_620_000, y: 660_000, width: 6_960_000, height: 5_400_000)
    private static let panelTitleFrame = (x: 480_000, y: 600_000, width: 3_120_000, height: 5_000_000)
    private static let coverTitleFrame = (x: 960_000, y: 1_300_000, width: 9_600_000, height: 2_700_000)
    private static let fontSizes = [22.0, 18, 16, 14, 14, 14, 14, 14, 14]
    private static let spaceBefore = [12.0, 5, 3, 3, 3, 3, 3, 3, 3]
    private static let indentStep = 330_000
    private static let bulletIndent = 270_000

    init(sheet: Sheet) {
        self.sheet = sheet
        palette = OfficePalette(sheet: sheet)
    }

    mutating func makeEntries() -> [ZipEntry] {
        buildSlides()

        let presentation = "application/vnd.openxmlformats-officedocument.presentationml."
        var overrides: [(String, String)] = [
            ("/ppt/presentation.xml", presentation + "presentation.main+xml"),
            ("/ppt/slideMasters/slideMaster1.xml", presentation + "slideMaster+xml"),
            ("/ppt/notesMasters/notesMaster1.xml", presentation + "notesMaster+xml"),
            ("/ppt/theme/theme1.xml", "application/vnd.openxmlformats-officedocument.theme+xml"),
            ("/ppt/theme/theme2.xml", "application/vnd.openxmlformats-officedocument.theme+xml"),
            ("/docProps/core.xml", OfficeXML.corePropertiesContentType),
        ]
        var entries: [ZipEntry] = []
        var presentationRelationships = OfficeRelationships()
        let masterId = presentationRelationships.add("slideMaster", target: "slideMasters/slideMaster1.xml")
        let notesMasterId = presentationRelationships.add("notesMaster", target: "notesMasters/notesMaster1.xml")
        presentationRelationships.add("theme", target: "theme/theme1.xml")

        var slideIds = ""
        for (index, slide) in slides.enumerated() {
            let number = index + 1
            let id = presentationRelationships.add("slide", target: "slides/slide\(number).xml")
            slideIds += "<p:sldId id=\"\(256 + index)\" r:id=\"\(id)\"/>"
            overrides.append(("/ppt/slides/slide\(number).xml", presentation + "slide+xml"))
            var relationships = OfficeRelationships()
            relationships.add("slideLayout", target: "../slideLayouts/slideLayout\(slide.layout.rawValue).xml")
            if !slide.notes.isEmpty {
                relationships.add("notesSlide", target: "../notesSlides/notesSlide\(number).xml")
                overrides.append(("/ppt/notesSlides/notesSlide\(number).xml", presentation + "notesSlide+xml"))
                var notesRelationships = OfficeRelationships()
                notesRelationships.add("notesMaster", target: "../notesMasters/notesMaster1.xml")
                notesRelationships.add("slide", target: "../slides/slide\(number).xml")
                entries.append(OfficeXML.entry("ppt/notesSlides/notesSlide\(number).xml", notesXML(slide)))
                entries.append(OfficeXML.entry("ppt/notesSlides/_rels/notesSlide\(number).xml.rels",
                                               notesRelationships.xml))
            }
            entries.append(OfficeXML.entry("ppt/slides/slide\(number).xml",
                                           slideXML(slide, number: number, relationships: &relationships)))
            entries.append(OfficeXML.entry("ppt/slides/_rels/slide\(number).xml.rels", relationships.xml))
        }

        var masterRelationships = OfficeRelationships()
        for layout in [Layout.title, .content, .heading] {
            let name = "slideLayout\(layout.rawValue).xml"
            masterRelationships.add("slideLayout", target: "../slideLayouts/\(name)")
            overrides.append(("/ppt/slideLayouts/\(name)", presentation + "slideLayout+xml"))
            var relationships = OfficeRelationships()
            relationships.add("slideMaster", target: "../slideMasters/slideMaster1.xml")
            entries.append(OfficeXML.entry("ppt/slideLayouts/\(name)", layoutXML(layout)))
            entries.append(OfficeXML.entry("ppt/slideLayouts/_rels/\(name).rels", relationships.xml))
        }
        masterRelationships.add("theme", target: "../theme/theme1.xml")
        var notesMasterRelationships = OfficeRelationships()
        notesMasterRelationships.add("theme", target: "../theme/theme2.xml")

        return [
            OfficeXML.entry("[Content_Types].xml", OfficeXML.contentTypes(
                defaults: OfficeXML.defaultContentTypes, overrides: overrides)),
            OfficeXML.entry("_rels/.rels", OfficeXML.packageRelationships(mainPart: "ppt/presentation.xml")),
            OfficeXML.entry("docProps/core.xml",
                            OfficeXML.coreProperties(title: OfficeXML.title(of: sheet.rootTopic))),
            OfficeXML.entry("ppt/presentation.xml", OfficeXML.declaration
                + "<p:presentation \(Self.namespaces) saveSubsetFonts=\"1\">"
                + "<p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"\(masterId)\"/></p:sldMasterIdLst>"
                + "<p:notesMasterIdLst><p:notesMasterId r:id=\"\(notesMasterId)\"/></p:notesMasterIdLst>"
                + "<p:sldIdLst>\(slideIds)</p:sldIdLst>"
                + "<p:sldSz cx=\"\(Self.slideWidth)\" cy=\"\(Self.slideHeight)\"/>"
                + "<p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>"),
            OfficeXML.entry("ppt/_rels/presentation.xml.rels", presentationRelationships.xml),
            OfficeXML.entry("ppt/slideMasters/slideMaster1.xml", masterXML()),
            OfficeXML.entry("ppt/slideMasters/_rels/slideMaster1.xml.rels", masterRelationships.xml),
            OfficeXML.entry("ppt/notesMasters/notesMaster1.xml", notesMasterXML()),
            OfficeXML.entry("ppt/notesMasters/_rels/notesMaster1.xml.rels", notesMasterRelationships.xml),
            OfficeXML.entry("ppt/theme/theme1.xml", themeXML()),
            OfficeXML.entry("ppt/theme/theme2.xml", themeXML()),
        ] + entries
    }

    // MARK: Slides

    private mutating func buildSlides() {
        let root = sheet.rootTopic
        let title = OfficeXML.singleLine(OfficeXML.title(of: root))
        let sheetTitle = OfficeXML.singleLine(sheet.title)
        slides.append(Slide(layout: .title, title: title,
                            subtitle: sheetTitle == title || sheetTitle.isEmpty ? nil : sheetTitle,
                            notes: speakerNotes(of: root)))

        var branches = root.children
        if !sheet.freeTopics.isEmpty {
            branches.append(Topic(title: "自由主題", children: sheet.freeTopics))
        }
        guard !branches.isEmpty else { return }

        let agenda = branches.map {
            Line(text: OfficeXML.singleLine(OfficeXML.title(of: $0)), level: 0, marker: .plain)
        }
        for lines in paginate(agenda.flatMap(split)) {
            slides.append(Slide(layout: .content, title: "大綱", lines: lines))
        }

        for branch in branches {
            let title = OfficeXML.singleLine(OfficeXML.title(of: branch))
            var lines: [Line] = []
            func visit(_ topic: Topic, level: Int) {
                lines.append(Line(text: OfficeXML.singleLine(OfficeXML.title(of: topic)),
                                  level: min(level, 8),
                                  isStrong: level == 0 && !topic.children.isEmpty,
                                  href: topic.href, notes: speakerNotes(of: topic)))
                topic.children.forEach { visit($0, level: level + 1) }
            }
            branch.children.forEach { visit($0, level: 0) }
            if lines.isEmpty, let note = branch.note?.plainText {
                // A leaf branch has nothing to list; show its note instead.
                lines = OfficeXML.clean(note).split(separator: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    .map { Line(text: $0, level: 1, marker: .plain) }
            }
            guard !lines.isEmpty else {
                slides.append(Slide(layout: .heading, title: title, notes: speakerNotes(of: branch)))
                continue
            }
            let pages = paginate(lines.flatMap(split))
            for (index, page) in pages.enumerated() {
                var notes = index == 0 ? speakerNotes(of: branch) : []
                for line in page where !line.isRepeated { notes += line.notes }
                slides.append(Slide(
                    layout: .content,
                    title: pages.count > 1 ? "\(title)（\(index + 1)/\(pages.count)）" : title,
                    lines: page, notes: notes))
            }
        }
    }

    private func speakerNotes(of topic: Topic) -> [String] {
        var out: [String] = []
        if !topic.labels.isEmpty {
            out.append("標籤：" + topic.labels.map { OfficeXML.singleLine($0.title) }.joined(separator: "、"))
        }
        if let note = topic.note?.plainText {
            out += OfficeXML.clean(note).trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        }
        if out.allSatisfy(\.isEmpty) { return [] }
        return ["【\(OfficeXML.singleLine(OfficeXML.title(of: topic)))】"] + out
    }

    private static func points(_ emu: Int) -> Double { Double(emu) / 12_700 }

    private static func lineCount(_ text: String, size: Double, width: Double) -> Int {
        // 8 % allowance for line breaks that fall before the edge.
        max(1, Int((OfficeXML.displayWidth(text) * size * 1.08 / width).rounded(.up)))
    }

    private static func textWidth(level: Int) -> Double {
        points(bodyFrame.width - bulletIndent - indentStep * level)
    }

    private func height(_ line: Line) -> Double {
        let size = Self.fontSizes[line.level]
        let count = Self.lineCount(line.text, size: size, width: Self.textWidth(level: line.level))
        return Double(count) * size * 1.36 + Self.spaceBefore[line.level]
    }

    /// Breaks a paragraph too tall to share a slide into several.
    private func split(_ line: Line) -> [Line] {
        let capacity = Self.points(Self.bodyFrame.height)
        guard height(line) > capacity / 2 else { return [line] }
        let size = Self.fontSizes[line.level]
        let limit = Self.textWidth(level: line.level) * (capacity / 2 / (size * 1.36) - 1) / (size * 1.08)
        var pieces: [String] = [""]
        var width = 0.0
        for character in line.text {
            let advance = OfficeXML.displayWidth(String(character))
            if width + advance > limit {
                pieces.append("")
                width = 0
            }
            pieces[pieces.count - 1].append(character)
            width += advance
        }
        return pieces.enumerated().map { index, text in
            var piece = line
            piece.text = text
            if index > 0 {
                if line.marker == .bullet { piece.marker = .continuation }
                piece.notes = []
            }
            return piece
        }
    }

    private func paginate(_ lines: [Line]) -> [[Line]] {
        let capacity = Self.points(Self.bodyFrame.height)
        var pages: [[Line]] = []
        var page: [Line] = []
        var used = 0.0
        var ancestors: [Line] = []
        for line in lines {
            while let last = ancestors.last, last.level >= line.level { ancestors.removeLast() }
            let needed = height(line)
            if !page.isEmpty, used + needed > capacity {
                var carried: [Line] = []
                // Prefer breaking between top-level items when that still
                // leaves the page reasonably full.
                if line.level > 0,
                   let start = page.lastIndex(where: { $0.level == 0 && !$0.isRepeated }),
                   page[..<start].reduce(0, { $0 + height($1) }) > capacity * 0.5 {
                    carried = Array(page[start...])
                    page.removeSubrange(start...)
                }
                // A parent moves along with its first child.
                while let tail = page.last, !tail.isRepeated,
                      tail.level < (carried.first?.level ?? line.level) {
                    carried.insert(tail, at: 0)
                    page.removeLast()
                }
                let isOnlyAncestors = page.allSatisfy(\.isRepeated)
                if !isOnlyAncestors { pages.append(page) }
                let topLevel = carried.first?.level ?? line.level
                let repeated = ancestors.filter { $0.level < topLevel }.suffix(3).map { ancestor in
                    var copy = ancestor
                    copy.isRepeated = true
                    copy.text = (ancestor.text.count > 24 ? ancestor.text.prefix(24) + "…" : ancestor.text[...])
                        + "（續）"
                    return copy
                }
                page = repeated + carried
                used = page.reduce(0) { $0 + height($1) }
            }
            page.append(line)
            used += needed
            ancestors.append(line)
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }

    // MARK: Slide XML

    private static let namespaces =
        "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" "
        + "xmlns:r=\"\(OfficeXML.relationshipsNamespace)\" "
        + "xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    private static let emptyGroup =
        "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr>"
        + "<a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/>"
        + "<a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

    private func placeholder(_ id: Int, _ name: String, _ attributes: String,
                             frame: (x: Int, y: Int, width: Int, height: Int)? = nil,
                             bodyProperties: String = "<a:bodyPr/>", listStyle: String = "<a:lstStyle/>",
                             paragraphs: String) -> String {
        let transform = frame.map {
            "<a:xfrm><a:off x=\"\($0.x)\" y=\"\($0.y)\"/><a:ext cx=\"\($0.width)\" cy=\"\($0.height)\"/></a:xfrm>"
        } ?? ""
        return "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/>"
            + "</p:cNvSpPr><p:nvPr><p:ph \(attributes)/></p:nvPr></p:nvSpPr><p:spPr>\(transform)</p:spPr>"
            + "<p:txBody>\(bodyProperties)\(listStyle)\(paragraphs)</p:txBody></p:sp>"
    }

    private func textRun(_ text: String, attributes: String = "", children: String = "") -> String {
        "<a:r><a:rPr lang=\"zh-TW\" altLang=\"en-US\"\(attributes) dirty=\"0\">\(children)</a:rPr>"
            + "<a:t>\(OfficeXML.escape(text))</a:t></a:r>"
    }

    private func slideXML(_ slide: Slide, number: Int,
                          relationships: inout OfficeRelationships) -> String {
        // Long titles step down in size rather than spill out of the frame.
        let frame = slide.layout == .content ? Self.panelTitleFrame : Self.coverTitleFrame
        let sizes = slide.layout == .content ? [32.0, 28, 24, 20, 16, 12] : [54.0, 48, 40, 32, 24, 18]
        let width = Self.points(frame.width)
        let size = sizes.first { size in
            Double(Self.lineCount(slide.title, size: size, width: width)) * size * 1.36
                <= Self.points(frame.height)
        } ?? sizes[sizes.count - 1]
        let titleSize = size == sizes[0] ? "" : " sz=\"\(Int(size * 100))\""
        var shapes = placeholder(2, "標題 1", slide.layout == .title ? "type=\"ctrTitle\"" : "type=\"title\"",
                                 paragraphs: "<a:p>\(textRun(slide.title, attributes: titleSize))</a:p>")
        if let subtitle = slide.subtitle {
            shapes += placeholder(3, "副標題 2", "type=\"subTitle\" idx=\"1\"",
                                  paragraphs: "<a:p>\(textRun(subtitle))</a:p>")
        }
        if !slide.lines.isEmpty {
            var paragraphs = ""
            for line in slide.lines {
                var properties = line.level == 0 ? "" : " lvl=\"\(line.level)\""
                var bullet = ""
                if line.marker != .bullet {
                    let margin = line.marker == .plain ? 0 : Self.bulletIndent + Self.indentStep * line.level
                    properties += " marL=\"\(margin)\" indent=\"0\""
                    bullet = "<a:buNone/>"
                }
                var children = ""
                if line.isRepeated {
                    children = "<a:solidFill><a:schemeClr val=\"tx2\"/></a:solidFill>"
                } else if let target = line.href.flatMap(OfficeXML.linkTarget) {
                    let id = relationships.add("hyperlink", target: target, external: true)
                    children = "<a:hlinkClick r:id=\"\(id)\"/>"
                }
                paragraphs += "<a:p><a:pPr\(properties)>\(bullet)</a:pPr>"
                    + textRun(line.text, attributes: line.isStrong ? " b=\"1\"" : "", children: children)
                    + "</a:p>"
            }
            shapes += placeholder(3, "內容 2", "idx=\"1\"",
                                  bodyProperties: "<a:bodyPr><a:normAutofit/></a:bodyPr>",
                                  paragraphs: paragraphs)
        }
        if slide.layout == .content {
            shapes += placeholder(4, "投影片編號 3", "type=\"sldNum\" sz=\"quarter\" idx=\"12\"",
                                  paragraphs: Self.slideNumberField(number))
        }
        return OfficeXML.declaration + "<p:sld \(Self.namespaces)><p:cSld><p:spTree>\(Self.emptyGroup)"
            + "\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"
    }

    private static func slideNumberField(_ number: Int?) -> String {
        "<a:p><a:fld id=\"{6B1F7C52-3E0A-4C57-9A41-5D2E8F0B7A11}\" type=\"slidenum\">"
            + "<a:rPr lang=\"zh-TW\" altLang=\"en-US\"/><a:t>\(number.map(String.init) ?? "‹#›")</a:t></a:fld></a:p>"
    }

    private func notesXML(_ slide: Slide) -> String {
        let paragraphs = slide.notes
            .map { $0.isEmpty ? "<a:p/>" : "<a:p>\(textRun($0))</a:p>" }.joined()
        return OfficeXML.declaration + "<p:notes \(Self.namespaces)><p:cSld><p:spTree>\(Self.emptyGroup)"
            + slideImage()
            + placeholder(3, "備忘稿 2", "type=\"body\" idx=\"1\"", paragraphs: paragraphs)
            + "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>"
    }

    private func slideImage(properties: String = "<p:spPr/>") -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"投影片圖像 1\"/><p:cNvSpPr>"
            + "<a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr>"
            + "<p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr>\(properties)</p:sp>"
    }

    // MARK: Master, layouts, theme

    /// Theme slot of the text drawn on the accent colour.
    private var onAccentSlot: String { palette.onAccent == "FFFFFF" ? "bg1" : "tx1" }

    private static func solid(_ slot: String) -> String {
        "<a:solidFill><a:schemeClr val=\"\(slot)\"/></a:solidFill>"
    }

    private func masterXML() -> String {
        let levels = (0...8).map { level in
            "<a:lvl\(level + 1)pPr marL=\"\(Self.bulletIndent + Self.indentStep * level)\" "
                + "indent=\"-\(Self.bulletIndent)\" algn=\"l\"><a:lnSpc><a:spcPct val=\"100000\"/></a:lnSpc>"
                + "<a:spcBef><a:spcPts val=\"\(Int(Self.spaceBefore[level] * 100))\"/></a:spcBef>"
                + "<a:buClr><a:schemeClr val=\"\(palette.heading == palette.accent ? "accent1" : "tx2")\"/></a:buClr>"
                + "<a:buFont typeface=\"Arial\"/><a:buChar char=\"\(level % 2 == 0 ? "•" : "–")\"/>"
                + "<a:defRPr sz=\"\(Int(Self.fontSizes[level] * 100))\">\(Self.solid("tx1"))"
                + "<a:latin typeface=\"+mn-lt\"/><a:ea typeface=\"+mn-ea\"/><a:cs typeface=\"+mn-cs\"/>"
                + "</a:defRPr></a:lvl\(level + 1)pPr>"
        }.joined()
        let noInsets = "lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\""
        let prompts = ["按一下以編輯文字", "第二層", "第三層", "第四層", "第五層"].enumerated().map { level, text in
            "<a:p><a:pPr lvl=\"\(level)\"/>\(textRun(text))</a:p>"
        }.joined()
        let shapes = placeholder(2, "標題 1", "type=\"title\"", frame: Self.panelTitleFrame,
                                 bodyProperties: "<a:bodyPr vert=\"horz\" wrap=\"square\" \(noInsets) anchor=\"t\">"
                                    + "<a:normAutofit/></a:bodyPr>",
                                 paragraphs: "<a:p>\(textRun("按一下以編輯標題"))</a:p>")
            + placeholder(3, "內容 2", "type=\"body\" idx=\"1\"", frame: Self.bodyFrame,
                          bodyProperties: "<a:bodyPr vert=\"horz\" wrap=\"square\" \(noInsets) anchor=\"t\">"
                            + "<a:normAutofit/></a:bodyPr>",
                          paragraphs: prompts)
            + placeholder(4, "投影片編號 3", "type=\"sldNum\" sz=\"quarter\" idx=\"4\"",
                          frame: (x: 10_380_000, y: 6_300_000, width: 1_200_000, height: 260_000),
                          bodyProperties: "<a:bodyPr vert=\"horz\" wrap=\"square\" \(noInsets) anchor=\"ctr\"/>",
                          listStyle: "<a:lstStyle><a:lvl1pPr algn=\"r\"><a:defRPr sz=\"1100\">"
                            + "\(Self.solid("tx2"))</a:defRPr></a:lvl1pPr></a:lstStyle>",
                          paragraphs: Self.slideNumberField(nil))
        return OfficeXML.declaration + "<p:sldMaster \(Self.namespaces)><p:cSld><p:bg><p:bgPr>"
            + "\(Self.solid("bg1"))<a:effectLst/></p:bgPr></p:bg><p:spTree>\(Self.emptyGroup)\(shapes)"
            + "</p:spTree></p:cSld>\(Self.colorMap)<p:sldLayoutIdLst>"
            + (1...3).map { "<p:sldLayoutId id=\"\(2_147_483_648 + $0)\" r:id=\"rId\($0)\"/>" }.joined()
            + "</p:sldLayoutIdLst><p:txStyles><p:titleStyle><a:lvl1pPr algn=\"l\"><a:lnSpc>"
            + "<a:spcPct val=\"100000\"/></a:lnSpc><a:spcBef><a:spcPct val=\"0\"/></a:spcBef><a:buNone/>"
            + "<a:defRPr sz=\"3200\" b=\"1\">\(Self.solid("tx1"))<a:latin typeface=\"+mj-lt\"/>"
            + "<a:ea typeface=\"+mj-ea\"/><a:cs typeface=\"+mj-cs\"/></a:defRPr></a:lvl1pPr></p:titleStyle>"
            + "<p:bodyStyle>\(levels)</p:bodyStyle><p:otherStyle><a:defPPr><a:defRPr lang=\"zh-TW\"/></a:defPPr>"
            + "</p:otherStyle></p:txStyles></p:sldMaster>"
    }

    private static let colorMap = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" "
        + "accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" "
        + "accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"

    private func layoutXML(_ layout: Layout) -> String {
        func titleStyle(_ size: Int) -> String {
            "<a:lstStyle><a:lvl1pPr><a:defRPr sz=\"\(size)\">\(Self.solid(onAccentSlot))</a:defRPr>"
                + "</a:lvl1pPr></a:lstStyle>"
        }
        let titlePrompt = "<a:p>\(textRun("按一下以編輯標題"))</a:p>"
        let accentBackground = "<p:bg><p:bgPr>\(Self.solid("accent1"))<a:effectLst/></p:bgPr></p:bg>"
        let bottomAnchor = "<a:bodyPr anchor=\"b\"><a:normAutofit/></a:bodyPr>"
        let type: String, name: String, background: String, shapes: String
        switch layout {
        case .title:
            (type, name, background) = ("title", "標題投影片", accentBackground)
            shapes = placeholder(2, "標題 1", "type=\"ctrTitle\"", frame: Self.coverTitleFrame,
                                 bodyProperties: bottomAnchor, listStyle: titleStyle(5400),
                                 paragraphs: titlePrompt)
                + placeholder(3, "副標題 2", "type=\"subTitle\" idx=\"1\"",
                              frame: (x: Self.coverTitleFrame.x, y: 4_260_000,
                                      width: Self.coverTitleFrame.width, height: 900_000),
                              listStyle: "<a:lstStyle><a:lvl1pPr marL=\"0\" indent=\"0\"><a:buNone/>"
                                + "<a:defRPr sz=\"2200\">\(Self.solid(onAccentSlot))</a:defRPr></a:lvl1pPr></a:lstStyle>",
                              paragraphs: "<a:p>\(textRun("按一下以編輯副標題"))</a:p>")
        case .content:
            (type, name, background) = ("obj", "標題與內容", "")
            shapes = "<p:sp><p:nvSpPr><p:cNvPr id=\"5\" name=\"標題色塊\"/><p:cNvSpPr/>"
                + "<p:nvPr userDrawn=\"1\"/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/>"
                + "<a:ext cx=\"\(Self.panelWidth)\" cy=\"\(Self.slideHeight)\"/></a:xfrm>"
                + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>\(Self.solid("accent1"))<a:ln><a:noFill/></a:ln>"
                + "</p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang=\"zh-TW\"/></a:p></p:txBody></p:sp>"
                + placeholder(2, "標題 1", "type=\"title\"", listStyle: titleStyle(3200), paragraphs: titlePrompt)
                + placeholder(3, "內容 2", "idx=\"1\"",
                              paragraphs: "<a:p>\(textRun("按一下以編輯文字"))</a:p>")
                + placeholder(4, "投影片編號 3", "type=\"sldNum\" sz=\"quarter\" idx=\"12\"",
                              paragraphs: Self.slideNumberField(nil))
        case .heading:
            (type, name, background) = ("titleOnly", "僅標題", accentBackground)
            shapes = placeholder(2, "標題 1", "type=\"title\"", frame: Self.coverTitleFrame,
                                 bodyProperties: bottomAnchor, listStyle: titleStyle(5400),
                                 paragraphs: titlePrompt)
        }
        return OfficeXML.declaration + "<p:sldLayout \(Self.namespaces) type=\"\(type)\" preserve=\"1\">"
            + "<p:cSld name=\"\(name)\">\(background)<p:spTree>\(Self.emptyGroup)\(shapes)</p:spTree></p:cSld>"
            + "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>"
    }

    private func notesMasterXML() -> String {
        let imageProperties = "<p:spPr><a:xfrm><a:off x=\"685800\" y=\"1143000\"/>"
            + "<a:ext cx=\"5486400\" cy=\"3086100\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"
            + "<a:noFill/><a:ln w=\"12700\">\(Self.solid("bg2"))</a:ln></p:spPr>"
        return OfficeXML.declaration + "<p:notesMaster \(Self.namespaces)><p:cSld><p:bg><p:bgPr>"
            + "\(Self.solid("bg1"))<a:effectLst/></p:bgPr></p:bg><p:spTree>\(Self.emptyGroup)"
            + slideImage(properties: imageProperties)
            + placeholder(3, "備忘稿 2", "type=\"body\" sz=\"quarter\" idx=\"1\"",
                          frame: (x: 685_800, y: 4_400_550, width: 5_486_400, height: 3_600_450),
                          paragraphs: "<a:p>\(textRun("按一下以編輯備忘稿"))</a:p>")
            + "</p:spTree></p:cSld>\(Self.colorMap)<p:notesStyle><a:lvl1pPr><a:defRPr sz=\"1200\">"
            + "\(Self.solid("tx1"))<a:latin typeface=\"+mn-lt\"/><a:ea typeface=\"+mn-ea\"/>"
            + "<a:cs typeface=\"+mn-cs\"/></a:defRPr></a:lvl1pPr></p:notesStyle></p:notesMaster>"
    }

    private func themeXML() -> String {
        func color(_ slot: String, _ hex: String) -> String {
            "<a:\(slot)><a:srgbClr val=\"\(hex)\"/></a:\(slot)>"
        }
        let accents = palette.themeAccents.enumerated()
            .map { color("accent\($0.offset + 1)", $0.element) }.joined()
        let fonts = "<a:latin typeface=\"Arial\"/><a:ea typeface=\"\(OfficeXML.mainFont)\" "
            + "panose=\"020B0400000000000000\" pitchFamily=\"34\" charset=\"-120\"/><a:cs typeface=\"\"/>"
            + "<a:font script=\"Hant\" typeface=\"\(OfficeXML.windowsFont)\"/>"
        let placeholderFill = Self.solid("phClr")
        let line = "<a:ln w=\"9525\">\(placeholderFill)</a:ln>"
        let effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        func three(_ text: String) -> String { text + text + text }
        return OfficeXML.declaration
            + "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"MindBridge\">"
            + "<a:themeElements><a:clrScheme name=\"MindBridge\">"
            + color("dk1", OfficePalette.ink) + color("lt1", "FFFFFF")
            + color("dk2", OfficePalette.muted) + color("lt2", "E9EDF3") + accents
            + color("hlink", OfficePalette.link) + color("folHlink", OfficePalette.muted)
            + "</a:clrScheme><a:fontScheme name=\"MindBridge\"><a:majorFont>\(fonts)</a:majorFont>"
            + "<a:minorFont>\(fonts)</a:minorFont></a:fontScheme><a:fmtScheme name=\"MindBridge\">"
            + "<a:fillStyleLst>\(three(placeholderFill))</a:fillStyleLst><a:lnStyleLst>\(three(line))</a:lnStyleLst>"
            + "<a:effectStyleLst>\(three(effect))</a:effectStyleLst>"
            + "<a:bgFillStyleLst>\(three(placeholderFill))</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
    }
}
