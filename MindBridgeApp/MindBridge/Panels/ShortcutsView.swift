import SwiftUI

/// 快捷鍵一覽 (Help menu).
struct ShortcutsView: View {
    @State private var query = ""

    private static let sections: [(title: String, rows: [(action: String, keys: String)])] = [
        ("主題", [("新增子主題", "Tab"), ("新增同級主題", "Return"), ("在上方新增同級主題", "⇧ Return"),
                ("新增父主題", "⌘ Return"), ("編輯文字", "空白鍵、F2、點兩下，或直接打字"),
                ("文字換行", "⌥ Return"), ("刪除", "Delete"), ("僅刪除此主題，保留子主題", "⌘ Delete"),
                ("製作副本", "⌘ D"), ("調整順序", "⌥ ↑、⌥ ↓"), ("移到最前、最後", "⌥ ⌘ ↑、⌥ ⌘ ↓")]),
        ("插入", [("備註", "⇧ ⌘ N"), ("標籤", "⇧ ⌘ L"), ("連結", "⌘ K"), ("圖片", "⇧ ⌘ I"),
                ("待辦", "⌥ ⌘ T"), ("優先級 1 到 7", "⌘ 1 到 ⌘ 7"), ("關聯線", "⇧ ⌘ R"),
                ("外框", "⇧ ⌘ B"), ("概要", "⌥ ⌘ B"), ("標註", "⌥ ⌘ M"), ("快速輸入", "⇧ ⌘ K")]),
        ("選取", [("移動選取", "方向鍵"), ("加選", "⌘ 點選、⇧ 方向鍵"), ("框選", "⇧ 拖曳空白處"),
                ("全選", "⌘ A")]),
        ("樣式", [("粗體、斜體、底線", "⌘ B、⌘ I、⌘ U"), ("放大、縮小文字", "⇧ ⌘ .、⇧ ⌘ ,"),
                ("拷貝樣式", "⌥ ⌘ C"), ("貼上樣式", "⌥ ⌘ V"), ("清除樣式", "⌥ ⌘ 0")]),
        ("檢視", [("大綱", "⇧ ⌘ M"), ("甘特圖", "⌥ ⌘ G"), ("檢視器", "⌘ ]"), ("AI 助理", "⌘ J"),
                ("放大、縮小", "⌘ +、⌘ −、滾輪"), ("實際大小", "⌘ 0"), ("適應畫面", "⇧ ⌘ 0"),
                ("回到中心主題", "⌘ R"), ("平移", "拖曳空白處"), ("摺疊或展開", "⌘ /"),
                ("摺疊或展開全部", "⌥ ⌘ /"), ("展開至第幾層", "⌥ ⌘ 1 到 ⌥ ⌘ 9"),
                ("僅顯示此分支", "⌘ ;"), ("簡報", "⌥ ⌘ P"), ("專注模式", "⌥ ⌘ F")]),
        ("圖面", [("新增圖面", "⌥ ⌘ N"), ("上一張、下一張", "⇧ ⌘ [、⇧ ⌘ ]")]),
        ("檔案", [("新增", "⌘ N"), ("從範本新增", "⌥ ⇧ ⌘ N"), ("匯出", "⇧ ⌘ E"), ("列印", "⌘ P"),
                ("搜尋", "⌘ F"), ("尋找並取代", "⇧ ⌘ F"), ("入口頁面", "⇧ ⌘ H")]),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TextField("搜尋快捷鍵", text: $query).textFieldStyle(.roundedBorder).padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Self.sections, id: \.title) { section in
                        let rows = section.rows.filter {
                            query.isEmpty || $0.action.localizedCaseInsensitiveContains(query)
                                || $0.keys.localizedCaseInsensitiveContains(query)
                        }
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title).font(.headline)
                                ForEach(rows, id: \.action) { row in
                                    HStack {
                                        Text(row.action)
                                        Spacer()
                                        Text(row.keys).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 440, height: 520)
    }
}
