import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum ImportError: Error, Equatable {
    case invalidOPML(String)
    case emptyDocument
}

/// Tolerant text importers (pure functions of the input string).
///
/// Markdown rules:
/// - `#`…`######` headings nest by level (first `#` is normally the root);
/// - `-`/`*`/`+`/numbered list items nest by indentation under the
///   current heading;
/// - `- [x]` / `- [ ]` checkboxes become task progress 100 / 0;
/// - a table becomes one topic per row, named by its first cell, with the
///   other cells as `欄名：內容` below it;
/// - `> …` blockquotes and stray paragraph lines attach as the previous
///   topic's note;
/// - the first link of a title becomes the topic's link; bold, code and
///   other inline marks are removed, `<br>` is a line break;
/// - trailing `[標籤: a, b]` and `[任務: …]`, the forms
///   `Exporter.markdown` writes, become labels and task fields;
/// - if the document has several top-level items they are wrapped in a
///   synthetic root titled `sheetTitle ?? "匯入文件"`.
/// Blank lines, rules and code fences are skipped, so hand-written
/// outlines import without strict formatting.
///
/// OPML rules: nested `<outline text="…">` elements become the topic
/// tree (`_note` → note, `url` → hyperlink, `mindbridgeLabels` → labels,
/// `mindbridgeCollapsed` → collapsed). Files written by
/// `Exporter.opml` (top outlines marked `mindbridgeSheet="true"`)
/// restore every sheet; a plain OPML file with one top outline becomes
/// one sheet rooted at that outline, and several top outlines are
/// wrapped under a synthetic root.
public enum Importer {

    // MARK: Markdown

