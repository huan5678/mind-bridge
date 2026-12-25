// ShortcutsView.swift — 快捷鍵一覽（搜尋 + 雙欄表格）
//
// 獨立視窗或偏好設定「快捷鍵」分頁皆可呈現。內容與 wireframe
// 畫面 18 及各面板實際綁定的快捷鍵保持一致；自訂錄製為規劃中功能，
// 本檔先提供唯讀一覽。

import SwiftUI

struct ShortcutsView: View {
    @State private var query = ""

    private struct Shortcut: Identifiable {
        let action: String
        let keys: String
        var id: String { action + keys }
    }

    private struct ShortcutSection: Identifiable {
        let title: String
        let shortcuts: [Shortcut]
        var id: String { title }
    }

    private static let sections: [ShortcutSection] = [
        ShortcutSection(title: "編輯主題", shortcuts: [
            Shortcut(action: "新增子主題", keys: "Tab"),
            Shortcut(action: "新增同級主題", keys: "Enter"),
            Shortcut(action: "編輯主題文字", keys: "雙擊 / F2"),
            Shortcut(action: "刪除主題", keys: "Delete"),
            Shortcut(action: "複製主題", keys: "⌘D"),
            Shortcut(action: "摺疊 / 展開分支", keys: "⌘."),
            Shortcut(action: "移動選取", keys: "方向鍵"),
            Shortcut(action: "大綱縮排 / 凸排", keys: "Tab / ⇧Tab"),
            Shortcut(action: "大綱同級換位", keys: "⌘↑ / ⌘↓"),
            Shortcut(action: "快速輸入", keys: "⌘⇧⏎"),
            Shortcut(action: "加入主題連結", keys: "⌘⇧L"),
            Shortcut(action: "返回連結來源", keys: "⌘["),
        ]),
        ShortcutSection(title: "檔案", shortcuts: [
            Shortcut(action: "新建文件", keys: "⌘N"),
            Shortcut(action: "開啟檔案", keys: "⌘O"),
            Shortcut(action: "儲存", keys: "⌘S"),
            Shortcut(action: "另存新檔", keys: "⌘⇧S"),
            Shortcut(action: "匯出", keys: "⌘E"),
            Shortcut(action: "列印", keys: "⌘P"),
            Shortcut(action: "關閉視窗", keys: "⌘W"),
        ]),
        ShortcutSection(title: "編輯", shortcuts: [
            Shortcut(action: "復原", keys: "⌘Z"),
            Shortcut(action: "重做", keys: "⌘⇧Z"),
            Shortcut(action: "剪下 / 複製 / 貼上", keys: "⌘X / ⌘C / ⌘V"),
            Shortcut(action: "全選", keys: "⌘A"),
            Shortcut(action: "搜尋", keys: "⌘F"),
            Shortcut(action: "下一個搜尋結果", keys: "⌘G"),
            Shortcut(action: "上一個搜尋結果", keys: "⇧⌘G"),
        ]),
        ShortcutSection(title: "檢視", shortcuts: [
            Shortcut(action: "放大 / 縮小", keys: "⌘+ / ⌘−"),
            Shortcut(action: "適應畫面", keys: "⌘0"),
            Shortcut(action: "實際大小（100%）", keys: "⌘1"),
            Shortcut(action: "顯示 / 收合檢視器", keys: "⌘\\"),
            Shortcut(action: "畫布 / 大綱模式切換", keys: "⌘⇧O"),
            Shortcut(action: "全螢幕", keys: "⌃⌘F"),
        ]),
        ShortcutSection(title: "Sheet", shortcuts: [
            Shortcut(action: "新增 Sheet", keys: "⌘⇧T"),
            Shortcut(action: "切換到上 / 下一張 Sheet", keys: "⌘⇧[ / ⌘⇧]"),
            Shortcut(action: "重新命名 Sheet", keys: "雙擊分頁"),
        ]),
        ShortcutSection(title: "其他", shortcuts: [
            Shortcut(action: "偏好設定", keys: "⌘,"),
            Shortcut(action: "快捷鍵一覽", keys: "⌘/"),
            Shortcut(action: "取消 / 關閉浮層", keys: "Esc"),
            Shortcut(action: "確認對話框", keys: "⌘⏎"),
        ]),
    ]

    private var filteredSections: [ShortcutSection] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return Self.sections }
        return Self.sections.compactMap { section in
            let matches = section.shortcuts.filter {
                $0.action.localizedCaseInsensitiveContains(trimmed)
                    || $0.keys.localizedCaseInsensitiveContains(trimmed)
            }
            return matches.isEmpty
                ? nil
                : ShortcutSection(title: section.title, shortcuts: matches)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜尋動作或按鍵…", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if filteredSections.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.largeTitle)
                        .foregroundStyle(.tertiary)
                    Text("找不到符合「\(query)」的快捷鍵")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filteredSections) { section in
                            Text(section.title)
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 16)
                                .padding(.top, 16)
                                .padding(.bottom, 6)
                            ForEach(section.shortcuts) { shortcut in
                                HStack {
                                    Text(shortcut.action)
                                    Spacer()
                                    Text(shortcut.keys)
                                        .font(.callout.monospaced())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.primary.opacity(0.06),
                                                    in: RoundedRectangle(cornerRadius: 6))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 5)
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 480)
    }
}
