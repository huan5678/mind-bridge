import Foundation

/// Topics on the pasteboard, with the images and attachments they use so
/// they can be pasted into another document.
public struct TopicClipboard: Sendable {
    public var topics: [Topic]
    public var resources: [String: Data]

    public init(topics: [Topic], from workbook: Workbook) {
        self.topics = topics
        var resources: [String: Data] = [:]
        for topic in topics {
            topic.walk { topic in
                for reference in [topic.image?.src, topic.href].compactMap({ $0 }) {
                    if let name = TopicImage.entryName(for: reference) {
                        resources[name] = workbook.extraEntries[name]
                    }
                }
            }
        }
        self.resources = resources
    }

    public init?(data: Data) {
        guard let object = try? JSONCodec.parse(data),
              let topics = try? object["topics"]?.arrayValue?.map(XMindJSONParser.parseTopic)
        else { return nil }
        self.topics = topics
        resources = (object["resources"]?.objectValue ?? [:])
            .compactMapValues { $0.stringValue.flatMap { Data(base64Encoded: $0) } }
        for index in self.topics.indices { self.topics[index].readImageSizes(from: resources) }
    }

    public var data: Data {
        JSONCodec.serialize(.object([
            "topics": .array(topics.map(XMindWriter().topicJSON)),
            "resources": .object(resources.mapValues { .string($0.base64EncodedString()) }),
        ]))
    }

    /// Indented outline, for pasting into other apps.
    public var plainText: String {
        func lines(_ topic: Topic, depth: Int) -> [String] {
            [String(repeating: "\t", count: depth)
                + topic.title.replacingOccurrences(of: "\n", with: " ")]
                + topic.children.flatMap { lines($0, depth: depth + 1) }
        }
        return topics.flatMap { lines($0, depth: 0) }.joined(separator: "\n")
    }
}

extension Topic {
    /// Copy with new ids throughout; what refers to topics inside the copy
    /// (summaries, topic links, task dependencies) follows along.
    public func withFreshIds() -> Topic {
        var map: [String: String] = [:]
        walk { map[$0.id] = Topic.makeId() }
        return replacingIds(map)
    }

    func replacingIds(_ map: [String: String]) -> Topic {
        var copy = self
        copy.updateAll { topic in
            topic.id = map[topic.id] ?? topic.id
            for index in topic.summaries.indices {
                topic.summaries[index].id = Topic.makeId()
                topic.summaries[index].topicId = map[topic.summaries[index].topicId]
                    ?? topic.summaries[index].topicId
            }
            for index in topic.boundaries.indices { topic.boundaries[index].id = Topic.makeId() }
            if let target = topic.topicLink?.targetTopicId, let new = map[target] {
                topic.topicLink = TopicLink(targetTopicId: new)
            }
            let dependencies = topic.taskInfo.dependencies
            if dependencies.contains(where: { map[$0.topicId] != nil }) {
                topic.taskInfo.dependencies = dependencies.map {
                    TaskDependency(topicId: map[$0.topicId] ?? $0.topicId, type: $0.type)
                }
            }
        }
        return copy
    }
}

extension Sheet {
    /// Copy with new ids throughout, for a second sheet with the same map.
    public func withFreshIds() -> Sheet {
        var map: [String: String] = [:]
        rootTopic.walk { map[$0.id] = Topic.makeId() }
        var copy = self
        copy.id = Topic.makeId()
        copy.rootTopic = rootTopic.replacingIds(map)
        copy.relationships = relationships.map { old in
            var new = old
            new.id = Topic.makeId()
            new.end1Id = map[old.end1Id] ?? old.end1Id
            new.end2Id = map[old.end2Id] ?? old.end2Id
            return new
        }
        for index in copy.zones.indices {
            copy.zones[index].id = Topic.makeId()
            copy.zones[index].topicIds = zones[index].topicIds.map { map[$0] ?? $0 }
        }
        return copy
    }
}

extension Workbook {
    /// Xmind refuses a file in which two sheets share a topic id, which
    /// duplicated sheets of MindBridge 0.1 do: later sheets get new ones.
    var withUniqueIds: Workbook {
        var seen: Set<String> = []
        var copy = self
        for index in copy.sheets.indices {
            // Within a sheet the first topic keeps the id.
            var inSheet: Set<String> = []
            copy.sheets[index].rootTopic.updateAll {
                if !inSheet.insert($0.id).inserted { $0.id = Topic.makeId() }
            }
            var ids: Set<String> = [copy.sheets[index].id]
            copy.sheets[index].rootTopic.walk { ids.insert($0.id) }
            if !seen.isDisjoint(with: ids) {
                let old = copy.sheets[index].id
                copy.sheets[index] = copy.sheets[index].withFreshIds()
                if copy.activeSheetId == old, !seen.contains(old) {
                    copy.activeSheetId = copy.sheets[index].id
                }
            }
            seen.formUnion(ids)
        }
        return copy
    }
}
