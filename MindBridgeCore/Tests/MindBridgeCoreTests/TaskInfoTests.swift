import XCTest
@testable import MindBridgeCore

/// Day number of a civil date, whatever the time zone of the machine.
private func day(_ year: Int, _ month: Int, _ day: Int) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!
    return TaskCalendar(timeZone: calendar.timeZone).day(of: date)
}

private func task(_ id: String, _ start: Int, _ due: Int, progress: Int? = nil,
                  after dependencies: [TaskDependency] = [],
                  children: [Topic] = []) -> Topic {
    var info = TaskInfo(progress: progress, dependencies: dependencies)
    info.setSpan(TaskSpan(start: start, due: due))
    var topic = Topic(id: id, title: id, children: children)
    topic.taskInfo = info
    return topic
}

private func sheet(_ children: [Topic]) -> Sheet {
    Sheet(title: "S", rootTopic: Topic(id: "root", title: "root", children: children))
}

final class TaskExtensionTests: XCTestCase {
    private let xmindContent = """
        {"priority":2,"start":1801440000000,"due":1801526399999,\
        "duration":86400000,"progress":0.4,"creator":"_xmind_x",\
        "dependencies":[{"type":"FS","id":"a","lag":5},{"type":"SS","id":"b"}],\
        "status":"todo","assignees":["小明","小華"],"future":{"k":1}}
        """

    private func xmindTopic() throws -> Topic {
        let extensions = try JSONCodec.parse(Data("""
            [{"provider":"org.xmind.ui.other","content":[1]},\
            {"provider":"org.xmind.ui.task","content":\(xmindContent),"resourceRefs":[]}]
            """.utf8))
        return Topic(title: "t", rawFields: ["extensions": extensions])
    }

    private func content(_ topic: Topic, _ provider: String = "org.xmind.ui.task")
        -> JSONValue? {
        topic.rawFields["extensions"]?.arrayValue?
            .first { $0["provider"]?.stringValue == provider }?["content"]
    }

    func testReadsXmindTask() throws {
        let info = try xmindTopic().taskInfo
        XCTAssertEqual(info.priority, 2)
        XCTAssertEqual(info.progress, 40)
        XCTAssertEqual(info.startDate, Date(timeIntervalSince1970: 1_801_440_000))
        XCTAssertEqual(info.assignee, "小明、小華")
        XCTAssertEqual(info.status, .todo)
        XCTAssertEqual(info.dependencies, [
            TaskDependency(topicId: "a", type: .finishToStart),
            TaskDependency(topicId: "b", type: .startToStart),
        ])
        XCTAssertEqual(info.durationInDays(), 1)
    }

    func testEditingKeepsEverythingElseInTheExtension() throws {
        var topic = try xmindTopic()
        topic.taskInfo.progress = 65
        let expected = xmindContent.replacingOccurrences(of: "0.4", with: "0.65")
        XCTAssertEqual(content(topic), try JSONCodec.parse(Data(expected.utf8)))
        XCTAssertEqual(topic.rawFields["extensions"]?.arrayValue?.count, 2)
        XCTAssertEqual(topic.rawFields["extensions"]?.arrayValue?[1]["resourceRefs"],
                       .array([]))
        // Xmind draws this task's icons itself.
        XCTAssertTrue(topic.markers.isEmpty)

        topic.taskInfo.dependencies.removeLast()
        XCTAssertEqual(content(topic)?["dependencies"]?.arrayValue?.count, 1)
        XCTAssertEqual(content(topic)?["dependencies"]?.arrayValue?[0]["lag"], .number(5))
    }

    func testClearingRemovesOnlyTheTask() throws {
        var topic = try xmindTopic()
        topic.taskInfo = TaskInfo()
        XCTAssertTrue(topic.taskInfo.isEmpty)
        XCTAssertNil(content(topic))
        XCTAssertNotNil(content(topic, "org.xmind.ui.other"))
    }

    func testWritesWholeDaysTheWayXmindDoes() {
        var topic = Topic(title: "t")
        let now = Date(timeIntervalSince1970: 1_767_239_321) // some time of day
        topic.taskInfo = TaskInfo(progress: 25, startDate: now, dueDate: now,
                                  assignee: "小明", isMilestone: true)
        let calendar = TaskCalendar()
        let today = calendar.day(of: now)
        let start = calendar.startDate(of: today).timeIntervalSince1970 * 1000
        XCTAssertEqual(content(topic)?["start"], .number(start))
        XCTAssertEqual(content(topic)?["due"], .number(
            calendar.startDate(of: today + 1).timeIntervalSince1970 * 1000 - 1))
        XCTAssertEqual(content(topic)?["duration"], .number(86_400_000))
        XCTAssertEqual(content(topic)?["progress"], .number(0.25))
        XCTAssertEqual(content(topic)?["assignees"], .array([.string("小明")]))
        XCTAssertNil(content(topic)?["milestone"])
        XCTAssertTrue(topic.taskInfo.isMilestone)
        XCTAssertEqual(topic.taskInfo.span(), TaskSpan(start: today, due: today))
    }

