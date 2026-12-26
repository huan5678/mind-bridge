import Foundation

// Settings of a whole sheet, stored where Xmind keeps them, so that both
// apps show the same map.

extension Dictionary where Key == String, Value == JSONValue {
    /// Content of an extension in the raw fields of a topic or sheet; nil
    /// removes it.
    subscript(extension provider: String) -> JSONValue? {
        get {
            self["extensions"]?.arrayValue?
                .first { $0["provider"]?.stringValue == provider }?["content"]
        }
        set {
            var list = self["extensions"]?.arrayValue ?? []
            let index = list.firstIndex { $0["provider"]?.stringValue == provider }
            if let newValue {
                var entry = index.flatMap { list[$0].objectValue } ?? ["provider": .string(provider)]
                entry["content"] = newValue
                if let index { list[index] = .object(entry) } else { list.append(.object(entry)) }
            } else if let index {
                list.remove(at: index)
            }
            self["extensions"] = list.isEmpty ? nil : .array(list)
        }
    }
}

extension Sheet {
    // MARK: Theme

    /// Background, branch colours and so on: the sheet's own, where Xmind
    /// puts what is changed by hand, over its theme's.
    public var mapProperties: [String: JSONValue] {
        (theme?["map"]?["properties"]?.objectValue ?? [:])
            .merging(rawFields["style"]?["properties"]?.objectValue ?? [:]) { $1 }
    }

    /// A new value in the theme only shows without an own one over it.
    mutating func dropOwnMapProperties(_ keys: some Sequence<String>) {
        guard var style = rawFields["style"]?.objectValue,
              var properties = style["properties"]?.objectValue else { return }
        for key in keys { properties[key] = nil }
        style["properties"] = .object(properties)
        rawFields["style"] = properties.isEmpty ? nil : .object(style)
    }

    func themeProperty(_ topicClass: String, _ key: String) -> String? {
        (topicClass == "map" ? mapProperties[key]
            : theme?[topicClass]?["properties"]?[key])?.stringValue
    }

    /// Set properties of one class of the theme ("map", "global" …); nil
    /// removes one.
    public mutating func setTheme(_ topicClass: String, _ values: [String: String?]) {
        var object = theme?.objectValue ?? [:]
        var part = object[topicClass]?.objectValue ?? ["id": .string(Topic.makeId())]
        var properties = part["properties"]?.objectValue ?? [:]
        for (key, value) in values { properties[key] = value.map(JSONValue.string) }
        part["properties"] = .object(properties)
        object[topicClass] = properties.isEmpty ? nil : .object(part)
        theme = object.isEmpty ? nil : .object(object)
        if topicClass == "map" { dropOwnMapProperties(values.keys) }
    }

    /// Look of all topics at once, over the theme's. Setting one takes
    /// back what single topics had, as in Xmind; each can differ again
    /// afterwards.
    private mutating func setGlobal(_ key: String, _ value: String?) {
        if value != nil {
            rootTopic.updateAll { topic in
                guard topic.style?.properties[key] != nil else { return }
                topic.style?.properties[key] = nil
                if topic.style?.properties.isEmpty == true { topic.style = nil }
            }
            // Classes that had opted out of the global value.
            for (topicClass, part) in theme?.objectValue ?? [:]
            where part["properties"]?["global_" + key] != nil {
                setTheme(topicClass, ["global_" + key: nil])
            }
        }
        setTheme("global", [key: value])
    }

    public var globalFont: String? {
        get { SheetStyles.fontFamily(theme?["global"]?["properties"]?["fo:font-family"]) }
        set { setGlobal("fo:font-family", newValue) }
    }

    public var globalLineWidth: Double? {
        get { SheetStyles.number(theme?["global"]?["properties"]?["line-width"]) }
        set { setGlobal("line-width", newValue.map { "\(Int($0))pt" }) }
    }

