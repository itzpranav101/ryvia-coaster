import CoasterKit
import XCTest
@testable import CoasterRemote

final class EndToEndTests: RelayTestCase {
    private var world: World!
    private var broker: TinyBroker!
    private var hubs: [RelayHub] = []
    private var coasters: [World.Coaster] = []

    override func setUp() async throws {
        await MainActor.run { world = World(); broker = TinyBroker(user: "home", password: "test") }
        try await broker.start()
    }

    override func tearDown() async throws {
        await MainActor.run {
            hubs.forEach { $0.stop() }
            coasters.forEach { $0.far.stop() }
            broker.stop()
            XCTAssertEqual(broker.problems, [], "somebody broke the protocol")
            (hubs, coasters, broker, world) = ([], [], nil, nil)
        }
    }

    private func bus(password: String = "test") throws -> MQTTClient {
        var t = MQTTClient.Timing()
        t.firstRetry = 0.05; t.lastRetry = 0.2; t.refusedRetry = 0.3; t.answer = 0.5; t.connect = 1
        var address = broker.address
        address.password = password
        return try XCTUnwrap(MQTTClient(plainLocalhost: address, timing: t))
    }

    private func coaster(_ name: String, seed: UInt64) throws -> World.Coaster {
        let c = world.coaster(name, seed: seed, bus: try bus())
        coasters.append(c)
        c.far.start()
        return c
    }

    private func hub(password: String = "test") throws -> RelayHub {
        let h = RelayHub(bus: try bus(password: password))
        hubs.append(h)
        h.start()
        return h
    }

