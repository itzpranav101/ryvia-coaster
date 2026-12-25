
import Foundation

enum SimulatedWeek {
    static let day = 1440

    static func minute(_ localMs: Int) -> Int { Int((Double(localMs) / 60_000).rounded(.down)) }
    private static func dayNumber(_ minute: Int) -> Int { Int((Double(minute) / Double(day)).rounded(.down)) }
    private static func weekday(_ day: Int) -> Int { ((day + 3) % 7 + 7) % 7 }

    static func lastStart(_ start: Int, _ days: Weekdays, at minute: Int) -> Int? {
        let d = dayNumber(minute)
        for b in 0...7 {
            let t = (d - b) * day + start
            if days.contains(day: weekday(d - b)), t <= minute { return t }
        }
        return nil
    }
    static func nextStart(_ start: Int, _ days: Weekdays, after minute: Int) -> Int? {
        let d = dayNumber(minute)
        for b in 0...7 {
            let t = (d + b) * day + start
            if days.contains(day: weekday(d + b)), t > minute { return t }
        }
        return nil
    }
    static func period(_ plan: LightPlan, at minute: Int?) -> (index: Int, since: Int?) {
        var best = 0, since: Int?
        if let minute {
            for (i, p) in plan.periods.enumerated() {
                if let s = lastStart(Int(p.startMinute), p.weekdays, at: minute), s > since ?? .min { (best, since) = (i, s) }
            }
        }
        return (best, since)
    }
    static func next(_ a: CoasterAlarm, after minute: Int) -> Int? {
        a.isOn ? nextStart(Int(a.minute), a.once && a.weekdays.isEmpty ? .everyDay : a.weekdays, after: minute) : nil
    }
}

struct SimulatedAlarmClock {
    var list: [CoasterAlarm] = []
    private var seen: Int?

    mutating func tick(minute: Int?, away: Bool) -> (changed: Bool, rings: CoasterAlarm?) {
        guard let minute else { seen = nil; return (false, nil) }
        let was = seen
        if was == nil || minute > was! || was! - minute > 2 { seen = minute }
        guard let was, minute > was else { return (false, nil) }
        var changed = false, best = Int.min, hit: CoasterAlarm?
        for i in list.indices {
            guard let t = SimulatedWeek.next(list[i], after: was), t <= minute else { continue }
            if t > best { best = t; hit = list[i] }
            if list[i].once { list[i].isOn = false; changed = true }
        }
        return (changed, best > minute - 2 && !away ? hit : nil)
    }
    mutating func restart() { seen = nil }
}

struct SimulatedLight {
    struct Input {
        var ms = 0
        var localMs: Int?
        var away = false
        var hue: UInt8 = 140
        var progress = 0.0
        var lux = 300.0
        var waiting = false
        var party = false
        var reminding = false
        var reminderInMs: Int?
        var reminderSpanMs = 0
        var timer = CoasterTimer.idle
        var alarm: CoasterAlarm?
    }
    struct Todo: OptionSet {
        let rawValue: Int
        static let notify = Todo(rawValue: 1), restartReminder = Todo(rawValue: 2), dropReminder = Todo(rawValue: 4)
    }

    private(set) var packet = LightNow(source: .dark, look: .dark, share: 0)
    private(set) var remindersOn = true
    var plan = LightPlan() { didSet { fresh = true } }
    var press = CoasterPress()

    private static let arriveMs = 1200, quickMs = 250, fadeMs = 300, glideMs = 900, flashMs = 1000
    private static let previewMs = 10_000, tellGapMs = 100, tellMs = 5000, oldMs = 1 << 29

    private var preview: LightLook?, previewAt = 0
    private var held: (look: LightLook, untilNextPeriod: Bool)?
    private var flashes: [LightLook] = [], flashAt: Int?
    private var fresh = true, ticked = false, dirty = true
    private var period: Int?, started: Int?, lastMinute: Int? = .min, periodReminds = true
    private var room = 1.0, lastTick: Int?, told = -5000
    private var changedAt = -(1 << 29), share = 0.0, shareAt = 0
    private var waitKind: NextEventKind?, waitFor = 0, waitFrom = 0, waitShare = 0.0
    private var waitHue: UInt8 = 0, waitSat: UInt8 = 0, waitIn = 0, waitSpan = 0
    private var sent: LightNow?, sentDue = 0
    private var isHeldBack = false
    private var showsLamp = false


