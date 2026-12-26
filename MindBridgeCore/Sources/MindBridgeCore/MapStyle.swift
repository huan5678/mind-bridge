import Foundation

/// A look of the user's own: shapes, lines, fonts and colours for every
/// kind of topic, taken from a map and good for any other. Kept and
/// exchanged in Xmind's .xtheme files.
public struct MapStyle: Equatable, Sendable, Identifiable {
    public enum Problem: LocalizedError {
        case unreadable
        public var errorDescription: String? { "這不是有效的風格檔案，或檔案已經損毀。" }
    }

    /// Starts with "CUSTOM-", by which Xmind knows them.
    public let id: String
    public var name: String
    /// Style properties by class ("map", "centralTopic", "mainTopic" …).
    private(set) var classes: [String: [String: JSONValue]]

    private static let topicClasses = ["centralTopic", "mainTopic", "subTopic", "floatingTopic", "summaryTopic", "calloutTopic"]

    public static func makeId() -> String { "CUSTOM-" + Topic.makeId() }

    // MARK: From and to a sheet

    /// The look of a sheet: its theme, with what is set by hand on more
    /// than half of the topics of a kind.
    public init(id: String = MapStyle.makeId(), name: String, from sheet: Sheet) {
        self.id = id
        self.name = name
        let sheet = sheet.hasTheme ? sheet : Themes.classic.applied(to: sheet)
        classes = Self.classes(in: sheet.theme)
        classes["map"] = sheet.mapProperties
        // What goes for all topics at once becomes part of each class.
        let global = classes.removeValue(forKey: "global") ?? [:]
        for (key, value) in global {
            for name in Set(classes.keys).union(Self.topicClasses)
            where name.hasSuffix("Topic") || name.hasPrefix("level") {
                guard classes[name]?["global_" + key] == nil else { continue }
                if Self.topicClasses.contains(name) || classes[name]?[key] != nil { classes[name, default: [:]][key] = value }
            }
        }
        for name in classes.keys {
            for key in classes[name]!.keys where key.hasPrefix("global_") { classes[name]![key] = nil }
        }
        for (name, all) in Self.ownStyles(in: sheet) {
            for key in Set(all.flatMap(\.keys)) {
                guard let common = Self.majority(all.map { $0[key] }) else { continue }
                classes[name, default: [:]][key] = common
                // Levels are more particular than "subTopic".
                if name == "subTopic" { for level in classes.keys where level.hasPrefix("level") { classes[level]![key] = nil } }
            }
        }
    }

    /// The value more than half of them have (Boyer and Moore's way).
    private static func majority(_ values: [JSONValue?]) -> JSONValue? {
        var candidate: JSONValue?, lead = 0
        for value in values {
            if lead == 0 { candidate = value }
            lead += value == candidate ? 1 : -1
        }
        return values.filter { $0 == candidate }.count * 2 > values.count ? candidate : nil
    }

    private static func ownStyles(in sheet: Sheet) -> [String: [[String: JSONValue]]] {
        var result: [String: [[String: JSONValue]]] = [:]
        func add(_ name: String, _ raw: [String: JSONValue]) {
            result[name, default: []].append(raw["style"]?["properties"]?.objectValue ?? [:])
        }
        func visit(_ topic: Topic, _ name: String) {
            result[name, default: []].append(topic.style?.properties ?? [:])
            topic.boundaries.forEach { add("boundary", $0.rawFields) }
            topic.summaries.forEach { add("summary", $0.rawFields) }
            topic.children.forEach { visit($0, name == "centralTopic" ? "mainTopic" : "subTopic") }
            topic.detachedChildren.forEach { visit($0, "floatingTopic") }
            topic.summaryTopics.forEach { visit($0, "summaryTopic") }
            topic.callouts.forEach { visit($0, "calloutTopic") }
        }
        visit(sheet.rootTopic, "centralTopic")
        sheet.relationships.forEach { add("relationship", $0.rawFields) }
        return result
    }

    /// `resettingTopics` also drops every style set by hand.
    public func applied(to sheet: Sheet, resettingTopics: Bool = false) -> Sheet {
        var result = sheet
        var theme: [String: JSONValue] = ["id": .string(id), "name": .string(name), "skeletonId": .string(id)]
        for (name, properties) in classes {
            theme[name] = .object(["id": .string(Topic.makeId()), "properties": .object(properties)])
        }
        result.theme = .object(theme)
        result.dropOwnMapProperties(sheet.mapProperties.keys)
        if resettingTopics {
            result.rootTopic.updateAll { topic in
                topic.style = nil
                for index in topic.boundaries.indices { topic.boundaries[index].rawFields["style"] = nil }
                for index in topic.summaries.indices { topic.summaries[index].rawFields["style"] = nil }
            }
            for index in result.relationships.indices { result.relationships[index].rawFields["style"] = nil }
        }
        return result
    }

    // MARK: .xtheme files

    /// Both kinds Xmind reads: a package with a list and one content.json
    /// for each, or a single JSON object of contents by name.
    public static func read(_ data: Data) throws -> [MapStyle] {
        var styles: [MapStyle] = []
        if let entries = try? PureSwiftZip().readEntries(from: data) {
            let files = Dictionary(entries.map { ($0.name, $0.data) }) { first, _ in first }
            let list = files["themes.json"].flatMap { try? JSONCodec.parse($0) }?.arrayValue ?? []
            for item in list {
                guard let id = item["id"]?.stringValue, let file = files["contents/\(id)/content.json"],
                      let content = try? JSONCodec.parse(file) else { continue }
                styles.append(MapStyle(id: id, name: item["name"]?.stringValue, content: content))
            }
        } else if let all = (try? JSONCodec.parse(data))?.objectValue {
            styles = all.sorted { $0.key < $1.key }.map { MapStyle(id: nil, name: $0.key, content: $0.value) }
        }
        styles.removeAll { $0.classes["centralTopic"] == nil }
        guard !styles.isEmpty else { throw Problem.unreadable }
        return styles
    }

    public static func file(_ styles: [MapStyle]) throws -> Data {
        let now = JSONValue.number((Date().timeIntervalSince1970 * 1000).rounded())
        var entries = [ZipEntry(name: "themes.json", data: JSONCodec.serialize(.array(styles.map {
            .object(["id": .string($0.id), "name": .string($0.name), "template": .string("map"), "createdAt": now])
        })))]
        for style in styles {
            let content = style.classes.mapValues { JSONValue.object(["properties": .object($0)]) }
            entries.append(ZipEntry(name: "contents/\(style.id)/content.json", data: JSONCodec.serialize(.object(content))))
        }
        return try PureSwiftZip().writeEntries(entries)
    }

    private init(id: String?, name: String?, content: JSONValue) {
        // The id becomes a folder name, here and in Xmind.
        let isSafe = id.map { $0.hasPrefix("CUSTOM-") && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } } ?? false
        self.id = isSafe ? id! : Self.makeId()
        self.name = name.flatMap { $0.isEmpty ? nil : $0 } ?? content["name"]?.stringValue ?? "未命名風格"
        classes = Self.classes(in: content["content"] ?? content)
    }

    private static func classes(in theme: JSONValue?) -> [String: [String: JSONValue]] {
        (theme?.objectValue ?? [:]).compactMapValues { $0["properties"]?.objectValue }
    }
}
