import Foundation

// MARK: - Task fields

/// Which ends of two tasks a dependency ties together, as
/// predecessor-to-successor. Raw values are the ones Xmind stores.
public enum TaskDependencyType: String, Equatable, Sendable, CaseIterable {
    case finishToStart = "FS"
    case startToStart = "SS"
    case finishToFinish = "FF"
    case startToFinish = "SF"
}

/// A constraint stored on the successor, naming its predecessor.
public struct TaskDependency: Equatable, Hashable, Sendable {
    /// Id of the predecessor topic.
    public var topicId: String
    public var type: TaskDependencyType
    public init(topicId: String, type: TaskDependencyType = .finishToStart) {
        self.topicId = topicId
        self.type = type
    }
}

/// State of a plain to-do topic (a checkbox without schedule in Xmind).
public enum TaskStatus: String, Equatable, Sendable {
    case todo
    case done
}

/// Task fields for a topic: priority (1 = highest … 9), progress
/// (0…100 %), dates, assignee, dependencies.
///
/// Storage (so it round-trips through .xmind write-back):
/// - the topic extension `org.xmind.ui.task` holds what Xmind reads:
///   `priority`, `progress` (0…1), `start` / `due` (milliseconds; `due` is
///   the end of the due day), `duration`, `assignees`, `dependencies`,
///   `status`. Unknown keys and other extensions are preserved, and keys
///   whose value did not change are left exactly as they were;
/// - `isMilestone` has no Xmind counterpart, so it lives in an extension
///   of our own (`com.mindbridge.task`);
/// - priority and progress also mirror to `priority-N` / `task-*` markers.
/// Decoding prefers the extension, then the `rawFields["task"]` dictionary
/// of earlier MindBridge files (migrated on write), then the markers.
public struct TaskInfo: Equatable, Sendable {
    public static let priorityRange = 1...9

    public var priority: Int?
    public var progress: Int?
    public var startDate: Date?
    public var dueDate: Date?
    /// Several people are joined with "、".
    public var assignee: String?
    public var dependencies: [TaskDependency]
    public var isMilestone: Bool
    public var status: TaskStatus?

    /// `priority` is clamped to the 1…3 levels this initializer has always
    /// offered; assign the property for Xmind's lower levels (4…9).
    public init(priority: Int? = nil, progress: Int? = nil,
                startDate: Date? = nil, dueDate: Date? = nil,
                assignee: String? = nil,
                dependencies: [TaskDependency] = [],
                isMilestone: Bool = false,
                status: TaskStatus? = nil) {
        self.priority = priority.map { min(3, max(1, $0)) }
        self.progress = progress.map { min(100, max(0, $0)) }
        self.startDate = startDate
        self.dueDate = dueDate
        self.assignee = assignee
        self.dependencies = dependencies
        self.isMilestone = isMilestone
        self.status = status
    }

    public var isEmpty: Bool {
        priority == nil && progress == nil && startDate == nil && dueDate == nil
            && assignee == nil && dependencies.isEmpty && !isMilestone
            && status == nil
    }

    /// Progress to show when none is stored: a finished to-do counts as 100.
    public var effectiveProgress: Int {
        progress ?? (status == .done ? 100 : 0)
    }

    /// XMind task marker nearest to a progress value.
    public static func progressMarker(for progress: Int) -> String {
        switch progress {
        case ...0: return "task-start"
        case 1...37: return "task-quarter"
        case 38...62: return "task-half"
        case 63...99: return "task-3quar"
        default: return "task-done"
        }
    }

    public static func progress(forMarker markerId: String) -> Int? {
        switch markerId {
        case "task-start": return 0
        case "task-oct": return 12
        case "task-quarter": return 25
        case "task-3oct": return 37
        case "task-half": return 50
        case "task-5oct": return 62
        case "task-3quar": return 75
        case "task-7oct": return 87
        case "task-done": return 100
        default: return nil
        }
    }

    // MARK: Days