    /// Colours the main branches take in turn; empty: all in one colour.
    public var branchColors: [String] {
        get { SheetStyles.palette(themeProperty("map", "multi-line-colors")) }
        set {
            // What to go back to, in Xmind as well.
            if newValue.isEmpty, themeProperty("map", "color-list") == nil, !branchColors.isEmpty {
                setTheme("map", ["color-list": branchColors.joined(separator: " ")])
            }
            setTheme("map", ["multi-line-colors": newValue.isEmpty ? "none"
                             : newValue.joined(separator: " ")])
            guard !newValue.isEmpty else {
                // Left to itself, Xmind derives a pale text colour from
                // the one line colour.
                if ["inherited", nil].contains(themeProperty("subTopic", "fo:color")) {
                    setTheme("subTopic", ["fo:color": SheetStyles.text(on: themeBackgroundColor ?? "#FFFFFF")])
                }
                return
            }
            // Colours fixed by the theme would hide those of the branches.
            for topicClass in ["mainTopic", "subTopic"] {
                for key in ["svg:fill", "fo:color"] where themeProperty(topicClass, key) != nil {
                    setTheme(topicClass, [key: "inherited"])
                }
            }
        }
    }

    /// Branch colours that go with the theme, for switching them on.
    public var suggestedBranchColors: [String] {
        let background = themeBackgroundColor ?? "#FFFFFF"
        let taken = [background, SheetStyles.color(theme?["centralTopic"]?["properties"]?["svg:fill"])]
        let listed = SheetStyles.palette(themeProperty("map", "color-list")).filter {
            !taken.contains($0) && HexColor.contrast($0, background) > 1.4
        }
        if listed.count >= 2 { return listed }
        return (theme?["id"]?.stringValue.flatMap(Themes.theme(id:)) ?? Themes.classic).branchColors
    }

    // MARK: Layout and display

    /// Xmind's "allow topics to overlap"; off, free topics make way.
    public var allowsOverlap: Bool {
        get { rawFields["topicOverlapping"]?.stringValue == "overlap" }
        set { rawFields["topicOverlapping"] = newValue ? .string("overlap") : nil }
    }

    /// Smaller gaps and paddings.
    public var isCompact: Bool {
        get { rawFields["compactLayoutModeLevel"]?.stringValue == "Second" }
        set { rawFields["compactLayoutModeLevel"] = newValue ? .string("Second") : nil }
    }

    /// Topics of one level are all as wide as the widest of them.
    public var alignsWidths: Bool {
        get {
            (rootTopic.style?.properties["alignment-by-level"]?.stringValue
                ?? themeProperty("centralTopic", "alignment-by-level")) == "actived"
        }
        set {
            if rootTopic.style == nil { rootTopic.style = TopicStyle(id: Topic.makeId()) }
            rootTopic.style?.properties["alignment-by-level"] = .string(newValue ? "actived" : "inactived")
        }
    }

    /// Notes are written out in their topics instead of behind an icon.
    public var showsNotes: Bool {
        get { rawFields["topicNotesDisplay"]?.stringValue == "block" }
        set {
            rawFields["topicNotesDisplay"] = .string(newValue ? "block" : "icon")
            // It is for all: no topic keeps a setting of its own.
            rootTopic.updateAll { $0.rawFields["notesDisplay"] = nil }
        }
    }

    /// Free topics take the branch colours in turn.
    public var colorsFreeTopics: Bool {
        get { rawFields["floatingTopicAutoColor"]?.stringValue == "follow-color-theme" }
        set {
            rawFields["floatingTopicAutoColor"] = newValue ? .string("follow-color-theme") : nil
            guard newValue else { return }
            for index in rootTopic.detachedChildren.indices {
                rootTopic.detachedChildren[index].style?.properties["svg:fill"] = nil
            }
            if themeProperty("floatingTopic", "fo:color") != nil {
                setTheme("floatingTopic", ["fo:color": "inherited"])
            }
        }
    }

    /// Ids of the topics on the level of `id`, itself included. Free
    /// topics, summaries and callouts have no level.
    public func level(of id: String) -> [String] {
        var level = [rootTopic]
        while !level.isEmpty {
            if level.contains(where: { $0.id == id }) { return level.map(\.id) }
            level = level.flatMap(\.children)
        }
        return []
    }

    // MARK: Watermark

