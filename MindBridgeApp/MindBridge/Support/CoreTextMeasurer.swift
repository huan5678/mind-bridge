import AppKit
import MindBridgeCore

/// What the small print under a title shows: the task card and labels.
enum TopicBadge: Hashable {
    case progress(Int)
    case dates(String, isLate: Bool)
    case assignee(String)
    case label(String)

    var text: String {
        switch self {
        case .progress(let percent): "\(percent)%"
        case .dates(let text, _), .assignee(let text), .label(let text): text
        }
    }

    /// Bar or symbol before the text.
    var leadingWidth: Double {
        switch self {
        case .progress: 32
        case .assignee: 12
        case .dates, .label: 0
        }
    }
}

/// Sizes topics for the layout with the fonts and metrics that
/// TopicContentView draws them with.
struct CoreTextMeasurer: TopicMeasuring {
    let styles: SheetStyles

    init(styles: SheetStyles) { self.styles = styles }
    init(sheet: Sheet) { styles = SheetStyles(sheet: sheet) }

    static let badgeHeight = 16.0
    static let spacing = 4.0

    /// Space between the text and the edge of the topic.
    static func padding(_ style: ResolvedStyle) -> (x: Double, y: Double) {
        switch (style.depth, style.isCompact) {
        case (0, false): (20, 12)
        case (0, true): (15, 9)
        case (1, false): (14, 8)
        case (1, true): (9, 5)
        case (_, false): (10, 5)
        case (_, true): (7, 3)
        }
    }

    /// A note written out in its topic: a box of five lines at most.
    static let noteWidth = 200.0
    static let noteInset = 8.0

