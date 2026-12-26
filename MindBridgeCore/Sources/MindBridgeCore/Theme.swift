import Foundation

/// A whole-map colour theme: branch palette, canvas background and the
/// central topic's colours. Colours are `#RRGGBB` hex strings (the form
/// XMind style properties use).
///
/// Applying a theme only writes `sheet.theme`, in Xmind's own format, so
/// both apps show it. `SheetStyles` turns it into what each topic looks
/// like. Topics keep whatever style they were given by hand.
public struct MapTheme: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var branchColors: [String]
    public var backgroundColor: String
    public var centralColor: String
    public var centralTextColor: String

    public init(id: String, name: String, branchColors: [String],
                backgroundColor: String, centralColor: String,
                centralTextColor: String = "#FFFFFF") {
        self.id = id
        self.name = name
        self.branchColors = branchColors
        self.backgroundColor = backgroundColor
        self.centralColor = centralColor
        self.centralTextColor = centralTextColor
    }

    /// Copy with a custom branch palette (empty palette falls back to
    /// the central colour for every branch when applied).
    public func withBranchColors(_ colors: [String]) -> MapTheme {
        var copy = self
        copy.branchColors = colors
        return copy
    }

    public var isDark: Bool { HexColor.isDark(backgroundColor) }

    /// `resettingTopics` also drops colours set by hand.
    public func applied(to sheet: Sheet, resettingTopics: Bool = false) -> Sheet {
        var result = sheet
        let palette = branchColors.isEmpty ? [centralColor] : branchColors
        var theme = sheet.theme?.objectValue ?? [:]
        // MindBridge 0.1 themes coloured every topic by hand and marked
        // the sheet with this key; those colours are not the user's.
        let isOldTheme = theme.removeValue(forKey: "branchColors") != nil
        theme.removeValue(forKey: "backgroundColor")
        theme.removeValue(forKey: "centralColor")
        if resettingTopics || isOldTheme {
            result.rootTopic.updateAll { topic in
                for key in ["svg:fill", "fo:color", "line-color", "border-line-color"] {
                    topic.style?.properties.removeValue(forKey: key)
                }
                if topic.style?.properties.isEmpty == true { topic.style = nil }
            }
        }
        func set(_ topicClass: String, _ colors: [String: String], defaults: [String: String]) {
            var object = theme[topicClass]?.objectValue ?? ["id": .string(Topic.makeId())]
            var properties = object["properties"]?.objectValue ?? [:]
            for (key, value) in defaults where properties[key] == nil {
                properties[key] = .string(value)
            }
            for (key, value) in colors { properties[key] = .string(value) }
            object["properties"] = .object(properties)
            theme[topicClass] = .object(object)
        }
        let accent = palette[0]
        set("map", ["svg:fill": backgroundColor,
                    "multi-line-colors": palette.joined(separator: " "),
                    "color-list": palette.joined(separator: " ")],
            defaults: ["line-tapered": "none"])
        set("centralTopic", ["svg:fill": centralColor, "fo:color": centralTextColor,
                             "line-color": centralColor, "border-line-color": centralColor],
            defaults: ["fo:font-size": "24pt", "fo:font-weight": "600", "line-width": "2pt",
                       "border-line-width": "0pt",
                       "shape-class": TopicShape.roundedRect.shapeClass,
                       "line-class": LineStyle.Shape.curve.lineClass])
        set("mainTopic", ["svg:fill": "inherited", "fo:color": "inherited",
                          "line-color": "inherited", "border-line-color": "inherited"],
            defaults: ["fo:font-size": "16pt", "fo:font-weight": "600", "fill-pattern": "solid",
                       "border-line-width": "0pt",
                       "shape-class": TopicShape.roundedRect.shapeClass,
                       "line-class": LineStyle.Shape.curve.lineClass])
        set("subTopic", ["svg:fill": "inherited", "fo:color": "inherited",
                         "line-color": "inherited", "border-line-color": "inherited"],
            defaults: ["fo:font-size": "14pt", "fo:font-weight": "400", "fill-pattern": "none",
                       "border-line-width": "1pt",
                       "shape-class": TopicShape.roundedRect.shapeClass,
                       "line-class": LineStyle.Shape.curve.lineClass])
        let text = ["fo:font-size": "14pt", "fo:font-weight": "400",
                    "shape-class": TopicShape.roundedRect.shapeClass]
        let floating = palette[palette.count - 1]
        set("floatingTopic", ["svg:fill": floating, "line-color": floating,
                              "fo:color": HexColor.contrastingTextColor(forFill: floating),
                              "border-line-color": floating],
            defaults: text.merging(["fill-pattern": "solid", "border-line-width": "0pt"]) { $1 })
        for topicClass in ["summaryTopic", "calloutTopic"] {
            set(topicClass, ["svg:fill": accent, "border-line-color": accent,
                             "fo:color": HexColor.contrastingTextColor(forFill: accent)],
                defaults: text.merging(["border-line-width": "0pt"]) { $1 })
        }
        // Xmind writes the title on a tab in the line's colour.
        set("boundary", ["svg:fill": accent, "line-color": accent,
                         "fo:color": HexColor.contrastingTextColor(forFill: accent)],
            defaults: ["line-width": "2", "line-pattern": "dash",
                       "shape-class": "org.xmind.boundaryShape.roundedRect"])
        set("summary", ["line-color": accent], defaults: ["line-width": "2pt"])
        set("relationship", ["line-color": accent,
                             "fo:color": isDark ? "#F5F6F8" : "#1F2430"],
            defaults: ["line-width": "2", "line-pattern": "dash",
                       "shape-class": "org.xmind.relationshipShape.curved",
                       "arrow-end-class": "org.xmind.arrowShape.triangle"])
        theme["id"] = .string(id)
        theme["name"] = .string(name)
        result.theme = .object(theme)
        result.dropOwnMapProperties(["svg:fill", "multi-line-colors", "color-list"])
        return result
    }
}

