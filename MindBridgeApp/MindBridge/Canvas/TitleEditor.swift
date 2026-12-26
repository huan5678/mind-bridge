import MindBridgeCore
import SwiftUI

private extension NSAttributedString.Key {
    /// `TitleRun.properties` of the character; its look follows from them
    /// and the topic's style.
    static let titleProperties = NSAttributedString.Key("MindBridgeTitleProperties")
}

/// Edits a topic's title in place, with the formatting of its parts.
struct TitleEditor: NSViewRepresentable {
    enum Command {
        /// End editing: with the new title, without it, or going on to a child.
        case keep, cancel, addChild
        /// Hand over the title and stay.
        case save
    }

    let state: DocumentState
    let runs: [TitleRun]
    let style: ResolvedStyle
    let scale: CGFloat
    let onChange: ([TitleRun]) -> Void
    let onCommand: (Command) -> Void

    func makeNSView(context: Context) -> TitleTextView {
        let view = TitleTextView(usingTextLayoutManager: false)
        view.configure()
        view.load(runs, style, scale: scale)
        view.setAccessibilityLabel("主題文字")
        view.onStart = { [weak view, weak state] in
            guard let view, let state else { return }
            view.window?.makeFirstResponder(view)
            view.selectAll(nil)
            state.titleEditor = view
            // The key that started the editing goes to the text view as an
            // event, so input methods see it too.
            if let event = state.keyForEditor {
                state.keyForEditor = nil
                DispatchQueue.main.async { NSApp.postEvent(event, atStart: true) }
            }
        }
        return view
    }

    func updateNSView(_ view: TitleTextView, context: Context) {
        view.onChange = { [weak view] in if let view { onChange(view.runs) } }
        view.onEnd = { onCommand(.keep) }
        view.onCommand = onCommand
        view.show(style, scale: scale)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TitleTextView, context: Context) -> CGSize? {
        nsView.fittingText(minWidth: 94, maxWidth: 324)
    }
}

final class TitleTextView: FormattedTextView {
    /// Once, when the view is in its window.
    var onStart: (() -> Void)?
    var onCommand: (TitleEditor.Command) -> Void = { _ in }

    private var style: ResolvedStyle!
    private var scale: CGFloat = 1

    override func configure() {
        super.configure()
        textContainer?.lineFragmentPadding = 0
        textContainerInset = .zero
        isVerticallyResizable = false
        NotificationCenter.default.addObserver(self, selector: #selector(save),
                                               name: .mindBridgeCommitEditing, object: nil)
    }

