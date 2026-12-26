import AppKit
import SwiftUI
import MindBridgeCore

// MARK: - Text

/// The one place that turns slide text into attributed strings: what is
/// measured here is exactly what is drawn, at any zoom and in the PDF.
struct PitchTextKit: PitchMeasuring {
    static func attributed(_ text: String, size: CGFloat, weight: PitchWeight,
                           color: NSColor = .black, trailing: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineBreakStrategy = .standard
        paragraph.alignment = trailing ? .right : .left
        let isHeading = weight == .bold || weight == .semibold
        paragraph.lineSpacing = size * (isHeading ? 0.10 : 0.24)
        paragraph.paragraphSpacing = isHeading ? 0 : size * 0.12
        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight.fontWeight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            // Traditional glyph shapes whatever the system language is.
            NSAttributedString.Key(kCTLanguageAttributeName as String): "zh-Hant",
        ])
    }

    func height(_ text: String, size: CGFloat, weight: PitchWeight, width: CGFloat) -> CGFloat {
        Self.height(Self.attributed(text, size: size, weight: weight), width: width)
    }

    static func height(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }
}

private extension PitchWeight {
    var fontWeight: NSFont.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

// MARK: - Renderer

/// Draws a deck's slides into any graphics context: the presentation,
/// the slide grid and the PDF all use this.
@MainActor
final class PitchRenderer {
    let deck: PitchDeck
    private let images: [String: NSImage]
    private let mapDrawing: PitchMapDrawing

    init(deck: PitchDeck, workbook: Workbook) {
        self.deck = deck
        var images: [String: NSImage] = [:]
        for case .image(_, let entry) in deck.slides.flatMap(\.elements) where images[entry] == nil {
            images[entry] = workbook.extraEntries[entry].flatMap(NSImage.init(data:))
        }
        self.images = images
        mapDrawing = PitchMapDrawing(sheet: deck.sheet, entries: workbook.extraEntries)
    }

    convenience init(state: DocumentState) {
        self.init(deck: PitchDeck(state: state), workbook: state.workbook)
    }

    func palette(_ slide: PitchSlide, theme: PitchTheme) -> PitchPalette {
        PitchPalette(theme: theme, sheet: deck.sheet, slide: slide)
    }

