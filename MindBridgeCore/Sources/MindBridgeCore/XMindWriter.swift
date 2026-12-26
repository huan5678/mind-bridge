import Foundation

/// Writes a Workbook back as a modern .xmind package:
/// mimetype + content.json + metadata.json + manifest.json +
/// Thumbnails/thumbnail.png + preserved extra entries (resources/…).
///
/// metadata.json alignment (per PLAN.md): dataStructureVersion and
/// layoutEngineVersion keep their original values when the file came from
/// XMind (defaults "3"/"5" for new documents), and activeSheetId always
/// points at an existing sheet, so XMind does not treat the file as a
/// legacy document.
public struct XMindWriter: Sendable {
    public var archiveWriter: any ArchiveWriting

    public init(archiveWriter: any ArchiveWriting = PureSwiftZip()) {
        self.archiveWriter = archiveWriter
    }

    public func write(_ workbook: Workbook) throws -> Data {
        // Documents are saved on a background thread.
        try DeepStack.run {
            var entries = makeEntries(workbook)
            if let protection = workbook.protection { entries = try FileEncryption.lock(entries, with: protection) }
            return try archiveWriter.writeEntries(entries)
        }
    }

    public func makeEntries(_ workbook: Workbook) -> [ZipEntry] {
        let workbook = workbook.withUniqueIds
        let contentJSON = JSONCodec.serialize(
            .array(workbook.sheets.map(sheetJSON)))
        let metadataJSON = JSONCodec.serialize(.object(metadataObject(workbook)))

        var entries: [ZipEntry] = [
            ZipEntry(name: "mimetype",
                     data: Data("application/vnd.xmind.workbook".utf8)),
            ZipEntry(name: "content.json", data: contentJSON),
            ZipEntry(name: "metadata.json", data: metadataJSON),
        ]
        // Preserved resources etc. (thumbnail handled below).
        for (name, data) in workbook.extraEntries.sorted(by: { $0.key < $1.key })
        where name != "Thumbnails/thumbnail.png" {
            entries.append(ZipEntry(name: name, data: data))
        }
        let thumbnail = workbook.extraEntries["Thumbnails/thumbnail.png"]
            ?? Self.placeholderThumbnailPNG
        entries.append(ZipEntry(name: "Thumbnails/thumbnail.png", data: thumbnail))
        entries.append(ZipEntry(name: "manifest.json",
                                data: JSONCodec.serialize(manifestJSON(entries: entries))))
        return entries
    }

    func metadataObject(_ workbook: Workbook) -> [String: JSONValue] {
        var metadata = workbook.metadata
        if metadata["dataStructureVersion"] == nil {
            metadata["dataStructureVersion"] = .string("3")
        }
        if metadata["layoutEngineVersion"] == nil {
            metadata["layoutEngineVersion"] = .string("5")
        }
        let activeId = workbook.activeSheetId.flatMap { id in
            workbook.sheets.contains(where: { $0.id == id }) ? id : nil
        } ?? workbook.sheets.first?.id
        if let activeId {
            metadata["activeSheetId"] = .string(activeId)
        }
        return metadata
    }

    func manifestJSON(entries: [ZipEntry]) -> JSONValue {
        var fileEntries: [String: JSONValue] = [:]
        for entry in entries {
            let mediaType: String
            if entry.name.hasSuffix(".json") { mediaType = "application/json" }
            else if entry.name.hasSuffix(".png") { mediaType = "image/png" }
            else if entry.name == "mimetype" { mediaType = "text/plain" }
            else { mediaType = "" }
            fileEntries[entry.name] = .object(["media-type": .string(mediaType)])
        }
        fileEntries["manifest.json"] = .object(["media-type": .string("application/json")])
        return .object(["file-entries": .object(fileEntries)])
    }

    // MARK: Model -> JSON (raw fields first, known fields overwrite)

    func sheetJSON(_ sheet: Sheet) -> JSONValue {
        var object = sheet.rawFields
        object["id"] = .string(sheet.id)
        object["class"] = .string("sheet")
        object["title"] = .string(sheet.title)
        object["rootTopic"] = topicJSON(sheet.rootTopic)
        object["theme"] = sheet.theme ?? .object([:])
        if !sheet.relationships.isEmpty {
            object["relationships"] = .array(sheet.relationships.map(relationshipJSON))
        } else {
            object.removeValue(forKey: "relationships")
        }
        var tidy = sheet
        tidy.tidyZones()
        if !tidy.zones.isEmpty { object["zones"] = .array(tidy.zones.map(\.json)) }
        return .object(object)
    }

