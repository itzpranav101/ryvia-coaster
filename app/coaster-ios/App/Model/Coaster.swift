import Accessibility
import CoasterKit
import CoasterRemote
import CoasterSmart
import Foundation
import Observation
import QuartzCore
import simd

@Observable final class Coaster: Identifiable {
    let id: UUID
    var record: CoasterRecord { didSet { if record != oldValue { onRecordChange?(record) } } }
    let session: CoasterSession
    @ObservationIgnored let link: any CoasterTransport
    var remote: RemoteLink? { (link as? BestLink)?.remote }
    @ObservationIgnored let pretend: SimulatedCoaster?
    @ObservationIgnored var onRecordChange: ((CoasterRecord) -> Void)?
    @ObservationIgnored private let started = CACurrentMediaTime()

    init(record: CoasterRecord, session: CoasterSession, link: any CoasterTransport, pretend: SimulatedCoaster? = nil) {
        id = record.id; self.record = record; self.session = session; self.link = link; self.pretend = pretend
    }


    enum Reach: Equatable { case near, far, looking, gone(Date?), bluetoothOff, notAllowed, trouble(String) }
    var reach: Reach {
        if session.isConnected {
            if pretend != nil { return record.name == "Home" ? .far : .near }
            switch (link as? BestLink)?.route {
            case .internet?: return .far
            case BestLink.Route.none?: return .gone(remote?.lastSeen ?? session.lastHeardAt)
            default: return .near
            }
        }
        if CACurrentMediaTime() - started < 12, session.lastHeardAt == nil, ![.bluetoothOff, .unauthorized].contains(session.link) { return .looking }
        switch session.link {
        case .bluetoothOff: return .bluetoothOff
        case .unauthorized: return .notAllowed
        case .failed(let why) where !why.hasSuffix("Trying again\u{2026}"): return .trouble(why)
        default: return .gone(session.lastHeardAt ?? remote?.lastSeen)
        }
    }
    static let overtaken = TransportError.overtaken.errorDescription
    var isReachable: Bool { reach == .near || reach == .far }
    var canChange: Bool { session.isConnected }
    var isWaiting: Bool { !(remote?.pending.isEmpty ?? true) }
    var isOn: Bool { wantedPower.flatMap { $0.until > Now.date ? $0.on : nil } ?? session.isOn ?? (session.status?.mode != .away) }
    private var wantedPower: (on: Bool, until: Date)?
    private var wantedLamp: (on: Bool, until: Date)?
    func setPower(_ on: Bool) {
        wantedPower = (on, Now.date.addingTimeInterval(6)); if !on { wantedLamp = nil }
        session.send(on ? .turnOn : .turnOff)
        expect("That didn\u{2019}t reach it. Try again", within: 6) { c in if case .done? = c.session.controlStates[on ? .turnOn : .turnOff] { return true }; return c.session.isOn == on }
    }
    func ask(_ op: ControlOpcode) {
        session.send(op)
        expect("That didn\u{2019}t reach it. Try again", within: 4) { c in switch c.session.controlStates[op] { case .done?, .sent?: true; default: false } }
    }

