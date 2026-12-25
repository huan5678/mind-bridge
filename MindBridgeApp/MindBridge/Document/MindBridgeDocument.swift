import SwiftUI
import UniformTypeIdentifiers
import MindBridgeCore

extension UTType {
    /// Declared as an imported type in Info.plist (see project.yml);
    /// the identifier is XMind's own.
    static var xmindWorkbook: UTType {
        UTType(importedAs: "org.xmind.workbook")
    }
}

/// FileDocument wrapper around the core Workbook model. Reading and
/// writing go through MindBridgeCore's parser/writer, which preserve
/// unknown XMind fields for lossless round-trips.
struct MindBridgeDocument: FileDocument {
    var workbook: Workbook

    /// PNG snapshot of the canvas, injected by DocumentState/ContentView
    /// before saving and written into the package as
    /// Thumbnails/thumbnail.png (where XMind expects it).
    var thumbnailData: Data?

    static var readableContentTypes: [UTType] { [.xmindWorkbook] }
    static var writableContentTypes: [UTType] { [.xmindWorkbook] }

    init(workbook: Workbook = MindBridgeDocument.newWorkbook()) {
        self.workbook = workbook
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        workbook = try XMindParser().parse(data: data)
        thumbnailData = workbook.extraEntries["Thumbnails/thumbnail.png"]
    }

    func snapshot(contentType: UTType) throws -> Workbook {
        workbook
    }

    func fileWrapper(snapshot: Workbook, configuration: WriteConfiguration) throws -> FileWrapper {
        var toWrite = snapshot
        if let thumbnailData {
            toWrite.extraEntries["Thumbnails/thumbnail.png"] = thumbnailData
        }
        let data = try XMindWriter().write(toWrite)
        return FileWrapper(regularFileWithContents: data)
    }

    static func newWorkbook() -> Workbook {
        let root = Topic(title: "中心主題")
        let sheet = Sheet(title: "Sheet 1", rootTopic: root)
        return Workbook(sheets: [sheet], activeSheetId: sheet.id,
                        sourceFormat: .newDocument)
    }
}
