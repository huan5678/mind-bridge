import XCTest
@testable import MindBridgeCore

final class ExportFormatTests: XCTestCase {
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// A task with everything, and the one it waits for.
    private func taskSheet() -> Sheet {
        let design = Topic(id: "design", title: "=設計, 初稿")
        var build = Topic(id: "build", title: "開發", labels: [Label(title: "a,b"), Label(title: "c]")])
        var info = TaskInfo(progress: 60, startDate: day(2026, 1, 5), dueDate: day(2026, 1, 9),
                            assignee: "@小林、阿哲",
                            dependencies: [TaskDependency(topicId: "design"),
                                           TaskDependency(topicId: "root", type: .startToStart),
                                           TaskDependency(topicId: "gone")],
                            isMilestone: true)
        info.priority = 5
        build.taskInfo = info
        return Sheet(title: "表", rootTopic: Topic(id: "root", title: "根", children: [design, build]))
    }

    private func texts(_ topic: Topic) -> [String] {
        [topic.title, topic.note?.plainText ?? "-", topic.href ?? "-"] + topic.children.flatMap(texts)
    }

    // MARK: Markdown

    func testMarkdownKeepsTitlesLinksAndNotes() {
        let titles = ["# 井號", "- 減號", "+ 加號", "1. 編號", "> 引用", "a [標籤: x]", "[ ] 待辦", "[x](y)",
                      "兩行\n標題", "**粗** _斜_ `碼` ~~刪~~ a_b_c", "C#", "井 #", "<b>標籤</b> <主題> a < b",
                      "&amp; A&B &#44;", "C:\\路徑\\*", "| 表 | 格 |", "😀 👨‍👩‍👧", "---", "見 https://a.b/c_d 說明"]
        var topics = titles.map { Topic(title: $0) }
        topics[0].href = "https://example.com/路徑_(一)?a=1&b=*"
        topics[1].href = "mailto:a@b.tw"
        topics[2].note = Note(plainText: "第一段\n\n- [項目](x) **不是粗體**\n    縮排 C:\\a")
        topics[3].children = [Topic(title: "子", children: [Topic(title: "孫")]), Topic(title: "子二")]
        let root = Topic(title: "C#", children: topics, note: Note(plainText: "根備註"))
        let back = Importer.markdown(Exporter.markdown(sheet: Sheet(title: "s", rootTopic: root))).rootTopic
        XCTAssertEqual(texts(back), texts(root))
        XCTAssertTrue(back.children.allSatisfy { $0.labels.isEmpty && $0.taskInfo.isEmpty })
    }

    func testMarkdownTopicLinksFollowTheirTarget() throws {
        let target = Topic(id: "目標 1", title: "目標")
        let sheet = Sheet(title: "s", rootTopic: Topic(title: "根", children: [
            Topic(title: "來源", href: "xmind:#目標 1"), target, Topic(title: "失聯", href: "xmind:#gone"),
            Topic(title: "附件", href: "xap:resources/a.pdf"),
        ]))
        let markdown = Exporter.markdown(sheet: sheet)
        XCTAssertTrue(markdown.contains("- [來源](#---1)\n- <a id=\"---1\"></a>目標\n- 失聯\n- 附件\n"), markdown)
        let children = Importer.markdown(markdown).rootTopic.children
        XCTAssertEqual(children.map(\.title), ["來源", "目標", "失聯", "附件"])
        XCTAssertEqual(children.map { $0.topicLink?.targetTopicId }, [children[1].id, nil, nil, nil])
    }

    func testMarkdownTasks() throws {
        var sheet = taskSheet()
        sheet.rootTopic.children[0].taskInfo = TaskInfo(progress: 100)
        let markdown = Exporter.markdown(sheet: sheet)
        XCTAssertTrue(markdown.contains("- [x] =設計, 初稿\n"), markdown)
        XCTAssertTrue(markdown.contains("- [ ] 開發 [標籤: a&#44;b, c\\]] [任務: 優先級 5, 進度 60%, 開始 2026-01-05, "
            + "截止 2026-01-09, 負責人 @小林、阿哲, 里程碑, 前置任務 =設計&#44; 初稿, 前置任務 根（開始到開始）]"), markdown)
        let back = Importer.markdown(markdown).rootTopic.children[1]
        XCTAssertEqual(back.title, "開發")
        XCTAssertEqual(back.labels.map(\.title), ["a,b", "c]"])
        var expected = sheet.rootTopic.children[1].taskInfo
        expected.dependencies = []
        XCTAssertEqual(back.taskInfo, expected)
    }

