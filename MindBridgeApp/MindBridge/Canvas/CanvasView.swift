import AppKit
import MindBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// The mind-map canvas: background, lines, topics, and all mouse and
/// keyboard interaction. World -> screen mapping:
/// screen = viewport centre + offset + world * scale.
struct CanvasView: View {
    @ObservedObject var state: DocumentState

    @AppStorage(Prefs.canvasBackground.key)
    private var canvasBackground = Prefs.canvasBackground.defaultValue
    @AppStorage(Prefs.showMinimap.key)
    private var showMinimap = Prefs.showMinimap.defaultValue

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var canvasFocused: Bool
    @State private var panStart: CGSize?
    @State private var marquee: CGRect?
    @State private var magnifyStart: CGFloat?
    @State private var drag: TopicDrag?
    @State private var controlDrag: (index: String, point: LayoutPoint)?
    @State private var fileDropTarget: String?
    @State private var isFileOver = false
    @State private var pointer: CGPoint = .zero
    @State private var minimapDragWorld: CGRect?
    @State private var hasAppeared = false

    /// Topics being dragged and where they would land.
    private struct TopicDrag {
        var ids: Set<String>
        var translation: CGSize
        var target: Target?
        var guides: [Guide] = []

        enum Target: Equatable {
            case child(of: String)
            case sibling(parentId: String, index: Int, line: LayoutRect)
        }
        struct Guide: Equatable {
            var vertical: Bool
            var position: Double
        }
    }

