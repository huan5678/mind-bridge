import XCTest
@testable import MindBridgeCore

final class StyleAndMarksTests: XCTestCase {
    private func layout(_ root: Topic) -> LayoutResult {
        LayoutEngine().layout(sheet: Sheet(title: "S", rootTopic: root),
                              measurer: EstimatedMeasurer())
    }

    private func root(_ structureClass: String?, children: Int = 4) -> Topic {
        Topic(title: "根", children: (0..<children).map { index in
            Topic(title: "支\(index)", children: [Topic(title: "子一"), Topic(title: "子二")])
        }, structureClass: structureClass)
    }

    private func assertNoOverlaps(_ result: LayoutResult, _ message: String,
                                  line: UInt = #line) {
        let frames = Array(result.frames)
        for i in frames.indices {
            for j in frames.indices where j > i {
                let a = frames[i].value, b = frames[j].value
                XCTAssertFalse(min(a.maxX, b.maxX) - max(a.minX, b.minX) > 0.001
                               && min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.001,
                               message, line: line)
            }
        }
    }

    // MARK: Xmind themes

    /// Shape of a real Xmind file with a one-coloured dark theme.
    func testXmindThemeWithoutBranchColours() throws {
        let json = """
        [{"id":"s","class":"sheet","title":"圖","rootTopic":{"id":"r","title":"中","children":
        {"attached":[{"id":"a","title":"甲","children":{"attached":[{"id":"b","title":"乙"}]}}]}},
        "theme":{"map":{"properties":{"svg:fill":"#393939","line-tapered":"none"}},
        "centralTopic":{"properties":{"fo:font-family":"'Droid Serif','NeverMind'","fo:font-size":"30pt",
        "fo:font-weight":"400","fo:color":"#f7f7f7","svg:fill":"#868686","line-width":"3pt",
        "line-color":"#f7f7f7","line-class":"org.xmind.branchConnection.roundedElbow"}},
        "mainTopic":{"properties":{"fo:color":"#f7f7f7","svg:fill":"none","border-line-width":"0pt"}},
        "subTopic":{"properties":{"fo:color":"#f7f7f7","svg:fill":"none","line-width":"2pt"}}}}]
        """
        let sheet = try XMindJSONParser.parse(contentJSON: Data(json.utf8),
                                              metadataJSON: nil).sheets[0]
        let styles = SheetStyles(sheet: sheet)
        XCTAssertEqual(styles.background, "#393939")
        XCTAssertEqual(styles["r"].fontSize, 30)
        XCTAssertEqual(styles["r"].fontFamily, "Droid Serif")
        XCTAssertFalse(styles["r"].isBold)
        XCTAssertEqual(styles["r"].line.shape, .roundedElbow)
        XCTAssertNil(styles["a"].fill)
        XCTAssertEqual(styles["a"].textColor, "#F7F7F7")
        // Lines inherit colour and width from the parent topic.
        XCTAssertEqual(styles["a"].line.color, "#F7F7F7")
        XCTAssertEqual(styles["a"].line.width, 3)
        XCTAssertEqual(styles["b"].line.width, 2)
    }

    func testEveryShapeClassRoundTrips() {
        for shape in TopicShape.allCases {
            XCTAssertEqual(TopicShape(shapeClass: shape.shapeClass), shape)
        }
        XCTAssertEqual(TopicShape(shapeClass: "org.xmind.topicShape.star.compact"), .star)
    }

    // MARK: Summaries, callouts, boundaries

    func testSummaryAndCalloutUseXmindBuckets() throws {
        var owner = Topic(id: "r", title: "根", children: [Topic(id: "a"), Topic(id: "b")])
        owner.summaries = [Summary(id: "s", range: "(0,1)", topicId: "sum")]
        owner.summaryTopics = [Topic(id: "sum", title: "概要")]
        owner.callouts = [Topic(id: "c", title: "標註")]
        owner.image = TopicImage(entryName: "resources/a.png", width: 40, height: 30)
        let workbook = Workbook(sheets: [Sheet(title: "S", rootTopic: owner)])
        let entries = XMindWriter().makeEntries(workbook)
        let content = try JSONCodec.parse(entries.first { $0.name == "content.json" }!.data)
        let children = content.arrayValue?[0]["rootTopic"]?["children"]
        XCTAssertEqual(children?["summary"]?.arrayValue?.count, 1)
        XCTAssertEqual(children?["callout"]?.arrayValue?.count, 1)
        XCTAssertNil(children?["detached"])
        let reread = try XMindParser().parse(entries: entries).sheets[0].rootTopic
        XCTAssertEqual(reread.summaryTopics.map(\.id), ["sum"])
        XCTAssertEqual(reread.callouts.map(\.id), ["c"])
        XCTAssertEqual(reread.image?.entryName, "resources/a.png")
    }

