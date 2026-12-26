import XCTest
@testable import MindBridgeCore

final class NavigationTests: XCTestCase {
    private func branch(_ name: String, _ children: Int) -> Topic {
        Topic(id: name, title: name, children: (0..<children).map { Topic(id: "\(name)\($0)", title: "子主題 \($0)") })
    }

    private func layout(_ root: Topic, keeping: [String: MindMapSplit] = [:]) -> LayoutResult {
        LayoutEngine(keeping: keeping).layout(sheet: Sheet(rootTopic: root), measurer: EstimatedMeasurer())
    }

    /// Keys as "u d l r".
    private func walk(_ root: Topic, from start: String, _ keys: String) -> [String?] {
        let result = layout(root), sheet = Sheet(rootTopic: root)
        var id: String? = start
        return keys.map { key in
            id = id.flatMap { result.neighbor(of: $0, key == "u" ? .up : key == "d" ? .down
                                              : key == "l" ? .left : .right, in: sheet) }
            return id
        }
    }

    func testMindMap() {
        var root = Topic(id: "r", title: "中心", children: [branch("A", 3), branch("B", 3), branch("C", 3), branch("D", 3)])
        // A wide sibling must not be skipped, a callout not be in the way.
        root.children[0].children[1].title = String(repeating: "很長的標題", count: 8)
        root.callouts = [Topic(id: "note", title: "標註")]
        XCTAssertEqual(walk(root, from: "A0", "ddd"), ["A1", "A2", "B0"])
        let right = walk(root, from: "r", "rrr")
        XCTAssertTrue(["A", "B"].contains(right[0]))
        XCTAssertNotNil(right[1])
        XCTAssertNil(right[2]) // nothing beyond a leaf
        XCTAssertEqual(walk(root, from: "A1", "ll"), ["A", "r"])
        XCTAssertEqual(walk(root, from: "A", "du"), ["B", "A"])
        XCTAssertEqual(walk(root, from: "C1", "rr"), ["C", "r"]) // left side
    }

    func testOtherStructures() {
        for (structure, start, keys, expected) in [
            (StructureType.orgChart, "A", "rdu", ["B", "B0", "B"]),
            (.tree, "A", "ddu", ["A0", "A1", "A0"]),
            (.timeline, "A", "rl", ["B", "A"]),
            (.logic, "r", "rrl", ["A", "A0", "A"]),
        ] {
            var root = Topic(id: "r", title: "中心", children: [branch("A", 2), branch("B", 1)])
            root.structure = structure
            let result = walk(root, from: start, keys)
            if structure == .logic {
                XCTAssertNotNil(result[2], "\(structure)")
            } else {
                XCTAssertEqual(result, expected, "\(structure)")
            }
        }
    }

    /// Sides of the main branches: true = left.
    private func sides(_ result: LayoutResult) -> [Bool] {
        ["A", "B", "C", "D"].map { result.frames[$0]!.center.x < 0 }
    }

    func testBranchesStayOnTheirSide() {
        var root = Topic(id: "r", title: "中心", children: [branch("A", 3), branch("B", 3), branch("C", 3), branch("D", 3)])
        let before = layout(root)
        root.children[3].collapsed = true
        XCTAssertEqual(sides(layout(root)), sides(before)) // also without a hint
        root.children[3].collapsed = false
        root.children[0].children += (0..<9).map { Topic(id: "x\($0)", title: "x") }
        XCTAssertNotEqual(sides(layout(root)), sides(before))
        XCTAssertEqual(sides(layout(root, keeping: before.splits)), sides(before))
        // Until a main branch is added.
        root.children.append(branch("E", 1))
        XCTAssertNotEqual(layout(root, keeping: before.splits).splits["r"]?.childIds, before.splits["r"]?.childIds)
    }

    func testStoredRightNumber() {
        var root = Topic(id: "r", title: "中心", children: [branch("A", 3), branch("B", 3), branch("C", 3), branch("D", 3)])
        root.structureClass = "org.xmind.ui.map.unbalanced"
        root.rawFields["extensions"] = .array([.object([
            "provider": .string("org.xmind.ui.map.unbalanced"),
            "content": .array([.object(["name": .string("right-number"), "content": .string("3")])]),
        ])])
        XCTAssertEqual(sides(layout(root)), [false, false, false, true])
    }
}

final class FreeTopicTests: XCTestCase {
    func testFreeTopicsMakeWay() {
        var root = Topic(id: "r", title: "中心", children: (0..<6).map { Topic(id: "\($0)", title: "分支主題") })
        root.structure = .logic
        root.detachedChildren = [Topic(id: "low", title: "自由", position: TopicPosition(x: 150, y: 20)),
                                 Topic(id: "high", title: "自由", position: TopicPosition(x: 150, y: -20)),
                                 Topic(id: "away", title: "自由", position: TopicPosition(x: 900, y: 0))]
        func overlaps(_ sheet: Sheet) -> Set<String> {
            let frames = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer()).frames
            return Set(["low", "high", "away"].filter { id in
                frames.contains { $0.key != id && $0.value.intersects(frames[id]!) }
            })
        }
        var sheet = Sheet(rootTopic: root)
        XCTAssertEqual(overlaps(sheet), [])
        let frames = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer()).frames
        XCTAssertGreaterThan(frames["low"]!.minY, 0)
        XCTAssertLessThan(frames["high"]!.maxY, 0)
        XCTAssertEqual(frames["away"]!.center.y, 0, accuracy: 0.001)
        sheet.allowsOverlap = true
        XCTAssertFalse(overlaps(sheet).isEmpty)
    }
}
