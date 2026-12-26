# MindBridgeCore

MindBridge 的核心：資料模型、檔案讀寫、版面計算、匯入匯出、樣式與任務排程。純 Swift、沒有第三方相依，不含任何畫面；UI 在同層的 `../MindBridgeApp`。

需求：macOS 13 以上、Swift 5.9 以上。檔案密碼用到 CryptoKit 與 CommonCrypto，因此只能在 Apple 平台編譯。

## 使用

```swift
import Foundation
import MindBridgeCore

func roundTrip(_ data: Data) throws -> Data {
    var workbook = try XMindParser().parse(data: data)          // 加密檔另傳 password:
    let sheet = workbook.sheets[0]
    let layout = LayoutEngine().layout(sheet: sheet, measurer: EstimatedMeasurer())
    print(layout.frames.count, Exporter.markdown(sheet: sheet))
    workbook.sheets[0] = sheet.applying(theme: Themes.all[0])
    return try XMindWriter().write(workbook)
}
```

`EstimatedMeasurer` 只粗估文字大小，供測試使用；app 以 CoreText 實作 `TopicMeasuring`。

## 結構

`Sources/MindBridgeCore/`：

| 用途 | 檔案 |
|---|---|
| 資料模型 | `Model`、`SheetSettings`、`Zones`、`TitleRuns`、`RichText`、`NoteHTML` |
| 檔案讀寫 | `XMindParser`（新版 JSON）、`XMindXMLParser`（舊版 XML）、`XMindWriter`、`FileEncryption`、`PackageThumbnail` |
| 底層格式 | `ZipArchive`、`JSONValue` |
| 版面與樣式 | `Layout`、`StyleResolver`、`Theme`、`MapStyle`、`MathML` |
| 匯入 | `Import`（Markdown、OPML）、`ImportFormats`（FreeMind、MindManager、Word、純文字） |
| 匯出 | `Export`（Markdown、純文字、OPML）、`OfficeExport`（Word、Excel、PowerPoint）、`TaskExport`（CSV、ICS） |
| 編輯與查詢 | `TopicMoves`、`TopicClipboard`、`Navigation`、`Search`、`Filter` |
| 任務與範本 | `TaskInfo`、`Templates` |

PNG、PDF 與 SVG 由 app 層依實際畫面輸出，不在核心。

## 設計要點

- **不認得的欄位原樣保留**：沒有建模的 JSON 欄位存在 `rawFields`，`resources/` 等其他封包項目存在 `extraEntries`，寫回時一併帶回。
- **寫回一律是新版 JSON 格式**：舊版 XML 只讀不寫。metadata 的版本欄位保留原值，`activeSheetId` 一定指向存在的圖面。
- **結構是分支屬性**：每個主題可帶自己的 `structureClass`，九種結構能在同一張圖混用。
- **版面是純函數**：輸入圖面與 `TopicMeasuring`，輸出每個主題的位置、連線、外框與專區。連線一律用 `Connector.pathElements` 畫，不要依 `ConnectorKind` 自行判斷。
- **檔案視為不可信**：損壞、巢狀過深或宣告 XML 實體的檔案會丟出錯誤，不會閃退；備註 HTML 只解讀已知的標籤與連結。

## 測試

```bash
cd MindBridgeCore
swift test
```

共 174 個測試。`XmindFilesTests` 需要本機安裝對應的軟體，沒有安裝時自動跳過。

`Samples/` 是自製的新舊格式測試檔，以 `python3 tools/make_samples.py` 重新產生。

## 已知限制

- ZIP 寫入不壓縮，檔案會比較大；可自行實作 `ArchiveWriting` 注入 `XMindWriter`。
- Markdown 匯出不含標記與樣式，OPML 不含結構、樣式與位置。
- 舊版 XML 格式，以及 FreeMind、MindManager 匯入，只用自製檔測過。
