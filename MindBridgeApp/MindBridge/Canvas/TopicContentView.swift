import MindBridgeCore
import SwiftUI

/// Images of a workbook's topics, decoded once.
@MainActor
final class TopicImages {
    static let shared = TopicImages()
    private let cache = NSCache<NSString, NSImage>()

    func image(_ topic: Topic, in entries: [String: Data]) -> NSImage? {
        topic.image?.entryName.flatMap { image(named: $0, in: entries) }
    }

    func image(named name: String, in entries: [String: Data]) -> NSImage? {
        guard let data = entries[name] else { return nil }
        // The size tells apart entries of different documents that share
        // a name.
        let key = "\(name)#\(data.count)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// Where the title is in a topic, for its editor.
struct TopicTitleBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// How a topic looks, without any interaction. The canvas, the thumbnail
/// and image export all draw topics with this.
struct TopicContentView: View {
    let topic: Topic
    let style: ResolvedStyle
    var image: NSImage?
    var isCell = false
    var scale: CGFloat = 1
    /// Hidden while the title is being edited.
    var showsTitle = true

    private var outline: TopicOutline {
        TopicOutline(shape: isCell ? .rect : style.shape, isHandDrawn: style.isHandDrawn && !isCell,
                     seed: topic.id.stableSeed, radius: (style.depth == 0 ? 12 : 8) * scale)
    }

    private var textColor: Color { Color(hex: style.textColor) ?? .primary }
    private var branchColor: Color { Color(hex: style.branchColor) ?? .accentColor }

    private var padding: Double { CoreTextMeasurer.padding(style).x }

    /// Only boxes have room at their sides; in an ellipse the text stays
    /// in the middle.
    private var side: HorizontalAlignment {
        guard isCell || style.shape.padding(width: 100, height: 20) == (0, 0) else { return .center }
        return style.alignment == "left" ? .leading : style.alignment == "right" ? .trailing : .center
    }

    var body: some View {
        content
            .padding(.horizontal, padding * 0.6 * scale)
            // A topic wider than its text shows which side that is on.
            .padding(side == .trailing ? .trailing : .leading, side == .center ? 0 : padding * 0.4 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: Alignment(horizontal: side, vertical: .center))
            .background { background }
    }

    @ViewBuilder private var background: some View {
        let border = Color(hex: style.borderColor) ?? branchColor
        let width = style.borderWidth * scale
        if isCell {
            Rectangle().fill(Color(hex: style.fill) ?? .clear)
            Rectangle().stroke(Color(hex: style.gridColor) ?? Color.secondary.opacity(0.55), lineWidth: scale)
        } else if style.shape.isOpen {
            if let fill = Color(hex: style.fill) { Rectangle().fill(fill) }
            if style.shape != .none, width > 0 {
                VStack(spacing: 2 * scale) {
                    Spacer(minLength: 0)
                    if style.shape == .doubleUnderline { Rectangle().fill(border).frame(height: width / 2) }
                    Rectangle().fill(border).frame(height: width)
                }
            }
        } else {
            if style.shape.isBracket {
                Rectangle().fill(Color(hex: style.fill) ?? .white.opacity(0.001))
            } else if let fill = Color(hex: style.fill) {
                outline.fill(fill)
            } else {
                // Unfilled; still takes clicks on its whole area.
                outline.fill(Color.white.opacity(0.001))
            }
            if width > 0 {
                outline.stroke(border, style: StrokeStyle(
                    lineWidth: width, dash: style.borderPattern.dashes.map { $0 * max(width, scale) }))
            }
        }
    }

    @ViewBuilder private var content: some View {
        let picture = image.map { image in
            Image(nsImage: image)
                // Formulas are written in the colour of the text.
                .renderingMode(topic.equation == nil ? .original : .template)
                .resizable().scaledToFit()
                .foregroundStyle(textColor)
                .frame(width: (CoreTextMeasurer.imageSize(topic)?.width ?? 0) * scale,
                       height: (CoreTextMeasurer.imageSize(topic)?.height ?? 0) * scale)
                .accessibilityLabel(topic.equation.map { "公式 \($0)" } ?? "圖片")
        }
        switch topic.image?.align {
        case "left": HStack(spacing: 8 * scale) { picture; texts }
        case "right": HStack(spacing: 8 * scale) { texts; picture }
        case "bottom": VStack(alignment: textSide, spacing: 6 * scale) { texts; picture }
        default: VStack(alignment: textSide, spacing: 6 * scale) { picture; texts }
        }
    }

    private var title: Text {
        let parts = CoreTextMeasurer.titleParts(topic, style).map { text, style in
            Text(text)
                .font(Font(CoreTextMeasurer.font(style, scale: scale, text: text) as CTFont))
                .underline(style.isUnderlined)
                .strikethrough(style.isStruckThrough)
                .foregroundStyle(Color(hex: style.textColor) ?? .primary)
        }
        return parts.dropFirst().reduce(parts[0], +)
    }

    private var textSide: HorizontalAlignment {
        style.alignment == "left" ? .leading : style.alignment == "right" ? .trailing : .center
    }

    private var texts: some View {
        VStack(alignment: textSide,
               spacing: CoreTextMeasurer.spacing * scale) {
            HStack(spacing: 5 * scale) {
                ForEach(CoreTextMeasurer.visibleMarkers(topic), id: \.markerId) { marker in
                    MarkerBadge(id: marker.markerId, size: style.fontSize * scale).foregroundStyle(textColor)
                }
                title
                    .multilineTextAlignment(style.alignment == "left" ? .leading
                                            : style.alignment == "right" ? .trailing : .center)
                    // System fonts get relatively wider when zoomed out;
                    // shrink a little instead of truncating.
                    .minimumScaleFactor(0.7)
                    .opacity(showsTitle ? 1 : 0)
                    .anchorPreference(key: TopicTitleBounds.self, value: .bounds) { $0 }
                ForEach(CoreTextMeasurer.trailingIcons(topic, style), id: \.self) { icon in
                    Image(systemName: icon)
                        .font(.system(size: 10 * scale, weight: .medium))
                        .foregroundStyle(textColor.opacity(0.7))
                }
            }
            ForEach(CoreTextMeasurer.badgeRows(topic, style), id: \.self) { row in
                HStack(spacing: CoreTextMeasurer.spacing * scale) {
                    ForEach(row, id: \.self, content: badge)
                }
                .frame(height: CoreTextMeasurer.badgeHeight * scale)
            }
            if let note = CoreTextMeasurer.noteText(topic, style) {
                Text(note)
                    .font(.system(size: CoreTextMeasurer.noteFontSize(style) * scale))
                    .foregroundStyle(textColor.opacity(0.85))
                    .multilineTextAlignment(.leading)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(CoreTextMeasurer.noteInset * scale)
                    .background(textColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 5 * scale))
            }
        }
    }

    private func badge(_ badge: TopicBadge) -> some View {
        let isLate = if case .dates(_, isLate: true) = badge { true } else { false }
        return HStack(spacing: 0) {
            switch badge {
            case .progress(let percent):
                Capsule().fill(textColor.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule().fill(percent >= 100 ? Color(hex: "#3FA66A")! : textColor.opacity(0.75))
                            .frame(width: 28 * scale * Double(percent) / 100)
                    }
                    .frame(width: 28 * scale, height: 4 * scale)
                    .padding(.trailing, 4 * scale)
            case .assignee:
                Image(systemName: "person.fill").font(.system(size: 8 * scale))
                    .frame(width: 12 * scale, alignment: .leading)
            case .dates, .label: EmptyView()
            }
            // Small text runs wider than measured; better a little over
            // the padding than cut off.
            Text(badge.text).font(.system(size: 10 * scale, weight: .medium)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(isLate ? Color.white : textColor)
        .padding(.horizontal, 6 * scale)
        .frame(maxHeight: .infinity)
        .background(isLate ? Color(hex: "#D64545")! : textColor.opacity(0.12), in: Capsule())
    }
}

/// A whole map as a still picture: thumbnail, image and PDF export.
struct MapSnapshotView: View {
    let sheet: Sheet
    let layout: LayoutResult
    let styles: SheetStyles
    let entries: [String: Data]
    var margin: CGFloat = 40
    /// nil: transparent.
    var background: Color?

    init(sheet: Sheet, layout: LayoutResult? = nil, entries: [String: Data],
         margin: CGFloat = 40, background: Color? = nil) {
        self.sheet = sheet
        let styles = SheetStyles(sheet: sheet)
        self.styles = styles
        self.layout = layout ?? LayoutEngine().layout(
            sheet: sheet, measurer: CoreTextMeasurer(styles: styles))
        self.entries = entries
        self.margin = margin
        self.background = background
    }

    var size: CGSize {
        CGSize(width: layout.bounds.size.width + margin * 2,
               height: layout.bounds.size.height + margin * 2)
    }

    static func themeBackground(_ sheet: Sheet) -> Color {
        Color(hex: sheet.themeBackgroundColor) ?? .white
    }

    private var topicsById: [String: Topic] {
        var topics: [String: Topic] = [:]
        sheet.rootTopic.walk { topics[$0.id] = $0 }
        return topics
    }

    var body: some View {
        let origin = layout.bounds.origin
        let topics = topicsById
        let place = { (point: LayoutPoint) in
            CGPoint(x: point.x - origin.x + margin, y: point.y - origin.y + margin)
        }
        ZStack(alignment: .topLeading) {
            if let background { background }
            if sheet.watermark != nil {
                Canvas { context, area in
                    context.drawWatermark(
                        of: sheet, entries: entries,
                        in: LayoutRect(origin: LayoutPoint(x: origin.x - margin, y: origin.y - margin),
                                       size: LayoutSize(width: area.width, height: area.height)),
                        scale: 1, place: place)
                }
            }
            MapLines(sheet: sheet, layout: layout, styles: styles, scale: 1, place: place)
            ForEach(layout.frames.keys.sorted(), id: \.self) { id in
                if let frame = layout.frames[id], let topic = topics[id] {
                    TopicContentView(topic: topic, style: styles[id],
                                     image: TopicImages.shared.image(topic, in: entries),
                                     isCell: layout.cellTopicIds.contains(id))
                        .frame(width: frame.size.width, height: frame.size.height)
                        .position(place(frame.center))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        // A light theme's picture must not depend on the app's appearance.
        .environment(\.colorScheme, .light)
    }
}
