import SwiftUI
import AppKit

/// Hex <-> SwiftUI Color bridging. XMind style properties store colors as
/// "#RRGGBB" (sometimes "#AARRGGBB" or without the leading "#").
extension Color {
    init?(hex: String?) {
        guard let raw = hex?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        var digits = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        if digits.count == 3 { // #RGB shorthand
            digits = digits.map { "\($0)\($0)" }.joined()
        }
        guard let value = UInt64(digits, radix: 16) else { return nil }
        let r, g, b, a: Double
        switch digits.count {
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        case 8: // AARRGGBB (XMind/Java convention)
            a = Double((value >> 24) & 0xFF) / 255
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
        default:
            return nil
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// "#RRGGBB" in sRGB, or nil if the color can't be represented.
    var hexString: String? {
        guard let rgb = NSColor(self).usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
