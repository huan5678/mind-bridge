import Foundation

// MARK: - Geometry (own types so the core has no CoreGraphics dependency)

public struct LayoutPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct LayoutSize: Equatable, Sendable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
}

public struct LayoutRect: Equatable, Sendable {
    public var origin: LayoutPoint
    public var size: LayoutSize
    public init(origin: LayoutPoint, size: LayoutSize) {
        self.origin = origin; self.size = size
    }
    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var center: LayoutPoint {
        LayoutPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }
    public func intersects(_ other: LayoutRect) -> Bool {
        minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
    }
    func offsetBy(dx: Double, dy: Double) -> LayoutRect {
        LayoutRect(origin: LayoutPoint(x: origin.x + dx, y: origin.y + dy), size: size)
    }
}

/// How a connector is drawn. Renderers should not switch on this: draw
/// `Connector.pathElements`, which is the same path for the canvas, the
/// thumbnail and every export format.
public enum ConnectorKind: String, Equatable, Sendable {
    case bezier    // smooth curve (mind map / logic)
    case central   // the same, starting inside the central topic of a mind map
    case elbow     // right-angle line with rounded corners (org chart / tree)
    case sharpElbow // the same without rounded corners
    case brace     // upper or lower half of a `{` around a group of children
    case diagonal  // fishbone bone, or a child's line off a bone
    case axisStem  // straight piece of a timeline axis / fishbone spine
    /// `}` beside a range of children (`start` … `end`, tip `control1`)
    /// and a line from the tip to the summary topic (`control2`).
    case summary
    case callout   // short line from a callout to its topic
}

public enum PathElement: Equatable, Sendable {
    case move(LayoutPoint)
    case line(LayoutPoint)
    case curve(LayoutPoint, control1: LayoutPoint, control2: LayoutPoint)
}

/// Line from a parent topic to a child topic. `control1`/`control2` are
/// Bézier control points for `.bezier` and the corners for `.elbow` and
/// `.brace`; straight kinds ignore them. A fishbone spine belongs to no
/// child, so it has `fromId == toId`.
public struct Connector: Equatable, Sendable {
    public var fromId: String
    public var toId: String
    public var start: LayoutPoint
    public var control1: LayoutPoint
    public var control2: LayoutPoint
    public var end: LayoutPoint
    public var kind: ConnectorKind = .bezier
    /// Of the corners of an `.elbow` or `.brace`.
    var cornerRadius = 8.0

    public init(fromId: String, toId: String, start: LayoutPoint, control1: LayoutPoint,
                control2: LayoutPoint, end: LayoutPoint, kind: ConnectorKind = .bezier) {
        self.fromId = fromId; self.toId = toId; self.start = start; self.end = end
        self.control1 = control1; self.control2 = control2; self.kind = kind
    }

    public var pathElements: [PathElement] {
        switch kind {
        case .bezier, .central:
            return [.move(start), .curve(end, control1: control1, control2: control2)]
        case .diagonal, .axisStem, .callout:
            return [.move(start), .line(end)]
        case .summary:
            // The spine runs halfway between the range's edge and the tip,
            // along whichever axis the range is stacked.
            let vertical = abs(end.y - start.y) >= abs(end.x - start.x)
            func onSpine(_ point: LayoutPoint) -> LayoutPoint {
                vertical ? LayoutPoint(x: (start.x + control1.x) / 2, y: point.y)
                         : LayoutPoint(x: point.x, y: (start.y + control1.y) / 2)
            }
            let middle = onSpine(control1)
            func half(from edge: LayoutPoint) -> [PathElement] {
                let corner = onSpine(edge)
                let radius = min(8, corner.distance(to: middle) / 2)
                return [.move(edge),
                        .curve(corner.moved(radius, towards: middle),
                               control1: corner, control2: corner),
                        .line(middle.moved(radius, towards: corner)),
                        .curve(control1, control1: middle, control2: middle)]
            }
            return half(from: start) + half(from: end) + [.move(control1), .line(control2)]
        case .sharpElbow:
            return [.move(start), .line(control1), .line(control2), .line(end)]
        case .elbow, .brace:
            var points = [start]
            for point in [control1, control2, end] where point != points.last {
                points.append(point)
            }
            var elements: [PathElement] = [.move(start)]
            for index in points.indices.dropFirst().dropLast() {
                let corner = points[index]
                let before = points[index - 1], after = points[index + 1]
                // Two corners share the segment between them.
                let radius = min(cornerRadius, corner.distance(to: before) / (index == 1 ? 1 : 2),
                                 corner.distance(to: after) / (index == points.count - 2 ? 1 : 2))
                elements.append(.line(corner.moved(radius, towards: before)))
                elements.append(.curve(corner.moved(radius, towards: after),
                                       control1: corner, control2: corner))
            }
            elements.append(.line(end))
            return elements
        }
    }

    /// Lines of an org chart: a short trunk all share, then slanted to
    /// above the child unless the shape is right-angled.
    private func shapedDownward(_ shape: LineStyle.Shape) -> Connector {
        var copy = self
        switch shape {
        case .roundedElbow: break
        case .elbow: copy.kind = .sharpElbow
        case .none: copy.end = start; copy.kind = .diagonal
        case .curve, .bight, .roundedfold, .fold, .straight:
            copy.control1.y = start.y + (end.y - start.y) * 0.2
            copy.control2.y = start.y + (end.y - start.y) * 0.65
            copy.kind = shape == .fold || shape == .straight ? .sharpElbow : .elbow
            copy.cornerRadius = 24
        }
        return copy
    }

    /// The same line in another shape. Only the free-form lines of a map,
    /// logic or org chart have a choice; the others are part of the
    /// structure.
    public func shaped(_ shape: LineStyle.Shape) -> Connector {
        if kind == .elbow, control1 != control2, control1.y == control2.y {
            return shapedDownward(shape)
        }
        guard kind == .bezier || kind == .central, shape != .curve else { return self }
        var copy = self
        let middleX = (start.x + end.x) / 2
        switch shape {
        case .curve: break
        case .none:
            copy.end = start; copy.kind = .diagonal
        case .straight:
            copy.kind = .diagonal
        case .elbow where kind == .central, .roundedElbow where kind == .central:
            // Out of the top or bottom, then level.
            copy.control1 = LayoutPoint(x: start.x, y: end.y)
            copy.control2 = copy.control1
            copy.kind = shape == .elbow ? .sharpElbow : .elbow
        case .elbow, .roundedElbow:
            copy.control1 = LayoutPoint(x: middleX, y: start.y)
            copy.control2 = LayoutPoint(x: middleX, y: end.y)
            copy.kind = shape == .elbow ? .sharpElbow : .elbow
        case .fold, .roundedfold:
            // Slanted first, then level into the topic.
            let knee = LayoutPoint(x: start.x + (end.x - start.x) * (kind == .central ? 0.75 : 0.55), y: end.y)
            copy.control1 = knee
            copy.control2 = knee
            copy.kind = shape == .fold ? .sharpElbow : .elbow
            copy.cornerRadius = 24
        case .bight where kind == .central: break
        case .bight:
            copy.control1 = LayoutPoint(x: start.x + (end.x - start.x) * 0.15, y: end.y)
            copy.control2 = LayoutPoint(x: start.x + (end.x - start.x) * 0.5, y: end.y)
        }
        return copy
    }

    fileprivate func mapPoints(_ transform: (LayoutPoint) -> LayoutPoint) -> Connector {
        Connector(fromId: fromId, toId: toId, start: transform(start),
                  control1: transform(control1), control2: transform(control2),
                  end: transform(end), kind: kind)
    }
}

private extension LayoutPoint {
    func distance(to other: LayoutPoint) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }

    func moved(_ length: Double, towards other: LayoutPoint) -> LayoutPoint {
        let total = distance(to: other)
        guard total > 0 else { return self }
        return LayoutPoint(x: x + (other.x - x) * length / total,
                           y: y + (other.y - y) * length / total)
    }
}