    public var watermark: Watermark? {
        get { rawFields[extension: Watermark.provider]?.objectValue.flatMap(Watermark.init(content:)) }
        set {
            rawFields[extension: Watermark.provider] = newValue.map { .object($0.content) }
            guard let newValue, var list = rawFields["extensions"]?.arrayValue,
                  let index = list.firstIndex(where: { $0["provider"]?.stringValue == Watermark.provider }),
                  var entry = list[index].objectValue else { return }
            entry["resourceRefs"] = newValue.isImage ? newValue.source.map { .array([.string($0)]) } : nil
            list[index] = .object(entry)
            rawFields["extensions"] = .array(list)
        }
    }
}

/// Text or picture repeated behind the map. What was never set has
/// Xmind's default and stays out of the file.
public struct Watermark: Equatable, Sendable {
    static let provider = "org.xmind.ui.watermark"

    public enum Density: String, CaseIterable, Sendable { case sparse, normal, dense }

    var content: [String: JSONValue]

    public init(text: String) { content = ["kind": .string("text"), "text": .string(text)] }

    public init(imageSource: String, width: Double, height: Double) {
        content = ["kind": .string("image"), "src": .string(imageSource),
                   "imageWidth": .number(width), "imageHeight": .number(height),
                   // Xmind starts pictures at 64 points.
                   "imageScale": .number(min(1, 64 / max(width, height, 1)))]
    }

    init?(content: [String: JSONValue]) {
        guard ["text", "image"].contains(content["kind"]?.stringValue) else { return nil }
        self.content = content
    }

    private func number(_ key: String, _ standard: Double, _ range: ClosedRange<Double>) -> Double {
        guard let value = content[key]?.numberValue, value.isFinite else { return standard }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    public var isImage: Bool { content["kind"]?.stringValue == "image" }
    /// "xap:resources/…"
    public var source: String? { content["src"]?.stringValue }
    public var text: String {
        get { content["text"]?.stringValue ?? "" }
        set { content["text"] = .string(newValue) }
    }
    public var fontFamily: String? { content["fontFamily"]?.stringValue }
    public var fontSize: Double {
        get { number("fontSize", 22, 4...400) }
        set { content["fontSize"] = .number(newValue) }
    }
    public var isBold: Bool { number("fontWeight", 400, 1...1000) >= 600 }
    /// nil: a shade of the background.
    public var color: String? {
        get { SheetStyles.color(content["color"]) }
        set { content["color"] = newValue.map(JSONValue.string) }
    }
    public var opacity: Double {
        get { number("opacity", isImage ? 0.5 : 0.8, 0...1) }
        set { content["opacity"] = .number(newValue) }
    }
    public var degrees: Double {
        get { number("rotationDegrees", -30, -360...360) }
        set { content["rotationDegrees"] = .number(newValue) }
    }
    public var density: Density {
        get { content["density"]?.stringValue.flatMap(Density.init(rawValue:)) ?? .normal }
        set { content["density"] = .string(newValue.rawValue) }
    }
    public var imageScale: Double {
        get { number("imageScale", 1, 0.01...1) }
        set { content["imageScale"] = .number(newValue) }
    }
    public var imageSize: LayoutSize {
        let width = number("imageWidth", 120, 1...10_000)
        return LayoutSize(width: width * imageScale,
                          height: number("imageHeight", width, 1...10_000) * imageScale)
    }

    public func color(on background: String?) -> String {
        if let color { return color }
        guard let (r, g, b) = HexColor.components(background ?? "#FFFFFF") else { return "#D9DDE5" }
        if min(r, g, b) >= 240 / 255 { return "#D9DDE5" }
        let shift = HexColor.isDark(background ?? "#FFFFFF") ? 40.0 / 255 : -34.0 / 255
        return HexColor.string(r: r + shift, g: g + shift, b: b + shift)
    }

    /// Centres of the copies that touch `area`, for one of `size`: rows
    /// like brickwork, fixed to the middle of the map.
    public func centers(in area: LayoutRect, size: LayoutSize) -> [LayoutPoint] {
        let angle = degrees * .pi / 180, c = abs(cos(angle)), s = abs(sin(angle))
        let turned = LayoutSize(width: size.width * c + size.height * s,
                                height: size.width * s + size.height * c)
        let gap: (x: Double, y: Double) = switch density {
        case .sparse: (160, 170)
        case .normal: (70, 90)
        case .dense: (28, 40)
        }
        let stepX = turned.width + gap.x, stepY = turned.height + gap.y
        var points: [LayoutPoint] = []
        let rows = Int(((area.minY - turned.height / 2) / stepY).rounded(.up))
            ... max(Int(((area.minY - turned.height / 2) / stepY).rounded(.up)),
                    Int(((area.maxY + turned.height / 2) / stepY).rounded(.down)))
        for row in rows {
            let shift = row.isMultiple(of: 2) ? 0 : stepX / 2
            var x = ((area.minX - turned.width / 2 - shift) / stepX).rounded(.up) * stepX + shift
            while x <= area.maxX + turned.width / 2 {
                points.append(LayoutPoint(x: x, y: Double(row) * stepY))
                x += stepX
            }
        }
        return points
    }
}

// MARK: - Sides of an unbalanced map

extension MindMapSplit {
    /// The split after branches came, went or moved: as few as possible
    /// change sides, and new ones join the one before them.
    public func updated(for ids: [String]) -> Int {
        guard ids != childIds else { return count }
        let right = Set(childIds.prefix(count)), left = Set(childIds.dropFirst(count))
        // How many would be on the wrong side of each possible split.
        var wrong = [ids.filter(right.contains).count]
        for id in ids { wrong.append(wrong.last! + (left.contains(id) ? 1 : right.contains(id) ? -1 : 0)) }
        let first = wrong.firstIndex(of: wrong.min()!)!
        var last = first
        while last < ids.count, wrong[last + 1] == wrong[first] { last += 1 }
        // Between the sides new ones go right; at the very end only until
        // there are three, as Xmind does it.
        return last < ids.count ? last : max(first, min(3, last))
    }
}

extension Topic {
    static let unbalancedMap = "org.xmind.ui.map.unbalanced"

