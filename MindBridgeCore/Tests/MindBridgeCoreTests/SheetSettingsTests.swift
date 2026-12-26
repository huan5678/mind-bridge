import XCTest
@testable import MindBridgeCore

/// The settings of a sheet: stored like Xmind does, and with an effect.
final class SheetSettingsTests: XCTestCase {
    private func sheet(_ structure: String = "org.xmind.ui.map.clockwise") -> Sheet {
        var root = Topic(id: "r", title: "中心", children: [
            Topic(id: "a", title: "短", children: [Topic(id: "a1", title: "一"), Topic(id: "a2", title: "比較長的子主題")]),
            Topic(id: "b", title: "比較長的分支標題"), Topic(id: "c", title: "丙"), Topic(id: "d", title: "丁"),
        ])
        root.structureClass = structure
        root.detachedChildren = [Topic(id: "f", title: "自由"), Topic(id: "g", title: "自由二")]
        return Themes.classic.applied(to: Sheet(id: "s", title: "圖", rootTopic: root))
    }

    private func roundTrip(_ sheet: Sheet) throws -> Sheet {
        try XMindParser().parse(data: XMindWriter().write(Workbook(sheets: [sheet]))).sheets[0]
    }

    func testStoredLikeXmindAndReadBack() throws {
        var sheet = sheet()
        sheet.globalFont = "Kaiti TC"
        sheet.globalLineWidth = 5
        sheet.branchColors = []
        sheet.isCompact = true
        sheet.alignsWidths = true
        sheet.showsNotes = true
        sheet.colorsFreeTopics = true
        var mark = Watermark(text: "機密")
        mark.density = .dense
        sheet.watermark = mark
        let read = try roundTrip(sheet)
        XCTAssertEqual(read.theme?["global"]?["properties"]?["fo:font-family"]?.stringValue, "Kaiti TC")
        XCTAssertEqual(read.theme?["global"]?["properties"]?["line-width"]?.stringValue, "5pt")
        XCTAssertEqual(read.theme?["map"]?["properties"]?["multi-line-colors"]?.stringValue, "none")
        XCTAssertEqual(read.rawFields["compactLayoutModeLevel"]?.stringValue, "Second")
        XCTAssertEqual(read.rawFields["topicNotesDisplay"]?.stringValue, "block")
        XCTAssertEqual(read.rawFields["floatingTopicAutoColor"]?.stringValue, "follow-color-theme")
        XCTAssertEqual(read.rootTopic.style?.properties["alignment-by-level"]?.stringValue, "actived")
        XCTAssertEqual(read.watermark, mark)
        XCTAssertTrue(read.isCompact && read.alignsWidths && read.showsNotes && read.colorsFreeTopics)
        XCTAssertEqual(read.globalLineWidth, 5)
        XCTAssertEqual(read.branchColors, [])

        var off = read
        off.globalFont = nil
        off.globalLineWidth = nil
        off.isCompact = false
        off.alignsWidths = false
        off.showsNotes = false
        off.colorsFreeTopics = false
        off.watermark = nil
        XCTAssertNil(off.theme?["global"])
        XCTAssertNil(off.watermark)
        XCTAssertNil(off.rawFields["extensions"])
        XCTAssertFalse(off.isCompact || off.alignsWidths || off.showsNotes || off.colorsFreeTopics)
    }

    func testGlobalFontAndLineWidthGoOverTheThemeAndUnderTheTopic() {
        var sheet = sheet()
        sheet.rootTopic.update(id: "b") { $0.style = TopicStyle(properties: ["fo:font-family": .string("Menlo")]) }
        sheet.globalFont = "Kaiti TC"
        sheet.globalLineWidth = 8
        XCTAssertNil(sheet.rootTopic.find(id: "b")?.style, "setting one for all takes back single ones")
        sheet.rootTopic.update(id: "c") {
            $0.style = TopicStyle(properties: ["fo:font-family": .string("Menlo"), "line-width": .string("1pt")])
        }
        let styles = SheetStyles(sheet: sheet)
        XCTAssertEqual(styles["r"].fontFamily, "Kaiti TC")
        XCTAssertEqual(styles["b"].fontFamily, "Kaiti TC")
        XCTAssertEqual(styles["c"].fontFamily, "Menlo")
        XCTAssertEqual(styles["r"].line.width, 8)
        XCTAssertEqual(styles["a"].line.width, 8)
        XCTAssertEqual(styles["c"].line.width, 1)
    }

