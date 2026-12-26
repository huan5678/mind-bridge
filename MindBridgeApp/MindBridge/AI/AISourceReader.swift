// AISourceReader.swift — text out of a dropped or picked file for
// AIGenerateView: plain text / Markdown, PDF (PDFKit) and photos or scans
// (Vision OCR, Traditional Chinese + English). Everything stays on the Mac.

import AppKit
import PDFKit
import UniformTypeIdentifiers
import Vision

struct AISourceError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum AISourceReader {

    static let contentTypes: [UTType] =
        [.plainText, UTType(filenameExtension: "md") ?? .text, .pdf, .image]

    /// Reads off the main actor; throws `AISourceError` with a message for
    /// the user, or `CancellationError`.
    static func text(of url: URL) async throws -> String {
        let work = Task.detached(priority: .userInitiated) { () throws -> String in
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }

            let type = UTType(filenameExtension: url.pathExtension) ?? .data
            let text: String
            if type.conforms(to: .pdf) {
                text = try pdfText(url)
            } else if type.conforms(to: .image) {
                text = try recognizeText(VNImageRequestHandler(url: url))
            } else if type.conforms(to: .text) {
                text = try plainText(url)
            } else {
                throw AISourceError("不支援這種檔案。請使用文字、Markdown、PDF 或圖片。")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw AISourceError("「\(url.lastPathComponent)」裡沒有找到文字。")
            }
            return trimmed
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func plainText(_ url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url) else {
            throw AISourceError("無法讀取「\(url.lastPathComponent)」。")
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        // Older Taiwanese text files are often Big5; let Foundation detect it.
        var converted: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: [:],
                                               convertedString: &converted,
                                               usedLossyConversion: nil)
        guard encoding != 0, let converted else {
            throw AISourceError("無法辨識「\(url.lastPathComponent)」的文字編碼，請另存成 UTF-8 再試。")
        }
        return converted as String
    }

    private static func pdfText(_ url: URL) throws -> String {
        guard let document = PDFDocument(url: url) else {
            throw AISourceError("無法開啟「\(url.lastPathComponent)」，檔案可能已損毀。")
        }
        guard !document.isLocked else {
            throw AISourceError("「\(url.lastPathComponent)」有密碼保護，請先解除再試。")
        }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // A page without a text layer is a scan.
            pages.append(text.isEmpty ? try scannedText(page) : text)
        }
        return replacingRadicals(in: pages.joined(separator: "\n"))
    }

    /// Text copied out of Chinese PDFs often contains look-alike radicals
    /// (⽉ U+2F49 for 月). Map only those blocks: normalising everything would
    /// also turn full-width punctuation into half-width.
    private static func replacingRadicals(in text: String) -> String {
        String(text.map { character -> Character in
            guard let scalar = character.unicodeScalars.first,
                  (0x2E80...0x2FDF).contains(scalar.value)
                    || (0xF900...0xFAFF).contains(scalar.value) else { return character }
            return String(character).precomposedStringWithCompatibilityMapping.first ?? character
        })
    }

    private static func scannedText(_ page: PDFPage) throws -> String {
        let bounds = page.bounds(for: .mediaBox)
        let scale = 2400 / max(bounds.width, bounds.height, 1)
        let image = page.thumbnail(of: CGSize(width: bounds.width * scale,
                                              height: bounds.height * scale), for: .mediaBox)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return ""
        }
        return try recognizeText(VNImageRequestHandler(cgImage: cgImage))
    }

    private static func recognizeText(_ handler: VNImageRequestHandler) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        do {
            try handler.perform([request])
        } catch {
            throw AISourceError("無法辨識這張圖片的文字，請換一張較清楚的圖片。")
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
