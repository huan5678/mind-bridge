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

/// How a connector should be drawn. The control points always describe a
/// cubic Bézier that approximates the shape, so a renderer that only knows
/// Béziers still gets a sensible line; a renderer that knows `kind` can do
/// better (draw a real brace glyph for a group of `.brace` connectors
/// sharing a `fromId`, an axis/spine through the `start` points of
/// `.axisStem`/`.diagonal` connectors, sharp elbows for `.elbow`).
public enum ConnectorKind: String, Equatable, Sendable {
    case bezier    // smooth curve (mind map / logic / org chart / matrix)
    case elbow     // right-angle tree/table line: vertical spine segment
    case brace     // one arm of a } brace grouping siblings
    case diagonal  // fishbone bone: `start` lies on the spine, not the head
    case axisStem  // timeline stem: `start` lies on the axis, not the root
}

/// Cubic Bézier connector from a parent topic to a child topic.
/// For `.diagonal`/`.axisStem` the `start` point is on the fishbone spine /
/// timeline axis (the UI draws that spine/axis through the start points
/// towards the root frame); for all other kinds `start` touches the parent
/// frame and `end` touches the child frame.
public struct Connector: Equatable, Sendable {
    public var fromId: String
    public var toId: String
    public var start: LayoutPoint
    public var control1: LayoutPoint
    public var control2: LayoutPoint
    public var end: LayoutPoint
    public var kind: ConnectorKind = .bezier
}

public struct LayoutResult: Equatable, Sendable {
    /// Frame per visible topic id. Root topic is centred on the origin
    /// for mind-map structure; other structures grow right/down from it.
    public var frames: [String: LayoutRect]
    public var connectors: [Connector]
    public var bounds: LayoutRect
    /// Topics hidden because an ancestor is collapsed.
    public var hiddenTopicIds: Set<String>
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

/// Pure-function layout: Topic tree + measurer in, frames + Bézier
/// connectors out. All nine structures have dedicated algorithms:
/// mind map (both sides, height-balanced), logic (rightward curves),
/// brace (rightward, tight rows, `}`-arm connectors), tree (rightward,
/// elbow connectors with a vertical spine), org chart (downward),
/// timeline (horizontal axis, branches alternating above/below),
/// fishbone (head at the right, diagonal bones alternating above/below
/// a spine), tree table (one row per subtree, depth columns aligned),
/// matrix (children in a grid under the root).
/// A branch's own `structureClass` overrides the inherited structure,
/// so mixed structures on one canvas lay out per branch; collapsed
/// branches hide their descendants in every structure.
public struct LayoutEngine: Sendable {
    public var options: LayoutOptions
    public init(options: LayoutOptions = LayoutOptions()) { self.options = options }

    public func layout(sheet: Sheet, measurer: any TopicMeasuring) -> LayoutResult {
        var hidden: Set<String> = []
        collectHidden(sheet.rootTopic, into: &hidden)
        let placed = layoutSubtree(sheet.rootTopic,
                                   inherited: sheet.rootTopic.structure ?? .mindMap,
                                   measurer: measurer)
        var frames = placed.frames
        var connectors = placed.connectors

        // Free topics: honour stored position, otherwise stack below bounds.
        var fallbackY = (frames.values.map(\.maxY).max() ?? 0) + options.verticalGap * 2
        for free in sheet.freeTopics {
            collectHidden(free, into: &hidden)
            let sub = layoutSubtree(free, inherited: .logic, measurer: measurer)
            let rootFrame = sub.frames[free.id] ?? LayoutRect(
                origin: LayoutPoint(x: 0, y: 0), size: measurer.measure(free))
            let targetOrigin: LayoutPoint
            if let position = free.position {
                targetOrigin = LayoutPoint(x: position.x, y: position.y)
            } else {
                targetOrigin = LayoutPoint(x: 0, y: fallbackY)
                fallbackY += sub.bounds.size.height + options.verticalGap
            }
            let dx = targetOrigin.x - rootFrame.origin.x
            let dy = targetOrigin.y - rootFrame.origin.y
            for (id, frame) in sub.frames {
                frames[id] = frame.offsetBy(dx: dx, dy: dy)
            }
            connectors.append(contentsOf: sub.connectors.map { connector in
                Connector(fromId: connector.fromId, toId: connector.toId,
                          start: shift(connector.start, dx, dy),
                          control1: shift(connector.control1, dx, dy),
                          control2: shift(connector.control2, dx, dy),
                          end: shift(connector.end, dx, dy),
                          kind: connector.kind)
            })
        }

        return LayoutResult(frames: frames, connectors: connectors,
                            bounds: bounds(of: frames), hiddenTopicIds: hidden)
    }

