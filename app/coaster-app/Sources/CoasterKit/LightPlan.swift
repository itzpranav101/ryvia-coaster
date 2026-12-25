
import Foundation

public enum LightCodecError: Error, Equatable, LocalizedError {
    case invalid(what: String)

    public var errorDescription: String? {
        switch self {
        case let .invalid(what): return "The coaster sent a \(what) this app can't read. The firmware and app are out of step."
        }
    }
}


public enum LightEffect: UInt8, CaseIterable, Sendable {
    case dark = 0
    case steady = 1
    case breathe = 2
    case progress = 3
    case countdown = 4
    case drift = 5
    case ember = 6
    case wave = 7
    case comet = 8
    case stars = 9
    case rainbow = 10
    case aurora = 11
    case fire = 12
    case ocean = 13
    case lava = 14
    case rain = 15
    case storm = 16

    public var hasSecondHue: Bool {
        switch self {
        case .drift, .aurora, .ocean, .lava, .rain, .storm: return true
        default: return false
        }
    }
}

public enum LightSpeed: UInt8, CaseIterable, Sendable { case calm = 0, normal = 1, lively = 2 }

public struct LightLook: Hashable, Sendable {
    public static let byteSize = 6

    public var effect: LightEffect
    public var hue: UInt8
    public var saturation: UInt8
    public var level: UInt8
    public var hue2: UInt8
    public var speed: LightSpeed

    public init(effect: LightEffect = .steady, hue: UInt8 = 140, saturation: UInt8 = 230, level: UInt8 = 100,
                hue2: UInt8? = nil, speed: LightSpeed = .normal) {
        self.effect = effect; self.hue = hue; self.saturation = saturation
        self.level = min(level, 100); self.hue2 = hue2 ?? hue; self.speed = speed
    }

    public static let dark = LightLook(effect: .dark, hue: 0, saturation: 0, level: 0)
    public static func gauge(hue: UInt8) -> LightLook { LightLook(effect: .progress, hue: hue, saturation: 230, level: 100) }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "light look", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard let effect = LightEffect(rawValue: r.u8(0)), r.u8(3) <= 100, let speed = LightSpeed(rawValue: r.u8(5)) else {
            throw LightCodecError.invalid(what: "light look")
        }
        self.effect = effect; hue = r.u8(1); saturation = r.u8(2); level = r.u8(3); hue2 = r.u8(4); self.speed = speed
    }

    public func encoded() -> Data { Data([effect.rawValue, hue, saturation, min(level, 100), hue2, speed.rawValue]) }

    public var isDark: Bool { effect == .dark || level == 0 }
    public var canBeLamp: Bool { effect != .dark && effect != .progress && effect != .countdown }
    var asLamp: LightLook {
        var look = self
        if !canBeLamp { look.effect = .steady }
        return look
    }
}


public struct Weekdays: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let monday = Weekdays(rawValue: 1 << 0), tuesday = Weekdays(rawValue: 1 << 1), wednesday = Weekdays(rawValue: 1 << 2)
    public static let thursday = Weekdays(rawValue: 1 << 3), friday = Weekdays(rawValue: 1 << 4)
    public static let saturday = Weekdays(rawValue: 1 << 5), sunday = Weekdays(rawValue: 1 << 6)
    public static let workdays: Weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekend: Weekdays = [.saturday, .sunday]
    public static let everyDay: Weekdays = [.workdays, .weekend]

    public init(day: Int) { self.init(rawValue: 1 << UInt8((day % 7 + 7) % 7)) }
    public init(calendarWeekday: Int) { self.init(day: calendarWeekday + 5) }
    public func contains(day: Int) -> Bool { contains(Weekdays(day: day)) }
}

