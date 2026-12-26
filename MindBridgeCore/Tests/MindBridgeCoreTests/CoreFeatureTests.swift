import XCTest
@testable import MindBridgeCore

final class ExportImportTests: XCTestCase {
    private func sampleSheet() -> Sheet {
        var alpha = Topic(title: "Alpha", children: [Topic(title: "Alpha-1")],
                          labels: [Label(title: "重要"), Label(title: "Q1")],
                          note: Note(plainText: "備註第一行\n第二行"))
        alpha.href = "https://example.com/a?x=1&y=2"
        var collapsed = Topic(title: "收合分支", children: [Topic(title: "藏起來")])
        collapsed.collapsed = true
        var root = Topic(title: "中心 <主題>", children: [alpha, collapsed])
        root.detachedChildren = [Topic(title: "自由主題",
                                       children: [Topic(title: "自由子項")],
                                       position: TopicPosition(x: 10, y: 20))]
        return Sheet(title: "工作表", rootTopic: root)
    }

    func testMarkdownExportShape() {
        let markdown = Exporter.markdown(sheet: sampleSheet())
        XCTAssertTrue(markdown.hasPrefix("# 中心 <主題>\n"))
        XCTAssertTrue(markdown.contains("- [Alpha](https://example.com/a?x=1&y=2) [標籤: 重要, Q1]"))
        XCTAssertTrue(markdown.contains("  > 備註第一行"))
        XCTAssertTrue(markdown.contains("  - Alpha-1"))
        XCTAssertTrue(markdown.contains("## 自由主題"))
        XCTAssertTrue(markdown.contains("- 自由主題"))
    }

    func testMarkdownRoundtrip() {
        let sheet = sampleSheet()
        let imported = Importer.markdown(Exporter.markdown(sheet: sheet))
        XCTAssertEqual(imported.rootTopic.title, "中心 <主題>")
        let alpha = imported.rootTopic.children[0]
        XCTAssertEqual(alpha.title, "Alpha")
        XCTAssertEqual(alpha.labels.map(\.title), ["重要", "Q1"])
        XCTAssertEqual(alpha.note?.plainText, "備註第一行\n第二行")
        XCTAssertEqual(alpha.children.map(\.title), ["Alpha-1"])
        // Free topics come back under the 自由主題 heading branch.
        let freeHeading = imported.rootTopic.children.last
        XCTAssertEqual(freeHeading?.title, "自由主題")
        XCTAssertEqual(freeHeading?.children.first?.title, "自由主題")
        XCTAssertEqual(freeHeading?.children.first?.children.map(\.title),
                       ["自由子項"])
    }

