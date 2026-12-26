import SwiftUI

/// Text view that keeps the formatting of its text in attributes of its
/// own. Undo is its own as well: whole states instead of NSTextView's
/// ranges, so formatting is covered, and its steps never mix with the
/// document's.
class FormattedTextView: NSTextView {
    /// After every change, also while an input method composes.
    var onChange: () -> Void = {}
    /// The view is no longer edited.
    var onEnd: () -> Void = {}

    let edits = UndoManager()
    /// Typing that goes on belongs to the same undo step.
    var isTyping = false

    var storage: NSTextStorage { textStorage! }

    func configure() {
        isRichText = true
        importsGraphics = false
        allowsUndo = false
        usesFontPanel = false
        isAutomaticLinkDetectionEnabled = false
        drawsBackground = false
        isHorizontallyResizable = false
        textContainer?.widthTracksTextView = true
    }

    /// Colour of formatted text; nil for black, white and greys, which
    /// could vanish on the background of the editor.
    static func tint(_ hex: String?) -> NSColor? {
        Color(hex: hex).flatMap { NSColor($0).usingColorSpace(.sRGB) }
            .flatMap { $0.saturationComponent > 0.15 ? $0 : nil }
    }

    override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings strings: [String]?) -> Bool {
        guard super.shouldChangeText(inRanges: ranges, replacementStrings: strings) else { return false }
        // A new line starts a new step, as does moving the insertion point.
        let continues = strings?.allSatisfy { !$0.contains("\n") } ?? false
        if !isTyping || !continues { registerUndo() }
        isTyping = continues
        return true
    }

    /// Without what would not be saved: links it finds, vertical text.
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        let unwanted = [#selector(toggleAutomaticLinkDetection), #selector(changeLayoutOrientation)]
        for item in menu?.items ?? [] {
            guard let submenu = item.submenu,
                  submenu.items.contains(where: { $0.action.map(unwanted.contains) == true }) else { continue }
            submenu.items.removeAll { $0.action.map(unwanted.contains) == true }
            if submenu.items.isEmpty { menu?.removeItem(item) }
        }
        return menu
    }

    override func resignFirstResponder() -> Bool {
        defer { onEnd() }
        return super.resignFirstResponder()
    }

    // MARK: Undo

    /// Puts the present state back.
    func restorer() -> () -> Void {
        let text = NSAttributedString(attributedString: storage), selection = selectedRange()
        return { [unowned self] in
            storage.setAttributedString(text)
            setSelectedRange(selection)
            scrollRangeToVisible(selection)
        }
    }

    func registerUndo() {
        let restore = restorer()
        edits.registerUndo(withTarget: self) { view in
            view.registerUndo()
            restore()
            view.isTyping = false
            view.didChangeText()
        }
    }

    /// NSTextView would add steps of its own to it, whatever `allowsUndo` says.
    override var undoManager: UndoManager? { nil }

    @objc func undo(_ sender: Any?) { step(own: edits.canUndo, UndoManager.undo) }
    @objc func redo(_ sender: Any?) { step(own: edits.canRedo, UndoManager.redo) }

    /// With nothing left to undo here, the document's steps follow.
    private func step(own: Bool, _ action: (UndoManager) -> () -> Void) {
        guard !hasMarkedText() else { return }
        if own { action(edits)() } else if let document = nextResponder?.undoManager { action(document)() }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo): edits.canUndo || nextResponder?.undoManager?.canUndo == true
        case #selector(redo): edits.canRedo || nextResponder?.undoManager?.canRedo == true
        default: super.validateUserInterfaceItem(item)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.isKey("z") else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
        case .command where edits.canUndo: undo(nil)
        case [.command, .shift] where edits.canRedo: redo(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

extension NSEvent {
    /// With a Chinese keyboard layout only one of the two is a letter.
    func isKey(_ letter: String) -> Bool {
        charactersIgnoringModifiers?.lowercased() == letter || characters?.lowercased() == letter
    }
}