public struct LayoutResult: Equatable, Sendable {
    /// Frame per visible topic id. The root topic is centred on the
    /// origin in every structure, so switching structure or adding
    /// topics never moves it.
    public var frames: [String: LayoutRect]
    public var connectors: [Connector]
    public var bounds: LayoutRect
    /// Topics hidden because an ancestor is collapsed.
    public var hiddenTopicIds: Set<String>
    /// Topics that are table cells (tree table / matrix): drawn as
    /// square-cornered cells that share edges, not as separate nodes.
    public var cellTopicIds: Set<String> = []
    /// Table cells that hold a whole branch rather than one topic.
    public var tableBoxes: [LayoutRect] = []
    /// Column titles of a matrix (its children's labels).
    public var tableHeaders: [TableHeader] = []
    public var boundaries: [BoundaryFrame] = []
    public var zones: [ZoneFrame] = []
    /// How each mind map divided its branches, for `LayoutEngine.keeping`.
    public var splits: [String: MindMapSplit] = [:]
}

/// Main branches of a mind map and how many of them, from the first, are
/// on the starting side.
public struct MindMapSplit: Equatable, Sendable {
    public var childIds: [String]
    public var count: Int
}

public struct TableHeader: Equatable, Sendable {
    public var title: String
    public var frame: LayoutRect
}

/// Where a boundary (外框) is drawn.
public struct BoundaryFrame: Equatable, Sendable {
    public var ownerId: String
    public var boundaryId: String
    public var frame: LayoutRect
}

// MARK: - Measuring

public protocol TopicMeasuring: Sendable {
    func measure(_ topic: Topic) -> LayoutSize
}

/// Rough text estimator for tests/previews; the app injects real
/// CoreText-based measuring.
public struct EstimatedMeasurer: TopicMeasuring {
    public var fontSize: Double
    public init(fontSize: Double = 14) { self.fontSize = fontSize }
    public func measure(_ topic: Topic) -> LayoutSize {
        let size = topic.style?.fontSize ?? fontSize
        var textWidth = 0.0
        for scalar in topic.title.unicodeScalars {
            // CJK glyphs are roughly full-width, latin roughly half.
            textWidth += scalar.value > 0x2E7F ? size : size * 0.55
        }
        let lines = max(1, topic.title.split(separator: "\n").count)
        return LayoutSize(width: max(48, textWidth + 28),
                          height: Double(lines) * size * 1.5 + 14)
    }
}

public struct LayoutOptions: Sendable {
    public var horizontalGap: Double
    public var verticalGap: Double
    /// Distance from the timeline axis / fishbone spine to the nearest
    /// edge of an alternating branch block.
    public var axisGap: Double
    public init(horizontalGap: Double = 56, verticalGap: Double = 18,
                axisGap: Double = 40) {
        self.horizontalGap = horizontalGap
        self.verticalGap = verticalGap
        self.axisGap = axisGap
    }
}

// MARK: - Engine

/// Pure-function layout: Topic tree + measurer in, frames + connectors
/// out. The shapes follow what Xmind draws for the same structureClass:
/// mind map (both sides, clockwise from the top right), logic (rightward
/// curves), brace (rightward, `{` per group), org chart (downward, right
/// angles), tree (indented list below the parent), timeline (branches on
/// a horizontal axis, their children alternating above/below), fishbone
/// (head at the left, slanted bones in pairs), tree table (nested cells),
/// matrix (title row, then one row per branch).
/// A branch's own `structureClass` overrides the inherited structure,
/// so mixed structures on one canvas lay out per branch; collapsed
/// branches hide their descendants in every structure.
public struct LayoutEngine: Sendable {
    public var options: LayoutOptions
    /// Splits of the previous layout. Branches stay on their side while
    /// the main branches are the same, whatever happens inside them.
    public var keeping: [String: MindMapSplit]
    /// Everything below a topic that faces left.
    private var insideLeft: Set<String> = []
    public init(options: LayoutOptions = LayoutOptions(), keeping: [String: MindMapSplit] = [:]) {
        self.options = options
        self.keeping = keeping
    }

    public func layout(sheet: Sheet, measurer: any TopicMeasuring) -> LayoutResult {
        var engine = self
        if sheet.isCompact {
            engine.options.horizontalGap *= 0.6
            engine.options.verticalGap *= 0.5
            engine.options.axisGap *= 0.7
        }
        sheet.rootTopic.walk { topic in
            guard Self.facesLeft(topic) else { return }
            topic.children.forEach { child in child.walk { engine.insideLeft.insert($0.id) } }
        }
        return engine.place(sheet: sheet, measurer: sheet.alignsWidths
                            ? LevelMeasurer(measurer, root: sheet.rootTopic) : measurer)
    }

    private func place(sheet: Sheet, measurer: any TopicMeasuring) -> LayoutResult {
        var hidden: Set<String> = []
        collectHidden(sheet.rootTopic, into: &hidden)
        let map = layoutSubtree(sheet.rootTopic,
                                inherited: sheet.rootTopic.structure ?? .mindMap,
                                measurer: measurer)
        var result = Placed()
        let rootCentre = map.frames[sheet.rootTopic.id]?.center ?? LayoutPoint(x: 0, y: 0)
        result.add(map, dx: -rootCentre.x, dy: -rootCentre.y)

        // Free topics: honour stored position, otherwise stack below bounds.
        var fallbackY = (result.frames.values.map(\.maxY).max() ?? 0) + options.verticalGap * 2
        let folded = sheet.topicIdsInFoldedZones
        for free in sheet.freeTopics {
            if folded.contains(free.id) {
                free.walk { hidden.insert($0.id) }
                continue
            }
            collectHidden(free, into: &hidden)
            let sub = layoutSubtree(free, inherited: .logic, measurer: measurer)
            if let position = free.position, let frame = sub.frames[free.id] {
                // XMind stores the topic's centre, relative to the root's.
                let dx = position.x - frame.center.x, dy = position.y - frame.center.y
                result.add(sub, dx: dx, dy: dy + (sheet.allowsOverlap ? 0
                    : clearance(of: sub, dx: dx, dy: dy, from: result)))
            } else {
                result.add(sub, dx: -sub.bounds.minX, dy: fallbackY - sub.bounds.minY)
                fallbackY += sub.bounds.size.height + options.verticalGap
            }
        }

        let zones = sheet.zones.map { zone -> ZoneFrame in
            guard zone.fitsContent, !zone.isFolded else {
                return ZoneFrame(zoneId: zone.id, frame: zone.frame, isFolded: zone.isFolded)
            }
            var ids: Set<String> = []
            for topic in sheet.freeTopics where zone.topicIds.contains(topic.id) { topic.walk { ids.insert($0.id) } }
            var inside = Placed()
            inside.frames = result.frames.filter { ids.contains($0.key) }
            inside.boundaries = result.boundaries.filter { ids.contains($0.ownerId) }
            let area = inside.sealed().bounds
            return ZoneFrame(zoneId: zone.id, frame: inside.frames.isEmpty ? zone.frame : LayoutRect(
                origin: LayoutPoint(x: area.minX - 20, y: area.minY - 20),
                size: LayoutSize(width: area.size.width + 40, height: area.size.height + 40)), isFolded: false)
        }
        // The zones count for the size of the map, their titles included.
        result.boxes += zones.map { zone in
            LayoutRect(origin: LayoutPoint(x: zone.frame.minX, y: zone.frame.minY - ZoneFrame.titleHeight),
                       size: LayoutSize(width: zone.isFolded ? 120 : zone.frame.size.width,
                                        height: (zone.isFolded ? 0 : zone.frame.size.height) + ZoneFrame.titleHeight))
        }
        let bounds = result.sealed().bounds
        result.boxes.removeLast(zones.count)

        return LayoutResult(frames: result.frames, connectors: result.connectors,
                            bounds: bounds, hiddenTopicIds: hidden,
                            cellTopicIds: result.cells, tableBoxes: result.boxes,
                            tableHeaders: result.headers, boundaries: result.boundaries, zones: zones,
                            splits: result.splits)
    }

