import MindBridgeCore
import SwiftUI

/// The note of a topic, with the formatting Xmind's notes have. Give each
/// topic's editor its own identity.
struct NoteEditor: View {
    private let note: Note?
    private let wantsFocus: Bool
    @StateObject private var editing: NoteEditing
    @State private var link: String?

    init(note: Note?, wantsFocus: Bool, commit: @escaping (Note?) -> Void,
         openTopic: @escaping (String) -> Void) {
        self.note = note
        self.wantsFocus = wantsFocus
        _editing = StateObject(wrappedValue: NoteEditing(note: note, commit: commit, openTopic: openTopic))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                button("bold", "粗體", shortcut: "⌘B", isOn: editing.style.isBold) { $0.toggle(\.isBold) }
                button("italic", "斜體", shortcut: "⌘I", isOn: editing.style.isItalic) { $0.toggle(\.isItalic) }
                button("underline", "底線", shortcut: "⌘U", isOn: editing.style.isUnderlined) { $0.toggle(\.isUnderlined) }
                button("strikethrough", "刪除線", isOn: editing.style.isStruckThrough) { $0.toggle(\.isStruckThrough) }
                Divider().frame(height: 14).padding(.horizontal, 3)
                button("list.bullet", "項目符號", isOn: editing.isBulleted) { $0.toggleList(numbered: false) }
                button("list.number", "編號", isOn: editing.isNumbered) { $0.toggleList(numbered: true) }
                Divider().frame(height: 14).padding(.horizontal, 3)
                button("link", "連結", isOn: editing.style.link != nil) { view in
                    link = view.linkAt(view.linkRange.location) ?? ""
                }
                .popover(isPresented: Binding(get: { link != nil }, set: { if !$0 { link = nil } }),
                         arrowEdge: .bottom) { linkEditor }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            Divider()
            NoteTextArea(view: editing.view)
                .frame(height: editing.height)
                .overlay(alignment: .topLeading) {
                    if editing.isEmpty {
                        Text("寫下補充說明").foregroundStyle(.tertiary)
                            .padding(.horizontal, 9).padding(.vertical, 7).allowsHitTesting(false)
                    }
                }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.14)))
        .onChange(of: note) { _, note in editing.follow(note) }
        .onChange(of: wantsFocus, initial: true) { _, wants in
            guard wants else { return }
            // The panel may only just be opening.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                editing.view.window?.makeFirstResponder(editing.view)
            }
        }
        .onDisappear { editing.save() }
    }

    private func button(_ icon: String, _ name: String, shortcut: String? = nil, isOn: Bool,
                        action: @escaping (NoteTextView) -> Void) -> some View {
        Button {
            editing.view.window?.makeFirstResponder(editing.view)
            action(editing.view)
        } label: {
            Image(systemName: icon)
                .frame(width: 26, height: 22)
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .background(isOn ? Color.accentColor.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(shortcut.map { "\(name)（\($0)）" } ?? name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var linkEditor: some View {
        let text = Binding(get: { link ?? "" }, set: { link = $0 })
        let target = NoteEditing.completedLink(text.wrappedValue)
        return VStack(alignment: .leading, spacing: 10) {
            TextField("https://", text: text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .accessibilityLabel("連結網址")
                .onSubmit { if let target { setLink(target) } }
            HStack {
                if editing.style.link != nil { Button("移除連結") { setLink(nil) } }
                Spacer()
                Button("套用") { if let target { setLink(target) } }
                    .keyboardShortcut(.defaultAction).disabled(target == nil)
            }
        }
        .padding(12)
    }

    private func setLink(_ target: String?) {
        editing.view.setLink(target)
        link = nil
    }
}

/// Keeps the text view and the topic's note in step.
@MainActor
final class NoteEditing: NSObject, ObservableObject, NSTextViewDelegate {
    let view = NoteTextView.make()
    @Published private(set) var style = RichText.Style()
    @Published private(set) var isBulleted = false
    @Published private(set) var isNumbered = false
    @Published private(set) var isEmpty = true
    @Published private(set) var height: CGFloat = 110

    private let commit: (Note?) -> Void
    private let openTopic: (String) -> Void
    /// The note as last read or written here, and as it is in the document.
    private var note: Note?
    private var latest: Note?
    /// Contents of the view that stand for `note`.
    private var saved = RichText()
    private var saving: Task<Void, Never>?

    init(note: Note?, commit: @escaping (Note?) -> Void, openTopic: @escaping (String) -> Void) {
        self.commit = commit
        self.openTopic = openTopic
        self.note = note
        latest = note
        super.init()
        load(note)
        view.delegate = self
        view.onChange = { [weak self] in self?.changed() }
        view.onSelect = { [weak self] in self?.showSelection() }
        view.onEnd = { [weak self] in self?.save() }
        view.onResize = { [weak self] in self?.fitHeight() }
        changed()
        showSelection()
        // Selector based: runs within `post`, and ends with this object.
        NotificationCenter.default.addObserver(self, selector: #selector(save),
                                               name: .mindBridgeCommitEditing, object: nil)
    }

    private func load(_ note: Note?) {
        view.load(note?.richText ?? RichText())
        saved = view.contents
    }

    private func changed() {
        let isEmpty = view.string.isEmpty && view.selectedKinds == [.body]
        if self.isEmpty != isEmpty { self.isEmpty = isEmpty }
        fitHeight()
        saving?.cancel()
        guard view.contents != saved else { return }
        saving = Task {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { save() }
        }
    }

    private func fitHeight() {
        guard let layout = view.layoutManager, let container = view.textContainer else { return }
        layout.ensureLayout(for: container)
        let used = max(layout.usedRect(for: container).height, layout.extraLineFragmentRect.maxY)
        let height = min(max(used + view.textContainerInset.height * 2, 110), 340).rounded(.up)
        if self.height != height { self.height = height }
    }

    private func showSelection() {
        if style != view.selectedStyle { style = view.selectedStyle }
        let kinds = view.selectedKinds
        let isBulleted = kinds.allSatisfy { if case .bullet = $0 { true } else { false } }
        let isNumbered = kinds.allSatisfy { if case .number = $0 { true } else { false } }
        if self.isBulleted != isBulleted { self.isBulleted = isBulleted }
        if self.isNumbered != isNumbered { self.isNumbered = isNumbered }
    }

    /// Hand over what was typed. Never touches the text view's text, so an
    /// input method can go on composing.
    @objc func save() {
        saving?.cancel()
        catchUp()
        let text = view.contents
        guard latest == note, text != saved else { return }
        saved = text
        if text.isEmpty {
            note = nil
        } else {
            var new = note ?? Note(plainText: "")
            new.richText = text
            note = new
        }
        latest = note
        commit(note)
    }

    /// The document has another note now: undo, an AI summary …
    func follow(_ note: Note?) {
        latest = note
        catchUp()
        if view.contents != saved { changed() }
    }

    private func catchUp() {
        guard latest != note, !view.hasMarkedText() else { return }
        let typed = view.contents, before = note?.plainText ?? ""
        let isUnsaved = typed != saved
        note = latest
        load(latest)
        // Something was added while there was unsaved typing: keep both.
        if isUnsaved, let text = latest?.plainText, text.hasPrefix(before) {
            var addition = String(text.dropFirst(before.count))
            if !addition.hasPrefix("\n") { addition = "\n\n" + addition }
            view.load(typed.replacingText(with: typed.text + addition))
        }
    }

    // MARK: Links

    static func completedLink(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return RichText.allowedLink(text) ?? (text.contains(":") ? nil : "https://" + text)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let text = link as? String, let link = RichText.allowedLink(text) else { return true }
        if link.hasPrefix("xmind:#") {
            openTopic(String(link.dropFirst("xmind:#".count)))
        } else if let url = URL(string: link), url.isFileURL {
            // Shown, not opened: the file may be a program.
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if let url = URL(string: link) {
            NSWorkspace.shared.open(url)
        }
        return true
    }
}

private struct NoteTextArea: NSViewRepresentable {
    let view: NoteTextView

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Leaves the wheel to the panel when all of the note is visible.
        scroll.verticalScrollElasticity = .none
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
