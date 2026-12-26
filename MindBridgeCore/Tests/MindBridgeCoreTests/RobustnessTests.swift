import XCTest
@testable import MindBridgeCore

/// Files that must open, or fail with a message, and moves that must not
/// lose anything.
final class RobustnessTests: XCTestCase {
    private func package(_ content: String, manifest: String? = nil) -> [ZipEntry] {
        [ZipEntry(name: "content.json", data: Data(content.utf8))]
            + (manifest.map { [ZipEntry(name: "manifest.json", data: Data($0.utf8))] } ?? [])
    }

    func testTextThatStartsWithCombiningCharactersSurvives() throws {
        let texts = ["\u{FE0F}重要", "\u{301}a", "\u{200D}x", "一\n\u{FE0F}二", "a\r\n\u{301}b", "👩‍👩‍👧 \"\\/"]
        let root = Topic(title: "r", children: texts.map { Topic(title: $0) })
        let data = try XMindWriter().write(Workbook(sheets: [Sheet(rootTopic: root)]))
        let read = try XMindParser().parse(data: data)
        XCTAssertEqual(read.sheets[0].rootTopic.children.map(\.title.unicodeScalars.count),
                       texts.map(\.unicodeScalars.count))
        XCTAssertEqual(read.sheets[0].rootTopic.children.map(\.title), texts)
    }

    func testLenientJSON() throws {
        let crlf = "\u{FEFF}[\r\n {\"rootTopic\": {\"title\": \"\\ud83d x \\ud83d\\ude00\"},\r\n\"n\": 1e999}\r\n]"
        let workbook = try XMindParser().parse(entries: package(crlf))
        XCTAssertEqual(workbook.sheets[0].rootTopic.title, "\u{FFFD} x 😀")
        // Must be readable again.
        _ = try XMindParser().parse(data: XMindWriter().write(workbook))
    }

