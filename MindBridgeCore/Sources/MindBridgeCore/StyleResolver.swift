import Foundation

/// How a topic, and the lines to its children, finally look: the topic's
/// own style over the sheet theme's style for its class over built-in
/// defaults. Colours are "#RRGGBB"; nil means "the system's colour", so a
/// sheet without a theme follows light and dark appearance.
public struct ResolvedStyle: Equatable, Sendable {
    public var fill: String?
    public var textColor: String?
    public var fontFamily: String?
    public var fontSize = 14.0
    public var isBold = false
    public var isItalic = false
    public var isUnderlined = false
    public var isStruckThrough = false
    /// "left", "center" or "right".
    public var alignment = "center"
    public var shape = TopicShape.roundedRect
    public var borderColor: String?
    public var borderWidth = 0.0
    public var borderPattern = LineStyle.Pattern.solid
    public var isHandDrawn = false
    /// "uppercase", "capitalize" or "lowercase"; the title itself stays
    /// as it was typed.
    public var textTransform: String?
    /// In a tree table or matrix, its title included.
    public var isInTable = false
    /// Lines of that table.
    public var gridColor: String?
    /// A matrix shows labels as its columns, not in the cells.
    public var hidesLabels = false
    /// Lines from this topic to its children.
    public var line = LineStyle()
    /// Colour of the main branch this topic is on.
    public var branchColor = "#4F7DF3"
    /// Numbering such as "1.2", shown in front of the title.
    public var number: String?
    public var depth = 0
    /// The sheet's topics have less space inside.
    public var isCompact = false
    /// The note is written out in the topic.
    public var showsNote = false

    public init() {}
}

extension String {
    /// As the style property fo:text-transform asks.
    public func transformed(_ style: String?) -> String {
        switch style {
        case "uppercase": return uppercased()
        case "lowercase": return lowercased()
        case "capitalize": return capitalized
        default: return self
        }
    }
}

public struct LineStyle: Equatable, Sendable {
    public enum Shape: String, CaseIterable, Sendable {
        case curve, straight, elbow, roundedElbow, fold, roundedfold, bight, none

        public var lineClass: String { "org.xmind.branchConnection." + rawValue }
        public var name: String {
            switch self {
            case .curve: return "曲線"
            case .straight: return "直線"
            case .elbow: return "直角"
            case .roundedElbow: return "圓角直角"
            case .fold: return "折線"
            case .roundedfold: return "圓角折線"
            case .bight: return "弧線"
            case .none: return "無線條"
            }
        }
    }
    public enum Pattern: String, CaseIterable, Sendable {
        case solid, dash, dot
        case dashDot = "dash-dot"

        public var name: String {
            switch self {
            case .solid: return "實線"
            case .dash: return "虛線"
            case .dot: return "點線"
            case .dashDot: return "點虛線"
            }
        }
        /// "dash", "handdrawn-dash" …; what we do not know is solid.
        init(xmind name: String) {
            self = Self(rawValue: name.replacingOccurrences(of: "handdrawn-", with: "")) ?? .solid
        }
        /// Dash lengths for a line of width 1.
        public var dashes: [Double] {
            switch self {
            case .solid: return []
            case .dash: return [4, 3]
            case .dot: return [0.1, 2.4]
            case .dashDot: return [4, 2.4, 0.1, 2.4]
            }
        }
    }
    public var shape = Shape.curve
    /// nil: the branch colour.
    public var color: String?
    public var width = 2.0
    public var pattern = Pattern.solid
    public var isTapered = false
    public var isHandDrawn = false
    /// Arrow at the child's end: "dot", "triangle" …; nil for none.
    public var arrow: String?
}

public enum TopicShape: String, CaseIterable, Sendable {
    case roundedRect, rect, capsule, ellipse, circle, diamond, hexagon, tallHexagon,
         parallelogram, trapezoid, cloud, leftArrow, rightArrow, bookmark, stack,
         star, heart, squareBracket, roundBracket, curlyBracket, angleBracket,
         underline, doubleUnderline, none

