import XCTest
@testable import MindBridgeCore

final class FileEncryptionTests: XCTestCase {
    private func workbook(_ password: String?) -> Workbook {
        var book = Workbook(sheets: [Sheet(title: "S", rootTopic: Topic(id: "r", title: "祕密計畫"))],
                            extraEntries: ["resources/p.png": Data("picture".utf8), "resources/empty.txt": Data(),
                                           "Thumbnails/thumbnail.png": Data("preview".utf8)])
        book.protection = password.map { FileProtection(password: $0, hint: "老地方") }
        return book
    }

    func testRoundTrip() throws {
        for password in ["a", "密碼 🔑 with spaces", String(repeating: "long", count: 50)] {
            let data = try XMindWriter().write(workbook(password))
            let read = try XMindParser().parse(data: data, password: password)
            XCTAssertEqual(read.sheets[0].rootTopic.title, "祕密計畫")
            XCTAssertEqual(read.extraEntries["resources/p.png"], Data("picture".utf8))
            XCTAssertEqual(read.extraEntries["resources/empty.txt"], Data())
            XCTAssertEqual(read.protection, FileProtection(password: password, hint: "老地方"))
        }
    }

    func testNothingReadableIsLeft() throws {
        let data = try XMindWriter().write(workbook("abc"))
        for secret in ["祕密計畫", "picture", "preview", "rootTopic"] { XCTAssertNil(data.range(of: Data(secret.utf8)), secret) }
        XCTAssertNil(XMindPackage.thumbnailData(fromPackageData: data))
        // Never the same twice.
        XCTAssertNotEqual(data, try XMindWriter().write(workbook("abc")))
    }

    func testPasswordIsAskedForAndChecked() throws {
        let data = try XMindWriter().write(workbook("abc"))
        XCTAssertThrowsError(try XMindParser().parse(data: data)) { XCTAssertEqual($0 as? XMindParseError, .encrypted(hint: "老地方")) }
        // One guess in 256 looks right by its first byte.
        for guess in ["", "ABC"] + (0..<1500).map(String.init) {
            XCTAssertThrowsError(try XMindParser().parse(data: data, password: guess), guess) { XCTAssertEqual($0 as? XMindParseError, .wrongPassword) }
        }
        let open = try XMindWriter().write(workbook(nil))
        XCTAssertNil(try XMindParser().parse(data: open, password: "not needed").protection)
    }

    /// Decrypted to the same by the code in Xmind, both the present way and XMind 8's.
    func testKnownAnswers() throws {
        XCTAssertEqual(try decrypt("CqRwzj7s7cKFgDYTd+3Akg==", salt: "AQIDBAUGBwg=", pkcs12: false), "[1]")
        XCTAssertEqual(try decrypt("cFAptlcMPoRdWb+xlGc07Q==", salt: "AQIDBAUGBwg=", pkcs12: true), "[1]")
    }

    private func decrypt(_ data: String, salt: String, pkcs12: Bool) throws -> String {
        let method = FileEncryption.Method(salt: Data(base64Encoded: salt)!, iv: Data(count: 16), isPKCS12: pkcs12)
        return String(decoding: try FileEncryption.decrypt(Data(base64Encoded: data)!, method, password: "open sesame 123"), as: UTF8.self)
    }
}
