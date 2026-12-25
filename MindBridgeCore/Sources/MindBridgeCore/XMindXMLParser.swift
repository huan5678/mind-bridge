import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Legacy XMind 3–8 format: content.xml inside the ZIP package.
/// Parsed into a generic element tree first, then converted to the model,
/// which keeps namespace quirks (svg:, xlink:) manageable.
public enum XMindXMLParser {
    public static func parse(contentXML: Data) throws -> Workbook {
        let tree = try XMLTreeParser.parse(contentXML)
        // Styles are defined once per workbook and referenced by style-id.
        var stylesById: [String: [String: JSONValue]] = [:]
        for styleElement in tree.descendants(named: "style") {
            guard let id = styleElement.attributes["id"] else { continue }
            var properties: [String: JSONValue] = [:]
            for child in styleElement.children {
                for (key, value) in child.attributes {
                    properties[key] = .string(value)
                }
            }
            stylesById[id] = properties
        }
        let sheetElements = tree.children.filter { $0.name == "sheet" }
        guard !sheetElements.isEmpty else {
            throw XMindParseError.malformedContent("content.xml has no sheet")
        }
        let sheets = try sheetElements.map { try parseSheet($0, stylesById: stylesById) }
        return Workbook(sheets: sheets, sourceFormat: .legacyXML)
    }

    private static func parseSheet(_ element: XMLElement,
                                   stylesById: [String: [String: JSONValue]]) throws -> Sheet {
        guard let rootElement = element.children.first(where: { $0.name == "topic" }) else {
            throw XMindParseError.malformedContent("sheet has no root topic")
        }
        var relationships: [Relationship] = []
        if let container = element.children.first(where: { $0.name == "relationships" }) {
            relationships = container.children
                .filter { $0.name == "relationship" }
                .compactMap { rel in
                    guard let end1 = rel.attributes["end1"],
                          let end2 = rel.attributes["end2"] else { return nil }
                    return Relationship(
                        id: rel.attributes["id"] ?? Topic.makeId(),
                        end1Id: end1, end2Id: end2,
                        title: rel.childText("title") ?? "")
                }
        }
        return Sheet(
            id: element.attributes["id"] ?? Topic.makeId(),
            title: element.childText("title") ?? "",
            rootTopic: parseTopic(rootElement, stylesById: stylesById),
            relationships: relationships)
    }

    private static func parseTopic(_ element: XMLElement,
                                   stylesById: [String: [String: JSONValue]]) -> Topic {
        var children: [Topic] = []
        var detached: [Topic] = []
        if let childrenElement = element.children.first(where: { $0.name == "children" }) {
            for topicsElement in childrenElement.children where topicsElement.name == "topics" {
                let parsed = topicsElement.children
                    .filter { $0.name == "topic" }
                    .map { parseTopic($0, stylesById: stylesById) }
                if topicsElement.attributes["type"] == "detached" {
                    detached.append(contentsOf: parsed)
                } else {
                    children.append(contentsOf: parsed)
                }
            }
        }
        var labels: [Label] = []
        if let container = element.children.first(where: { $0.name == "labels" }) {
            labels = container.children.filter { $0.name == "label" }
                .map { Label(title: $0.text) }
        }
        var markers: [Marker] = []
        if let container = element.children.first(where: { $0.name == "marker-refs" }) {
            markers = container.children.filter { $0.name == "marker-ref" }
                .compactMap { $0.attributes["marker-id"].map { Marker(markerId: $0) } }
        }
        var note: Note? = nil
        if let notesElement = element.children.first(where: { $0.name == "notes" }),
           let plain = notesElement.children.first(where: { $0.name == "plain" }) {
            note = Note(plainText: plain.text)
        }
        var position: TopicPosition? = nil
        if let positionElement = element.children.first(where: { $0.name == "position" }) {
            let x = positionElement.attributes["svg:x"] ?? positionElement.attributes["x"]
            let y = positionElement.attributes["svg:y"] ?? positionElement.attributes["y"]
            if let x, let y, let dx = Double(x), let dy = Double(y) {
                position = TopicPosition(x: dx, y: dy)
            }
        }
        var style: TopicStyle? = nil
        if let styleId = element.attributes["style-id"],
           let properties = stylesById[styleId] {
            style = TopicStyle(id: styleId, properties: properties)
        }
        var boundaries: [Boundary] = []
        if let container = element.children.first(where: { $0.name == "boundaries" }) {
            boundaries = container.children.filter { $0.name == "boundary" }
                .compactMap { boundary in
                    guard let range = boundary.attributes["range"] else { return nil }
                    return Boundary(id: boundary.attributes["id"] ?? Topic.makeId(),
                                    title: boundary.childText("title") ?? "",
                                    range: range)
                }
        }
        var summaries: [Summary] = []
        if let container = element.children.first(where: { $0.name == "summaries" }) {
            summaries = container.children.filter { $0.name == "summary" }
                .compactMap { summary in
                    guard let range = summary.attributes["range"],
                          let topicId = summary.attributes["topic-id"] else { return nil }
                    return Summary(id: summary.attributes["id"] ?? Topic.makeId(),
                                   range: range, topicId: topicId)
                }
        }
        return Topic(
            id: element.attributes["id"] ?? Topic.makeId(),
            title: element.childText("title") ?? "",
            children: children,
            detachedChildren: detached,
            labels: labels,
            markers: markers,
            note: note,
            href: element.attributes["xlink:href"] ?? element.attributes["href"],
            structureClass: element.attributes["structure-class"],
            collapsed: element.attributes["branch"] == "folded",
            position: position,
            style: style,
            boundaries: boundaries,
            summaries: summaries)
    }
}

// MARK: - Generic XML tree

struct XMLElement {
    var name: String
    var attributes: [String: String]
    var children: [XMLElement]
    var text: String

    func childText(_ name: String) -> String? {
        children.first(where: { $0.name == name })?.text
    }
    func descendants(named name: String) -> [XMLElement] {
        var result: [XMLElement] = []
        for child in children {
            if child.name == name { result.append(child) }
            result.append(contentsOf: child.descendants(named: name))
        }
        return result
    }
}

final class XMLTreeParser: NSObject, XMLParserDelegate {
    private var stack: [XMLElement] = []
    private var root: XMLElement?
    private var parseError: Error?

    static func parse(_ data: Data) throws -> XMLElement {
        let delegate = XMLTreeParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse(), let root = delegate.root else {
            throw XMindParseError.malformedContent(
                "content.xml parse failed: \(delegate.parseError?.localizedDescription ?? "unknown")")
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        stack.append(XMLElement(name: elementName, attributes: attributeDict,
                                children: [], text: ""))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty else { return }
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard var finished = stack.popLast() else { return }
        finished.text = finished.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if stack.isEmpty {
            root = finished
        } else {
            stack[stack.count - 1].children.append(finished)
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        self.parseError = parseError
    }
}