    private static let names: [(TopicShape, String, String)] = [
        (.roundedRect, "roundedRect", "圓角矩形"), (.rect, "rect", "矩形"),
        (.capsule, "ellipserect", "膠囊"), (.ellipse, "ellipse", "橢圓"),
        (.circle, "circle", "圓形"), (.diamond, "diamond", "菱形"),
        (.hexagon, "hexagon", "六邊形"), (.tallHexagon, "roundedhexagon", "直立六邊形"),
        (.parallelogram, "parallelogram", "平行四邊形"),
        (.trapezoid, "trapezoid", "梯形"), (.cloud, "cloud", "雲朵"),
        (.leftArrow, "fatLeftArrow", "向左箭頭"), (.rightArrow, "fatRightArrow", "向右箭頭"),
        (.bookmark, "bookmark", "書籤"), (.stack, "stack", "堆疊"),
        (.star, "star", "星形"), (.heart, "heart", "愛心"),
        (.squareBracket, "squareBracket", "方括號"), (.roundBracket, "roundBracket", "圓括號"),
        (.curlyBracket, "curlyBracket", "大括號"), (.angleBracket, "singleBookQuote", "尖括號"),
        (.underline, "underline", "底線"), (.doubleUnderline, "doubleunderline", "雙底線"),
        (.none, "noBorder", "無外框"),
    ]

    public var shapeClass: String {
        "org.xmind.topicShape." + Self.names.first { $0.0 == self }!.1
    }
    public var name: String { Self.names.first { $0.0 == self }!.2 }

    /// Closest shape we draw for an Xmind class; nil when unknown.
    public init?(shapeClass: String) {
        let id = shapeClass.split(separator: ".").drop { $0 != "topicShape" }
            .dropFirst().first.map { $0.lowercased() } ?? shapeClass.lowercased()
        if let match = Self.names.first(where: { $0.1.lowercased() == id }) {
            self = match.0
            return
        }
        switch id {
        case "handdrawnroundedrect", "shadowcard", "card", "label", "manualinput",
             "predefinedprocess", "document", "callout": self = .roundedRect
        case "handdrawnrect", "data", "database", "multidocument": self = .rect
        case "handdrawnellipse", "ellipticrectangle": self = .ellipse
        case "handdrawnunderline", "singlebreakanglewithline": self = .underline
        case "doublebookquote": self = .angleBracket
        case "squarequote": self = .squareBracket
        case "doublequote", "singlequote": self = .none
        case "cutdiamond", "decision": self = .diamond
        case "simplecloud", "newcloud": self = .cloud
        case "delay", "doubleroundedangle": self = .capsule
        case "none": self = .none
        default: return nil
        }
    }

    /// Extra space around the text so it stays inside the outline,
    /// as a share of the text's own width / height plus a constant.
    public func padding(width: Double, height: Double) -> (x: Double, y: Double) {
        switch self {
        case .ellipse: return (width * 0.22 + 4, height * 0.22 + 2)
        case .circle:
            // Grow the shorter side until the outline is a circle.
            let side = (width * width + height * height).squareRoot()
            return ((side - width) / 2, (side - height) / 2)
        case .diamond: return (width * 0.45 + 4, height * 0.45 + 4)
        case .hexagon, .parallelogram, .trapezoid: return (height * 0.35, 0)
        case .tallHexagon: return (2, height * 0.12 + 6)
        case .squareBracket, .roundBracket, .curlyBracket, .angleBracket: return (6, 4)
        case .leftArrow, .rightArrow: return (height * 0.55, 3)
        case .cloud: return (width * 0.14 + 8, height * 0.3 + 6)
        case .bookmark: return (height * 0.25, 0)
        case .star:
            // A regular one, as Xmind draws it.
            let side = max(width * 2.1, height * 3.4)
            return ((side - width) / 2, (side * 0.951 - height) / 2)
        case .heart: return (width * 0.35 + 6, height * 0.6 + 8)
        case .stack: return (2, 4)
        default: return (0, 0)
        }
    }

    /// Only the sides are drawn, as `[ ]`, `( )`, `{ }` or `< >`.
    public var isBracket: Bool {
        [.squareBracket, .roundBracket, .curlyBracket, .angleBracket].contains(self)
    }

    /// No filled outline; the topic sits directly on the canvas.
    public var isOpen: Bool { self == .underline || self == .doubleUnderline || self == .none }
}

public struct SheetStyles: Equatable, Sendable {
    public private(set) var byTopic: [String: ResolvedStyle] = [:]
    /// Canvas colour of the theme, nil without one.
    public private(set) var background: String?

