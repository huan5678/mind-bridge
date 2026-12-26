import CommonCrypto
import CryptoKit
import Foundation
import Security

/// The password a workbook is saved with.
public struct FileProtection: Equatable, Sendable {
    public var password: String
    /// Stored where everyone can read it.
    public var hint: String

    public init(password: String, hint: String = "") {
        self.password = password
        self.hint = hint
    }
}

/// Password protection the way Xmind does it: every entry but the
/// manifest is AES-CBC encrypted with a key of its own, derived from the
/// password; the manifest says how.
///
/// The key derivation is as strong as Xmind's (1024 rounds) and no
/// stronger, so that files open in both.
enum FileEncryption {
    struct Method: Equatable {
        var salt: Data
        var iv: Data
        var iterations = 1024
        var keyBits = 128
        /// XMind 8 derives keys the way PKCS #12 files do.
        var isPKCS12 = false
    }

    /// Readable without the password, in Xmind too.
    private static let open: Set<String> = ["manifest.json", "mimetype", "META-INF/manifest.xml"]

    // MARK: Whole packages

    /// Decrypts the package if it is encrypted.
    static func unlock(_ entries: [ZipEntry], password: String?) throws -> (entries: [ZipEntry], protection: FileProtection?) {
        let (methods, hint) = methods(in: entries)
        guard !methods.isEmpty else { return (entries, nil) }
        guard let password else { throw XMindParseError.encrypted(hint: hint) }
        // The map first: it tells whether the password is right.
        for entry in entries where ["content.json", "content.xml"].contains(entry.name) {
            guard let method = methods[entry.name] else { continue }
            // Wrong keys give noise, which is hardly ever text.
            guard let clear = try? decrypt(entry.data, method, password: password), let text = String(data: clear, encoding: .utf8),
                  text.unicodeScalars.first(where: { !" \r\n\t\u{FEFF}".unicodeScalars.contains($0) }) == (entry.name.hasSuffix("json") ? "[" : "<")
            else { throw XMindParseError.wrongPassword }
        }
        let clear = try entries.map { entry in
            guard let method = methods[entry.name] else { return entry }
            return ZipEntry(name: entry.name, data: try decrypt(entry.data, method, password: password))
        }
        return (clear, FileProtection(password: password, hint: hint))
    }

    /// Encrypts a package as the writer makes it. The preview picture is
    /// left out, since it shows what is in the map.
    static func lock(_ entries: [ZipEntry], with protection: FileProtection) throws -> [ZipEntry] {
        var files: [String: JSONValue] = [:]
        var result = try entries.filter { $0.name != "manifest.json" && $0.name != XMindPackage.thumbnailEntryName }.map { entry in
            guard !open.contains(entry.name) else { files[entry.name] = .object([:]); return entry }
            let method = Method(salt: try random(8), iv: try random(16))
            files[entry.name] = .object(["encryption-data": .object([
                "size": .number(Double(method.keyBits)), "iteration-count": .number(Double(method.iterations)),
                // Xmind has the two names the wrong way round.
                "algorithm-name": .string("AES/CBC/PKCS5Padding"), "key-derivation-name": .string("PBKDF2WithHmacSHA512"),
                "salt": .string(method.salt.base64EncodedString()), "iv": .string(method.iv.base64EncodedString()),
            ])])
            return ZipEntry(name: entry.name, data: try crypt(entry.data, method, password: protection.password, CCOperation(kCCEncrypt)))
        }
        var manifest: [String: JSONValue] = ["file-entries": .object(files)]
        if !protection.hint.isEmpty { manifest["password-hint"] = .string(protection.hint) }
        result.append(ZipEntry(name: "manifest.json", data: JSONCodec.serialize(.object(manifest))))
        return result
    }

