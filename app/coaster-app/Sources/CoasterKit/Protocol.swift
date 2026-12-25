
import Foundation

public enum CoasterProtocol {
    public static let serviceUUID = "C0A5E000-7B1D-4C1A-9A5E-0C0A57E00001"
    public static let advertisedName = "Coaster"
    public static let ledCount = 16
    public static let logCapacity = 256
    public static let validUnixFloor: UInt32 = 1_700_000_000
    public static let reminderGiveUpSeconds: TimeInterval = 30 * 60
    public static let chirpAfterSeconds: TimeInterval = 60
    public static let vibrateAfterSeconds: TimeInterval = 120
    public static let chirpRepeatSeconds: TimeInterval = 300
    public static let statusPeriodSeconds: TimeInterval = 5
    public static let minCalibrationSpan = 160
    public static let calibrationLimitSeconds: TimeInterval = 13
    public static let maxTimerSeconds = 86_400
    public static let timerPeriodSeconds: TimeInterval = 5
    public static let ringLimitSeconds: TimeInterval = 180
    public static let ringRepeatSeconds: TimeInterval = 20
    public static let ringVibrateAfterSeconds: TimeInterval = 1
}

public enum CoasterCharacteristic: String, CaseIterable, Sendable {
    case settings = "C0A5E001-7B1D-4C1A-9A5E-0C0A57E00001"
    case status   = "C0A5E002-7B1D-4C1A-9A5E-0C0A57E00001"
    case log      = "C0A5E003-7B1D-4C1A-9A5E-0C0A57E00001"
    case time     = "C0A5E004-7B1D-4C1A-9A5E-0C0A57E00001"
    case control  = "C0A5E005-7B1D-4C1A-9A5E-0C0A57E00001"
    case numberedLog = "C0A5E009-7B1D-4C1A-9A5E-0C0A57E00001"
    case timer     = "C0A5E00A-7B1D-4C1A-9A5E-0C0A57E00001"
    case presence  = "C0A5E00B-7B1D-4C1A-9A5E-0C0A57E00001"
    case identity  = "C0A5E00C-7B1D-4C1A-9A5E-0C0A57E00001"
    case sharedDay = "C0A5E00D-7B1D-4C1A-9A5E-0C0A57E00001"
    case network   = "C0A5E00E-7B1D-4C1A-9A5E-0C0A57E00001"
    case lightPlan = "C0A5E00F-7B1D-4C1A-9A5E-0C0A57E00001"
    case alarms    = "C0A5E010-7B1D-4C1A-9A5E-0C0A57E00001"
    case lightNow  = "C0A5E011-7B1D-4C1A-9A5E-0C0A57E00001"
    case press     = "C0A5E012-7B1D-4C1A-9A5E-0C0A57E00001"

    public var writeNeedsEncryption: Bool {
        switch self {
        case .status, .log, .time, .numberedLog: return false
        case .settings, .control, .timer, .presence, .identity, .sharedDay, .network, .lightPlan, .alarms, .lightNow, .press: return true
        }
    }

    public static let required: [CoasterCharacteristic] = [.settings, .status, .log, .time, .control]
    public static let notifying: [CoasterCharacteristic] = [.status, .log, .numberedLog, .timer, .network, .lightPlan, .alarms, .lightNow, .press]

    static let newer: [CoasterCharacteristic] = [.timer, .presence, .identity, .sharedDay, .lightPlan, .alarms, .press, .lightNow, .network]

    public var code: UInt8 { UInt8(rawValue.dropFirst(6).prefix(2), radix: 16)! }
    public init?(code: UInt8) {
        guard let match = Self.allCases.first(where: { $0.code == code }) else { return nil }
        self = match
    }
}

public enum CoasterControl: Hashable, CaseIterable, Sendable {
    case calibrateWithBottle
    case calibrateEmpty
    case findMe
    case undoLast
    case testReminder
    case turnOn
    case turnOff
    case offUntilBack
    case skipReminder
    case feel(CoasterFeel)
    case hadDrink

