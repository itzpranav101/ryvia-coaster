import CoasterKit
import XCTest
@testable import CoasterRemote

final class RemoteLinkTests: RelayTestCase {
    private var world: World!
    private var hubs: [RelayHub] = []

    override func setUp() async throws { await MainActor.run { world = World() } }
    override func tearDown() async throws {
        await MainActor.run { hubs.forEach { $0.stop() }; hubs = []; world = nil }
    }

    private func hub() -> RelayHub { let h = world.hub(); hubs.append(h); return h }

    private func connected(_ name: String = "Desk", hub: RelayHub? = nil) async -> (World.Coaster, RemoteLink, CoasterSession) {
        let c = world.coaster(name), link = world.link(c, hub ?? self.hub()), session = world.session(link)
        c.far.start()
        session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy && session.lightNow != nil }
        await pause(0.08)
        return (c, link, session)
    }

    func testAnUnchangedSessionShowsEverything() async throws {
        let (c, link, session) = await connected("Kitchen")
        XCTAssertEqual(session.status?.drinksToday, UInt16(c.sim.drinksToday))
        XCTAssertEqual(session.deviceSettings?.goalSips, c.sim.cfg.goalSips)
        XCTAssertEqual(session.identity, "Kitchen")
        XCTAssertEqual(link.displayName, "Kitchen")
        XCTAssertEqual(session.presence, c.sim.presence)
        XCTAssertEqual(session.lightPlan, c.sim.plan)
        XCTAssertEqual(session.alarms, [])
        XCTAssertEqual(session.timer?.phase, .idle)
        XCTAssertEqual(session.isOn, true)
        XCTAssertTrue(session.supportsTimer && session.supportsPresence && session.supportsLightPlan && session.supportsAlarms)
        XCTAssertFalse(session.supportsNetwork)
        XCTAssertFalse(link.supports(.log) || link.supports(.time))
        XCTAssertNil(session.protocolError)
        XCTAssertNil(session.timeSyncError)
        XCTAssertEqual(session.problems, [:])
        XCTAssertTrue(link.isReachable)
        XCTAssertEqual(link.lastSeen, world.date)
        XCTAssertEqual(link.awayReason, .atDesk)
        XCTAssertEqual(link.pending, [])
        XCTAssertTrue(session.isDemo)

        XCTAssertEqual(session.history.records.map(\.t), c.sim.log.map(\.t), "the sip log came over whole and in order")
        world.sip(c)
        await until("the new sip is in the history") { session.history.records.last?.t == c.sim.log.last?.t }
        XCTAssertEqual(session.status?.drinksToday, UInt16(c.sim.drinksToday))
        XCTAssertEqual(c.far.refusals, [])
    }

    func testChangesOfEveryKindArrive() async throws {
        let (c, link, session) = await connected()
        session.edit { $0.goalSips = 60; $0.hue = 33 }
        session.setPresence(CoasterPresence(enabled: true, minutes: 7))
        session.setIdentity("Büro")
        session.editAlarms { $0 = [CoasterAlarm(id: 1, minute: 480, hue: 20, saturation: 230, pattern: .orbit)] }
        session.editLightPlan { $0.isOn = true; $0.periods = [LightPeriod(startMinute: 0, look: LightLook(effect: .ember))] }
        await until("all on the coaster") {
            c.sim.cfg.goalSips == 60 && c.sim.presence.minutes == 7 && c.sim.identity == "Büro" && c.sim.alarms.count == 1 && c.sim.plan.isOn
        }
        await until("all confirmed") { !session.hasUnsentChanges }
        guard case .saved = session.saveState, case .saved = session.alarmsSave, case .saved = session.lightPlanSave else {
            return XCTFail("\(session.saveState) \(session.alarmsSave) \(session.lightPlanSave)")
        }
        await until("the name is back") { link.displayName == "Büro" }
        XCTAssertEqual(session.problems, [:])

        var done: Bool?
        session.send(.start(seconds: 600, hue: 10, flags: [.buzz])) { done = $0 }
        await until("timer confirmed") { done != nil }
        XCTAssertEqual(done, true)
        XCTAssertEqual(session.timer?.phase, .running)
        world.date += 60
        XCTAssertEqual(try XCTUnwrap(session.timerRemaining(at: world.date)), 540, accuracy: 0.1)

        session.setSharedDay(sipsElsewhere: 4, on: world.date)
        await until("shared day") { c.sim.sharedDay.sipsElsewhere == 4 && session.sipsElsewhereToday == 4 }
        XCTAssertNil(session.problems[.sharedDay])

        session.send(.stop) { done = $0 }
        await until("timer gone") { session.timer?.phase == .idle }
        let runs = { [world] in world!.date += 0.05; c.sim.tick() }
        let look = LightLook(effect: .steady, hue: 77)
        session.setLight(.always(look))
        await until("light held") { runs(); return session.lightNow?.look == look }
        XCTAssertEqual(session.lightNow?.source, .live)
        session.setLight(.plan)
        await until("back to the plan") { runs(); return session.lightNow?.source != .live }
        XCTAssertEqual(c.far.refusals, [])
        XCTAssertEqual(link.pending, [])
    }

    func testSwitchingOffAndOneOffActions() async throws {
        let (c, link, session) = await connected()
        session.send(.turnOff)
        await until("off") { session.controlStates[.turnOff]?.isDone == true }
        XCTAssertEqual(c.sim.mode, .away)
        XCTAssertEqual(session.isOn, false)
        XCTAssertEqual(link.awayReason, .app)
        session.send(.turnOn)
        await until("on") { session.controlStates[.turnOn]?.isDone == true }
        XCTAssertEqual(c.sim.mode, .atDesk)

        var chirps = 0
        c.sim.onEffect = { if $0 == .findMe(loudness: 100) { chirps += 1 } }
        session.send(.findMe)
        await until("it beeps") { chirps == 1 }
        let before = c.sim.drinksToday
        session.send(.undoLast)
        await until("undone") { session.controlStates[.undoLast]?.isDone == true }
        XCTAssertEqual(c.sim.drinksToday, before - 1)
        XCTAssertEqual(chirps, 1)
    }

    func testAWriteIsDoneWhenTheCoasterSaysSo() async throws {
        let (c, link, _) = await connected()
        world.relay.isHolding = true
        var answers: [Error?] = []
        link.write(.presence, Data([1, 9])) { answers.append($0) }
        await pause(0.1)
        XCTAssertTrue(answers.isEmpty, "it only left the phone")
        world.relay.isHolding = false
        await until("confirmed") { answers.count == 1 }
        XCTAssertNil(answers[0])
        XCTAssertEqual(c.sim.presence.minutes, 9)
        await pause(0.5)
        XCTAssertEqual(answers.count, 1, "answered once")
    }


    func testOffWaitsForACoasterThatComesOnlineLater() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        XCTAssertFalse(link.isReachable)
        XCTAssertTrue(session.isConnected, "changes are still taken")
        session.send(.turnOff)
        await until("accepted") { session.controlStates[.turnOff] != .running }
        XCTAssertTrue(session.controlStates[.turnOff]?.isDone == true)
        XCTAssertEqual(link.pending, [.control])
        XCTAssertEqual(session.isOn, false, "shows what is wanted")
        XCTAssertEqual(c.sim.mode, .atDesk, "but the coaster knows nothing yet")
        session.stop()
        hubs[0].stop()

        let link2 = world.link(c, hub()), session2 = world.session(link2)
        session2.start()
        await until("known again") { session2.isConnected && link2.pending == [.control] }
        XCTAssertFalse(link2.isReachable)
        XCTAssertEqual(try XCTUnwrap(link2.lastSeen).timeIntervalSince(world.date), -200, accuracy: 0.1)
        hubs[1].stop()

        world.date += 3 * 86_400
        c.sim.tick()
        c.far.isOnline = true
        await until("off at last") { c.sim.mode == .away }
        XCTAssertEqual(c.sim.awayReason, .app)

        hubs[1].start()
        await until("nothing waits any more") { link2.isReachable && link2.pending.isEmpty }
        XCTAssertEqual(link2.awayReason, .app)
        await pause(0.1)
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .control }.count, 1, "once is enough, however often the relay repeats it")
    }

    func testChangesToACoasterOutOfReachReadBackAsWanted() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        session.edit { $0.goalSips = 5 }
        session.setIdentity("Attic")
        await until("taken") { link.pending == [.settings, .identity] && !session.hasUnsentChanges }
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(session.problems, [:])
        session.edit { $0.goalSips = 6 }
        await until("taken again") { !session.hasUnsentChanges }
        c.far.isOnline = true
        await until("there") { c.sim.cfg.goalSips == 6 && c.sim.identity == "Attic" && link.pending.isEmpty }
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .settings }.count, 1)
        await until("the session started over") { session.isConnected && session.deviceSettings?.goalSips == 6 }
    }

    func testOneOffsAreRefusedAtOnceWhenOutOfReach() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        let sent = world.relay.taken.count
        session.send(.undoLast)
        XCTAssertEqual(session.controlStates[.undoLast], .failed("The coaster is out of reach right now. This only works while it is online."))
        var ok: Bool?
        session.send(TimerCommand.start(seconds: 60, hue: 0, flags: [])) { ok = $0 }
        XCTAssertEqual(ok, false)
        XCTAssertEqual(world.relay.taken.count, sent, "nothing was sent")
        XCTAssertEqual(link.pending, [])
    }

    func testASilentCoaster() async throws {
        let (c, link, _) = await connected()
        c.far.isOnline = false
        var wanted: [Error?] = [], action: [Error?] = []
        link.write(.control, ControlOpcode.turnOff.encoded) { wanted.append($0) }
        await until("counts as waiting") { wanted.count == 1 }
        XCTAssertNil(wanted[0])
        XCTAssertEqual(link.pending, [.control])
        link.write(.timer, TimerCommand.pause.encoded()) { action.append($0) }
        await until("gave up") { action.count == 1 }
        XCTAssertEqual(action[0] as? TransportError, RemoteLink.noAnswer)
        c.far.isOnline = true
        await until("off") { c.sim.mode == .away && link.pending.isEmpty }
        XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .timer }, "a one-off is not kept")
    }

    func testAnExpiredOneOffIsNotCarriedOut() async throws {
        let (c, link, _) = await connected()
        let before = c.sim.drinksToday
        var answers: [Error?] = []
        world.relay.isHolding = true
        link.write(.control, ControlOpcode.undoLast.encoded) { answers.append($0) }
        await until("the app gives up") { answers.count == 1 }
        XCTAssertEqual(answers[0] as? TransportError, RemoteLink.noAnswer)
        world.date += 5
        world.relay.isHolding = false
        await until("it arrives after all") { c.far.refusals == [.expired] }
        XCTAssertEqual(c.sim.drinksToday, before)
    }

    func testACoasterThatWasNeverOnline() async throws {
        let c = world.coaster(), link = world.link(c, hub())
        link.start()
        await until("said so") { link.state == .failed("This coaster hasn't been online yet. Check its Wi-Fi and internet settings.") }
        XCTAssertNil(link.lastSeen)
        var refused = false
        link.write(.control, ControlOpcode.turnOff.encoded) { refused = $0 != nil }
        XCTAssertTrue(refused)
        c.far.start()
        await until("there it is") { link.state == .connected }
    }


    func testTwoCoastersOnOneConnectionNeverMix() async throws {
        let hub = hub()
        let a = world.coaster("Desk", seed: 1), b = world.coaster("Kitchen", seed: 2)
        let linkA = world.link(a, hub), linkB = world.link(b, hub)
        let sessionA = world.session(linkA), sessionB = world.session(linkB)
        for c in [a, b] { c.far.start() }
        for s in [sessionA, sessionB] { s.start() }
        await until("both") { [sessionA, sessionB].allSatisfy { $0.isConnected && !$0.history.records.isEmpty && !$0.syncState.isBusy } }
        XCTAssertNotEqual(a.sim.log.map(\.t), b.sim.log.map(\.t))
        XCTAssertEqual(sessionA.history.records.map(\.t), a.sim.log.map(\.t))
        XCTAssertEqual(sessionB.history.records.map(\.t), b.sim.log.map(\.t))
        XCTAssertEqual([sessionA.identity, sessionB.identity], ["Desk", "Kitchen"])

        sessionA.send(.turnOff)
        sessionB.edit { $0.goalSips = 3 }
        world.sip(b)
        await until("each its own") { sessionA.controlStates[.turnOff]?.isDone == true && !sessionB.hasUnsentChanges && sessionB.status?.drinksToday == UInt16(b.sim.drinksToday) }
        XCTAssertEqual([a.sim.mode, b.sim.mode], [.away, .atDesk])
        XCTAssertNotEqual(a.sim.cfg.goalSips, 3)
        XCTAssertEqual(b.sim.cfg.goalSips, 3)
        XCTAssertEqual(a.far.carriedOut.map(\.0).filter { $0 != .numberedLog }, [.control])
        XCTAssertEqual(b.far.carriedOut.map(\.0).filter { $0 != .numberedLog }, [.settings])
        XCTAssertEqual(a.far.refusals + b.far.refusals, [])

        sessionA.stop()
        sessionB.send(.turnOff)
        await until("still works") { b.sim.mode == .away && sessionB.controlStates[.turnOff]?.isDone == true }
        XCTAssertEqual(linkA.state, .idle)
        XCTAssertEqual(hub.status, .online)
    }

    func testABadRelayMovesAMessageToTheOtherCoaster() async throws {
        let (a, linkA, _) = await connected("A")
        let b = world.coaster("B")
        b.far.start()
        linkA.write(.control, ControlOpcode.turnOff.encoded) { _ in }
        await until("off") { a.sim.mode == .away }
        let sent = try XCTUnwrap(world.relay.taken.last { $0.topic.hasSuffix("/c/05") })
        let tb = RelayTopics(b.key), ta = RelayTopics(a.key)
        world.relay.take(RelayMessage(topic: tb.wanted(.control), payload: sent.payload, retained: true))
        world.relay.take(RelayMessage(topic: ta.wanted(.presence), payload: sent.payload, retained: true))
        world.relay.take(RelayMessage(topic: ta.action(.control), payload: sent.payload))
        world.relay.take(sent)
        await until("all refused") { a.far.refusals.count == 3 && b.far.refusals.count == 1 }
        XCTAssertEqual(a.far.refusals, [.notAuthentic, .notAuthentic, .notNewer])
        XCTAssertEqual(b.far.refusals, [.notAuthentic])
        XCTAssertEqual(b.sim.mode, .atDesk)
        XCTAssertEqual(linkA.pending, [])
    }

    func testOldStatesAreNotNews() async throws {
        let (c, link, session) = await connected()
        let old = try XCTUnwrap(world.relay.retained[RelayTopics(c.key).state])
        session.send(.turnOff)
        await until("off") { session.isOn == false }
        world.date += 2
        world.relay.take(RelayMessage(topic: RelayTopics(c.key).state, payload: old))
        world.relay.take(RelayMessage(topic: RelayTopics(c.key).state, payload: Data(repeating: 1, count: 300)))
        world.relay.take(RelayMessage(topic: RelayTopics(c.key).state, payload: Data()))
        await pause(0.05)
        XCTAssertEqual(session.isOn, false)
        XCTAssertEqual(link.awayReason, .app)
    }


    func testLogDownloadSurvivesALostPiece() async throws {
        let c = world.coaster(), topic = RelayTopics(c.key).log
        let bus = LossyBus(world.relay.connect())
        let hub = RelayHub(bus: bus)
        hubs.append(hub)
        hub.start()
        var seen = 0
        bus.loses = { if $0.topic == topic { seen += 1; return [1, 3, 5].contains(seen) }; return false }
        c.far.start()
        let session = world.session(world.link(c, hub), logStall: 0.1)
        session.start()
        await until("complete") { if case .upToDate = session.syncState { return true }; return false }
        XCTAssertGreaterThan(c.sim.log.count, 100)
        XCTAssertEqual(Set(session.history.records.map(\.t)).count, session.history.records.count, "nothing twice")
        XCTAssertEqual(session.history.records.map(\.t), c.sim.log.map(\.t))
        XCTAssertGreaterThan(c.far.carriedOut.count, 1)
    }

    func testALogWhoseBeginningIsOverwritten() async throws {
        let c = world.coaster(days: 40)
        XCTAssertEqual(c.sim.log.count, CoasterProtocol.logCapacity)
        let topic = RelayTopics(c.key).log, bus = LossyBus(world.relay.connect()), hub = RelayHub(bus: bus)
        hubs.append(hub)
        hub.start()
        var seen = 0
        bus.loses = { if $0.topic == topic { seen += 1; return seen == 1 }; return false }
        c.far.start()
        let session = world.session(world.link(c, hub), logStall: 0.1)
        session.start()
        await until("complete") { if case .upToDate = session.syncState { return true }; return false }
        XCTAssertEqual(session.history.records.map(\.t), c.sim.log.map(\.t), "the lost first piece was not taken for overwritten sips")
    }

    func testALogThatWasStartedAfresh() async throws {
        let c = world.coaster(), history = HistoryStore(fileURL: nil)
        for days in [3, 40] {
            let fresh = world.coaster("Desk", seed: UInt64(days), days: days)
            let session = world.session(world.link(fresh, hub()), history: history)
            history.logPosition = LogPosition(after: NumberedLogEntry(number: 9000, entry: c.sim.log.last!))
            fresh.far.start()
            session.start()
            await until("complete, \(days) days") { if case .upToDate = session.syncState { return true }; return false }
            let known = Set(session.history.records.map(\.t))
            XCTAssertTrue(fresh.sim.log.allSatisfy { known.contains($0.t) }, "\(days) days")
            session.stop()
        }
    }

    func testTheLogIsAskedForAgainAfterASilence() async throws {
        let c = world.coaster(), link = world.link(c, hub()), session = world.session(link, logStall: 0.05)
        c.far.start()
        session.start()
        await until("connected") { session.isConnected && session.history.records.count == c.sim.log.count && !session.syncState.isBusy }
        c.far.isOnline = false
        world.sip(c)
        session.syncLog()
        await until("gave up") { if case .failed = session.syncState { return true }; return false }
        await until("and the link knows") { link.isSilent }
        XCTAssertTrue(link.isReachable, "nobody can know yet")
        c.far.isOnline = true
        await until("fetched after all") { session.history.records.count == c.sim.log.count }
        XCTAssertEqual(session.history.records.map(\.t), c.sim.log.map(\.t))
        await pause(0.2)
        XCTAssertTrue(session.isConnected)
        XCTAssertFalse(link.isSilent)
    }

    func testOnlyNewSipsAreFetched() async throws {
        let (c, _, session) = await connected()
        let before = c.far.carriedOut.filter { $0.0 == .numberedLog }.count
        world.sip(c)
        await until("fetched") { session.history.records.count == c.sim.log.count }
        let requests = c.far.carriedOut.filter { $0.0 == .numberedLog }.dropFirst(before)
        XCTAssertEqual(requests.count, 1)
        let last = try XCTUnwrap(session.history.logPosition)
        XCTAssertEqual(requests.first.map { $0.1.number(at: 0, UInt32.self) }, last.next - 2, "from the last known one on")
    }


    func testACoasterWithoutAClock() async throws {
        let c = world.coaster()
        c.far.hasTimeServer = false
        c.far.start()
        await pause(0.05)
        let link = world.link(c, hub()), session = world.session(link)
        session.start()
        await pause(0.05)
        XCTAssertEqual(link.state, .connecting, "there is no telling how old the kept state is")
        c.sim.pressButton()
        await until("live") { session.isConnected }
        XCTAssertEqual(session.isOn, false)
        XCTAssertEqual(session.status?.clockIsSet, false)
        session.send(.turnOn)
        await until("wanted states need no clock") { c.sim.mode == .atDesk }
        session.send(.findMe)
        await until("one-offs do") { c.far.refusals.contains(.clockNotSet) }

        world.date += 1
        c.sim.write(.time, TimeSync.encode(date: world.date, timeZone: .gmt)) { _ in }
        await until("the clock is set and time goes on from there") { session.status?.clockIsSet == true }
    }

    func testAPhoneWhoseClockIsWrong() async throws {
        let (c, link, _) = await connected()
        let now = { [world] in world!.date }
        for wrong in [-86_400.0, -600, 600] {
            let hub = hub()
            let other = RemoteLink(hub: hub, key: c.key, timing: World.timing, now: { now().addingTimeInterval(wrong) })
            other.start()
            await until("connected") { other.state.isConnected }
            c.sim.pressButton()
            await until("in reach by \(wrong)") { other.isReachable }
            world.date += 1
            var answers: [Error?] = []
            other.write(.presence, Data([1, 12])) { answers.append($0) }
            other.write(.timer, TimerCommand.start(seconds: 60, hue: 0, flags: []).encoded()) { answers.append($0) }
            await until("both taken by \(wrong)") { answers.count == 2 }
            XCTAssertTrue(answers.allSatisfy { $0 == nil }, "\(wrong): \(answers)")
            other.write(.presence, Data([0, 5])) { answers.append($0) }
            await until("and back") { answers.count == 3 && !c.sim.presence.enabled }
            other.stop()
        }
        XCTAssertEqual(c.far.refusals, [])
        var answer: [Error?] = []
        link.write(.presence, Data([1, 33])) { answer.append($0) }
        await until("the phone with the right clock is not locked out") { answer.count == 1 && c.sim.presence.minutes == 33 }
    }

    func testACoasterWhoseClockIsPutBack() async throws {
        let c = world.coaster()
        c.clock.ahead = 1800
        c.far.start()
        let link = world.link(c, hub()), session = world.session(link)
        session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy }
        c.sim.pressButton()
        await until("live") { session.isOn == false && link.isReachable }
        let ahead = try XCTUnwrap(world.relay.taken.last { $0.topic == RelayTopics(c.key).state })

        world.date += 5
        c.clock.ahead = 0
        c.sim.pressButton()
        await until("still listened to") { session.isOn == true }
        world.relay.take(RelayMessage(topic: ahead.topic, payload: ahead.payload))
        await until("fooled") { session.isOn == false }
        world.date += 5
        c.sim.pressButton()
        c.sim.pressButton()
        await until("and right again") { session.isOn == true }
        XCTAssertEqual(link.lastSeen, world.date)
    }


    func testWhatAnotherPhoneChangesIsSeen() async throws {
        let (c, _, mine) = await connected()
        let theirs = world.session(world.link(c, hub()))
        theirs.start()
        await until("both") { theirs.isConnected && theirs.deviceSettings != nil && !theirs.syncState.isBusy }
        theirs.edit { $0.goalSips = 21 }
        theirs.setPresence(CoasterPresence(enabled: true, minutes: 9))
        theirs.setIdentity("Shelf")
        await until("seen here") { mine.deviceSettings?.goalSips == 21 && mine.presence?.minutes == 9 && mine.identity == "Shelf" }
        mine.edit { $0.hue = 7 }
        await until("changed here") { !mine.hasUnsentChanges && theirs.deviceSettings?.hue == 7 }
        XCTAssertEqual(c.sim.cfg.goalSips, 21, "the packet holds all settings, so the other phone's change must be in it")
        XCTAssertEqual(c.sim.cfg.hue, 7)

        c.far.isOnline = false
        theirs.edit { $0.goalSips = 22 }
        await until("waits for all") { mine.deviceSettings?.goalSips == 22 }
        XCTAssertEqual(c.sim.cfg.goalSips, 21)
    }

    func testWhatAPeriodAllowsSurvivesTheWayAndAnotherDevice() async throws {
        let c = world.coaster(isNear: true), link = world.link(c, hub()), far = world.session(link), near = world.session(BestLink(bluetooth: c.far.bluetooth))
        c.far.start(); far.start(); near.start()
        await until("both there") { [far, near].allSatisfy { $0.isConnected && $0.lightPlan != nil && !$0.syncState.isBusy } }
        await pause(0.08)
        var plan = LightPlan(isOn: true, periods: [LightPeriod(startMinute: 0, look: LightLook(hue: 5)), LightPeriod(startMinute: 540, chirps: false, look: LightLook(hue: 6)),
                                                   LightPeriod(startMinute: 1320, remindersOn: false, chirps: false, vibrates: false, look: LightLook(hue: 7))])
        func everywhere(_ step: String) async {
            await until(step) { c.sim.plan == plan && far.lightPlan == plan && near.lightPlan == plan && !far.hasUnsentChanges && !near.hasUnsentChanges }
            XCTAssertEqual([c.sim.plan, far.deviceLightPlan, near.deviceLightPlan], [plan, plan, plan], step)
            world.date += 5
        }
        far.editLightPlan { $0 = plan }
        await everywhere("set from far away")
        near.editLightPlan { $0.periods[1].look.hue = 60; $0.periods[0].startMinute = 30 }
        plan.periods[1].look.hue = 60; plan.periods[0].startMinute = 30
        await everywhere("another change beside it")
        near.editLightPlan { $0.periods[0].vibrates = false }; plan.periods[0].vibrates = false
        await everywhere("a switch beside it")
        far.editLightPlan { $0.periods[1].chirps = true }; plan.periods[1].chirps = true
        await everywhere("and one from far away")

        world.goOffline(c, link)
        far.editLightPlan { $0.periods[2].chirps = true }; plan.periods[2].chirps = true
        await until("waits") { (self.world.waiting(c, .lightPlan).flatMap { try? LightPlan(data: $0.bytes) }) == plan }
        XCTAssertNotEqual(c.sim.plan, plan)
        c.far.isOnline = true
        await everywhere("fetched")
        XCTAssertEqual(c.sim.plan.encoded().enumerated().filter { $0.offset >= 8 && ($0.offset - 8) % 10 == 3 }.map(\.element), [0b101, 0b001, 0b100], "as it stands in the packet")
        XCTAssertEqual(c.far.refusals, [])
    }


    func testLiveColourIsThinnedOutAndTheLastOneArrives() async throws {
        let (c, link, _) = await connected()
        let before = c.far.carriedOut.count
        for i in 0..<100 {
            link.write(.lightNow, LightHold.preview(LightLook(effect: .steady, hue: UInt8(i))).encoded()) { XCTAssertNil($0) }
            if i % 10 == 9 { await pause(0.01) }
        }
        let last = LightHold.preview(LightLook(effect: .steady, hue: 99)).encoded()
        await until("the last") { c.far.carriedOut.last?.1 == last }
        XCTAssertLessThanOrEqual(c.far.carriedOut.count - before, 6)
        for i in 0..<5 { link.write(.lightNow, LightHold.preview(LightLook(hue: UInt8(i))).encoded()) { _ in } }
        var held: [Error?] = []
        link.write(.lightNow, LightHold.plan.encoded()) { held.append($0) }
        await until("held") { held.count == 1 }
        await pause(0.2)
        XCTAssertEqual(c.far.carriedOut.last?.1, LightHold.plan.encoded(), "no late preview after the person let go")
        XCTAssertEqual(c.far.refusals, [])
    }

    func testManyChangesOfOneKindArriveInOrder() async throws {
        let (c, link, _) = await connected()
        var answers = 0
        for minutes in 1...8 { link.write(.presence, Data([1, UInt8(minutes)])) { XCTAssertNil($0); answers += 1 } }
        await until("all") { answers == 8 }
        XCTAssertEqual(c.far.carriedOut.filter { $0.0 == .presence }.map { $0.1[1] }, Array(1...8))
    }

    func testWhatMayNotGoOverTheInternet() async throws {
        let (c, link, session) = await connected()
        let sent = world.relay.taken.count
        var errors: [Error?] = []
        for op in [ControlOpcode.calibrateEmpty, .calibrateWithBottle] { link.write(.control, op.encoded) { errors.append($0) } }
        link.write(.network, NetworkCommand.forget.encoded()) { errors.append($0) }
        link.write(.time, TimeSync.encode(unix: 1, tzOffsetMin: 0)) { errors.append($0) }
        link.write(.log, LogRequest.encode(back: 3)) { errors.append($0) }
        link.write(.status, Data(count: 22)) { errors.append($0) }
        link.write(.settings, Data(count: 23)) { errors.append($0) }
        link.write(.control, Data([99])) { errors.append($0) }
        XCTAssertEqual(errors.count, 8)
        XCTAssertTrue(errors.allSatisfy { $0 != nil })
        XCTAssertEqual(errors[0]?.localizedDescription, "Calibrating needs you at the coaster, connected by Bluetooth.")
        XCTAssertEqual(world.relay.taken.count, sent)
        session.sendNetwork(.scan)
        XCTAssertFalse(session.isScanningNetworks)
        XCTAssertEqual(c.far.refusals, [])
    }

    func testTheRelayGoesDownInTheMiddle() async throws {
        let (c, link, session) = await connected()
        var wanted: [Error?] = [], action: [Error?] = []
        world.relay.isHolding = true
        link.write(.control, ControlOpcode.turnOff.encoded) { wanted.append($0) }
        link.write(.timer, TimerCommand.start(seconds: 60, hue: 0, flags: []).encoded()) { action.append($0) }
        await pause(0.05)
        world.relay.isUp = false
        await until("both answered") { wanted.count == 1 && action.count == 1 }
        XCTAssertNil(wanted[0], "the relay has it")
        XCTAssertEqual(action[0] as? TransportError, RemoteLink.unsure)
        XCTAssertFalse(session.isConnected)
        XCTAssertEqual(session.link, .failed("The relay doesn't answer."))
        world.relay.isHolding = false
        world.relay.isUp = true
        await until("connected again and off") { session.isConnected && c.sim.mode == .away && link.pending.isEmpty }
        XCTAssertEqual(session.isOn, false)
    }

    func testAnEditMadeWhileThePhoneIsOfflineIsSentLater() async throws {
        let (c, _, session) = await connected()
        world.relay.isUp = false
        await until("noticed") { !session.isConnected }
        session.edit { $0.goalSips = 4 }
        await pause(0.05)
        XCTAssertTrue(session.hasUnsentChanges)
        world.relay.isUp = true
        await until("there") { c.sim.cfg.goalSips == 4 && !session.hasUnsentChanges }
    }

    func testTheHubSaysWhatIsWrong() async throws {
        let bus = LossyBus(world.relay.connect()), hub = RelayHub(bus: bus)
        let link = world.link(world.coaster(), hub)
        link.start()
        XCTAssertEqual(link.state, .failed("The internet connection to the coaster is switched off."))
        bus.onStatus?(.wrongPassword)
        XCTAssertEqual(hub.status, .wrongPassword)
        XCTAssertEqual(link.state, .failed("The relay doesn't accept this user name or password."))
        bus.onStatus?(.online)
        bus.onSubscriptionRefused?(link.filters.last!)
        XCTAssertEqual(link.state, .failed("The relay doesn't let this user name read the coaster's messages."))
    }
}

