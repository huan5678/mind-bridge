import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Legacy XMind 3–8 format: content.xml inside the ZIP package, with the
/// looks in styles.xml and files in attachments/.
/// Parsed into a generic element tree first, then converted to the model,
/// which keeps namespace quirks (svg:, xlink:) manageable. The result has
/// the shape Xmind itself converts such files to.
public enum XMindXMLParser {
    /// `entries`: the rest of the package. Attachments move to resources/;
    /// revisions, thumbnails and the other legacy files are left behind.
    public static func parse(contentXML: Data, entries: [String: Data] = [:]) throws -> Workbook {
        let content = try XMLTreeParser.parse(contentXML)
        /// A damaged side file costs its styles or markers, not the map.
        func tree(_ name: String) -> XMLElement? {
            entries[name].flatMap { try? XMLTreeParser.parse($0) }
        }
        let converter = LegacyConverter(
            styles: LegacyStyles([content, tree("styles.xml")].compactMap { $0 }),
            markerGroups: LegacyConverter.markerGroups(tree("markers/markerSheet.xml")))
        let sheets = try content.children(named: "sheet").map(converter.sheet)
        guard !sheets.isEmpty else {
            throw XMindParseError.malformedContent("content.xml has no sheet")
        }
        var workbook = Workbook(sheets: sheets, sourceFormat: .legacyXML)
        for folder in ["resources/", "markers/", "attachments/"] {
            for (name, data) in entries
            where name.hasPrefix(folder) && name != "markers/markerSheet.xml" {
                workbook.extraEntries["resources/" + name.dropFirst(folder.count)] = data
            }
        }
        return workbook
    }
}

/// Styles are defined once per workbook and referenced by style-id.
private struct LegacyStyles {
    private var properties: [String: [String: JSONValue]] = [:]
    private var themes: [String: [String: JSONValue]] = [:]

    /// Searches styles.xml and, for older files, content.xml.
    init(_ trees: [XMLElement]) {
        let elements = trees.flatMap { $0.descendants(named: "style") }
        for element in elements {
            guard let id = element.attributes["id"] else { continue }
            var values: [String: JSONValue] = [:]
            for child in element.children {
                // "$system$" stands for the default font.
                for (key, value) in child.attributes where value != "$system$" {
                    values[key] = .string(value)
                }
            }
            properties[id] = values
        }
        for element in elements where element.attributes["type"] == "theme" {
            guard let id = element.attributes["id"] else { continue }
            var theme: [String: JSONValue] = [:]
            for entry in element.descendants(named: "default-style") {
                guard let family = entry.attributes["style-family"] else { continue }
                theme[family] = style(entry)
            }
            themes[id] = theme
        }
    }

    func properties(_ element: XMLElement) -> [String: JSONValue]? {
        element.attributes["style-id"].flatMap { properties[$0] }
    }

    func style(_ element: XMLElement) -> JSONValue? {
        properties(element).map {
            .object(["id": .string(Topic.makeId()), "properties": .object($0)])
        }
    }

    /// The sheet's own style (its background) goes over the theme's: only
    /// there do both apps let a new theme replace it.
    func theme(_ sheet: XMLElement) -> JSONValue? {
        var theme = sheet.attributes["theme"].flatMap { themes[$0] } ?? [:]
        if let own = properties(sheet) {
            let map = theme["map"]?["properties"]?.objectValue ?? [:]
            theme["map"] = .object(["id": .string(Topic.makeId()),
                                    "properties": .object(map.merging(own) { $1 })])
        }
        return theme.isEmpty ? nil : .object(theme)
    }
}

private struct LegacyConverter {
    let styles: LegacyStyles
    /// Markers the user added, for `customMarkerGroups`.
    let markerGroups: [JSONValue]

