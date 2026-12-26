import SwiftUI
import AppKit
import MindBridgeCore

enum GanttZoom: String, CaseIterable, Identifiable {
    case day, week, month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return "日"
        case .week: return "週"
        case .month: return "月"
        }
    }

    var dayWidth: CGFloat {
        switch self {
        case .day: return 36
        case .week: return 16
        case .month: return 5
        }
    }

    /// Days a newly scheduled task gets: about one bar worth grabbing.
    var newTaskLength: Int {
        switch self {
        case .day: return 1
        case .week: return 5
        case .month: return 20
        }
    }
}

enum GanttStyle {
    static let toolbarInset: CGFloat = 60
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 30
    static let barHeight: CGFloat = 18
    static let summaryHeight: CGFloat = 9
    static let milestoneSize: CGFloat = 12
    static let labelFont = NSFont.systemFont(ofSize: 11)
}

/// Days the timeline can scroll over, and their width.
struct GanttMetrics: Equatable {
    var firstDay: Int
    var dayCount: Int
    var dayWidth: CGFloat

    var width: CGFloat { CGFloat(dayCount) * dayWidth }
}

struct GanttRow: Identifiable {
    let id: String
    let title: String
    let depth: Int
    let index: Int
    let hasChildren: Bool
    let isCollapsed: Bool
    let color: Color

    var displayTitle: String { title.isEmpty ? "（未命名）" : title }
}

/// Everything the view shows for one state of the sheet.
struct GanttModel {
    /// Differs between any two models, so rows can tell when to refresh.
    let version = UUID()
    let sheetId: String
    let schedule: TaskSchedule
    private(set) var rows: [GanttRow] = []
    private(set) var rowIndex: [String: Int] = [:]
    let titles: [String: String]

    init(sheet: Sheet, skipsWeekends: Bool, datedOnly: Bool, collapsed: Set<String>,
         filter: TopicFilter = TopicFilter()) {
        sheetId = sheet.id
        let schedule = TaskSchedule(
            sheet: sheet, calendar: TaskCalendar(skipsWeekends: skipsWeekends))
        self.schedule = schedule
        var titles: [String: String] = [:]
        sheet.rootTopic.walk { titles[$0.id] = $0.title }
        self.titles = titles

        let styles = SheetStyles(sheet: sheet)
        let filtered = filter.isEmpty ? nil : filter.visibleIds(in: sheet)
        var rows: [GanttRow] = []
        func append(_ topic: Topic, depth: Int, color: Color) {
            func isShown(_ topic: Topic) -> Bool {
                (!datedOnly || schedule.span(of: topic.id) != nil)
                    && filtered?.contains(topic.id) != false
            }
            guard isShown(topic) else { return }
            let isCollapsed = collapsed.contains(topic.id)
            rows.append(GanttRow(id: topic.id, title: topic.title, depth: depth,
                                 index: rows.count,
                                 hasChildren: topic.children.contains(where: isShown),
                                 isCollapsed: isCollapsed, color: color))
            guard !isCollapsed else { return }
            for child in topic.children {
                append(child, depth: depth + 1,
                       color: depth == 0 ? styles.color(child) : color)
            }
        }
        let root = sheet.rootTopic
        append(root, depth: 0, color: Color(nsColor: .systemGray))
        for free in root.detachedChildren {
            append(free, depth: 0, color: styles.color(free))
        }
        self.rows = rows
        rowIndex = Dictionary(rows.map { ($0.id, $0.index) }, uniquingKeysWith: { a, _ in a })
    }

    func title(of id: String) -> String {
        guard let title = titles[id] else { return "（已不存在的主題）" }
        return title.isEmpty ? "（未命名）" : title
    }