extension Calendar {
    func coasterDayAndMinute(_ date: Date) -> (day: Int, minute: Int) {
        let c = dateComponents([.weekday, .hour, .minute], from: date)
        return (((c.weekday ?? 2) + 5) % 7, (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    func coasterDate(minute: Int, days: Int, after date: Date) -> Date? {
        guard let day = self.date(byAdding: .day, value: days, to: startOfDay(for: date)) else { return nil }
        return self.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }
}


public enum AlertPattern: UInt8, CaseIterable, Sendable {
    case breathe = 0
    case flash = 1
    case orbit = 2
    case ripple = 3
}

public struct AlertLook: Hashable, Sendable {
    public static let byteSize = 4

    public var pattern: AlertPattern
    public var hue: UInt8
    public var saturation: UInt8
    public var ownColour: Bool

    public init(pattern: AlertPattern = .breathe, hue: UInt8 = 140, saturation: UInt8 = 230, ownColour: Bool = false) {
        self.pattern = pattern; self.hue = hue; self.saturation = saturation; self.ownColour = ownColour
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "alert look", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard let pattern = AlertPattern(rawValue: r.u8(0)) else { throw LightCodecError.invalid(what: "alert look") }
        self.pattern = pattern; hue = r.u8(1); saturation = r.u8(2); ownColour = r.u8(3) & 1 != 0
    }

    public func encoded() -> Data { Data([pattern.rawValue, hue, saturation, ownColour ? 1 : 0]) }
}

public struct LightPeriod: Hashable, Sendable {
    public static let byteSize = 10

    public var startMinute: UInt16
    public var weekdays: Weekdays
    public var remindersOn: Bool
    public var chirps: Bool, vibrates: Bool
    public var look: LightLook

    public init(startMinute: UInt16, weekdays: Weekdays = .everyDay, remindersOn: Bool = true, chirps: Bool = true, vibrates: Bool = true, look: LightLook = LightLook()) {
        self.startMinute = startMinute; self.weekdays = weekdays; self.remindersOn = remindersOn; self.chirps = chirps; self.vibrates = vibrates; self.look = look
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "light period", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard r.u16(0) < 1440, r.u8(2) < 128 else { throw LightCodecError.invalid(what: "light period") }
        startMinute = r.u16(0); weekdays = Weekdays(rawValue: r.u8(2)); remindersOn = r.u8(3) & 1 != 0
        chirps = r.u8(3) & 2 == 0; vibrates = r.u8(3) & 4 == 0
        look = try LightLook(data: Data(data.dropFirst(4)))
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(min(startMinute, 1439))
        d.append(weekdays.intersection(.everyDay).rawValue)
        d.append((remindersOn ? 1 : 0) | (chirps ? 0 : 2) | (vibrates ? 0 : 4))
        d.append(look.encoded())
        return d
    }
}

public struct LightPlan: Hashable, Sendable {
    public static let version: UInt8 = 1, headerSize = 8, periodLimit = 12

    public var isOn: Bool
    public var periods: [LightPeriod]
    public var alert: AlertLook

    public init(isOn: Bool = false, periods: [LightPeriod] = [LightPeriod(startMinute: 0, look: .gauge(hue: 140))], alert: AlertLook = AlertLook()) {
        self.isOn = isOn; self.periods = periods; self.alert = alert
    }

    public init(data: Data) throws {
        guard data.count >= Self.headerSize else {
            throw CodecError.wrongSize(what: "light plan", expected: Self.headerSize + LightPeriod.byteSize, got: data.count)
        }
        let r = ByteReader(data), count = Int(r.u8(2))
        guard r.u8(0) == Self.version, (1...Self.periodLimit).contains(count) else { throw LightCodecError.invalid(what: "light plan") }
        guard data.count == Self.headerSize + LightPeriod.byteSize * count else {
            throw CodecError.wrongSize(what: "light plan", expected: Self.headerSize + LightPeriod.byteSize * count, got: data.count)
        }
        isOn = r.u8(1) & 1 != 0
        alert = try AlertLook(data: Data(r.bytes[4..<8]))
        periods = try (0..<count).map { i in
            try LightPeriod(data: Data(r.bytes[(Self.headerSize + LightPeriod.byteSize * i)...].prefix(LightPeriod.byteSize)))
        }
    }

    public func encoded() -> Data {
        let list = periods.isEmpty ? LightPlan().periods : Array(periods.prefix(Self.periodLimit))
        var d = Data([Self.version, isOn ? 1 : 0, UInt8(list.count), 0])
        d.append(alert.encoded())
        for p in list { d.append(p.encoded()) }
        return d
    }

    public func period(at date: Date, calendar: Calendar) -> Int? {
        guard isOn, !periods.isEmpty else { return nil }
        let (day, minute) = calendar.coasterDayAndMinute(date)
        var best = 0, bestAge = Int.max
        for (i, p) in periods.enumerated() {
            for back in 0...7 where p.weekdays.contains(day: day - back) && (back > 0 || Int(p.startMinute) <= minute) {
                let age = back * 1440 + minute - Int(p.startMinute)
                if age < bestAge { best = i; bestAge = age }
                break
            }
        }
        return best
    }

    public func nextChange(after date: Date, calendar: Calendar) -> Date? {
        guard let current = period(at: date, calendar: calendar) else { return nil }
        let today = calendar.coasterDayAndMinute(date).day
        for days in 0...7 {
            let starts = periods.filter { $0.weekdays.contains(day: today + days) }
                .compactMap { calendar.coasterDate(minute: Int($0.startMinute), days: days, after: date) }
                .filter { $0 > date }.sorted()
            if let next = starts.first(where: { period(at: $0, calendar: calendar) != current }) { return next }
        }
        return nil
    }
}


public struct CoasterAlarm: Hashable, Identifiable, Sendable {
    public static let byteSize = 8, listLimit = 8, listVersion: UInt8 = 1

    public var id: UInt8
    public var isOn: Bool
    public var buzz: Bool
    public var vibrate: Bool
    public var liftToStop: Bool
    public var once: Bool
    public var usesPeriodColour: Bool
    public var minute: UInt16
    public var weekdays: Weekdays
    public var hue: UInt8
    public var saturation: UInt8
    public var pattern: AlertPattern

    public init(id: UInt8, isOn: Bool = true, buzz: Bool = true, vibrate: Bool = true, liftToStop: Bool = true, once: Bool = false,
                usesPeriodColour: Bool = false, minute: UInt16, weekdays: Weekdays = .everyDay, hue: UInt8 = 28, saturation: UInt8 = 230,
                pattern: AlertPattern = .breathe) {
        self.id = id; self.isOn = isOn; self.buzz = buzz; self.vibrate = vibrate; self.liftToStop = liftToStop; self.once = once
        self.usesPeriodColour = usesPeriodColour; self.minute = minute; self.weekdays = weekdays
        self.hue = hue; self.saturation = saturation; self.pattern = pattern
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "alarm", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data), f = r.u8(1)
        guard r.u8(0) != 255, r.u16(2) < 1440, r.u8(4) < 128, let pattern = AlertPattern(rawValue: r.u8(7)) else {
            throw LightCodecError.invalid(what: "alarm")
        }
        id = r.u8(0); isOn = f & 1 != 0; buzz = f & 2 != 0; vibrate = f & 4 != 0; liftToStop = f & 8 != 0; once = f & 16 != 0
        usesPeriodColour = f & 32 != 0; minute = r.u16(2); weekdays = Weekdays(rawValue: r.u8(4)); hue = r.u8(5); saturation = r.u8(6)
        self.pattern = pattern
    }

    public func encoded() -> Data {
        var flags: UInt8 = 0
        for (bit, on) in [isOn, buzz, vibrate, liftToStop, once, usesPeriodColour].enumerated() where on { flags |= 1 << UInt8(bit) }
        var d = Data([id, flags])
        d.appendLE(min(minute, 1439))
        d.append(contentsOf: [weekdays.intersection(.everyDay).rawValue, hue, saturation, pattern.rawValue])
        return d
    }

    public static func list(data: Data) throws -> [CoasterAlarm] {
        guard data.count >= 2 else { throw CodecError.wrongSize(what: "alarms", expected: 2, got: data.count) }
        let r = ByteReader(data), count = Int(r.u8(1))
        guard r.u8(0) == listVersion, count <= listLimit else { throw LightCodecError.invalid(what: "list of alarms") }
        guard data.count == 2 + byteSize * count else { throw CodecError.wrongSize(what: "alarms", expected: 2 + byteSize * count, got: data.count) }
        return try (0..<count).map { try CoasterAlarm(data: Data(r.bytes[(2 + byteSize * $0)...].prefix(byteSize))) }
    }

    public static func encoded(_ alarms: [CoasterAlarm]) -> Data {
        var d = Data([listVersion, UInt8(min(alarms.count, listLimit))])
        for a in alarms.prefix(listLimit) { d.append(a.encoded()) }
        return d
    }

    public static func freeID(in alarms: [CoasterAlarm]) -> UInt8 {
        (0..<255).first { id in !alarms.contains { $0.id == id } } ?? 0
    }

    public func nextDate(after date: Date, calendar: Calendar) -> Date? {
        guard isOn else { return nil }
        let days = once && weekdays.isEmpty ? .everyDay : weekdays
        let today = calendar.coasterDayAndMinute(date).day
        for d in 0...7 where days.contains(day: today + d) {
            if let at = calendar.coasterDate(minute: Int(minute), days: d, after: date), at > date,
               calendar.coasterDayAndMinute(at).minute == Int(minute) { return at }
        }
        return nil
    }
}


public enum LightSource: UInt8, CaseIterable, Sendable {
    case dark = 0, plan = 1, gauge = 2, timer = 3, timerRinging = 4, alarmRinging = 5, drinkReminder = 6
    case goalParty = 7, pairing = 8, calibration = 9
    case live = 10
    case test = 11

    public var isAlert: Bool { self == .timerRinging || self == .alarmRinging || self == .drinkReminder }
}

public enum NextEventKind: UInt8, CaseIterable, Sendable { case drinkReminder = 1, alarm = 2, timer = 3 }

public struct NextEvent: Equatable, Sendable {
    public var kind: NextEventKind
    public var date: Date
    public var start: Date
    public var hue: UInt8
    public var saturation: UInt8

    public init(kind: NextEventKind, date: Date, start: Date, hue: UInt8, saturation: UInt8) {
        self.kind = kind; self.date = date; self.start = start; self.hue = hue; self.saturation = saturation
    }
}

public enum LightArrival: Equatable, Sendable {
    case flow
    case quick
    case afterAlert(AlertPattern)
    case after(LightSource)
}

public struct LightDimmer: Hashable, Sendable {
    public static let full = LightDimmer(percent: 100)
    public static let glideMs = 250.0

    public private(set) var goal: Double
    private var from: Double
    private var sinceMs: UInt32 = 0

    public init(percent: Double) { goal = percent; from = percent }

    public var isMoving: Bool { from != goal }

    public func percent(at coasterMs: Double) -> Double {
        guard isMoving else { return goal }
        let x = LightEngine.Clock(coasterMs).since(sinceMs) / Self.glideMs
        return x <= 0 ? from : x >= 1 ? goal : from + (goal - from) * x * (2 - x)
    }

    public mutating func turn(to percent: Double, at coasterMs: Double) {
        guard percent != goal else { return }
        (from, goal, sinceMs) = (self.percent(at: coasterMs), percent, LightEngine.Clock(coasterMs).ms)
    }
}

public struct LightNow: Hashable, Sendable {
    public static let byteSize = 40

    public var coasterMs: UInt32
    public var source: LightSource
    public var period: Int?
    public var look: LightLook
    public var before: LightLook
    public var changedAtMs: UInt32
    public var patternByte: UInt8
    public var alarmID: UInt8?
    public var shareUnits: UInt16
    public var nextInMs: UInt32
    public var nextSpanMs: UInt32
    public var nextKind: NextEventKind?
    public var nextHue: UInt8
    public var nextSaturation: UInt8
    public var room: UInt8
    public var heat: UInt8
    public var beforeShareUnits: UInt8
    public var dimmer: LightDimmer

    public init(coasterMs: UInt32 = 0, source: LightSource = .plan, period: Int? = nil, look: LightLook, before: LightLook? = nil,
                changedAtMs: UInt32 = 0, patternByte: UInt8 = 255, alarmID: UInt8? = nil, share: Double = 0,
                nextInMs: UInt32 = 0, nextSpanMs: UInt32 = 0, nextKind: NextEventKind? = nil, nextHue: UInt8 = 0, nextSaturation: UInt8 = 0,
                room: UInt8 = 255, heat: UInt8 = 255, beforeShare: Double? = nil, dimmer: LightDimmer = .full) {
        self.coasterMs = coasterMs; self.source = source; self.period = period; self.look = look; self.before = before ?? look
        self.changedAtMs = changedAtMs; self.patternByte = patternByte; self.alarmID = alarmID
        self.nextInMs = nextInMs; self.nextSpanMs = nextSpanMs; self.nextKind = nextKind
        self.nextHue = nextHue; self.nextSaturation = nextSaturation; self.room = room; self.heat = heat; self.dimmer = dimmer
        shareUnits = Self.units(share)
        let old = beforeShare ?? share
        beforeShareUnits = old <= 0 ? 0 : UInt8(max(1, (min(old, 1) * 255).rounded()))
    }

    public var share: Double {
        get { Double(shareUnits) / 65535 }
        set { shareUnits = Self.units(newValue) }
    }
    private static func units(_ share: Double) -> UInt16 { share <= 0 ? 0 : max(1, UInt16(min(share, 1) * 65535 + 0.01)) }
    public var beforeShare: Double { Double(beforeShareUnits) / 255 }

    public var pattern: AlertPattern? { source.isAlert ? AlertPattern(rawValue: patternByte) : nil }
    public var arrival: LightArrival {
        if patternByte == 254 { return .quick }
        if !source.isAlert, let p = AlertPattern(rawValue: patternByte) { return .afterAlert(p) }
        if patternByte >= 240, let s = LightSource(rawValue: patternByte - 240), s == .goalParty || s == .pairing || s == .calibration { return .after(s) }
        return .flow
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "light now", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard let source = LightSource(rawValue: r.u8(4)), r.u8(34) == 0 || NextEventKind(rawValue: r.u8(34)) != nil else {
            throw LightCodecError.invalid(what: "light")
        }
        coasterMs = r.u32(0)
        self.source = source
        period = r.u8(5) == 255 ? nil : Int(r.u8(5))
        look = try LightLook(data: Data(r.bytes[6..<12]))
        before = try LightLook(data: Data(r.bytes[12..<18]))
        changedAtMs = r.u32(18)
        patternByte = r.u8(22)
        alarmID = r.u8(23) == 255 ? nil : r.u8(23)
        shareUnits = r.u16(24)
        nextInMs = r.u32(26)
        nextSpanMs = r.u32(30)
        nextKind = NextEventKind(rawValue: r.u8(34))
        nextHue = r.u8(35)
        nextSaturation = r.u8(36)
        room = r.u8(37)
        heat = r.u8(38)
        beforeShareUnits = r.u8(39)
        dimmer = .full
    }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteSize)
        d.appendLE(coasterMs)
        d.append(source.rawValue)
        d.append(period.map { UInt8(clamping: $0) } ?? 255)
        d.append(look.encoded())
        d.append(before.encoded())
        d.appendLE(changedAtMs)
        d.append(patternByte)
        d.append(alarmID ?? 255)
        d.appendLE(shareUnits)
        d.appendLE(nextInMs)
        d.appendLE(nextSpanMs)
        d.append(contentsOf: [nextKind?.rawValue ?? 0, nextHue, nextSaturation, room, heat, beforeShareUnits])
        return d
    }
}


