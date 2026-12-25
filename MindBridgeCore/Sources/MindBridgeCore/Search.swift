import Foundation

public enum SearchField: String, Equatable, Sendable {
    case title
    case note
    case label
}

/// One search result. `path` is the title chain from the root to the hit
/// (inclusive), `pathIds` the matching id chain, and
/// `collapsedAncestorIds` lists collapsed ancestors the UI must expand
/// before the hit becomes visible.
public struct SearchHit: Equatable, Sendable {
    public var topicId: String
    public var sheetId: String
    public var title: String
    public var path: [String]
    public var pathIds: [String]
    public var matchedFields: Set<SearchField>
    public var collapsedAncestorIds: [String]

    public init(topicId: String, sheetId: String, title: String,
                path: [String], pathIds: [String],
                matchedFields: Set<SearchField>,
                collapsedAncestorIds: [String]) {
        self.topicId = topicId
        self.sheetId = sheetId
        self.title = title
        self.path = path
        self.pathIds = pathIds
        self.matchedFields = matchedFields
        self.collapsedAncestorIds = collapsedAncestorIds
    }
}

public struct SearchOptions: Sendable {
    public var caseSensitive: Bool
    public var includeNotes: Bool
    public var includeLabels: Bool
    public init(caseSensitive: Bool = false,
                includeNotes: Bool = true,
                includeLabels: Bool = true) {
        self.caseSensitive = caseSensitive
        self.includeNotes = includeNotes
        self.includeLabels = includeLabels
    }
}

/// Full-text search over titles, notes and labels. Pure functions;
/// results are in sheet order, depth-first within a sheet, and include
/// free topics and topics inside collapsed branches.
public enum TopicSearch {
    public static func search(_ query: String, in workbook: Workbook,
                              options: SearchOptions = SearchOptions()) -> [SearchHit] {
        workbook.sheets.flatMap { search(query, in: $0, options: options) }
    }

    public static func search(_ query: String, in sheet: Sheet,
                              options: SearchOptions = SearchOptions()) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        func contains(_ haystack: String) -> Bool {
            options.caseSensitive
                ? haystack.contains(needle)
                : haystack.range(of: needle, options: .caseInsensitive) != nil
        }
        var hits: [SearchHit] = []
        func visit(_ topic: Topic, path: [String], pathIds: [String],
                   collapsedAncestors: [String]) {
            var fields: Set<SearchField> = []
            if contains(topic.title) { fields.insert(.title) }
            if options.includeNotes, let note = topic.note,
               contains(note.plainText) {
                fields.insert(.note)
            }
            if options.includeLabels,
               topic.labels.contains(where: { contains($0.title) }) {
                fields.insert(.label)
            }
            if !fields.isEmpty {
                hits.append(SearchHit(
                    topicId: topic.id, sheetId: sheet.id, title: topic.title,
                    path: path + [topic.title], pathIds: pathIds + [topic.id],
                    matchedFields: fields,
                    collapsedAncestorIds: collapsedAncestors))
            }
            let childCollapsed = topic.collapsed
                ? collapsedAncestors + [topic.id] : collapsedAncestors
            for child in topic.children + topic.detachedChildren {
                visit(child, path: path + [topic.title],
                      pathIds: pathIds + [topic.id],
                      collapsedAncestors: childCollapsed)
            }
        }
        visit(sheet.rootTopic, path: [], pathIds: [], collapsedAncestors: [])
        return hits
    }
}
