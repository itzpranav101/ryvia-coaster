import CoasterKit
import XCTest
@testable import CoasterRemote

final class RemoteEdgeTests: RelayTestCase {
    private var world: World!
    private var hubs: [RelayHub] = []

    override func setUp() async throws { await MainActor.run { world = World() } }
    override func tearDown() async throws {
        await MainActor.run { hubs.forEach { $0.stop() }; hubs = []; world = nil }
    }

    private func hub() -> RelayHub { let h = world.hub(); hubs.append(h); return h }

    private func connected() async -> (World.Coaster, RemoteLink, CoasterSession) {
        let c = world.coaster(), link = world.link(c, hub()), session = world.session(link)
        c.far.start(); session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy && session.lightNow != nil }
        await pause(0.08)
        return (c, link, session)
    }

    @MainActor private final class Phone {
        var ahead: TimeInterval
        let link: RemoteLink
        init(_ world: World, _ c: World.Coaster, _ hub: RelayHub, ahead: TimeInterval, notes: URL? = nil) {
            self.ahead = ahead
            let box = Box(); box.ahead = ahead
            link = RemoteLink(hub: hub, key: c.key, notesURL: notes, timing: World.timing, now: { world.date.addingTimeInterval(box.ahead) })
            self.box = box
        }
        final class Box { var ahead: TimeInterval = 0 }
        private let box: Box
        func set(ahead new: TimeInterval) { ahead = new; box.ahead = new }
    }


    func testNothingIsKeptAlive() async throws {
        weak var link: RemoteLink?, hub: RelayHub?, best: BestLink?, session: CoasterSession?
        let c = world.coaster()
        c.far.start()
        func use() async {
            let h = RelayHub(bus: world.relay.connect()), r = world.link(c, h), b = BestLink(bluetooth: FlakyBluetooth(c), remote: r), s = world.session(b)
            h.start(); s.start()
            await until("connected") { s.isConnected && s.lightNow != nil }
            s.edit { $0.goalSips = 9 }; s.setPresence(CoasterPresence(enabled: true, minutes: 9))
            (link, hub, best, session) = (r, h, b, s)
        }
        await use()
        await pause(1)
        XCTAssertNil(session); XCTAssertNil(best); XCTAssertNil(link); XCTAssertNil(hub)
        c.far.stop()
    }

    func testNothingIsHeardAfterStop() async throws {
        let (c, link, session) = await connected()
        var states: [LinkState] = [], packets = 0, answers = 0
        session.stop()
        link.onEvent = { if case .state(let s) = $0 { states.append(s) } else { packets += 1 } }
        c.sim.pressButton()
        world.sip(c)
        world.relay.isUp = false
        await pause(0.1)
        world.relay.isUp = true
        await pause(0.7)
        XCTAssertEqual(states, []); XCTAssertEqual(packets, 0)
        link.write(.presence, Data([1, 9])) { if $0 != nil { answers += 1 } }
        XCTAssertEqual(answers, 1, "refused at once, not left waiting")
    }


    func testAPhoneClockThatIsPutBackDoesNotKeepTheCoasterInReach() async throws {
        let c = world.coaster(), phone = Phone(world, c, hub(), ahead: 7200)
        c.far.start(); phone.link.start()
        await until("connected") { phone.link.state.isConnected }
        for _ in 0..<3 { world.date += 60; c.sim.pressButton(); await pause(0.05) }
        await until("in reach") { phone.link.isReachable }
        phone.set(ahead: 0)
        c.far.isOnline = false
        phone.link.updateReach()
        XCTAssertLessThanOrEqual(try XCTUnwrap(phone.link.lastSeen), world.date, "never seen in the future")
        XCTAssertLessThanOrEqual(try XCTUnwrap(phone.link.valuesTakenAt), world.date, "nor are its values from there")
        world.date += 200
        phone.link.updateReach()
        XCTAssertFalse(phone.link.isReachable)
        phone.link.stop()
    }

    func testAPhoneWhoseClockIsHoursAheadStillReachesTheCoaster() async throws {
        for ahead in [3601.0, 7200, -7200, 90_000] {
            let c = world.coaster(seed: 7), phone = Phone(world, c, hub(), ahead: ahead)
            c.far.start(); phone.link.start()
            await until("connected") { phone.link.state.isConnected }
            for _ in 0..<3 { world.date += 60; c.sim.pressButton(); await pause(0.05) }
            XCTAssertTrue(phone.link.isReachable, "it speaks every minute, the phone is \(ahead) s ahead")
            var answer: [Error?] = []
            phone.link.write(.timer, TimerCommand.start(seconds: 60, hue: 0, flags: []).encoded()) { answer.append($0) }
            await until("answered") { answer.count == 1 }
            XCTAssertTrue(answer.allSatisfy { $0 == nil }, "\(answer)")
            phone.link.stop(); c.far.stop()
        }
    }

    func testAnOldStatePlayedAgainIsNoSignOfLife() async throws {
        let (c, _, _) = await connected()
        let old = try XCTUnwrap(world.relay.retained.first { $0.key == RelayTopics(c.key).state })
        world.date += 60; c.sim.pressButton(); await pause(0.05)
        let next = try XCTUnwrap(world.relay.retained.first { $0.key == RelayTopics(c.key).state })
        c.far.isOnline = false
        world.date += 86_400
        let fresh = world.link(c, hub())
        fresh.start()
        await until("connected") { fresh.state.isConnected }
        for m in [old, next] { world.relay.take(RelayMessage(topic: m.key, payload: m.value)); await pause(0.02) }
        XCTAssertFalse(fresh.isReachable)
        fresh.stop()
    }

    func testNotesFromTheFutureAreNotTheLastWord() async throws {
        let notes = tempURL("notes.json"), c = world.coaster()
        c.far.start()
        let before = Phone(world, c, hub(), ahead: 7200, notes: notes)
        before.link.learned(.presence, Data([1, 9]))
        let after = Phone(world, c, hub(), ahead: 0, notes: notes)
        after.link.start()
        await until("connected") { after.link.state.isConnected }
        world.date += 60
        c.sim.write(.presence, Data([1, 21])) { _ in }
        await pause(0.05)
        world.date += 10
        c.sim.pressButton()
        await pause(0.05)
        var bytes: Data?
        after.link.read(.presence) { bytes = try? $0.get() }
        XCTAssertEqual(bytes, Data([1, 21]))
        after.link.stop()
    }

    func testCountersAfterAReinstall() async throws {
        let c = world.coaster(), first = Phone(world, c, hub(), ahead: 5000)
        c.far.start(); first.link.start()
        await until("connected") { first.link.state.isConnected && first.link.isReachable || first.link.state.isConnected }
        var done = 0
        first.link.write(.presence, Data([1, 9])) { XCTAssertNil($0); done += 1 }
        await until("done") { done == 1 && c.sim.presence.minutes == 9 }
        world.goOffline(c, first.link)
        first.link.write(.presence, Data([1, 10])) { XCTAssertNil($0); done += 1 }
        first.link.write(.control, ControlOpcode.turnOff.encoded) { XCTAssertNil($0); done += 1 }
        await until("waits") { done == 3 }
        first.link.stop()

        let second = Phone(world, c, hub(), ahead: -5000)
        second.link.start()
        await until("connected") { second.link.state.isConnected }
        second.link.write(.presence, Data([1, 11])) { XCTAssertNil($0); done += 1 }
        second.link.write(.control, ControlOpcode.turnOn.encoded) { XCTAssertNil($0); done += 1 }
        await until("waits") { done == 5 }
        c.far.isOnline = true
        await until("the newest won") { c.sim.presence.minutes == 11 }
        await pause(0.1)
        XCTAssertEqual(c.sim.presence.minutes, 11); XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertFalse(c.far.refusals.contains(.notNewer))
        second.link.stop()
    }


    func testTheSharedDayIsToldAgainAfterAPowerCut() async throws {
        for gap in [2.0, 400] {
            let (c, link, session) = await connected()
            session.setSharedDay(sipsElsewhere: 6, on: world.date)
            await until("told") { c.sim.sharedDay.sipsElsewhere == 6 && session.problems.isEmpty }
            for _ in 0..<3 { world.date += 5; c.sim.tick() }
            c.sim.pressButton(); c.sim.pressButton(); await pause(0.05)
            c.far.isOnline = false
            c.sim.powerCycle()
            XCTAssertEqual(c.sim.sharedDay.sipsElsewhere, 0)
            world.date += gap
            link.updateReach()
            c.far.isOnline = true
            await pause(0.1)
            for _ in 0..<8 where c.sim.sharedDay.sipsElsewhere != 6 { world.date += 61; c.sim.tick(); c.sim.pressButton(); await pause(0.15) }
            XCTAssertEqual(c.sim.sharedDay.sipsElsewhere, 6, "told again after \(gap) s; \(c.far.refusals)")
            session.stop(); c.far.stop()
        }
    }


    private func near(beat: TimeInterval = 60) async -> (World.Coaster, FlakyBluetooth, BestLink, CoasterSession) {
        let c = world.coaster("Desk", isNear: true, beat: beat), bluetooth = FlakyBluetooth(c), remote = world.link(c, hub())
        let link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3), session = world.session(link)
        c.far.start(); session.start()
        await until("connected") { link.route == .bluetooth && remote.isReachable && session.deviceSettings != nil && !session.syncState.isBusy }
        await pause(0.08)
        return (c, bluetooth, link, session)
    }

    func testATimerIsNoLongerForGoingOverTheRelay() async throws {
        let (c, _, link, session) = await near()
        c.far.isOnline = false
        world.date += 200
        link.remote?.updateReach()
        c.sim.tick()
        session.send(.start(seconds: 600, hue: 1, flags: []))
        await until("runs") { session.timer?.phase == .running }
        var changes = 0
        session.onTimerChanged = { _ in changes += 1 }
        world.date += 4
        c.sim.onEvent?(.notify(.status, try status(c)))
        XCTAssertEqual(try XCTUnwrap(session.timerRemaining(at: world.date)), 596, accuracy: 0.1)
        c.far.isNear = false
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(try XCTUnwrap(session.timerRemaining(at: world.date)), 596, accuracy: 0.1, "the way changed, not the timer")
        XCTAssertEqual(changes, 0)
        session.stop()
    }
    private func status(_ c: World.Coaster) throws -> Data {
        var bytes: Data?
        c.sim.read(.status) { bytes = try? $0.get() }
        return try XCTUnwrap(bytes)
    }

    func testTheLastColourSurvivesTheSwitchToBluetooth() async throws {
        let (c, bluetooth, link, session) = await near()
        c.far.isNear = false
        await until("far") { link.route == .internet }
        world.relay.isHolding = true
        var answered = false
        link.write(.presence, Data([1, 44])) { _ in answered = true }
        c.far.isNear = true
        await until("both ways") { bluetooth.supports(.status) }
        XCTAssertEqual(link.route, .internet)
        let last = LightHold.preview(LightLook(hue: 201)).encoded()
        link.write(.lightNow, LightHold.preview(LightLook(hue: 7)).encoded()) { XCTAssertNil($0) }
        link.write(.lightNow, last) { XCTAssertNil($0) }
        world.relay.isHolding = false
        await until("near") { link.route == .bluetooth && answered }
        await pause(0.2)
        XCTAssertEqual(bluetooth.writes.last { $0.0 == .lightNow }?.1, last)
        XCTAssertEqual(bluetooth.writes.filter { $0.0 == .lightNow }.count, 1, "and only that one")
        session.stop()
    }

    func testNoOldColourArrivesAfterANewerOne() async throws {
        let (c, bluetooth, link, session) = await near()
        c.far.isNear = false
        await until("far") { link.route == .internet }
        for hue in 1...5 { link.write(.lightNow, LightHold.preview(LightLook(hue: UInt8(hue))).encoded()) { _ in } }
        c.far.isNear = true
        await until("near") { link.route == .bluetooth }
        let newest = LightHold.preview(LightLook(hue: 99)).encoded()
        link.write(.lightNow, newest) { _ in }
        await pause(0.2)
        XCTAssertFalse(c.far.carriedOut.contains { $0.1 == LightHold.preview(LightLook(hue: 5)).encoded() }, "sent over the relay after the switch")
        XCTAssertEqual(bluetooth.writes.last { $0.0 == .lightNow }?.1, newest)
        session.stop()
    }

    func testAHeldLightBeatsAColourFromBefore() async throws {
        let (c, bluetooth, link, session) = await near()
        c.far.isNear = false
        await until("far") { link.route == .internet }
        world.relay.isHolding = true
        link.write(.presence, Data([1, 44])) { _ in }
        c.far.isNear = true
        await until("both ways") { bluetooth.supports(.status) }
        link.write(.lightNow, LightHold.preview(LightLook(hue: 7)).encoded()) { _ in }
        link.write(.lightNow, LightHold.plan.encoded()) { _ in }
        world.relay.isHolding = false
        await until("near") { link.route == .bluetooth }
        await pause(0.2)
        XCTAssertEqual(bluetooth.writes.filter { $0.0 == .lightNow }.map(\.1), [LightHold.plan.encoded()])
        session.stop()
    }


    @MainActor private final class Reports {
        private(set) var failed: Set<ControlOpcode> = []
        private weak var session: CoasterSession?
        init(_ session: CoasterSession) { self.session = session; look() }
        func tapped(_ op: ControlOpcode) { failed.remove(op) }
        func look() {
            guard let session else { return }
            withObservationTracking {
                for case (let op, .failed) in session.controlStates { failed.insert(op) }
            } onChange: { [weak self] in Task { @MainActor in self?.look() } }
        }
    }

    func testTheLastOfEveryChangeWinsInAnyWeather() async throws {
        var taps = 0
        for seed in Self.weather {
            var rng = SplitMix64(seed: seed)
            let (c, _, link, session) = await near(beat: 0.1), remote = try XCTUnwrap(link.remote)
            var said: [String] = [], goal: UInt16 = 0, alarm: UInt16 = 0, look: UInt8 = 0, minutes: UInt8 = 0, name = "", isOn = true, undone = 0
            let drunk = c.sim.drinksToday, reports = Reports(session)
            var last: ControlOpcode?
            c.sim.write(.sharedDay, CoasterSharedDay(localDay: 0, sipsElsewhere: 0).encoded()) { _ in }
            for step in 1...60 {
                switch Int.random(in: 0..<14, using: &rng) {
                case 0, 1: c.far.isNear.toggle(); said.append(c.far.isNear ? "near" : "far")
                case 2: c.far.isOnline.toggle(); said.append(c.far.isOnline ? "wifi" : "no wifi")
                case 3: world.relay.isUp.toggle(); said.append(world.relay.isUp ? "relay" : "no relay")
                case 4: world.date += .random(in: 1...200, using: &rng); remote.updateReach(); c.sim.tick(); said.append("time")
                case 5: goal = UInt16(step); session.edit { $0.goalSips = goal }; said.append("goal \(goal)")
                case 6: alarm = UInt16(step); session.editAlarms { $0 = [CoasterAlarm(id: 1, isOn: false, minute: alarm)] }; said.append("alarm \(alarm)")
                case 7: look = UInt8(step); session.editLightPlan { $0.periods = [LightPeriod(startMinute: 0, look: LightLook(hue: look))] }; said.append("plan \(look)")
                case 8 where session.isConnected: minutes = UInt8(step); session.setPresence(CoasterPresence(enabled: false, minutes: minutes)); said.append("presence \(minutes)")
                case 9 where session.isConnected: name = "Desk \(step)"; session.setIdentity(name); said.append(name)
                case 10 where session.isConnected:
                    let op: ControlOpcode = Bool.random(using: &rng) ? .turnOn : .turnOff
                    guard session.controlStates[op] != .running else { break }
                    isOn = op == .turnOn; last = op; reports.tapped(op); session.send(op); said.append("\(op)")
                case 11 where session.isConnected && session.controlStates[.undoLast] != .running && (session.status?.drinksToday ?? 0) > 0:
                    undone += 1; session.send(.undoLast); said.append("undo")
                case 12: session.setLight(.preview(LightLook(hue: UInt8(step)))); said.append("colour")
                default: await pause(.random(in: 0.005...0.06, using: &rng))
                }
                if Bool.random(using: &rng) { await pause(0.004) }
            }
            c.far.isOnline = true; world.relay.isUp = true; c.far.isNear = Bool.random(using: &rng)
            said.append(c.far.isNear ? "calm, near" : "calm, far")
            func isSettled() -> Bool {
                session.isConnected && remote.isReachable && !session.hasUnsentChanges && remote.pending.isEmpty && session.controlStates.values.allSatisfy { $0 != .running }
            }
            for _ in 0..<40 { world.date += 5; c.sim.tick(); remote.updateReach(); await pause(0.05) }
            let hint = "seed \(seed): \(said.joined(separator: ", "))"
            XCTAssertTrue(isSettled(), "\(hint): \(session.link) \(remote.isReachable) \(remote.pending) \(session.saveState) \(session.lightPlanSave) \(session.alarmsSave) \(session.controlStates)")
            if goal > 0 { XCTAssertEqual(c.sim.cfg.goalSips, goal, hint) }
            if alarm > 0 { XCTAssertEqual(c.sim.alarms.first?.minute, alarm, hint) }
            if look > 0 { XCTAssertEqual(c.sim.plan.periods.first?.look.hue, look, hint) }
            if minutes > 0, session.problems[.presence] == nil { XCTAssertEqual(c.sim.presence.minutes, minutes, hint) }
            if !name.isEmpty, session.problems[.identity] == nil { XCTAssertEqual(c.sim.identity, name, hint) }
            if let last, !reports.failed.contains(last) { taps += 1; XCTAssertEqual(c.sim.mode == .atDesk, isOn, hint) }
            XCTAssertLessThanOrEqual(drunk - c.sim.drinksToday, undone, "\(hint): never more than asked for")
            XCTAssertEqual(session.deviceSettings?.goalSips, c.sim.cfg.goalSips, hint)
            XCTAssertEqual(session.presence, c.sim.presence, hint)
            XCTAssertEqual(session.identity, c.sim.identity, hint)
            XCTAssertEqual(session.lightPlan, c.sim.plan, hint); XCTAssertEqual(session.alarms, c.sim.alarms, hint)
            XCTAssertEqual(session.isOn, c.sim.mode == .atDesk, hint)
            XCTAssertEqual(session.status?.drinksToday, UInt16(c.sim.drinksToday), hint)
            session.stop(); c.far.stop(); hubs.forEach { $0.stop() }; hubs = []
        }
        XCTAssertGreaterThan(taps, 0, "some taps have to get through, or this shows nothing about them")
    }
}