    mutating func take(_ hold: LightHold, at ms: Int) {
        if case .preview(let look) = hold { preview = look; previewAt = ms; return }
        preview = nil
        switch hold {
        case .plan, .preview: held = nil
        case .untilNextPeriod(let look): held = (look, true)
        case .always(let look): held = (look, false)
        case .lamp(let look):
            if let look { press.lamp = look }
            return startLamp()
        }
        endLamp()
    }
    mutating func take(_ new: CoasterPress) { let isLampOn = press.isLampOn; press = new; press.isLampOn = isLampOn }
    mutating func startLamp() { press.isLampOn = true; held = nil }
    mutating func endLamp() { press.isLampOn = false }
    var stored: LightLook? {
        get { held.flatMap { $0.untilNextPeriod ? nil : $0.look } }
        set { held = newValue.map { ($0, false) } }
    }
    mutating func flash(_ kind: ControlOpcode, worked: Bool) {
        let look = !worked ? LightLook(hue: 0, saturation: 255, level: 80)
            : kind == .calibrateEmpty ? LightLook(hue: 0, saturation: 0, level: 40) : LightLook(hue: 113, saturation: 255, level: 60)
        flashes = flashAt == nil ? [look] : [flashes[0], look]
    }

    var wantsReminders: Bool { periodReminds && !press.isLampOn }

    func mayRemind(at localMs: Int?) -> Bool { period(at: localMs)?.remindersOn ?? true && !press.isLampOn }
    func mayChirp(at localMs: Int?) -> Bool { period(at: localMs)?.chirps ?? true }
    func mayVibrate(at localMs: Int?) -> Bool { period(at: localMs)?.vibrates ?? true }
    private func period(at localMs: Int?) -> LightPeriod? {
        plan.isOn ? plan.periods[SimulatedWeek.period(plan, at: localMs.map(SimulatedWeek.minute)).index] : nil
    }


    mutating func tick(_ input: Input) -> Todo {
        var todo: Todo = []
        let now = input.ms, minute = input.localMs.map(SimulatedWeek.minute)
        if fresh || minute != lastMinute {
            let (i, since) = SimulatedWeek.period(plan, at: minute)
            if !fresh, plan.isOn, let started, let since, since > started, held?.untilNextPeriod == true { held = nil }
            (started, period, lastMinute, fresh) = (since, plan.isOn ? i : nil, minute, false)
            periodReminds = !plan.isOn || plan.periods[i].remindersOn
        }
        let on = wantsReminders
        if ticked && on != remindersOn { todo.insert(on ? .restartReminder : .dropReminder) }
        (remindersOn, ticked) = (on, true)
        if preview != nil, now - previewAt >= Self.previewMs { preview = nil }

        let bright = RingModel.room(lux: input.lux), step = lastTick.map { Double(max(0, now - $0)) * 0.0002 } ?? 1e9
        lastTick = now
        if abs(bright - room) <= step || (packet.source == .dark && now - changedAt > Self.arriveMs) { room = bright }
        else { room += bright > room ? step : -step }

        findNext(input, minute)
        show(input)

        packet.coasterMs = Self.cut(now)
        packet.period = period
        packet.room = UInt8(clamping: Int((room * 255).rounded()))
        if changed(now) { dirty = true }
        if (dirty && now - told >= Self.tellGapMs) || now - told >= Self.tellMs {
            (dirty, told) = (false, now)
            todo.insert(.notify)
        }
        return todo
    }

    var wakeAt: Int? {
        var times: [Int] = []
        if dirty { times.append(told + Self.tellGapMs) }
        if isHeldBack { times.append(changedAt + arrivalMs) }
        if preview != nil { times.append(previewAt + Self.previewMs) }
        if let flashAt { times.append(flashAt + Self.flashMs) }
        return times.min()
    }

    private static func cut(_ ms: Int) -> UInt32 { UInt32(truncatingIfNeeded: ms) }

