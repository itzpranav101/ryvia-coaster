
import Foundation

struct SimulatedRinger {
    enum Who: Equatable { case nobody, timer, alarm(CoasterAlarm) }
    enum Call { case chirp, vibrate }
    static let deafFor: TimeInterval = 0.5

    private(set) var who = Who.nobody
    private var flags: TimerFlags = []
    private var startedAt = Date.distantPast
    private var chirps = 0, buzzes = 0

    var isOn: Bool { who != .nobody }

    mutating func start(_ who: Who, _ flags: TimerFlags, at t: Date) {
        self.who = who; self.flags = flags; startedAt = t; chirps = 0; buzzes = 0
    }
    mutating func stop() { who = .nobody }

    mutating func lifted(at t: Date) -> Bool {
        guard isOn, flags.contains(.liftToStop), t.timeIntervalSince(startedAt) >= Self.deafFor else { return false }
        stop()
        return true
    }

    mutating func tick(_ t: Date, silent: Bool = false) -> [Call] {
        guard isOn else { return [] }
        let s = t.timeIntervalSince(startedAt)
        guard s < CoasterProtocol.ringLimitSeconds else { stop(); return [] }
        var out: [Call] = []
        if s >= Double(chirps) * CoasterProtocol.ringRepeatSeconds {
            chirps = Int(s / CoasterProtocol.ringRepeatSeconds) + 1
            if flags.contains(.buzz) { if !silent { out.append(.chirp) } else if !flags.contains(.vibrate) { out.append(.vibrate) } }
        }
        let v = s - CoasterProtocol.ringVibrateAfterSeconds
        if v >= 0, v >= Double(buzzes) * CoasterProtocol.ringRepeatSeconds {
            buzzes = Int(v / CoasterProtocol.ringRepeatSeconds) + 1
            if flags.contains(.vibrate) { out.append(.vibrate) }
        }
        return out
    }
}

struct SimulatedTimer {
    private(set) var phase: TimerPhase = .idle
    private(set) var flags: TimerFlags = []
    private(set) var hue: UInt8 = 0
    private var total: TimeInterval = 0
    private var left: TimeInterval = 0
    private(set) var endsAt: Date?

    var isIdle: Bool { phase == .idle }
    var holdsReminders: Bool { !isIdle && flags.contains(.holdReminders) }

    func remaining(_ t: Date) -> TimeInterval { phase == .paused ? left : max(0, endsAt?.timeIntervalSince(t) ?? 0) }
    func state(_ t: Date) -> CoasterTimer {
        isIdle ? .idle : CoasterTimer(phase: phase, flags: flags, hue: hue, total: total, remaining: remaining(t))
    }
    var totalSeconds: TimeInterval { total }

    mutating func tick(_ ringer: inout SimulatedRinger, _ t: Date) -> Bool {
        if phase == .running, let end = endsAt, t >= end {
            phase = .ringing
            endsAt = nil
            ringer.start(.timer, flags, at: t)
            return true
        }
        if phase == .ringing, ringer.who != .timer { self = SimulatedTimer(); return true }
        return false
    }

    mutating func command(_ c: TimerCommand, _ ringer: inout SimulatedRinger, _ t: Date) -> Bool {
        var changed = tick(&ringer, t)
        let limit = TimeInterval(CoasterProtocol.maxTimerSeconds)
        func run(_ seconds: Int) {
            if ringer.who == .timer { ringer.stop() }
            total = TimeInterval(seconds)
            endsAt = t.addingTimeInterval(total)
            phase = .running
            changed = true
        }
        switch c {
        case .start(let seconds, let newHue, let newFlags):
            flags = newFlags
            hue = newHue
            run(seconds)
        case .pause:
            guard phase == .running else { break }
            left = remaining(t)
            endsAt = nil
            phase = .paused
            changed = true
        case .resume:
            guard phase == .paused else { break }
            endsAt = t.addingTimeInterval(left)
            phase = .running
            changed = true
        case .stop:
            defer { ringer.stop() }
            if case .alarm = ringer.who { break }
            if !isIdle { self = SimulatedTimer(); changed = true }
        case .add(let seconds):
            switch phase {
            case .idle: break
            case .ringing: run(seconds)
            case .running, .paused:
                total = min(total + Double(seconds), limit)
                left = min(remaining(t) + Double(seconds), total)
                if phase == .running { endsAt = t.addingTimeInterval(left) }
                changed = true
            }
        }
        return changed
    }
}