    static func markerGroups(_ markerSheet: XMLElement?) -> [JSONValue] {
        (markerSheet?.children(named: "marker-group") ?? []).map { group in
            let markers: [JSONValue] = group.children(named: "marker").compactMap { marker in
                guard let id = marker.attributes["id"],
                      let file = marker.attributes["resource"] else { return nil }
                return .object(["id": .string(id),
                                "name": .string(marker.attributes["name"] ?? id),
                                "resource": .string("xap:resources/" + file)])
            }
            return .object(["id": .string(group.attributes["id"] ?? Topic.makeId()),
                            "markers": .array(markers)])
        }
    }

    func sheet(_ element: XMLElement) throws -> Sheet {
        guard let rootElement = element.child("topic") else {
            throw XMindParseError.malformedContent("sheet has no root topic")
        }
        return Sheet(
            id: element.attributes["id"] ?? Topic.makeId(),
            title: element.child("title")?.text ?? "",
            rootTopic: topic(rootElement),
            relationships: element.items("relationships", "relationship")
                .compactMap(relationship),
            theme: styles.theme(element),
            rawFields: markerGroups.isEmpty ? [:] : ["customMarkerGroups": .array(markerGroups)])
    }

    private func relationship(_ element: XMLElement) -> Relationship? {
        guard let end1 = element.attributes["end1"],
              let end2 = element.attributes["end2"] else { return nil }
        var points: [String: JSONValue] = [:]
        for point in element.items("control-points", "control-point") {
            guard let index = point.attributes["index"] else { continue }
            if let position = position(point) {
                points[index] = .object(["x": .number(position.x), "y": .number(position.y)])
            } else if let amount = number(point.attributes["amount"]),
                      let angle = number(point.attributes["angle"]) {
                points[index] = .object(["amount": .number(amount), "angle": .number(angle)])
            }
        }
        var raw: [String: JSONValue] = [:]
        raw["style"] = styles.style(element)
        raw["controlPoints"] = points.isEmpty ? nil : .object(points)
        return Relationship(id: element.attributes["id"] ?? Topic.makeId(),
                            end1Id: end1, end2Id: end2,
                            title: element.child("title")?.text ?? "", rawFields: raw)
    }

    /// With an explicit stack: a deep map must not overflow the real one.
    private func topic(_ root: XMLElement) -> Topic {
        struct Frame {
            var topic: Topic
            /// "attached" (default), "detached", "summary" or "callout".
            var kind: String?
            /// Still to convert, last one first.
            var children: [(element: XMLElement, kind: String?)]
            var childNumbering: Numbering?
        }
        func frame(_ element: XMLElement, kind: String?, numbering: Numbering?) -> Frame {
            Frame(topic: topicWithoutChildren(element, numbering: numbering), kind: kind,
                  children: element.items("children", "topics").flatMap { group in
                      group.children(named: "topic").map { ($0, group.attributes["type"]) }
                  }.reversed(),
                  childNumbering: numberingOfChildren(element, own: numbering))
        }
        var current = frame(root, kind: nil, numbering: nil)
        var parents: [Frame] = []
        while true {
            if let (element, kind) = current.children.popLast() {
                let isAttached = !["detached", "summary", "callout"].contains(kind)
                let child = frame(element, kind: kind,
                                  numbering: isAttached ? current.childNumbering : nil)
                parents.append(current)
                current = child
            } else {
                guard var parent = parents.popLast() else { return current.topic }
                switch current.kind {
                case "detached": parent.topic.detachedChildren.append(current.topic)
                case "summary": parent.topic.summaryTopics.append(current.topic)
                case "callout": parent.topic.callouts.append(current.topic)
                default: parent.topic.children.append(current.topic)
                }
                current = parent
            }
        }
    }

