import Foundation

/// A titled area of the sheet that free topics lie in (專區).
public struct Zone: Equatable, Sendable {
    public var id: String
    public var title: String {
        didSet { if title != oldValue { rawFields["attributedTitle"] = nil } }
    }
    /// In map coordinates, without the title above it.
    public var frame: LayoutRect
    /// Free topics that belong to it.
    public var topicIds: [String]
    /// Only the title is shown.
    public var isFolded: Bool
    /// As large as what it holds; `frame` then only counts while empty.
    public var fitsContent: Bool
    public var rawFields: [String: JSONValue]

    public init(id: String = Topic.makeId(), title: String, frame: LayoutRect, topicIds: [String] = [],
                isFolded: Bool = false, fitsContent: Bool = false, rawFields: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.frame = frame; self.topicIds = topicIds
        self.isFolded = isFolded; self.fitsContent = fitsContent; self.rawFields = rawFields
    }

    private static let known: Set<String> = ["id", "title", "position", "size", "items", "folded", "autoFitContent"]

    init?(json: JSONValue) {
        guard let object = json.objectValue, let id = object["id"]?.stringValue else { return nil }
        func number(_ key: String, _ field: String) -> Double? { object[key]?[field]?.numberValue }
        self.init(id: id, title: object["title"]?.stringValue ?? "",
                  frame: LayoutRect(
                    origin: LayoutPoint(x: number("position", "x") ?? 0, y: number("position", "y") ?? 0),
                    size: LayoutSize(width: max(number("size", "width") ?? 100, 20),
                                     height: max(number("size", "height") ?? 100, 20))),
                  topicIds: object["items"]?.arrayValue?.compactMap(\.stringValue) ?? [],
                  isFolded: object["folded"]?.boolValue ?? false,
                  fitsContent: object["autoFitContent"]?.boolValue ?? false,
                  rawFields: object.filter { !Self.known.contains($0.key) })
    }

    var json: JSONValue {
        var object = rawFields
        object["id"] = .string(id)
        if !title.isEmpty { object["title"] = .string(title) }
        object["position"] = .object(["x": .number(frame.minX), "y": .number(frame.minY)])
        object["size"] = .object(["width": .number(frame.size.width), "height": .number(frame.size.height)])
        if !topicIds.isEmpty { object["items"] = .array(topicIds.map(JSONValue.string)) }
        object["folded"] = .bool(isFolded)
        object["autoFitContent"] = .bool(fitsContent)
        return .object(object)
    }
}

/// Where a zone is drawn.
public struct ZoneFrame: Equatable, Sendable {
    public var zoneId: String
    /// Without the title; of a folded zone only its place counts.
    public var frame: LayoutRect
    public var isFolded: Bool

    /// Room for the title, from its upper edge to that of the zone.
    public static let titleHeight = 32.0
}

extension Sheet {
    /// Free topics that are out of sight in a folded zone.
    var topicIdsInFoldedZones: Set<String> { Set(zones.filter(\.isFolded).flatMap(\.topicIds)) }

    /// Only free topics can be in a zone, each in one.
    public mutating func tidyZones() {
        guard !zones.isEmpty else { return }
        var free = Set(rootTopic.detachedChildren.map(\.id))
        for index in zones.indices { zones[index].topicIds.removeAll { free.remove($0) == nil } }
    }

    /// Topics go to the zone they were put down in, or out of all.
    public mutating func assignZones(to ids: Set<String>, centers: [String: LayoutPoint]) {
        guard !zones.isEmpty else { return }
        for index in zones.indices { zones[index].topicIds.removeAll(where: ids.contains) }
        for id in ids.sorted() {
            guard let center = centers[id], let index = zones.indices.filter({ index in
                let frame = zones[index].frame
                return !zones[index].isFolded && center.x >= frame.minX && center.x <= frame.maxX
                    && center.y >= frame.minY && center.y <= frame.maxY
            }).min(by: { zones[$0].frame.size.width < zones[$1].frame.size.width }) else { continue }
            zones[index].topicIds.append(id)
        }
        tidyZones()
    }

    /// Move a zone with everything in it.
    public mutating func moveZone(id: String, dx: Double, dy: Double) {
        guard let index = zones.firstIndex(where: { $0.id == id }) else { return }
        zones[index].frame.origin.x += dx
        zones[index].frame.origin.y += dy
        let inside = Set(zones[index].topicIds)
        for index in rootTopic.detachedChildren.indices where inside.contains(rootTopic.detachedChildren[index].id) {
            guard let position = rootTopic.detachedChildren[index].position else { continue }
            rootTopic.detachedChildren[index].position = TopicPosition(x: position.x + dx, y: position.y + dy)
        }
    }

    public func style(of zone: Zone) -> MarkStyle {
        var style = MarkStyle(own: zone.rawFields, theme: theme?["zone"],
                              defaults: ["border-line-color": "#000000", "border-line-width": "1"],
                              linePrefix: "border-")
        let own = zone.rawFields["style"]?["properties"]
        let fill = own?["svg:fill"] ?? theme?["zone"]?["properties"]?["svg:fill"] ?? .string("#FFFFFF33")
        style.fill = (own?["fill-pattern"] ?? theme?["zone"]?["properties"]?["fill-pattern"])?.stringValue == "none"
            ? nil : SheetStyles.color(fill, over: SheetStyles.background(of: self))
        return style
    }
}
