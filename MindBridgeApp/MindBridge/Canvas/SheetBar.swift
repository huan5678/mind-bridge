import SwiftUI
import MindBridgeCore

/// Wireframe A bottom bar: sheet tabs (switch / add / rename / duplicate /
/// delete via context menu), topic count and save state on the right.
struct SheetBar: View {
    @ObservedObject var state: DocumentState
    @State private var renamingIndex: Int?
    @State private var renameDraft = ""

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(state.workbook.sheets.enumerated()),
                            id: \.element.id) { index, sheet in
                        sheetTab(index: index, sheet: sheet)
                    }
                }
                .padding(.horizontal, 2)
            }
            Button {
                state.addSheet()
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .help("新增 Sheet")
            Spacer()
            Text("\(state.topicCount) 個主題")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Image(systemName: state.isDirty
                      ? "circle.fill" : "checkmark.circle")
                    .font(.system(size: 8))
                    .foregroundStyle(state.isDirty ? Color.orange : Color.green)
                Text(state.isDirty ? "未儲存變更" : "已儲存")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .alert("重新命名 Sheet", isPresented: renameBinding) {
            TextField("Sheet 名稱", text: $renameDraft)
            Button("取消", role: .cancel) { renamingIndex = nil }
            Button("確定") {
                if let index = renamingIndex {
                    state.renameSheet(index: index, title: renameDraft)
                }
                renamingIndex = nil
            }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renamingIndex != nil },
                set: { if !$0 { renamingIndex = nil } })
    }

    private func sheetTab(index: Int, sheet: Sheet) -> some View {
        let isActive = index == state.activeSheetIndex
        return Button {
            state.switchSheet(index: index)
        } label: {
            Text(sheet.title.isEmpty ? "Sheet \(index + 1)" : sheet.title)
                .font(.callout.weight(isActive ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7)
                    .fill(isActive ? Color.accentColor.opacity(0.18)
                                   : Color.clear))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.borderless)
        .contextMenu {
            Button("重新命名…") {
                renameDraft = sheet.title
                renamingIndex = index
            }
            Button("複製 Sheet") { state.duplicateSheet(index: index) }
            Divider()
            Button("刪除 Sheet", role: .destructive) {
                state.deleteSheet(index: index)
            }
            .disabled(state.workbook.sheets.count <= 1)
        }
    }
}
