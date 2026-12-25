import Foundation

/// Task fields for a topic: priority (1 = highest … 3), progress
/// (0…100 %), start and due dates. Values are clamped on construction.
///
/// Storage (so it round-trips through .xmind write-back):
/// - `priority` mirrors to a `priority-N` marker and `progress` to the
///   nearest XMind task marker (`task-start`/`task-quarter`/`task-half`/
///   `task-3quar`/`task-done`), so XMind shows the usual icons;
/// - the exact values live in `topic.rawFields["task"]` as
///   `{priority, progress, startDate, dueDate}` (ISO-8601 strings),
///   which the writer passes through verbatim. Unknown keys already in
///   that dictionary are preserved when updating.
/// Decoding prefers the `task` dictionary and falls back to the markers,
/// so files authored in XMind (markers only) still read sensibly.
public struct TaskInfo: Equatable, Sendable {
    public var priority: Int?
    public var progress: Int?
    public var startDate: Date?
    public var dueDate: Date?

    public init(priority: Int? = nil, progress: Int? = nil,
                startDate: Date? = nil, dueDate: Date? = nil) {
        self.priority = priority.map { min(3, max(1, $0)) }
        self.progress = progress.map { min(100, max(0, $0)) }
        self.startDate = startDate
        self.dueDate = dueDate
    }

    public var isEmpty: Bool {
        priority == nil && progress == nil && startDate == nil && dueDate == nil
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
        case "task-quarter": return 25
        case "task-half": return 50
        case "task-3quar": return 75
        case "task-done": return 100
        default: return nil
        }
    }
}

extension Topic {
    /// Task fields decoded from markers + `rawFields["task"]`.
    /// Setting replaces the priority/task markers and the known keys of
    /// the `task` dictionary; setting an empty `TaskInfo` clears both.
    /// Other markers and unknown `task` keys are preserved.
    public var taskInfo: TaskInfo {
        get {
            var info = TaskInfo()
            for marker in markers {
                if marker.markerId.hasPrefix("priority-"),
                   let value = Int(marker.markerId.dropFirst("priority-".count)) {
                    info.priority = min(3, max(1, value))
                }
                if let progress = TaskInfo.progress(forMarker: marker.markerId) {
                    info.progress = progress
                }
            }
            if let task = rawFields["task"]?.objectValue {
                if let value = task["priority"]?.numberValue {
                    info.priority = min(3, max(1, Int(value)))
                }
                if let value = task["progress"]?.numberValue {
                    info.progress = min(100, max(0, Int(value)))
                }
                if let text = task["startDate"]?.stringValue {
                    info.startDate = TaskDateCodec.decode(text)
                }
                if let text = task["dueDate"]?.stringValue {
                    info.dueDate = TaskDateCodec.decode(text)
                }
            }
            return info
        }
        set {
            markers.removeAll {
                $0.markerId.hasPrefix("priority-")
                    || TaskInfo.progress(forMarker: $0.markerId) != nil
            }
            if let priority = newValue.priority {
                markers.append(Marker(markerId: "priority-\(priority)"))
            }
            if let progress = newValue.progress {
                markers.append(Marker(
                    markerId: TaskInfo.progressMarker(for: progress)))
            }
            var task = rawFields["task"]?.objectValue ?? [:]
            task["priority"] = newValue.priority.map { .number(Double($0)) }
            task["progress"] = newValue.progress.map { .number(Double($0)) }
            task["startDate"] = newValue.startDate.map {
                .string(TaskDateCodec.encode($0))
            }
            task["dueDate"] = newValue.dueDate.map {
                .string(TaskDateCodec.encode($0))
            }
            // Assigning nil above removes the key; drop the dictionary
            // entirely when nothing (known or unknown) remains.
            if task.isEmpty {
                rawFields.removeValue(forKey: "task")
            } else {
                rawFields["task"] = .object(task)
            }
        }
    }
}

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

enum TaskDateCodec {
    static func encode(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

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
