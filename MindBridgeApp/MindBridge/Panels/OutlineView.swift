// OutlineView.swift — 大綱模式（樹狀清單，與畫布選取同步）
//
// 鍵盤：Tab 縮排（變成上一個同級的子主題）、Shift-Tab 凸排、
// Enter 新增同級、⌘↑/⌘↓ 在同級間移動、↑/↓ 移動選取、
// ←/→ 摺疊/展開、Delete 刪除、雙擊編輯文字（Esc 取消）。
// 選取 / 編輯狀態與畫布共用 DocumentState.selectedTopicId / editingTopicId。
//
// TODO-VERIFY:
// - state.move(topicId:toParent:) 能處理自由主題（detached）搬移；
//   本檔對自由主題的縮排/凸排同樣走 move。
// - addSibling / addChild 會選取（並開始編輯）新節點；若否，
//   大綱新增後選取可能停留在原節點。
// - Tab 快捷鍵以隱藏 Button 的 keyboardShortcut 攔截（SwiftUI 的
//   onKeyPress 在 macOS 上不一定收到 Tab，焦點系統可能先消費）。

import SwiftUI
import MindBridgeCore

struct OutlineView: View {
    @ObservedObject var state: DocumentState
    @FocusState private var isListFocused: Bool
    @State private var editDraft = ""

    private struct Row: Identifiable {
        let topic: Topic
        let depth: Int
        let isFreeTopic: Bool
        var id: String { topic.id }
    }

    /// 攤平的可見列：根主題 + 展開中的子孫，自由主題接在最後。
    private var rows: [Row] {
        var result: [Row] = []
        func append(_ topic: Topic, depth: Int, isFree: Bool) {
            result.append(Row(topic: topic, depth: depth, isFreeTopic: isFree))
            guard !topic.collapsed else { return }
            for child in topic.children {
                append(child, depth: depth + 1, isFree: false)
            }
        }
        append(state.sheet.rootTopic, depth: 0, isFree: false)
        for free in state.sheet.freeTopics {
            append(free, depth: 0, isFree: true)
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(rows) { row in
                            rowView(row)
                                .id(row.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: state.selectedTopicId) { _, newId in
                    if let newId {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            proxy.scrollTo(newId, anchor: .center)
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .textBackgroundColor))
        .focusable()
        .focused($isListFocused)
        .focusEffectDisabled()
        .background { keyboardShortcuts }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow,
                           .return, .delete]) { press in
            handleKeyPress(press)
        }
        .onAppear { isListFocused = true }
        .onChange(of: state.editingTopicId) { _, newId in
            if let newId, let topic = state.topic(newId) {
                editDraft = topic.title
            }
        }
    }

    // MARK: - Header / Footer

