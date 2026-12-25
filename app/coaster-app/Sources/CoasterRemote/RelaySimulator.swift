import CoasterKit
import Foundation

struct CommandGate {
    enum Refusal: Error, Equatable {
        case otherTopic, malformed, notAuthentic
        case notAllowed, wrongLength
        case expired, clockNotSet, notNewer
    }

    let topics: RelayTopics
    private let key: RelayKey
    private(set) var lastCounters: [UInt8: UInt64] = [:]

    init(key: RelayKey) { self.key = key; topics = RelayTopics(key) }

    mutating func take(_ m: RelayMessage, unixNow: TimeInterval?) -> Result<(CoasterCharacteristic, Data), Refusal> {
        let code: UInt8, isWanted: Bool
        switch topics.kind(of: m.topic) {
        case .wanted(let c): (code, isWanted) = (c, true)
        case .action(let c): (code, isWanted) = (c, false)
        case .state, .log, nil: return .failure(.otherTopic)
        }
        let text: Data
        do { text = try SealedBox.open(m.payload, topic: m.topic, with: key.toCoaster) }
        catch { return .failure(error as? SealedBox.Failure == .notAuthentic ? .notAuthentic : .malformed) }
        guard let command = RelayCommand(data: text) else { return .failure(.wrongLength) }
        guard let c = CoasterCharacteristic(code: code) else { return .failure(.notAllowed) }
        guard let kind = RelayCommand.kind(of: c, command.bytes) else { return .failure(.notAllowed) }
        guard isWanted == (kind == .wanted), isWanted || command.notAfter != 0 else { return .failure(.notAllowed) }
        if command.notAfter != 0 {
            guard let unixNow else { return .failure(.clockNotSet) }
            guard unixNow.rounded(.down) <= TimeInterval(command.notAfter) else { return .failure(.expired) }
        }
        guard command.counter > lastCounters[code] ?? 0 else { return .failure(.notNewer) }
        lastCounters[code] = command.counter
        return .success((c, command.bytes))
    }

    mutating func changedHere(_ c: CoasterCharacteristic, unixMs: UInt64) -> Bool {
        let made = unixMs - min(unixMs, RelayState.margin)
        guard made > lastCounters[c.code] ?? 0 else { return false }
        lastCounters[c.code] = made
        return true
    }

    static func isTaken(_ c: CoasterCharacteristic, _ bytes: Data) -> Bool {
        guard RelayCommand.kind(of: c, bytes) == .wanted else { return false }
        switch c {
        case .control: return true
        case .settings: return (try? CoasterSettings(data: bytes)) != nil
        case .presence: return (try? CoasterPresence(data: bytes)) != nil
        case .identity: return (try? CoasterIdentity.decode(bytes)) != nil
        case .lightPlan: return (try? LightPlan(data: bytes)) != nil
        case .alarms: return (try? CoasterAlarm.list(data: bytes)) != nil
        case .lightNow: return (try? LightHold(data: bytes)) != nil
        case .press: return (try? CoasterPress(data: bytes)) != nil
        case .status, .log, .time, .timer, .sharedDay, .numberedLog, .network: return false
        }
    }
}

@MainActor
public final class RelaySimulator {
    public let coaster: SimulatedCoaster
    public var bluetooth: CoasterTransport { nearby }

    public var isNear = true { didSet { if isNear != oldValue { nearby.reachChanged() } } }
    public var isOnline = true {
        didSet {
            guard isOnline != oldValue, running, coaster.isLinked else { return }
            if isOnline { bus.start() } else { bus.stop() }
        }
    }
    public var hasTimeServer = true
    var countsOwnChanges = true

    private(set) var refusals: [CommandGate.Refusal] = []
    var lastCounters: [UInt8: UInt64] { gate.lastCounters }
    private(set) var carriedOut: [(CoasterCharacteristic, Data)] = []

    struct Timing {
        var gap: TimeInterval = 1
        var beat: TimeInterval = 60
        var connect: TimeInterval = 0.6
    }

