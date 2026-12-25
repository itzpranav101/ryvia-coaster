import CoasterKit
import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
public final class RemoteLink: CoasterTransport {
    public private(set) var state = LinkState.idle
    public private(set) var lastSeen: Date?
    public private(set) var isReachable = false
    public private(set) var pending: Set<CoasterCharacteristic> = []
    public private(set) var awayReason: AwayReason?
    public private(set) var wifiRssi: Int?
    public private(set) var bluetoothClients: Int?

    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onChanged: ((CoasterCharacteristic) -> Void)?

    struct Timing {
        var reachableFor: TimeInterval = 150
        var confirm: TimeInterval = 10
        var actionLife: TimeInterval = 30
        var actionGrace: TimeInterval = 3
        var previewLife: TimeInterval = 5
        var previewPause: TimeInterval = 0.2
        var silence: TimeInterval = 10
        var snapshot: TimeInterval = 2
    }

    private struct Kept {
        var counter: UInt64
        var bytes: Data
        var connection: Int
        var isEchoed = false
        var erasedAt: UInt64?
    }

    private struct Other {
        var at: UInt64
        var heard: UInt64
    }

    private final class Erasure { var isAtRelay = false }

    private final class Write {
        let to: CoasterCharacteristic, bytes: Data, isWanted: Bool, completion: (Error?) -> Void
        var counter: UInt64?
        var ticket: Int?
        var isAtRelay = false
        var isRepair = false
        let madeAt: UInt64
        var isFrom: UInt64?
        var hadToWait = false
        var refusals = 0
        var work: DispatchWorkItem?
        init(_ c: CoasterCharacteristic, _ bytes: Data, isWanted: Bool, madeAt: UInt64, _ completion: @escaping (Error?) -> Void) {
            to = c; self.bytes = bytes; self.isWanted = isWanted; self.madeAt = madeAt; self.completion = completion
        }
    }

    @ObservationIgnored private let hub: RelayHub
    @ObservationIgnored private let key: RelayKey
    @ObservationIgnored private let topics: RelayTopics
    @ObservationIgnored private let givenName: String
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let now: () -> Date

    @ObservationIgnored private var running = false
    @ObservationIgnored private var news: RelayState?
    @ObservationIgnored private var newsAt: Date?
    @ObservationIgnored private var newsConnection = 0
    @ObservationIgnored private var heardAt: Date?
    @ObservationIgnored private var newestState: UInt64 = 0
    @ObservationIgnored private var newestLog: UInt64 = 0
    @ObservationIgnored private var download = LogDownload()
    @ObservationIgnored private var steady: (ahead: TimeInterval, since: Date, lately: [TimeInterval])?
    @ObservationIgnored private var coasterAhead: TimeInterval = 0
    @ObservationIgnored private var mostAhead: TimeInterval?
    @ObservationIgnored private(set) var isClockKnown = false
    @ObservationIgnored private var kept: [CoasterCharacteristic: Kept] = [:]
    @ObservationIgnored private var erasures: [CoasterCharacteristic: [Erasure]] = [:]
    @ObservationIgnored private var repairs: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var hasSnapshot = false
    @ObservationIgnored private var doubtful: [CoasterCharacteristic: Int] = [:]
    @ObservationIgnored private var newsWhenMade: [UInt8: UInt64] = [:]
    @ObservationIgnored private(set) var isSilent = false
    @ObservationIgnored private var isOutdated = false
    @ObservationIgnored private var connections = 0
    @ObservationIgnored private var writes: [CoasterCharacteristic: [Write]] = [:]
    @ObservationIgnored private var lastCounters: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var issued: [CoasterCharacteristic: [UInt64]] = [:]
    @ObservationIgnored private var others: [CoasterCharacteristic: [Other]] = [:]
    @ObservationIgnored private var highest: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var lastSent: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var lastMade: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var lastMoment: UInt64 = 0
    @ObservationIgnored private var broughtBack: [CoasterCharacteristic: UInt64] = [:]
    @ObservationIgnored private var nearby: [CoasterCharacteristic: RemoteNotes.Note] = [:]
    @ObservationIgnored private var lastSharedDay: Data?
    @ObservationIgnored private var nextPreview: Data?
    @ObservationIgnored private var previewWork: DispatchWorkItem?
    @ObservationIgnored private var reachWork: DispatchWorkItem?
    @ObservationIgnored private var silenceWork: DispatchWorkItem?
    @ObservationIgnored private var snapshotWork: DispatchWorkItem?
    @ObservationIgnored private var notes: RemoteNotes

    public convenience init(hub: RelayHub, key: RelayKey, name: String = CoasterProtocol.advertisedName, notesURL: URL? = nil) {
        self.init(hub: hub, key: key, name: name, notesURL: notesURL, timing: Timing(), now: Date.init)
    }

    init(hub: RelayHub, key: RelayKey, name: String = CoasterProtocol.advertisedName, notesURL: URL? = nil, timing: Timing, now: @escaping () -> Date) {
        self.hub = hub
        self.key = key
        topics = RelayTopics(key)
        givenName = name
        self.timing = timing
        self.now = now
        notes = RemoteNotes(url: notesURL)
    }


    public var displayName: String {
        guard let raw = value(of: .identity), !raw.isEmpty, let name = String(data: raw, encoding: .utf8) else { return givenName }
        return name
    }
    public var isDemo: Bool { hub.isDemo }
    public var valuesTakenAt: Date? {
        guard let newsAt else { return nil }
        return notes.known[CoasterCharacteristic.status.code].map { max(newsAt, Date(unixMs: $0.at)) } ?? newsAt
    }
    private func carried(_ timer: Data, since: Date) -> Data {
        guard let to = valuesTakenAt, to > since, var t = try? CoasterTimer(data: timer), t.phase == .running else { return timer }
        t.remaining = max(0, t.remaining - to.timeIntervalSince(since))
        return t.encoded()
    }

