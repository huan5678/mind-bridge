import XCTest
@testable import MindBridgeCore

final class RichTextTests: XCTestCase {
    private func note(_ fields: [String: JSONValue]) -> Note { Note(raw: fields) }
    private func content(_ text: String) -> JSONValue { .object(["content": .string(text)]) }
    private func kinds(_ html: String) -> [RichText.Kind] { RichText(html: html).paragraphs.map(\.kind) }

    // MARK: HTML

    func testXmindHTMLSurvivesUnchanged() {
        for html in [
            "<div>甲</div><div><br></div><div>乙 &amp; &lt;丙&gt;</div>",
            "<div><strong>粗</strong><em>斜</em><u>底</u><del>刪</del><strong><em>粗斜</em></strong></div>",
            "<div><a href=\"https://example.com/?a=1&amp;b=2\">連結</a></div>",
            "<ul><li>一<ul><li>一之一</li><li>一之二<ol><li>深</li></ol></li></ul></li><li>二</li></ul><div>段</div>",
            "<ol><li>甲</li><li><br></li></ol><ul><li>第一行<br>第二行</li></ul>",
            "<h1>標題</h1><blockquote>引用一<br>引用二</blockquote><pre>a\n  b &lt;c&gt;</pre><div>x</div><pre>\n\nx\n\n</pre>",
            "<div>&nbsp;前後有空白 &nbsp;兩格&nbsp;</div>",
            "<div>a &nbsp;\u{200D}b &amp;\u{FE0F} &lt;\u{0301}</div>",
            "<div><span style=\"color: #ff0000\">紅</span><sub>2</sub><img src=\"xap:resources/a.png\" width=\"10\"></div>",
        ] {
            XCTAssertEqual(RichText(html: html).html, html)
        }
    }

    func testReadsOtherWaysToWriteTheSame() {
        let text = RichText(html: """
            <html><head><title>x</title><style>p { color: red }</style></head><body>
            <P CLASS=a>一 <B>粗</b>
              <span style="font-weight:700; font-style: italic;text-decoration:underline line-through">全部</span></p>
            <!-- 註解 <b> --><p></p><p>尾<br></p><script>alert("<p>不要</p>")</script>
            <font color="#00f">藍</font></body></html>
            """)
        XCTAssertEqual(text.text, "一 粗 全部\n\n尾\n藍")
        var all = RichText.Style()
        (all.isBold, all.isItalic, all.isUnderlined, all.isStruckThrough) = (true, true, true, true)
        XCTAssertEqual(text.paragraphs[0].runs.last, RichText.Run(text: "全部", style: all))
        XCTAssertEqual(text.paragraphs[3].runs[0].style.css, ["color": "#00f"])
        XCTAssertEqual(kinds("<ul><li>a<li>b<ol><li>c</ol>d</ul>e"),
                       [.bullet(1), .bullet(1), .number(2), .bullet(1), .body])
        XCTAssertEqual(RichText(html: "第一行\n第二行 &amp; 完").text, "第一行\n第二行 & 完")
    }

    func testOnlySafeLinksAndStyles() {
        for link in ["javascript:alert(1)", " JaVaScRiPt:x", "data:text/html,x", "java\nscript:x", "/etc", "tel:1", "http"] {
            let runs = RichText(html: "<div><a href=\"\(link)\">x</a></div>").paragraphs[0].runs
            XCTAssertEqual(runs, [RichText.Run(text: "x")], link)
        }
        for link in ["http://a.b", "HTTPS://a.b", "mailto:a@b.c", "file:///a", "xmind:#1"] {
            XCTAssertEqual(RichText.allowedLink(link), link)
        }
        XCTAssertEqual(RichText(html: "<b style=\"color:url(http://a.b);background-color:x&quot;<\">a</b>").html,
                       "<div><strong>a</strong></div>")
    }