    public subscript(id: String) -> ResolvedStyle { byTopic[id] ?? ResolvedStyle() }

    /// Branch colours of a sheet without a theme.
    static let defaultPalette = ["#4F7DF3", "#F0953F", "#55B467", "#A664D8",
                                 "#E2607F", "#2FA7A0", "#6366D9", "#A98467"]

    /// What Xmind takes where a theme has nothing to say.
    private static let fallback: [String: [String: String]] = {
        let elbow = LineStyle.Shape.roundedElbow.lineClass, box = TopicShape.roundedRect.shapeClass
        func look(_ fill: String, _ text: String, size: Int, weight: Int, shape: String = box, line: String = elbow) -> [String: String] {
            ["svg:fill": fill, "fo:color": text, "fo:font-size": "\(size)pt", "fo:font-weight": "\(weight)",
             "shape-class": shape, "line-class": line, "line-width": "2pt"]
        }
        let mark = look("#00897B", "#FFFFFF", size: 14, weight: 400)
        return ["centralTopic": look("#3949AB", "#FFFFFF", size: 30, weight: 800, line: LineStyle.Shape.curve.lineClass)
                    .merging(["line-color": "#141414"]) { $1 },
                "mainTopic": look("#EEEEEE", "#333333", size: 18, weight: 500),
                "subTopic": look("none", "#0A0E16", size: 14, weight: 400, shape: TopicShape.underline.shapeClass),
                "floatingTopic": mark.merging(["fo:font-weight": "500"]) { $1 }, "summaryTopic": mark, "calloutTopic": mark]
    }()

    /// Lines a theme leaves out go on as they came, borders are like the
    /// topic's line, and with a colour theme colours follow it.
    private static func absent(_ key: String, _ topicClass: String, hasColorTheme: Bool) -> JSONValue? {
        if key.hasPrefix("border-line-") || key.hasPrefix("line-") && key != "line-class" && topicClass != "centralTopic" {
            return .string("inherited")
        }
        if hasColorTheme, key == "svg:fill" || key == "fo:color" { return nil }
        return fallback[topicClass]?[key].map(JSONValue.string)
    }