    public func supports(_ c: CoasterCharacteristic) -> Bool {
        guard let news else { return false }
        switch c {
        case .control, .numberedLog, .sharedDay: return true
        case .log, .time, .network: return false
        case .settings, .status, .timer, .presence, .identity, .lightPlan, .alarms, .lightNow, .press: return news[c] != nil
        }
    }

    public func start() {
        guard !running else { return }
        running = true
        hub.attach(self)
        hubChanged()
    }

    public func stop() {
        guard running else { return }
        running = false
        hub.detach(self)
        endWrites(takeBack: false)
        [reachWork, silenceWork, snapshotWork, previewWork].forEach { $0?.cancel() }
        previewWork = nil
        nextPreview = nil
        set(.idle)
    }

    public func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard state.isConnected else { return completion(.failure(TransportError.notConnected)) }
        guard let bytes = value(of: c) else { return completion(.failure(TransportError.notSupported("reading that over the internet"))) }
        completion(.success(bytes))
    }

    public func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) { write(c, data, madeAt: moment(), completion: completion) }

    func write(_ c: CoasterCharacteristic, _ data: Data, madeAt: UInt64, completion: @escaping (Error?) -> Void) {
        guard state.isConnected else { return completion(TransportError.notConnected) }
        guard let kind = RelayCommand.kind(of: c, data) else { return completion(Self.refusal(c, data)) }
        if kind != .wanted, !isReachable { return completion(Self.outOfReach) }
        if kind == .preview {
            nextPreview = data
            if previewWork == nil { sendPreview() }
            return completion(nil)
        }
        if c == .lightNow { nextPreview = nil }
        enqueue(Write(c, data, isWanted: kind == .wanted, madeAt: madeAt, completion))
    }

    static let outOfReach = TransportError.other("The coaster is out of reach right now. This only works while it is online.")
    static let noAnswer = TransportError.other("The coaster didn't answer in time.")
    static let overtaken = TransportError.overtaken
    static let unsure = TransportError.other("The connection changed while this was being sent, so it may or may not have arrived. Check before trying again.")

    private static func refusal(_ c: CoasterCharacteristic, _ data: Data) -> TransportError {
        switch c {
        case .control where data == ControlOpcode.calibrateEmpty.encoded || data == ControlOpcode.calibrateWithBottle.encoded:
            return .other("Calibrating needs you at the coaster, connected by Bluetooth.")
        case .control where data.first == ControlOpcode.feel(.chirp).rawValue:
            return .other(CoasterSession.feelNeedsBluetooth)
        case .network: return .other("Wi-Fi can only be set up at the coaster, connected by Bluetooth.")
        case .time: return .other("The coaster sets its own clock while it is online.")
        case .status, .log: return .notSupported("that over the internet")
        default: return .other("The coaster can't take that.")
        }
    }


    private func value(of c: CoasterCharacteristic) -> Data? {
        guard let news, let newsAt else { return nil }
        if c == .sharedDay { return lastSharedDay }
        guard var bytes = news[c] else { return nil }
        var at = newsAt
        if let known = notes.known[c.code] {
            let isNewer = Self.isStored(c) && news.isDated ? !news.isLater(than: byCoasterClock(known.at)) : known.at > newsAt.unixMs
            if isNewer { (bytes, at) = (known.bytes, Date(unixMs: known.at)) }
        }
        if c == .timer { return carried(bytes, since: at) }
        if c == .status, bytes.count == CoasterStatus.byteSize {
            if let mode = wished.mode { bytes[4] = mode.rawValue }
            if !isReachable { bytes[6] = 0 }
        }
        if c == .press, var press = try? CoasterPress(data: bytes) {
            let wished = wished
            if let new = waiting(c), let edit = try? CoasterPress(data: new.bytes) { (press, press.isLampOn) = (edit, press.isLampOn) }
            if let look = wished.lamp { press.lamp = look }
            if let isLamp = wished.isLamp { press.isLampOn = isLamp }
            return press.encoded()
        }
        return Self.isStored(c) ? waiting(c)?.bytes ?? bytes : bytes
    }

    private var wished: (mode: CoasterMode?, isLamp: Bool?, lamp: LightLook?) {
        let power = waiting(.control), light = waiting(.lightNow), isOff = power.map { Self.isOff($0.bytes) }
        let mode = isOff.map { $0 ? CoasterMode.away : .atDesk }
        guard let light, let hold = try? LightHold(data: light.bytes), isOff != true || light.counter > power?.counter ?? 0 else {
            return (mode, isOff == true ? false : nil, nil)
        }
        guard case .lamp(let look) = hold else { return (mode, false, nil) }
        return (.atDesk, true, waiting(.press)?.counter ?? 0 < light.counter ? look : nil)
    }
    private static func isOff(_ control: Data) -> Bool { control == ControlOpcode.turnOff.encoded || control == ControlOpcode.offUntilBack.encoded }
    private static func isLamp(_ light: Data) -> Bool { if case .lamp? = try? LightHold(data: light) { return true } else { return false } }

    private static let stored: [CoasterCharacteristic] = [.settings, .presence, .identity, .lightPlan, .alarms, .press]
    private static func isStored(_ c: CoasterCharacteristic) -> Bool { stored.contains(c) }

    private func values() -> [CoasterCharacteristic: Data] {
        var all: [CoasterCharacteristic: Data] = [:]
        for c in Self.stored + [.timer, .lightNow] { all[c] = value(of: c) }
        return all
    }

    private func tell(_ before: [CoasterCharacteristic: Data]) {
        guard state.isConnected else { return }
        for c in Self.stored + [.timer, .lightNow] {
            guard let bytes = value(of: c), bytes != before[c] else { continue }
            let isShown = writes[c]?.contains { !$0.isRepair } == true
            if CoasterCharacteristic.notifying.contains(c) || (!isShown && c != .settings) { onEvent?(.notify(c, bytes)) }
            else if !isShown { isOutdated = true }
        }
        lookAgain()
    }

    private func lookAgain() {
        guard isOutdated, state.isConnected, writes.isEmpty else { return }
        startOver()
    }

    private func unfetched(_ c: CoasterCharacteristic) -> Kept? {
        guard let news, let k = kept[c], k.erasedAt == nil, newsConnection >= k.connection,
              k.counter > news.last(c) else { return nil }
        return k
    }

    private func waiting(_ c: CoasterCharacteristic) -> Kept? {
        guard let k = unfetched(c), k.counter > notes.overrides[c.code]?.at ?? 0 else { return nil }
        return k
    }

    private func updatePending() {
        let new = Set(kept.keys.filter { waiting($0) != nil && writes[$0]?.first == nil })
        guard new != pending else { return }
        pending = new
        onChange?()
    }


    var filters: [String] { [topics.allWanted, topics.log, topics.state] }

    private func set(_ new: LinkState) {
        guard new != state else { return }
        state = new
        onEvent?(.state(new))
    }

    func hubChanged() {
        guard running else { return }
        switch hub.status {
        case .online:
            connections += 1
            hasSnapshot = false
            for c in erasures.keys { erasures[c]?.removeAll(where: \.isAtRelay) }
            set(.connecting)
            silenceWork?.cancel()
            silenceWork = MainSchedule.after(timing.silence) { [weak self] in
                guard let self, self.state == .connecting else { return }
                self.set(.failed("This coaster hasn't been online yet. Check its Wi-Fi and internet settings."))
            }
        case .off, .connecting, .unreachable, .wrongPassword:
            silenceWork?.cancel()
            snapshotWork?.cancel()
            endWrites(takeBack: true)
            set(hub.status == .off ? .failed("The internet connection to the coaster is switched off.")
                : hub.status.problem.map(LinkState.failed) ?? .connecting)
        }
    }

    func refused(_ filter: String) {
        guard running, filter == topics.state else { return }
        set(.failed("The relay doesn't let this user name read the coaster's messages."))
    }

    private func startOver() {
        isOutdated = false
        set(.connecting)
        set(.connected)
    }

    func updateReach() {
        reachWork?.cancel()
        let t = now()
        if let at = heardAt, at > t { heardAt = t }
        if let at = lastSeen, at > t { lastSeen = t }
        if let at = newsAt, at > t { newsAt = t }
        let left = heardAt.map { timing.reachableFor - now().timeIntervalSince($0) } ?? 0
        if left > 0, running { reachWork = MainSchedule.after(left + 0.1) { [weak self] in self?.updateReach() } }
        guard isReachable != (left > 0) else { return }
        isReachable = left > 0
        if !isReachable {
            if state.isConnected, let status = value(of: .status) { onEvent?(.notify(.status, status)) }
            for w in writes.values.compactMap(\.first) where w.isWanted && w.isAtRelay { finish(w, nil) }
        }
        onChange?()
    }


    func receive(_ m: RelayMessage) {
        guard running, let kind = topics.kind(of: m.topic) else { return }
        switch kind {
        case .state:
            if let text = try? SealedBox.open(m.payload, topic: m.topic, with: key.fromCoaster), let new = RelayState(data: text) {
                take(new, wasKept: m.retained)
            }
        case .log:
            if let text = try? SealedBox.open(m.payload, topic: m.topic, with: key.fromCoaster), let log = RelayLog(data: text) { take(log) }
        case .wanted(let code):
            if let c = CoasterCharacteristic(code: code) { take(wanted: c, m) }
        case .action: break
        }
    }

    private func take(_ new: RelayState, wasKept: Bool) {
        let t = now(), made = Date(unixMs: new.counter)
        let before = values()
        notes.end(at: t.unixMs)
        let at: Date
        if new.isDated {
            guard isNews(new.counter, after: newestState, wasKept: wasKept) || (new.counter == newestState && !state.isConnected) else { return }
            let isKnown = new.counter == newestState
            newestState = new.counter
            let ahead = made.timeIntervalSince(t)
            if wasKept { steady = nil } else if let s = steady, abs(s.ahead - ahead) <= 10 { steady?.lately = (s.lately + [ahead]).suffix(12) }
            else { steady = (ahead, t, [ahead]) }
            let isLive = !wasKept && (abs(ahead) < 3600 || steady.map { t.timeIntervalSince($0.since) >= 30 } ?? false)
            at = isLive ? t : min(made, isKnown ? newsAt ?? t : t, t)
            if !isKnown { compareClocks(ahead, wasKept: wasKept) }
        } else {
            guard !wasKept, news?.isDated != true || !isReachable else { return }
            at = t
        }
        let old = news, isRestarted = Self.isRestarted(old, new), isBack = !isReachable || (isSilent && !wasKept) || isRestarted
        if isRestarted || !isReachable { lastSharedDay = nil }
        let raised = old.map { old in Self.stored.filter { new.last($0) > old.last($0) } } ?? [], told = notes.known
        let fetched = raised.filter { [kept[$0]?.counter, writes[$0]?.first?.counter].contains(new.last($0)) || new.ownChange($0) == nil }
        fetched.forEach { notes.forget($0.code) }
        for code in new.lastCounters.keys {
            guard let c = CoasterCharacteristic(code: code), new.last(c) > old?.last(c) ?? 0, let change = new.ownChange(c), !isIssued(c, new.last(c)) else { continue }
            if new.last(c) == kept[c]?.counter { continue }
            if let own = nearby[c]?.at, change < own + RelayState.margin, own < change + RelayState.margin { continue }
            noteOther(c, change)
        }
        news = new
        if !wasKept { isSilent = false }
        newsAt = at
        newsConnection = connections
        heardAt = max(at, heardAt ?? at)
        lastSeen = max(at, lastSeen ?? at)
        awayReason = AwayReason(rawValue: new.awayReason)
        wifiRssi = Int(new.wifiRssi)
        bluetoothClients = Int(new.bluetoothClients)
        updateReach()
        settle()
        updatePending()

        if !state.isConnected {
            silenceWork?.cancel()
            awaitSnapshot()
            set(.connected)
        } else if isBack, isReachable, writes.isEmpty {
            startOver()
        } else {
            if isBack, isReachable { isOutdated = true }
            if let status = value(of: .status) { onEvent?(.notify(.status, status)) }
            tell(before)
        }
        for c in Self.stored where !CoasterCharacteristic.notifying.contains(c) {
            guard let known = told[c.code] else { if raised.contains(c) { onChanged?(c) }; continue }
            if new[c] != known.bytes, notes.known[c.code] == nil || new.isLater(than: byCoasterClock(known.at)) { onChanged?(c) }
        }
        for w in writes.values.compactMap(\.first) {
            if let counter = w.counter, new.last(w.to) >= counter { judge(w, counter, new) }
        }
        settle()
    }

    private func judge(_ w: Write, _ counter: UInt64, _ new: RelayState) {
        guard w.isWanted else {
            return finish(w, new.last(w.to) > counter && new.ownChange(w.to) != nil ? Self.unsure : nil)
        }
        if shows(w.to, w.bytes) || (w.to == .lightNow && new.last(w.to) == counter)
            || (w.bytes == ControlOpcode.turnOff.encoded && new.awayReason == AwayReason.button.rawValue) { return finish(w, nil) }
        guard new.last(w.to) > counter, w.isFrom == nil, w.refusals < 2,
              wasRefusedWrongly(w.to, madeAt: w.madeAt, isUnderWay: true) else { return giveUp(w) }
        w.refusals += 1
        w.work?.cancel()
        if !w.isAtRelay, let ticket = w.ticket { hub.cancel(ticket) }
        (w.isAtRelay, w.ticket) = (false, nil)
        send(w)
    }

    private func giveUp(_ w: Write) {
        if w.isRepair { notes.wishes[w.to.code] = nil }
        finish(w, Self.overtaken)
        if w.to != .settings, w.to != .control, writes[w.to] == nil, let bytes = value(of: w.to) { onEvent?(.notify(w.to, bytes)) }
    }

    private func wasRefusedWrongly(_ c: CoasterCharacteristic, madeAt: UInt64, isUnderWay: Bool) -> Bool {
        guard let news else { return false }
        if isOvertaken(c, madeAt: madeAt) { return false }
        if kept[c]?.counter == news.last(c) { return isClockKnown && byCoasterClock(madeAt) > news.last(c) }
        guard let change = news.ownChange(c) else { return isUnderWay }
        return byCoasterClock(madeAt) > change
    }


    private func compareClocks(_ ahead: TimeInterval, wasKept: Bool) {
        guard !wasKept else {
            if ahead > max(coasterAhead, 0) { (coasterAhead, isClockKnown) = (ahead, false) }
            return
        }
        let isSteady = steady.map { now().timeIntervalSince($0.since) >= 30 } ?? false, ahead = steady?.lately.max() ?? ahead
        let most = isSteady ? ahead : max(mostAhead ?? ahead, ahead)
        mostAhead = most
        if ahead >= -5 || isSteady { coasterAhead = ahead < -5 ? ahead : max(ahead, 0) } else if abs(coasterAhead - ahead) > 10 { coasterAhead = 0 }
        isClockKnown = isSteady || (ahead >= -5 && ahead >= most - 5)
    }

    private func byCoasterClock(_ unixMs: UInt64) -> UInt64 { Date(unixMs: unixMs).addingTimeInterval(coasterAhead).unixMs }

    private static func isRestarted(_ old: RelayState?, _ new: RelayState) -> Bool {
        func uptime(_ s: RelayState) -> UInt32? { s[.lightNow].flatMap { try? LightNow(data: $0) }?.coasterMs }
        guard let old, let was = uptime(old), let now = uptime(new) else { return false }
        guard old.isDated, new.isDated else { return old.isDated }
        let grown = Int64(Int32(bitPattern: now &- was)), passed = Int64(clamping: new.counter) - Int64(clamping: old.counter)
        return grown < 0 || abs(grown - passed) > 30_000
    }

    private func isNews(_ counter: UInt64, after last: UInt64, wasKept: Bool) -> Bool {
        let t = now().unixMs, minute: UInt64 = 60_000
        return counter > last || (!wasKept && last > t + minute && counter < t + minute && counter + minute > t)
    }

    private func take(_ log: RelayLog) {
        guard isNews(log.counter, after: newestLog, wasKept: false) else { return }
        newestLog = log.counter
        for entry in log.entries {
            let question = download.questions
            for data in download.take(entry, held: held) where download.questions == question { onEvent?(.notify(.numberedLog, data)) }
        }
        if let w = writes[.numberedLog]?.first, w.counter != nil { finish(w, nil) }
    }

    private var held: Int { (news?[.status]).flatMap { try? CoasterStatus(data: $0) }.map { Int($0.logCount) } ?? 0 }

    private func take(wanted c: CoasterCharacteristic, _ m: RelayMessage) {
        let before = values()
        if m.payload.isEmpty {
            let isOwn = erasures[c]?.isEmpty == false
            if isOwn { erasures[c]?.removeFirst() }
            if let k = kept[c], k.erasedAt == nil {
                if !isOwn {
                    let mayReturn = isWaitingHere(c, k.counter) && isWorthKeeping(c, k) && broughtBack[c] != k.counter && k.bytes != ControlOpcode.offUntilBack.encoded
                    if !mayReturn { kept[c] = nil } else if k.isEchoed {
                        broughtBack[c] = k.counter
                        putBack(c, k)
                    }
                }
                else if k.isEchoed { if isWorthKeeping(c, k) { putBack(c, k) } else { kept[c] = nil } }
            }
            tell(before)
        } else {
            guard let text = try? SealedBox.open(m.payload, topic: m.topic, with: key.toCoaster), let command = RelayCommand(data: text),
                  RelayCommand.kind(of: c, command.bytes) == .wanted else { return }
            if !m.retained, let k = kept[c], k.connection == connections, k.erasedAt == nil, k.counter > command.counter, isWorthKeeping(c, k) {
                return k.isEchoed ? putBack(c, k) : ()
            }
            highest[c] = max(highest[c] ?? 0, command.counter)
            if !isIssued(c, command.counter), command.counter != notes.wishes[c.code]?.counter { noteOther(c, command.counter) }
            kept[c] = Kept(counter: command.counter, bytes: command.bytes, connection: connections, isEchoed: true)
            if let made = nearby[c], notes.overrides[c.code] == nil, command.counter < made.at, command.counter > news?.last(c) ?? 0 {
                notes.overrides[c.code] = made
                newsWhenMade[c.code] = news?.counter
            }
            settle()
            tell(before)
        }
        if newsConnection == connections { updatePending() }
    }

    private func awaitSnapshot() {
        snapshotWork?.cancel()
        snapshotWork = MainSchedule.after(timing.snapshot) { [weak self] in
            guard let self else { return }
            self.hasSnapshot = true
            let before = self.values()
            self.kept = self.kept.filter { $0.value.connection == self.connections || $0.value.erasedAt != nil }
            self.settle()
            self.tell(before)
            self.updatePending()
        }
    }


    private func freshCounter(for c: CoasterCharacteristic, madeAt: UInt64? = nil) -> UInt64 {
        let made = madeAt ?? now().unixMs
        let seen = [lastCounters[c], news?.last(c), kept[c]?.counter, highest[c], notes.wishes[c.code]?.counter].compactMap { $0 }.max() ?? 0
        let counter = max(coasterAhead > 86_400 ? made : byCoasterClock(made), seen + 1)
        issue(c, counter)
        return counter
    }

    private func issue(_ c: CoasterCharacteristic, _ counter: UInt64) {
        lastCounters[c] = max(lastCounters[c] ?? 0, counter)
        issued[c] = ((issued[c] ?? []) + [counter]).suffix(64)
    }
    private func isIssued(_ c: CoasterCharacteristic, _ counter: UInt64) -> Bool { issued[c]?.contains(counter) == true }

    private func noteOther(_ c: CoasterCharacteristic, _ at: UInt64) {
        guard others[c]?.contains(where: { $0.at == at }) != true else { return }
        others[c] = (others[c] ?? []).filter { $0.at > at } + [Other(at: at, heard: moment())]
    }
    private func isOvertaken(_ c: CoasterCharacteristic, madeAt: UInt64) -> Bool {
        others[c]?.contains { $0.at > byCoasterClock(madeAt) && $0.heard > madeAt } == true
    }

    enum Fate { case open, replaced, overtaken }

    func fate(of c: CoasterCharacteristic, _ bytes: Data, madeAt: UInt64) -> Fate {
        guard RelayCommand.kind(of: c, bytes) == .wanted else { return .open }
        if madeAt < lastMade[c] ?? 0 { return .replaced }
        return isOvertaken(c, madeAt: madeAt) && !shows(c, bytes) ? .overtaken : .open
    }

    func moment() -> UInt64 {
        let t = now().unixMs
        lastMoment = t <= lastMoment && t + 1000 > lastMoment ? lastMoment + 1 : t
        return lastMoment
    }

    private func deadline(in seconds: TimeInterval) -> UInt32 {
        UInt32(clamping: Int((now().timeIntervalSince1970 + max(0, coasterAhead) + seconds).rounded(.up)))
    }

    private func sealed(_ command: RelayCommand, _ topic: String, retained: Bool) -> RelayMessage? {
        (try? SealedBox.seal(command.encoded(), topic: topic, with: key.toCoaster)).map { RelayMessage(topic: topic, payload: $0, retained: retained) }
    }

    private func enqueue(_ w: Write) {
        if w.to == .numberedLog, let old = writes[.numberedLog] {
            writes[.numberedLog] = nil
            old.forEach { $0.work?.cancel() }
            writes[w.to] = [w]
            send(w)
            return old.forEach { $0.completion(nil) }
        }
        writes[w.to, default: []].append(w)
        w.hadToWait = writes[w.to]?.count != 1 || (w.madeAt < lastMoment && !w.isRepair)
        if writes[w.to]?.count == 1 { send(w) }
    }

    private func send(_ w: Write) {
        let c = w.to
        guard w.isWanted || isReachable else { return finish(w, Self.outOfReach) }
        if w.isWanted, w.hadToWait {
            w.hadToWait = false
            switch fate(of: c, w.bytes, madeAt: w.madeAt) {
            case .open: break
            case .replaced: return finish(w, nil)
            case .overtaken: return giveUp(w)
            }
        }
        if w.isWanted { lastMade[c] = max(lastMade[c] ?? 0, w.madeAt) }
        let counter = w.isFrom.map { max($0, (news?.last(c) ?? 0) + 1) } ?? freshCounter(for: c, madeAt: w.isWanted ? w.madeAt : nil)
        let command = RelayCommand(counter: counter, notAfter: w.isWanted ? 0 : deadline(in: timing.actionLife), bytes: w.bytes)
        guard let message = sealed(command, w.isWanted ? topics.wanted(c) : topics.action(c), retained: w.isWanted) else {
            return finish(w, TransportError.other("The coaster can't take that."))
        }
        w.counter = counter
        if w.isWanted { lastSent[c] = max(lastSent[c] ?? 0, counter) }
        if w.isFrom != nil {
            repairs[c] = counter
            issue(c, counter)
        }
        if c == .numberedLog { download.ask(from: w.bytes.number(at: 0, UInt32.self)) }
        updatePending()
        w.work = MainSchedule.after(w.isWanted ? timing.confirm : timing.actionLife + timing.actionGrace) { [weak self, weak w] in
            guard let self, let w else { return }
            if w.isAtRelay, c == .control, w.bytes == ControlOpcode.hadDrink.encoded { return self.finish(w, nil) }
            self.isSilent = true
            if w.isWanted, w.isAtRelay { return self.finish(w, nil) }
            if let ticket = w.ticket { self.hub.cancel(ticket) }
            if w.isWanted { self.doubtful[c] = self.connections }
            self.finish(w, w.isWanted ? TransportError.notConnected : Self.noAnswer)
        }
        w.ticket = hub.publish(message, .acknowledged) { [weak self, weak w] error in
            guard let self, let w, error == nil else { return }
            w.isAtRelay = true
            guard w.isWanted else { return }
            let before = self.values()
            if self.kept[c]?.counter ?? 0 < counter { self.kept[c] = Kept(counter: counter, bytes: w.bytes, connection: self.connections) }
            self.notes.overrides[c.code] = nil
            self.takeBackOpposite(of: c, w.bytes, counter)
            self.renewLook(after: c, w.bytes, counter)
            if w.isRepair || c == .control || c == .lightNow { self.tell(before) }
            if c == .lightNow, Self.isLamp(w.bytes), self.state.isConnected, let status = self.value(of: .status) { self.onEvent?(.notify(.status, status)) }
            if !self.isReachable { self.finish(w, nil) }
        }
    }

    private func finish(_ w: Write, _ error: Error?) {
        guard writes[w.to]?.first === w else { return }
        w.work?.cancel()
        writes[w.to]?.removeFirst()
        if writes[w.to]?.isEmpty == true { writes[w.to] = nil }
        if error == nil, w.to == .sharedDay { lastSharedDay = w.bytes }
        if error == nil { remember(w) }
        updatePending()
        w.completion(error)
        if let next = writes[w.to]?.first, next.counter == nil { send(next) }
        lookAgain()
    }

    private func endWrites(takeBack: Bool) {
        nextPreview = nil
        let all = writes.values.flatMap { $0 }
        writes = [:]
        for w in all {
            w.work?.cancel()
            if takeBack, !w.isAtRelay, let ticket = w.ticket { hub.cancel(ticket) }
            if w.isWanted, !w.isAtRelay, w.counter != nil { doubtful[w.to] = connections }
            if w.isAtRelay { remember(w) }
        }
        updatePending()
        for w in all {
            if w.isWanted { w.completion(w.isAtRelay ? nil : TransportError.notConnected) }
            else { w.completion(w.counter == nil ? TransportError.notConnected : Self.unsure) }
        }
    }

    private func remember(_ w: Write) {
        guard w.isWanted, let counter = w.counter else { return }
        notes.wishes[w.to.code] = w.isFrom == nil && counter > news?.last(w.to) ?? 0 ? RemoteNotes.Wish(counter: counter, madeAt: w.madeAt, bytes: w.bytes) : nil
    }

    private func sendPreview() {
        previewWork = nil
        guard let bytes = nextPreview else { return }
        if state.isConnected, writes[.lightNow] == nil {
            nextPreview = nil
            let command = RelayCommand(counter: freshCounter(for: .lightNow), notAfter: deadline(in: timing.previewLife), bytes: bytes)
            if let message = sealed(command, topics.action(.lightNow), retained: false) { hub.publish(message, .once) { _ in } }
        }
        previewWork = MainSchedule.after(timing.previewPause) { [weak self] in self?.sendPreview() }
    }


    func takePreview() -> Data? {
        defer { nextPreview = nil }
        return nextPreview
    }

    func learned(_ c: CoasterCharacteristic, _ bytes: Data) {
        guard Self.isStored(c) || [.status, .timer, .lightNow].contains(c) else { return }
        let t = now()
        notes.learn(c.code, RemoteNotes.Note(at: t.unixMs, bytes: bytes), keep: Self.isStored(c))
        guard c == .status else { return }
        lastSeen = t
        guard let s = try? CoasterStatus(data: bytes), s.clockIsSet else { return }
        let before = values(), was = coasterAhead, ahead = TimeInterval(s.unixTime) - t.timeIntervalSince1970
        if ahead < coasterAhead - 10, coasterAhead > 0 { (coasterAhead, mostAhead, steady, isClockKnown) = (max(ahead, 0), nil, nil, false) }
        compareClocks(ahead, wasKept: true)
        if coasterAhead != was { tell(before) }
    }

    func madeOverBluetooth(_ c: CoasterCharacteristic, _ bytes: Data) {
        guard RelayCommand.kind(of: c, bytes) == .wanted else { return }
        if c == .press, let now = value(of: c), now.count == bytes.count {
            learned(c, bytes.prefix(2) + now.dropFirst(2).prefix(1) + bytes.dropFirst(3))
        } else if Self.isStored(c) { learned(c, bytes) }
        withdrawRepair(c)
        let madeAt = now().unixMs, time = coasterAhead > 86_400 ? madeAt : byCoasterClock(madeAt)
        let older = [kept[c]?.counter, lastSent[c], notes.wishes[c.code]?.counter].compactMap { $0 }.filter { $0 > news?.last(c) ?? 0 }.max() ?? 0
        let made = RemoteNotes.Note(at: max(time, older + 1, notes.overrides[c.code]?.at ?? 0), bytes: bytes, madeAt: madeAt)
        issue(c, made.at)
        notes.wishes[c.code] = nil
        nearby[c] = RemoteNotes.Note(at: time, bytes: bytes, madeAt: madeAt)
        takeBackOpposite(of: c, bytes, made.at)
        if state.isConnected, hasSnapshot, doubtful[c] != connections, unfetched(c) == nil, notes.overrides[c.code] == nil { return }
        notes.overrides[c.code] = made
        newsWhenMade[c.code] = news?.counter
        settle()
        updatePending()
    }

    private func withdrawRepair(_ c: CoasterCharacteristic) {
        guard let w = writes[c]?.first(where: { $0.isRepair }) else { return }
        w.work?.cancel()
        if !w.isAtRelay, let ticket = w.ticket { hub.cancel(ticket) }
        writes[c]?.removeAll { $0 === w }
        if writes[c]?.isEmpty == true { writes[c] = nil }
        if let counter = w.counter { kept[c] = Kept(counter: counter, bytes: w.bytes, connection: connections) }
        if let next = writes[c]?.first, next.counter == nil { send(next) }
    }

    func giveUp() {
        guard !writes.isEmpty else { return }
        isSilent = true
        endWrites(takeBack: true)
    }

    var waitingChanges: [(CoasterCharacteristic, Data)] {
        kept.keys.compactMap { c in waiting(c).flatMap { $0.counter == repairs[c] ? nil : (c, $0) } }.sorted { $0.1.counter < $1.1.counter }.map { ($0.0, $0.1.bytes) }
    }

    func erase(_ c: CoasterCharacteristic) {
        guard unfetched(c) != nil else { return }
        kept[c]?.erasedAt = now().unixMs
        clearRelay(c)
        updatePending()
    }

    private func takeBackOpposite(of c: CoasterCharacteristic, _ bytes: Data, _ counter: UInt64) {
        let other: CoasterCharacteristic
        if c == .control, Self.isOff(bytes) { other = .lightNow } else if c == .lightNow, Self.isLamp(bytes) { other = .control } else { return }
        guard let old = unfetched(other), old.counter < counter, other == .control ? Self.isOff(old.bytes) : Self.isLamp(old.bytes) else { return }
        notes.wishes[other.code] = nil
        erase(other)
    }

    private func renewLook(after c: CoasterCharacteristic, _ bytes: Data, _ counter: UInt64) {
        let again: (CoasterCharacteristic, Data)
        if c == .lightNow {
            guard case .lamp(let look?)? = try? LightHold(data: bytes), let old = waiting(.press), old.counter < counter,
                  var press = try? CoasterPress(data: old.bytes), press.lamp != look else { return }
            press.lamp = look
            again = (.press, press.encoded())
        } else {
            guard c == .press, let press = try? CoasterPress(data: bytes), let old = waiting(.lightNow), old.counter < counter,
                  case .lamp(let look?)? = try? LightHold(data: old.bytes), press.lamp != look else { return }
            again = (.lightNow, LightHold.lamp(nil).encoded())
        }
        let w = Write(again.0, again.1, isWanted: true, madeAt: moment()) { _ in }
        w.isRepair = true
        enqueue(w)
    }

    private func clearRelay(_ c: CoasterCharacteristic) {
        let e = Erasure()
        erasures[c, default: []].append(e)
        hub.publish(RelayMessage(topic: topics.wanted(c), payload: Data(), retained: true), .acknowledged) { [weak self] error in
            e.isAtRelay = true
            if error != nil { self?.erasures[c]?.removeAll { $0 === e } }
        }
    }

    private func isWorthKeeping(_ c: CoasterCharacteristic, _ k: Kept) -> Bool {
        k.counter > max(news?.last(c) ?? 0, notes.overrides[c.code]?.at ?? 0)
    }

    private func isWaitingHere(_ c: CoasterCharacteristic, _ counter: UInt64) -> Bool {
        notes.wishes[c.code]?.counter == counter || writes[c]?.first?.counter == counter
    }

    private func putBack(_ c: CoasterCharacteristic, _ k: Kept) {
        guard let message = sealed(RelayCommand(counter: k.counter, notAfter: 0, bytes: k.bytes), topics.wanted(c), retained: true) else { return }
        hub.publish(message, .acknowledged) { _ in }
    }

    private func settle() {
        settleOverrides()
        clearOvertaken()
    }

    private func clearOvertaken() {
        guard hub.status == .online, newsConnection == connections, let news else { return }
        for (code, wish) in notes.wishes where wish.counter <= news.lastCounters[code] ?? 0 {
            guard let c = CoasterCharacteristic(code: code), writes[c] == nil else { continue }
            let isOpen = wish.counter < news.last(c) && !shows(c, wish.bytes) && news.ownChange(c) != nil
            if isOpen, !isClockKnown { continue }
            guard isOpen, wasRefusedWrongly(c, madeAt: wish.madeAt, isUnderWay: false) else { notes.wishes[code] = nil; continue }
            let again = Write(c, wish.bytes, isWanted: true, madeAt: wish.madeAt) { _ in }
            again.isRepair = true
            enqueue(again)
        }
        for (c, k) in kept where k.connection == connections && k.erasedAt == nil && writes[c] == nil && k.counter < news.last(c) {
            kept[c] = nil
            clearRelay(c)
        }
    }

    private func settleOverrides() {
        guard hub.status == .online, newsConnection == connections, let news else { return }
        for (code, made) in notes.overrides {
            guard let c = CoasterCharacteristic(code: code) else { notes.overrides[code] = nil; continue }
            guard writes[c] == nil else { continue }
            guard let old = kept[c] else {
                if hasSnapshot, doubtful[c] != connections { notes.overrides[code] = nil }
                continue
            }
            if old.counter >= made.at { notes.overrides[code] = nil; continue }
            if old.counter > news.last(c) {
                if let erased = old.erasedAt {
                    if news.isLater(than: byCoasterClock(erased)) { kept[c] = nil; notes.overrides[code] = nil }
                } else { erase(c) }
            } else if old.counter < news.last(c) {
                notes.overrides[code] = nil
                if old.erasedAt != nil { kept[c] = nil }
            } else {
                let time = made.madeAt.map(byCoasterClock) ?? made.at
                let mayTell = news.counter != newsWhenMade[code] && !(news.isDated && news.counter + RelayState.margin < time)
                let mustRepeat = mayTell && shows(c, old.bytes) && !shows(c, made.bytes)
                guard mustRepeat || news.isLater(than: time) else { continue }
                guard mustRepeat else {
                    notes.overrides[code] = nil
                    if old.erasedAt != nil { kept[c] = nil }
                    continue
                }
                let repair = Write(c, made.bytes, isWanted: true, madeAt: made.madeAt ?? made.at) { _ in }
                repair.isRepair = true
                repair.isFrom = made.at
                enqueue(repair)
            }
        }
    }

    private func shows(_ c: CoasterCharacteristic, _ bytes: Data) -> Bool {
        guard let news else { return false }
        switch c {
        case .control:
            switch ControlOpcode(data: bytes) {
            case .turnOn: return news.awayReason == AwayReason.atDesk.rawValue
            case .turnOff: return news.awayReason == AwayReason.app.rawValue
            case .offUntilBack: return news.awayReason == AwayReason.untilBack.rawValue
            default: return false
            }
        case .settings:
            func plain(_ d: Data) -> CoasterSettings? {
                guard var s = try? CoasterSettings(data: d).sanitized() else { return nil }
                s.tzOffsetMin = 0; s.psEmpty = 0; s.psBottle = 0
                return s
            }
            guard let shown = news[c] else { return false }
            return plain(shown) == plain(bytes)
        case .presence:
            guard let shown = news[c], let wanted = try? CoasterPresence(data: bytes) else { return false }
            return shown == wanted.sanitized().encoded()
        case .lightNow:
            guard let shown = news[c].flatMap({ try? LightNow(data: $0) }) else { return false }
            let press = news[.press].flatMap { try? CoasterPress(data: $0) }
            switch try? LightHold(data: bytes) {
            case .lamp(let look): return press?.isLampOn == true && (look == nil || press?.lamp == look)
            case .plan, nil: return press?.isLampOn != true && (shown.source != .live)
            case .preview(let look), .untilNextPeriod(let look), .always(let look):
                return press?.isLampOn != true && shown.source == .live && shown.look == look
            }
        case .press:
            func plain(_ d: Data) -> CoasterPress? {
                guard var p = try? CoasterPress(data: d) else { return nil }
                p.isLampOn = false
                return p
            }
            guard let shown = news[c].flatMap(plain) else { return false }
            return shown == plain(bytes)
        default: return news[c] == bytes
        }
    }
}

