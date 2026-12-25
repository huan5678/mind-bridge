import Foundation

// MARK: - Structure types

/// The nine XMind structure families. Structure is a per-branch property:
/// any topic may carry its own `structureClass`, so different branches of
/// one sheet can use different structures (mixed structures on one canvas).
public enum StructureType: String, Equatable, Sendable, CaseIterable {
    case mindMap      // 心智圖（左右展開）
    case logic        // 邏輯圖
    case brace        // 括弧圖
    case orgChart     // 組織圖
    case tree         // 樹狀圖
    case timeline     // 時間軸
    case fishbone     // 魚骨圖
    case treeTable    // 樹格圖
    case matrix       // 矩陣圖

    /// Default XMind `structureClass` identifier written for this structure.
    public var defaultStructureClass: String {
        switch self {
        case .mindMap: return "org.xmind.ui.map.clockwise"
        case .logic: return "org.xmind.ui.logic.right"
        case .brace: return "org.xmind.ui.brace.right"
        case .orgChart: return "org.xmind.ui.org-chart.down"
        case .tree: return "org.xmind.ui.tree.right"
        case .timeline: return "org.xmind.ui.timeline.horizontal"
        case .fishbone: return "org.xmind.ui.fishbone.leftHeaded"
        case .treeTable: return "org.xmind.ui.tree-table"
        case .matrix: return "org.xmind.ui.matrix"
        }
    }

    /// Best-effort mapping from an XMind `structureClass` string.
    /// The original string is always preserved on the topic, so an
    /// unrecognised variant still round-trips byte-for-byte in meaning.
    public init?(structureClass: String) {
        let s = structureClass.lowercased()
        if s.contains("map.") || s.hasSuffix(".map") { self = .mindMap }
        else if s.contains("logic") { self = .logic }
        else if s.contains("brace") { self = .brace }
        else if s.contains("org-chart") || s.contains("orgchart") || s.contains(".org.") { self = .orgChart }
        else if s.contains("timeline") { self = .timeline }
        else if s.contains("fishbone") { self = .fishbone }
        else if s.contains("tree-table") || s.contains("treetable") || s.contains("table") { self = .treeTable }
        else if s.contains("matrix") || s.contains("grid") { self = .matrix }
        else if s.contains("tree") { self = .tree }
        else { return nil }
    }
}

// MARK: - Small value types

public struct TopicPosition: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct Label: Equatable, Sendable {
    public var title: String
    /// Unknown fields when the label was stored as an object, not a string.
    public var rawFields: [String: JSONValue]
    public init(title: String, rawFields: [String: JSONValue] = [:]) {
        self.title = title
        self.rawFields = rawFields
    }
}

public struct Marker: Equatable, Sendable {
    /// e.g. "priority-1", "task-half", "flag-red", "star-yellow".
    public var markerId: String
    public var rawFields: [String: JSONValue]
    public init(markerId: String, rawFields: [String: JSONValue] = [:]) {
        self.markerId = markerId
        self.rawFields = rawFields
    }
}

public struct Note: Equatable, Sendable {
    public var plainText: String
    /// The full original `notes` object (html variant etc.) for passthrough.
    public var rawNotes: [String: JSONValue]
    public init(plainText: String, rawNotes: [String: JSONValue] = [:]) {
        self.plainText = plainText
        self.rawNotes = rawNotes
    }
}

/// A link from a topic to another topic (XMind topic link),
/// stored in the file as `href: "xmind:#<topicId>"`.
public struct TopicLink: Equatable, Sendable {
    public var targetTopicId: String
    public init(targetTopicId: String) { self.targetTopicId = targetTopicId }
}

public struct TopicStyle: Equatable, Sendable {
    public var id: String?
    /// Raw style properties, e.g. "svg:fill", "fo:font-size",
    /// "fo:font-family", "fo:font-weight", "fo:color", "shape-class".
    public var properties: [String: JSONValue]
    public var rawFields: [String: JSONValue]

    public init(id: String? = nil,
                properties: [String: JSONValue] = [:],
                rawFields: [String: JSONValue] = [:]) {
        self.id = id
        self.properties = properties
        self.rawFields = rawFields
    }

    public var fillColor: String? { properties["svg:fill"]?.stringValue }
    public var textColor: String? { properties["fo:color"]?.stringValue }
    public var fontFamily: String? { properties["fo:font-family"]?.stringValue }
    public var fontSize: Double? {
        if let n = properties["fo:font-size"]?.numberValue { return n }
        if let s = properties["fo:font-size"]?.stringValue {
            return Double(s.replacingOccurrences(of: "pt", with: ""))
        }
        return nil
    }
    public var isBold: Bool { properties["fo:font-weight"]?.stringValue == "bold" }
    /// e.g. "org.xmind.topicShape.roundedRect"
    public var shapeClass: String? { properties["shape-class"]?.stringValue }
}

public struct Relationship: Equatable, Sendable {
    public var id: String
    public var end1Id: String
    public var end2Id: String
    public var title: String
    public var rawFields: [String: JSONValue]
    public init(id: String, end1Id: String, end2Id: String, title: String = "",
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.end1Id = end1Id; self.end2Id = end2Id
        self.title = title; self.rawFields = rawFields
    }
}

public struct Boundary: Equatable, Sendable {
    public var id: String
    public var title: String
    /// XMind child-index range string, e.g. "(0,2)" = children 0...2 of the
    /// owning topic. Preserved verbatim; `childRange` parses it.
    public var range: String
    public var rawFields: [String: JSONValue]
    public init(id: String, title: String = "", range: String,
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.range = range; self.rawFields = rawFields
    }
    public var childRange: ClosedRange<Int>? { RangeString.parse(range) }
}

