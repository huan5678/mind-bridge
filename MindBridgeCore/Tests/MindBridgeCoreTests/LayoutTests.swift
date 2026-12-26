import XCTest
@testable import MindBridgeCore

final class LayoutTests: XCTestCase {
    private let measurer = EstimatedMeasurer()
    private let engine = LayoutEngine()

    private func branch(_ title: String, children: Int) -> Topic {
        Topic(title: title,
              children: (0..<children).map { Topic(title: "\(title)-\($0)") })
    }

    private func assertNoOverlaps(_ result: LayoutResult,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let frames = Array(result.frames.values)
        for i in frames.indices {
            for j in frames.indices where j > i {
                XCTAssertFalse(frames[i].intersects(frames[j]),
                               "frames \(i) and \(j) overlap", file: file, line: line)
            }
        }
    }

    func testMindMapBalancesBothSides() {
        let root = Topic(title: "中心",
                         children: [branch("A", children: 3), branch("B", children: 1),
                                    branch("C", children: 3), branch("D", children: 1),
                                    branch("E", children: 2), branch("F", children: 2)],
                         structureClass: "org.xmind.ui.map.clockwise")
        let sheet = Sheet(title: "S", rootTopic: root)
        let result = engine.layout(sheet: sheet, measurer: measurer)

        let rootFrame = result.frames[root.id]!
        XCTAssertEqual(rootFrame.center.x, 0, accuracy: 0.001)
        XCTAssertEqual(rootFrame.center.y, 0, accuracy: 0.001)

        let right = root.children.filter { result.frames[$0.id]!.center.x > 0 }
        let left = root.children.filter { result.frames[$0.id]!.center.x < 0 }
        XCTAssertFalse(right.isEmpty)
        XCTAssertFalse(left.isEmpty)
        // Balance: side heights within one branch height of each other.
        func sideHeight(_ topics: [Topic]) -> Double {
            let frames = topics.flatMap { topic -> [LayoutRect] in
                var collected: [LayoutRect] = []
                topic.walk { if let f = result.frames[$0.id] { collected.append(f) } }
                return collected
            }
            return (frames.map { $0.maxY }.max() ?? 0) - (frames.map { $0.minY }.min() ?? 0)
        }
        XCTAssertLessThan(abs(sideHeight(right) - sideHeight(left)), 160)
        // Every visible topic has a frame and a connector to its parent.
        XCTAssertEqual(result.frames.count, 1 + 6 + 12)
        XCTAssertEqual(result.connectors.count, 6 + 12)
        assertNoOverlaps(result)
    }

    func testMindMapRunsClockwiseFromTopRight() {
        let children = (0..<4).map { branch("分支\($0)", children: 2) }
        let result = engine.layout(
            sheet: Sheet(title: "S", rootTopic: Topic(title: "中心", children: children)),
            measurer: measurer)
        let centers = children.map { result.frames[$0.id]!.center }
        XCTAssertTrue(centers[0].x > 0 && centers[0].y < 0) // top right
        XCTAssertTrue(centers[1].x > 0 && centers[1].y > 0) // bottom right
        XCTAssertTrue(centers[2].x < 0 && centers[2].y > 0) // bottom left
        XCTAssertTrue(centers[3].x < 0 && centers[3].y < 0) // top left
    }

    func testLogicGrowsRightward() {
        var root = Topic(title: "根", children: [branch("A", children: 2),
                                                 branch("B", children: 2)])
        root.structure = .logic
        let result = engine.layout(sheet: Sheet(title: "S", rootTopic: root),
                                   measurer: measurer)
        let rootFrame = result.frames[root.id]!
        for child in root.children {
            XCTAssertGreaterThan(result.frames[child.id]!.minX, rootFrame.maxX)
            for grandchild in child.children {
                XCTAssertGreaterThan(result.frames[grandchild.id]!.minX,
                                     result.frames[child.id]!.maxX)
            }
        }
        assertNoOverlaps(result)
    }

