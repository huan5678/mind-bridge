import SwiftUI
import AppKit
import MindBridgeCore

// MARK: - Model

/// A brainstorm before it becomes topics.
struct BrainstormBoard: Equatable {
    struct Idea: Identifiable, Equatable {
        let id: UUID
        var text: String
        var votes = 0
        /// nil: not in a group yet.
        var groupId: UUID?
    }

    struct Group: Identifiable, Equatable {
        let id: UUID
        var name: String
    }

    private(set) var ideas: [Idea] = []
    private(set) var groups: [Group] = []
    var sortsByVotes = false

    var isEmpty: Bool { ideas.isEmpty }

    /// Ideas of a group in display order; equal votes keep their order.
    func ideas(in groupId: UUID?) -> [Idea] {
        let own = ideas.filter { $0.groupId == groupId }
        guard sortsByVotes else { return own }
        return own.enumerated().sorted {
            $0.element.votes != $1.element.votes ? $0.element.votes > $1.element.votes
                                                 : $0.offset < $1.offset
        }.map(\.element)
    }

    /// One idea per line; pasted lists become several cards.
    @discardableResult
    mutating func add(_ text: String, to groupId: UUID? = nil) -> [UUID] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let added = lines.map { Idea(id: UUID(), text: $0, groupId: groupId) }
        ideas += added
        return added.map(\.id)
    }

    mutating func rename(_ id: UUID, to text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        ideas[index].text = trimmed
    }

    mutating func vote(_ id: UUID, by change: Int = 1) {
        guard let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        ideas[index].votes = max(0, ideas[index].votes + change)
    }

    mutating func remove(_ id: UUID) { ideas.removeAll { $0.id == id } }

    /// Move into a group, before another idea or to the end.
    mutating func move(_ id: UUID, to groupId: UUID?, before other: UUID? = nil) {
        guard id != other, let index = ideas.firstIndex(where: { $0.id == id }) else { return }
        var idea = ideas.remove(at: index)
        idea.groupId = groupId
        let target = other.flatMap { other in ideas.firstIndex { $0.id == other } } ?? ideas.count
        ideas.insert(idea, at: target)
    }

    mutating func addGroup() -> UUID {
        var number = groups.count + 1
        while groups.contains(where: { $0.name == "群組 \(number)" }) { number += 1 }
        let group = Group(id: UUID(), name: "群組 \(number)")
        groups.append(group)
        return group.id
    }

    mutating func renameGroup(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].name = trimmed
    }

    /// Its ideas go back to 未分組.
    mutating func removeGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        for index in ideas.indices where ideas[index].groupId == id { ideas[index].groupId = nil }
    }

    /// Groups as branches with their ideas below, then the ideas without
    /// a group. Votes become a label; empty groups are left out.
    func topics() -> [Topic] {
        func topic(_ idea: Idea) -> Topic {
            Topic(title: idea.text,
                  labels: idea.votes > 0 ? [MindBridgeCore.Label(title: "\(idea.votes) 票")] : [])
        }
        let branches = groups.compactMap { group -> Topic? in
            let own = ideas(in: group.id)
            return own.isEmpty ? nil : Topic(title: group.name, children: own.map(topic))
        }
        return branches + ideas(in: nil).map(topic)
    }
}

extension BrainstormBoard {
    /// Add the board to the active sheet in one undo step.
    @MainActor
    func apply(to state: DocumentState, asFreeTopics: Bool) {
        var topics = topics()
        guard let first = topics.first else { return }
        let sheetIndex = min(max(state.activeSheetIndex, 0), state.workbook.sheets.count - 1)
        let parentId = state.selectedTopicId ?? state.sheet.rootTopic.id
        if asFreeTopics { Self.place(&topics, below: state.layout.bounds) }
        state.mutate("腦力激盪") { workbook in
            var root = workbook.sheets[sheetIndex].rootTopic
            if asFreeTopics {
                root.detachedChildren += topics
            } else {
                root.update(id: parentId) { parent in
                    parent.collapsed = false
                    parent.children += topics
                }
            }
            workbook.sheets[sheetIndex].rootTopic = root
        }
        state.reveal(topicId: first.id)
    }

    /// Stack free topics under the map, left-aligned with it.
    private static func place(_ topics: inout [Topic], below bounds: LayoutRect) {
        var y = bounds.maxY + 64
        for index in topics.indices {
            topics[index].structure = .logic
            let sheet = Sheet(rootTopic: topics[index])
            // Laid out on its own, the topic's centre is the origin.
            let block = LayoutEngine().layout(sheet: sheet, measurer: CoreTextMeasurer(sheet: sheet)).bounds
            topics[index].position = TopicPosition(x: bounds.minX - block.minX, y: y - block.minY)
            y += block.size.height + 32
        }
    }
}

// MARK: - Sheet