    /// The whole days the task covers; a single date is a one-day task.
    public func span(in calendar: TaskCalendar = TaskCalendar()) -> TaskSpan? {
        guard let first = startDate ?? dueDate else { return nil }
        let startDay = calendar.day(of: first)
        guard let startDate, let dueDate else {
            return TaskSpan(start: startDay, due: startDay)
        }
        if isMilestone {
            let day = calendar.day(of: dueDate)
            return TaskSpan(start: day, due: day)
        }
        // Whole days written in another time zone start and end off local
        // midnight; their length is still right, so trust that.
        let startStamp = TaskCodec.milliseconds(startDate)
        let elapsed = TaskCodec.milliseconds(dueDate) - startStamp
        if startStamp != TaskCodec.milliseconds(calendar.startDate(of: startDay)),
           elapsed > 0, let end = [elapsed + 1, elapsed + 1000].first(where: {
               $0.truncatingRemainder(dividingBy: TaskCodec.dayLength) == 0
           }) {
            return TaskSpan(start: startDay,
                            due: startDay + Int(end / TaskCodec.dayLength) - 1)
        }
        return TaskSpan(start: startDay, due: calendar.day(of: dueDate))
    }

    /// Set (or clear, with nil) both dates from whole days.
    public mutating func setSpan(_ span: TaskSpan?,
                                 in calendar: TaskCalendar = TaskCalendar()) {
        startDate = span.map { calendar.startDate(of: $0.start) }
        dueDate = span.map { calendar.endDate(of: $0.due) }
    }

    /// Length in days, first and last included; nil without dates.
    public func durationInDays(skipWeekends: Bool = false) -> Int? {
        let calendar = TaskCalendar(skipsWeekends: skipWeekends)
        return span(in: calendar).map { calendar.length(of: $0) }
    }
}

// MARK: - Whole days

/// An inclusive range of whole days (day numbers of `TaskCalendar`).
public struct TaskSpan: Equatable, Hashable, Sendable {
    public var start: Int
    public var due: Int

    /// `due` before `start` collapses to a single day.
    public init(start: Int, due: Int) {
        self.start = start
        self.due = max(start, due)
    }

    /// Calendar days covered.
    public var days: Int { due - start + 1 }

    public func union(_ other: TaskSpan) -> TaskSpan {
        TaskSpan(start: min(start, other.start), due: max(due, other.due))
    }
}

/// Day arithmetic for schedules. A day is its number since 1970-01-01 in
/// the local calendar, which keeps time zones and clock changes out of
/// everything except the conversions to and from `Date`.
public struct TaskCalendar: Equatable, Sendable {
    public var skipsWeekends: Bool
    public var timeZone: TimeZone

    public init(skipsWeekends: Bool = false, timeZone: TimeZone = .current) {
        self.skipsWeekends = skipsWeekends
        self.timeZone = timeZone
    }

    public func day(of date: Date) -> Int {
        let local = date.timeIntervalSince1970
            + Double(timeZone.secondsFromGMT(for: date))
        return Int((local / 86_400).rounded(.down))
    }

    /// First moment of the day.
    public func startDate(of day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Noon is on the right day whatever the clock change.
        let utcNoon = Date(timeIntervalSince1970: Double(day) * 86_400 + 43_200)
        let localNoon = utcNoon.addingTimeInterval(
            -Double(timeZone.secondsFromGMT(for: utcNoon)))
        return calendar.startOfDay(for: localNoon)
    }

    /// Last millisecond of the day, the way Xmind stores due dates.
    public func endDate(of day: Int) -> Date {
        startDate(of: day + 1).addingTimeInterval(-0.001)
    }

    /// 0 = Monday … 6 = Sunday.
    public static func weekday(of day: Int) -> Int {
        let value = (day + 3) % 7 // day 0 was a Thursday
        return value < 0 ? value + 7 : value
    }

    public static func isWeekend(_ day: Int) -> Bool { weekday(of: day) >= 5 }

    /// `day`, or the next working day when weekends are skipped.
    public func workday(onOrAfter day: Int) -> Int {
        guard skipsWeekends, Self.isWeekend(day) else { return day }
        return day + 7 - Self.weekday(of: day)
    }

