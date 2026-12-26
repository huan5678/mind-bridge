import XCTest
@testable import MindBridgeCore

/// XMind 8 packages, read and written back as the modern format.
final class LegacyFormatTests: XCTestCase {
    private func parse(_ content: String, files: [String: String] = [:]) throws -> Workbook {
        let entries = [ZipEntry(name: "content.xml", data: Data(content.utf8))]
            + files.map { ZipEntry(name: $0.key, data: Data($0.value.utf8)) }
        return try XMindParser().parse(entries: entries)
    }

    /// One sheet with these elements in its root topic, saved and reopened.
    private func reopened(root: String, sheet: String = "", sheetAttributes: String = "",
                          files: [String: String] = [:]) throws -> Workbook {
        let workbook = try parse("""
            <xmap-content><sheet id="s" \(sheetAttributes)><topic id="r"><title>根</title>\(root)</topic>\
            <title>畫布</title>\(sheet)</sheet></xmap-content>
            """, files: files)
        return try XMindParser().parse(data: XMindWriter().write(workbook))
    }

    private func children(_ topics: String, type: String = "attached") -> String {
        "<children><topics type=\"\(type)\">\(topics)</topics></children>"
    }

    func testStylesFileAndTheme() throws {
        let styles = """
            <xmap-styles><automatic-styles>
            <style id="c" type="topic"><topic-properties svg:fill="#111111" fo:font-size="28pt" fo:font-family="$system$"/></style>
            <style id="m" type="map"><map-properties svg:fill="#FFFFFF" line-tapered="none"/></style>
            </automatic-styles><master-styles><style id="t" type="theme"><theme-properties>
            <default-style style-family="centralTopic" style-id="c"/><default-style style-family="map" style-id="m"/>
            <default-style style-family="mainTopic" style-id="missing"/>
            </theme-properties></style></master-styles><styles>
            <style id="bg" type="map"><map-properties svg:fill="#F3F6FB"/></style>
            <style id="a" type="topic"><topic-properties svg:fill="#FF0000" shape-class="org.xmind.topicShape.ellipse"/></style>
            <style id="b" type="boundary"><boundary-properties line-color="#00FF00"/></style>
            <style id="e" type="relationship"><relationship-properties line-color="#0000FF" arrow-begin-class="org.xmind.arrowShape.dot"/></style>
            <style id="u" type="summary"><summary-properties line-color="#0000AA"/></style>
            </styles></xmap-styles>
            """
        let sheet = try reopened(
            root: children("""
                <topic id="a" style-id="a"><title>甲</title></topic><topic id="b"/></topics>\
                <topics type="summary"><topic id="sm"/>
                """) + """
                <boundaries><boundary id="bd" range="(0,1)" style-id="b"><title>外框</title></boundary></boundaries>
                <summaries><summary id="su" range="(0,1)" topic-id="sm" style-id="u"/></summaries>
                """,
            sheet: """
                <relationships><relationship id="x" end1="a" end2="b" style-id="e"><title>關聯</title><control-points>
                <control-point index="0"><position svg:x="50" svg:y="-8.5"/></control-point>
                <control-point index="1" amount="0.3" angle="0.5"/></control-points></relationship></relationships>
                """,
            sheetAttributes: "style-id=\"bg\" theme=\"t\"", files: ["styles.xml": styles]).sheets[0]

        let looks = SheetStyles(sheet: sheet)
        XCTAssertEqual(looks.background, "#F3F6FB")
        XCTAssertEqual(looks["r"].fill, "#111111")
        XCTAssertEqual(looks["r"].fontSize, 28)
        XCTAssertNil(looks["r"].fontFamily)
        XCTAssertEqual(looks["a"].fill, "#FF0000")
        XCTAssertEqual(looks["a"].shape, .ellipse)
        XCTAssertEqual(sheet.theme?["map"]?["properties"]?["line-tapered"], .string("none"))

        let boundary = sheet.rootTopic.boundaries[0]
        XCTAssertEqual(boundary.title, "外框")
        XCTAssertEqual(sheet.style(of: boundary).color, "#00FF00")
        XCTAssertEqual(sheet.rootTopic.summaries[0].rawFields["style"]?["properties"]?["line-color"],
                       .string("#0000AA"))
        let relationship = sheet.relationships[0]
        XCTAssertEqual(relationship.title, "關聯")
        XCTAssertEqual(sheet.style(of: relationship).color, "#0000FF")
        XCTAssertEqual(sheet.style(of: relationship).beginArrow, "dot")
        XCTAssertEqual(relationship.rawFields["controlPoints"], .object([
            "0": .object(["x": .number(50), "y": .number(-8.5)]),
            "1": .object(["amount": .number(0.3), "angle": .number(0.5)])]))
    }

