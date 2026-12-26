import MindBridgeCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared as an imported type in Info.plist (see project.yml);
    /// the identifier is XMind's own.
    static var xmindWorkbook: UTType {
        UTType(importedAs: "org.xmind.workbook")
    }
}

extension Notification.Name {
    /// Text being edited in place goes into the document now. Delivered at
    /// once, on the main thread.
    static let mindBridgeCommitEditing = Notification.Name("mindBridgeCommitEditing")
    /// Keys go to the map or outline again, after a field elsewhere.
    static let mindBridgeFocusMap = Notification.Name("mindBridgeFocusMap")
}

/// A .xmind file. Reading and writing go through MindBridgeCore, which
/// keeps fields it does not know.
///
/// A reference document, because undo belongs to DocumentState alone: a
/// `FileDocument` value registers an undo step of its own for every
/// change written back to it, on top of ours, and that empties the redo
/// stack.
final class MindBridgeDocument: ReferenceFileDocument {
    static var readableContentTypes: [UTType] { [.xmindWorkbook] }

    /// What was read or created. The window edits a copy in its state.
    let original: Workbook

    // Saving asks for a snapshot on a background thread while the main
    // thread waits for it, so the state hands every change over as it
    // happens; asking the main thread then would never return.
    private let lock = NSLock()
    private var latest: Workbook
    private var thumbnail: Data?

    /// New untitled document, with the contents queued for it if any.
    init() {
        original = Self.consumeQueuedTemplate() ?? Self.newWorkbook()
        latest = original
    }

    func update(_ workbook: Workbook) { lock.withLock { latest = workbook } }
    func update(thumbnail data: Data?) { lock.withLock { thumbnail = data ?? thumbnail } }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        original = try XMindParser().parse(data: data)
        latest = original
    }

    func snapshot(contentType: UTType) throws -> Workbook {
        lock.withLock {
            var workbook = latest
            if let thumbnail { workbook.extraEntries["Thumbnails/thumbnail.png"] = thumbnail }
            return workbook
        }
    }

    func fileWrapper(snapshot: Workbook, configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: try XMindWriter().write(snapshot))
    }

    // MARK: Contents for the next new document

    /// SwiftUI has no way to create an untitled document with contents,
    /// so they are queued and picked up by `init()`. The time guards
    /// against a leftover turning up in a later, plain File > New.
    private static var queuedTemplate: (workbook: Workbook, queuedAt: Date)?

    static func queueTemplateForNextNewDocument(_ workbook: Workbook) {
        queuedTemplate = (workbook, Date())
    }

    private static func consumeQueuedTemplate() -> Workbook? {
        defer { queuedTemplate = nil }
        guard let queued = queuedTemplate, Date().timeIntervalSince(queued.queuedAt) < 5 else { return nil }
        return queued.workbook
    }

    static func newWorkbook() -> Workbook {
        let root = Topic(title: "中心主題")
        let sheet = Prefs.styled(Sheet(title: "圖面 1", rootTopic: root))
        return Workbook(sheets: [sheet], activeSheetId: sheet.id, sourceFormat: .newDocument)
    }
}