    private func topicWithoutChildren(_ element: XMLElement, numbering: Numbering?) -> Topic {
        var topic = Topic(
            id: element.attributes["id"] ?? Topic.makeId(),
            title: element.child("title")?.text ?? "",
            labels: element.items("labels", "label").map(\.text)
                .filter { !$0.isEmpty }.map { Label(title: $0) },
            markers: element.items("marker-refs", "marker-ref")
                .compactMap { $0.attributes["marker-id"].map { Marker(markerId: $0) } },
            note: element.child("notes").flatMap(note),
            href: (element.attributes["xlink:href"] ?? element.attributes["href"]).map(resource),
            structureClass: element.attributes["structure-class"],
            collapsed: element.attributes["branch"] == "folded",
            position: position(element),
            style: styles.properties(element).map {
                TopicStyle(id: element.attributes["style-id"], properties: $0)
            },
            boundaries: element.items("boundaries", "boundary").compactMap { boundary in
                boundary.attributes["range"].map {
                    Boundary(id: boundary.attributes["id"] ?? Topic.makeId(),
                             title: boundary.child("title")?.text ?? "",
                             range: $0, rawFields: rawStyle(boundary))
                }
            },
            summaries: element.items("summaries", "summary").compactMap { summary in
                guard let range = summary.attributes["range"],
                      let topicId = summary.attributes["topic-id"] else { return nil }
                return Summary(id: summary.attributes["id"] ?? Topic.makeId(),
                               range: range, topicId: topicId, rawFields: rawStyle(summary))
            },
            image: element.child("xhtml:img").flatMap(image))

        if let width = size(element.child("title")?.attributes["svg:width"]) {
            // The title's width there, the whole topic's here: add about
            // what the padding, icons and a picture beside the title take.
            let icons = topic.markers.count
                + [topic.note != nil, topic.href != nil, numbering != nil].filter { $0 }.count
            let picture = ["left", "right"].contains(topic.image?.align) ? topic.image?.width : nil
            topic.rawFields["customWidth"] = .number(width + 40 + 24 * Double(icons) + (picture ?? 0))
        }
        let extensions = element.items("extensions", "extension")
        if !extensions.isEmpty {
            topic.rawFields["extensions"] = .array(extensions.map(topicExtension))
        }
        if let numbering {
            topic[extension: Topic.numberingProvider] = .object([
                "pattern": .string(numbering.pattern), "tiered": .bool(numbering.tiered)])
        }
        if let task = extensions.first(where: {
            $0.attributes["provider"] == "org.xmind.ui.taskInfo"
        })?.child("content") {
            var info = topic.taskInfo // priority and progress are markers
            info.startDate = day(task.child("start-date")?.text)
            info.dueDate = day(task.child("end-date")?.text)
            info.assignee = task.child("assigned-to")?.text
            info.isMilestone = task.child("check-point")?.text == "true"
            topic.taskInfo = info
            // Xmind hides the dates of a task without a progress.
            if var content = topic[extension: "org.xmind.ui.task"]?.objectValue,
               content["progress"] == nil {
                content["progress"] = .number(0)
                topic[extension: "org.xmind.ui.task"] = .object(content)
            }
        }
        return topic
    }

    // MARK: Parts of a topic

    private func rawStyle(_ element: XMLElement) -> [String: JSONValue] {
        styles.style(element).map { ["style": $0] } ?? [:]
    }

    private func image(_ element: XMLElement) -> TopicImage? {
        element.attributes["xhtml:src"].map {
            TopicImage(src: resource($0), width: size(element.attributes["svg:width"]),
                       height: size(element.attributes["svg:height"]),
                       align: element.attributes["align"])
        }
    }

    private func note(_ element: XMLElement) -> Note? {
        let paragraphs = element.items("html", "xhtml:p")
        guard let plain = element.child("plain")?.text
                ?? (paragraphs.isEmpty ? nil : paragraphs.map(\.text).joined(separator: "\n"))
        else { return nil }
        var raw: [String: JSONValue] = ["plain": .object(["content": .string(plain)])]
        if !paragraphs.isEmpty {
            let html = paragraphs.map { "<p>" + $0.children.map { self.html($0) }.joined() + "</p>" }
            raw["realHTML"] = .object(["content": .string(html.joined())])
        }
        return Note(plainText: plain, rawNotes: raw)
    }