    func testAttachmentsMoveToResources() throws {
        let workbook = try reopened(
            root: "<xhtml:img xhtml:src=\"xap:attachments/a.png\" svg:width=\"60\" svg:height=\"40\" align=\"right\"/>"
                + children("""
                    <topic id="f" xlink:href="xap:attachments/d.txt"><extensions><extension provider="org.xmind.ui.audionotes">
                    <content/><resource-refs><resource-ref resource-id="attachments/v.wav"/></resource-refs></extension></extensions></topic>
                    <topic xlink:href="xmind:#f"/><topic xlink:href="https://a.com/?x=1&amp;y=2"/>
                    """),
            files: ["attachments/a.png": "A", "attachments/d.txt": "D", "attachments/v.wav": "V",
                    "markers/markerSheet.xml": """
                        <marker-sheet><marker-group id="g"><marker id="mine" resource="m.png"/></marker-group></marker-sheet>
                        """, "markers/m.png": "M", "Revisions/s/rev-1.xml": "R", "comments.xml": "<comments/>",
                    "styles.xml": "damaged <", "Thumbnails/thumbnail.png": "T"])
        XCTAssertEqual(Set(workbook.extraEntries.keys),
                       ["resources/a.png", "resources/d.txt", "resources/v.wav", "resources/m.png",
                        "Thumbnails/thumbnail.png"])
        XCTAssertNotEqual(workbook.extraEntries["Thumbnails/thumbnail.png"], Data("T".utf8))
        let root = workbook.sheets[0].rootTopic
        XCTAssertEqual(root.image, TopicImage(src: "xap:resources/a.png", width: 60, height: 40, align: "right"))
        XCTAssertEqual(root.children.map(\.href),
                       ["xap:resources/d.txt", "xmind:#f", "https://a.com/?x=1&y=2"])
        XCTAssertEqual(root.children[0].rawFields["extensions"]?.arrayValue?[0]["resourceRefs"],
                       .array([.string("xap:resources/v.wav")]))
        XCTAssertEqual(workbook.sheets[0].rawFields["customMarkerGroups"]?.arrayValue?[0]["markers"]?
            .arrayValue?[0]["resource"], .string("xap:resources/m.png"))
    }

    func testNotesKeepTheirFormatting() throws {
        let styles = """
            <xmap-styles><styles><style id="b" type="text"><text-properties fo:font-weight="bold" fo:text-decoration="underline"/></style></styles></xmap-styles>
            """
        let html = """
            <html><xhtml:p>一 <xhtml:span style-id="b">粗</xhtml:span> &lt;二&gt;</xhtml:p>\
            <xhtml:p><xhtml:a xlink:href="https://a.com">連結</xhtml:a></xhtml:p></html>
            """
        let expected = "<p>一 <u><strong>粗</strong></u> &lt;二&gt;</p><p><a href=\"https://a.com\">連結</a></p>"
        for plain in ["<plain>一 粗 &lt;二&gt;\n連結</plain>", ""] {
            let note = try XCTUnwrap(reopened(root: "<notes>\(html)\(plain)</notes>",
                                              files: ["styles.xml": styles]).sheets[0].rootTopic.note)
            XCTAssertEqual(note.plainText, "一 粗 <二>\n連結")
            XCTAssertEqual(note.rawNotes["realHTML"]?["content"]?.stringValue, expected)
        }
    }

    func testNumberingGoesToEachTopic() throws {
        let deep = "<topic id=\"1\">" + children("<topic id=\"2\">" + children("<topic id=\"3\">"
            + children("<topic id=\"4\"/>") + "</topic>") + "</topic>") + "</topic>"
        func numbering(_ element: String) throws -> [String] {
            var found: [String] = []
            try reopened(root: element + children(deep)).sheets[0].rootTopic.walk { topic in
                if let content = topic[extension: Topic.numberingProvider],
                   let pattern = content["pattern"]?.stringValue {
                    found.append(pattern + (content["tiered"] == .bool(true) ? " tiered" : ""))
                }
            }
            return found
        }
        XCTAssertEqual(try numbering("<numbering number-format=\"org.xmind.numbering.arabic\"/>"),
                       ["numeral-arabic", "numeral-arabic tiered", "numeral-arabic tiered", "numeral-arabic"])
        XCTAssertEqual(try numbering("<numbering number-format=\"org.xmind.numbering.lowercase\" number-depth=\"-9223372036854775808\"/>").first,
                       "alphabet-lowercase")
        XCTAssertEqual(try numbering("<numbering number-format=\"org.xmind.numbering.none\"/>"), [])
        XCTAssertEqual(try numbering(""), [])
    }