    func testUnusableFilesThrow() {
        for content in ["[]", "{}", "[1]", "[{\"rootTopic\":", ""] {
            XCTAssertThrowsError(try XMindParser().parse(entries: package(content)), content)
        }
        // Nonsense about how it is encrypted.
        for method in [#""salt":"x""#, #""iteration-count":2e9,"salt":"AAAA""#, #""iteration-count":1,"size":7"#, #""iteration-count":1,"iv":"AA==""#] {
            let locked = package("garbage", manifest: #"{"file-entries":{"content.json":{"encryption-data":{\#(method)}}}}"#)
            XCTAssertThrowsError(try XMindParser().parse(entries: locked)) { XCTAssertEqual($0 as? XMindParseError, .encrypted(hint: "")) }
            XCTAssertThrowsError(try XMindParser().parse(entries: locked, password: "p")) { XCTAssertEqual($0 as? XMindParseError, .wrongPassword) }
        }
    }

    func testDepth() throws {
        func nested(_ levels: Int) -> String {
            "[{\"rootTopic\":" + String(repeating: "{\"title\":\"a\",\"children\":{\"attached\":[", count: levels)
                + "{\"title\":\"end\"}" + String(repeating: "]}}", count: levels) + "}]"
        }
        let deep = try DeepStack.run { () -> Int in
            let workbook = try XMindParser().parse(entries: [ZipEntry(
                name: "content.json", data: Data(nested(400).utf8))])
            var count = 0
            workbook.sheets[0].rootTopic.walk { _ in count += 1 }
            return count
        }
        XCTAssertEqual(deep, 401)
        XCTAssertThrowsError(try JSONCodec.parse(Data(nested(5_000).utf8)))
    }

    func testDuplicateIdsInOneSheetBecomeDistinct() throws {
        let content = "[{\"rootTopic\":{\"id\":\"r\",\"children\":{\"attached\":["
            + "{\"id\":\"x\",\"title\":\"1\"},{\"id\":\"x\",\"title\":\"2\"}]}}}]"
        let root = try XMindParser().parse(entries: package(content)).sheets[0].rootTopic
        XCTAssertEqual(root.children[0].id, "x")
        XCTAssertNotEqual(root.children[1].id, "x")
    }

    // MARK: Moves

    /// A B C D; A has a summary and a boundary of its own, B–C another one.
    private var marked: Topic {
        var root = Topic(id: "r", children: ["A", "B", "C", "D"].map { Topic(id: $0, title: $0) })
        root.boundaries = [Boundary(id: "a", range: "(0,0)"), Boundary(id: "bc", range: "(1,2)")]
        root.summaries = [Summary(id: "s", range: "(0,0)", topicId: "sum")]
        root.summaryTopics = [Topic(id: "sum", children: [Topic(id: "below")])]
        return root
    }

    private func covered(_ topic: Topic) -> [String: String] {
        var result: [String: String] = [:]
        for boundary in topic.boundaries {
            result[boundary.id] = boundary.childRange.map { topic.children[$0].map(\.id).joined() }
        }
        for summary in topic.summaries {
            result[summary.id] = summary.childRange.map { topic.children[$0].map(\.id).joined() }
        }
        return result
    }

    func testMarksFollowTheirTopics() {
        var root = marked
        root.move(ids: ["A"], toParent: "r", before: nil)
        XCTAssertEqual(root.children.map(\.id), ["B", "C", "D", "A"])
        XCTAssertEqual(covered(root), ["a": "A", "s": "A", "bc": "BC"])
        XCTAssertNotNil(root.find(id: "below"))

        root = marked
        root.move(ids: ["A"], toParent: "D", before: nil)
        XCTAssertEqual(covered(root), ["bc": "BC"])
        XCTAssertEqual(covered(root.find(id: "D")!), ["a": "A", "s": "A"])
        XCTAssertNotNil(root.find(id: "D")!.find(id: "below"))
    }

    func testRangesGrowShrinkAndKeepTheirMembers() {
        var root = marked
        root.move(ids: ["D"], toParent: "r", before: "C") // into the range
        XCTAssertEqual(covered(root)["bc"], "BDC")
        root = marked
        root.move(ids: ["B"], toParent: "r", before: "D") // to its edge
        XCTAssertEqual(covered(root)["bc"], "CB")
        root = marked
        root.move(ids: ["B"], toParent: "r", before: nil) // out of it
        XCTAssertEqual(covered(root)["bc"], "C")
        root = marked
        root.replaceChild(id: "B", with: [Topic(id: "x"), Topic(id: "y")])
        XCTAssertEqual(covered(root)["bc"], "xyC")
    }

    func testMakingFreeKeepsBoundaryAndSummary() {
        var root = marked
        root.makeFree(ids: ["A"], at: ["A": TopicPosition(x: 10, y: 20)])
        XCTAssertEqual(root.detachedChildren.map(\.id), ["A", "sum"])
        XCTAssertEqual(root.detachedChildren[0].boundaries.map(\.range), [RangeString.master])
        XCTAssertNotNil(root.find(id: "below"))
        XCTAssertEqual(covered(root), ["bc": "BC"])
    }

    func testMovingIntoItsOwnSummaryChangesNothing() {
        for target in ["sum", "below"] {
            var root = marked
            XCTAssertFalse(root.move(ids: ["A"], toParent: target, before: nil))
            XCTAssertEqual(root, marked)
            XCTAssertTrue(root.move(ids: ["B"], toParent: target, before: nil))
        }
    }

    func testDepthLimitCanBeReadAgain() throws {
        var deep = Topic(title: "end")
        for _ in 1..<Topic.maxDepth { deep = Topic(title: "a", children: [deep]) }
        let readable = deep
        XCTAssertFalse(readable.isDeeper(than: Topic.maxDepth))
        let data = try XMindWriter().write(Workbook(sheets: [Sheet(rootTopic: readable)]))
        XCTAssertNoThrow(try XMindParser().parse(data: data))
    }

    func testRelationshipsToARemovedSummaryGo() {
        var sheet = Sheet(rootTopic: marked,
                          relationships: [Relationship(id: "1", end1Id: "sum", end2Id: "D"),
                                          Relationship(id: "2", end1Id: "B", end2Id: "D")])
        let before = sheet
        sheet.rootTopic.remove(id: "A")
        sheet.removeDanglingRelationships(since: before)
        XCTAssertEqual(sheet.relationships.map(\.id), ["2"])
    }
}