    func testOrgChartGrowsDownward() {
        var root = Topic(title: "總經理", children: [branch("研發", children: 2),
                                                     branch("業務", children: 3),
                                                     branch("財務", children: 1)])
        root.structure = .orgChart
        let result = engine.layout(sheet: Sheet(title: "S", rootTopic: root),
                                   measurer: measurer)
        let rootFrame = result.frames[root.id]!
        for child in root.children {
            XCTAssertGreaterThan(result.frames[child.id]!.minY, rootFrame.maxY)
        }
        // Children ordered left to right.
        let centers = root.children.map { result.frames[$0.id]!.center.x }
        XCTAssertEqual(centers, centers.sorted())
        assertNoOverlaps(result)
    }

    func testCollapsedBranchHidesChildren() {
        var collapsed = branch("收合", children: 3)
        collapsed.collapsed = true
        let root = Topic(title: "中心", children: [collapsed, branch("展開", children: 1)])
        let result = engine.layout(sheet: Sheet(title: "S", rootTopic: root),
                                   measurer: measurer)
        XCTAssertNotNil(result.frames[collapsed.id])
        for child in collapsed.children {
            XCTAssertNil(result.frames[child.id])
            XCTAssertTrue(result.hiddenTopicIds.contains(child.id))
        }
        XCTAssertFalse(result.connectors.contains { $0.fromId == collapsed.id })
        assertNoOverlaps(result)
    }

    func testMixedBranchStructure() {
        var orgBranch = branch("組織", children: 2)
        orgBranch.structure = .orgChart
        let root = Topic(title: "中心", children: [orgBranch, branch("一般", children: 2)])
        let result = engine.layout(sheet: Sheet(title: "S", rootTopic: root),
                                   measurer: measurer)
        // Org branch children sit below the branch topic, whichever side
        // the branch landed on.
        let branchFrame = result.frames[orgBranch.id]!
        for child in orgBranch.children {
            XCTAssertGreaterThan(result.frames[child.id]!.minY, branchFrame.maxY)
        }
        assertNoOverlaps(result)
    }

    func testFreeTopicUsesStoredPosition() throws {
        let workbook = try XMindParser().parse(
            data: Fixtures.sampleData("sample-modern.xmind"))
        let result = engine.layout(sheet: workbook.sheets[0], measurer: measurer)
        let freeFrame = result.frames["t-free"]!
        XCTAssertEqual(freeFrame.center.x, 420, accuracy: 0.001)
        XCTAssertEqual(freeFrame.center.y, -180, accuracy: 0.001)
        XCTAssertNotNil(result.frames["t-free-1"])
        // Collapsed 技術選型 children hidden.
        XCTAssertNil(result.frames["t-tech-1"])
        XCTAssertTrue(result.hiddenTopicIds.contains("t-tech-1"))
    }

    func testConnectorEndpointsTouchFrames() {
        let root = Topic(title: "中心", children: [branch("A", children: 2),
                                                   branch("B", children: 2)])
        let result = engine.layout(sheet: Sheet(title: "S", rootTopic: root),
                                   measurer: measurer)
        for connector in result.connectors {
            let parent = result.frames[connector.fromId]!
            let child = result.frames[connector.toId]!
            if connector.kind == .central {
                // Hidden behind the topic up to its edge.
                XCTAssertGreaterThan(connector.start.x, parent.minX)
                XCTAssertLessThan(connector.start.x, parent.maxX)
                XCTAssertEqual(connector.start.y, parent.center.y)
            } else {
                XCTAssertTrue(connector.start.x == parent.minX || connector.start.x == parent.maxX
                              || connector.start.x == parent.center.x)
            }
            XCTAssertTrue(connector.end.x == child.minX || connector.end.x == child.maxX
                          || connector.end.x == child.center.x)
        }
    }
}