    public static func markdown(_ text: String,
                                sheetTitle: String? = nil) -> Sheet {
        let builder = TopicTreeBuilder()
        var headingDepth = -1          // depth of the most recent heading
        var inCodeFence = false
        /// List items rank below every heading.
        let listDepth = 10

        let lines = OfficeXML.clean(text).replacingOccurrences(of: "\u{FEFF}", with: "")
            .components(separatedBy: "\n")
        var tableHeader: [String]?
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCodeFence.toggle(); continue }
            if inCodeFence {
                if !trimmed.isEmpty { builder.appendNote(trimmed) }
                continue
            }
            // Table
            if let header = tableHeader {
                if isTableRule(trimmed) { continue }
                if trimmed.contains("|") {
                    let indent = line.prefix(while: { $0 == " " }).count
                    builder.addRow(tableCells(trimmed), header: header, depth: listDepth + (indent + 1) / 2)
                    continue
                }
                tableHeader = nil
            } else if trimmed.contains("|"), index + 1 < lines.count, isTableRule(lines[index + 1]) {
                tableHeader = tableCells(trimmed)
                continue
            }
            if trimmed.isEmpty || trimmed.range(of: "^([-*_])( *\\1){2,}$", options: .regularExpression) != nil {
                continue
            }
            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if hashes <= 6, rest.hasPrefix(" ") || rest.isEmpty {
                    let title = rest.replacingOccurrences(of: "\\s#+$", with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty {
                        headingDepth = hashes - 1
                        builder.add(title: title, depth: headingDepth)
                        continue
                    }
                }
            }
            // Blockquote -> note on the previous topic, spacing included
            if trimmed.hasPrefix(">"), let mark = rawLine.firstIndex(of: ">") {
                let quote = rawLine[rawLine.index(after: mark)...]
                builder.appendNote(MarkdownInline(String(quote.hasPrefix(" ") ? quote.dropFirst() : quote)).note)
                continue
            }
            // List item
            if let item = parseListItem(line) {
                builder.add(title: item.title, depth: listDepth + item.indentLevel,
                            checkbox: item.checkbox)
                continue
            }
            // Stray paragraph: first one becomes the root, later ones
            // become notes on the previous topic.
            if builder.isEmpty {
                headingDepth = 0
                builder.add(title: trimmed, depth: 0)
            } else {
                builder.appendNote(MarkdownInline(trimmed).note)
            }
        }

        let root = builder.makeRoot(fallbackTitle: sheetTitle ?? "匯入文件")
        return Sheet(title: sheetTitle ?? root.title, rootTopic: root)
    }

    /// The line between the header and the rows of a table: `| --- | :-: |`.
    private static func isTableRule(_ line: String) -> Bool {
        line.contains("|") && line.contains("-") && line.range(of: "^\\s*\\|?(\\s*:?-+:?\\s*\\|)*\\s*(:?-+:?)?\\s*$",
                                         options: .regularExpression) != nil
    }

    private static func tableCells(_ line: String) -> [String] {
        var cells = line.replacingOccurrences(of: "\\|", with: "&#124;").components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if cells.first == "" { cells.removeFirst() }
        if cells.last == "" { cells.removeLast() }
        return cells
    }

    private struct ListItem {
        var indentLevel: Int
        var title: String
        var checkbox: Bool?   // true = [x], false = [ ]
    }

    private static func parseListItem(_ line: String) -> ListItem? {
        let indent = line.prefix(while: { $0 == " " }).count
        var rest = line.dropFirst(indent)
        // -, *, + markers (require a following space so "-foo" is text)
        if let first = rest.first, "-*+".contains(first) {
            let after = rest.dropFirst()
            guard after.hasPrefix(" ") else { return nil }
            rest = after.drop(while: { $0 == " " })
        } else {
            // Numbered: 1. / 1) …
            let digits = rest.prefix(while: { $0.isNumber })
            guard !digits.isEmpty else { return nil }
            let afterDigits = rest.dropFirst(digits.count)
            guard let punctuation = afterDigits.first,
                  punctuation == "." || punctuation == ")" else { return nil }
            let after = afterDigits.dropFirst()
            guard after.hasPrefix(" ") else { return nil }
            rest = after.drop(while: { $0 == " " })
        }
        var title = String(rest).trimmingCharacters(in: .whitespaces)
        var checkbox: Bool?
        if title.hasPrefix("[x] ") || title.hasPrefix("[X] ") {
            checkbox = true
            title = String(title.dropFirst(4))
        } else if title.hasPrefix("[ ] ") {
            checkbox = false
            title = String(title.dropFirst(4))
        }
        guard !title.isEmpty else { return nil }
        // Two spaces per level; odd indents round to the nearest level.
        return ListItem(indentLevel: (indent + 1) / 2,
                        title: title, checkbox: checkbox)
    }

    // MARK: OPML

    public static func opml(_ text: String) throws -> Workbook {
        let delegate = OPMLDelegate()
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = delegate
        guard parser.parse() else {
            let message = parser.parserError.map { "\($0)" } ?? "parse failed"
            throw ImportError.invalidOPML(message)
        }
        guard !delegate.topOutlines.isEmpty else {
            throw ImportError.emptyDocument
        }

        let sheetOutlines = delegate.topOutlines.filter { $0.isSheet }
        if sheetOutlines.count == delegate.topOutlines.count {
            // Our own export format: restore every sheet.
            let sheets = sheetOutlines.map { outline -> Sheet in
                let root: Topic
                if let first = outline.children.first {
                    var rootTopic = first.makeTopic()
                    // Free topics were exported as extra top outlines.
                    rootTopic.detachedChildren = outline.children.dropFirst()
                        .map { $0.makeTopic() }
                    root = rootTopic
                } else {
                    root = Topic(title: outline.text)
                }
                return Sheet(title: outline.text, rootTopic: root)
            }
            return Workbook(sheets: sheets)
        }
        if delegate.topOutlines.count == 1 {
            let root = delegate.topOutlines[0].makeTopic()
            let title = delegate.headTitle?.isEmpty == false
                ? delegate.headTitle! : root.title
            return Workbook(sheets: [Sheet(title: title, rootTopic: root)])
        }
        let root = Topic(
            title: delegate.headTitle?.isEmpty == false
                ? delegate.headTitle! : "匯入文件",
            children: delegate.topOutlines.map { $0.makeTopic() })
        return Workbook(sheets: [Sheet(title: root.title, rootTopic: root)])
    }

    /// Convenience: first sheet of `opml(_:)`.
    public static func opmlSheet(_ text: String) throws -> Sheet {
        let workbook = try opml(text)
        guard let sheet = workbook.sheets.first else {
            throw ImportError.emptyDocument
        }
        return sheet
    }
}

