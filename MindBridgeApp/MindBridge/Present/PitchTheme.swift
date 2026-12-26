import AppKit
import MindBridgeCore

/// An opaque sRGB colour with the little arithmetic slides need.
struct PitchRGB: Equatable {
    var r: Double, g: Double, b: Double

    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    /// "#RRGGBB", "#RGB" or XMind's "#AARRGGBB" (alpha is ignored).
    init?(hex: String) {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6 || digits.count == 8,
              let value = UInt64(digits, radix: 16) else { return nil }
        self.init(r: Double((value >> 16) & 0xFF) / 255, g: Double((value >> 8) & 0xFF) / 255,
                  b: Double(value & 0xFF) / 255)
    }

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrast(with other: PitchRGB) -> Double {
        let light = max(luminance, other.luminance), dark = min(luminance, other.luminance)
        return (light + 0.05) / (dark + 0.05)
    }

    func mixed(with other: PitchRGB, _ amount: Double) -> PitchRGB {
        PitchRGB(r: r + (other.r - r) * amount, g: g + (other.g - g) * amount,
                 b: b + (other.b - b) * amount)
    }

    /// Moved towards black or white until it is readable on `background`.
    func readable(on background: PitchRGB, ratio: Double) -> PitchRGB {
        let target = background.luminance > 0.18 ? PitchRGB(r: 0, g: 0, b: 0)
                                                 : PitchRGB(r: 1, g: 1, b: 1)
        var result = self
        var amount = 0.0
        while result.contrast(with: background) < ratio, amount < 1 {
            amount += 0.08
            result = mixed(with: target, min(amount, 1))
        }
        return result
    }

    static let lightInk = PitchRGB(r: 1, g: 1, b: 1)
    static let darkInk = PitchRGB(r: 0.12, g: 0.13, b: 0.16)
}

/// Look of the slides. `map` follows the mind map's own background.
enum PitchTheme: String, CaseIterable, Identifiable {
    case map, light, paper, dark, contrast

    static let storageKey = "mindbridge.pitch.theme"
    static var stored: PitchTheme {
        UserDefaults.standard.string(forKey: storageKey).flatMap(PitchTheme.init) ?? .map
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .map: return "心智圖配色"
        case .light: return "明亮"
        case .paper: return "米白"
        case .dark: return "深色"
        case .contrast: return "高對比"
        }
    }

    /// Cover and section slides are filled with the branch colour.
    var fillsFeatureSlides: Bool { self == .map || self == .paper }

    func background(for sheet: Sheet) -> PitchRGB {
        switch self {
        case .map:
            return sheet.themeBackgroundColor.flatMap(PitchRGB.init(hex:))
                ?? PitchRGB(r: 1, g: 1, b: 1)
        case .light: return PitchRGB(r: 1, g: 1, b: 1)
        case .paper: return PitchRGB(r: 0.969, g: 0.949, b: 0.910)
        case .dark: return PitchRGB(r: 0.086, g: 0.094, b: 0.114)
        case .contrast: return PitchRGB(r: 0, g: 0, b: 0)
        }
    }
}

/// A theme's colours for one slide.
struct PitchPalette {
    let background: PitchRGB
    let ink: PitchRGB
    private let theme: PitchTheme
    private let accent: PitchRGB
    private let isFilled: Bool

    init(theme: PitchTheme, sheet: Sheet, slide: PitchSlide) {
        self.theme = theme
        let base = theme.background(for: sheet)
        accent = PitchRGB(hex: slide.accent) ?? .darkInk
        // A white central topic on a dark map would be a glaring white cover.
        let glares = base.luminance < 0.18 && min(accent.r, accent.g, accent.b) > 0.85
        isFilled = slide.isFeature && theme.fillsFeatureSlides && !glares
        background = isFilled ? accent : base
        // White on mid-tone branch colours, as on the map itself; dark ink
        // only where white would not be legible.
        ink = PitchRGB.lightInk.contrast(with: background) >= (isFilled ? 3 : 4.5)
            ? .lightInk : .darkInk
    }

    func color(_ role: PitchInk) -> PitchRGB {
        switch role {
        case .ink: return ink
        case .secondary:
            // On a filled slide full ink stays closest to legible.
            return ink.mixed(with: background, isFilled ? 0.12 : theme == .contrast ? 0.15 : 0.32)
        case .hairline: return ink.mixed(with: background, theme == .contrast ? 0.5 : 0.8)
        case .featureTitle:
            return isFilled || theme == .contrast ? ink : accent.readable(on: background, ratio: 4.5)
        case .accent(let hex):
            let color = PitchRGB(hex: hex) ?? ink
            return color.readable(on: background, ratio: theme == .contrast ? 7 : 3)
        case .tint(let hex):
            let color = PitchRGB(hex: hex) ?? ink
            return background.mixed(with: color, background.luminance > 0.4 ? 0.16 : 0.24)
        case .raw(let hex):
            return PitchRGB(hex: hex) ?? ink
        }
    }
}