    func testBranchColorsOffAndOnAgain() {
        var sheet = sheet()
        let before = SheetStyles(sheet: sheet)
        XCTAssertNotEqual(before["a"].branchColor, before["b"].branchColor)
        sheet.branchColors = []
        let plain = SheetStyles(sheet: sheet)
        XCTAssertEqual(plain["a"].branchColor, plain["b"].branchColor)
        XCTAssertEqual(plain["a"].branchColor, Themes.classic.centralColor)
        sheet.branchColors = sheet.suggestedBranchColors
        XCTAssertEqual(SheetStyles(sheet: sheet)["b"].branchColor, before["b"].branchColor)
    }

    func testFreeTopicsTakeBranchColors() {
        var sheet = sheet()
        XCTAssertEqual(SheetStyles(sheet: sheet)["f"].fill, SheetStyles(sheet: sheet)["g"].fill)
        sheet.colorsFreeTopics = true
        let styles = SheetStyles(sheet: sheet)
        XCTAssertEqual(styles["f"].fill, Themes.classic.branchColors[0])
        XCTAssertEqual(styles["g"].fill, Themes.classic.branchColors[1])
    }

    func testCompactIsSmaller() {
        var sheet = sheet()
        let engine = LayoutEngine(), wide = engine.layout(sheet: sheet, measurer: EstimatedMeasurer()).bounds
        sheet.isCompact = true
        let small = engine.layout(sheet: sheet, measurer: EstimatedMeasurer()).bounds
        XCTAssertLessThan(small.size.width, wide.size.width)
        XCTAssertTrue(SheetStyles(sheet: sheet)["a1"].isCompact)
    }