    func feel(_ what: CoasterFeel) {
        sampling?.cancel(); session.flushLight()
        sampling = Task { [weak self] in
            for _ in 0..<20 {
                guard let self, !Task.isCancelled else { return }
                if case .saved = self.session.pressSave { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self, !Task.isCancelled, self.session.canFeel(what) else { return }
            self.session.send(.feel(what))
            if self.record.isDemo, let p = self.session.press { what == .chirp ? Sample.chirp(p.chirpLoudness) : Touch.shake(Double(p.vibrationForce) / 100) }
        }
    }
    @ObservationIgnored private var sampling: Task<Void, Never>?

    private(set) var missed: String?
    @ObservationIgnored private var expecting: Task<Void, Never>?
    private func expect(_ words: String, within seconds: Double, _ arrived: @escaping (Coaster) -> Bool) {
        expecting?.cancel(); missed = nil
        expecting = Task { [weak self] in
            for _ in 0..<Int(seconds * 5) { try? await Task.sleep(for: .milliseconds(200)); guard !Task.isCancelled, let self else { return }; if arrived(self) { return } }
            guard !Task.isCancelled, let self, !self.isWaiting else { return }
            self.missed = words; Touch.problem(); AccessibilityNotification.Announcement(words).post()
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self.missed = nil }
        }
    }

    func knowsPress() -> Bool {
        guard session.press == nil else { return true }
        expecting?.cancel(); missed = session.isConnected && !session.supportsPress ? "This needs newer software on the coaster" : "One moment, still connecting"; Touch.problem()
        if let missed { AccessibilityNotification.Announcement(missed).post() }
        expecting = Task { [weak self] in try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { self?.missed = nil } }
        return false
    }
    func notice() { if let w = wantedLamp, w.until.timeIntervalSince(Now.date) < 3, session.isLamp == w.on { wantedLamp = nil } }

    var lampOn: Bool { wantedLamp.flatMap { $0.until > Now.date ? $0.on : nil } ?? session.isLamp }
    var lampLook: LightLook { draggedLamp.flatMap { $0.until > Now.date ? $0.look : nil } ?? session.press?.lamp ?? CoasterPress.standardLamp }
    private var draggedLamp: (look: LightLook, until: Date)?
    func setLamp(_ on: Bool) {
        wantedLamp = (on, Now.date.addingTimeInterval(4)); if on { wantedPower = (true, Now.date.addingTimeInterval(6)) }
        session.setLight(on ? .lamp(nil) : .plan)
        expect("That didn\u{2019}t reach it. Try again", within: 5) { $0.session.isLamp == on }
    }
    func changeLamp(flowing: Bool = false, _ change: (inout LightLook) -> Void) {
        var l = lampLook; change(&l); guard l != lampLook else { return }
        if flowing { flow() }
        draggedLamp = (l, Now.date.addingTimeInterval(4))
        if lampOn { wantedLamp = (true, Now.date.addingTimeInterval(4)); session.setLight(.lamp(l)) } else { session.editPress { $0.lamp = l } }
    }
    var pressAction: CoasterPress.Action { session.press?.action ?? .off }
    var chirpNote: String? { isSilent ? "Not while silent mode is on." : session.press?.chirp == 0 ? "Chirp is off in the settings of \(name)." : nil }
    var vibrationNote: String? { session.press?.vibration == 0 ? "Vibration is off in the settings of \(name)." : nil }
    var isSilent: Bool { session.press?.isSilent ?? false }
    func setSilent(_ on: Bool) { session.editPress { $0.isSilent = on } }
    var isRinging: Bool { isReachable && (session.timer?.phase == .ringing || session.lightNow?.source == .alarmRinging) }

    func press() {
        if isRinging { session.send(.stop) }
        else if isDue { ask(.skipReminder) }
        else if !isOn { setPower(true) }
        else if lampOn { setLamp(false) }
        else if pressAction == .lamp { setLamp(true) }
        else { setPower(false) }
    }
    var name: String { record.name }


    func situation(now: Date) -> String {
        if let missed { return missed }
        let demo = record.isDemo ? "Demo. " : ""
        switch reach {
        case .looking: return "Looking for your coaster"
        case .bluetoothOff: return "Bluetooth is off on this iPhone"
        case .notAllowed: return "Allow Bluetooth in Settings to connect"
        case .trouble(let why): return why
        case .gone(let d):
            if isWaiting || session.hasUnsentChanges { return "Offline. Your changes are sent when it\u{2019}s back" }
            return d.map { "Out of reach, last seen \(Times.ago($0, now: now))" } ?? "Out of reach"
        case .near, .far:
            guard isOn else { return demo + (liveTimer != nil ? "Switched off. Only your timer is running" : session.alarms?.contains(where: \.isOn) == true ? "Switched off. Alarms don\u{2019}t ring" : "Switched off") }
            if lampOn { return demo + (isRinging ? "It is ringing. Press it to stop" : "Lamp mode. Reminders are off") }
            if reach == .far { return demo + "Connected over the internet" }
            switch session.status?.bottle { case .on?: return demo + "Bottle on"; case .lifted?: return demo + "Bottle lifted"; default: return demo + "Waiting for your bottle" }
        }
    }


    private(set) var trying: LightLook?
    @ObservationIgnored private var flowFrom = [SIMD3<Float>](repeating: .zero, count: 16)
    @ObservationIgnored private var flowBegan: CFTimeInterval = -10
    @ObservationIgnored private var flowTime: CFTimeInterval = 1.2
    @ObservationIgnored private var shown = [SIMD3<Float>](repeating: .zero, count: 16)

    private func flow() { flowFrom = shown; flowBegan = CACurrentMediaTime(); flowTime = 1.35 }
    func tryOn(_ look: LightLook?, flowing: Bool) {
        guard look != trying else { return }
        if flowing || (look == nil) != (trying == nil) { flow() }
        trying = look; sentAt = CACurrentMediaTime()
        session.setLight(look.map { .preview($0) } ?? (lampOn ? .lamp(nil) : .plan))
    }

    func keepTrying() { if let look = trying, CACurrentMediaTime() - sentAt > 5 { sentAt = CACurrentMediaTime(); session.setLight(.preview(look)) } }
    @ObservationIgnored private var sentAt: CFTimeInterval = 0
    @ObservationIgnored var dialLight: (look: LightLook, share: Double)?
    @ObservationIgnored var trial: AlertLook?

    func light(at t: CFTimeInterval) -> [SIMD3<Float>] {
        var out = plainLight(at: t)
        let p = (t - flowBegan) / flowTime
        if p < 1.25 {
            for i in 0..<16 {
                let turn = RingModel.ledAngles[i] / 360, from = min(turn, 1 - turn) * 2
                let x = Float(simd_clamp((p * 1.25 - from * 0.9) / 0.34, 0, 1)), s = x * x * (3 - 2 * x)
                let lead = max(0, 1 - abs(x - 0.55) / 0.45) * 0.22
                out[i] = simd_mix(flowFrom[i], out[i], SIMD3(repeating: s)) * (1 + lead)
            }
        }
        shown = out
        return out
    }
    private func plainLight(at t: CFTimeInterval) -> [SIMD3<Float>] {
        let dimmer = Double(session.press?.brightness ?? 100)
        if let a = trial { return Hue.stage(LightEngine.frame(alert: a.pattern, hue: a.hue, saturation: a.saturation, at: t, brightness: dimmer)) }
        if let look = trying { return Hue.stage(LightEngine.frame(look: look, at: t, share: session.lightNow?.share ?? 0.6, brightness: dimmer)) }
        if let d = dialLight, isReachable { return Hue.stage(LightEngine.frame(look: d.look, at: t, share: d.share, brightness: dimmer)) }
        switch reach {
        case .near, .far:
            let now = Now.date
            if let n = session.lightNow, let ms = session.coasterMs(at: now) { return Hue.stage(LightEngine.frame(n, at: ms)) }
            if let s = session.status, let c = session.draft ?? session.deviceSettings { return Hue.stage(RingModel.frame(status: s, settings: c, celebrating: session.isCelebrating(at: now), time: t)) }
            return search(t, 1)
        case .looking: return search(t, 1)
        default: return Array(repeating: .zero, count: 16)
        }
    }
    private func search(_ t: CFTimeInterval, _ level: Float) -> [SIMD3<Float>] {
        let head = (t * 0.55).truncatingRemainder(dividingBy: 1), c = Hue.light(record.hue, 150)
        return RingModel.ledAngles.map { a in
            var d = head - a / 360; if d < 0 { d += 1 }
            return c * (Float(pow(max(0, 1 - d / 0.42), 2.2)) * 0.75 * level + 0.03)
        }
    }
    var glow: [(hue: UInt8, saturation: UInt8)] {
        guard isReachable else { return [] }
        guard let l = trying ?? session.lightNow?.look else { return [accent] }
        switch l.effect {
        case .dark: return []
        case let e where e.hasTwoColours: return [(l.hue, l.saturation), (l.hue2, l.saturation)]
        case .rainbow: return (0..<6).map { (l.hue &+ UInt8($0 * 42), l.saturation) }
        default: return [(l.hue, l.saturation)]
        }
    }
    var accent: (hue: UInt8, saturation: UInt8) {
        if let t = trying, !t.isDark { return (t.hue, t.saturation) }
        if let n = session.lightNow, !n.look.isDark { return (n.look.hue, n.look.saturation) }
        return ((session.draft ?? session.deviceSettings)?.hue ?? record.hue, 230)
    }

    var liveTimer: CoasterTimer? {
        guard let t = session.timer, !t.isIdle else { return nil }
        if t.phase == .running, !isReachable, (session.timerRemaining(at: Now.date) ?? 0) <= 0 { return nil }
        return t
    }


    func disc(now: Date) -> DiscText {
        var d = DiscText()
        let a = glow.first ?? (20, 20); d.arcColour = Hue.light(a.hue, a.saturation)
        switch reach {
        case .looking: d.small = "Looking for\n\(name)"; return d
        case .bluetoothOff: d.small = "Turn on Bluetooth\nto connect"; return d
        case .notAllowed: d.small = "Bluetooth isn\u{2019}t allowed yet"; return d
        case .gone, .trouble: d.small = "\(name) is\nout of reach"; return d
        case .near, .far: break
        }
        let alarm = session.lightNow?.source == .alarmRinging
        if let t = session.timer, !t.isIdle, !alarm || t.phase == .ringing {
            let left = session.timerRemaining(at: now) ?? t.remaining
            d.big = Times.countdown(left)
            switch t.phase {
            case .ringing: d.small = "Time\u{2019}s up"
            case .paused: d.small = "Paused"; d.arc = t.total > 0 ? left / t.total : 0
            default: d.small = "ends at \(Times.clock(now.addingTimeInterval(left)))"; d.arc = t.total > 0 ? left / t.total : 0
            }
            return d
        }
        guard isOn else { d.big = "Off"; d.small = "Press to\nswitch it on"; return d }
        if alarm { d.big = Times.bare(now); d.small = "Your alarm"; return d }
        if session.status?.reminding == true { d.big = "Drink"; d.small = "It\u{2019}s time\nfor a sip"; return d }
        if lampOn { d.big = "Lamp"; d.small = "Press to exit\nlamp mode"; return d }
        d.sign = pressAction == .lamp ? "lightbulb" : "power"
        if let e = session.nextEvent(at: now), e.date > now {
            let left = e.date.timeIntervalSince(now), span = e.date.timeIntervalSince(e.start)
            d.big = Times.countdown(left); d.arc = span > 1 ? min(1, left / span) : nil
            switch e.kind {
            case .drinkReminder: d.small = "until your next sip"
            case .alarm: d.small = "until \(Times.clock(e.date))"; d.arcColour = Hue.light(e.hue, e.saturation)
            case .timer: d.small = "left"
            }
            return d
        }
        d.big = Times.bare(now); d.small = "Nothing is due"
        return d
    }


    var isDue: Bool { isReachable && session.status?.reminding == true }
    var goal: Int { Int((session.draft ?? session.deviceSettings)?.goalSips ?? 16) }
}

extension Coaster: Equatable { nonisolated static func == (a: Coaster, b: Coaster) -> Bool { a === b } }
