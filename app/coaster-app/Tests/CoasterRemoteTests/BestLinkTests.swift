import CoasterKit
import XCTest
@testable import CoasterRemote

final class BestLinkTests: RelayTestCase {
    private var world: World!
    private var hubs: [RelayHub] = []

    override func setUp() async throws { await MainActor.run { world = World() } }
    override func tearDown() async throws {
        await MainActor.run { hubs.forEach { $0.stop() }; hubs = []; world = nil }
    }

    @MainActor private final class Setup {
        let coaster: World.Coaster, bluetooth: FlakyBluetooth, remote: RemoteLink, link: BestLink, session: CoasterSession
        var states: [LinkState] = []
        init(_ c: World.Coaster, _ b: FlakyBluetooth, _ r: RemoteLink, _ l: BestLink, _ s: CoasterSession) { coaster = c; bluetooth = b; remote = r; link = l; session = s }
        var sim: SimulatedCoaster { coaster.sim }
        var far: RelaySimulator { coaster.far }
    }

    private func hub(started: Bool = true) -> RelayHub {
        let h = RelayHub(bus: world.relay.connect())
        if started { h.start() }
        hubs.append(h)
        return h
    }

    private func app(for c: World.Coaster, hub: RelayHub? = nil, notes: URL? = nil) -> Setup {
        let bluetooth = FlakyBluetooth(c), remote = world.link(c, hub ?? self.hub(), notes: notes)
        let link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3), session = world.session(link)
        return Setup(c, bluetooth, remote, link, session)
    }

    private func start(near: Bool, notes: URL? = nil) async -> Setup {
        let s = app(for: world.coaster("Desk", isNear: near), notes: notes)
        s.far.start()
        s.session.start()
        await until("connected") { s.link.route == (near ? .bluetooth : .internet) && s.remote.isReachable && s.session.isConnected }
        await until("settled") { s.session.deviceSettings != nil && !s.session.syncState.isBusy }
        await pause(0.08)
        return s
    }

    private func breaks(_ s: Setup) -> () -> Int {
        var count = 0
        let passOn = s.link.onEvent
        s.link.onEvent = { event in
            if case .state(let state) = event, !state.isConnected { count += 1 }
            passOn?(event)
        }
        return { count }
    }

    func testBluetoothFirstThenInternetAndBack() async throws {
        let s = await start(near: true), breaks = breaks(s)
        XCTAssertTrue(s.session.supportsNetwork)
        XCTAssertNil(s.link.valuesTakenAt)
        s.far.isNear = false
        XCTAssertEqual(s.link.route, .internet)
        XCTAssertTrue(s.session.isConnected)
        XCTAssertNotNil(s.session.status)
        XCTAssertFalse(s.session.supportsNetwork, "Wi-Fi can't be set up from afar")
        world.sip(s.coaster)
        await until("sips still come in") { s.session.history.records.count == s.sim.log.count }
        s.far.isNear = true
        await until("back") { s.link.route == .bluetooth }
        XCTAssertTrue(s.session.supportsNetwork)
        XCTAssertNotNil(s.session.status)
        XCTAssertEqual(breaks(), 0, "the session never lost the coaster")
        s.session.stop()
        XCTAssertEqual(s.link.route, .none)
        XCTAssertEqual(s.link.state, .idle)
        XCTAssertEqual(s.remote.state, .idle)
    }

    func testOutOfReachBothWaysShowsWhatWasLastKnown() async throws {
        let s = await start(near: true)
        s.far.isOnline = false
        world.date += 200
        s.remote.updateReach()
        s.sim.tick()
        s.session.send(.start(seconds: 600, hue: 1, flags: []))
        s.session.edit { $0.goalSips = 11 }
        await until("saved") { !s.session.hasUnsentChanges }
        let drunk = s.sim.drinksToday
        s.far.isNear = false
        XCTAssertEqual(s.link.route, .none)
        XCTAssertTrue(s.session.isConnected)
        XCTAssertEqual(s.session.deviceSettings?.goalSips, 11)
        XCTAssertEqual(s.session.status?.drinksToday, UInt16(drunk))
        XCTAssertEqual(try XCTUnwrap(s.session.timerRemaining(at: world.date)), 600, accuracy: 0.5, "not the idle one the relay remembers")
        XCTAssertEqual(try XCTUnwrap(s.link.valuesTakenAt).timeIntervalSince(world.date), 0, accuracy: 0.1)
        s.session.edit { $0.hue = 5 }
        await until("waits") { s.remote.pending == [.settings] }
        s.far.isOnline = true
        await until("arrived, and the other change is still there") { s.sim.cfg.hue == 5 && s.link.route == .internet }
        XCTAssertEqual(s.sim.cfg.goalSips, 11)
    }

    func testTheRelaysOlderStateDoesNotBringOldValuesBack() async throws {
        let s = await start(near: true)
        s.coaster.clock.ahead = 2
        s.sim.pressButton()
        await until("told") { s.remote.awayReason == .button }
        s.far.isOnline = false
        world.date += 1
        s.session.setPresence(CoasterPresence(enabled: true, minutes: 17))
        s.session.edit { $0.goalSips = 17 }
        await until("saved") { !s.session.hasUnsentChanges && s.sim.presence.minutes == 17 }
        s.far.isNear = false
        XCTAssertEqual(s.session.presence?.minutes, 17)
        XCTAssertEqual(s.session.deviceSettings?.goalSips, 17)
        var bytes: Data?
        s.link.read(.presence) { bytes = try? $0.get() }
        XCTAssertEqual(bytes, Data([1, 17]))
        world.date += 30
        s.sim.write(.presence, Data([1, 18])) { _ in }
        s.far.isOnline = true
        await until("the coaster has the last word") { s.session.presence?.minutes == 18 }
    }

    func testAnotherPhoneChangesSomethingWhileThisOneIsNear() async throws {
        let s = await start(near: true)
        let other = world.session(world.link(s.coaster, hub()))
        other.start()
        await until("the other one, too") { other.isConnected && other.deviceSettings != nil && !other.syncState.isBusy }
        other.edit { $0.goalSips = 23 }
        other.setPresence(CoasterPresence(enabled: true, minutes: 13))
        await until("seen over Bluetooth") { s.session.deviceSettings?.goalSips == 23 && s.session.presence?.minutes == 13 }
        XCTAssertEqual(s.link.route, .bluetooth)
        s.session.edit { $0.hue = 99 }
        await until("changed") { !s.session.hasUnsentChanges }
        XCTAssertEqual(s.sim.cfg.goalSips, 23)
        XCTAssertEqual(s.sim.cfg.hue, 99)
        XCTAssertEqual(s.bluetooth.writes.filter { $0.0 == .settings }.count, 1)
    }

    func testAChangeThatArrivesAroundTheSwitchIsSeen() async throws {
        let s = await start(near: true), breaks = breaks(s)
        let other = world.link(s.coaster, hub())
        other.start()
        await until("the other one, too") { other.state.isConnected }
        hubs[0].stop()
        other.write(.presence, Data([0, 44])) { _ in }
        other.write(.identity, Data("Shelf".utf8)) { _ in }
        await until("changed") { s.sim.presence.minutes == 44 && s.sim.identity == "Shelf" }
        XCTAssertNotEqual(s.session.presence?.minutes, 44)
        hubs[0].start()
        await until("relay ready") { s.remote.isReachable && s.remote.state.isConnected }
        s.far.isNear = false
        await until("seen") { s.session.presence?.minutes == 44 && s.session.identity == "Shelf" }
        XCTAssertEqual(breaks(), 0)

        other.write(.settings, { var new = s.sim.cfg; new.goalSips = 45; return new.encoded() }()) { _ in }
        s.far.isNear = true
        await until("the settings, too") { s.link.route == .bluetooth && s.session.deviceSettings?.goalSips == 45 }
    }


    func testASettingUnderWayWhenBluetoothBreaksOff() async throws {
        for moment in [FlakyBluetooth.Moment.beforeItArrives, .afterItArrives] {
            let s = await start(near: true)
            s.bluetooth.loses = moment
            s.session.edit { $0.goalSips = 7 }
            await until("under way") { s.bluetooth.isStuck }
            s.bluetooth.breakOff()
            XCTAssertEqual(s.link.route, .internet)
            await until("arrived the other way") { !s.session.hasUnsentChanges }
            XCTAssertEqual(s.sim.cfg.goalSips, 7)
            guard case .saved = s.session.saveState else { return XCTFail("\(s.session.saveState)") }
            XCTAssertEqual(s.far.carriedOut.filter { $0.0 == .settings }.count, 1)
            s.session.stop()
        }
    }

    func testAOneOffUnderWayWhenBluetoothBreaksOffIsNeverDoneTwice() async throws {
        for moment in [FlakyBluetooth.Moment.beforeItArrives, .afterItArrives] {
            let s = await start(near: true)
            let before = s.sim.drinksToday
            s.bluetooth.loses = moment
            s.session.send(.undoLast)
            XCTAssertTrue(s.bluetooth.isStuck)
            s.bluetooth.breakOff()
            XCTAssertEqual(s.session.controlStates[.undoLast], .failed(try XCTUnwrap(RemoteLink.unsure.errorDescription)))
            await pause(0.15)
            XCTAssertEqual(s.sim.drinksToday, moment == .afterItArrives ? before - 1 : before)
            XCTAssertFalse(s.far.carriedOut.contains { $0.0 == .control })
            s.session.stop()
        }
    }

    func testAnUndoUnderWayOverTheRelayWhenBluetoothAppears() async throws {
        let s = await start(near: false), breaks = breaks(s)
        let before = s.sim.drinksToday
        world.relay.isHolding = true
        s.session.send(.undoLast)
        s.far.isNear = true
        await pause(0.1)
        XCTAssertEqual(s.link.route, .internet, "it waits for the answer")
        XCTAssertEqual(s.session.controlStates[.undoLast], .running)
        world.relay.isHolding = false
        await until("answered") { s.session.controlStates[.undoLast]?.isDone == true }
        await until("then it switches") { s.link.route == .bluetooth }
        await pause(0.05)
        XCTAssertEqual(s.sim.drinksToday, before - 1)
        XCTAssertFalse(s.bluetooth.writes.contains { $0.0 == .control })
        XCTAssertEqual(breaks(), 0)
    }

    func testASilentCoasterDoesNotHoldUpBluetooth() async throws {
        let s = await start(near: false)
        s.far.isOnline = false
        s.session.send(.undoLast)
        s.session.send(.turnOff)
        s.session.syncLog()
        await pause(0.05)
        let before = s.sim.drinksToday
        s.far.isNear = true
        s.session.edit { $0.goalSips = 31 }
        s.session.setPresence(CoasterPresence(enabled: false, minutes: 31))
        await pause(0.05)
        XCTAssertEqual(s.link.route, .internet)
        await until("Bluetooth", limit: 1) { s.link.route == .bluetooth }
        await until("all there") { s.sim.cfg.goalSips == 31 && s.sim.presence.minutes == 31 && s.sim.mode == .away && !s.session.hasUnsentChanges }
        XCTAssertEqual(s.sim.drinksToday, before, "a one-off is not repeated")
        XCTAssertFalse(s.bluetooth.writes.contains { $0.1 == ControlOpcode.undoLast.encoded })
        XCTAssertEqual(s.session.isOn, false)
        XCTAssertEqual(s.remote.pending, [])
        s.sim.pressButton()
        s.far.isOnline = true
        await until("online") { s.remote.awayReason == .atDesk }
        await pause(0.2)
        XCTAssertEqual(s.sim.mode, .atDesk)
        XCTAssertEqual(s.sim.drinksToday, before)
    }

    func testATapWhileTheRelayGoesDownAndBluetoothComes() async throws {
        let s = await start(near: false)
        world.relay.isHolding = true
        s.session.send(.undoLast)
        s.far.isNear = true
        await pause(0.05)
        XCTAssertEqual(s.link.route, .internet)
        s.session.send(.turnOff)
        var ok: Bool?
        s.session.send(.start(seconds: 60, hue: 0, flags: [])) { ok = $0 }
        world.relay.isUp = false
        await until("off") { s.sim.mode == .away && s.link.route == .bluetooth }
        await until("told") { s.session.controlStates[.turnOff]?.isDone == true && ok != nil }
        XCTAssertEqual(s.session.controlStates[.undoLast], .failed(try XCTUnwrap(RemoteLink.unsure.errorDescription)))
        XCTAssertEqual(s.bluetooth.writes.filter { $0.0 == .control }.map(\.1), [ControlOpcode.turnOff.encoded])
        XCTAssertEqual(s.bluetooth.writes.filter { $0.0 == .timer }.count, 1)
    }

    func testSettingsWrittenWhileTheWaysChangeAllTheTime() async throws {
        let s = await start(near: true)
        for i in 1...20 {
            s.session.edit { $0.goalSips = UInt16(i) }
            await pause(0.015)
            s.far.isNear.toggle()
            await pause(0.01)
        }
        await until("the last one won") { !s.session.hasUnsentChanges && s.sim.cfg.goalSips == 20 }
        await pause(0.2)
        XCTAssertEqual(s.sim.cfg.goalSips, 20)
        XCTAssertEqual(s.session.deviceSettings?.goalSips, 20)
    }


    func testAWaitingChangeIsHandedOverByBluetooth() async throws {
        let s = await start(near: false)
        world.goOffline(s.coaster, s.remote)
        XCTAssertEqual(s.link.route, .none)
        s.session.edit { $0.goalSips = 5 }
        s.session.send(.turnOff)
        await until("both wait") { s.remote.pending == [.settings, .control] }
        s.far.isNear = true
        await until("here") { s.link.route == .bluetooth }
        XCTAssertEqual(s.sim.cfg.goalSips, 5)
        XCTAssertEqual(s.sim.mode, .away)
        XCTAssertEqual(s.session.deviceSettings?.goalSips, 5)
        XCTAssertEqual(s.session.isOn, false)
        await until("nothing waits") { s.remote.pending.isEmpty }
        s.sim.pressButton()
        XCTAssertEqual(s.sim.mode, .atDesk)
        world.date += 3600
        s.far.isOnline = true
        await until("online") { s.remote.isReachable }
        await pause(0.1)
        XCTAssertEqual(s.sim.mode, .atDesk)
        XCTAssertFalse(s.far.carriedOut.contains { $0.0 == .control || $0.0 == .settings })
    }

    func testANewerChangeOverBluetoothBeatsAnOlderOneThatWaits() async throws {
        let notes = tempURL("notes.json")
        let c = world.coaster("Desk", isNear: false)
        let first = app(for: c, notes: notes)
        c.far.start()
        first.session.start()
        await until("connected") { first.session.isConnected && first.session.deviceSettings != nil }
        world.goOffline(c, first.remote)
        first.session.edit { $0.goalSips = 5 }
        first.session.send(.turnOff)
        await until("both wait") { first.remote.pending == [.settings, .control] }
        first.session.stop()
        hubs[0].stop()

        world.date += 86_400
        c.sim.tick()
        c.far.isNear = true
        let offline = app(for: c, hub: hub(started: false), notes: notes)
        offline.session.start()
        await until("near") { offline.link.route == .bluetooth && offline.session.deviceSettings != nil }
        XCTAssertNotEqual(offline.session.deviceSettings?.goalSips, 5)
        offline.session.edit { $0.goalSips = 8 }
        offline.session.send(.turnOn)
        await until("changed") { !offline.session.hasUnsentChanges && offline.session.controlStates[.turnOn]?.isDone == true }
        offline.session.stop()

        world.date += 60
        c.far.isNear = false
        let later = app(for: c, notes: notes)
        later.session.start()
        await until("connected") { later.session.isConnected }
        await until("the old ones are taken back") { later.remote.pending.isEmpty && !self.world.relay.retained.keys.contains { $0.contains("/c/") } }
        XCTAssertEqual(later.session.deviceSettings?.goalSips, 8, "the newest known value, not what the relay last heard")
        c.far.isOnline = true
        await until("online") { later.remote.isReachable }
        await pause(0.1)
        XCTAssertEqual(c.sim.cfg.goalSips, 8)
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .control || $0.0 == .settings })
    }

    func testAnOlderChangeThatSlippedThroughIsPutRight() async throws {
        let s = await start(near: false)
        s.far.countsOwnChanges = false
        world.goOffline(s.coaster, s.remote)
        s.session.edit { $0.goalSips = 5 }
        s.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("waits") { s.remote.pending == [.settings, .presence] }
        world.relay.isUp = false
        await until("noticed") { !s.session.isConnected }
        world.date += 100
        s.far.isNear = true
        await until("near") { s.link.route == .bluetooth && s.session.deviceSettings != nil }
        s.session.edit { $0.goalSips = 8 }
        s.session.setPresence(CoasterPresence(enabled: false, minutes: 8))
        await until("changed") { !s.session.hasUnsentChanges && s.sim.presence.minutes == 8 }
        XCTAssertEqual(s.sim.cfg.goalSips, 8)

        hubs[0].stop()
        world.date += 100
        world.relay.isUp = true
        s.far.isOnline = true
        await until("the old one got through") { s.sim.cfg.goalSips == 5 }
        world.date += 10
        s.sim.pressButton()
        await pause(0.05)
        s.far.isNear = false
        hubs[0].start()
        await until("put right") { s.sim.cfg.goalSips == 8 && s.sim.presence.minutes == 8 }
        await until("and shown") { s.session.deviceSettings?.goalSips == 8 && s.session.presence?.minutes == 8 }
        await pause(0.15)
        XCTAssertEqual(s.far.carriedOut.filter { $0.0 == .settings }.count, 2, "the old one and the correction, no more")
        XCTAssertEqual(s.sim.mode, .away, "nothing else was touched")
    }

    func testAnOlderChangeThatSlipsThroughWhileNearIsPutRightAtOnce() async throws {
        let s = await start(near: false)
        s.far.countsOwnChanges = false
        world.goOffline(s.coaster, s.remote)
        s.session.edit { $0.goalSips = 5 }
        await until("waits") { s.remote.pending == [.settings] }
        s.session.stop()
        hubs[0].stop()

        world.date += 60
        s.far.isNear = true
        let slow = hub(started: false), next = app(for: s.coaster, hub: slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        next.session.edit { $0.goalSips = 7 }
        await until("changed") { !next.session.hasUnsentChanges }
        next.session.edit { $0.goalSips = 8 }
        await until("and again") { !next.session.hasUnsentChanges }
        s.far.isOnline = true
        await until("the old one got through") { s.sim.cfg.goalSips == 5 }
        slow.start()
        await until("put right") { s.sim.cfg.goalSips == 8 && next.session.deviceSettings?.goalSips == 8 }
        await pause(0.2)
        XCTAssertEqual(s.sim.cfg.goalSips, 8)
        XCTAssertEqual(next.link.route, .bluetooth)
        XCTAssertEqual(s.far.carriedOut.filter { $0.0 == .settings }.count, 2)
        XCTAssertEqual(next.bluetooth.writes.filter { $0.0 == .settings }.count, 2, "the old one was not handed over")
    }

    func testAChangeMadeWhileAnotherIsBeingPutRight() async throws {
        let s = await start(near: false)
        s.far.countsOwnChanges = false
        world.goOffline(s.coaster, s.remote)
        s.session.send(.turnOff)
        await until("waits") { s.remote.pending == [.control] }
        s.session.stop()
        hubs[0].stop()

        world.date += 60
        s.far.isNear = true
        let bus = LossyBus(world.relay.connect()), slow = RelayHub(bus: bus), next = app(for: s.coaster, hub: slow)
        hubs.append(slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        next.session.send(.turnOn)
        await until("on") { next.session.controlStates[.turnOn]?.isDone == true }
        s.far.isOnline = true
        await until("the old one got through") { s.sim.mode == .away }
        await pause(0.05)
        bus.isStuck = true
        slow.start()
        await pause(0.1)
        XCTAssertEqual(s.sim.mode, .away)
        next.session.send(.turnOff)
        await until("done") { next.session.controlStates[.turnOff]?.isDone == true }
        bus.isStuck = false
        await until("both arrived") { s.far.carriedOut.filter { $0.0 == .control }.count >= 2 }
        await until("off in the end") { s.sim.mode == .away && next.session.isOn == false }
        await pause(0.2)
        XCTAssertEqual(s.sim.mode, .away)
        XCTAssertEqual(next.session.isOn, false)
        XCTAssertEqual(next.remote.pending, [])
    }

    func testTheNewestOfThreeWins() async throws {
        let s = await start(near: false)
        s.far.countsOwnChanges = false
        world.goOffline(s.coaster, s.remote)
        s.session.edit { $0.goalSips = 5 }
        await until("waits") { s.remote.pending == [.settings] }
        s.session.stop()
        hubs[0].stop()

        world.date += 60
        s.far.isNear = true
        let bus = LossyBus(world.relay.connect()), slow = RelayHub(bus: bus), next = app(for: s.coaster, hub: slow)
        hubs.append(slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        next.session.edit { $0.goalSips = 8 }
        await until("changed") { !next.session.hasUnsentChanges }
        world.relay.isHolding = true
        s.far.isOnline = true
        await until("the first one got through") { s.sim.cfg.goalSips == 5 }
        await pause(0.05)
        world.date += 1
        s.far.isNear = false
        slow.start()
        await until("over the relay") { next.session.isConnected && next.session.deviceSettings != nil }
        bus.isStuck = true
        next.session.edit { $0.goalSips = 9 }
        await pause(0.05)
        world.relay.isHolding = false
        await pause(0.05)
        bus.isStuck = false
        await until("the newest") { s.sim.cfg.goalSips == 9 && !next.session.hasUnsentChanges }
        await pause(0.2)
        XCTAssertEqual(s.sim.cfg.goalSips, 9)
        XCTAssertEqual(next.session.deviceSettings?.goalSips, 9)
        XCTAssertEqual(next.remote.pending, [])
    }

    func testNothingIsPutRightThatIsNotWrong() async throws {
        let s = await start(near: false)
        s.session.send(.turnOff)
        await until("off") { s.sim.mode == .away && s.remote.pending.isEmpty && s.session.isOn == false }
        hubs[0].stop()
        s.far.isNear = true
        await until("near") { s.link.route == .bluetooth }
        let sent = world.relay.taken.count
        world.relay.isHolding = true
        hubs[0].start()
        s.session.send(.turnOn)
        await until("on") { s.session.controlStates[.turnOn]?.isDone == true }
        await pause(0.1)
        world.relay.isHolding = false
        await pause(0.1)
        let commands = world.relay.taken.dropFirst(sent).filter { $0.topic.contains("/c/") }
        XCTAssertEqual(commands.count, 0)
        XCTAssertEqual(s.sim.mode, .atDesk)
    }

    func testAnOvertakenChangeIsNeverHandedOver() async throws {
        let s = await start(near: false)
        world.goOffline(s.coaster, s.remote)
        s.session.edit { $0.goalSips = 5 }
        await until("waits") { s.remote.pending == [.settings] }
        s.session.stop()
        hubs[0].stop()

        world.date += 60
        s.far.isNear = true
        let slow = hub(started: false), next = app(for: s.coaster, hub: slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        for goal in [7, 8] as [UInt16] {
            next.session.edit { $0.goalSips = goal }
            await until("changed") { !next.session.hasUnsentChanges }
        }
        slow.start()
        await until("taken back") { self.world.relay.retained[RelayTopics(s.coaster.key).wanted(.settings)] == nil }
        next.session.edit { $0.goalSips = 9 }
        await until("changed") { !next.session.hasUnsentChanges }
        XCTAssertEqual(next.remote.pending, [])
        s.far.isOnline = true
        await until("online") { next.remote.isReachable }
        await pause(0.2)
        XCTAssertEqual(s.sim.cfg.goalSips, 9)
        XCTAssertEqual(next.session.deviceSettings?.goalSips, 9)
        XCTAssertFalse(s.far.carriedOut.contains { $0.0 == .settings })
        XCTAssertEqual(next.bluetooth.writes.filter { $0.0 == .settings }.count, 3)
    }

    func testWhatFailedOnTheRelayIsDoneAgainOverBluetooth() async throws {
        let c = world.coaster("Desk", isNear: false), bus = LossyBus(world.relay.connect()), hub = RelayHub(bus: bus)
        hubs.append(hub)
        hub.start()
        c.far.start()
        let s = app(for: c, hub: hub)
        s.session.start()
        await until("connected") { s.link.route == .internet && s.session.history.records.count == s.sim.log.count && !s.session.syncState.isBusy }
        let before = c.far.carriedOut.count
        bus.loses = { _ in c.far.carriedOut.count > before }
        world.sip(c)
        await until("asked in vain") { c.far.carriedOut.count > before && s.session.syncState.isBusy }
        c.far.isNear = true
        await pause(0.02)
        XCTAssertEqual(s.link.route, .internet, "something is under way")
        world.relay.isUp = false
        await until("switched") { s.link.route == .bluetooth }
        await until("and the sip is there") { s.session.history.records.count == s.sim.log.count }
        XCTAssertEqual(s.session.history.records.map(\.t), s.sim.log.map(\.t))
    }

    func testOffUntilImBackIsNotCarriedOutWhenBack() async throws {
        let s = await start(near: false)
        world.goOffline(s.coaster, s.remote)
        s.session.send(.offUntilBack)
        await until("waits") { s.remote.pending == [.control] }
        s.far.isNear = true
        await until("back") { s.link.route == .bluetooth && s.remote.pending.isEmpty }
        s.far.isOnline = true
        await until("online") { s.remote.isReachable }
        await pause(0.1)
        XCTAssertEqual(s.sim.mode, .atDesk)
        XCTAssertEqual(s.session.isOn, true)
    }

    func testAWaitingChangeThatTurnsUpAfterBluetooth() async throws {
        let s = await start(near: false)
        world.goOffline(s.coaster, s.remote)
        s.session.edit { $0.goalSips = 5 }
        await until("waits") { s.remote.pending == [.settings] }
        s.session.stop()
        hubs[0].stop()

        s.far.isNear = true
        let slow = hub(started: false), next = app(for: s.coaster, hub: slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        XCTAssertNotEqual(next.session.deviceSettings?.goalSips, 5)
        slow.start()
        await until("handed over, and the session looked again") { s.sim.cfg.goalSips == 5 && next.session.deviceSettings?.goalSips == 5 }
        await until("done") { next.remote.pending.isEmpty && next.session.isConnected }
        XCTAssertEqual(next.bluetooth.writes.filter { $0.0 == .settings }.count, 1)
    }

    func testWhatWasCarriedOutLongAgoIsNotHandedOverAgain() async throws {
        let s = await start(near: false)
        s.session.send(.turnOff)
        await until("off") { s.sim.mode == .away && s.remote.pending.isEmpty && s.session.isOn == false }
        s.session.stop()
        hubs[0].stop()
        world.date += 60
        s.sim.pressButton()
        XCTAssertEqual(s.sim.mode, .atDesk)
        await pause(0.1)
        s.far.isOnline = false
        world.date += 7 * 86_400
        s.sim.tick()
        XCTAssertNotNil(world.relay.retained[RelayTopics(s.coaster.key).wanted(.control)])

        s.far.isNear = true
        let slow = hub(started: false), next = app(for: s.coaster, hub: slow)
        next.session.start()
        await until("near") { next.link.route == .bluetooth && next.session.deviceSettings != nil }
        slow.start()
        await until("the relay, too") { next.remote.lastSeen != nil && next.remote.state.isConnected }
        await pause(0.1)
        XCTAssertEqual(s.sim.mode, .atDesk)
        XCTAssertFalse(next.bluetooth.writes.contains { $0.0 == .control })
        XCTAssertEqual(next.remote.pending, [])
    }

    func testAHandOverThatGetsStuckDoesNotHoldUpTheConnection() async throws {
        let s = await start(near: false)
        world.goOffline(s.coaster, s.remote)
        s.session.setIdentity("Attic")
        await until("waits") { s.remote.pending == [.identity] }
        s.bluetooth.loses = .beforeItArrives
        s.far.isNear = true
        await until("connected all the same") { s.link.route == .bluetooth }
        XCTAssertEqual(s.remote.pending, [.identity], "it still waits at the relay")
        XCTAssertEqual(s.bluetooth.writes.filter { $0.0 == .identity }.count, 1, "not tried over and over")
    }


    func testBluetoothAlone() async throws {
        let c = world.coaster("Desk", isNear: true)
        c.far.start()
        let link = BestLink(bluetooth: c.far.bluetooth), session = world.session(link)
        session.start()
        await until("connected") { session.isConnected && session.deviceSettings != nil }
        XCTAssertEqual(link.route, .bluetooth)
        c.far.isNear = false
        XCTAssertEqual(session.link, .connecting)
        XCTAssertEqual(link.route, .none)

        let remote = world.link(c, hub())
        link.use(remote)
        await until("takes over") { link.route == .internet && session.isConnected }
        link.use(nil)
        XCTAssertEqual(link.route, .none)
        XCTAssertFalse(session.isConnected)
        XCTAssertEqual(remote.state, .idle)
        c.far.isNear = true
        await until("still works") { link.route == .bluetooth && session.isConnected }
    }

    func testWithoutBluetoothTheRelaysProblemIsShown() async throws {
        world.relay.isUp = false
        let c = world.coaster(), off = DeadBluetooth()
        let link = BestLink(bluetooth: off, remote: world.link(c, hub()))
        var states: [LinkState] = []
        link.onEvent = { if case .state(let s) = $0 { states.append(s) } }
        link.start()
        off.onEvent?(.state(.bluetoothOff))
        await until("said") { link.state == .failed("The relay doesn't answer.") }
        c.far.start()
        world.relay.isUp = true
        await until("works without Bluetooth") { link.route == .internet }
        XCTAssertEqual(states.last, .connected)
        link.use(nil)
        XCTAssertEqual(link.state, .bluetoothOff)
    }


    func testTheSimulatorKnowsWhoIsThere() async throws {
        let s = await start(near: true)
        XCTAssertEqual(s.remote.bluetoothClients, 1)
        s.session.setPresence(CoasterPresence(enabled: true, minutes: 1))
        await until("set") { s.sim.presence.enabled }
        world.date += 300
        s.sim.tick()
        XCTAssertEqual(s.sim.mode, .atDesk, "somebody is there")
        s.far.isNear = false
        world.date += 61
        s.sim.tick()
        await until("went away by itself") { s.remote.awayReason == .presence && s.session.isOn == false }
        s.far.isNear = true
        await until("and came back") { s.link.route == .bluetooth && s.sim.mode == .atDesk }

        s.session.send(.offUntilBack)
        await until("off") { s.session.isOn == false }
        s.sim.tick()
        XCTAssertEqual(s.sim.mode, .away, "who is there at that moment is not back")
        s.far.isNear = false
        await until("known") { s.remote.awayReason == .untilBack }
        s.far.isNear = true
        await until("back") { s.sim.mode == .atDesk && s.session.isOn == true }
    }
}

@MainActor
final class DeadBluetooth: CoasterTransport {
    var onEvent: ((TransportEvent) -> Void)?
    let displayName = "Coaster", isDemo = false
    func supports(_ c: CoasterCharacteristic) -> Bool { false }
    func start() {}
    func stop() {}
    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { completion(.failure(TransportError.notConnected)) }
    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) { completion(TransportError.notConnected) }
}