    func testMigratesLegacyDictionary() {
        var topic = Topic(title: "t", rawFields: ["task": .object([
            "priority": .number(1), "progress": .number(63),
            "startDate": .string("2026-01-01T00:00:00Z"),
            "dueDate": .string("2026-01-08"),
        ])])
        let read = topic.taskInfo
        XCTAssertEqual(read.priority, 1)
        XCTAssertEqual(read.progress, 63)
        XCTAssertEqual(read.dueDate, Date(timeIntervalSince1970: 1_767_830_400))
        topic.taskInfo = read
        XCTAssertNil(topic.rawFields["task"])
        XCTAssertEqual(topic.taskInfo, read)
        XCTAssertEqual(content(topic)?["priority"], .number(1))
        XCTAssertEqual(content(topic)?["progress"], .number(0.63))
    }

    func testTolerantDecoding() {
        func info(_ json: String) throws -> TaskInfo {
            Topic(title: "t", rawFields: ["extensions": .array([.object([
                "provider": .string("org.xmind.ui.task"),
                "content": try JSONCodec.parse(Data(json.utf8)),
            ])])]).taskInfo
        }
        XCTAssertEqual(try info(#"{"progress":1}"#).progress, 100)
        XCTAssertEqual(try info(#"{"progress":40}"#).progress, 40)
        XCTAssertEqual(try info(#"{"priority":7}"#).priority, 7)
        XCTAssertEqual(try info(#"{"priority":1e300,"start":1e300}"#), TaskInfo())
        XCTAssertEqual(try info(#"{"assignees":[{"id":"x","name":"小明"}]}"#).assignee, "小明")
        XCTAssertEqual(try info(#"{"dependencies":[{"id":"x","type":"??"},{}]}"#)
            .dependencies, [TaskDependency(topicId: "x")])
        XCTAssertEqual(try info(#"{"status":"done"}"#).effectiveProgress, 100)
        XCTAssertNil(try info(#"{"status":"done"}"#).progress)
        XCTAssertTrue(try info(#"{"creator":"_xmind_x"}"#).isEmpty)
    }

    func testLowerPrioritiesRoundTrip() {
        var topic = Topic(title: "t")
        topic.taskInfo.priority = 6
        XCTAssertEqual(topic.taskInfo.priority, 6)
        XCTAssertEqual(topic.markers.map(\.markerId), ["priority-6"])
    }

    func testDaysWrittenInAnotherTimeZoneKeepTheirLength() {
        // 2027-02-01 … 2027-02-02 as whole UTC days, read in Taipei.
        let info = TaskInfo(startDate: Date(timeIntervalSince1970: 1_801_440_000),
                            dueDate: Date(timeIntervalSince1970: 1_801_612_799.999))
        let taipei = TaskCalendar(timeZone: TimeZone(identifier: "Asia/Taipei")!)
        XCTAssertEqual(info.span(in: taipei),
                       TaskSpan(start: day(2027, 2, 1), due: day(2027, 2, 2)))
    }
}

final class TaskCalendarTests: XCTestCase {
    private let friday = day(2026, 1, 2)
    private let working = TaskCalendar(skipsWeekends: true)

    func testDayNumbersSurviveClockChanges() {
        let newYork = TaskCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
        for number in day(2026, 1, 1)...day(2026, 12, 31) {
            XCTAssertEqual(newYork.day(of: newYork.startDate(of: number)), number)
            XCTAssertEqual(newYork.day(of: newYork.endDate(of: number)), number)
        }
    }

    func testWeekdays() {
        XCTAssertEqual(TaskCalendar.weekday(of: friday), 4)
        XCTAssertFalse(TaskCalendar.isWeekend(friday))
        XCTAssertTrue(TaskCalendar.isWeekend(friday + 1))
        XCTAssertEqual(TaskCalendar.weekday(of: -4), 6) // 1969-12-28, a Sunday
    }

    func testWorkingLength() {
        XCTAssertEqual(working.length(of: TaskSpan(start: friday, due: friday + 3)), 2)
        XCTAssertEqual(working.length(of: TaskSpan(start: friday + 1, due: friday + 2)), 1)
        XCTAssertEqual(TaskCalendar().length(of: TaskSpan(start: friday, due: friday + 3)), 4)
        for length in 1...23 {
            for start in friday...(friday + 6) {
                let forward = working.span(from: start, length: length)
                XCTAssertEqual(working.length(of: forward), length)
                XCTAssertFalse(TaskCalendar.isWeekend(forward.start))
                XCTAssertFalse(TaskCalendar.isWeekend(forward.due))
                XCTAssertEqual(working.span(until: forward.due, length: length), forward)
            }
        }
    }

    func testDurationHelper() {
        var info = TaskInfo()
        XCTAssertNil(info.durationInDays())
        info.setSpan(TaskSpan(start: friday, due: friday + 9))
        XCTAssertEqual(info.durationInDays(), 10)
        XCTAssertEqual(info.durationInDays(skipWeekends: true), 6)
    }
}

final class TaskScheduleTests: XCTestCase {
    private let monday = day(2026, 1, 5)

    func testRollUp() {
        let schedule = TaskSchedule(sheet: sheet([
            Topic(id: "p", title: "p", children: [
                task("a", monday, monday + 2, progress: 100),
                task("b", monday + 5, monday + 5, progress: 20),
                Topic(id: "undated", title: "u"),
            ]),
            task("own", monday + 9, monday + 9, progress: 50),
        ]))
        XCTAssertEqual(schedule.span(of: "p"), TaskSpan(start: monday, due: monday + 5))
        XCTAssertEqual(schedule.progress(of: "p"), 80)
        XCTAssertTrue(schedule.isSummary("p"))
        XCTAssertFalse(schedule.isSummary("own"))
        XCTAssertEqual(schedule.progress(of: "own"), 50)
        XCTAssertNil(schedule.span(of: "undated"))
        XCTAssertEqual(schedule.bounds, TaskSpan(start: monday, due: monday + 9))
        XCTAssertTrue(schedule.changes.isEmpty)

        var edited = schedule
        edited.setProgress(100, of: "b")
        edited.setProgress(0, of: "p") // computed, so ignored
        XCTAssertEqual(edited.progress(of: "p"), 100)
        XCTAssertEqual(Set(edited.changes.keys), ["b"])
    }

    func testMovingPushesSuccessorsOnlyWhenNeeded() {
        var schedule = TaskSchedule(sheet: sheet([
            task("a", monday, monday + 1),
            task("b", monday + 2, monday + 4, after: [.init(topicId: "a")]),
            task("c", monday + 9, monday + 9, after: [.init(topicId: "b")]),
            task("free", monday, monday),
        ]))
        schedule.move("a", byDays: 3)
        XCTAssertEqual(schedule.span(of: "a"), TaskSpan(start: monday + 3, due: monday + 4))
        XCTAssertEqual(schedule.span(of: "b"), TaskSpan(start: monday + 5, due: monday + 7))
        XCTAssertEqual(schedule.span(of: "c"), TaskSpan(start: monday + 9, due: monday + 9))
        XCTAssertEqual(Set(schedule.changes.keys), ["a", "b"])
        schedule.setDue(monday + 10, of: "a")
        XCTAssertEqual(schedule.span(of: "c"), TaskSpan(start: monday + 14, due: monday + 14))
    }

    func testEveryDependencyType() {
        func successor(_ type: TaskDependencyType) -> TaskSpan? {
            var schedule = TaskSchedule(sheet: sheet([
                task("a", monday, monday + 3),
                task("b", monday, monday + 1, after: [.init(topicId: "a", type: type)]),
            ]))
            schedule.move("a", byDays: 10)
            XCTAssertTrue(schedule.isSatisfied(.init(topicId: "a", type: type), by: "b"))
            return schedule.span(of: "b")
        }
        XCTAssertEqual(successor(.finishToStart), TaskSpan(start: monday + 14, due: monday + 15))
        XCTAssertEqual(successor(.startToStart), TaskSpan(start: monday + 10, due: monday + 11))
        XCTAssertEqual(successor(.finishToFinish), TaskSpan(start: monday + 12, due: monday + 13))
        XCTAssertEqual(successor(.startToFinish), TaskSpan(start: monday + 9, due: monday + 10))
    }

    func testSkippingWeekends() {
        var schedule = TaskSchedule(sheet: sheet([
            task("a", monday, monday + 3), // Mon–Thu
            task("b", monday + 4, monday + 4, after: [.init(topicId: "a")]),
        ]), calendar: TaskCalendar(skipsWeekends: true))
        schedule.move("a", byDays: 1) // Tue–Fri
        XCTAssertEqual(schedule.span(of: "a"), TaskSpan(start: monday + 1, due: monday + 4))
        XCTAssertEqual(schedule.span(of: "b"), TaskSpan(start: monday + 7, due: monday + 7))
        schedule.move("a", byDays: 2) // Thu–Tue
        XCTAssertEqual(schedule.span(of: "a"), TaskSpan(start: monday + 3, due: monday + 8))
        schedule.setDue(monday + 6, of: "a") // dropped on a Sunday
        XCTAssertEqual(schedule.span(of: "a")?.due, monday + 4)
    }

    func testSummariesMoveAndPushAsAWhole() {
        var schedule = TaskSchedule(sheet: sheet([
            Topic(id: "p", title: "p", children: [
                task("a", monday, monday), task("b", monday + 1, monday + 2),
            ]),
            task("q", monday, monday, after: [.init(topicId: "p")], children: [
                task("c", monday + 3, monday + 3), task("d", monday + 5, monday + 5),
            ]),
        ]))
        schedule.move("p", byDays: 2)
        XCTAssertEqual(schedule.span(of: "p"), TaskSpan(start: monday + 2, due: monday + 4))
        XCTAssertEqual(schedule.span(of: "c")?.start, monday + 5)
        XCTAssertEqual(schedule.span(of: "d")?.start, monday + 7)
        // Moving one child extends the summary, which pushes the other.
        schedule.setDue(monday + 9, of: "b")
        XCTAssertEqual(schedule.span(of: "q"), TaskSpan(start: monday + 10, due: monday + 12))
    }

    func testCycles() {
        // A file may already contain one; moving must still terminate.
        var schedule = TaskSchedule(sheet: sheet([
            task("a", monday, monday, after: [.init(topicId: "c")]),
            task("b", monday + 1, monday + 1, after: [.init(topicId: "a")]),
            task("c", monday + 2, monday + 2, after: [.init(topicId: "b")]),
        ]))
        schedule.move("a", byDays: 5)
        XCTAssertEqual(schedule.span(of: "a")?.start, monday + 5)
        XCTAssertEqual(schedule.span(of: "b")?.start, monday + 6)
        XCTAssertEqual(schedule.span(of: "c")?.start, monday + 7)

        let tree = TaskSchedule(sheet: sheet([
            Topic(id: "p", title: "p", children: [
                task("a", monday, monday), task("b", monday, monday),
            ]),
            task("c", monday, monday, after: [.init(topicId: "p")]),
        ]))
        XCTAssertTrue(tree.canLink(from: "a", to: "b"))
        XCTAssertFalse(tree.canLink(from: "a", to: "a"))
        XCTAssertFalse(tree.canLink(from: "p", to: "a"))
        XCTAssertFalse(tree.canLink(from: "p", to: "c")) // already there
        XCTAssertFalse(tree.canLink(from: "c", to: "p"))
        XCTAssertFalse(tree.canLink(from: "c", to: "a")) // through the summary
        XCTAssertFalse(tree.canLink(from: "a", to: "missing"))
    }

    func testLinkingAndApplying() throws {
        var target = sheet([
            task("a", monday, monday + 2, progress: 10),
            task("b", monday, monday),
            Topic(id: "c", title: "c"),
        ])
        var schedule = TaskSchedule(sheet: target)
        XCTAssertTrue(schedule.link(from: "a", to: "b"))
        XCTAssertFalse(schedule.link(from: "b", to: "a"))
        XCTAssertTrue(schedule.link(from: "b", to: "c")) // no dates yet
        schedule.setSpan(TaskSpan(start: monday + 8, due: monday + 8), of: "c")
        target.apply(schedule)

        let data = try XMindWriter().write(Workbook(sheets: [target]))
        let read = try XMindParser().parse(data: data).sheets[0]
        let result = TaskSchedule(sheet: read)
        XCTAssertEqual(result.span(of: "b"), TaskSpan(start: monday + 3, due: monday + 3))
        XCTAssertEqual(result.span(of: "c")?.start, monday + 8)
        XCTAssertEqual(result.info(of: "b")?.dependencies, [.init(topicId: "a")])
        XCTAssertEqual(result.info(of: "a")?.progress, 10)

        var edit = result
        edit.setLinkType(.startToStart, from: "a", to: "b")
        edit.unlink(from: "b", to: "c")
        XCTAssertEqual(edit.info(of: "b")?.dependencies.first?.type, .startToStart)
        XCTAssertEqual(edit.span(of: "b"), result.span(of: "b"))
        XCTAssertEqual(edit.info(of: "c")?.dependencies, [])
    }

    func testLongChainIsFast() {
        var topics = [task("0", monday, monday)]
        for index in 1..<800 {
            topics.append(task("\(index)", monday + index, monday + index,
                               after: [.init(topicId: "\(index - 1)")]))
        }
        var schedule = TaskSchedule(sheet: sheet(topics.reversed()))
        let start = Date()
        schedule.move("0", byDays: 1)
        XCTAssertEqual(schedule.span(of: "799")?.start, monday + 800)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
}