public struct Summary: Equatable, Sendable {
    public var id: String
    public var range: String
    /// Id of the summary topic (itself a topic in the tree, usually detached
    /// or a child marked as summary in XMind's model).
    public var topicId: String
    public var rawFields: [String: JSONValue]
    public init(id: String, range: String, topicId: String,
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.range = range; self.topicId = topicId; self.rawFields = rawFields
    }
    public var childRange: ClosedRange<Int>? { RangeString.parse(range) }
}

public enum RangeString {
    public static func parse(_ range: String) -> ClosedRange<Int>? {
        let trimmed = range.trimmingCharacters(in: CharacterSet(charactersIn: "() "))
        let parts = trimmed.split(separator: ",")
        if parts.count == 1, let v = Int(parts[0]) { return v...v }
        guard parts.count == 2, let lo = Int(parts[0]), let hi = Int(parts[1]), lo <= hi
        else { return nil }
        return lo...hi
    }
    public static func format(_ range: ClosedRange<Int>) -> String {
        "(\(range.lowerBound),\(range.upperBound))"
    }
}

// MARK: - Topic / Sheet / Workbook

public struct Topic: Equatable, Sendable {
    public var id: String
    public var title: String
    /// Attached children (normal branches).
    public var children: [Topic]
    /// Detached children — free topics (自由主題) floating on the canvas.
    /// On the root topic these are the sheet's free topics.
    public var detachedChildren: [Topic]
    public var labels: [Label]
    public var markers: [Marker]
    public var note: Note?
    /// External hyperlink, or a topic link when it has the `xmind:#` form.
    public var href: String?
    /// Original XMind structureClass string for this branch, if any.
    public var structureClass: String?
    public var collapsed: Bool
    /// Canvas position for free topics.
    public var position: TopicPosition?
    public var style: TopicStyle?
    public var boundaries: [Boundary]
    public var summaries: [Summary]
    /// Unknown JSON fields, preserved for lossless write-back.
    public var rawFields: [String: JSONValue]

    public init(id: String = Topic.makeId(),
                title: String = "",
                children: [Topic] = [],
                detachedChildren: [Topic] = [],
                labels: [Label] = [],
                markers: [Marker] = [],
                note: Note? = nil,
                href: String? = nil,
                structureClass: String? = nil,
                collapsed: Bool = false,
                position: TopicPosition? = nil,
                style: TopicStyle? = nil,
                boundaries: [Boundary] = [],
                summaries: [Summary] = [],
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.children = children
        self.detachedChildren = detachedChildren; self.labels = labels
        self.markers = markers; self.note = note; self.href = href
        self.structureClass = structureClass; self.collapsed = collapsed
        self.position = position; self.style = style
        self.boundaries = boundaries; self.summaries = summaries
        self.rawFields = rawFields
    }

    public var structure: StructureType? {
        get { structureClass.flatMap(StructureType.init(structureClass:)) }
        set { structureClass = newValue?.defaultStructureClass }
    }

    public var topicLink: TopicLink? {
        get {
            guard let href else { return nil }
            if href.hasPrefix("xmind:#") {
                return TopicLink(targetTopicId: String(href.dropFirst("xmind:#".count)))
            }
            return nil
        }
        set { href = newValue.map { "xmind:#\($0.targetTopicId)" } }
    }

    public var isFreeTopic: Bool { position != nil }

    /// Depth-first walk including detached children.
    public func walk(_ visit: (Topic) -> Void) {
        visit(self)
        children.forEach { $0.walk(visit) }
        detachedChildren.forEach { $0.walk(visit) }
    }

    public func find(id: String) -> Topic? {
        if self.id == id { return self }
        for child in children + detachedChildren {
            if let found = child.find(id: id) { return found }
        }
        return nil
    }

    public static func makeId() -> String {
        // XMind ids are 26-char alphanumeric; UUID-derived is fine for new topics.
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

public struct Sheet: Equatable, Sendable {
    public var id: String
    public var title: String
    public var rootTopic: Topic
    public var relationships: [Relationship]
    /// Sheet theme object, preserved verbatim.
    public var theme: JSONValue?
    public var rawFields: [String: JSONValue]

    public init(id: String = Topic.makeId(),
                title: String = "",
                rootTopic: Topic,
                relationships: [Relationship] = [],
                theme: JSONValue? = nil,
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.rootTopic = rootTopic
        self.relationships = relationships; self.theme = theme; self.rawFields = rawFields
    }

    /// Free topics live as detached children of the root topic.
    public var freeTopics: [Topic] { rootTopic.detachedChildren }
}

public enum WorkbookSourceFormat: Equatable, Sendable {
    case modernJSON
    case legacyXML
    case newDocument
}

public struct Workbook: Equatable, Sendable {
    public var sheets: [Sheet]
    public var activeSheetId: String?
    /// Original metadata.json fields (creator etc.), preserved on write.
    public var metadata: [String: JSONValue]
    /// Extra package entries (resources/, Thumbnails/…) preserved on write.
    public var extraEntries: [String: Data]
    public var sourceFormat: WorkbookSourceFormat

    public init(sheets: [Sheet],
                activeSheetId: String? = nil,
                metadata: [String: JSONValue] = [:],
                extraEntries: [String: Data] = [:],
                sourceFormat: WorkbookSourceFormat = .newDocument) {
        self.sheets = sheets
        self.activeSheetId = activeSheetId ?? sheets.first?.id
        self.metadata = metadata
        self.extraEntries = extraEntries
        self.sourceFormat = sourceFormat
    }
}
