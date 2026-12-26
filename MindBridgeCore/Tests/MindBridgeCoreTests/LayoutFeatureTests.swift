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
                // Table cells share edges, so allow for rounding there.
                let a = frames[i], b = frames[j]
                let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY)
                XCTAssertFalse(overlapX > 0.001 && overlapY > 0.001,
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

    func testTimelineBranchesSitOnAxisWithChildrenAlternating() {
        let children = (0..<6).map { branch("事件\($0)", children: 2) }
        let root = structuredRoot(.timeline, children: children)
        let result = layout(root)
        let frames = children.map { result.frames[$0.id]! }
        XCTAssertEqual(frames.map(\.minX), frames.map(\.minX).sorted())
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.center.y, 0, accuracy: 0.001)
            for child in children[index].children {
                let y = result.frames[child.id]!.center.y
                XCTAssertEqual(y < 0, index % 2 == 0, "children of \(index)")
            }
            // First child reads above the second on both sides.
            XCTAssertLessThan(result.frames[children[index].children[0].id]!.minY,
                              result.frames[children[index].children[1].id]!.minY)
        }
        // The axis is unbroken: root -> branch 0 -> branch 1 -> …
        let axis = result.connectors.filter { $0.kind == .axisStem }
        XCTAssertEqual(axis.count, 6)
        var x = result.frames[root.id]!.maxX
        for (piece, frame) in zip(axis, frames) {
            XCTAssertEqual(piece.start.x, x, accuracy: 0.001)
            XCTAssertEqual(piece.end.x, frame.minX, accuracy: 0.001)
            XCTAssertEqual(piece.start.y, 0, accuracy: 0.001)
            XCTAssertEqual(piece.end.y, 0, accuracy: 0.001)
            x = frame.maxX
        }
        assertNoOverlaps(result)
    }

    // MARK: Fishbone

    func testFishboneHeadLeftWithSpineAndPairedBones() {
        var children = ["人", "機", "料", "法", "環"].map { branch($0, children: 2) }
        // Callouts must neither break the bones nor sit on the spine.
        children[0].callouts = [Topic(id: "above", title: "標註")]
        children[1].callouts = [Topic(id: "below", title: "標註")]
        let root = structuredRoot(.fishbone, children: children)
        let result = layout(root)
        XCTAssertLessThan(result.frames["above"]!.maxY, result.frames[children[0].id]!.minY)
        XCTAssertGreaterThan(result.frames["below"]!.minY, result.frames[children[1].id]!.maxY)
        let head = result.frames[root.id]!
        for (index, child) in children.enumerated() {
            let frame = result.frames[child.id]!
            XCTAssertGreaterThan(frame.minX, head.maxX)
            XCTAssertEqual(frame.center.y < 0, index % 2 == 0)
        }
        let spine = result.connectors.filter { $0.fromId == $0.toId }
        XCTAssertEqual(spine.count, 1)
        XCTAssertEqual(spine[0].start.x, head.maxX, accuracy: 0.001)
        let bones = result.connectors.filter { $0.fromId == root.id && $0.kind == .diagonal }
        XCTAssertEqual(bones.count, 5)
        for bone in bones {
            XCTAssertEqual(bone.start.y, 0, accuracy: 0.001)
            XCTAssertLessThan(bone.start.x, bone.end.x) // leans away from the head
            XCTAssertLessThan(bone.start.x, spine[0].end.x)
        }
        // Children hang off their own bone, between spine and branch.
        for (bone, child) in zip(bones, children) {
            for grandchild in child.children {
                let line = result.connectors.first { $0.toId == grandchild.id }!
                let onBone = bone.start.x + (bone.end.x - bone.start.x)
                    * (line.start.y / bone.end.y)
                XCTAssertEqual(line.start.x, onBone, accuracy: 0.001)
                XCTAssertGreaterThan(result.frames[grandchild.id]!.minX, line.start.x)
            }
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
            XCTAssertEqual(grandchildX, result.frames[a.id]!.maxX, accuracy: 0.001)
        }
        let greatX = result.frames[a.children[0].children[0].id]!.minX
        XCTAssertEqual(greatX,
                       result.frames[b.children[0].children[0].id]!.minX,
                       accuracy: 0.001)
        XCTAssertGreaterThan(greatX, grandchildX)
        // Every topic is a cell and the cells tile the table: no gaps.
        XCTAssertEqual(result.cellTopicIds, Set(result.frames.keys))
        XCTAssertTrue(result.connectors.isEmpty)
        XCTAssertEqual(result.frames[a.id]!.maxY, result.frames[b.id]!.minY, accuracy: 0.001)
        let area = result.frames.values.reduce(0) { $0 + $1.size.width * $1.size.height }
        XCTAssertEqual(area, result.bounds.size.width * result.bounds.size.height,
                       accuracy: 0.01)
        assertNoOverlaps(result)
    }

    // MARK: Matrix

    func testMatrixTitleRowThenOneRowPerBranch() {
        let children = [branch("A", children: 3), branch("B", children: 1),
                        Topic(title: "C")]
        let root = structuredRoot(.matrix, children: children)
        let result = layout(root)
        let title = result.frames[root.id]!
        XCTAssertEqual(title.size.width, result.bounds.size.width, accuracy: 0.001)
        XCTAssertEqual(result.cellTopicIds, Set([root.id] + children.map(\.id)))
        XCTAssertEqual(result.tableBoxes.count, 3)
        var y = title.maxY
        for (child, box) in zip(children, result.tableBoxes) {
            let label = result.frames[child.id]!
            XCTAssertEqual(label.minX, title.minX, accuracy: 0.001)
            XCTAssertEqual(label.minY, y, accuracy: 0.001)
            XCTAssertEqual(box.minX, label.maxX, accuracy: 0.001)
            XCTAssertEqual(box.maxX, title.maxX, accuracy: 0.001)
            for grandchild in child.children {
                let frame = result.frames[grandchild.id]!
                XCTAssertTrue(frame.minX > box.minX && frame.maxX < box.maxX
                              && frame.minY > box.minY && frame.maxY < box.maxY)
            }
            y = label.maxY
        }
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

    func testBraceIsTwoHalvesAroundTheGroup() {
        let children = (0..<3).map { Topic(title: "項\($0)") }
        let root = structuredRoot(.brace, children: children)
        let result = layout(root)
        XCTAssertEqual(result.connectors.map(\.toId), [children[0].id, children[2].id])
        XCTAssertEqual(result.connectors[0].start, result.connectors[1].start)
        XCTAssertEqual(result.connectors[0].end.y, result.frames[children[0].id]!.center.y,
                       accuracy: 0.001)
        XCTAssertEqual(result.connectors[1].end.y, result.frames[children[2].id]!.center.y,
                       accuracy: 0.001)
    }

    func testTreeIsAnIndentedListBelowTheParent() {
        let children = [branch("A", children: 2), branch("B", children: 2)]
        let result = layout(structuredRoot(.tree, children: children))
        XCTAssertEqual(result.connectors.count, 6)
        for connector in result.connectors {
            XCTAssertEqual(connector.kind, .elbow)
            let parent = result.frames[connector.fromId]!
            let child = result.frames[connector.toId]!
            XCTAssertGreaterThan(child.minY, parent.maxY)
            XCTAssertGreaterThan(child.minX, parent.minX)
            XCTAssertEqual(connector.start.y, parent.maxY, accuracy: 0.001)
            XCTAssertEqual(connector.end.x, child.minX, accuracy: 0.001)
        }
        assertNoOverlaps(result)
    }

    // MARK: Every structure

    /// Guards the bug where every structure was drawn as the same map.
    func testEachStructureLooksDifferentAndKeepsRootInPlace() {
        let children = (0..<4).map { branch("分支\($0)", children: 2) }
        var drawings: [String: StructureType] = [:]
        for structure in StructureType.allCases {
            let root = structuredRoot(structure, children: children)
            let result = layout(root)
            XCTAssertEqual(result.frames.count, 1 + 4 + 8, "\(structure)")
            XCTAssertEqual(result.frames[root.id]!.center.x, 0, accuracy: 0.001)
            XCTAssertEqual(result.frames[root.id]!.center.y, 0, accuracy: 0.001)
            assertNoOverlaps(result)
            let drawing = children.map { "\(result.frames[$0.id]!)" }.joined()
            XCTAssertNil(drawings[drawing], "\(structure) looks like another structure")
            drawings[drawing] = structure
        }
    }

    func testElbowPathGoesThroughItsCorners() {
        let connector = Connector(
            fromId: "a", toId: "b", start: LayoutPoint(x: 0, y: 0),
            control1: LayoutPoint(x: 0, y: 50), control2: LayoutPoint(x: 0, y: 50),
            end: LayoutPoint(x: 40, y: 50), kind: .elbow)
        XCTAssertEqual(connector.pathElements, [
            .move(LayoutPoint(x: 0, y: 0)), .line(LayoutPoint(x: 0, y: 42)),
            .curve(LayoutPoint(x: 8, y: 50), control1: LayoutPoint(x: 0, y: 50),
                   control2: LayoutPoint(x: 0, y: 50)),
            .line(LayoutPoint(x: 40, y: 50)),
        ])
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
