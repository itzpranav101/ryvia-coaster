import CoasterKit
import CryptoKit
import XCTest
@testable import CoasterRemote

final class RelayVectorTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Key: Decodable { var key, topic, kc, ks: String }
        struct Message: Decodable {
            var name: String, key: Int, direction: String, topic: String, sealed: String, opens: Bool, verdict: String
            var nonce: String?, counter: UInt64?, notAfter: UInt32?, body: String?, plaintext: String?, sealedForTopic: String?, aad: String?
        }
        var clock: TimeInterval, keys: [Key], messages: [Message]
    }

    private func vectors() throws -> Vectors {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        url.append(path: "coaster-hw-revE/firmware/test/host/relay_vectors.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testKeys() throws {
        let v = try vectors()
        XCTAssertGreaterThanOrEqual(v.keys.count, 2)
        for k in v.keys {
            let key = try XCTUnwrap(RelayKey(data: Data(hex: k.key)))
            XCTAssertEqual(key.topic, k.topic)
            XCTAssertEqual(key.toCoaster.withUnsafeBytes { Data($0) }.hex, k.kc)
            XCTAssertEqual(key.fromCoaster.withUnsafeBytes { Data($0) }.hex, k.ks)
        }
    }

    func testMessagesToTheCoaster() throws {
        let v = try vectors(), list = v.messages.filter { $0.direction == "toCoaster" }
        XCTAssertGreaterThan(list.count, 40)
        for m in list {
            let key = try XCTUnwrap(RelayKey(data: Data(hex: v.keys[m.key].key)))
            var gate = CommandGate(key: key)
            let result = gate.take(RelayMessage(topic: m.topic, payload: Data(hex: m.sealed)), unixNow: v.clock)
            let opened = try? SealedBox.open(Data(hex: m.sealed), topic: m.topic, with: key.toCoaster)
            XCTAssertEqual(opened != nil, m.opens, m.name)
            switch (m.verdict, result) {
            case ("accept", .success(let (c, bytes))):
                XCTAssertEqual(bytes.hex, m.body, m.name)
                XCTAssertTrue(m.topic.hasSuffix(String(format: "%02x", c.code)), m.name)
                XCTAssertEqual(gate.lastCounters[c.code], m.counter, m.name)
            case ("expired", .failure(.expired)), ("refused", .failure(.notAllowed)), ("refused", .failure(.wrongLength)),
                 ("tampered", .failure(.notAuthentic)), ("wrongTopic", .failure(.notAuthentic)), ("malformed", .failure(.malformed)):
                XCTAssertTrue(gate.lastCounters.isEmpty, m.name)
            default: XCTFail("\(m.name): expected \(m.verdict), got \(result)")
            }
        }
    }

    func testSealing() throws {
        let v = try vectors()
        var count = 0
        for m in v.messages where m.opens && m.sealedForTopic == nil {
            guard let nonce = m.nonce, let text = m.plaintext else { continue }
            let key = try XCTUnwrap(RelayKey(data: Data(hex: v.keys[m.key].key)))
            let sealed = try SealedBox.seal(Data(hex: text), topic: m.topic, with: m.direction == "toCoaster" ? key.toCoaster : key.fromCoaster,
                                            nonce: AES.GCM.Nonce(data: Data(hex: nonce)))
            XCTAssertEqual(sealed.hex, m.sealed, m.name)
            if m.direction == "toCoaster", let counter = m.counter, let body = m.body {
                XCTAssertEqual(RelayCommand(counter: counter, notAfter: m.notAfter ?? 0, bytes: Data(hex: body)).encoded().hex, text, m.name)
            }
            count += 1
        }
        XCTAssertGreaterThan(count, 40)
    }

    func testMessagesFromTheCoaster() throws {
        let v = try vectors(), list = v.messages.filter { $0.direction == "fromCoaster" }
        XCTAssertGreaterThan(list.count, 5)
        for m in list {
            let key = try XCTUnwrap(RelayKey(data: Data(hex: v.keys[m.key].key)))
            let text = try? SealedBox.open(Data(hex: m.sealed), topic: m.topic, with: key.fromCoaster)
            XCTAssertEqual(text != nil, m.opens, m.name)
            guard let text else { continue }
            if m.topic.hasSuffix("/s") {
                let state = RelayState(data: text)
                XCTAssertEqual(state != nil, m.verdict == "accept", m.name)
                guard let state else { continue }
                XCTAssertEqual(state.counter, m.counter, m.name)
                XCTAssertEqual(state.isDated, m.name != "state while the clock is not set", m.name)
                for (code, bytes) in state.blocks {
                    guard let c = CoasterCharacteristic(code: code) else { continue }
                    switch c {
                    case .settings: XCTAssertNoThrow(try CoasterSettings(data: bytes), m.name)
                    case .status: XCTAssertNoThrow(try CoasterStatus(data: bytes), m.name)
                    case .timer: XCTAssertNoThrow(try CoasterTimer(data: bytes), m.name)
                    case .presence: XCTAssertNoThrow(try CoasterPresence(data: bytes), m.name)
                    case .lightPlan: XCTAssertNoThrow(try LightPlan(data: bytes), m.name)
                    case .alarms: XCTAssertNoThrow(try CoasterAlarm.list(data: bytes), m.name)
                    case .lightNow: XCTAssertNoThrow(try LightNow(data: bytes), m.name)
                    case .identity: XCTAssertNotNil(String(data: bytes, encoding: .utf8), m.name)
                    default: XCTFail("\(m.name): a block for \(c)")
                    }
                }
                XCTAssertEqual(RelayState(data: state.encoded()), state, m.name)
            } else {
                let log = RelayLog(data: text)
                XCTAssertEqual(log != nil, m.verdict == "accept", m.name)
                guard let log else { continue }
                XCTAssertEqual(log.encoded().hex, text.hex, m.name)
                XCTAssertTrue(log.entries.allSatisfy { (try? NumberedLogEntry(data: $0)) != nil }, m.name)
            }
        }
    }

    func testStateBlocksOfTheFullVector() throws {
        let v = try vectors()
        let m = try XCTUnwrap(v.messages.first { $0.name == "state with all blocks" })
        let state = try XCTUnwrap(RelayState(data: Data(hex: try XCTUnwrap(m.plaintext))))
        XCTAssertEqual(Set(state.blocks.keys), [0x01, 0x02, 0x0A, 0x0B, 0x0C, 0x0F, 0x10, 0x11])
    }


    func testEveryChangeIsNoticed() throws {
        let key = RelayKey.generate(), topic = RelayTopics(key).state
        let sealed = try SealedBox.seal(Data("hello".utf8), topic: topic, with: key.fromCoaster)
        XCTAssertEqual(try SealedBox.open(sealed, topic: topic, with: key.fromCoaster), Data("hello".utf8))
        for i in 0..<(sealed.count * 8) {
            var bad = sealed
            bad[i / 8] ^= 1 << (i % 8)
            XCTAssertThrowsError(try SealedBox.open(bad, topic: topic, with: key.fromCoaster))
        }
        XCTAssertThrowsError(try SealedBox.open(sealed, topic: topic + "x", with: key.fromCoaster))
        XCTAssertThrowsError(try SealedBox.open(sealed, topic: topic, with: key.toCoaster))
        XCTAssertNotEqual(sealed, try SealedBox.seal(Data("hello".utf8), topic: topic, with: key.fromCoaster), "a nonce was used twice")
        XCTAssertNoThrow(try SealedBox.seal(Data(count: 571), topic: topic, with: key.fromCoaster))
        XCTAssertThrowsError(try SealedBox.seal(Data(count: 572), topic: topic, with: key.fromCoaster))
    }

    func testKeysDoNotShowThemselves() throws {
        XCTAssertNil(RelayKey(data: Data(count: 31)))
        XCTAssertNil(RelayKey(data: Data(count: 33)))
        let key = RelayKey.generate()
        XCTAssertNotEqual(key, RelayKey.generate())
        var dumped = ""
        dump(key, to: &dumped)
        for text in ["\(key)", String(reflecting: key), dumped, "\(["k": key])"] {
            XCTAssertFalse(text.contains(key.data.hex) || text.contains(key.data.base64EncodedString()) || text.contains("32 bytes"), text)
        }
        XCTAssertEqual(RelayKey(data: key.data), key)
        XCTAssertEqual(RelayKey(data: (Data([1, 2, 3]) + key.data).dropFirst(3)), key)
    }

    func testTopics() {
        let key = RelayKey.generate(), t = RelayTopics(key)
        XCTAssertEqual(t.wanted(.lightNow), "ck/\(key.topic)/c/11")
        XCTAssertEqual(t.action(.timer), "ck/\(key.topic)/x/0a")
        XCTAssertEqual(t.kind(of: t.wanted(.presence)), .wanted(0x0B))
        XCTAssertEqual(t.kind(of: t.state), .state)
        for bad in ["", "ck/\(key.topic)", "ck/\(key.topic)/c/0B", "ck/\(key.topic)/c/b", "ck/\(key.topic)/c/+1", "ck/\(key.topic)/y/05",
                    "ck/\(key.topic)/s/1", RelayTopics(RelayKey.generate()).state] {
            XCTAssertNil(t.kind(of: bad), bad)
        }
    }

    func testRandomTextIsNoState() {
        var rng = SplitMix64(seed: 5)
        for _ in 0..<5000 {
            let bytes = Data((0..<Int.random(in: 0...120, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) })
            _ = RelayState(data: bytes)
            _ = RelayLog(data: bytes)
            _ = RelayCommand(data: bytes)
        }
    }
}
