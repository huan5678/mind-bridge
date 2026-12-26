import MindBridgeCore
import SwiftUI

extension Notification.Name {
    static let mindBridgeRenameSheet = Notification.Name("mindBridgeRenameSheet")
}

/// Bottom bar: the sheets (圖面) and the number of topics. Whether the
/// file is saved is the window title's job: only NSDocument knows.
struct SheetBar: View {
    @ObservedObject var state: DocumentState
    @State private var renaming: Int?
    @State private var draft = ""
    @FocusState private var isRenaming: Bool

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(state.workbook.sheets.enumerated()), id: \.element.id) { index, sheet in
                        if renaming == index { field(index) } else { tab(index, sheet) }
                    }
                    Button { state.addSheet() } label: { Image(systemName: "plus") }
                        .buttonStyle(CapsuleIconButtonStyle())
                        .help("新增圖面（⌥⌘N）")
                        .accessibilityLabel("新增圖面")
                }
            }
            if state.workbook.protection != nil {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                    .help("這個檔案有密碼保護").accessibilityLabel("這個檔案有密碼保護")
            }
            Text(state.selection.count > 1
                 ? "已選 \(state.selection.count) 個，共 \(state.topicCount) 個主題"
                 : "\(state.topicCount) 個主題")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .onReceive(NotificationCenter.default.publisher(for: .mindBridgeRenameSheet, object: state)) { _ in
            rename(state.activeSheetIndex)
        }
    }

    private func name(_ index: Int, _ sheet: Sheet) -> String {
        sheet.title.isEmpty ? "圖面 \(index + 1)" : sheet.title
    }

    private func tab(_ index: Int, _ sheet: Sheet) -> some View {
        let isActive = index == state.activeSheetIndex
        return Text(name(index, sheet))
            .font(.system(size: 12, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? Color.accentColor : .primary)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(isActive ? Color.accentColor.opacity(0.13) : .clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { rename(index) }
            .simultaneousGesture(TapGesture().onEnded { state.switchSheet(index: index) })
            .draggable("mindbridge-sheet:" + sheet.id)
            .dropDestination(for: String.self) { items, _ in
                guard let id = items.first?.split(separator: ":").last,
                      items[0].hasPrefix("mindbridge-sheet:"),
                      let from = state.workbook.sheets.firstIndex(where: { $0.id == id }) else { return false }
                state.moveSheet(from: from, to: index)
                return true
            }
            .contextMenu {
                Button("重新命名") { rename(index) }
                Button("製作副本") { state.duplicateSheet(index: index) }
                Divider()
                Button("往左移") { state.moveSheet(from: index, by: -1) }.disabled(index == 0)
                Button("往右移") { state.moveSheet(from: index, by: 1) }
                    .disabled(index == state.workbook.sheets.count - 1)
                Divider()
                Button("刪除圖面", role: .destructive) { state.deleteSheet(index: index) }
                    .disabled(state.workbook.sheets.count <= 1)
            }
            .help("點兩下重新命名，拖曳調整順序")
            .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.switchSheet(index: index) }
    }

    private func field(_ index: Int) -> some View {
        TextField("圖面名稱", text: $draft)
            .textFieldStyle(.roundedBorder)
            .frame(width: 130)
            .focused($isRenaming)
            .onSubmit {
                finish(index)
                NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
            }
            .onExitCommand {
                renaming = nil
                NotificationCenter.default.post(name: .mindBridgeFocusMap, object: nil)
            }
            .onChange(of: isRenaming) { _, focused in if !focused { finish(index) } }
    }

    private func rename(_ index: Int) {
        guard state.workbook.sheets.indices.contains(index) else { return }
        draft = name(index, state.workbook.sheets[index])
        renaming = index
        DispatchQueue.main.async { isRenaming = true }
    }

    private func finish(_ index: Int) {
        guard renaming == index else { return }
        renaming = nil
        state.renameSheet(index: index, title: draft)
    }
}