public enum LightHold: Hashable, Sendable {
    public static let byteSize = 7

    case plan
    case preview(LightLook)
    case untilNextPeriod(LightLook)
    case always(LightLook)
    case lamp(LightLook?)

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "light hold", expected: Self.byteSize, got: data.count)
        }
        let look = Data(data.dropFirst())
        switch data.first {
        case 0: self = .plan
        case 1: self = .preview(try LightLook(data: look))
        case 2: self = .untilNextPeriod(try LightLook(data: look))
        case 3: self = .always(try LightLook(data: look))
        case 4:
            if look.first == LightEffect.dark.rawValue { self = .lamp(nil); return }
            let lamp = try LightLook(data: look)
            guard lamp.canBeLamp else { throw LightCodecError.invalid(what: "lamp") }
            self = .lamp(lamp)
        default: throw LightCodecError.invalid(what: "light hold")
        }
    }

    public var look: LightLook? {
        switch self {
        case .plan: return nil
        case let .preview(l), let .untilNextPeriod(l), let .always(l): return l
        case let .lamp(l): return l
        }
    }

    public func encoded() -> Data {
        let mode: UInt8
        switch self {
        case .plan: mode = 0
        case .preview: mode = 1
        case .untilNextPeriod: mode = 2
        case .always: mode = 3
        case .lamp(let look):
            mode = 4
            if let look, look.effect != .dark { return Data([mode]) + look.asLamp.encoded() }
            return Data([mode]) + Data(count: LightLook.byteSize)
        }
        return Data([mode]) + (look?.encoded() ?? Data(count: LightLook.byteSize))
    }
}