    public init(sheet: Sheet) {
        let theme = sheet.theme?.objectValue ?? [:]
        let hasColorTheme = theme["colorThemeId"]?.stringValue != nil
        func properties(_ topicClass: String) -> [String: JSONValue] {
            theme[topicClass]?["properties"]?.objectValue ?? [:]
        }
        let map = sheet.mapProperties
        let hasTheme = !map.isEmpty || !properties("centralTopic").isEmpty
        background = Self.background(of: sheet)
        let canvasText = background.map(Self.text)
        let global = properties("global")
        // "none" is a theme with all branches in one colour.
        let colors = Self.palette(map["multi-line-colors"]?.stringValue)
        let palette = colors.isEmpty ? nil : colors
        let themeColors = Self.palette(map["color-list"]?.stringValue)
        let isCompact = sheet.isCompact, showsNotes = sheet.showsNotes
        let colorsFreeTopics = sheet.colorsFreeTopics && palette != nil
        let isTapered = map["line-tapered"]?.stringValue == "tapered"
        let numbers = sheet.rootTopic.numberingPrefixes()
        var styles: [String: ResolvedStyle] = [:]
        var matrixCells: Set<String> = []

        func resolve(_ topic: Topic, topicClass: String, depth: Int,
                     parent: ResolvedStyle?, branch: String?) -> ResolvedStyle {
            let own = topic.style?.properties ?? [:]
            // The theme's looks for this topic, the more particular first:
            // very important / important / crossed out, its level, its kind.
            let classes = [topic.rawFields["class"]?.stringValue,
                           topicClass == "subTopic" ? "level\(depth + 1)" : nil,
                           topicClass].compactMap { $0.map(properties) }
            let themed = classes[classes.count - 1]
            /// Own value, else the sheet's, else the theme's.
            func raw(_ key: String) -> JSONValue? {
                let optsOut = classes.contains { $0["global_" + key] != nil }
                return own[key] ?? (optsOut ? nil : global[key])
                    ?? classes.lazy.compactMap { $0[key] }.first
                    ?? (hasTheme ? Self.absent(key, topicClass, hasColorTheme: hasColorTheme) : nil)
            }
            /// "inherited" (from the line this topic hangs on) is no value.
            func value(_ key: String) -> JSONValue? {
                raw(key).flatMap { $0.stringValue == "inherited" ? nil : $0 }
            }
            var style = ResolvedStyle()
            style.depth = depth
            let isAttached = topicClass == "mainTopic" || topicClass == "subTopic"
            style.isInTable = topic.structure == .treeTable || topic.structure == .matrix
                || topic.structure == nil && isAttached && parent?.isInTable == true
            style.isCompact = isCompact
            if topic.note != nil {
                style.showsNote = topic.rawFields["notesDisplay"]?.stringValue.map { $0 == "block" } ?? showsNotes
            }
            let takesBranchColor = colorsFreeTopics && topicClass == "floatingTopic"
            style.number = numbers[topic.id]
            style.branchColor = branch ?? parent?.branchColor
                ?? Self.color(value("line-color")) ?? Self.defaultPalette[0]

            // Shape and fill
            style.shape = value("shape-class")?.stringValue
                .flatMap(TopicShape.init(shapeClass:)) ?? .roundedRect
            let fill = value("svg:fill")?.stringValue ?? ""
            let pattern = value("fill-pattern")?.stringValue
            let fillIsNone = pattern == "none" || fill == "none" || (fill.count == 9 && fill.hasSuffix("00"))
            if takesBranchColor, own["svg:fill"] == nil {
                style.fill = style.branchColor
            } else if fillIsNone {
                style.fill = nil
            } else if let color = Self.color(value("svg:fill"), over: background) {
                style.fill = color
            } else {
                switch topicClass {
                case "centralTopic", "mainTopic", "floatingTopic", "summaryTopic", "calloutTopic":
                    style.fill = style.branchColor
                default:
                    // A pale shade of the branch colour, as Xmind has it.
                    guard hasTheme, pattern != nil else { break }
                    style.fill = palette == nil ? parent?.line.color ?? style.branchColor
                        : Self.color(.string(style.branchColor + "33"), over: background)
                }
            }
            if style.shape.isOpen && own["svg:fill"] == nil && (pattern == nil || style.shape == .none) { style.fill = nil }

            // Text
            style.fontFamily = Self.fontFamily(value("fo:font-family"))
            style.fontSize = Self.number(value("fo:font-size"))
                ?? (depth == 0 ? 20 : depth == 1 ? 15 : 14)
            style.isBold = FontWeight.isBold(value("fo:font-weight")) ?? (depth <= 1 && !hasTheme)
            style.isItalic = value("fo:font-style")?.stringValue == "italic"
            let decoration = value("fo:text-decoration")?.stringValue ?? ""
            style.isUnderlined = decoration.contains("underline")
            style.isStruckThrough = decoration.contains("line-through")
            style.alignment = value("fo:text-align")?.stringValue ?? (depth == 0 ? "center" : "left")
            style.textTransform = value("fo:text-transform")?.stringValue
            if let color = Self.color(value("fo:color")) {
                style.textColor = color
            } else if hasTheme, let background {
                // Unfilled, the central topic is written in the colour it
                // would have been filled with.
                if topicClass == "centralTopic", style.fill == nil, let color = Self.color(themed["svg:fill"]),
                   HexColor.contrast(color, background) >= 3 {
                    style.textColor = color
                } else {
                    style.textColor = HexColor.readable(
                        on: style.fill ?? background,
                        tint: topicClass == "subTopic" && palette != nil ? style.branchColor : nil,
                        choices: palette == nil ? themeColors : [])
                }
            } else {
                style.textColor = style.fill.map(HexColor.contrastingTextColor(forFill:)) ?? canvasText
            }

            // Lines to the children
            style.line.color = Self.color(value("line-color")) ?? parent?.line.color
            // With branch colours the central topic's own line colour
            // never shows: each main branch's line takes its colour.
            // What a branch was given by hand goes for all of it.
            if palette != nil, own["line-color"] == nil { style.line.color = depth < 2 ? nil : parent?.line.color }
            style.line.width = Self.number(value("line-width")) ?? parent?.line.width ?? 2
            style.line.shape = value("line-class")?.stringValue
                .flatMap { LineStyle.Shape(rawValue: $0.components(separatedBy: ".").last ?? "") }
                ?? .curve
            if let pattern = value("line-pattern")?.stringValue {
                style.line.isHandDrawn = pattern.hasPrefix("handdrawn")
                style.line.pattern = LineStyle.Pattern(xmind: pattern)
                if pattern == "none" { style.line.shape = .none }
            } else if let parent {
                style.line.isHandDrawn = parent.line.isHandDrawn
                style.line.pattern = parent.line.pattern
            }
            style.line.isTapered = isTapered && depth == 0
            if let arrow = value("arrow-end-class")?.stringValue {
                let kind = arrow.components(separatedBy: ".").last ?? ""
                style.line.arrow = ["none", "attached", ""].contains(kind) ? nil : kind
            } else {
                style.line.arrow = parent?.line.arrow
            }
            // Border
            let isUnfilledBox = style.fill == nil && !style.shape.isOpen
            let inheritsWidth = raw("border-line-width")?.stringValue == "inherited"
            style.borderWidth = Self.number(value("border-line-width"))
                ?? (inheritsWidth ? style.line.width : isUnfilledBox ? 1.2 : style.shape.isOpen ? 2 : 0)
            let borderPattern = value("border-line-pattern")?.stringValue
            if style.shape == .none || borderPattern == "none" { style.borderWidth = 0 }
            style.borderPattern = borderPattern.map(LineStyle.Pattern.init(xmind:)) ?? style.line.pattern
            style.isHandDrawn = borderPattern?.hasPrefix("handdrawn") ?? style.line.isHandDrawn
            style.borderColor = Self.color(value("border-line-color"))
                ?? Self.color(value("line-color")) ?? style.line.color ?? style.branchColor
            if takesBranchColor, own["border-line-color"] == nil { style.borderColor = style.branchColor }

            return style
        }

        func visit(_ topic: Topic, topicClass: String, depth: Int,
                   parent: ResolvedStyle?, branch: String?) {
            var style = resolve(topic, topicClass: topicClass, depth: depth,
                                parent: parent, branch: branch)
            let isAttached = topicClass == "mainTopic" || topicClass == "subTopic"
            if style.isInTable, hasTheme { style.gridColor = (isAttached ? parent?.gridColor : nil) ?? style.borderColor }
            style.hidesLabels = isAttached && matrixCells.contains(topic.id)
            if topic.structure == .matrix {
                matrixCells.formUnion(topic.children.flatMap(\.children).map(\.id))
            }
            styles[topic.id] = style
            for (index, child) in topic.children.enumerated() {
                visit(child, topicClass: depth == 0 ? "mainTopic" : "subTopic",
                      depth: depth + 1, parent: style,
                      branch: depth == 0 ? branchColor(index, root: style) : nil)
            }
            let floating = properties("floatingTopic")
            for (index, free) in topic.detachedChildren.enumerated() {
                let own = colorsFreeTopics ? branchColor(index, root: style)
                    : Self.color(floating["line-color"]) ?? Self.color(floating["svg:fill"])
                visit(free, topicClass: "floatingTopic", depth: 1, parent: style,
                      branch: own ?? branchColor(topic.children.count + index, root: style))
            }
            for summary in topic.summaryTopics {
                visit(summary, topicClass: "summaryTopic", depth: 2, parent: style, branch: nil)
            }
            for callout in topic.callouts {
                visit(callout, topicClass: "calloutTopic", depth: 2, parent: style, branch: nil)
            }
        }
        func branchColor(_ index: Int, root: ResolvedStyle) -> String? {
            if let palette { return palette[index % palette.count] }
            // A theme without branch colours is one-coloured on purpose.
            if hasTheme { return root.line.color }
            return Self.defaultPalette[index % Self.defaultPalette.count]
        }
        visit(sheet.rootTopic, topicClass: "centralTopic", depth: 0, parent: nil, branch: nil)
        byTopic = styles
    }