    /// `day`, or the previous working day when weekends are skipped.
    public func workday(onOrBefore day: Int) -> Int {
        guard skipsWeekends, Self.isWeekend(day) else { return day }
        return day + 4 - Self.weekday(of: day)
    }

    /// Days of work in the span; at least one.
    public func length(of span: TaskSpan) -> Int {
        guard skipsWeekends else { return span.days }
        let extra = span.days % 7
        var count = span.days / 7 * 5
        for day in (span.due - extra + 1)..<(span.due + 1) where !Self.isWeekend(day) {
            count += 1
        }
        return max(1, count)
    }

    /// The span of `length` days of work starting on (or after) `day`.
    public func span(from day: Int, length: Int) -> TaskSpan {
        let start = workday(onOrAfter: day)
        let steps = max(1, length) - 1
        guard skipsWeekends else { return TaskSpan(start: start, due: start + steps) }
        var due = start + steps / 5 * 7
        for _ in 0..<(steps % 5) { due = workday(onOrAfter: due + 1) }
        return TaskSpan(start: start, due: due)
    }

    /// The span of `length` days of work ending on (or before) `day`.
    public func span(until day: Int, length: Int) -> TaskSpan {
        let due = workday(onOrBefore: day)
        let steps = max(1, length) - 1
        guard skipsWeekends else { return TaskSpan(start: due - steps, due: due) }
        var start = due - steps / 5 * 7
        for _ in 0..<(steps % 5) { start = workday(onOrBefore: start - 1) }
        return TaskSpan(start: start, due: due)
    }
}

// MARK: - Topic storage

extension Topic {
    /// Task fields decoded from the task extension, legacy data and markers.
    /// Setting an empty `TaskInfo` removes the task extension: its mere
    /// presence makes a topic a task in Xmind. Dates are stored as whole
    /// days (start of the first, end of the last), except values at exactly
    /// midnight UTC, which are kept as given.
    public var taskInfo: TaskInfo {
        get {
            var info = TaskInfo()
            for marker in markers {
                if marker.markerId.hasPrefix("priority-"),
                   let value = Int(marker.markerId.dropFirst("priority-".count)) {
                    info.priority = TaskCodec.clampPriority(value)
                }
                if let progress = TaskInfo.progress(forMarker: marker.markerId) {
                    info.progress = progress
                }
            }
            if let task = rawFields["task"]?.objectValue {
                TaskCodec.decodeLegacy(task, into: &info)
            }
            if let content = extensionContent(TaskCodec.provider) {
                TaskCodec.decode(content, into: &info)
            }
            if extensionContent(TaskCodec.ownProvider)?["milestone"]?.boolValue == true {
                info.isMilestone = true
            }
            return info
        }
        set {
            let old = taskInfo
            let content = extensionContent(TaskCodec.provider)
            updateTaskMarkers(newValue, xmindContent: content)

            if var legacy = rawFields["task"]?.objectValue {
                TaskCodec.legacyKeys.forEach { legacy.removeValue(forKey: $0) }
                rawFields["task"] = legacy.isEmpty ? nil : .object(legacy)
            }
            setExtensionContent(TaskCodec.ownProvider,
                                newValue.isMilestone ? ["milestone": .bool(true)] : nil)
            var plain = newValue
            plain.isMilestone = false
            setExtensionContent(
                TaskCodec.provider,
                plain.isEmpty ? nil
                    : TaskCodec.encode(newValue, replacing: old, in: content ?? [:]))
        }
    }

    private mutating func updateTaskMarkers(_ info: TaskInfo,
                                            xmindContent: [String: JSONValue]?) {
        func isTaskMarker(_ marker: Marker) -> Bool {
            marker.markerId.hasPrefix("priority-")
                || TaskInfo.progress(forMarker: marker.markerId) != nil
        }
        // Xmind draws its own icons from the extension; adding markers to a
        // task it created (they carry a creator) would show each one twice.
        let isXmindTask = xmindContent?["creator"] != nil
            && !markers.contains(where: isTaskMarker)
        markers.removeAll(where: isTaskMarker)
        guard !isXmindTask else { return }
        if let priority = info.priority {
            markers.append(Marker(
                markerId: "priority-\(TaskCodec.clampPriority(priority))"))
        }
        if let progress = info.progress {
            markers.append(Marker(markerId: TaskInfo.progressMarker(for: progress)))
        }
    }