    private func periodColour(_ settingsHue: UInt8) -> (UInt8, UInt8) {
        guard let period, plan.periods.indices.contains(period) else { return (settingsHue, 230) }
        return (plan.periods[period].look.hue, plan.periods[period].look.saturation)
    }
    private func alarmColour(_ a: CoasterAlarm, _ settingsHue: UInt8) -> (UInt8, UInt8) {
        a.usesPeriodColour ? periodColour(settingsHue) : (a.hue, a.saturation)
    }
    private func reminderColour(_ settingsHue: UInt8) -> (UInt8, UInt8) {
        plan.isOn && plan.alert.ownColour ? (plan.alert.hue, plan.alert.saturation) : periodColour(settingsHue)
    }
    var alarmList: [CoasterAlarm] = []

    private mutating func findNext(_ input: Input, _ minute: Int?) {
        let reminder = input.away || !remindersOn || input.reminding ? nil : input.reminderInMs
        var at = Int.max, alarm: CoasterAlarm?
        if let minute, !input.away {
            for a in alarmList { if let t = SimulatedWeek.next(a, after: minute), t < at { (at, alarm) = (t, a) } }
        }
        let local = input.localMs ?? 0, alarmIn = alarm == nil ? nil : at * 60_000 - local
        if let reminder, reminder <= alarmIn ?? .max {
            (waitKind, waitIn, waitSpan) = (.drinkReminder, reminder, max(input.reminderSpanMs, reminder))
            (waitHue, waitSat) = reminderColour(input.hue)
        } else if let alarm, let alarmIn {
            if waitKind != .alarm || waitFor != at || waitFrom > local { (waitFor, waitFrom) = (at, local) }
            (waitKind, waitIn, waitSpan) = (.alarm, alarmIn, at * 60_000 - waitFrom)
            (waitHue, waitSat) = alarmColour(alarm, input.hue)
        } else {
            (waitKind, waitIn, waitSpan, waitHue, waitSat) = (nil, 0, 0, 0, 0)
        }
        waitShare = waitSpan > 0 ? Double(waitIn) / Double(waitSpan) : 0
        let left = Int((input.timer.remaining * 1000).rounded())
        if input.timer.phase == .running, waitKind == nil || left <= waitIn {
            packet.nextKind = .timer
            packet.nextInMs = Self.positive(left)
            packet.nextSpanMs = Self.positive(Int((input.timer.total * 1000).rounded()))
            (packet.nextHue, packet.nextSaturation) = (input.timer.hue, 230)
        } else {
            packet.nextKind = waitKind
            packet.nextInMs = Self.positive(waitIn)
            packet.nextSpanMs = Self.positive(waitSpan)
            (packet.nextHue, packet.nextSaturation) = (waitHue, waitSat)
        }
        if packet.nextKind != nil, packet.nextInMs == 0 { packet.nextInMs = 1 }
    }
    private static func positive(_ v: Int) -> UInt32 { UInt32(clamping: v) }

    private struct Want { var source: LightSource, look: LightLook, pattern = AlertPattern.breathe, alarm: UInt8? = nil, isLamp = false }

