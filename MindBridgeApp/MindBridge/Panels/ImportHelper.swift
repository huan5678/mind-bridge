import AppKit
import MindBridgeCore
import UniformTypeIdentifiers

/// 匯入: other mind-map, outline and text formats, opened as a new document.
@MainActor
enum ImportHelper {
    static let extensions = ["md", "markdown", "opml", "mm", "mmap", "docx", "txt"]

    static func importAsNewDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = "可匯入 Markdown、OPML、FreeMind、MindManager、Word 與純文字檔"
        panel.prompt = "匯入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var workbook = try read(url)
            // Files that bring no look of their own get the preferred one.
            workbook.sheets = workbook.sheets.map { $0.hasTheme ? $0 : Prefs.styled($0) }
            openNewDocument(workbook)
        } catch {
            let alert = NSAlert()
            alert.messageText = "無法匯入「\(url.lastPathComponent)」"
            alert.informativeText = "檔案可能已損毀，或內容不是支援的格式。\n\(error.localizedDescription)"
            alert.runModal()
        }
    }

    static func read(_ url: URL) throws -> Workbook {
        let data = try Data(contentsOf: url)
        switch url.pathExtension.lowercased() {
        case "docx": return try Importer.docx(data)
        case "mmap": return try Importer.mindManager(data)
        default: break
        }
        // UTF-8, UTF-16 with a mark, or whatever the system recognises.
        var converted: NSString?
        NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &converted,
                                usedLossyConversion: nil)
        guard let text = String(data: data, encoding: .utf8) ?? (converted as String?) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let title = url.deletingPathExtension().lastPathComponent
        switch url.pathExtension.lowercased() {
        case "opml": return try Importer.opml(text)
        case "mm": return try Importer.freeMind(text)
        case "txt": return try Importer.plainText(text, title: title)
        default: return Workbook(sheets: [Importer.markdown(text)])
        }
    }
}