    func testPlainTextOutline() {
        let outline = Exporter.plainTextOutline(sheet: sampleSheet())
        let lines = outline.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "中心 <主題>")
        XCTAssertTrue(lines.contains("\tAlpha"))
        XCTAssertTrue(lines.contains("\t\tAlpha-1"))
        XCTAssertTrue(lines.contains("自由主題"))
    }

    func testOPMLRoundtripWorkbook() throws {
        let sheet1 = sampleSheet()
        let sheet2 = Sheet(title: "第二張",
                           rootTopic: Topic(title: "根二",
                                            children: [Topic(title: "子")]))
        let workbook = Workbook(sheets: [sheet1, sheet2])
        let opml = Exporter.opml(workbook: workbook)
        XCTAssertTrue(opml.contains("mindbridgeSheet=\"true\""))
        XCTAssertTrue(opml.contains("&lt;主題&gt;"))
        XCTAssertTrue(opml.contains("url=\"https://example.com/a?x=1&amp;y=2\""))

        let imported = try Importer.opml(opml)
        XCTAssertEqual(imported.sheets.count, 2)
        XCTAssertEqual(imported.sheets.map(\.title), ["工作表", "第二張"])
        let root = imported.sheets[0].rootTopic
        XCTAssertEqual(root.title, "中心 <主題>")
        XCTAssertEqual(root.children[0].labels.map(\.title), ["重要", "Q1"])
        XCTAssertEqual(root.children[0].note?.plainText, "備註第一行\n第二行")
        XCTAssertEqual(root.children[0].href, "https://example.com/a?x=1&y=2")
        XCTAssertTrue(root.children[1].collapsed)
        XCTAssertEqual(root.detachedChildren.map(\.title), ["自由主題"])
        XCTAssertEqual(imported.sheets[1].rootTopic.children.map(\.title), ["子"])
    }

    func testMarkdownImportHeadingsListsCheckbox() {
        let sheet = Importer.markdown("""
        # 專案
        ## 規劃
        - [x] 寫規格
        - [ ] 排時程
          * 細項一
          1. 細項二
        ## 執行
        - 開發
        > 記得開會
        """)
        XCTAssertEqual(sheet.rootTopic.title, "專案")
        XCTAssertEqual(sheet.rootTopic.children.map(\.title), ["規劃", "執行"])
        let planning = sheet.rootTopic.children[0]
        XCTAssertEqual(planning.children.map(\.title), ["寫規格", "排時程"])
        XCTAssertEqual(planning.children[0].taskInfo.progress, 100)
        XCTAssertEqual(planning.children[1].taskInfo.progress, 0)
        XCTAssertEqual(planning.children[1].children.map(\.title),
                       ["細項一", "細項二"])
        XCTAssertEqual(sheet.rootTopic.children[1].children[0].note?.plainText,
                       "記得開會")
    }

    func testMarkdownImportTolerant() {
        // No heading, several top-level items, depth jump, stray text.
        let sheet = Importer.markdown("""
        - 甲
            - 跳級子項
        - 乙
        一段說明
        """, sheetTitle: "匯入測試")
        XCTAssertEqual(sheet.title, "匯入測試")
        XCTAssertEqual(sheet.rootTopic.title, "匯入測試")
        XCTAssertEqual(sheet.rootTopic.children.map(\.title), ["甲", "乙"])
        XCTAssertEqual(sheet.rootTopic.children[0].children.map(\.title),
                       ["跳級子項"])
        XCTAssertEqual(sheet.rootTopic.children[1].note?.plainText, "一段說明")
        // Empty input still yields a sheet.
        XCTAssertEqual(Importer.markdown("").rootTopic.title, "匯入文件")
    }

    func testOPMLImportThirdParty() throws {
        let single = try Importer.opml("""
        <?xml version="1.0"?>
        <opml version="2.0"><head><title>我的大綱</title></head>
        <body><outline text="根"><outline text="子" _note="備註"/></outline></body></opml>
        """)
        XCTAssertEqual(single.sheets.count, 1)
        XCTAssertEqual(single.sheets[0].title, "我的大綱")
        XCTAssertEqual(single.sheets[0].rootTopic.title, "根")
        XCTAssertEqual(single.sheets[0].rootTopic.children[0].note?.plainText, "備註")

        let multiple = try Importer.opml("""
        <opml version="2.0"><head><title>總覽</title></head><body>
        <outline text="甲"/><outline text="乙"/></body></opml>
        """)
        XCTAssertEqual(multiple.sheets[0].rootTopic.title, "總覽")
        XCTAssertEqual(multiple.sheets[0].rootTopic.children.map(\.title),
                       ["甲", "乙"])

        XCTAssertThrowsError(try Importer.opml("not xml at all <<<"))
        XCTAssertThrowsError(try Importer.opml(
            "<opml><head><title>x</title></head><body/></opml>"))
    }
}

final class ThemeFilterSearchTests: XCTestCase {
    private func sampleSheet() -> Sheet {
        var root = Topic(title: "中心", children: [
            Topic(title: "研發", children: [Topic(title: "前端")]),
            Topic(title: "業務", children: [Topic(title: "客戶")]),
            Topic(title: "財務"),
        ])
        root.detachedChildren = [Topic(title: "自由")]
        return Sheet(title: "S", rootTopic: root)
    }

    func testThemesColourTheMapWithoutTouchingTopics() {
        XCTAssertEqual(Set(Themes.all.map(\.id)).count, Themes.all.count)
        for theme in Themes.all {
            let applied = Themes.apply(theme: theme, to: sampleSheet())
            XCTAssertEqual(applied.rootTopic, sampleSheetTopics(applied))
            XCTAssertEqual(applied.themeBackgroundColor, theme.backgroundColor)
            let styles = SheetStyles(sheet: applied)
            let root = applied.rootTopic
            XCTAssertEqual(styles[root.id].fill, theme.centralColor.uppercased())
            XCTAssertEqual(styles[root.children[0].id].fill, theme.branchColors[0].uppercased())
            XCTAssertEqual(styles[root.children[1].id].fill, theme.branchColors[1].uppercased())
            // Deeper topics are unfilled but keep their branch's colour.
            let leaf = styles[root.children[0].children[0].id]
            XCTAssertNil(leaf.fill)
            XCTAssertEqual(leaf.branchColor, theme.branchColors[0])
            XCTAssertNotNil(leaf.textColor)
            // Free topics have a colour of their own.
            XCTAssertEqual(styles[root.detachedChildren[0].id].fill,
                           theme.branchColors.last?.uppercased())
        }
        XCTAssertEqual(Themes.theme(id: "ocean")?.name, "海洋")
        XCTAssertNil(Themes.theme(id: "nope"))
    }