    public var isUnbalancedMap: Bool { structureClass == Self.unbalancedMap }

    /// Xmind's own count of branches on the right, for maps whose sides
    /// the user arranged; -1 there means "balance them".
    public var storedRightNumber: Int? {
        get {
            guard isUnbalancedMap else { return nil }
            let value = self[extension: Self.unbalancedMap]?.arrayValue?
                .first { $0["name"]?.stringValue == "right-number" }?["content"]
            let number = value?.numberValue.map { Int($0) } ?? value?.stringValue.flatMap { Int($0) }
            return number.flatMap { $0 >= 0 ? $0 : nil }
        }
        set {
            self[extension: Self.unbalancedMap] = newValue.map {
                .array([.object(["name": .string("right-number"), "content": .string("\($0)")])])
            }
        }
    }
}

// MARK: - Equal widths

/// Measures topics as wide as the widest of their level.
struct LevelMeasurer: TopicMeasuring {
    let base: any TopicMeasuring
    private var widths: [String: Double] = [:]

    init(_ base: any TopicMeasuring, root: Topic) {
        self.base = base
        var level = [(topic: root, structure: root.structure ?? .mindMap)]
        while !level.isEmpty {
            // Cells of a table are as wide as their column.
            let topics = level.filter { ![.treeTable, .matrix].contains($0.structure) }
            // Widths set by hand count alone, like in Xmind.
            let width = topics.compactMap { $0.topic.rawFields["customWidth"]?.numberValue }.max()
                ?? topics.map { base.measure($0.topic).width }.max()
            for (topic, _) in topics { widths[topic.id] = width }
            level = topics.flatMap { topic, structure in
                (topic.collapsed ? [] : topic.children).map {
                    ($0, $0.structure ?? structure.childStructure)
                }
            }
        }
    }

    func measure(_ topic: Topic) -> LayoutSize {
        let size = base.measure(topic)
        guard let width = widths[topic.id], width != size.width else { return size }
        if width > size.width { return LayoutSize(width: width, height: size.height) }
        var narrow = topic
        narrow.rawFields["customWidth"] = .number(width)
        return base.measure(narrow)
    }
}
