import XCTest
@testable import MindBridgeCore

final class EquationTests: XCTestCase {
    private func body(_ latex: String) throws -> String {
        let text = try MathML.convert(latex: latex)
        XCTAssertNoThrow(try XMLDocument(xmlString: text), latex)
        return String(text.dropFirst("<math xmlns=\"http://www.w3.org/1998/Math/MathML\" display=\"block\"><mrow>".count)
            .dropLast("</mrow></math>".count))
    }

    func testBuildingBlocks() throws {
        XCTAssertEqual(try body("x^2"), "<msup><mi>x</mi><mn>2</mn></msup>")
        XCTAssertEqual(try body("a_{ij}^2"), "<msubsup><mi>a</mi><mrow><mi>i</mi><mi>j</mi></mrow><mn>2</mn></msubsup>")
        XCTAssertEqual(try body(#"\frac12"#), "<mfrac><mn>12</mn></mfrac>".replacingOccurrences(of: "<mn>12</mn>", with: "<mn>1</mn><mn>2</mn>"))
        XCTAssertEqual(try body(#"\sqrt[3]{x}"#), "<mroot><mrow><mi>x</mi></mrow><mrow><mn>3</mn></mrow></mroot>")
        XCTAssertTrue(try body(#"\sum_{i=1}^n i"#).hasPrefix("<munderover><mo largeop=\"true\">∑</mo>"))
        XCTAssertTrue(try body(#"\int_0^1 f"#).hasPrefix("<msubsup>"))
        XCTAssertTrue(try body(#"\mathbb{R}\mathbf{v}"#).contains("ℝ"))
        XCTAssertEqual(try body("f''(x)").prefix(30), "<msup><mi>f</mi><mo>′′</mo></msup>".prefix(30))
        XCTAssertTrue(try body("a < b & c".replacingOccurrences(of: " & c", with: "")).contains("&lt;"))
        XCTAssertTrue(try body(#"面積 = \pi r^2"#).contains("<mtext>面</mtext>"))
    }

    func testCommonFormulasConvert() throws {
        for latex in [#"x = \frac{-b \pm \sqrt{b^2-4ac}}{2a}"#, #"e^{i\pi} + 1 = 0"#, #"\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}"#,
                      #"\begin{pmatrix} a & b \\ c & d \end{pmatrix}"#, #"f(x)=\begin{cases} x & x \ge 0 \\ -x & x < 0 \end{cases}"#,
                      #"\left( \sum_{k=1}^n a_k b_k \right)^2 \leq \left( \sum_{k=1}^n a_k^2 \right)"#, #"\lim_{x \to 0} \frac{\sin x}{x} = 1"#,
                      #"\vec{F} = m\vec{a}, \quad \hat{y} = \overline{AB}"#, #"\begin{aligned} a &= b + c \\ &= d \end{aligned}"#,
                      #"P(A \mid B) = \frac{P(B \mid A)\,P(A)}{P(B)}"#, #"\binom{n}{k} \not= \text{if any}"#, #"\left. \frac{df}{dx} \right|_{x=0}"#] {
            XCTAssertNoThrow(try body(latex), latex)
        }
    }

    func testMistakesAreNamed() {
        for (latex, part) in [("", "內容"), (#"\frac{1}"#, "\\frac"), ("x^", "^"), ("{x", "}"), ("x}", "}"), (#"\foo x"#, "\\foo"),
                              (#"\left( x"#, "\\right"), (#"\begin{pmatrix} a"#, "\\end"), ("a^1^2", "上標"), ("a & b", "&"), (#"\begin{tikz}"#, "tikz")] {
            XCTAssertThrowsError(try MathML.convert(latex: latex), latex) { XCTAssertTrue($0.localizedDescription.contains(part), "\(latex): \($0.localizedDescription)") }
        }
        XCTAssertThrowsError(try MathML.convert(latex: String(repeating: "{", count: 5_000)))
    }

    func testStoredTheWayXmindDoes() throws {
        var topic = Topic(id: "r", title: "R")
        topic.setEquation(#"E=mc^2"#, imageEntry: "resources/e.svg", size: LayoutSize(width: 50, height: 20))
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="50" height="20"/>"#.utf8)
        let book = Workbook(sheets: [Sheet(title: "S", rootTopic: topic)], extraEntries: ["resources/e.svg": svg])
        let entries = XMindWriter().makeEntries(book)
        let root = try JSONCodec.parse(try XCTUnwrap(entries.first { $0.name == "content.json" }).data).arrayValue?[0]["rootTopic"]
        XCTAssertEqual(root?["image"]?["isMathJaxImage"], .bool(true))
        XCTAssertNil(root?["image"]?["width"])
        XCTAssertEqual(root?["extensions"]?.arrayValue?.first?["provider"]?.stringValue, "org.xmind.ui.mathJax")
        XCTAssertEqual(root?["extensions"]?.arrayValue?.first?["content"]?["content"]?.stringValue, "E=mc^2")

        // MathJax measures in ex.
        XCTAssertEqual(TopicImage.naturalSize(of: Data(#"<svg width="4ex" height="2ex" viewBox="0 -700 1000 700">"#.utf8)), LayoutSize(width: 30, height: 15))

        var again = try XMindParser().parse(entries: entries).sheets[0].rootTopic
        XCTAssertEqual(again.equation, "E=mc^2")
        XCTAssertEqual(again.image?.naturalSize, LayoutSize(width: 50, height: 20))
        again.setImage(TopicImage(entryName: "resources/p.png", width: 10, height: 10))
        XCTAssertNil(again.equation)
        XCTAssertNil(again.rawFields["extensions"])
    }
}