    public static let allCases: [CoasterControl] = [.calibrateWithBottle, .calibrateEmpty, .findMe, .undoLast, .testReminder, .turnOn, .turnOff,
                                                    .offUntilBack, .skipReminder] + CoasterFeel.allCases.map { .feel($0) } + [.hadDrink]

    public var rawValue: UInt8 {
        switch self {
        case .calibrateWithBottle: return 1
        case .calibrateEmpty: return 2
        case .findMe: return 3
        case .undoLast: return 4
        case .testReminder: return 5
        case .turnOn: return 6
        case .turnOff: return 7
        case .offUntilBack: return 8
        case .skipReminder: return 9
        case .feel: return 10
        case .hadDrink: return 11
        }
    }

    public init?(data: Data) {
        guard let match = Self.allCases.first(where: { $0.rawValue == data.first && ($0.encoded == data || $0.rawValue < 10) }) else { return nil }
        self = match
    }

    public var encoded: Data {
        if case .feel(let what) = self { return Data([rawValue, what.rawValue]) }
        return Data([rawValue])
    }
}
public typealias ControlOpcode = CoasterControl

public enum CoasterFeel: UInt8, CaseIterable, Sendable {
    case chirp = 1
    case vibration = 2
}

public enum CodecError: Error, Equatable, LocalizedError {
    case wrongSize(what: String, expected: Int, got: Int)
    case invalid(what: String)

    public var errorDescription: String? {
        switch self {
        case let .wrongSize(what, expected, got):
            return "The coaster sent \(got) bytes of \(what); this app expects \(expected). The firmware and app are out of step."
        case let .invalid(what):
            return "The coaster sent \(what) this app can't read. The firmware and app are out of step."
        }
    }
}


struct ByteReader {
    let bytes: [UInt8]
    init(_ data: Data) { bytes = [UInt8](data) }
    func u8(_ o: Int) -> UInt8 { bytes[o] }
    func u16(_ o: Int) -> UInt16 { UInt16(bytes[o]) | UInt16(bytes[o + 1]) << 8 }
    func u32(_ o: Int) -> UInt32 {
        UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
    }
    func i32(_ o: Int) -> Int32 { Int32(bitPattern: u32(o)) }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}


public struct Escalation: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let glow = Escalation(rawValue: 1 << 0)
    public static let buzz = Escalation(rawValue: 1 << 1)
    public static let vibrate = Escalation(rawValue: 1 << 2)
    public static let all: Escalation = [.glow, .buzz, .vibrate]
}

public struct CoasterSettings: Equatable, Sendable {
    public static let byteSize = 24

    public var intervalMin: UInt16 = 60
    public var goalSips: UInt16 = 16
    public var minLiftMs: UInt16 = 2000
    public var maxLiftMs: UInt32 = 300_000
    public var hue: UInt8 = 140
    public var escalate: Escalation = .all
    public var quietStart: UInt8 = 22
    public var quietEnd: UInt8 = 7
    public var tzOffsetMin: Int32 = 0
    public var psEmpty: UInt16 = 0
    public var psBottle: UInt16 = 0

