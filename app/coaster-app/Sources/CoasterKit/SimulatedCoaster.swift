import Foundation

public struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@MainActor
public final class SimulatedCoaster: CoasterTransport {
    public enum Model: Sendable { case original, current }

    public enum Effect: Equatable, Sendable {
        case chirp(loudness: UInt8)
        case chirpAgain(loudness: UInt8)
        case vibrate(force: UInt8)
        case findMe(loudness: UInt8)
        case vibrateSoftly(force: UInt8)

        public var percent: UInt8 {
            switch self {
            case .chirp(let p), .chirpAgain(let p), .vibrate(let p), .findMe(let p), .vibrateSoftly(let p): return p
            }
        }
    }

    public var onEvent: ((TransportEvent) -> Void)?
    public var onEffect: ((Effect) -> Void)?
    public let id: UUID
    public var displayName: String { identity == CoasterIdentity.defaultName ? "Demo coaster" : identity }
    public let isDemo = true
    public let model: Model


    public var encryptedWriteDelay: TimeInterval = 0
    public var encryptedWriteError: TransportError?
    public var logStreamLimit: Int?
    public var ignoredWrites: Set<CoasterCharacteristic> = []
    public var inRange = true {
        didSet {
            guard running, inRange != oldValue else { return }
            if inRange { comeIntoReach() } else { lose() }
        }
    }
    public var networksAround: [String] { network.stations.map(\.ssid) }
    public func removeNetworksAround() { network.stations = [] }

    public var personActive = true

    public private(set) var cfg = CoasterSettings()
    private var settingsValue = Data()
    private var statusValue = Data()
    public var mode: CoasterMode { place.isAway ? .away : .atDesk }
    public private(set) var bottle: BottleState = .unknown
    public private(set) var reminding = false
    public private(set) var drinksToday = 0
    public private(set) var log: [LogEntry] = []
    private var reminderStart = Date.distantPast
    private var lastDrink: Date
    private var findsUntil = Date.distantPast
    private var dismissedAt: Date?
    private var drinksBeforeClock = 0
    private var logNext: UInt32 = 0
    private var calibration: (kind: ControlOpcode, due: Date, thenBottle: Bool)?
    private var waitsForBottle = false
    private var liftStart: Date
    private var dayStamp: Int32 = -1
    private var clockOffset: TimeInterval?
    private var bootedAt: Date
    private var chirped = false, vibrated = false
    private var lastChirpSlot = 0

    private var place = SimulatedPlace()
    private var ringer = SimulatedRinger()
    private var timer = SimulatedTimer()
    private var party = SimulatedParty()
    private var network = SimulatedNetwork()
    private var light = SimulatedLight()
    public private(set) var identity = CoasterIdentity.defaultName
    public private(set) var presence = CoasterPresence()
    public private(set) var sharedDay = CoasterSharedDay(localDay: 0, sipsElsewhere: 0)
    public var plan: LightPlan { light.plan }
    public var press: CoasterPress { light.press }
    private var toldPress = CoasterPress()
    private var alarmClock = SimulatedAlarmClock()
    public var alarms: [CoasterAlarm] { alarmClock.list }
    private var timerValue = CoasterTimer.idle.encoded(), lastTimerPush = Date.distantPast
    private var lightValue = Data()
    private var remindersMay = true
    public var awayReason: AwayReason { place.why }
    public var isRinging: Bool { ringer.isOn }

    public private(set) var bottlePresent = true
    private var nextLift: Date?
    private var putDownAt: Date?
    private var forgetful = false
    private var reactAfter: TimeInterval = 40

    private let clock: () -> Date
    private var past: Date?
    private var lastPass: Date
    private var pushAfterwards = false
    private var rng: SplitMix64
    private let timeZone: TimeZone
    private let stateURL: URL?
    private let live: Bool
    private var ticker: Timer?
    private var connecting: DispatchWorkItem?
    private var early: DispatchWorkItem?
    private var running = false
    public private(set) var isLinked = false
    private var lastStatusPush = Date.distantPast
    private let proxEmpty: UInt16 = 310, proxBottle: UInt16 = 2680

    private static let pause: TimeInterval = 120
    private static let longestPause: TimeInterval = 36 * 3600