    func testMarkdownFromElsewhere() {
        let root = Importer.markdown("""
        \u{FEFF}# **專案** `X` ##\r
        見 [文件](https://a.b/c) 與 https://d.e
        - 甲 [官網](https://a.b "標題") 和 [另一個](https://c.d)
            - 四格縮排
            - 同一層
        * * *
        ## 比較

        | 方案 | 價格 | 說明 |
        |:-----|-----:|------|
        | **A** | 10 | 見 [價目](https://p.q) |
        | B |  | 一\\|二 |

        ## [跳到比較](#比較)
        """.replacingOccurrences(of: "\n", with: "\r\n")).rootTopic
        XCTAssertEqual(root.title, "專案 X")
        XCTAssertEqual(root.note?.plainText, "見 文件（https://a.b/c） 與 https://d.e")
        XCTAssertEqual(root.children.map(\.title), ["甲 官網 和 另一個", "比較", "跳到比較"])
        XCTAssertEqual(root.children[0].href, "https://a.b")
        XCTAssertEqual(root.children[0].children.map(\.title), ["四格縮排", "同一層"])
        let rows = root.children[1].children
        XCTAssertEqual(rows.map(\.title), ["A", "B"])
        XCTAssertEqual(rows.map { $0.children.map(\.title) }, [["價格：10", "說明：見 價目"], ["說明：一|二"]])
        XCTAssertEqual(rows[0].children[1].href, "https://p.q")
        XCTAssertNil(root.children[2].href)
    }

    // MARK: Other formats

    func testPlainTextIsIndentedWithTabs() throws {
        let text = Exporter.plainTextOutline(sheet: Sheet(rootTopic: Topic(title: "根", children: [
            Topic(title: "甲", children: [Topic(title: "甲\n一")]), Topic(title: "乙")])))
        XCTAssertEqual(text, "根\n\t甲\n\t\t甲 一\n\t乙\n")
    }

    func testXMLHasNoForbiddenCharacters() throws {
        let bad = "壞\u{0}字\u{B}\u{1F}\u{FFFE}\u{FFFF} <&>\"'\r\n\t😀\u{2028}"
        XCTAssertEqual(xmlEscaped(bad), "壞字 &lt;&amp;&gt;&quot;&apos;&#13;&#10;&#9;😀\u{2028}")
        var root = Topic(title: bad, children: [Topic(title: bad, labels: [Label(title: bad)],
                                                      note: Note(plainText: bad), href: "https://a.b/\u{1}")])
        root.style = TopicStyle(properties: ["fo:font-family": .string(bad)])
        let sheet = Sheet(title: bad, rootTopic: root)
        for xml in [Exporter.opml(sheet: sheet)] {
            let parser = XMLParser(data: Data(xml.utf8))
            XCTAssertTrue(parser.parse(), "\(String(describing: parser.parserError))")
        }
    }

    func testCalendarPriorityIsTheTopics() {
        for priority in 1...9 {
            var task = Topic(title: "t")
            var info = TaskInfo(dueDate: day(2026, 1, 1))
            info.priority = priority
            task.taskInfo = info
            XCTAssertTrue(Exporter.tasksICS(sheet: Sheet(rootTopic: task)).contains("\r\nPRIORITY:\(priority)\r\n"))
        }
    }

    func testTablesHaveAssigneeMilestoneAndPredecessors() throws {
        let sheet = taskSheet()
        XCTAssertTrue(Exporter.tasksCSV(sheet: sheet).contains(
            "\r\n開發,根,5,60%,2026-01-05,2026-01-09,'@小林、阿哲,是,\"'=設計, 初稿、根（開始到開始）\",\"a,b、c]\",,\r\n"))
        func part(_ name: String, of package: Data) throws -> String {
            String(decoding: try XCTUnwrap(PureSwiftZip().readEntry(named: name, from: package)), as: UTF8.self)
        }
        XCTAssertTrue(try part("word/document.xml", of: Exporter.docx(sheet: sheet)).contains(
            "截止：2026-01-09　負責人：@小林、阿哲　里程碑　前置任務：=設計, 初稿、根（開始到開始）"))
        let cells = try part("xl/worksheets/sheet1.xml", of: Exporter.xlsx(workbook: Workbook(sheets: [sheet])))
        // Two title columns (A, B), then the details from C.
        for (cell, value) in [("I1", "負責人"), ("J1", "里程碑"), ("K1", "前置任務"), ("L1", "備註"), ("M1", "連結"),
                              ("I4", "@小林、阿哲"), ("J4", "是"), ("K4", "=設計, 初稿、根（開始到開始）")] {
            XCTAssertNotNil(cells.range(of: "<c r=\"\(cell)\" s=\"\\d\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(value)<",
                                        options: .regularExpression), cell)
        }
    }
}