    private func wanted(_ input: Input) -> Want {
        func call(_ source: LightSource, _ colour: (UInt8, UInt8), _ pattern: AlertPattern, _ id: UInt8? = nil) -> Want {
            Want(source: source, look: LightLook(effect: .breathe, hue: colour.0, saturation: colour.1), pattern: pattern, alarm: id)
        }
        func still(_ look: LightLook) -> LightLook {
            var look = look
            if look.isArc { look.speed = .normal }
            return look
        }
        let pattern = plan.isOn ? plan.alert.pattern : .breathe, timer = input.timer
        if let flash = flashes.first { return Want(source: .calibration, look: flash) }
        if input.waiting { return Want(source: .calibration, look: LightLook(effect: .breathe, hue: 0, saturation: 0)) }
        if let a = input.alarm { return call(.alarmRinging, alarmColour(a, input.hue), a.pattern, a.id) }
        if timer.phase == .ringing { return call(.timerRinging, (timer.hue, 230), pattern) }
        if let preview { return Want(source: .live, look: still(preview)) }
        if press.isLampOn && !input.away { return Want(source: .live, look: press.lamp, isLamp: true) }
        if input.reminding && !input.away { return call(.drinkReminder, reminderColour(input.hue), pattern) }
        if timer.phase != .idle {
            let speed: LightSpeed = timer.phase == .paused ? .calm : timer.remaining <= 10 && packet.nextKind == .timer ? .lively : .normal
            return Want(source: .timer, look: LightLook(effect: .countdown, hue: timer.hue, saturation: 230, speed: speed))
        }
        if input.away { return Want(source: .dark, look: .dark) }
        if input.party { return Want(source: .goalParty, look: LightLook(effect: .drift, hue: 0, saturation: 255, hue2: 128, speed: .lively)) }
        if let held { return Want(source: .live, look: still(held.look)) }
        if let period, plan.periods.indices.contains(period) { return Want(source: .plan, look: still(plan.periods[period].look)) }
        return Want(source: .gauge, look: .gauge(hue: input.hue))
    }

    private static func isSpecial(_ s: LightSource) -> Bool { (LightSource.timerRinging.rawValue...LightSource.calibration.rawValue).contains(s.rawValue) }
    private var glides: Bool {
        packet.look == packet.before && packet.look.isArc && packet.patternByte == 255 && packet.shareUnits > 0 && packet.beforeShareUnits > 0
            && !Self.isSpecial(packet.source)
    }
    private var arrivalMs: Int {
        if Self.isSpecial(packet.source) { return Self.fadeMs }
        switch packet.arrival {
        case .afterAlert, .after: return packet.look.isDark ? Self.fadeMs : Self.arriveMs
        case .quick: return Self.quickMs
        case .flow: return glides ? Self.glideMs : Self.arriveMs
        }
    }

    private mutating func show(_ input: Input) {
        let now = input.ms
        if let at = flashAt, now - at >= Self.flashMs {
            flashAt = nil
            flashes.removeFirst()
        }
        var want = wanted(input)
        let was = packet.source, wasSpecial = Self.isSpecial(was), special = Self.isSpecial(want.source)
        let flashesAgain = !flashes.isEmpty && flashAt == nil
        let same = !flashesAgain && want.look == packet.look && wasSpecial == special
            && (!special || (want.source == was && (!want.source.isAlert || (want.pattern.rawValue == packet.patternByte && want.alarm == packet.alarmID))))
        let age = now - changedAt
        var busy = age < arrivalMs
        isHeldBack = false
        if same {
            packet.source = want.source
            packet.alarmID = want.alarm
            showsLamp = want.isLamp
        } else {
            let live = want.source == .live && (preview != nil || (want.isLamp && showsLamp))
            if busy, live, packet.patternByte == 254, !wasSpecial, !want.look.isDark, packet.look.effect == want.look.effect,
               packet.look.speed == want.look.speed, packet.before.effect == packet.look.effect, packet.before.speed == packet.look.speed,
               !packet.look.isDark, !packet.before.isDark,
               packet.look.isEven || Self.near(packet.before, packet.look) {
                let x = min(1, Double(max(0, age)) / Double(Self.quickMs))
                packet.look = Self.between(packet.before, packet.look, x * (2 - x))
                busy = false
            }
            if busy { isHeldBack = true } else {
                if wasSpecial && special { want = Want(source: .dark, look: .dark) }
                let nowSpecial = Self.isSpecial(want.source)
                packet.before = packet.look
                packet.beforeShareUnits = Self.small(share)
                packet.look = want.look
                packet.patternByte = want.source.isAlert ? want.pattern.rawValue : nowSpecial ? 255
                    : wasSpecial ? (was.isAlert ? packet.patternByte : 240 + was.rawValue)
                    : live || (want.source == .timer && was == .timer) ? 254 : 255
                packet.source = want.source
                packet.alarmID = want.alarm
                showsLamp = want.isLamp
                changedAt = now
                busy = false
                share = target(input)
                if want.source == .calibration, !flashes.isEmpty { flashAt = now }
                if wasSpecial && special { isHeldBack = true }
            }
        }
        let goal = target(input)
        let byItself = packet.look.effect == .countdown && packet.nextSpanMs > 0 ? 1.5 * Double(now - shareAt) / Double(packet.nextSpanMs) : 0
        if !packet.look.isArc { share = 0 } else if abs(goal - share) <= 0.002 + byItself { share = goal } else if !busy || glides {
            if now > changedAt {
                packet.shareUnits = Self.units(share)
                packet.beforeShareUnits = Self.small(shown(now))
                packet.before = packet.look
                packet.patternByte = 255
                changedAt = now
            }
            share = goal
        }
        shareAt = now
        packet.shareUnits = Self.units(share)
        if now - changedAt > 2 * Self.oldMs {
            changedAt = now - Self.oldMs
            packet.before = packet.look
            if !packet.source.isAlert { packet.patternByte = 255 }
        }
        packet.changedAtMs = Self.cut(changedAt)
    }

