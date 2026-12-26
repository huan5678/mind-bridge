import Foundation

/// Part of a topic's title with its own formatting, as Xmind stores it in
/// `attributedTitle`: `{"text": …, "fo:font-weight": "bold", …}`.
public struct TitleRun: StyledRun, Sendable {
    public var text: String
    /// Text properties (`fo:…`), over those of the topic's style.
    public var properties: [String: JSONValue]

    /// What a part of a title can have of a topic's text style.
    public static let formattingKeys: Set = ["fo:font-family", "fo:font-size", "fo:font-weight",
                                             "fo:font-style", "fo:text-decoration", "fo:color"]

    public init(text: String) { self.init(text: text, properties: [:]) }
    public init(text: String, properties: [String: JSONValue]) {
        self.text = text
        self.properties = properties
    }
}

extension Topic {
    /// The title's formatted parts; empty for a title of one look. Like
    /// Xmind, runs that do not add up to the title are ignored.
    public var titleRuns: [TitleRun] {
        get {
            let runs = (rawFields["attributedTitle"]?.arrayValue ?? []).compactMap { value in
                value["text"]?.stringValue.map { text in
                    TitleRun(text: text, properties: value.objectValue!.filter { $0.key != "text" })
                }
            }
            return runs.text == title && runs.contains { !$0.properties.isEmpty } ? runs : []
        }
        set {
            let runs = newValue.merged
            rawFields["attributedTitle"] = runs.allSatisfy(\.properties.isEmpty) ? nil
                : .array(runs.map { run in
                    .object(run.properties.merging(["text": .string(run.text)]) { $1 })
                })
        }
    }

    /// The whole title takes these from the topic's style again.
    public mutating func clearTitleFormatting(_ keys: some Sequence<String>) {
        var runs = titleRuns
        guard !runs.isEmpty else { return }
        for index in runs.indices { keys.forEach { runs[index].properties[$0] = nil } }
        titleRuns = runs
    }

    /// Change the title; parts that were not edited keep their formatting.
    public mutating func setTitle(_ newTitle: String) {
        guard newTitle != title else { return }
        let runs = titleRuns.replacingText(with: newTitle)
        title = newTitle
        titleRuns = runs
        // Xmind's mark for "still has its default title".
        rawFields["titleUnedited"] = nil
    }
}

extension ResolvedStyle {
    /// The look of one part of the title.
    public func applying(_ run: TitleRun) -> ResolvedStyle {
        var style = self
        let own = run.properties
        style.fontFamily = SheetStyles.fontFamily(own["fo:font-family"]) ?? fontFamily
        style.fontSize = SheetStyles.number(own["fo:font-size"]).map { min(max($0, 1), 400) } ?? fontSize
        style.isBold = FontWeight.isBold(own["fo:font-weight"]) ?? isBold
        style.isItalic = own["fo:font-style"]?.stringValue.map { $0 == "italic" } ?? isItalic
        if let decoration = own["fo:text-decoration"]?.stringValue {
            style.isUnderlined = decoration.contains("underline")
            style.isStruckThrough = decoration.contains("line-through")
        }
        // Xmind adds the opacity as a fourth pair of digits.
        style.textColor = SheetStyles.color((own["fo:color"]?.stringValue).map { text in
            .string(text.hasPrefix("#") && text.count == 9 ? String(text.prefix(7)) : text)
        }) ?? textColor
        return style
    }
}
