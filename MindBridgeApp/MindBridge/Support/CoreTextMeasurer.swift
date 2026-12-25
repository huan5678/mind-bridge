import AppKit
import MindBridgeCore

/// Real text measuring for the layout engine, using AppKit/CoreText.
/// Padding matches MindBridgeCore's EstimatedMeasurer (28 x 14) so test
/// layouts and app layouts stay roughly comparable.
struct CoreTextMeasurer: TopicMeasuring {
    var defaultFontSize: Double = 14
    var maxTextWidth: Double = 300

    func measure(_ topic: Topic) -> LayoutSize {
        let fontSize = topic.style?.fontSize ?? defaultFontSize
        let font = Self.font(family: topic.style?.fontFamily,
                             size: fontSize,
                             bold: topic.style?.isBold ?? false)
        let title = topic.title.isEmpty ? " " : topic.title
        let bounds = (title as NSString).boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        var width = ceil(bounds.width) + 28
        var height = ceil(bounds.height) + 14

        // Badge row (labels / markers) and corner icons (note / link)
        // are drawn inside the node; reserve space for them.
        if !topic.labels.isEmpty || !topic.markers.isEmpty
            || topic.taskInfo.dueDate != nil {
            height += 20
            let labelText = topic.labels.map(\.title).joined(separator: "  ")
            let labelWidth = (labelText as NSString).size(
                withAttributes: [.font: NSFont.systemFont(ofSize: 10)]).width
            width = max(width, ceil(labelWidth) + 28)
        }
        if topic.note != nil || topic.href != nil {
            width += 16
        }
        return LayoutSize(width: max(48, width), height: max(30, height))
    }

    static func font(family: String?, size: Double, bold: Bool) -> NSFont {
        let weight: NSFont.Weight = bold ? .bold : .regular
        if let family, let custom = NSFont(name: family, size: size) {
            if bold {
                return NSFontManager.shared.convert(custom, toHaveTrait: .boldFontMask)
            }
            return custom
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }
}