    private func target(_ input: Input) -> Double {
        if packet.look.effect == .progress { return min(max(input.progress, 0), 1) }
        guard packet.source == .timer else { return waitShare }
        return input.timer.total > 0 ? max(input.timer.remaining, 0.001) / input.timer.total : 0
    }
    private static func units(_ s: Double) -> UInt16 { s <= 0 ? 0 : s >= 1 ? 65535 : max(1, UInt16(s * 65535 + 0.01)) }
    private static func small(_ s: Double) -> UInt8 { s <= 0 ? 0 : s >= 1 ? 255 : max(1, UInt8((s * 255).rounded())) }
    private func shown(_ now: Int) -> Double {
        guard glides, now - changedAt < Self.glideMs else { return share }
        let x = Double(now - changedAt) / Double(Self.glideMs), from = packet.beforeShare
        return from + (share - from) * x * x * (3 - 2 * x)
    }

    private static func near(_ x: LightLook, _ y: LightLook) -> Bool {
        let pair = y.effect.hasSecondHue && !y.isEven
        func way(_ l: LightLook) -> Int { Int(Int8(bitPattern: l.hue &- l.hue2)) }
        return abs(Int(Int8(bitPattern: x.hue &- y.hue))) <= (y.effect == .rainbow || pair ? 12 : 24) && abs(Int(x.saturation) - Int(y.saturation)) <= 40 && abs(Int(x.level) - Int(y.level)) <= 20
            && (!pair || abs(Int(Int8(bitPattern: x.hue2 &- y.hue2))) <= 12)
            && (y.effect != .lava || (abs(way(x)) < 120 && abs(way(y)) < 120 && abs(way(x) - way(y)) <= 24))
    }

    private static func between(_ x: LightLook, _ y: LightLook, _ q: Double) -> LightLook {
        func part(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * q).rounded()) }
        func round(_ a: UInt8, _ b: UInt8) -> UInt8 {
            let d = Double(Int8(bitPattern: b &- a))
            return UInt8(truncatingIfNeeded: Int((Double(a) + d * q).rounded()))
        }
        var out = y
        out.hue = round(x.hue, y.hue)
        out.hue2 = round(x.hue2, y.hue2)
        out.saturation = part(x.saturation, y.saturation)
        out.level = max(1, part(x.level, y.level))
        return out
    }

    private mutating func changed(_ now: Int) -> Bool {
        let due = now + Int(packet.nextInMs)
        guard let old = sent else { sent = packet; sentDue = due; return true }
        let news = packet.source != old.source || packet.period != old.period || packet.look != old.look || packet.changedAtMs != old.changedAtMs
            || packet.patternByte != old.patternByte || packet.alarmID != old.alarmID || packet.nextKind != old.nextKind
            || packet.nextSpanMs != old.nextSpanMs || packet.nextHue != old.nextHue || packet.nextSaturation != old.nextSaturation
            || (packet.nextKind != nil && abs(due - sentDue) > 1500)
        if news { sent = packet; sentDue = due }
        return news
    }
}

private extension LightLook {
    var isArc: Bool { effect == .progress || effect == .countdown }
    var isEven: Bool { effect == .steady || effect == .breathe || effect == .drift }
}
