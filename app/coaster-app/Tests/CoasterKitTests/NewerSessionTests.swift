import XCTest
@testable import CoasterKit

@MainActor
final class NewerSessionTests: XCTestCase {
    let clock = Clock()

    func makeSim(seedHistory: Bool = false, name: String? = nil) -> SimulatedCoaster {
        let clock = clock
        let sim = SimulatedCoaster(live: false, seed: 42, seedHistory: seedHistory, name: name, press: CoasterPress(action: .off), timeZone: .gmt, now: { clock.date })
        sim.personActive = false
        return sim
    }
    func connect(_ transport: CoasterTransport, history: HistoryStore? = nil, pendingURL: URL? = nil, debounce: TimeInterval = 0.01,
                 lightInterval: TimeInterval = 1.0 / 12, scanLimit: TimeInterval = 20, start: Bool = true) -> CoasterSession {
        let clock = clock
        let session = CoasterSession(transport: transport, history: history ?? HistoryStore(fileURL: nil), pendingURL: pendingURL, debounce: debounce,
                                     logGrace: 0.01, pairingHintDelay: 1, calibrationPoll: 0.01, logStall: 0.03, lightInterval: lightInterval,
                                     networkScanLimit: scanLimit, now: { clock.date }, timeZone: { .gmt })
        if start { session.start() }
        return session
    }
    func make() -> (CoasterSession, SimulatedCoaster, SpyTransport) {
        let sim = makeSim(), spy = SpyTransport(sim)
        return (connect(spy), sim, spy)
    }
    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }
    func run(_ sims: SimulatedCoaster..., for seconds: TimeInterval) {
        let end = clock.date.addingTimeInterval(seconds)
        while clock.date < end { clock.date = min(end, clock.date.addingTimeInterval(0.5)); sims.forEach { $0.tick() } }
    }
    func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }
    func isFailed(_ s: SaveState) -> String? { if case .failed(let why) = s { return why } else { return nil } }
    func isSaved(_ s: SaveState) -> Bool { if case .saved = s { return true } else { return false } }


    func testConnectReadsEverythingWithoutAskingToPair() {
        let (session, _, spy) = make()
        XCTAssertTrue(session.supportsTimer && session.supportsPresence && session.supportsIdentity && session.supportsNetwork)
        XCTAssertTrue(session.supportsLightPlan && session.supportsAlarms)
        XCTAssertEqual(session.timer, .idle); XCTAssertEqual(session.presence, CoasterPresence()); XCTAssertEqual(session.identity, "Coaster")
        XCTAssertEqual(session.lightPlan, LightPlan()); XCTAssertEqual(session.alarms, []); XCTAssertNotNil(session.lightNow)
        XCTAssertEqual(session.isOn, true)
        XCTAssertTrue(spy.writes.allSatisfy { !$0.0.writeNeedsEncryption }, "an encrypted write would bring up the pairing prompt")
        XCTAssertNil(session.network, "neither may its encrypted read")
        session.send(.turnOff)
        XCTAssertNotNil(session.network, "paired now, so there is nothing to ask any more")
        XCTAssertEqual(session.isOn, false)
        XCTAssertTrue(session.problems.isEmpty)
    }

    func testAnOlderCoasterDoesWithoutAllOfIt() {
        let clock = clock
        let sim = SimulatedCoaster(model: .original, live: false, seed: 1, seedHistory: false, timeZone: .gmt, now: { clock.date })
        let spy = SpyTransport(sim), session = connect(spy)
        let before = spy.writes.count
        XCTAssertFalse(session.supportsTimer || session.supportsPresence || session.supportsNetwork || session.supportsLightPlan || session.supportsAlarms)
        var done: Bool?
        session.send(.start(seconds: 60, hue: 0, flags: [])) { done = $0 }
        XCTAssertEqual(done, false); XCTAssertEqual(session.problems[.timer], CoasterSession.needsNewerCoaster)
        session.setPresence(CoasterPresence(enabled: true)); XCTAssertNil(session.presence)
        session.setIdentity("Home"); XCTAssertNil(session.identity)
        session.setSharedDay(sipsElsewhere: 3, on: clock.date)
        session.sendNetwork(.scan) { done = $0 }; XCTAssertFalse(session.isScanningNetworks)
        session.setLight(.plan)
        session.editLightPlan { $0.isOn = true }; session.editAlarms { $0.append(CoasterAlarm(id: 0, minute: 0)) }
        pause(0.05)
        XCTAssertNil(session.lightPlan); XCTAssertNil(session.alarms); XCTAssertNil(session.coasterMs(at: clock.date))
        XCTAssertEqual(spy.writes.count, before, "nothing was sent that it would not understand")
        XCTAssertNil(session.protocolError); XCTAssertTrue(session.isConnected)
    }


    func testTimerIsConfirmedByTheCoaster() {
        let (session, sim, spy) = make()
        var heard: [CoasterTimer] = [], done: [Bool] = []
        session.onTimerChanged = { heard.append($0) }
        session.send(.start(seconds: 90, hue: 7, flags: [.buzz])) { done.append($0) }
        XCTAssertEqual(spy.writes.last?.0, .timer)
        XCTAssertEqual(spy.writes.last?.1, TimerCommand.start(seconds: 90, hue: 7, flags: [.buzz]).encoded())
        XCTAssertEqual(session.timer?.phase, .running); XCTAssertEqual(session.timerReceivedAt, clock.date)
        run(sim, for: 32)
        XCTAssertEqual(session.timerRemaining(at: clock.date)!, 58, accuracy: 0.01)
        XCTAssertEqual(session.timerRemaining(at: clock.date.addingTimeInterval(500)), 0)
        XCTAssertEqual(heard.map(\.phase), [.running], "the state that comes every five seconds is no change")
        session.send(.pause) { done.append($0) }
        run(sim, for: 20)
        XCTAssertEqual(session.timerRemaining(at: clock.date)!, 58, accuracy: 0.01)
        session.send(.resume) { done.append($0) }
        session.send(.add(seconds: 30)) { done.append($0) }
        XCTAssertEqual(session.timer?.total, 120)
        run(sim, for: 88)
        XCTAssertEqual(session.timer?.phase, .ringing); XCTAssertEqual(session.timerRemaining(at: clock.date), 0)
        session.send(.stop) { done.append($0) }
        XCTAssertNil(session.timerRemaining(at: clock.date))
        XCTAssertEqual(done, Array(repeating: true, count: 5))
        XCTAssertEqual(heard.map(\.phase), [.running, .paused, .running, .running, .ringing, .idle])
    }

    func testStopWhileAnAlarmRingsAndATimerCounts() {
        let (session, sim, _) = make()
        var done: [Bool] = []
        session.send(.start(seconds: 1500, hue: 3, flags: []))
        session.editAlarms { $0 = [CoasterAlarm(id: 9, minute: 721)] }; session.flushLight(); run(sim, for: 62)
        XCTAssertEqual(session.lightNow?.source, .alarmRinging)
        session.send(.stop) { done.append($0) }
        XCTAssertFalse(sim.isRinging); XCTAssertEqual(session.timer?.phase, .running); XCTAssertEqual(session.timerRemaining(at: clock.date)!, 1438, accuracy: 0.6)
        XCTAssertEqual(done, [true], "that is what was asked for"); XCTAssertNil(session.problems[.timer])
        run(sim, for: 1)
        session.send(.stop) { done.append($0) }
        XCTAssertEqual(session.timer, .idle); XCTAssertEqual(done, [true, true])
    }

    func testSkippingAReminder() {
        let (session, sim, spy) = make()
        func state() -> ControlState? { session.controlStates[.skipReminder] }
        session.send(.testReminder); run(sim, for: 5)
        XCTAssertEqual(session.nextReminder(at: clock.date), .remindingNow)
        session.send(.skipReminder)
        XCTAssertEqual(state(), .done(clock.date)); XCTAssertFalse(sim.reminding); XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3600))
        XCTAssertEqual(spy.writes.last?.1, Data([9]))
        run(sim, for: 60); session.send(.skipReminder)
        XCTAssertEqual(state(), .done(clock.date), "somebody was quicker: none is on"); XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3540))
        session.send(.testReminder); run(sim, for: 1); sim.ignoredWrites = [.control]
        session.send(.skipReminder)
        XCTAssertEqual(state(), .failed(CoasterSession.noEffect)); XCTAssertEqual(session.nextReminder(at: clock.date), .remindingNow)
        sim.inRange = false; session.send(.skipReminder)
        XCTAssertEqual(state(), .failed(CoasterSession.describe(TransportError.notConnected)))
    }

    func testADrinkElsewhere() {
        let (session, sim, spy) = make()
        func state() -> ControlState? { session.controlStates[.hadDrink] }
        run(sim, for: 600)
        XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3000))
        session.send(.hadDrink)
        XCTAssertEqual(spy.writes.last?.0, .control); XCTAssertEqual(spy.writes.last?.1, Data([11]))
        XCTAssertEqual(state(), .done(clock.date)); XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3600))
        run(sim, for: 60); session.send(.testReminder); run(sim, for: 5); XCTAssertEqual(session.nextReminder(at: clock.date), .remindingNow)
        session.send(.hadDrink)
        XCTAssertEqual(state(), .done(clock.date)); XCTAssertFalse(sim.reminding); XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3600))
        sim.takeSip(holdingFor: 4); run(sim, for: 5); session.send(.hadDrink); XCTAssertEqual(state(), .done(clock.date)); session.send(.hadDrink); XCTAssertEqual(state(), .done(clock.date))
        pause(0.1)
        XCTAssertEqual(session.status?.drinksToday, 1, "only the real one"); XCTAssertEqual(sim.log.count, 1); XCTAssertEqual(session.history.counted.count, 1)
        XCTAssertTrue(session.problems.isEmpty)
    }

    func testADrinkElsewhereOfWhichNothingComes() {
        let (session, sim, _) = make()
        func state() -> ControlState? { session.controlStates[.hadDrink] }
        session.send(.turnOff); session.send(.hadDrink)
        XCTAssertEqual(state(), .sent(clock.date)); XCTAssertEqual(session.nextReminder(at: clock.date), .pausedAway)
        run(sim, for: 60); session.send(.hadDrink); XCTAssertEqual(state(), .sent(clock.date)); XCTAssertEqual(sim.mode, .away)
        session.send(.turnOn); session.setLight(.lamp(nil)); run(sim, for: 60)
        XCTAssertTrue(session.isLamp); session.send(.hadDrink); XCTAssertEqual(state(), .sent(clock.date)); XCTAssertTrue(sim.press.isLampOn)
        pause(0.1); session.setLight(.plan); run(sim, for: 600)
        sim.ignoredWrites = [.control]
        let left = session.nextReminder(at: clock.date)
        XCTAssertFalse(session.isLamp); XCTAssertEqual(left, .inSeconds(3000))
        session.send(.hadDrink); XCTAssertEqual(state(), .sent(clock.date)); XCTAssertEqual(session.nextReminder(at: clock.date), left)
        sim.ignoredWrites = []; session.send(.testReminder); run(sim, for: 5); sim.ignoredWrites = [.control]
        session.send(.hadDrink); XCTAssertEqual(state(), .sent(clock.date)); XCTAssertEqual(session.nextReminder(at: clock.date), .remindingNow)
        XCTAssertTrue(session.problems.isEmpty)
        sim.inRange = false; session.send(.hadDrink)
        XCTAssertEqual(state(), .failed(CoasterSession.describe(TransportError.notConnected)))
        let clock = clock, old = SimulatedCoaster(model: .original, live: false, seed: 1, seedHistory: false, timeZone: .gmt, now: { clock.date })
        old.personActive = false
        let its = connect(old); run(old, for: 60)
        let since = its.status?.sinceDrinkS
        its.send(.hadDrink)
        XCTAssertEqual(its.controlStates[.hadDrink], .sent(clock.date)); XCTAssertEqual(its.status?.sinceDrinkS, since); XCTAssertNil(its.protocolError)
    }

    func testADrinkElsewhereThatTakesItsTime() {
        for isOld in [false, true] {
            let (session, sim, _) = make()
            run(sim, for: 5); sim.encryptedWriteDelay = 0.03; if isOld { sim.ignoredWrites = [.control] }
            session.send(.hadDrink); XCTAssertEqual(session.controlStates[.hadDrink], .running)
            run(sim, for: 40); pause(0.1)
            if isOld { XCTAssertEqual(session.controlStates[.hadDrink], .sent(clock.date)) } else { XCTAssertEqual(session.controlStates[.hadDrink], .done(clock.date)) }
        }
    }

    func testTimerFailuresAreSaid() {
        let (session, sim, spy) = make()
        var done: [Bool] = []
        func start(_ seconds: Int = 60) { session.send(.start(seconds: seconds, hue: 0, flags: [])) { done.append($0) } }
        let before = spy.writes.count
        start(0); start(90_000)
        XCTAssertEqual(spy.writes.count, before, "never sent")
        XCTAssertNotNil(session.problems[.timer])
        sim.ignoredWrites = [.timer]
        start()
        XCTAssertEqual(session.problems[.timer], CoasterSession.noEffect, "acknowledged is not done")
        XCTAssertEqual(session.timer, .idle)
        sim.ignoredWrites = []
        sim.encryptedWriteError = .pairingFailed
        start()
        XCTAssertEqual(session.problems[.timer], TransportError.pairingFailed.errorDescription)
        sim.encryptedWriteError = nil
        session.send(.pause) { done.append($0) }
        start()
        XCTAssertNil(session.problems[.timer], "cleared by the next one that works")
        XCTAssertEqual(done, [false, false, false, false, false, true])
        sim.inRange = false
        start()
        XCTAssertEqual(done.last, false)
        XCTAssertEqual(session.timer?.phase, .running, "out of range it is still known to run")
        XCTAssertEqual(session.timerRemaining(at: clock.date.addingTimeInterval(20))!, 40, accuracy: 0.01)
    }

    func testTimerWriteThatIsCutOffAnswersOnce() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy)
        sim.encryptedWriteDelay = 0.03
        var done: [Bool] = []
        session.send(.start(seconds: 60, hue: 0, flags: [])) { done.append($0) }
        sim.inRange = false; sim.inRange = true
        pause(0.08)
        XCTAssertEqual(done, [false], "nobody can say that it arrived")
        XCTAssertEqual(session.timer?.phase, .running, "but what the coaster says is shown")
    }

    func testReconnectShowsATimerThatWasStartedMeanwhile() {
        let (session, sim, _) = make()
        var heard: [TimerPhase] = []
        session.onTimerChanged = { heard.append($0.phase) }
        session.send(.start(seconds: 60, hue: 0, flags: []))
        sim.inRange = false
        run(sim, for: 70)
        XCTAssertEqual(session.timerRemaining(at: clock.date), 0)
        sim.pressButton()
        sim.inRange = true
        XCTAssertEqual(session.timer, .idle); XCTAssertEqual(heard, [.running, .idle])
    }

    func testHeldRemindersAreNotAnnounced() {
        let (session, sim, _) = make()
        XCTAssertNotNil(session.nextReminder(at: clock.date))
        session.send(.start(seconds: 600, hue: 0, flags: [.holdReminders]))
        XCTAssertNil(session.nextReminder(at: clock.date))
        session.send(.stop)
        XCTAssertNotNil(session.nextReminder(at: clock.date))
        session.editLightPlan { $0.isOn = true; $0.periods[0].remindersOn = false }
        session.flushLight(); run(sim, for: 3)
        XCTAssertNil(session.nextReminder(at: clock.date), "a period without reminders")
    }


    func testPresenceIsShownAtOnceAndTakenBackIfRefused() {
        let (session, sim, _) = make()
        session.setPresence(CoasterPresence(enabled: true, minutes: 90))
        XCTAssertEqual(session.presence, CoasterPresence(enabled: true, minutes: 60)); XCTAssertEqual(sim.presence, session.presence)
        sim.ignoredWrites = [.presence]
        session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        XCTAssertEqual(session.presence, CoasterPresence(enabled: true, minutes: 60)); XCTAssertEqual(session.problems[.presence], CoasterSession.notKept)
        sim.ignoredWrites = []; sim.inRange = false
        session.setPresence(CoasterPresence(enabled: false, minutes: 5))
        XCTAssertEqual(session.presence?.enabled, true)
        XCTAssertNotNil(session.problems[.presence])
    }

    func testNaming() {
        let (session, sim, spy) = make()
        session.setIdentity("  Kitchen ")
        XCTAssertEqual(session.identity, "Kitchen"); XCTAssertEqual(sim.identity, "Kitchen")
        XCTAssertEqual(session.name, "Kitchen")
        let before = spy.writes.count
        session.setIdentity("  ")
        XCTAssertEqual(spy.writes.count, before); XCTAssertEqual(session.identity, "Kitchen"); XCTAssertNotNil(session.problems[.identity])
        sim.encryptedWriteError = .pairingFailed
        session.setIdentity("Office")
        XCTAssertEqual(session.identity, "Kitchen")
        sim.encryptedWriteError = nil
        session.setIdentity("Office")
        XCTAssertEqual(session.identity, "Office"); XCTAssertNil(session.problems[.identity])
    }

    func testQuickChangesEndWithTheLastOne() {
        let (session, sim, _) = make()
        sim.encryptedWriteDelay = 0.02
        session.setIdentity("One"); session.setIdentity("Two"); session.setIdentity("Three")
        XCTAssertEqual(session.identity, "Three")
        pause(0.1)
        XCTAssertEqual(session.identity, "Three"); XCTAssertEqual(sim.identity, "Three"); XCTAssertNil(session.problems[.identity])
    }

    func testSharedDay() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy, start: false)
        session.setSharedDay(sipsElsewhere: 4, on: clock.date)
        XCTAssertFalse(spy.writes.contains { $0.0 == .sharedDay })
        session.start()
        XCTAssertEqual(sim.sipsElsewhere, 4, "sent once there is a connection"); XCTAssertEqual(session.sipsElsewhereToday, 4)
        let count = { spy.writes.filter { $0.0 == .sharedDay }.count }
        let n = count()
        session.setSharedDay(sipsElsewhere: 4, on: clock.date)
        XCTAssertEqual(count(), n, "the coaster has that already")
        session.setSharedDay(sipsElsewhere: 70_000, on: clock.date)
        XCTAssertEqual(sim.sipsElsewhere, 65_535)
        session.setSharedDay(sipsElsewhere: 5, on: clock.date)
        sim.powerCycle(breaksLink: true)
        XCTAssertEqual(sim.sipsElsewhere, 5, "told again")
        sim.inRange = false
        clock.date += 86_400
        sim.inRange = true
        XCTAssertEqual(sim.sipsElsewhere, 0); XCTAssertEqual(session.sipsElsewhereToday, 0, "yesterday's number is not sent again")
        XCTAssertEqual(session.status?.drinksToday, 0)
    }


    func testWifiFromScanToOnline() {
        let (session, sim, _) = make()
        session.sendNetwork(.scan)
        XCTAssertTrue(session.isScanningNetworks)
        run(sim, for: 3)
        XCTAssertFalse(session.isScanningNetworks)
        XCTAssertEqual(session.networksFound.first?.ssid, "Home Wi-Fi"); XCTAssertEqual(session.networksFound.count, 5)
        var done: Bool?
        session.sendNetwork(.joinWiFi(ssid: "Home Wi-Fi", password: "wrongpass")) { done = $0 }
        XCTAssertEqual(done, true); XCTAssertEqual(session.network?.waitingForButton, true)
        sim.pressButton()
        XCTAssertEqual(session.network?.phase, .joiningWiFi); XCTAssertEqual(session.network?.waitingForButton, false)
        run(sim, for: 5)
        XCTAssertEqual(session.network?.phase, .wrongPassword)
        session.sendNetwork(.joinWiFi(ssid: "Home Wi-Fi", password: "right enough")); sim.pressButton()
        session.sendNetwork(.setRelay(RelayAddress(host: "relay.example.org"), key: Data(repeating: 1, count: 32)))
        run(sim, for: 5)
        XCTAssertEqual(session.network?.phase, .online)
        XCTAssertEqual(session.isOn, true, "the taps did nothing else")
        sim.removeNetworksAround()
        session.sendNetwork(.scan)
        XCTAssertEqual(session.networksFound.count, 5, "the old list stays until there is a new one")
        run(sim, for: 3)
        XCTAssertTrue(session.networksFound.isEmpty); XCTAssertFalse(session.isScanningNetworks)
    }

    func testWifiFailures() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy, scanLimit: 0.03)
        var done: [Bool] = []
        let before = spy.writes.count
        session.sendNetwork(.joinWiFi(ssid: "Home Wi-Fi", password: "short77")) { done.append($0) }
        XCTAssertEqual(spy.writes.count, before)
        XCTAssertFalse(session.problems[.network]!.contains("short77"), "no password in a message")
        session.sendNetwork(.setRelay(RelayAddress(host: "not a host"), key: Data(count: 32))) { done.append($0) }
        sim.encryptedWriteError = .pairingFailed
        session.sendNetwork(.scan) { done.append($0) }
        XCTAssertFalse(session.isScanningNetworks); XCTAssertEqual(session.problems[.network], TransportError.pairingFailed.errorDescription)
        XCTAssertEqual(done, [false, false, false])
        sim.encryptedWriteError = nil
        session.sendNetwork(.scan)
        XCTAssertNil(session.problems[.network])
        pause(0.08)
        XCTAssertFalse(session.isScanningNetworks, "it does not search for ever")
        sim.inRange = false
        session.sendNetwork(.scan) { done.append($0) }
        XCTAssertEqual(done.last, false); XCTAssertFalse(session.isScanningNetworks)
    }


    func testEditsOfThePlanAreSentOnceAndConfirmed() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy, debounce: 0.03)
        for level in 1...20 { session.editLightPlan { $0.isOn = true; $0.periods[0].look.level = UInt8(level * 5) } }
        XCTAssertEqual(session.lightPlanSave, .pending); XCTAssertEqual(session.lightPlan?.periods[0].look.level, 100)
        XCTAssertEqual(sim.plan, LightPlan()); XCTAssertTrue(session.hasUnsentChanges)
        pause(0.08)
        XCTAssertEqual(spy.writes.filter { $0.0 == .lightPlan }.count, 1)
        XCTAssertTrue(isSaved(session.lightPlanSave)); XCTAssertEqual(sim.plan, session.lightPlan); XCTAssertEqual(session.deviceLightPlan, sim.plan)
        XCTAssertFalse(session.hasUnsentChanges)
    }

    func testARefusedPlanIsNotCalledSaved() {
        let (session, sim, _) = make()
        sim.ignoredWrites = [.lightPlan]
        session.editLightPlan { $0.isOn = true }; session.flushLight()
        XCTAssertEqual(isFailed(session.lightPlanSave), CoasterSession.notKept)
        XCTAssertEqual(session.lightPlan?.isOn, true, "the edit stays"); XCTAssertEqual(session.deviceLightPlan?.isOn, false)
        XCTAssertTrue(session.hasUnsentChanges)
        sim.ignoredWrites = []; session.flushLight()
        XCTAssertTrue(isSaved(session.lightPlanSave))
        sim.encryptedWriteError = .pairingFailed
        session.editAlarms { $0.append(CoasterAlarm(id: 1, minute: 400)) }; session.flushLight()
        XCTAssertEqual(isFailed(session.alarmsSave), TransportError.pairingFailed.errorDescription)
    }

    func testEditsWaitForTheCoasterAlsoThroughARestartOfTheApp() {
        let url = tempURL("unsent.json"), sim = makeSim()
        let first = connect(sim, pendingURL: url)
        sim.inRange = false
        first.editLightPlan { $0.isOn = true; $0.periods[0].look = LightLook(hue: 33) }
        first.editAlarms { $0.append(CoasterAlarm(id: 4, minute: 415)) }
        first.edit { $0.hue = 201 }
        first.flushLight()
        XCTAssertEqual(isFailed(first.lightPlanSave), CoasterSession.notSentYet); XCTAssertEqual(isFailed(first.alarmsSave), CoasterSession.notSentYet)
        first.stop()
        sim.inRange = true
        let second = connect(sim, pendingURL: url, start: false)
        XCTAssertEqual(second.lightPlan?.periods[0].look.hue, 33, "shown before there is a connection")
        XCTAssertTrue(second.hasUnsentChanges)
        second.start()
        XCTAssertEqual(sim.plan.periods[0].look.hue, 33); XCTAssertEqual(sim.alarms.map(\.id), [4]); XCTAssertEqual(sim.cfg.hue, 201)
        XCTAssertTrue(isSaved(second.lightPlanSave)); XCTAssertFalse(second.hasUnsentChanges)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "nothing is waiting any more")
    }

    func testAnEditDuringAWriteIsSentAfterIt() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy)
        sim.encryptedWriteDelay = 0.03
        session.editLightPlan { $0.isOn = true }; session.flushLight()
        session.editLightPlan { $0.alert.pattern = .ripple }; session.flushLight()
        XCTAssertFalse(isSaved(session.lightPlanSave))
        XCTAssertEqual(spy.writes.filter { $0.0 == .lightPlan }.count, 1, "one at a time")
        pause(0.15)
        XCTAssertEqual(spy.writes.filter { $0.0 == .lightPlan }.count, 2)
        XCTAssertEqual(sim.plan.alert.pattern, .ripple); XCTAssertTrue(isSaved(session.lightPlanSave))
    }

    func testAConnectionThatBreaksDuringAWriteKeepsTheEdit() {
        let (session, sim, _) = make()
        sim.encryptedWriteDelay = 0.02
        session.editLightPlan { $0.isOn = true }; session.flushLight()
        sim.inRange = false
        XCTAssertEqual(isFailed(session.lightPlanSave), CoasterSession.notSentYet)
        pause(0.05)
        XCTAssertEqual(isFailed(session.lightPlanSave), CoasterSession.notSentYet, "the late answer changes nothing")
        sim.encryptedWriteDelay = 0; sim.inRange = true
        XCTAssertTrue(sim.plan.isOn); XCTAssertTrue(isSaved(session.lightPlanSave))
    }

    func testAOneOffAlarmThatRangStaysOffInAnEditMadeMeanwhile() {
        let sim = makeSim(), session = connect(sim, debounce: 60)
        session.editAlarms { $0 = [CoasterAlarm(id: 1, once: true, minute: 721), CoasterAlarm(id: 2, minute: 800)] }; session.flushLight()
        session.editAlarms { $0[1].hue = 99 }
        run(sim, for: 61)
        XCTAssertTrue(sim.isRinging)
        XCTAssertEqual(session.alarms?.map(\.isOn), [false, true]); XCTAssertEqual(session.alarms?[1].hue, 99)
        session.flushLight()
        XCTAssertEqual(sim.alarms.map(\.isOn), [false, true]); XCTAssertEqual(sim.alarms[1].hue, 99)
        session.editAlarms { $0[0].isOn = true }; session.flushLight()
        XCTAssertEqual(sim.alarms[0].isOn, true, "switched on again on purpose")
        sim.encryptedWriteDelay = 0.03
        session.editAlarms { $0[0].isOn = false }; session.flushLight()
        session.editAlarms { $0[0].isOn = true }; pause(0.15)
        XCTAssertEqual(session.alarms?[0].isOn, true); XCTAssertEqual(sim.alarms[0].isOn, true)
    }

    func testTheCoastersOwnChangeShowsWithoutAnEdit() {
        let (session, sim, _) = make()
        sim.write(.lightPlan, LightPlan(isOn: true, periods: [LightPeriod(startMinute: 5)]).encoded()) { _ in }
        XCTAssertEqual(session.lightPlan?.periods[0].startMinute, 5); XCTAssertEqual(session.lightPlanSave, .idle)
    }


    func testNextEventAndTheCoastersClock() {
        let (session, sim, _) = make()
        let booted = clock.date
        run(sim, for: 40)
        XCTAssertEqual(session.coasterMs(at: clock.date)!, clock.date.timeIntervalSince(booted) * 1000, accuracy: 1)
        XCTAssertEqual(session.coasterMs(at: clock.date.addingTimeInterval(1.5))!, 41_500, accuracy: 1)
        let e = session.nextEvent(at: clock.date)
        XCTAssertEqual(e?.kind, .drinkReminder); XCTAssertEqual(e?.hue, 140)
        XCTAssertEqual(e!.date.timeIntervalSince(clock.date), 3560, accuracy: 0.6); XCTAssertEqual(e!.date.timeIntervalSince(e!.start), 3600, accuracy: 0.01)
        session.editAlarms { $0 = [CoasterAlarm(id: 9, minute: 725, hue: 60)] }; session.flushLight(); run(sim, for: 1)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .alarm)
        XCTAssertEqual(session.nextEvent(at: clock.date)!.date.timeIntervalSince1970, booted.timeIntervalSince1970 + 300, accuracy: 0.01)
        session.send(.start(seconds: 20, hue: 3, flags: [])); run(sim, for: 1)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .timer); XCTAssertEqual(session.nextEvent(at: clock.date)?.hue, 3)
        session.send(.turnOff); run(sim, for: 1)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .timer, "away, only the timer still comes")
        session.send(.stop); run(sim, for: 1)
        XCTAssertNil(session.nextEvent(at: clock.date))
    }

    func testNextEventOfAnOlderCoaster() {
        let clock = clock
        let sim = SimulatedCoaster(model: .original, live: false, seed: 1, seedHistory: false, timeZone: .gmt, now: { clock.date }), session = connect(sim)
        let e = session.nextEvent(at: clock.date)
        XCTAssertEqual(e?.kind, .drinkReminder)
        XCTAssertEqual(e!.date.timeIntervalSince(clock.date), 3600, accuracy: 2)
    }

    func testAFingerOnASliderSendsAboutTwelveASecondAndTheLastValue() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy)
        let done = expectation(description: "drag")
        var n = 0
        let start = ProcessInfo.processInfo.systemUptime
        let drag = MainSchedule.every(0.005) {
            guard n < 200 else { return }
            n += 1
            session.setLight(.preview(LightLook(hue: UInt8(n % 256), level: 50)))
            if n == 200 { done.fulfill() }
        }
        wait(for: [done], timeout: 10)
        drag.invalidate()
        let took = ProcessInfo.processInfo.systemUptime - start
        pause(0.15)
        let sent = spy.writes.filter { $0.0 == .lightNow }
        XCTAssertLessThanOrEqual(Double(sent.count), took * 12 + 2)
        XCTAssertGreaterThan(Double(sent.count), took * 12 * 0.5, "and still moves with the finger")
        XCTAssertEqual(sent.last?.1, LightHold.preview(LightLook(hue: 200, level: 50)).encoded(), "the last one always gets through")
    }

    func testSlowWritesAreNeverPiledUp() {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy, lightInterval: 0.001)
        sim.encryptedWriteDelay = 0.03
        for hue in 0..<100 { session.setLight(.preview(LightLook(hue: UInt8(hue)))) }
        XCTAssertEqual(spy.writes.filter { $0.0 == .lightNow }.count, 1, "one at a time")
        pause(0.12)
        let sent = spy.writes.filter { $0.0 == .lightNow }.map(\.1)
        XCTAssertEqual(sent, [LightHold.preview(LightLook(hue: 0)).encoded(), LightHold.preview(LightLook(hue: 99)).encoded()])
    }

    func testALookThatIsMeantToStayIsNotSkippedByPreviews() {
        let sim = makeSim(), session = connect(sim, lightInterval: 0.01)
        sim.encryptedWriteDelay = 0.01
        let lamp = LightLook(hue: 30, level: 70)
        session.setLight(.preview(LightLook(hue: 1)))
        session.setLight(.always(lamp))
        session.setLight(.preview(LightLook(hue: 2)))
        pause(0.12)
        run(sim, for: 12)
        XCTAssertEqual(session.lightNow?.look, lamp)
        session.setLight(.preview(LightLook(hue: 1))); session.setLight(.preview(LightLook(hue: 2))); session.setLight(.plan)
        pause(0.12); run(sim, for: 2)
        XCTAssertEqual(session.lightNow?.source, .gauge)
    }

    func testLightWithoutAConnection() {
        let (session, sim, spy) = make()
        session.setLight(.plan)
        sim.inRange = false
        session.setLight(.always(LightLook()))
        XCTAssertNotNil(session.problems[.lightNow])
        sim.inRange = true
        pause(0.1)
        XCTAssertEqual(spy.writes.filter { $0.0 == .lightNow }.count, 1, "nothing old is sent when it comes back")
    }

    func testGarbageFromOneCharacteristicHarmsNothingElse() {
        let (session, sim, _) = make()
        sim.onEvent?(.notify(.lightPlan, Data([9, 9])))
        sim.onEvent?(.notify(.timer, Data([1])))
        sim.onEvent?(.notify(.lightNow, Data(count: 41)))
        XCTAssertNotNil(session.problems[.lightPlan]); XCTAssertNotNil(session.problems[.timer]); XCTAssertNotNil(session.problems[.lightNow])
        XCTAssertNil(session.protocolError); XCTAssertEqual(session.lightPlan, LightPlan()); XCTAssertTrue(session.isConnected)
        run(sim, for: 6)
        XCTAssertNil(session.problems[.lightNow], "forgotten with the next good one")
    }


    func testTwoCoastersShareNothing() throws {
        let folder = tempURL("x").deletingLastPathComponent()
        let office = makeSim(seedHistory: true, name: "Office"), home = makeSim(name: "Home")
        func session(_ sim: SimulatedCoaster) -> CoasterSession {
            let clock = clock
            return CoasterSession(transport: sim, history: HistoryStore(fileURL: folder.appendingPathComponent("history-\(sim.id).json")),
                                  pendingKey: "pending-\(sim.id)", now: { clock.date }, timeZone: { .gmt })
        }
        let a = session(office), b = session(home)
        a.start(); b.start()
        XCTAssertGreaterThan(a.history.records.count, 20); XCTAssertEqual(b.history.records.count, 0)
        office.inRange = false; home.inRange = false
        a.editLightPlan { $0.isOn = true }; a.edit { $0.hue = 5 }
        b.editAlarms { $0.append(CoasterAlarm(id: 1, minute: 60)) }
        a.stop(); b.stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: CoasterSession.pendingFile("pending-\(office.id)", beside: a.history).path))
        let a2 = session(office), b2 = session(home)
        XCTAssertEqual(a2.lightPlan?.isOn, true); XCTAssertNil(a2.alarms); XCTAssertNil(b2.lightPlan); XCTAssertEqual(b2.alarms?.count, 1)
        XCTAssertEqual(b2.history.records.count, 0)
        office.inRange = true; home.inRange = true
        a2.start(); b2.start()
        XCTAssertTrue(office.plan.isOn); XCTAssertEqual(office.cfg.hue, 5); XCTAssertTrue(office.alarms.isEmpty)
        XCTAssertFalse(home.plan.isOn); XCTAssertEqual(home.cfg.hue, 140); XCTAssertEqual(home.alarms.count, 1)
        XCTAssertEqual(CoasterSession.pendingFile("a/../b", beside: a.history).deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
    }


    func testClockTakesTheSmallestDelay() {
        var c = CoasterClock()
        let boot = Date(timeIntervalSince1970: 1_797_940_000)
        XCTAssertNil(c.ms(at: boot))
        var rng = SplitMix64(seed: 3)
        for i in 1...60 { c.hear(UInt32(i * 5000), at: boot.addingTimeInterval(Double(i) * 5 + Double.random(in: 0.02...0.4, using: &rng))) }
        let at = boot.addingTimeInterval(300.5), error = 300_500 - c.ms(at: at)!
        XCTAssertGreaterThan(error, 15); XCTAssertLessThan(error, 90, "close to the quickest packet, not to the average")
        for i in 1...720 { c.hear(UInt32(300_000 + i * 5000), at: boot.addingTimeInterval(300 + Double(i) * 5.0005 + 0.02)) }
        XCTAssertEqual(c.ms(at: boot.addingTimeInterval(300 + 720 * 5.0005 + 0.02))!, 3_900_000, accuracy: 5)
    }

    func testClockAcrossTheWrapAndARestart() {
        var c = CoasterClock()
        let start = Date(timeIntervalSince1970: 1_797_940_000), nearEnd = UInt32.max - 2999
        c.hear(nearEnd, at: start)
        c.hear(2000, at: start.addingTimeInterval(5))
        XCTAssertEqual(c.ms(at: start.addingTimeInterval(5.5))!, 2500, accuracy: 2)
        XCTAssertEqual(c.date(of: nearEnd, near: start.addingTimeInterval(5))!.timeIntervalSince(start), 0, accuracy: 0.01)
        c.hear(1_002_000, at: start.addingTimeInterval(1005))
        c.hear(800, at: start.addingTimeInterval(1010))
        XCTAssertEqual(c.ms(at: start.addingTimeInterval(1011))!, 1800, accuracy: 1)
        c.hear(2_000_000, at: start.addingTimeInterval(1015))
        XCTAssertEqual(c.ms(at: start.addingTimeInterval(1015))!, 2_000_000, accuracy: 1)
        c.hear(2_005_000, at: start.addingTimeInterval(1032))
        XCTAssertEqual(c.ms(at: start.addingTimeInterval(1032))!, 2_017_000, accuracy: 20)
    }
}
