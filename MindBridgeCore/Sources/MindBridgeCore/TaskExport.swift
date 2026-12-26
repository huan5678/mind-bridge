import Foundation

/// Task-list exporters: a spreadsheet-friendly CSV and an iCalendar file.
///
/// Dates are exported as calendar days in the user's current time zone,
/// matching the date-only pickers that produce them.
extension Exporter {

    // MARK: CSV

    /// Every topic carrying task fields, one row each. UTF-8 with BOM and
    /// CRLF line ends so Excel opens Chinese text correctly; cells that a
    /// spreadsheet would run as a formula are prefixed with `'`.
    public static func tasksCSV(sheet: Sheet) -> String {
        var rows = [["主題", "所屬路徑", "優先級", "進度", "開始日期",
                     "截止日期", "負責人", "里程碑", "前置任務", "標籤", "備註", "連結"]]
        var titles: [String: String] = [:]
        sheet.rootTopic.walk { titles[$0.id] = OfficeXML.singleLine(OfficeXML.title(of: $0)) }
        for item in taskItems(in: sheet) {
            let topic = item.topic
            let info = topic.taskInfo
            rows.append([
                topic.title,
                item.path.joined(separator: " > "),
                info.priority.map(String.init) ?? "",
                info.progress.map { "\($0)%" } ?? "",
                info.startDate.map { CalendarDay($0).iso } ?? "",
                info.dueDate.map { CalendarDay($0).iso } ?? "",
                info.assignee ?? "",
                info.isMilestone ? "是" : "",
                predecessors(of: topic, titles: titles).joined(separator: "、"),
                topic.labels.map(\.title).joined(separator: "、"),
                topic.note?.plainText ?? "",
                topic.topicLink == nil ? topic.href ?? "" : "",
            ])
        }
        return "\u{FEFF}" + rows
            .map { $0.map(csvCell).joined(separator: ",") + "\r\n" }
            .joined()
    }

