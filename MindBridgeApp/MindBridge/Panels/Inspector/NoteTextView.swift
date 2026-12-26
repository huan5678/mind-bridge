import AppKit
import MindBridgeCore

private extension NSAttributedString.Key {
    /// Formatting of a character and kind of its paragraph: what is
    /// edited and saved. Fonts and the like only show them.
    static let noteStyle = NSAttributedString.Key("MindBridgeNoteStyle")
    static let noteKind = NSAttributedString.Key("MindBridgeNoteKind")
}

private extension RichText.Kind {
    func atLevel(_ level: Int) -> RichText.Kind {
        switch self {
        case .bullet: .bullet(level)
        case .number: .number(level)
        default: self
        }
    }

    /// One step out: a level up, then out of the list, quote or heading.
    var outdented: RichText.Kind { (listLevel ?? 1) > 1 ? atLevel(listLevel! - 1) : .body }
}

/// Text view for RichText. Its string is only what was typed; bullets and
/// numbers are drawn beside it.
final class NoteTextView: FormattedTextView {
    typealias Style = RichText.Style
    typealias Kind = RichText.Kind

    var onSelect: () -> Void = {}
    var onResize: () -> Void = {}

    /// Kind of an empty last paragraph, which has no character to hold it.
    private var tailKind = Kind.body
    private var changeStart: (kind: Kind, reachesEnd: Bool, removesLines: Bool)?

    static func make() -> NoteTextView {
        // TextKit 1: the markers are placed with its layout manager.
        let view = NoteTextView(usingTextLayoutManager: false)
        view.configure()
        view.textContainerInset = NSSize(width: 4, height: 7)
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.autoresizingMask = [.width]
        view.setAccessibilityLabel("備註")
        view.load(RichText())
        return view
    }

    // MARK: Contents

    func load(_ text: RichText) {
        unmarkText()
        let selection = selectedRange()
        storage.setAttributedString(Self.attributed(text))
        tailKind = text.paragraphs.last?.kind ?? .body
        edits.removeAllActions()
        isTyping = false
        let location = min(selection.location, storage.length)
        setSelectedRange(NSRange(location: location, length: min(selection.length, storage.length - location)))
        refreshTyping()
        needsDisplay = true
        onChange()
    }

    /// What was typed so far; without the text an input method is still
    /// composing.
    var contents: RichText {
        let text = NSMutableAttributedString(attributedString: storage)
        if hasMarkedText() { text.deleteCharacters(in: markedRange()) }
        return text.length == 0 ? RichText() : Self.richText(text, tail: tailKind)
    }

    private var text: NSString { storage.string as NSString }

