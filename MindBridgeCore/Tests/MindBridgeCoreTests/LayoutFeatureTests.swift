import XCTest
@testable import MindBridgeCore

final class LayoutFeatureTests: XCTestCase {
    private let measurer = EstimatedMeasurer()
    private let engine = LayoutEngine()

    private func branch(_ title: String, children: Int) -> Topic {
        Topic(title: title,
              children: (0..<children).map { Topic(title: "\(title)-\($0)") })
    }

    private func layout(_ root: Topic) -> LayoutResult {
        engine.layout(sheet: Sheet(title: "S", rootTopic: root), measurer: measurer)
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

    private func structuredRoot(_ structure: StructureType,
                                children: [Topic]) -> Topic {
        var root = Topic(title: "根", children: children)
        root.structure = structure
        return root
    }

    // MARK: Timeline

    func testTimelineAlternatesAboveBelowAxis() {
        let children = (0..<6).map { branch("事件\($0)", children: 1) }
        let result = layout(structuredRoot(.timeline, children: children))
        // Order along the axis is preserved, sides alternate.
        let centers = children.map { result.frames[$0.id]!.center }
        XCTAssertEqual(centers.map(\.x), centers.map(\.x).sorted())
        for (index, center) in centers.enumerated() {
            if index % 2 == 0 {
                XCTAssertLessThan(center.y, 0, "child \(index) should be above")
            } else {
                XCTAssertGreaterThan(center.y, 0, "child \(index) should be below")
            }
        }
        let stems = result.connectors.filter { $0.kind == .axisStem }
        XCTAssertEqual(stems.count, 6)
        for stem in stems {
            XCTAssertEqual(stem.start.y, 0, accuracy: 0.001)
        }
        XCTAssertEqual(result.frames.count, 1 + 6 + 6)
        assertNoOverlaps(result)
    }

    // MARK: Fishbone

    func testFishboneHeadRightDiagonalBonesAlternate() {
        let children = ["人", "機", "料", "法", "環"].map { branch($0, children: 2) }
        let root = structuredRoot(.fishbone, children: children)
        let result = layout(root)
        let head = result.frames[root.id]!
        for child in children {
            XCTAssertLessThan(result.frames[child.id]!.maxX, head.minX)
        }
        let centers = children.map { result.frames[$0.id]!.center }
        XCTAssertEqual(centers.map(\.x), centers.map(\.x).sorted())
        for (index, center) in centers.enumerated() {
            XCTAssertEqual(center.y < 0, index % 2 == 0)
        }
        let bones = result.connectors.filter { $0.kind == .diagonal }
        XCTAssertEqual(bones.count, 5)
        for bone in bones {
            XCTAssertEqual(bone.start.y, 0, accuracy: 0.001)
            XCTAssertGreaterThan(bone.start.x, bone.end.x) // leans to head
        }
        assertNoOverlaps(result)
    }

    // MARK: Tree table

    func testTreeTableRowsAndAlignedColumns() {
        let a = Topic(title: "很長的分類名稱甲", children: [
            Topic(title: "甲一", children: [Topic(title: "甲一細項")]),
            Topic(title: "甲二"),
        ])
        let b = Topic(title: "乙", children: [
            Topic(title: "乙一比較長一點", children: [Topic(title: "乙一細項")]),
            Topic(title: "乙二"),
        ])
        let result = layout(structuredRoot(.treeTable, children: [a, b]))
        // Depth columns align across rows despite different title widths.
        XCTAssertEqual(result.frames[a.id]!.minX, result.frames[b.id]!.minX,
                       accuracy: 0.001)
        let grandchildren = a.children + b.children
        let grandchildX = result.frames[grandchildren[0].id]!.minX
        for grandchild in grandchildren {
            XCTAssertEqual(result.frames[grandchild.id]!.minX, grandchildX,
                           accuracy: 0.001)
            XCTAssertGreaterThan(grandchildX, result.frames[a.id]!.maxX)
        }
        let greatX = result.frames[a.children[0].children[0].id]!.minX
        XCTAssertEqual(greatX,
                       result.frames[b.children[0].children[0].id]!.minX,
                       accuracy: 0.001)
        XCTAssertGreaterThan(greatX, grandchildX)
        // Rows: all of A's subtree above all of B's subtree.
        func maxY(_ topic: Topic) -> Double {
            var value = -Double.infinity
            topic.walk { value = max(value, result.frames[$0.id]!.maxY) }
            return value
        }
        func minY(_ topic: Topic) -> Double {
            var value = Double.infinity
            topic.walk { value = min(value, result.frames[$0.id]!.minY) }
            return value
        }
        XCTAssertLessThan(maxY(a), minY(b))
        XCTAssertTrue(result.connectors.allSatisfy { $0.kind == .elbow })
        assertNoOverlaps(result)
    }

    // MARK: Matrix

    func testMatrixGridArrangement() {
        let children = (0..<6).map { Topic(title: "格\($0)") }
        let root = structuredRoot(.matrix, children: children)
        let result = layout(root)
        let frames = children.map { result.frames[$0.id]! }
        // 3 columns x 2 rows: first row shares y, x increases; second row below.
        XCTAssertEqual(frames[0].minY, frames[1].minY, accuracy: 0.001)
        XCTAssertEqual(frames[1].minY, frames[2].minY, accuracy: 0.001)
        XCTAssertLessThan(frames[0].minX, frames[1].minX)
        XCTAssertLessThan(frames[1].minX, frames[2].minX)
        XCTAssertGreaterThan(frames[3].minY, frames[0].maxY)
        XCTAssertEqual(frames[3].minX, frames[0].minX, accuracy: 0.001)
        // Root above the grid.
        XCTAssertLessThan(result.frames[root.id]!.maxY, frames[0].minY)
        assertNoOverlaps(result)
    }

    func testMatrixWithSubtreesAlignsCells() {
        let children = [branch("A", children: 3), branch("B", children: 1),
                        branch("C", children: 2), branch("D", children: 1)]
        let result = layout(structuredRoot(.matrix, children: children))
        // 2x2 grid: subtree blocks in a row share the cell top edge
        // (branch roots sit at their own subtree's vertical centre),
        // and the second row starts below the first row's blocks.
        func blockTop(_ topic: Topic) -> Double {
            var value = Double.infinity
            topic.walk { value = min(value, result.frames[$0.id]!.minY) }
            return value
        }
        func blockBottom(_ topic: Topic) -> Double {
            var value = -Double.infinity
            topic.walk { value = max(value, result.frames[$0.id]!.maxY) }
            return value
        }
        XCTAssertEqual(blockTop(children[0]), blockTop(children[1]),
                       accuracy: 0.001)
        XCTAssertGreaterThan(blockTop(children[2]),
                             max(blockBottom(children[0]),
                                 blockBottom(children[1])))
        XCTAssertEqual(result.frames.count, 1 + 4 + 7)
        assertNoOverlaps(result)
    }

    // MARK: Brace / tree vs logic

    func testBraceTighterThanLogicWithBraceConnectors() {
        let children = (0..<4).map { branch("項\($0)", children: 1) }
        let brace = layout(structuredRoot(.brace, children: children))
        let logic = layout(structuredRoot(.logic, children: children))
        XCTAssertLessThan(brace.bounds.size.height, logic.bounds.size.height)
        let arms = brace.connectors.filter { $0.fromId == brace.connectors[0].fromId }
        XCTAssertFalse(arms.isEmpty)
        XCTAssertTrue(brace.connectors.contains { $0.kind == .brace })
        XCTAssertTrue(logic.connectors.allSatisfy { $0.kind == .bezier })
        assertNoOverlaps(brace)
    }

    func testTreeElbowConnectorsWithVerticalSpine() {
        let children = [branch("A", children: 2), branch("B", children: 2)]
        let root = structuredRoot(.tree, children: children)
        let result = layout(root)
        XCTAssertFalse(result.connectors.isEmpty)
        for connector in result.connectors {
            XCTAssertEqual(connector.kind, .elbow)
            XCTAssertEqual(connector.control1.x, connector.control2.x,
                           accuracy: 0.001)
            let parent = result.frames[connector.fromId]!
            let child = result.frames[connector.toId]!
            XCTAssertGreaterThan(child.minX, parent.maxX)
            XCTAssertGreaterThan(connector.control1.x, parent.maxX)
            XCTAssertLessThan(connector.control1.x, child.minX)
        }
        assertNoOverlaps(result)
    }

    // MARK: Mixed structures + collapsing in new structures

    func testMixedTimelineAndFishboneBranchesInMindMap() {
        var timeline = branch("時程", children: 4)
        timeline.structure = .timeline
        var fishbone = branch("問題", children: 4)
        fishbone.structure = .fishbone
        var table = branch("表格", children: 3)
        table.structure = .treeTable
        var matrix = branch("矩陣", children: 4)
        matrix.structure = .matrix
        let root = Topic(title: "中心",
                         children: [timeline, fishbone, table, matrix,
                                    branch("一般", children: 2)])
        let result = layout(root)
        XCTAssertEqual(result.frames.count, 1 + 5 + 4 + 4 + 3 + 4 + 2)
        XCTAssertTrue(result.connectors.contains { $0.kind == .axisStem })
        XCTAssertTrue(result.connectors.contains { $0.kind == .diagonal })
        assertNoOverlaps(result)
    }

    func testCollapsedHidesInNewStructures() {
        for structure in [StructureType.timeline, .fishbone, .treeTable, .matrix] {
            var collapsed = branch("收合", children: 3)
            collapsed.collapsed = true
            let root = structuredRoot(structure,
                                      children: [collapsed, branch("展開", children: 1)])
            let result = layout(root)
            XCTAssertNotNil(result.frames[collapsed.id], "\(structure)")
            for child in collapsed.children {
                XCTAssertNil(result.frames[child.id], "\(structure)")
                XCTAssertTrue(result.hiddenTopicIds.contains(child.id), "\(structure)")
            }
            assertNoOverlaps(result)
        }
    }
}
