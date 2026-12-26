import MindBridgeCore
import SwiftUI

/// 大綱: the sheet as an indented list, for writing without layout.
/// Return adds a line, Tab and ⇧Tab change its level, also while typing.
struct OutlineView: View {
    @ObservedObject var state: DocumentState
    @FocusState private var focus: Field?
    @State private var draft = ""
    @State private var editingSince = Date.distantPast
    /// The line only moved to another level: go on where the text ends.
    @State private var keepsCaretIn: String?

    private enum Field: Hashable { case list, editor(String) }

    private struct Row: Identifiable {
        let topic: Topic
        let depth: Int
        let kind: String?
        var id: String { topic.id }
    }

    private var rows: [Row] {
        var rows: [Row] = []
        // Matches with the topics above them.
        let filtered = state.filter.isEmpty ? nil : state.filter.visibleIds(in: state.sheet)
        func add(_ topic: Topic, _ depth: Int, _ kind: String? = nil) {
            guard filtered?.contains(topic.id) != false else { return }
            rows.append(Row(topic: topic, depth: depth, kind: kind))
            guard !topic.collapsed else { return }
            topic.children.forEach { add($0, depth + 1) }
            topic.summaryTopics.forEach { add($0, depth + 1, "概要") }
            topic.callouts.forEach { add($0, depth + 1, "標註") }
        }
        let sheet = state.shownSheet
        add(sheet.rootTopic.find(id: state.visibleRootId) ?? sheet.rootTopic, 0)
        if state.focusedBranchId == nil {
            sheet.freeTopics.forEach { add($0, 0, "自由主題") }
        }
        return rows
    }

