import SwiftUI
import MindBridgeCore

/// Table and timeline, drawing only what the scroller says is visible.
struct GanttChart: View {
    @ObservedObject var state: DocumentState
    @ObservedObject var scroller: GanttScroller
    let model: GanttModel
    let editor: GanttEditor
    let zoom: GanttZoom
    let today: Int
    let tableWidth: CGFloat
    let setTableWidth: (Double) -> Void
    let toggle: (String) -> Void
    let focus: () -> Void

    @State private var drag: GanttDrag?
    /// Falls back to false when the system cancels a drag without ending it.
    @GestureState private var isDragging = false
    /// The schedule while a drag is under way; dropped or stored at its end.
    @State private var preview: TaskSchedule?
    @State private var hoveredId: String?
    @State private var hoveredDay: Int?
    @State private var resizeBase: CGFloat?

    private static let space = "gantt.timeline"

    var body: some View {
        GeometryReader { geometry in
            let timeline = CGSize(
                width: max(geometry.size.width - tableWidth, 0),
                height: max(geometry.size.height - GanttStyle.headerHeight, 0))
            let geo = GanttGeometry(model: model, schedule: preview ?? model.schedule,
                                    leadingDay: scroller.leadingDay, top: scroller.top,
                                    dayWidth: zoom.dayWidth, size: timeline)
            let rows = geo.visibleRows
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    GanttTableHeader(columns: GanttColumns(tableWidth: tableWidth))
                        .frame(height: GanttStyle.headerHeight)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .overlay(alignment: .bottom) { Divider() }
                    table(rows, geo)
                        .frame(width: tableWidth, height: timeline.height, alignment: .topLeading)
                        .clipped()
                }
                .frame(width: tableWidth)
                VStack(spacing: 0) {
                    GanttHeader(zoom: zoom, today: today, leadingDay: scroller.leadingDay)
                        .frame(height: GanttStyle.headerHeight)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .overlay(alignment: .bottom) { Divider() }
                    bars(rows, geo)
                        .frame(width: timeline.width, height: timeline.height,
                               alignment: .topLeading)
                        .coordinateSpace(name: Self.space)
                        .clipped()
                }
                .frame(width: timeline.width)
            }
            .overlay(alignment: .topLeading) { divider(totalWidth: geometry.size.width) }
            .onAppear { scroller.viewport = timeline }
            .onChange(of: timeline) { _, size in scroller.viewport = size }
        }
        .onChange(of: isDragging) { _, isDragging in
            guard !isDragging, drag != nil else { return }
            scroller.stopAutoscroll()
            drag = nil
            preview = nil
        }
        .onDisappear { scroller.stopAutoscroll() }
    }

    private func divider(totalWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: 9)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase { NSCursor.resizeLeftRight.set() }
                else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = resizeBase ?? tableWidth
                    resizeBase = base
                    setTableWidth(Double(min(max(base + value.translation.width, 200),
                                             totalWidth * 0.55)))
                }
                .onEnded { _ in resizeBase = nil })
            .offset(x: tableWidth - 5)
            .accessibilityHidden(true)
    }

    // MARK: Table

    private func table(_ rows: ArraySlice<GanttRow>, _ geo: GanttGeometry) -> some View {
        let columns = GanttColumns(tableWidth: tableWidth)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(rows) { row in
                GanttCell(key: key(row, geo, size: CGSize(width: tableWidth, height: 0))) { key in
                    GanttTableRow(row: row, data: key.data, editor: editor,
                                  columns: columns, today: today,
                                  isSelected: key.isSelected, isRenaming: key.isRenaming,
                                  toggle: { toggle(row.id) }, focus: focus)
                        .frame(width: tableWidth)
                        .background(key.isSelected ? GanttColors.selection
                            : key.isHovered ? GanttColors.hover : .clear)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(GanttColors.rowLine).frame(height: 0.5)
                        }
                        .contextMenu { menu(row) }
                        .onHover { setHover($0, row) }
                }
                .equatable()
                .offset(y: CGFloat(row.index) * GanttStyle.rowHeight)
            }
            .offset(y: -geo.top)
        }
    }

    private func key(_ row: GanttRow, _ geo: GanttGeometry, size: CGSize) -> GanttCellKey {
        GanttCellKey(version: model.version, id: row.id, today: today,
                     dayWidth: zoom.dayWidth, size: size,
                     data: GanttTaskData(row.id, in: geo.schedule),
                     isSelected: state.selectedTopicId == row.id,
                     isHovered: hoveredId == row.id,
                     isRenaming: state.editingTopicId == row.id)
    }

    private func setHover(_ isInside: Bool, _ row: GanttRow) {
        if isInside {
            hoveredId = row.id
        } else if hoveredId == row.id {
            hoveredId = nil
            hoveredDay = nil
        }
    }

    // MARK: Timeline

    private func bars(_ rows: ArraySlice<GanttRow>, _ geo: GanttGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            GanttGrid(geo: geo, zoom: zoom, today: today,
                      selectedRow: state.selectedTopicId.flatMap { model.rowIndex[$0] },
                      hoveredRow: hoveredId.flatMap { model.rowIndex[$0] })
            GanttArrows(geo: geo, selectedId: state.selectedTopicId)
            ForEach(rows) { row in
                strip(row, geo)
                    .frame(width: geo.size.width, height: GanttStyle.rowHeight)
                    .offset(y: CGFloat(row.index) * GanttStyle.rowHeight)
            }
            .offset(y: -geo.top)
            if let drag, drag.kind == .link, let frame = geo.barFrame(drag.id) {
                linkLine(from: CGPoint(x: frame.maxX, y: frame.midY), to: drag.location)
            }
            if let drag, drag.kind != .link {
                dragBadge(drag, geo)
            }
        }
    }

    /// One row of the timeline: its empty space and, over it, its bar.
    private func strip(_ row: GanttRow, _ geo: GanttGeometry) -> some View {
        let frame = geo.barFrame(row.id)
        let isDragged = drag?.id == row.id
        // A bar being dragged must stay, or its gesture would go with it.
        let isVisible = frame.map { isDragged || ($0.maxX > 0 && $0.minX < geo.size.width) }
        return ZStack(alignment: .topLeading) {
            GanttCell(key: key(row, geo, size: geo.size)) { key in
                space(row, isEmpty: key.data.span == nil)
            }
            .equatable()
            if frame == nil, drag == nil, hoveredId == row.id, let hoveredDay {
                ghost(geo, day: hoveredDay)
            }
            if let frame, isVisible == true {
                bar(row, geo, frame: frame)
                    .offset(x: frame.minX)
            } else if let frame {
                offscreenHint(row, geo, frame: frame)
            }
        }
        .onHover { setHover($0, row) }
    }

    private func space(_ row: GanttRow, isEmpty: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard isEmpty, drag == nil else { return }
                if case .active(let point) = phase {
                    let day = Int(scroller.day(at: point.x, zoom).rounded(.down))
                    if hoveredDay != day { hoveredDay = day }
                } else {
                    hoveredDay = nil
                }
            }
            .gesture(SpatialTapGesture(count: 2).onEnded { value in
                guard isEmpty else { return }
                let day = Int(scroller.day(at: value.location.x, zoom).rounded(.down))
                editor.addDates(row.id, from: day, length: zoom.newTaskLength)
            })
            .simultaneousGesture(TapGesture().onEnded { select(row) })
            // Judged without the preview, or the first step would end the drag.
            .gesture(dragGesture(.create, row),
                     including: model.schedule.span(of: row.id) == nil ? .all : .none)
            .help(isEmpty ? "按兩下或拖曳以加入日期" : "")
            .contextMenu { menu(row) }
            .accessibilityHidden(true)
    }

    private func bar(_ row: GanttRow, _ geo: GanttGeometry, frame: CGRect) -> some View {
        var key = key(row, geo, size: frame.size)
        key.pinned = max(-frame.minX, 0)
        key.isDragging = drag != nil
        key.isLinkTarget = drag?.linkTarget == row.id
        let conflict = key.data.info.dependencies
            .first { !geo.schedule.isSatisfied($0, by: row.id) }
        key.conflict = conflict.map {
            "與前置任務「\(title(of: $0.topicId))」的日期衝突（\($0.type.title)）"
        }
        return GanttCell(key: key) { key in
            GanttBar(
                row: row, key: key, calendar: editor.calendar,
                move: dragGesture(.move, row), start: dragGesture(.start, row),
                due: dragGesture(.due, row), progressDrag: dragGesture(.progress, row),
                link: dragGesture(.link, row), select: { select(row) })
                .contextMenu { menu(row) }
        }
        .equatable()
    }

    private func ghost(_ geo: GanttGeometry, day: Int) -> some View {
        let span = editor.calendar.span(from: day, length: zoom.newTaskLength)
        return RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Color.secondary.opacity(0.6),
                          style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            .frame(width: CGFloat(span.days) * zoom.dayWidth - 2, height: GanttStyle.barHeight)
            .offset(x: geo.x(span.start) + 1,
                    y: (GanttStyle.rowHeight - GanttStyle.barHeight) / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Points to a bar that is scrolled out of sight, and goes there.
    private func offscreenHint(_ row: GanttRow, _ geo: GanttGeometry,
                               frame: CGRect) -> some View {
        let isLeft = frame.maxX < geo.size.width / 2
        return Button {
            select(row)
            if let span = geo.schedule.span(of: row.id) {
                scroller.reveal(start: span.start, due: span.due, dayWidth: zoom.dayWidth)
            }
        } label: {
            Image(systemName: isLeft ? "chevron.left" : "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(row.color)
                .frame(width: 20, height: GanttStyle.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: isLeft ? 0 : geo.size.width - 20)
        .help("捲動到「\(row.displayTitle)」")
        .accessibilityLabel("捲動到\(row.displayTitle)的日期")
    }

    private func linkLine(from start: CGPoint, to end: CGPoint) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dragBadge(_ drag: GanttDrag, _ geo: GanttGeometry) -> some View {
        if let frame = geo.barFrame(drag.id), let span = geo.schedule.span(of: drag.id) {
            let text = drag.kind == .progress
                ? "\(geo.schedule.progress(of: drag.id) ?? 0)%"
                : GanttDates.range(span, calendar: editor.calendar)
            // Above the bar, or below it in the first visible row.
            let y = frame.minY > 26 ? frame.minY - 14 : frame.maxY + 14
            let x: CGFloat = {
                switch drag.kind {
                case .start: return frame.minX
                case .due, .create: return frame.maxX
                case .progress:
                    return frame.minX + frame.width
                        * CGFloat(geo.schedule.progress(of: drag.id) ?? 0) / 100
                default: return frame.midX
                }
            }()
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .fixedSize()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                .position(x: min(max(x, 60), max(geo.size.width - 60, 60)), y: y)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func select(_ row: GanttRow) {
        state.select(topicId: row.id)
        focus()
    }

    // MARK: Dragging

    private func dragGesture(_ kind: GanttDrag.Kind, _ row: GanttRow) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                if drag == nil {
                    drag = GanttDrag(kind: kind, id: row.id,
                                     startDay: scroller.day(at: value.startLocation.x, zoom),
                                     location: value.location)
                    select(row)
                }
                guard drag?.id == row.id, drag?.kind == kind else { return }
                drag?.location = value.location
                updatePreview()
                scroller.autoscroll(at: value.location, vertically: kind == .link) {
                    updatePreview()
                }
            }
            .onEnded { _ in
                guard drag?.id == row.id, drag?.kind == kind else { return }
                scroller.stopAutoscroll()
                finishDrag()
            })
    }

    private func updatePreview() {
        guard var drag else { return }
        var schedule = model.schedule
        let pointerDay = scroller.day(at: drag.location.x, zoom)
        let delta = Int((pointerDay - drag.startDay).rounded())
        let span = model.schedule.span(of: drag.id)
        switch drag.kind {
        case .move:
            schedule.move(drag.id, byDays: delta)
        case .start:
            if let span { schedule.setStart(span.start + delta, of: drag.id) }
        case .due:
            if let span { schedule.setDue(span.due + delta, of: drag.id) }
        case .create:
            let days = [Int(drag.startDay.rounded(.down)), Int(pointerDay.rounded(.down))].sorted()
            let first = editor.calendar.workday(onOrAfter: days[0])
            schedule.setSpan(TaskSpan(
                start: first, due: editor.calendar.workday(onOrBefore: days[1])), of: drag.id)
        case .progress:
            if let span {
                let share = (pointerDay - Double(span.start)) / Double(span.days)
                // Steps of 5 are as fine as a short bar can be read.
                schedule.setProgress(Int((min(max(share, 0), 1) * 20).rounded()) * 5, of: drag.id)
            }
        case .link:
            let index = Int((drag.location.y + scroller.top) / GanttStyle.rowHeight)
            let target = model.rows.indices.contains(index) ? model.rows[index].id : nil
            drag.linkTarget = target.flatMap {
                model.schedule.span(of: $0) != nil
                    && model.schedule.canLink(from: drag.id, to: $0) ? $0 : nil
            }
            self.drag = drag
            return
        }
        if preview != schedule { preview = schedule }
    }

    private func finishDrag() {
        guard let drag else { return }
        let result = preview
        self.drag = nil
        preview = nil
        if drag.kind == .link {
            if let target = drag.linkTarget {
                editor.edit("建立相依關係") { $0.link(from: drag.id, to: target) }
            }
            return
        }
        guard let result else { return }
        let label: String
        switch drag.kind {
        case .move: label = "移動任務"
        case .start: label = "變更開始日期"
        case .due: label = "變更截止日期"
        case .progress: label = "變更進度"
        case .create, .link: label = "加入日期"
        }
        editor.commit(label, result)
    }

    // MARK: Menu

    private func menu(_ row: GanttRow) -> some View {
        GanttRowMenu(id: row.id, editor: editor, day: { hoveredDay ?? today },
                     newTaskLength: zoom.newTaskLength)
    }

    private func title(of id: String) -> String { model.title(of: id) }
}

struct GanttDrag {
    enum Kind { case move, start, due, progress, link, create }
    let kind: Kind
    let id: String
    /// Fractional day under the pointer when the drag began, which stays
    /// right when the timeline scrolls meanwhile.
    let startDay: Double
    var location: CGPoint
    var linkTarget: String?
}

extension GanttScroller {
    func day(at x: CGFloat, _ zoom: GanttZoom) -> Double {
        leadingDay + Double(x / zoom.dayWidth)
    }
}

// MARK: - Rows

/// The task fields a row shows, rolled up where they are computed.
struct GanttTaskData: Equatable {
    let info: TaskInfo
    let span: TaskSpan?
    let progress: Int?
    let isSummary: Bool

    init(_ id: String, in schedule: TaskSchedule) {
        info = schedule.info(of: id) ?? TaskInfo()
        span = schedule.span(of: id)
        progress = schedule.progress(of: id)
        isSummary = schedule.isSummary(id)
    }
}

struct GanttCellKey: Equatable {
    let version: UUID
    let id: String
    let today: Int
    let dayWidth: CGFloat
    /// Of the bar, or of the space the row gets.
    let size: CGSize
    let data: GanttTaskData
    let isSelected: Bool
    let isHovered: Bool
    let isRenaming: Bool
    /// How much of the bar is scrolled out on the left.
    var pinned: CGFloat = 0
    var isDragging = false
    var isLinkTarget = false
    var conflict: String?
}

/// Content that is only rebuilt when its key changes. Scrolling moves the
/// rows without touching what is in them, which keeps it smooth. Whatever
/// the content uses must be in the key or be read when an event arrives.
struct GanttCell<Content: View>: View, Equatable {
    let key: GanttCellKey
    @ViewBuilder let content: (GanttCellKey) -> Content

    var body: some View { content(key) }

    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
}