    public init(model: Model = .current, stateURL: URL? = nil, live: Bool = true, seed: UInt64 = UInt64.random(in: 0...UInt64.max),
                seedHistory: Bool = true, historyDays: Int = 14, id: UUID = UUID(), name: String? = nil, settings: CoasterSettings? = nil,
                press: CoasterPress? = nil, timeZone: TimeZone = .current, now: @escaping () -> Date = Date.init,
                clockOffset deviceOffset: @escaping () -> TimeInterval = ClockWatch.offset) {
        self.model = model
        self.stateURL = stateURL
        self.live = live
        self.id = id
        self.timeZone = timeZone
        let started = deviceOffset()
        clock = {
            let set = deviceOffset() - started
            return abs(set) > 0.5 ? now().addingTimeInterval(-set) : now()
        }
        rng = SplitMix64(seed: seed)
        let start = now()
        (bootedAt, lastDrink, liftStart, lastPass) = (start, start, start, start)
        if !loadState() {
            if let settings { cfg = settings.sanitized() }
            cfg.psEmpty = proxEmpty
            cfg.psBottle = proxBottle
            cfg.tzOffsetMin = Int32(timeZone.secondsFromGMT(for: start) / 60)
            if let name = name.flatMap(CoasterIdentity.clean) { identity = name }
            if let press { light.press = (try? CoasterPress(data: press.encoded())) ?? press }
            if seedHistory { seedBackstory(days: historyDays, seed: seed) }
        }
        settingsValue = cfg.encoded()
        party.powerUp(here: drinksToday, goal: Int(cfg.goalSips))
        bottleTick(start)
        statusValue = makeStatus().encoded()
        _ = followLight(start)
        lightValue = light.packet.encoded()
        toldPress = self.press
        planNextLift()
    }

    private func now() -> Date { past ?? clock() }
    private func catchUp() { if past == nil, clock().timeIntervalSince(lastPass) > Self.pause { tick() } }


    public func supports(_ characteristic: CoasterCharacteristic) -> Bool {
        model == .current || CoasterCharacteristic.required.contains(characteristic)
    }

    public func start() {
        guard !running else { return }
        running = true
        if live { ticker = MainSchedule.every(0.5) { [weak self] in self?.tick() } }
        comeIntoReach()
    }

    private func comeIntoReach() {
        if live || !inRange { onEvent?(.state(.connecting)) }
        guard inRange else { return }
        guard live else { return link() }
        connecting?.cancel()
        connecting = MainSchedule.after(0.6) { [weak self] in
            guard let self, self.running, self.inRange else { return }
            self.link()
        }
    }

    private func link() {
        guard !isLinked else { return }
        catchUp()
        isLinked = true
        let t = now()
        if model == .current {
            if place.clientCame(t) { sitDown(t) }
            publishSettings()
            statusValue = makeStatus().encoded()
            timerValue = timer.state(t).encoded()
            _ = followLight(t)
            lightValue = light.packet.encoded()
        }
        onEvent?(.state(.connected))
        guard isLinked else { return }
        if live { onEvent?(.rssi(-48)) }
        pushStatus()
        if model == .current { pushLight() }
    }

    private func unlink() {
        guard isLinked else { return }
        isLinked = false
        place.clientLeft(now())
    }

    private func lose() {
        connecting?.cancel()
        unlink()
        onEvent?(.state(.connecting))
    }

    public func stop() {
        running = false
        ticker?.invalidate()
        ticker = nil
        connecting?.cancel()
        early?.cancel()
        early = nil
        unlink()
        saveState()
        onEvent?(.state(.idle))
    }

    public func read(_ characteristic: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard isLinked, supports(characteristic) else { return completion(.failure(TransportError.notConnected)) }
        switch characteristic {
        case .settings: completion(.success(settingsValue))
        case .status: completion(.success(statusValue))
        case .timer: completion(.success(timerValue))
        case .lightNow: completion(.success(lightValue))
        case .presence: completion(.success(presence.encoded()))
        case .identity: completion(.success(Data(identity.utf8)))
        case .sharedDay: completion(.success(sharedDay.encoded()))
        case .lightPlan: completion(.success(plan.encoded()))
        case .alarms: completion(.success(CoasterAlarm.encoded(alarms)))
        case .press: completion(.success(press.encoded()))
        case .network:
            if let error = encryptedWriteError { return completion(.failure(error)) }
            completion(.success(network.state.encoded()))
        case .log, .time, .control, .numberedLog: completion(.failure(TransportError.notSupported("reading that value")))
        }
    }

