import MindBridgeCore
import SwiftUI

/// 設定（⌘,）. Everything here takes effect at once; see `Prefs` for who
/// reads what.
struct PreferencesView: View {
    @AppStorage(Prefs.launchBehavior.key) private var launchBehavior = Prefs.launchBehavior.defaultValue
    @AppStorage(Prefs.autosaveInterval.key) private var autosaveInterval = Prefs.autosaveInterval.defaultValue
    @AppStorage(Prefs.recentDocumentLimit.key) private var recentLimit = Prefs.recentDocumentLimit.defaultValue
    @AppStorage(Prefs.editAfterCreate.key) private var editAfterCreate = Prefs.editAfterCreate.defaultValue
    @AppStorage(Prefs.smartGuidesEnabled.key) private var smartGuides = Prefs.smartGuidesEnabled.defaultValue
    @AppStorage(Prefs.snapDistance.key) private var snapDistance = Prefs.snapDistance.defaultValue
    @AppStorage(Prefs.confirmBeforeDelete.key) private var confirmDelete = Prefs.confirmBeforeDelete.defaultValue
    @AppStorage(Prefs.dragToReparentEnabled.key) private var dragToReparent = Prefs.dragToReparentEnabled.defaultValue
    @AppStorage(Prefs.wheelZooms.key) private var wheelZooms = Prefs.wheelZooms.defaultValue
    @AppStorage(Prefs.appearance.key) private var appearance = Prefs.appearance.defaultValue
    @AppStorage(Prefs.canvasBackground.key) private var canvasBackground = Prefs.canvasBackground.defaultValue
    @AppStorage(Prefs.defaultTheme.key) private var defaultTheme = Prefs.defaultTheme.defaultValue
    @AppStorage(Prefs.defaultSkeleton.key) private var defaultSkeleton = Prefs.defaultSkeleton.defaultValue
    @AppStorage(Prefs.showMinimap.key) private var showMinimap = Prefs.showMinimap.defaultValue
    @AppStorage(Prefs.showsQuickBar.key) private var showsQuickBar = Prefs.showsQuickBar.defaultValue
    @AppStorage(Prefs.accentColorHex.key) private var accent = Prefs.accentColorHex.defaultValue

    var body: some View {
        TabView {
            // Each tab as tall as its contents.
            general.fixedSize(horizontal: false, vertical: true)
                .tabItem { SwiftUI.Label("一般", systemImage: "gearshape") }
            editing.fixedSize(horizontal: false, vertical: true)
                .tabItem { SwiftUI.Label("編輯", systemImage: "pencil") }
            look.fixedSize(horizontal: false, vertical: true)
                .tabItem { SwiftUI.Label("外觀", systemImage: "paintpalette") }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .onChange(of: appearance) { Prefs.applyToApp() }
        .onChange(of: autosaveInterval) { Prefs.applyToApp() }
    }

    private var recentMaximum: Int { max(NSDocumentController.shared.maximumRecentDocumentCount, 2) }

    private var general: some View {
        Form {
            Picker("啟動時", selection: $launchBehavior) {
                Text("顯示入口頁面").tag("home")
                Text("開啟上次的文件").tag("lastDocument")
                Text("建立空白心智圖").tag("blank")
            }
            Picker("自動儲存", selection: $autosaveInterval) {
                Text("停止編輯後 5 秒").tag(5)
                Text("停止編輯後 15 秒").tag(15)
                Text("停止編輯後 30 秒").tag(30)
                Text("停止編輯後 1 分鐘").tag(60)
            }
            Text("舊版本可從「檔案 › 回復成」找回。").foregroundStyle(.secondary)
            // macOS keeps no more than its own limit.
            Stepper("入口頁面顯示 \(min(recentLimit, recentMaximum)) 個最近檔案", value: Binding(
                get: { min(recentLimit, recentMaximum) }, set: { recentLimit = $0 }), in: 2...recentMaximum)
            Section {
                Button("還原所有預設值") {
                    Prefs.allKeys.forEach(UserDefaults.standard.removeObject)
                    Prefs.applyToApp()
                }
            }
        }
    }

    private var editing: some View {
        Form {
            Toggle("新增主題後直接輸入文字", isOn: $editAfterCreate)
            Toggle("刪除有子主題的分支前先詢問", isOn: $confirmDelete)
            Toggle("點選主題時顯示快捷列", isOn: $showsQuickBar)
            Section("拖曳") {
                Toggle("拖到其他主題上可改變從屬與順序", isOn: $dragToReparent)
                Toggle("顯示對齊輔助線", isOn: $smartGuides)
                LabeledContent("吸附距離") {
                    Slider(value: $snapDistance, in: 2...24, step: 1).frame(width: 160)
                    Text("\(Int(snapDistance)) 點").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                .disabled(!smartGuides)
                Text("拖曳時按住 ⌘ 可暫時停用吸附。").foregroundStyle(.secondary)
            }
            Section("滑鼠") {
                Picker("滾輪", selection: $wheelZooms) {
                    Text("縮放（按住 ⌘ 改為捲動）").tag(true)
                    Text("捲動（按住 ⌘ 改為縮放）").tag(false)
                }
            }
        }
    }

    private var look: some View {
        Form {
            Picker("外觀", selection: $appearance) {
                Text("跟隨系統").tag("system")
                Text("淺色").tag("light")
                Text("深色").tag("dark")
            }
            LabeledContent("強調色") {
                ColorPicker("強調色", selection: Binding(
                    get: { Color(hex: accent.isEmpty ? nil : accent) ?? .accentColor },
                    set: { accent = $0.hexString ?? "" }), supportsOpacity: false)
                    .labelsHidden()
                Button("使用系統顏色") { accent = "" }.disabled(accent.isEmpty)
            }
            Section("新的心智圖") {
                Picker("風格", selection: $defaultSkeleton) {
                    let own = Prefs.customStyles
                    if !own.isEmpty {
                        ForEach(own) { Text($0.name).tag($0.id) }
                        Divider()
                    }
                    ForEach(MapSkeleton.all) { Text($0.name).tag($0.id) }
                }
                if defaultSkeleton.hasPrefix("CUSTOM-") {
                    LabeledContent("配色", value: "跟著自己的風格")
                } else {
                    Picker("配色", selection: $defaultTheme) {
                        ForEach(Prefs.allThemes) { Text($0.name).tag($0.id) }
                    }
                }
            }
            Section("畫布") {
                Picker("背景花紋", selection: $canvasBackground) {
                    Text("點陣").tag("dots")
                    Text("格線").tag("grid")
                    Text("空白").tag("none")
                }
                Toggle("顯示小地圖", isOn: $showMinimap)
            }
        }
    }
}