struct SimulatedPlace {
    var why = AwayReason.atDesk
    private var linked = false
    private var parted = true
    private var met = false
    private var aloneSince = Date.distantPast

    var isAway: Bool { why != .atDesk }

    private mutating func set(_ new: AwayReason) -> Bool { defer { why = new }; return new != why }
    private mutating func comeBack() -> Bool { met = linked; return set(.atDesk) }

    mutating func tap() -> Bool { isAway ? comeBack() : set(.button) }
    mutating func command(_ op: ControlOpcode) -> Bool {
        switch op {
        case .turnOn: return isAway && comeBack()
        case .turnOff: return set(.app)
        case .offUntilBack: parted = !linked; return set(.untilBack)
        default: return false
        }
    }
    mutating func clientCame(_ t: Date) -> Bool {
        linked = true; met = true; aloneSince = t
        return (why == .presence || (why == .untilBack && parted)) && set(.atDesk)
    }
    mutating func clientLeft(_ t: Date) { linked = false; parted = true; aloneSince = t }
    mutating func touched(_ t: Date) { aloneSince = t }
    mutating func tick(_ p: CoasterPresence, busy: Bool, _ t: Date) -> Bool {
        guard !isAway, p.enabled, met, !linked, !busy, t.timeIntervalSince(aloneSince) >= Double(p.minutes) * 60 else { return false }
        return set(.presence)
    }
    mutating func restart() { linked = false; parted = true; met = false }
}

struct SimulatedParty {
    static let lasts: TimeInterval = 4
    private var done = true
    private var since: Date?
    private var elsewhere = 0

    var isOn: Bool { since != nil && !done }

    mutating func powerUp(here: Int, goal: Int) { done = here >= goal; since = nil; elsewhere = 0 }
    mutating func newDay() { done = false; elsewhere = 0 }
    mutating func sip(here: Int, goal: Int) { if here + elsewhere == goal { done = false } }
    mutating func tick(here: Int, elsewhere others: Int, goal: Int, _ t: Date) {
        if here + elsewhere < goal && here + others >= goal { done = true }
        elsewhere = others
        guard !done, here + others >= goal else { since = nil; return }
        if since == nil { since = t }
        if t.timeIntervalSince(since!) > Self.lasts { done = true; since = nil }
    }
}

struct SimulatedNetwork {
    struct Station { var ssid: String, rssi: Int, password: Bool, userName: Bool }
    static let around = [
        Station(ssid: "Home Wi-Fi", rssi: -48, password: true, userName: false),
        Station(ssid: "Office", rssi: -57, password: true, userName: false),
        Station(ssid: "Office staff", rssi: -58, password: true, userName: true),
        Station(ssid: "Guest", rssi: -66, password: false, userName: false),
        Station(ssid: "Printer setup", rssi: -79, password: false, userName: false),
    ]
    static let wrongPassword = "wrongpass"
    static let scanTakes: TimeInterval = 2, joinTakes: TimeInterval = 2, relayTakes: TimeInterval = 1, searchTakes: TimeInterval = 5
    static let buttonWait: TimeInterval = 60

    private(set) var phase = NetworkPhase.off
    var stations = SimulatedNetwork.around
    private(set) var ssid = ""
    private var passwordIsWrong = false
    private var relay: NetworkPhase?
    private var isEnabled = false
    private var waiting: [NetworkCommand] = []
    private var asked = Date.distantPast
    private var shared: (kind: Int, until: Date)?
    private var nextStep: Date?
    private var scanEnds: Date?