    public func write(_ characteristic: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard isLinked, supports(characteristic) else { return completion(TransportError.notConnected) }
        if characteristic == .status { return completion(TransportError.notSupported("writing that value")) }
        if characteristic.writeNeedsEncryption {
            if let error = encryptedWriteError { return completion(error) }
            if encryptedWriteDelay > 0 {
                MainSchedule.after(encryptedWriteDelay) { [weak self] in
                    guard let self, self.isLinked else { return completion(TransportError.notConnected) }
                    self.onWrite(characteristic, data)
                    completion(nil)
                }
                return
            }
        }
        onWrite(characteristic, data)
        completion(nil)
    }

    private func onWrite(_ characteristic: CoasterCharacteristic, _ data: Data) {
        catchUp()
        if characteristic == .settings && model == .original { settingsValue = data }
        if !ignoredWrites.contains(characteristic) {
            switch characteristic {
            case .settings:
                guard let s = try? CoasterSettings(data: data) else { publishSettings(); break }
                if model == .original { cfg = s } else {
                    var own = s.sanitized()
                    own.psEmpty = cfg.psEmpty; own.psBottle = cfg.psBottle
                    cfg = own
                    own.psEmpty = s.psEmpty; own.psBottle = s.psBottle
                    settingsValue = own.encoded()
                }
            case .time:
                if data.count >= 4 {
                    let r = ByteReader(data)
                    if data.count >= 8, cfg.tzOffsetMin != r.i32(4) { cfg.tzOffsetMin = r.i32(4); publishSettings() }
                    clockOffset = TimeInterval(r.u32(0)) - now().timeIntervalSince1970
                }
            case .control:
                if let op = ControlOpcode(data: data) {
                    switch op {
                    case .calibrateWithBottle, .calibrateEmpty:
                        if model == .current { startCalibration(op) }
                        else if op == .calibrateWithBottle { cfg.psBottle = currentProx(); bottle = .on }
                        else { cfg.psEmpty = currentProx() }
                    case .findMe: chirp(Effect.findMe); findsUntil = now().addingTimeInterval(0.6)
                    case .undoLast:
                        if drinksToday > 0 { drinksToday -= 1; drinksBeforeClock = max(0, drinksBeforeClock - 1) }
                    case .testReminder: if model == .original || (mode == .atDesk && !reminding && !press.isLampOn) { startReminder() }
                    case .turnOn, .turnOff, .offUntilBack:
                        if model == .current, place.command(op) { modeChanged() }
                    case .skipReminder:
                        if model == .current, reminding { stopReminder(); dismissedAt = now() }
                    case .feel(let what):
                        guard model == .current, mode == .atDesk, !reminding, !ringer.isOn, now() >= findsUntil else { break }
                        switch what {
                        case .chirp: if !press.isSilent { chirp(Effect.chirpAgain) }
                        case .vibration: vibrate()
                        }
                    case .hadDrink:
                        if model == .current, mode == .atDesk, !press.isLampOn { stopReminder(); lastDrink = now(); dismissedAt = nil }
                    }
                }
            case .log:
                if data.count >= 2 {
                    let back = Int(ByteReader(data).u16(0))
                    for e in log.suffix(min(back, log.count)).prefix(logStreamLimit ?? Int.max) {
                        onEvent?(.notify(.log, e.encoded()))
                    }
                }
            case .numberedLog:
                if data.count >= 4 {
                    let first = logNext - UInt32(log.count)
                    var from = ByteReader(data).u32(0)
                    if from < first || from > logNext { from = first }
                    let numbered = zip(from..<logNext, log.suffix(Int(logNext - from)))
                    for (n, e) in numbered.prefix(logStreamLimit ?? Int.max) {
                        onEvent?(.notify(.numberedLog, NumberedLogEntry(number: n, entry: e).encoded()))
                    }
                    if Int(logNext - from) <= logStreamLimit ?? Int.max {
                        onEvent?(.notify(.numberedLog, NumberedLogEntry.endMark(next: logNext).encoded()))
                    }
                }
            case .timer:
                if let command = TimerCommand(data: data) {
                    _ = timer.command(command, &ringer, now())
                    if case .start = command, timer.holdsReminders, reminding { remindersMay = false; stopReminder() }
                }
                pushTimer()
            case .presence: if let p = try? CoasterPresence(data: data) { presence = p.sanitized() }
            case .identity: if let name = try? CoasterIdentity.decode(data) { identity = name }
            case .sharedDay:
                if let day = try? CoasterSharedDay(data: data) {
                    sharedDay = day
                    party.tick(here: drinksToday, elsewhere: sipsElsewhere, goal: Int(cfg.goalSips), now())
                }
            case .network:
                if let command = NetworkCommand(data: data) { network.command(command, now()) }
                notify(.network, network.state.encoded())
            case .lightPlan:
                if let new = try? LightPlan(data: data) { light.plan = new }
                notify(.lightPlan, plan.encoded())
            case .alarms:
                if let new = try? CoasterAlarm.list(data: data) { alarmClock.list = new }
                notify(.alarms, CoasterAlarm.encoded(alarms))
            case .lightNow:
                if let new = try? LightHold(data: data) {
                    if case .lamp = new, place.command(.turnOn) { modeChanged() }
                    light.take(new, at: ms(now()))
                }
            case .press:
                if let new = try? CoasterPress(data: data) { light.take(new) }
            case .status:
                break
            }
        }
        refreshLight(now())
        wakeEarlier(now())
        pushStatus()
        saveState()
    }

