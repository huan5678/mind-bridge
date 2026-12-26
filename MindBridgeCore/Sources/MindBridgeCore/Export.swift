import Foundation

/// Text / vector exporters. All are pure functions of the model.
///
/// - `markdown(sheet:)`: `# root` heading, then nested `-` list, free
///   topics under a `## 自由主題` heading. Links are Markdown links (to
///   another topic: through an `<a id>` in front of it), notes indented
///   `>` quotes, finished and open tasks `[x]` / `[ ]`; labels and the
///   other task fields follow the title as `[標籤: a, b]` and
///   `[任務: 進度 60%, 負責人 甲]`. `Importer.markdown` understands all of
///   it. Attachments and images have no place in a text file.
/// - `plainTextOutline(sheet:)`: root on the first line, descendants
///   indented one tab per level, as other mind-map apps read it.
/// - `opml(workbook:)` / `opml(sheet:)`: OPML 2.0. Each sheet is a
///   top-level outline marked `mindbridgeSheet="true"` whose first child
///   is the root topic; notes use the standard `_note` attribute, labels
///   a `mindbridgeLabels` attribute, external links `url`.
///   `Importer.opml` reads this back (and plain third-party OPML).
/// - `svg(sheet:measurer:)`: a simplified drawing of titles, lines and
///   boundaries for use without a screen. The app converts the real
///   drawing instead (`SVGConverter`).
/// Collapsed branches are exported in full, except in the SVG.
public enum Exporter {

    // MARK: Markdown

    public static func markdown(sheet: Sheet, includeNotes: Bool = true) -> String {
        var titles: [String: String] = [:], linked: Set<String> = []
        sheet.rootTopic.walk { topic in
            titles[topic.id] = OfficeXML.singleLine(OfficeXML.title(of: topic))
            if let link = topic.topicLink { linked.insert(link.targetTopicId) }
        }
        var lines: [String] = []
        func append(_ topic: Topic, depth: Int?) {
            let indent = String(repeating: "  ", count: depth ?? 0)
            lines.append(indent + (depth == nil ? "# " : "- ")
                         + markdownItem(topic, isHeading: depth == nil, linked: linked, titles: titles))
            if includeNotes, let note = topic.note.map({ OfficeXML.clean($0.plainText).trimmingCharacters(in: .newlines) }), !note.isEmpty {
                // Inside a list item, a quote is indented like its text.
                let quote = indent + (depth == nil ? ">" : "  >")
                lines += note.components(separatedBy: "\n")
                    .map { $0.isEmpty ? quote : "\(quote) \(markdownEscaped($0))" }
            }
            if depth == nil { lines.append("") }
            for child in topic.children { append(child, depth: depth.map { $0 + 1 } ?? 0) }
        }
        append(sheet.rootTopic, depth: nil)
        if !sheet.freeTopics.isEmpty {
            lines += ["", "## 自由主題", ""]
            for free in sheet.freeTopics { append(free, depth: 0) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// All sheets, separated by a horizontal rule.
    public static func markdown(workbook: Workbook, includeNotes: Bool = true) -> String {
        workbook.sheets
            .map { markdown(sheet: $0, includeNotes: includeNotes) }
            .joined(separator: "\n---\n\n")
    }

    private static func markdownItem(_ topic: Topic, isHeading: Bool, linked: Set<String>,
                                     titles: [String: String]) -> String {
        func anchor(_ id: String) -> String {
            id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "-", options: .regularExpression)
        }
        let title = OfficeXML.title(of: topic)
        // Only the start of a title could be taken for a block of its own.
        var text = markdownEscaped(title)
            .replacingOccurrences(of: "^(?=[-+](\\s|$)|-[- ]*$|#{1,6}(\\s|$)|>)|(?<=^[0-9]{1,9})(?=[.)](\\s|$))|(?<=\\s)(?=#+$)",
                                  with: "\\\\", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: "<br>")
        if let link = topic.topicLink {
            if titles[link.targetTopicId] != nil { text = "[\(text)](#\(anchor(link.targetTopicId)))" }
        } else if let href = topic.href?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !href.isEmpty, !href.hasPrefix("xap:") {
            text = "[\(text)](\(markdownDestination(href)))"
        }
        if linked.contains(topic.id) { text = "<a id=\"\(anchor(topic.id))\"></a>" + text }

        let info = topic.taskInfo
        // A heading cannot have a checkbox.
        let isDone = info.progress.map { $0 == 100 } ?? info.status.map { $0 == .done }
        if !isHeading, let isDone { text = (isDone ? "[x] " : "[ ] ") + text }
        let fields = [
            info.priority.map { "優先級 \($0)" },
            info.progress.flatMap { isHeading || (1...99).contains($0) ? "進度 \($0)%" : nil },
            info.startDate.map { "開始 " + CalendarDay($0).iso },
            info.dueDate.map { "截止 " + CalendarDay($0).iso },
            info.assignee.map { "負責人 " + $0 },
            info.isMilestone ? "里程碑" : nil,
        ].compactMap { $0 } + predecessors(of: topic, titles: titles).map { "前置任務 " + $0 }
        for (name, values) in [("標籤", topic.labels.map(\.title)), ("任務", fields)] where !values.isEmpty {
            // A comma of a value's own must not end it.
            text += " [\(name): " + values.map {
                markdownEscaped(OfficeXML.singleLine($0)).replacingOccurrences(of: ",", with: "&#44;")
            }.joined(separator: ", ") + "]"
        }
        return text
    }

    /// Text that Markdown shows as it stands.
    private static func markdownEscaped(_ text: String) -> String {
        text.replacingOccurrences(
            of: "[\\\\`*~\\[\\]]|(?<![\\p{L}\\p{N}])_|_(?![\\p{L}\\p{N}])|<(?=[A-Za-z/!?])|&(?=#?\\w+;)",
            with: "\\\\$0", options: .regularExpression)
    }

    private static func markdownDestination(_ href: String) -> String {
        guard href.rangeOfCharacter(from: CharacterSet(charactersIn: " ()<>\\\n")) != nil else { return href }
        return "<" + href.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E") + ">"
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
        lines.append(String(repeating: "\t", count: depth) + singleLine(topic.title))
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
}

/// Text for an XML element or attribute, without the characters that
/// XML 1.0 forbids: one of them makes the whole file unreadable.
public func xmlEscaped(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x26: out += "&amp;".unicodeScalars
        case 0x3C: out += "&lt;".unicodeScalars
        case 0x3E: out += "&gt;".unicodeScalars
        case 0x22: out += "&quot;".unicodeScalars
        case 0x27: out += "&apos;".unicodeScalars
        // As references they survive in attributes, where a parser would
        // turn them into spaces.
        case 0x09, 0x0A, 0x0D: out += "&#\(scalar.value);".unicodeScalars
        case 0..<0x20, 0xFFFE, 0xFFFF: break
        default: out.append(scalar)
        }
    }
    return String(out)
}
