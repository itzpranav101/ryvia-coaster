import CoasterKit
import Foundation
import Observation

@MainActor
@Observable
public final class BestLink: CoasterTransport {
    public enum Route: Sendable {
        case bluetooth, internet
        case none
    }

    public private(set) var route = Route.none
    public private(set) var state = LinkState.idle
    @ObservationIgnored public let bluetooth: CoasterTransport
    public private(set) var remote: RemoteLink?
    @ObservationIgnored public var onEvent: ((TransportEvent) -> Void)?

    private enum Way { case bluetooth, internet }
    @ObservationIgnored private var way: Way?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var bluetoothState = LinkState.idle
    @ObservationIgnored private var underWay = 0
    @ObservationIgnored private var handingOver = false
    @ObservationIgnored private var handedOver: [CoasterCharacteristic: Data] = [:]
    @ObservationIgnored private var isOutdated = false
    private static let silent: Set<CoasterCharacteristic> = [.settings, .presence, .identity]
    private static let announced: Set<CoasterCharacteristic> = [.lightPlan, .alarms, .press, .timer, .lightNow]
    @ObservationIgnored private var toLookAt: Set<CoasterCharacteristic> = []
    @ObservationIgnored private var shown: [CoasterCharacteristic: Data] = [:]
    @ObservationIgnored private let handOverLimit: TimeInterval
    @ObservationIgnored private var again: [() -> Void] = []
    @ObservationIgnored private var later: [() -> Void] = []
    @ObservationIgnored private var held: [CoasterCharacteristic: Int] = [:]
    @ObservationIgnored private var lastColour: Data?
    @ObservationIgnored private let patience: TimeInterval
    @ObservationIgnored private var patienceWork: DispatchWorkItem?

    public convenience init(bluetooth: CoasterTransport, remote: RemoteLink? = nil) {
        self.init(bluetooth: bluetooth, remote: remote, handOverLimit: 10, patience: 5)
    }

    init(bluetooth: CoasterTransport, remote: RemoteLink?, handOverLimit: TimeInterval, patience: TimeInterval) {
        self.bluetooth = bluetooth
        self.remote = remote
        self.handOverLimit = handOverLimit
        self.patience = patience
    }

    public func use(_ new: RemoteLink?) {
        guard new !== remote else { return }
        let old = remote
        remote = new
        old?.onEvent = nil
        old?.onChange = nil
        old?.onChanged = nil
        old?.stop()
        if way == .internet { way = nil }
        guard running else { return }
        startRemote()
        decide()
    }


    private var active: CoasterTransport? {
        switch way {
        case .bluetooth: return bluetooth
        case .internet: return remote
        case nil: return nil
        }
    }

    public var displayName: String { way == .internet ? remote?.displayName ?? bluetooth.displayName : bluetooth.displayName }
    public var isDemo: Bool { bluetooth.isDemo }
    public var valuesTakenAt: Date? { active?.valuesTakenAt }
    public func supports(_ c: CoasterCharacteristic) -> Bool { active?.supports(c) ?? false }

    public func start() {
        guard !running else { return }
        running = true
        bluetooth.onEvent = { [weak self] in self?.fromBluetooth($0) }
        bluetooth.start()
        startRemote()
        decide()
    }

    public func stop() {
        guard running else { return }
        running = false
        bluetooth.stop()
        remote?.stop()
        bluetooth.onEvent = nil
        remote?.onEvent = nil
        remote?.onChange = nil
        remote?.onChanged = nil
        toLookAt = []
        lastColour = nil
        bluetoothState = .idle
        way = nil
        handingOver = false
        route = .none
        flush()
        set(.idle)
    }

    private func startRemote() {
        guard let remote else { return }
        remote.onEvent = { [weak self] in self?.fromRemote($0) }
        remote.onChange = { [weak self] in self?.decide() }
        remote.onChanged = { [weak self] c in
            guard let self, self.way == .bluetooth else { return }
            self.toLookAt.insert(c)
            self.look()
        }
        remote.start()
    }

    public func read(_ c: CoasterCharacteristic, completion done: @escaping (Result<Data, Error>) -> Void) {
        let completion: (Result<Data, Error>) -> Void = !Self.silent.contains(c) ? done : { [weak self] result in
            let before = self?.shown[c]
            if case .success(let bytes) = result { self?.shown[c] = bytes }
            done(result)
            if case .success(let bytes) = result, c != .settings, let before, before != bytes { self?.onEvent?(.notify(c, bytes)) }
        }
        guard way == .bluetooth else {
            guard way == .internet, let remote else { return completion(.failure(TransportError.notConnected)) }
            if isSwitching, !remote.state.isConnected { return later.append { [weak self] in self?.read(c, completion: done) } }
            return remote.read(c, completion: completion)
        }
        bluetooth.read(c) { [weak self] result in
            guard let self else { return completion(result) }
            switch result {
            case .success(let bytes): self.remote?.learned(c, bytes)
            case .failure(let error):
                if Self.isLoss(error), let remote = self.standIn, remote.supports(c) { return remote.read(c, completion: completion) }
            }
            completion(result)
        }
    }