/// Outline and line look of the whole map, independent of its colours.
public struct MapSkeleton: Sendable, Identifiable {
    public var id: String
    public var name: String
    var central: TopicShape
    var main: TopicShape
    var sub: TopicShape
    var centralLine: LineStyle.Shape
    var line: LineStyle.Shape
    var isTapered = false
    var isHandDrawn = false
    var subBorder = 0.0

    public static let all: [MapSkeleton] = [
        .init(id: "round", name: "圓潤", central: .roundedRect, main: .roundedRect,
              sub: .roundedRect, centralLine: .curve, line: .curve, subBorder: 1),
        .init(id: "underline", name: "底線", central: .capsule, main: .underline,
              sub: .underline, centralLine: .bight, line: .bight),
        .init(id: "square", name: "俐落", central: .rect, main: .rect,
              sub: .none, centralLine: .elbow, line: .elbow),
        .init(id: "capsule", name: "膠囊", central: .capsule, main: .capsule,
              sub: .none, centralLine: .roundedElbow, line: .roundedElbow),
        .init(id: "tapered", name: "漸細", central: .ellipse, main: .roundedRect,
              sub: .none, centralLine: .curve, line: .curve, isTapered: true),
        .init(id: "sketch", name: "手繪", central: .roundedRect, main: .roundedRect,
              sub: .underline, centralLine: .curve, line: .curve, isHandDrawn: true),
    ]

    public func applied(to sheet: Sheet) -> Sheet {
        // Lines and shapes live in the theme, so there has to be one.
        var result = sheet.hasTheme ? sheet : Themes.classic.applied(to: sheet)
        var theme = result.theme?.objectValue ?? [:]
        func set(_ topicClass: String, _ values: [String: String]) {
            var object = theme[topicClass]?.objectValue ?? [:]
            var properties = object["properties"]?.objectValue ?? [:]
            for (key, value) in values { properties[key] = .string(value) }
            object["properties"] = .object(properties)
            theme[topicClass] = .object(object)
        }
        let pattern = isHandDrawn ? "handdrawn-solid" : "solid"
        set("map", ["line-tapered": isTapered ? "tapered" : "none"])
        set("centralTopic", ["shape-class": central.shapeClass, "line-class": centralLine.lineClass,
                             "line-pattern": pattern, "border-line-pattern": pattern])
        set("mainTopic", ["shape-class": main.shapeClass, "line-class": line.lineClass,
                          "line-pattern": pattern, "border-line-pattern": pattern,
                          "border-line-width": main.isOpen ? "3pt" : "0pt"])
        set("subTopic", ["shape-class": sub.shapeClass, "line-class": line.lineClass,
                         "line-pattern": pattern, "border-line-pattern": pattern,
                         "border-line-width": sub == .underline ? "2pt" : "\(subBorder)pt"])
        theme["skeletonId"] = .string(id)
        result.theme = .object(theme)
        result.dropOwnMapProperties(["line-tapered"])
        return result
    }
}