public struct CoasterPress: Equatable, Hashable, Codable, Sendable {
    public static let byteSize = 13, version: UInt8 = 2

    public enum Action: UInt8, CaseIterable, Codable, Sendable {
        case lamp = 0
        case off = 1
    }

    public static let standardLamp = LightLook(effect: .steady, hue: 20, saturation: 125, level: 100, hue2: 0, speed: .calm)
    public static let vibrationRange: ClosedRange<UInt8> = 0...100, chirpRange: ClosedRange<UInt8> = 0...100, brightnessRange: ClosedRange<UInt8> = 10...100
    public static let silentVibration: UInt8 = 50

    public var action: Action
    public var isLampOn: Bool
    public var isSilent: Bool
    public var lamp: LightLook
    public var vibration: UInt8
    public var chirp: UInt8
    public var brightness: UInt8

    public init(action: Action = .lamp, isLampOn: Bool = false, isSilent: Bool = false, lamp: LightLook = CoasterPress.standardLamp,
                vibration: UInt8 = 100, chirp: UInt8 = 100, brightness: UInt8 = 100) {
        self.action = action; self.isLampOn = isLampOn; self.isSilent = isSilent; self.lamp = lamp
        self.vibration = vibration; self.chirp = chirp; self.brightness = brightness
    }