    static func noteText(_ topic: Topic, _ style: ResolvedStyle) -> String? {
        guard style.showsNote, let text = topic.note?.plainText.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    static func noteFontSize(_ style: ResolvedStyle) -> Double { max(11, style.fontSize * 0.7) }

    static func noteHeight(_ text: String, _ style: ResolvedStyle, width: Double) -> Double {
        let font = NSFont.systemFont(ofSize: noteFontSize(style))
        let height = (text as NSString).boundingRect(
            with: NSSize(width: width - noteInset * 2, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        let line = ("字" as NSString).size(withAttributes: [.font: font]).height
        return ceil(min(height, line * 5)) + noteInset * 2
    }

    static func customWidth(_ topic: Topic) -> Double? {
        // 0 means "as wide as it needs".
        topic.rawFields["customWidth"]?.numberValue.flatMap { $0 > 0 ? min(max($0, 40), 1200) : nil }
    }

    static func title(_ topic: Topic, _ style: ResolvedStyle) -> String {
        titleParts(topic, style).map(\.text).joined()
    }

    /// The title, numbering included, in stretches of one look.
    static func titleParts(_ topic: Topic, _ style: ResolvedStyle) -> [(text: String, style: ResolvedStyle)] {
        func cased(_ text: String) -> String {
            switch style.textTransform {
            case "uppercase": text.uppercased()
            case "lowercase": text.lowercased()
            case "capitalize": text.capitalized
            default: text
            }
        }
        let number = style.number.map { [("\($0). ", style)] } ?? []
        let runs = topic.titleRuns
        guard runs.isEmpty else { return number + runs.map { (cased($0.text), style.applying($0)) } }
        return [((number.first?.0 ?? "") + (topic.title.isEmpty ? " " : cased(topic.title)), style)]
    }

    func measure(_ topic: Topic) -> LayoutSize {
        let style = styles[topic.id]
        let padding = Self.padding(style)
        let image = Self.imageSize(topic)
        let imageBeside = topic.image?.align == "left" || topic.image?.align == "right"
        let custom = Self.customWidth(topic)
        let icons = Self.trailingIcons(topic, style).count
        let markers = Self.visibleMarkers(topic).count
        let besideTitle = Double(icons) * 16 + Double(markers) * (style.fontSize + 5)

        var maxTextWidth = 300 * max(1, style.fontSize / 14)
        if let custom {
            // The square that fits into a circle.
            let inside = style.shape == .circle ? custom * 0.71 : custom - padding.x * 2
            maxTextWidth = max(30, inside - 2 - besideTitle
                               - (imageBeside ? (image?.width ?? 0) + 8 : 0))
        }
        let title = NSMutableAttributedString()
        for part in Self.titleParts(topic, style) {
            title.append(NSAttributedString(
                string: part.text, attributes: [.font: Self.font(part.style, text: part.text)]))
        }
        let text = title.boundingRect(
            with: NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        var width = ceil(text.width) + 2
        var height = ceil(text.height)

        width += besideTitle
        if markers > 0 { height = max(height, style.fontSize + 4) }
        for row in Self.badgeRows(topic, style) {
            let rowWidth = row.reduce(0) { sum, badge in
                sum + (badge.text as NSString).size(
                    withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).width
                    + badge.leadingWidth + 14 + Self.spacing
            }
            width = max(width, rowWidth)
            height += Self.badgeHeight + Self.spacing
        }
        let note = Self.noteText(topic, style)
        if let note {
            width = max(width, custom.map { $0 - padding.x * 2 } ?? 0, Self.noteWidth)
            height += Self.noteHeight(note, style, width: width) + Self.spacing
        }
        if let image {
            if imageBeside {
                width += image.width + 8
                height = max(height, image.height)
            } else {
                width = max(width, image.width)
                height += image.height + 6
            }
        }
        let extra = style.shape.padding(width: width, height: height)
        var size = LayoutSize(width: width + (padding.x + extra.x) * 2,
                              height: height + (padding.y + extra.y) * 2)
        if let custom {
            size.width = max(custom, image?.width ?? 0, note == nil ? 0 : Self.noteWidth + padding.x * 2)
        }
        if style.shape == .circle {
            // Its own padding has the round of the circle in it already.
            let side = max(custom ?? 0, (width * width + height * height).squareRoot() + padding.y * 2)
            size = LayoutSize(width: side, height: side)
        }
        return LayoutSize(width: max(36, size.width), height: max(24, size.height))
    }

    static func imageSize(_ topic: Topic) -> CGSize? {
        guard let image = topic.image else { return nil }
        // As large as it is, up to Xmind's limit.
        if image.width == nil, image.height == nil, let size = image.naturalSize, size.width > 0, size.height > 0 {
            let scale = min(1, 200 / size.width, 200 / size.height)
            return CGSize(width: size.width * scale, height: size.height * scale)
        }
        let width = image.width ?? image.height ?? 120
        return CGSize(width: width, height: image.height ?? width)
    }

    /// Symbols after the title: note, link, attachment, voice memo.
    static func trailingIcons(_ topic: Topic, _ style: ResolvedStyle) -> [String] {
        var icons: [String] = []
        if topic.note != nil, noteText(topic, style) == nil { icons.append("text.alignleft") }
        if let href = topic.href {
            icons.append(topic.topicLink != nil ? "arrow.turn.down.right"
                         : href.hasPrefix("xap:") ? "paperclip" : "link")
        }
        return icons
    }

    static func visibleMarkers(_ topic: Topic) -> [Marker] {
        // The task card shows the progress already.
        let hidesProgress = taskBadges(topic).contains { if case .progress = $0 { true } else { false } }
        return Array((todoMarker(topic).map { [$0] } ?? [])
                     + topic.markers.filter { !hidesProgress || !$0.markerId.hasPrefix("task-") }.prefix(6))
    }

    /// Check box of a to-do made in Xmind, which has no marker; a circle
    /// for one with to-dos below it.
    private static func todoMarker(_ topic: Topic) -> Marker? {
        guard let status = topic.taskInfo.status, taskBadges(topic).isEmpty,
              !topic.markers.contains(where: { $0.markerId.hasPrefix("task-") }) else { return nil }
        let steps = topic.children.compactMap(\.taskInfo.status)
        let kind = steps.isEmpty ? "" : "group-"
        return Marker(markerId: "todo-" + kind + (status == .done ? "done" : steps.contains(.done) ? "partly" : "open"))
    }

    static func badgeRows(_ topic: Topic, _ style: ResolvedStyle) -> [[TopicBadge]] {
        [taskBadges(topic), style.hidesLabels ? [] : topic.labels.map { .label($0.title) }].filter { !$0.isEmpty }
    }

    /// Only for planned tasks: a bare to-do has its marker.
    private static func taskBadges(_ topic: Topic) -> [TopicBadge] {
        guard Prefs.showsTaskCard.value else { return [] }
        let info = topic.taskInfo
        var badges: [TopicBadge] = []
        let day = Date.FormatStyle.dateTime.month(.defaultDigits).day()
        let isLate = (info.progress ?? 0) < 100
            && (info.dueDate.map { $0 < Calendar.current.startOfDay(for: .now) } ?? false)
        switch (info.startDate, info.dueDate) {
        case (let start?, let due?) where !Calendar.current.isDate(start, inSameDayAs: due):
            badges.append(.dates("\(start.formatted(day))–\(due.formatted(day))", isLate: isLate))
        case (_, let due?): badges.append(.dates(due.formatted(day), isLate: isLate))
        case (let start?, nil): badges.append(.dates("\(start.formatted(day)) 起", isLate: false))
        case (nil, nil): break
        }
        if let assignee = info.assignee { badges.append(.assignee(assignee)) }
        if !badges.isEmpty, let progress = info.progress { badges.insert(.progress(progress), at: 0) }
        return badges
    }

    static func font(_ style: ResolvedStyle, scale: Double = 1, text: String = "") -> NSFont {
        let size = style.fontSize * scale
        var font = style.fontFamily.flatMap { family in
            NSFont(name: family, size: size)
                ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
        }
        if font != nil, style.isBold {
            font = NSFontManager.shared.convert(font!, toHaveTrait: .boldFontMask)
        }
        let base = font ?? substitute(for: style.fontFamily, size: size, isBold: style.isBold)
        guard style.isItalic else { return base }
        // Chinese fonts have no italic: slant them, as Xmind does.
        guard text.unicodeScalars.contains(where: { $0.value >= 0x2E80 }) else {
            return NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
        }
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(base, size, &slant, nil)
    }

    /// Xmind brings fonts of its own that this Mac may not have; keep at
    /// least their kind.
    private static func substitute(for family: String?, size: Double, isBold: Bool) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        guard let name = family?.lowercased(), !name.contains("sans") else { return system }
        let isSerif = ["serif", "times", "georgia", "garamond", "playfair", "song", "ming"]
            .contains(where: name.contains)
        guard isSerif, let serif = system.fontDescriptor.withDesign(.serif) else { return system }
        // Chinese in one font, punctuation included.
        let chinese = NSFontDescriptor(name: isBold ? "PingFangTC-Semibold" : "PingFangTC-Regular", size: size)
        return NSFont(descriptor: serif.addingAttributes([.cascadeList: [chinese]]), size: size) ?? system
    }
}
