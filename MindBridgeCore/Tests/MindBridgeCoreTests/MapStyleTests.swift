import XCTest
@testable import MindBridgeCore

final class MapStyleTests: XCTestCase {
    private func sheet() -> Sheet {
        var root = Topic(id: "r", title: "R", children: ["A", "B", "C"].map { Topic(id: $0, title: $0, children: [Topic(id: $0 + "1", title: "x")]) })
        root.style = TopicStyle(id: "s", properties: ["shape-class": .string(TopicShape.star.shapeClass)])
        // Two of three branches agree on the outline, none on the colour.
        for (index, color) in ["#FF0000", "#00FF00", "#0000FF"].enumerated() {
            root.children[index].style = TopicStyle(id: "s", properties: ["svg:fill": .string(color)])
            if index < 2 { root.children[index].style?.properties["shape-class"] = .string(TopicShape.capsule.shapeClass) }
        }
        var sheet = Themes.ocean.applied(to: Sheet(id: "s", title: "S", rootTopic: root))
        sheet.globalFont = "Kaiti TC"
        return sheet
    }

    private var plain: Sheet {
        Sheet(id: "p", title: "P", rootTopic: Topic(id: "q", title: "Q", children: [Topic(id: "K", title: "K", children: [Topic(id: "K1", title: "K1")])]))
    }

    func testTakenFromAMapAndPutOnAnother() {
        let source = sheet(), style = MapStyle(name: "我的", from: source)
        let styles = SheetStyles(sheet: style.applied(to: plain)), before = SheetStyles(sheet: source)
        XCTAssertEqual(styles["q"].shape, .star)
        XCTAssertEqual(styles["K"].shape, .capsule)
        XCTAssertEqual(styles["K"].fill, Themes.ocean.branchColors[0], "no colour most branches share")
        XCTAssertEqual(styles["K1"].fontFamily, "Kaiti TC")
        XCTAssertEqual(styles.background, before.background)
        XCTAssertNil(style.applied(to: plain).globalFont, "part of the style now, not a setting over it")
        XCTAssertEqual(styles["K1"].line, before["A1"].line)
    }

    func testStylesByHandStayUnlessReset() {
        var target = plain
        target.rootTopic.children[0].style = TopicStyle(id: "s", properties: ["svg:fill": .string("#123456")])
        let style = MapStyle(name: "我的", from: sheet())
        XCTAssertEqual(SheetStyles(sheet: style.applied(to: target))["K"].fill, "#123456")
        XCTAssertEqual(SheetStyles(sheet: style.applied(to: target, resettingTopics: true))["K"].fill, Themes.ocean.branchColors[0])
    }

    func testBackgroundSetByHandGivesWay() {
        var target = Themes.forest.applied(to: plain)
        target.rawFields["style"] = .object(["id": .string("x"), "properties": .object(["svg:fill": .string("#ABCDEF")])])
        XCTAssertEqual(MapStyle(name: "x", from: target).applied(to: plain).themeBackgroundColor, "#ABCDEF")
        XCTAssertEqual(MapStyle(name: "x", from: sheet()).applied(to: target).themeBackgroundColor, Themes.ocean.backgroundColor)
    }

    func testFiles() throws {
        let styles = [MapStyle(name: "一", from: sheet()), MapStyle(name: "二", from: Themes.warm.applied(to: plain))]
        XCTAssertEqual(try MapStyle.read(MapStyle.file(styles)), styles)
        // The other kind Xmind reads.
        let old = ##"{"Old one": {"centralTopic": {"properties": {"svg:fill": "#010203"}}, "id": "x"}}"##
        let read = try MapStyle.read(Data(old.utf8))
        XCTAssertEqual(read.map(\.name), ["Old one"])
        XCTAssertEqual(SheetStyles(sheet: read[0].applied(to: plain))["q"].fill, "#010203")
        for bad in ["", "[]", "{}", #"{"a": 1}"#, "PK"] { XCTAssertThrowsError(try MapStyle.read(Data(bad.utf8)), bad) }
        // An id is a folder name.
        let evil = try PureSwiftZip().writeEntries([
            ZipEntry(name: "themes.json", data: Data(#"[{"id":"CUSTOM-../../x","name":""}]"#.utf8)),
            ZipEntry(name: "contents/CUSTOM-../../x/content.json", data: Data(#"{"centralTopic":{"properties":{}}}"#.utf8))])
        XCTAssertFalse(try MapStyle.read(evil)[0].id.contains("/"))
    }
}
