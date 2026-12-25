// PreferencesView.swift — 偏好設定（⌘,，四分頁，變更即時生效）
//
// 全部以 @AppStorage 儲存，key 前綴 mindbridge.pref.，供主體層讀取：
// - launchBehavior: "lastDocument" | "templatePicker" | "blank"
// - autosaveEnabled: Bool / autosaveInterval: Int（秒）
// - saveFormat: "xmind"
// - recentDocumentLimit: Int
// - editAfterCreate: Bool / smartGuidesEnabled: Bool / snapDistance: Double
// - confirmBeforeDelete: Bool / dragToReparentEnabled: Bool
// - appearance: "system" | "light" | "dark"（本檔直接套用到 NSApp）
// - canvasBackground: "dots" | "grid" | "none"
// - defaultTheme: "classic" | "deepSea" | "paper" | "mono" | "morandi" | "forest"
// - showMinimap: Bool / accentColorHex: String
//
// TODO-VERIFY: Support 的 Color(hex:) -> Color? 與 Color.hexString。

import SwiftUI
import AppKit

struct PreferencesView: View {
    // 一般
    @AppStorage("mindbridge.pref.launchBehavior") private var launchBehavior = "lastDocument"
    @AppStorage("mindbridge.pref.autosaveEnabled") private var autosaveEnabled = true
    @AppStorage("mindbridge.pref.autosaveInterval") private var autosaveInterval = 30
    @AppStorage("mindbridge.pref.saveFormat") private var saveFormat = "xmind"
    @AppStorage("mindbridge.pref.recentDocumentLimit") private var recentDocumentLimit = 10

    // 編輯
    @AppStorage("mindbridge.pref.editAfterCreate") private var editAfterCreate = true
    @AppStorage("mindbridge.pref.smartGuidesEnabled") private var smartGuidesEnabled = true
    @AppStorage("mindbridge.pref.snapDistance") private var snapDistance = 8.0
    @AppStorage("mindbridge.pref.confirmBeforeDelete") private var confirmBeforeDelete = true
    @AppStorage("mindbridge.pref.dragToReparentEnabled") private var dragToReparentEnabled = true

    // 外觀
    @AppStorage("mindbridge.pref.appearance") private var appearance = "system"
    @AppStorage("mindbridge.pref.canvasBackground") private var canvasBackground = "dots"
    @AppStorage("mindbridge.pref.defaultTheme") private var defaultTheme = "classic"
    @AppStorage("mindbridge.pref.showMinimap") private var showMinimap = true
    @AppStorage("mindbridge.pref.accentColorHex") private var accentColorHex = "#7C3AED"

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("一般", systemImage: "gearshape") }
            editingTab
                .tabItem { Label("編輯", systemImage: "pencil") }
            shortcutsTab
                .tabItem { Label("快捷鍵", systemImage: "keyboard") }
            appearanceTab
                .tabItem { Label("外觀", systemImage: "paintpalette") }
        }
        .frame(width: 600, height: 480)
        .onAppear { applyAppearance() }
        .onChange(of: appearance) { _, _ in applyAppearance() }
    }

    // MARK: - 一般

    private var generalTab: some View {
        Form {
            Section("啟動") {
                Picker("啟動時", selection: $launchBehavior) {
                    Text("開啟上次文件").tag("lastDocument")
                    Text("顯示範本選擇").tag("templatePicker")
                    Text("建立空白文件").tag("blank")
                }
                Stepper("最近文件數量：\(recentDocumentLimit)",
                        value: $recentDocumentLimit, in: 0...50)
            }
            Section("儲存") {
                Toggle("自動儲存", isOn: $autosaveEnabled)
                Stepper("自動儲存間隔：每 \(autosaveInterval) 秒",
                        value: $autosaveInterval, in: 10...300, step: 10)
                    .disabled(!autosaveEnabled)
                Picker("儲存格式", selection: $saveFormat) {
                    Text(".xmind（相容 XMind）").tag("xmind")
                }
            }
            Section {
                Button("還原全部預設值", role: .destructive) {
                    resetDefaults()
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 編輯

    private var editingTab: some View {
        Form {
            Section("新增主題") {
                Toggle("新增節點後立即編輯文字", isOn: $editAfterCreate)
                LabeledContent("新增同級 / 子主題", value: "Enter / Tab")
            }
            Section("拖曳") {
                Toggle("拖曳節點改父層", isOn: $dragToReparentEnabled)
                Toggle("顯示智能對齊輔助線", isOn: $smartGuidesEnabled)
                HStack {
                    Text("吸附距離")
                    Slider(value: $snapDistance, in: 2...24, step: 1)
                    Text("\(Int(snapDistance)) px")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }
                .disabled(!smartGuidesEnabled)
                Text("拖曳時按住 ⌘ 可暫停吸附。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("刪除") {
                Toggle("刪除主題前確認", isOn: $confirmBeforeDelete)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 快捷鍵

    private var shortcutsTab: some View {
        VStack(spacing: 0) {
            ShortcutsView()
            Divider()
            Text("自訂錄製快捷鍵規劃中；目前為內建配置，衝突提示將隨錄製功能一併提供。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
        }
    }

    // MARK: - 外觀

    private var appearanceTab: some View {
        Form {
            Section("主題") {
                Picker("外觀", selection: $appearance) {
                    Text("跟隨系統").tag("system")
                    Text("淺色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
                Picker("畫布背景", selection: $canvasBackground) {
                    Text("點陣").tag("dots")
                    Text("格線").tag("grid")
                    Text("空白").tag("none")
                }
                .pickerStyle(.segmented)
                Picker("新文件預設配色主題", selection: $defaultTheme) {
                    Text("經典彩虹").tag("classic")
                    Text("海洋").tag("ocean")
                    Text("暖陽").tag("warm")
                    Text("粉彩").tag("pastel")
                    Text("深夜").tag("midnight")
                    Text("森林").tag("forest")
                }
            }
            Section("介面") {
                Toggle("顯示小地圖", isOn: $showMinimap)
                ColorPicker("強調色", selection: Binding(
                    get: { Color(hex: accentColorHex) ?? .accentColor },
                    set: { accentColorHex = $0.hexString ?? accentColorHex }
                ), supportsOpacity: false)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 套用 / 還原

    private func applyAppearance() {
        switch appearance {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }

    private func resetDefaults() {
        let keys = [
            "mindbridge.pref.launchBehavior", "mindbridge.pref.autosaveEnabled",
            "mindbridge.pref.autosaveInterval", "mindbridge.pref.saveFormat",
            "mindbridge.pref.recentDocumentLimit", "mindbridge.pref.editAfterCreate",
            "mindbridge.pref.smartGuidesEnabled", "mindbridge.pref.snapDistance",
            "mindbridge.pref.confirmBeforeDelete", "mindbridge.pref.dragToReparentEnabled",
            "mindbridge.pref.appearance", "mindbridge.pref.canvasBackground",
            "mindbridge.pref.defaultTheme", "mindbridge.pref.showMinimap",
            "mindbridge.pref.accentColorHex",
        ]
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        // @AppStorage 不會因外部移除自動刷新，逐一寫回預設值
        launchBehavior = "lastDocument"
        autosaveEnabled = true
        autosaveInterval = 30
        saveFormat = "xmind"
        recentDocumentLimit = 10
        editAfterCreate = true
        smartGuidesEnabled = true
        snapDistance = 8
        confirmBeforeDelete = true
        dragToReparentEnabled = true
        appearance = "system"
        canvasBackground = "dots"
        defaultTheme = "classic"
        showMinimap = true
        accentColorHex = "#7C3AED"
        applyAppearance()
    }
}
