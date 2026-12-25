// ImportHelper.swift — Markdown / OPML 匯入（NSOpenPanel + 核心 Importer）
//
// 匯入結果一律經 state.mutate 寫回（undo 一步），不直接改 workbook：
// - Markdown -> 一張新 Sheet，附加到文件尾端並切換過去
// - OPML -> Workbook，將其 Sheet 全部附加（不覆蓋現有內容）並切換到第一張
// 亦提供 importFile(at:into:) 供拖放使用。
//
// TODO-VERIFY（核心擴充中，以下為假設 API，皆不 throws）：
// - Importer.markdown(_ text: String) -> Sheet
// - Importer.opml(_ data: Data) -> Workbook

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import MindBridgeCore

enum ImportHelper {

    // MARK: - 面板入口

    /// 同時接受 Markdown 與 OPML，依副檔名分派（選單「匯入…」用）。
    @MainActor
    static func importMarkdownOrOPML(into state: DocumentState) {
        guard let url = pickFile(extensions: ["md", "markdown", "txt", "opml", "xml"],
                                 message: "選擇要匯入的 Markdown 或 OPML 檔案") else { return }
        importFile(at: url, into: state)
    }

    @MainActor
    static func importMarkdown(into state: DocumentState) {
        guard let url = pickFile(extensions: ["md", "markdown", "txt"],
                                 message: "選擇要匯入的 Markdown 檔案") else { return }
        importFile(at: url, into: state)
    }

    @MainActor
    static func importOPML(into state: DocumentState) {
        guard let url = pickFile(extensions: ["opml", "xml"],
                                 message: "選擇要匯入的 OPML 檔案") else { return }
        importFile(at: url, into: state)
    }

    // MARK: - 檔案匯入（拖放共用）

    /// 回傳是否成功匯入；不支援的副檔名回傳 false（不跳警告，供拖放判斷）。
    @discardableResult
    @MainActor
    static func importFile(at url: URL, into state: DocumentState) -> Bool {
        switch url.pathExtension.lowercased() {
        case "md", "markdown", "txt":
            return importMarkdownFile(at: url, into: state)
        case "opml", "xml":
            return importOPMLFile(at: url, into: state)
        default:
            return false
        }
    }

    @MainActor
    private static func importMarkdownFile(at url: URL, into state: DocumentState) -> Bool {
        guard let text = readText(at: url) else {
            showError("無法讀取「\(url.lastPathComponent)」，請確認檔案編碼為 UTF-8。")
            return false
        }
        var sheet = Importer.markdown(text)
        if sheet.title.isEmpty {
            sheet.title = url.deletingPathExtension().lastPathComponent
        }
        let rootId = sheet.rootTopic.id
        state.mutate("匯入 Markdown") { workbook in
            workbook.sheets.append(sheet)
        }
        state.activeSheetIndex = state.workbook.sheets.count - 1
        state.select(topicId: rootId)
        return true
    }

    @MainActor
    private static func importOPMLFile(at url: URL, into state: DocumentState) -> Bool {
        guard let data = try? Data(contentsOf: url) else {
            showError("無法讀取「\(url.lastPathComponent)」。")
            return false
        }
        guard let imported = try? Importer.opml(data) else {
            showError("「\(url.lastPathComponent)」不是有效的 OPML 檔案。")
            return false
        }
        guard !imported.sheets.isEmpty else {
            showError("「\(url.lastPathComponent)」裡沒有可匯入的大綱。")
            return false
        }
        let firstImportedIndex = state.workbook.sheets.count
        let firstRootId = imported.sheets[0].rootTopic.id
        state.mutate("匯入 OPML") { workbook in
            workbook.sheets.append(contentsOf: imported.sheets)
        }
        state.activeSheetIndex = firstImportedIndex
        state.select(topicId: firstRootId)
        return true
    }

    // MARK: - 輔助

    @MainActor
    private static func pickFile(extensions: [String], message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = message
        panel.prompt = "匯入"
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private static func readText(at url: URL) -> String? {
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        if let text = try? String(contentsOf: url, encoding: .utf16) { return text }
        return nil
    }

    @MainActor
    private static func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "匯入失敗"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
