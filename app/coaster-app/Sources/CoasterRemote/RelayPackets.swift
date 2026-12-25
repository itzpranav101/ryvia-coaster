
import CoasterKit
import Foundation

struct ByteCursor {
    private var rest: ArraySlice<UInt8>
    init(_ data: Data) { rest = [UInt8](data)[...] }

    var isAtEnd: Bool { rest.isEmpty }
    mutating func bytes(_ count: Int) -> Data? {
        guard rest.count >= count else { return nil }
        defer { rest = rest.dropFirst(count) }
        return Data(rest.prefix(count))
    }
    mutating func number<T: FixedWidthInteger>(_: T.Type) -> T? {
        guard let raw = bytes(MemoryLayout<T>.size) else { return nil }
        return raw.reversed().reduce(T.zero) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }
    mutating func remainder() -> Data { defer { rest = [] }; return Data(rest) }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
    func number<T: FixedWidthInteger>(at offset: Int, _: T.Type) -> T {
        var cursor = ByteCursor(Data(dropFirst(offset)))
        return cursor.number(T.self) ?? 0
    }
}

extension Date {
    var unixMs: UInt64 { UInt64(max(0, timeIntervalSince1970 * 1000)) }
    init(unixMs: UInt64) { self.init(timeIntervalSince1970: TimeInterval(unixMs) / 1000) }
}

struct RelayCommand: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case wanted
        case action
        case preview
    }

    var counter: UInt64
    var notAfter: UInt32
    var bytes: Data

    init(counter: UInt64, notAfter: UInt32, bytes: Data) { self.counter = counter; self.notAfter = notAfter; self.bytes = bytes }

    init?(data: Data) {
        var c = ByteCursor(data)
        guard let counter = c.number(UInt64.self), let notAfter = c.number(UInt32.self) else { return nil }
        self.init(counter: counter, notAfter: notAfter, bytes: c.remainder())
    }

    func encoded() -> Data {
        var d = Data(capacity: 12 + bytes.count)
        d.append(littleEndian: counter)
        d.append(littleEndian: notAfter)
        return d + bytes
    }

    static func kind(of c: CoasterCharacteristic, _ bytes: Data) -> Kind? {
        guard hasRightLength(c, bytes) else { return nil }
        switch c {
        case .settings, .presence, .identity, .lightPlan, .alarms, .press: return .wanted
        case .timer, .sharedDay, .numberedLog: return .action
        case .control:
            switch ControlOpcode(data: bytes) {
            case .turnOn, .turnOff, .offUntilBack: return .wanted
            case .findMe, .undoLast, .testReminder, .skipReminder, .hadDrink: return .action
            case .calibrateWithBottle, .calibrateEmpty, .feel, nil: return nil
            }
        case .lightNow:
            switch bytes.first {
            case 0, 2, 3, 4: return .wanted
            case 1: return .preview
            default: return nil
            }
        case .status, .log, .time, .network: return nil
        }
    }

    private static func hasRightLength(_ c: CoasterCharacteristic, _ bytes: Data) -> Bool {
        let b = [UInt8](bytes)
        switch c {
        case .settings: return b.count == 24
        case .control: return b.count == 1
        case .numberedLog: return b.count == 4
        case .timer: return b.count == 8
        case .presence: return b.count == 2
        case .identity: return (1...20).contains(b.count)
        case .sharedDay: return b.count == 6
        case .lightPlan: return b.count >= 8 && (1...UInt8(LightPlan.periodLimit)).contains(b[2]) && b.count == 8 + 10 * Int(b[2])
        case .alarms: return b.count >= 2 && b[1] <= 8 && b.count == 2 + 8 * Int(b[1])
        case .lightNow: return b.count == 7
        case .press: return b.count == CoasterPress.byteSize
        case .status, .log, .time, .network: return false
        }
    }
}

struct RelayState: Equatable, Sendable {
    var counter: UInt64
    var awayReason: UInt8 = 0
    var bluetoothClients: UInt8 = 0
    var wifiRssi: Int8 = 0
    var lastCounters: [UInt8: UInt64] = [:]
    var blocks: [UInt8: Data] = [:]

    var isDated: Bool { counter > UInt64(CoasterProtocol.validUnixFloor) * 1000 }

    static let margin: UInt64 = 3000
    func last(_ c: CoasterCharacteristic) -> UInt64 { lastCounters[c.code] ?? 0 }
    func ownChange(_ c: CoasterCharacteristic) -> UInt64? {
        guard isDated, last(c) > 0, last(c) <= counter - Self.margin else { return nil }
        return last(c) + Self.margin
    }
    subscript(_ c: CoasterCharacteristic) -> Data? {
        get { blocks[c.code] }
        set { blocks[c.code] = newValue }
    }

    init(counter: UInt64) { self.counter = counter }

    init?(data: Data) {
        var c = ByteCursor(data)
        guard let counter = c.number(UInt64.self), let away = c.number(UInt8.self), let clients = c.number(UInt8.self),
              let rssi = c.number(UInt8.self), let count = c.number(UInt8.self) else { return nil }
        self.counter = counter
        awayReason = away
        bluetoothClients = clients
        wifiRssi = Int8(bitPattern: rssi)
        for _ in 0..<count {
            guard let code = c.number(UInt8.self), let last = c.number(UInt64.self) else { return nil }
            lastCounters[code] = last
        }
        while !c.isAtEnd {
            guard let code = c.number(UInt8.self), let length = c.number(UInt8.self), let bytes = c.bytes(Int(length)) else { return nil }
            blocks[code] = bytes
        }
    }

    func encoded() -> Data {
        var d = Data()
        d.append(littleEndian: counter)
        d.append(contentsOf: [awayReason, bluetoothClients, UInt8(bitPattern: wifiRssi), UInt8(lastCounters.count)])
        for (code, last) in lastCounters.sorted(by: { $0.key < $1.key }) {
            d.append(code)
            d.append(littleEndian: last)
        }
        for (code, bytes) in blocks.sorted(by: { $0.key < $1.key }) {
            d.append(contentsOf: [code, UInt8(bytes.count)])
            d.append(bytes)
        }
        return d
    }
}

struct RelayLog: Equatable, Sendable {
    static let maxEntries = 16
    var counter: UInt64
    var entries: [Data]

    init(counter: UInt64, entries: [Data]) { self.counter = counter; self.entries = entries }

    init?(data: Data) {
        var c = ByteCursor(data)
        guard let counter = c.number(UInt64.self), let count = c.number(UInt8.self), (1...Self.maxEntries).contains(Int(count)) else { return nil }
        self.counter = counter
        entries = []
        for _ in 0..<count {
            guard let entry = c.bytes(NumberedLogEntry.byteSize) else { return nil }
            entries.append(entry)
        }
        guard c.isAtEnd else { return nil }
    }

    func encoded() -> Data {
        var d = Data()
        d.append(littleEndian: counter)
        d.append(UInt8(entries.count))
        return entries.reduce(d, +)
    }
}