    static func background(of sheet: Sheet) -> String? {
        color(sheet.mapProperties["svg:fill"])
            ?? sheet.theme?["backgroundColor"]?.stringValue // MindBridge 0.1
    }

    /// Text directly on the canvas.
    static func text(on background: String) -> String { HexColor.isDark(background) ? "#F5F6F8" : "#1F2430" }

    static func palette(_ list: String?) -> [String] {
        (list ?? "").split(separator: " ").compactMap { color(.string(String($0))) }
    }

    /// "#RRGGBB"; a see-through "#RRGGBBAA" is mixed with what is behind.
    static func color(_ value: JSONValue?, over background: String? = nil) -> String? {
        guard let text = value?.stringValue, let (r, g, b) = HexColor.components(text)
        else { return nil }
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 8, let alpha = UInt8(digits.suffix(2), radix: 16), alpha < 255 else {
            return HexColor.string(r: r, g: g, b: b)
        }
        let a = Double(alpha) / 255, behind = background.flatMap(HexColor.components) ?? (1, 1, 1)
        return HexColor.string(r: r * a + behind.r * (1 - a), g: g * a + behind.g * (1 - a),
                               b: b * a + behind.b * (1 - a))
    }

    static func number(_ value: JSONValue?) -> Double? {
        value?.numberValue ?? value?.stringValue.flatMap {
            Double($0.replacingOccurrences(of: "pt", with: "")
                .replacingOccurrences(of: "px", with: ""))
        }
    }

