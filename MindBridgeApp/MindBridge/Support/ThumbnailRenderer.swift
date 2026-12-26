import AppKit
import MindBridgeCore
import SwiftUI

/// Thumbnails/thumbnail.png of the package: the map as it looks.
@MainActor
enum ThumbnailRenderer {
    static func render(sheet: Sheet, layout: LayoutResult, entries: [String: Data],
                       maxSide: CGFloat = 900) -> Data? {
        // Titles of a big map cannot be read at this size, and drawing
        // thousands of them would stall typing.
        if layout.frames.count > 500 {
            return png(outline(sheet, layout, maxSide: maxSide), scale: 1)
        }
        let view = MapSnapshotView(sheet: sheet, layout: layout, entries: entries,
                                   background: MapSnapshotView.themeBackground(sheet))
        return png(view, scale: min(2, maxSide / max(view.size.width, view.size.height, 1)))
    }

    private static func outline(_ sheet: Sheet, _ layout: LayoutResult, maxSide: CGFloat) -> some View {
        let styles = SheetStyles(sheet: sheet), bounds = layout.bounds
        let scale = maxSide / max(bounds.size.width, bounds.size.height, 1)
        let place = { (point: LayoutPoint) in
            CGPoint(x: (point.x - bounds.minX) * scale + 8, y: (point.y - bounds.minY) * scale + 8)
        }
        return Canvas { context, _ in
            for connector in layout.connectors {
                context.stroke(Path(connector, transform: place), with: .color(
                    Color(hex: styles[connector.toId].branchColor) ?? .secondary), lineWidth: 0.6)
            }
            for (id, frame) in layout.frames {
                let style = styles[id]
                let rect = CGRect(origin: place(frame.origin), size: CGSize(
                    width: frame.size.width * scale, height: max(frame.size.height * scale, 1)))
                context.fill(Path(rect), with: .color(
                    (Color(hex: style.fill ?? style.branchColor) ?? .secondary)
                        .opacity(style.fill == nil ? 0.5 : 1)))
            }
        }
        .frame(width: bounds.size.width * scale + 16, height: bounds.size.height * scale + 16)
        .background(MapSnapshotView.themeBackground(sheet))
    }

    private static func png(_ view: some View, scale: CGFloat) -> Data? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