    /// Topics move while they are dragged, so their own coordinates are no
    /// use for following the pointer.
    private static let space = "canvas"

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                background(size)
                zones(size)
                MapLines(sheet: state.shownSheet, layout: state.layout, styles: state.styles,
                         faded: fadedIds,
                         scale: state.scale, place: { screen($0, size) },
                         selected: state.selectedMark)
                    .id("lines")
                topics(size)
                dragFeedback(size)
                quickBar(size)
                controlHandles(size)
                zoneHandles(size)
                if let marquee {
                    Rectangle().fill(Color.accentColor.opacity(0.12))
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                        .frame(width: marquee.width, height: marquee.height)
                        .position(x: marquee.midX, y: marquee.midY)
                        .allowsHitTesting(false)
                }
                overlays(size).environment(\.colorScheme, state.controlScheme(app: colorScheme))
            }
            .coordinateSpace(.named(Self.space))
            .clipped()
            .background(ScrollWheelMonitor { event, location in
                scroll(event, at: location, in: size)
            })
            .onContinuousHover { phase in
                if case .active(let point) = phase { pointer = point }
            }
            .onAppear {
                state.viewportChanged(to: size)
                canvasFocused = true
                if !hasAppeared {
                    hasAppeared = true
                    state.showWholeMap()
                }
            }
            .onChange(of: size) { _, newSize in state.viewportChanged(to: newSize) }
            .onDrop(of: [.fileURL, .image],
                    delegate: FileDrop(state: state, target: $fileDropTarget, isOver: $isFileOver,
                                       topicAt: { topic(at: $0, size) }))
        }
        .focusable()
        .focused($canvasFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
        .onCommand(#selector(NSText.copy(_:))) { state.copySelected() }
        .onCommand(#selector(NSText.cut(_:))) { state.cutSelected() }
        .onCommand(#selector(NSText.paste(_:))) { state.paste() }
        .onDeleteCommand { state.deleteSelected() }
        .onCommand(#selector(NSText.selectAll(_:))) {
            state.select(topicIds: Array(state.layout.frames.keys))
        }
        .onChange(of: state.editingTopicId) { _, editing in
            if editing == nil { canvasFocused = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mindBridgeFocusMap)) { _ in canvasFocused = true }
    }

    // MARK: Coordinates

    private func screen(_ world: LayoutPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + state.offset.width + world.x * state.scale,
                y: size.height / 2 + state.offset.height + world.y * state.scale)
    }

    private func world(_ screen: CGPoint, _ size: CGSize) -> LayoutPoint {
        LayoutPoint(x: (screen.x - size.width / 2 - state.offset.width) / state.scale,
                    y: (screen.y - size.height / 2 - state.offset.height) / state.scale)
    }

    private func screen(_ frame: LayoutRect, _ size: CGSize) -> CGRect {
        CGRect(origin: screen(frame.origin, size),
               size: CGSize(width: frame.size.width * state.scale,
                            height: frame.size.height * state.scale))
    }

    private func topic(at point: CGPoint, _ size: CGSize, excluding ids: Set<String> = []) -> String? {
        let point = world(point, size)
        return state.layout.frames.first { id, frame in
            !ids.contains(id) && point.x >= frame.minX && point.x <= frame.maxX
                && point.y >= frame.minY && point.y <= frame.maxY
        }?.key
    }

    /// The boundary edge or relationship under a point.
    private func mark(at point: CGPoint, _ size: CGSize) -> CanvasMark? {
        for relationship in state.sheet.relationships {
            guard let geometry = RelationshipGeometry(relationship, sheet: state.sheet,
                                                      layout: state.layout) else { continue }
            let path = geometry.path(shape: state.sheet.style(of: relationship).shape,
                                     place: { screen($0, size) })
            if path.strokedPath(StrokeStyle(lineWidth: 14)).contains(point) {
                return .relationship(relationship.id)
            }
        }
        // The innermost boundary: edge or title, not its whole inside.
        for boundary in state.layout.boundaries.sorted(by: {
            $0.frame.size.width < $1.frame.size.width
        }) {
            let area = screen(boundary.frame, size)
            let title = CGRect(x: area.minX, y: area.minY, width: min(120, area.width), height: 20)
            if area.insetBy(dx: -6, dy: -6).contains(point),
               !area.insetBy(dx: 7, dy: 7).contains(point) || title.contains(point) {
                return .boundary(ownerId: boundary.ownerId, id: boundary.boundaryId)
            }
        }
        return nil
    }

    // MARK: Background

    private func background(_ size: CGSize) -> some View {
        let pattern = canvasBackground
        let fill = Color(hex: state.styles.background) ?? Color(nsColor: .windowBackgroundColor)
        let dark = SheetStyles.isDark(state.shownSheet)
        let ink: Color = state.styles.background == nil ? .secondary : dark ? .white : .black
        let layout = state.layout, sheet = state.shownSheet, entries = state.workbook.extraEntries
        return Canvas { context, area in
            let whole = CGRect(origin: .zero, size: area)
            context.fill(Path(whole), with: .color(fill))
            context.drawWatermark(
                of: sheet, entries: entries,
                in: LayoutRect(origin: world(.zero, size), size: LayoutSize(
                    width: area.width / state.scale, height: area.height / state.scale)),
                scale: state.scale, place: { screen($0, size) })
            guard pattern != "none" else { return }
            // Not through the text of topics without a fill.
            context.clip(to: Path { path in
                for frame in layout.frames.values {
                    let rect = screen(frame, size)
                    if rect.intersects(whole) { path.addRect(rect) }
                }
            }, options: .inverse)
            // Anchored to the map, so it pans and zooms along.
            var spacing = 24 * state.scale
            while spacing < 14 { spacing *= 2 }
            let startX = (area.width / 2 + state.offset.width).truncatingRemainder(dividingBy: spacing)
            let startY = (area.height / 2 + state.offset.height).truncatingRemainder(dividingBy: spacing)
            var path = Path()
            if pattern == "grid" {
                for x in stride(from: startX - spacing, to: area.width + spacing, by: spacing) {
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: area.height))
                }
                for y in stride(from: startY - spacing, to: area.height + spacing, by: spacing) {
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: area.width, y: y))
                }
                context.stroke(path, with: .color(ink.opacity(0.08)), lineWidth: 1)
            } else {
                for x in stride(from: startX - spacing, to: area.width + spacing, by: spacing) {
                    for y in stride(from: startY - spacing, to: area.height + spacing, by: spacing) {
                        path.addEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    }
                }
                context.fill(path, with: .color(ink.opacity(0.18)))
            }
        }
        .contentShape(Rectangle())
        .gesture(backgroundDrag(size))
        .simultaneousGesture(magnify(size))
        .onTapGesture { location in
            canvasFocused = true
            if let mark = mark(at: location, size) {
                state.select(mark: mark)
            } else if isDoubleClick, state.canAddFreeTopic {
                let point = world(location, size)
                state.addFreeTopic(at: CGPoint(x: point.x, y: point.y))
            } else {
                state.select(topicId: nil)
                state.pendingRelationshipFromId = nil
            }
        }
        .contextMenu {
            if let mark = mark(at: pointer, size) {
                markMenu(mark)
            } else {
                Button("在此新增自由主題") {
                    let point = world(pointer, size)
                    state.addFreeTopic(at: CGPoint(x: point.x, y: point.y))
                }
                .disabled(!state.canAddFreeTopic)
                Button("在此新增專區") { state.addZone(at: world(pointer, size)) }.disabled(!state.canAddFreeTopic)
                Button("貼上") { state.paste() }
                Divider()
                Button("適應畫面") { state.fitToView() }
                Button("實際大小") { state.setScale(1) }
                Button("回到中心主題") { state.center(on: state.visibleRootId) }
                Divider()
                Button("全部展開") { state.unfold(toLevel: nil) }
                Button("只展開到主要分支") { state.unfold(toLevel: 1) }
            }
        }
        .accessibilityLabel("畫布")
    }

    // MARK: Zones

    /// What takes the clicks on zones; MapLines draws them.
    private func zones(_ size: CGSize) -> some View {
        ForEach(state.layout.zones.sorted { $0.frame.size.width > $1.frame.size.width }, id: \.zoneId) { zone in
            let model = state.shownSheet.zones.first { $0.id == zone.zoneId }
            let area = screen(zone.frame, size), tab = model.map(MapLines.zoneTitleSize) ?? .zero
            let title = CGRect(x: area.minX, y: area.minY - ZoneFrame.titleHeight * state.scale,
                               width: tab.width * state.scale, height: tab.height * state.scale)
            if !zone.isFolded { zoneArea(zone.zoneId, area, size, isTitle: false) }
            zoneArea(zone.zoneId, title, size, isTitle: true)
        }
    }

    private func zoneArea(_ id: String, _ area: CGRect, _ size: CGSize, isTitle: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: area.width, height: area.height)
            .onTapGesture(coordinateSpace: .named(Self.space)) { location in
                canvasFocused = true
                if let mark = mark(at: location, size) {
                    state.select(mark: mark)
                } else if isDoubleClick {
                    let point = world(location, size)
                    if isTitle { state.toggleZone(id: id) } else { state.addFreeTopic(at: CGPoint(x: point.x, y: point.y)) }
                } else {
                    state.select(mark: .zone(id))
                }
            }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    let dx = value.translation.width / state.scale, dy = value.translation.height / state.scale
                    state.previewZone { $0.moveZone(id: id, dx: dx, dy: dy) }
                }
                .onEnded { value in
                    let dx = value.translation.width / state.scale, dy = value.translation.height / state.scale
                    state.previewZone(nil)
                    state.select(mark: .zone(id))
                    state.mutateSheet("移動專區") { $0.moveZone(id: id, dx: dx, dy: dy) }
                })
            .contextMenu {
                let folded = state.sheet.zones.first { $0.id == id }?.isFolded == true
                Button(folded ? "展開專區" : "收合專區") { state.toggleZone(id: id) }
                if !isTitle {
                    Button("在此新增自由主題") {
                        let point = world(pointer, size)
                        state.addFreeTopic(at: CGPoint(x: point.x, y: point.y))
                    }
                }
                Divider()
                markMenu(.zone(id))
            }
            .position(x: area.midX, y: area.midY)
            .accessibilityElement()
            .accessibilityLabel("專區 \(state.sheet.zones.first { $0.id == id }?.title ?? "")")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { state.select(mark: .zone(id)) }
            // Once is enough for the title and the area.
            .accessibilityHidden(!isTitle)
    }

    /// Corners of the selected zone, for its size.
    @ViewBuilder private func zoneHandles(_ size: CGSize) -> some View {
        if case .zone(let id) = state.selectedMark, let zone = state.sheet.zones.first(where: { $0.id == id }), !zone.fitsContent,
           let shown = state.layout.zones.first(where: { $0.zoneId == id }), !shown.isFolded {
            let area = screen(shown.frame, size)
            ForEach(0..<4, id: \.self) { corner in
                let left = corner % 2 == 0, top = corner < 2
                Circle().fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                    .frame(width: 11, height: 11)
                    .contentShape(Circle().inset(by: -6))
                    .position(x: left ? area.minX : area.maxX, y: top ? area.minY : area.maxY)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            state.previewZone { Self.resize(&$0, id, left, top, value.translation, state.scale) }
                        }
                        .onEnded { value in
                            state.previewZone(nil)
                            state.mutateSheet("變更專區大小") { Self.resize(&$0, id, left, top, value.translation, state.scale) }
                        })
                    .accessibilityLabel("調整專區大小")
            }
        }
    }

    private static func resize(_ sheet: inout Sheet, _ id: String, _ left: Bool, _ top: Bool,
                               _ translation: CGSize, _ scale: CGFloat) {
        guard let index = sheet.zones.firstIndex(where: { $0.id == id }) else { return }
        let old = sheet.zones[index].frame
        let dx = translation.width / scale, dy = translation.height / scale
        let width = max(old.size.width + (left ? -dx : dx), 60), height = max(old.size.height + (top ? -dy : dy), 40)
        sheet.zones[index].frame = LayoutRect(
            origin: LayoutPoint(x: left ? old.maxX - width : old.minX, y: top ? old.maxY - height : old.minY),
            size: LayoutSize(width: width, height: height))
    }

    @ViewBuilder private func markMenu(_ mark: CanvasMark) -> some View {
        Button("編輯") { state.select(mark: mark); state.inspectorVisible = true }
        Button("刪除", role: .destructive) { state.select(mark: mark); state.deleteSelected() }
    }

    // MARK: Topics

    /// Topics the filter leaves out.
    private var fadedIds: Set<String> {
        guard !state.filter.isEmpty else { return [] }
        var ids: Set<String> = []
        state.sheet.rootTopic.walk { if !state.filter.matches($0) { ids.insert($0.id) } }
        return ids
    }

    private func topics(_ size: CGSize) -> some View {
        let layout = state.layout
        let hits = Set(state.searchHitIds)
        let currentHit = state.searchHitIds.indices.contains(state.currentHitIndex)
            ? state.searchHitIds[state.currentHitIndex] : nil
        let visible = CGRect(origin: .zero, size: size).insetBy(dx: -80, dy: -80)
        // Only what is near the window is built; big maps stay smooth.
        let ids = layout.frames.keys.filter { id in
            drag?.ids.contains(id) == true || state.editingTopicId == id
                || screen(layout.frames[id]!, size).intersects(visible)
        }.sorted()
        let sides = foldSides(layout)
        var topicsById: [String: Topic] = [:]
        state.shownSheet.rootTopic.walk { topicsById[$0.id] = $0 }
        return ZStack {
            ForEach(ids, id: \.self) { id in
                if let frame = layout.frames[id], let topic = topicsById[id] {
                    let rect = screen(frame, size)
                    let isDragged = drag?.ids.contains(id) == true
                    TopicNodeView(
                        state: state, topic: topic, style: state.styles[id],
                        isSelected: state.isSelected(id), isPrimary: state.selection == [id],
                        isSearchHit: hits.contains(id), isCurrentHit: currentHit == id,
                        isDimmed: !state.filter.matches(topic),
                        isDropTarget: drag?.target == .child(of: id) || fileDropTarget == id,
                        isCell: layout.cellTopicIds.contains(id),
                        opensLeft: sides[id]?.left ?? false, opensDown: sides[id]?.down ?? false,
                        scale: state.scale, onEditFinished: { canvasFocused = true },
                        onActivate: { tap(id) })
                        .frame(width: rect.width, height: rect.height)
                        .onTapGesture { tap(id) }
                        .gesture(topicDrag(id, size))
                        .contextMenu { TopicMenu(state: state, topic: topic) }
                        .position(x: rect.midX + (isDragged ? drag!.translation.width : 0),
                                  y: rect.midY + (isDragged ? drag!.translation.height : 0))
                        .opacity(isDragged ? 0.75 : 1)
                        .zIndex(state.editingTopicId == id ? 20 : isDragged ? 10
                                : state.isSelected(id) ? 2 : 1)
                }
            }
        }
    }

    /// Where each topic's lines leave, so the folding button sits there.
    private func foldSides(_ layout: LayoutResult) -> [String: (left: Bool, down: Bool)] {
        var sides: [String: (left: Bool, down: Bool)] = [:]
        for connector in layout.connectors where sides[connector.fromId] == nil {
            guard connector.kind != .summary, connector.kind != .callout,
                  let from = layout.frames[connector.fromId] else { continue }
            sides[connector.fromId] = (left: connector.start.x <= from.minX + 1,
                                       down: connector.start.y >= from.maxY - 1)
        }
        // A folded branch has no lines: it opens away from its parent.
        for connector in layout.connectors where sides[connector.toId] == nil {
            guard let from = layout.frames[connector.fromId], let to = layout.frames[connector.toId]
            else { continue }
            sides[connector.toId] = (left: to.maxX < from.minX, down: false)
        }
        return sides
    }

    private func tap(_ id: String) {
        canvasFocused = true
        if let from = state.pendingRelationshipFromId, from != id {
            state.pendingRelationshipFromId = nil
            state.addRelationship(from: from, to: id)
            return
        }
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) || modifiers.contains(.shift) {
            state.toggleSelection(of: id)
        } else if isDoubleClick {
            state.select(topicId: id)
            state.editingTopicId = id
        } else {
            state.select(topicId: id)
            state.showsQuickBar = true
        }
    }

    /// Asked inside a single-tap handler. A separate `count: 2` gesture
    /// would hold every single click back until the double-click time has
    /// passed, so a quick click-then-Tab acted on the wrong topic.
    private var isDoubleClick: Bool {
        guard let event = NSApp.currentEvent,
              event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount >= 2
    }

    // MARK: Dragging topics

    private func topicDrag(_ id: String, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard id != state.visibleRootId, state.editingTopicId == nil else { return }
                if drag == nil {
                    if !state.isSelected(id) { state.select(topicId: id) }
                    var ids: Set<String> = []
                    for branch in state.selectedBranches { branch.walk { ids.insert($0.id) } }
                    drag = TopicDrag(ids: ids, translation: .zero)
                }
                guard var current = drag else { return }
                let target = Prefs.dragToReparentEnabled.value
                    ? dropTarget(at: value.location, excluding: current.ids, size) : nil
                current.target = target
                current.translation = value.translation
                current.guides = []
                // ⌘ switches the guides off for this drag.
                if target == nil, Prefs.smartGuidesEnabled.value,
                   !NSEvent.modifierFlags.contains(.command) {
                    (current.translation, current.guides) = snapped(id, value.translation, current.ids)
                }
                drag = current
            }
            .onEnded { _ in
                guard let current = drag else { return }
                drag = nil
                let ids = state.selectedBranches.map(\.id)
                switch current.target {
                case .child(let parent): state.move(topicIds: ids, toParent: parent)
                case .sibling(let parent, let index, _):
                    state.move(topicIds: ids, toParent: parent, at: index)
                case nil:
                    let free = Set(state.sheet.freeTopics.map(\.id))
                    // Off the branch it would vanish from view.
                    guard state.canAddFreeTopic else { return }
                    let distance = hypot(current.translation.width, current.translation.height)
                    // A nudge should not tear a branch off the map.
                    guard ids.allSatisfy(free.contains) || distance > 60 else { return }
                    state.place(topicIds: ids,
                                translatedBy: CGSize(width: current.translation.width / state.scale,
                                                     height: current.translation.height / state.scale))
                }
            }
    }

    /// The middle of a topic takes the drag as a child; its upper and
    /// lower edges, and the gaps between siblings, insert beside it.
    private func dropTarget(at point: CGPoint, excluding ids: Set<String>,
                            _ size: CGSize) -> TopicDrag.Target? {
        let layout = state.layout
        let at = world(point, size)
        var best: (distance: Double, id: String)?
        for (id, frame) in layout.frames where !ids.contains(id) {
            let dx = max(frame.minX - at.x, 0, at.x - frame.maxX)
            let dy = max(frame.minY - at.y, 0, at.y - frame.maxY)
            let distance = dx + dy
            if distance < 14, distance < best?.distance ?? .infinity { best = (distance, id) }
        }
        guard let id = best?.id, let frame = layout.frames[id] else { return nil }
        guard id != state.visibleRootId, let parent = state.sheet.rootTopic.parent(of: id),
              let index = parent.children.firstIndex(where: { $0.id == id }) else {
            return .child(of: id)
        }
        // Siblings side by side (org chart, timeline) are split left and
        // right, stacked ones above and below.
        let sideways = [.orgChart, .timeline].contains(state.sheet.effectiveStructure(of: parent.id))
        let share = sideways ? (at.x - frame.minX) / frame.size.width
                             : (at.y - frame.minY) / frame.size.height
        guard share < 0.25 || share > 0.75 else { return .child(of: id) }
        let after = share > 0.75
        // The far side of a clockwise map lists its branches bottom up.
        let isNext = after != state.runsBackwards(id, in: parent)
        let line = sideways
            ? LayoutRect(origin: LayoutPoint(x: after ? frame.maxX + 6 : frame.minX - 9, y: frame.minY),
                         size: LayoutSize(width: 3, height: frame.size.height))
            : LayoutRect(origin: LayoutPoint(x: frame.minX, y: after ? frame.maxY + 4 : frame.minY - 7),
                         size: LayoutSize(width: frame.size.width, height: 3))
        return .sibling(parentId: parent.id, index: isNext ? index + 1 : index, line: line)
    }

    /// Line the dragged topic up with the others when it is close.
    private func snapped(_ id: String, _ translation: CGSize,
                         _ ids: Set<String>) -> (CGSize, [TopicDrag.Guide]) {
        guard let frame = state.layout.frames[id] else { return (translation, []) }
        let reach = Prefs.snapDistance.value / state.scale
        func best(_ edges: [Double], _ others: (LayoutRect) -> [Double]) -> (shift: Double, at: Double)? {
            var best: (shift: Double, at: Double)?
            for (otherId, other) in state.layout.frames where !ids.contains(otherId) {
                for candidate in others(other) {
                    for edge in edges where abs(candidate - edge) < min(reach, abs(best?.shift ?? reach)) {
                        best = (candidate - edge, candidate)
                    }
                }
            }
            return best
        }
        let dx = translation.width / state.scale, dy = translation.height / state.scale
        var result = translation
        var guides: [TopicDrag.Guide] = []
        if let x = best([frame.minX + dx, frame.center.x + dx, frame.maxX + dx],
                        { [$0.minX, $0.center.x, $0.maxX] }) {
            result.width += x.shift * state.scale
            guides.append(.init(vertical: true, position: x.at))
        }
        if let y = best([frame.minY + dy, frame.center.y + dy, frame.maxY + dy],
                        { [$0.minY, $0.center.y, $0.maxY] }) {
            result.height += y.shift * state.scale
            guides.append(.init(vertical: false, position: y.at))
        }
        return (result, guides)
    }

    @ViewBuilder private func dragFeedback(_ size: CGSize) -> some View {
        if let drag {
            Canvas { context, area in
                for guide in drag.guides {
                    let point = screen(LayoutPoint(x: guide.position, y: guide.position), size)
                    let line = Path { path in
                        if guide.vertical {
                            path.move(to: CGPoint(x: point.x, y: 0))
                            path.addLine(to: CGPoint(x: point.x, y: area.height))
                        } else {
                            path.move(to: CGPoint(x: 0, y: point.y))
                            path.addLine(to: CGPoint(x: area.width, y: point.y))
                        }
                    }
                    context.stroke(line, with: .color(.red.opacity(0.7)),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                if case .sibling(_, _, let line) = drag.target {
                    context.fill(Path(roundedRect: screen(line, size), cornerRadius: 2),
                                 with: .color(.green))
                }
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: Quick bar

    /// Above the clicked topic, or below it near the top of the window.
    @ViewBuilder private func quickBar(_ size: CGSize) -> some View {
        if state.showsQuickBar, Prefs.showsQuickBar.value, drag == nil, state.editingTopicId == nil,
           !state.isZen, let id = state.selectedTopicId, state.selection == [id],
           let topic = state.topic(id), let frame = state.layout.frames[id] {
            let rect = screen(frame, size)
            let half = QuickBar.width / 2 + 8
            if rect.intersects(CGRect(origin: .zero, size: size)), size.width > half * 2 {
                QuickBar(state: state, topic: topic)
                    .position(quickBarPlace(for: id, rect, size))
                    .environment(\.colorScheme, state.controlScheme(app: colorScheme))
            }
        }
    }

    /// Above or below, straight or to one side, near by or further off:
    /// the first place that covers no other topic. In a crowded map that
    /// is below the toolbar, or else where it covers least.
    private func quickBarPlace(for id: String, _ rect: CGRect, _ size: CGSize) -> CGPoint {
        let half = QuickBar.width / 2 + 8, top = DocumentState.toolbarInset + 26, bottom = size.height - 26
        let others = state.layout.frames.filter { $0.key != id }.map { screen($0.value, size) }
        var places: [CGPoint] = []
        for gap in [32.0, 64, 96] {
            for y in [rect.minY - gap, rect.maxY + gap] where y >= top && y <= bottom {
                for x in [rect.midX, rect.minX + half, rect.maxX - half] {
                    places.append(CGPoint(x: min(max(x, half), size.width - half), y: y))
                }
            }
        }
        places.append(CGPoint(x: size.width / 2, y: top))
        var best = (covered: CGFloat.infinity, place: places[0])
        for place in places {
            let area = CGRect(x: place.x - half, y: place.y - 20, width: half * 2, height: 40)
            let covered = others.reduce(0) { sum, other in
                let shared = other.intersection(area)
                return shared.isNull ? sum : sum + shared.width * shared.height
            }
            if covered == 0 { return place }
            if covered < best.covered { best = (covered, place) }
        }
        return best.place
    }

    // MARK: Relationship handles

    @ViewBuilder private func controlHandles(_ size: CGSize) -> some View {
        if case .relationship(let id) = state.selectedMark,
           let relationship = state.sheet.relationships.first(where: { $0.id == id }),
           state.sheet.style(of: relationship).shape != "straight",
           let geometry = RelationshipGeometry(relationship, sheet: state.sheet, layout: state.layout) {
            handle("0", id, relationship.end1Id, geometry.control1, geometry.start, size)
            handle("1", id, relationship.end2Id, geometry.control2, geometry.end, size)
        }
        if case .relationship(let id) = state.selectedMark,
           let relationship = state.sheet.relationships.first(where: { $0.id == id }),
           let geometry = RelationshipGeometry(relationship, sheet: state.sheet, layout: state.layout) {
            endHandle("start", id, at: geometry.start, \.end1Id, size)
            endHandle("end", id, at: geometry.end, \.end2Id, size)
        }
    }

    private func handle(_ index: String, _ id: String, _ topicId: String, _ point: LayoutPoint,
                        _ anchor: LayoutPoint, _ size: CGSize) -> some View {
        let shown = controlDrag?.index == index ? controlDrag!.point : point
        let at = screen(shown, size), from = screen(anchor, size)
        return ZStack {
            Path { $0.move(to: from); $0.addLine(to: at) }
                .stroke(Color.accentColor.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .allowsHitTesting(false)
            Circle().fill(Color.white)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                .frame(width: 11, height: 11)
                .contentShape(Circle().inset(by: -6))
                .position(at)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { controlDrag = (index, world($0.location, size)) }
                    .onEnded { value in
                        controlDrag = nil
                        guard let center = state.layout.frames[topicId]?.center else { return }
                        let point = world(value.location, size)
                        state.updateRelationship(id: id, "調整關聯線") { relationship in
                            var points = relationship.rawFields["controlPoints"]?.objectValue ?? [:]
                            points[index] = .object(["x": .number(point.x - center.x),
                                                     "y": .number(point.y - center.y)])
                            relationship.rawFields["controlPoints"] = .object(points)
                            // The end follows the curve again.
                            var ends = relationship.rawFields["lineEndPoints"]?.objectValue ?? [:]
                            ends[index] = nil
                            relationship.rawFields["lineEndPoints"] = ends.isEmpty ? nil : .object(ends)
                        }
                    })
                .accessibilityLabel("關聯線彎曲控制點")
        }
    }

    /// Dragged onto another topic, the line connects to that one.
    private func endHandle(_ index: String, _ id: String, at point: LayoutPoint,
                           _ end: WritableKeyPath<Relationship, String>, _ size: CGSize) -> some View {
        let isDragged = controlDrag?.index == index
        let at = screen(isDragged ? controlDrag!.point : point, size)
        return Circle().fill(Color.accentColor)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: 12, height: 12)
            .contentShape(Circle().inset(by: -6))
            .position(at)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged {
                    controlDrag = (index, world($0.location, size))
                    fileDropTarget = topic(at: $0.location, size)
                }
                .onEnded { value in
                    controlDrag = nil
                    fileDropTarget = nil
                    guard let target = topic(at: value.location, size) else { return }
                    state.updateRelationship(id: id, "改接關聯線") { relationship in
                        var changed = relationship
                        changed[keyPath: end] = target
                        guard changed.end1Id != changed.end2Id else { return }
                        if changed != relationship { changed.straighten() }
                        relationship = changed
                    }
                })
            .help("拖到另一個主題可改接")
            .accessibilityLabel("關聯線端點")
    }

    // MARK: Panning, marquee, zoom

    private func backgroundDrag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if marquee != nil || (panStart == nil && NSEvent.modifierFlags.contains(.shift)) {
                    marquee = CGRect(x: min(value.startLocation.x, value.location.x),
                                     y: min(value.startLocation.y, value.location.y),
                                     width: abs(value.translation.width),
                                     height: abs(value.translation.height))
                    return
                }
                if panStart == nil { panStart = state.offset }
                state.offset = CGSize(width: panStart!.width + value.translation.width,
                                      height: panStart!.height + value.translation.height)
            }
            .onEnded { _ in
                if let marquee {
                    let ids = state.layout.frames.filter {
                        screen($0.value, size).intersects(marquee)
                    }.map(\.key)
                    state.select(topicIds: ids.sorted())
                    canvasFocused = true
                }
                marquee = nil
                panStart = nil
            }
    }

    private func magnify(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if magnifyStart == nil { magnifyStart = state.scale }
                let target = min(max(magnifyStart! * value.magnification, 0.1), 4)
                state.zoom(by: target / state.scale,
                           around: CGPoint(x: value.startLocation.x - size.width / 2,
                                           y: value.startLocation.y - size.height / 2))
            }
            .onEnded { _ in magnifyStart = nil }
    }

    /// Mouse wheel zooms around the pointer; trackpad / Magic Mouse
    /// scrolling pans (pinch zooms), and ⌘-scroll zooms on any device.
    /// Gesture devices report a phase and wheels never do, which also
    /// holds for wheels whose driver sends smooth (precise) deltas.
    private func scroll(_ event: NSEvent, at location: CGPoint, in size: CGSize) {
        let isWheel = event.phase.isEmpty && event.momentumPhase.isEmpty
        let zooms = event.modifierFlags.contains(.command) != (isWheel && Prefs.wheelZooms.value)
        guard zooms else {
            let factor: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            state.offset.width += event.scrollingDeltaX * factor
            state.offset.height += event.scrollingDeltaY * factor
            return
        }
        // Shift turns a wheel's vertical delta into a horizontal one.
        var delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
        // Rolling a wheel away from you zooms in, with or without the
        // system's natural scrolling.
        if isWheel && event.isDirectionInvertedFromDevice { delta = -delta }
        let step = event.hasPreciseScrollingDeltas ? delta * 0.01 : delta * 0.1
        state.zoom(by: exp(min(max(step, -0.25), 0.25)),
                   around: CGPoint(x: location.x - size.width / 2, y: location.y - size.height / 2))
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard state.editingTopicId == nil else { return .ignored }
        // Arrow keys carry flags of their own as well.
        let modifiers = press.modifiers.intersection([.command, .option, .shift, .control])
        switch (press.key, modifiers) {
        case (.tab, []): state.addChild(to: nil)
        case (.return, []): state.addSibling(to: nil)
        case (.return, .shift): state.addSibling(to: nil, before: true)
        case (.return, .command): state.addParent(to: nil)
        // The delete key arrives as U+007F, which is not `.delete`.
        case (.delete, []), (.deleteForward, []), ("\u{7F}", []): state.deleteSelected()
        case (.escape, []) where state.showsQuickBar && state.pendingRelationshipFromId == nil:
            state.showsQuickBar = false
        case (.escape, []):
            state.pendingRelationshipFromId = nil
            if state.focusedBranchId != nil { state.focus(on: nil) } else { return .ignored }
        case (.space, []): beginEditing(typing: false)
        case (.upArrow, .option): state.moveSelected(.up)
        case (.downArrow, .option): state.moveSelected(.down)
        case (.leftArrow, .option): state.moveSelected(.left)
        case (.rightArrow, .option): state.moveSelected(.right)
        case (.upArrow, [.option, .command]): state.moveSelectedToEnd(top: true)
        case (.downArrow, [.option, .command]): state.moveSelectedToEnd(top: false)
        // F2, as in Xmind.
        case ("\u{F705}", _): beginEditing(typing: false)
        case (.upArrow, _), (.downArrow, _), (.leftArrow, _), (.rightArrow, _):
            moveSelection(press.key, extending: modifiers.contains(.shift))
        default:
            // Typing on a selected topic replaces its text, as in Xmind.
            guard modifiers.isSubset(of: .shift), state.selectedTopicId != nil,
                  let scalar = press.characters.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar),
                  !(0xF700...0xF8FF).contains(scalar.value) else { return .ignored }
            beginEditing(typing: true)
        }
        return .handled
    }

    private func beginEditing(typing: Bool) {
        guard let id = state.selectedTopicId else { return }
        state.keyForEditor = typing ? NSApp.currentEvent : nil
        state.select(topicId: id)
        state.editingTopicId = id
    }

    private func moveSelection(_ key: KeyEquivalent, extending: Bool) {
        let layout = state.layout
        guard let id = extending ? state.extensionHead ?? state.selectedTopicId : state.selectedTopicId,
              layout.frames[id] != nil else {
            state.select(topicId: state.visibleRootId)
            return
        }
        let direction: LayoutResult.Direction = switch key {
        case .upArrow: .up
        case .downArrow: .down
        case .leftArrow: .left
        default: .right
        }
        guard let next = layout.neighbor(of: id, direction, in: state.shownSheet) else { return }
        if extending { state.extendSelection(to: next) } else { state.select(topicId: next) }
        state.scrollIntoView(topicId: next)
    }

    // MARK: Overlays

    /// The minimap makes way when it would only cover topics: the window
    /// is narrow, or everything is in view anyway.
    private func minimapHasRoom(_ size: CGSize) -> Bool {
        guard size.width >= 700 else { return false }
        let bounds = screen(state.layout.bounds, size)
        guard CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).contains(bounds)
        else { return true }
        let place = CGRect(x: size.width - 188, y: size.height - 172, width: 188, height: 172)
        return !state.layout.frames.values.contains { screen($0, size).intersects(place) }
    }

    @ViewBuilder private func overlays(_ size: CGSize) -> some View {
        if !state.isZen {
            // Topics fade out under the tools instead of peeking out
            // around them.
            let fill = Color(hex: state.styles.background) ?? Color(nsColor: .windowBackgroundColor)
            LinearGradient(stops: [.init(color: fill, location: 0), .init(color: fill, location: 0.6),
                                   .init(color: fill.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: DocumentState.toolbarInset + 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
        }
        VStack(spacing: 8) {
            if let from = state.pendingRelationshipFromId {
                notice("link", "點選另一個主題，與「\(state.topic(from)?.title ?? "")」建立關聯") {
                    Button("取消") { state.pendingRelationshipFromId = nil }
                }
            }
            if let focused = state.focusedBranchId, !state.isZen {
                notice("scope", "僅顯示「\(state.topic(focused)?.title ?? "")」") {
                    Button("顯示整張圖") { state.focus(on: nil) }
                }
            }
            Spacer()
        }
        .padding(.top, state.topInset + 4)
        if !state.isZen {
            VStack(alignment: .trailing, spacing: 8) {
                Spacer()
                if showMinimap, state.layout.frames.count > 1, minimapHasRoom(size) { minimap(size) }
                zoomControls
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(12)
        }
        if isFileOver, fileDropTarget == nil {
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                .overlay { Text("放到主題上可插入圖片或附件，放到空白處會開啟 .xmind 檔")
                    .padding(10).background(.regularMaterial, in: Capsule()) }
                .padding(8)
                .allowsHitTesting(false)
        }
    }

    private func notice<Actions: View>(_ icon: String, _ text: String,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(text).lineLimit(1).truncationMode(.middle)
            actions()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: 460)
        .fixedSize(horizontal: true, vertical: false)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button { showMinimap.toggle() } label: { Image(systemName: "map") }
                .foregroundStyle(showMinimap ? Color.accentColor : .primary)
                .help(showMinimap ? "隱藏小地圖（擋到主題時會自動收起）" : "顯示小地圖")
            Divider().frame(height: 14).padding(.horizontal, 3)
            Button { state.zoom(by: 1 / 1.2) } label: { Image(systemName: "minus") }
                .help("縮小（⌘−）")
            Menu {
                ForEach([25, 50, 75, 100, 125, 150, 200], id: \.self) { percent in
                    Button("\(percent)%") { state.setScale(CGFloat(percent) / 100) }
                }
                Divider()
                Button("適應畫面") { state.fitToView() }
            } label: {
                Text("\(Int((state.scale * 100).rounded()))%").monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 46)
            .help("縮放比例")
            Button { state.zoom(by: 1.2) } label: { Image(systemName: "plus") }
                .help("放大（⌘+）")
            Button { state.fitToView() } label: {
                Image(systemName: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left")
            }
            .help("適應畫面（⇧⌘0）")
        }
        .buttonStyle(CapsuleIconButtonStyle())
        .font(.system(size: 12))
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
    }

    private func minimap(_ size: CGSize) -> some View {
        let layout = state.layout
        let mapSize = CGSize(width: 168, height: 112)
        // Visible part of the map, for the indicator.
        let topLeft = world(.zero, size)
        let visible = CGRect(x: topLeft.x, y: topLeft.y,
                             width: size.width / state.scale, height: size.height / state.scale)
        // The minimap covers content + viewport, so the indicator is on it
        // even when the viewport is larger than (or away from) the
        // content. Frozen while dragging, or it would rescale under the
        // pointer.
        let content = CGRect(x: layout.bounds.minX, y: layout.bounds.minY,
                             width: layout.bounds.size.width, height: layout.bounds.size.height)
        let area = minimapDragWorld ?? content.union(visible)
        let fit = min((mapSize.width - 8) / max(area.width, 1),
                      (mapSize.height - 8) / max(area.height, 1))
        func place(_ rect: CGRect) -> CGRect {
            CGRect(x: mapSize.width / 2 + (rect.minX - area.midX) * fit,
                   y: mapSize.height / 2 + (rect.minY - area.midY) * fit,
                   width: rect.width * fit, height: rect.height * fit)
        }
        return Canvas { context, _ in
            for (id, frame) in layout.frames {
                var rect = place(CGRect(x: frame.minX, y: frame.minY,
                                        width: frame.size.width, height: frame.size.height))
                rect.size.width = max(rect.width, 3)
                rect.size.height = max(rect.height, 2)
                let color = Color(hex: state.styles[id].branchColor) ?? .secondary
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color.opacity(0.75)))
            }
            let indicator = Path(roundedRect: place(visible), cornerRadius: 2)
            context.fill(indicator, with: .color(.accentColor.opacity(0.10)))
            context.stroke(indicator, with: .color(.accentColor), lineWidth: 1.5)
        }
        .frame(width: mapSize.width, height: mapSize.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                minimapDragWorld = area
                state.offset = CGSize(
                    width: -(area.midX + (value.location.x - mapSize.width / 2) / fit) * state.scale,
                    height: -(area.midY + (value.location.y - mapSize.height / 2) / fit) * state.scale)
            }
            .onEnded { _ in minimapDragWorld = nil })
        .help("小地圖：點按或拖曳移動視角")
        .accessibilityLabel("小地圖")
    }
}

