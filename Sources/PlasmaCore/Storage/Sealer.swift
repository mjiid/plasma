import CommonCrypto
import Foundation

/// Turns what's saved into what's written to disk, and back.
public protocol Sealer: Sendable {
    func seal(_ data: Data) -> Data?
    /// nil if `data` was sealed with another key or was changed.
    func open(_ data: Data) -> Data?
}

extension Sealer {
    /// Text as saved in history.json and each log line: `PLS1:` and base64.
    /// nil if sealing failed: callers then write nothing rather than plain text.
    public func seal(text: String) -> String? {
        seal(Data(text.utf8)).map { "PLS1:" + $0.base64EncodedString() }
    }

    /// Text without `PLS1:` (from before encryption) comes back as is.
    public func open(text: String) -> String? {
        guard text.hasPrefix("PLS1:") else { return text }
        guard let blob = Data(base64Encoded: String(text.dropFirst(5))), let plain = open(blob) else { return nil }
        return String(decoding: plain, as: UTF8.self)
    }

    /// A file (image or formatting) as written: "PLS1" and the sealed bytes.
    public func sealFile(_ data: Data) -> Data? {
        seal(data).map { Data("PLS1".utf8) + $0 }
    }

    /// A file as written; one from before encryption comes back as is.
    public func openFile(_ data: Data) -> Data? {
        data.starts(with: Data("PLS1".utf8)) ? open(data.dropFirst(4)) : data
    }
}

/// No encryption: for tests.
public struct PlainSealer: Sealer {
    public init() {}
    public func seal(_ data: Data) -> Data? { data }
    public func open(_ data: Data) -> Data? { data }
}

/// AES-256-CBC, then HMAC-SHA256 over IV and ciphertext (encrypt-then-MAC), with two keys
/// derived from one 32-byte master key. Format: IV (16) | ciphertext | MAC (32).
public struct AESSealer: Sealer {
    private let encKey: [UInt8]
    private let macKey: [UInt8]

    public init(masterKey: [UInt8]) {
        precondition(masterKey.count == 32)
        encKey = AESSealer.hmac(masterKey, Array("plasma enc".utf8))
        macKey = AESSealer.hmac(masterKey, Array("plasma mac".utf8))
    }

    /// A key made from a passphrase: for tests and scratch builds (PLASMA_TEST_KEY).
    public init(passphrase: String) {
        var k = [UInt8](repeating: 0, count: 32)
        let p = Array(passphrase.utf8)
        CC_SHA256(p, CC_LONG(p.count), &k)
        self.init(masterKey: k)
    }

    public func seal(_ data: Data) -> Data? {
        var iv = [UInt8](repeating: 0, count: 16)
        guard CCRandomGenerateBytes(&iv, 16) == kCCSuccess else { return nil }
        let plain = [UInt8](data)
        var cipher = [UInt8](repeating: 0, count: plain.count + 16)
        var n = 0
        let st = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                         encKey, 32, iv, plain, plain.count, &cipher, cipher.count, &n)
        guard st == kCCSuccess else { return nil }
        let body = iv + cipher[..<n]
        return Data(body + AESSealer.hmac(macKey, body))
    }

    public func open(_ data: Data) -> Data? {
        let p = [UInt8](data)
        guard p.count >= 16 + 16 + 32 else { return nil }
        let body = Array(p[..<(p.count - 32)])
        let mac = AESSealer.hmac(macKey, body)
        guard timingsafe_bcmp(mac, Array(p[(p.count - 32)...]), 32) == 0 else { return nil }
        var plain = [UInt8](repeating: 0, count: p.count)
        var n = 0
        let st = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                         encKey, 32, Array(body[..<16]), Array(body[16...]), body.count - 16, &plain, plain.count, &n)
        return st == kCCSuccess ? Data(plain[..<n]) : nil
    }

    static func hmac(_ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), key, key.count, data, data.count, &out)
        return out
    }
}