    /// How far a free topic moves up or down, away from the centre, to
    /// lie on nothing: another structure may need its place.
    private func clearance(of block: Placed, dx: Double, dy: Double, from placed: Placed) -> Double {
        let obstacles = placed.frames.values.map { $0 } + placed.boundaries.map(\.frame) + placed.boxes
        let down = block.bounds.center.y + dy >= 0
        var shift = 0.0
        for _ in 0..<2_000 {
            let own = block.frames.values.map {
                LayoutRect(origin: LayoutPoint(x: $0.minX + dx - 4, y: $0.minY + dy + shift - 4),
                           size: LayoutSize(width: $0.size.width + 8, height: $0.size.height + 8))
            }
            let hit = obstacles.filter { obstacle in own.contains { $0.intersects(obstacle) } }
            guard !hit.isEmpty else { break }
            shift = down ? hit.map(\.maxY).max()! + 14 - (block.bounds.minY + dy)
                         : hit.map(\.minY).min()! - 14 - (block.bounds.maxY + dy)
        }
        return shift
    }

    private func collectHidden(_ topic: Topic, into hidden: inout Set<String>) {
        if topic.collapsed {
            for child in topic.children { child.walk { hidden.insert($0.id) } }
        } else {
            topic.children.forEach { collectHidden($0, into: &hidden) }
        }
    }

    // MARK: Subtree layout

    private struct Placed {
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        var cells: Set<String> = []
        var boxes: [LayoutRect] = []
        var headers: [TableHeader] = []
        var boundaries: [BoundaryFrame] = []
        var splits: [String: MindMapSplit] = [:]
        /// Only valid once `sealed()`; `add` does not keep it up to date.
        var bounds = LayoutRect(origin: LayoutPoint(x: 0, y: 0),
                                size: LayoutSize(width: 0, height: 0))

        /// Merge another block, moved by (dx, dy). `mirrored` flips it
        /// left to right first (x' = dx - x), `upsideDown` top to bottom.
        mutating func add(_ other: Placed, dx: Double, dy: Double,
                          mirrored: Bool = false, upsideDown: Bool = false) {
            func move(_ rect: LayoutRect) -> LayoutRect {
                LayoutRect(origin: LayoutPoint(x: mirrored ? dx - rect.maxX : rect.minX + dx,
                                               y: upsideDown ? dy - rect.maxY : rect.minY + dy),
                           size: rect.size)
            }
            for (id, frame) in other.frames { frames[id] = move(frame) }
            boxes += other.boxes.map(move)
            headers += other.headers.map { TableHeader(title: $0.title, frame: move($0.frame)) }
            boundaries += other.boundaries.map {
                BoundaryFrame(ownerId: $0.ownerId, boundaryId: $0.boundaryId,
                              frame: move($0.frame))
            }
            cells.formUnion(other.cells)
            splits.merge(other.splits) { _, new in new }
            connectors += other.connectors.map { connector in
                connector.mapPoints {
                    LayoutPoint(x: mirrored ? dx - $0.x : $0.x + dx,
                                y: upsideDown ? dy - $0.y : $0.y + dy)
                }
            }
        }

        func flipped(mirrored: Bool, upsideDown: Bool) -> Placed {
            guard mirrored || upsideDown else { return self }
            var result = Placed()
            result.add(self, dx: 0, dy: 0, mirrored: mirrored, upsideDown: upsideDown)
            return result.sealed()
        }

        func sealed() -> Placed {
            var copy = self
            let rects = Array(frames.values) + boxes + headers.map(\.frame)
                + boundaries.map(\.frame)
            guard let first = rects.first else { return copy }
            var minX = first.minX, minY = first.minY, maxX = first.maxX, maxY = first.maxY
            for rect in rects {
                minX = min(minX, rect.minX); minY = min(minY, rect.minY)
                maxX = max(maxX, rect.maxX); maxY = max(maxY, rect.maxY)
            }
            copy.bounds = LayoutRect(origin: LayoutPoint(x: minX, y: minY),
                                     size: LayoutSize(width: maxX - minX, height: maxY - minY))
            return copy
        }
    }

    private func visibleChildren(_ topic: Topic) -> [Topic] {
        topic.collapsed ? [] : topic.children
    }

    /// True when the branch brings a structure of its own that differs
    /// from the one it sits in; it is then placed as one opaque block.
    private func hasOwnStructure(_ topic: Topic, inside structure: StructureType) -> Bool {
        guard let own = topic.structure, own != structure || flips(topic) != (false, false)
        else { return false }
        return !visibleChildren(topic).isEmpty
    }

    /// Structure classes such as "….logic.left" or "….org-chart.up" are
    /// the default direction mirrored or turned upside down.
    /// Inside a branch that faces left already, "left" changes nothing.
    private func flips(_ topic: Topic) -> (mirrored: Bool, upsideDown: Bool) {
        let name = topic.structureClass?.lowercased() ?? ""
        return (mirrored: Self.facesLeft(topic) && !insideLeft.contains(topic.id),
                upsideDown: name.contains("org-chart.up") || name.hasSuffix(".btt"))
    }

    private static func facesLeft(_ topic: Topic) -> Bool {
        let name = topic.structureClass?.lowercased() ?? ""
        return name.contains(".left") && !name.contains(".leftheaded")
            || name.contains("rightheaded") || name.hasSuffix(".rtl")
    }

    private func layoutSubtree(_ topic: Topic, inherited: StructureType,
                               measurer: any TopicMeasuring) -> Placed {
        let structure = topic.structure ?? inherited
        let flip = flips(topic)
        let block = addingMarks(to: layoutStructure(topic, structure: structure,
                                                    measurer: measurer),
                                of: topic, structure: structure, measurer: measurer)
        return addingCallouts(to: block.flipped(mirrored: flip.mirrored,
                                                upsideDown: flip.upsideDown),
                              of: topic, measurer: measurer)
    }

    // MARK: Boundaries, summaries, callouts

    private static let boundaryInset = 14.0
    /// Room above a boundary for the tab with its title.
    public static let boundaryTitleHeight = 26.0

    /// Lay out the children one by one, with room in their bounds for the
    /// parent's boundaries and summaries around them.
    private func layoutChildren(_ topic: Topic, _ children: [Topic],
                                inherited: StructureType, stackedVertically: Bool = true,
                                measurer: any TopicMeasuring) -> [Placed] {
        var blocks = children.map { layoutSubtree($0, inherited: inherited, measurer: measurer) }
        func grow(_ index: Int, left: Double = 0, top: Double = 0,
                  right: Double = 0, bottom: Double = 0) {
            let old = blocks[index].bounds
            blocks[index].bounds = LayoutRect(
                origin: LayoutPoint(x: old.minX - left, y: old.minY - top),
                size: LayoutSize(width: old.size.width + left + right,
                                 height: old.size.height + top + bottom))
        }
        let inset = Self.boundaryInset
        var headroom = 0.0
        for boundary in topic.boundaries {
            guard let range = boundary.childRange?.clamped(to: 0...max(0, blocks.count - 1)),
                  !blocks.isEmpty else { continue }
            let titleHeight = boundary.title.isEmpty ? 0 : Self.boundaryTitleHeight
            if stackedVertically {
                grow(range.lowerBound, top: inset + titleHeight)
                grow(range.upperBound, bottom: inset)
            } else {
                grow(range.lowerBound, left: inset)
                grow(range.upperBound, right: inset)
                for index in range { grow(index, bottom: inset) }
                headroom = max(headroom, titleHeight + 10)
            }
        }
        guard stackedVertically else {
            // All of them, so that siblings stay in one row.
            for index in blocks.indices { grow(index, top: headroom) }
            return blocks
        }
        for summary in topic.summaries {
            guard let range = summary.childRange?.clamped(to: 0...max(0, blocks.count - 1)),
                  !blocks.isEmpty,
                  let summaryTopic = topic.summaryTopics.first(where: { $0.id == summary.topicId })
            else { continue }
            let needed = layoutSubtree(summaryTopic, inherited: .logic,
                                       measurer: measurer).bounds.size.height
            let height = range.reduce(0) { $0 + blocks[$1].bounds.size.height }
            if needed > height {
                grow(range.lowerBound, top: (needed - height) / 2)
                grow(range.upperBound, bottom: (needed - height) / 2)
            }
        }
        return blocks
    }

