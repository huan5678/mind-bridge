import Foundation

/// Lightweight access to an .xmind package's preview image, for the
/// home screen's recent-file cards. Only the thumbnail entry is
/// inflated; the rest of the package is never decompressed, and any
/// failure (not a zip, no thumbnail, corrupt entry) yields nil so the
/// UI can fall back to a placeholder icon.
public enum XMindPackage {
    /// Where XMind (and MindBridge's writer) store the preview PNG.
    public static let thumbnailEntryName = "Thumbnails/thumbnail.png"

    public static func thumbnailData(fromPackageData data: Data,
                                     archiveReader: any ArchiveReading = PureSwiftZip()) -> Data? {
        (try? archiveReader.readEntry(named: thumbnailEntryName, from: data)) ?? nil
    }
}
