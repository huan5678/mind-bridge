// RelationshipEditor.swift — 關聯線標籤編輯小浮層（sheet 呈現）
//
// 由 InspectorView「標籤」分頁的關聯線清單開啟；畫布點選關聯線時
// 父層也可直接呈現本 View。編輯標籤、交換方向、刪除關聯線，
// 全部經 state.mutate（undo 一步）。
//
// 假設：Relationship 存在於某張 Sheet 的 relationships 陣列（核心模型已確認）。

import SwiftUI
import MindBridgeCore

struct RelationshipEditor: View {
    @ObservedObject var state: DocumentState
    let relationshipId: String
    @Binding var isPresented: Bool

    @State private var draftTitle = ""
    @FocusState private var isFocused: Bool

    private var located: (sheetIndex: Int, relationship: Relationship)? {
        for (index, sheet) in state.workbook.sheets.enumerated() {
            if let relationship = sheet.relationships.first(where: { $0.id == relationshipId }) {
                return (index, relationship)
            }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("編輯關聯線")
                .font(.headline)

            if let located {
                let relationship = located.relationship
                HStack(spacing: 8) {
                    endpointLabel(id: relationship.end1Id)
                    Image(systemName: "arrow.left.and.right")
                        .foregroundStyle(.secondary)
                    endpointLabel(id: relationship.end2Id)
                    Spacer()
                    Button {
                        swapDirection(sheetIndex: located.sheetIndex)
                    } label: {
                        Image(systemName: "arrow.2.squarepath")
                    }
                    .buttonStyle(.borderless)
                    .help("交換方向")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("標籤")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("例如：相依、前置作業…", text: $draftTitle)
                        .textFieldStyle(.roundedBorder)
                        .focused($isFocused)
                        .onSubmit { save(sheetIndex: located.sheetIndex) }
                }

                HStack {
                    Button("刪除關聯線", role: .destructive) {
                        delete(sheetIndex: located.sheetIndex)
                    }
                    Spacer()
                    Button("取消") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                    Button("儲存") { save(sheetIndex: located.sheetIndex) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                Label("這條關聯線已不存在", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("關閉") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear {
            draftTitle = located?.relationship.title ?? ""
            isFocused = true
        }
    }

    private func endpointLabel(id: String) -> some View {
        Text(state.topic(id)?.title ?? "（目標已不存在）")
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }

    private func save(sheetIndex: Int) {
        let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        state.mutate("編輯關聯線標籤") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex),
                  let index = workbook.sheets[sheetIndex].relationships
                      .firstIndex(where: { $0.id == relationshipId }) else { return }
            workbook.sheets[sheetIndex].relationships[index].title = title
        }
        isPresented = false
    }

    private func swapDirection(sheetIndex: Int) {
        state.mutate("交換關聯線方向") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex),
                  let index = workbook.sheets[sheetIndex].relationships
                      .firstIndex(where: { $0.id == relationshipId }) else { return }
            let relationship = workbook.sheets[sheetIndex].relationships[index]
            workbook.sheets[sheetIndex].relationships[index].end1Id = relationship.end2Id
            workbook.sheets[sheetIndex].relationships[index].end2Id = relationship.end1Id
        }
    }

    private func delete(sheetIndex: Int) {
        state.mutate("刪除關聯線") { workbook in
            guard workbook.sheets.indices.contains(sheetIndex) else { return }
            workbook.sheets[sheetIndex].relationships.removeAll { $0.id == relationshipId }
        }
        isPresented = false
    }
}