struct LogDownload {
    private var next: UInt32?
    private var hasBegun = false
    private var late: [Data] = []
    private(set) var questions = 0

    mutating func ask(from number: UInt32) {
        questions += 1
        if !hasBegun, next == number { return }
        (next, hasBegun, late) = (number, false, [])
    }

    mutating func take(_ data: Data, held: Int) -> [Data] {
        guard let needed = next, let entry = try? NumberedLogEntry(data: data) else { return [] }
        if let last = late.last {
            if entry.number == last.number(at: 0, UInt32.self) &+ 1 {
                late.append(data)
                guard entry.isEndMark else { return [] }
                let all = late
                late = []
                guard held > 0, all.count > held else { return [] }
                next = nil
                return all
            }
            late = []
        }
        if entry.number > needed {
            if !hasBegun, !entry.isEndMark { late = [data] }
            return []
        }
        guard entry.number == needed || !hasBegun else { return [] }
        (next, hasBegun) = (entry.isEndMark ? nil : entry.number &+ 1, true)
        return [data]
    }
}

struct RemoteNotes {
    struct Note: Codable, Equatable {
        var at: UInt64
        var bytes: Data
        var madeAt: UInt64?
    }
    struct Wish: Codable, Equatable {
        var counter: UInt64
        var madeAt: UInt64
        var bytes: Data
    }
    private struct File: Codable, Equatable { var known: [UInt8: Note] = [:], overrides: [UInt8: Note] = [:], wishes: [UInt8: Wish]? }

