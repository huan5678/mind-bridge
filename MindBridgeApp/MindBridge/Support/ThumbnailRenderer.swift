import SwiftUI
import AppKit
import MindBridgeCore

/// Offscreen snapshot of the map for Thumbnails/thumbnail.png inside the
/// .xmind package. Renders a simplified node diagram (connectors +
/// rounded rects + titles) with ImageRenderer; not a pixel copy of the
/// interactive canvas.
@MainActor
enum ThumbnailRenderer {
    static func render(workbook: Workbook, layout: LayoutResult,
                       sheetIndex: Int = 0,
                       size: CGSize = CGSize(width: 640, height: 400)) -> Data? {
        guard workbook.sheets.indices.contains(sheetIndex) else { return nil }
        let sheet = workbook.sheets[sheetIndex]
        let view = ThumbnailView(sheet: sheet, layout: layout)
            .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

private struct ThumbnailView: View {
    let sheet: Sheet
    let layout: LayoutResult

    var body: some View {
        GeometryReader { geometry in
            let bounds = layout.bounds
            let scale = min(
                geometry.size.width / CGFloat(max(bounds.size.width + 60, 1)),
                geometry.size.height / CGFloat(max(bounds.size.height + 60, 1)))
            let origin = CGPoint(
                x: geometry.size.width / 2 - CGFloat(bounds.center.x) * scale,
                y: geometry.size.height / 2 - CGFloat(bounds.center.y) * scale)
            ZStack {
                Color.white
                Canvas { context, _ in
                    for connector in layout.connectors {
                        var path = Path()
                        path.move(to: point(connector.start, origin, scale))
                        path.addCurve(to: point(connector.end, origin, scale),
                                      control1: point(connector.control1, origin, scale),
                                      control2: point(connector.control2, origin, scale))
                        context.stroke(path, with: .color(.gray),
                                       lineWidth: max(1, 2 * scale))
                    }
                }
                ForEach(Array(layout.frames.keys), id: \.self) { id in
                    if let frame = layout.frames[id], let topic = sheet.rootTopic.find(id: id) {
                        let rect = CGRect(
                            x: origin.x + CGFloat(frame.minX) * scale,
                            y: origin.y + CGFloat(frame.minY) * scale,
                            width: CGFloat(frame.size.width) * scale,
                            height: CGFloat(frame.size.height) * scale)
                        ZStack {
                            RoundedRectangle(cornerRadius: 6 * scale)
                                .fill(Color(hex: topic.style?.fillColor)
                                      ?? (id == sheet.rootTopic.id
                                          ? Color.accentColor.opacity(0.85)
                                          : Color.gray.opacity(0.15)))
                            Text(topic.title)
                                .font(.system(size: max(5, 13 * scale)))
                                .foregroundStyle(id == sheet.rootTopic.id
                                                 ? Color.white : Color.primary)
                                .lineLimit(2)
                                .padding(2)
                        }
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    }
                }
            }
        }
    }

    private func point(_ p: LayoutPoint, _ origin: CGPoint, _ scale: CGFloat) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(p.x) * scale,
                y: origin.y + CGFloat(p.y) * scale)
    }
}
