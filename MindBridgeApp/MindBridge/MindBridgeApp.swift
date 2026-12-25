import SwiftUI
import MindBridgeCore

// PreferencesView / ShortcutsView come from Panels.

@main
struct MindBridgeApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MindBridgeDocument()) { file in
            ContentView(document: file.$document)
        }
        .commands {
            MindBridgeCommands()
        }

        Settings {
            PreferencesView()
        }

        Window("快捷鍵一覽", id: "shortcuts") {
            ShortcutsView()
        }
        .windowResizability(.contentSize)
    }
}

/// Native menus: 檔案 / 編輯 / 檢視 / 插入 / 格式 / 說明.
/// Actions target the focused window's DocumentState; sheet-style UI
/// (export / templates / quick entry / search) is triggered by
/// notification so the owning view presents it.
struct MindBridgeCommands: Commands {
    @FocusedObject private var state: DocumentState?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        // 檔案 (augments the standard New/Open/Save group)
        CommandGroup(after: .newItem) {
            Button("從範本新增…") { post(.mindBridgeShowTemplates) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("快速輸入…") { post(.mindBridgeShowQuickEntry) }
                .keyboardShortcut("k", modifiers: .command)
            Divider()
            Button("匯出…") { post(.mindBridgeShowExport) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        // 編輯
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("複製主題") { state?.duplicateSelected() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(state?.selectedTopicId == nil)
            Button("刪除主題") { state?.deleteSelected() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(state?.selectedTopicId == nil)
            Button("搜尋主題…") { post(.mindBridgeShowSearch) }
                .keyboardShortcut("f", modifiers: .command)
        }

        // 檢視
        CommandMenu("檢視") {
            Button(state?.viewMode == .outline ? "畫布模式" : "大綱模式") {
                state?.viewMode = state?.viewMode == .outline ? .canvas : .outline
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("顯示／隱藏檢視器") {
                state?.inspectorVisible.toggle()
            }
            .keyboardShortcut("\\", modifiers: .command)
            Divider()
            Button("放大") { state?.zoom(by: 1.2) }
                .keyboardShortcut("+", modifiers: .command)
            Button("縮小") { state?.zoom(by: 1 / 1.2) }
                .keyboardShortcut("-", modifiers: .command)
            Button("實際大小（100%）") { state?.setScale(1) }
                .keyboardShortcut("0", modifiers: .command)
            Button("適應畫面") { state?.fitToView() }
                .keyboardShortcut("1", modifiers: .command)
            Divider()
            Button("下一個搜尋結果") { state?.nextHit() }
                .keyboardShortcut("g", modifiers: .command)
            Button("上一個搜尋結果") { state?.previousHit() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        // 插入 (Tab / Enter are handled by the canvas key handler so they
        // don't steal keys from text fields; shown in titles only.)
        CommandMenu("插入") {
            Button("子主題（Tab）") { state?.addChild(to: state?.selectedTopicId) }
                .disabled(state?.selectedTopicId == nil)
            Button("同級主題（Enter）") { state?.addSibling(to: state?.selectedTopicId) }
                .disabled(state?.selectedTopicId == nil)
            Button("自由主題") {
                state?.addFreeTopic(at: CGPoint(x: 240, y: 160))
            }
            Divider()
            Button("關聯線") {
                state?.pendingRelationshipFromId = state?.selectedTopicId
            }
            .disabled(state?.selectedTopicId == nil)
            Button("外框") {
                if let id = state?.selectedTopicId { state?.addBoundary(topicId: id) }
            }
            .disabled(state?.selectedTopicId == nil)
            Button("概要") {
                if let id = state?.selectedTopicId { state?.addSummary(topicId: id) }
            }
            .disabled(state?.selectedTopicId == nil)
            Divider()
            Button("新增 Sheet") { state?.addSheet() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }

        // 格式
        CommandMenu("格式") {
            Menu("結構") {
                ForEach(StructureType.allCases, id: \.self) { type in
                    Button(structureName(type)) {
                        if let id = state?.selectedTopicId {
                            state?.setStructure(topicId: id, type)
                        }
                    }
                }
            }
            .disabled(state?.selectedTopicId == nil)
            Menu("整圖主題") {
                ForEach(Themes.all) { theme in
                    Button(theme.name) { state?.applyTheme(theme) }
                }
            }
            Divider()
            Button("摺疊／展開分支") {
                if let id = state?.selectedTopicId {
                    state?.toggleCollapse(topicId: id)
                }
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(state?.selectedTopicId == nil)
        }

        // 說明
        CommandGroup(replacing: .help) {
            Button("快捷鍵一覽") { openWindow(id: "shortcuts") }
                .keyboardShortcut("/", modifiers: .command)
        }
    }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    private func structureName(_ type: StructureType) -> String {
        switch type {
        case .mindMap: return "心智圖"
        case .logic: return "邏輯圖"
        case .brace: return "括弧圖"
        case .orgChart: return "組織圖"
        case .tree: return "樹狀圖"
        case .timeline: return "時間軸"
        case .fishbone: return "魚骨圖"
        case .treeTable: return "樹格圖"
        case .matrix: return "矩陣圖"
        }
    }
}