// MARK: - Markdown inline text

/// One line of Markdown as plain text and what was marked up in it.
private struct MarkdownInline {
    private(set) var text = ""
    /// The text with the address after every link.
    private(set) var note = ""
    private(set) var href: String?
    /// `<a id="…">`: where links within the document lead.
    private(set) var anchors: [String] = []

    init(_ markdown: String) {
        guard let parsed = try? AttributedString(
            markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            text = markdown
            note = markdown
            return
        }
        for run in parsed.runs {
            var part = String(parsed[run.range].characters)
            if run.inlinePresentationIntent?.contains(.inlineHTML) == true {
                if let id = part.range(of: "(?<=<a (id|name)=\")[^\"]+", options: .regularExpression) {
                    anchors.append(String(part[id]))
                }
                part = part.replacingOccurrences(of: "<br */?>", with: "\n",
                                                 options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            }
            text += part
            note += part
            guard let link = run.link else { continue }
            // URL escapes 路徑; keep the address as it was written.
            let address = link.absoluteString, readable = address.removingPercentEncoding ?? address
            let written = !markdown.contains(address) && markdown.contains(readable) ? readable : address
            if !written.hasSuffix(part) { note += "（\(written)）" }
            // An address in the middle of a title is part of the title.
            let isBare = !markdown.contains("](") && !markdown.contains("<\(part)>")
            if !isBare || part == markdown { href = href ?? written }
        }
    }
}

// MARK: - Markdown tree builder

/// Mutable builder so value-type Topics can be assembled from a flat
/// (depth, title) stream. A virtual root collects top-level items;
/// `makeRoot` unwraps it when there is exactly one.
private final class TopicTreeBuilder {
    final class Node {
        let id = Topic.makeId()
        var title: String
        var href: String?
        var labels: [String] = []
        var noteLines: [String] = []
        var task = TaskInfo()
        var children: [Node] = []
        init(title: String) { self.title = title }
    }

    private let virtualRoot = Node(title: "")
    private var stack: [(depth: Int, node: Node)] = []
    private var lastNode: Node?
    private var anchors: [String: Node] = [:]
    var isEmpty: Bool { lastNode == nil }

    /// Goes below the closest earlier item of a smaller depth.
    func add(title rawTitle: String, depth: Int, checkbox: Bool? = nil) {
        let node = Node(title: rawTitle)
        node.task.progress = checkbox.map { $0 ? 100 : 0 }
        // Trailing [標籤: a, b] and [任務: …] written by Exporter.markdown.
        while let range = node.title.range(of: "(^|\\s)\\[(標籤|任務):(\\\\.|[^\\]\\\\])*\\]$", options: .regularExpression) {
            let suffix = node.title[range].trimmingCharacters(in: .whitespaces).dropFirst(4).dropLast()
            let values = suffix.split(separator: ",")
                .map { MarkdownInline($0.trimmingCharacters(in: .whitespaces)).text }.filter { !$0.isEmpty }
            if node.title[range].contains("[標籤:") {
                node.labels = values
            } else {
                values.forEach { Self.read(field: $0, into: &node.task) }
            }
            node.title = String(node.title[..<range.lowerBound])
        }
        let title = MarkdownInline(node.title)
        node.title = title.text.trimmingCharacters(in: .whitespaces)
        node.href = title.href
        for anchor in title.anchors { anchors[anchor] = node }

        while let top = stack.last, top.depth >= depth { stack.removeLast() }
        (stack.last?.node ?? virtualRoot).children.append(node)
        stack.append((depth: depth, node: node))
        lastNode = node
    }