    private let bus: RelayBus
    private let key: RelayKey
    private var gate: CommandGate
    private let timing: Timing
    private let now: () -> Date
    private lazy var nearby = NearbyLink(self, delay: timing.connect)
    private var running = false
    private var lastCounter: UInt64 = 0
    private var lastShown: [UInt8: Data] = [:]
    private var lastSent = -Double.infinity
    private var sendWork: DispatchWorkItem?
    private var logAnswer: [Data]?

    private var writes = 0
    private var wasAway: Bool, wasLamp: Bool

    private var aloneSince: Date
    private var somebodyWasHere = false
    private var hasLeftSinceOff = true
    private var wentAwayByItself = false

    public convenience init(coaster: SimulatedCoaster, key: RelayKey, bus: RelayBus) {
        self.init(coaster: coaster, key: key, bus: bus, timing: Timing(), now: Date.init)
    }

    init(coaster: SimulatedCoaster, key: RelayKey, bus: RelayBus, timing: Timing, now: @escaping () -> Date) {
        self.coaster = coaster
        self.key = key
        self.bus = bus
        self.timing = timing
        self.now = now
        gate = CommandGate(key: key)
        aloneSince = now()
        wasAway = coaster.mode == .away
        wasLamp = coaster.press.isLampOn
    }

    public func start() {
        guard !running else { return }
        running = true
        coaster.onEvent = { [weak self] in self?.fromCoaster($0) }
        bus.onStatus = { [weak self] status in
            guard status == .online else { return }
            self?.setClock()
            self?.publishSoon()
        }
        bus.onMessage = { [weak self] in self?.fromRelay($0) }
        bus.subscribe([gate.topics.allWanted, gate.topics.allActions])
        coaster.start()
    }

    public func stop() {
        guard running else { return }
        running = false
        sendWork?.cancel()
        sendWork = nil
        bus.stop()
        coaster.stop()
        coaster.onEvent = nil
    }


    private func fromCoaster(_ event: TransportEvent) {
        switch event {
        case .state(let state):
            if state.isConnected, isOnline { bus.start() }
        case .rssi:
            nearby.pass(event)
        case .notify(.numberedLog, let entry) where logAnswer != nil:
            logAnswer?.append(entry)
        case .notify(let c, _):
            nearby.pass(event)
            if c == .status { noticeButton(); goAwayWhenAlone(); setClock() }
            if shown() != lastShown { publishSoon() }
        }
    }

    private func value(_ c: CoasterCharacteristic) -> Data? {
        var bytes: Data?
        coaster.read(c) { bytes = try? $0.get() }
        return bytes
    }

    private static let blocks: [CoasterCharacteristic] = [.settings, .status, .timer, .presence, .identity, .lightPlan, .alarms, .lightNow, .press]

    private func shown() -> [UInt8: Data] {
        var out: [UInt8: Data] = [255: Data([awayReason.rawValue])]
        for c in Self.blocks {
            guard var bytes = value(c) else { continue }
            switch c {
            case .status where bytes.count == 22: for i in Array(8..<20) { bytes[i] = 0 }
            case .timer where bytes.count == 12 && bytes[0] == TimerPhase.running.rawValue: for i in 8..<12 { bytes[i] = 0 }
            case .lightNow where bytes.count == 40: for i in Array(0..<4) + Array(24..<34) + [37, 38] { bytes[i] = 0 }
            default: break
            }
            out[c.code] = bytes
        }
        return out
    }

    private var awayReason: AwayReason { wentAwayByItself && coaster.awayReason == .untilBack ? .presence : coaster.awayReason }
    private var status: CoasterStatus? { value(.status).flatMap { try? CoasterStatus(data: $0) } }

    private func setClock() {
        guard hasTimeServer, bus.status == .online, coaster.isLinked, status?.clockIsSet == false else { return }
        coaster.write(.time, TimeSync.encode(unix: UInt32(max(0, now().timeIntervalSince1970)), tzOffsetMin: coaster.cfg.tzOffsetMin)) { _ in }
    }