    public init(data: Data) throws {
        guard data.count == Self.byteSize else {
            throw CodecError.wrongSize(what: "button setting", expected: Self.byteSize, got: data.count)
        }
        let r = ByteReader(data)
        guard r.u8(0) == Self.version, let action = Action(rawValue: r.u8(1)), r.u8(3) <= 1, Self.vibrationRange.contains(r.u8(10)),
              Self.chirpRange.contains(r.u8(11)), Self.brightnessRange.contains(r.u8(12)) else { throw LightCodecError.invalid(what: "button setting") }
        self.action = action
        isLampOn = r.u8(2) != 0
        isSilent = r.u8(3) == 1
        lamp = try LightLook(data: Data(r.bytes[4..<10]))
        guard lamp.canBeLamp else { throw LightCodecError.invalid(what: "button setting") }
        vibration = r.u8(10); chirp = r.u8(11); brightness = r.u8(12)
    }

    public func encoded() -> Data {
        func fit(_ value: UInt8, _ range: ClosedRange<UInt8>) -> UInt8 { min(max(value, range.lowerBound), range.upperBound) }
        return Data([Self.version, action.rawValue, isLampOn ? 1 : 0, isSilent ? 1 : 0]) + lamp.asLamp.encoded()
            + Data([fit(vibration, Self.vibrationRange), fit(chirp, Self.chirpRange), fit(brightness, Self.brightnessRange)])
    }

    public var vibrationForce: UInt8 { isSilent ? min(vibration, Self.silentVibration) : min(vibration, 100) }
    public var chirpLoudness: UInt8 { isSilent ? 0 : min(chirp, 100) }

    public init(from decoder: Decoder) throws { try self.init(data: decoder.singleValueContainer().decode(Data.self)) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(encoded())
    }
}