    private func publishSettings() { if model == .current { settingsValue = cfg.encoded() } }

    private func startCalibration(_ kind: ControlOpcode, thenBottle: Bool = false) {
        waitsForBottle = false
        calibration = (kind, now().addingTimeInterval(1.2), thenBottle)
    }

    private func calibrationTick(_ t: Date) {
        if waitsForBottle, bottlePresent { startCalibration(.calibrateWithBottle) }
        guard let c = calibration, t >= c.due else { return }
        calibration = nil
        let p = currentProx()
        if c.kind == .calibrateEmpty {
            light.flash(.calibrateEmpty, worked: true)
            cfg.psEmpty = p
            if Int(cfg.psBottle) < Int(p) + CoasterProtocol.minCalibrationSpan { cfg.psBottle = 0 }
            bottle = .unknown
            waitsForBottle = c.thenBottle
            publishSettings()
        } else if Int(p) >= Int(cfg.psEmpty) + CoasterProtocol.minCalibrationSpan {
            light.flash(.calibrateWithBottle, worked: true)
            cfg.psBottle = p
            bottle = .on
            publishSettings()
        } else {
            light.flash(.calibrateWithBottle, worked: false)
        }
        pushStatus()
        saveState()
    }


    public func pressButton() {
        catchUp()
        let t = now()
        place.touched(t)
        if ringer.isOn {
            ringer.stop()
            if timer.tick(&ringer, t) { pushTimer() }
        } else if network.tap(t) {
            notify(.network, network.state.encoded())
        } else if reminding {
            stopReminder()
            if model == .current { dismissedAt = t }
        } else if press.isLampOn {
            light.endLamp()
        } else if model == .current, !place.isAway, press.action == .lamp {
            light.startLamp()
        } else if place.tap() {
            modeChanged()
        }
        refreshLight(t)
        wakeEarlier(t)
        pushStatus()
        saveState()
    }

    private func modeChanged() {
        guard place.isAway else { return sitDown(now()) }
        light.endLamp()
        if case .alarm = ringer.who { ringer.stop() }
    }
    private func sitDown(_ t: Date) {
        lastDrink = t
        dismissedAt = nil
        planNextLift()
    }

    public func holdButtonTenSeconds() {
        catchUp()
        if model == .current { return startCalibration(.calibrateEmpty, thenBottle: true) }
        cfg.psEmpty = currentProx()
        saveState()
    }

    public func takeSip(holdingFor seconds: TimeInterval = 4) {
        catchUp()
        guard bottlePresent else { return }
        liftBottle(for: seconds)
    }

    public func liftForLong(_ seconds: TimeInterval? = nil) {
        takeSip(holdingFor: seconds ?? TimeInterval(cfg.maxLiftMs) / 1000 + 60)
    }

    public func powerCycle(breaksLink: Bool = false) {
        catchUp()
        if breaksLink, isLinked { lose() }
        defer { if breaksLink, running { comeIntoReach() } }
        clockOffset = nil
        bootedAt = now()
        lastDrink = now()
        dismissedAt = nil
        reminding = false
        calibration = nil
        waitsForBottle = false
        bottle = .unknown
        ringer = SimulatedRinger()
        timer = SimulatedTimer()
        if timerValue != CoasterTimer.idle.encoded() { pushTimer() }
        sharedDay = CoasterSharedDay(localDay: 0, sipsElsewhere: 0)
        party.powerUp(here: drinksToday, goal: Int(cfg.goalSips))
        if !isLinked { place.restart() }
        network.powerCut(now())
        let (plan, held, press) = (light.plan, light.stored, light.press)
        light = SimulatedLight()
        (light.plan, light.stored, light.press) = (plan, held, press)
        alarmClock.restart()
        settingsValue = cfg.encoded()
        bottleTick(now())
        refreshLight(now())
        pushStatus()
    }