    func testEqualWidthsPerLevel() {
        var sheet = sheet()
        sheet.alignsWidths = true
        var frames = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer()).frames
        XCTAssertEqual(Set(["a", "b", "c", "d"].map { frames[$0]!.size.width }).count, 1)
        XCTAssertEqual(frames["a1"]!.size.width, frames["a2"]!.size.width)
        XCTAssertNotEqual(frames["a"]!.size.width, frames["a1"]!.size.width)
        XCTAssertNotEqual(frames["f"]!.size.width, frames["g"]!.size.width, "free topics have no level")
        // A width set by hand counts for the whole level.
        sheet.rootTopic.update(id: "c") { $0.rawFields["customWidth"] = .number(222) }
        frames = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer()).frames
        XCTAssertEqual(frames["a"]!.size.width, 222)
        XCTAssertEqual(sheet.level(of: "a2"), ["a1", "a2"])
        XCTAssertEqual(sheet.level(of: "f"), [])
        // Cells of a table keep the width of their column.
        sheet.rootTopic.structureClass = StructureType.treeTable.defaultStructureClass
        XCTAssertFalse(LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer()).frames.isEmpty)
    }

    func testNotesDisplay() {
        var sheet = sheet()
        sheet.rootTopic.update(id: "a") { $0.note = Note(plainText: "內容") }
        sheet.rootTopic.update(id: "b") { $0.note = Note(plainText: "內容"); $0.rawFields["notesDisplay"] = .string("block") }
        var styles = SheetStyles(sheet: sheet)
        XCTAssertFalse(styles["a"].showsNote)
        XCTAssertTrue(styles["b"].showsNote, "a topic may differ from the sheet")
        sheet.showsNotes = true
        styles = SheetStyles(sheet: sheet)
        XCTAssertTrue(styles["a"].showsNote && styles["b"].showsNote)
        XCTAssertFalse(styles["c"].showsNote, "no note, nothing to show")
    }

    func testWatermarkCoversAnAreaWithoutGapsOrDuplicates() {
        var mark = Watermark(text: "機密")
        mark.degrees = 0
        let size = LayoutSize(width: 44, height: 28)
        let area = LayoutRect(origin: LayoutPoint(x: -500, y: -400), size: LayoutSize(width: 1000, height: 800))
        let all = mark.centers(in: area, size: size)
        XCTAssertTrue(all.contains(LayoutPoint(x: 0, y: 0)))
        XCTAssertTrue(all.contains(LayoutPoint(x: 57, y: 118)), "every other row is shifted by half a step")
        XCTAssertEqual(Set(all.map { "\($0.x),\($0.y)" }).count, all.count)
        // The same copies whatever part of the map is looked at.
        let part = mark.centers(in: LayoutRect(origin: LayoutPoint(x: 100, y: 100),
                                               size: LayoutSize(width: 200, height: 200)), size: size)
        XCTAssertFalse(part.isEmpty)
        XCTAssertTrue(part.allSatisfy(all.contains))
        XCTAssertNil(Watermark(content: ["kind": .string("none")]))
        XCTAssertEqual(Watermark(text: "x").color(on: "#FFFFFF"), "#D9DDE5")
    }

    func testBranchesKeepTheirSideInAnUnbalancedMap() throws {
        let split = MindMapSplit(childIds: ["a", "b", "c", "d", "e"], count: 3)
        XCTAssertEqual(split.updated(for: ["a", "b", "c", "x", "d", "e"]), 4)
        XCTAssertEqual(split.updated(for: ["a", "x", "b", "c", "d", "e"]), 4)
        XCTAssertEqual(split.updated(for: ["a", "b", "c", "d", "e", "x"]), 3)
        XCTAssertEqual(split.updated(for: ["a", "c", "d", "e"]), 2)
        XCTAssertEqual(split.updated(for: ["d", "e"]), 0)
        XCTAssertEqual(split.updated(for: ["b", "c", "d", "a", "e"]), 2, "dragged to the left side")
        XCTAssertEqual(split.updated(for: ["e", "a", "b", "c", "d"]), 4, "dragged to the right side")
        XCTAssertEqual(split.updated(for: ["b", "a", "c", "e", "d"]), 3)
        XCTAssertEqual(MindMapSplit(childIds: [], count: 0).updated(for: ["a"]), 1)
        XCTAssertEqual(MindMapSplit(childIds: ["a", "b", "c"], count: 3).updated(for: ["a", "b", "c", "x"]), 3)

        var sheet = sheet(Topic.unbalancedMap)
        sheet.rootTopic.storedRightNumber = 3
        let read = try roundTrip(sheet)
        XCTAssertEqual(read.rootTopic.storedRightNumber, 3)
        let frames = LayoutEngine().layout(sheet: read, measurer: EstimatedMeasurer()).frames
        XCTAssertEqual(["a", "b", "c", "d"].map { frames[$0]!.center.x > 0 }, [true, true, true, false])
    }

    /// Seen in Xmind: what a boundary encloses stays on one side, and the
    /// left side runs upwards in unbalanced maps as well.
    func testABoundaryIsNotDividedBetweenTheSides() {
        for structure in ["org.xmind.ui.map.clockwise", Topic.unbalancedMap] {
            var sheet = sheet(structure)
            sheet.rootTopic.storedRightNumber = 1
            sheet.rootTopic.boundaries = [Boundary(id: "box", title: "", range: "(0,1)")]
            let result = LayoutEngine(keeping: ["r": MindMapSplit(childIds: ["a", "b", "c", "d"], count: 1)])
                .layout(sheet: sheet, measurer: EstimatedMeasurer())
            XCTAssertEqual(["a", "b", "c", "d"].map { result.frames[$0]!.center.x > 0 }, [true, true, false, false])
            XCTAssertLessThan(result.frames["d"]!.minY, result.frames["c"]!.minY)
            let fresh = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer())
            XCTAssertEqual(fresh.frames["a"]!.center.x > 0, fresh.frames["b"]!.center.x > 0)
        }
    }

    func testOneColourKeepsReadableText() {
        var sheet = sheet()
        sheet.branchColors = []
        XCTAssertEqual(sheet.themeProperty("subTopic", "fo:color"), "#1F2430")
        XCTAssertEqual(SheetStyles(sheet: sheet.withBackground("#101010"))["a1"].textColor, "#FFFFFF")
        sheet.branchColors = sheet.suggestedBranchColors
        XCTAssertEqual(sheet.themeProperty("subTopic", "fo:color"), "inherited")
    }
}