    func testMalformedHTMLNeverFails() {
        for (html, text) in [
            ("a < b <", "a < b <"), ("<", "<"), ("</", "</"), ("<b", "<b"), ("<b x=\"1>y", "<b x=\"1>y"),
            ("<div>a</b></i></div></div>b", "a\nb"), ("<b><i>a</b>b</i>c", "abc"),
            ("<!-- a", ""), ("<script>a", ""), ("<figure>a", "a"), ("<div>&bogus; &#0; &#xD800; &#99999999; &</div>",
             "&bogus; \u{FFFD} \u{FFFD} \u{FFFD} &"), ("<a href>x</a><a =>y</a>", "xy"), ("<li>a</li>", "a"), ("<>", "<>"),
        ] {
            XCTAssertEqual(RichText(html: html).text, text, html)
        }
        // Cut anywhere, and with pieces swapped, it still reads and writes.
        let html = "<ul><li class='a \"b'>一<br><b>二</b>&nbsp;<ol><li><img src=\"x\"></ol></ul><pre>\n&lt;</pre><!-- - -->"
        for length in 0...html.count {
            let once = RichText(html: "<i>" + html.prefix(length) + html.suffix(length)).html
            XCTAssertEqual(RichText(html: RichText(html: once).html).html, RichText(html: once).html)
        }
        let start = Date()
        for piece in ["<a ", "<b>", "<ul><li>", "<a b=\"", "<!--", "<figure>", "</x>", "&", "<div style=\"color:red\">"] {
            _ = RichText(html: String(repeating: piece, count: 20_000) + "\" >").html
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    // MARK: Notes

    func testUntouchedNoteIsWrittenAsItWas() {
        let html = content("<P>舊 <x-unknown>a</x-unknown></P>")
        for raw: [String: JSONValue] in [
            ["realHTML": html, "plain": content("舊 a\n"), "future": .bool(true)],
            ["realHTML": html], ["ops": .object(["ops": .array([])])], ["plain": content("x")], [:],
        ] {
            XCTAssertEqual(note(raw).json, .object(raw))
        }
        XCTAssertEqual(note(["realHTML": html]).plainText, "舊 a")
    }

    func testSettingPlainTextKeepsFormatting() {
        var note = note(["plain": content("粗體\n項目\n"), "ops": .array([]),
                         "realHTML": content("<div><strong>粗體</strong></div><ul><li>項目</li></ul>")])
        note.plainText += "\n\n摘要 <1>"
        XCTAssertEqual(note.json, .object([
            "plain": content("粗體\n項目\n\n\n摘要 <1>"),
            "realHTML": content("<div><strong>粗體</strong></div><ul><li>項目</li></ul>"
                + "<div><br></div><div><br></div><div>摘要 &lt;1&gt;</div>"),
        ]))
        note.plainText = "粗大體\n項目"
        XCTAssertEqual(note.richText.html, "<div><strong>粗大體</strong></div><ul><li>項目</li></ul>")
        note.plainText = ""
        XCTAssertEqual(note.richText.html, "")
        XCTAssertEqual(Note(plainText: "一\r\n二").richText.html, "<div>一</div><div>二</div>")
    }

    func testOlderNoteFormats() throws {
        let ops = try JSONCodec.parse(Data("""
            {"ops":{"ops":[{"insert":"粗","attributes":{"bold":true,"color":"#f00"}},{"insert":"一般\\n項"},
            {"insert":"\\n","attributes":{"list":"bullet","indent":1}},{"insert":"標題"},
            {"insert":"\\n","attributes":{"header":2}},{"insert":{"image":"xap:a\\"b"}},{"insert":"\\n"}]}}
            """.utf8))
        XCTAssertEqual(note(ops.objectValue!).richText.html,
                       "<div><strong><span style=\"color: #f00\">粗</span></strong>一般</div><ul><li>項</li></ul>"
                       + "<h2>標題</h2><div><img src=\"xap:a&quot;b\"></div>")
        let spans = try JSONCodec.parse(Data("""
            {"html":{"content":{"paragraphs":[{"spans":[{"text":"甲"},{"text":"乙","style":{"properties":
            {"fo:font-weight":"bold","fo:text-decoration":"underline"}}},{"href":"https://a.b","spans":[{"text":"丙"}]}]},
            {"text":""},{"text":"丁"}]}}}
            """.utf8))
        XCTAssertEqual(note(spans.objectValue!).richText.html,
                       "<div>甲<strong><u>乙</u></strong><a href=\"https://a.b\">丙</a></div><div><br></div><div>丁</div>")
    }

    // MARK: Titles

    private func formatted() -> Topic {
        Topic(id: "t", title: "一般粗體紅色", rawFields: ["titleUnedited": .bool(true), "attributedTitle": .array([
            .object(["text": .string("一般")]),
            .object(["text": .string("粗體"), "fo:font-weight": .string("700"), "future": .number(1)]),
            .object(["text": .string("紅色"), "fo:color": .string("#FF0000FF"), "fo:font-size": .string("20pt")]),
        ])])
    }

    func testEditingATitleKeepsFormattingAroundTheEdit() {
        func edited(_ title: String) -> [String] {
            var topic = formatted()
            topic.setTitle(title)
            XCTAssertEqual(topic.title, title)
            return topic.titleRuns.map { run in
                run.text + (run.properties["fo:font-weight"] == nil ? "" : "*") + (run.properties["fo:color"] == nil ? "" : "!")
            }
        }
        XCTAssertEqual(edited("一般粗大體紅色"), ["一般", "粗大體*", "紅色!"])
        XCTAssertEqual(edited("一般粗體紅色的"), ["一般", "粗體*", "紅色的!"])
        XCTAssertEqual(edited("最一般粗體紅色"), ["最一般", "粗體*", "紅色!"])
        XCTAssertEqual(edited("一般紅色"), ["一般", "紅色!"])
        XCTAssertEqual(edited("一X色"), ["一X", "色!"])
        XCTAssertEqual(edited("完全不同"), [])
        XCTAssertEqual(edited(""), [])
        var topic = formatted()
        topic.setTitle("一般")
        XCTAssertNil(topic.rawFields["attributedTitle"])
        XCTAssertNil(topic.rawFields["titleUnedited"])
        topic = formatted()
        topic.setTitle(topic.title)
        XCTAssertEqual(topic, formatted())
    }

    func testTitleRunsOverTheTopicsStyle() {
        var topic = formatted()
        var base = ResolvedStyle()
        base.isUnderlined = true
        let styles = topic.titleRuns.map(base.applying)
        XCTAssertEqual(styles[0], base)
        XCTAssertTrue(styles[1].isBold && styles[1].isUnderlined)
        XCTAssertEqual(styles[2].textColor, "#FF0000")
        XCTAssertEqual(styles[2].fontSize, 20)
        topic.title = "由別處改過"
        XCTAssertEqual(topic.titleRuns, [])
        XCTAssertEqual(XMindWriter().topicJSON(formatted())["attributedTitle"], formatted().rawFields["attributedTitle"])
    }
}
