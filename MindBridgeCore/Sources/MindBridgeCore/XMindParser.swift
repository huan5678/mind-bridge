import Foundation

public enum XMindParseError: Error, Equatable {
    case notAnXMindFile
    case missingContent
    case malformedContent(String)
}

/// Entry point for reading .xmind files.
/// Modern format (content.json) is preferred; legacy content.xml is the
/// fallback, matching PLAN.md's reading strategy.
public struct XMindParser: Sendable {
    public var archiveReader: any ArchiveReading

    public init(archiveReader: any ArchiveReading = PureSwiftZip()) {
        self.archiveReader = archiveReader
    }

    public func parse(data: Data) throws -> Workbook {
        let entries: [ZipEntry]
        do {
            entries = try archiveReader.readEntries(from: data)
        } catch {
            throw XMindParseError.notAnXMindFile
        }
        return try parse(entries: entries)
    }

    public func parse(entries: [ZipEntry]) throws -> Workbook {
        var byName: [String: Data] = [:]
        for entry in entries { byName[entry.name] = entry.data }

        var extra: [String: Data] = [:]
        let known: Set<String> = ["content.json", "metadata.json", "manifest.json",
                                  "content.xml", "meta.xml", "META-INF/manifest.xml",
                                  "mimetype"]
        for entry in entries where !known.contains(entry.name) && !entry.name.hasSuffix("/") {
            extra[entry.name] = entry.data
        }

        if let contentJSON = byName["content.json"] {
            var workbook = try XMindJSONParser.parse(
                contentJSON: contentJSON, metadataJSON: byName["metadata.json"])
            workbook.extraEntries = extra
            return workbook
        }
        if let contentXML = byName["content.xml"] {
            var workbook = try XMindXMLParser.parse(contentXML: contentXML)
            workbook.extraEntries = extra
            return workbook
        }
        throw XMindParseError.missingContent
    }
}

// MARK: - Modern JSON format

public enum XMindJSONParser {
    private static let sheetKnownKeys: Set<String> = [
        "id", "class", "title", "rootTopic", "relationships", "theme",
    ]
    private static let topicKnownKeys: Set<String> = [
        "id", "class", "title", "children", "labels", "markers", "notes",
        "href", "structureClass", "branch", "position", "style",
        "boundaries", "summaries",
    ]

    public static func parse(contentJSON: Data, metadataJSON: Data?) throws -> Workbook {
        let root = try JSONCodec.parse(contentJSON)
        guard let sheetValues = root.arrayValue else {
            throw XMindParseError.malformedContent("content.json top level is not an array")
        }
        let sheets = try sheetValues.map(parseSheet)
        var metadata: [String: JSONValue] = [:]
        if let metadataJSON,
           let parsed = try? JSONCodec.parse(metadataJSON),
           let object = parsed.objectValue {
            metadata = object
        }
        return Workbook(
            sheets: sheets,
            activeSheetId: metadata["activeSheetId"]?.stringValue ?? sheets.first?.id,
            metadata: metadata,
            sourceFormat: .modernJSON)
    }

    static func parseSheet(_ value: JSONValue) throws -> Sheet {
        guard let object = value.objectValue else {
            throw XMindParseError.malformedContent("sheet is not an object")
        }
        guard let rootValue = object["rootTopic"] else {
            throw XMindParseError.malformedContent("sheet has no rootTopic")
        }
        let relationships = (object["relationships"]?.arrayValue ?? []).compactMap(parseRelationship)
        return Sheet(
            id: object["id"]?.stringValue ?? Topic.makeId(),
            title: object["title"]?.stringValue ?? "",
            rootTopic: try parseTopic(rootValue),
            relationships: relationships,
            theme: object["theme"],
            rawFields: object.filter { !sheetKnownKeys.contains($0.key) })
    }

