import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MindBridgeCore

/// The mind-map canvas: dot-grid background, Bézier connectors,
/// relationships / boundaries / summaries drawn in a SwiftUI Canvas,
/// topic nodes as SwiftUI views on top. World -> screen mapping:
/// screen = viewportCentre + offset + world * scale.
struct CanvasView: View {
    @ObservedObject var state: DocumentState

    @FocusState private var canvasFocused: Bool
    @State private var panStartOffset: CGSize?
    @State private var magnifyBaseScale: CGFloat?
    @State private var draggingId: String?
    @State private var dragTranslation: CGSize = .zero
    @State private var dropTargetId: String?
    @State private var guides: [AlignmentGuide] = []
    @State private var dropTargeted = false
    @State private var scrollMonitor: Any?
    @State private var didInitialFit = false

    private struct AlignmentGuide: Equatable {
        var vertical: Bool
        var position: Double // world coordinate
    }

    static let branchPalette: [Color] = [
        .blue, .orange, .green, .purple, .pink, .teal, .indigo, .brown
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                backgroundLayer(size: size)
                connectorLayer(size: size)
                nodeLayer(size: size)
                overlays(size: size)
            }
            .clipped()
            .onAppear {
                state.viewportSize = size
                canvasFocused = true
                installScrollMonitor()
                if !didInitialFit {
                    didInitialFit = true
                    let bounds = state.layout.bounds
                    if bounds.size.width > Double(size.width)
                        || bounds.size.height > Double(size.height) {
                        state.fitToView()
                    }
                }
            }
            .onDisappear { removeScrollMonitor() }
            .onChange(of: size) { _, newSize in
                state.viewportSize = newSize
            }
        }
        .focusable()
        .focused($canvasFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.tab, .return, .delete, .deleteForward,
                           .upArrow, .downArrow, .leftArrow, .rightArrow,
                           KeyEquivalent("."), KeyEquivalent("c"),
                           KeyEquivalent("v"), KeyEquivalent("d")],
                    phases: .down) { press in
            handleKey(press)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
    }

    // MARK: Coordinate mapping

    private func screenPoint(_ world: LayoutPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + state.offset.width + CGFloat(world.x) * state.scale,
                y: size.height / 2 + state.offset.height + CGFloat(world.y) * state.scale)
    }

    private func worldPoint(_ screen: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: (screen.x - size.width / 2 - state.offset.width) / state.scale,
                y: (screen.y - size.height / 2 - state.offset.height) / state.scale)
    }

    private func screenRect(_ frame: LayoutRect, in size: CGSize) -> CGRect {
        let origin = screenPoint(frame.origin, in: size)
        return CGRect(x: origin.x, y: origin.y,
                      width: CGFloat(frame.size.width) * state.scale,
                      height: CGFloat(frame.size.height) * state.scale)
    }

    /// depth + branch colour per topic id, from a DFS of the sheet.
    private var topicMeta: [String: (depth: Int, color: Color)] {
        var meta: [String: (Int, Color)] = [:]
        func visit(_ topic: Topic, depth: Int, color: Color) {
            meta[topic.id] = (depth, color)
            for child in topic.children {
                visit(child, depth: depth + 1, color: color)
            }
            for (index, free) in topic.detachedChildren.enumerated() {
                visit(free, depth: depth + 1,
                      color: Self.branchPalette[index % Self.branchPalette.count])
            }
        }
        let root = state.sheet.rootTopic
        meta[root.id] = (0, .accentColor)
        for (index, child) in root.children.enumerated() {
            visit(child, depth: 1,
                  color: Self.branchPalette[index % Self.branchPalette.count])
        }
        for (index, free) in root.detachedChildren.enumerated() {
            visit(free, depth: 1,
                  color: Self.branchPalette[(index + 3) % Self.branchPalette.count])
        }
        return meta
    }

    // MARK: Layers

    private func backgroundLayer(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            context.fill(Path(CGRect(origin: .zero, size: canvasSize)),
                         with: .color(Color(nsColor: .windowBackgroundColor)))
            // Dot grid, anchored to world coordinates so it pans/zooms.
            let spacing = max(12, 24 * state.scale)
            let originX = (canvasSize.width / 2 + state.offset.width)
                .truncatingRemainder(dividingBy: spacing)
            let originY = (canvasSize.height / 2 + state.offset.height)
                .truncatingRemainder(dividingBy: spacing)
            var dots = Path()
            var x = originX
            while x < canvasSize.width {
                var y = originY
                while y < canvasSize.height {
                    dots.addEllipse(in: CGRect(x: x - 1.2, y: y - 1.2,
                                               width: 2.4, height: 2.4))
                    y += spacing
                }
                x += spacing
            }
            context.fill(dots, with: .color(.secondary.opacity(0.35)))
        }
        .contentShape(Rectangle())
        .gesture(panGesture)
        .simultaneousGesture(magnifyGesture)
        .onTapGesture(count: 2) { location in
            state.addFreeTopic(at: worldPoint(location, in: size))
        }
        .onTapGesture {
            state.select(topicId: nil)
            state.pendingRelationshipFromId = nil
            canvasFocused = true
        }
        .contextMenu {
            Button("新增自由主題") {
                state.addFreeTopic(at: worldPoint(
                    CGPoint(x: size.width / 2, y: size.height / 2), in: size))
            }
            Divider()
            Button("適應畫面") { state.fitToView() }
            Button("實際大小（100%）") { state.setScale(1) }
            Button("置中中心主題") { state.center(on: state.sheet.rootTopic.id) }
        }
    }

    private func connectorLayer(size: CGSize) -> some View {
        let layout = state.layout
        let meta = topicMeta
        return Canvas { context, _ in
            // Boundaries first (behind everything).
            for (owner, boundary) in allBoundaries() {
                guard let rect = rangeRect(owner: owner, range: boundary.childRange,
                                           layout: layout, in: size) else { continue }
                let inflated = rect.insetBy(dx: -14 * state.scale, dy: -14 * state.scale)
                let path = Path(roundedRect: inflated, cornerRadius: 14 * state.scale)
                context.fill(path, with: .color(.orange.opacity(0.08)))
                context.stroke(path, with: .color(.orange.opacity(0.7)),
                               style: StrokeStyle(lineWidth: 1.5 * state.scale,
                                                  dash: [6 * state.scale, 4 * state.scale]))
                if !boundary.title.isEmpty {
                    context.draw(Text(boundary.title)
                        .font(.system(size: 11 * state.scale))
                        .foregroundColor(.orange),
                        at: CGPoint(x: inflated.minX + 8 * state.scale,
                                    y: inflated.minY + 9 * state.scale),
                        anchor: .leading)
                }
            }
            // Branch connectors.
            for connector in layout.connectors {
                var path = Path()
                path.move(to: screenPoint(connector.start, in: size))
                path.addCurve(to: screenPoint(connector.end, in: size),
                              control1: screenPoint(connector.control1, in: size),
                              control2: screenPoint(connector.control2, in: size))
                let color = meta[connector.toId]?.color ?? .secondary
                context.stroke(path, with: .color(color.opacity(0.75)),
                               style: StrokeStyle(lineWidth: 2.2 * state.scale,
                                                  lineCap: .round))
            }
            // Relationships (dashed curves between topic centres).
            for relationship in state.sheet.relationships {
                guard let from = layout.frames[relationship.end1Id],
                      let to = layout.frames[relationship.end2Id] else { continue }
                let start = screenPoint(from.center, in: size)
                let end = screenPoint(to.center, in: size)
                let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
                let lift = max(40 * state.scale, abs(end.x - start.x) * 0.25)
                var path = Path()
                path.move(to: start)
                path.addQuadCurve(to: end,
                                  control: CGPoint(x: mid.x, y: mid.y - lift))
                context.stroke(path, with: .color(.pink.opacity(0.8)),
                               style: StrokeStyle(lineWidth: 1.6 * state.scale,
                                                  dash: [5 * state.scale, 4 * state.scale]))
                if !relationship.title.isEmpty {
                    context.draw(Text(relationship.title)
                        .font(.system(size: 11 * state.scale))
                        .foregroundColor(.pink),
                        at: CGPoint(x: mid.x, y: mid.y - lift / 2))
                }
            }
            // Summaries: bracket beside the covered range + line to the
            // summary topic.
            for (owner, summary) in allSummaries() {
                guard let rect = rangeRect(owner: owner, range: summary.childRange,
                                           layout: layout, in: size),
                      let summaryFrame = layout.frames[summary.topicId] else { continue }
                let summaryRect = screenRect(summaryFrame, in: size)
                let bracketX = rect.maxX + 16 * state.scale
                var bracket = Path()
                bracket.move(to: CGPoint(x: bracketX, y: rect.minY))
                bracket.addLine(to: CGPoint(x: bracketX + 8 * state.scale,
                                            y: rect.midY))
                bracket.addLine(to: CGPoint(x: bracketX, y: rect.maxY))
                context.stroke(bracket, with: .color(.teal),
                               style: StrokeStyle(lineWidth: 2 * state.scale,
                                                  lineCap: .round, lineJoin: .round))
                var link = Path()
                link.move(to: CGPoint(x: bracketX + 8 * state.scale, y: rect.midY))
                link.addLine(to: CGPoint(x: summaryRect.minX, y: summaryRect.midY))
                context.stroke(link, with: .color(.teal.opacity(0.7)),
                               lineWidth: 1.4 * state.scale)
            }
            // Smart alignment guides while dragging.
            for guide in guides {
                var line = Path()
                if guide.vertical {
                    let x = screenPoint(LayoutPoint(x: guide.position, y: 0), in: size).x
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                } else {
                    let y = screenPoint(LayoutPoint(x: 0, y: guide.position), in: size).y
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(line, with: .color(.pink.opacity(0.8)),
                               style: StrokeStyle(lineWidth: 1,
                                                  dash: [4, 3]))
            }
        }
        .allowsHitTesting(false)
    }

    private func nodeLayer(size: CGSize) -> some View {
        let layout = state.layout
        let meta = topicMeta
        let hitSet = Set(state.searchHitIds)
        let currentHit = state.searchHitIds.indices.contains(state.currentHitIndex)
            ? state.searchHitIds[state.currentHitIndex] : nil
        return ZStack {
            ForEach(Array(layout.frames.keys), id: \.self) { id in
                if let frame = layout.frames[id], let topic = state.topic(id) {
                    let rect = screenRect(frame, in: size)
                    let isDragging = draggingId == id
                    TopicNodeView(
                        state: state,
                        topic: topic,
                        depth: meta[id]?.depth ?? 2,
                        branchColor: meta[id]?.color ?? .blue,
                        isSelected: state.selectedTopicId == id,
                        isSearchHit: hitSet.contains(id),
                        isCurrentHit: currentHit == id,
                        isDimmed: !matchesFilter(topic),
                        isDropTarget: dropTargetId == id,
                        scale: state.scale,
                        onEditFinished: { canvasFocused = true })
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX + (isDragging ? dragTranslation.width : 0),
                              y: rect.midY + (isDragging ? dragTranslation.height : 0))
                    .zIndex(isDragging ? 10 : 1)
                    .onTapGesture(count: 2) {
                        state.select(topicId: id)
                        state.editingTopicId = id
                    }
                    .onTapGesture { handleNodeTap(id) }
                    .gesture(nodeDragGesture(id: id, size: size))
                    .contextMenu { nodeContextMenu(id: id) }
                }
            }
        }
    }

    @ViewBuilder
    private func nodeContextMenu(id: String) -> some View {
        Button("新增子主題（Tab）") { state.addChild(to: id) }
        Button("新增同級主題（Enter）") { state.addSibling(to: id) }
        Button("編輯文字") {
            state.select(topicId: id)
            state.editingTopicId = id
        }
        Divider()
        Button("複製主題") {
            state.select(topicId: id)
            state.duplicateSelected()
        }
        Button("新增關聯線…") {
            state.select(topicId: id)
            state.pendingRelationshipFromId = id
        }
        Button("新增外框") { state.addBoundary(topicId: id) }
        Button("新增概要") { state.addSummary(topicId: id) }
        Menu("結構") {
            ForEach(StructureType.allCases, id: \.self) { type in
                Button(structureName(type)) { state.setStructure(topicId: id, type) }
            }
        }
        Divider()
        Button("摺疊／展開（⌘.）") { state.toggleCollapse(topicId: id) }
        Button("刪除主題", role: .destructive) {
            state.select(topicId: id)
            state.deleteSelected()
        }
    }

    func structureName(_ type: StructureType) -> String {
        switch type {
        case .mindMap: return "心智圖"
        case .logic: return "邏輯圖"
        case .brace: return "括弧圖"
        case .orgChart: return "組織圖"
        case .tree: return "樹狀圖"
        case .timeline: return "時間軸"
        case .fishbone: return "魚骨圖"
        case .treeTable: return "樹格圖"
        case .matrix: return "矩陣圖"
        }
    }

    // MARK: Overlays

    @ViewBuilder
    private func overlays(size: CGSize) -> some View {
        VStack {
            if let fromId = state.pendingRelationshipFromId {
                HStack(spacing: 8) {
                    Image(systemName: "link")
                    Text("點選目標主題以建立關聯線（來源：\(state.topic(fromId)?.title ?? "")）")
                    Button("取消") { state.pendingRelationshipFromId = nil }
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(.regularMaterial))
                .padding(.top, 64)
            }
            Spacer()
            HStack(alignment: .bottom) {
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    minimap(size: size)
                    zoomControls
                }
            }
            .padding(14)
        }
        if isEmptyMap {
            emptyState
        }
        if dropTargeted {
            ZStack {
                Color.accentColor.opacity(0.12)
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 36))
                    Text("放開以開啟 .xmind 檔案")
                        .font(.headline)
                }
                .foregroundStyle(Color.accentColor)
            }
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                .padding(10))
            .allowsHitTesting(false)
        }
    }

    private var isEmptyMap: Bool {
        state.sheet.rootTopic.children.isEmpty
            && state.sheet.rootTopic.detachedChildren.isEmpty
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text("從中心主題開始")
                .font(.headline)
            Text("按 Tab 新增子主題、Enter 新增同級主題\n雙擊空白處新增自由主題，或從範本開始")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("新增子主題") {
                    state.addChild(to: state.sheet.rootTopic.id)
                }
                .keyboardShortcut(.defaultAction)
                Button("從範本開始…") {
                    NotificationCenter.default.post(
                        name: .mindBridgeShowTemplates, object: nil)
                }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 14).fill(.regularMaterial))
        .shadow(radius: 8)
        .offset(y: 130)
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button { state.zoom(by: 1 / 1.2) } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .help("縮小（⌘-）")
            Menu {
                ForEach([25, 50, 75, 100, 125, 150, 200], id: \.self) { percent in
                    Button("\(percent)%") {
                        state.setScale(CGFloat(percent) / 100)
                    }
                }
                Divider()
                Button("適應畫面") { state.fitToView() }
            } label: {
                Text("\(Int((state.scale * 100).rounded()))%")
                    .font(.callout.monospacedDigit())
                    .frame(minWidth: 44)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button { state.zoom(by: 1.2) } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .help("放大（⌘+）")
            Button { state.fitToView() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .help("適應畫面")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(.regularMaterial))
    }

    private func minimap(size: CGSize) -> some View {
        let layout = state.layout
        let bounds = layout.bounds
        let mapSize = CGSize(width: 168, height: 112)
        let fit = min(mapSize.width / CGFloat(max(bounds.size.width + 40, 1)),
                      mapSize.height / CGFloat(max(bounds.size.height + 40, 1)))
        func mapPoint(_ world: LayoutPoint) -> CGPoint {
            CGPoint(x: mapSize.width / 2 + CGFloat(world.x - bounds.center.x) * fit,
                    y: mapSize.height / 2 + CGFloat(world.y - bounds.center.y) * fit)
        }
        // Visible world rect, for the viewport indicator.
        let topLeft = worldPoint(.zero, in: size)
        let bottomRight = worldPoint(CGPoint(x: size.width, y: size.height), in: size)
        let viewportRect = CGRect(
            x: mapPoint(LayoutPoint(x: Double(topLeft.x), y: Double(topLeft.y))).x,
            y: mapPoint(LayoutPoint(x: Double(topLeft.x), y: Double(topLeft.y))).y,
            width: (bottomRight.x - topLeft.x) * fit,
            height: (bottomRight.y - topLeft.y) * fit)
        return Canvas { context, _ in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: mapSize),
                              cornerRadius: 8),
                         with: .color(Color(nsColor: .controlBackgroundColor)
                            .opacity(0.9)))
            for (id, frame) in layout.frames {
                let origin = mapPoint(frame.origin)
                let rect = CGRect(x: origin.x, y: origin.y,
                                  width: max(3, CGFloat(frame.size.width) * fit),
                                  height: max(2, CGFloat(frame.size.height) * fit))
                let color: Color = id == state.sheet.rootTopic.id
                    ? .accentColor : .secondary.opacity(0.55)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5),
                             with: .color(color))
            }
            context.stroke(Path(viewportRect), with: .color(.accentColor),
                           lineWidth: 1.2)
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(Color.secondary.opacity(0.3)))
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let world = CGPoint(
                x: bounds.center.x + Double((value.location.x - mapSize.width / 2) / fit),
                y: bounds.center.y + Double((value.location.y - mapSize.height / 2) / fit))
            state.offset = CGSize(width: -CGFloat(world.x) * state.scale,
                                  height: -CGFloat(world.y) * state.scale)
        })
        .help("小地圖：點按或拖曳移動視角")
    }

    // MARK: Gestures

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if panStartOffset == nil { panStartOffset = state.offset }
                guard let start = panStartOffset else { return }
                state.offset = CGSize(width: start.width + value.translation.width,
                                      height: start.height + value.translation.height)
            }
            .onEnded { _ in panStartOffset = nil }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if magnifyBaseScale == nil { magnifyBaseScale = state.scale }
                guard let base = magnifyBaseScale else { return }
                state.setScale(base * value.magnification)
            }
            .onEnded { _ in magnifyBaseScale = nil }
    }

    private func nodeDragGesture(id: String, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                draggingId = id
                let snapped = snappedTranslation(id: id,
                                                 translation: value.translation)
                dragTranslation = snapped.translation
                guides = snapped.guides
                dropTargetId = dropTarget(dragging: id,
                                          translation: dragTranslation)
            }
            .onEnded { _ in
                defer {
                    draggingId = nil
                    dragTranslation = .zero
                    dropTargetId = nil
                    guides = []
                }
                guard id != state.sheet.rootTopic.id else { return }
                if let target = dropTargetId {
                    state.move(topicId: id, toParent: target)
                } else if state.sheet.freeTopics.contains(where: { $0.id == id }),
                          let frame = state.layout.frames[id] {
                    state.moveFreeTopic(
                        topicId: id,
                        to: CGPoint(x: CGFloat(frame.minX)
                                        + dragTranslation.width / state.scale,
                                    y: CGFloat(frame.minY)
                                        + dragTranslation.height / state.scale))
                }
                // Attached topics dropped on empty space snap back.
            }
    }

    /// Snap the dragged node's centre/edges to other nodes' centre/edges
    /// (smart alignment guides), within 6 world points.
    private func snappedTranslation(id: String, translation: CGSize)
        -> (translation: CGSize, guides: [AlignmentGuide]) {
        guard let frame = state.layout.frames[id] else { return (translation, []) }
        let dx = Double(translation.width / state.scale)
        let dy = Double(translation.height / state.scale)
        let movedXs = [frame.minX + dx, frame.center.x + dx, frame.maxX + dx]
        let movedYs = [frame.minY + dy, frame.center.y + dy, frame.maxY + dy]
        var bestX: (correction: Double, guide: Double)?
        var bestY: (correction: Double, guide: Double)?
        for (otherId, other) in state.layout.frames where otherId != id {
            for candidate in [other.minX, other.center.x, other.maxX] {
                for moved in movedXs {
                    let correction = candidate - moved
                    if abs(correction) < 6,
                       bestX == nil || abs(correction) < abs(bestX!.correction) {
                        bestX = (correction, candidate)
                    }
                }
            }
            for candidate in [other.minY, other.center.y, other.maxY] {
                for moved in movedYs {
                    let correction = candidate - moved
                    if abs(correction) < 6,
                       bestY == nil || abs(correction) < abs(bestY!.correction) {
                        bestY = (correction, candidate)
                    }
                }
            }
        }
        var result = translation
        var found: [AlignmentGuide] = []
        if let bestX {
            result.width += CGFloat(bestX.correction) * state.scale
            found.append(AlignmentGuide(vertical: true, position: bestX.guide))
        }
        if let bestY {
            result.height += CGFloat(bestY.correction) * state.scale
            found.append(AlignmentGuide(vertical: false, position: bestY.guide))
        }
        return (result, found)
    }

    private func dropTarget(dragging id: String, translation: CGSize) -> String? {
        guard let frame = state.layout.frames[id],
              let dragged = state.topic(id) else { return nil }
        let center = LayoutPoint(
            x: frame.center.x + Double(translation.width / state.scale),
            y: frame.center.y + Double(translation.height / state.scale))
        for (otherId, other) in state.layout.frames
        where otherId != id && dragged.find(id: otherId) == nil {
            if center.x >= other.minX, center.x <= other.maxX,
               center.y >= other.minY, center.y <= other.maxY {
                return otherId
            }
        }
        return nil
    }

    private func handleNodeTap(_ id: String) {
        canvasFocused = true
        if let fromId = state.pendingRelationshipFromId, fromId != id {
            state.addRelationship(from: fromId, to: id)
            state.pendingRelationshipFromId = nil
            state.select(topicId: id)
            return
        }
        // Topic link: clicking a linked topic jumps to its target when
        // already selected (first click selects, second follows).
        if state.selectedTopicId == id,
           let target = state.topic(id)?.topicLink?.targetTopicId,
           state.topic(target) != nil {
            state.reveal(topicId: target)
            return
        }
        state.select(topicId: id)
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard state.editingTopicId == nil else { return .ignored }
        let command = press.modifiers.contains(.command)
        switch press.key {
        case .tab where !command:
            state.addChild(to: state.selectedTopicId)
            return .handled
        case .return where !command:
            state.addSibling(to: state.selectedTopicId)
            return .handled
        case .delete, .deleteForward:
            if command || press.key == .delete {
                state.deleteSelected()
                return .handled
            }
            return .ignored
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            moveSelection(direction: press.key)
            return .handled
        case KeyEquivalent(".") where command:
            if let id = state.selectedTopicId { state.toggleCollapse(topicId: id) }
            return .handled
        case KeyEquivalent("c") where command:
            state.copySelected()
            return .handled
        case KeyEquivalent("v") where command:
            state.pasteAsChild()
            return .handled
        case KeyEquivalent("d") where command:
            state.duplicateSelected()
            return .handled
        default:
            return .ignored
        }
    }

    /// Spatial arrow-key navigation: nearest node centre in that direction.
    private func moveSelection(direction: KeyEquivalent) {
        let layout = state.layout
        guard let currentId = state.selectedTopicId,
              let current = layout.frames[currentId] else {
            state.select(topicId: state.sheet.rootTopic.id)
            return
        }
        var best: (id: String, score: Double)?
        for (id, frame) in layout.frames where id != currentId {
            let dx = frame.center.x - current.center.x
            let dy = frame.center.y - current.center.y
            let primary: Double
            let secondary: Double
            switch direction {
            case .leftArrow: primary = -dx; secondary = abs(dy)
            case .rightArrow: primary = dx; secondary = abs(dy)
            case .upArrow: primary = -dy; secondary = abs(dx)
            default: primary = dy; secondary = abs(dx)
            }
            guard primary > 4 else { continue }
            let score = primary + secondary * 2.5
            if best == nil || score < best!.score { best = (id, score) }
        }
        if let best { state.select(topicId: best.id) }
    }

    // MARK: Scroll-wheel zoom / drop

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        let state = self.state
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard event.modifierFlags.contains(.command) else { return event }
            MainActor.assumeIsolated {
                let factor = 1 + event.scrollingDeltaY * 0.01
                state.setScale(state.scale * min(max(factor, 0.8), 1.25))
            }
            return nil
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.pathExtension.lowercased() == "xmind" else { return }
            DispatchQueue.main.async {
                NSDocumentController.shared.openDocument(
                    withContentsOf: url, display: true) { _, _, _ in }
            }
        }
        return true
    }

    // MARK: Boundaries / summaries / filter

    private func allBoundaries() -> [(owner: Topic, boundary: Boundary)] {
        var result: [(Topic, Boundary)] = []
        state.sheet.rootTopic.walk { topic in
            for boundary in topic.boundaries { result.append((topic, boundary)) }
        }
        return result
    }

    private func allSummaries() -> [(owner: Topic, summary: Summary)] {
        var result: [(Topic, Summary)] = []
        state.sheet.rootTopic.walk { topic in
            for summary in topic.summaries { result.append((topic, summary)) }
        }
        return result
    }

    /// Union of the frames of the owner's children in `range`.
    private func rangeRect(owner: Topic, range: ClosedRange<Int>?,
                           layout: LayoutResult, in size: CGSize) -> CGRect? {
        guard let range else { return nil }
        var union: CGRect?
        for index in range where owner.children.indices.contains(index) {
            let child = owner.children[index]
            // Include the child's whole visible subtree.
            var ids: [String] = []
            child.walk { ids.append($0.id) }
            for id in ids {
                guard let frame = layout.frames[id] else { continue }
                let rect = screenRect(frame, in: size)
                union = union?.union(rect) ?? rect
            }
        }
        return union
    }

    private func matchesFilter(_ topic: Topic) -> Bool {
        if let filterLabel = state.filterLabel,
           !topic.labels.contains(where: { $0.title == filterLabel }) {
            return false
        }
        if let filterMarker = state.filterMarker,
           !topic.markers.contains(where: {
               $0.markerId == filterMarker || $0.markerId.hasPrefix(filterMarker)
           }) {
            return false
        }
        return true
    }
}
