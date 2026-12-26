import XCTest
@testable import MindBridgeCore

enum Fixtures {
    static func sampleData(_ name: String) throws -> Data {
        // Tests/.../ParserTests.swift -> ../../Samples/<name>
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Samples/\(name)")
        return try Data(contentsOf: url)
    }
}

final class ParserTests: XCTestCase {
    func testParseModernSample() throws {
        let workbook = try XMindParser().parse(data: Fixtures.sampleData("sample-modern.xmind"))
        XCTAssertEqual(workbook.sourceFormat, .modernJSON)
        XCTAssertEqual(workbook.sheets.count, 2)
        XCTAssertEqual(workbook.activeSheetId, "sheet2")

        let sheet = workbook.sheets[0]
        XCTAssertEqual(sheet.title, "總覽")
        XCTAssertEqual(sheet.rootTopic.title, "產品規劃")
        XCTAssertEqual(sheet.rootTopic.structure, .mindMap)
        XCTAssertEqual(sheet.rootTopic.children.map(\.title),
                       ["競品分析", "功能需求", "技術選型", "三項核心功能"])

        let research = sheet.rootTopic.children[0]
        XCTAssertEqual(research.labels.map(\.title), ["重要"])
        XCTAssertEqual(research.markers.map(\.markerId), ["priority-1"])
        XCTAssertEqual(research.note?.plainText, "先看 XMind 與 MindNode")
        XCTAssertEqual(research.children.count, 2)

        let feature = sheet.rootTopic.children[1]
        XCTAssertEqual(feature.structure, .logic)
        XCTAssertEqual(feature.topicLink?.targetTopicId, "t-tech")
        XCTAssertEqual(feature.boundaries.first?.title, "核心")
        XCTAssertEqual(feature.boundaries.first?.childRange, 0...1)
        XCTAssertEqual(feature.summaries.first?.topicId, "t-summary")

        let tech = sheet.rootTopic.children[2]
        XCTAssertTrue(tech.collapsed)

        // Free topic with position.
        XCTAssertEqual(sheet.freeTopics.count, 1)
        XCTAssertEqual(sheet.freeTopics[0].position, TopicPosition(x: 420, y: -180))
        XCTAssertEqual(sheet.freeTopics[0].children.first?.title, "子想法")

        // Relationship + style + unknown-field passthrough.
        XCTAssertEqual(sheet.relationships.count, 1)
        XCTAssertEqual(sheet.relationships[0].title, "相依")
        XCTAssertNotNil(sheet.relationships[0].rawFields["controlPoints"])
        XCTAssertEqual(sheet.rootTopic.style?.fillColor, "#0a84ff")
        XCTAssertEqual(sheet.rootTopic.style?.fontSize, 18)
        XCTAssertTrue(sheet.rootTopic.style?.isBold ?? false)
        XCTAssertNotNil(sheet.rootTopic.rawFields["extensions"])

        // Resources preserved as extra entries.
        XCTAssertEqual(workbook.extraEntries["resources/placeholder.txt"],
                       Data("resource-bytes".utf8))

        XCTAssertEqual(workbook.sheets[1].rootTopic.structure, .timeline)
    }

    func testParseLegacySample() throws {
        let workbook = try XMindParser().parse(data: Fixtures.sampleData("sample-legacy.xmind"))
        XCTAssertEqual(workbook.sourceFormat, .legacyXML)
        XCTAssertEqual(workbook.sheets.count, 1)
        let sheet = workbook.sheets[0]
        XCTAssertEqual(sheet.title, "舊版總覽")
        XCTAssertEqual(sheet.rootTopic.title, "舊版產品規劃")
        XCTAssertEqual(sheet.rootTopic.style?.fillColor, "#ff453a")
        XCTAssertEqual(sheet.rootTopic.children.map(\.title),
                       ["競品分析", "功能需求", "概要主題"])

        let research = sheet.rootTopic.children[0]
        XCTAssertEqual(research.labels.map(\.title), ["重要"])
        XCTAssertEqual(research.markers.map(\.markerId), ["priority-2"])
        XCTAssertEqual(research.note?.plainText, "舊版備註")

        let feature = sheet.rootTopic.children[1]
        XCTAssertTrue(feature.collapsed)
        XCTAssertEqual(feature.topicLink?.targetTopicId, "lt1")
        XCTAssertEqual(feature.boundaries.first?.childRange, 0...1)
        XCTAssertEqual(feature.summaries.first?.topicId, "lt-summary")

        XCTAssertEqual(sheet.freeTopics.first?.position, TopicPosition(x: 300, y: -120))
        XCTAssertEqual(sheet.relationships.first?.title, "相關")
    }

    func testRejectsNonZip() {
        XCTAssertThrowsError(try XMindParser().parse(data: Data("hello".utf8)))
    }

    func testStructureClassMapping() {
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.map.clockwise"), .mindMap)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.logic.right"), .logic)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.org-chart.down"), .orgChart)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.tree.right"), .tree)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.timeline.horizontal"), .timeline)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.fishbone.leftHeaded"), .fishbone)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.treetable"), .treeTable)
        XCTAssertEqual(StructureType(structureClass: "org.xmind.ui.spreadsheet"), .matrix)
        // Written ids must be ones Xmind knows (it has no "tree-table" / "matrix").
        XCTAssertEqual(StructureType.treeTable.defaultStructureClass, "org.xmind.ui.treetable")
        XCTAssertEqual(StructureType.matrix.defaultStructureClass, "org.xmind.ui.spreadsheet")
        for type in StructureType.allCases {
            XCTAssertEqual(StructureType(structureClass: type.defaultStructureClass), type)
        }
        XCTAssertEqual(StructureType.allCases.count, 9)
    }
}

