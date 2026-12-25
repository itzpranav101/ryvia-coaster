
import Foundation
import Observation

@MainActor
struct CharacteristicPipe {
    var isConnected: () -> Bool
    var isSupported: () -> Bool
    var write: (Data, @escaping (Error?) -> Void) -> Void
    var read: (@escaping (Result<Data, Error>) -> Void) -> Void
}

@MainActor
@Observable
final class DraftValue<Value: Equatable> {
    private(set) var device: Value?
    private(set) var draft: Value?
    private(set) var saveState: SaveState = .idle

    @ObservationIgnored private(set) var dirty = false
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored private var waiting: [(String?) -> Void] = []
    @ObservationIgnored private var debounceWork: DispatchWorkItem?
    @ObservationIgnored private let debounce: TimeInterval
    @ObservationIgnored private let encode: (Value) -> Data
    @ObservationIgnored private let decode: (Data) throws -> Value
    @ObservationIgnored private let differing: (Value, Value) -> Set<Int>
    @ObservationIgnored private var touched: Set<Int> = []
    @ObservationIgnored private var isVague = false
    @ObservationIgnored private let rebase: (_ edit: Value, _ new: Value, _ touched: Set<Int>) -> Value
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored var pipe: CharacteristicPipe!
    @ObservationIgnored var onPendingChanged: () -> Void = {}

    init(debounce: TimeInterval, now: @escaping () -> Date, encode: @escaping (Value) -> Data, decode: @escaping (Data) throws -> Value,
         differing: @escaping (Value, Value) -> Set<Int> = { _, _ in [] }, rebase: @escaping (Value, Value, Set<Int>) -> Value = { edit, _, _ in edit }) {
        self.debounce = debounce; self.now = now; self.encode = encode; self.decode = decode; self.differing = differing; self.rebase = rebase
    }

    var pending: Data? { dirty ? draft.map(encode) : nil }

    var pendingParts: [Int]? { dirty && !isVague ? touched.sorted() : nil }

    func restore(_ data: Data, parts: [Int]? = nil) {
        guard let value = try? decode(data) else { return }
        draft = value
        touched = Set(parts ?? []); isVague = parts == nil
        dirty = true
        saveState = .failed(CoasterSession.notSentYet)
    }

    func edit(_ change: (inout Value) -> Void) {
        guard let before = draft else { return }
        var value = before
        change(&value)
        value = (try? decode(encode(value))) ?? value
        guard value != before else { return }
        if !dirty { touched = [] }
        touched.formUnion(differing(before, value))
        draft = value
        dirty = true
        saveState = .pending
        onPendingChanged()
        debounceWork?.cancel()
        debounceWork = MainSchedule.after(debounce) { [weak self] in self?.flush() }
    }

    func flush() {
        debounceWork?.cancel()
        debounceWork = nil
        guard dirty, let sent = draft else { return }
        guard pipe.isConnected() else { end(.failed(CoasterSession.notSentYet)); return }
        guard pipe.isSupported() else { end(.failed(CoasterSession.needsNewerCoaster)); return }
        guard !inFlight else { return }
        inFlight = true
        saveState = .saving
        pipe.write(encode(sent)) { [weak self] error in
            guard let self else { return }
            if let error {
                self.inFlight = false
                if error as? TransportError == .overtaken { return self.giveWay(sent) }
                self.end(.failed(CoasterSession.describe(error)))
                return
            }
            self.pipe.read { [weak self] result in
                guard let self else { return }
                self.inFlight = false
                switch result {
                case .success(let data):
                    let echo = try? self.decode(data)
                    if let echo { self.device = echo }
                    if let echo, echo == self.draft || (echo != sent && self.isThere(echo)) { self.accept(echo) }
                    else if echo != sent { self.end(.failed(CoasterSession.notKept)) }
                    else { self.flush() }
                case .failure(let error):
                    self.end(.failed(CoasterSession.describe(error)))
                }
            }
        }
    }

    private func isThere(_ echo: Value) -> Bool {
        guard !isVague, let draft else { return false }
        let parts = differing(echo, draft)
        return !parts.isEmpty && parts.isDisjoint(with: touched) && parts == differing(draft, echo)
    }
    private func accept(_ echo: Value) {
        (draft, dirty) = (echo, false)
        end(.saved(now()))
        onPendingChanged()
    }

    func settle(then: @escaping (String?) -> Void) {
        guard dirty else { return then(nil) }
        waiting.append(then)
        flush()
    }
    private func end(_ state: SaveState) {
        saveState = state
        let all = waiting
        waiting = []
        guard !all.isEmpty else { return }
        if case .failed(let why) = state { all.forEach { $0(why) } } else { all.forEach { $0(nil) } }
    }