    private var unixNow: UInt32 {
        if let clockOffset { return UInt32(max(0, now().timeIntervalSince1970 + clockOffset)) }
        return UInt32(max(0, now().timeIntervalSince(bootedAt)))
    }
    private var timeValid: Bool { unixNow > CoasterProtocol.validUnixFloor }
    private var localDay: Int32 {
        guard timeValid else { return -1 }
        return Int32((Int64(unixNow) + Int64(cfg.tzOffsetMin) * 60) / 86400)
    }
    private var localHour: Int {
        guard timeValid else { return 12 }
        let local = Int64(unixNow) + Int64(cfg.tzOffsetMin) * 60
        return Int((local % 86400 + 86400) % 86400 / 3600)
    }

    private var isQuiet: Bool { timeValid || model == .original ? cfg.isQuiet(hour: localHour) : cfg.quietStart != cfg.quietEnd }

    private func makeStatus(bottle reported: BottleState? = nil) -> CoasterStatus {
        var s = CoasterStatus()
        s.drinksToday = UInt16(clamping: drinksToday)
        s.goal = cfg.goalSips
        s.modeRaw = mode.rawValue
        s.bottleRaw = (reported ?? bottle).rawValue
        s.reminding = reminding
        s.calibrated = cfg.isCalibrated
        s.prox = currentProx()
        s.lux = 180 &+ UInt16.random(in: 0...8, using: &rng)
        s.sinceDrinkS = UInt32(max(0, now().timeIntervalSince(max(lastDrink, dismissedAt ?? lastDrink))))
        s.unixTime = unixNow
        s.logCount = UInt16(log.count)
        return s
    }

    private func currentProx() -> UInt16 {
        (bottlePresent ? proxBottle : proxEmpty) &+ UInt16.random(in: 0...6, using: &rng)
    }

    private func notify(_ c: CoasterCharacteristic, _ data: Data) { if isLinked { onEvent?(.notify(c, data)) } }

    private func pushStatus(bottle reported: BottleState? = nil) {
        if past != nil { pushAfterwards = true; return }
        statusValue = makeStatus(bottle: reported).encoded()
        lastStatusPush = now()
        notify(.status, statusValue)
    }

    private func pushTimer() {
        if past != nil { pushAfterwards = true; return }
        timerValue = timer.state(now()).encoded()
        lastTimerPush = now()
        notify(.timer, timerValue)
    }

    private func pushLight() {
        if past != nil { pushAfterwards = true; return }
        lightValue = light.packet.encoded()
        notify(.lightNow, lightValue)
    }

    private func pushPress() {
        guard press != toldPress else { return }
        if past != nil { pushAfterwards = true; return }
        toldPress = self.press
        notify(.press, press.encoded())
    }

    private func chirp(_ kind: (UInt8) -> Effect) { if press.isSilent { vibrate() } else { play(kind(press.chirpLoudness)) } }
    private func vibrate() { play(press.isSilent ? .vibrateSoftly(force: press.vibrationForce) : .vibrate(force: press.vibrationForce)) }
    private func play(_ effect: Effect) { if past == nil, effect.percent > 0 { onEffect?(effect) } }

    private func startReminder() {
        reminding = true
        reminderStart = now()
        chirped = false
        vibrated = false
        lastChirpSlot = 0
    }

    private func stopReminder() { reminding = false }

    private func onDrink(liftMs: Int) {
        drinksToday += 1
        if !timeValid { drinksBeforeClock += 1 }
        party.sip(here: drinksToday, goal: Int(cfg.goalSips))
        lastDrink = now()
        dismissedAt = nil
        log.append(LogEntry(t: unixNow, liftMs: UInt16(clamping: liftMs)))
        logNext += 1
        if log.count > CoasterProtocol.logCapacity { log.removeFirst(log.count - CoasterProtocol.logCapacity) }
        if reminding { stopReminder() }
        pushStatus(bottle: model == .original ? .lifted : nil)
        saveState()
    }