    private static func attributed(_ text: RichText) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, paragraph) in text.paragraphs.enumerated() {
            for run in paragraph.runs {
                result.append(NSAttributedString(string: run.text, attributes: attributes(paragraph.kind, run.style)))
            }
            if index < text.paragraphs.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: attributes(paragraph.kind, Style())))
            }
        }
        return result
    }

    private static func richText(_ text: NSAttributedString, tail: Kind) -> RichText {
        var paragraphs: [RichText.Paragraph] = []
        for range in paragraphRanges(text.string as NSString) {
            let kind = range.location < text.length
                ? text.attribute(.noteKind, at: range.location, effectiveRange: nil) as? Kind : tail
            var paragraph = RichText.Paragraph(kind: kind ?? .body)
            text.enumerateAttribute(.noteStyle, in: range) { style, part, _ in
                paragraph.runs.append(RichText.Run(text: (text.string as NSString).substring(with: part),
                                                   style: style as? Style ?? Style()))
            }
            paragraph.runs = paragraph.runs.merged
            paragraphs.append(paragraph)
        }
        return RichText(paragraphs: paragraphs)
    }

    /// Ranges between line feeds, without them.
    private static func paragraphRanges(_ text: NSString) -> [NSRange] {
        var ranges: [NSRange] = [], start = 0
        while true {
            let end = text.range(of: "\n", range: NSRange(location: start, length: text.length - start))
            guard end.location != NSNotFound else {
                return ranges + [NSRange(location: start, length: text.length - start)]
            }
            ranges.append(NSRange(location: start, length: end.location - start))
            start = end.location + 1
        }
    }

    // MARK: Look

    private static func attributes(_ kind: Kind, _ style: Style) -> [NSAttributedString.Key: Any] {
        var size = 13.0, isBold = style.isBold, indent = 0.0
        switch kind {
        case .heading(let level):
            size = level == 1 ? 19 : level == 2 ? 16 : 14
            isBold = true
        case .bullet(let level), .number(let level): indent = Double(level) * 20
        case .quote: indent = 12
        case .body, .code: break
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = indent
        paragraph.headIndent = indent
        paragraph.paragraphSpacing = 3
        var result: [NSAttributedString.Key: Any] = [.noteKind: kind, .noteStyle: style, .paragraphStyle: paragraph]
        if let script = style.tags.first(where: { $0 == "sub" || $0 == "sup" }) {
            result[.baselineOffset] = script == "sub" ? -size * 0.15 : size * 0.35
            size *= 0.75
        }
        let weight: NSFont.Weight = isBold ? .bold : .regular
        result[.font] = kind == .code || style.tags.contains("code")
            ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        // Chinese fonts have no italic; this slants any.
        if style.isItalic { result[.obliqueness] = 0.2 }
        if style.isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.isStruckThrough { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let link = style.link { result[.link] = link }
        result[.foregroundColor] = tint(style.color)
            ?? (kind == .quote ? NSColor.secondaryLabelColor : .labelColor)
        if style.element != nil {
            let attachment = NSTextAttachment()
            attachment.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "圖片")
            result[.attachment] = attachment
        }
        return result
    }

    override func setFrameSize(_ size: NSSize) {
        let isNewWidth = size.width != frame.width
        super.setFrameSize(size)
        // Not during the layout pass that sets the width.
        if isNewWidth { DispatchQueue.main.async { [weak self] in self?.onResize() } }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager else { return }
        let origin = textContainerOrigin
        var counts: [Int] = []
        for range in Self.paragraphRanges(text) {
            let kind = kind(at: range.location)
            let level = kind.listLevel ?? 0
            counts = Array((counts + Array(repeating: 0, count: max(level - counts.count, 0))).prefix(level))
            guard level > 0 || kind == .quote else { continue }
            if case .number = kind { counts[level - 1] += 1 } else if level > 0 { counts[level - 1] = 0 }

            var line: NSRect, baseline: CGFloat
            let font = NSFont.systemFont(ofSize: 13)
            if range.location < text.length {
                let glyphs = layoutManager.glyphRange(
                    forCharacterRange: NSRange(location: range.location, length: max(range.length, 1)),
                    actualCharacterRange: nil)
                line = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
                baseline = layoutManager.location(forGlyphAt: glyphs.location).y
                if kind == .quote {
                    line = line.union(layoutManager.lineFragmentRect(forGlyphAt: glyphs.upperBound - 1,
                                                                     effectiveRange: nil))
                }
            } else {
                line = layoutManager.extraLineFragmentRect
                baseline = font.ascender
            }
            line = line.offsetBy(dx: origin.x, dy: origin.y)
            guard line.insetBy(dx: 0, dy: -4).intersects(dirtyRect) else { continue }
            if kind == .quote {
                NSColor.tertiaryLabelColor.setFill()
                NSRect(x: line.minX + 5, y: line.minY, width: 2, height: line.height).fill()
                continue
            }
            var marker = ["•", "◦", "▪"][min(level, 3) - 1]
            if case .number = kind { marker = "\(counts[level - 1])." }
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
            marker.draw(at: NSPoint(x: line.minX + 5 + CGFloat(level) * 20 - 5
                                        - (marker as NSString).size(withAttributes: attributes).width,
                                    y: line.minY + baseline - font.ascender),
                        withAttributes: attributes)
        }
    }

    // MARK: State at the selection

    private func kind(at location: Int) -> Kind {
        location < storage.length
            ? storage.attribute(.noteKind, at: location, effectiveRange: nil) as? Kind ?? .body : tailKind
    }

    private var selectedParagraphs: [NSRange] {
        let selection = selectedRange()
        return Self.paragraphRanges(text).filter {
            $0.upperBound >= selection.location
                && ($0.location < selection.upperBound || $0.location <= selection.location)
        }
    }

    var selectedKinds: [Kind] { selectedParagraphs.map { kind(at: $0.location) } }

    private func styles(in range: NSRange) -> [Style] {
        var styles: [Style] = []
        storage.enumerateAttribute(.noteStyle, in: range) { style, part, _ in
            // Line ends have no look of their own.
            if text.substring(with: part) != "\n" { styles.append(style as? Style ?? Style()) }
        }
        return styles
    }

    /// Formatting all of the selection has, or the next typed text gets.
    var selectedStyle: Style {
        let all = styles(in: selectedRange())
        guard var style = all.first else { return typingAttributes[.noteStyle] as? Style ?? Style() }
        for other in all.dropFirst() {
            style.isBold = style.isBold && other.isBold
            style.isItalic = style.isItalic && other.isItalic
            style.isUnderlined = style.isUnderlined && other.isUnderlined
            style.isStruckThrough = style.isStruckThrough && other.isStruckThrough
            if style.link != other.link { style.link = nil }
        }
        return style
    }

    /// New text looks like the text before it, but does not extend a link.
    private func refreshTyping() {
        let location = selectedRange().location
        let isFirst = location == 0 || text.character(at: location - 1) == 0x0A
        func style(at index: Int) -> Style? {
            index < storage.length && text.character(at: index) != 0x0A
                ? storage.attribute(.noteStyle, at: index, effectiveRange: nil) as? Style : nil
        }
        let next = style(at: location)
        var typing = (isFirst ? next : style(at: location - 1)) ?? Style()
        if isFirst || typing.link != next?.link { typing.link = nil }
        typing.element = nil
        typingAttributes = Self.attributes(kind(at: isFirst ? location : location - 1), typing)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !hasMarkedText(), changeStart == nil else { return }
        isTyping = false
        if !stillSelecting { refreshTyping() }
        onSelect()
    }

    // MARK: Changes

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return false }
        let first = ranges.first?.rangeValue ?? selectedRange()
        let end = ranges.last?.rangeValue.upperBound ?? first.upperBound
        changeStart = (kind(at: Self.paragraphRanges(text).last { $0.location <= first.location }!.location),
                       end >= storage.length,
                       ranges.contains { text.substring(with: $0.rangeValue).contains("\n") })
        return true
    }

    override func didChangeText() {
        if let start = changeStart {
            if start.reachesEnd, text.length == 0 || text.hasSuffix("\n") {
                tailKind = text.length == 0 && start.removesLines ? .body : start.kind
            }
            // Joined paragraphs are of the first one's kind.
            if !hasMarkedText() { unifyParagraphs() }
            changeStart = nil
        }
        if !hasMarkedText() { refreshTyping() }
        super.didChangeText()
        needsDisplay = true
        onChange()
        onSelect()
    }

    private func unifyParagraphs() {
        storage.beginEditing()
        for range in Self.paragraphRanges(text) where range.location < storage.length {
            let line = NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location))
            let kind = kind(at: range.location)
            var isMixed = false
            storage.enumerateAttribute(.noteKind, in: line) { other, _, _ in isMixed = isMixed || other as? Kind != kind }
            if isMixed { apply(kind, in: line) }
        }
        storage.endEditing()
    }

    private func apply(_ kind: Kind? = nil, in range: NSRange, _ change: (inout Style) -> Void = { _ in }) {
        var parts: [(NSRange, Kind, Style)] = []
        storage.enumerateAttributes(in: range) { attributes, part, _ in
            var style = attributes[.noteStyle] as? Style ?? Style()
            change(&style)
            parts.append((part, kind ?? attributes[.noteKind] as? Kind ?? .body, style))
        }
        for (part, kind, style) in parts { storage.setAttributes(Self.attributes(kind, style), range: part) }
    }

    /// A change of formatting: one undo step, same text.
    private func changeFormat(_ change: () -> Void) {
        guard !hasMarkedText() else { return }
        registerUndo()
        isTyping = false
        storage.beginEditing()
        change()
        storage.endEditing()
        // The empty last line is laid out with the typing attributes.
        refreshTyping()
        if storage.length > 0 {
            layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: storage.length - 1, length: 1),
                                            actualCharacterRange: nil)
        }
        didChangeText()
    }

    func toggle(_ property: WritableKeyPath<Style, Bool>) {
        let isOn = selectedStyle[keyPath: property]
        let range = selectedRange()
        if range.length == 0 {
            var style = typingAttributes[.noteStyle] as? Style ?? Style()
            style[keyPath: property] = !isOn
            typingAttributes = Self.attributes(kind(at: selectedParagraphs[0].location), style)
            onSelect()
        } else {
            changeFormat { apply(in: range) { $0[keyPath: property] = !isOn } }
        }
    }

    func setKind(_ change: (Kind) -> Kind) {
        let ranges = selectedParagraphs
        guard ranges.contains(where: { change(kind(at: $0.location)) != kind(at: $0.location) }) else { return }
        changeFormat {
            for range in ranges {
                let kind = change(kind(at: range.location))
                if range.location == storage.length { tailKind = kind; continue }
                apply(kind, in: NSRange(location: range.location,
                                        length: min(range.length + 1, storage.length - range.location)))
            }
        }
    }

    func toggleList(numbered: Bool) {
        let isOn = selectedKinds.allSatisfy { kind in
            if case .number = kind { numbered } else if case .bullet = kind { !numbered } else { false }
        }
        setKind { kind in
            isOn ? .body : numbered ? .number(kind.listLevel ?? 1) : .bullet(kind.listLevel ?? 1)
        }
    }

    /// The selection, or the whole link the insertion point is in.
    var linkRange: NSRange {
        let selection = selectedRange()
        guard selection.length == 0, let link = linkAt(selection.location) ?? linkAt(selection.location - 1)
        else { return selection }
        var start = selection.location, end = selection.location
        while linkAt(start - 1) == link { start -= 1 }
        while linkAt(end) == link { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    func linkAt(_ location: Int) -> String? {
        guard location >= 0, location < storage.length else { return nil }
        return (storage.attribute(.noteStyle, at: location, effectiveRange: nil) as? Style)?.link
    }

    func setLink(_ link: String?) {
        let range = linkRange
        if range.length > 0 {
            changeFormat { apply(in: range) { $0.link = link } }
        } else if let link {
            var style = typingAttributes[.noteStyle] as? Style ?? Style()
            style.link = link
            insert(RichText(paragraphs: [.init(runs: [.init(text: link, style: style)])]))
        }
    }

    private func insert(_ text: RichText) {
        let range = selectedRange()
        let new = NSMutableAttributedString(attributedString: Self.attributed(text))
        guard new.length > 0, shouldChangeText(in: range, replacementString: new.string) else { return }
        // Goes on in the paragraph it is put into, unless that is empty.
        let start = selectedParagraphs[0]
        let isWholeLine = range.location == start.location && range.length >= start.length
        storage.replaceCharacters(in: range, with: new)
        if !isWholeLine || kind(at: range.location) == .body, let kind = changeStart?.kind {
            let line = Self.paragraphRanges(self.text).first { $0.upperBound >= range.location }!
            apply(kind, in: NSRange(location: line.location, length: min(line.length + 1, storage.length - line.location)))
        }
        didChangeText()
        setSelectedRange(NSRange(location: range.location + new.length, length: 0))
        scrollRangeToVisible(selectedRange())
    }

    override func restorer() -> () -> Void {
        let restore = super.restorer(), tail = tailKind
        return { [unowned self] in
            tailKind = tail
            restore()
        }
    }

    // MARK: Keys

    /// Esc: back to the map. The text is saved on the way out.
    override func cancelOperation(_ sender: Any?) {
        NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        if event.isKey("b") { toggle(\.isBold) }
        else if event.isKey("i") { toggle(\.isItalic) }
        else if event.isKey("u") { toggle(\.isUnderlined) }
        else { return super.performKeyEquivalent(with: event) }
        return true
    }

    override func insertNewline(_ sender: Any?) {
        let kind = selectedKinds[0]
        if kind != .body, selectedRange().length == 0, selectedParagraphs[0].length == 0 {
            return setKind(\.outdented)
        }
        super.insertNewline(sender)
        if case .heading = kind { setKind { _ in .body } }
    }

    override func insertTab(_ sender: Any?) {
        guard selectedKinds.allSatisfy({ $0.listLevel != nil }) else {
            window?.selectNextKeyView(sender)
            return
        }
        setKind { $0.atLevel(min($0.listLevel! + 1, RichText.maxListLevel)) }
    }

    override func insertBacktab(_ sender: Any?) {
        guard selectedKinds.allSatisfy({ $0.listLevel != nil }) else {
            window?.selectPreviousKeyView(sender)
            return
        }
        setKind(\.outdented)
    }

    override func deleteBackward(_ sender: Any?) {
        if selectedRange().length == 0, selectedRange().location == selectedParagraphs[0].location,
           selectedKinds[0] != .body {
            setKind(\.outdented)
        } else {
            super.deleteBackward(sender)
        }
    }

    // MARK: Pasteboard

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.html, .string] }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.html, .string] }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        var pasted = RichText()
        if type == .html, let html = pasteboard.string(forType: .html) { pasted = RichText(pastedHTML: html) }
        if pasted.isEmpty, let text = pasteboard.string(forType: .string) { pasted = RichText(plain: text) }
        insert(pasted)
        return !pasted.isEmpty
    }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let copied = Self.richText(storage.attributedSubstring(from: selectedRange()), tail: .body)
        return pasteboard.setString(type == .html ? "<meta charset=\"utf-8\">" + copied.html : copied.text,
                                    forType: type)
    }
}