    private func connect(_ c: World.Coaster, _ hub: RelayHub) async -> (RemoteLink, CoasterSession) {
        let link = world.link(c, hub), session = world.session(link)
        session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy && session.history.records.count == c.sim.log.count }
        return (link, session)
    }

    func testTwoCoastersThroughDropsAndTornPackets() async throws {
        var rng = SplitMix64(seed: 77)
        broker.pieces = { Int.random(in: 1...90, using: &rng) }
        let a = try coaster("Desk", seed: 1), b = try coaster("Kitchen", seed: 2), hub = try hub()
        let (linkA, sessionA) = await connect(a, hub), (linkB, sessionB) = await connect(b, hub)
        XCTAssertEqual(sessionA.history.records.map(\.t), a.sim.log.map(\.t))
        XCTAssertEqual(sessionB.history.records.map(\.t), b.sim.log.map(\.t))

        for round in 1...6 {
            let goal = UInt16(3 + round)
            sessionA.edit { $0.goalSips = goal }
            sessionB.edit { $0.goalSips = goal + 20 }
            await pause(Double.random(in: 0...0.03, using: &rng))
            broker.dropAll()
            world.date += 1
            await until("round \(round)") {
                a.sim.cfg.goalSips == goal && b.sim.cfg.goalSips == goal + 20 && !sessionA.hasUnsentChanges && !sessionB.hasUnsentChanges
            }
        }
        await until("nothing waits") { linkA.pending.isEmpty && linkB.pending.isEmpty }
        XCTAssertEqual(sessionA.deviceSettings?.goalSips, 9)
        XCTAssertEqual(sessionB.deviceSettings?.goalSips, 29)
        XCTAssertTrue((a.far.refusals + b.far.refusals).allSatisfy { $0 == .notNewer }, "\(a.far.refusals) \(b.far.refusals)")
        XCTAssertGreaterThan(broker.signIns.count, 3 + 6)
    }

    func testOffWaitsAtTheRelay() async throws {
        let c = try coaster("Desk", seed: 3), hub = try hub()
        let (link, session) = await connect(c, hub)
        world.goOffline(c, link)
        session.send(.turnOff)
        await until("the relay has it") { session.controlStates[.turnOff]?.isDone == true && link.pending == [.control] }
        hub.stop()
        world.date += 7200
        c.sim.tick()
        XCTAssertEqual(c.sim.mode, .atDesk)
        c.far.isOnline = true
        await until("off") { c.sim.mode == .away }
        hub.start()
        await until("seen") { link.pending.isEmpty && link.isReachable && session.isOn == false }
        XCTAssertEqual(link.awayReason, .app)
        XCTAssertFalse(broker.arrivals.isEmpty)
        for m in broker.arrivals {
            XCTAssertNil(m.payload.range(of: Data("Desk".utf8)))
            XCTAssertNil(m.payload.range(of: c.key.data))
            XCTAssertFalse(m.topic.contains(c.key.data.hex))
            XCTAssertLessThanOrEqual(m.payload.count, SealedBox.maxBytes)
        }
    }

    func testAWrongPasswordReachesThePerson() async throws {
        let c = try coaster("Desk", seed: 4), hub = try hub(password: "wrong")
        let link = world.link(c, hub), session = world.session(link)
        session.start()
        await until("said") { hub.status == .wrongPassword }
        XCTAssertEqual(session.link, .failed("The relay doesn't accept this user name or password."))
        XCTAssertFalse(session.isConnected)
        XCTAssertNil(link.lastSeen)
    }

    func testBestLinkInRoughWeather() async throws {
        for seed in [11, 12, 13] as [UInt64] {
            var rng = SplitMix64(seed: seed)
            let c = try coaster("Desk", seed: seed), hub = try hub()
            let link = BestLink(bluetooth: c.far.bluetooth, remote: world.link(c, hub), handOverLimit: 0.3, patience: 0.3)
            let session = world.session(link)
            session.start()
            await until("connected") { session.isConnected && session.deviceSettings != nil }
            for i in 1...30 {
                switch Int.random(in: 0..<7, using: &rng) {
                case 0: c.far.isNear.toggle()
                case 1: broker.dropAll()
                case 2: session.edit { $0.goalSips = UInt16(i) }
                case 3: session.setPresence(CoasterPresence(enabled: false, minutes: UInt8(i)))
                case 4: c.far.isOnline.toggle()
                case 5: session.send(Bool.random(using: &rng) ? .turnOff : .turnOn)
                default: world.sip(c)
                }
                world.date += 0.5
                await pause(Double.random(in: 0...0.03, using: &rng))
            }
            session.edit { $0.goalSips = 40 }
            c.far.isOnline = Bool.random(using: &rng)
            c.far.isNear = !c.far.isOnline || Bool.random(using: &rng)
            let last = Bool.random(using: &rng) ? ControlOpcode.turnOff : .turnOn
            await until("ready, seed \(seed)") { session.isConnected && session.controlStates[last] != .running }
            session.send(last)
            await until("switched, seed \(seed)") { session.controlStates[last] != .running }
            if session.controlStates[last]?.isDone != true {
                await until("ready again") { session.isConnected }
                session.send(last)
                await until("switched") { session.controlStates[last]?.isDone == true }
            }
            c.far.isOnline = true
            await until("agreed, seed \(seed)") {
                session.isConnected && !session.hasUnsentChanges && c.sim.cfg.goalSips == 40 && session.deviceSettings?.goalSips == 40
                    && session.presence == c.sim.presence && session.history.records.count == c.sim.log.count && link.remote?.pending == []
            }
            await pause(0.15)
            await until("settled, seed \(seed)") {
                c.sim.cfg.goalSips == 40 && session.deviceSettings?.goalSips == 40 && session.presence == c.sim.presence
                    && c.sim.mode == (last == .turnOff ? .away : .atDesk) && session.isOn == (last == .turnOn)
                    && !session.hasUnsentChanges && link.remote?.pending == []
            }
            await pause(0.05)
            XCTAssertTrue(session.isConnected)
            XCTAssertFalse(session.hasUnsentChanges)
            XCTAssertEqual(c.sim.cfg.goalSips, 40, "seed \(seed)")
            XCTAssertEqual(session.deviceSettings?.goalSips, 40, "seed \(seed)")
            XCTAssertEqual(c.sim.mode, last == .turnOff ? .away : .atDesk, "seed \(seed)")
            XCTAssertEqual(session.isOn, last == .turnOn, "seed \(seed)")
            XCTAssertEqual(session.presence, c.sim.presence, "seed \(seed)")
            XCTAssertEqual(session.status?.drinksToday, UInt16(c.sim.drinksToday), "seed \(seed)")
            XCTAssertEqual(session.history.records.map(\.t), c.sim.log.map(\.t), "seed \(seed)")
            XCTAssertEqual(link.remote?.pending, [], "seed \(seed)")
            XCTAssertTrue(c.far.refusals.allSatisfy { $0 == .notNewer || $0 == .expired }, "\(c.far.refusals)")
            session.stop()
            c.far.stop()
            hub.stop()
        }
    }
}
