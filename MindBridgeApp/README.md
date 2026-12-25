# MindBridge App（macOS SwiftUI）

復刻 XMind 核心體驗的 Mac 心智圖桌面應用：讀寫 `.xmind`（新版 content.json＋舊版 content.xml）、9 種結構、浮動工具膠囊＋右側檢視器＋底部 Sheet 列（wireframe 24 畫面對應功能）。

## 在 Mac 上建置

需求：macOS 14+、Xcode 15+、XcodeGen（`brew install xcodegen`）。

```bash
cd MindBridgeApp
xcodegen generate
open MindBridge.xcodeproj
```

在 Xcode 選 MindBridge scheme 直接 Run。第一次建置前請確認：
- Signing & Capabilities：選你的 Team（bundle id 目前 `com.mindbridge.app` 為 placeholder，可改）。
- AppIcon 目前是空的 asset catalog 佔位（無圖檔），可之後補圖，不影響建置。
- 無 entitlements（未開 App Sandbox）；要上 Mac App Store 前需加 sandbox＋user-selected files 權限。

核心邏輯在同層 `../MindBridgeCore`（SwiftPM 本地 package，XcodeGen 已宣告相依）。
核心測試可在任何平台跑：`cd ../MindBridgeCore && swift test`（49 測試）。

## 功能對照（wireframe 24 畫面）

主畫布/節點編輯/右鍵選單/工具膠囊/檢視器四分頁/9 結構/關聯線外框概要/搜尋/開啟拖放/新建範本/匯出（PNG/PDF/Markdown/OPML/SVG/.xmind/列印）/偏好設定/空狀態/摺疊/多 Sheet/小地圖縮放/復原自動儲存/快捷鍵一覽/自由主題＋對齊輔助線/主題連結/整圖配色主題/標籤篩選/快速輸入，另加大綱模式、Markdown/OPML 匯入、任務欄位（優先級/進度/起訖，節點徽章顯示）。

下一期（未做）：甘特檢視（任務欄位已備）、AI 生成/擴展、Pitch 演說模式、即時協作/雲端、手繪風格、Zones、插圖貼圖庫、Office 匯出、快捷鍵自訂錄製。

## 已知未驗證清單（重要）

本專案在 Linux 上開發，**App 層未經 Xcode 編譯**：21 個 Swift 檔通過 `swiftc -parse` 語法檢查、跨檔 API 已人工對齊，但型別檢查與執行行為未驗證。首次建置可能出現：
- Double/CGFloat 混算、SwiftUI API 簽名差異（onKeyPress、MagnifyGesture、@FocusedObject、openWindow in Commands）
- Tab 鍵焦點攔截、節點 tap/drag/雙擊手勢競合、⌘滾輪 monitor 範圍
- 多視窗時選單通知（匯出/搜尋/快速輸入）可能同時觸發多個視窗
- 儲存狀態 isDirty 為啟發式，實際落盤靠 DocumentGroup autosave
- 概要主題位置不隨分支自動跟隨；匯出圖不繪外框/概要/標籤文字
- 真實 XMind 檔案 roundtrip 尚未驗證（樣本為自行產生）

SWIFT_VERSION 設 5.0 以減少嚴格並發錯誤量；穩定後可升 6.0。

## 編譯錯誤回報方式

把 Xcode 的錯誤截圖或複製錯誤訊息（檔案＋行號＋訊息）傳回來即可，會逐一修正並回推。建議先修到能 Run，再用真實 .xmind 檔案測：開啟→編輯→存檔→用 XMind 開啟確認。