    private func bottleTick(_ t: Date) {
        guard cfg.isCalibrated else { return }
        let p = Int(currentProx())
        let span = Int(cfg.psBottle) - Int(cfg.psEmpty)
        let high = Int(cfg.psEmpty) + span * 50 / 100, low = Int(cfg.psEmpty) + span * 30 / 100
        let seen: BottleState = p >= high ? .on : (p <= low ? .lifted : bottle)
        guard seen != bottle else { return }
        let was = bottle
        bottle = seen
        if seen == .lifted {
            liftStart = t
            if ringer.lifted(at: t), timer.tick(&ringer, t) { pushTimer() }
        }
        if seen == .on && was == .lifted {
            let d = t.timeIntervalSince(liftStart) * 1000
            if d >= Double(cfg.minLiftMs) && d <= Double(cfg.maxLiftMs) { onDrink(liftMs: Int(d)) }
            else if d > Double(cfg.maxLiftMs) { lastDrink = t; dismissedAt = nil; if model == .current { stopReminder() } }
        }
        if model == .current { pushStatus() }
    }

    private func liftBottle(for seconds: TimeInterval) {
        bottlePresent = false
        putDownAt = now().addingTimeInterval(seconds)
        nextLift = nil
        bottleTick(now())
    }

    public func tick() {
        let end = clock()
        if end.timeIntervalSince(lastPass) > Self.pause {
            var t = max(lastPass, end.addingTimeInterval(-Self.longestPause))
            while true {
                let moments = [putDownAt, bottlePresent ? nextLift : nil, timer.endsAt].compactMap { $0 }.filter { $0 > t }
                t = min(t.addingTimeInterval(10), moments.min() ?? end)
                guard t < end else { break }
                past = t
                pass(t)
            }
            past = nil
            if pushAfterwards { lastStatusPush = end; lastTimerPush = end }
            pass(end)
            if pushAfterwards {
                pushAfterwards = false
                pushStatus()
                if model == .current {
                    pushTimer()
                    pushPress()
                    notify(.alarms, CoasterAlarm.encoded(alarms))
                    notify(.network, network.state.encoded())
                    pushLight()
                }
                saveState()
            }
        } else {
            pass(end)
        }
        wakeEarlier(end)
    }

    private func wakeEarlier(_ t: Date) {
        guard live, running, model == .current, early == nil else { return }
        let due = [timer.endsAt, light.wakeAt.map { bootedAt.addingTimeInterval(Double($0) / 1000) }].compactMap { $0 }.min()
        guard let left = due?.timeIntervalSince(t), left < 0.5 else { return }
        early = MainSchedule.after(max(left, 0) + 0.005) { [weak self] in
            self?.early = nil
            if self?.running == true { self?.tick() }
        }
    }

    private func pass(_ t: Date) {
        lastPass = t
        if let down = putDownAt, t >= down, !bottlePresent {
            putDownAt = nil
            bottlePresent = true
            planNextLift()
        } else if personActive && bottlePresent && bottle == .on && mode == .atDesk {
            if reminding && forgetful && t.timeIntervalSince(reminderStart) >= reactAfter {
                liftBottle(for: TimeInterval.random(in: 3...8, using: &rng))
            } else if !forgetful, let lift = nextLift, t >= lift {
                liftBottle(for: TimeInterval.random(in: 3...9, using: &rng))
            }
        }

        if model == .current, timer.tick(&ringer, t) { pushTimer() }
        calibrationTick(t)
        if calibration == nil && !waitsForBottle { bottleTick(t) }

        let d = localDay
        if d >= 0 && d != dayStamp {
            dayStamp = d
            drinksToday = model == .current ? drinksBeforeClock : 0
            party.newDay()
            saveState()
        }
        if d >= 0 { drinksBeforeClock = 0 }

        if model == .current { currentReminders(t) } else {
            if !reminding && mode == .atDesk && bottle != .lifted
                && t.timeIntervalSince(max(lastDrink, dismissedAt ?? lastDrink)) > TimeInterval(cfg.intervalMin) * 60 { startReminder() }
            if mode == .away && reminding { stopReminder() }
        }
        if reminding {
            let elapsed = t.timeIntervalSince(reminderStart)
            let quiet = isQuiet, local = localMs(t), mayVibrate = light.mayVibrate(at: local)
            let chirps = cfg.escalate.contains(.buzz) && !quiet && light.mayChirp(at: local) && (mayVibrate || !press.isSilent)
            if !chirped && elapsed > CoasterProtocol.chirpAfterSeconds {
                chirped = true
                if chirps { chirp(Effect.chirp) }
            }
            let slot = Int(elapsed / CoasterProtocol.chirpRepeatSeconds)
            if elapsed > CoasterProtocol.vibrateAfterSeconds && elapsed < CoasterProtocol.reminderGiveUpSeconds
                && slot >= 1 && slot != lastChirpSlot {
                lastChirpSlot = slot
                if chirps { chirp(Effect.chirpAgain) }
            }
            if !vibrated && elapsed > CoasterProtocol.vibrateAfterSeconds {
                vibrated = true
                if cfg.escalate.contains(.vibrate) && !quiet && mayVibrate { vibrate() }
            }
            if elapsed > CoasterProtocol.reminderGiveUpSeconds {
                stopReminder()
                if model == .current { dismissedAt = t; pushStatus() }
            }
        }

        if model == .current { newerRules(t) }
        if past == nil, t.timeIntervalSince(lastStatusPush) >= CoasterProtocol.statusPeriodSeconds { pushStatus() }
    }

