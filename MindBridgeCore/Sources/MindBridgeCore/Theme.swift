import Foundation

/// A whole-map colour theme: branch palette, canvas background and the
/// central topic's colours. Colours are `#RRGGBB` hex strings (the form
/// XMind style properties use).
///
/// Applying a theme returns a new `Sheet` where:
/// - the root topic gets `centralColor` fill / `centralTextColor` text;
/// - each first-level branch (free topics included, continuing the
///   sequence) gets the next palette colour, and its descendants inherit
///   that colour lightened towards white by depth;
/// - text colour per node is black or white, whichever contrasts with
///   the fill luminance;
/// - other style properties (font, shape…) are preserved;
/// - `sheet.theme` records `{id, name, backgroundColor, centralColor,
///   branchColors}` so the UI can paint the canvas background and the
///   choice survives .xmind write-back.
public struct MapTheme: Equatable, Sendable, Identifiable {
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

    public func applied(to sheet: Sheet) -> Sheet {
        var result = sheet
        let palette = branchColors.isEmpty ? [centralColor] : branchColors
        result.rootTopic = applyToRoot(sheet.rootTopic, palette: palette)
        result.theme = .object([
            "id": .string(id),
            "name": .string(name),
            "backgroundColor": .string(backgroundColor),
            "centralColor": .string(centralColor),
            "branchColors": .array(palette.map { .string($0) }),
        ])
        return result
    }

    private func applyToRoot(_ root: Topic, palette: [String]) -> Topic {
        var root = styled(root, fill: centralColor, text: centralTextColor)
        root.children = root.children.enumerated().map { index, child in
            applyToBranch(child, color: palette[index % palette.count], depth: 1)
        }
        root.detachedChildren = root.detachedChildren.enumerated().map { index, child in
            let paletteIndex = (root.children.count + index) % palette.count
            return applyToBranch(child, color: palette[paletteIndex], depth: 1)
        }
        return root
    }

    private func applyToBranch(_ topic: Topic, color: String, depth: Int) -> Topic {
        // Deeper levels lighten towards white so branch identity stays
        // readable without every node shouting at full saturation.
        let lightenFactor = depth <= 1 ? 0.0 : depth == 2 ? 0.35 : 0.55
        let fill = HexColor.lightened(color, towardsWhite: lightenFactor) ?? color
        var result = styled(topic, fill: fill,
                            text: HexColor.contrastingTextColor(forFill: fill))
        result.children = topic.children.map {
            applyToBranch($0, color: color, depth: depth + 1)
        }
        result.detachedChildren = topic.detachedChildren.map {
            applyToBranch($0, color: color, depth: depth + 1)
        }
        return result
    }

    private func styled(_ topic: Topic, fill: String, text: String) -> Topic {
        var result = topic
        var style = topic.style ?? TopicStyle()
        style.properties["svg:fill"] = .string(fill)
        style.properties["fo:color"] = .string(text)
        result.style = style
        return result
    }
}

/// The six built-in themes plus lookup/apply conveniences.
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
        branchColors: ["#FFC8DD", "#FFAFCC", "#BDE0FE", "#A2D2FF",
                       "#CDB4DB", "#B9FBC0", "#F1C0E8", "#FDE4CF"],
        backgroundColor: "#FFFEFB", centralColor: "#6D6875")
    public static let midnight = MapTheme(
        id: "midnight", name: "深夜",
        branchColors: ["#EF476F", "#FFD166", "#06D6A0", "#118AB2",
                       "#9B5DE5", "#F15BB5", "#00BBF9", "#FEE440"],
        backgroundColor: "#14161F", centralColor: "#F8F9FA",
        centralTextColor: "#14161F")

    public static let all: [MapTheme] = [classic, ocean, forest, warm, pastel, midnight]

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
        theme?["backgroundColor"]?.stringValue
    }
}

/// Minimal `#RRGGBB` helpers (also tolerates `#RGB` and missing `#`).
enum HexColor {
    static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 {
            text = text.map { "\($0)\($0)" }.joined()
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

    static func lightened(_ hex: String, towardsWhite factor: Double) -> String? {
        guard let (r, g, b) = components(hex) else { return nil }
        let f = min(1, max(0, factor))
        return string(r: r + (1 - r) * f, g: g + (1 - g) * f, b: b + (1 - b) * f)
    }

    static func contrastingTextColor(forFill hex: String) -> String {
        guard let (r, g, b) = components(hex) else { return "#1F2430" }
        // Relative luminance (sRGB coefficients, no gamma expansion —
        // close enough for a black/white choice).
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.6 ? "#1F2430" : "#FFFFFF"
    }
}
