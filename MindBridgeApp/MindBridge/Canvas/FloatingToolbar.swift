import SwiftUI
import MindBridgeCore

/// Wireframe B: floating tool capsule centred at the top of the canvas.
/// Export opens the Panels ExportView sheet; also listens for the
/// File > 匯出 menu command via notification.
struct FloatingToolbar: View {
    @ObservedObject var state: DocumentState
    @State private var showExport = false
    @State private var showLabelPopover = false
    @State private var labelDraft = ""

    private var hasSelection: Bool { state.selectedTopicId != nil }

    var body: some View {
        HStack(spacing: 4) {
            toolButton("arrow.uturn.backward", help: "復原（⌘Z）",
                       disabled: !state.canUndo) { state.undo() }
            toolButton("arrow.uturn.forward", help: "重做（⇧⌘Z）",
                       disabled: !state.canRedo) { state.redo() }
            divider
            toolButton("plus.square.on.square", help: "新增子主題（Tab）",
                       disabled: !hasSelection) {
                state.addChild(to: state.selectedTopicId)
            }
            toolButton("plus.rectangle.on.rectangle", help: "新增同級主題（Enter）",
                       disabled: !hasSelection) {
                state.addSibling(to: state.selectedTopicId)
            }
            toolButton("link", help: "新增關聯線（再點選目標主題）",
                       disabled: !hasSelection,
                       active: state.pendingRelationshipFromId != nil) {
                state.pendingRelationshipFromId = state.selectedTopicId
            }
            toolButton("square.dashed", help: "新增外框",
                       disabled: !hasSelection) {
                if let id = state.selectedTopicId { state.addBoundary(topicId: id) }
            }
            toolButton("curlybraces", help: "新增概要",
                       disabled: !hasSelection) {
                if let id = state.selectedTopicId { state.addSummary(topicId: id) }
            }
            toolButton("tag", help: "新增標籤", disabled: !hasSelection) {
                labelDraft = ""
                showLabelPopover = true
            }
            .popover(isPresented: $showLabelPopover, arrowEdge: .bottom) {
                labelPopover
            }
            divider
            Menu {
                Button("匯出…") { showExport = true }
                Divider()
                Button("適應畫面") { state.fitToView() }
                Button("實際大小（100%）") { state.setScale(1) }
            } label: {
                Label("匯出", systemImage: "square.and.arrow.up")
                    .font(.callout)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("匯出 PNG / PDF / Markdown / .xmind")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().stroke(Color.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .sheet(isPresented: $showExport) {
            ExportView(state: state, isPresented: $showExport)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: .mindBridgeShowExport)) { _ in
            showExport = true
        }
    }

    private var divider: some View {
        Divider().frame(height: 18).padding(.horizontal, 2)
    }

    private func toolButton(_ systemImage: String, help: String,
                            disabled: Bool = false, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .frame(width: 30, height: 26)
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(active ? Color.accentColor.opacity(0.2) : Color.clear))
                .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .help(help)
    }

    private var labelPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("為選取主題新增標籤").font(.headline)
            TextField("標籤名稱", text: $labelDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit { commitLabel() }
            HStack {
                Spacer()
                Button("取消") { showLabelPopover = false }
                Button("新增") { commitLabel() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(labelDraft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
    }

    private func commitLabel() {
        if let id = state.selectedTopicId {
            state.addLabel(topicId: id, title: labelDraft)
        }
        showLabelPopover = false
    }
}