    /// Scrollable days: everything scheduled plus today, with a screenful
    /// of room on both sides so any bar can be centred or dragged further.
    func metrics(zoom: GanttZoom, today: Int, viewportWidth: CGFloat) -> GanttMetrics {
        let shown = (schedule.bounds ?? TaskSpan(start: today, due: today))
            .union(TaskSpan(start: today, due: today))
        let margin = Int(viewportWidth / zoom.dayWidth) + 14
        // Mistyped years must not make the document absurdly wide.
        let first = max(shown.start, today - 40_000) - margin
        let last = min(shown.due, today + 40_000) + margin
        return GanttMetrics(firstDay: first, dayCount: last - first + 1,
                            dayWidth: zoom.dayWidth)
    }
}

/// Rebuilds the model only when something it depends on changed, so that
/// scrolling, selecting and hovering stay cheap.
@MainActor
final class GanttModelCache {
    private struct Key: Equatable {
        var sheet: Sheet
        var skipsWeekends: Bool
        var datedOnly: Bool
        var collapsed: Set<String>
        var filter: TopicFilter
        var timeZone: TimeZone
    }
    private var key: Key?
    private var model: GanttModel?
    private var editor: GanttEditor?

    /// One editor for the life of the view, kept up to date with the model.
    func editor(state: DocumentState, model: GanttModel) -> GanttEditor {
        if let editor, editor.state === state {
            editor.model = model
            return editor
        }
        let result = GanttEditor(state: state, model: model)
        editor = result
        return result
    }

    func model(sheet: Sheet, skipsWeekends: Bool, datedOnly: Bool,
               collapsed: Set<String>, filter: TopicFilter) -> GanttModel {
        let newKey = Key(sheet: sheet, skipsWeekends: skipsWeekends,
                         datedOnly: datedOnly, collapsed: collapsed, filter: filter,
                         timeZone: .current)
        if let model, key == newKey { return model }
        let result = GanttModel(sheet: sheet, skipsWeekends: skipsWeekends,
                                datedOnly: datedOnly, collapsed: collapsed, filter: filter)
        key = newKey
        model = result
        return result
    }
}

/// Year / month / day parts of a day number, and the texts shown for it.
enum GanttDates {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
    private static let shared = calendar
    static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    static var today: Int { TaskCalendar().day(of: Date()) }

    static func parts(_ day: Int) -> (year: Int, month: Int, day: Int) {
        let date = Date(timeIntervalSince1970: Double(day) * 86_400)
        let parts = shared.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func day(year: Int, month: Int, day: Int) -> Int {
        let date = shared.date(from: DateComponents(year: year, month: month, day: day))
        return Int(((date?.timeIntervalSince1970 ?? 0) / 86_400).rounded(.down))
    }

    /// First day of the month `offset` months after the one holding `day`.
    static func monthStart(_ day: Int, offset: Int = 0) -> Int {
        let parts = parts(day)
        let months = parts.year * 12 + parts.month - 1 + offset
        return Self.day(year: months / 12, month: months % 12 + 1, day: 1)
    }

    /// "1/5", with the year when it is not the current one.
    static func short(_ day: Int, today: Int) -> String {
        let parts = parts(day)
        let text = "\(parts.month)/\(parts.day)"
        return parts.year == Self.parts(today).year
            ? text : "\(parts.year % 100)/\(text)"
    }

    static func long(_ day: Int) -> String {
        let parts = parts(day)
        let weekday = weekdays[TaskCalendar.weekday(of: day)]
        return "\(parts.year)年\(parts.month)月\(parts.day)日（\(weekday)）"
    }

    static func range(_ span: TaskSpan, calendar: TaskCalendar) -> String {
        let today = Self.today
        let length = "\(calendar.length(of: span)) \(calendar.skipsWeekends ? "個工作天" : "天")"
        guard span.days > 1 else { return "\(short(span.start, today: today)) · \(length)" }
        return "\(short(span.start, today: today)) – \(short(span.due, today: today)) · \(length)"
    }
}

extension TaskDependencyType {
    var title: String {
        switch self {
        case .finishToStart: return "完成到開始"
        case .startToStart: return "開始到開始"
        case .finishToFinish: return "完成到完成"
        case .startToFinish: return "開始到完成"
        }
    }
}

/// The edits the table, the bars and the menus share. Every call is one
/// undo step, applied to the model on screen at that moment.
@MainActor
final class GanttEditor {
    let state: DocumentState
    fileprivate(set) var model: GanttModel