@MainActor
final class LossyBus: RelayBus {
    private let inner: RelayBus
    var loses: (RelayMessage) -> Bool = { _ in false }
    var isStuck = false { didSet { if !isStuck { let all = stuck; stuck = []; all.forEach { $0() } } } }
    private var stuck: [() -> Void] = []
    func lose() { stuck = []; isStuck = false }
    init(_ inner: RelayBus) { self.inner = inner }
    var isDemo: Bool { inner.isDemo }
    var status: RelayStatus { inner.status }
    var onStatus: ((RelayStatus) -> Void)? { get { inner.onStatus } set { inner.onStatus = newValue } }
    var onMessage: ((RelayMessage) -> Void)? {
        didSet { inner.onMessage = { [weak self] m in if let self, !self.loses(m) { self.onMessage?(m) } } }
    }
    var onSubscriptionRefused: ((String) -> Void)?
    func start() { inner.start() }
    func stop() { inner.stop() }
    func subscribe(_ filters: [String]) { inner.subscribe(filters) }
    func unsubscribe(_ filters: [String]) { inner.unsubscribe(filters) }
    func publish(_ message: RelayMessage, _ delivery: RelayDelivery, completion: @escaping (Error?) -> Void) -> Int {
        if isStuck { stuck.append { [inner] in inner.publish(message, delivery, completion: completion) }; return -1 }
        return inner.publish(message, delivery, completion: completion)
    }
    func cancel(_ ticket: Int) { inner.cancel(ticket) }
}

extension SyncState { var isBusy: Bool { if case .syncing = self { return true }; return false } }
extension ControlState { var isDone: Bool { if case .done = self { return true }; return false } }
