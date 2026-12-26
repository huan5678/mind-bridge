import Foundation
import XCTest
@testable import MindBridgeCore

/// Files written by Xmind itself: the templates inside the installed app.
/// They are not ours to keep in the repository, so without Xmind this is
/// skipped.
final class XmindFilesTests: XCTestCase {
    private func templates() throws -> [(name: String, data: Data)] {
        let url = URL(fileURLWithPath: "/Applications/Xmind.app/Contents/Resources/app.asar")
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw XCTSkip("Xmind is not installed") }
        defer { try? handle.close() }
        func number(_ data: Data, _ at: Int) -> UInt64 {
            data.dropFirst(at).prefix(4).reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        let sizes = try XCTUnwrap(handle.read(upToCount: 16))
        let index = try XCTUnwrap(handle.read(upToCount: Int(number(sizes, 12))))
        let base = 8 + number(sizes, 4)
        var found: [(name: String, data: Data)] = []
        func search(_ folder: [String: Any]) throws {
            for (name, entry) in folder["files"] as? [String: [String: Any]] ?? [:] {
                try search(entry)
                guard name.hasSuffix(".xmind"), let size = entry["size"] as? Int,
                      let offset = (entry["offset"] as? String).flatMap(UInt64.init) else { continue }
                try handle.seek(toOffset: base + offset)
                found.append((name, try XCTUnwrap(handle.read(upToCount: size))))
            }
        }
        try search(try XCTUnwrap(JSONSerialization.jsonObject(with: index) as? [String: Any]))
        if found.isEmpty { throw XCTSkip("This Xmind has no templates") }
        return found
    }

    /// Everything in `old` is still in `new`; what was added does not count.
    private func missing(_ old: JSONValue, in new: JSONValue?, at path: String) -> [String] {
        switch (old, new) {
        case (.object(let old), .object(let new)?):
            return old.flatMap { missing($0.value, in: new[$0.key], at: path + "/" + $0.key) }
        case (.array(let old), .array(let new)?) where old.count == new.count:
            return zip(old, new).enumerated().flatMap { missing($1.0, in: $1.1, at: path + "[\($0)]") }
        default:
            return old == new ? [] : [path]
        }
    }

    func testNothingIsLostFromXmindFiles() throws {
        for (name, data) in try templates() {
            let before = try PureSwiftZip().readEntries(from: data)
            let workbook = try XMindParser().parse(data: data)
            let after = Dictionary(try PureSwiftZip().readEntries(from: XMindWriter().write(workbook)).map { ($0.name, $0.data) }) { $1 }
            for entry in before where !entry.name.hasSuffix("/") {
                switch entry.name {
                // The page that tells XMind 8 to update, and the file list.
                case "content.xml", "manifest.json": break
                case "content.json", "metadata.json":
                    XCTAssertEqual(missing(try JSONCodec.parse(entry.data),
                                           in: try JSONCodec.parse(try XCTUnwrap(after[entry.name])), at: ""), [], name)
                default: XCTAssertEqual(after[entry.name], entry.data, "\(name): \(entry.name)")
                }
            }
        }
    }

    func testEveryStructureAndShapeIsKnown() throws {
        for (name, data) in try templates() {
            for sheet in try XMindParser().parse(data: data).sheets {
                sheet.rootTopic.walk { topic in
                    if let own = topic.structureClass { XCTAssertNotNil(topic.structure, "\(name): \(own)") }
                    if let shape = topic.style?.properties["shape-class"]?.stringValue {
                        XCTAssertNotNil(TopicShape(shapeClass: shape), "\(name): \(shape)")
                    }
                }
            }
        }
    }

    /// Older files and styles of one's own say little; Xmind has its own
    /// idea of the rest (seen with its built-in "M05" and "O03").
    func testThemesThatLeaveThingsOut() {
        func part(_ properties: [String: String]) -> JSONValue { .object(["properties": .object(properties.mapValues(JSONValue.string))]) }
        let sheet = Sheet(id: "s", title: "S", rootTopic: Topic(id: "r", title: "R", children: [
            Topic(id: "a", title: "A", children: [Topic(id: "b", title: "B")])]), theme: .object([
                "map": part(["multi-line-colors": "#FD6D5A #FEB40B"]),
                "centralTopic": part(["svg:fill": "#FFFFFF", "line-width": "3pt"]),
                "mainTopic": part(["svg:fill": "#FFFFFF"]), "boundary": part(["svg:fill": "none"])]))
        let styles = SheetStyles(sheet: sheet)
        XCTAssertEqual(styles["r"].line.shape, .curve)
        XCTAssertEqual(styles["a"].borderWidth, 3, "as wide as its line, which is as wide as its parent's")
        XCTAssertEqual(styles["a"].borderColor, "#FD6D5A")
        XCTAssertEqual(styles["a"].line.shape, .roundedElbow)
        XCTAssertEqual(styles["a"].textColor, "#333333")
        XCTAssertEqual(styles["b"].shape, .underline)
        XCTAssertNil(styles["b"].fill)
        XCTAssertEqual(styles["b"].borderWidth, 3)
        XCTAssertTrue(sheet.style(of: Boundary(id: "x", range: "(0,0)")).isUnfilled)
    }

    /// The rules the templates showed, for a machine without Xmind.
    func testSheetOverThemeAndImportantTopics() throws {
        let content = """
        [{"id":"s","class":"sheet","title":"S",
          "style":{"id":"x","properties":{"svg:fill":"#FFFFFFFF","multi-line-colors":"#112233 #FFC947"}},
          "theme":{"colorThemeId":"t","map":{"properties":{"svg:fill":"#000000","multi-line-colors":"none"}},
            "centralTopic":{"properties":{"svg:fill":"#0B5D99","fill-pattern":"none","line-color":"#0B5D99"}},
            "mainTopic":{"properties":{"svg:fill":"inherited","fill-pattern":"solid","border-line-width":"0pt"}},
            "subTopic":{"properties":{"svg:fill":"inherited","fill-pattern":"solid"}},
            "importantTopic":{"properties":{"svg:fill":"#D02F48","fill-pattern":"solid"}}},
          "rootTopic":{"id":"r","class":"topic","title":"R","children":{"attached":[
            {"id":"a","title":"A","class":"importantTopic"},
            {"id":"b","title":"B","children":{"attached":[{"id":"c","title":"C"}]}}]}}}]
        """
        let book = try XMindParser().parse(entries: [ZipEntry(name: "content.json", data: Data(content.utf8))])
        let styles = SheetStyles(sheet: book.sheets[0])
        XCTAssertEqual(styles.background, "#FFFFFF")
        XCTAssertNil(styles["r"].fill)
        XCTAssertEqual(styles["r"].textColor, "#0B5D99")
        XCTAssertEqual(styles["a"].fill, "#D02F48")
        XCTAssertEqual(styles["b"].fill, "#FFC947")
        XCTAssertEqual(styles["b"].textColor, "#101010")
        XCTAssertEqual(styles["c"].fill, "#FFF4DA") // the branch colour at 20 %

        // A background set here shows, though the sheet had its own.
        XCTAssertEqual(book.sheets[0].withBackground("#123456").themeBackgroundColor, "#123456")

        let again = try XMindParser().parse(data: XMindWriter().write(book))
        XCTAssertEqual(again.sheets[0].rootTopic.children[0].rawFields["class"], .string("importantTopic"))
    }
}