    static func parseTopic(_ value: JSONValue) throws -> Topic {
        guard let object = value.objectValue else {
            throw XMindParseError.malformedContent("topic is not an object")
        }
        var children: [Topic] = []
        var detached: [Topic] = []
        if let childrenObject = object["children"]?.objectValue {
            children = try (childrenObject["attached"]?.arrayValue ?? []).map(parseTopic)
            detached = try (childrenObject["detached"]?.arrayValue ?? []).map(parseTopic)
        }
        var raw = object.filter { !topicKnownKeys.contains($0.key) }
        // Preserve any non-attached/detached children buckets verbatim.
        if let childrenObject = object["children"]?.objectValue {
            let otherBuckets = childrenObject.filter { $0.key != "attached" && $0.key != "detached" }
            if !otherBuckets.isEmpty {
                raw["__childrenOtherBuckets"] = .object(otherBuckets)
            }
        }
        return Topic(
            id: object["id"]?.stringValue ?? Topic.makeId(),
            title: object["title"]?.stringValue ?? "",
            children: children,
            detachedChildren: detached,
            labels: parseLabels(object["labels"]),
            markers: parseMarkers(object["markers"]),
            note: parseNote(object["notes"]),
            href: object["href"]?.stringValue,
            structureClass: object["structureClass"]?.stringValue,
            collapsed: object["branch"]?.stringValue == "folded",
            position: parsePosition(object["position"]),
            style: parseStyle(object["style"]),
            boundaries: (object["boundaries"]?.arrayValue ?? []).compactMap(parseBoundary),
            summaries: (object["summaries"]?.arrayValue ?? []).compactMap(parseSummary),
            rawFields: raw)
    }

    static func parseLabels(_ value: JSONValue?) -> [Label] {
        (value?.arrayValue ?? []).compactMap { item in
            if let title = item.stringValue { return Label(title: title) }
            if let object = item.objectValue, let title = object["title"]?.stringValue {
                return Label(title: title,
                             rawFields: object.filter { $0.key != "title" })
            }
            return nil
        }
    }

    static func parseMarkers(_ value: JSONValue?) -> [Marker] {
        (value?.arrayValue ?? []).compactMap { item in
            if let id = item.stringValue { return Marker(markerId: id) }
            if let object = item.objectValue, let id = object["markerId"]?.stringValue {
                return Marker(markerId: id,
                              rawFields: object.filter { $0.key != "markerId" })
            }
            return nil
        }
    }

    static func parseNote(_ value: JSONValue?) -> Note? {
        guard let object = value?.objectValue else { return nil }
        let plain = object["plain"]?["content"]?.stringValue ?? ""
        return Note(plainText: plain, rawNotes: object)
    }

    static func parsePosition(_ value: JSONValue?) -> TopicPosition? {
        guard let object = value?.objectValue,
              let x = object["x"]?.numberValue,
              let y = object["y"]?.numberValue else { return nil }
        return TopicPosition(x: x, y: y)
    }

    static func parseStyle(_ value: JSONValue?) -> TopicStyle? {
        guard let object = value?.objectValue else { return nil }
        return TopicStyle(
            id: object["id"]?.stringValue,
            properties: object["properties"]?.objectValue ?? [:],
            rawFields: object.filter { $0.key != "id" && $0.key != "properties" })
    }

    static func parseRelationship(_ value: JSONValue) -> Relationship? {
        guard let object = value.objectValue,
              let end1 = object["end1Id"]?.stringValue,
              let end2 = object["end2Id"]?.stringValue else { return nil }
        return Relationship(
            id: object["id"]?.stringValue ?? Topic.makeId(),
            end1Id: end1, end2Id: end2,
            title: object["title"]?.stringValue ?? "",
            rawFields: object.filter {
                !["id", "end1Id", "end2Id", "title"].contains($0.key)
            })
    }

    static func parseBoundary(_ value: JSONValue) -> Boundary? {
        guard let object = value.objectValue,
              let range = object["range"]?.stringValue else { return nil }
        return Boundary(
            id: object["id"]?.stringValue ?? Topic.makeId(),
            title: object["title"]?.stringValue ?? "",
            range: range,
            rawFields: object.filter { !["id", "title", "range"].contains($0.key) })
    }

    static func parseSummary(_ value: JSONValue) -> Summary? {
        guard let object = value.objectValue,
              let range = object["range"]?.stringValue,
              let topicId = object["topicId"]?.stringValue else { return nil }
        return Summary(
            id: object["id"]?.stringValue ?? Topic.makeId(),
            range: range, topicId: topicId,
            rawFields: object.filter { !["id", "range", "topicId"].contains($0.key) })
    }
}
