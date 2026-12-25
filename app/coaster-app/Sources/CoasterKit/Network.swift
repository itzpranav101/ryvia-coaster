
import Foundation

public struct RelayAddress: Equatable, Hashable, Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var host: String
    public var port: UInt16
    public var user: String
    public var password: String

    public init(host: String, port: UInt16 = 8883, user: String = "", password: String = "") {
        self.host = host; self.port = port; self.user = user; self.password = password
    }

    public var isValid: Bool {
        let plain = host.utf8.allSatisfy { c in
            (0x30...0x39).contains(c) || (0x61...0x7A).contains(c | 0x20) || [0x2D, 0x2E, 0x5F].contains(c)
        }
        return (1...64).contains(host.utf8.count) && plain && port > 0 && user.utf8.count <= 40 && password.utf8.count <= 64
            && !user.utf8.contains(0) && !password.utf8.contains(0)
    }

    public var description: String { "\(host):\(port)" }
    public var debugDescription: String { description }
}

public enum NetworkCommand: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let maxBytes = 240
    public static let keySize = 32

    case scan
    case joinWiFi(ssid: String, password: String)
    case setRelay(RelayAddress, key: Data)
    case forget
    case enable(Bool)

    public var needsButton: Bool {
        switch self {
        case .joinWiFi, .setRelay, .forget: return true
        case .scan, .enable: return false
        }
    }

    public var isValid: Bool {
        switch self {
        case .joinWiFi(let ssid, let password):
            return (1...32).contains(ssid.utf8.count) && (password.isEmpty || (8...63).contains(password.utf8.count))
                && !ssid.utf8.contains(0) && !password.utf8.contains(0)
        case .setRelay(let address, let key):
            return address.isValid && key.count == Self.keySize && key.contains { $0 != 0 }
        case .scan, .forget, .enable: return true
        }
    }

    public func encoded() -> Data {
        func text(_ s: String) -> Data { Data([UInt8(clamping: s.utf8.count)]) + Data(s.utf8.prefix(255)) }
        switch self {
        case .scan: return Data([1])
        case .joinWiFi(let ssid, let password): return Data([2]) + text(ssid) + text(password)
        case .setRelay(let a, let key):
            var d = Data([3])
            d.appendLE(a.port)
            return d + text(a.host) + text(a.user) + text(a.password) + key
        case .forget: return Data([4])
        case .enable(let on): return Data([5, on ? 1 : 0])
        }
    }

    public init?(data: Data) {
        guard let op = data.first, data.count <= Self.maxBytes else { return nil }
        var rest = data.dropFirst()
        func text() -> String? {
            guard let n = rest.popFirst(), rest.count >= Int(n) else { return nil }
            defer { rest = rest.dropFirst(Int(n)) }
            return String(data: Data(rest.prefix(Int(n))), encoding: .utf8)
        }
        switch op {
        case 1: self = .scan
        case 2:
            guard let ssid = text(), let password = text() else { return nil }
            self = .joinWiFi(ssid: ssid, password: password)
        case 3:
            guard rest.count >= 2 else { return nil }
            let port = ByteReader(Data(rest.prefix(2))).u16(0)
            rest = rest.dropFirst(2)
            guard let host = text(), let user = text(), let password = text(), rest.count == Self.keySize else { return nil }
            self = .setRelay(RelayAddress(host: host, port: port, user: user, password: password), key: Data(rest))
            rest = rest.dropFirst(Self.keySize)
        case 4: self = .forget
        case 5:
            guard let on = rest.popFirst(), on <= 1 else { return nil }
            self = .enable(on == 1)
        default: return nil
        }
        guard rest.isEmpty, isValid else { return nil }
    }

    public var description: String {
        switch self {
        case .scan: return "scan"
        case .joinWiFi: return "join Wi-Fi"
        case .setRelay(let a, _): return "set relay \(a)"
        case .forget: return "forget"
        case .enable(let on): return on ? "Wi-Fi on" : "Wi-Fi off"
        }
    }
    public var debugDescription: String { description }
}

public enum NetworkPhase: UInt8, Codable, Sendable {
    case off = 0
    case joiningWiFi = 1
    case reachingRelay = 2
    case online = 3
    case wrongPassword = 4
    case networkNotFound = 5
    case relayRefused = 6
    case relayUnreachable = 7