final class RoundtripTests: XCTestCase {
    func testModernRoundtrip() throws {
        let original = try XMindParser().parse(data: Fixtures.sampleData("sample-modern.xmind"))
        let written = try XMindWriter().write(original)
        let reparsed = try XMindParser().parse(data: written)

        XCTAssertEqual(reparsed.sheets.count, original.sheets.count)
        XCTAssertEqual(reparsed.activeSheetId, "sheet2")
        for (a, b) in zip(original.sheets, reparsed.sheets) {
            XCTAssertEqual(a.id, b.id)
            XCTAssertEqual(a.title, b.title)
            XCTAssertEqual(a.rootTopic, b.rootTopic)
            XCTAssertEqual(a.relationships, b.relationships)
        }
        // Unknown fields and resources survive.
        XCTAssertNotNil(reparsed.sheets[0].rootTopic.rawFields["extensions"])
        XCTAssertEqual(reparsed.extraEntries["resources/placeholder.txt"],
                       Data("resource-bytes".utf8))
        // Metadata versions preserved.
        XCTAssertEqual(reparsed.metadata["dataStructureVersion"]?.stringValue, "3")
        XCTAssertEqual(reparsed.metadata["layoutEngineVersion"]?.stringValue, "5")
    }

    func testLegacyConvertsToModernOnWrite() throws {
        let legacy = try XMindParser().parse(data: Fixtures.sampleData("sample-legacy.xmind"))
        let written = try XMindWriter().write(legacy)
        let reparsed = try XMindParser().parse(data: written)
        XCTAssertEqual(reparsed.sourceFormat, .modernJSON)
        XCTAssertEqual(reparsed.sheets[0].rootTopic.title, "舊版產品規劃")
        XCTAssertEqual(reparsed.sheets[0].rootTopic.children.count, 3)
        XCTAssertEqual(reparsed.sheets[0].freeTopics.first?.position,
                       TopicPosition(x: 300, y: -120))
        // New-document metadata defaults applied.
        XCTAssertEqual(reparsed.metadata["dataStructureVersion"]?.stringValue, "3")
        XCTAssertEqual(reparsed.metadata["layoutEngineVersion"]?.stringValue, "5")
        XCTAssertEqual(reparsed.activeSheetId, reparsed.sheets[0].id)
    }

    func testWrittenPackageEntries() throws {
        let workbook = Workbook(sheets: [
            Sheet(title: "S", rootTopic: Topic(title: "Root"))
        ])
        let entries = XMindWriter().makeEntries(workbook)
        let names = entries.map(\.name)
        XCTAssertEqual(names.first, "mimetype")
        XCTAssertTrue(names.contains("content.json"))
        XCTAssertTrue(names.contains("metadata.json"))
        XCTAssertTrue(names.contains("manifest.json"))
        XCTAssertTrue(names.contains("Thumbnails/thumbnail.png"))
        let mimetype = entries.first { $0.name == "mimetype" }
        XCTAssertEqual(String(data: mimetype!.data, encoding: .utf8),
                       "application/vnd.xmind.workbook")
    }

    func testEditThenRoundtrip() throws {
        var workbook = try XMindParser().parse(data: Fixtures.sampleData("sample-modern.xmind"))
        workbook.sheets[0].rootTopic.children[0].title = "競品分析（已編輯）"
        workbook.sheets[0].rootTopic.children.append(Topic(title: "新分支"))
        let reparsed = try XMindParser().parse(data: XMindWriter().write(workbook))
        XCTAssertEqual(reparsed.sheets[0].rootTopic.children[0].title, "競品分析（已編輯）")
        XCTAssertEqual(reparsed.sheets[0].rootTopic.children.last?.title, "新分支")
    }
}

final class ZipTests: XCTestCase {
    func testStoredRoundtrip() throws {
        let entries = [
            ZipEntry(name: "a.txt", data: Data("hello 世界".utf8)),
            ZipEntry(name: "dir/b.bin", data: Data((0..<5000).map { UInt8($0 % 251) })),
        ]
        let zip = PureSwiftZip()
        let data = try zip.writeEntries(entries)
        XCTAssertEqual(try zip.readEntries(from: data), entries)
    }

    func testInflateDeflatedSample() throws {
        // Sample files are ZIP_DEFLATED, so this exercises inflate + CRC.
        let entries = try PureSwiftZip().readEntries(
            from: Fixtures.sampleData("sample-modern.xmind"))
        XCTAssertTrue(entries.contains { $0.name == "content.json" })
        let content = entries.first { $0.name == "content.json" }!
        XCTAssertTrue(String(data: content.data, encoding: .utf8)!.contains("產品規劃"))
    }
}

final class JSONCodecTests: XCTestCase {
    func testRoundtrip() throws {
        let value: JSONValue = .object([
            "text": .string("中文 \"引號\" \\ 換行\n"),
            "num": .number(3.5),
            "int": .number(42),
            "flag": .bool(true),
            "nothing": .null,
            "list": .array([.number(1), .string("二")]),
        ])
        let parsed = try JSONCodec.parse(JSONCodec.serialize(value))
        XCTAssertEqual(parsed, value)
    }
}