    /// `context` has a top-left origin; the slide fills `size` at its own
    /// aspect ratio, centred on its background colour.
    func draw(_ slide: PitchSlide, theme: PitchTheme, in context: CGContext, size: CGSize) {
        let palette = palette(slide, theme: theme)
        let canvas = PitchDeck.canvas
        let scale = min(size.width / canvas.width, size.height / canvas.height)
        NSGraphicsContext.saveGraphicsState()
        context.saveGState()
        defer {
            context.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        context.setFillColor(palette.background.nsColor.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        let inset = CGPoint(x: (size.width - canvas.width * scale) / 2,
                            y: (size.height - canvas.height * scale) / 2)
        context.translateBy(x: inset.x, y: inset.y)
        context.scaleBy(x: scale, y: scale)
        // Edge-to-edge parts reach the screen's edge on 16:10 displays.
        let bleed = CGSize(width: inset.x / scale, height: inset.y / scale)
        for element in slide.elements { draw(element, palette: palette, bleed: bleed, in: context) }
        if slide.layout != .cover { drawNumber(slide, palette: palette) }
    }

    private func drawNumber(_ slide: PitchSlide, palette: PitchPalette) {
        let color = palette.color(.secondary).nsColor
        PitchTextKit.attributed("\(slide.id + 1)", size: 22, weight: .regular, color: color,
                                trailing: true)
            .draw(in: CGRect(x: 1304, y: 844, width: 200, height: 30))
    }

    private func draw(_ element: PitchElement, palette: PitchPalette, bleed: CGSize,
                      in context: CGContext) {
        switch element {
        case .text(let text):
            let string = PitchTextKit.attributed(
                text.string, size: text.size, weight: text.weight,
                color: palette.color(text.ink).nsColor, trailing: text.trailing)
            var rect = text.rect
            let height = PitchTextKit.height(string, width: rect.width)
            switch text.vertical {
            case .top: break
            case .middle: rect.origin.y += max(0, rect.height - height) / 2
            case .bottom: rect.origin.y += max(0, rect.height - height)
            }
            // One spare point: rounding must not drop the last line.
            rect.size.height = min(height, rect.height) + 1
            string.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading,
                                              .truncatesLastVisibleLine])
        case .box(let rect, let radius, let fill):
            var rect = rect
            if rect.maxY >= PitchDeck.canvas.height { // the cover's branch strip
                rect.origin.y += bleed.height
                let width = PitchDeck.canvas.width
                let stretch = (width + bleed.width * 2) / width
                rect.origin.x = rect.minX * stretch - bleed.width
                rect.size.width *= stretch
            }
            context.setFillColor(palette.color(fill).nsColor.cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius,
                                   transform: nil))
            context.fillPath()
        case .line(var start, var end, let width, let ink):
            if start.x <= 0 { start.x -= bleed.width }
            if end.x >= PitchDeck.canvas.width { end.x += bleed.width }
            context.setStrokeColor(palette.color(ink).nsColor.cgColor)
            context.setLineWidth(width)
            context.strokeLineSegments(between: [start, end])
        case .dot(let center, let radius, let ink):
            context.setFillColor(palette.color(ink).nsColor.cgColor)
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                           width: radius * 2, height: radius * 2))
        case .image(let rect, let entry):
            drawImage(entry, in: rect, palette: palette)
        case .map(let rect):
            mapDrawing.draw(in: rect, palette: palette, context: context)
        }
    }

    private func drawImage(_ entry: String, in rect: CGRect, palette: PitchPalette) {
        guard let image = images[entry], image.size.width > 0, image.size.height > 0 else {
            PitchTextKit.attributed("找不到圖片", size: 28, weight: .regular,
                                    color: palette.color(.secondary).nsColor).draw(in: rect)
            return
        }
        let scale = min(rect.width / image.size.width, rect.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: CGRect(x: rect.minX, y: rect.midY - size.height / 2,
                              width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                   hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
}

extension PitchDeck {
    /// The active sheet, with the canvas's colours for unstyled topics.
    @MainActor
    init(state: DocumentState) {
        let root = state.sheet.rootTopic
        self.init(sheet: state.sheet,
                  branchColors: root.children.map { state.styles[$0.id].branchColor },
                  rootColor: state.styles[root.id].fill ?? state.styles[root.id].branchColor,
                  measurer: PitchTextKit())
    }
}

// MARK: - The whole map

/// The map as it looks on the canvas, drawn as vectors on a card in its
/// own background colour.
@MainActor
private final class PitchMapDrawing {
    private let picture: MapSnapshotView
    private let background: Color

    init(sheet: Sheet, entries: [String: Data]) {
        picture = MapSnapshotView(sheet: sheet, entries: entries, margin: 24)
        background = MapSnapshotView.themeBackground(sheet)
    }

    func draw(in rect: CGRect, palette: PitchPalette, context: CGContext) {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.setFillColor(NSColor(background).cgColor)
        context.fillPath()
        let scale = min(rect.width / picture.size.width, rect.height / picture.size.height, 1.4)
        ImageRenderer(content: picture).render { size, draw in
            context.saveGState()
            // The slide's context runs down the page, the renderer's up.
            context.translateBy(x: rect.midX - size.width * scale / 2,
                                y: rect.midY + size.height * scale / 2)
            context.scaleBy(x: scale, y: -scale)
            draw(context)
            context.restoreGState()
        }
    }
}


private extension LayoutRect {
    var cgRect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }
}

// MARK: - PDF

@MainActor
enum PitchExporter {
    /// The active sheet's slides as a PDF, one page per slide, with
    /// selectable vector text.
    static func pdf(state: DocumentState) -> Data? {
        pdf(state: state, theme: .stored)
    }

    static func pdf(state: DocumentState, theme: PitchTheme) -> Data? {
        let renderer = PitchRenderer(state: state)
        let data = NSMutableData()
        var page = CGRect(origin: .zero, size: PitchDeck.canvas)
        let info = [kCGPDFContextTitle as String: state.sheet.rootTopic.title,
                    kCGPDFContextCreator as String: "MindBridge"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &page, info) else { return nil }
        for slide in renderer.deck.slides {
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: page.height)
            context.scaleBy(x: 1, y: -1)
            renderer.draw(slide, theme: theme, in: context, size: page.size)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
