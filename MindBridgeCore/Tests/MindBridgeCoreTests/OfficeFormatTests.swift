import XCTest
@testable import MindBridgeCore

final class OfficeFormatTests: XCTestCase {

    // MARK: Fixtures

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 14) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Eight levels, notes, labels, links, dates and XML-hostile text.
    private func sampleSheet() -> Sheet {
        var chain = Topic(title: "第八層")
        for level in stride(from: 7, through: 3, by: -1) {
            chain = Topic(title: "第 \(level) 層", children: [chain])
        }
        chain.children.append(Topic(title: "層級旁支"))
        var research = Topic(title: "研究 <A&B> \"引號\" 'x'", children: [
            Topic(title: "第二層", children: [chain]),
            Topic(title: "兩行\n標題", href: "https://example.com/比對?x=1&y=2"),
        ], labels: [Label(title: "重要"), Label(title: "Q1")],
           note: Note(plainText: "第一行\n\n第三行 & <tag>"))
        research.taskInfo = TaskInfo(priority: 1, progress: 50,
                                     startDate: day(2026, 1, 5), dueDate: day(2026, 1, 9))
        let plan = Topic(title: "計畫", children: [Topic(title: "細項")],
                         href: "xmind:#\(research.id)")
        var root = Topic(title: "中心主題", children: [research, plan],
                         note: Note(plainText: "根備註"))
        root.detachedChildren = [Topic(title: "自由一", children: [Topic(title: "自由子項")]),
                                 Topic(title: "自由二")]
        return Sheet(title: "工作表", rootTopic: root)
    }

    private func parts(_ data: Data) throws -> [String: Data] {
        Dictionary(uniqueKeysWithValues: try PureSwiftZip().readEntries(from: data)
            .map { ($0.name, $0.data) })
    }

    private func text(_ parts: [String: Data], _ name: String) throws -> String {
        String(decoding: try XCTUnwrap(parts[name], "missing \(name)"), as: UTF8.self)
    }

    /// Every XML part parses, every internal relationship target exists and
    /// every part has a content type.
    private func assertValidPackage(_ parts: [String: Data], file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        let types = try text(parts, "[Content_Types].xml")
        for (name, data) in parts where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            let parser = XMLParser(data: data)
            XCTAssertTrue(parser.parse(), "\(name): \(String(describing: parser.parserError))",
                          file: file, line: line)
            if name != "[Content_Types].xml", name.hasSuffix(".xml") {
                XCTAssertTrue(types.contains("PartName=\"/\(name)\""), "\(name) has no content type",
                              file: file, line: line)
            }
            guard name.hasSuffix(".rels") else { continue }
            let folder = name.components(separatedBy: "_rels/")[0]
            for element in String(decoding: data, as: UTF8.self).components(separatedBy: "<Relationship ")
                where element.contains("Target=") && !element.contains("TargetMode=\"External\"") {
                let target = element.components(separatedBy: "Target=\"")[1].components(separatedBy: "\"")[0]
                let path = URL(fileURLWithPath: "/" + folder + target).standardized.path.dropFirst()
                XCTAssertNotNil(parts[String(path)], "\(name) → \(target)", file: file, line: line)
            }
        }
    }

    private func assertThrows(_ expected: ImportFormatError, file: StaticString = #filePath,
                              line: UInt = #line, _ body: () throws -> Workbook) {
        XCTAssertThrowsError(try body(), file: file, line: line) {
            XCTAssertEqual($0 as? ImportFormatError, expected, file: file, line: line)
        }
    }

    /// Titles as nested text, for comparing whole trees.
    private func outline(_ topic: Topic, depth: Int = 0) -> [String] {
        [String(repeating: ">", count: depth) + topic.title]
            + topic.children.flatMap { outline($0, depth: depth + 1) }
    }

    // MARK: Word

    func testDocxStructure() throws {
        let parts = try parts(Exporter.docx(sheet: sampleSheet()))
        try assertValidPackage(parts)
        let document = try text(parts, "word/document.xml")
        XCTAssertTrue(document.contains("<w:pStyle w:val=\"Title\"/></w:pPr><w:r><w:t xml:space=\"preserve\">中心主題"))
        for level in 1...6 {
            XCTAssertTrue(document.contains("<w:pStyle w:val=\"Heading\(level)\"/>"), "Heading\(level)")
        }
        // Depth 7 and 8 become nested list items instead of headings.
        XCTAssertFalse(document.contains("Heading7"))
        XCTAssertTrue(document.contains("<w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/>"))
        XCTAssertTrue(document.contains("<w:ilvl w:val=\"1\"/><w:numId w:val=\"1\"/>"))
        XCTAssertTrue(document.contains("研究 &lt;A&amp;B&gt; &quot;引號&quot; &apos;x&apos;"))
        XCTAssertTrue(try text(parts, "word/_rels/document.xml.rels")
            .contains("Target=\"https://example.com/%E6%AF%94%E5%B0%8D?x=1&amp;y=2\" TargetMode=\"External\""))
    }

    func testDocxRoundtrip() throws {
        let sheet = sampleSheet()
        let imported = try Importer.docx(Exporter.docx(sheet: sheet)).sheets[0]
        let root = imported.rootTopic
        XCTAssertEqual(outline(root), outline(sheet.rootTopic))
        XCTAssertEqual(root.detachedChildren.flatMap { outline($0) }, ["自由一", ">自由子項", "自由二"])
        XCTAssertEqual(root.note?.plainText, "根備註")
        let research = root.children[0]
        XCTAssertEqual(research.note?.plainText, "第一行\n\n第三行 & <tag>")
        XCTAssertEqual(research.labels.map(\.title), ["重要", "Q1"])
        XCTAssertEqual(research.taskInfo.priority, 1)
        XCTAssertEqual(research.taskInfo.progress, 50)
        XCTAssertEqual(research.taskInfo.startDate, day(2026, 1, 5, hour: 0))
        // Due dates are stored as the end of their day.
        XCTAssertEqual(research.taskInfo.dueDate.map(Calendar.current.startOfDay), day(2026, 1, 9, hour: 0))
        XCTAssertEqual(research.children[1].href, "https://example.com/%E6%AF%94%E5%B0%8D?x=1&y=2")
        // The topic link points at the re-created topic.
        XCTAssertEqual(root.children[1].topicLink?.targetTopicId, research.id)
    }

    func testDocxEmbedsTopicImage() throws {
        // PNG signature + IHDR of a 200 × 100 image; only the header is read.
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13,
                        0x49, 0x48, 0x44, 0x52, 0, 0, 0, 200, 0, 0, 0, 100])
        var sheet = sampleSheet()
        sheet.rootTopic.image = TopicImage(src: "xap:resources/a.png")
        let with = try parts(Exporter.docx(sheet: sheet, resources: ["resources/a.png": png]))
        try assertValidPackage(with)
        XCTAssertEqual(with["word/media/image1.png"], png)
        XCTAssertTrue(try text(with, "word/document.xml").contains("<wp:extent cx=\"1905000\" cy=\"952500\"/>"))
        XCTAssertTrue(try text(with, "[Content_Types].xml").contains("Extension=\"png\""))
        let without = try parts(Exporter.docx(sheet: sheet))
        XCTAssertFalse(try text(without, "word/document.xml").contains("<w:drawing>"))
    }

    func testJPEGSizeSkipsEarlierSegments() {
        let jpeg: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2,
                             0xFF, 0xC0, 0, 11, 8, 0x01, 0x2C, 0x02, 0x58, 3, 0, 0]
        XCTAssertEqual(OfficeImage(data: Data(jpeg))?.width, 600)
        XCTAssertEqual(OfficeImage(data: Data(jpeg))?.height, 300)
        XCTAssertNil(OfficeImage(data: Data(jpeg.prefix(12))))
        XCTAssertNil(OfficeImage(data: Data("not an image".utf8)))
    }

    /// Word document as other tools write it: localised style ids, a style
    /// based on a heading, a table of contents, lists and tracked changes.
    func testDocxImportThirdParty() throws {
        let namespace = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        func paragraph(_ text: String, _ properties: String = "") -> String {
            "<w:p><w:pPr>\(properties)</w:pPr><w:r><w:t>\(text)</w:t></w:r></w:p>"
        }
        func list(_ text: String, _ level: Int) -> String {
            paragraph(text, "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"3\"/></w:numPr>")
        }
        let body = paragraph("目錄項目", "<w:pStyle w:val=\"11\"/>")
            + paragraph("第一章", "<w:pStyle w:val=\"1\"/>")
            + paragraph("說明一") + "<w:p/>" + "<w:p/>" + paragraph("說明二")
            + paragraph("自訂小節", "<w:pStyle w:val=\"my\"/>")
            + list("清單甲", 0) + list("清單甲之一", 1) + list("清單乙", 0)
            + paragraph("清單乙的說明")
            + "<w:tbl><w:tr><w:tc>\(paragraph("欄一"))</w:tc><w:tc>\(paragraph("欄二"))</w:tc></w:tr></w:tbl>"
            + paragraph("第二章", "<w:outlineLvl w:val=\"0\"/>")
            + "<w:p><w:r><w:t>保留</w:t></w:r><w:del><w:r><w:delText>刪除</w:delText></w:r></w:del>"
            + "<w:ins><w:r><w:t>新增</w:t></w:r></w:ins></w:p>"
        let styles = "<w:styles \(namespace)>"
            + "<w:style w:styleId=\"1\"><w:name w:val=\"heading 1\"/></w:style>"
            + "<w:style w:styleId=\"2\"><w:name w:val=\"heading 2\"/></w:style>"
            + "<w:style w:styleId=\"my\"><w:name w:val=\"我的標題\"/><w:basedOn w:val=\"2\"/></w:style>"
            + "<w:style w:styleId=\"11\"><w:name w:val=\"toc 1\"/></w:style></w:styles>"
        let relationships = "<Relationships><Relationship Id=\"a\" Type=\"x/styles\" Target=\"styles.xml\"/></Relationships>"
        let data = try PureSwiftZip().writeEntries([
            ZipEntry(name: "word/document.xml",
                     data: Data("<w:document \(namespace)><w:body>\(body)</w:body></w:document>".utf8)),
            ZipEntry(name: "word/_rels/document.xml.rels", data: Data(relationships.utf8)),
            ZipEntry(name: "word/styles.xml", data: Data(styles.utf8)),
        ])
        let root = try Importer.docx(data).sheets[0].rootTopic
        XCTAssertEqual(outline(root), ["匯入文件", ">第一章", ">>自訂小節", ">>>清單甲", ">>>>清單甲之一",
                                       ">>>清單乙", ">第二章"])
        XCTAssertEqual(root.children[0].note?.plainText, "說明一\n\n說明二")
        XCTAssertEqual(root.children[0].children[0].children[1].note?.plainText, "清單乙的說明\n欄一 | 欄二")
        XCTAssertEqual(root.children[1].note?.plainText, "保留新增")
    }

    // MARK: Excel

    func testXlsxCells() throws {
        var sheet = sampleSheet()
        sheet.rootTopic.children[1].title = "=1+1 _x0041_"
        let parts = try parts(Exporter.xlsx(workbook: Workbook(sheets: [sheet])))
        try assertValidPackage(parts)
        let xml = try text(parts, "xl/worksheets/sheet1.xml")
        // Nine title columns (A–I), then the detail columns (J–Q).
        XCTAssertTrue(xml.contains("<c r=\"A2\" s=\"3\" t=\"inlineStr\"><is><t xml:space=\"preserve\">中心主題<"))
        XCTAssertTrue(xml.contains("<c r=\"B3\" s=\"3\" t=\"inlineStr\"><is><t xml:space=\"preserve\">研究 &lt;A&amp;B&gt;"))
        XCTAssertTrue(xml.contains("<c r=\"J1\" s=\"1\" t=\"inlineStr\"><is><t xml:space=\"preserve\">標籤<"))
        XCTAssertTrue(xml.contains("<c r=\"L3\" s=\"6\"><v>1</v></c><c r=\"M3\" s=\"5\"><v>0.5</v></c>"))
        // 2026-01-05 and 2026-01-09 as Excel serial numbers.
        XCTAssertTrue(xml.contains("<c r=\"N3\" s=\"4\"><v>46027</v></c><c r=\"O3\" s=\"4\"><v>46031</v></c>"))
        XCTAssertTrue(xml.contains("state=\"frozen\""))
        // Text stays text, and Excel's own escape sequence is defused.
        XCTAssertFalse(xml.contains("<f>"))
        XCTAssertTrue(xml.contains("=1+1 _x005F_x0041_"))
        XCTAssertTrue(xml.contains("location=\"&apos;工作表&apos;!B3\""))
        XCTAssertThrowsError(try Exporter.xlsx(workbook: Workbook(sheets: []))) {
            XCTAssertEqual($0 as? OfficeExportError, .noSheets)
        }
    }

    func testXlsxWorksheetNames() throws {
        let long = String(repeating: "長", count: 40)
        let titles = ["a/b:c*?[d]\\", "Same", "SAME", "", "History", long, long, "'引號'"]
        let workbook = Workbook(sheets: titles.map { Sheet(title: $0, rootTopic: Topic(title: "x")) })
        let parts = try parts(Exporter.xlsx(workbook: workbook))
        try assertValidPackage(parts)
        let names = try text(parts, "xl/workbook.xml").components(separatedBy: "<sheet name=\"")
            .dropFirst().map { $0.components(separatedBy: "\"")[0] }
        XCTAssertEqual(names, [
            "a-b-c---d--", "Same", "SAME (2)", "工作表 4", "History (2)",
            String(repeating: "長", count: 31), String(repeating: "長", count: 27) + " (2)", "引號",
        ])
        XCTAssertTrue(names.allSatisfy { $0.utf16.count <= 31 })
    }

    // MARK: PowerPoint

    func testPptxSlidesAndNotes() throws {
        let parts = try parts(Exporter.pptx(sheet: sampleSheet()))
        try assertValidPackage(parts)
        XCTAssertTrue(try text(parts, "ppt/presentation.xml").contains("<p:sldSz cx=\"12192000\" cy=\"6858000\"/>"))
        XCTAssertTrue(try text(parts, "ppt/slides/slide1.xml").contains("中心主題"))
        let agenda = try text(parts, "ppt/slides/slide2.xml")
        for title in ["大綱", "計畫", "自由主題"] { XCTAssertTrue(agenda.contains(title), title) }
        let research = try text(parts, "ppt/slides/slide3.xml")
        XCTAssertTrue(research.contains("<a:pPr lvl=\"6\"></a:pPr><a:r><a:rPr lang=\"zh-TW\" altLang=\"en-US\" dirty=\"0\"></a:rPr><a:t>第八層"))
        let notes = try text(parts, "ppt/notesSlides/notesSlide3.xml")
        XCTAssertTrue(notes.contains("第三行 &amp; &lt;tag&gt;"))
        XCTAssertTrue(notes.contains("標籤：重要、Q1"))
        // Title, agenda, two branches, free topics.
        XCTAssertNotNil(parts["ppt/slides/slide5.xml"])
        XCTAssertNil(parts["ppt/slides/slide6.xml"])
    }

    func testPptxSplitsLongBranchWithoutLosingItems() throws {
        let groups = (1...12).map { group in
            Topic(title: "群組\(group)號", children: (1...4).map { Topic(title: "項目\(group)之\($0)號") })
        }
        let huge = String(repeating: "超長標題", count: 400)
        let root = Topic(title: "根", children: [Topic(title: "分支", children: groups + [Topic(title: huge)])])
        let parts = try parts(Exporter.pptx(sheet: Sheet(title: "", rootTopic: root)))
        try assertValidPackage(parts)
        let slides = try (3...parts.keys.filter { $0.hasPrefix("ppt/slides/slide") }.count)
            .map { try text(parts, "ppt/slides/slide\($0).xml") }
        XCTAssertGreaterThan(slides.count, 3)
        XCTAssertTrue(slides[0].contains("分支（1/\(slides.count)）"))
        let all = slides.joined()
        for group in 1...12 {
            for item in 1...4 {
                XCTAssertEqual(all.components(separatedBy: "項目\(group)之\(item)號").count, 2)
            }
        }
        XCTAssertEqual(all.filter { $0 == "超" }.count, 400)
        // No slide ends on a parent whose children moved to the next one.
        for slide in slides {
            let last = slide.components(separatedBy: "<a:t>群組").last ?? ""
            XCTAssertTrue(!slide.contains("群組") || last.contains("項目"))
        }
    }

    func testPptxWithoutBranchesIsOnlyATitle() throws {
        let parts = try parts(Exporter.pptx(sheet: Sheet(title: "", rootTopic: Topic(title: "孤單"))))
        try assertValidPackage(parts)
        XCTAssertNil(parts["ppt/slides/slide2.xml"])
    }

    func testIllegalCharactersAreRemovedEverywhere() throws {
        let title = "壞\u{0}字\u{B}元\u{1F}\u{FFFF}😀"
        var root = Topic(title: title, children: [Topic(title: title, labels: [Label(title: title)],
                                                         note: Note(plainText: title), href: "https://a.b/\u{1}")])
        root.children[0].taskInfo = TaskInfo(progress: 10, dueDate: day(2026, 1, 1))
        let sheet = Sheet(title: title, rootTopic: root)
        try assertValidPackage(parts(Exporter.docx(sheet: sheet)))
        try assertValidPackage(parts(Exporter.xlsx(workbook: Workbook(sheets: [sheet]))))
        try assertValidPackage(parts(Exporter.pptx(sheet: sheet)))
        XCTAssertFalse(Exporter.tasksICS(sheet: sheet).unicodeScalars.contains("\u{0}"))
    }

    func testLinkTargetsAreValidURIsOrRejected() {
        XCTAssertEqual(OfficeXML.linkTarget("https://a.tw/路 徑?q=100%&r=%20"),
                       "https://a.tw/%E8%B7%AF%20%E5%BE%91?q=100%25&r=%20")
        XCTAssertEqual(OfficeXML.linkTarget("mailto:a@b.tw"), "mailto:a@b.tw")
        for bad in ["javascript:alert(1)", "https://", "沒有網址", "", "xmind:#abc"] {
            XCTAssertNil(OfficeXML.linkTarget(bad), bad)
        }
    }

    // MARK: Tasks

    func testTasksCSV() {
        var formula = Topic(title: "=HYPERLINK(\"x\")", note: Note(plainText: "a,\"b\"\nc"))
        formula.taskInfo = TaskInfo(priority: 2, progress: 25, startDate: day(2026, 3, 1))
        var plus = Topic(title: "+1")
        plus.taskInfo = TaskInfo(progress: 100, dueDate: day(2026, 3, 2, hour: 0))
        let sheet = Sheet(title: "", rootTopic: Topic(title: "根", children: [
            Topic(title: "分支", children: [formula]), plus, Topic(title: "不是任務"),
        ]))
        let csv = Exporter.tasksCSV(sheet: sheet)
        XCTAssertEqual(Array(csv.utf8.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(csv, "\u{FEFF}主題,所屬路徑,優先級,進度,開始日期,截止日期,負責人,里程碑,前置任務,標籤,備註,連結\r\n"
            + "\"'=HYPERLINK(\"\"x\"\")\",根 > 分支,2,25%,2026-03-01,,,,,,\"a,\"\"b\"\"\nc\",\r\n"
            + "'+1,根,,100%,,2026-03-02,,,,,,\r\n")
    }

    func testTasksICS() throws {
        var task = Topic(id: "topic-1", title: "會議; 第一, 二\\場" + String(repeating: "長標題", count: 20),
                         labels: [Label(title: "a,b")], note: Note(plainText: "第一行\n第二行"),
                         href: "https://example.com/")
        task.taskInfo = TaskInfo(priority: 1, progress: 50, startDate: day(2026, 1, 30), dueDate: day(2026, 1, 31))
        var dueOnly = Topic(title: "只有截止")
        dueOnly.taskInfo = TaskInfo(dueDate: day(2026, 12, 31))
        var undated = Topic(title: "沒有日期")
        undated.taskInfo = TaskInfo(progress: 10)
        let sheet = Sheet(title: "表", rootTopic: Topic(title: "根", children: [task, dueOnly, undated]))
        let ics = Exporter.tasksICS(sheet: sheet, now: Date(timeIntervalSince1970: 0))

        XCTAssertTrue(ics.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"))
        XCTAssertTrue(ics.hasSuffix("END:VCALENDAR\r\n"))
        XCTAssertFalse(ics.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        let physicalLines = ics.components(separatedBy: "\r\n")
        XCTAssertTrue(physicalLines.allSatisfy { $0.utf8.count <= 75 })
        XCTAssertTrue(physicalLines.contains { $0.utf8.count > 70 })

        let lines = ics.replacingOccurrences(of: "\r\n ", with: "").components(separatedBy: "\r\n")
        XCTAssertEqual(lines.filter { $0 == "BEGIN:VEVENT" }.count, 2)
        for expected in ["UID:topic-1@mindbridge", "DTSTAMP:19700101T000000Z",
                         "DTSTART;VALUE=DATE:20260130", "DTEND;VALUE=DATE:20260201",
                         "SUMMARY:會議\\; 第一\\, 二\\\\場" + String(repeating: "長標題", count: 20),
                         "DESCRIPTION:進度：50%\\n優先級：1\\n所屬：根\\n備註：第一行\\n第二行",
                         "CATEGORIES:a\\,b", "PRIORITY:1", "URL:https://example.com/",
                         "DTSTART;VALUE=DATE:20261231", "DTEND;VALUE=DATE:20270101"] {
            XCTAssertTrue(lines.contains(expected), expected)
        }
        XCTAssertFalse(ics.contains("沒有日期"))
    }

    // MARK: FreeMind

    func testFreeMindImport() throws {
        let workbook = try Importer.freeMind("""
        <?xml version="1.0" encoding="UTF-16"?>
        <map version="1.0.1">
        <node ID="r" TEXT="&#x4e2d;&#x5fc3;">
          <node ID="l" TEXT="左邊" POSITION="left" LINK="#a"/>
          <node ID="a" TEXT="右邊" POSITION="right" FOLDED="true" COLOR="#ff0000" BACKGROUND_COLOR="#00ff00">
            <icon BUILTIN="full-1"/><icon BUILTIN="full-2"/><icon BUILTIN="button_ok"/><icon BUILTIN="unknown"/>
            <font BOLD="true" NAME="Arial" SIZE="18"/>
            <arrowlink DESTINATION="l"/>
            <richcontent TYPE="NOTE"><html><head><style>p{}</style></head><body>
              <p>第一段 <b>粗體</b>
                 接續</p>
              <ul><li>項目</li></ul>
            </body></html></richcontent>
            <node LINK="https://example.com/">
              <richcontent TYPE="NODE"><html><body><p>多行</p><p>標題</p></body></html></richcontent>
            </node>
          </node>
        </node>
        </map>
        """)
        let sheet = workbook.sheets[0]
        XCTAssertEqual(outline(sheet.rootTopic), ["中心", ">右邊", ">>多行\n標題", ">左邊"])
        let right = sheet.rootTopic.children[0]
        XCTAssertTrue(right.collapsed)
        XCTAssertEqual(right.markers.map(\.markerId), ["priority-1", "task-done"])
        XCTAssertEqual(right.style?.textColor, "#FF0000")
        XCTAssertEqual(right.style?.fillColor, "#00FF00")
        XCTAssertEqual(right.style?.fontSize, 18)
        XCTAssertEqual(right.style?.isBold, true)
        XCTAssertEqual(right.note?.plainText, "第一段 粗體 接續\n• 項目")
        XCTAssertEqual(right.children[0].href, "https://example.com/")
        let left = sheet.rootTopic.children[1]
        XCTAssertEqual(left.topicLink?.targetTopicId, right.id)
        XCTAssertEqual(sheet.relationships.map { [$0.end1Id, $0.end2Id] }, [[right.id, left.id]])
    }

    // MARK: MindManager

    func testMindManagerImport() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ap:Map xmlns:ap="http://schemas.mindjet.com/MindManager/Application/2003"><ap:OneTopic>
        <ap:Topic OId="r"><ap:SubTopics>
          <ap:Topic OId="a"><ap:SubTopics><ap:Topic OId="b"><ap:Text PlainText="孫"/></ap:Topic></ap:SubTopics>
            <ap:Color FillColor="ff102030"/>
            <ap:Task TaskPriority="urn:mindjet:Prio2" TaskPercentage="75" StartDate="2026-01-05T08:00:00" DeadlineDate="2026-01-09T17:00:00"/>
            <ap:Hyperlink Url="https://example.com/"/>
            <ap:NotesGroup><ap:NotesXhtmlData PreviewPlainText="預覽"><html xmlns="http://www.w3.org/1999/xhtml"><p>備註一</p><p>備註二</p></html></ap:NotesXhtmlData></ap:NotesGroup>
            <ap:Text PlainText="子 &amp; 主題"><ap:Font Color="ffff0000" Bold="true"/></ap:Text></ap:Topic>
        </ap:SubTopics>
        <ap:FloatingTopics><ap:Topic OId="f"><ap:Text PlainText="浮動"/></ap:Topic></ap:FloatingTopics>
        <ap:Text PlainText="中心"/></ap:Topic></ap:OneTopic>
        <ap:Relationships><ap:Relationship>
          <ap:ConnectionGroup Index="0"><ap:Connection><ap:ObjectReference OIdRef="a"/></ap:Connection></ap:ConnectionGroup>
          <ap:ConnectionGroup Index="1"><ap:Connection><ap:ObjectReference OIdRef="f"/></ap:Connection></ap:ConnectionGroup>
        </ap:Relationship></ap:Relationships></ap:Map>
        """
        let data = try PureSwiftZip().writeEntries([ZipEntry(name: "Document.xml", data: Data(xml.utf8))])
        let sheet = try Importer.mindManager(data).sheets[0]
        XCTAssertEqual(outline(sheet.rootTopic), ["中心", ">子 & 主題", ">>孫"])
        let child = sheet.rootTopic.children[0]
        XCTAssertEqual(child.note?.plainText, "備註一\n備註二")
        XCTAssertEqual(child.href, "https://example.com/")
        XCTAssertEqual(child.taskInfo.priority, 2)
        XCTAssertEqual(child.taskInfo.progress, 75)
        XCTAssertEqual(child.taskInfo.startDate, day(2026, 1, 5, hour: 0))
        XCTAssertEqual(child.taskInfo.dueDate.map(Calendar.current.startOfDay), day(2026, 1, 9, hour: 0))
        XCTAssertEqual(child.style?.fillColor, "#102030")
        XCTAssertEqual(child.style?.textColor, "#FF0000")
        let floating = sheet.rootTopic.detachedChildren
        XCTAssertEqual(floating.map(\.title), ["浮動"])
        XCTAssertEqual(sheet.relationships.map { [$0.end1Id, $0.end2Id] }, [[child.id, floating[0].id]])
    }

    // MARK: Plain text

    func testPlainTextImport() throws {
        let tabs = try Importer.plainText("根\r\n\t甲\r\n\t\t- 甲一\r\n\r\n\t乙\r\n", title: "檔名").sheets[0]
        XCTAssertEqual(tabs.title, "檔名")
        XCTAssertEqual(outline(tabs.rootTopic), ["根", ">甲", ">>甲一", ">乙"])
        // Three-space steps and full-width indents work the same way.
        let spaces = try Importer.plainText("甲\n   甲一\n      甲二\n   甲三\n乙\n　乙一", title: "檔名").sheets[0]
        XCTAssertEqual(outline(spaces.rootTopic),
                       ["檔名", ">甲", ">>甲一", ">>>甲二", ">>甲三", ">乙", ">>乙一"])
        let exported = Exporter.plainTextOutline(sheet: Sheet(rootTopic: spaces.rootTopic))
        XCTAssertEqual(outline(try Importer.plainText(exported, title: "").sheets[0].rootTopic),
                       outline(spaces.rootTopic))
        assertThrows(.emptyDocument) { try Importer.plainText(" \n\t\n", title: "檔名") }
    }

    // MARK: Hostile input

    func testRejectsEntityDeclarations() throws {
        let laughs = """
        <!DOCTYPE map [<!ENTITY a "ha"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;">]>
        <map><node TEXT="&b;"/></map>
        """
        assertThrows(.entityDeclaration) { try Importer.freeMind(laughs) }
        let external = """
        <!DOCTYPE map [<!ENTITY x SYSTEM "file:///etc/passwd">]>
        <map><node TEXT="a"><richcontent TYPE="NOTE"><html><p>前&x;後</p></html></richcontent></node></map>
        """
        assertThrows(.entityDeclaration) { try Importer.freeMind(external) }
        let utf16 = try XCTUnwrap(("<?xml version=\"1.0\" encoding=\"UTF-16\"?>" + external).data(using: .utf16))
        let package = try PureSwiftZip().writeEntries([ZipEntry(name: "Document.xml", data: utf16)])
        assertThrows(.entityDeclaration) { try Importer.mindManager(package) }
    }

    func testRejectsExcessiveDepth() throws {
        func nested(_ depth: Int) -> String {
            "<map>" + String(repeating: "<node TEXT=\"x\">", count: depth)
                + String(repeating: "</node>", count: depth) + "</map>"
        }
        XCTAssertNoThrow(try Importer.freeMind(nested(Importer.maxTopicDepth)))
        assertThrows(.tooDeep(limit: Importer.maxTopicDepth)) {
            try Importer.freeMind(nested(Importer.maxTopicDepth + 1))
        }
        XCTAssertThrowsError(try Importer.freeMind(nested(50_000))) { XCTAssertTrue($0 is ImportFormatError) }
        let text = (0...Importer.maxTopicDepth).map { String(repeating: " ", count: $0) + "x" }
            .joined(separator: "\n")
        assertThrows(.tooDeep(limit: Importer.maxTopicDepth)) { try Importer.plainText(text, title: "") }
    }

    func testDamagedFilesThrow() throws {
        assertThrows(.notAPackage) { try Importer.docx(Data("not a zip".utf8)) }
        assertThrows(.notAPackage) { try Importer.mindManager(Data()) }
        let docx = try Exporter.docx(sheet: sampleSheet())
        assertThrows(.missingPart("Document.xml")) { try Importer.mindManager(docx) }
        assertThrows(.unexpectedRoot(expected: "FreeMind")) { try Importer.freeMind("<html/>") }
        assertThrows(.emptyDocument) { try Importer.freeMind("<map/>") }
        XCTAssertThrowsError(try Importer.freeMind("<map><node TEXT=\"a\"></map>")) {
            guard case .malformedXML = $0 as? ImportFormatError else { return XCTFail("\($0)") }
        }
        // A flipped byte in every region must never crash the importer.
        for offset in stride(from: 0, to: docx.count, by: 97) {
            var damaged = docx
            damaged[damaged.startIndex + offset] ^= 0xFF
            _ = try? Importer.docx(damaged)
        }
    }
}
