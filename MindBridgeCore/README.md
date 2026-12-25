# MindBridgeCore

MindBridge（Mac 心智圖 App，復刻 XMind 核心體驗）的 Parser + Layout 核心。
純 Swift、零第三方依賴，可在 macOS 與 Linux 上編譯測試；UI（SwiftUI + AppKit）
之後以薄層接上，版面依已確認的 wireframe（浮動工具膠囊＋右側檢視器＋底部 Sheet 列）。

## 結構

```
MindBridgeCore/
├── Package.swift
├── Sources/MindBridgeCore/
│   ├── Model.swift          Workbook / Sheet / Topic 樹、自由主題、關聯線、
│   │                        外框、概要、標籤、標記、備註、主題連結、
│   │                        9 種結構（分支屬性可混用）、樣式
│   ├── JSONValue.swift      JSON 值型別＋自寫 parser/serializer（raw passthrough 用）
│   ├── ZipArchive.swift     純 Swift ZIP 讀（stored+deflate）/寫（stored）、CRC32、
│   │                        RFC1951 inflate；ArchiveReading/Writing 協定可注入實作
│   ├── XMindParser.swift    入口（優先 content.json）＋新版 JSON parser
│   ├── XMindXMLParser.swift 舊版 content.xml parser（XMind 3–8）
│   ├── XMindWriter.swift    寫回 .xmind（mimetype/content/metadata/manifest/thumbnail）
│   ├── Layout.swift         純函數 Layout 引擎（9 種結構專屬演算法）
│   ├── Export.swift         Markdown / 純文字大綱 / OPML / SVG 匯出
│   ├── Import.swift         Markdown / OPML 匯入（容錯）
│   ├── Theme.swift          6 種整圖配色主題＋自訂色盤套用
│   ├── Filter.swift         依標籤/標記篩選（含祖先鏈保留）
│   ├── TaskInfo.swift       任務欄位（優先級/進度/起訖）編解碼
│   ├── Templates.swift      新建文件範本（6 種）
│   ├── Search.swift         全 Sheet 搜尋（標題/備註/標籤）
│   └── Editing.swift        純邏輯樹編輯（增刪移/縮排/複製/導航）
├── Tests/MindBridgeCoreTests/  Parser / Roundtrip / Zip / JSON / Layout /
│                               Export-Import / Theme / Filter / Search /
│                               Task / Template / Editing 測試
├── Samples/                 sample-modern.xmind、sample-legacy.xmind（測試樣本）
└── tools/make_samples.py    重新產生樣本（deflated ZIP，順便測 inflate）
```

## 設計要點

- **未知欄位 raw passthrough**：Topic/Sheet/Relationship 等都保留未建模的
  JSON 欄位（`rawFields`），寫回時原樣帶回，避免遺失 XMind 專屬資料
  （extensions、theme、controlPoints、notes 的 html 版…）。
  `resources/` 等額外封包項目也原樣保留。
- **metadata 對齊**：寫回時 `dataStructureVersion`/`layoutEngineVersion`
  保留原檔值（新文件預設 `"3"`/`"5"`），`activeSheetId` 保證指向存在的
  Sheet，避免 XMind 把檔案判定為舊版。
- **結構是分支屬性**：每個 Topic 可帶自己的 `structureClass`，同一畫布
  可混用不同結構；原始字串永遠保留，`StructureType` 只是最佳努力映射。
- **Layout 純函數**：輸入 Topic 樹＋`TopicMeasuring`（節點尺寸量測介面），
  輸出每節點 frame 與貝茲連線控制點。9 種結構各有專屬演算法：
  心智圖左右平衡（依子樹高度貪婪分配、側內保序）、邏輯圖向右曲線、
  括弧圖向右緊湊列＋`}` 臂連線、樹狀圖向右＋直角肘形連線（垂直脊線）、
  組織圖向下、時間軸水平軸交錯上下、魚骨圖魚頭在右＋斜骨交錯、
  樹格圖每子樹一列且深度欄位對齊、矩陣圖格狀排列。
  連線帶 `Connector.kind`（bezier/elbow/brace/diagonal/axisStem），
  控制點本身即近似該形狀，只懂貝茲的 renderer 也能畫；
  diagonal/axisStem 的起點在脊線/軸線上，UI 應透過起點畫脊線/軸線。
  分支可混用不同結構；摺疊分支在所有結構都正確隱藏並回報
  `hiddenTopicIds`；自由主題用儲存的 position。

## 跑測試

```sh
cd MindBridgeCore
swift test
```

已驗證環境：Swift 6.0.3（Ubuntu 24.04 x86_64）49 個測試全過；
寫出的 .xmind 另以 Python `zipfile`＋`json` 外部驗證可讀、CRC 正確。
macOS 上用 Xcode 開 `Package.swift` 或 `swift test` 皆可（平台宣告 macOS 13+）。

重新產生樣本：`python3 tools/make_samples.py`

## 下一步：SwiftUI App 骨架如何接

1. App target 加入本 package 為本地相依（Xcode → Add Package Dependencies → Add Local）。
2. `DocumentGroup` + `FileDocument`，宣告 `.xmind` UTI
   （`application/vnd.xmind.workbook`）；`read` 用 `XMindParser().parse(data:)`，
   `fileWrapper` 用 `XMindWriter().write(workbook)`。
3. 畫布：`LayoutEngine().layout(sheet:measurer:)` 取得 frames/connectors，
   用 SwiftUI `Canvas` 畫貝茲連線、節點用 SwiftUI view 疊放；
   量測介面接 CoreText（依字體量測文字寬高）取代 `EstimatedMeasurer`。