    private func publishSoon() {
        guard sendWork == nil else { return }
        let wait = max(0, lastSent + timing.gap - ProcessInfo.processInfo.systemUptime)
        sendWork = MainSchedule.after(wait) { [weak self] in
            self?.sendWork = nil
            self?.publishState()
        }
    }

    private func publishState() {
        guard running, bus.status == .online, coaster.isLinked, let status else { return }
        lastSent = ProcessInfo.processInfo.systemUptime
        lastShown = shown()
        var state = RelayState(counter: freshCounter(status))
        state.awayReason = awayReason.rawValue
        state.bluetoothClients = nearby.isUp ? 1 : 0
        state.wifiRssi = -55
        state.lastCounters = gate.lastCounters
        for c in Self.blocks { state[c] = value(c) }
        send(state.encoded(), on: gate.topics.state, retained: true)
        MainSchedule.after(timing.beat) { [weak self] in
            guard let self, ProcessInfo.processInfo.systemUptime >= self.lastSent + self.timing.beat - 0.01 else { return }
            self.publishState()
        }
    }

    private func freshCounter(_ status: CoasterStatus) -> UInt64 {
        let clock = status.clockIsSet ? now().unixMs : UInt64(status.unixTime) * 1000
        lastCounter = clock > lastCounter || lastCounter - clock > 60_000 ? clock : lastCounter + 1
        return lastCounter
    }

    private func send(_ text: Data, on topic: String, retained: Bool) {
        guard let sealed = try? SealedBox.seal(text, topic: topic, with: key.fromCoaster) else { return }
        bus.publish(RelayMessage(topic: topic, payload: sealed, retained: retained), .acknowledged) { _ in }
    }


    private func fromRelay(_ m: RelayMessage) {
        guard running, coaster.isLinked, let status, !m.payload.isEmpty else { return }
        switch gate.take(m, unixNow: status.clockIsSet ? now().timeIntervalSince1970 : nil) {
        case .failure(let why):
            refusals.append(why)
        case .success(let (c, bytes)):
            carriedOut.append((c, bytes))
            if c == .numberedLog { sendLog(bytes) } else if let look = lampTooLate(c, bytes) {
                write(.lightNow, LightHold.plan.encoded(), from: .relay) { _ in }
                var press = coaster.press
                if let look { press.lamp = look; write(.press, press.encoded(), from: .relay) { _ in } }
            } else { write(c, bytes, from: .relay) { _ in } }
            publishSoon()
        }
    }

    private func lampTooLate(_ c: CoasterCharacteristic, _ bytes: Data) -> LightLook?? {
        guard c == .lightNow, coaster.mode == .away, gate.lastCounters[c.code] ?? 0 < gate.lastCounters[CoasterCharacteristic.control.code] ?? 0,
              case .lamp(let look)? = try? LightHold(data: bytes) else { return nil }
        return .some(look)
    }

    private func sendLog(_ request: Data) {
        logAnswer = []
        coaster.write(.numberedLog, request) { _ in }
        var entries = (logAnswer ?? [])[...]
        logAnswer = nil
        guard let status else { return }
        while !entries.isEmpty {
            send(RelayLog(counter: freshCounter(status), entries: Array(entries.prefix(RelayLog.maxEntries))).encoded(), on: gate.topics.log, retained: false)
            entries = entries.dropFirst(RelayLog.maxEntries)
        }
    }


    fileprivate enum Source { case bluetooth, relay, itself }