    private var reminderDue: Date { max(lastDrink, dismissedAt ?? lastDrink).addingTimeInterval(TimeInterval(cfg.intervalMin) * 60) }

    private func currentReminders(_ t: Date) {
        let wanted = light.mayRemind(at: localMs(t))
        if wanted, !light.remindersOn { stopReminder(); lastDrink = t; dismissedAt = nil }
        let may = wanted && !timer.holdsReminders, closes = remindersMay && !may
        remindersMay = may
        if reminding {
            if place.isAway || closes { stopReminder(); pushStatus() }
        } else if !place.isAway, may, bottle != .lifted, t >= reminderDue {
            startReminder()
            pushStatus()
        }
    }

    private func newerRules(_ t: Date) {
        alarmTick(t)
        let rang = ringer.isOn
        for call in ringer.tick(t, silent: press.isSilent) { if call == .chirp { chirp(Effect.chirp) } else { vibrate() } }
        if timer.tick(&ringer, t) || (rang && !ringer.isOn) { pushTimer() }
        if place.tick(presence, busy: !timer.isIdle || ringer.isOn, t) { modeChanged(); pushStatus(); saveState() }
        let news = network.tick(t)
        for f in news.found { notify(.network, f.encoded()) }
        if news.changed { notify(.network, network.state.encoded()); saveState() }
        party.tick(here: drinksToday, elsewhere: sipsElsewhere, goal: Int(cfg.goalSips), t)
        refreshLight(t)
        guard past == nil else { return }
        if !timer.isIdle, t.timeIntervalSince(lastTimerPush) >= CoasterProtocol.timerPeriodSeconds { pushTimer() }
    }


    public var sipsElsewhere: Int { localDay >= 0 && sharedDay.localDay == localDay ? Int(sharedDay.sipsElsewhere) : 0 }

    private func ms(_ t: Date) -> Int { Int((t.timeIntervalSince(bootedAt) * 1000).rounded()) }
    private func localMs(_ t: Date) -> Int? {
        guard timeValid, let clockOffset else { return nil }
        return Int(((t.timeIntervalSince1970 + clockOffset + Double(cfg.tzOffsetMin) * 60) * 1000).rounded())
    }

    private var ringingAlarm: CoasterAlarm? { if case .alarm(let a) = ringer.who { return a } else { return nil } }

    private func alarmTick(_ t: Date) {
        let (changed, rings) = alarmClock.tick(minute: localMs(t).map(SimulatedWeek.minute), away: place.isAway)
        if let a = rings {
            var flags: TimerFlags = []
            if a.buzz { flags.insert(.buzz) }
            if a.vibrate { flags.insert(.vibrate) }
            if a.liftToStop { flags.insert(.liftToStop) }
            ringer.start(.alarm(a), flags, at: t)
        }
        if changed {
            if past != nil { pushAfterwards = true } else { notify(.alarms, CoasterAlarm.encoded(alarms)) }
            saveState()
        }
    }

    private func followLight(_ t: Date) -> Bool {
        if light.wantsReminders, !light.remindersOn { lastDrink = t; dismissedAt = nil }
        var input = SimulatedLight.Input()
        input.ms = ms(t)
        input.localMs = localMs(t)
        input.away = place.isAway
        input.hue = cfg.hue
        input.progress = Double(drinksToday + sipsElsewhere) / Double(max(1, cfg.goalSips))
        input.lux = 184
        input.waiting = waitsForBottle
        input.party = party.isOn
        input.reminding = reminding && cfg.escalate.contains(.glow)
        if !reminding, !timer.holdsReminders { input.reminderInMs = max(0, Int((reminderDue.timeIntervalSince(t) * 1000).rounded())) }
        input.reminderSpanMs = Int(cfg.intervalMin) * 60_000
        input.timer = timer.state(t)
        input.alarm = ringingAlarm
        light.alarmList = alarms
        let todo = light.tick(input)
        if todo.contains(.restartReminder) { reminding = false; lastDrink = t; dismissedAt = nil }
        if reminding, press.isLampOn || (todo.contains(.dropReminder) && remindersMay) { stopReminder(); pushStatus() }
        if todo.contains(.dropReminder) { remindersMay = false }
        return todo.contains(.notify)
    }
    private func refreshLight(_ t: Date) {
        guard model == .current else { return }
        let hasNews = followLight(t)
        pushPress()
        if hasNews { pushLight() }
    }