/// Rapid idea entry, grouping and voting, then into the map.
struct BrainstormView: View {
    @ObservedObject var state: DocumentState
    @Binding var isPresented: Bool

    @StateObject private var timer = CountdownTimer(minutes: 5)
    @State private var board: BrainstormBoard
    @State private var draft = ""
    @State private var asFreeTopics = false
    /// New ideas go here.
    @State private var activeGroup: UUID?
    @State private var editingIdea: UUID?
    @State private var editingGroup: UUID?
    @State private var dropGroup: BrainstormDropZone?
    @State private var showsCustom = false
    @State private var asksBeforeClosing = false
    @FocusState private var focusedIdea: UUID?

    init(state: DocumentState, isPresented: Binding<Bool>, board: BrainstormBoard = BrainstormBoard()) {
        self.state = state
        _isPresented = isPresented
        _board = State(initialValue: board)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            input
            Divider()
            boardView
            Divider()
            footer
        }
        .frame(width: 760, height: 560)
        .interactiveDismissDisabled(!board.isEmpty)
        .confirmationDialog("還有 \(board.ideas.count) 個點子沒加入心智圖",
                            isPresented: $asksBeforeClosing) {
            Button("加入心智圖") { addToMap() }
            Button("捨棄點子", role: .destructive) { isPresented = false }
            Button("繼續腦力激盪", role: .cancel) {}
        } message: {
            Text("關閉後，尚未加入的點子不會保留。")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text("腦力激盪").font(.title3.weight(.semibold))
            Spacer()
            if timer.isFinished {
                Text("時間到")
                    .foregroundStyle(.orange)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Menu {
                ForEach([3, 5, 10, 15], id: \.self) { minutes in
                    Button("\(minutes) 分鐘") { timer.set(minutes: minutes) }
                }
                Divider()
                Button("自訂…") { showsCustom = true }
            } label: {
                Text(timer.clockText).monospacedDigit()
            }
            .fixedSize()
            .help("設定時間")
            .accessibilityLabel("倒數時間")
            .accessibilityValue(timer.clockText)
            .popover(isPresented: $showsCustom, arrowEdge: .bottom) {
                CustomMinutesPopover(minutes: timer.minutes, isPresented: $showsCustom) {
                    timer.set(minutes: $0)
                }
            }
            Button { timer.toggle() } label: {
                Image(systemName: timer.isRunning ? "pause.fill" : "play.fill").frame(width: 16)
            }
            .help(timer.isRunning ? "暫停倒數" : "開始倒數")
            .accessibilityLabel(timer.isRunning ? "暫停倒數" : "開始倒數")
            Button { timer.reset() } label: { Image(systemName: "arrow.counterclockwise") }
                .disabled(!timer.hasStarted)
                .help("重設倒數")
                .accessibilityLabel("重設倒數")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var input: some View {
        HStack(spacing: 8) {
            IdeaField(text: $draft, placeholder: "輸入點子，按 Enter 新增") { text in
                board.add(text, to: activeGroup)
                draft = ""
            }
            .frame(height: 28)
            if !board.groups.isEmpty {
                Picker("加入到", selection: $activeGroup) {
                    Text("未分組").tag(UUID?.none)
                    ForEach(board.groups) { Text(Self.short($0.name)).tag(UUID?.some($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
                .help("新點子放進哪個群組")
            }
            Button { addGroup() } label: { Label("新增群組", systemImage: "plus.rectangle.on.folder") }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .help("新增群組（⇧⌘G）")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    // MARK: Board

    @ViewBuilder
    private var boardView: some View {
        if board.isEmpty && board.groups.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text("想到什麼就寫什麼").font(.headline)
                Text("先求多、不評論。寫完再分組、投票，最後一次加入心智圖。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(board.groups) { section($0) }
                    section(nil)
                }
                .padding(20)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func section(_ group: BrainstormBoard.Group?) -> some View {
        let ideas = board.ideas(in: group?.id)
        let isTarget = dropGroup == BrainstormDropZone(groupId: group?.id)
        return VStack(alignment: .leading, spacing: 8) {
            groupHeader(group, count: ideas.count)
            if ideas.isEmpty {
                Text(group == nil ? "沒有未分組的點子" : "把卡片拖到這裡")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 152), spacing: 8, alignment: .top)],
                          alignment: .leading, spacing: 8) {
                    ForEach(ideas) { card($0) }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(Color.primary.opacity(isTarget ? 0.08 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isTarget ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            drop(items, on: group?.id, before: nil)
        } isTargeted: { over in
            let zone = BrainstormDropZone(groupId: group?.id)
            if over { dropGroup = zone } else if dropGroup == zone { dropGroup = nil }
        }
    }

    private func groupHeader(_ group: BrainstormBoard.Group?, count: Int) -> some View {
        HStack(spacing: 8) {
            if let group {
                if editingGroup == group.id {
                    CardEditor(text: group.name, lines: 1) { name in
                        if let name { board.renameGroup(group.id, to: name) }
                        editingGroup = nil
                    }
                    .font(.headline)
                    .frame(maxWidth: 280)
                } else {
                    Button { editingGroup = group.id } label: {
                        Text(group.name).font(.headline).lineLimit(1).truncationMode(.tail)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("點按重新命名「\(group.name)」")
                }
            } else {
                Text("未分組").font(.headline).foregroundStyle(.secondary)
            }
            Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("\(count) 個點子")
            Spacer()
            if let group {
                Menu {
                    Button("重新命名") { editingGroup = group.id }
                    Button("刪除群組，保留點子", role: .destructive) {
                        if activeGroup == group.id { activeGroup = nil }
                        board.removeGroup(group.id)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 20)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("群組選項")
                .accessibilityLabel("「\(group.name)」的選項")
            }
        }
        .frame(minHeight: 24)
    }

    private func card(_ idea: BrainstormBoard.Idea) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if editingIdea == idea.id {
                CardEditor(text: idea.text, lines: 4) { text in
                    if let text { board.rename(idea.id, to: text) }
                    editingIdea = nil
                    focus(idea.id)
                }
            } else {
                Text(idea.text)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .help(idea.text)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if idea.votes > 0 {
                    Text("\(idea.votes) 票").monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("＋1") { board.vote(idea.id) }
                    .controlSize(.small)
                    .help("投一票（＋）")
                    .accessibilityLabel("投一票，目前 \(idea.votes) 票")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(focusedIdea == idea.id ? Color.accentColor : Color.primary.opacity(0.14),
                          lineWidth: focusedIdea == idea.id ? 2 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .focusable()
        .focused($focusedIdea, equals: idea.id)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { handleKey($0, on: idea) }
        .onTapGesture(count: 2) { editingIdea = idea.id }
        .simultaneousGesture(TapGesture().onEnded { focusedIdea = idea.id })
        .draggable(idea.id.uuidString) {
            Text(idea.text)
                .lineLimit(2)
                .padding(10)
                .frame(width: 152, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
        .dropDestination(for: String.self) { items, _ in
            drop(items, on: idea.groupId, before: idea.id)
        }
        .contextMenu {
            Button("編輯") { editingIdea = idea.id }
            Button("投一票") { board.vote(idea.id) }
            Button("收回一票") { board.vote(idea.id, by: -1) }
                .disabled(idea.votes == 0)
            Menu("移到群組") {
                ForEach(board.groups.filter { $0.id != idea.groupId }) { group in
                    Button(group.name) { board.move(idea.id, to: group.id) }
                }
                if idea.groupId != nil {
                    Button("未分組") { board.move(idea.id, to: nil) }
                }
                Divider()
                Button("新群組") { board.move(idea.id, to: addGroup()) }
            }
            Divider()
            Button("刪除", role: .destructive) { board.remove(idea.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(idea.text)
        .accessibilityAction(named: "投一票") { board.vote(idea.id) }
        .accessibilityAction(named: "編輯") { editingIdea = idea.id }
        .accessibilityAction(named: "刪除") { board.remove(idea.id) }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if focusedIdea != nil {
                Text("Enter 編輯　＋ − 投票　[ ] 換群組　Delete 刪除")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Toggle("依票數排序", isOn: $board.sortsByVotes)
                    .help("每個群組內，票數高的排前面")
            }
            Spacer()
            Picker("加入到", selection: $asFreeTopics) {
                Text("「\(targetTitle)」之下").tag(false)
                Text("自由主題").tag(true)
            }
            .fixedSize()
            Button("關閉") { requestClose() }
                .keyboardShortcut(.cancelAction)
            Button("加入心智圖") { addToMap() }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(board.isEmpty)
                .help("把群組和點子加入心智圖（⌘↩）")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var targetTitle: String {
        let target = state.selectedTopicId.flatMap(state.topic) ?? state.sheet.rootTopic
        return target.title.isEmpty ? "未命名主題" : Self.short(target.title)
    }

    /// Menus do not truncate: they grow with their longest title.
    private static func short(_ title: String) -> String {
        let line = title.replacingOccurrences(of: "\n", with: " ")
        return line.count > 10 ? String(line.prefix(10)) + "…" : line
    }

    // MARK: Actions

    @discardableResult
    private func addGroup() -> UUID {
        let id = board.addGroup()
        activeGroup = id
        editingGroup = id
        return id
    }

    private func drop(_ items: [String], on groupId: UUID?, before other: UUID?) -> Bool {
        dropGroup = nil
        for item in items {
            if let id = UUID(uuidString: item), board.ideas.contains(where: { $0.id == id }) {
                board.move(id, to: groupId, before: other)
            } else {
                board.add(item, to: groupId) // Text dragged in from elsewhere.
            }
        }
        return !items.isEmpty
    }

    private func handleKey(_ press: KeyPress, on idea: BrainstormBoard.Idea) -> KeyPress.Result {
        guard editingIdea == nil, press.modifiers.isDisjoint(with: [.command, .control, .option])
        else { return .ignored }
        switch press.key {
        case .return: editingIdea = idea.id
        case .delete, .deleteForward, KeyEquivalent("\u{7F}"): // ⌫ arrives as U+007F
            let group = board.ideas(in: idea.groupId).map(\.id)
            let index = group.firstIndex(of: idea.id) ?? 0
            let neighbour = index + 1 < group.count ? group[index + 1] : index > 0 ? group[index - 1] : nil
            board.remove(idea.id)
            if let neighbour { focus(neighbour) }
        case .leftArrow, .upArrow: moveFocus(by: -1, from: idea.id)
        case .rightArrow, .downArrow: moveFocus(by: 1, from: idea.id)
        default:
            // ＋ and ［ ］ also as an input source's full-width characters.
            switch press.characters {
            case "+", "=", "＋", "＝": board.vote(idea.id)
            case "-", "－": board.vote(idea.id, by: -1)
            case "[", "［", "「": moveToGroup(idea, step: -1)
            case "]", "］", "」": moveToGroup(idea, step: 1)
            default: return .ignored
            }
        }
        return .handled
    }

    /// Focus a card that is rebuilt by the current update. SwiftUI drops
    /// the focus together with the old card, so this has to come later.
    private func focus(_ id: UUID) {
        focusedIdea = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focusedIdea = id }
    }

    private var focusOrder: [UUID] {
        (board.groups.map { UUID?.some($0.id) } + [nil]).flatMap { board.ideas(in: $0).map(\.id) }
    }

    private func moveFocus(by step: Int, from id: UUID) {
        let order = focusOrder
        guard let index = order.firstIndex(of: id) else { return }
        let target = index + step
        focusedIdea = order.indices.contains(target) ? order[target] : id
    }

    private func moveToGroup(_ idea: BrainstormBoard.Idea, step: Int) {
        let order = board.groups.map { UUID?.some($0.id) } + [nil]
        guard order.count > 1, let index = order.firstIndex(of: idea.groupId) else { return }
        board.move(idea.id, to: order[(index + step + order.count) % order.count])
        focus(idea.id)
    }

    private func requestClose() {
        if editingIdea != nil || editingGroup != nil {
            (editingIdea, editingGroup) = (nil, nil) // Esc ends the edit first.
        } else if board.isEmpty && draft.trimmingCharacters(in: .whitespaces).isEmpty {
            isPresented = false
        } else {
            // Text still in the field counts as an idea.
            board.add(draft, to: activeGroup)
            draft = ""
            asksBeforeClosing = true
        }
    }

    private func addToMap() {
        board.add(draft, to: activeGroup)
        board.apply(to: state, asFreeTopics: asFreeTopics)
        isPresented = false
    }
}

/// The group under the pointer during a drag (nil inside: 未分組).
private struct BrainstormDropZone: Equatable { var groupId: UUID? }

// MARK: - Text fields

/// Inline editor of a card or group name. Reports nil when cancelled.
private struct CardEditor: View {
    let original: String
    let lines: Int
    let onEnd: (String?) -> Void
    @State private var text: String
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    init(text: String, lines: Int, onEnd: @escaping (String?) -> Void) {
        original = text
        self.lines = lines
        self.onEnd = onEnd
        _text = State(initialValue: text)
    }

    var body: some View {
        TextField("文字", text: $text, axis: lines > 1 ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .lineLimit(1...lines)
            .focused($isFocused)
            .onAppear { DispatchQueue.main.async { isFocused = true } }
            .onSubmit { end(text) }
            .onExitCommand { end(nil) }
            .onChange(of: isFocused) { was, focused in if was, !focused { end(text) } }
    }

    private func end(_ result: String?) {
        guard !isDone else { return }
        isDone = true
        onEnd(result)
    }
}

/// Text field for rapid entry: Enter submits and the field keeps the
/// focus. While an input method is composing (注音, 倉頡…), Enter belongs
/// to the input method and never submits.
struct IdeaField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 14)
        field.bezelStyle = .roundedBezel
        field.controlSize = .large
        field.usesSingleLineMode = false // Keeps the lines of pasted lists.
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel("新點子")
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Writing back while composing would cancel the composition.
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: IdeaField
        init(_ parent: IdeaField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if textView.hasMarkedText() {
                textView.unmarkText() // Accept the composed text, nothing more.
                parent.text = textView.string
                return true
            }
            if !textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parent.onSubmit(textView.string)
                textView.string = ""
                control.stringValue = ""
            }
            return true // Never ends editing.
        }
    }
}