    private let url: URL?
    private var file = File()

    var known: [UInt8: Note] { file.known }
    var overrides: [UInt8: Note] {
        get { file.overrides }
        set {
            guard newValue != file.overrides else { return }
            file.overrides = newValue
            save()
        }
    }

    var wishes: [UInt8: Wish] {
        get { file.wishes ?? [:] }
        set {
            guard newValue != wishes else { return }
            file.wishes = newValue
            save()
        }
    }

    init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(File.self, from: data) { file = saved }
        let press = CoasterCharacteristic.press.code
        if let n = file.known[press], n.bytes.count != CoasterPress.byteSize { file.known[press] = nil }
        if let n = file.overrides[press], n.bytes.count != CoasterPress.byteSize { file.overrides[press] = nil }
        if let n = file.wishes?[press], n.bytes.count != CoasterPress.byteSize { file.wishes?[press] = nil }
    }

    mutating func learn(_ code: UInt8, _ note: Note, keep: Bool) {
        let old = file.known.updateValue(note, forKey: code)
        if keep, old?.bytes != note.bytes || note.at > (old?.at ?? 0) + 600_000 { save() }
    }

    mutating func end(at now: UInt64) {
        for (code, note) in file.known where note.at > now { file.known[code]?.at = now }
    }

    mutating func forget(_ code: UInt8) { if file.known.removeValue(forKey: code) != nil { save() } }

    private func save() {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(file).write(to: url, options: .atomic)
    }
}

private extension RelayState {
    func isLater(than unixMs: UInt64) -> Bool { isDated && counter > unixMs + 3000 }
}