4. 編輯操作直接改 `Workbook` 值型別（struct），配合 UndoManager 快照；
   檢視器/工具膠囊/Sheet 列依 wireframe-full.html 與 wireframe-gaps.html。
5. 存檔前以目前畫布渲染真實 thumbnail 取代 1×1 佔位圖，
   寫入 `workbook.extraEntries["Thumbnails/thumbnail.png"]`。

## 核心功能 API（純邏輯，App 層直接呼叫）

- **匯出** `Exporter`：`markdown(sheet:)` / `markdown(workbook:)`、
  `plainTextOutline(sheet:)`、`opml(workbook:)` / `opml(sheet:)`、
  `svg(sheet:measurer:options:)`。Markdown 備註寫成縮排 `>` 引言、
  標籤寫成 `[標籤: a, b]` 後綴；OPML 每 Sheet 一個
  `mindbridgeSheet="true"` outline（備註 `_note`、連結 `url`）；
  SVG 用 LayoutEngine frames/connectors 畫圓角矩形＋置中文字＋貝茲，
  顏色取 topic style，XML 全跳脫。
- **匯入** `Importer`：`markdown(_:sheetTitle:)`（`#` 標題＋縮排清單
  `-`/`*`/`+`/編號、`[x]` 核取方塊→任務進度、引言/散行→備註、
  深度跳級自動夾住、多頂層自動包合成根）、
  `opml(_:) throws -> Workbook` / `opmlSheet(_:)`（自家匯出還原多
  Sheet 與自由主題；第三方 OPML 單頂層為根、多頂層包合成根）。
  Markdown 與 OPML 皆可 roundtrip 標題/層級/備註/標籤。
- **主題** `Themes.all`（經典彩虹/海洋/森林/暖陽/粉彩/深夜）、
  `Themes.apply(theme:to:)` / `sheet.applying(theme:)` 回傳套用後
  Sheet：根用中心色、一級分支依序用色盤、後代同色系向白淡化、
  文字色依亮度選黑/白、保留其他 style 屬性，`sheet.theme` 記錄
  背景色等（`sheet.themeBackgroundColor`）。自訂色盤：
  `theme.withBranchColors([...])` 或直接建 `MapTheme`。
- **篩選** `TopicFilter(labels:markerIds:matchAll:)`、
  `.byLabel(_:)` / `.byMarker(_:)`；`matchingIds(in:)`、
  `visibleIds(in:includeDescendants:)`（含祖先鏈保留），
  `sheet.ancestorIds(of:)`。空篩選＝全部符合。
- **任務** `topic.taskInfo` get/set（`TaskInfo`：priority 1–3、
  progress 0–100、startDate/dueDate，自動夾值）。編碼：`priority-N`
  與最近的 `task-*` marker（XMind 看得到圖示）＋
  `rawFields["task"]` 精確值（ISO-8601 日期、未知鍵保留），
  寫回 .xmind 再讀不遺失；只有 marker 的舊檔也能解。
  `sheet.allTasks()` 列出所有任務。
- **範本** `DocumentTemplate`（blank/mindMap/logic/orgChart/
  fishbone/project）`.makeWorkbook(title:)` / `.makeSheet(title:)`，
  或 `Templates.makeWorkbook(_:title:)`。
- **搜尋** `TopicSearch.search(_:in: Workbook/Sheet, options:)`
  回傳 `[SearchHit]`（topicId、sheetId、標題路徑 `path`、id 路徑
  `pathIds`、命中欄位、需展開的摺疊祖先 `collapsedAncestorIds`），
  含自由主題與摺疊內節點。
- **編輯** `TreeEditing` 值型別函數（傳入 root、回傳新 root，
  不合法回 nil）：`path(to:in:)`、`parent(of:in:)`、
  `insertingChild(_:under:at:in:)`（插入摺疊節點會自動展開）、
  `insertingSibling(_:relativeTo:after:in:)`、`deleting(_:in:)`、
  `moving(_:toParent:at:in:)`（擋移入自己子樹）、
  `indenting/outdenting(_:in:)`、`duplicating(_:in:)`（全樹新 id、
  內部連結重映射）、`updating(_:in:_:)`、`visibleOrder(in:)` 與
  `neighbor(of:direction:in:)`（方向鍵：上下走可見序、右進第一子、
  左回父層）。自由主題可刪/複製/移入一般分支。

## 已知限制

- ZIP 寫入為 stored（未壓縮）：檔案較大但格式合法；需要時可注入
  Compression/ZIPFoundation 實作 `ArchiveWriting`。
- 樣本為自行產生的測試檔，尚未用真實 XMind 檔案驗證；
  拿到真實 .xmind 後應補 roundtrip 樣本（讀→寫→XMind 開啟）。
- 括弧圖/樹狀圖的連線以貝茲控制點近似括號/肘形（`Connector.kind`
  標示），真正的括號字形與軸線/脊線由 UI 依 kind 補畫；
  時間軸/魚骨圖的子樹內部以邏輯圖向右排版（分支自帶結構時除外），
  分支節點距軸線的距離隨子樹高度而變（子樹區塊邊緣距軸固定）。
- Markdown 匯出不含 marker/任務/樣式（核取方塊僅匯入方向）；
  OPML 不含結構/樣式/位置；SVG 為單 Sheet 靜態圖（摺疊內容不畫）。
- 舊版 XML 的樣式只讀 topic-properties 屬性；寫回一律輸出新版 JSON 格式。