    init(state: DocumentState, model: GanttModel) {
        self.state = state
        self.model = model
    }

    var calendar: TaskCalendar { model.schedule.calendar }

    func commit(_ label: String, _ schedule: TaskSchedule) {
        guard !schedule.changes.isEmpty else { return }
        mutateSheet(label) { $0.apply(schedule) }
    }

    func edit(_ label: String, _ change: (inout TaskSchedule) -> Void) {
        var schedule = model.schedule
        change(&schedule)
        commit(label, schedule)
    }

    func update(_ label: String, _ id: String, _ change: (inout TaskInfo) -> Void) {
        guard let current = model.schedule.info(of: id) else { return }
        var info = current
        change(&info)
        guard info != current else { return }
        mutateSheet(label) { sheet in
            sheet.rootTopic.update(id: id) { $0.taskInfo = info }
        }
    }

    private func mutateSheet(_ label: String, _ change: (inout Sheet) -> Void) {
        state.mutate(label) { workbook in
            let id = model.sheetId
            guard let index = workbook.sheets.firstIndex(where: { $0.id == id })
            else { return }
            change(&workbook.sheets[index])
        }
    }

    // MARK: Actions

    func addDates(_ id: String, from day: Int, length: Int) {
        state.select(topicId: id)
        edit("加入日期") { $0.setSpan(calendar.span(from: day, length: length), of: id) }
    }

    /// Clearing a summary clears the branch its dates come from.
    func clearDates(_ id: String) {
        edit("清除日期") { schedule in
            func clear(_ topic: Topic) {
                schedule.setSpan(nil, of: topic.id)
                topic.children.forEach(clear)
            }
            if let topic = state.topic(id) { clear(topic) }
        }
    }

    func setMilestone(_ isMilestone: Bool, _ id: String) {
        update(isMilestone ? "設為里程碑" : "取消里程碑", id) { info in
            let due = info.span(in: calendar)?.due ?? GanttDates.today
            info.isMilestone = isMilestone
            if isMilestone {
                info.setSpan(TaskSpan(start: due, due: due), in: calendar)
            }
        }
    }

    func setDate(_ day: Int, isDue: Bool, _ id: String) {
        edit(isDue ? "變更截止日期" : "變更開始日期") { schedule in
            guard let info = schedule.info(of: id) else { return }
            let current = schedule.span(of: id) ?? TaskSpan(start: day, due: day)
            let span: TaskSpan
            if info.isMilestone {
                span = TaskSpan(start: day, due: day)
            } else if isDue {
                span = TaskSpan(start: min(current.start, day), due: day)
            } else {
                span = TaskSpan(start: day, due: current.due)
            }
            schedule.setSpan(span, of: id)
        }
    }

    func rename(_ id: String, _ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { state.rename(topicId: id, title: trimmed) }
    }

    func setAssignee(_ id: String, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update("變更負責人", id) { $0.assignee = trimmed.isEmpty ? nil : trimmed }
    }

    /// Accepts "40", "40%" and an empty text (no progress).
    func setProgress(_ id: String, _ text: String) {
        let digits = text.trimmingCharacters(in: CharacterSet(charactersIn: " %％"))
        if digits.isEmpty {
            update("變更進度", id) { $0.progress = nil }
        } else if let value = Int(digits) {
            update("變更進度", id) { $0.progress = min(100, max(0, value)) }
        }
    }
}

extension TaskInfo {
    /// Accounts of Xmind's own service only have an opaque id in the file.
    var assigneeText: String {
        (assignee ?? "").components(separatedBy: "、")
            .map { $0.hasPrefix("_xmind_") ? "Xmind 成員" : $0 }
            .joined(separator: "、")
    }
}

private extension SheetStyles {
    /// The branch's colour on the canvas.
    func color(_ topic: Topic) -> Color { Color(hex: self[topic.id].branchColor) ?? .accentColor }
}
