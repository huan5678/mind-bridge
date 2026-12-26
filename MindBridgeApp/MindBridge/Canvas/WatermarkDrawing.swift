import MindBridgeCore
import SwiftUI

extension GraphicsContext {
    /// The sheet's watermark on `area` of the map. Canvas, pictures and
    /// exports all draw it with this, under everything else.
    @MainActor func drawWatermark(of sheet: Sheet, entries: [String: Data], in area: LayoutRect,
                                  scale: CGFloat, place: (LayoutPoint) -> CGPoint) {
        guard let mark = sheet.watermark else { return }
        var layer = self
        layer.opacity = mark.opacity
        func stamp(_ size: LayoutSize, _ draw: (GraphicsContext) -> Void) {
            for center in mark.centers(in: area, size: size) {
                var copy = layer
                let point = place(center)
                copy.translateBy(x: point.x, y: point.y)
                copy.rotate(by: .degrees(mark.degrees))
                draw(copy)
            }
        }
        if mark.isImage {
            guard let name = mark.source.flatMap(TopicImage.entryName(for:)),
                  let picture = TopicImages.shared.image(named: name, in: entries) else { return }
            let size = mark.imageSize, resolved = resolve(Image(nsImage: picture))
            // Too small to make out, and far too many of them.
            guard max(size.width, size.height) * scale >= 6 else { return }
            stamp(size) {
                $0.draw(resolved, in: CGRect(x: -size.width * scale / 2, y: -size.height * scale / 2,
                                             width: size.width * scale, height: size.height * scale))
            }
        } else {
            let text = mark.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, mark.fontSize * scale >= 5 else { return }
            var style = ResolvedStyle()
            style.fontFamily = mark.fontFamily ?? sheet.globalFont
            style.fontSize = mark.fontSize
            style.isBold = mark.isBold
            let ink = Color(hex: mark.color(on: sheet.themeBackgroundColor)) ?? .gray
            let resolved = resolve(Text(text)
                .font(Font(CoreTextMeasurer.font(style, scale: scale, text: text) as CTFont))
                .foregroundColor(ink))
            // Measured at full size, so that zooming does not shift copies.
            let size = (text as NSString).size(withAttributes: [.font: CoreTextMeasurer.font(style, text: text)])
            stamp(LayoutSize(width: size.width, height: size.height)) { $0.draw(resolved, at: .zero) }
        }
    }
}