    /// Area of the children in `range` with everything below them.
    private func extent(of children: ArraySlice<Topic>, in placed: Placed) -> LayoutRect? {
        var ids: Set<String> = []
        for child in children { child.walk { ids.insert($0.id) } }
        var part = Placed()
        part.frames = placed.frames.filter { ids.contains($0.key) }
        part.boundaries = placed.boundaries.filter { ids.contains($0.ownerId) }
        guard !part.frames.isEmpty else { return nil }
        return part.sealed().bounds
    }

    private func addingMarks(to block: Placed, of topic: Topic, structure: StructureType,
                             measurer: any TopicMeasuring) -> Placed {
        let children = visibleChildren(topic)
        guard !(topic.boundaries.isEmpty && topic.summaries.isEmpty) else { return block }
        var placed = block
        for boundary in topic.boundaries {
            let area: LayoutRect?
            if boundary.range == RangeString.master {
                area = block.bounds
            } else if !children.isEmpty, let range = boundary.childRange {
                area = extent(of: children[range.clamped(to: 0...(children.count - 1))],
                              in: block)
            } else {
                area = nil
            }
            guard let area else { continue }
            // Cells touch: around them there is no room for anything.
            let isTable = structure == .treeTable || structure == .matrix
            let inset = isTable ? 0 : Self.boundaryInset - 2
            // The title stands on the upper edge, in the room above it.
            let titleHeight = isTable || boundary.title.isEmpty ? 0 : Self.boundaryTitleHeight
            placed.boundaries.append(BoundaryFrame(
                ownerId: topic.id, boundaryId: boundary.id,
                frame: LayoutRect(
                    origin: LayoutPoint(x: area.minX - inset, y: area.minY - inset - titleHeight),
                    size: LayoutSize(width: area.size.width + inset * 2,
                                     height: area.size.height + inset * 2 + titleHeight))))
        }
        for summary in topic.summaries where !children.isEmpty {
            guard let range = summary.childRange?.clamped(to: 0...(children.count - 1)),
                  let summaryTopic = topic.summaryTopics.first(where: { $0.id == summary.topicId }),
                  let node = placed.frames[topic.id],
                  let area = extent(of: children[range], in: placed) else { continue }
            let sub = layoutSubtree(summaryTopic, inherited: .logic, measurer: measurer)
            let subNode = sub.frames[summaryTopic.id] ?? sub.bounds
            let gap = 10.0, reach = 18.0, tail = 16.0
            func mark(_ start: LayoutPoint, _ end: LayoutPoint,
                      tip: LayoutPoint, target: LayoutPoint) {
                placed.connectors.append(Connector(
                    fromId: topic.id, toId: summaryTopic.id, start: start,
                    control1: tip, control2: target, end: end, kind: .summary))
            }
            switch structure {
            case .orgChart, .timeline, .fishbone:
                // Siblings run left to right: the summary goes below them.
                let y = (structure == .orgChart ? area.maxY : block.bounds.maxY) + gap
                let dx = area.center.x - subNode.center.x
                placed.add(sub, dx: dx, dy: y + reach + tail - sub.bounds.minY)
                mark(LayoutPoint(x: area.minX, y: y), LayoutPoint(x: area.maxX, y: y),
                     tip: LayoutPoint(x: area.center.x, y: y + reach),
                     target: LayoutPoint(x: area.center.x, y: y + reach + tail))
            default:
                let isTable = structure == .treeTable || structure == .matrix
                let onLeft = structure == .mindMap && area.center.x < node.center.x
                let side = onLeft ? -1.0 : 1.0
                let x = isTable ? block.bounds.maxX + gap
                    : onLeft ? area.minX - gap : area.maxX + gap
                let nodeX = x + side * (reach + tail)
                placed.add(sub, dx: nodeX + (onLeft ? sub.bounds.minX : -sub.bounds.minX),
                           dy: area.center.y - subNode.center.y, mirrored: onLeft)
                mark(LayoutPoint(x: x, y: area.minY), LayoutPoint(x: x, y: area.maxY),
                     tip: LayoutPoint(x: x + side * reach, y: area.center.y),
                     target: LayoutPoint(x: nodeX, y: area.center.y))
            }
        }
        return placed.sealed()
    }

    /// Above the topic, or below it where the space above is taken.
    private func addingCallouts(to block: Placed, of topic: Topic, below: Bool = false,
                                measurer: any TopicMeasuring) -> Placed {
        guard !topic.callouts.isEmpty, let node = block.frames[topic.id] else { return block }
        var placed = block
        var bottom = node.minY - 14, top = node.maxY + 14
        for callout in topic.callouts {
            let sub = layoutSubtree(callout, inherited: .logic, measurer: measurer)
            // Centred, but not reaching into the children's column.
            let x = min(node.center.x - sub.bounds.size.width / 2,
                        node.maxX + options.horizontalGap / 2 - sub.bounds.size.width)
            placed.add(sub, dx: x - sub.bounds.minX,
                       dy: below ? top - sub.bounds.minY : bottom - sub.bounds.maxY)
            if let frame = placed.frames[callout.id] {
                let start = LayoutPoint(x: min(max(node.center.x, frame.minX + 12),
                                               frame.maxX - 12), y: below ? frame.minY : frame.maxY)
                let end = LayoutPoint(x: node.center.x, y: below ? node.maxY : node.minY)
                placed.connectors.append(straightConnector(
                    from: start, to: end, fromId: topic.id, toId: callout.id, kind: .callout))
            }
            bottom -= sub.bounds.size.height + 8
            top += sub.bounds.size.height + 8
        }
        return placed.sealed()
    }

    private func layoutStructure(_ topic: Topic, structure: StructureType,
                                 measurer: any TopicMeasuring) -> Placed {
        let size = measurer.measure(topic)
        let children = visibleChildren(topic)
        guard !children.isEmpty else {
            var leaf = Placed()
            leaf.frames[topic.id] = LayoutRect(origin: LayoutPoint(x: 0, y: 0), size: size)
            return leaf.sealed()
        }
        switch structure {
        case .mindMap:
            return layoutMindMap(topic, size: size, children: children, measurer: measurer)
        case .orgChart:
            return layoutDownward(topic, size: size, children: children, measurer: measurer)
        case .logic, .brace:
            return layoutRightward(topic, size: size, children: children,
                                   variant: structure, measurer: measurer)
        case .tree:
            return layoutHanging(topic, size: size, children: children,
                                 childStructure: .tree, above: false, measurer: measurer)
        case .timeline:
            return layoutTimeline(topic, size: size, children: children, measurer: measurer)
        case .fishbone:
            return layoutFishbone(topic, size: size, children: children, measurer: measurer)
        case .treeTable:
            return layoutTreeTable(topic, measurer: measurer)
        case .matrix:
            return layoutMatrix(topic, size: size, children: children, measurer: measurer)
        }
    }

