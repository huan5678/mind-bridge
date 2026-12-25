# MindBridge（暫名）— Mac 心智圖桌面應用構思

目標：復刻 XMind 的核心體驗（心智圖編輯），並支援讀取 .xmind 檔案；進一步可寫回 .xmind 與 XMind 互通。

## 1. .xmind 檔案格式（已查證）

.xmind 本質是 ZIP 壓縮包：
- 新版（XMind Zen / 2020+）：content.json（Sheet 陣列，topic 樹，children.attached）+ metadata.json + manifest.json + Thumbnails/thumbnail.png + resources/（圖片附件）
- 舊版（XMind 3–8）：content.xml + meta.xml + META-INF/manifest.xml
- 讀取策略：優先 content.json，不存在時 fallback content.xml，兩種解析器都實作
- 寫回注意：metadata.json 的 dataStructureVersion / layoutEngineVersion / activeSheetId 必須與 content.json 對齊，否則 XMind 會判定為舊版檔案（能開但存檔出問題）

content.json topic 主要欄位：id、class（sheet/topic）、title、children.attached[]、notes、labels、markers、style（properties）、structureClass（版面結構）、relationships（關聯線）、boundaries（外框）、summaries（概要）。

## 2. 技術選型

建議：SwiftUI + AppKit 混合（macOS 原生）
- 理由：使用者已有 Mac + Xcode + SwiftUI 經驗（WaterBuddy 已上架）；原生效能、選單/快捷鍵/拖放/檔案關聯都最順；可上 Mac App Store
- 畫布：SwiftUI Canvas 或自訂 NSView 繪製節點與貝茲曲線連線；縮放/平移用 gesture + transform
- ZIP 讀寫：Apple Compression framework 或 ZIPFoundation（SPM）
- 文件模型：SwiftUI DocumentGroup + FileDocument，宣告 .xmind UTI（application/vnd.xmind.workbook），雙擊檔案直接開啟
- 替代方案：Tauri/Electron（跨平台但體積大、原生感差）；若未來要 Windows 再考慮

## 3. 功能範圍（分期）

### MVP（第一期）
- 開啟 .xmind（新版 JSON + 舊版 XML 都能讀），多 Sheet 分頁
- 心智圖渲染：中心主題、分支左右展開、貝茲曲線連線、節點樣式（顏色/形狀/字體大小粗細）
- 編輯：新增子主題（Tab）、新增同級（Enter）、刪除（Delete）、雙擊編輯文字、拖曳移動節點改父層、摺疊/展開分支
- 鍵盤操作完整（方向鍵移動選取、快捷鍵與 XMind 習慣一致）
- 畫布縮放（⌘+/⌘-/捏合）、平移、適應畫面
- 儲存為 .xmind（寫回 content.json + metadata + manifest），XMind 能正常開啟編輯
- 匯出 PNG / PDF / Markdown 大綱

### 第二期
- 結構版面：邏輯圖（向右）、組織圖（向下）、樹狀圖、魚骨圖、時間軸
- 關聯線（relationship）、外框（boundary）、概要（summary）、標籤（label）、備註（note）、標記（marker/優先級/進度）
- 主題樣式面板：顏色、形狀、線條樣式、彩虹分支
- 圖片插入（resources/）、超連結、附件
- 搜尋、復原/重做（UndoManager）、自動存檔、版本

### 第三期（差異化）
- AI 生成心智圖（文字→圖）、AI 擴展分支
- MCP server：讓其他 agent 能讀寫心智圖（比照 GanttBridge 的做法）
- 匯入 Markdown / OPML / FreeMind，匯出更多格式

## 4. 架構

- Model：Topic 樹（class + @Observable 或 struct + 版本號），Sheet、Workbook
- Parser：XMindJSONParser / XMindXMLParser → 統一 Model；Writer 反向輸出，保留未知欄位（raw JSON 透傳，避免遺失 XMind 專屬資料）
- Layout Engine：純函式，輸入樹 + 結構類型，輸出每個節點座標與連線路徑；可單元測試
- View：Canvas 繪製連線 + SwiftUI 節點 View（文字編輯用 TextField overlay）
- 與 GanttBridge 相同模式：核心邏輯純函式 + 測試，UI 薄層

## 5. 風險與注意

- XMind 格式無完整官方文件（有舊 wiki），樣式欄位需用真實檔案逆向驗證；建議蒐集多個真實 .xmind 樣本做 roundtrip 測試（讀→寫→XMind 開啟）
- 寫回時保留未知欄位是關鍵，否則 XMind 開啟可能遺失資料或報舊版
- 商標：產品名稱與 UI 不要直接用 XMind 名稱/圖示；「相容 .xmind 格式」可以宣稱
- 我（Muse）的環境是 Linux，無法編譯 macOS App；我寫 Swift 原始碼 + 測試邏輯（layout/parser 可用 SwiftPM 在 Linux 跑部分測試），使用者在 Mac 上用 Xcode 建置驗證，比照 WaterBuddy 模式

## 6. 下一步建議

1. 使用者提供 1–2 個真實 .xmind 檔案當樣本（或我先用程式產生測試檔）
2. 我先做 Parser + Layout 核心（SwiftPM 套件）並寫測試，驗證能正確讀出節點樹
3. 再做 SwiftUI App 骨架（DocumentGroup + 畫布 + 節點編輯）
4. 推 GitHub repo（公開/私有由使用者決定），Mac 上 clone 建置

## 7. 畫布 Wireframe 決策（2026-12-23）
- 使用者選定混搭版（wireframe-v2.html）：B 浮動工具膠囊（頂部中央）＋ A 右側檢視器（可 ⌘\ 收合）＋ A 底部 Sheet 列；不做左側檔案列表，檔案交給 macOS 原生開啟/最近文件；右下保留小地圖＋縮放。
- 互動預設：Tab 新增子主題、Enter 同級、方向鍵移動、雙擊編輯、拖曳改父層、捏合縮放、空白處平移。
- 待使用者確認 wireframe v2 後，再開始 Parser + Layout 核心。