    private func shift(_ point: LayoutPoint, _ dx: Double, _ dy: Double) -> LayoutPoint {
        LayoutPoint(x: point.x + dx, y: point.y + dy)
    }

    private func collectHidden(_ topic: Topic, into hidden: inout Set<String>) {
        if topic.collapsed {
            for child in topic.children { child.walk { hidden.insert($0.id) } }
        } else {
            topic.children.forEach { collectHidden($0, into: &hidden) }
        }
    }

    private func bounds(of frames: [String: LayoutRect]) -> LayoutRect {
        guard let first = frames.values.first else {
            return LayoutRect(origin: LayoutPoint(x: 0, y: 0),
                              size: LayoutSize(width: 0, height: 0))
        }
        var minX = first.minX, minY = first.minY, maxX = first.maxX, maxY = first.maxY
        for frame in frames.values {
            minX = min(minX, frame.minX); minY = min(minY, frame.minY)
            maxX = max(maxX, frame.maxX); maxY = max(maxY, frame.maxY)
        }
        return LayoutRect(origin: LayoutPoint(x: minX, y: minY),
                          size: LayoutSize(width: maxX - minX, height: maxY - minY))
    }

    // MARK: Subtree layout

    private struct Placed {
        var frames: [String: LayoutRect]
        var connectors: [Connector]
        var bounds: LayoutRect
    }

    private func visibleChildren(_ topic: Topic) -> [Topic] {
        topic.collapsed ? [] : topic.children
    }

    private func layoutSubtree(_ topic: Topic, inherited: StructureType,
                               measurer: any TopicMeasuring) -> Placed {
        let structure = topic.structure ?? inherited
        let size = measurer.measure(topic)
        let children = visibleChildren(topic)
        guard !children.isEmpty else {
            let frame = LayoutRect(origin: LayoutPoint(x: 0, y: 0), size: size)
            return Placed(frames: [topic.id: frame], connectors: [], bounds: frame)
        }
        switch structure {
        case .mindMap:
            return layoutMindMap(topic, size: size, children: children, measurer: measurer)
        case .orgChart:
            return layoutDownward(topic, size: size, children: children, measurer: measurer)
        case .logic, .brace, .tree:
            return layoutRightward(topic, size: size, children: children,
                                   variant: structure, measurer: measurer)
        case .timeline:
            return layoutTimeline(topic, size: size, children: children, measurer: measurer)
        case .fishbone:
            return layoutFishbone(topic, size: size, children: children, measurer: measurer)
        case .treeTable:
            return layoutTreeTable(topic, size: size, children: children, measurer: measurer)
        case .matrix:
            return layoutMatrix(topic, size: size, children: children, measurer: measurer)
        }
    }