    /// Children stacked vertically to the right of the parent, joined by
    /// curves (.logic) or grouped by a `{` (.brace). Descendants inherit
    /// the variant unless they carry their own structure.
    private func layoutRightward(_ topic: Topic, size: LayoutSize, children: [Topic],
                                 variant: StructureType,
                                 measurer: any TopicMeasuring) -> Placed {
        let blocks = layoutChildren(topic, children, inherited: variant, measurer: measurer)
        let vGap = variant == .brace ? options.verticalGap * 0.6 : options.verticalGap
        let hGap = variant == .brace ? 40 : options.horizontalGap
        let totalHeight = blocks.reduce(0) { $0 + $1.bounds.size.height }
            + vGap * Double(children.count - 1)
        // An only child is level with its parent, whatever hangs below it.
        let middle = children.count == 1
            ? blocks[0].frames[children[0].id].map { $0.center.y - blocks[0].bounds.minY } : nil
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: 0, y: (middle ?? totalHeight / 2) - size.height / 2), size: size)
        var placed = Placed()
        placed.frames[topic.id] = parentFrame
        var cursorY = 0.0
        for (child, block) in zip(children, blocks) {
            placed.add(block, dx: size.width + hGap - block.bounds.minX,
                       dy: cursorY - block.bounds.minY)
            cursorY += block.bounds.size.height + vGap
            if variant == .logic, let childFrame = placed.frames[child.id] {
                placed.connectors.append(horizontalConnector(
                    from: parentFrame, to: childFrame, fromId: topic.id, toId: child.id))
            }
        }
        if variant == .brace {
            // Two halves from the tip to the first / last child. A single
            // child gets one, which is then a plain line.
            let spineX = parentFrame.maxX + 22
            for child in children.count == 1 ? [children[0]] : [children[0], children[children.count - 1]] {
                guard let childFrame = placed.frames[child.id] else { continue }
                placed.connectors.append(Connector(
                    fromId: topic.id, toId: child.id,
                    start: LayoutPoint(x: spineX - 10, y: parentFrame.center.y),
                    control1: LayoutPoint(x: spineX, y: parentFrame.center.y),
                    control2: LayoutPoint(x: spineX, y: childFrame.center.y),
                    end: LayoutPoint(x: spineX + 10, y: childFrame.center.y),
                    kind: .brace))
            }
        }
        return placed.sealed()
    }

    /// Children in an indented list below (or above) the parent, joined
    /// by a vertical line with a corner to each child. Used by the tree
    /// structure and by the branches of a timeline.
    private func layoutHanging(_ topic: Topic, size: LayoutSize, children: [Topic],
                               childStructure: StructureType, above: Bool,
                               measurer: any TopicMeasuring) -> Placed {
        let spineX = min(size.width / 2, 24)
        let gap = options.verticalGap * 0.8
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(origin: LayoutPoint(x: 0, y: 0), size: size)
        // Reading order stays top to bottom on both sides of an axis.
        var cursorY = above ? 0 : size.height
        let blocks = layoutChildren(topic, children, inherited: childStructure,
                                    measurer: measurer)
        for (child, block) in above ? zip(children, blocks).reversed() : Array(zip(children, blocks)) {
            let height = block.bounds.size.height
            cursorY += above ? -(gap + height) : gap
            placed.add(block, dx: spineX + 24 - block.bounds.minX,
                       dy: cursorY - block.bounds.minY)
            if !above { cursorY += height }
            guard let childFrame = placed.frames[child.id] else { continue }
            let corner = LayoutPoint(x: spineX, y: childFrame.center.y)
            placed.connectors.append(Connector(
                fromId: topic.id, toId: child.id,
                start: LayoutPoint(x: spineX, y: above ? 0 : size.height),
                control1: corner, control2: corner,
                end: LayoutPoint(x: childFrame.minX, y: childFrame.center.y),
                kind: .elbow))
        }
        return placed.sealed()
    }

    /// Timeline: root at the left end of a horizontal axis (y = 0), the
    /// branches on the axis from left to right, their children listed
    /// alternately above and below it.
    private func layoutTimeline(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        let name = topic.structureClass ?? ""
        if name.contains("timeline.through") {
            return layoutThroughTimeline(topic, size: size, children: children, measurer: measurer)
        }
        if name.contains("timeline.sided") {
            return layoutSidedTimeline(topic, size: size, children: children, measurer: measurer)
        }
        if name.contains("timeline") && name.contains("vertical") {
            return layoutVerticalTimeline(topic, size: size, children: children,
                                          measurer: measurer)
        }
        // One-sided variants keep every list above or below the axis.
        let fixedSide: Bool? = name.hasSuffix(".up") ? true : name.hasSuffix(".down") ? false : nil
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(
            origin: LayoutPoint(x: 0, y: -size.height / 2), size: size)
        var axisX = size.width
        var cursorX = size.width + options.horizontalGap
        for (index, child) in children.enumerated() {
            let above = fixedSide ?? (index % 2 == 0)
            let block = hasOwnStructure(child, inside: .timeline)
                ? layoutSubtree(child, inherited: .logic, measurer: measurer)
                : decorated(layoutHanging(child, size: measurer.measure(child),
                                          children: visibleChildren(child), childStructure: .logic,
                                          above: above, measurer: measurer),
                            of: child, structure: .tree, calloutsBelow: above, measurer: measurer)
            guard let node = block.frames[child.id] else { continue }
            let dx = cursorX - block.bounds.minX
            placed.add(block, dx: dx, dy: -node.center.y)
            placed.connectors.append(straightConnector(
                from: LayoutPoint(x: axisX, y: 0), to: LayoutPoint(x: node.minX + dx, y: 0),
                fromId: topic.id, toId: child.id, kind: .axisStem))
            axisX = node.maxX + dx
            cursorX += block.bounds.size.width + options.horizontalGap * 0.7
        }
        return placed.sealed()
    }

    /// Timeline running down through the middle of its branches, whose
    /// own children go to the right and left in turn.
    private func layoutThroughTimeline(_ topic: Topic, size: LayoutSize, children: [Topic],
                                       measurer: any TopicMeasuring) -> Placed {
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(origin: LayoutPoint(x: -size.width / 2, y: -size.height), size: size)
        var bottom = 0.0, axisY = 0.0
        for (index, (child, block)) in zip(children, layoutChildren(topic, children, inherited: .logic,
                                                                    measurer: measurer)).enumerated() {
            guard let node = block.frames[child.id] else { continue }
            let mirrored = index % 2 == 1 && !hasOwnStructure(child, inside: .logic)
            let top = max(bottom + options.verticalGap, axisY + options.axisGap - (node.minY - block.bounds.minY))
            placed.add(block, dx: mirrored ? node.center.x : -node.center.x,
                       dy: top - block.bounds.minY, mirrored: mirrored)
            guard let frame = placed.frames[child.id] else { continue }
            placed.connectors.append(straightConnector(
                from: LayoutPoint(x: 0, y: axisY), to: LayoutPoint(x: 0, y: frame.minY),
                fromId: topic.id, toId: child.id, kind: .diagonal))
            axisY = frame.maxY
            bottom = top + block.bounds.size.height
        }
        return placed.sealed()
    }

    /// Timeline with its branches above and below the axis in turn, each
    /// on a short stem.
    private func layoutSidedTimeline(_ topic: Topic, size: LayoutSize, children: [Topic],
                                     measurer: any TopicMeasuring) -> Placed {
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(origin: LayoutPoint(x: 0, y: -size.height / 2), size: size)
        let start = size.width + options.horizontalGap * 0.5
        var free = [start, start], previous = start
        // A boundary over both sides keeps what is next to it out on both.
        let wide = topic.boundaries.compactMap(\.childRange).filter { $0.count > 1 }
        for (index, child) in children.enumerated() {
            if wide.contains(where: { $0.lowerBound == index || $0.upperBound == index - 1 }) {
                free = [max(free[0], free[1]) + 12, max(free[0], free[1]) + 12]
            }
            let above = index % 2 == 0
            let block = hasOwnStructure(child, inside: .timeline)
                ? layoutSubtree(child, inherited: .logic, measurer: measurer)
                : decorated(layoutHanging(child, size: measurer.measure(child),
                                          children: visibleChildren(child), childStructure: .logic,
                                          above: above, measurer: measurer),
                            of: child, structure: .tree, calloutsBelow: above, measurer: measurer)
            guard let node = block.frames[child.id] else { continue }
            // Blocks on one side do not touch; stems keep their order.
            let stem = node.center.x - block.bounds.minX
            let x = max(free[index % 2], previous + options.horizontalGap * 0.5 - stem)
            let dy = above ? -options.axisGap * 0.6 - block.bounds.maxY : options.axisGap * 0.6 - block.bounds.minY
            placed.add(block, dx: x - block.bounds.minX, dy: dy)
            free[index % 2] = x + block.bounds.size.width + options.horizontalGap * 0.5
            previous = x + stem
            guard let frame = placed.frames[child.id] else { continue }
            placed.connectors.append(straightConnector(
                from: LayoutPoint(x: frame.center.x, y: above ? frame.maxY : frame.minY),
                to: LayoutPoint(x: frame.center.x, y: 0),
                fromId: topic.id, toId: child.id, kind: .diagonal))
        }
        // Drawn first: the dots of the branches lie on it.
        placed.connectors.insert(straightConnector(
            from: LayoutPoint(x: size.width, y: 0), to: LayoutPoint(x: max(free[0], free[1]), y: 0),
            fromId: topic.id, toId: topic.id, kind: .axisStem), at: 0)
        return placed.sealed()
    }

    /// Boundaries, summaries and callouts for a block that was laid out
    /// without going through `layoutSubtree`.
    private func decorated(_ block: Placed, of topic: Topic, structure: StructureType,
                           calloutsBelow: Bool = false, measurer: any TopicMeasuring) -> Placed {
        addingCallouts(to: addingMarks(to: block, of: topic, structure: structure,
                                       measurer: measurer),
                       of: topic, below: calloutsBelow, measurer: measurer)
    }

    /// Timeline running down from the root, branches beside the axis on
    /// alternating sides.
    private func layoutVerticalTimeline(_ topic: Topic, size: LayoutSize, children: [Topic],
                                        measurer: any TopicMeasuring) -> Placed {
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(
            origin: LayoutPoint(x: -size.width / 2, y: -size.height), size: size)
        // Next free y on each side; branches also stay in reading order.
        var free = [options.verticalGap, options.verticalGap]
        var previousNodeY = 0.0
        let blocks = layoutChildren(topic, children, inherited: .logic, measurer: measurer)
        // A boundary over topics on both sides is as wide as the map: what
        // comes before and after it has to clear it on both.
        let wide = topic.boundaries.compactMap(\.childRange).filter { $0.count > 1 }
        for (index, (child, block)) in zip(children, blocks).enumerated() {
            if wide.contains(where: { $0.lowerBound == index || $0.upperBound == index - 1 }) {
                free = [max(free[0], free[1]), max(free[0], free[1])]
            }
            let left = index % 2 == 1
            guard let node = block.frames[child.id] else { continue }
            let nodeOffset = node.center.y - block.bounds.minY
            let top = max(free[index % 2], previousNodeY + 40 - nodeOffset)
            addBeside(block, of: child, to: &placed, distance: options.horizontalGap * 0.7,
                      dy: top - block.bounds.minY, left: left)
            free[index % 2] = top + block.bounds.size.height + options.verticalGap
            previousNodeY = top + nodeOffset
            if let frame = placed.frames[child.id] {
                placed.connectors.append(straightConnector(
                    from: LayoutPoint(x: 0, y: frame.center.y),
                    to: LayoutPoint(x: left ? frame.maxX : frame.minX, y: frame.center.y),
                    fromId: topic.id, toId: child.id, kind: .diagonal))
            }
        }
        placed.connectors.append(straightConnector(
            from: LayoutPoint(x: 0, y: 0), to: LayoutPoint(x: 0, y: previousNodeY + 28),
            fromId: topic.id, toId: topic.id, kind: .axisStem))
        return placed.sealed()
    }

    /// Fishbone: the root is the head at the left end of a horizontal
    /// spine (y = 0). Branches come in pairs, one above and one below,
    /// each at the end of a bone slanting away from the head; a branch's
    /// children sit on horizontal lines off its bone.
    private func layoutFishbone(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        var placed = Placed()
        placed.frames[topic.id] = LayoutRect(
            origin: LayoutPoint(x: 0, y: -size.height / 2), size: size)
        var cursorX = size.width + options.horizontalGap * 0.5
        for start in stride(from: 0, to: children.count, by: 2) {
            // Both bones of the pair leave the spine at x = 0 here.
            var pair = layoutBone(children[start], parentId: topic.id, side: -1,
                                  measurer: measurer)
            if start + 1 < children.count {
                pair.add(layoutBone(children[start + 1], parentId: topic.id, side: 1,
                                    measurer: measurer), dx: 0, dy: 0)
            }
            pair = pair.sealed()
            let footX = cursorX - min(pair.bounds.minX, 0)
            placed.add(pair, dx: footX, dy: 0)
            cursorX = footX + pair.bounds.maxX + options.horizontalGap * 0.4
        }
        placed.connectors.append(straightConnector(
            from: LayoutPoint(x: size.width, y: 0), to: LayoutPoint(x: cursorX, y: 0),
            fromId: topic.id, toId: topic.id, kind: .axisStem))
        return placed.sealed()
    }

    /// One fishbone branch whose bone starts at (0, 0) on the spine and
    /// goes up (`side` -1) or down (`side` +1), leaning right.
    private func layoutBone(_ branch: Topic, parentId: String, side: Double,
                            measurer: any TopicMeasuring) -> Placed {
        let lean = 0.5 // horizontal run per unit of height
        var placed = Placed()
        // Place a block whose near edge is `distance` from the spine.
        func add(_ block: Placed, distance: Double, x: Double) {
            let top = side < 0 ? -(distance + block.bounds.size.height) : distance
            placed.add(block, dx: x - block.bounds.minX, dy: top - block.bounds.minY)
        }
        // Callouts go to the far side, not on the bone.
        func label(_ topic: Topic) -> Placed {
            var node = Placed()
            node.frames[topic.id] = LayoutRect(origin: LayoutPoint(x: 0, y: 0),
                                               size: measurer.measure(topic))
            return addingCallouts(to: node.sealed(), of: topic, below: side > 0, measurer: measurer)
        }
        var distance = options.verticalGap
        let tip: Placed
        if hasOwnStructure(branch, inside: .fishbone) {
            tip = layoutSubtree(branch, inherited: .logic, measurer: measurer)
        } else {
            for child in visibleChildren(branch).reversed() {
                let block = layoutSubtree(child, inherited: .logic, measurer: measurer)
                let farEdge = distance + block.bounds.size.height
                add(block, distance: distance, x: farEdge * lean + 18)
                distance = farEdge + options.verticalGap * 0.7
                guard let frame = placed.frames[child.id] else { continue }
                placed.connectors.append(straightConnector(
                    from: LayoutPoint(x: abs(frame.center.y) * lean, y: frame.center.y),
                    to: LayoutPoint(x: frame.minX, y: frame.center.y),
                    fromId: branch.id, toId: child.id, kind: .diagonal))
            }
            tip = label(branch)
        }
        distance = max(distance, options.axisGap)
        let node = tip.frames[branch.id] ?? tip.bounds
        // The bone ends at the topic, which its children's lines rely on.
        let nodeDistance = distance + (side < 0 ? tip.bounds.maxY - node.maxY
                                                : node.minY - tip.bounds.minY)
        add(tip, distance: distance,
            x: nodeDistance * lean - (node.center.x - tip.bounds.minX))
        if let frame = placed.frames[branch.id] {
            placed.connectors.append(straightConnector(
                from: LayoutPoint(x: 0, y: 0),
                to: LayoutPoint(x: frame.center.x, y: side < 0 ? frame.maxY : frame.minY),
                fromId: parentId, toId: branch.id, kind: .diagonal))
        }
        return placed.sealed()
    }

    /// Tree table: nested cells. A topic's cell is as tall as its
    /// children's cells together, columns are aligned by depth, and a
    /// topic without children reaches to the right edge of the table.
    /// A branch with its own structure is drawn inside one cell.
    private func layoutTreeTable(_ root: Topic, measurer: any TopicMeasuring) -> Placed {
        final class Cell {
            let topic: Topic
            let block: Placed?
            let kids: [Cell]
            let width: Double
            let height: Double
            init(topic: Topic, block: Placed?, kids: [Cell], width: Double, height: Double) {
                self.topic = topic; self.block = block; self.kids = kids
                self.width = width; self.height = height
            }
        }
        func makeCell(_ topic: Topic, isRoot: Bool = false) -> Cell {
            if !isRoot, hasOwnStructure(topic, inside: .treeTable) {
                let block = layoutSubtree(topic, inherited: .logic, measurer: measurer)
                return Cell(topic: topic, block: block, kids: [],
                            width: block.bounds.size.width + Self.cellPadding * 2,
                            height: block.bounds.size.height + Self.cellPadding * 2)
            }
            let size = measurer.measure(topic)
            let kids = visibleChildren(topic).map { makeCell($0) }
            return Cell(topic: topic, block: nil, kids: kids, width: size.width + 8,
                        height: max(size.height + 8, kids.reduce(0) { $0 + $1.height }))
        }
        let table = makeCell(root, isRoot: true)

        // Topics with children set the column widths; the others only
        // have to fit between their column and the right edge.
        var columnWidths: [Double] = []
        func measureColumns(_ cell: Cell, depth: Int) {
            guard !cell.kids.isEmpty else { return }
            if columnWidths.count <= depth { columnWidths.append(0) }
            columnWidths[depth] = max(columnWidths[depth], cell.width)
            for kid in cell.kids { measureColumns(kid, depth: depth + 1) }
        }
        // The title is the first column, or a row across the top.
        let titleOnTop = root.structureClass?.hasSuffix("toptitle") == true && !table.kids.isEmpty
        if titleOnTop {
            for kid in table.kids { measureColumns(kid, depth: 0) }
        } else {
            measureColumns(table, depth: 0)
        }
        var columnX = [0.0]
        for width in columnWidths { columnX.append(columnX[columnX.count - 1] + width) }
        var right = columnX[columnX.count - 1]
        func measureRight(_ cell: Cell, depth: Int) {
            if cell.kids.isEmpty { right = max(right, columnX[depth] + cell.width) }
            for kid in cell.kids { measureRight(kid, depth: depth + 1) }
        }
        if titleOnTop {
            right = max(right, table.width)
            for kid in table.kids { measureRight(kid, depth: 0) }
        } else {
            measureRight(table, depth: 0)
        }

        var placed = Placed()
        func place(_ cell: Cell, depth: Int, y: Double, height: Double) {
            let x = columnX[depth]
            let width = cell.kids.isEmpty ? right - x : columnWidths[depth]
            let rect = LayoutRect(origin: LayoutPoint(x: x, y: y),
                                  size: LayoutSize(width: width, height: height))
            if let block = cell.block {
                placed.boxes.append(rect)
                placed.add(block, dx: x + Self.cellPadding - block.bounds.minX,
                           dy: rect.center.y - block.bounds.center.y)
                return
            }
            placed.frames[cell.topic.id] = rect
            placed.cells.insert(cell.topic.id)
            let spare = height - cell.kids.reduce(0) { $0 + $1.height }
            var cursorY = y
            for kid in cell.kids {
                let kidHeight = kid.height + spare / Double(cell.kids.count)
                place(kid, depth: depth + 1, y: cursorY, height: kidHeight)
                cursorY += kidHeight
            }
        }
        if titleOnTop {
            let title = measurer.measure(root).height + 8
            placed.frames[root.id] = LayoutRect(origin: LayoutPoint(x: 0, y: 0),
                                                size: LayoutSize(width: right, height: title))
            placed.cells.insert(root.id)
            var y = title
            for kid in table.kids {
                place(kid, depth: 0, y: y, height: kid.height)
                y += kid.height
            }
        } else {
            place(table, depth: 0, y: 0, height: table.height)
        }
        return addingTableNotes(to: placed.sealed(), of: root, measurer: measurer)
    }

    private static let cellPadding = 12.0

    /// Matrix: the root is the title row; below it one row per branch,
    /// with the branch in the first column and its children beside it.
    /// When children carry labels, each label becomes a column. A branch
    /// with its own structure fills its whole row.
    private func layoutMatrix(_ topic: Topic, size: LayoutSize, children: [Topic],
                              measurer: any TopicMeasuring) -> Placed {
        let padding = Self.cellPadding
        let plainRows = children.filter { !hasOwnStructure($0, inside: .matrix) }
        // "" collects the children without a label.
        var columns: [String] = []
        for kid in plainRows.flatMap(visibleChildren) {
            let title = kid.labels.first?.title ?? ""
            if !columns.contains(title) { columns.append(title) }
        }
        let hasHeader = columns.contains { !$0.isEmpty }
        if let index = columns.firstIndex(of: "") { columns.append(columns.remove(at: index)) }

        func stack(_ kids: [Topic]) -> Placed {
            var result = Placed()
            var cursorY = 0.0
            for kid in kids {
                let block = layoutSubtree(kid, inherited: .logic, measurer: measurer)
                result.add(block, dx: -block.bounds.minX, dy: cursorY - block.bounds.minY)
                cursorY += block.bounds.size.height + options.verticalGap * 0.6
            }
            return result.sealed()
        }
        var columnWidths = columns.map { title in
            hasHeader ? Double(title.count) * 14 + padding * 2 : 0
        }
        var labelWidth = 0.0, fullWidth = size.width + 8
        let rows = children.map { child -> (child: Topic, own: Placed?, cells: [Placed]) in
            if hasOwnStructure(child, inside: .matrix) {
                let block = layoutSubtree(child, inherited: .logic, measurer: measurer)
                fullWidth = max(fullWidth, block.bounds.size.width + padding * 2)
                return (child, block, [])
            }
            labelWidth = max(labelWidth, measurer.measure(child).width + 8)
            let cells = columns.map { title in
                stack(visibleChildren(child).filter { ($0.labels.first?.title ?? "") == title })
            }
            for (index, cell) in cells.enumerated() where !cell.frames.isEmpty {
                columnWidths[index] = max(columnWidths[index],
                                          cell.bounds.size.width + padding * 2)
            }
            return (child, nil, cells)
        }
        if hasHeader, let widest = columnWidths.max() { columnWidths = columnWidths.map { _ in widest } }
        let used = labelWidth + columnWidths.reduce(0, +)
        fullWidth = max(fullWidth, used)
        // Spare width goes to the last column.
        if columnWidths.isEmpty { labelWidth = fullWidth }
        else { columnWidths[columnWidths.count - 1] += fullWidth - used }

        var placed = Placed()
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> LayoutRect {
            LayoutRect(origin: LayoutPoint(x: x, y: y),
                       size: LayoutSize(width: width, height: height))
        }
        func addCell(_ id: String, _ frame: LayoutRect) {
            placed.frames[id] = frame
            placed.cells.insert(id)
        }
        addCell(topic.id, rect(0, 0, fullWidth, size.height + 8))
        var y = size.height + 8
        if hasHeader {
            var x = labelWidth
            placed.headers.append(TableHeader(title: "", frame: rect(0, y, labelWidth, 28)))
            for (title, width) in zip(columns, columnWidths) {
                placed.headers.append(TableHeader(title: title, frame: rect(x, y, width, 28)))
                x += width
            }
            y += 28
        }
        for row in rows {
            if let own = row.own {
                let height = own.bounds.size.height + padding * 2
                placed.boxes.append(rect(0, y, fullWidth, height))
                placed.add(own, dx: padding - own.bounds.minX, dy: y + padding - own.bounds.minY)
                y += height
                continue
            }
            let height = max(measurer.measure(row.child).height + 8,
                             (row.cells.map(\.bounds.size.height).max() ?? 0) + padding * 2)
            addCell(row.child.id, rect(0, y, labelWidth, height))
            var x = labelWidth
            for (cell, width) in zip(row.cells, columnWidths) {
                placed.boxes.append(rect(x, y, width, height))
                placed.add(cell, dx: x + padding - cell.bounds.minX,
                           dy: hasHeader ? y + padding - cell.bounds.minY
                               : y + height / 2 - cell.bounds.center.y)
                if hasHeader {
                    for kid in visibleChildren(row.child) where visibleChildren(kid).isEmpty && kid.callouts.isEmpty {
                        guard cell.frames[kid.id] != nil else { continue }
                        placed.frames[kid.id]?.size.width = width - padding * 2
                    }
                }
                x += width
            }
            y += height
        }
        return addingTableNotes(to: placed.sealed(), of: topic, measurer: measurer)
    }

    /// Cells leave no room for the callouts and summaries of their topics;
    /// they stand to the right of the table, each by its row.
    private func addingTableNotes(to table: Placed, of root: Topic,
                                  measurer: any TopicMeasuring) -> Placed {
        var placed = table
        let right = table.bounds.maxX
        // The titles of boundaries are there as well.
        let x = right + (root.boundaries.allSatisfy(\.title.isEmpty) ? 28 : 100)
        var free = -Double.infinity
        func visit(_ topic: Topic) {
            if topic.id != root.id, table.cells.contains(topic.id), let cell = table.frames[topic.id] {
                for note in topic.callouts + topic.summaryTopics {
                    let sub = layoutSubtree(note, inherited: .logic, measurer: measurer)
                    let top = max(free, cell.center.y - sub.bounds.size.height / 2)
                    placed.add(sub, dx: x - sub.bounds.minX, dy: top - sub.bounds.minY)
                    free = top + sub.bounds.size.height + 10
                    guard let frame = placed.frames[note.id] else { continue }
                    placed.connectors.append(straightConnector(
                        from: LayoutPoint(x: right, y: cell.center.y),
                        to: LayoutPoint(x: frame.minX, y: frame.center.y),
                        fromId: topic.id, toId: note.id, kind: .callout))
                }
            }
            visibleChildren(topic).forEach(visit)
        }
        visit(root)
        return placed.sealed()
    }

    /// Children spread horizontally below the parent (org chart).
    private func layoutDownward(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        let blocks = layoutChildren(topic, children, inherited: .orgChart,
                                    stackedVertically: false, measurer: measurer)
        let gap = options.horizontalGap / 2
        let totalWidth = blocks.reduce(0) { $0 + $1.bounds.size.width }
            + gap * Double(children.count - 1)
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: (totalWidth - size.width) / 2, y: 0), size: size)
        var placed = Placed()
        placed.frames[topic.id] = parentFrame
        var cursorX = 0.0
        let childY = size.height + options.verticalGap * 2
        for (child, block) in zip(children, blocks) {
            placed.add(block, dx: cursorX - block.bounds.minX, dy: childY - block.bounds.minY)
            cursorX += block.bounds.size.width + gap
            guard let childFrame = placed.frames[child.id] else { continue }
            // Siblings share the height of the horizontal segment.
            let barY = size.height + options.verticalGap
            placed.connectors.append(Connector(
                fromId: topic.id, toId: child.id,
                start: LayoutPoint(x: parentFrame.center.x, y: parentFrame.maxY),
                control1: LayoutPoint(x: parentFrame.center.x, y: barY),
                control2: LayoutPoint(x: childFrame.center.x, y: barY),
                end: LayoutPoint(x: childFrame.center.x, y: childFrame.minY),
                kind: .elbow))
        }
        return placed.sealed()
    }

    /// First-level branches run clockwise from the top right, as in
    /// Xmind: the first ones down the right side, the rest up the left
    /// side, split where the two sides are closest in height (counting
    /// folded branches as unfolded), or where the file says.
    private func layoutMindMap(_ topic: Topic, size: LayoutSize, children: [Topic],
                               measurer: any TopicMeasuring) -> Placed {
        let blocks = layoutChildren(topic, children, inherited: .logic, measurer: measurer)
        let branchGap = options.verticalGap * 1.8
        let heights = blocks.map { $0.bounds.size.height + branchGap }
        let ids = children.map(\.id)
        let borders = Self.sideBorders(of: topic, count: children.count)
        var split: Int
        if let kept = keeping[topic.id], kept.childIds == ids {
            split = kept.count
        } else if let stored = topic.storedRightNumber {
            split = min(stored, children.count)
        } else {
            split = balancedSplit(zip(children, heights).map { child, height in
                var hidden: Set<String> = []
                collectHidden(child, into: &hidden)
                guard !hidden.isEmpty else { return height }
                var open = child
                open.updateAll { $0.collapsed = false }
                return layoutSubtree(open, inherited: .logic, measurer: measurer).bounds.size.height
                    + branchGap
            }, borders: borders)
        }
        // What was kept or stored may cut through a boundary made since.
        split = borders.first { $0 >= split } ?? split
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: -size.width / 2, y: -size.height / 2), size: size)
        var placed = Placed()
        placed.frames[topic.id] = parentFrame
        placed.splits[topic.id] = MindMapSplit(childIds: ids, count: split)
        func placeSide(_ indices: [Int], left: Bool) {
            var cursorY = -(indices.reduce(0) { $0 + heights[$1] } - branchGap) / 2
            for index in indices {
                let block = blocks[index]
                addBeside(block, of: children[index], to: &placed,
                          distance: size.width / 2 + options.horizontalGap,
                          dy: cursorY - block.bounds.minY, left: left)
                cursorY += heights[index]
                if let childFrame = placed.frames[children[index].id] {
                    placed.connectors.append(centralConnector(
                        from: parentFrame, to: childFrame,
                        fromId: topic.id, toId: children[index].id))
                }
            }
        }
        let first = Array(0..<split), rest = Array(split..<children.count)
        let name = topic.structureClass ?? ""
        if name.hasSuffix(".anticlockwise") {
            placeSide(first, left: true)
            placeSide(rest.reversed(), left: false)
        } else {
            placeSide(first, left: false)
            placeSide(rest.reversed(), left: true)
        }
        return placed.sealed()
    }

    /// A branch on one side of the middle. One that faces left by itself
    /// must not be turned round again.
    private func addBeside(_ block: Placed, of topic: Topic, to placed: inout Placed,
                           distance: Double, dy: Double, left: Bool) {
        let mirrored = left && !Self.facesLeft(topic)
        placed.add(block, dx: !left ? distance - block.bounds.minX
                       : mirrored ? block.bounds.minX - distance : -distance - block.bounds.maxX,
                   dy: dy, mirrored: mirrored)
    }

    /// The line starts inside the central topic, so that a steep one comes
    /// out of its top or bottom.
    private func centralConnector(from parent: LayoutRect, to child: LayoutRect,
                                  fromId: String, toId: String) -> Connector {
        let left = child.center.x < parent.center.x
        let inset = min(parent.size.width * 0.3, 60)
        let start = LayoutPoint(x: left ? parent.minX + inset : parent.maxX - inset, y: parent.center.y)
        let end = LayoutPoint(x: left ? child.maxX : child.minX, y: child.center.y)
        return Connector(fromId: fromId, toId: toId, start: start,
                         control1: LayoutPoint(x: start.x, y: start.y + (end.y - start.y) * 0.6),
                         control2: LayoutPoint(x: start.x + (end.x - start.x) * 0.4, y: end.y),
                         end: end, kind: .central)
    }

    /// Where the branches may be divided: a boundary or summary keeps
    /// what it encloses on one side.
    private static func sideBorders(of topic: Topic, count: Int) -> [Int] {
        let ranges = (topic.boundaries.map(\.childRange) + topic.summaries.map(\.childRange)).compactMap { $0 }
        return (0...count).filter { border in
            !ranges.contains { $0.lowerBound < border && border <= $0.upperBound }
        }
    }

    /// Where both sides are closest in height; like Xmind, though, the
    /// first two stay together unless they are large.
    private func balancedSplit(_ heights: [Double], borders: [Int]) -> Int {
        let isSmall = { (height: Double) in height < 180 * (log(Double(heights.count)) + 1) }
        if heights.count >= 2, isSmall(heights[0]), isSmall(heights[1]), borders.contains(2) {
            return max(2, closestSplit(heights, borders: borders))
        }
        return closestSplit(heights, borders: borders)
    }

    private func closestSplit(_ heights: [Double], borders: [Int]) -> Int {
        let total = heights.reduce(0, +)
        var best = (difference: Double.infinity, split: heights.count)
        var first = 0.0
        for (index, height) in heights.enumerated() {
            first += height
            let difference = abs(total - first * 2)
            if borders.contains(index + 1), difference < best.difference { best = (difference, index + 1) }
        }
        return best.split
    }

    private func straightConnector(from start: LayoutPoint, to end: LayoutPoint,
                                   fromId: String, toId: String,
                                   kind: ConnectorKind) -> Connector {
        Connector(fromId: fromId, toId: toId, start: start, control1: start,
                  control2: end, end: end, kind: kind)
    }

    private func horizontalConnector(from parent: LayoutRect, to child: LayoutRect,
                                     fromId: String, toId: String) -> Connector {
        let childIsRight = child.center.x >= parent.center.x
        let start = LayoutPoint(x: childIsRight ? parent.maxX : parent.minX,
                                y: parent.center.y)
        let end = LayoutPoint(x: childIsRight ? child.minX : child.maxX,
                              y: child.center.y)
        let bend = max(24, abs(end.x - start.x) / 2)
        let direction: Double = childIsRight ? 1 : -1
        return Connector(
            fromId: fromId, toId: toId, start: start,
            control1: LayoutPoint(x: start.x + bend * direction, y: start.y),
            control2: LayoutPoint(x: end.x - bend * direction, y: end.y),
            end: end)
    }
}
