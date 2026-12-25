import CryptoKit
import Foundation

public enum SealedBox {
    public static let version: UInt8 = 1
    public static let maxBytes = 600
    static let overhead = 1 + 12 + 16

    public enum Failure: Error, Equatable, Sendable {
        case tooLong
        case malformed
        case notAuthentic
    }

    public static func seal(_ text: Data, topic: String, with key: SymmetricKey) throws -> Data {
        try seal(text, topic: topic, with: key, nonce: AES.GCM.Nonce())
    }

    static func seal(_ text: Data, topic: String, with key: SymmetricKey, nonce: AES.GCM.Nonce) throws -> Data {
        guard text.count + overhead <= maxBytes else { throw Failure.tooLong }
        let box = try AES.GCM.seal(text, using: key, nonce: nonce, authenticating: Data(topic.utf8))
        return Data([version]) + Data(nonce) + box.ciphertext + box.tag
    }

    public static func open(_ sealed: Data, topic: String, with key: SymmetricKey) throws -> Data {
        let bytes = Data(sealed)
        guard (overhead...maxBytes).contains(bytes.count), bytes[0] == version else { throw Failure.malformed }
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: bytes[1..<13]),
                                            ciphertext: bytes[13..<(bytes.count - 16)], tag: bytes[(bytes.count - 16)...])
            return try AES.GCM.open(box, using: key, authenticating: Data(topic.utf8))
        } catch { throw Failure.notAuthentic }
    }
}