    var isWaiting: Bool { !waiting.isEmpty }
    var askedAt: Date? { isWaiting ? asked : nil }

    private var isJoined: Bool { [.reachingRelay, .online, .relayRefused, .relayUnreachable].contains(phase) }
    var state: NetworkState {
        NetworkState(phase: phase, rssi: isJoined ? stations.first { $0.ssid == ssid }?.rssi ?? 0 : 0, wifiSaved: !ssid.isEmpty,
                            relaySaved: relay != nil, waitingForButton: isWaiting, ssid: ssid)
    }

    mutating func command(_ c: NetworkCommand, _ t: Date) {
        switch c {
        case .scan: scanEnds = t.addingTimeInterval(Self.scanTakes)
        case .enable(let on):
            isEnabled = on
            restart(t)
        case .joinWiFi, .setRelay:
            defer { shared = nil }
            if let shared, shared.kind == Self.kind(c), t < shared.until { return apply(c, t) }
            waiting.removeAll { $0 == .forget || Self.kind($0) == Self.kind(c) }
            waiting.append(c)
            asked = t
        case .forget:
            shared = nil
            waiting = [c]
            asked = t
        }
    }

    private static func kind(_ c: NetworkCommand) -> Int { if case .joinWiFi = c { return 2 } else if case .setRelay = c { return 3 } else { return 4 } }

    mutating func tap(_ t: Date) -> Bool {
        guard isWaiting else { return false }
        let list = waiting
        waiting = []
        if list.count == 1, list[0] != .forget { shared = (5 - Self.kind(list[0]), asked.addingTimeInterval(Self.buttonWait)) }
        for c in list { apply(c, t) }
        return true
    }

    private mutating func apply(_ c: NetworkCommand, _ t: Date) {
        switch c {
        case .joinWiFi(let name, let password):
            ssid = name
            let station = stations.first { $0.ssid == name }
            passwordIsWrong = password == Self.wrongPassword || station?.userName == true || (station?.password == true && password.isEmpty)
            isEnabled = true
        case .setRelay(let address, _):
            relay = address.host.hasPrefix("refused") ? .relayRefused : address.host.hasPrefix("unreachable") ? .relayUnreachable : .online
            if isJoined {
                phase = .reachingRelay
                nextStep = t.addingTimeInterval(Self.relayTakes)
                return
            }
        case .forget: self = SimulatedNetwork(stations: stations)
        case .scan, .enable: break
        }
        restart(t)
    }

    init(stations: [Station] = SimulatedNetwork.around) { self.stations = stations }

    mutating func restart(_ t: Date) {
        guard isEnabled, !ssid.isEmpty else { phase = .off; nextStep = nil; return }
        phase = .joiningWiFi
        nextStep = t.addingTimeInterval(stations.contains { $0.ssid == ssid } ? Self.joinTakes : Self.searchTakes)
    }
    mutating func powerCut(_ t: Date) { waiting = []; shared = nil; scanEnds = nil; restart(t) }

    mutating func tick(_ t: Date) -> (changed: Bool, found: [NetworkFound]) {
        var changed = false
        if isWaiting, t.timeIntervalSince(asked) >= Self.buttonWait { waiting = []; changed = true }
        if let step = nextStep, t >= step {
            changed = true
            nextStep = nil
            if phase == .joiningWiFi {
                if !stations.contains(where: { $0.ssid == ssid }) { phase = .networkNotFound }
                else if passwordIsWrong { phase = .wrongPassword }
                else {
                    phase = .reachingRelay
                    if relay != nil { nextStep = t.addingTimeInterval(Self.relayTakes) }
                }
            } else if let relay { phase = relay }
        }
        guard let end = scanEnds, t >= end else { return (changed, []) }
        scanEnds = nil
        let list = stations.sorted { $0.rssi > $1.rssi }.prefix(12)
        guard !list.isEmpty else { return (changed, [NetworkFound(index: 0, count: 0, rssi: 0, needsPassword: false, ssid: "")]) }
        return (changed, list.enumerated().map {
            NetworkFound(index: $0.offset, count: list.count, rssi: $0.element.rssi, needsPassword: $0.element.password,
                         needsUserName: $0.element.userName, ssid: $0.element.ssid)
        })
    }