    /// A run of text, span, link or image inside a paragraph.
    private func html(_ element: XMLElement, depth: Int = 0) -> String {
        guard !element.name.isEmpty, depth < 8 else { return xmlEscaped(element.text(trimmed: false)) }
        if element.name == "xhtml:img" {
            let source = resource(element.attributes["xhtml:src"] ?? "")
            return "<img src=\"\(xmlEscaped(source))\">"
        }
        var html = element.children.map { self.html($0, depth: depth + 1) }.joined()
        if element.name == "xhtml:a", let href = element.attributes["xlink:href"] {
            html = "<a href=\"\(xmlEscaped(resource(href)))\">\(html)</a>"
        }
        let style = TopicStyle(properties: styles.properties(element) ?? [:])
        let decoration = style.properties["fo:text-decoration"]?.stringValue ?? ""
        for (tag, applies) in [("strong", style.isBold),
                               ("em", style.properties["fo:font-style"]?.stringValue == "italic"),
                               ("u", decoration.contains("underline")),
                               ("del", decoration.contains("line-through"))] where applies {
            html = "<\(tag)>\(html)</\(tag)>"
        }
        return html
    }

    private func topicExtension(_ element: XMLElement) -> JSONValue {
        /// Elements as Xmind keeps them: [{name, content, attrs}].
        func content(_ element: XMLElement, depth: Int = 0) -> [JSONValue] {
            guard depth < 16 else { return [] }
            return element.children.filter { !$0.name.isEmpty }.map { child in
                let inner = content(child, depth: depth + 1)
                var object: [String: JSONValue] = [
                    "name": .string(child.name),
                    "content": inner.isEmpty ? .string(child.text) : .array(inner)]
                if !child.attributes.isEmpty {
                    object["attrs"] = .object(child.attributes.mapValues(JSONValue.string))
                }
                return .object(object)
            }
        }
        var object: [String: JSONValue] = [
            "provider": .string(element.attributes["provider"] ?? ""),
            "content": .array(element.child("content").map { content($0) } ?? [])]
        let files = element.items("resource-refs", "resource-ref")
            .compactMap { $0.attributes["resource-id"] }
        if !files.isEmpty {
            object["resourceRefs"] = .array(files.map { .string(resource("xap:" + $0)) })
        }
        return .object(object)
    }

    private struct Numbering {
        var pattern: String
        var tiered: Bool
        /// Levels left before the numbers start over.
        var levels: Int
    }

    private static let numberFormats = [
        "org.xmind.numbering.arabic": "numeral-arabic",
        "org.xmind.numbering.roman": "numeral-roman",
        "org.xmind.numbering.uppercase": "alphabet-uppercase",
        "org.xmind.numbering.lowercase": "alphabet-lowercase",
    ]

    /// XMind 8 sets numbering on the parent for some levels below it, the
    /// modern format on each numbered topic. Same rules as Xmind's own
    /// conversion, so both show the same numbers.
    private func numberingOfChildren(_ element: XMLElement, own: Numbering?) -> Numbering? {
        let attributes = element.child("numbering")?.attributes
        let format = attributes?["number-format"]
        guard own != nil || (attributes != nil && format != "org.xmind.numbering.none")
        else { return nil }
        let depth = attributes?["number-depth"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
        let left = (own?.levels ?? 0) - 1
        let startsOver = left <= 0 || depth != nil
        return Numbering(
            pattern: format.flatMap { Self.numberFormats[$0] } ?? own?.pattern ?? "numeral-arabic",
            tiered: !startsOver && attributes?["prepending-numbers"] != "none",
            levels: startsOver ? depth ?? 3 : left)
    }

    // MARK: Values

    /// Files of the package move from attachments/ to resources/.
    private func resource(_ reference: String) -> String {
        let old = "xap:attachments/"
        return reference.hasPrefix(old) ? "xap:resources/" + reference.dropFirst(old.count) : reference
    }

    /// Finite only: JSON has no way to write the others.
    private func number(_ text: String?) -> Double? {
        text.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
    }

    private func size(_ text: String?) -> Double? {
        number(text).flatMap { $0 > 0 ? $0 : nil }
    }

    private func position(_ element: XMLElement) -> TopicPosition? {
        guard let attributes = element.child("position")?.attributes,
              let x = number(attributes["svg:x"] ?? attributes["x"]),
              let y = number(attributes["svg:y"] ?? attributes["y"]) else { return nil }
        return TopicPosition(x: x, y: y)
    }

    /// Day of "2024-03-04 09:00:00" (local time); tasks last whole days.
    private func day(_ text: String?) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return text.flatMap { formatter.date(from: String($0.prefix { !" T".contains($0) })) }
    }
}