    func topicJSON(_ topic: Topic) -> JSONValue {
        var object = topic.rawFields
        let otherBuckets = object.removeValue(forKey: "__childrenOtherBuckets")?.objectValue ?? [:]
        object["id"] = .string(topic.id)
        object["class"] = object["class"] ?? .string("topic")
        object["title"] = .string(topic.title)

        var childrenObject = otherBuckets
        if !topic.children.isEmpty {
            childrenObject["attached"] = .array(topic.children.map(topicJSON))
        }
        if !topic.detachedChildren.isEmpty {
            childrenObject["detached"] = .array(topic.detachedChildren.map(topicJSON))
        }
        if !topic.summaryTopics.isEmpty {
            childrenObject["summary"] = .array(topic.summaryTopics.map(topicJSON))
        }
        if !topic.callouts.isEmpty {
            childrenObject["callout"] = .array(topic.callouts.map(topicJSON))
        }
        if childrenObject.isEmpty {
            object.removeValue(forKey: "children")
        } else {
            object["children"] = .object(childrenObject)
        }

        if topic.labels.isEmpty {
            object.removeValue(forKey: "labels")
        } else {
            object["labels"] = .array(topic.labels.map { label in
                if label.rawFields.isEmpty { return .string(label.title) }
                var labelObject = label.rawFields
                labelObject["title"] = .string(label.title)
                return .object(labelObject)
            })
        }
        if topic.markers.isEmpty {
            object.removeValue(forKey: "markers")
        } else {
            object["markers"] = .array(topic.markers.map { marker in
                var markerObject = marker.rawFields
                markerObject["markerId"] = .string(marker.markerId)
                return .object(markerObject)
            })
        }
        if let image = topic.image {
            var imageObject = image.rawFields
            imageObject["src"] = .string(image.src)
            imageObject["width"] = image.width.map(JSONValue.number)
            imageObject["height"] = image.height.map(JSONValue.number)
            imageObject["align"] = image.align.map(JSONValue.string)
            object["image"] = .object(imageObject)
        } else {
            object.removeValue(forKey: "image")
        }
        if let note = topic.note {
            object["notes"] = note.json
        } else {
            object.removeValue(forKey: "notes")
        }
        if let href = topic.href {
            object["href"] = .string(href)
        } else {
            object.removeValue(forKey: "href")
        }
        if let structureClass = topic.structureClass {
            object["structureClass"] = .string(structureClass)
        } else {
            object.removeValue(forKey: "structureClass")
        }
        if topic.collapsed {
            object["branch"] = .string("folded")
        } else {
            object.removeValue(forKey: "branch")
        }
        if let position = topic.position {
            object["position"] = .object([
                "x": .number(position.x), "y": .number(position.y),
            ])
        } else {
            object.removeValue(forKey: "position")
        }
        if let style = topic.style {
            var styleObject = style.rawFields
            if let id = style.id { styleObject["id"] = .string(id) }
            styleObject["properties"] = .object(style.properties)
            object["style"] = .object(styleObject)
        } else {
            object.removeValue(forKey: "style")
        }
        if topic.boundaries.isEmpty {
            object.removeValue(forKey: "boundaries")
        } else {
            object["boundaries"] = .array(topic.boundaries.map { boundary in
                var boundaryObject = boundary.rawFields
                boundaryObject["id"] = .string(boundary.id)
                boundaryObject["title"] = .string(boundary.title)
                boundaryObject["range"] = .string(boundary.range)
                return .object(boundaryObject)
            })
        }
        if topic.summaries.isEmpty {
            object.removeValue(forKey: "summaries")
        } else {
            object["summaries"] = .array(topic.summaries.map { summary in
                var summaryObject = summary.rawFields
                summaryObject["id"] = .string(summary.id)
                summaryObject["range"] = .string(summary.range)
                summaryObject["topicId"] = .string(summary.topicId)
                return .object(summaryObject)
            })
        }
        return .object(object)
    }

    func relationshipJSON(_ relationship: Relationship) -> JSONValue {
        var object = relationship.rawFields
        object["id"] = .string(relationship.id)
        object["end1Id"] = .string(relationship.end1Id)
        object["end2Id"] = .string(relationship.end2Id)
        object["title"] = .string(relationship.title)
        return .object(object)
    }

    /// 1×1 transparent PNG placeholder; the app replaces it with a real
    /// rendered thumbnail when saving from the UI.
    static let placeholderThumbnailPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=")!
}