    public func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard c == .presence || c == .identity else { return write(c, data, madeAt: remote?.moment() ?? 0, completion: completion) }
        shown[c] = data
        write(c, data, madeAt: remote?.moment() ?? 0) { [weak self] error in
            if error != nil, let self, self.shown[c] == data {
                self.shown[c] = Data()
                self.toLookAt.insert(c)
            }
            completion(error)
        }
    }

    private func writeLate(_ c: CoasterCharacteristic, _ data: Data, madeAt: UInt64, completion: @escaping (Error?) -> Void) {
        held[c]? -= 1
        switch remote?.fate(of: c, data, madeAt: madeAt) ?? .open {
        case .open: write(c, data, madeAt: madeAt, completion: completion)
        case .replaced: completion(nil)
        case .overtaken: completion(RemoteLink.overtaken)
        }
    }

    private func write(_ c: CoasterCharacteristic, _ data: Data, madeAt: UInt64, completion: @escaping (Error?) -> Void) {
        guard way == .bluetooth else {
            guard way == .internet else { return completion(TransportError.notConnected) }
            guard isSwitching else { return writeRemotely(c, data, madeAt, completion) }
            if c == .lightNow {
                let isColour = RelayCommand.kind(of: c, data) == .preview
                lastColour = isColour ? data : nil
                _ = remote?.takePreview()
                if isColour { return completion(nil) }
            }
            held[c, default: 0] += 1
            return later.append { [weak self] in self?.writeLate(c, data, madeAt: madeAt, completion: completion) }
        }
        var isBack = false
        underWay += 1
        bluetooth.write(c, data) { [weak self] error in
            guard let self else { return completion(error) }
            defer { self.answered() }
            guard let error else {
                self.remote?.madeOverBluetooth(c, data)
                if c == .settings { self.shown[c] = data }
                return completion(nil)
            }
            guard Self.isLoss(error) else { return completion(error) }
            let mayRepeat = !isBack || Self.isRepeatable(c, data)
            if mayRepeat, let remote = self.standIn, remote.supports(c), RelayCommand.kind(of: c, data) != nil {
                return self.writeRemotely(c, data, madeAt, completion)
            }
            completion(mayRepeat ? error : RemoteLink.unsure)
        }
        isBack = true
    }

    private func writeRemotely(_ c: CoasterCharacteristic, _ data: Data, _ madeAt: UInt64, _ completion: @escaping (Error?) -> Void) {
        guard let remote else { return completion(TransportError.notConnected) }
        underWay += 1
        remote.write(c, data, madeAt: madeAt) { [weak self] error in
            guard let self else { return completion(error) }
            if error != nil, error as? TransportError != RemoteLink.overtaken, self.isSwitching, Self.isRepeatable(c, data) {
                self.held[c, default: 0] += 1
                self.again.append { [weak self] in self?.writeLate(c, data, madeAt: madeAt, completion: completion) }
            } else { completion(error) }
            self.answered()
        }
    }

    private var isSwitching: Bool { running && way == .internet && bluetoothState.isConnected }

    private func flush() {
        guard !isSwitching else { return }
        let all = again + later
        again = []
        later = []
        all.forEach { $0() }
        if let colour = lastColour {
            lastColour = nil
            write(.lightNow, colour) { _ in }
        }
    }

    private func answered() {
        underWay -= 1
        if underWay == 0, bluetoothState.isConnected { decide() }
        look()
    }

    private func look() {
        guard let way, let link = active, !isSwitching, !handingOver, underWay == 0, !toLookAt.isEmpty else { return }
        let list = toLookAt.filter(link.supports)
        toLookAt = []
        for c in list {
            link.read(c) { [weak self] result in
                guard let self, self.way == way, case .success(let bytes) = result else { return }
                guard self.underWay == 0 else { self.toLookAt.insert(c); return }
                if way == .bluetooth { self.remote?.learned(c, bytes) }
                guard Self.silent.contains(c) else { self.onEvent?(.notify(c, bytes)); return }
                guard let shown = self.shown[c], shown != bytes else { return }
                self.shown[c] = bytes
                if c == .settings {
                    self.set(.connecting)
                    self.announce()
                } else { self.onEvent?(.notify(c, bytes)) }
            }
        }
    }

    private var standIn: RemoteLink? { running && remote?.state.isConnected == true ? remote : nil }

    private static func isLoss(_ error: Error) -> Bool { error as? TransportError == .notConnected }

    private static func isRepeatable(_ c: CoasterCharacteristic, _ data: Data) -> Bool {
        switch RelayCommand.kind(of: c, data) {
        case .wanted, .preview: return true
        case .action: return c == .numberedLog || c == .sharedDay
        case nil: return false
        }
    }


    private func fromBluetooth(_ event: TransportEvent) {
        switch event {
        case .state(let new):
            bluetoothState = new
            if !new.isConnected { handedOver = [:] }
            decide()
        case .notify(let c, let bytes):
            remote?.learned(c, bytes)
            if way == .bluetooth || (way == .internet && Self.announced.contains(c)) { onEvent?(event) }
        case .rssi:
            if way == .bluetooth { onEvent?(event) }
        }
    }

    private func fromRemote(_ event: TransportEvent) {
        switch event {
        case .state: decide()
        case .notify(let c, let bytes):
            guard way == .internet else { return }
            if held[c] ?? 0 > 0, Self.silent.contains(c) { return }
            if Self.silent.contains(c) { shown[c] = bytes }
            onEvent?(event)
        case .rssi: if way == .internet { onEvent?(event) }
        }
    }

    private func decide() {
        guard running else { return }
        let near = bluetoothState.isConnected, online = remote?.state.isConnected == true
        switch way {
        case _ where near: takeBluetooth()
        case .internet where online: break
        case _ where online:
            way = .internet
            announce()
        default:
            way = nil
            flush()
            set(whyNot)
        }
        flush()
        let now: Route = way == .bluetooth ? .bluetooth : way == .internet && remote?.isReachable == true ? .internet : .none
        if now != route { route = now }
    }

    private var whyNot: LinkState {
        guard let remote else { return bluetoothState }
        switch bluetoothState {
        case .bluetoothOff, .unauthorized, .unsupported, .idle, .failed: return remote.state == .idle ? bluetoothState : remote.state
        case .scanning, .connecting, .connected: return bluetoothState
        }
    }

    private func takeBluetooth() {
        guard !handingOver else { return }
        guard underWay == 0 else {
            if way == .internet, patienceWork == nil {
                patienceWork = MainSchedule.after(patience) { [weak self] in
                    self?.patienceWork = nil
                    guard let self, self.isSwitching else { return }
                    self.keepColour()
                    self.remote?.giveUp()
                }
            }
            return
        }
        patienceWork?.cancel()
        patienceWork = nil
        let waiting = remote?.isReachable == true && remote?.isSilent == false ? [] : (remote?.waitingChanges ?? []).filter { handedOver[$0.0] != $0.1 }
        if way == .bluetooth, waiting.isEmpty, !isOutdated { return }
        handingOver = true
        isOutdated = isOutdated || !waiting.isEmpty
        for (c, bytes) in waiting { handedOver[c] = bytes }
        handOver(waiting) { [weak self] in
            guard let self, self.handingOver else { return }
            self.handingOver = false
            guard self.running, self.bluetoothState.isConnected, self.underWay == 0 else { return self.decide() }
            let wasLive = self.way == .internet && self.remote?.isReachable == true && !self.isOutdated
            self.isOutdated = false
            self.keepColour()
            self.way = .bluetooth
            self.flush()
            if self.state.isConnected, !wasLive { self.set(.connecting) }
            self.announce()
            self.decide()
        }
    }

    private func keepColour() {
        let waiting = remote?.takePreview()
        lastColour = lastColour ?? waiting
    }

    private func handOver(_ changes: [(CoasterCharacteristic, Data)], then done: @escaping () -> Void) {
        guard let (c, bytes) = changes.first else { return done() }
        let next = { [weak self] in _ = self.map { $0.handOver(Array(changes.dropFirst()), then: done) } ?? done() }
        if c == .control, bytes == ControlOpcode.offUntilBack.encoded { remote?.erase(c); return next() }
        guard bluetooth.supports(c) else { return next() }
        var isOver = false
        let limit = MainSchedule.after(handOverLimit) { if !isOver { isOver = true; next() } }
        bluetooth.write(c, bytes) { [weak self] error in
            if error == nil { self?.remote?.madeOverBluetooth(c, bytes) }
            guard !isOver else { return }
            isOver = true
            limit.cancel()
            next()
        }
    }

    private func announce() {
        let isStill = state.isConnected
        state = .connected
        onEvent?(.state(.connected))
        guard isStill else { return toLookAt = [] }
        read(.status) { [weak self] in if case .success(let bytes) = $0 { self?.onEvent?(.notify(.status, bytes)) } }
        toLookAt = Self.silent.union(Self.announced)
        look()
    }

    private func set(_ new: LinkState) {
        guard new != state else { return }
        state = new
        onEvent?(.state(new))
    }
}