    private static func methods(in entries: [ZipEntry]) -> ([String: Method], hint: String) {
        var result: [String: Method] = [:], hint = ""
        func add(_ name: String, _ derivation: String?, size: String?, iterations: String?, salt: String?, iv: String?) {
            result[name] = Method(salt: salt.flatMap { Data(base64Encoded: $0) } ?? Data(),
                                  iv: iv.flatMap { Data(base64Encoded: $0) } ?? Data(count: kCCBlockSizeAES128),
                                  iterations: iterations.flatMap(Int.init) ?? 0, keyBits: size.flatMap(Int.init) ?? 128,
                                  isPKCS12: derivation == "PKCS12")
        }
        if let data = entries.first(where: { $0.name == "manifest.json" })?.data, let manifest = try? JSONCodec.parse(data) {
            hint = manifest["password-hint"]?.stringValue ?? ""
            for (name, file) in manifest["file-entries"]?.objectValue ?? [:] {
                guard let how = file["encryption-data"], how.objectValue?.isEmpty == false else { continue }
                func number(_ key: String) -> String? { how[key]?.numberValue.map { String(Int(min(max($0, 0), 1e9))) } ?? how[key]?.stringValue }
                add(name, how["key-derivation-name"]?.stringValue, size: number("size"), iterations: number("iteration-count"),
                    salt: how["salt"]?.stringValue, iv: how["iv"]?.stringValue)
            }
        } else if let data = entries.first(where: { $0.name == "META-INF/manifest.xml" })?.data, let manifest = try? XMLTreeParser.parse(data) {
            hint = manifest.attributes["password-hint"] ?? ""
            for file in manifest.children(named: "file-entry") {
                guard let name = file.attributes["full-path"], let how = file.children(named: "encryption-data").first else { continue }
                let key = how.children(named: "key-derivation").first?.attributes ?? [:]
                add(name, key["key-derivation-name"], size: key["size"], iterations: key["iteration-count"], salt: key["salt"], iv: key["iv"])
            }
        }
        return (result, hint)
    }

    // MARK: One entry

    static func decrypt(_ data: Data, _ method: Method, password: String) throws -> Data {
        try crypt(data, method, password: password, CCOperation(kCCDecrypt))
    }

    private static func crypt(_ data: Data, _ method: Method, password: String, _ operation: CCOperation) throws -> Data {
        // Numbers come from the file; a million rounds are a second's work.
        guard [128, 192, 256].contains(method.keyBits), (1...1_000_000).contains(method.iterations),
              method.iv.count == kCCBlockSizeAES128 else { throw XMindParseError.malformedContent("encryption-data") }
        let key = try method.isPKCS12 ? pkcs12Key(password, method) : pbkdf2Key(password, method)
        var output = Data(count: data.count + kCCBlockSizeAES128), length = 0
        let capacity = output.count
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                method.iv.withUnsafeBytes { iv in
                    CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, iv.baseAddress,
                            input.baseAddress, input.count, out.baseAddress, capacity, &length)
                }
            }
        }
        guard status == kCCSuccess else { throw XMindParseError.wrongPassword }
        return output.prefix(length)
    }

    private static func pbkdf2Key(_ password: String, _ method: Method) throws -> [UInt8] {
        var key = [UInt8](repeating: 0, count: method.keyBits / 8)
        let secret = Array(password.utf8).map(CChar.init(bitPattern:)), salt = [UInt8](method.salt)
        guard CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, salt, salt.count,
                                   CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(method.iterations), &key, key.count) == kCCSuccess
        else { throw CocoaError(.fileReadUnknown) }
        return key
    }

    /// RFC 7292, appendix B, with MD5. One round of it is 128 bits, all XMind 8 uses.
    private static func pkcs12Key(_ password: String, _ method: Method) throws -> [UInt8] {
        guard method.keyBits == 128 else { throw XMindParseError.malformedContent("encryption-data") }
        func filled(_ bytes: [UInt8]) -> [UInt8] {
            bytes.isEmpty ? [] : (0..<(bytes.count + 63) / 64 * 64).map { bytes[$0 % bytes.count] }
        }
        let secret = (Array(password.utf16) + [0]).flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] }
        var hash = [UInt8](repeating: 1, count: 64) + filled([UInt8](method.salt)) + filled(secret)
        for _ in 0..<method.iterations { hash = Array(Insecure.MD5.hash(data: hash)) }
        return hash
    }

    private static func random(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
        return Data(bytes)
    }
}