    private static func csvCell(_ raw: String) -> String {
        var text = OfficeXML.clean(raw)
        // Full-width variants are evaluated by some East Asian Excel builds.
        if let first = text.unicodeScalars.first, "=+-@\t＝＋－＠".unicodeScalars.contains(first) {
            text = "'" + text
        }
        guard text.unicodeScalars.contains(where: { ",\"\n".unicodeScalars.contains($0) }) else {
            return text
        }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: iCalendar

    /// RFC 5545 calendar with one all-day event per task that has a start
    /// or due date (`DTEND` is exclusive, so it is the day after the due
    /// date). Tasks without dates are skipped; when none has a date the
    /// calendar contains no events, which some apps refuse to import.
    public static func tasksICS(sheet: Sheet, now: Date = Date()) -> String {
        let title = sheet.title.isEmpty ? sheet.rootTopic.title : sheet.title
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//MindBridge//MindBridge//ZH-TW",
            "CALSCALE:GREGORIAN",
            "X-WR-CALNAME:\(icsText(title))",
        ]
        let stamp = icsTimestamp(now)
        for item in taskItems(in: sheet) {
            let info = item.topic.taskInfo
            let days = [info.startDate, info.dueDate].compactMap { $0.map { CalendarDay($0) } }
            guard let first = days.min(), let last = days.max() else { continue }

            var details: [String] = []
            if let progress = info.progress { details.append("進度：\(progress)%") }
            if let priority = info.priority { details.append("優先級：\(priority)") }
            if !item.path.isEmpty {
                details.append("所屬：" + item.path.joined(separator: " > "))
            }
            if let note = item.topic.note?.plainText, !note.isEmpty {
                details.append("備註：" + note)
            }

            lines.append("BEGIN:VEVENT")
            lines.append("UID:\(icsIdentifier(item.topic.id))@mindbridge")
            lines.append("DTSTAMP:\(stamp)")
            lines.append("DTSTART;VALUE=DATE:\(first.compact)")
            lines.append("DTEND;VALUE=DATE:\(last.adding(days: 1).compact)")
            lines.append("SUMMARY:\(icsText(item.topic.title))")
            if !details.isEmpty {
                lines.append("DESCRIPTION:\(icsText(details.joined(separator: "\n")))")
            }
            if let priority = info.priority {
                // Both count from 1, the highest, to 9.
                lines.append("PRIORITY:\(priority)")
            }
            if !item.topic.labels.isEmpty {
                lines.append("CATEGORIES:" + item.topic.labels
                    .map { icsText($0.title) }.joined(separator: ","))
            }
            if let url = item.topic.href.flatMap(OfficeXML.linkTarget) {
                lines.append("URL:\(url)")
            }
            // All-day tasks should not mark the person as busy.
            lines.append("TRANSP:TRANSPARENT")
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.map { icsFolded($0) + "\r\n" }.joined()
    }

    private static func icsText(_ text: String) -> String {
        OfficeXML.clean(text)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static func icsIdentifier(_ id: String) -> String {
        let safe = id.unicodeScalars.filter {
            $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil
                           || $0 == "-" || $0 == "_" || $0 == ".")
        }
        return safe.isEmpty ? Topic.makeId() : String(String.UnicodeScalarView(safe))
    }

    private static func icsTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    /// Lines longer than 75 octets continue on the next line after one
    /// space; the split never lands inside a UTF-8 sequence.
    private static func icsFolded(_ line: String) -> String {
        guard line.utf8.count > 75 else { return line }
        var out = ""
        var octets = 0
        for scalar in line.unicodeScalars {
            let length = String(scalar).utf8.count
            if octets + length > 75 {
                out += "\r\n "
                octets = 1
            }
            out.unicodeScalars.append(scalar)
            octets += length
        }
        return out
    }

    // MARK: Shared

    /// The tasks a task waits for, by title. The kind of dependency is
    /// named unless it is the usual "starts when the other is finished".
    static func predecessors(of topic: Topic, titles: [String: String]) -> [String] {
        topic.taskInfo.dependencies.compactMap { dependency in
            guard let title = titles[dependency.topicId] else { return nil }
            switch dependency.type {
            case .finishToStart: return title
            case .startToStart: return title + "（開始到開始）"
            case .finishToFinish: return title + "（完成到完成）"
            case .startToFinish: return title + "（開始到完成）"
            }
        }
    }

    private static func taskItems(in sheet: Sheet) -> [(topic: Topic, path: [String])] {
        var items: [(topic: Topic, path: [String])] = []
        func visit(_ topic: Topic, path: [String]) {
            if !topic.taskInfo.isEmpty { items.append((topic, path)) }
            let childPath = path + [topic.title.replacingOccurrences(of: "\n", with: " ")]
            topic.children.forEach { visit($0, path: childPath) }
            // Free topics are not part of the branch they are stored under.
            topic.detachedChildren.forEach { visit($0, path: []) }
        }
        visit(sheet.rootTopic, path: [])
        return items
    }
}

/// A Gregorian calendar day in the user's time zone.
struct CalendarDay: Comparable {
    /// Days since 1970-01-01.
    let ordinal: Int

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    init(ordinal: Int) { self.ordinal = ordinal }

    init(_ date: Date) {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        let day = local.dateComponents([.era, .year, .month, .day], from: date)
        let midnight = Self.utcCalendar.date(from: day) ?? date
        ordinal = Int((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    func adding(days: Int) -> CalendarDay { CalendarDay(ordinal: ordinal + days) }

    var iso: String { formatted("%04d-%02d-%02d") }
    var compact: String { formatted("%04d%02d%02d") }

    private func formatted(_ format: String) -> String {
        let date = Date(timeIntervalSince1970: Double(ordinal) * 86_400)
        let day = Self.utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: format, day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool { lhs.ordinal < rhs.ordinal }
}