    public init() {}

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "settings", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        intervalMin = r.u16(0)
        goalSips = r.u16(2)
        minLiftMs = r.u16(4)
        maxLiftMs = r.u32(8)
        hue = r.u8(12)
        escalate = Escalation(rawValue: r.u8(13))
        quietStart = r.u8(14)
        quietEnd = r.u8(15)
        tzOffsetMin = r.i32(16)
        psEmpty = r.u16(20)
        psBottle = r.u16(22)
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(intervalMin)
        d.appendLE(goalSips)
        d.appendLE(minLiftMs)
        d.appendLE(UInt16(0))
        d.appendLE(maxLiftMs)
        d.append(hue)
        d.append(escalate.rawValue)
        d.append(quietStart)
        d.append(quietEnd)
        d.appendLE(tzOffsetMin)
        d.appendLE(psEmpty)
        d.appendLE(psBottle)
        return d
    }

    public var isCalibrated: Bool { Int(psBottle) > Int(psEmpty) + 20 }
    public var quietHoursEnabled: Bool { quietStart != quietEnd }

    public func isQuiet(hour h: Int) -> Bool {
        let s = Int(quietStart), e = Int(quietEnd)
        return s > e ? (h >= s || h < e) : (h >= s && h < e)
    }

    public func sanitized() -> CoasterSettings {
        var s = self
        s.intervalMin = min(max(s.intervalMin, 1), 24 * 60)
        s.goalSips = min(max(s.goalSips, 1), 200)
        s.minLiftMs = max(s.minLiftMs, 200)
        s.maxLiftMs = min(max(s.maxLiftMs, UInt32(s.minLiftMs) + 1000), 3_600_000)
        s.escalate = s.escalate.intersection(.all)
        s.quietStart = min(s.quietStart, 23)
        s.quietEnd = min(s.quietEnd, 23)
        return s
    }
}


public enum CoasterMode: UInt8, Sendable { case atDesk = 0, away = 1 }
public enum AwayReason: UInt8, Sendable { case atDesk = 0, button = 1, app = 2, untilBack = 3, presence = 4 }
public enum BottleState: UInt8, Sendable { case unknown = 0, on = 1, lifted = 2 }

public struct CoasterStatus: Equatable, Sendable {
    public static let byteSize = 22

    public var drinksToday: UInt16 = 0
    public var goal: UInt16 = 16
    public var modeRaw: UInt8 = 0
    public var bottleRaw: UInt8 = 0
    public var reminding: Bool = false
    public var calibrated: Bool = false
    public var prox: UInt16 = 0
    public var lux: UInt16 = 0
    public var sinceDrinkS: UInt32 = 0
    public var unixTime: UInt32 = 0
    public var logCount: UInt16 = 0

    public init() {}

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "status", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        drinksToday = r.u16(0)
        goal = r.u16(2)
        modeRaw = r.u8(4)
        bottleRaw = r.u8(5)
        reminding = r.u8(6) != 0
        calibrated = r.u8(7) != 0
        prox = r.u16(8)
        lux = r.u16(10)
        sinceDrinkS = r.u32(12)
        unixTime = r.u32(16)
        logCount = r.u16(20)
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(drinksToday)
        d.appendLE(goal)
        d.append(modeRaw)
        d.append(bottleRaw)
        d.append(reminding ? 1 : 0)
        d.append(calibrated ? 1 : 0)
        d.appendLE(prox)
        d.appendLE(lux)
        d.appendLE(sinceDrinkS)
        d.appendLE(unixTime)
        d.appendLE(logCount)
        return d
    }

    public var mode: CoasterMode { CoasterMode(rawValue: modeRaw) ?? .atDesk }
    public var bottle: BottleState { BottleState(rawValue: bottleRaw) ?? .unknown }
    public var clockIsSet: Bool { unixTime > CoasterProtocol.validUnixFloor }
}


public struct LogEntry: Equatable, Hashable, Sendable {
    public static let byteSize = 8

    public var t: UInt32
    public var liftMs: UInt16
    public var flags: UInt16

    public init(t: UInt32, liftMs: UInt16, flags: UInt16 = 0) {
        self.t = t; self.liftMs = liftMs; self.flags = flags
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "log entry", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        t = r.u32(0)
        liftMs = r.u16(4)
        flags = r.u16(6)
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(t)
        d.appendLE(liftMs)
        d.appendLE(flags)
        return d
    }

    public var hasValidTime: Bool { t > CoasterProtocol.validUnixFloor }
}


public enum TimeSync {
    public static let byteSize = 8

    public static func encode(unix: UInt32, tzOffsetMin: Int32) -> Data {
        var d = Data(capacity: byteSize)
        d.appendLE(unix)
        d.appendLE(tzOffsetMin)
        return d
    }

    public static func encode(date: Date, timeZone: TimeZone) -> Data {
        encode(unix: UInt32(max(0, date.timeIntervalSince1970)),
               tzOffsetMin: Int32(timeZone.secondsFromGMT(for: date) / 60))
    }
}