/// The built-in themes plus lookup/apply conveniences.
/// Custom themes are just `MapTheme` values — construct one directly or
/// derive from a built-in with `withBranchColors(_:)`.
public enum Themes {
    public static let classic = MapTheme(
        id: "classic", name: "經典彩虹",
        branchColors: ["#E4572E", "#F2A03D", "#F2C14E", "#7FB069",
                       "#2A9D8F", "#4361EE", "#7B5EA7", "#EF476F"],
        backgroundColor: "#FFFFFF", centralColor: "#2B2D42")
    public static let ocean = MapTheme(
        id: "ocean", name: "海洋",
        branchColors: ["#023E8A", "#0077B6", "#0096C7", "#00B4D8",
                       "#48CAE4", "#2A9D8F", "#5E60CE", "#5390D9"],
        backgroundColor: "#F2F8FC", centralColor: "#03045E")
    public static let forest = MapTheme(
        id: "forest", name: "森林",
        branchColors: ["#2D6A4F", "#40916C", "#74C69D", "#95D5B2",
                       "#606C38", "#BC6C25", "#DDA15E", "#52796F"],
        backgroundColor: "#F7FAF3", centralColor: "#1B4332")
    public static let warm = MapTheme(
        id: "warm", name: "暖陽",
        branchColors: ["#D62828", "#F77F00", "#FCBF49", "#EAE2B7",
                       "#C75146", "#AD6A6C", "#E09F3E", "#9E2A2B"],
        backgroundColor: "#FFFBF2", centralColor: "#6A040F")
    public static let pastel = MapTheme(
        id: "pastel", name: "粉彩",
        branchColors: ["#FFA6C1", "#F78FB3", "#9CCBF7", "#7FB8F0",
                       "#BFA0D6", "#93DDA8", "#E3A3D8", "#F9C49A"],
        backgroundColor: "#FFFEFB", centralColor: "#6D6875")
    public static let midnight = MapTheme(
        id: "midnight", name: "深夜",
        branchColors: ["#EF476F", "#FFD166", "#06D6A0", "#118AB2",
                       "#9B5DE5", "#F15BB5", "#00BBF9", "#FEE440"],
        backgroundColor: "#14161F", centralColor: "#F8F9FA",
        centralTextColor: "#14161F")

    static let business = MapTheme(
        id: "business", name: "商務",
        branchColors: ["#1F3C88", "#3A7CA5", "#5A8F7B", "#B08968", "#7D6B91", "#5C677D"],
        backgroundColor: "#FFFFFF", centralColor: "#14213D")
    static let morandi = MapTheme(
        id: "morandi", name: "莫蘭迪",
        branchColors: ["#A3967F", "#8E9AAF", "#B5838D", "#84A59D", "#C9ADA7", "#9A8C98"],
        backgroundColor: "#F6F3EE", centralColor: "#5E5A54")
    static let ink = MapTheme(
        id: "ink", name: "極簡黑白", branchColors: ["#2B2B2B", "#5C5C5C", "#8A8A8A"],
        backgroundColor: "#FFFFFF", centralColor: "#111111")
    static let sakura = MapTheme(
        id: "sakura", name: "櫻花",
        branchColors: ["#D4728C", "#E59BAF", "#8DAA7F", "#C98BB9", "#E8A87C", "#7FA6B8"],
        backgroundColor: "#FFF8F9", centralColor: "#9C3D54")
    static let deepSea = MapTheme(
        id: "deepSea", name: "深海",
        branchColors: ["#6EE2FD", "#3BB6E3", "#7FD1AE", "#F4C95D", "#8C9EFF", "#F28482"],
        backgroundColor: "#0B1B33", centralColor: "#B4F2FD", centralTextColor: "#0B1B33")
    static let graphite = MapTheme(
        id: "graphite", name: "石墨",
        branchColors: ["#D9D9D9", "#B8C1CC", "#E0B973", "#8FB8A8", "#C99AA5"],
        backgroundColor: "#2B2D31", centralColor: "#E8E8E8", centralTextColor: "#2B2D31")

