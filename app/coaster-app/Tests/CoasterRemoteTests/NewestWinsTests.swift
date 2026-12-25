import CoasterKit
import XCTest
@testable import CoasterRemote

final class NewestWinsTests: RelayTestCase {
    private var world: World!
    private var hubs: [RelayHub] = []

    override func setUp() async throws { await MainActor.run { world = World() } }
    override func tearDown() async throws {
        await MainActor.run { hubs.forEach { $0.stop() }; hubs = []; world = nil }
    }

    private func hub(_ bus: RelayBus? = nil) -> RelayHub {
        let h = RelayHub(bus: bus ?? world.relay.connect())
        h.start()
        hubs.append(h)
        return h
    }

    @MainActor private final class Phone {
        let coaster: World.Coaster, hub: RelayHub, remote: RemoteLink, link: BestLink, session: CoasterSession, clock: World.Coaster.Clock
        private(set) var breaks = 0
        init(_ world: World, _ c: World.Coaster, _ hub: RelayHub, bluetooth: CoasterTransport, notes: URL?, ahead: TimeInterval) {
            clock = .init(); clock.ahead = ahead
            (coaster, self.hub) = (c, hub)
            remote = world.link(c, hub, notes: notes, clock: clock)
            link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3)
            session = world.session(link, clock: clock)
        }
        func start() {
            session.start()
            let passOn = link.onEvent
            link.onEvent = { [weak self] event in
                if case .state(let state) = event, !state.isConnected { self?.breaks += 1 }
                passOn?(event)
            }
        }
        var isSettled: Bool { session.isConnected && session.deviceSettings != nil && session.lightNow != nil && !session.syncState.isBusy }
    }

    private func phone(_ c: World.Coaster, isNear: Bool = false, bluetooth: CoasterTransport? = nil, hub: RelayHub? = nil, notes: URL? = nil, ahead: TimeInterval = 0) async -> Phone {
        let p = Phone(world, c, hub ?? self.hub(), bluetooth: bluetooth ?? (isNear ? c.far.bluetooth : DeadBluetooth()), notes: notes, ahead: ahead)
        p.start()
        await until("connected") { p.isSettled }
        await pause(0.08)
        return p
    }

    private func coaster(isNear: Bool = false) -> World.Coaster {
        let c = world.coaster("Desk", isNear: isNear)
        c.far.start()
        return c
    }

    private var margin: UInt64 { RelayState.margin }
    private var nowMs: UInt64 { world.date.unixMs }


    private func beside(_ c: World.Coaster) async -> CoasterTransport {
        c.far.isNear = true
        c.far.bluetooth.start()
        await until("Bluetooth") { c.far.bluetooth.supports(.settings) }
        await until("a clock") { self.world.state(c)?.isDated == true }
        return c.far.bluetooth
    }

    private static let plan = LightPlan(isOn: true, periods: [LightPeriod(startMinute: 0, look: LightLook(hue: 9))])
    private static let alarm = CoasterAlarm(id: 1, isOn: false, minute: 9)

    func testWhatCountsAsAChangeBesideTheCoaster() async throws {
        let c = coaster(), bluetooth = await beside(c)
        XCTAssertEqual(c.far.lastCounters, [:])
        let look = LightLook(hue: 7)
        let wanted: [(CoasterCharacteristic, Data)] = [
            (.settings, { var s = c.sim.cfg; s.goalSips = 9; return s.encoded() }()), (.presence, Data([1, 9])), (.identity, Data("Shelf".utf8)),
            (.lightPlan, Self.plan.encoded()), (.alarms, CoasterAlarm.encoded([Self.alarm])),
            (.lightNow, LightHold.plan.encoded()), (.lightNow, LightHold.untilNextPeriod(look).encoded()), (.lightNow, LightHold.always(look).encoded()),
            (.press, CoasterPress(action: .off, isSilent: true).encoded()), (.lightNow, LightHold.lamp(look).encoded()), (.lightNow, LightHold.lamp(nil).encoded()),
            (.lightNow, LightHold.plan.encoded()), (.control, ControlOpcode.turnOff.encoded), (.control, ControlOpcode.turnOn.encoded), (.control, ControlOpcode.offUntilBack.encoded),
        ]
        for (what, bytes) in wanted + wanted.prefix(5) {
            world.date += 10
            let before = c.far.lastCounters, wasLamp = c.sim.press.isLampOn
            bluetooth.write(what, bytes) { XCTAssertNil($0) }
            var after = before
            after[what.code] = nowMs - margin
            if !wasLamp, c.sim.press.isLampOn { after[CoasterCharacteristic.control.code] = nowMs - margin }
            XCTAssertEqual(c.far.lastCounters, after, "\(what) \(bytes.hex)")
        }
        await until("published") { self.world.state(c)?.lastCounters == c.far.lastCounters }
        XCTAssertEqual(world.state(c)?[.presence], Data([1, 9]))
    }

    func testWhatDoesNotCount() async throws {
        let c = coaster(), bluetooth = await beside(c)
        world.date += 10
        var badPlan = Self.plan.encoded(), badAlarm = CoasterAlarm.encoded([Self.alarm]), badLook = LightHold.always(LightLook(hue: 7)).encoded()
        badPlan[4] = 77; badAlarm[9] = 77; badLook[1] = 77
        let others: [(CoasterCharacteristic, Data)] = [
            (.lightNow, LightHold.preview(LightLook(hue: 7)).encoded()), (.control, ControlOpcode.findMe.encoded), (.control, ControlOpcode.undoLast.encoded),
            (.control, ControlOpcode.testReminder.encoded), (.control, ControlOpcode.skipReminder.encoded), (.control, ControlOpcode.hadDrink.encoded), (.timer, TimerCommand.start(seconds: 60, hue: 0, flags: []).encoded()), (.timer, TimerCommand.stop.encoded()),
            (.sharedDay, Data(count: 6)), (.numberedLog, Data(count: 4)),
            (.lightPlan, badPlan), (.alarms, badAlarm), (.lightNow, badLook), (.identity, Data([7, 7])), (.identity, Data()), (.settings, Data(count: 23)),
            (.presence, Data([1])), (.control, Data([99])), (.lightNow, Data([5]) + LightLook(hue: 7).encoded()),
            (.lightNow, Data([4]) + LightLook(effect: .progress).encoded()), (.press, CoasterPress().encoded().dropLast()), (.press, Data([2, 2]) + CoasterPress().encoded().dropFirst(2)),
            (.press, Data([1]) + CoasterPress().encoded()[1..<10]), (.press, CoasterPress().encoded().dropLast() + [9]), (.press, CoasterPress().encoded().prefix(10) + [101, 100, 100]),
            (.control, CoasterControl.feel(.chirp).encoded), (.control, CoasterControl.feel(.vibration).encoded), (.control, Data([10])),
        ]
        for (what, bytes) in others { bluetooth.write(what, bytes) { _ in } }
        c.sim.encryptedWriteError = .pairingFailed
        bluetooth.write(.presence, Data([1, 9])) { XCTAssertNotNil($0) }
        XCTAssertEqual(c.far.lastCounters, [:])
    }

    func testTheButtonAndGoingAwayByItselfCount() async throws {
        let c = coaster(), bluetooth = await beside(c)
        var last: UInt64 { c.far.lastCounters[CoasterCharacteristic.control.code] ?? 0 }
        for mode in [CoasterMode.away, .atDesk] {
            world.date += 10
            c.sim.pressButton()
            XCTAssertEqual(c.sim.mode, mode)
            XCTAssertEqual(last, nowMs - margin)
        }
        bluetooth.write(.timer, TimerCommand.start(seconds: 1, hue: 0, flags: []).encoded()) { _ in }
        let before = last
        world.date += 5; c.sim.tick()
        XCTAssertTrue(c.sim.isRinging)
        c.sim.pressButton()
        XCTAssertFalse(c.sim.isRinging)
        for _ in 0..<5 { world.date += 30; c.sim.tick() }
        XCTAssertEqual(last, before)

        bluetooth.write(.control, ControlOpcode.offUntilBack.encoded) { _ in }
        c.far.isNear = false
        world.date += 50
        c.far.isNear = true
        await until("back") { c.sim.mode == .atDesk }
        XCTAssertEqual(last, nowMs - margin, "until I'm back is over")

        bluetooth.write(.presence, Data([1, 1])) { _ in }
        c.far.isNear = false
        world.date += 61; c.sim.tick()
        XCTAssertEqual(c.sim.mode, .away)
        XCTAssertEqual(last, nowMs - margin, "nobody there")
        world.date += 50
        c.far.isNear = true
        await until("back again") { c.sim.mode == .atDesk }
        XCTAssertEqual(last, nowMs - margin, "somebody there")
        XCTAssertEqual(c.far.lastCounters.count, 2)
    }

    func testWithoutAClockNothingCounts() async throws {
        let c = world.coaster()
        c.far.hasTimeServer = false
        c.far.start()
        c.far.isNear = true
        c.far.bluetooth.start()
        await until("Bluetooth") { c.far.bluetooth.supports(.presence) }
        c.far.bluetooth.write(.presence, Data([1, 9])) { XCTAssertNil($0) }
        c.sim.pressButton()
        XCTAssertEqual(c.far.lastCounters, [:])
        c.far.bluetooth.write(.time, TimeSync.encode(date: world.date, timeZone: .gmt)) { _ in }
        c.sim.pressButton()
        XCTAssertEqual(c.far.lastCounters, [CoasterCharacteristic.control.code: nowMs - margin])
    }

    func testCountersNeverGoDownAndAMessageOnlyMovesItsOwn() async throws {
        let c = coaster(), bluetooth = await beside(c), topics = RelayTopics(c.key)
        func send(_ counter: UInt64, minutes: UInt8) throws {
            let text = RelayCommand(counter: counter, notAfter: 0, bytes: Data([1, minutes])).encoded(), topic = topics.wanted(.presence)
            world.relay.take(RelayMessage(topic: topic, payload: try SealedBox.seal(text, topic: topic, with: c.key.toCoaster), retained: true))
        }
        let code = CoasterCharacteristic.presence.code
        try send(nowMs - 600_000, minutes: 9)
        await until("taken") { c.sim.presence.minutes == 9 }
        XCTAssertEqual(c.far.lastCounters, [code: nowMs - 600_000], "what its phone says, not when it came")
        try send(nowMs + 600_000, minutes: 10)
        await until("taken") { c.sim.presence.minutes == 10 }
        bluetooth.write(.presence, Data([1, 11])) { _ in }
        XCTAssertEqual(c.far.lastCounters, [code: nowMs + 600_000])
        world.date += 700
        bluetooth.write(.presence, Data([1, 12])) { _ in }
        XCTAssertEqual(c.far.lastCounters, [code: nowMs - margin])
    }


    private struct Change {
        let what: CoasterCharacteristic, old: Data, new: Data
        let shows: @MainActor (CoasterSession) -> Data?
    }
    private func changes(_ c: World.Coaster) -> [Change] {
        func settings(_ goal: UInt16) -> Data { var s = c.sim.cfg; s.goalSips = goal; return s.encoded() }
        func plan(_ hue: UInt8) -> Data { LightPlan(isOn: true, periods: [LightPeriod(startMinute: 0, look: LightLook(hue: hue))]).encoded() }
        func alarms(_ minute: UInt16) -> Data { CoasterAlarm.encoded([CoasterAlarm(id: 1, isOn: false, minute: minute)]) }
        func press(_ hue: UInt8) -> Data { CoasterPress(action: .off, isSilent: hue > 5, lamp: LightLook(hue: hue), vibration: hue, chirp: hue * 2, brightness: hue * 10).encoded() }
        return [
            Change(what: .settings, old: settings(5), new: settings(8)) { $0.deviceSettings?.encoded() },
            Change(what: .presence, old: Data([0, 5]), new: Data([0, 8])) { $0.presence?.encoded() },
            Change(what: .identity, old: Data("Old".utf8), new: Data("New".utf8)) { $0.identity.map { Data($0.utf8) } },
            Change(what: .lightPlan, old: plan(5), new: plan(8)) { $0.lightPlan?.encoded() },
            Change(what: .alarms, old: alarms(5), new: alarms(8)) { $0.alarms.map(CoasterAlarm.encoded) },
            Change(what: .press, old: press(5), new: press(8)) { $0.press?.encoded() },
        ]
    }

    func testAWaitingChangeLosesToANewerOneBesideTheCoaster() async throws {
        let c = coaster(), p = await phone(c)
        world.goOffline(c, p.remote)
        let list = changes(c)
        for change in list { p.link.write(change.what, change.old) { XCTAssertNil($0) } }
        p.session.send(.turnOff)
        p.link.write(.lightNow, LightHold.always(LightLook(hue: 5)).encoded()) { XCTAssertNil($0) }
        await until("all waits") { p.remote.pending.count == 8 }
        XCTAssertEqual(p.session.isOn, false)

        world.date += 3600
        c.sim.tick()
        let bluetooth = c.far.bluetooth
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.settings) }
        for change in list { bluetooth.write(change.what, change.new) { XCTAssertNil($0) } }
        bluetooth.write(.control, ControlOpcode.turnOn.encoded) { XCTAssertNil($0) }
        bluetooth.write(.lightNow, LightHold.plan.encoded()) { XCTAssertNil($0) }
        c.far.isNear = false
        world.date += 60
        c.sim.tick()
        XCTAssertEqual(p.remote.pending.count, 8, "this phone can't know yet")

        let sent = world.relay.taken.count
        c.far.isOnline = true
        await until("nothing waits") { p.remote.isReachable && p.remote.pending.isEmpty }
        await until("taken back") { !self.world.relay.retained.keys.contains { $0.contains("/c/") } }
        await until("shown") { list.allSatisfy { $0.shows(p.session) == $0.new } && p.session.isOn == true }
        await pause(0.2)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 != .numberedLog }.map(\.0), [], "the coaster took none of them")
        XCTAssertTrue(c.far.refusals.allSatisfy { $0 == .notNewer })
        for change in list { XCTAssertEqual(change.shows(p.session), change.new) }
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertTrue(world.relay.taken.dropFirst(sent).filter { $0.topic.contains("/c/") }.allSatisfy { $0.payload.isEmpty }, "and nothing was made again")
        XCTAssertFalse(p.session.hasUnsentChanges)
    }

    func testAFreshPhoneTakesBackWhatWasOvertaken() async throws {
        let c = coaster(), p = await phone(c)
        world.goOffline(c, p.remote)
        p.session.send(.turnOff)
        await until("waits") { p.remote.pending == [.control] }
        p.session.stop(); p.hub.stop()
        world.date += 600
        c.sim.pressButton(); c.sim.pressButton()
        c.far.isOnline = true
        await until("refused") { c.far.refusals == [.notNewer] }
        XCTAssertEqual(c.sim.mode, .atDesk)
        let other = await phone(c)
        await until("taken back") { self.world.waiting(c, .control) == nil }
        XCTAssertEqual(other.remote.pending, [])
        XCTAssertEqual(other.session.isOn, true)
        await pause(0.1)
        XCTAssertEqual(c.sim.mode, .atDesk)
    }

    func testWhatWasCarriedOutIsNotTouched() async throws {
        let c = coaster(), p = await phone(c)
        p.session.send(.turnOff)
        await until("off") { p.session.controlStates[.turnOff]?.isDone == true }
        let sent = world.relay.taken.filter { $0.topic.contains("/c/") }.count
        for _ in 0..<3 { world.date += 60; world.sip(c); await pause(0.05) }
        XCTAssertEqual(world.relay.taken.filter { $0.topic.contains("/c/") }.count, sent)
        XCTAssertNotNil(world.waiting(c, .control))
        XCTAssertEqual(c.far.refusals, [])
    }


    func testAWriteThatIsOvertakenIsNotReportedAsDone() async throws {
        let c = coaster(), p = await phone(c)
        world.relay.isHolding = true
        var answers: [Error?] = []
        p.remote.write(.control, ControlOpcode.turnOff.encoded) { answers.append($0) }
        p.remote.write(.presence, Data([0, 5])) { answers.append($0) }
        await pause(0.02)
        world.date += 10
        c.sim.pressButton(); c.sim.pressButton()
        let bluetooth = c.far.bluetooth
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.presence) }
        bluetooth.write(.presence, Data([0, 8])) { _ in }
        c.far.isNear = false
        world.relay.isHolding = false
        await until("answered") { answers.count == 2 }
        XCTAssertEqual(answers.map { $0 as? TransportError }, [RemoteLink.overtaken, RemoteLink.overtaken])
        await pause(0.1)
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertEqual(c.sim.presence.minutes, 8)
        XCTAssertEqual(p.session.isOn, true)
        XCTAssertEqual(p.session.presence?.minutes, 8)
        XCTAssertEqual(p.remote.pending, [])
        XCTAssertNil(world.waiting(c, .control)); XCTAssertNil(world.waiting(c, .presence))
        XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .control || $0.0 == .presence })
    }

    func testAnOvertakenDraftDoesNotUndoTheNewerChange() async throws {
        let c = coaster(), p = await phone(c)
        world.relay.isHolding = true
        p.session.edit { $0.goalSips = 5 }
        p.session.editLightPlan { $0.periods = [LightPeriod(startMinute: 0, look: LightLook(hue: 5))] }
        p.session.editAlarms { $0 = [CoasterAlarm(id: 1, isOn: false, minute: 5)] }
        await pause(0.05)
        world.date += 10
        let bluetooth = c.far.bluetooth
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.settings) }
        for change in changes(c) { bluetooth.write(change.what, change.new) { XCTAssertNil($0) } }
        c.far.isNear = false
        world.relay.isHolding = false
        await until("answered") { p.remote.pending.isEmpty && [p.session.saveState, p.session.lightPlanSave, p.session.alarmsSave].allSatisfy { $0 != .saving && $0 != .pending } }
        for _ in 0..<5 { world.date += 60; c.sim.tick(); p.remote.updateReach(); await pause(0.06) }
        XCTAssertEqual(c.sim.cfg.goalSips, 8)
        XCTAssertEqual(c.sim.plan.periods.first?.look.hue, 8)
        XCTAssertEqual(c.sim.alarms.first?.minute, 8)
    }

    func testAWriteThatHadToWaitIsNoNewerForThat() async throws {
        let c = coaster(), p = await phone(c)
        world.relay.isHolding = true
        var answers: [Error?] = []
        p.remote.write(.control, ControlOpcode.turnOff.encoded) { answers.append($0) }
        p.remote.write(.control, ControlOpcode.turnOn.encoded) { answers.append($0) }
        await pause(0.02)
        world.date += 10
        c.sim.pressButton()
        world.relay.isHolding = false
        await until("answered") { answers.count == 2 }
        await pause(0.1)
        XCTAssertNil(answers[0], "off it is")
        XCTAssertEqual(answers[1] as? TransportError, RemoteLink.overtaken)
        XCTAssertEqual(c.sim.mode, .away)
        XCTAssertEqual(p.session.isOn, false)
    }

    func testAOneOffInBetweenDoesNotHideATap() async throws {
        let c = coaster(), p = await phone(c)
        var timing = World.timing
        timing.actionLife = 60; timing.actionGrace = 5
        let link = RemoteLink(hub: hub(), key: c.key, timing: timing, now: { [world] in world!.date })
        link.start()
        await until("connected") { link.isReachable }
        await pause(0.08)
        world.relay.isHolding = true
        var answers: [Error?] = []
        for op in [ControlOpcode.turnOn, .findMe, .turnOff] { link.write(.control, op.encoded) { answers.append($0) } }
        await pause(0.02)
        world.date += 10
        c.sim.pressButton(); c.sim.pressButton()
        world.relay.isHolding = false
        await until("answered") { answers.count == 3 }
        await pause(0.1)
        XCTAssertTrue(c.far.carriedOut.contains { $0.1 == ControlOpcode.findMe.encoded })
        XCTAssertEqual(answers[2] as? TransportError, RemoteLink.overtaken)
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertEqual(p.session.isOn, true)
        link.stop()
    }

    func testAnOldValueFromTheRelayDoesNotHideAHeldBackChange() async throws {
        let c = coaster(), bluetooth = FlakyBluetooth(c), remote = world.link(c, hub()), link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 5)
        let session = world.session(link), other = await phone(c)
        session.start()
        await until("connected") { link.route == .internet && session.identity != nil && !session.syncState.isBusy }
        world.relay.isHolding = true
        session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await pause(0.02)
        other.session.setIdentity("Theirs")
        await pause(0.02)
        c.far.isNear = true
        await until("both ways") { bluetooth.supports(.identity) }
        world.date += 10
        session.setIdentity("Mine")
        world.relay.isHolding = false
        await until("near") { link.route == .bluetooth && c.sim.identity == "Mine" }
        await pause(0.1)
        XCTAssertEqual(session.identity, "Mine")
        await until("there as well") { other.session.identity == "Mine" }
        XCTAssertEqual(session.problems, [:])
        session.stop()
    }

    func testOfSeveralHeldBackChangesTheLastIsShown() async throws {
        let c = coaster(), p = await phone(c, isNear: true)
        world.relay.isHolding = true
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await pause(0.02)
        c.far.isNear = true
        await until("both ways") { c.far.bluetooth.supports(.presence) }
        world.date += 10
        c.far.bluetooth.write(.presence, Data([0, 9])) { _ in }
        for minutes in [31, 34] as [UInt8] { world.date += 10; p.session.setPresence(CoasterPresence(enabled: false, minutes: minutes)) }
        XCTAssertEqual(p.link.route, .internet)
        world.relay.isHolding = false
        await until("near") { p.link.route == .bluetooth && c.sim.presence.minutes == 34 }
        await pause(0.1)
        XCTAssertEqual(p.session.presence?.minutes, 34)
        XCTAssertEqual(p.session.problems, [:])
        await until("quiet") { p.remote.pending.isEmpty && self.world.waiting(c, .presence) == nil }
        await pause(0.05)
        XCTAssertEqual(c.sim.presence.minutes, 34)
        XCTAssertEqual(p.session.presence?.minutes, 34)
    }

    func testWhatIsSaidDuringAFailedSwitchIsShown() async throws {
        let c = coaster(), bluetooth = FlakyBluetooth(c), link = BestLink(bluetooth: bluetooth, remote: world.link(c, hub()), handOverLimit: 0.3, patience: 5)
        let session = world.session(link)
        session.start()
        await until("connected") { link.route == .internet && session.alarms != nil && !session.syncState.isBusy }
        world.relay.isHolding = true
        session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await pause(0.02)
        c.far.isNear = true
        await until("both ways") { bluetooth.supports(.alarms) }
        c.far.bluetooth.write(.alarms, CoasterAlarm.encoded([Self.alarm])) { _ in }
        await pause(0.02)
        XCTAssertEqual(link.route, .internet)
        bluetooth.breakOff()
        world.relay.isHolding = false
        await until("shown") { session.alarms == [Self.alarm] }
        world.date += 60; c.sim.tick()
        await pause(0.1)
        XCTAssertEqual(session.alarms, [Self.alarm])
        session.stop()
    }

    func testAWriteThatHadToWaitDoesNotUndoAnotherPhonesNewerOne() async throws {
        let c = coaster(), slow = LossyBus(world.relay.connect()), a = await phone(c, hub: hub(slow)), b = await phone(c)
        slow.isStuck = true
        var answers: [Error?] = []
        for minutes in [5, 6] as [UInt8] { a.remote.write(.presence, Data([0, minutes])) { answers.append($0) } }
        await pause(0.02)
        world.date += 10
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("the other one") { c.sim.presence.minutes == 9 }
        slow.isStuck = false
        await until("answered") { answers.count == 2 }
        await pause(0.1)
        XCTAssertEqual(answers.map { $0 as? TransportError }, [RemoteLink.overtaken, RemoteLink.overtaken])
        XCTAssertEqual(c.sim.presence.minutes, 9)
        XCTAssertEqual(a.session.presence?.minutes, 9); XCTAssertEqual(b.session.presence?.minutes, 9)
        XCTAssertNotEqual(world.waiting(c, .presence)?.bytes.last ?? 9, 5, "the old one is not left there")
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.count, 1)
    }

    func testAWriteThatWasUndoneInTheSameBreathIsNotReportedAsDone() async throws {
        let c = world.coaster(gap: 0.3)
        c.far.start()
        let p = await phone(c)
        await pause(0.4)
        var answers: [Error?] = []
        world.sip(c)
        p.remote.write(.control, ControlOpcode.turnOff.encoded) { answers.append($0) }
        await until("carried out") { c.sim.awayReason == .app }
        c.sim.pressButton()
        XCTAssertEqual(answers.count, 0)
        await until("answered") { answers.count == 1 }
        XCTAssertEqual(c.far.carriedOut.last { $0.0 == .control }?.1, ControlOpcode.turnOff.encoded)
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertEqual(answers.first.flatMap { $0 as? TransportError }, RemoteLink.overtaken)
    }

    func testOffByTheButtonIsOffAllTheSame() async throws {
        let c = coaster(), p = await phone(c)
        world.relay.isHolding = true
        p.session.send(.turnOff)
        await pause(0.02)
        world.date += 10
        c.sim.pressButton()
        world.relay.isHolding = false
        await until("answered") { p.session.controlStates[.turnOff] != .running }
        XCTAssertEqual(p.session.controlStates[.turnOff]?.isDone, true)
        XCTAssertEqual(c.sim.awayReason, .button)
    }

    func testAOneOffThatWasOvertakenIsUnsure() async throws {
        let c = coaster(), before = c.sim.drinksToday
        var timing = World.timing
        timing.actionLife = 30
        let link = RemoteLink(hub: hub(), key: c.key, timing: timing, now: { [world] in world!.date })
        link.start()
        await until("connected") { link.state.isConnected }
        await pause(0.05)
        c.sim.pressButton()
        await until("in reach") { link.isReachable && link.awayReason == .button }
        var answers: [Error?] = []
        world.relay.isHolding = true
        link.write(.control, ControlOpcode.undoLast.encoded) { answers.append($0) }
        await pause(0.02)
        world.date += 10
        c.sim.pressButton()
        world.relay.isHolding = false
        await until("answered") { answers.count == 1 }
        XCTAssertEqual(c.far.refusals, [.notNewer])
        XCTAssertEqual(c.sim.drinksToday, before)
        XCTAssertEqual(answers.first.flatMap { $0 as? TransportError }, RemoteLink.unsure)
        link.stop()
    }

    func testAnOvertakenWriteIsNotMadeAgainOverBluetooth() async throws {
        let c = coaster(), bluetooth = FlakyBluetooth(c), remote = world.link(c, hub())
        let link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 5), session = world.session(link)
        session.start()
        await until("connected") { link.route == .internet && session.lightNow != nil && !session.syncState.isBusy }
        world.relay.isHolding = true
        session.send(.turnOff)
        await pause(0.02)
        world.date += 10
        c.sim.pressButton(); c.sim.pressButton()
        c.far.isNear = true
        await until("both ways") { bluetooth.supports(.status) }
        XCTAssertEqual(link.route, .internet)
        world.relay.isHolding = false
        await until("near") { link.route == .bluetooth && session.controlStates[.turnOff] != .running }
        await pause(0.1)
        XCTAssertEqual(session.controlStates[.turnOff], .failed(try XCTUnwrap(RemoteLink.overtaken.errorDescription)))
        XCTAssertFalse(bluetooth.writes.contains { $0.0 == .control })
        XCTAssertEqual(c.sim.mode, .atDesk)
        session.stop()
    }


    func testOwnChangesOverBluetoothAreNoNews() async throws {
        let c = coaster(isNear: true), p = await phone(c, isNear: true)
        XCTAssertEqual(p.link.route, .bluetooth)
        let sent = world.relay.taken.filter { $0.topic.contains("/c/") }.count
        for i in 1...4 as ClosedRange<UInt8> {
            world.date += 20
            p.session.edit { $0.goalSips = UInt16(i) }
            p.session.setPresence(CoasterPresence(enabled: false, minutes: i))
            p.session.setIdentity("Desk \(i)")
            p.session.editLightPlan { $0.periods = [LightPeriod(startMinute: 0, look: LightLook(hue: i))] }
            p.session.send(i % 2 == 0 ? .turnOn : .turnOff)
            await until("saved") { !p.session.hasUnsentChanges && self.world.state(c)?.last(.control) == self.nowMs - self.margin }
            await pause(0.05)
        }
        XCTAssertEqual(p.breaks, 0, "the session never had to look again")
        XCTAssertEqual(p.session.problems, [:])
        XCTAssertEqual(world.relay.taken.filter { $0.topic.contains("/c/") }.count, sent, "nothing went to the relay")
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 != .numberedLog }.count, 0)
        XCTAssertEqual(p.session.deviceSettings?.goalSips, 4)
        XCTAssertEqual(p.session.isOn, true)
    }

    func testNewsFromBetweenTwoChangesDoesNotBringTheFirstOneBack() async throws {
        let c = coaster(isNear: true), p = await phone(c, isNear: true)
        world.date += 20
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 11))
        p.session.edit { $0.goalSips = 11 }
        await until("saved") { c.sim.presence.minutes == 11 && !p.session.hasUnsentChanges }
        world.relay.isHolding = true
        await until("on its way") { c.far.lastCounters.count == 2 }
        await pause(0.05)
        c.far.isOnline = false
        world.date += 1
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 12))
        p.session.edit { $0.goalSips = 12 }
        await until("saved") { c.sim.presence.minutes == 12 && !p.session.hasUnsentChanges }
        world.relay.isHolding = false
        await until("heard") { p.remote.lastSeen != nil && self.world.state(c)?[.presence] == Data([0, 11]) }
        await pause(0.05)
        c.far.isNear = false
        await until("far") { p.link.route != .bluetooth }
        await pause(0.05)
        XCTAssertEqual(p.session.presence?.minutes, 12)
        XCTAssertEqual(p.session.deviceSettings?.goalSips, 12)
    }

    func testALatecomerDoesNotUndoAChangeOverBluetooth() async throws {
        for counts in [true, false] {
            let c = coaster(isNear: true), slow = LossyBus(world.relay.connect()), p = await phone(c, isNear: true), other = await phone(c, hub: hub(slow))
            c.far.countsOwnChanges = counts
            slow.isStuck = true
            other.remote.write(.settings, { var s = c.sim.cfg; s.goalSips = 11; return s.encoded() }()) { _ in }
            await pause(0.02)
            c.far.isOnline = false
            world.date += 20
            p.session.edit { $0.goalSips = 12 }
            await until("saved") { c.sim.cfg.goalSips == 12 && !p.session.hasUnsentChanges }
            slow.isStuck = false
            await until("there") { self.world.relay.taken.contains { $0.topic == RelayTopics(c.key).wanted(.settings) && !$0.payload.isEmpty } }
            await until("taken back") { self.world.waiting(c, .settings) == nil }
            await pause(0.05)
            XCTAssertEqual(p.remote.pending, [])
            c.far.isNear = false
            await until("far") { p.link.route != .bluetooth }
            await pause(0.05)
            XCTAssertEqual(p.session.deviceSettings?.goalSips, 12)
            c.far.isOnline = true
            await until("heard") { p.remote.isReachable }
            await pause(0.1)
            XCTAssertEqual(c.sim.cfg.goalSips, 12)
            XCTAssertEqual(p.session.deviceSettings?.goalSips, 12)
            for phone in [p, other] { phone.session.stop(); phone.hub.stop() }
            c.far.stop()
        }
    }

    func testAnotherPhoneBesideTheCoaster() async throws {
        let c = coaster(isNear: true), p = await phone(c, isNear: true)
        world.date += 20
        c.far.bluetooth.write(.presence, Data([0, 33])) { _ in }
        c.far.bluetooth.write(.settings, { var s = c.sim.cfg; s.goalSips = 33; return s.encoded() }()) { _ in }
        await until("seen") { p.session.presence?.minutes == 33 && p.session.deviceSettings?.goalSips == 33 }
        XCTAssertEqual(p.link.route, .bluetooth)
        XCTAssertFalse(world.relay.taken.contains { $0.topic.contains("/c/") }, "and left alone")
    }

    func testANewerChangeIsNotUndoneForLookingLikeAnOldOne() async throws {
        let c = coaster(isNear: false), first = await phone(c)
        first.session.edit { $0.goalSips = 5 }
        first.session.send(.turnOff)
        await until("done") { c.sim.mode == .away && !first.session.hasUnsentChanges && first.remote.pending.isEmpty }
        first.session.stop(); first.hub.stop()

        world.date += 600
        c.far.isNear = true
        let bus = world.relay.connect(), slow = RelayHub(bus: bus)
        hubs.append(slow)
        let p = await phone(c, isNear: true, hub: slow)
        p.session.edit { $0.goalSips = 8 }
        p.session.send(.turnOn)
        await until("changed") { c.sim.cfg.goalSips == 8 && c.sim.mode == .atDesk && !p.session.hasUnsentChanges }
        world.date += 600
        c.far.bluetooth.write(.control, ControlOpcode.turnOff.encoded) { _ in }
        c.far.bluetooth.write(.settings, { var s = c.sim.cfg; s.goalSips = 5; return s.encoded() }()) { _ in }
        world.date += 10
        slow.start()
        await until("the relay, too") { p.remote.state.isConnected && self.world.waiting(c, .control) == nil && self.world.waiting(c, .settings) == nil }
        await pause(0.2)
        XCTAssertEqual(c.sim.mode, .away)
        XCTAssertEqual(c.sim.cfg.goalSips, 5)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .control || $0.0 == .settings }.count, 2, "only the first two")
        await until("shown") { p.session.deviceSettings?.goalSips == 5 && p.session.isOn == false }
    }

    func testARelayChangeRightAfterOneOverBluetooth() async throws {
        for ahead in [2.9, 0, 40, 7200] {
            let c = world.coaster("Desk", seed: 5, isNear: true)
            c.clock.ahead = ahead
            c.far.start()
            let p = await phone(c, isNear: true)
            c.sim.write(.time, TimeSync.encode(date: world.date.addingTimeInterval(ahead), timeZone: .gmt)) { _ in }
            world.date += 20
            p.session.send(.turnOff)
            await until("off") { p.session.controlStates[.turnOff]?.isDone == true }
            c.far.isNear = false
            p.session.send(.turnOn)
            await until("answered") { p.session.controlStates[.turnOn] != .running }
            XCTAssertEqual(p.session.controlStates[.turnOn]?.isDone, true, "\(ahead) s ahead")
            XCTAssertEqual(c.sim.mode, .atDesk, "\(ahead) s ahead")
            XCTAssertFalse(c.far.refusals.contains(.notNewer), "\(ahead) s ahead")
            p.session.stop(); c.far.stop()
        }
    }


    func testAPhoneWhoseClockIsBehindStillHasTheLastWord() async throws {
        for behind in [10.0, 600, 7200] {
            for restarts in [false, true] {
                let c = coaster(), notes = tempURL("notes.json"), hint = "\(behind) s behind\(restarts ? ", closed meanwhile" : "")"
                c.far.isOnline = false
                world.date += 1
                c.far.isOnline = true
                await until("a state") { self.world.state(c)?.isDated == true }
                c.far.isOnline = false
                world.date += 7200 + 3600
                c.sim.tick()
                let p = await phone(c, notes: notes, ahead: -behind)
                XCTAssertFalse(p.remote.isReachable)
                c.sim.pressButton()
                if c.sim.mode == .atDesk { c.sim.pressButton() }
                XCTAssertEqual(c.sim.mode, .away)
                world.date += 5
                p.session.send(.turnOn)
                p.session.setPresence(CoasterPresence(enabled: false, minutes: 44))
                await until("waits") { p.remote.pending == [.control, .presence] }
                var last = p
                if restarts {
                    p.session.stop(); p.hub.stop()
                    c.far.isOnline = true
                    await until("refused") { !c.far.refusals.isEmpty }
                    world.date += 60
                    last = await phone(c, notes: notes, ahead: -behind)
                    XCTAssertEqual(last.session.isOn, false, hint)
                    XCTAssertEqual(c.sim.mode, .away, "the relay had kept that state, so it doesn't tell what time it is there")
                    world.sip(c)
                } else { c.far.isOnline = true }
                await until("on after all, \(hint)") { c.sim.mode == .atDesk && last.remote.pending.isEmpty && last.session.isOn == true }
                await pause(0.1)
                XCTAssertEqual(c.sim.mode, .atDesk, hint)
                XCTAssertEqual(c.sim.presence.minutes, 44, hint)
                XCTAssertLessThanOrEqual(c.far.carriedOut.filter { $0.0 == .control }.count, 1, hint)
                last.session.stop(); c.far.stop()
            }
        }
    }

    func testAPhoneWhoseClockIsBehindFollowsAnotherPhone() async throws {
        let c = coaster(), slowA = LossyBus(world.relay.connect()), slowB = LossyBus(world.relay.connect()), a = await phone(c, hub: hub(slowA))
        world.goOffline(c, a.remote)
        let b = await phone(c, hub: hub(slowB), ahead: -600)
        XCTAssertFalse(b.remote.isClockKnown)
        slowA.isStuck = true; slowB.isStuck = true
        a.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await pause(0.02)
        world.date += 60
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await pause(0.02)
        c.far.isOnline = true
        await until("a clock") { b.remote.isClockKnown }
        slowA.isStuck = false
        await until("the first") { c.sim.presence.minutes == 5 }
        slowB.isStuck = false
        await until("the second") { c.sim.presence.minutes == 9 }
        await until("shown") { a.session.presence?.minutes == 9 && b.session.presence?.minutes == 9 && b.remote.pending.isEmpty }
        XCTAssertEqual(c.far.refusals.first, .notNewer)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.count, 2)
    }

    func testAPhoneWhoseClockIsBehindDoesNotUndoANewerWaitingChange() async throws {
        let c = coaster(), a = await phone(c), guest = await beside(c)
        world.goOffline(c, a.remote)
        let b = await phone(c, ahead: -900)
        XCTAssertFalse(b.remote.isClockKnown)
        world.date += 60
        let raised = nowMs - margin
        guest.write(.presence, Data([0, 2])) { XCTAssertNil($0) }
        c.far.isNear = false
        world.date += 60
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("the older one waits") { b.remote.pending == [.presence] }
        await pause(0.03)
        world.date += 20
        a.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("the newer one waits") { a.remote.pending == [.presence] }
        await pause(0.05)
        world.date += 20
        XCTAssertEqual(c.far.lastCounters[CoasterCharacteristic.presence.code], raised)
        var state = try XCTUnwrap(world.state(c))
        state.counter = nowMs
        state.lastCounters[CoasterCharacteristic.presence.code] = raised
        state[.presence] = Data([0, 2])
        let topic = RelayTopics(c.key).state
        world.relay.take(RelayMessage(topic: topic, payload: try SealedBox.seal(state.encoded(), topic: topic, with: c.key.fromCoaster), retained: true))
        await until("a clock") { b.remote.isClockKnown }
        await pause(0.05)
        c.far.isOnline = true
        await until("settled") { a.remote.isReachable && b.remote.isReachable && a.remote.pending.isEmpty && b.remote.pending.isEmpty }
        await pause(0.15)
        XCTAssertEqual(c.sim.presence.minutes, 9)
        XCTAssertEqual(a.session.presence?.minutes, 9)
        XCTAssertEqual(b.session.presence?.minutes, 9)
        a.session.stop(); b.session.stop()
    }

    func testAPhoneWithAWrongClockDoesNotBeatANewerTap() async throws {
        for ahead in [-7200.0, -600, 600, 7200] {
            let c = coaster(), p = await phone(c, ahead: ahead)
            for _ in 0..<3 { world.date += 60; c.sim.pressButton(); c.sim.pressButton(); await pause(0.05) }
            world.goOffline(c, p.remote)
            p.session.send(.turnOff)
            await until("waits") { p.remote.pending == [.control] }
            world.date += 60
            c.sim.pressButton(); c.sim.pressButton()
            world.date += 5
            c.far.isOnline = true
            await until("settled, \(ahead) s ahead") { p.remote.isReachable && p.remote.pending.isEmpty && p.session.isOn == true }
            await pause(0.15)
            XCTAssertEqual(c.sim.mode, .atDesk, "\(ahead) s ahead")
            XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .control }, "\(ahead) s ahead")
            p.session.stop(); c.far.stop()
        }
    }

    func testNumbersDoNotFollowAClockThatIsDaysAhead() async throws {
        for behind: TimeInterval in [3600, 2 * 86_400, 200 * 86_400] {
            let c = coaster(), p = await phone(c, ahead: -behind), hint = "\(behind) s behind"
            for _ in 0..<3 { world.date += 60; world.sip(c); await pause(0.05) }
            XCTAssertTrue(p.remote.isClockKnown, hint)
            p.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
            await until("arrived, \(hint)") { c.sim.presence.minutes == 9 && p.remote.pending.isEmpty }
            let own = world.date.addingTimeInterval(-behind).unixMs, there = nowMs, number = try XCTUnwrap(c.far.lastCounters[CoasterCharacteristic.presence.code])
            if behind > 86_400 { XCTAssertLessThan(number, own + 60_000, hint) } else { XCTAssertGreaterThan(number, there - 60_000, hint) }

            world.date += 60
            c.sim.pressButton(); c.sim.pressButton()
            await until("counted, \(hint)") { c.far.lastCounters[CoasterCharacteristic.control.code] ?? 0 > there }
            world.date += 10
            p.session.send(.turnOff)
            await until("off, \(hint)") { c.sim.mode == .away && p.remote.pending.isEmpty && p.session.isOn == false }
            p.session.stop(); c.far.stop()
        }
    }

    func testTheSessionHearsWhatAnotherIdeaOfTheTimeChanges() async throws {
        let c = coaster(), link = world.link(c, hub())
        var shown: Data?
        link.onEvent = { if case .notify(.presence, let bytes) = $0 { shown = bytes } }
        link.start()
        await until("connected") { link.isReachable }
        c.far.isOnline = false
        await pause(0.05)
        let topic = RelayTopics(c.key).state, last = try XCTUnwrap(world.state(c))
        func say(_ minutes: UInt8, secondsAgo: TimeInterval) async throws {
            var state = last
            state.counter = world.date.addingTimeInterval(-secondsAgo).unixMs
            state[.presence] = Data([0, minutes])
            world.relay.take(RelayMessage(topic: topic, payload: try SealedBox.seal(state.encoded(), topic: topic, with: c.key.fromCoaster), retained: true))
            await pause(0.02)
        }
        for _ in 0..<6 { world.date += 10; try await say(5, secondsAgo: 12) }
        link.madeOverBluetooth(.presence, Data([0, 9]))
        shown = Data([0, 9])
        world.date += 7
        try await say(5, secondsAgo: 12)
        XCTAssertEqual(shown, Data([0, 5]))
        world.date += 5
        try await say(9, secondsAgo: 0)
        XCTAssertEqual(shown, Data([0, 9]))
        link.stop()
    }

    func testTheSessionHearsWhatTheTimeOverBluetoothChanges() async throws {
        let c = coaster(), link = world.link(c, hub())
        var shown: Data?
        link.onEvent = { if case .notify(.presence, let bytes) = $0 { shown = bytes } }
        link.start()
        await until("connected") { link.isReachable }
        c.far.isOnline = false
        await pause(0.05)
        let topic = RelayTopics(c.key).state, last = try XCTUnwrap(world.state(c))
        func say(_ minutes: UInt8, ahead: TimeInterval) async throws {
            var state = last
            state.counter = world.date.addingTimeInterval(ahead).unixMs
            state[.presence] = Data([0, minutes])
            world.relay.take(RelayMessage(topic: topic, payload: try SealedBox.seal(state.encoded(), topic: topic, with: c.key.fromCoaster), retained: true))
            await pause(0.02)
        }
        world.date += 30
        try await say(5, ahead: 0)
        link.madeOverBluetooth(.presence, Data([0, 9]))
        shown = Data([0, 9])
        world.date += 5
        try await say(5, ahead: 5)
        XCTAssertEqual(shown, Data([0, 5]))
        world.date += 1
        var status = try XCTUnwrap(last[.status])
        withUnsafeBytes(of: UInt32(world.date.timeIntervalSince1970 + 20).littleEndian) { status.replaceSubrange(status.startIndex + 16..<status.startIndex + 20, with: $0) }
        XCTAssertEqual(try CoasterStatus(data: status).unixTime, UInt32(world.date.timeIntervalSince1970 + 20))
        link.learned(.status, status)
        XCTAssertEqual(shown, Data([0, 9]))
        link.stop()
    }

    func testAWaitingChangeThatIsTakenBackIsNotShownAnyLonger() async throws {
        for isAway in [false, true] {
            let c = coaster(), slow = LossyBus(world.relay.connect()), a = await phone(c), b = await phone(c, hub: hub(slow)), hint = isAway ? "away" : "listening"
            let presence = b.session.presence, goal = b.session.deviceSettings?.goalSips
            world.goOffline(c, b.remote)
            a.remote.updateReach()
            a.session.setPresence(CoasterPresence(enabled: false, minutes: 27))
            a.session.edit { $0.goalSips = 27 }
            await until("shown, \(hint)") { b.session.presence?.minutes == 27 && b.session.deviceSettings?.goalSips == 27 && b.session.isConnected }
            a.session.stop(); a.hub.stop()
            if isAway { b.hub.stop(); await until("away") { !b.session.isConnected } }
            for what in [CoasterCharacteristic.presence, .settings] {
                world.relay.take(RelayMessage(topic: RelayTopics(c.key).wanted(what), payload: Data(), retained: true))
            }
            if isAway { b.hub.start() }
            await until("as the coaster has it, \(hint)") { b.session.isConnected && b.session.presence == presence && b.session.deviceSettings?.goalSips == goal }
            c.far.isOnline = true
            world.date += 30
            world.sip(c)
            await until("back") { b.remote.isReachable }
            await pause(0.05)
            XCTAssertEqual(b.session.presence, c.sim.presence, hint)
            XCTAssertEqual(b.session.deviceSettings?.goalSips, c.sim.cfg.goalSips, hint)
            b.session.stop(); c.far.stop()
        }
    }

    func testWhatCameBeforeAWaitingChangeDoesNotOvertakeIt() async throws {
        for isOwn in [true, false] {
            let c = coaster(), link = world.link(c, hub()), hint = isOwn ? "its own" : "somebody else's"
            link.start()
            await until("connected") { link.isReachable }
            c.far.isOnline = false
            await pause(0.05)
            let topic = RelayTopics(c.key).state, code = CoasterCharacteristic.presence.code
            var state = try XCTUnwrap(world.state(c))
            func say(late: TimeInterval) async throws {
                state.counter = world.date.addingTimeInterval(-late).unixMs
                world.relay.take(RelayMessage(topic: topic, payload: try SealedBox.seal(state.encoded(), topic: topic, with: c.key.fromCoaster), retained: true))
                await pause(0.02)
            }
            for _ in 0..<5 { world.date += 10; try await say(late: 0) }
            XCTAssertTrue(link.isClockKnown, hint)

            state[.presence] = Data([0, 5])
            if isOwn {
                link.madeOverBluetooth(.presence, Data([0, 5]))
                state.lastCounters[code] = nowMs + 1500 - margin
            } else { state.lastCounters[code] = nowMs - margin }
            world.date += isOwn ? 1 : 4
            let madeAt = link.moment()
            world.date += 10
            try await say(late: isOwn ? 0 : 5.5)
            XCTAssertEqual(link.fate(of: .presence, Data([0, 9]), madeAt: madeAt), .open, hint)
            world.date += 10
            state[.presence] = Data([0, 6])
            state.lastCounters[code] = nowMs - margin
            try await say(late: 0)
            XCTAssertEqual(link.fate(of: .presence, Data([0, 9]), madeAt: madeAt), .overtaken, hint)
            link.stop(); c.far.stop()
        }
    }

    private func breakConnection(_ p: Phone, _ bus: LossyBus) async {
        world.relay.isUp = false
        await until("gone") { !p.session.isConnected }
        bus.lose()
        world.date += 10
        world.relay.isUp = true
        await until("back") { p.session.isConnected }
        world.date += 10
        world.sip(p.coaster)
    }

    func testARepairThatGetsLostIsMadeLater() async throws {
        let c = coaster(), bus = LossyBus(world.relay.connect()), p = await phone(c, hub: hub(bus)), guest = await beside(c)
        c.far.countsOwnChanges = false
        world.goOffline(c, p.remote)
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("waits") { p.remote.pending == [.presence] }
        await pause(0.03)
        p.hub.stop()
        await until("the phone's internet is gone") { !p.session.isConnected }
        world.date += 100
        guest.write(.presence, Data([0, 8])) { XCTAssertNil($0) }
        p.remote.madeOverBluetooth(.presence, Data([0, 8]))
        world.date += 100
        c.far.isOnline = true
        await until("the old one got through") { c.sim.presence.minutes == 5 }
        world.date += 10
        bus.isStuck = true
        p.hub.start()
        await until("seen") { p.session.presence?.minutes == 5 }
        await pause(0.05)
        XCTAssertEqual(c.sim.presence.minutes, 5)
        await breakConnection(p, bus)
        await until("put right") { c.sim.presence.minutes == 8 && p.session.presence?.minutes == 8 && p.remote.pending.isEmpty }
        await pause(0.1)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.map(\.1), [Data([0, 5]), Data([0, 8])])
        p.session.stop()
    }

    func testAChangeThatWasRefusedWronglyAndGetsLostIsMadeLater() async throws {
        let c = coaster(), a = await phone(c), guest = await beside(c), bus = LossyBus(world.relay.connect())
        world.goOffline(c, a.remote)
        a.session.stop(); a.hub.stop()
        let p = await phone(c, hub: hub(bus), ahead: -600)
        world.date += 60
        guest.write(.presence, Data([0, 2])) { XCTAssertNil($0) }
        world.date += 60
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 44))
        await until("waits") { p.remote.pending == [.presence] }
        await pause(0.03)
        world.date += 10
        bus.isStuck = true
        c.far.isOnline = true
        await until("refused") { p.remote.isReachable && !c.far.refusals.isEmpty }
        await pause(0.05)
        XCTAssertEqual(c.sim.presence.minutes, 2)
        await breakConnection(p, bus)
        await until("made after all") { c.sim.presence.minutes == 44 && p.session.presence?.minutes == 44 && p.remote.pending.isEmpty }
        await pause(0.1)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.count, 1)
        p.session.stop()
    }


    private func coasterThatCountedAhead(_ ahead: TimeInterval) async -> World.Coaster {
        let c = coaster()
        c.clock.ahead = ahead
        let bluetooth = await beside(c)
        bluetooth.write(.presence, Data([0, 2])) { XCTAssertNil($0) }
        bluetooth.write(.control, ControlOpcode.turnOn.encoded) { XCTAssertNil($0) }
        c.clock.ahead = 0
        c.sim.write(.time, TimeSync.encode(date: world.date, timeZone: .gmt)) { _ in }
        c.far.isNear = false
        world.sip(c)
        await until("the right time") { self.world.state(c).map { $0.counter < self.nowMs + 1000 } ?? false }
        XCTAssertGreaterThan(c.far.lastCounters[CoasterCharacteristic.presence.code] ?? 0, nowMs + UInt64(ahead * 1000) - 10_000)
        return c
    }

    func testAHighNumberDoesNotOvertakeWhatComesLater() async throws {
        let c = await coasterThatCountedAhead(7200), a = await phone(c), b = await phone(c)
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        b.session.send(.turnOff)
        await until("the other phone's") { a.session.presence?.minutes == 9 && a.session.isOn == false && b.remote.pending.isEmpty }
        world.date += 60
        for minutes in [5, 6] as [UInt8] { a.session.setPresence(CoasterPresence(enabled: false, minutes: minutes)) }
        a.session.send(.turnOff); a.session.send(.turnOn)
        await until("answered") { !a.session.controlStates.values.contains(.running) }
        await until("the last of each") { c.sim.presence.minutes == 6 && c.sim.mode == .atDesk }
        await pause(0.1)
        XCTAssertEqual(a.session.problems, [:])
        XCTAssertEqual(a.session.controlStates[.turnOn]?.isDone, true)
        XCTAssertEqual(a.session.presence?.minutes, 6); XCTAssertEqual(b.session.presence?.minutes, 6)
    }

    func testAnOwnHighNumberFromBeforeIsNobodyElses() async throws {
        let c = await coasterThatCountedAhead(7200), notes = tempURL("notes.json"), first = await phone(c, notes: notes)
        first.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("done") { c.sim.presence.minutes == 9 && first.remote.pending.isEmpty }
        first.session.stop(); first.hub.stop()
        world.date += 60
        let p = await phone(c, notes: notes)
        world.date += 60
        for minutes in [5, 6] as [UInt8] { p.session.setPresence(CoasterPresence(enabled: false, minutes: minutes)) }
        await until("the last one") { c.sim.presence.minutes == 6 }
        await pause(0.1)
        XCTAssertEqual(p.session.presence?.minutes, 6)
        XCTAssertEqual(p.session.problems, [:])
    }

    func testChangesBesideTheCoasterDoNotBeatALaterOneWithAHighNumber() async throws {
        for isOnline in [true, false] {
            let c = await coasterThatCountedAhead(600), hint = isOnline ? "online" : "offline"
            c.far.isNear = true
            let a = await phone(c, isNear: true), b = await phone(c)
            for minutes in [5, 6] as [UInt8] {
                a.session.setPresence(CoasterPresence(enabled: false, minutes: minutes))
                await until("beside it") { c.sim.presence.minutes == minutes }
                world.date += 5
            }
            await pause(0.05)
            if !isOnline { world.goOffline(c, a.remote); b.remote.updateReach() }
            world.date += 60
            b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
            await until("the newer one, \(hint)") { c.sim.presence.minutes == 9 }
            c.far.isOnline = true
            for _ in 0..<20 { world.date += 60; world.sip(c); [a, b].forEach { $0.remote.updateReach() }; await pause(0.03) }
            XCTAssertEqual(c.sim.presence.minutes, 9, hint)
            XCTAssertEqual(a.session.presence?.minutes, 9, hint); XCTAssertEqual(b.session.presence?.minutes, 9, hint)
            [a, b].forEach { $0.session.stop() }; c.far.stop()
        }
    }

    func testANumberThatWasTakenBackIsNotUsedAgain() async throws {
        for isAnother in [true, false] {
            let c = await coasterThatCountedAhead(7200), notes = tempURL("notes.json"), hint = isAnother ? "another" : "the same"
            let near = await phone(c, isNear: true), first = await phone(c, notes: notes), another = await phone(c)
            world.goOffline(c, near.remote); [first, another].forEach { $0.remote.updateReach() }
            first.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
            await until("waits, \(hint)") { near.remote.pending == [.presence] && first.remote.pending == [.presence] && another.remote.pending == [.presence] }
            await pause(0.03)
            world.date += 10
            c.far.isNear = true
            await until("brought, \(hint)") { c.sim.presence.minutes == 5 && self.world.waiting(c, .presence) == nil }
            await pause(0.05)
            world.date += 10
            var last = another
            if !isAnother {
                first.session.stop(); first.hub.stop()
                last = await phone(c, notes: notes)
            }
            last.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
            await until("the newer one, \(hint)") { c.sim.presence.minutes == 9 }
            world.date += 10
            c.far.isOnline = true
            await until("back, \(hint)") { last.remote.isReachable && last.remote.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.presence.minutes, 9, hint)
            XCTAssertEqual(last.session.presence?.minutes, 9, hint)
            [near, first, another, last].forEach { $0.session.stop() }; c.far.stop()
        }
    }

    func testWhatTheRelayRepeatsOvertakesNothing() async throws {
        enum From: CaseIterable { case another, itself, itselfBefore }
        for from in From.allCases {
            let c = await coasterThatCountedAhead(7200), bluetooth = FlakyBluetooth(c), notes = tempURL("notes.json"), hint = "\(from)"
            var p = await phone(c, bluetooth: bluetooth, notes: notes)
            switch from {
            case .another:
                let b = await phone(c)
                b.session.setPresence(CoasterPresence(enabled: false, minutes: 9)); b.session.send(.turnOff)
                await until("theirs") { p.session.presence?.minutes == 9 && p.session.isOn == false && b.remote.pending.isEmpty }
            case .itself:
                p.session.setPresence(CoasterPresence(enabled: false, minutes: 9)); p.session.send(.turnOff)
                await until("its own") { c.sim.presence.minutes == 9 && c.sim.mode == .away && p.session.controlStates[.turnOff]?.isDone == true }
                p.session.send(.findMe)
                await until("found") { p.session.controlStates[.findMe] != .running }
            case .itselfBefore:
                world.goOffline(c, p.remote)
                p.session.setPresence(CoasterPresence(enabled: false, minutes: 9)); p.session.send(.turnOff)
                await until("waits") { p.remote.pending == [.presence, .control] }
                p.session.stop(); p.hub.stop()
            }
            world.date += 60; c.sim.tick()
            c.far.isNear = true
            if from == .itselfBefore { p = await phone(c, bluetooth: bluetooth, hub: RelayHub(bus: world.relay.connect()), notes: notes) }
            await until("near, \(hint)") { p.link.route == .bluetooth }
            await pause(0.05)
            bluetooth.loses = .beforeItArrives
            p.session.setPresence(CoasterPresence(enabled: false, minutes: 5)); p.session.send(.turnOn)
            await until("hangs, \(hint)") { bluetooth.isStuck }
            world.date += 5; c.sim.tick()
            p.hub.stop()
            await until("no internet, \(hint)") { !p.remote.state.isConnected }
            p.hub.start(); hubs.append(p.hub)
            await until("internet, \(hint)") { p.remote.state.isConnected }
            await pause(0.05)
            world.date += 5; c.sim.tick()
            bluetooth.breakOff()
            c.far.isOnline = true
            await until("the newest, \(hint)") { c.sim.presence.minutes == 5 && c.sim.mode == .atDesk && p.remote.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.presence.minutes, 5, hint); XCTAssertEqual(p.session.presence?.minutes, 5, hint)
            XCTAssertEqual(c.sim.mode, .atDesk, hint); XCTAssertEqual(p.session.isOn, true, hint)
            XCTAssertEqual(p.session.problems, [:], hint)
            p.session.stop(); c.far.stop()
        }
    }

    func testChangesBesideTheCoasterWithoutInternetBeatWhatWaits() async throws {
        for isFetched in [false, true] {
            let c = await coasterThatCountedAhead(7200), notes = tempURL("notes.json"), hint = isFetched ? "fetched" : "still there"
            var p = await phone(c, notes: notes)
            world.goOffline(c, p.remote)
            p.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
            await until("waits, \(hint)") { p.remote.pending == [.presence] }
            for minutes in [5, 6] as [UInt8] {
                p.session.stop(); p.hub.stop()
                world.date += 60; c.sim.tick()
                c.far.isNear = true
                p = await phone(c, isNear: true, hub: RelayHub(bus: world.relay.connect()), notes: notes)
                p.session.setPresence(CoasterPresence(enabled: false, minutes: minutes))
                await until("beside it, \(hint)") { c.sim.presence.minutes == minutes }
                await pause(0.03)
            }
            p.session.stop()
            c.far.isNear = false
            if isFetched {
                c.far.isOnline = true
                await until("the old one") { c.sim.presence.minutes == 9 }
                await pause(0.05)
                c.far.isOnline = false
            }
            world.date += 200; c.sim.tick()
            let slow = LossyBus(world.relay.connect()), last: UInt8 = isFetched ? 7 : 6
            slow.isStuck = true
            p = await phone(c, hub: hub(slow), notes: notes)
            if isFetched {
                p.session.setPresence(CoasterPresence(enabled: false, minutes: 7))
                await pause(0.03)
                world.date += 5; c.sim.tick()
            }
            slow.isStuck = false
            c.far.isOnline = true
            await until("the newest, \(hint)") { c.sim.presence.minutes == last && p.remote.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.presence.minutes, last, hint); XCTAssertEqual(p.session.presence?.minutes, last, hint)
            p.session.stop(); c.far.stop()
        }
    }

    func testWhatIsMadeAgainIsNoNewerThanItWas() async throws {
        let c = coaster(), notes = tempURL("notes.json")
        c.far.countsOwnChanges = false
        c.clock.ahead = 600
        await until("a state") { self.world.state(c)?.isDated == true }
        c.sim.write(.time, TimeSync.encode(date: world.date.addingTimeInterval(600), timeZone: .gmt)) { _ in }
        var p = await phone(c, notes: notes)
        world.goOffline(c, p.remote)
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("waits") { p.remote.pending == [.presence] }
        p.session.stop(); p.hub.stop()
        world.date += 60; c.sim.tick()
        c.far.isNear = true
        p = await phone(c, isNear: true, hub: RelayHub(bus: world.relay.connect()), notes: notes)
        p.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("beside it") { c.sim.presence.minutes == 5 }
        await pause(0.03)
        c.far.isNear = false
        world.date += 60; c.sim.tick()
        c.far.isOnline = true
        await until("the old one") { c.sim.presence.minutes == 9 }
        world.date += 60; c.sim.tick()
        p.hub.start(); hubs.append(p.hub)
        await until("made again") { c.sim.presence.minutes == 5 && p.remote.isReachable }
        world.date += 10; c.sim.tick()
        for minutes in [6, 7] as [UInt8] { p.session.setPresence(CoasterPresence(enabled: false, minutes: minutes)) }
        await until("the last one") { c.sim.presence.minutes == 7 }
        await pause(0.1)
        XCTAssertEqual(p.session.presence?.minutes, 7)
        XCTAssertEqual(p.session.problems, [:])
    }

    func testWhatWasStuckComesTooLate() async throws {
        for hangs in [false, true] {
            let c = await coasterThatCountedAhead(7200), slow = LossyBus(world.relay.connect()), bluetooth = FlakyBluetooth(c)
            let p = await phone(c, bluetooth: bluetooth, hub: hub(slow)), hint = hangs ? "one more hangs" : "one", last: UInt8 = hangs ? 6 : 5
            slow.isStuck = true
            p.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
            await pause(0.05)
            world.date += 5; c.sim.tick()
            c.far.isNear = true
            await until("near, \(hint)") { p.link.route == .bluetooth }
            await pause(0.05)
            world.date += 5; c.sim.tick()
            p.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
            await until("beside it, \(hint)") { c.sim.presence.minutes == 5 }
            await pause(0.03)
            world.date += 5; c.sim.tick()
            if hangs {
                bluetooth.loses = .beforeItArrives
                p.session.setPresence(CoasterPresence(enabled: false, minutes: 6))
                await until("hangs") { bluetooth.isStuck }
                world.date += 5; c.sim.tick()
            }
            slow.isStuck = false
            await pause(0.1)
            if hangs { bluetooth.breakOff() }
            for _ in 0..<4 { await pause(0.05); world.date += 5; c.sim.tick(); world.sip(c) }
            await pause(0.1)
            XCTAssertEqual(c.sim.presence.minutes, last, hint); XCTAssertEqual(p.session.presence?.minutes, last, hint)
            p.session.stop(); c.far.stop()
        }
    }

    func testNumbersFollowAClockThatWasPutRightOverBluetooth() async throws {
        for reconnects in [false, true] {
            let c = coaster(), hint = reconnects ? "connected again" : "still connected"
            c.clock.ahead = 600
            await until("a state") { self.world.state(c)?.isDated == true }
            c.sim.write(.time, TimeSync.encode(date: world.date.addingTimeInterval(600), timeZone: .gmt)) { _ in }
            c.far.isNear = true
            let p = await phone(c, isNear: true)
            XCTAssertEqual(p.link.route, .bluetooth)
            p.session.syncTime()
            c.clock.ahead = 0
            c.far.isOnline = false
            await pause(0.05)
            world.date += 200; c.sim.tick(); p.remote.updateReach()
            if reconnects {
                p.hub.stop()
                await until("gone") { !p.remote.state.isConnected }
                p.hub.start()
                await until("there") { p.remote.state.isConnected }
            }
            c.far.isNear = false
            await until("far, \(hint)") { p.link.route == .none && p.session.isConnected }
            p.session.send(.turnOff)
            await until("waits, \(hint)") { p.remote.pending == [.control] }
            XCTAssertLessThan(try XCTUnwrap(world.waiting(c, .control)).counter, nowMs + 10_000, hint)
            world.date += 60
            c.sim.pressButton()
            if c.sim.mode == .away { c.sim.pressButton() }
            XCTAssertEqual(c.sim.mode, .atDesk)
            XCTAssertEqual(c.far.lastCounters[CoasterCharacteristic.control.code], nowMs - margin)
            c.far.isOnline = true
            await until("back, \(hint)") { p.remote.isReachable && p.remote.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.mode, .atDesk, hint)
            XCTAssertEqual(p.session.isOn, true, hint)
            p.session.stop(); c.far.stop()
        }
    }

    func testWhatTheRelayRepeatsIsNoSignOfLife() async throws {
        let c = coaster()
        c.clock.ahead = 600
        let p = await phone(c)
        XCTAssertTrue(p.remote.isReachable)
        world.goOffline(c, p.remote)
        XCTAssertFalse(p.remote.isReachable)
        let seen = p.remote.lastSeen
        p.hub.stop()
        await until("gone") { !p.remote.state.isConnected }
        p.hub.start()
        await until("there") { p.remote.state.isConnected }
        XCTAssertFalse(p.remote.isReachable)
        XCTAssertEqual(p.remote.lastSeen, seen)
    }


    func testAMessageIsAsOldAsItSays() async throws {
        let c = coaster(), slow = LossyBus(world.relay.connect()), a = await phone(c, hub: hub(slow)), b = await phone(c)
        world.goOffline(c, a.remote); b.remote.updateReach()
        b.remote.write(.presence, Data([0, 9])) { _ in }
        await pause(0.05)
        slow.isStuck = true
        var answers: [Error?] = []
        for minutes in [4, 6] as [UInt8] {
            world.date += 1
            a.remote.write(.presence, Data([0, minutes])) { answers.append($0) }
        }
        world.date += 6
        c.far.isOnline = true
        await until("the other phone's") { c.sim.presence.minutes == 9 && a.remote.isReachable }
        slow.isStuck = false
        await until("answered") { answers.count == 2 }
        await pause(0.1)
        XCTAssertNil(answers[1])
        XCTAssertEqual(c.sim.presence.minutes, 6)
    }

    func testAWriteThatHungInBluetoothDoesNotUndoANewerOne() async throws {
        let c = coaster(isNear: true), bluetooth = FlakyBluetooth(c), remote = world.link(c, hub())
        let link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3), session = world.session(link)
        session.start()
        await until("near") { link.route == .bluetooth && session.presence != nil && session.lightNow != nil && !session.syncState.isBusy && remote.isReachable }
        await pause(0.08)
        let other = await phone(c)
        bluetooth.loses = .beforeItArrives
        session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("hangs") { bluetooth.isStuck }
        world.date += 10
        other.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("the newer one") { c.sim.presence.minutes == 9 && other.remote.pending.isEmpty }
        await pause(0.05)
        world.date += 5
        bluetooth.breakOff()
        await until("shown") { session.presence?.minutes == 9 }
        await pause(0.1)
        XCTAssertEqual(c.sim.presence.minutes, 9)
        XCTAssertEqual(session.presence?.minutes, 9); XCTAssertEqual(other.session.presence?.minutes, 9)
        XCTAssertEqual(session.problems[.presence], RemoteLink.overtaken.errorDescription)
        session.stop()
    }

    func testAnOvertakenDraftIsNotSentAgainLater() async throws {
        let c = coaster(), file = tempURL("unsent.json"), bus = hub(), remote = world.link(c, bus)
        var session = world.session(remote, unsent: file)
        session.start()
        func isReady() -> Bool { session.isConnected && session.deviceSettings != nil && session.lightNow != nil && !session.syncState.isBusy }
        await until("connected") { isReady() }
        await pause(0.08)
        world.relay.isHolding = true
        session.edit { $0.goalSips = 5 }
        session.editLightPlan { $0.periods = [LightPeriod(startMinute: 0, look: LightLook(hue: 5))] }
        session.editAlarms { $0 = [CoasterAlarm(id: 1, isOn: false, minute: 5)] }
        await pause(0.05)
        XCTAssertTrue(session.hasUnsentChanges)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        world.date += 10
        let list = changes(c), bluetooth = c.far.bluetooth
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.settings) }
        for change in list { bluetooth.write(change.what, change.new) { XCTAssertNil($0) } }
        c.far.isNear = false
        world.relay.isHolding = false
        let told = SaveState.failed(try XCTUnwrap(RemoteLink.overtaken.errorDescription))
        await until("told") { [session.saveState, session.lightPlanSave, session.alarmsSave].allSatisfy { $0 == told } }
        func check(_ hint: String) {
            XCTAssertEqual(c.sim.cfg.goalSips, 8, hint); XCTAssertEqual(c.sim.plan.periods.first?.look.hue, 8, hint); XCTAssertEqual(c.sim.alarms.first?.minute, 8, hint)
            XCTAssertEqual(session.draft?.goalSips, 8, hint); XCTAssertEqual(session.lightPlan?.periods.first?.look.hue, 8, hint); XCTAssertEqual(session.alarms?.first?.minute, 8, hint)
            XCTAssertFalse(session.hasUnsentChanges, hint)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), hint)
        }
        await pause(0.05)
        check("at once")
        world.date += 60; c.sim.tick()
        bus.stop()
        await until("no internet") { !session.isConnected }
        bus.start()
        await until("connected again") { isReady() }
        await pause(0.1)
        check("connected again")
        session.stop()
        await pause(0.05)
        session = world.session(remote, unsent: file)
        session.start()
        await until("opened again") { isReady() }
        await pause(0.1)
        check("opened again")
        session.stop()
    }

    func testWhatIsEditedAfterwardsIsStillSent() async throws {
        let c = coaster(), p = await phone(c), bluetooth = c.far.bluetooth
        world.relay.isHolding = true
        func edit(_ n: UInt16) async {
            p.session.edit { $0.goalSips = n }
            p.session.editAlarms { $0 = [CoasterAlarm(id: 1, isOn: false, minute: n)] }
            await pause(0.05)
        }
        await edit(5)
        world.date += 10
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.settings) }
        for change in changes(c) { bluetooth.write(change.what, change.new) { XCTAssertNil($0) } }
        c.far.isNear = false
        world.date += 10
        await edit(6)
        world.relay.isHolding = false
        await until("saved") { !p.session.hasUnsentChanges && c.sim.cfg.goalSips == 6 && c.sim.alarms.first?.minute == 6 }
        await pause(0.1)
        XCTAssertEqual(p.session.deviceSettings?.goalSips, 6); XCTAssertEqual(p.session.alarms?.first?.minute, 6)
        XCTAssertEqual(c.sim.plan.periods.first?.look.hue, 8, "and nothing else is touched")
    }


    func testTakingBackAnOldChangeDoesNotTakeANewOneAlong() async throws {
        let c = coaster(), a = await phone(c), b = await phone(c)
        world.goOffline(c, a.remote); b.remote.updateReach()
        a.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("waits for both") { a.remote.pending == [.presence] && b.remote.pending == [.presence] }
        world.date += 20
        world.relay.isHolding = true
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await pause(0.02)
        a.remote.erase(.presence)
        await pause(0.02)
        world.relay.isHolding = false
        await until("put back") { self.world.waiting(c, .presence)?.bytes == Data([0, 9]) }
        await pause(0.1)
        XCTAssertEqual(a.remote.pending, [.presence]); XCTAssertEqual(b.remote.pending, [.presence])
        XCTAssertEqual(b.session.presence?.minutes, 9)
        c.far.isOnline = true
        await until("carried out") { c.sim.presence.minutes == 9 && a.remote.pending.isEmpty && b.remote.pending.isEmpty }
        await until("shown") { a.session.presence?.minutes == 9 }
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.count, 1)
    }

    func testAChangeThatWasTakenBackByMistakeComesBack() async throws {
        let c = coaster(), a = await phone(c), b = await phone(c)
        world.goOffline(c, a.remote); b.remote.updateReach()
        a.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await until("waits for both") { a.remote.pending == [.presence] && b.remote.pending == [.presence] }
        let topic = RelayTopics(c.key).wanted(.presence), empty = RelayMessage(topic: topic, payload: Data(), retained: true)
        world.relay.take(empty)
        await until("put back") { self.world.waiting(c, .presence)?.bytes == Data([0, 5]) }
        await pause(0.05)
        XCTAssertEqual(a.remote.pending, [.presence])
        world.relay.take(empty)
        await until("gone") { a.remote.pending.isEmpty && b.remote.pending.isEmpty }
        await pause(0.05)
        XCTAssertNil(world.waiting(c, .presence))
    }

    func testTheRelayKeepsTheNewerOfTwo() async throws {
        let c = coaster(), slow = LossyBus(world.relay.connect()), a = await phone(c, hub: hub(slow)), b = await phone(c)
        world.goOffline(c, a.remote); b.remote.updateReach()
        slow.isStuck = true
        a.session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        await pause(0.02)
        world.date += 1
        b.session.setPresence(CoasterPresence(enabled: false, minutes: 9))
        await until("waits") { b.remote.pending == [.presence] }
        slow.isStuck = false
        await until("both came in") { self.world.relay.taken.filter { $0.topic.hasSuffix("/c/0b") }.count >= 2 }
        await until("the newer one is back") { self.world.waiting(c, .presence)?.bytes == Data([0, 9]) }
        await pause(0.1)
        c.far.isOnline = true
        await until("carried out") { c.sim.presence.minutes == 9 && a.remote.pending.isEmpty && b.remote.pending.isEmpty }
        await until("shown") { a.session.presence?.minutes == 9 && b.session.presence?.minutes == 9 }
    }

    func testAOneOffOfAnotherPhoneDoesNotSwallowAChange() async throws {
        let c = coaster(), slow = LossyBus(world.relay.connect()), a = await phone(c, hub: hub(slow)), b = await phone(c)
        slow.isStuck = true
        a.session.send(.turnOff)
        await pause(0.01)
        world.date += 0.5
        b.session.send(.findMe)
        await until("beeped") { c.far.carriedOut.contains { $0.1 == ControlOpcode.findMe.encoded } }
        slow.isStuck = false
        await until("off") { c.sim.mode == .away && a.session.controlStates[.turnOff]?.isDone == true }
        XCTAssertTrue(c.far.refusals.allSatisfy { $0 == .notNewer }, "\(c.far.refusals)")
    }
}
