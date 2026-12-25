import CoasterKit
import CryptoKit
import Foundation

public struct RelayKey: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public static let byteSize = 32

    public let data: Data
    public let topic: String
    let toCoaster: SymmetricKey
    let fromCoaster: SymmetricKey

    public init?(data: Data) {
        guard data.count == Self.byteSize else { return nil }
        self.data = Data(data)
        let secret = SymmetricKey(data: data)
        func derive(_ info: String, _ count: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, salt: Data("coaster-relay-v1".utf8), info: Data(info.utf8), outputByteCount: count)
        }
        topic = derive("topic", 16).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        toCoaster = derive("to-coaster", 32)
        fromCoaster = derive("from-coaster", 32)
    }

    public static func generate() -> RelayKey {
        RelayKey(data: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })!
    }

    public var description: String { "RelayKey(\(topic.prefix(6)))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["topic": topic]) }
}

struct RelayTopics: Equatable, Sendable {
    let root: String
    init(_ key: RelayKey) { root = "ck/\(key.topic)/" }

    var state: String { root + "s" }
    var log: String { root + "l" }
    func wanted(_ c: CoasterCharacteristic) -> String { root + "c/" + Self.hex(c.code) }
    func action(_ c: CoasterCharacteristic) -> String { root + "x/" + Self.hex(c.code) }
    var allWanted: String { root + "c/+" }
    var allActions: String { root + "x/+" }

    enum Kind: Equatable { case state, log, wanted(UInt8), action(UInt8) }

    func kind(of topic: String) -> Kind? {
        guard topic.hasPrefix(root) else { return nil }
        let rest = topic.dropFirst(root.count)
        if rest == "s" { return .state }
        if rest == "l" { return .log }
        guard rest.count == 4, let code = UInt8(rest.suffix(2), radix: 16), Self.hex(code) == rest.suffix(2) else { return nil }
        if rest.hasPrefix("c/") { return .wanted(code) }
        if rest.hasPrefix("x/") { return .action(code) }
        return nil
    }

    private static func hex(_ code: UInt8) -> String { String(format: "%02x", code) }
}
