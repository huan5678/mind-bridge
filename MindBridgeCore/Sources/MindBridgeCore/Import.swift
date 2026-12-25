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
/// - `-`/`*`/`+`/numbered list items nest by indentation (2 spaces or one
///   tab per level) under the current heading;
/// - `- [x]` / `- [ ]` checkboxes become task progress 100 / 0;
/// - `> …` blockquotes and stray paragraph lines attach as the previous
///   topic's note; a trailing `[標籤: a, b]` suffix becomes labels
///   (the form `Exporter.markdown` writes);
/// - if the document has several top-level items they are wrapped in a
///   synthetic root titled `sheetTitle ?? "匯入文件"`.
/// Depth jumps are clamped, blank lines and code fences are skipped, so
/// hand-written outlines import without strict formatting.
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

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "\t", with: "  ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCodeFence.toggle(); continue }
            if trimmed.isEmpty { continue }
            if inCodeFence {
                builder.appendNote(trimmed)
                continue
            }
            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if hashes <= 6, rest.hasPrefix(" ") || rest.isEmpty {
                    let title = rest.trimmingCharacters(in: .whitespaces)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    if !title.isEmpty {
                        headingDepth = hashes - 1
                        builder.add(title: title, depth: headingDepth)
                        continue
                    }
                }
            }
            // Blockquote -> note on the previous topic
            if trimmed.hasPrefix(">") {
                let note = trimmed.dropFirst()
                    .trimmingCharacters(in: .whitespaces)
                builder.appendNote(note)
                continue
            }
            // List item
            if let item = parseListItem(line) {
                let depth = headingDepth + 1 + item.indentLevel
                builder.add(title: item.title, depth: depth,
                            checkbox: item.checkbox)
                continue
            }
            // Stray paragraph: first one becomes the root, later ones
            // become notes on the previous topic.
            if builder.isEmpty {
                headingDepth = 0
                builder.add(title: trimmed, depth: 0)
            } else {
                builder.appendNote(trimmed)
            }
        }

        let root = builder.makeRoot(fallbackTitle: sheetTitle ?? "匯入文件")
        return Sheet(title: sheetTitle ?? root.title, rootTopic: root)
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

// MARK: - Markdown tree builder

/// Mutable builder so value-type Topics can be assembled from a flat
/// (depth, title) stream. A virtual root at depth -1 collects top-level
/// items; `makeRoot` unwraps it when there is exactly one.
private final class TopicTreeBuilder {
    final class Node {
        var title: String
        var labels: [String] = []
        var noteLines: [String] = []
        var checkbox: Bool?
        var children: [Node] = []
        init(title: String) { self.title = title }
    }

    private let virtualRoot = Node(title: "")
    private var stack: [(depth: Int, node: Node)] = []
    private var lastNode: Node?
    var isEmpty: Bool { lastNode == nil }

    func add(title rawTitle: String, depth rawDepth: Int, checkbox: Bool? = nil) {
        var title = rawTitle
        var labels: [String] = []
        // Trailing [標籤: a, b] suffix written by Exporter.markdown.
        if title.hasSuffix("]"), let open = title.range(of: "[標籤:") {
            let inside = title[open.upperBound..<title.index(before: title.endIndex)]
            labels = inside.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            title = String(title[..<open.lowerBound])
                .trimmingCharacters(in: .whitespaces)
        }
        let node = Node(title: title)
        node.labels = labels
        node.checkbox = checkbox
        // Clamp depth jumps: at most one level deeper than the previous.
        let maxDepth = (stack.last?.depth ?? -1) + 1
        let depth = max(0, min(rawDepth, maxDepth))
        while let top = stack.last, top.depth >= depth { stack.removeLast() }
        let parent = stack.last?.node ?? virtualRoot
        parent.children.append(node)
        stack.append((depth: depth, node: node))
        lastNode = node
    }

    func appendNote(_ line: String) {
        guard let lastNode, !line.isEmpty else { return }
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
        var topic = Topic(
            title: node.title,
            children: node.children.map(makeTopic),
            labels: node.labels.map { Label(title: $0) },
            note: node.noteLines.isEmpty
                ? nil : Note(plainText: node.noteLines.joined(separator: "\n")))
        if let checkbox = node.checkbox {
            topic.taskInfo = TaskInfo(progress: checkbox ? 100 : 0)
        }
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