    fileprivate func write(_ c: CoasterCharacteristic, _ bytes: Data, from source: Source, completion: @escaping (Error?) -> Void) {
        if c == .control {
            wentAwayByItself = false
            if bytes == ControlOpcode.offUntilBack.encoded { hasLeftSinceOff = !nearby.isUp }
        }
        writes += 1
        coaster.write(c, bytes) { [weak self] error in
            if let self {
                self.writes -= 1
                let change = self.ownChange()
                if source != .relay {
                    if error == nil, !self.coaster.ignoredWrites.contains(c), CommandGate.isTaken(c, bytes) { self.changedHere(c) }
                    if change == .place ? c != .control : change == .lamp && self.wasLamp { self.changedHere(.control) }
                }
            }
            completion(error)
        }
    }

    private func changedHere(_ c: CoasterCharacteristic) {
        guard countsOwnChanges, status?.clockIsSet == true, gate.changedHere(c, unixMs: now().unixMs) else { return }
        publishSoon()
    }

    private enum OwnChange { case place, lamp }
    private func ownChange() -> OwnChange? {
        let isAway = coaster.mode == .away, isLamp = coaster.press.isLampOn
        defer { (wasAway, wasLamp) = (isAway, isLamp) }
        return isAway != wasAway ? .place : isLamp != wasLamp ? .lamp : nil
    }

    private func noticeButton() {
        guard writes == 0, let change = ownChange() else { return }
        if change == .lamp { changedHere(.lightNow) }
        changedHere(.control)
    }

    fileprivate func clientCame() {
        somebodyWasHere = true
        if coaster.awayReason == .untilBack, hasLeftSinceOff || wentAwayByItself { write(.control, ControlOpcode.turnOn.encoded, from: .itself) { _ in } }
        publishSoon()
    }

    fileprivate func clientLeft() {
        aloneSince = now()
        hasLeftSinceOff = true
        publishSoon()
    }

    private func goAwayWhenAlone() {
        let p = coaster.presence
        guard p.enabled, somebodyWasHere, !nearby.isUp, coaster.mode == .atDesk, !coaster.isRinging,
              value(.timer).map({ $0.first == TimerPhase.idle.rawValue }) ?? true,
              now().timeIntervalSince(aloneSince) >= Double(p.minutes) * 60 else { return }
        write(.control, ControlOpcode.offUntilBack.encoded, from: .itself) { _ in }
        wentAwayByItself = true
    }
}

@MainActor
private final class NearbyLink: CoasterTransport {
    var onEvent: ((TransportEvent) -> Void)?
    var displayName: String { simulator?.coaster.displayName ?? CoasterProtocol.advertisedName }
    let isDemo = true
    private(set) var isUp = false
    private weak var simulator: RelaySimulator?
    private let delay: TimeInterval
    private var wanted = false
    private var connecting: DispatchWorkItem?

    init(_ simulator: RelaySimulator, delay: TimeInterval) { self.simulator = simulator; self.delay = delay }

    func supports(_ c: CoasterCharacteristic) -> Bool { isUp && simulator?.coaster.supports(c) == true }

    func start() {
        guard !wanted else { return }
        wanted = true
        reachChanged()
    }

    func stop() {
        wanted = false
        leave()
        onEvent?(.state(.idle))
    }

    func reachChanged() {
        guard wanted else { return }
        leave()
        onEvent?(.state(.connecting))
        guard simulator?.isNear == true else { return }
        connecting = MainSchedule.after(delay) { [weak self] in
            guard let self, let simulator = self.simulator else { return }
            guard simulator.coaster.isLinked else { return self.reachChanged() }
            self.isUp = true
            simulator.clientCame()
            self.onEvent?(.state(.connected))
        }
    }

    private func leave() {
        connecting?.cancel()
        guard isUp else { return }
        isUp = false
        simulator?.clientLeft()
    }

    func pass(_ event: TransportEvent) { if isUp { onEvent?(event) } }

    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard isUp, let simulator else { return completion(.failure(TransportError.notConnected)) }
        simulator.coaster.read(c, completion: completion)
    }

    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard isUp, let simulator else { return completion(TransportError.notConnected) }
        simulator.write(c, data, from: .bluetooth, completion: completion)
    }
}
