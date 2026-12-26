# MindBridge App（macOS SwiftUI）

MindBridge 的 app 層：畫布、檢視器、大綱、甘特圖、簡報與裝置端 AI。檔案讀寫、版面計算與匯出入在同層的 `../MindBridgeCore`（SwiftPM 本地 package，已在 `project.yml` 宣告相依）。

## 建置

需求：macOS 14 以上才能執行；建置需要 Xcode 26 以上（裝置端 AI 用到 macOS 26 SDK 的 FoundationModels），目前以 Xcode 27.3 建置；另需 XcodeGen（`brew install xcodegen`）。

```bash
cd MindBridgeApp
xcodegen generate
open MindBridge.xcodeproj
```

在 Xcode 選 MindBridge scheme，於 Signing & Capabilities 選自己的 Team 後 Run。

- `MindBridge.xcodeproj` 與 `Info.plist` 由 `project.yml` 產生，不進版控；要改設定請改 `project.yml`。
- 新增或刪除原始碼檔案後要重跑 `xcodegen generate`。

## 程式碼位置

| 資料夾 | 內容 |
|---|---|
| `Canvas/` | 畫布、主題節點、行內編輯、工具膠囊、圖面列 |
| `Panels/` | 檢視器、大綱、搜尋、匯出、公式、密碼、範本、偏好設定 |
| `Gantt/` | 甘特圖 |
| `Present/` | 簡報、專注模式、腦力激盪 |
| `AI/` | 裝置端 AI（執行時需 macOS 26 以上並開啟 Apple Intelligence） |
| `Home/` | 入口頁 |
| `Document/`、`State/` | 文件讀寫、編輯狀態與復原 |
| `Support/` | 文字量測、連線、公式與縮圖繪製、偏好儲存 |

逐項功能狀態見 [`FEATURE-COMPARISON.md`](../FEATURE-COMPARISON.md)。

## 目前狀態

0.1.0 已發布，支援 Apple 晶片與 Intel，有 Developer ID 簽章並通過 Apple 公證。

尚未驗證：
- 注音輸入與觸控板手感
- 在 Office 開啟匯出的 Word、Excel、PowerPoint 檔
- 在 Intel Mac 上實際執行
- 用 macOS 視窗分頁同時開多個檔案

上架 Mac App Store 前還要處理：
- bundle id `com.mindbridge.app` 是暫定值
- 沒有 entitlements，未開啟 App Sandbox