    public var isWorking: Bool { self == .joiningWiFi || self == .reachingRelay }
    public var isProblem: Bool { rawValue >= NetworkPhase.wrongPassword.rawValue }
}

public struct NetworkState: Equatable, Hashable, Codable, Sendable {
    public var phase: NetworkPhase
    public var rssi: Int
    public var wifiSaved: Bool
    public var relaySaved: Bool
    public var waitingForButton: Bool
    public var tooWarm: Bool
    public var ssid: String

    public init(phase: NetworkPhase = .off, rssi: Int = 0, wifiSaved: Bool = false, relaySaved: Bool = false,
                waitingForButton: Bool = false, tooWarm: Bool = false, ssid: String = "") {
        self.phase = phase; self.rssi = rssi; self.wifiSaved = wifiSaved; self.relaySaved = relaySaved
        self.waitingForButton = waitingForButton; self.tooWarm = tooWarm; self.ssid = ssid
    }

    public init(data: Data) throws {
        guard case .state(let state) = try NetworkMessage(data: data) else { throw CodecError.invalid(what: "a network state") }
        self = state
    }

    public func encoded() -> Data {
        let name = Data(ssid.utf8.prefix(32))
        let flags: UInt8 = (wifiSaved ? 1 : 0) | (relaySaved ? 2 : 0) | (waitingForButton ? 4 : 0) | (tooWarm ? 8 : 0)
        return Data([0, phase.rawValue, UInt8(bitPattern: Int8(clamping: rssi)), flags, UInt8(name.count)]) + name
    }
}

public struct NetworkFound: Equatable, Hashable, Sendable, Identifiable {
    public var index: Int
    public var count: Int
    public var rssi: Int
    public var needsPassword: Bool
    public var needsUserName: Bool
    public var ssid: String

    public init(index: Int, count: Int, rssi: Int, needsPassword: Bool, needsUserName: Bool = false, ssid: String) {
        self.index = index; self.count = count; self.rssi = rssi
        self.needsPassword = needsPassword; self.needsUserName = needsUserName; self.ssid = ssid
    }

    public var id: Int { index }
    public var canJoin: Bool { !needsUserName && !ssid.isEmpty && !ssid.contains("\u{FFFD}") }

    public func encoded() -> Data {
        let name = Data(ssid.utf8.prefix(32))
        let flags: UInt8 = (needsPassword ? 1 : 0) | (needsUserName ? 2 : 0)
        return Data([1, UInt8(clamping: index), UInt8(clamping: count), UInt8(bitPattern: Int8(clamping: rssi)), flags, UInt8(name.count)]) + name
    }
}

public enum NetworkMessage: Equatable, Sendable {
    case state(NetworkState)
    case found(NetworkFound)

    public init(data: Data) throws {
        let b = [UInt8](data)
        let header = b.first == 0 ? 5 : 6
        guard let kind = b.first, kind <= 1 else { throw CodecError.invalid(what: "a network message") }
        guard b.count >= header else { throw CodecError.wrongSize(what: "network state", expected: header, got: b.count) }
        let n = Int(b[header - 1])
        guard n <= 32, b.count == header + n else { throw CodecError.wrongSize(what: "network state", expected: header + n, got: b.count) }
        let ssid = String(decoding: b[header...], as: UTF8.self)
        if kind == 0 {
            guard let phase = NetworkPhase(rawValue: b[1]) else { throw CodecError.invalid(what: "a network state") }
            self = .state(NetworkState(phase: phase, rssi: Int(Int8(bitPattern: b[2])), wifiSaved: b[3] & 1 != 0,
                                       relaySaved: b[3] & 2 != 0, waitingForButton: b[3] & 4 != 0,
                                       tooWarm: b[3] & 8 != 0, ssid: ssid))
        } else {
            self = .found(NetworkFound(index: Int(b[1]), count: Int(b[2]), rssi: Int(Int8(bitPattern: b[3])),
                                       needsPassword: b[4] & 1 != 0, needsUserName: b[4] & 2 != 0, ssid: ssid))
        }
    }

    public func encoded() -> Data {
        switch self {
        case .state(let s): return s.encoded()
        case .found(let f): return f.encoded()
        }
    }
}
