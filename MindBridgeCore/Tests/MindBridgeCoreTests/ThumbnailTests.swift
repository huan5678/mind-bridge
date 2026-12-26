import XCTest
@testable import MindBridgeCore

final class ThumbnailTests: XCTestCase {

    private func makeWorkbook(thumbnail: Data?) -> Workbook {
        let root = Topic(title: "中心主題")
        let sheet = Sheet(title: "Sheet 1", rootTopic: root)
        var extra: [String: Data] = [:]
        if let thumbnail {
            extra[XMindPackage.thumbnailEntryName] = thumbnail
        }
        return Workbook(sheets: [sheet], activeSheetId: sheet.id,
                        extraEntries: extra, sourceFormat: .newDocument)
    }

    func testThumbnailRoundTrip() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4, 5])
        let package = try XMindWriter().write(makeWorkbook(thumbnail: png))
        XCTAssertEqual(XMindPackage.thumbnailData(fromPackageData: package), png)
    }

    func testThumbnailFromSample() throws {
        // The generated samples carry a thumbnail entry (possibly the
        // writer's placeholder); extraction must not crash either way.
        let data = try Fixtures.sampleData("sample-modern.xmind")
        let thumbnail = XMindPackage.thumbnailData(fromPackageData: data)
        XCTAssertNotNil(thumbnail)
        XCTAssertFalse(thumbnail?.isEmpty ?? true)
    }

    func testThumbnailMissingEntry() throws {
        let package = try PureSwiftZip().writeEntries([
            ZipEntry(name: "content.json", data: Data("[]".utf8)),
        ])
        XCTAssertNil(XMindPackage.thumbnailData(fromPackageData: package))
    }

    func testThumbnailCorruptData() {
        XCTAssertNil(XMindPackage.thumbnailData(fromPackageData: Data()))
        XCTAssertNil(XMindPackage.thumbnailData(
            fromPackageData: Data("not a zip at all".utf8)))
    }

    func testReadEntrySelective() throws {
        let zip = PureSwiftZip()
        let package = try zip.writeEntries([
            ZipEntry(name: "a.txt", data: Data("alpha".utf8)),
            ZipEntry(name: "b.txt", data: Data("beta".utf8)),
        ])
        XCTAssertEqual(try zip.readEntry(named: "b.txt", from: package),
                       Data("beta".utf8))
        XCTAssertNil(try zip.readEntry(named: "missing.txt", from: package))
        XCTAssertThrowsError(try zip.readEntry(named: "a.txt",
                                               from: Data("nope".utf8)))
    }

    func testReadEntryIgnoresCorruptSibling() throws {
        // Corrupt the stored payload of the first entry; reading the
        // second entry must still succeed (selective inflation), while
        // reading everything fails CRC validation.
        let zip = PureSwiftZip()
        var bytes = [UInt8](try zip.writeEntries([
            ZipEntry(name: "bad.bin", data: Data(repeating: 0x41, count: 64)),
            ZipEntry(name: "good.bin", data: Data("good".utf8)),
        ]))
        // First entry's payload starts after its 30-byte local header
        // plus the 7-byte name.
        bytes[30 + 7] ^= 0xFF
        let package = Data(bytes)
        XCTAssertEqual(try zip.readEntry(named: "good.bin", from: package),
                       Data("good".utf8))
        XCTAssertThrowsError(try zip.readEntries(from: package))
    }
}