    @objc private func save() {
        if window != nil, !hasMarkedText() { onCommand(.save) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let start = onStart else { return }
        onStart = nil
        // Not during SwiftUI's update.
        DispatchQueue.main.async(execute: start)
    }

    // MARK: Contents

    func load(_ runs: [TitleRun], _ style: ResolvedStyle, scale: CGFloat) {
        self.style = style
        self.scale = scale
        let text = NSMutableAttributedString()
        for run in runs { text.append(NSAttributedString(string: run.text, attributes: attributes(run.properties))) }
        storage.setAttributedString(text)
        typingAttributes = attributes([:])
    }

    var runs: [TitleRun] { runs(in: NSRange(location: 0, length: storage.length)) }

    private func runs(in range: NSRange) -> [TitleRun] {
        var runs: [TitleRun] = []
        storage.enumerateAttribute(.titleProperties, in: range) { properties, part, _ in
            runs.append(TitleRun(text: (string as NSString).substring(with: part),
                                 properties: properties as? [String: JSONValue] ?? [:]))
        }
        return runs.merged
    }

    /// The topic's own style, which its parts add to.
    func show(_ style: ResolvedStyle, scale: CGFloat) {
        guard style != self.style || scale != self.scale else { return }
        self.style = style
        self.scale = scale
        restyle { _ in }
    }

    private func attributes(_ properties: [String: JSONValue]) -> [NSAttributedString.Key: Any] {
        var style = style!.applying(TitleRun(text: "", properties: properties))
        let isSlanted = style.isItalic
        style.isItalic = false
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = style.alignment == "left" ? .left : style.alignment == "right" ? .right : .center
        var result: [NSAttributedString.Key: Any] = [
            .titleProperties: properties, .paragraphStyle: paragraph,
            // Readable also when the map is zoomed out.
            .font: CoreTextMeasurer.font(style, scale: max(scale, 0.75)),
            .foregroundColor: Self.tint(style.textColor) ?? .textColor,
        ]
        if isSlanted { result[.obliqueness] = 0.2 }
        if style.isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if style.isStruckThrough { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return result
    }

    /// Change the properties of all or a part of the text, and draw it anew.
    private func restyle(_ range: NSRange? = nil, _ change: (inout TitleRun) -> Void) {
        guard !hasMarkedText() else { return }
        var parts: [(NSRange, TitleRun)] = []
        let range = range ?? NSRange(location: 0, length: storage.length), isAll = range.length == storage.length
        storage.enumerateAttribute(.titleProperties, in: range) { properties, part, _ in
            var run = TitleRun(text: "", properties: properties as? [String: JSONValue] ?? [:])
            change(&run)
            parts.append((part, run))
        }
        storage.beginEditing()
        for (part, run) in parts { storage.setAttributes(attributes(run.properties), range: part) }
        storage.endEditing()
        var typing = TitleRun(text: "", properties: typingAttributes[.titleProperties] as? [String: JSONValue] ?? [:])
        if isAll { change(&typing) }
        typingAttributes = attributes(typing.properties)
    }

    func fittingText(minWidth: CGFloat, maxWidth: CGFloat) -> CGSize {
        let text = storage.length > 0 ? NSAttributedString(attributedString: storage)
            : NSAttributedString(string: "字", attributes: typingAttributes)
        let bounds = text.boundingRect(with: NSSize(width: maxWidth - 2, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        // An empty last line has no height of its own.
        let last = text.string.hasSuffix("\n") ? text.attributedSubstring(
            from: NSRange(location: 0, length: 1)).size().height : 0
        // 2: the insertion point.
        return CGSize(width: min(max(ceil(bounds.width) + 2, minWidth), maxWidth), height: ceil(bounds.height + last))
    }

    // MARK: Formatting

    /// A change of the topic's text style while its title is edited. With
    /// a part of the title selected it is for that part; otherwise (false)
    /// for the topic, whose parts then follow.
    func format(_ values: [String: String?]) -> Bool {
        let range = selectedRange()
        let values = values.filter { TitleRun.formattingKeys.contains($0.key) }
        guard window != nil, !values.isEmpty, !hasMarkedText() else { return false }
        guard range.length > 0, range.length < storage.length else {
            restyle { run in values.keys.forEach { run.properties[$0] = nil } }
            onChange()
            return false
        }
        let selected = runs(in: range).map(style!.applying)
        func isOn(_ property: KeyPath<ResolvedStyle, Bool>) -> Bool { selected.allSatisfy { $0[keyPath: property] } }
        registerUndo()
        isTyping = false
        restyle(range) { [style = style!] run in
            for (key, value) in values {
                var value = value
                // Menu and inspector ask for the opposite of the topic's
                // look; what counts here is that of the selection.
                if value != nil, key == "fo:font-weight" { value = isOn(\.isBold) ? "normal" : "bold" }
                if value != nil, key == "fo:font-style" { value = isOn(\.isItalic) ? "normal" : "italic" }
                if let wanted = value, key == "fo:text-decoration" {
                    let look = style.applying(run)
                    let underline = wanted.contains("underline") != style.isUnderlined
                        ? !isOn(\.isUnderlined) : look.isUnderlined
                    let strike = wanted.contains("line-through") != style.isStruckThrough
                        ? !isOn(\.isStruckThrough) : look.isStruckThrough
                    value = strike ? (underline ? "line-through underline" : "line-through")
                        : underline ? "underline" : "none"
                }
                run.properties[key] = value.map(JSONValue.string)
                // Not worth a property when the topic looks like that anyway.
                var plain = run
                plain.properties[key] = nil
                if style.applying(plain) == style.applying(run) { run = plain }
            }
        }
        didChangeText()
        return true
    }

    // MARK: Editing

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return false }
        // A title typed over is a new one, without the old one's formatting.
        if strings != nil, !hasMarkedText(), ranges.first?.rangeValue.length == storage.length {
            typingAttributes = attributes([:])
        }
        return true
    }

    override func restorer() -> () -> Void {
        let restore = super.restorer()
        return { [unowned self] in
            restore()
            // The zoom or the topic's style may be another by now.
            restyle { _ in }
        }
    }

    override func didChangeText() {
        super.didChangeText()
        onChange()
    }

    // ⌥Return inserts a line break.
    override func insertNewline(_ sender: Any?) { onCommand(.keep) }
    override func insertLineBreak(_ sender: Any?) { insertNewlineIgnoringFieldEditor(sender) }
    override func insertTab(_ sender: Any?) { onCommand(.addChild) }
    override func insertBacktab(_ sender: Any?) { onCommand(.keep) }
    override func cancelOperation(_ sender: Any?) { onCommand(.cancel) }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
}