    struct Saved: Codable { var ssid: String, passwordIsWrong: Bool, relay: UInt8?, isEnabled: Bool }
    var saved: Saved? { ssid.isEmpty && relay == nil ? nil : Saved(ssid: ssid, passwordIsWrong: passwordIsWrong, relay: relay?.rawValue, isEnabled: isEnabled) }
    mutating func load(_ s: Saved, _ t: Date) {
        ssid = s.ssid
        passwordIsWrong = s.passwordIsWrong
        relay = s.relay.flatMap(NetworkPhase.init(rawValue:))
        isEnabled = s.isEnabled
        restart(t)
    }
}

public enum Backstory {
    public static func sips(days: Int, seed: UInt64, goal: Int = 16, now: Date, timeZone: TimeZone = .current) -> [LogEntry] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: now)
        var out: [LogEntry] = []
        for back in (0..<max(0, days)).reversed() {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            let number = calendar.dateComponents([.day], from: Date(timeIntervalSince1970: 0), to: day).day ?? 0
            var rng = SplitMix64(seed: seed &+ UInt64(bitPattern: Int64(number)) &* 0xD134_2543_DE82_EF95)
            out += oneDay(day, weekend: calendar.isDateInWeekend(day), goal: goal, &rng).filter { $0.t <= UInt32(max(0, now.timeIntervalSince1970)) }
        }
        return out
    }

    private static func oneDay(_ day: Date, weekend: Bool, goal: Int, _ rng: inout SplitMix64) -> [LogEntry] {
        func between(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &rng) }
        func chance(_ p: Double) -> Bool { between(0, 1) < p }
        var stretches: [(from: Double, to: Double)] = []
        var gap: Double
        if weekend {
            guard !chance(0.35) else { return [] }
            let start = between(560, 720)
            stretches.append((start, start + between(150, 400)))
            gap = between(50, 95)
        } else {
            guard !chance(0.04) else { return [] }
            stretches.append((between(485, 560), between(1035, 1130)))
            if chance(0.35) { let e = between(1170, 1230); stretches.append((e, e + between(40, 120))) }
            gap = 520 / (Double(max(4, goal)) * between(0.72, 1.18))
        }
        let lunch = between(715, 770), lunchEnds = lunch + between(30, 60)
        let meets = !weekend && chance(0.4), meeting = between(565, 930), meetingEnds = meeting + between(60, 115)

        var seconds: [Int] = []
        for (from, to) in stretches {
            var t = from + between(0, 15)
            while t < to {
                if t > lunch && t < lunchEnds { t = lunchEnds + between(0, 12) }
                if meets && t > meeting && t < meetingEnds { t = meetingEnds + between(0, 8) }
                guard t < to else { break }
                seconds.append(Int(t * 60))
                if chance(0.1) { seconds.append(Int(t * 60 + between(25, 110))) }
                let normal = (0..<4).reduce(0.0) { s, _ in s + between(-1, 1) } * 0.87
                t += max(5, gap * exp(0.42 * normal))
            }
        }
        var last = -1
        return seconds.sorted().compactMap { s in
            guard s > last else { return nil }
            last = s
            let hold = chance(0.06) ? between(12, 40) : between(2.4, 9)
            return LogEntry(t: UInt32(max(0, day.timeIntervalSince1970)) + UInt32(s), liftMs: UInt16(hold * 1000))
        }
    }
}