    /// Themes must leave topics alone, so they compare equal to themselves
    /// without any style.
    private func sampleSheetTopics(_ sheet: Sheet) -> Topic {
        var root = sheet.rootTopic
        root.updateAll { $0.style = nil }
        return root
    }

    func testCustomPaletteAndStylePreservation() {
        var sheet = sampleSheet()
        sheet.rootTopic.children[0].style = TopicStyle(properties: [
            "fo:font-family": .string("PingFang TC"), "svg:fill": .string("#ABCDEF"),
        ])
        let custom = Themes.classic.withBranchColors(["#112233"])
        let applied = sheet.applying(theme: custom)
        let styles = SheetStyles(sheet: applied)
        XCTAssertEqual(styles[applied.rootTopic.children[0].id].fill, "#ABCDEF")
        XCTAssertEqual(styles[applied.rootTopic.children[0].id].fontFamily, "PingFang TC")
        XCTAssertEqual(styles[applied.rootTopic.children[1].id].fill, "#112233")
        let reset = custom.applied(to: sheet, resettingTopics: true)
        XCTAssertNil(reset.rootTopic.children[0].style?.fillColor)
        XCTAssertEqual(reset.rootTopic.children[0].style?.fontFamily, "PingFang TC")
        // Empty palette falls back to the central colour, no crash.
        let empty = sampleSheet().applying(theme: Themes.classic.withBranchColors([]))
        XCTAssertEqual(SheetStyles(sheet: empty)[empty.rootTopic.children[0].id].fill,
                       Themes.classic.centralColor)
    }

    func testFilterByLabelAndMarker() {
        var important = Topic(title: "重要事", labels: [Label(title: "Urgent")],
                              markers: [Marker(markerId: "flag-red")])
        important.children = [Topic(title: "子項")]
        let root = Topic(title: "中心", children: [
            Topic(title: "一般", children: [important]),
            Topic(title: "其他", labels: [Label(title: "urgent")]),
        ])
        let sheet = Sheet(title: "S", rootTopic: root)

        let byLabel = TopicFilter(labels: ["URGENT"]) // case-insensitive
        XCTAssertEqual(byLabel.matchingIds(in: sheet).count, 2)
        // Visible keeps ancestors of matches but not unmatched siblings.
        let visible = byLabel.visibleIds(in: sheet)
        XCTAssertTrue(visible.contains(root.id))
        XCTAssertTrue(visible.contains(root.children[0].id))
        XCTAssertTrue(visible.contains(important.id))
        XCTAssertFalse(visible.contains(important.children[0].id))
        XCTAssertTrue(byLabel.visibleIds(in: sheet, includeDescendants: true)
            .contains(important.children[0].id))

        let both = TopicFilter(labels: ["urgent"], markerIds: ["flag-red"],
                               matchAll: true)
        XCTAssertEqual(both.matchingIds(in: sheet), [important.id])
        let either = TopicFilter(labels: ["urgent"], markerIds: ["flag-red"])
        XCTAssertEqual(either.matchingIds(in: sheet).count, 2)
        XCTAssertEqual(TopicFilter().matchingIds(in: sheet).count, 5)
        XCTAssertEqual(root.path(to: important.children[0].id)?.map(\.id),
                       [root.id, root.children[0].id, important.id, important.children[0].id])
    }

    func testSearchTitleNoteLabelAndCollapsedAncestors() {
        var collapsed = Topic(title: "技術", children: [
            Topic(title: "SwiftUI 佈局", note: Note(plainText: "效能注意")),
        ])
        collapsed.collapsed = true
        let root = Topic(title: "產品", children: [
            collapsed,
            Topic(title: "行銷", labels: [Label(title: "swift")]),
        ])
        let sheet = Sheet(title: "S", rootTopic: root)
        let workbook = Workbook(sheets: [sheet])

        let hits = TopicSearch.search("swift", in: workbook)
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits[0].title, "SwiftUI 佈局")
        XCTAssertEqual(hits[0].path, ["產品", "技術", "SwiftUI 佈局"])
        XCTAssertEqual(hits[0].collapsedAncestorIds, [collapsed.id])
        XCTAssertEqual(hits[0].matchedFields, [.title])
        XCTAssertEqual(hits[1].matchedFields, [.label])
        XCTAssertEqual(hits[1].sheetId, sheet.id)

        let noteHits = TopicSearch.search("效能", in: sheet)
        XCTAssertEqual(noteHits.first?.matchedFields, [.note])
        XCTAssertTrue(TopicSearch.search("  ", in: sheet).isEmpty)
        XCTAssertTrue(TopicSearch.search("SWIFT", in: sheet,
                                         options: SearchOptions(caseSensitive: true))
            .isEmpty)
    }
}