    private func planNextLift() {
        forgetful = Double.random(in: 0..<1, using: &rng) < 0.3
        reactAfter = TimeInterval.random(in: 15...100, using: &rng)
        nextLift = now().addingTimeInterval(TimeInterval.random(in: 6 * 60...22 * 60, using: &rng))
        if let past {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let hour = calendar.component(.hour, from: past)
            if hour < 8 || hour >= 22, let morning = calendar.nextDate(after: past, matching: DateComponents(hour: 8, minute: 10), matchingPolicy: .nextTime) {
                forgetful = false
                nextLift = morning.addingTimeInterval(TimeInterval.random(in: 0...3000, using: &rng))
            }
        }
    }


    private func seedBackstory(days: Int, seed: UInt64) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let entries = Backstory.sips(days: days, seed: seed, goal: Int(cfg.goalSips), now: now(), timeZone: timeZone)
        log = Array(entries.suffix(CoasterProtocol.logCapacity))
        drinksToday = entries.filter { calendar.isDate(Date(timeIntervalSince1970: TimeInterval($0.t)), inSameDayAs: now()) }.count
        logNext = UInt32(entries.count)
        dayStamp = Int32((Int64(now().timeIntervalSince1970) + Int64(cfg.tzOffsetMin) * 60) / 86400)
    }

    private struct Saved: Codable {
        var settings: Data
        var log: [[UInt32]]
        var drinksToday: Int
        var dayStamp: Int32
        var away: Bool
        var logNext: UInt32?
        var awayReason: UInt8?
        var name: String?
        var presence: Data?
        var plan: Data?
        var alarms: Data?
        var hold: Data?
        var press: Data?
        var network: SimulatedNetwork.Saved?
    }

    private func loadState() -> Bool {
        guard let stateURL, let data = try? Data(contentsOf: stateURL),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              let settings = try? CoasterSettings(data: saved.settings) else { return false }
        cfg = settings
        log = saved.log.compactMap { $0.count == 3 ? LogEntry(t: $0[0], liftMs: UInt16(clamping: $0[1]), flags: UInt16(clamping: $0[2])) : nil }
        drinksToday = saved.drinksToday
        dayStamp = saved.dayStamp
        place.why = saved.away ? saved.awayReason.flatMap(AwayReason.init(rawValue:)) ?? .button : .atDesk
        logNext = max(saved.logNext ?? 0, UInt32(log.count))
        if let name = saved.name, CoasterIdentity.isValid(name) { identity = name }
        if let p = saved.presence.flatMap({ try? CoasterPresence(data: $0) }) { presence = p.sanitized() }
        if let p = saved.plan.flatMap({ try? LightPlan(data: $0) }) { light.plan = p }
        if let a = saved.alarms.flatMap({ try? CoasterAlarm.list(data: $0) }) { alarmClock.list = a }
        if let h = saved.hold.flatMap({ try? LightLook(data: $0) }) { light.stored = h }
        if let p = saved.press.flatMap({ try? CoasterPress(data: $0) }) { light.press = p }
        if place.isAway { light.endLamp() }
        if let n = saved.network { network.load(n, now()) }
        return true
    }

    private func saveState() {
        guard let stateURL, past == nil else { return }
        let saved = Saved(settings: cfg.encoded(),
                          log: log.map { [$0.t, UInt32($0.liftMs), UInt32($0.flags)] },
                          drinksToday: drinksToday, dayStamp: dayStamp, away: mode == .away,
                          logNext: logNext, awayReason: place.why.rawValue, name: identity, presence: presence.encoded(),
                          plan: plan.encoded(), alarms: CoasterAlarm.encoded(alarms),
                          hold: light.stored?.encoded(), press: press.encoded(), network: network.saved)
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: stateURL, options: .atomic)
    }
}
