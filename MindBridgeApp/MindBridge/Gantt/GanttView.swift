import SwiftUI
import MindBridgeCore

/// 甘特圖: the sheet's topics as a table beside a timeline. Drawn in place
/// of the canvas, below the floating toolbar.
struct GanttView: View {
    @ObservedObject var state: DocumentState

    @AppStorage("mindbridge.gantt.zoom") private var zoom = GanttZoom.day
    @AppStorage("mindbridge.gantt.skipsWeekends") private var skipsWeekends = false
    @AppStorage("mindbridge.gantt.datedOnly") private var datedOnly = false
    @AppStorage("mindbridge.gantt.tableWidth") private var tableWidth = 400.0

    /// Not observed here: scrolling only concerns the chart inside.
    @State private var scroller = GanttScroller()
    @State private var cache = GanttModelCache()
    /// Folding here is about reading the plan; it leaves the map alone.
    @State private var collapsed: Set<String> = []
    @State private var today = GanttDates.today
    @FocusState private var isFocused: Bool

    var body: some View {
        let model = cache.model(sheet: state.sheet, skipsWeekends: skipsWeekends,
                                datedOnly: datedOnly, collapsed: collapsed,
                                filter: state.filter)
        let editor = cache.editor(state: state, model: model)
        VStack(spacing: 0) {
            toolbar(model)
            Divider()
            GeometryReader { geometry in
                let width = min(max(tableWidth, 200), geometry.size.width * 0.55)
                let metrics = model.metrics(zoom: zoom, today: today,
                                            viewportWidth: geometry.size.width - width)
                // The corner beside the header, when scrollers take up room.
                Color(nsColor: .windowBackgroundColor)
                    .frame(height: GanttStyle.headerHeight)
                    .overlay(alignment: .bottom) { Divider() }
                GanttScrollHost(
                    scroller: scroller, metrics: metrics,
                    fixedSize: CGSize(width: width, height: GanttStyle.headerHeight),
                    // Room below the last row to drag and drop comfortably.
                    rowsHeight: CGFloat(model.rows.count + 1) * GanttStyle.rowHeight,
                    content: GanttChart(
                        state: state, scroller: scroller, model: model, editor: editor,
                        zoom: zoom, today: today, tableWidth: width,
                        setTableWidth: { tableWidth = $0 },
                        toggle: toggle, focus: { isFocused = true }))
                // At the bottom, clear of the rows it asks to click on.
                .overlay(alignment: datedOnly ? .center : .bottom) {
                    if model.schedule.bounds == nil {
                        emptyState(editor)
                            .padding(.leading, datedOnly ? 0 : width)
                    }
                }
                .onAppear {
                    scroller.viewport.width = geometry.size.width - width
                    scroller.jump(toLeadingDay: initialDay(model))
                }
                .onChange(of: model.sheetId) {
                    collapsed = []
                    scroller.scroll(toLeadingDay: initialDay(model), top: 0)
                }
            }
        }
        .padding(.top, GanttStyle.toolbarInset)
        .background(Color(nsColor: .textBackgroundColor))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return]) {
            handleKey($0, model: model, editor: editor)
        }
        .onAppear { isFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)) { _ in today = GanttDates.today }
        .onChange(of: state.selectedTopicId) { _, id in reveal(id, model: model) }
    }

    // MARK: Toolbar

    private func toolbar(_ model: GanttModel) -> some View {
        HStack(spacing: 12) {
            Picker("時間刻度", selection: Binding(get: { zoom }, set: setZoom)) {
                ForEach(GanttZoom.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("時間刻度：日、週、月")
            Button("今天") {
                scroller.scroll(toLeadingDay: Double(today)
                    - Double(scroller.viewport.width / zoom.dayWidth) / 3)
            }
            .help("捲動到今天")
            Spacer(minLength: 0)
            Toggle("跳過週末", isOn: $skipsWeekends)
                .help("移動或調整任務時避開週六、週日，工期只計算工作天")
            Toggle("只顯示有日期的主題", isOn: $datedOnly)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 36)
    }

    /// Zoom around the middle of the timeline.
    private func setZoom(_ newZoom: GanttZoom) {
        let half = Double(scroller.viewport.width) / 2
        let center = scroller.leadingDay + half / Double(zoom.dayWidth)
        zoom = newZoom
        scroller.jump(toLeadingDay: center - half / Double(newZoom.dayWidth))
    }

    // MARK: Empty state

    private func emptyState(_ editor: GanttEditor) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("還沒有安排日期的主題")
                .font(.headline)
            Text(datedOnly
                 ? "目前只顯示有日期的主題。先顯示所有主題，再替它們加入日期。"
                 : "在主題那一列的時間軸上按兩下或拖曳，就能加入日期。也可以在右側檢視器設定開始與截止日期。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 280)
            Group {
                if datedOnly {
                    Button("顯示所有主題") { datedOnly = false }
                } else if let id = state.selectedTopicId, state.topic(id) != nil {
                    Button("為選取的主題加入日期") {
                        editor.addDates(id, from: today, length: zoom.newTaskLength)
                    }
                }
            }
            .padding(.top, 4)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .padding(12)
    }

    // MARK: Navigation

    private func initialDay(_ model: GanttModel) -> Double {
        let visible = Double(scroller.viewport.width / zoom.dayWidth)
        let bounds = model.schedule.bounds ?? TaskSpan(start: today, due: today)
        let first = Double(bounds.start) - Double(24 / zoom.dayWidth)
        // Today, unless the whole plan lies elsewhere.
        if today >= bounds.start, today <= bounds.due {
            let start = Double(today) - visible / 3
            return max(start, first)
        }
        return first
    }

    private func toggle(_ id: String) {
        if collapsed.remove(id) == nil { collapsed.insert(id) }
    }

    private func reveal(_ id: String?, model: GanttModel) {
        guard let id else { return }
        if let row = model.rowIndex[id] {
            scroller.reveal(row: row)
        } else if let path = state.sheet.rootTopic.path(to: id),
                  !collapsed.isDisjoint(with: path.dropLast().map(\.id)) {
            collapsed.subtract(path.dropLast().map(\.id))
            DispatchQueue.main.async {
                let model = cache.model(sheet: state.sheet, skipsWeekends: skipsWeekends,
                                        datedOnly: datedOnly, collapsed: collapsed,
                                filter: state.filter)
                if let row = model.rowIndex[id] { scroller.reveal(row: row) }
            }
        }
        if let span = model.schedule.span(of: id) {
            scroller.reveal(start: span.start, due: span.due, dayWidth: zoom.dayWidth)
        }
    }

    // MARK: Keyboard

    /// ↑↓ select, ←→ fold, Return rename; with ⌥, ←→ move the task by a day
    /// and ⇧ on top changes its last day, so dragging is never required.
    private func handleKey(_ press: KeyPress, model: GanttModel,
                           editor: GanttEditor) -> KeyPress.Result {
        guard state.editingTopicId == nil else { return .ignored }
        guard let id = state.selectedTopicId, let index = model.rowIndex[id] else {
            guard press.key == .downArrow || press.key == .upArrow,
                  let first = model.rows.first else { return .ignored }
            state.select(topicId: first.id)
            return .handled
        }
        let row = model.rows[index]
        switch press.key {
        case .upArrow, .downArrow:
            let next = index + (press.key == .upArrow ? -1 : 1)
            if model.rows.indices.contains(next) {
                state.select(topicId: model.rows[next].id)
            }
        case .leftArrow, .rightArrow:
            let step = press.key == .leftArrow ? -1 : 1
            if press.modifiers.contains(.option) {
                if press.modifiers.contains(.shift) {
                    editor.changeLength(id, by: step)
                } else {
                    editor.move(id, by: step)
                }
            } else if row.hasChildren, row.isCollapsed == (step > 0) {
                toggle(id)
            }
        case .return:
            state.editingTopicId = id
        default:
            return .ignored
        }
        return .handled
    }
}

extension GanttEditor {
    func move(_ id: String, by days: Int) {
        edit("移動任務") { $0.move(id, byDays: days) }
    }

    /// Steps over weekends when they are skipped.
    func changeLength(_ id: String, by days: Int) {
        edit("調整工期") { schedule in
            guard let span = schedule.span(of: id),
                  schedule.info(of: id)?.isMilestone == false else { return }
            let due = days > 0 ? calendar.workday(onOrAfter: span.due + days)
                               : calendar.workday(onOrBefore: span.due + days)
            schedule.setDue(due, of: id)
        }
    }
}
