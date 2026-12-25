
import Foundation

enum MQTTError: Error, Equatable {
    case malformed(String)
}

struct MQTTFrame: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case connect = 1, connack, publish, puback, pubrec, pubrel, pubcomp, subscribe, suback, unsubscribe, unsuback, pingreq, pingresp, disconnect
    }
    var kind: Kind
    var flags: UInt8 = 0
    var body = Data()

    func encoded() -> Data {
        var d = Data([kind.rawValue << 4 | flags])
        var n = body.count
        repeat {
            let low = UInt8(n % 128)
            n /= 128
            d.append(n > 0 ? low | 0x80 : low)
        } while n > 0
        return d + body
    }
}

struct MQTTFramer {
    private let longest: Int
    private var buffer: [UInt8] = []
    private var start = 0
    private var passOver = 0

    init(longest: Int = 16 * 1024) { self.longest = longest }

    mutating func append(_ data: Data) { buffer.append(contentsOf: data) }

    mutating func next() throws -> MQTTFrame? {
        while true {
            if passOver > 0 {
                let n = min(passOver, buffer.count - start)
                start += n
                passOver -= n
            }
            compact()
            guard passOver == 0, buffer.count - start >= 2 else { return nil }
            var length = 0, i = start + 1
            for shift in stride(from: 0, through: 21, by: 7) {
                guard i < buffer.count else { return nil }
                let byte = buffer[i]
                i += 1
                length |= Int(byte & 0x7F) << shift
                if byte & 0x80 == 0 { break }
                if shift == 21 { throw MQTTError.malformed("remaining length") }
            }
            guard let kind = MQTTFrame.Kind(rawValue: buffer[start] >> 4) else { throw MQTTError.malformed("packet type") }
            if length > longest {
                start = i
                passOver = length
                continue
            }
            guard buffer.count - i >= length else { return nil }
            defer { start = i + length }
            return MQTTFrame(kind: kind, flags: buffer[start] & 0x0F, body: Data(buffer[i..<(i + length)]))
        }
    }

    private mutating func compact() {
        if start == buffer.count { buffer.removeAll(keepingCapacity: true); start = 0 }
        else if start > 4096 { buffer.removeFirst(start); start = 0 }
    }
}

extension Data {
    mutating func append(mqtt value: UInt16) { append(contentsOf: [UInt8(value >> 8), UInt8(value & 0xFF)]) }
    mutating func append(mqtt text: String) { append(mqttBytes: Data(text.utf8)) }
    mutating func append(mqttBytes bytes: Data) {
        let part = bytes.prefix(Int(UInt16.max))
        append(mqtt: UInt16(part.count))
        append(part)
    }
}

struct MQTTReader {
    private var rest: Data
    init(_ body: Data) { rest = body }
    var isAtEnd: Bool { rest.isEmpty }
    mutating func byte() throws -> UInt8 {
        guard let b = rest.popFirst() else { throw MQTTError.malformed("too short") }
        return b
    }
    mutating func short() throws -> UInt16 { UInt16(try byte()) << 8 | UInt16(try byte()) }
    mutating func bytes() throws -> Data {
        let n = Int(try short())
        guard rest.count >= n else { throw MQTTError.malformed("too short") }
        defer { rest = rest.dropFirst(n) }
        return Data(rest.prefix(n))
    }
    mutating func text() throws -> String {
        guard let s = String(data: try bytes(), encoding: .utf8) else { throw MQTTError.malformed("text") }
        return s
    }
    mutating func remainder() -> Data { defer { rest = Data() }; return Data(rest) }
}

enum MQTTAnswer: Equatable, Sendable {
    case connack(code: UInt8)
    case publish(topic: String, payload: Data, delivery: RelayDelivery, retained: Bool, id: UInt16)
    case puback(id: UInt16)
    case suback(id: UInt16, codes: [UInt8])
    case unsuback(id: UInt16)
    case pingresp

    init(_ frame: MQTTFrame) throws {
        var r = MQTTReader(frame.body)
        switch frame.kind {
        case .connack:
            _ = try r.byte()
            self = .connack(code: try r.byte())
        case .publish:
            guard let delivery = RelayDelivery(rawValue: frame.flags >> 1 & 3) else { throw MQTTError.malformed("delivery") }
            let topic = try r.text()
            let id = delivery == .acknowledged ? try r.short() : 0
            guard delivery == .once || id != 0 else { throw MQTTError.malformed("packet number") }
            self = .publish(topic: topic, payload: r.remainder(), delivery: delivery, retained: frame.flags & 1 != 0, id: id)
        case .puback: self = .puback(id: try r.short())
        case .suback: self = .suback(id: try r.short(), codes: [UInt8](r.remainder()))
        case .unsuback: self = .unsuback(id: try r.short())
        case .pingresp: self = .pingresp
        default: throw MQTTError.malformed("unexpected packet")
        }
    }
}

enum MQTTRequest {
    static func connect(client: String, user: String, password: String, keepAlive: UInt16) -> MQTTFrame {
        var body = Data()
        body.append(mqtt: "MQTT")
        body.append(4)
        let signsIn = !user.isEmpty || !password.isEmpty
        body.append(0x02 | (signsIn ? 0x80 : 0) | (password.isEmpty ? 0 : 0x40))
        body.append(mqtt: keepAlive)
        body.append(mqtt: client)
        if signsIn { body.append(mqtt: user) }
        if !password.isEmpty { body.append(mqtt: password) }
        return MQTTFrame(kind: .connect, body: body)
    }

    static func publish(_ m: RelayMessage, _ delivery: RelayDelivery, id: UInt16) -> MQTTFrame {
        var body = Data()
        body.append(mqtt: m.topic)
        if delivery == .acknowledged { body.append(mqtt: id) }
        body.append(m.payload)
        return MQTTFrame(kind: .publish, flags: delivery.rawValue << 1 | (m.retained ? 1 : 0), body: body)
    }

    static func puback(id: UInt16) -> MQTTFrame {
        var body = Data()
        body.append(mqtt: id)
        return MQTTFrame(kind: .puback, body: body)
    }

    static func subscribe(_ filters: [String], id: UInt16) -> MQTTFrame {
        var body = Data()
        body.append(mqtt: id)
        for f in filters { body.append(mqtt: f); body.append(RelayDelivery.acknowledged.rawValue) }
        return MQTTFrame(kind: .subscribe, flags: 2, body: body)
    }

    static func unsubscribe(_ filters: [String], id: UInt16) -> MQTTFrame {
        var body = Data()
        body.append(mqtt: id)
        for f in filters { body.append(mqtt: f) }
        return MQTTFrame(kind: .unsubscribe, flags: 2, body: body)
    }

    static let ping = MQTTFrame(kind: .pingreq)
    static let disconnect = MQTTFrame(kind: .disconnect)
}