    private func giveWay(_ sent: Value) {
        guard draft == sent else {
            return pipe.read { [weak self] result in
                guard let self, self.dirty, !self.inFlight else { return }
                if case .success(let data) = result, let echo = try? self.decode(data), echo == self.draft || self.isThere(echo) {
                    self.device = echo
                    self.accept(echo)
                } else { self.flush() }
            }
        }
        dirty = false
        onPendingChanged()
        end(.failed(CoasterSession.describe(TransportError.overtaken)))
        pipe.read { [weak self] result in if case .success(let data) = result { try? self?.receive(data) } }
    }

    func receive(_ data: Data) throws {
        let new = try decode(data)
        let old = device
        device = new
        guard dirty else { draft = new; return }
        guard let edit = draft else { return }
        if isVague { isVague = false; touched.formUnion(differing(new, edit)) } else if old != new {
            draft = rebase(edit, new, touched)
            onPendingChanged()
        }
    }

    func didConnect() {
        guard pipe.isSupported() else { return }
        pipe.read { [weak self] result in
            guard let self else { return }
            if case .success(let data) = result { try? self.receive(data) }
            if self.dirty { self.flush() } else if case .failed = self.saveState { self.saveState = .idle }
        }
    }

    func didDisconnect() {
        inFlight = false
        if dirty { end(.failed(CoasterSession.notSentYet)) }
    }

    func stop() {
        if pipe.isConnected() { flush() }
        debounceWork?.cancel()
    }
}

struct CoasterClock {
    static let forget = 0.0002
    static let restart = 5.0
    static let early = 150.0
    private static let wrap = 4_294_967_296.0

    private var offset: Double?
    private var heardAt = 0.0
    private var lastMs = 0.0
    private var late = 0

    mutating func hear(_ stamp: UInt32, at date: Date) {
        let at = date.timeIntervalSince1970
        guard let old = offset else { return begin(stamp, at) }
        let expected = (at - old) * 1000
        let ms = Double(stamp) + ((expected - Double(stamp)) / Self.wrap).rounded() * Self.wrap
        guard ms > lastMs - 2000 else { return begin(stamp, at) }
        let sample = at - ms / 1000, kept = old + max(0, at - heardAt) * Self.forget
        guard sample > kept - Self.early else { return begin(stamp, at) }
        late = sample > kept + Self.restart ? late + 1 : 0
        if late >= 3 { return begin(stamp, at) }
        offset = min(sample, kept)
        heardAt = at
        lastMs = max(lastMs, ms)
    }

    private mutating func begin(_ stamp: UInt32, _ at: Double) {
        offset = at - Double(stamp) / 1000
        heardAt = at
        lastMs = Double(stamp)
        late = 0
    }

    mutating func move(by seconds: TimeInterval) {
        guard let offset else { return }
        self.offset = offset + seconds
        heardAt += seconds
    }

    func ms(at date: Date) -> Double? {
        guard let offset else { return nil }
        let ms = (date.timeIntervalSince1970 - offset) * 1000
        return ms - (ms / Self.wrap).rounded(.down) * Self.wrap
    }

    func date(of stamp: UInt32, near date: Date) -> Date? {
        guard let now = ms(at: date) else { return nil }
        var ago = now - Double(stamp)
        ago -= (ago / Self.wrap).rounded() * Self.wrap
        return date.addingTimeInterval(-ago / 1000)
    }
}

@MainActor
final class LightSender {
    private let gap: TimeInterval
    private let write: (Data, @escaping (Error?) -> Void) -> Void
    private var stay: LightHold?
    private var preview: LightHold?
    private var inFlight = false
    private var lastSent = -Double.infinity
    private var work: DispatchWorkItem?
    private var run = 0
    private var isRepeat = false

    init(gap: TimeInterval, write: @escaping (Data, @escaping (Error?) -> Void) -> Void) {
        self.gap = gap
        self.write = write
    }

    func send(_ hold: LightHold) {
        if case .preview = hold { preview = hold } else { stay = hold; preview = nil }
        isRepeat = false
        next()
    }

    func reset() {
        run += 1
        work?.cancel()
        work = nil
        (stay, preview, inFlight) = (nil, nil, false)
    }

    private func next() {
        guard !inFlight, work == nil, stay != nil || preview != nil else { return }
        let wait = lastSent + gap - ProcessInfo.processInfo.systemUptime
        if wait > 0 {
            work = MainSchedule.after(wait) { [weak self] in
                self?.work = nil
                self?.next()
            }
            return
        }
        guard let hold = stay ?? preview else { return }
        if stay != nil { stay = nil } else { preview = nil }
        inFlight = true
        lastSent = ProcessInfo.processInfo.systemUptime
        let run = run
        write(hold.encoded()) { [weak self] error in
            guard let self, run == self.run else { return }
            self.inFlight = false
            if error != nil, case .preview = hold, self.stay == nil, self.preview == nil, !self.isRepeat {
                self.isRepeat = true
                self.preview = hold
            }
            self.next()
        }
    }
}