/// Files from Finder: onto a topic as image or attachment, elsewhere to
/// open a document.
private struct FileDrop: DropDelegate {
    let state: DocumentState
    @Binding var target: String?
    @Binding var isOver: Bool
    let topicAt: (CGPoint) -> String?

    func dropEntered(info: DropInfo) { isOver = true }
    func dropExited(info: DropInfo) { isOver = false; target = nil }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        target = topicAt(info.location)
        return DropProposal(operation: .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let topicId = topicAt(info.location)
        isOver = false
        target = nil
        // A picture dragged out of a browser has data but no file.
        for provider in info.itemProviders(for: [.image])
        where !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadDataRepresentation(for: .image) { data, _ in
                guard let image = data.flatMap(NSImage.init(data:)) else { return }
                DispatchQueue.main.async {
                    state.setImage(image, topicId: topicId ?? state.selectedTopicId ?? state.visibleRootId)
                }
            }
        }
        for provider in info.itemProviders(for: [.fileURL]) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    if url.pathExtension.lowercased() == "xmind" {
                        NSDocumentController.shared.openDocument(
                            withContentsOf: url, display: true) { _, _, error in
                            if let error { NSAlert(error: error).runModal() }
                        }
                    } else {
                        state.attach(files: [url], to: topicId ?? state.visibleRootId)
                    }
                }
            }
        }
        return true
    }
}

/// Delivers scroll events that happen over this view, in its top-left
/// based coordinates. SwiftUI has no scroll-wheel gesture; a local
/// monitor sees the event before the topic views above the canvas do.
private struct ScrollWheelMonitor: NSViewRepresentable {
    let onScroll: (NSEvent, CGPoint) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.onScroll = onScroll }

    final class MonitorView: NSView {
        var onScroll: ((NSEvent, CGPoint) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                // Other windows (and sheets over this one) keep their scrolling.
                guard let self, let window = self.window, event.window === window
                else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                self.onScroll?(event, point)
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
