// SearchBarView.swift — ⌘F 搜尋列（浮在畫布右上，不遮工具膠囊）
//
// 綁定 DocumentState.searchQuery / searchHitIds / currentHitIndex，
// 命中高亮、自動平移置中、摺疊分支自動展開由 DocumentState.performSearch
// 與畫布層負責；本檔只負責輸入與上下一個 / 關閉操作。
//
// 呈現方式假設：父層以 overlay / popover / sheet 呈現本 View。
// 關閉按鈕會清空查詢並呼叫 @Environment(\.dismiss)；若父層用 overlay
// 自行控制顯示，請同時監聽 searchQuery 變空或改由父層攔截 Esc。
// TODO-VERIFY: 父層的搜尋列顯示/隱藏機制（DocumentState 合約未含旗標）。

import SwiftUI
import MindBridgeCore

struct SearchBarView: View {
    @ObservedObject var state: DocumentState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    private var hitCount: Int { state.searchHitIds.count }

    private var currentHitTitle: String? {
        guard state.searchHitIds.indices.contains(state.currentHitIndex) else { return nil }
        return state.topic(state.searchHitIds[state.currentHitIndex])?.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("搜尋主題、備註、標籤…", text: Binding(
                    get: { state.searchQuery },
                    set: { newValue in
                        state.searchQuery = newValue
                        state.performSearch()
                    }
                ))
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { state.nextHit() }

                Text(hitLabel)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)

                Button {
                    state.previousHit()
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .disabled(hitCount == 0)
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .help("上一個（⇧⌘G）")

                Button {
                    state.nextHit()
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .disabled(hitCount == 0)
                .keyboardShortcut("g", modifiers: .command)
                .help("下一個（⌘G / Enter）")

                Button {
                    close()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
                .help("關閉並清除高亮（Esc）")
            }

            if let title = currentHitTitle, !title.isEmpty {
                Text("目前結果：\(title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .onAppear { isFocused = true }
    }

    private var hitLabel: String {
        if state.searchQuery.isEmpty { return "" }
        if hitCount == 0 { return "無結果" }
        let current = min(max(state.currentHitIndex + 1, 1), hitCount)
        return "\(current)/\(hitCount)"
    }

    private func close() {
        state.searchQuery = ""
        state.performSearch()
        dismiss()
    }
}