    private func extensionContent(_ provider: String) -> [String: JSONValue]? {
        rawFields["extensions"]?.arrayValue?
            .first { $0["provider"]?.stringValue == provider }?["content"]?.objectValue
    }

    /// Replace one provider's content, keeping its position and any other
    /// keys of the entry; nil removes the entry.
    private mutating func setExtensionContent(_ provider: String,
                                              _ content: [String: JSONValue]?) {
        var list = rawFields["extensions"]?.arrayValue ?? []
        let index = list.firstIndex { $0["provider"]?.stringValue == provider }
        switch (index, content) {
        case (nil, nil):
            return
        case (let index?, nil):
            list.remove(at: index)
        case (let index?, let content?):
            var entry = list[index].objectValue ?? [:]
            entry["content"] = .object(content)
            list[index] = .object(entry)
        case (nil, let content?):
            list.append(.object(["provider": .string(provider),
                                 "content": .object(content)]))
        }
        rawFields["extensions"] = list.isEmpty ? nil : .array(list)
    }
}

private enum TaskCodec {
    static let provider = "org.xmind.ui.task"
    static let ownProvider = "com.mindbridge.task"
    static let legacyKeys = ["priority", "progress", "startDate", "dueDate"]
    static let dayLength = 86_400_000.0

    static func clampPriority(_ value: Int) -> Int {
        min(TaskInfo.priorityRange.upperBound,
            max(TaskInfo.priorityRange.lowerBound, value))
    }