// MARK: - Generic XML tree

struct XMLElement {
    /// Empty for a run of text, which has only `run`.
    var name: String
    var attributes: [String: String] = [:]
    var children: [XMLElement] = []
    var run = ""

    func child(_ name: String) -> XMLElement? {
        children.first { $0.name == name }
    }

    func children(named name: String) -> [XMLElement] {
        children.filter { $0.name == name }
    }

    /// Children of a list element such as <labels><label/>…</labels>.
    func items(_ list: String, _ name: String) -> [XMLElement] {
        child(list)?.children(named: name) ?? []
    }

    var text: String { text(trimmed: true) }

    /// All text inside. Neither this nor `descendants` recurses, so depth
    /// costs no stack.
    func text(trimmed: Bool) -> String {
        var text = "", pending = [self]
        while let next = pending.popLast() {
            text += next.run
            pending += next.children.reversed()
        }
        text = text.replacingOccurrences(of: "\r", with: "")
        return trimmed ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    func descendants(named name: String) -> [XMLElement] {
        var result: [XMLElement] = [], pending = children
        while let next = pending.popLast() {
            if next.name == name { result.append(next) }
            pending += next.children
        }
        return result
    }
}

final class XMLTreeParser: NSObject, XMLParserDelegate {
    /// About 150 topics below each other, at three elements per topic.
    /// Converting and saving the map recurses, and background threads have
    /// small stacks.
    static let maxDepth = 460

    private var stack: [XMLElement] = []
    private var root: XMLElement?
    private var isTooDeep = false

    static func parse(_ data: Data) throws -> XMLElement {
        let delegate = XMLTreeParser()
        if let root = delegate.read(data) { return root }
        guard !delegate.isTooDeep else {
            throw XMindParseError.malformedContent("XML is nested too deeply")
        }
        // XMind 8 wrote control characters as references XML does not allow.
        let cleaned = String(decoding: data, as: UTF8.self).replacingOccurrences(
            of: "&#(x0*([0-8bcef]|1[0-9a-f])|0*([0-8]|1[124-9]|2[0-9]|3[01]));", with: "",
            options: [.regularExpression, .caseInsensitive])
        let retry = XMLTreeParser()
        guard let root = retry.read(Data(cleaned.utf8)) else {
            throw XMindParseError.malformedContent("XML parse failed")
        }
        return root
    }

    private func read(_ data: Data) -> XMLElement? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        return parser.parse() ? root : nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        guard stack.count < Self.maxDepth else {
            isTooDeep = true
            parser.abortParsing()
            return
        }
        stack.append(XMLElement(name: elementName, attributes: attributeDict))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard let parent = stack.indices.last else { return }
        if let last = stack[parent].children.indices.last, stack[parent].children[last].name.isEmpty {
            stack[parent].children[last].run += string
        } else {
            stack[parent].children.append(XMLElement(name: "", run: string))
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard let finished = stack.popLast() else { return }
        if stack.isEmpty {
            root = finished
        } else {
            stack[stack.count - 1].children.append(finished)
        }
    }
}
