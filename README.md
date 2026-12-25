# MindBridge

Mac 心智圖桌面應用，復刻 XMind 核心體驗，支援讀寫 `.xmind` 檔案（SwiftUI + AppKit）。

## 結構

- `MindBridgeCore/` — SwiftPM 核心：資料模型、新舊版 `.xmind` Parser/Writer、9 種結構 Layout、匯出/匯入、主題、篩選、搜尋、編輯操作
- `MindBridgeApp/` — macOS SwiftUI App（XcodeGen 專案）
- `PLAN.md` — 專案計畫
- `FEATURE-COMPARISON.md` — 與 XMind 的功能比對
- `wireframe*.html` — 畫面 wireframe（瀏覽器直接開）

## 建置

```bash
cd MindBridgeApp
xcodegen generate
open MindBridge.xcodeproj   # 選 Team 後 Run
```

核心測試：

```bash
cd MindBridgeCore
swift test
```

## 目前狀態

- 核心 49 個測試通過（Linux Swift 6.0.3 驗證）
- App 層待 Mac 上首次編譯驗證
- 甘特檢視、AI、Pitch、協作留下一期

## 功能

畫布編輯（浮動工具膠囊、右側檢視器、底部 Sheet 列、小地圖）、9 種結構（心智圖/邏輯圖/括弧圖/組織圖/樹狀圖/時間軸/魚骨圖/樹格圖/矩陣圖，可混用）、關聯線/外框/概要/自由主題/主題連結/標籤篩選、整圖配色主題、搜尋、大綱模式、任務欄位、匯出 PNG/PDF/Markdown/OPML/SVG/.xmind、匯入 Markdown/OPML、快速輸入、快捷鍵一覽。
