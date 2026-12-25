import Foundation

/// Text / vector exporters. All are pure functions of the model.
///
/// - `markdown(sheet:)`: `# root` heading, then nested `-` list.
///   Notes become indented `>` blockquotes under their item and labels a
///   trailing `[標籤: a, b]` suffix; both are understood by
///   `Importer.markdown`, so Markdown round-trips titles, hierarchy,
///   notes and labels. Free topics are appended under a `## 自由主題`
///   heading. Collapsed branches are exported in full.
/// - `plainTextOutline(sheet:)`: root on the first line, descendants
///   indented two spaces per level (no list markers).
/// - `opml(workbook:)` / `opml(sheet:)`: OPML 2.0. Each sheet is a
///   top-level outline marked `mindbridgeSheet="true"` whose first child
///   is the root topic; notes use the standard `_note` attribute, labels
///   a `mindbridgeLabels` attribute, external links `url`.
///   `Importer.opml` reads this back (and plain third-party OPML).
/// - `svg(sheet:measurer:)`: standalone SVG drawn from `LayoutEngine`
///   frames/connectors — rounded rects, centred text, cubic Bézier
///   paths. Fill/text colours come from topic styles when present.
public enum Exporter {

    // MARK: Markdown

    public static func markdown(sheet: Sheet, includeNotes: Bool = true) -> String {
        var lines: [String] = ["# \(itemText(sheet.rootTopic))", ""]
        appendMarkdownChildren(sheet.rootTopic.children, depth: 0,
                               includeNotes: includeNotes, into: &lines)
        if includeNotes, let note = sheet.rootTopic.note, !note.plainText.isEmpty {
            lines.insert(contentsOf: noteLines(note.plainText, indent: ""),
                         at: 1)
        }
        if !sheet.freeTopics.isEmpty {
            lines.append("")
            lines.append("## 自由主題")
            lines.append("")
            for free in sheet.freeTopics {
                lines.append("- \(itemText(free))")
                if includeNotes, let note = free.note, !note.plainText.isEmpty {
                    lines.append(contentsOf: noteLines(note.plainText, indent: "  "))
                }
                appendMarkdownChildren(free.children, depth: 1,
                                       includeNotes: includeNotes, into: &lines)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// All sheets, separated by a horizontal rule.
    public static func markdown(workbook: Workbook, includeNotes: Bool = true) -> String {
        workbook.sheets
            .map { markdown(sheet: $0, includeNotes: includeNotes) }
            .joined(separator: "\n---\n\n")
    }

    private static func appendMarkdownChildren(_ topics: [Topic], depth: Int,
                                               includeNotes: Bool,
                                               into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        for topic in topics {
            lines.append("\(indent)- \(itemText(topic))")
            if includeNotes, let note = topic.note, !note.plainText.isEmpty {
                lines.append(contentsOf: noteLines(note.plainText, indent: indent + "  "))
            }
            appendMarkdownChildren(topic.children, depth: depth + 1,
                                   includeNotes: includeNotes, into: &lines)
        }
    }

    private static func itemText(_ topic: Topic) -> String {
        var text = singleLine(topic.title)
        if !topic.labels.isEmpty {
            text += " [標籤: \(topic.labels.map { singleLine($0.title) }.joined(separator: ", "))]"
        }
        return text
    }

    private static func noteLines(_ note: String, indent: String) -> [String] {
        note.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "\(indent)> \($0)" }
    }

    private static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Plain-text outline

    public static func plainTextOutline(sheet: Sheet) -> String {
        var lines: [String] = []
        appendOutline(sheet.rootTopic, depth: 0, into: &lines)
        for free in sheet.freeTopics {
            appendOutline(free, depth: 0, into: &lines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func appendOutline(_ topic: Topic, depth: Int,
                                      into lines: inout [String]) {
        lines.append(String(repeating: "  ", count: depth) + singleLine(topic.title))
        for child in topic.children {
            appendOutline(child, depth: depth + 1, into: &lines)
        }
    }

    // MARK: OPML

    public static func opml(workbook: Workbook) -> String {
        let title = workbook.sheets.first?.title ?? ""
        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<opml version=\"2.0\">",
            "  <head>",
            "    <title>\(xmlEscaped(title))</title>",
            "  </head>",
            "  <body>",
        ]
        for sheet in workbook.sheets {
            lines.append("    <outline text=\"\(xmlEscaped(sheet.title))\" "
                         + "mindbridgeSheet=\"true\">")
            appendOPMLOutline(sheet.rootTopic, depth: 3, into: &lines)
            for free in sheet.freeTopics {
                appendOPMLOutline(free, depth: 3, into: &lines)
            }
            lines.append("    </outline>")
        }
        lines.append("  </body>")
        lines.append("</opml>")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func opml(sheet: Sheet) -> String {
        opml(workbook: Workbook(sheets: [sheet]))
    }

    private static func appendOPMLOutline(_ topic: Topic, depth: Int,
                                          into lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        var attributes = "text=\"\(xmlEscaped(topic.title))\""
        if let note = topic.note, !note.plainText.isEmpty {
            attributes += " _note=\"\(xmlEscaped(note.plainText))\""
        }
        if !topic.labels.isEmpty {
            let labels = topic.labels.map(\.title).joined(separator: ",")
            attributes += " mindbridgeLabels=\"\(xmlEscaped(labels))\""
        }
        if let href = topic.href, !href.hasPrefix("xmind:#") {
            attributes += " url=\"\(xmlEscaped(href))\""
        }
        if topic.collapsed {
            attributes += " mindbridgeCollapsed=\"true\""
        }
        if topic.children.isEmpty {
            lines.append("\(indent)<outline \(attributes)/>")
        } else {
            lines.append("\(indent)<outline \(attributes)>")
            for child in topic.children {
                appendOPMLOutline(child, depth: depth + 1, into: &lines)
            }
            lines.append("\(indent)</outline>")
        }
    }

    // MARK: SVG

    public struct SVGOptions: Sendable {
        public var padding: Double
        public var backgroundColor: String
        public var defaultFillColor: String
        public var defaultTextColor: String
        public var connectorColor: String
        public var fontFamily: String
        public var fontSize: Double
        public init(padding: Double = 24,
                    backgroundColor: String = "#FFFFFF",
                    defaultFillColor: String = "#FFFFFF",
                    defaultTextColor: String = "#1F2430",
                    connectorColor: String = "#8A93A6",
                    fontFamily: String = "-apple-system, 'PingFang TC', sans-serif",
                    fontSize: Double = 14) {
            self.padding = padding
            self.backgroundColor = backgroundColor
            self.defaultFillColor = defaultFillColor
            self.defaultTextColor = defaultTextColor
            self.connectorColor = connectorColor
            self.fontFamily = fontFamily
            self.fontSize = fontSize
        }
    }

    public static func svg(sheet: Sheet,
                           measurer: any TopicMeasuring = EstimatedMeasurer(),
                           options: SVGOptions = SVGOptions()) -> String {
        let layout = LayoutEngine().layout(sheet: sheet, measurer: measurer)
        let bounds = layout.bounds
        let width = bounds.size.width + options.padding * 2
        let height = bounds.size.height + options.padding * 2
        let offsetX = options.padding - bounds.minX
        let offsetY = options.padding - bounds.minY
        func x(_ value: Double) -> String { number(value + offsetX) }
        func y(_ value: Double) -> String { number(value + offsetY) }

        var topicsById: [String: Topic] = [:]
        sheet.rootTopic.walk { topicsById[$0.id] = $0 }

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<svg xmlns=\"http://www.w3.org/2000/svg\" "
                + "width=\"\(number(width))\" height=\"\(number(height))\" "
                + "viewBox=\"0 0 \(number(width)) \(number(height))\">",
            "<title>\(xmlEscaped(sheet.title))</title>",
            "<rect x=\"0\" y=\"0\" width=\"\(number(width))\" "
                + "height=\"\(number(height))\" fill=\"\(xmlEscaped(options.backgroundColor))\"/>",
        ]
        // Connectors first so node rects paint over line ends.
        for connector in layout.connectors {
            lines.append(
                "<path d=\"M \(x(connector.start.x)) \(y(connector.start.y)) "
                + "C \(x(connector.control1.x)) \(y(connector.control1.y)), "
                + "\(x(connector.control2.x)) \(y(connector.control2.y)), "
                + "\(x(connector.end.x)) \(y(connector.end.y))\" "
                + "fill=\"none\" stroke=\"\(xmlEscaped(options.connectorColor))\" "
                + "stroke-width=\"1.5\"/>")
        }
        // Stable order: DFS from the root (frames is a dictionary).
        var orderedIds: [String] = []
        sheet.rootTopic.walk { if layout.frames[$0.id] != nil { orderedIds.append($0.id) } }
        for id in orderedIds {
            guard let frame = layout.frames[id], let topic = topicsById[id] else { continue }
            let fill = topic.style?.fillColor ?? options.defaultFillColor
            let textColor = topic.style?.textColor ?? options.defaultTextColor
            let fontSize = topic.style?.fontSize ?? options.fontSize
            let weight = (topic.style?.isBold ?? false) ? " font-weight=\"bold\"" : ""
            lines.append(
                "<rect x=\"\(x(frame.minX))\" y=\"\(y(frame.minY))\" "
                + "width=\"\(number(frame.size.width))\" "
                + "height=\"\(number(frame.size.height))\" rx=\"8\" "
                + "fill=\"\(xmlEscaped(fill))\" "
                + "stroke=\"\(xmlEscaped(options.connectorColor))\"/>")
            let titleLines = topic.title.split(separator: "\n",
                                               omittingEmptySubsequences: false)
            let lineHeight = fontSize * 1.3
            let firstBaseline = frame.center.y
                - lineHeight * Double(max(0, titleLines.count - 1)) / 2
                + fontSize * 0.35
            var tspans = ""
            for (index, line) in titleLines.enumerated() {
                let dy = index == 0 ? "0" : number(lineHeight)
                tspans += "<tspan x=\"\(x(frame.center.x))\" dy=\"\(dy)\">"
                    + "\(xmlEscaped(String(line)))</tspan>"
            }
            lines.append(
                "<text x=\"\(x(frame.center.x))\" y=\"\(y(firstBaseline))\" "
                + "text-anchor=\"middle\" "
                + "font-family=\"\(xmlEscaped(options.fontFamily))\" "
                + "font-size=\"\(number(fontSize))\"\(weight) "
                + "fill=\"\(xmlEscaped(textColor))\">\(tspans)</text>")
        }
        lines.append("</svg>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func number(_ value: Double) -> String {
        if value == value.rounded() && abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(format: "%.2f", value)
    }
}

/// XML text/attribute escaping shared by the exporters.
func xmlEscaped(_ text: String) -> String {
    var out = ""
    out.reserveCapacity(text.count)
    for character in text {
        switch character {
        case "&": out += "&amp;"
        case "<": out += "&lt;"
        case ">": out += "&gt;"
        case "\"": out += "&quot;"
        case "'": out += "&apos;"
        // Character references survive XML attribute-value normalisation,
        // which would otherwise turn newlines/tabs into spaces.
        case "\n": out += "&#10;"
        case "\r": out += "&#13;"
        case "\t": out += "&#9;"
        default: out.append(character)
        }
    }
    return out
}