    static func milliseconds(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    // MARK: Decoding

    static func decodeLegacy(_ task: [String: JSONValue], into info: inout TaskInfo) {
        if let value = number(task["priority"]) {
            info.priority = clampPriority(Int(value))
        }
        if let value = number(task["progress"]) {
            info.progress = Int(min(100, max(0, value)))
        }
        info.startDate = task["startDate"]?.stringValue.flatMap(TaskDateCodec.decode)
            ?? info.startDate
        info.dueDate = task["dueDate"]?.stringValue.flatMap(TaskDateCodec.decode)
            ?? info.dueDate
    }

    static func decode(_ content: [String: JSONValue], into info: inout TaskInfo) {
        if let value = number(content["priority"]) {
            info.priority = clampPriority(Int(min(100, max(0, value))))
        }
        if let value = number(content["progress"]) {
            // Xmind stores a fraction; anything above 1 can only be percent.
            let percent = value <= 1 ? value * 100 : value
            info.progress = Int(min(100, max(0, percent)).rounded())
        }
        info.startDate = date(content["start"]) ?? info.startDate
        info.dueDate = date(content["due"]) ?? info.dueDate
        info.status = content["status"]?.stringValue.flatMap(TaskStatus.init)
        let names = people(content["assignees"] ?? content["assignee"])
        info.assignee = names.isEmpty ? nil : names.joined(separator: "、")
        info.dependencies = content["dependencies"]?.arrayValue?
            .compactMap(dependency) ?? []
    }

    /// Finite numbers only, so no later `Int(_:)` can trap.
    private static func number(_ value: JSONValue?) -> Double? {
        guard let number = value?.numberValue ?? value?.stringValue.flatMap(Double.init),
              number.isFinite, abs(number) < 1e15 else { return nil }
        return number
    }

    private static func date(_ value: JSONValue?) -> Date? {
        if let stamp = number(value) {
            return Date(timeIntervalSince1970: stamp / 1000)
        }
        return value?.stringValue.flatMap(TaskDateCodec.decode)
    }

    private static func people(_ value: JSONValue?) -> [String] {
        switch value {
        case .string(let name): return name.isEmpty ? [] : [name]
        case .array(let list): return list.flatMap(people)
        case .object(let person):
            return people(person["name"] ?? person["id"])
        default: return []
        }
    }

    private static func dependency(_ value: JSONValue) -> TaskDependency? {
        guard let id = value["id"]?.stringValue ?? value.stringValue else { return nil }
        let type = value["type"]?.stringValue
            .flatMap { TaskDependencyType(rawValue: $0.uppercased()) }
        return TaskDependency(topicId: id, type: type ?? .finishToStart)
    }

    // MARK: Encoding

    /// `content` with the known keys that differ from `old` rewritten.
    static func encode(_ info: TaskInfo, replacing old: TaskInfo,
                       in content: [String: JSONValue]) -> [String: JSONValue] {
        var content = content
        /// Missing keys are written too: the old value came from elsewhere.
        func put(_ key: String, changed: Bool, _ value: JSONValue?) {
            if changed || content[key] == nil { content[key] = value }
        }
        put("priority", changed: info.priority != old.priority,
            info.priority.map { .number(Double(clampPriority($0))) })
        put("progress", changed: info.progress != old.progress,
            info.progress.map { .number(Double(min(100, max(0, $0))) / 100) })
        // Xmind shows the dates of a task only when it has a progress.
        if content["progress"] == nil, info.startDate != nil || info.dueDate != nil {
            content["progress"] = .number(0)
        }
        put("status", changed: info.status != old.status,
            info.status.map { .string($0.rawValue) })

        let datesChanged = info.startDate != old.startDate || info.dueDate != old.dueDate
        put("start", changed: info.startDate != old.startDate,
            info.startDate.map { wholeDayStamp($0, isDue: false) })
        put("due", changed: info.dueDate != old.dueDate,
            info.dueDate.map { wholeDayStamp($0, isDue: true) })
        let length = info.startDate != nil && info.dueDate != nil
            ? info.span()?.days : nil
        put("duration", changed: datesChanged,
            length.map { .number(Double($0) * dayLength) })

        if info.assignee != old.assignee {
            content["assignee"] = nil
            let names = (info.assignee ?? "")
                .components(separatedBy: CharacterSet(charactersIn: "、,，"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            content["assignees"] = names.isEmpty ? nil : .array(names.map { .string($0) })
        }
        if info.dependencies != old.dependencies {
            let entries = content["dependencies"]?.arrayValue ?? []
            content["dependencies"] = info.dependencies.isEmpty ? nil
                : .array(info.dependencies.map { item in
                    var entry = entries.first { $0["id"]?.stringValue == item.topicId }?
                        .objectValue ?? [:]
                    entry["id"] = .string(item.topicId)
                    entry["type"] = .string(item.type.rawValue)
                    return .object(entry)
                })
        }
        return content
    }

    private static func wholeDayStamp(_ date: Date, isDue: Bool) -> JSONValue {
        let stamp = milliseconds(date)
        // A date-only value from another tool, not a time of day.
        if stamp.truncatingRemainder(dividingBy: dayLength) == 0 { return .number(stamp) }
        let calendar = TaskCalendar()
        let day = calendar.day(of: date)
        return .number(milliseconds(isDue ? calendar.endDate(of: day)
                                          : calendar.startDate(of: day)))
    }
}

// MARK: - Task list

/// One topic's task fields, for task lists / Gantt-style views.
public struct TaskEntry: Equatable, Sendable {
    public var topicId: String
    public var title: String
    public var info: TaskInfo
    public init(topicId: String, title: String, info: TaskInfo) {
        self.topicId = topicId; self.title = title; self.info = info
    }
}

extension Sheet {
    /// Every topic (attached and free) carrying any task field,
    /// in depth-first order.
    public func allTasks() -> [TaskEntry] {
        var entries: [TaskEntry] = []
        rootTopic.walk { topic in
            let info = topic.taskInfo
            if !info.isEmpty {
                entries.append(TaskEntry(topicId: topic.id,
                                         title: topic.title, info: info))
            }
        }
        return entries
    }
}

// MARK: - Schedule

/// The dates of every topic on a sheet, with parents rolled up from their
/// children. Edits push dependent tasks later when a constraint would
/// break; nothing touches the sheet until `Sheet.apply(_:)`.
///
/// A topic with dated descendants is a summary: its span and progress
/// come from them, and moving it moves the whole branch.
public struct TaskSchedule: Equatable, Sendable {
    private struct Node: Equatable, Sendable {
        var id: String
        var parent: Int?
        var children: [Int] = []
        var info: TaskInfo
        /// The topic's own dates, whether or not it is a summary.
        var span: TaskSpan?
        var isChanged = false
    }

    public let calendar: TaskCalendar
    private var nodes: [Node] = []
    private var indexes: [String: Int] = [:]
    /// Union of the dated descendants; nil when there are none.
    private var rollups: [TaskSpan?] = []

    public init(sheet: Sheet, calendar: TaskCalendar = TaskCalendar()) {
        self.calendar = calendar
        append(sheet.rootTopic, parent: nil)
        refreshRollups()
    }

    /// Free topics stand on their own: they are not part of the roll-up
    /// of the topic they are stored under.
    private mutating func append(_ topic: Topic, parent: Int?) {
        guard indexes[topic.id] == nil else { return }
        let index = nodes.count
        let info = topic.taskInfo
        nodes.append(Node(id: topic.id, parent: parent, info: info,
                          span: info.span(in: calendar)))
        indexes[topic.id] = index
        if let parent { nodes[parent].children.append(index) }
        for child in topic.children { append(child, parent: index) }
        for free in topic.detachedChildren { append(free, parent: nil) }
    }

    private mutating func refreshRollups() {
        rollups = Array(repeating: nil, count: nodes.count)
        // Children always come after their parent.
        for index in nodes.indices.reversed() {
            guard let parent = nodes[index].parent,
                  let span = rollups[index] ?? nodes[index].span else { continue }
            rollups[parent] = rollups[parent]?.union(span) ?? span
        }
    }

    // MARK: Queries

    public func info(of id: String) -> TaskInfo? { indexes[id].map { nodes[$0].info } }

    public func isSummary(_ id: String) -> Bool {
        indexes[id].map { rollups[$0] != nil } ?? false
    }

    /// Rolled up for a summary, the topic's own dates otherwise.
    public func span(of id: String) -> TaskSpan? {
        indexes[id].flatMap { rollups[$0] ?? nodes[$0].span }
    }

    /// Rolled up for a summary (weighted by length), else the topic's own.
    public func progress(of id: String) -> Int? {
        guard let index = indexes[id] else { return nil }
        guard rollups[index] != nil else {
            let info = nodes[index].info
            return info.progress ?? (info.status == .done ? 100 : nil)
        }
        var done = 0, total = 0
        for leaf in subtree(of: index) where rollups[leaf] == nil {
            guard let span = nodes[leaf].span else { continue }
            let length = calendar.length(of: span)
            done += length * nodes[leaf].info.effectiveProgress
            total += length
        }
        return Int((Double(done) / Double(max(total, 1))).rounded())
    }

    /// From the first to the last day any topic shows.
    public var bounds: TaskSpan? {
        nodes.indices.compactMap { rollups[$0] ?? nodes[$0].span }
            .reduce(nil) { $0?.union($1) ?? $1 }
    }

    /// False when the successor starts or ends too early for the dependency;
    /// true when either side has no dates.
    public func isSatisfied(_ dependency: TaskDependency, by successorId: String) -> Bool {
        guard let predecessor = span(of: dependency.topicId),
              let successor = span(of: successorId) else { return true }
        switch dependency.type {
        case .finishToStart: return successor.start > predecessor.due
        case .startToStart: return successor.start >= predecessor.start
        case .finishToFinish: return successor.due >= predecessor.due
        case .startToFinish: return successor.due >= predecessor.start
        }
    }

    /// Whether a new dependency makes sense: not on itself or its own
    /// branch, not there already, and not closing a cycle.
    public func canLink(from predecessorId: String, to successorId: String) -> Bool {
        guard let predecessor = indexes[predecessorId],
              let successor = indexes[successorId],
              predecessor != successor,
              !isRelated(predecessor, successor),
              !nodes[successor].info.dependencies
                  .contains(where: { $0.topicId == predecessorId }) else { return false }
        // Everything that can move when the successor does.
        var successors: [Int: [Int]] = [:]
        for index in nodes.indices {
            for item in nodes[index].info.dependencies {
                if let from = indexes[item.topicId] {
                    successors[from, default: []].append(index)
                }
            }
        }
        var seen: Set<Int> = [successor]
        var queue = [successor]
        while let index = queue.popLast() {
            if index == predecessor || isRelated(index, predecessor) { return false }
            for affected in ancestors(of: index) + subtree(of: index) {
                for next in successors[affected] ?? [] where seen.insert(next).inserted {
                    queue.append(next)
                }
            }
        }
        return true
    }

    // MARK: Edits

    /// Move a task, or a whole summary, keeping every length.
    public mutating func move(_ id: String, byDays days: Int) {
        guard days != 0, let index = indexes[id] else { return }
        shift(index, by: days)
        propagate(from: subtree(of: index))
    }

    /// Set a topic's own dates (nil clears them).
    public mutating func setSpan(_ span: TaskSpan?, of id: String) {
        guard let index = indexes[id] else { return }
        setOwnSpan(span, at: index)
        refreshRollups()
        propagate(from: [index])
    }

    /// Drag the first day; the last one stays.
    public mutating func setStart(_ day: Int, of id: String) {
        guard let current = span(of: id), !isSummary(id) else { return }
        let start = min(calendar.workday(onOrAfter: day), current.due)
        setSpan(TaskSpan(start: start, due: current.due), of: id)
    }

    /// Drag the last day; the first one stays.
    public mutating func setDue(_ day: Int, of id: String) {
        guard let current = span(of: id), !isSummary(id) else { return }
        let due = max(calendar.workday(onOrBefore: day), current.start)
        setSpan(TaskSpan(start: current.start, due: due), of: id)
    }

    /// Has no effect on a summary, whose progress comes from its children.
    public mutating func setProgress(_ progress: Int, of id: String) {
        guard let index = indexes[id], rollups[index] == nil,
              nodes[index].info.progress != progress else { return }
        nodes[index].info.progress = min(100, max(0, progress))
        nodes[index].isChanged = true
    }

    /// Add a dependency and, when it does not hold yet, push the successor.
    @discardableResult
    public mutating func link(from predecessorId: String, to successorId: String,
                              type: TaskDependencyType = .finishToStart) -> Bool {
        guard canLink(from: predecessorId, to: successorId),
              let successor = indexes[successorId] else { return false }
        let dependency = TaskDependency(topicId: predecessorId, type: type)
        nodes[successor].info.dependencies.append(dependency)
        nodes[successor].isChanged = true
        push(successor, for: dependency)
        return true
    }

    public mutating func setLinkType(_ type: TaskDependencyType,
                                     from predecessorId: String, to successorId: String) {
        guard let successor = indexes[successorId],
              let position = nodes[successor].info.dependencies
                  .firstIndex(where: { $0.topicId == predecessorId }) else { return }
        nodes[successor].info.dependencies[position].type = type
        nodes[successor].isChanged = true
        push(successor, for: nodes[successor].info.dependencies[position])
    }

    public mutating func unlink(from predecessorId: String, to successorId: String) {
        guard let successor = indexes[successorId] else { return }
        nodes[successor].info.dependencies.removeAll { $0.topicId == predecessorId }
        nodes[successor].isChanged = true
    }

    /// Topics the edits touched, with the task fields to store.
    public var changes: [String: TaskInfo] {
        var result: [String: TaskInfo] = [:]
        for node in nodes where node.isChanged {
            var info = node.info
            // Untouched dates keep their exact time stamps.
            if info.span(in: calendar) != node.span {
                info.setSpan(node.span, in: calendar)
            }
            result[node.id] = info
        }
        return result
    }

    // MARK: Internals

    private func subtree(of index: Int) -> [Int] {
        [index] + nodes[index].children.flatMap(subtree)
    }

    private func ancestors(of index: Int) -> [Int] {
        Array(sequence(first: index) { nodes[$0].parent }.dropFirst())
    }

    private func isRelated(_ a: Int, _ b: Int) -> Bool {
        ancestors(of: a).contains(b) || ancestors(of: b).contains(a)
    }

    private mutating func setOwnSpan(_ span: TaskSpan?, at index: Int) {
        guard nodes[index].span != span else { return }
        nodes[index].span = span
        nodes[index].isChanged = true
    }

    private mutating func shift(_ index: Int, by days: Int) {
        for item in subtree(of: index) {
            guard let span = nodes[item].span else { continue }
            let target = days > 0 ? calendar.workday(onOrAfter: span.start + days)
                                  : calendar.workday(onOrBefore: span.start + days)
            setOwnSpan(calendar.span(from: target, length: calendar.length(of: span)),
                       at: item)
        }
        refreshRollups()
    }

    /// Calendar days the successor has to move later, 0 when it holds.
    private func requiredShift(_ dependency: TaskDependency, successor: Int) -> Int {
        guard let from = span(of: dependency.topicId),
              let current = rollups[successor] ?? nodes[successor].span else { return 0 }
        let earliest: Int
        switch dependency.type {
        case .finishToStart: earliest = calendar.workday(onOrAfter: from.due + 1)
        case .startToStart: earliest = from.start
        case .finishToFinish, .startToFinish:
            let due = calendar.workday(
                onOrAfter: dependency.type == .finishToFinish ? from.due : from.start)
            guard current.due < due else { return 0 }
            earliest = calendar.span(until: due, length: calendar.length(of: current)).start
        }
        return max(0, earliest - current.start)
    }

    private mutating func push(_ successor: Int, for dependency: TaskDependency) {
        let days = requiredShift(dependency, successor: successor)
        if days > 0 { move(nodes[successor].id, byDays: days) }
    }

    /// Push everything downstream of the moved tasks. Predecessors settle
    /// before their successors; marking nodes as visited both avoids
    /// repeated work and stops at dependency cycles in foreign files.
    private mutating func propagate(from moved: [Int]) {
        let fixed = Set(moved)
        var dirty = fixed.union(moved.first.map(ancestors) ?? [])
        var visited: Set<Int> = []
        var settled: Set<Int> = []

        func resolve(_ index: Int, in schedule: inout TaskSchedule) {
            guard visited.insert(index).inserted else { return }
            if let parent = schedule.nodes[index].parent { resolve(parent, in: &schedule) }
            var days = 0
            for item in schedule.nodes[index].info.dependencies {
                guard let from = schedule.indexes[item.topicId],
                      !schedule.isRelated(from, index) else { continue }
                settle(from, in: &schedule)
                guard dirty.contains(from), !fixed.contains(index) else { continue }
                days = max(days, schedule.requiredShift(item, successor: index))
            }
            guard days > 0 else { return }
            schedule.shift(index, by: days)
            dirty.formUnion(schedule.subtree(of: index))
            dirty.formUnion(schedule.ancestors(of: index))
        }
        /// A summary is final once its whole branch is.
        func settle(_ index: Int, in schedule: inout TaskSchedule) {
            guard settled.insert(index).inserted else { return }
            resolve(index, in: &schedule)
            for child in schedule.nodes[index].children { settle(child, in: &schedule) }
        }
        for index in nodes.indices { settle(index, in: &self) }
    }
}

extension Sheet {
    /// Store the edits made to a schedule built from this sheet.
    public mutating func apply(_ schedule: TaskSchedule) {
        let changes = schedule.changes
        guard !changes.isEmpty else { return }
        func visit(_ topic: inout Topic) {
            if let info = changes[topic.id] { topic.taskInfo = info }
            for index in topic.children.indices { visit(&topic.children[index]) }
            for index in topic.detachedChildren.indices {
                visit(&topic.detachedChildren[index])
            }
        }
        visit(&rootTopic)
    }
}

// MARK: - Legacy dates

enum TaskDateCodec {
    static func decode(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // Tolerate bare dates written by other tools.
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = TimeZone(secondsFromGMT: 0)
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: text)
    }
}
