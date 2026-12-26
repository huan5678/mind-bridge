import AppKit
import MindBridgeCore
import SwiftUI

/// Launch behaviour: the home window, not the system's open panel. macOS
/// has no DocumentGroupLaunchScene, so the home screen is a WindowGroup
/// declared first (opens at launch) next to the DocumentGroup, and the
/// delegate suppresses the untitled-file / open-panel fallback.
/// Verified on macOS 27: a clean launch shows only the home window. When
/// macOS restores windows from the last session, those come back instead.
final class MindBridgeAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.applyToApp()
        // After window restoration, so files opened with the app count.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard NSDocumentController.shared.documents.isEmpty else { return }
            switch Prefs.launchBehavior.value {
            case "blank": NSDocumentController.shared.newDocument(nil)
            case "lastDocument":
                if let url = NSDocumentController.shared.recentDocumentURLs.first(where: {
                    FileManager.default.fileExists(atPath: $0.path)
                }) {
                    NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
                }
            default: break
            }
        }
    }

    /// Saving, closing or quitting while a title is being typed: put the
    /// text into the document first, so that it is saved or asked about.
    func applicationWillFinishLaunching(_ notification: Notification) {
        var isResent = false
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                               object: nil, queue: nil) { _ in
            NotificationCenter.default.post(name: .mindBridgeCommitEditing, object: nil)
        }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { event in
            guard event.window?.firstResponder is NSTextView else { return event }
            let commit = { NotificationCenter.default.post(name: .mindBridgeCommitEditing, object: nil) }
            if event.type == .leftMouseDown {
                if let window = event.window, event.locationInWindow.y > window.contentLayoutRect.maxY { commit() }
                return event
            }
            // In text ⌘⌫ deletes the line, not (as the menu has it) the topic.
            if event.keyCode == 51, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
                (event.window?.firstResponder as? NSTextView)?.deleteToBeginningOfLine(nil)
                return nil
            }
            guard event.modifierFlags.contains(.command),
                  ["s", "w", "q"].contains(where: event.isKey) else { return event }
            if isResent { isResent = false; return event }
            commit()
            // The undo step closes at the end of this event; only then
            // does the document know it was edited.
            isResent = true
            DispatchQueue.main.async { NSApp.postEvent(event, atStart: true) }
            return nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { HomeWindowOpener.show() }
        return flag
    }
}

@main
struct MindBridgeApp: App {
    @NSApplicationDelegateAdaptor(MindBridgeAppDelegate.self) private var appDelegate
    @AppStorage(Prefs.accentColorHex.key) private var accent = Prefs.accentColorHex.defaultValue

    private var tint: Color? { Color(hex: accent.isEmpty ? nil : accent) }

    var body: some Scene {
        WindowGroup("MindBridge", id: "home") { HomeView().tint(tint) }
            .defaultSize(width: 980, height: 640)
            // No "New MindBridge Window" in the File menu; the home window
            // opens at launch and from the Window menu.
            .commandsRemoved()

        DocumentGroup(newDocument: { MindBridgeDocument() }) { file in
            // 回復成 brings another document object; start over with it.
            DocumentView(document: file.document).id(ObjectIdentifier(file.document)).tint(tint)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { MindBridgeCommands() }

        Settings { PreferencesView().tint(tint) }

        Window("快捷鍵一覽", id: "shortcuts") { ShortcutsView() }
            .windowResizability(.contentSize)
    }
}

/// The menus. They act on the front window's DocumentState; dialogs are
/// asked for by a notification to that state, so the view that owns them
/// presents them.
struct MindBridgeCommands: Commands {
    @FocusedObject private var state: DocumentState?
    @Environment(\.openWindow) private var openWindow

    private var hasTopic: Bool { state?.selectedTopicId != nil }

