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

    /// The directions Xmind offers for this structure; the first one is
    /// the default.
    public var variants: [(structureClass: String, name: String)] {
        switch self {
        case .mindMap: return [("org.xmind.ui.map.clockwise", "順時針"),
                               ("org.xmind.ui.map.anticlockwise", "逆時針"),
                               ("org.xmind.ui.map.unbalanced", "非平衡")]
        case .logic: return [("org.xmind.ui.logic.right", "向右"),
                             ("org.xmind.ui.logic.left", "向左")]
        case .brace: return [("org.xmind.ui.brace.right", "向右"),
                             ("org.xmind.ui.brace.left", "向左")]
        case .orgChart: return [("org.xmind.ui.org-chart.down", "向下"),
                                ("org.xmind.ui.org-chart.up", "向上")]
        case .tree: return [("org.xmind.ui.tree.right", "向右"),
                            ("org.xmind.ui.tree.left", "向左")]
        case .timeline: return [("org.xmind.ui.timeline.horizontal", "水平"),
                                ("org.xmind.ui.timeline.horizontal.up", "上方"),
                                ("org.xmind.ui.timeline.horizontal.down", "下方"),
                                ("org.xmind.ui.timeline.sided.horizontal", "上下交錯"),
                                ("org.xmind.ui.timeline.vertical", "垂直"),
                                ("org.xmind.ui.timeline.through.vertical", "垂直置中")]
        case .fishbone: return [("org.xmind.ui.fishbone.leftHeaded", "魚頭向左"),
                                ("org.xmind.ui.fishbone.rightHeaded", "魚頭向右")]
        case .treeTable: return [("org.xmind.ui.treetable", "標題在左"),
                                 ("org.xmind.ui.treetable.toptitle", "標題在上")]
        case .matrix: return [(defaultStructureClass, "")]
        }
    }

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
        case .treeTable: return "org.xmind.ui.treetable"
        case .matrix: return "org.xmind.ui.spreadsheet"
        }
    }

    /// Structure its branches use when they carry none of their own.
    public var childStructure: StructureType {
        switch self {
        case .mindMap, .timeline, .fishbone, .matrix: return .logic
        case .logic, .brace, .orgChart, .tree, .treeTable: return self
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
        else if s.contains("spreadsheet") || s.contains("matrix") || s.contains("grid") { self = .matrix }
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

/// Image shown in a topic. `src` is `xap:resources/<name>`, the data is
/// the workbook's extra entry `resources/<name>`.
public struct TopicImage: Equatable, Sendable {
    public var src: String
    public var width: Double?
    public var height: Double?
    /// "top" (default), "bottom", "left" or "right" of the title.
    public var align: String?
    public var rawFields: [String: JSONValue]
    /// Size of the picture itself, for one without a size in the file.
    public var naturalSize: LayoutSize?

    public init(src: String, width: Double? = nil, height: Double? = nil,
                align: String? = nil, rawFields: [String: JSONValue] = [:]) {
        self.src = src; self.width = width; self.height = height
        self.align = align; self.rawFields = rawFields
    }

    public init(entryName: String, width: Double, height: Double) {
        self.init(src: "xap:" + entryName, width: width, height: height)
    }

    /// Reads the size out of a PNG or SVG.
    static func naturalSize(of data: Data) -> LayoutSize? {
        if data.count > 24, data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            func number(_ at: Int) -> Double {
                data.dropFirst(at).prefix(4).reduce(0) { $0 * 256 + Double($1) }
            }
            return LayoutSize(width: number(16), height: number(20))
        }
        let head = String(decoding: data.prefix(2_000), as: UTF8.self)
        guard let start = head.range(of: "<svg") else { return nil }
        let tag = head[start.lowerBound...].prefix { $0 != ">" }
        func attribute(_ name: String) -> [Double] {
            guard let from = tag.range(of: " \(name)=\"") else { return [] }
            return tag[from.upperBound...].prefix { $0 != "\"" }.split { " ,".contains($0) }.compactMap {
                // MathJax sizes formulas in x-heights.
                $0.hasSuffix("ex") ? Double($0.dropLast(2)).map { $0 * 7.5 } : Double($0.replacingOccurrences(of: "px", with: ""))
            }
        }
        if let width = attribute("width").first, let height = attribute("height").first {
            return LayoutSize(width: width, height: height)
        }
        let box = attribute("viewBox")
        return box.count == 4 ? LayoutSize(width: box[2], height: box[3]) : nil
    }

    /// Package entry holding the image data.
    public var entryName: String? { Self.entryName(for: src) }

    /// Also used for attachments, whose `href` has the same form.
    public static func entryName(for reference: String) -> String? {
        reference.hasPrefix("xap:") ? String(reference.dropFirst(4)) : nil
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
    public var isBold: Bool { FontWeight.isBold(properties["fo:font-weight"]) ?? false }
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

/// Xmind writes weights as "bold"/"normal", "600" or 600.
enum FontWeight {
    static func isBold(_ value: JSONValue?) -> Bool? {
        guard let value else { return nil }
        if let number = value.numberValue ?? value.stringValue.flatMap(Double.init) {
            return number >= 600
        }
        switch value.stringValue {
        case "bold": return true
        case "normal": return false
        default: return nil
        }
    }
}

public enum RangeString {
    /// Range of a boundary around a topic together with all its children.
    public static let master = "master"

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
    /// Summary topics (概要), referenced by `summaries[].topicId`.
    public var summaryTopics: [Topic]
    /// Callouts (標註) attached to this topic.
    public var callouts: [Topic]
    public var image: TopicImage?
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
                summaryTopics: [Topic] = [],
                callouts: [Topic] = [],
                image: TopicImage? = nil,
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.children = children
        self.detachedChildren = detachedChildren; self.labels = labels
        self.summaryTopics = summaryTopics; self.callouts = callouts; self.image = image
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

    /// Every topic directly below this one, of any kind.
    public var allChildren: [Topic] {
        children + detachedChildren + summaryTopics + callouts
    }

    /// Depth-first walk over the whole subtree, all kinds of children.
    public func walk(_ visit: (Topic) -> Void) {
        visit(self)
        allChildren.forEach { $0.walk(visit) }
    }

    public func find(id: String) -> Topic? {
        if self.id == id { return self }
        for child in allChildren {
            if let found = child.find(id: id) { return found }
        }
        return nil
    }

    /// The topic whose child (of any kind) has this id.
    public func parent(of id: String) -> Topic? {
        for child in allChildren {
            if child.id == id { return self }
            if let found = child.parent(of: id) { return found }
        }
        return nil
    }

    mutating func inChildLists(_ body: (inout [Topic]) -> Bool) -> Bool {
        body(&children) || body(&detachedChildren)
            || body(&summaryTopics) || body(&callouts)
    }

    /// Change the topic with this id in place; false when it is not here.
    @discardableResult
    public mutating func update(id: String, _ change: (inout Topic) -> Void) -> Bool {
        if self.id == id { change(&self); return true }
        return inChildLists { list in
            for index in list.indices where list[index].update(id: id, change) { return true }
            return false
        }
    }

    /// Levels a map may have; the parser reads a little more.
    public static let maxDepth = 400

    public func isDeeper(than levels: Int) -> Bool {
        levels <= 0 || allChildren.contains { $0.isDeeper(than: levels - 1) }
    }

    /// Change every topic in the subtree, this one included.
    public mutating func updateAll(_ change: (inout Topic) -> Void) {
        change(&self)
        _ = inChildLists { list in
            for index in list.indices { list[index].updateAll(change) }
            return false
        }
    }

    /// Take a topic out of the tree. Boundary and summary ranges of its
    /// parent follow the children they covered; a summary whose topic or
    /// whole range is gone goes too.
    @discardableResult
    public mutating func remove(id: String) -> Topic? {
        if let index = children.firstIndex(where: { $0.id == id }) {
            shiftRanges(removing: index)
            return children.remove(at: index)
        }
        if let index = summaryTopics.firstIndex(where: { $0.id == id }) {
            summaries.removeAll { $0.topicId == id }
            return summaryTopics.remove(at: index)
        }
        var removed: Topic?
        _ = inChildLists { list in
            if let index = list.firstIndex(where: { $0.id == id }) {
                removed = list.remove(at: index)
                return true
            }
            for index in list.indices {
                removed = list[index].remove(id: id)
                if removed != nil { return true }
            }
            return false
        }
        return removed
    }

    /// Insert an attached child, keeping boundary / summary ranges on the
    /// same children. Inserting inside a range grows it.
    public mutating func insertChild(_ topic: Topic, at index: Int) {
        let index = min(max(index, 0), children.count)
        children.insert(topic, at: index)
        func shifted(_ range: String) -> String {
            guard let r = RangeString.parse(range) else { return range }
            let lower = r.lowerBound >= index ? r.lowerBound + 1 : r.lowerBound
            let upper = r.upperBound >= index ? r.upperBound + 1 : r.upperBound
            return RangeString.format(lower...upper)
        }
        for i in boundaries.indices { boundaries[i].range = shifted(boundaries[i].range) }
        for i in summaries.indices { summaries[i].range = shifted(summaries[i].range) }
    }

    private mutating func shiftRanges(removing index: Int) {
        /// nil when nothing is left of the range.
        func shifted(_ range: String) -> String? {
            guard let r = RangeString.parse(range) else { return range }
            let lower = r.lowerBound > index ? r.lowerBound - 1 : r.lowerBound
            let upper = r.upperBound >= index ? r.upperBound - 1 : r.upperBound
            return lower <= upper ? RangeString.format(lower...upper) : nil
        }
        boundaries = boundaries.compactMap { boundary in
            shifted(boundary.range).map { var copy = boundary; copy.range = $0; return copy }
        }
        summaries = summaries.compactMap { summary in
            shifted(summary.range).map { var copy = summary; copy.range = $0; return copy }
        }
        let kept = Set(summaries.map(\.topicId))
        summaryTopics.removeAll { !kept.contains($0.id) }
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
    public var zones: [Zone]
    /// Sheet theme object, preserved verbatim.
    public var theme: JSONValue?
    public var rawFields: [String: JSONValue]

    public init(id: String = Topic.makeId(),
                title: String = "",
                rootTopic: Topic,
                relationships: [Relationship] = [],
                zones: [Zone] = [],
                theme: JSONValue? = nil,
                rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.rootTopic = rootTopic; self.zones = zones
        self.relationships = relationships; self.theme = theme; self.rawFields = rawFields
    }

    /// Structure a topic's children are laid out with: its own, or the one
    /// that comes down from its ancestors.
    public func effectiveStructure(of topicId: String) -> StructureType {
        func search(_ node: Topic, inherited: StructureType) -> StructureType? {
            let own = node.structure ?? inherited
            if node.id == topicId { return own }
            for child in node.children {
                if let found = search(child, inherited: own.childStructure) { return found }
            }
            for other in node.detachedChildren + node.summaryTopics + node.callouts {
                if let found = search(other, inherited: .logic) { return found }
            }
            return nil
        }
        return search(rootTopic, inherited: .mindMap) ?? .mindMap
    }

    /// The sheet for formats that only know an outline: summaries and
    /// callouts become children, marked as what they are.
    public var asPlainOutline: Sheet {
        func convert(_ topic: Topic) -> Topic {
            var topic = topic
            func marked(_ kind: String, _ topics: [Topic]) -> [Topic] {
                topics.map { var copy = $0; copy.title = kind + "：" + copy.title; return copy }
            }
            topic.children = (topic.children + marked("概要", topic.summaryTopics)
                              + marked("標註", topic.callouts)).map(convert)
            topic.detachedChildren = topic.detachedChildren.map(convert)
            topic.summaryTopics = []
            topic.callouts = []
            return topic
        }
        var copy = self
        copy.rootTopic = convert(rootTopic)
        return copy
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
    /// Set for a file that needs a password.
    public var protection: FileProtection?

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