final class TaskTemplateTests: XCTestCase {
    func testTaskInfoRoundtripMarkersAndRaw() {
        var topic = Topic(title: "任務",
                          markers: [Marker(markerId: "flag-red"),
                                    Marker(markerId: "priority-3")],
                          rawFields: ["task": .object(["assignee": .string("小明")]),
                                      "other": .number(7)])
        let start = Date(timeIntervalSince1970: 1_767_225_600)
        let due = Date(timeIntervalSince1970: 1_767_830_400)
        topic.taskInfo = TaskInfo(priority: 1, progress: 63,
                                  startDate: start, dueDate: due)
        let read = topic.taskInfo
        XCTAssertEqual(read.priority, 1)
        XCTAssertEqual(read.progress, 63) // exact, not the marker's 75
        XCTAssertEqual(read.startDate, start)
        XCTAssertEqual(read.dueDate, due)
        XCTAssertTrue(topic.markers.contains { $0.markerId == "priority-1" })
        XCTAssertTrue(topic.markers.contains { $0.markerId == "task-3quar" })
        XCTAssertTrue(topic.markers.contains { $0.markerId == "flag-red" })
        XCTAssertFalse(topic.markers.contains { $0.markerId == "priority-3" })
        // Unknown keys survive.
        XCTAssertEqual(topic.rawFields["task"]?["assignee"]?.stringValue, "小明")
        XCTAssertEqual(topic.rawFields["other"]?.numberValue, 7)

        topic.taskInfo = TaskInfo()
        XCTAssertTrue(topic.taskInfo.isEmpty)
        XCTAssertFalse(topic.markers.contains { $0.markerId.hasPrefix("priority-") })
        XCTAssertFalse(topic.markers.contains { $0.markerId.hasPrefix("task-") })
        XCTAssertTrue(topic.markers.contains { $0.markerId == "flag-red" })
        XCTAssertEqual(topic.rawFields["task"]?["assignee"]?.stringValue, "小明")
    }

    func testTaskInfoClampingAndMarkerOnlyDecode() {
        XCTAssertEqual(TaskInfo(priority: 9, progress: 250).priority, 3)
        XCTAssertEqual(TaskInfo(priority: 0, progress: -5).progress, 0)
        // XMind-authored file: markers only, no task dictionary.
        let topic = Topic(title: "舊任務", markers: [
            Marker(markerId: "priority-2"), Marker(markerId: "task-half"),
        ])
        XCTAssertEqual(topic.taskInfo.priority, 2)
        XCTAssertEqual(topic.taskInfo.progress, 50)
        XCTAssertNil(topic.taskInfo.dueDate)
    }

    func testTaskInfoSurvivesXMindWriteRead() throws {
        var task = Topic(title: "交付")
        task.taskInfo = TaskInfo(
            priority: 2, progress: 40,
            dueDate: Date(timeIntervalSince1970: 1_767_830_400))
        let workbook = Workbook(sheets: [
            Sheet(title: "S", rootTopic: Topic(title: "根", children: [task])),
        ])
        let data = try XMindWriter().write(workbook)
        let parsed = try XMindParser().parse(data: data)
        let read = parsed.sheets[0].rootTopic.children[0].taskInfo
        XCTAssertEqual(read.priority, 2)
        XCTAssertEqual(read.progress, 40)
        XCTAssertEqual(read.dueDate, Date(timeIntervalSince1970: 1_767_830_400))
        XCTAssertEqual(parsed.sheets[0].allTasks().map(\.title), ["交付"])
    }

    func testTemplates() {
        XCTAssertEqual(Set(MapTemplate.all.map(\.id)).count, MapTemplate.all.count)
        for template in MapTemplate.all {
            XCTAssertTrue(MapTemplate.categories.contains(template.category), template.name)
            let sheet = template.makeSheet()
            XCTAssertEqual(sheet.rootTopic.structure, template.structure, template.name)
            XCTAssertGreaterThan(sheet.rootTopic.children.count, 1, template.name)
            XCTAssertTrue(sheet.hasTheme, template.name)
        }
        let fishbone = MapTemplate.all.first { $0.name == "魚骨圖" }!.makeSheet().rootTopic
        XCTAssertEqual(fishbone.children.map(\.title), ["人員", "機器", "材料", "方法", "環境", "量測"])
        XCTAssertEqual(fishbone.children[0].children.map(\.title), ["訓練不足", "人力不足"])
        let matrix = MapTemplate.all.first { $0.name == "矩陣圖" }!.makeSheet().rootTopic
        XCTAssertEqual(matrix.children[0].children[0].labels.map(\.title), ["成本"])
        XCTAssertEqual(matrix.children[0].children[0].title, "低")
    }
}
