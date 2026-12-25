import CoasterKit
import XCTest
@testable import CoasterRemote

@MainActor
final class World {
    private final class Time { var date = Date(timeIntervalSince1970: 1_797_940_800) }
    private let time = Time()
    var date: Date { get { time.date } set { time.date = newValue } }
    let relay = MemoryRelay(delay: 0)

    final class Coaster {
        let sim: SimulatedCoaster, far: RelaySimulator, key: RelayKey
        final class Clock { var ahead: TimeInterval = 0 }
        let clock: Clock
        @MainActor init(sim: SimulatedCoaster, far: RelaySimulator, key: RelayKey, clock: Clock) { self.sim = sim; self.far = far; self.key = key; self.clock = clock }
    }

    func coaster(_ name: String = "Desk", seed: UInt64 = 42, isNear: Bool = false, days: Int? = nil, beat: TimeInterval = 60, gap: TimeInterval = 0.02, bus: RelayBus? = nil,
                 press: CoasterPress = CoasterPress(action: .off)) -> Coaster {
        let sim = SimulatedCoaster(live: false, seed: seed, historyDays: days ?? 14, name: name, press: press, timeZone: .gmt, now: { [time] in time.date })
        sim.personActive = false
        let key = RelayKey.generate(), clock = Coaster.Clock()
        let far = RelaySimulator(coaster: sim, key: key, bus: bus ?? relay.connect(), timing: .init(gap: gap, beat: beat, connect: 0),
                                 now: { [time] in time.date.addingTimeInterval(clock.ahead) })
        far.isNear = isNear
        return Coaster(sim: sim, far: far, key: key, clock: clock)
    }

    func hub() -> RelayHub {
        let hub = RelayHub(bus: relay.connect())
        hub.start()
        return hub
    }

    static var timing: RemoteLink.Timing {
        var t = RemoteLink.Timing()
        t.confirm = 0.4; t.actionLife = 0.4; t.actionGrace = 0.1; t.previewPause = 0.05; t.silence = 0.3; t.snapshot = 0.05
        return t
    }

    func link(_ c: Coaster, _ hub: RelayHub, notes: URL? = nil, clock: Coaster.Clock = .init()) -> RemoteLink {
        RemoteLink(hub: hub, key: c.key, name: "Coaster", notesURL: notes, timing: Self.timing, now: { [time] in time.date.addingTimeInterval(clock.ahead) })
    }

    func session(_ transport: CoasterTransport, history: HistoryStore? = nil, unsent: URL? = nil, logStall: TimeInterval = 0.3, clock: Coaster.Clock = .init()) -> CoasterSession {
        CoasterSession(transport: transport, history: history ?? HistoryStore(fileURL: nil), pendingURL: unsent, debounce: 0.01, logGrace: 0.01, logStall: logStall,
                       now: { [time] in time.date.addingTimeInterval(clock.ahead) }, timeZone: { .gmt })
    }

    func waiting(_ c: Coaster, _ what: CoasterCharacteristic) -> RelayCommand? {
        let topic = RelayTopics(c.key).wanted(what)
        return relay.retained[topic].flatMap { try? SealedBox.open($0, topic: topic, with: c.key.toCoaster) }.flatMap(RelayCommand.init(data:))
    }
    func state(_ c: Coaster) -> RelayState? {
        let topic = RelayTopics(c.key).state
        return relay.retained[topic].flatMap { try? SealedBox.open($0, topic: topic, with: c.key.fromCoaster) }.flatMap(RelayState.init(data:))
    }

    func sip(_ c: Coaster) {
        c.sim.takeSip(holdingFor: 4)
        date += 4
        c.sim.tick()
    }

    func goOffline(_ c: Coaster, _ link: RemoteLink?) {
        c.far.isOnline = false
        date += 200
        link?.updateReach()
    }
}

@MainActor
final class FlakyBluetooth: CoasterTransport {
    enum Moment { case beforeItArrives, afterItArrives }
    let coaster: World.Coaster
    var loses: Moment?
    private(set) var writes: [(CoasterCharacteristic, Data)] = []
    private var stuck: [(Error?) -> Void] = []
    private var inner: CoasterTransport { coaster.far.bluetooth }

    init(_ coaster: World.Coaster) { self.coaster = coaster }

    var onEvent: ((TransportEvent) -> Void)? { get { inner.onEvent } set { inner.onEvent = newValue } }
    var displayName: String { inner.displayName }
    var isDemo: Bool { true }
    func supports(_ c: CoasterCharacteristic) -> Bool { inner.supports(c) }
    func start() { inner.start() }
    func stop() { inner.stop() }
    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { inner.read(c, completion: completion) }
    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        writes.append((c, data))
        switch loses {
        case nil: return inner.write(c, data, completion: completion)
        case .beforeItArrives: break
        case .afterItArrives: inner.write(c, data) { _ in }
        }
        stuck.append(completion)
    }
    var isStuck: Bool { !stuck.isEmpty }

    func breakOff() {
        loses = nil
        let all = stuck
        stuck = []
        all.forEach { $0(TransportError.notConnected) }
        coaster.far.isNear = false
    }
}