    private var header: some View {
        HStack(spacing: 10) {
            Label("大綱", systemImage: "list.bullet.indent")
                .font(.headline)
            Spacer()
            Button {
                state.addChild(to: state.selectedTopicId ?? state.sheet.rootTopic.id)
            } label: {
                Label("子主題", systemImage: "plus")
            }
            .help("新增子主題（Tab 新增同層縮排）")
            Button {
                if let selected = state.selectedTopicId {
                    state.addSibling(to: selected)
                } else {
                    state.addChild(to: state.sheet.rootTopic.id)
                }
            } label: {
                Label("同級", systemImage: "text.insert")
            }
            .help("新增同級主題（Enter）")
            Button(role: .destructive) {
                state.deleteSelected()
            } label: {
                Image(systemName: "trash")
            }
            .disabled(state.selectedTopicId == nil
                      || state.selectedTopicId == state.sheet.rootTopic.id)
            .help("刪除選取主題（Delete）")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        HStack {
            Text("Tab 縮排 · ⇧Tab 凸排 · Enter 新增同級 · ⌘↑↓ 移動 · 雙擊編輯")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(rows.count) 列")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Tab / Shift-Tab 專用隱藏按鈕（編輯文字時停用，避免搶 TextField）。
    private var keyboardShortcuts: some View {
        Group {
            Button("") { indentSelected() }
                .keyboardShortcut(.tab, modifiers: [])
            Button("") { outdentSelected() }
                .keyboardShortcut(.tab, modifiers: .shift)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .disabled(state.editingTopicId != nil)
        .accessibilityHidden(true)
    }

    // MARK: - 列

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        let topic = row.topic
        let isSelected = state.selectedTopicId == topic.id
        let isEditing = state.editingTopicId == topic.id
        let isSearchHit = state.searchHitIds.contains(topic.id)
        let isCurrentHit = state.searchHitIds.indices.contains(state.currentHitIndex)
            && state.searchHitIds[state.currentHitIndex] == topic.id

        HStack(spacing: 6) {
            // 縮排
            Color.clear.frame(width: CGFloat(row.depth) * 20, height: 1)

            // 摺疊切換
            if topic.children.isEmpty {
                Color.clear.frame(width: 16, height: 16)
            } else {
                Button {
                    state.toggleCollapse(topicId: topic.id)
                } label: {
                    Image(systemName: topic.collapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.bold())
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            // 標記圓點
            if let marker = topic.markers.first {
                Circle()
                    .fill(markerColor(marker.markerId))
                    .frame(width: 8, height: 8)
                    .help(marker.markerId)
            }

            if isEditing {
                TextField("主題名稱", text: $editDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitEdit(topicId: topic.id) }
                    .onExitCommand { cancelEdit() }
            } else {
                Text(topic.title.isEmpty ? "（未命名）" : topic.title)
                    .font(row.depth == 0 ? .headline : .body)
                    .foregroundStyle(topic.title.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
            }

            if topic.collapsed && !topic.children.isEmpty {
                Text("\(descendantCount(topic))")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.2), in: Capsule())
                    .help("摺疊中的子孫主題數")
            }
            if row.isFreeTopic {
                Text("自由主題")
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.purple.opacity(0.15), in: Capsule())
            }
            ForEach(topic.labels, id: \.title) { label in
                Text(label.title)
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
            if topic.note != nil {
                Image(systemName: "note.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("有備註")
            }
            if topic.topicLink != nil {
                Image(systemName: "link")
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                    .help("有主題連結")
            }
            Spacer()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(rowBackground(isSelected: isSelected, isSearchHit: isSearchHit),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            if isCurrentHit {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.orange, lineWidth: 1.5)
            }
        }
        .opacity(isDimmedByFilter(topic) ? 0.35 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            state.select(topicId: topic.id)
            isListFocused = true
        }
        .onTapGesture(count: 2) {
            beginEdit(topic)
        }
    }

    private func rowBackground(isSelected: Bool, isSearchHit: Bool) -> Color {
        if isSelected { return Color.accentColor.opacity(0.18) }
        if isSearchHit { return Color.yellow.opacity(0.28) }
        return .clear
    }

    private func isDimmedByFilter(_ topic: Topic) -> Bool {
        if let label = state.filterLabel,
           !topic.labels.contains(where: { $0.title == label }) { return true }
        if let marker = state.filterMarker,
           !topic.markers.contains(where: { $0.markerId == marker }) { return true }
        return false
    }

    private func markerColor(_ markerId: String) -> Color {
        if markerId.hasPrefix("priority-1") { return .red }
        if markerId.hasPrefix("priority-2") { return .orange }
        if markerId.hasPrefix("priority") { return .yellow }
        if markerId == "task-done" { return .green }
        if markerId.hasPrefix("task-") { return .blue }
        if markerId.contains("red") { return .red }
        if markerId.contains("green") { return .green }
        if markerId.contains("blue") { return .blue }
        return .gray
    }

    private func descendantCount(_ topic: Topic) -> Int {
        var count = -1 // 不含自己
        topic.walk { _ in count += 1 }
        return count
    }

    // MARK: - 編輯

    private func beginEdit(_ topic: Topic) {
        state.select(topicId: topic.id)
        editDraft = topic.title
        state.editingTopicId = topic.id
    }

    private func commitEdit(topicId: String) {
        let title = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            state.rename(topicId: topicId, title: title)
        }
        state.editingTopicId = nil
        isListFocused = true
    }

    private func cancelEdit() {
        state.editingTopicId = nil
        isListFocused = true
    }

    // MARK: - 鍵盤操作

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        // 編輯文字時讓 TextField 自己處理（Enter 提交 / Esc 取消已在列上綁定）。
        guard state.editingTopicId == nil else { return .ignored }
        let command = press.modifiers.contains(.command)
        switch press.key {
        case .upArrow:
            if command { reorderSelected(delta: -1) } else { moveSelection(delta: -1) }
            return .handled
        case .downArrow:
            if command { reorderSelected(delta: 1) } else { moveSelection(delta: 1) }
            return .handled
        case .leftArrow:
            if let id = state.selectedTopicId, let topic = state.topic(id),
               !topic.children.isEmpty, !topic.collapsed {
                state.toggleCollapse(topicId: id)
            }
            return .handled
        case .rightArrow:
            if let id = state.selectedTopicId, let topic = state.topic(id),
               !topic.children.isEmpty, topic.collapsed {
                state.toggleCollapse(topicId: id)
            }
            return .handled
        case .return:
            if let selected = state.selectedTopicId,
               selected != state.sheet.rootTopic.id {
                state.addSibling(to: selected)
            } else {
                state.addChild(to: state.sheet.rootTopic.id)
            }
            return .handled
        case .delete:
            if let selected = state.selectedTopicId,
               selected != state.sheet.rootTopic.id {
                state.deleteSelected()
            }
            return .handled
        default:
            return .ignored
        }
    }

    private func moveSelection(delta: Int) {
        let currentRows = rows
        guard !currentRows.isEmpty else { return }
        guard let selected = state.selectedTopicId,
              let index = currentRows.firstIndex(where: { $0.id == selected }) else {
            state.select(topicId: currentRows.first?.id)
            return
        }
        let next = min(max(index + delta, 0), currentRows.count - 1)
        state.select(topicId: currentRows[next].id)
    }

    /// Tab：成為上一個同級主題的子主題。
    private func indentSelected() {
        guard let selected = state.selectedTopicId,
              selected != state.sheet.rootTopic.id,
              let context = siblingContext(of: selected),
              context.index > 0 else { return }
        let newParent = context.siblings[context.index - 1]
        if newParent.collapsed {
            state.toggleCollapse(topicId: newParent.id)
        }
        state.move(topicId: selected, toParent: newParent.id)
        state.select(topicId: selected)
    }

    /// Shift-Tab：升一層，成為父主題的同級（父為根主題時不動作）。
    private func outdentSelected() {
        guard let selected = state.selectedTopicId,
              let parentId = parentMap[selected],
              parentId != state.sheet.rootTopic.id,
              let grandparentId = parentMap[parentId] else { return }
        state.move(topicId: selected, toParent: grandparentId)
        state.select(topicId: selected)
    }

    /// ⌘↑/⌘↓：在同級之間換位（自由主題在 detached 清單內換位）。
    private func reorderSelected(delta: Int) {
        guard let selected = state.selectedTopicId,
              let context = siblingContext(of: selected) else { return }
        let targetIndex = context.index + delta
        guard context.siblings.indices.contains(targetIndex) else { return }
        let sheetIndex = state.activeSheetIndex
        let parentId = context.parentId
        state.mutate(delta < 0 ? "上移主題" : "下移主題") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex) else { return }
            if let parentId {
                _ = workbook.sheets[sheetIndex].rootTopic.updateTopic(id: parentId) { parent in
                    // 子主題可能在 children 或 detachedChildren（自由主題）
                    if parent.children.indices.contains(context.index),
                       parent.children.indices.contains(targetIndex),
                       parent.children[context.index].id == selected {
                        parent.children.swapAt(context.index, targetIndex)
                    } else if parent.detachedChildren.indices.contains(context.index),
                              parent.detachedChildren.indices.contains(targetIndex),
                              parent.detachedChildren[context.index].id == selected {
                        parent.detachedChildren.swapAt(context.index, targetIndex)
                    }
                }
            }
        }
        state.select(topicId: selected)
    }

    // MARK: - 樹狀關係查詢

    /// childId -> parentId（自由主題的 parent 記為根主題 id）。
    private var parentMap: [String: String] {
        var map: [String: String] = [:]
        func visit(_ topic: Topic) {
            for child in topic.children {
                map[child.id] = topic.id
                visit(child)
            }
            for child in topic.detachedChildren {
                map[child.id] = topic.id
                visit(child)
            }
        }
        visit(state.sheet.rootTopic)
        return map
    }

    private struct SiblingContext {
        let parentId: String?
        let siblings: [Topic]
        let index: Int
    }

    private func siblingContext(of topicId: String) -> SiblingContext? {
        guard let parentId = parentMap[topicId],
              let parent = state.topic(parentId) else { return nil }
        if let index = parent.children.firstIndex(where: { $0.id == topicId }) {
            return SiblingContext(parentId: parentId, siblings: parent.children, index: index)
        }
        if let index = parent.detachedChildren.firstIndex(where: { $0.id == topicId }) {
            return SiblingContext(parentId: parentId,
                                  siblings: parent.detachedChildren, index: index)
        }
        return nil
    }
}

private extension Topic {
    @discardableResult
    mutating func updateTopic(id: String, _ change: (inout Topic) -> Void) -> Bool {
        if self.id == id {
            change(&self)
            return true
        }
        for index in children.indices where children[index].updateTopic(id: id, change) {
            return true
        }
        for index in detachedChildren.indices
        where detachedChildren[index].updateTopic(id: id, change) {
            return true
        }
        return false
    }
}