public enum LogRequest {
    public static let byteSize = 2

    public static func encode(back: UInt16) -> Data {
        var d = Data(capacity: byteSize)
        d.appendLE(back)
        return d
    }

    public static let probeCount = 32

    public static func entriesNeeded(deviceCount: Int, lastSyncedCount: Int, onConnect: Bool, newDrinks: Int) -> Int {
        guard deviceCount > 0 else { return 0 }
        if deviceCount >= CoasterProtocol.logCapacity {
            if lastSyncedCount <= 0 { return deviceCount }
            if onConnect { return max(probeCount, newDrinks) }
            if lastSyncedCount < deviceCount { return max(deviceCount - lastSyncedCount, newDrinks) }
            return max(0, newDrinks)
        }
        if deviceCount > lastSyncedCount { return deviceCount - lastSyncedCount }
        if deviceCount < lastSyncedCount { return deviceCount }
        return 0
    }
}

public struct NumberedLogEntry: Equatable, Sendable {
    public static let byteSize = 12

    public var number: UInt32
    public var entry: LogEntry

    public init(number: UInt32, entry: LogEntry) { self.number = number; self.entry = entry }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "numbered log entry", expected: Self.byteSize, got: data.count)
        }
        number = ByteReader(data).u32(0)
        entry = try LogEntry(data: Data(data.dropFirst(4)))
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(number)
        d.append(entry.encoded())
        return d
    }

    public static func endMark(next: UInt32) -> NumberedLogEntry {
        NumberedLogEntry(number: next, entry: LogEntry(t: 0, liftMs: 0, flags: 0xFFFF))
    }
    public var isEndMark: Bool { entry.t == 0 && entry.liftMs == 0 && entry.flags == 0xFFFF }

    public static func request(from number: UInt32) -> Data {
        var d = Data(capacity: 4)
        d.appendLE(number)
        return d
    }
}


public struct TimerFlags: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let holdReminders = TimerFlags(rawValue: 1 << 0)
    public static let buzz = TimerFlags(rawValue: 1 << 1)
    public static let vibrate = TimerFlags(rawValue: 1 << 2)
    public static let liftToStop = TimerFlags(rawValue: 1 << 3)
    public static let all: TimerFlags = [.holdReminders, .buzz, .vibrate, .liftToStop]
}

public enum TimerPhase: UInt8, Codable, Sendable { case idle = 0, running = 1, paused = 2, ringing = 3 }

public struct CoasterTimer: Equatable, Hashable, Codable, Sendable {
    public static let byteSize = 12
    public static let idle = CoasterTimer()

    public var phase: TimerPhase = .idle
    public var flags: TimerFlags = []
    public var hue: UInt8 = 0
    public var total: TimeInterval = 0
    public var remaining: TimeInterval = 0

    public init(phase: TimerPhase = .idle, flags: TimerFlags = [], hue: UInt8 = 0, total: TimeInterval = 0, remaining: TimeInterval = 0) {
        self.phase = phase; self.flags = flags; self.hue = hue; self.total = total; self.remaining = remaining
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "timer", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard let phase = TimerPhase(rawValue: r.u8(0)) else { throw CodecError.invalid(what: "a timer state") }
        self.phase = phase
        flags = TimerFlags(rawValue: r.u8(1))
        hue = r.u8(2)
        total = TimeInterval(r.u32(4)) / 1000
        remaining = TimeInterval(r.u32(8)) / 1000
    }

    public func encoded() -> Data {
        guard phase != .idle else { return Data(count: Self.byteSize) }
        func ms(_ t: TimeInterval) -> UInt32 { UInt32(min(max(0, t * 1000).rounded(), Double(UInt32.max))) }
        var d = Data(capacity: Self.byteSize)
        d.append(contentsOf: [phase.rawValue, flags.rawValue, hue, 0])
        d.appendLE(ms(total))
        d.appendLE(ms(remaining))
        return d
    }