    func testOldFreeSummaryTopicsMoveToTheirOwner() {
        var tree = Topic(id: "r", children: [
            Topic(id: "a", children: [Topic(id: "b")],
                  summaries: [Summary(id: "s", range: "(0,0)", topicId: "sum")])])
        tree.detachedChildren = [Topic(id: "sum", position: TopicPosition(x: 1, y: 1)),
                                 Topic(id: "free", position: TopicPosition(x: 5, y: 5))]
        let sheet = XMindJSONParser.adoptingSummaryTopics(Sheet(rootTopic: tree))
        XCTAssertEqual(sheet.rootTopic.detachedChildren.map(\.id), ["free"])
        XCTAssertEqual(sheet.rootTopic.children[0].summaryTopics.map(\.id), ["sum"])
        XCTAssertNil(sheet.rootTopic.children[0].summaryTopics[0].position)
    }

    func testRangesFollowTheirTopics() {
        var tree = Topic(id: "r", children: ["a", "b", "c", "d"].map { Topic(id: $0) })
        tree.boundaries = [Boundary(id: "x", range: "(1,2)")]
        tree.summaries = [Summary(id: "s", range: "(3,3)", topicId: "sum")]
        tree.summaryTopics = [Topic(id: "sum")]
        tree.insertChild(Topic(id: "new"), at: 0)
        XCTAssertEqual(tree.boundaries[0].range, "(2,3)")
        XCTAssertEqual(tree.summaries[0].range, "(4,4)")
        tree.remove(id: "b")
        XCTAssertEqual(tree.boundaries[0].range, "(2,2)")
        tree.remove(id: "c")
        XCTAssertTrue(tree.boundaries.isEmpty)
        tree.remove(id: "d")
        XCTAssertTrue(tree.summaries.isEmpty)
        XCTAssertTrue(tree.summaryTopics.isEmpty)
    }

    func testMarksFitInEveryStructure() {
        for structure in StructureType.allCases {
            var tree = root(structure.defaultStructureClass)
            tree.boundaries = [Boundary(id: "x", title: "外框", range: "(0,1)")]
            tree.summaries = [Summary(id: "s", range: "(2,3)", topicId: "sum")]
            tree.summaryTopics = [Topic(id: "sum", title: "很長的概要文字很長的概要文字")]
            tree.children[1].callouts = [Topic(id: "call", title: "標註")]
            let result = layout(tree)
            XCTAssertNotNil(result.frames["sum"], "\(structure)")
            let frame = result.boundaries.first { $0.boundaryId == "x" }!.frame
            // Around the topics with some room, but exactly on table cells.
            let room = [.treeTable, .matrix].contains(structure) ? -0.001 : 1
            for index in 0...1 {
                let child = result.frames[tree.children[index].id]!
                XCTAssertTrue(child.minX - frame.minX > room && frame.maxX - child.maxX > room
                              && child.minY - frame.minY > room && frame.maxY - child.maxY > room,
                              "\(structure)")
            }
            // Nobody else is inside, also with branches on two sides.
            for child in tree.children[2...] {
                XCTAssertFalse(result.frames[child.id]!.intersects(frame), "\(structure)")
            }
            assertNoOverlaps(result, "\(structure)")
        }
    }

    func testBoundaryLeavesNeighboursOutside() {
        var tree = root("org.xmind.ui.logic.right")
        tree.boundaries = [Boundary(id: "x", title: "外框", range: "(1,2)")]
        let result = layout(tree)
        let frame = result.boundaries[0].frame
        for index in [0, 3] {
            tree.children[index].walk {
                XCTAssertFalse(result.frames[$0.id]!.intersects(frame))
            }
        }
    }

    // MARK: Directions

    func testDirectionVariants() {
        func centers(_ name: String) -> (root: LayoutPoint, children: [LayoutPoint]) {
            let tree = root(name)
            let result = layout(tree)
            assertNoOverlaps(result, name)
            return (result.frames[tree.id]!.center,
                    tree.children.map { result.frames[$0.id]!.center })
        }
        for name in ["logic", "brace", "tree"] {
            XCTAssertTrue(centers("org.xmind.ui.\(name).right").children.allSatisfy { $0.x > 0 })
            XCTAssertTrue(centers("org.xmind.ui.\(name).left").children.allSatisfy { $0.x < 0 })
        }
        XCTAssertTrue(centers("org.xmind.ui.org-chart.up").children.allSatisfy { $0.y < 0 })
        XCTAssertTrue(centers("org.xmind.ui.fishbone.rightHeaded").children.allSatisfy { $0.x < 0 })
        let vertical = centers("org.xmind.ui.timeline.vertical").children
        XCTAssertEqual(vertical.map(\.y), vertical.map(\.y).sorted())
        XCTAssertTrue(vertical[0].x > 0 && vertical[1].x < 0)
        XCTAssertLessThan(centers("org.xmind.ui.map.anticlockwise").children[0].x, 0)
        for type in StructureType.allCases {
            for variant in type.variants {
                XCTAssertEqual(StructureType(structureClass: variant.structureClass), type)
            }
        }
    }