    func addRow(_ cells: [String], header: [String], depth: Int) {
        guard let name = cells.firstIndex(where: { !$0.isEmpty }) else { return }
        add(title: cells[name], depth: depth)
        let row = lastNode
        for (index, cell) in cells.enumerated() where !cell.isEmpty && index != name {
            let column = index < header.count ? header[index] : ""
            add(title: column.isEmpty ? cell : "\(column)：\(cell)", depth: depth + 1)
        }
        lastNode = row
    }

    private static func read(field: String, into task: inout TaskInfo) {
        let parts = field.split(separator: " ", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        func day() -> Date? {
            let numbers = value.split(separator: "-").compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
            return Calendar(identifier: .gregorian).date(
                from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
        }
        switch parts[0] {
        case "優先級": task.priority = Int(value).flatMap { TaskInfo.priorityRange.contains($0) ? $0 : nil }
        case "進度": task.progress = Int(value.dropLast()).map { min(100, max(0, $0)) }
        case "開始": task.startDate = day()
        case "截止": task.dueDate = day()
        case "負責人": task.assignee = value
        case "里程碑": task.isMilestone = true
        default: break
        }
    }

    func appendNote(_ line: String) {
        guard let lastNode, !line.isEmpty || !lastNode.noteLines.isEmpty else { return }
        lastNode.noteLines.append(line)
    }

    func makeRoot(fallbackTitle: String) -> Topic {
        if virtualRoot.children.count == 1 {
            return makeTopic(virtualRoot.children[0])
        }
        let root = Node(title: fallbackTitle)
        root.children = virtualRoot.children
        return makeTopic(root)
    }

    private func makeTopic(_ node: Node) -> Topic {
        // A link within the document that leads to no topic is useless.
        let href = node.href.flatMap { href in
            href.hasPrefix("#") ? anchors[String(href.dropFirst())].map { "xmind:#\($0.id)" } : href
        }
        let note = node.noteLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
        var topic = Topic(
            id: node.id,
            title: node.title,
            children: node.children.map(makeTopic),
            labels: node.labels.map { Label(title: $0) },
            note: note.isEmpty ? nil : Note(plainText: note),
            href: href)
        if !node.task.isEmpty { topic.taskInfo = node.task }
        return topic
    }
}

// MARK: - OPML parsing

private final class OPMLOutline {
    var text: String = ""
    var note: String?
    var url: String?
    var labels: [String] = []
    var collapsed = false
    var isSheet = false
    var children: [OPMLOutline] = []

    func makeTopic() -> Topic {
        Topic(title: text,
              children: children.map { $0.makeTopic() },
              labels: labels.map { Label(title: $0) },
              note: note.map { Note(plainText: $0) },
              href: url,
              collapsed: collapsed)
    }
}

private final class OPMLDelegate: NSObject, XMLParserDelegate {
    var topOutlines: [OPMLOutline] = []
    var headTitle: String?
    private var stack: [OPMLOutline] = []
    private var inHead = false
    private var capturingTitle = false
    private var titleBuffer = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName.lowercased() {
        case "head":
            inHead = true
        case "title" where inHead:
            capturingTitle = true
            titleBuffer = ""
        case "outline":
            let outline = OPMLOutline()
            outline.text = attributeDict["text"] ?? attributeDict["title"] ?? ""
            outline.note = attributeDict["_note"] ?? attributeDict["note"]
            outline.url = attributeDict["url"] ?? attributeDict["href"]
            if let labels = attributeDict["mindbridgeLabels"] {
                outline.labels = labels.split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
            outline.collapsed = attributeDict["mindbridgeCollapsed"] == "true"
            outline.isSheet = attributeDict["mindbridgeSheet"] == "true"
            if let parent = stack.last {
                parent.children.append(outline)
            } else {
                topOutlines.append(outline)
            }
            stack.append(outline)
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturingTitle { titleBuffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName.lowercased() {
        case "head":
            inHead = false
        case "title" where capturingTitle:
            headTitle = titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            capturingTitle = false
        case "outline":
            if !stack.isEmpty { stack.removeLast() }
        default:
            break
        }
    }
}
