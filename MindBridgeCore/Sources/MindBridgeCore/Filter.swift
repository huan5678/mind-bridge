import Foundation

/// Filter topics by label and/or marker, for dimming/hiding everything
/// that does not match (XMind's filter feature).
///
/// Matching semantics:
/// - label comparison is case-insensitive and trims whitespace;
///   marker ids compare case-insensitively too;
/// - with `matchAll == false` (default) a topic matches when it carries
///   *any* of the listed labels or markers;
/// - with `matchAll == true` it must carry *all* listed labels and
///   *all* listed markers;
/// - an empty filter (no labels, no markers) matches every topic.
public struct TopicFilter: Equatable, Sendable {
    public var labels: Set<String>
    public var markerIds: Set<String>
    public var matchAll: Bool

    public init(labels: Set<String> = [], markerIds: Set<String> = [],
                matchAll: Bool = false) {
        self.labels = labels
        self.markerIds = markerIds
        self.matchAll = matchAll
    }

    public static func byLabel(_ label: String) -> TopicFilter {
        TopicFilter(labels: [label])
    }

    public static func byMarker(_ markerId: String) -> TopicFilter {
        TopicFilter(markerIds: [markerId])
    }

    public var isEmpty: Bool { labels.isEmpty && markerIds.isEmpty }

    public func matches(_ topic: Topic) -> Bool {
        if isEmpty { return true }
        let topicLabels = Set(topic.labels.map { Self.normalised($0.title) })
        let wantedLabels = Set(labels.map(Self.normalised))
        let topicMarkers = Set(topic.markers.map { Self.normalised($0.markerId) })
        let wantedMarkers = Set(markerIds.map(Self.normalised))
        if matchAll {
            return wantedLabels.isSubset(of: topicLabels)
                && wantedMarkers.isSubset(of: topicMarkers)
        }
        return !wantedLabels.isDisjoint(with: topicLabels)
            || !wantedMarkers.isDisjoint(with: topicMarkers)
    }

    private static func normalised(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Ids of topics that match, including free topics and topics hidden
    /// inside collapsed branches.
    public func matchingIds(in sheet: Sheet) -> Set<String> {
        var ids: Set<String> = []
        sheet.rootTopic.walk { topic in
            if matches(topic) { ids.insert(topic.id) }
        }
        return ids
    }

    /// Ids that should stay visible under this filter: every match plus
    /// its ancestor chain (so matches never float without context).
    /// With `includeDescendants`, a match also keeps its whole subtree.
    public func visibleIds(in sheet: Sheet,
                           includeDescendants: Bool = false) -> Set<String> {
        var visible: Set<String> = []
        func visit(_ topic: Topic, ancestors: [String]) {
            if matches(topic) {
                visible.insert(topic.id)
                visible.formUnion(ancestors)
                if includeDescendants {
                    topic.walk { visible.insert($0.id) }
                }
            }
            let path = ancestors + [topic.id]
            for child in topic.children + topic.detachedChildren {
                visit(child, ancestors: path)
            }
        }
        visit(sheet.rootTopic, ancestors: [])
        return visible
    }
}

extension Sheet {
    public func matchingTopicIds(_ filter: TopicFilter) -> Set<String> {
        filter.matchingIds(in: self)
    }

    /// Ancestor ids of a topic, root first, excluding the topic itself.
    /// Empty when the topic is the root or not in this sheet — check
    /// `rootTopic.find(id:)` to tell those apart.
    public func ancestorIds(of topicId: String) -> [String] {
        func search(_ topic: Topic, path: [String]) -> [String]? {
            if topic.id == topicId { return path }
            for child in topic.children + topic.detachedChildren {
                if let found = search(child, path: path + [topic.id]) {
                    return found
                }
            }
            return nil
        }
        return search(rootTopic, path: []) ?? []
    }
}