    public var isIdle: Bool { phase == .idle }
    public var share: Double { total > 0 ? min(max(remaining / total, 0), 1) : 0 }
}

public enum TimerCommand: Equatable, Sendable {
    public static let byteSize = 8

    case start(seconds: Int, hue: UInt8, flags: TimerFlags)
    case pause
    case resume
    case stop
    case add(seconds: Int)

    public var isValid: Bool {
        switch self {
        case .start(let s, _, _), .add(let s): return (1...CoasterProtocol.maxTimerSeconds).contains(s)
        case .pause, .resume, .stop: return true
        }
    }

    public func encoded() -> Data {
        func bytes(_ op: UInt8, _ flags: UInt8 = 0, _ hue: UInt8 = 0, _ seconds: Int = 0) -> Data {
            var d = Data([op, flags, hue, 0])
            d.appendLE(UInt32(clamping: seconds))
            return d
        }
        switch self {
        case .start(let seconds, let hue, let flags): return bytes(1, flags.rawValue, hue, seconds)
        case .pause: return bytes(2)
        case .resume: return bytes(3)
        case .stop: return bytes(4)
        case .add(let seconds): return bytes(5, 0, 0, seconds)
        }
    }

    public init?(data: Data) {
        guard data.count == Self.byteSize else { return nil }
        let r = ByteReader(data), seconds = Int(r.u32(4))
        switch r.u8(0) {
        case 1: self = .start(seconds: seconds, hue: r.u8(2), flags: TimerFlags(rawValue: r.u8(1)).intersection(.all))
        case 2: self = .pause
        case 3: self = .resume
        case 4: self = .stop
        case 5: self = .add(seconds: seconds)
        default: return nil
        }
        guard isValid else { return nil }
    }
}


public struct CoasterPresence: Equatable, Hashable, Codable, Sendable {
    public static let byteSize = 2
    public static let minuteRange: ClosedRange<UInt8> = 1...60

    public var enabled: Bool
    public var minutes: UInt8

    public init(enabled: Bool = false, minutes: UInt8 = 5) { self.enabled = enabled; self.minutes = minutes }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "presence", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        enabled = r.u8(0) != 0
        minutes = r.u8(1)
    }

    public func encoded() -> Data { Data([enabled ? 1 : 0, minutes]) }

    public func sanitized() -> CoasterPresence {
        CoasterPresence(enabled: enabled, minutes: min(max(minutes, Self.minuteRange.lowerBound), Self.minuteRange.upperBound))
    }
}


public enum CoasterIdentity {
    public static let maxBytes = 20
    public static let defaultName = CoasterProtocol.advertisedName

    public static func isValid(_ name: String) -> Bool {
        (1...maxBytes).contains(name.utf8.count) && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    public static func clean(_ typed: String) -> String? {
        let plain = String(String.UnicodeScalarView(typed.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        var out = ""
        for c in plain.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard out.utf8.count + String(c).utf8.count <= maxBytes else { break }
            out.append(c)
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? nil : out
    }

    public static func decode(_ data: Data) throws -> String {
        guard let name = String(data: data, encoding: .utf8), isValid(name) else { throw CodecError.invalid(what: "a name") }
        return name
    }
}


public struct CoasterSharedDay: Equatable, Sendable {
    public static let byteSize = 6

    public var localDay: Int32
    public var sipsElsewhere: UInt16

    public init(localDay: Int32, sipsElsewhere: UInt16) { self.localDay = localDay; self.sipsElsewhere = sipsElsewhere }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "shared day", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        localDay = r.i32(0)
        sipsElsewhere = r.u16(4)
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(localDay)
        d.appendLE(sipsElsewhere)
        return d
    }

    public static func localDay(of date: Date, timeZone: TimeZone) -> Int32 {
        let minutes = timeZone.secondsFromGMT(for: date) / 60
        return Int32(clamping: Int64(((date.timeIntervalSince1970 + Double(minutes * 60)) / 86_400).rounded(.down)))
    }
}