    /// First family of a CSS-like list: "'Droid Serif','NeverMind'".
    static func fontFamily(_ value: JSONValue?) -> String? {
        let first = value?.stringValue?.split(separator: ",").first
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) }
        return first?.isEmpty == false ? first : nil
    }
}

// MARK: - Numbering

/// Numbering of a topic (extension "org.xmind.ui.numbering").
public enum NumberingPattern: String, CaseIterable, Sendable {
    case arabic = "numeral-arabic"
    case roman = "numeral-roman"
    case lowercase = "alphabet-lowercase"
    case uppercase = "alphabet-uppercase"

    public var name: String {
        switch self {
        case .arabic: return "1, 2, 3"
        case .roman: return "I, II, III"
        case .lowercase: return "a, b, c"
        case .uppercase: return "A, B, C"
        }
    }

    init?(xmind value: String) {
        if let known = NumberingPattern(rawValue: value) { self = known }
        else if value.hasSuffix("arabic") { self = .arabic }
        else if value.hasSuffix("roman") { self = .roman }
        // XMind 8 and earlier MindBridge: org.xmind.numbering.lowercase
        else if value.hasSuffix("lowercase") { self = .lowercase }
        else if value.hasSuffix("uppercase") { self = .uppercase }
        else { return nil }
    }

    func text(_ number: Int) -> String {
        switch self {
        case .arabic: return String(number)
        case .roman:
            var rest = number, text = ""
            for (value, symbol) in [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"),
                                    (90, "XC"), (50, "L"), (40, "XL"), (10, "X"), (9, "IX"),
                                    (5, "V"), (4, "IV"), (1, "I")] {
                while rest >= value { text += symbol; rest -= value }
            }
            return text
        case .lowercase, .uppercase:
            // a … z, aa, ab …
            var rest = number, text = ""
            while rest > 0 {
                rest -= 1
                text = String(UnicodeScalar(UInt8(97 + rest % 26))) + text
                rest /= 26
            }
            return self == .uppercase ? text.uppercased() : text
        }
    }
}

extension Topic {
    static let numberingProvider = "org.xmind.ui.numbering"

    /// Content of a topic extension by provider; nil removes it.
    public subscript(extension provider: String) -> JSONValue? {
        get { rawFields[extension: provider] }
        set { rawFields[extension: provider] = newValue }
    }

    /// Numbering of this topic itself, as Xmind stores it.
    public var numbering: NumberingPattern? {
        get {
            self[extension: Self.numberingProvider]?["pattern"]?.stringValue
                .flatMap(NumberingPattern.init(xmind:))
        }
        set {
            self[extension: Self.numberingProvider] = newValue.map {
                .object(["pattern": .string($0.rawValue), "tiered": .bool(true)])
            }
        }
    }

    /// Number everything below this topic: 1, 1.1, 1.2, 2 …
    public var childNumbering: NumberingPattern? {
        get { children.first?.numbering }
        set {
            for index in children.indices {
                children[index].numbering = newValue
                children[index].childNumbering = newValue
            }
        }
    }