    func testTopicDetails() throws {
        let root = try reopened(root: children("""
            <topic id="t" branch="folded" structure-class="org.xmind.ui.org-chart.down"><title svg:width="120">寬&#13;
            度</title><labels><label>一</label><label/></labels><marker-refs><marker-ref marker-id="task-half"/></marker-refs>
            <extensions><extension provider="org.xmind.ui.taskInfo"><content><start-date>2024-03-04 09:00:00</start-date>\
            <end-date>2024-03-08 18:00:00</end-date><assigned-to>小明</assigned-to></content></extension>
            <extension provider="org.xmind.ui.map.unbalanced"><content><right-number>2</right-number></content></extension></extensions></topic>
            <topic id="u"><extensions><extension provider="org.xmind.ui.taskInfo"><content><start-date>2024-3-4</start-date><check-point>true</check-point></content></extension></extensions></topic></topics>
            <topics type="detached"><topic id="f"><position svg:x="80" svg:y="-300"/></topic></topics>
            <topics type="callout"><topic id="c"/>
            """)).sheets[0].rootTopic
        let topic = root.children[0]
        XCTAssertTrue(topic.title.hasPrefix("寬\n"))
        XCTAssertTrue(topic.collapsed)
        XCTAssertEqual(topic.structure, .orgChart)
        XCTAssertEqual(topic.labels.map(\.title), ["一"])
        XCTAssertEqual(topic.rawFields["customWidth"], .number(120 + 40 + 24))
        XCTAssertEqual(topic.taskInfo.span()?.days, 5)
        XCTAssertEqual(topic.taskInfo.assignee, "小明")
        XCTAssertEqual(topic.taskInfo.progress, 50)
        XCTAssertEqual(topic[extension: "org.xmind.ui.map.unbalanced"], .array([
            .object(["name": .string("right-number"), "content": .string("2")])]))
        XCTAssertTrue(root.children[1].taskInfo.isMilestone)
        XCTAssertEqual(root.children[1][extension: "org.xmind.ui.task"]?["progress"], .number(0))
        XCTAssertEqual(root.detachedChildren[0].position, TopicPosition(x: 80, y: -300))
        XCTAssertEqual(root.callouts.map(\.id), ["c"])
    }

    func testDamagedFilesDegradeOrThrow() throws {
        let odd = try reopened(
            root: """
                <title svg:width="nan"/><xhtml:img svg:width="-5" xhtml:src="xap:attachments/"/><position svg:x="inf" svg:y="1e999"/>
                <boundaries><boundary/><boundary range="(999999999999999999999,1)"/></boundaries><summaries><summary/></summaries>
                <extensions><extension/></extensions><notes/><numbering/>
                """,
            sheet: "<relationships><relationship end1=\"r\"/><relationship end1=\"r\" end2=\"zz\"><control-points><control-point index=\"0\" amount=\"nan\"/></control-points></relationship></relationships>",
            sheetAttributes: "theme=\"none\" style-id=\"none\"").sheets[0]
        XCTAssertNil(odd.rootTopic.position)
        XCTAssertNil(odd.rootTopic.image?.width)
        XCTAssertEqual(odd.rootTopic.boundaries.count, 1)
        XCTAssertEqual(odd.relationships.count, 1)

        // XMind 8 writes control characters that XML does not allow.
        XCTAssertEqual(try parse("<xmap-content><sheet><topic><title>a&#x0B;b&#8;</title></topic></sheet></xmap-content>")
            .sheets[0].rootTopic.title, "ab")
        for text in ["", "<xmap-content/>", "<xmap-content><sheet/></xmap-content>", "<xmap-content><sheet>"] {
            XCTAssertThrowsError(try parse(text))
        }
    }

    /// Documents are read on background threads with 512 KB of stack.
    func testDeepNesting() {
        func nested(_ open: String, _ close: String, _ count: Int) -> String {
            String(repeating: open, count: count) + String(repeating: close, count: count)
        }
        func topics(_ count: Int) -> String {
            "<xmap-content><sheet>" + nested("<topic><children><topics>", "</topics></children></topic>", count)
                + "</sheet></xmap-content>"
        }
        func inTopic(_ content: String) -> String {
            "<xmap-content><sheet><topic>\(content)</topic></sheet></xmap-content>"
        }
        let accepted = [topics(150),
                        inTopic("<notes><html><xhtml:p>" + nested("<xhtml:span>", "</xhtml:span>", 400) + "</xhtml:p></html></notes>"),
                        inTopic("<extensions><extension><content>" + nested("<a>", "</a>", 400) + "</content></extension></extensions>")]
        let refused = [topics(100_000), nested("<a>", "</a>", 100_000)]
        var results: [Bool] = []
        let done = expectation(description: "parsed")
        let thread = Thread {
            results = (accepted + refused).map { (try? XMindXMLParser.parse(contentXML: Data($0.utf8))) != nil }
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 60)
        XCTAssertEqual(results, [true, true, true, false, false])
    }
}
