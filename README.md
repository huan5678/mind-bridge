# MindBridge

Mac 心智圖桌面應用，復刻 XMind 核心體驗，支援讀寫 `.xmind` 檔案（SwiftUI + AppKit）。

## 結構

- `MindBridgeCore/` — SwiftPM 核心：資料模型、新舊版 `.xmind` Parser/Writer、9 種結構 Layout、匯出/匯入、主題、篩選、搜尋、搬移與方向鍵導覽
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

新增或刪除 app 的原始碼檔案後要重跑 `xcodegen generate`。

## 目前狀態

畫布、大綱、甘特圖三種檢視；九種結構與方向變體；配色與風格；關聯線、外框、概要、標註；標籤、標記、貼圖、圖片、附件；任務；簡報、專注、腦力激盪；裝置端 AI；13 種匯出、7 種匯入格式。

和 XMind 的逐項比對與已知缺口見 `FEATURE-COMPARISON.md`。

尚未處理的上架事項：bundle id 是暫定值、沒有 App Sandbox 與 entitlements。