    // Shortcuts are Xmind's wherever it has the same command.
    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("從範本新增…") { show(.templates) }
                .keyboardShortcut("n", modifiers: [.command, .shift, .option]).disabled(state == nil)
            if AIAssistant.isOffered {
                Button("用 AI 產生心智圖…") { show(.generate) }.disabled(state == nil)
            }
            Button("匯入…") { ImportHelper.importAsNewDocument() }
        }
        CommandGroup(after: .importExport) {
            Button("匯出…") { show(.export) }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(state == nil)
        }
        CommandGroup(after: .saveItem) {
            Button(state?.workbook.protection == nil ? "設定密碼…" : "變更或移除密碼…") { show(.password) }.disabled(state == nil)
        }
        CommandGroup(replacing: .printItem) {
            Button("列印…") { state.map(MapPrinter.print) }
                .keyboardShortcut("p", modifiers: .command).disabled(state == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button("製作副本") { state?.duplicateSelected() }
                .keyboardShortcut("d", modifiers: .command).disabled(!hasTopic)
            Button("僅刪除此主題，保留子主題") { state?.deleteKeepingChildren() }
                .keyboardShortcut(.delete, modifiers: .command).disabled(!hasTopic)
            Menu("選取") {
                ForEach(DocumentState.SelectionScope.allCases, id: \.self) { scope in
                    Button(scope.rawValue) { state?.select(scope) }
                }
            }
            .disabled(!hasTopic)
            Divider()
            Button("拷貝樣式") { state?.copyStyle() }
                .keyboardShortcut("c", modifiers: [.command, .option]).disabled(!hasTopic)
            Button("貼上樣式") { state?.pasteStyle() }
                .keyboardShortcut("v", modifiers: [.command, .option])
                .disabled(!hasTopic || state?.copiedStyle == nil)
            Divider()
            Button("搜尋…") {
                NotificationCenter.default.post(name: .mindBridgeShow, object: state)
            }
            .keyboardShortcut("f", modifiers: .command).disabled(state == nil)
            Button("尋找並取代…") {
                NotificationCenter.default.post(name: .mindBridgeShow, object: state,
                                                userInfo: ["replaces": true])
            }
            .keyboardShortcut("f", modifiers: [.command, .shift]).disabled(state == nil)
            Button("下一個結果") { state?.nextHit() }.keyboardShortcut("g", modifiers: .command)
                .disabled(state?.searchHitIds.isEmpty != false)
            Button("上一個結果") { state?.previousHit() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(state?.searchHitIds.isEmpty != false)
        }

        CommandMenu("插入") {
            Group {
                // Tab and Return work on the canvas; as menu shortcuts they
                // would take the keys away from text fields.
                Button("子主題（Tab）") { state?.addChild(to: nil) }
                Button("同級主題（Return）") { state?.addSibling(to: nil) }
                Button("上方同級主題（⇧Return）") { state?.addSibling(to: nil, before: true) }
                Button("父主題（⌘Return）") { state?.addParent(to: nil) }
                Button("自由主題") { state?.addFreeTopicInView() }.disabled(state?.canAddFreeTopic != true)
                Button("專區") { state?.addZone() }
                    .disabled(state?.canAddFreeTopic != true || state?.viewMode != .canvas)
                Divider()
                Button("關聯線") { state?.startRelationship() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("外框") { state?.addBoundary() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                Button("概要") { state?.addSummary() }
                    .keyboardShortcut("b", modifiers: [.command, .option])
                Button("標註") { state?.addCallout(to: nil) }
                    .keyboardShortcut("m", modifiers: [.command, .option])
            }
            .disabled(!hasTopic)
            Divider()
            Group {
                Button("備註") { state?.show(field: .note) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("標籤") { state?.show(field: .label) }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("連結") { state?.show(field: .link) }
                    .keyboardShortcut("k", modifiers: .command)
                Button("圖片…") { state?.chooseImage() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("附件…") { state?.chooseAttachment() }
                Button("數學公式…") { state?.editEquation() }
                Button("待辦") { state?.toggleTodo() }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Menu("優先級") {
                    ForEach(1...7, id: \.self) { number in
                        Button("優先級 \(number)") { state?.setPriority(number) }
                            .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                    }
                }
                Button("更多標記與貼圖…") { state?.open(tab: .content) }
            }
            .disabled(!hasTopic)
            Divider()
            Button("快速輸入…") { show(.quickEntry) }
                .keyboardShortcut("k", modifiers: [.command, .shift]).disabled(state == nil)
            Button("腦力激盪…") { show(.brainstorm) }.disabled(state == nil)
        }

        CommandMenu("格式") {
            Group {
                Button("粗體") { toggle("fo:font-weight", on: "bold", off: "normal", \.isBold) }
                    .keyboardShortcut("b", modifiers: .command)
                Button("斜體") { toggle("fo:font-style", on: "italic", off: "normal", \.isItalic) }
                    .keyboardShortcut("i", modifiers: .command)
                Button("底線") { toggle("fo:text-decoration", on: "underline", off: "none", \.isUnderlined) }
                    .keyboardShortcut("u", modifiers: .command)
                Button("放大文字") { state?.changeFontSize(by: 2) }
                    .keyboardShortcut(".", modifiers: [.command, .shift])
                Button("縮小文字") { state?.changeFontSize(by: -2) }
                    .keyboardShortcut(",", modifiers: [.command, .shift])
                Button("清除樣式") { state?.clearStyle() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                Divider()
                Menu("結構") {
                    ForEach(StructureType.allCases, id: \.self) { type in
                        Button(type.displayName) {
                            if let state, let id = state.selectedTopicId { state.setStructure(topicId: id, type) }
                        }
                    }
                }
            }
            .disabled(!hasTopic)
            Group {
                Menu("風格") {
                    ForEach(MapSkeleton.all) { item in Button(item.name) { state?.applySkeleton(item) } }
                }
                Menu("配色") {
                    ForEach(Prefs.allThemes) { theme in Button(theme.name) { state?.applyTheme(theme) } }
                }
            }
            .disabled(state == nil)
        }

        CommandMenu("圖面") {
            let index = state?.activeSheetIndex ?? 0, count = state?.workbook.sheets.count ?? 0
            Group {
                Button("新增圖面") { state?.addSheet() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("製作圖面副本") { state?.duplicateSheet(index: index) }
                Button("重新命名圖面") {
                    NotificationCenter.default.post(name: .mindBridgeRenameSheet, object: state)
                }
                Divider()
                Button("上一張圖面") { state?.switchSheet(index: index - 1) }
                    .keyboardShortcut("[", modifiers: [.command, .shift]).disabled(index == 0)
                Button("下一張圖面") { state?.switchSheet(index: index + 1) }
                    .keyboardShortcut("]", modifiers: [.command, .shift]).disabled(index >= count - 1)
                Divider()
                Button("往左移") { state?.moveSheet(from: index, by: -1) }.disabled(index == 0)
                Button("往右移") { state?.moveSheet(from: index, by: 1) }.disabled(index >= count - 1)
                Divider()
                Button("刪除圖面") { state?.deleteSheet(index: index) }.disabled(count <= 1)
            }
            .disabled(state == nil)
        }

        CommandGroup(before: .sidebar) {
            Group {
                Button("心智圖") { state?.viewMode = .canvas }.disabled(state?.viewMode == .canvas)
                Button(state?.viewMode == .outline ? "回到心智圖" : "大綱") {
                    if let state { state.viewMode = state.viewMode == .outline ? .canvas : .outline }
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                Button("甘特圖") {
                    if let state { state.viewMode = state.viewMode == .gantt ? .canvas : .gantt }
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
                Divider()
                Button("放大") { state?.zoom(by: 1.2) }.keyboardShortcut("+", modifiers: .command)
                Button("縮小") { state?.zoom(by: 1 / 1.2) }.keyboardShortcut("-", modifiers: .command)
                Button("實際大小") { state?.setScale(1) }.keyboardShortcut("0", modifiers: .command)
                Button("適應畫面") { state?.fitToView() }.keyboardShortcut("0", modifiers: [.command, .shift])
                Button("回到中心主題") {
                    if let state { state.select(topicId: state.visibleRootId); state.center(on: state.visibleRootId) }
                }
                .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("摺疊或展開分支") {
                    if let state, let id = state.selectedTopicId { state.toggleCollapse(topicId: id) }
                }
                .keyboardShortcut("/", modifiers: .command)
                Button("摺疊或展開全部") { state?.toggleAllBranches() }
                    .keyboardShortcut("/", modifiers: [.command, .option])
                Menu("展開至層級") {
                    ForEach(1...9, id: \.self) { level in
                        Button("第 \(level) 層") { state?.unfold(toLevel: level) }
                            .keyboardShortcut(KeyEquivalent(Character("\(level)")), modifiers: [.command, .option])
                    }
                    Button("全部") { state?.unfold(toLevel: nil) }
                }
                Button(state?.focusedBranchId == nil ? "僅顯示此分支" : "顯示整張圖") {
                    guard let state else { return }
                    state.focus(on: state.focusedBranchId == nil ? state.selectedTopicId : nil)
                }
                .keyboardShortcut(";", modifiers: .command)
                Divider()
                Button("開始簡報") { state?.startPitch() }.keyboardShortcut("p", modifiers: [.command, .option])
                Button("專注模式") { state?.toggleZen() }.keyboardShortcut("f", modifiers: [.command, .option])
                Divider()
                Button(state?.inspectorVisible == true ? "隱藏檢視器" : "顯示檢視器") {
                    state?.inspectorVisible.toggle()
                }
                .keyboardShortcut("]", modifiers: .command)
                if AIAssistant.isOffered {
                    Button("AI 助理") { state?.toggle(tab: .ai) }.keyboardShortcut("j", modifiers: .command)
                }
            }
            .disabled(state == nil)
            Divider()
        }

        CommandGroup(after: .windowList) {
            Button("入口頁面") {
                if HomeWindowOpener.window == nil { openWindow(id: "home") } else { HomeWindowOpener.show() }
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .help) {
            Button("快捷鍵一覽") { openWindow(id: "shortcuts") }.keyboardShortcut("/", modifiers: .control)
        }
    }

    private func show(_ sheet: DocumentSheet) {
        NotificationCenter.default.post(name: .mindBridgeShow, object: state, userInfo: ["sheet": sheet])
    }

    private func toggle(_ key: String, on: String, off: String, _ value: KeyPath<ResolvedStyle, Bool>) {
        guard let state, let id = state.selectedTopicId else { return }
        state.setStyle([key: state.styles[id][keyPath: value] ? off : on])
    }
}
