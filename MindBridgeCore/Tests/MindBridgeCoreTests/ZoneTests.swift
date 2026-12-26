import XCTest
@testable import MindBridgeCore

final class ZoneTests: XCTestCase {
    private func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> LayoutRect {
        LayoutRect(origin: LayoutPoint(x: x, y: y), size: LayoutSize(width: w, height: h))
    }

    private func sheet(_ zones: [Zone]) -> Sheet {
        var root = Topic(id: "r", title: "R", children: [Topic(id: "a", title: "A")])
        root.detachedChildren = [Topic(id: "f1", title: "F1", position: TopicPosition(x: -300, y: 260)),
                                 Topic(id: "f2", title: "F2", children: [Topic(id: "g", title: "G")],
                                       position: TopicPosition(x: 200, y: 300))]
        return Sheet(id: "s", title: "S", rootTopic: root, zones: zones)
    }

    /// The shape Xmind writes, checked against its own reader.
    func testRoundTripKeepsXmindsFields() throws {
        let json = """
        [{"id":"s","class":"sheet","title":"S","rootTopic":{"id":"r","class":"topic","title":"R",
          "children":{"detached":[{"id":"f1","title":"F","position":{"x":10,"y":20}}]}},
          "zones":[{"id":"z","class":"zone","title":"Z","position":{"x":-400,"y":220},"size":{"width":300,"height":160},
            "items":["f1"],"folded":true,"lockRatio":true,"autoFitContent":false,
            "style":{"id":"x","properties":{"border-line-color":"#3B82F6","border-line-pattern":"dash"}}}]}]
        """
        let book = try XMindParser().parse(entries: [ZipEntry(name: "content.json", data: Data(json.utf8))])
        let zone = try XCTUnwrap(book.sheets[0].zones.first)
        XCTAssertEqual(zone.frame, rect(-400, 220, 300, 160))
        XCTAssertTrue(zone.isFolded)
        XCTAssertEqual(book.sheets[0].style(of: zone).color, "#3B82F6")
        XCTAssertEqual(book.sheets[0].style(of: zone).pattern, .dash)
        let written = try XCTUnwrap(XMindWriter().makeEntries(book).first { $0.name == "content.json" })
        XCTAssertEqual(try JSONCodec.parse(written.data).arrayValue?[0]["zones"],
                       try JSONCodec.parse(Data(json.utf8)).arrayValue?[0]["zones"])
    }

    func testMovingTakesTopicsAlongAndDroppingAssigns() {
        var sheet = sheet([Zone(id: "z", title: "Z", frame: rect(-400, 220, 300, 160), topicIds: ["f1"])])
        sheet.moveZone(id: "z", dx: 50, dy: -10)
        XCTAssertEqual(sheet.rootTopic.detachedChildren[0].position, TopicPosition(x: -250, y: 250))
        XCTAssertEqual(sheet.rootTopic.detachedChildren[1].position, TopicPosition(x: 200, y: 300))
        // Into the zone, and the other one out of it.
        sheet.assignZones(to: ["f1", "f2"], centers: ["f1": LayoutPoint(x: 900, y: 0), "f2": LayoutPoint(x: -300, y: 300)])
        XCTAssertEqual(sheet.zones[0].topicIds, ["f2"])
        // Attached topics and deleted ones are in no zone.
        sheet.zones[0].topicIds = ["a", "f2", "gone", "f2"]
        sheet.tidyZones()
        XCTAssertEqual(sheet.zones[0].topicIds, ["f2"])
    }

    func testFoldingHidesAndFittingFollowsTheContents() throws {
        let zone = Zone(id: "z", title: "Z", frame: rect(100, 200, 100, 100), topicIds: ["f2"], fitsContent: true)
        let open = LayoutEngine().layout(sheet: sheet([zone]), measurer: EstimatedMeasurer())
        let topic = try XCTUnwrap(open.frames["f2"]), child = try XCTUnwrap(open.frames["g"])
        XCTAssertEqual(open.zones[0].frame.minX, topic.minX - 20)
        XCTAssertEqual(open.zones[0].frame.maxX, child.maxX + 20)
        XCTAssertGreaterThanOrEqual(open.bounds.maxY, open.zones[0].frame.maxY)

        var folded = zone
        folded.isFolded = true
        let closed = LayoutEngine().layout(sheet: sheet([folded]), measurer: EstimatedMeasurer())
        XCTAssertNil(closed.frames["f2"])
        XCTAssertTrue(closed.hiddenTopicIds.isSuperset(of: ["f2", "g"]))
        XCTAssertNotNil(closed.frames["f1"])
    }

    func testACopiedSheetHasZonesOfItsOwn() {
        let copy = sheet([Zone(id: "z", title: "Z", frame: rect(0, 0, 100, 100), topicIds: ["f1"])]).withFreshIds()
        XCTAssertNotEqual(copy.zones[0].id, "z")
        XCTAssertEqual(copy.zones[0].topicIds, [copy.rootTopic.detachedChildren[0].id])
    }
}