    public static let all: [MapTheme] = [classic, ocean, forest, warm, pastel, business,
                                         morandi, ink, sakura, midnight, deepSea, graphite]

    public static func theme(id: String) -> MapTheme? {
        all.first { $0.id == id }
    }

    /// `Themes.apply(theme:to:)` — same as `theme.applied(to:)`.
    public static func apply(theme: MapTheme, to sheet: Sheet) -> Sheet {
        theme.applied(to: sheet)
    }
}

extension Sheet {
    /// Non-mutating theme application; see `MapTheme`.
    public func applying(theme: MapTheme) -> Sheet {
        theme.applied(to: self)
    }

    /// Background colour recorded by the last applied theme, if any.
    public var themeBackgroundColor: String? {
        SheetStyles.background(of: self)
    }

    public var hasTheme: Bool { theme?["centralTopic"] != nil }

    /// The sheet on another background. Text on it changes along unless
    /// the theme fixes its colour; then the theme is left alone.
    public func withBackground(_ hex: String) -> Sheet {
        let automatic = ["inherited", nil, SheetStyles.text(on: "#FFFFFF"), SheetStyles.text(on: "#000000")]
        guard automatic.contains(themeProperty("subTopic", "fo:color")),
              automatic.contains(themeProperty("mainTopic", "fo:color")) else { return self }
        var copy = self
        copy.setTheme("map", ["svg:fill": hex])
        if themeProperty("subTopic", "fo:color") != nil { copy.setTheme("subTopic", ["fo:color": "inherited"]) }
        return copy
    }
}

/// Minimal `#RRGGBB` helpers (also tolerates `#RGB` and missing `#`).
public enum HexColor {
    static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
        }
        // Xmind also writes #RRGGBBAA; fully transparent is no colour.
        if text.count == 8 {
            if text.hasSuffix("00") { return nil }
            text = String(text.prefix(6))
        }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255,
                Double((value >> 8) & 0xFF) / 255,
                Double(value & 0xFF) / 255)
    }

    static func string(r: Double, g: Double, b: Double) -> String {
        func channel(_ value: Double) -> Int {
            min(255, max(0, Int((value * 255).rounded())))
        }
        return String(format: "#%02X%02X%02X", channel(r), channel(g), channel(b))
    }

    public static func lightened(_ hex: String, towardsWhite factor: Double) -> String? {
        guard let (r, g, b) = components(hex) else { return nil }
        let f = min(1, max(0, factor))
        return string(r: r + (1 - r) * f, g: g + (1 - g) * f, b: b + (1 - b) * f)
    }

    static func isDark(_ hex: String) -> Bool {
        guard let (r, g, b) = components(hex) else { return false }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.4
    }

    /// 1 (the same) to 21, as WCAG counts it.
    static func contrast(_ one: String, _ other: String) -> Double {
        func luminance(_ hex: String) -> Double {
            guard let (r, g, b) = components(hex) else { return 1 }
            func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        let (a, b) = (luminance(one), luminance(other))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Text colour Xmind picks by itself: white where that can be read,
    /// else the clearest of `choices`, a dark shade of `tint`, or black.
    static func readable(on background: String, tint: String? = nil, choices: [String] = []) -> String {
        if contrast(background, "#FFFFFF") > 3 { return "#FFFFFF" }
        if let best = choices.max(by: { contrast(background, $0) < contrast(background, $1) }),
           contrast(background, best) > 3 { return best }
        guard let tint, let (r, g, b) = components(tint) else { return "#101010" }
        // The tint's hue and saturation at 20 % lightness.
        let high = max(r, g, b), low = min(r, g, b), light = (high + low) / 2
        guard high > low else { return "#333333" }
        let saturation = (high - low) / (1 - abs(2 * light - 1))
        func channel(_ value: Double) -> Double {
            0.2 + ((value - low) / (high - low) - 0.5) * saturation * 0.4
        }
        return string(r: channel(r), g: channel(g), b: channel(b))
    }

    public static func contrastingTextColor(forFill hex: String) -> String {
        guard let (r, g, b) = components(hex) else { return "#1F2430" }
        // Relative luminance (sRGB coefficients, no gamma expansion —
        // close enough for a black/white choice).
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.6 ? "#1F2430" : "#FFFFFF"
    }
}