    /// Children stacked vertically to the right of the parent.
    /// `variant` is .logic, .brace or .tree: brace uses tighter rows and
    /// `}`-arm connectors, tree uses elbow connectors with a vertical
    /// spine segment, logic uses plain smooth curves. Descendants inherit
    /// the variant unless they carry their own structure.
    private func layoutRightward(_ topic: Topic, size: LayoutSize, children: [Topic],
                                 variant: StructureType,
                                 measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: variant, measurer: measurer)
        }
        let vGap = variant == .brace ? options.verticalGap * 0.6
            : variant == .tree ? options.verticalGap * 0.8
            : options.verticalGap
        let hGap = variant == .brace ? max(36, options.horizontalGap * 0.75)
            : variant == .tree ? options.horizontalGap * 0.9
            : options.horizontalGap
        let totalHeight = childPlaced.reduce(0) { $0 + $1.bounds.size.height }
            + vGap * Double(max(0, children.count - 1))
        let blockHeight = max(totalHeight, size.height)
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: 0, y: (blockHeight - size.height) / 2), size: size)
        frames[topic.id] = parentFrame
        var cursorY = (blockHeight - totalHeight) / 2
        for (child, placed) in zip(children, childPlaced) {
            let dx = size.width + hGap - placed.bounds.minX
            let dy = cursorY - placed.bounds.minY
            merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
            if let childFrame = frames[child.id] {
                switch variant {
                case .brace:
                    connectors.append(braceConnector(from: parentFrame, to: childFrame,
                                                     fromId: topic.id, toId: child.id))
                case .tree:
                    connectors.append(elbowConnector(from: parentFrame, to: childFrame,
                                                     fromId: topic.id, toId: child.id))
                default:
                    connectors.append(horizontalConnector(from: parentFrame, to: childFrame,
                                                          fromId: topic.id, toId: child.id))
                }
            }
            cursorY += placed.bounds.size.height + vGap
        }
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Timeline: root at the left on a horizontal axis (y = root centre),
    /// child subtrees placed left-to-right along the axis alternating
    /// above/below it. Each child subtree itself lays out as logic
    /// (rightward) unless it carries its own structure. The connector is
    /// a vertical stem from the axis to the child frame; the axis itself
    /// is drawn by the UI through the stems' start points.
    private func layoutTimeline(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: .logic, measurer: measurer)
        }
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: 0, y: -size.height / 2), size: size)
        frames[topic.id] = parentFrame
        var cursorX = size.width + options.horizontalGap
        for (index, (child, placed)) in zip(children, childPlaced).enumerated() {
            let above = index % 2 == 0
            let dx = cursorX - placed.bounds.minX
            let dy = above
                ? -options.axisGap - placed.bounds.maxY
                : options.axisGap - placed.bounds.minY
            merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
            if let childFrame = frames[child.id] {
                let tick = LayoutPoint(x: childFrame.center.x, y: 0)
                let end = LayoutPoint(x: childFrame.center.x,
                                      y: above ? childFrame.maxY : childFrame.minY)
                connectors.append(Connector(
                    fromId: topic.id, toId: child.id, start: tick,
                    control1: LayoutPoint(x: tick.x, y: (tick.y + end.y) / 2),
                    control2: LayoutPoint(x: tick.x, y: (tick.y + end.y) / 2),
                    end: end, kind: .axisStem))
            }
            cursorX += placed.bounds.size.width + options.horizontalGap * 0.8
        }
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Fishbone: the root is the head at the right end of a horizontal
    /// spine (y = 0); category subtrees sit left-to-right along the spine
    /// alternating above/below, each joined to the spine by a diagonal
    /// bone leaning towards the head. Category subtrees lay out as logic
    /// unless they carry their own structure.
    private func layoutFishbone(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: .logic, measurer: measurer)
        }
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        var cursorX = 0.0
        for (index, (child, placed)) in zip(children, childPlaced).enumerated() {
            let above = index % 2 == 0
            let dx = cursorX - placed.bounds.minX
            let dy = above
                ? -options.axisGap - placed.bounds.maxY
                : options.axisGap - placed.bounds.minY
            merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
            if let childFrame = frames[child.id] {
                // Bone foot on the spine, offset towards the head so the
                // bone is diagonal rather than vertical.
                let end = LayoutPoint(x: childFrame.center.x,
                                      y: above ? childFrame.maxY : childFrame.minY)
                let start = LayoutPoint(x: end.x + max(32, options.horizontalGap * 0.8), y: 0)
                connectors.append(Connector(
                    fromId: topic.id, toId: child.id, start: start,
                    control1: LayoutPoint(x: start.x + (end.x - start.x) / 3,
                                          y: start.y + (end.y - start.y) / 3),
                    control2: LayoutPoint(x: start.x + (end.x - start.x) * 2 / 3,
                                          y: start.y + (end.y - start.y) * 2 / 3),
                    end: end, kind: .diagonal))
            }
            cursorX += placed.bounds.size.width + options.horizontalGap
        }
        let headX = max(cursorX - options.horizontalGap, 0) + options.horizontalGap * 0.6
        frames[topic.id] = LayoutRect(
            origin: LayoutPoint(x: headX, y: -size.height / 2), size: size)
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Matrix: root centred above a grid of child subtrees
    /// (columns = ceil(sqrt(n)), filled left-to-right, top-to-bottom).
    /// Column widths / row heights follow the largest block in each
    /// column/row, and blocks are top-left aligned in their cells.
    /// Child subtrees lay out as logic
    /// unless they carry their own structure.
    private func layoutMatrix(_ topic: Topic, size: LayoutSize, children: [Topic],
                              measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: .logic, measurer: measurer)
        }
        let columns = max(1, Int(ceil(sqrt(Double(children.count)))))
        let rows = Int(ceil(Double(children.count) / Double(columns)))
        var columnWidths = [Double](repeating: 0, count: columns)
        var rowHeights = [Double](repeating: 0, count: rows)
        for (index, placed) in childPlaced.enumerated() {
            columnWidths[index % columns] = max(columnWidths[index % columns],
                                                placed.bounds.size.width)
            rowHeights[index / columns] = max(rowHeights[index / columns],
                                              placed.bounds.size.height)
        }
        let gridWidth = columnWidths.reduce(0, +)
            + options.horizontalGap * 0.7 * Double(max(0, columns - 1))
        let blockWidth = max(gridWidth, size.width)
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: (blockWidth - size.width) / 2, y: 0), size: size)
        frames[topic.id] = parentFrame
        var columnX = [Double](repeating: 0, count: columns)
        var x = (blockWidth - gridWidth) / 2
        for column in 0..<columns {
            columnX[column] = x
            x += columnWidths[column] + options.horizontalGap * 0.7
        }
        var rowY = [Double](repeating: 0, count: rows)
        var y = size.height + options.verticalGap * 2
        for row in 0..<rows {
            rowY[row] = y
            y += rowHeights[row] + options.verticalGap * 1.4
        }
        for (index, (child, placed)) in zip(children, childPlaced).enumerated() {
            let dx = columnX[index % columns] - placed.bounds.minX
            let dy = rowY[index / columns] - placed.bounds.minY
            merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
            if let childFrame = frames[child.id] {
                connectors.append(verticalConnector(from: parentFrame, to: childFrame,
                                                    fromId: topic.id, toId: child.id))
            }
        }
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Tree table: one row per child subtree, depth columns aligned
    /// across the whole table (column width = widest node/block at that
    /// depth). The root occupies column 0, vertically centred over all
    /// rows; a node's children stack vertically in the next column
    /// within the node's row span. A descendant branch carrying its own
    /// non-tree-table structure is laid out as an opaque block in its
    /// cell. Collapsed branches contribute a single cell.
    private func layoutTreeTable(_ topic: Topic, size: LayoutSize, children: [Topic],
                                 measurer: any TopicMeasuring) -> Placed {
        let columnGap = options.horizontalGap * 0.6
        let rowGap = options.verticalGap * 0.7

        // A node participates in the table when it has no structure of its
        // own or explicitly tree-table; otherwise it is an opaque block.
        func isTableNode(_ node: Topic) -> Bool {
            node.structure == nil || node.structure == .treeTable
        }
        // Opaque blocks are laid out once and reused for sizing/placing.
        var opaqueBlocks: [String: Placed] = [:]
        func blockSize(_ node: Topic) -> LayoutSize {
            if isTableNode(node) { return measurer.measure(node) }
            if let cached = opaqueBlocks[node.id] { return cached.bounds.size }
            let placed = layoutSubtree(node, inherited: .logic, measurer: measurer)
            opaqueBlocks[node.id] = placed
            return placed.bounds.size
        }
        // Height a node's row span needs: its own height, or its stacked
        // children's spans, whichever is taller.
        var spanCache: [String: Double] = [:]
        func spanHeight(_ node: Topic) -> Double {
            if let cached = spanCache[node.id] { return cached }
            let own = blockSize(node).height
            var result = own
            if isTableNode(node) {
                let kids = visibleChildren(node)
                if !kids.isEmpty {
                    let stacked = kids.reduce(0) { $0 + spanHeight($1) }
                        + rowGap * Double(kids.count - 1)
                    result = max(own, stacked)
                }
            }
            spanCache[node.id] = result
            return result
        }
        // Column widths by depth (root = depth 0).
        var columnWidths: [Int: Double] = [0: size.width]
        func measureColumns(_ node: Topic, depth: Int) {
            columnWidths[depth] = max(columnWidths[depth] ?? 0, blockSize(node).width)
            guard isTableNode(node) else { return }
            for child in visibleChildren(node) {
                measureColumns(child, depth: depth + 1)
            }
        }
        for child in children { measureColumns(child, depth: 1) }
        let maxDepth = columnWidths.keys.max() ?? 0
        var columnX: [Int: Double] = [0: 0]
        for depth in 1...max(1, maxDepth) {
            columnX[depth] = (columnX[depth - 1] ?? 0)
                + (columnWidths[depth - 1] ?? 0) + columnGap
        }

        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let totalHeight = max(size.height,
                              children.reduce(0) { $0 + spanHeight($1) }
                                + rowGap * Double(max(0, children.count - 1)))
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: 0, y: (totalHeight - size.height) / 2), size: size)
        frames[topic.id] = parentFrame

        func place(_ node: Topic, depth: Int, spanTop: Double, span: Double,
                   parentFrame: LayoutRect, parentId: String) {
            let nodeSize = blockSize(node)
            let nodeFrame: LayoutRect
            if isTableNode(node) {
                nodeFrame = LayoutRect(
                    origin: LayoutPoint(x: columnX[depth] ?? 0,
                                        y: spanTop + (span - nodeSize.height) / 2),
                    size: nodeSize)
                frames[node.id] = nodeFrame
            } else {
                let placed = opaqueBlocks[node.id]!
                let dx = (columnX[depth] ?? 0) - placed.bounds.minX
                let dy = spanTop + (span - placed.bounds.size.height) / 2
                    - placed.bounds.minY
                merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
                nodeFrame = frames[node.id] ?? placed.bounds.offsetBy(dx: dx, dy: dy)
            }
            connectors.append(elbowConnector(from: parentFrame, to: nodeFrame,
                                             fromId: parentId, toId: node.id))
            guard isTableNode(node) else { return }
            let kids = visibleChildren(node)
            guard !kids.isEmpty else { return }
            let stacked = kids.reduce(0) { $0 + spanHeight($1) }
                + rowGap * Double(kids.count - 1)
            var cursorY = spanTop + (span - stacked) / 2
            for kid in kids {
                let kidSpan = spanHeight(kid)
                place(kid, depth: depth + 1, spanTop: cursorY, span: kidSpan,
                      parentFrame: nodeFrame, parentId: node.id)
                cursorY += kidSpan + rowGap
            }
        }
        var cursorY = (totalHeight
            - (children.reduce(0) { $0 + spanHeight($1) }
               + rowGap * Double(max(0, children.count - 1)))) / 2
        for child in children {
            let span = spanHeight(child)
            place(child, depth: 1, spanTop: cursorY, span: span,
                  parentFrame: parentFrame, parentId: topic.id)
            cursorY += span + rowGap
        }
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Children spread horizontally below the parent (org chart).
    private func layoutDownward(_ topic: Topic, size: LayoutSize, children: [Topic],
                                measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: .orgChart, measurer: measurer)
        }
        let totalWidth = childPlaced.reduce(0) { $0 + $1.bounds.size.width }
            + options.horizontalGap * Double(max(0, children.count - 1)) / 2
        let blockWidth = max(totalWidth, size.width)
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: (blockWidth - size.width) / 2, y: 0), size: size)
        frames[topic.id] = parentFrame
        var cursorX = (blockWidth - totalWidth) / 2
        for (child, placed) in zip(children, childPlaced) {
            let dx = cursorX - placed.bounds.minX
            let dy = size.height + options.verticalGap * 2 - placed.bounds.minY
            merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
            if let childFrame = frames[child.id] {
                connectors.append(verticalConnector(from: parentFrame, to: childFrame,
                                                    fromId: topic.id, toId: child.id))
            }
            cursorX += placed.bounds.size.width + options.horizontalGap / 2
        }
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    /// Root centred on the origin; first-level branches split left/right
    /// balancing subtree heights, order preserved within each side.
    private func layoutMindMap(_ topic: Topic, size: LayoutSize, children: [Topic],
                               measurer: any TopicMeasuring) -> Placed {
        let childPlaced = children.map {
            layoutSubtree($0, inherited: .logic, measurer: measurer)
        }
        // Greedy balance: assign each branch (in order) to the shorter side.
        var rightIndices: [Int] = []
        var leftIndices: [Int] = []
        var rightHeight = 0.0
        var leftHeight = 0.0
        for (index, placed) in childPlaced.enumerated() {
            let height = placed.bounds.size.height + options.verticalGap
            if rightHeight <= leftHeight {
                rightIndices.append(index); rightHeight += height
            } else {
                leftIndices.append(index); leftHeight += height
            }
        }
        var frames: [String: LayoutRect] = [:]
        var connectors: [Connector] = []
        let parentFrame = LayoutRect(
            origin: LayoutPoint(x: -size.width / 2, y: -size.height / 2), size: size)
        frames[topic.id] = parentFrame

        func placeSide(_ indices: [Int], direction: Double) {
            let totalHeight = indices.reduce(0) {
                $0 + childPlaced[$1].bounds.size.height
            } + options.verticalGap * Double(max(0, indices.count - 1))
            var cursorY = -totalHeight / 2
            for index in indices {
                let child = children[index]
                let placed = childPlaced[index]
                // Mirror left-side subtrees horizontally around the root.
                let dx: Double
                if direction > 0 {
                    dx = size.width / 2 + options.horizontalGap - placed.bounds.minX
                } else {
                    dx = -size.width / 2 - options.horizontalGap + placed.bounds.minX
                }
                let dy = cursorY - placed.bounds.minY
                if direction > 0 {
                    merge(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
                } else {
                    mergeMirrored(placed, dx: dx, dy: dy, into: &frames, connectors: &connectors)
                }
                if let childFrame = frames[child.id] {
                    connectors.append(horizontalConnector(from: parentFrame, to: childFrame,
                                                          fromId: topic.id, toId: child.id))
                }
                cursorY += placed.bounds.size.height + options.verticalGap
            }
        }
        placeSide(rightIndices, direction: 1)
        placeSide(leftIndices, direction: -1)
        return Placed(frames: frames, connectors: connectors, bounds: bounds(of: frames))
    }

    private func merge(_ placed: Placed, dx: Double, dy: Double,
                       into frames: inout [String: LayoutRect],
                       connectors: inout [Connector]) {
        for (id, frame) in placed.frames {
            frames[id] = frame.offsetBy(dx: dx, dy: dy)
        }
        connectors.append(contentsOf: placed.connectors.map {
            Connector(fromId: $0.fromId, toId: $0.toId,
                      start: shift($0.start, dx, dy), control1: shift($0.control1, dx, dy),
                      control2: shift($0.control2, dx, dy), end: shift($0.end, dx, dy), kind: $0.kind)
        })
    }

    /// Mirror a rightward subtree to grow leftward: x' = dx - x.
    private func mergeMirrored(_ placed: Placed, dx: Double, dy: Double,
                               into frames: inout [String: LayoutRect],
                               connectors: inout [Connector]) {
        for (id, frame) in placed.frames {
            frames[id] = LayoutRect(
                origin: LayoutPoint(x: dx - frame.maxX, y: frame.origin.y + dy),
                size: frame.size)
        }
        connectors.append(contentsOf: placed.connectors.map {
            Connector(fromId: $0.fromId, toId: $0.toId,
                      start: LayoutPoint(x: dx - $0.start.x, y: $0.start.y + dy),
                      control1: LayoutPoint(x: dx - $0.control1.x, y: $0.control1.y + dy),
                      control2: LayoutPoint(x: dx - $0.control2.x, y: $0.control2.y + dy),
                      end: LayoutPoint(x: dx - $0.end.x, y: $0.end.y + dy),
                      kind: $0.kind)
        })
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

    /// Elbow (tree / tree-table): out of the parent's right edge, a
    /// vertical spine segment midway, then into the child's left edge.
    /// Both control points share the spine x, so the cubic approximates
    /// the right-angle path; `kind == .elbow` lets the UI draw it sharp.
    private func elbowConnector(from parent: LayoutRect, to child: LayoutRect,
                                fromId: String, toId: String) -> Connector {
        let start = LayoutPoint(x: parent.maxX, y: parent.center.y)
        let end = LayoutPoint(x: child.minX, y: child.center.y)
        let spineX = (start.x + end.x) / 2
        return Connector(
            fromId: fromId, toId: toId, start: start,
            control1: LayoutPoint(x: spineX, y: start.y),
            control2: LayoutPoint(x: spineX, y: end.y),
            end: end, kind: .elbow)
    }

    /// One arm of a `}` brace: the curve leaves the parent, bows out to
    /// the brace spine (close to the children) and meets the child
    /// horizontally. Sibling arms sharing a `fromId` together read as a
    /// brace; `kind == .brace` lets the UI draw a true brace glyph.
    private func braceConnector(from parent: LayoutRect, to child: LayoutRect,
                                fromId: String, toId: String) -> Connector {
        let start = LayoutPoint(x: parent.maxX, y: parent.center.y)
        let end = LayoutPoint(x: child.minX, y: child.center.y)
        let spineX = start.x + (end.x - start.x) * 0.72
        return Connector(
            fromId: fromId, toId: toId, start: start,
            control1: LayoutPoint(x: spineX, y: start.y),
            control2: LayoutPoint(x: spineX, y: end.y),
            end: end, kind: .brace)
    }

    private func verticalConnector(from parent: LayoutRect, to child: LayoutRect,
                                   fromId: String, toId: String) -> Connector {
        let start = LayoutPoint(x: parent.center.x, y: parent.maxY)
        let end = LayoutPoint(x: child.center.x, y: child.minY)
        let bend = max(16, abs(end.y - start.y) / 2)
        return Connector(
            fromId: fromId, toId: toId, start: start,
            control1: LayoutPoint(x: start.x, y: start.y + bend),
            control2: LayoutPoint(x: end.x, y: end.y - bend),
            end: end)
    }
}