    func numberingPrefixes() -> [String: String] {
        var result: [String: String] = [:]
        func visit(_ topic: Topic, prefix: String?) {
            var count = 0 // only numbered siblings count
            for child in topic.children {
                var number: String?
                if let pattern = child.numbering {
                    count += 1
                    let tiered = child[extension: Self.numberingProvider]?["tiered"]?.boolValue ?? false
                    number = (tiered ? prefix.map { $0 + "." } ?? "" : "") + pattern.text(count)
                    result[child.id] = number
                }
                visit(child, prefix: number)
            }
            for other in topic.detachedChildren + topic.summaryTopics + topic.callouts {
                visit(other, prefix: nil)
            }
        }
        visit(self, prefix: nil)
        return result
    }
}

// MARK: - Relationships, boundaries, summaries

/// Look of a relationship, boundary or summary: its own style over the
/// theme's.
public struct MarkStyle: Equatable, Sendable {
    public var color: String?
    public var fill: String?
    /// Told not to have one, rather than to do as its line.
    public var isUnfilled: Bool
    public var textColor: String?
    public var fontSize: Double?
    public var textTransform: String?
    public var width: Double
    public var pattern: LineStyle.Pattern
    public var isHandDrawn: Bool
    /// Last part of the shape class: "curved", "roundedRect" …
    public var shape: String
    public var beginArrow: String
    public var endArrow: String

    /// `linePrefix`: what the names of the line's properties start with.
    init(own: [String: JSONValue], theme: JSONValue?, defaults: [String: String], linePrefix: String = "") {
        let own = own["style"]?["properties"]?.objectValue ?? [:]
        func text(_ key: String) -> String? {
            for value in [own[key], theme?["properties"]?[key]] {
                if let text = value?.stringValue ?? value?.numberValue.map({ "\($0)" }),
                   text != "inherited" { return text }
            }
            return defaults[key]
        }
        func color(_ key: String) -> String? {
            text(key).flatMap { HexColor.components($0) == nil ? nil : $0 }
        }
        func name(_ key: String) -> String {
            text(key)?.components(separatedBy: ".").last ?? ""
        }
        self.color = color(linePrefix + "line-color")
        fill = color("svg:fill")
        isUnfilled = fill == nil && text("svg:fill") != nil || text("fill-pattern") == "none"
        textColor = color("fo:color")
        fontSize = SheetStyles.number(text("fo:font-size").map(JSONValue.string))
        textTransform = text("fo:text-transform")
        width = text(linePrefix + "line-width").flatMap {
            Double($0.replacingOccurrences(of: "pt", with: ""))
        } ?? 2
        let line = text(linePrefix + "line-pattern") ?? "solid"
        if line == "none" { width = 0 }
        isHandDrawn = line.hasPrefix("handdrawn")
        pattern = LineStyle.Pattern(
            rawValue: line.replacingOccurrences(of: "handdrawn-", with: "")) ?? .solid
        shape = name("shape-class")
        beginArrow = name("arrow-begin-class")
        endArrow = name("arrow-end-class")
    }
}

extension Sheet {
    public func style(of relationship: Relationship) -> MarkStyle {
        MarkStyle(own: relationship.rawFields, theme: theme?["relationship"],
                  defaults: ["line-pattern": "dash", "shape-class": "curved",
                             "arrow-end-class": "triangle", "arrow-begin-class": "none"])
    }

    public func style(of boundary: Boundary) -> MarkStyle {
        MarkStyle(own: boundary.rawFields, theme: theme?["boundary"],
                  defaults: ["line-pattern": "dash", "shape-class": "roundedRect"])
    }

    /// Of the bracket that leads to a summary topic.
    public func summaryStyle(owner: String, topicId: String) -> MarkStyle {
        let own = rootTopic.find(id: owner)?.summaries.first { $0.topicId == topicId }
        return MarkStyle(own: own?.rawFields ?? [:], theme: theme?["summary"], defaults: [:])
    }
}

/// Set a style property inside the raw fields of a relationship or boundary.
public func setMarkStyle(_ rawFields: inout [String: JSONValue], _ key: String, _ value: String?) {
    var style = rawFields["style"]?.objectValue ?? ["id": .string(Topic.makeId())]
    var properties = style["properties"]?.objectValue ?? [:]
    properties[key] = value.map(JSONValue.string)
    style["properties"] = .object(properties)
    rawFields["style"] = .object(style)
}