    func testMatrixColumnsComeFromLabels() {
        var tree = root("org.xmind.ui.spreadsheet", children: 2)
        for row in 0..<2 {
            tree.children[row].children[0].labels = [Label(title: "成本")]
            tree.children[row].children[1].labels = [Label(title: "效益")]
        }
        let result = layout(tree)
        XCTAssertEqual(result.tableHeaders.map(\.title), ["", "成本", "效益"])
        for column in 0..<2 {
            let header = result.tableHeaders[column + 1].frame
            for row in 0..<2 {
                let frame = result.frames[tree.children[row].children[column].id]!
                XCTAssertTrue(frame.minX > header.minX && frame.maxX < header.maxX)
            }
        }
        assertNoOverlaps(result, "matrix")
    }

    // MARK: Numbering, notes

    func testNumbering() {
        var tree = root(nil, children: 2)
        tree.childNumbering = .arabic
        tree.children[1].childNumbering = .roman
        let styles = SheetStyles(sheet: Sheet(rootTopic: tree))
        XCTAssertEqual(tree.children.map { styles[$0.id].number }, ["1", "2"])
        XCTAssertEqual(tree.children[0].children.map { styles[$0.id].number }, ["1.1", "1.2"])
        XCTAssertEqual(tree.children[1].children.map { styles[$0.id].number }, ["2.I", "2.II"])
        XCTAssertEqual(NumberingPattern.lowercase.text(28), "ab")
        XCTAssertEqual(NumberingPattern.roman.text(1994), "MCMXCIV")
        // Only numbered siblings count, and the parent itself has none.
        tree.children[0].numbering = nil
        XCTAssertEqual(SheetStyles(sheet: Sheet(rootTopic: tree))[tree.children[1].id].number, "1")
        XCTAssertNil(tree.rawFields["extensions"])
    }

    /// Xmind refuses to open a file with the same topic id in two sheets.
    func testSheetsNeverShareTopicIds() throws {
        var tree = Topic(id: "r", children: [Topic(id: "a"), Topic(id: "b")])
        tree.children[0].topicLink = TopicLink(targetTopicId: "b")
        tree.children[1].taskInfo.dependencies = [TaskDependency(topicId: "a")]
        tree.summaries = [Summary(id: "s", range: "(0,1)", topicId: "sum")]
        tree.summaryTopics = [Topic(id: "sum")]
        let sheet = Sheet(id: "one", rootTopic: tree,
                          relationships: [Relationship(id: "x", end1Id: "a", end2Id: "b")])
        var second = sheet
        second.id = "two"
        let data = try XMindWriter().write(Workbook(sheets: [sheet, second], activeSheetId: "two"))
        let read = try XMindParser().parse(data: data)
        var ids: [String] = []
        for sheet in read.sheets { sheet.rootTopic.walk { ids.append($0.id) } }
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(read.sheets[0].rootTopic.children.map(\.id), ["a", "b"])
        let copy = read.sheets[1], root = copy.rootTopic
        XCTAssertEqual(read.activeSheetId, copy.id)
        XCTAssertEqual(copy.relationships[0].end1Id, root.children[0].id)
        XCTAssertEqual(root.children[0].topicLink?.targetTopicId, root.children[1].id)
        XCTAssertEqual(root.children[1].taskInfo.dependencies.map(\.topicId), [root.children[0].id])
        XCTAssertEqual(root.summaries[0].topicId, root.summaryTopics[0].id)
    }

    func testEditedNoteReplacesRichText() throws {
        let note = Note(plainText: "新 <內容>", rawNotes: [
            "plain": .object(["content": .string("舊")]),
            "realHTML": .object(["content": .string("<p>舊</p>")])])
        let json = XMindWriter().topicJSON(Topic(title: "t", note: note))
        XCTAssertEqual(json["notes"]?["realHTML"]?["content"]?.stringValue,
                       "<div>新 &lt;內容&gt;</div>")
    }
}