    var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { line($0).id($0.id) }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, state.topInset + 12)
                .padding(.bottom, 80)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: state.selectedTopicId) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .focusable()
        .focused($focus, equals: .list)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: handleKey)
        .onCommand(#selector(NSText.copy(_:))) { state.copySelected() }
        .onCommand(#selector(NSText.cut(_:))) { state.cutSelected() }
        .onCommand(#selector(NSText.paste(_:))) { state.paste() }
        .onDeleteCommand { state.deleteSelected() }
        .onReceive(NotificationCenter.default.publisher(for: .mindBridgeCommitEditing)) { _ in
            if let id = state.editingTopicId, let topic = state.topic(id), draft != topic.title {
                state.rename(topicId: id, title: draft)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mindBridgeFocusMap)) { _ in focus = .list }
        // Not at once: the view that had the focus is just going.
        .onAppear { DispatchQueue.main.async { if state.editingTopicId == nil { focus = .list } } }
        .onChange(of: state.editingTopicId, initial: true) { old, id in
            if let old, old != id, let topic = state.topic(old), draft != topic.title {
                state.rename(topicId: old, title: draft)
            }
            guard let id, let topic = state.topic(id) else { return }
            draft = topic.title
            editingSince = .now
            DispatchQueue.main.async { focus = .editor(id) }
        }
    }

    // MARK: Lines

    private func line(_ row: Row) -> some View {
        let topic = row.topic
        let isSelected = state.isSelected(topic.id)
        let isHit = state.searchHitIds.contains(topic.id)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { state.toggleCollapse(topicId: topic.id) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(topic.collapsed ? 0 : 90))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(topic.children.isEmpty ? 0 : 1)
            .disabled(topic.children.isEmpty)
            .accessibilityLabel(topic.collapsed ? "展開" : "摺疊")

            // The centre's own colour is as dark or light as the text.
            Circle().fill(topic.id == state.visibleRootId ? .primary
                          : Color(hex: state.styles[topic.id].branchColor) ?? .accentColor)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ForEach(topic.markers, id: \.markerId) {
                        MarkerBadge(id: $0.markerId, size: 14)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    }
                    if state.editingTopicId == topic.id {
                        editor(topic)
                    } else {
                        Text(CoreTextMeasurer.title(topic, state.styles[topic.id]))
                            .strikethrough(topic.taskInfo.progress == 100)
                    }
                    if let kind = row.kind { chip(kind) }
                    ForEach(topic.labels, id: \.title) { chip($0.title) }
                }
                .font(row.depth == 0 ? .title2.bold() : row.depth == 1 ? .headline : .body)
                if let note = topic.note?.plainText, !note.isEmpty {
                    Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, row.depth == 0 ? 8 : 4)
        .padding(.leading, CGFloat(row.depth) * 22 + 6)
        .padding(.trailing, 6)
        .opacity(state.filter.matches(topic) ? 1 : 0.5)
        .background(isSelected ? Color.accentColor.opacity(0.14) : isHit ? Color.yellow.opacity(0.2) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            focus = .list
            if NSEvent.modifierFlags.contains(.command) {
                state.toggleSelection(of: topic.id)
            } else {
                // The second click on a line edits it, like the Finder.
                let edits = state.selection == [topic.id]
                state.select(topicId: topic.id)
                if edits { state.editingTopicId = topic.id }
            }
        }
        .contextMenu { TopicMenu(state: state, topic: topic) }
        .draggable(topic.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, state.canMove(id, under: topic.id) else { return false }
            state.move(topicIds: [id], toParent: topic.id)
            return true
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Color.primary.opacity(0.07), in: Capsule())
    }

    private func editor(_ topic: Topic) -> some View {
        TextField("輸入文字", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .focused($focus, equals: .editor(topic.id))
            .onSubmit { state.addSibling(to: topic.id) }
            .onExitCommand { draft = topic.title; finish() }
            // ⇧Tab arrives as a character of its own.
            .onKeyPress(keys: [.tab, "\u{19}"], phases: .down) { press in
                changeLevel(by: press.modifiers.contains(.shift) ? -1 : 1)
                return .handled
            }
            .onKeyPress(keys: [.delete, "\u{7F}"], phases: .down) { _ in
                // Backspace in an empty line removes it.
                guard draft.isEmpty, topic.children.isEmpty, topic.id != state.visibleRootId
                else { return .ignored }
                draft = topic.title
                state.editingTopicId = nil
                state.deleteSelected()
                focus = .list
                return .handled
            }
            .onAppear { focus = .editor(topic.id) }
            .onChange(of: focus) { old, new in
                if new == .editor(topic.id) { DispatchQueue.main.async(execute: startTyping) }
                guard old == .editor(topic.id) else { return }
                // A line that is just being created may lose the focus to
                // the line above letting go of it; then ask again.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    guard state.editingTopicId == topic.id, focus != .editor(topic.id) else { return }
                    if editingSince.timeIntervalSinceNow > -0.8 { focus = .editor(topic.id) }
                    else { state.editingTopicId = nil }
                }
            }
    }

    /// The field has the focus, with its text selected.
    private func startTyping() {
        if let event = state.keyForEditor {
            // The key that began the editing replaces the text; as an
            // event, so input methods see it too.
            state.keyForEditor = nil
            NSApp.postEvent(event, atStart: true)
        } else if keepsCaretIn == state.editingTopicId, let editor = NSApp.windows.first(where: \.isKeyWindow)?.firstResponder as? NSTextView {
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
        keepsCaretIn = nil
    }

    private func finish() {
        state.editingTopicId = nil
        focus = .list
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard state.editingTopicId == nil else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .shift, .control])
        switch (press.key, modifiers) {
        case (.upArrow, []): moveSelection(-1)
        case (.downArrow, []): moveSelection(1)
        case (.upArrow, .option), (.upArrow, .command): state.reorderSelected(by: -1)
        case (.downArrow, .option), (.downArrow, .command): state.reorderSelected(by: 1)
        case (.leftArrow, []): setCollapsed(true)
        case (.rightArrow, []): setCollapsed(false)
        case (.tab, []): changeLevel(by: 1)
        case (.tab, .shift), ("\u{19}", _): changeLevel(by: -1)
        case (.upArrow, .shift): moveSelection(-1, extending: true)
        case (.downArrow, .shift): moveSelection(1, extending: true)
        case (.return, .command): state.addParent(to: nil)
        case ("\u{F705}", _): state.editingTopicId = state.selectedTopicId
        case (.return, []): state.addSibling(to: nil)
        case (.return, .shift): state.addSibling(to: nil, before: true)
        case (.space, []): state.editingTopicId = state.selectedTopicId
        case (.delete, []), (.deleteForward, []), ("\u{7F}", []): state.deleteSelected()
        default:
            // Typing on a selected line replaces its text, as on the map.
            guard modifiers.isSubset(of: .shift), let id = state.selectedTopicId,
                  let scalar = press.characters.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(scalar),
                  !(0xF700...0xF8FF).contains(scalar.value) else { return .ignored }
            state.keyForEditor = NSApp.currentEvent
            state.editingTopicId = id
        }
        return .handled
    }

    private func moveSelection(_ step: Int, extending: Bool = false) {
        let ids = rows.map(\.id)
        let from = extending ? state.extensionHead ?? state.selectedTopicId : state.selectedTopicId
        guard let id = from, let index = ids.firstIndex(of: id) else {
            state.select(topicId: ids.first)
            return
        }
        let next = ids[min(max(index + step, 0), ids.count - 1)]
        if !extending { state.select(topicId: next) } else if next != id { state.extendSelection(to: next) }
    }

    private func setCollapsed(_ collapsed: Bool) {
        guard let id = state.selectedTopicId, let topic = state.topic(id) else { return }
        if topic.collapsed != collapsed, !topic.children.isEmpty { state.toggleCollapse(topicId: id) }
        else if collapsed, let parent = state.sheet.rootTopic.parent(of: id) { state.select(topicId: parent.id) }
    }

    /// Deeper: under the sibling above. Shallower: beside its parent.
    private func changeLevel(by step: Int) {
        guard let id = state.selectedTopicId, id != state.visibleRootId,
              let parent = state.sheet.rootTopic.parent(of: id),
              let index = parent.children.firstIndex(where: { $0.id == id }) else { return }
        let isEditing = state.editingTopicId == id
        if isEditing {
            state.rename(topicId: id, title: draft)
            keepsCaretIn = id
            editingSince = .now
        }
        if step > 0 {
            guard index > 0 else { NSSound.beep(); return }
            state.move(topicIds: [id], toParent: parent.children[index - 1].id)
        } else {
            guard parent.id != state.visibleRootId,
                  let grandparent = state.sheet.rootTopic.parent(of: parent.id),
                  let at = grandparent.children.firstIndex(where: { $0.id == parent.id })
            else { NSSound.beep(); return }
            state.move(topicIds: [id], toParent: grandparent.id, at: at + 1)
        }
        if isEditing { state.editingTopicId = id }
    }
}
