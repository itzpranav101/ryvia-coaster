import XCTest
@testable import CoasterKit

@MainActor
final class SpyTransport: CoasterTransport {
    let inner: CoasterTransport
    var writes: [(CoasterCharacteristic, Data)] = []
    var failWrites: Set<CoasterCharacteristic> = []
    var onEvent: ((TransportEvent) -> Void)? {
        get { inner.onEvent }
        set { inner.onEvent = newValue }
    }
    var displayName: String { inner.displayName }
    var isDemo: Bool { inner.isDemo }
    init(_ inner: CoasterTransport) { self.inner = inner }
    func supports(_ c: CoasterCharacteristic) -> Bool { inner.supports(c) }
    func start() { inner.start() }
    func stop() { inner.stop() }
    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { inner.read(c, completion: completion) }
    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        writes.append((c, data))
        if failWrites.contains(c) { return completion(TransportError.pairingFailed) }
        inner.write(c, data, completion: completion)
    }
    var logRequests: [Int] { writes.filter { $0.0 == .log }.map { Int(ByteReader($0.1).u16(0)) } }
}

@MainActor
final class Clock { var date = Date(timeIntervalSince1970: 1_797_940_800) }

@MainActor
final class SessionTests: XCTestCase {
    func makeSim(_ clock: Clock, seedHistory: Bool = true) -> SimulatedCoaster {
        let sim = SimulatedCoaster(model: .original, stateURL: nil, live: false, seed: 42, seedHistory: seedHistory, now: { clock.date })
        sim.personActive = false
        return sim
    }

    func makeSession(on sim: SimulatedCoaster, _ clock: Clock, history: HistoryStore? = nil,
                     pendingURL: URL? = nil) -> (CoasterSession, SpyTransport) {
        let spy = SpyTransport(sim)
        let session = CoasterSession(transport: spy, history: history ?? HistoryStore(fileURL: nil),
                                     pendingURL: pendingURL, debounce: 0.01, logGrace: 0.01,
                                     reminderRestartGrace: 0.2, pairingHintDelay: 0.03,
                                     now: { clock.date }, timeZone: { TimeZone(secondsFromGMT: 3600)! })
        return (session, spy)
    }

    func makeSession(seedHistory: Bool = true) -> (CoasterSession, SimulatedCoaster, SpyTransport, Clock) {
        let clock = Clock()
        let sim = makeSim(clock, seedHistory: seedHistory)
        let (session, spy) = makeSession(on: sim, clock)
        return (session, sim, spy, clock)
    }

    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    func sip(_ sim: SimulatedCoaster, _ clock: Clock, holding seconds: TimeInterval = 4) {
        sim.takeSip(holdingFor: seconds)
        clock.date += seconds
        sim.tick()
    }

    func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }


    func testConnectSyncsTimeFirstThenReadsSettingsAndDownloadsLog() {
        let (session, sim, spy, clock) = makeSession()
        session.start()
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(spy.writes.first?.0, .time)
        XCTAssertEqual(spy.writes.first?.1, TimeSync.encode(unix: UInt32(clock.date.timeIntervalSince1970), tzOffsetMin: 60))
        XCTAssertNotNil(session.timeSyncedAt)
        XCTAssertNil(session.timeSyncError)
        XCTAssertEqual(session.status?.clockIsSet, true)
        XCTAssertEqual(session.deviceSettings?.intervalMin, 60)
        XCTAssertEqual(session.draft, session.deviceSettings)
        XCTAssertEqual(spy.writes.last?.0, .log)
        XCTAssertEqual(spy.logRequests, [sim.log.count])
        XCTAssertGreaterThan(sim.log.count, 20)
        XCTAssertEqual(session.history.records.count, Set(sim.log).count)
        XCTAssertEqual(session.history.lastLogCount, sim.log.count)
        if case .upToDate = session.syncState {} else { XCTFail("log sync did not finish: \(session.syncState)") }
    }

    func testSecondConnectAsksOnlyForWhatIsNew() {
        let (session, sim, spy, _) = makeSession()
        session.start()
        let before = spy.logRequests.count
        sim.tick()
        XCTAssertEqual(spy.logRequests.count, before)
    }


    func testTimeSyncIsOnlyReportedWhenTheCoastersClockMoved() {
        let (session, sim, _, _) = makeSession()
        sim.ignoredWrites = [.time]
        session.start()
        XCTAssertNil(session.timeSyncedAt)
        XCTAssertNotNil(session.timeSyncError)
        XCTAssertEqual(session.status?.clockIsSet, false)
        sim.ignoredWrites = []
        session.syncTime()
        XCTAssertNotNil(session.timeSyncedAt)
        XCTAssertNil(session.timeSyncError)
    }

    func testIgnoredControlWritesAreReportedAsNotDone() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        sip(sim, clock)
        let drinks = session.status!.drinksToday
        let counted = session.history.counted.count
        sim.ignoredWrites = [.control]
        session.send(.testReminder)
        XCTAssertEqual(session.controlStates[.testReminder], .failed(CoasterSession.noEffect))
        XCTAssertEqual(session.status?.reminding, false)
        session.send(.undoLast)
        XCTAssertEqual(session.controlStates[.undoLast], .failed(CoasterSession.noEffect))
        XCTAssertEqual(session.status?.drinksToday, drinks)
        XCTAssertEqual(session.history.counted.count, counted, "no sip is struck from history unless the coaster's count went down")
    }

    func testUndoWithNothingToUndoIsRefusedWithoutAWrite() {
        let (session, sim, spy, _) = makeSession(seedHistory: false)
        session.start()
        sim.tick()
        XCTAssertEqual(session.status?.drinksToday, 0)
        XCTAssertFalse(session.canUndoLastSip)
        session.send(.undoLast)
        guard case .failed = session.controlStates[.undoLast] else { return XCTFail() }
        XCTAssertTrue(spy.writes.filter { $0.0 == .control }.isEmpty)
    }

    func testFindMeCanOnlyBeReportedAsSent() {
        let (session, sim, _, _) = makeSession()
        var beeps = 0
        sim.onEffect = { if $0 == .findMe(loudness: 100) { beeps += 1 } }
        session.start()
        session.send(.findMe)
        XCTAssertEqual(beeps, 1)
        guard case .sent = session.controlStates[.findMe] else { return XCTFail("\(String(describing: session.controlStates[.findMe]))") }
    }


    func testSipIsCountedLoggedAndDownloaded() {
        let (session, sim, spy, clock) = makeSession()
        session.start()
        let drinks = session.status!.drinksToday
        let records = session.history.records.count
        sim.takeSip(holdingFor: 7)
        XCTAssertEqual(session.status?.bottle, .on, "like the firmware, nothing is sent at the moment of the lift")
        clock.date += 5
        sim.tick()
        XCTAssertEqual(session.status?.bottle, .lifted)
        XCTAssertEqual(session.nextReminder(at: clock.date), .pausedBottleLifted)
        clock.date += 2
        sim.tick()
        XCTAssertEqual(sim.bottle, .on)
        XCTAssertEqual(session.status?.bottle, .on, "the firmware's sip status still says lifted; the app corrects it")
        XCTAssertEqual(session.status?.drinksToday, drinks + 1)
        XCTAssertEqual(session.status?.sinceDrinkS, 0)
        XCTAssertEqual(spy.logRequests.last, 1, "only the one new entry is requested")
        XCTAssertEqual(session.history.records.count, records + 1)
        XCTAssertEqual(session.history.records.last?.liftMs, 7000)
        XCTAssertEqual(session.lastSipDate, clock.date)
    }

    func testTooShortLiftIsNotASip() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        session.edit { $0.minLiftMs = 8000 }
        session.flushSettings()
        let drinks = session.status!.drinksToday
        sip(sim, clock, holding: 5)
        clock.date += 5; sim.tick()
        XCTAssertEqual(session.status?.bottle, .on)
        XCTAssertEqual(session.status?.drinksToday, drinks)
    }

    func testReminderClockIsNotTheLastSip() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        sip(sim, clock)
        let sipAt = clock.date
        clock.date += 1800
        sim.pressButton()
        clock.date += 1800
        sim.pressButton()
        XCTAssertEqual(session.reminderClockSeconds(at: clock.date), 0)
        XCTAssertEqual(session.lastSipDate, sipAt)
    }


    func testSettingsRoundTripThroughTheByteCodec() {
        let (session, sim, spy, _) = makeSession()
        session.start()
        session.edit {
            $0.intervalMin = 45; $0.goalSips = 12; $0.hue = 200
            $0.escalate = [.glow, .vibrate]; $0.quietStart = 21; $0.quietEnd = 8
            $0.minLiftMs = 3000; $0.maxLiftMs = 600_000
        }
        XCTAssertEqual(session.saveState, .pending)
        session.flushSettings()
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        let sent = spy.writes.last { $0.0 == .settings }!.1
        XCTAssertEqual(sent.count, 24)
        XCTAssertEqual(sim.cfg.intervalMin, 45)
        XCTAssertEqual(sim.cfg.goalSips, 12)
        XCTAssertEqual(sim.cfg.hue, 200)
        XCTAssertEqual(sim.cfg.escalate, [.glow, .vibrate])
        XCTAssertEqual(sim.cfg.quietStart, 21)
        XCTAssertEqual(sim.cfg.quietEnd, 8)
        XCTAssertEqual(sim.cfg.minLiftMs, 3000)
        XCTAssertEqual(sim.cfg.maxLiftMs, 600_000)
        XCTAssertEqual(sim.cfg.tzOffsetMin, 60, "the Mac's timezone rides along")
        XCTAssertTrue(sim.cfg.isCalibrated, "calibration is carried through untouched")
        XCTAssertEqual(session.status?.goal, 12)
        XCTAssertEqual(session.deviceSettings, sim.cfg)
    }

    func testDebouncedEditsBecomeOneWrite() {
        let (session, _, spy, _) = makeSession()
        session.start()
        for v in stride(from: 30, through: 90, by: 5) { session.edit { $0.intervalMin = UInt16(v) } }
        pause(0.2)
        XCTAssertEqual(spy.writes.filter { $0.0 == .settings }.count, 1)
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
    }

    func testFailedSaveIsVisibleAndRetryable() {
        let (session, sim, spy, _) = makeSession()
        session.start()
        spy.failWrites = [.settings]
        session.edit { $0.intervalMin = 30 }
        session.flushSettings()
        guard case .failed = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(sim.cfg.intervalMin, 60)
        XCTAssertEqual(session.draft?.intervalMin, 30, "the edit is kept for the retry")
        spy.failWrites = []
        session.retrySave()
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(sim.cfg.intervalMin, 30)
    }

    func testEditInsideTheDebounceIsSentWhenTheSessionStops() {
        let (session, sim, _, _) = makeSession()
        session.start()
        session.edit { $0.intervalMin = 15 }
        session.stop()
        XCTAssertEqual(sim.cfg.intervalMin, 15)
        XCTAssertFalse(session.hasUnsentChanges)
    }

    func testUnsentEditsSurviveAQuitAndGoOutOnTheNextConnect() {
        let clock = Clock()
        let sim = makeSim(clock)
        let url = tempURL("pending.json")
        let (first, spy) = makeSession(on: sim, clock, pendingURL: url)
        first.start()
        spy.failWrites = [.settings]
        first.edit { $0.intervalMin = 15; $0.hue = 7 }
        first.stop()
        XCTAssertEqual(sim.cfg.intervalMin, 60)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let (second, _) = makeSession(on: sim, clock, pendingURL: url)
        XCTAssertEqual(second.draft?.intervalMin, 15, "shown again before the coaster is even connected")
        XCTAssertTrue(second.hasUnsentChanges)
        XCTAssertEqual(second.saveState, .failed(CoasterSession.notSentYet))
        second.start()
        XCTAssertEqual(sim.cfg.intervalMin, 15)
        XCTAssertEqual(sim.cfg.hue, 7)
        XCTAssertTrue(sim.cfg.isCalibrated, "the calibration comes from the coaster, not from the stored draft")
        guard case .saved = second.saveState else { return XCTFail("\(second.saveState)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testPairingRefusedIsReportedOnTheSave() {
        let (session, sim, _, _) = makeSession()
        session.start()
        sim.encryptedWriteError = .pairingFailed
        session.edit { $0.intervalMin = 30 }
        session.flushSettings()
        XCTAssertEqual(session.saveState, .failed(TransportError.pairingFailed.errorDescription!))
        XCTAssertFalse(TransportError.pairingFailed.errorDescription!.contains("3 seconds"),
                       "the firmware's button hold does not gate pairing, so the app must not suggest it")
        session.send(.findMe)
        XCTAssertEqual(session.controlStates[.findMe], .failed(TransportError.pairingFailed.errorDescription!))
    }

    func testSlowEncryptedWriteShowsThePairingHintThenClearsIt() {
        let (session, sim, _, _) = makeSession()
        session.start()
        sim.encryptedWriteDelay = 0.15
        session.edit { $0.intervalMin = 30 }
        session.flushSettings()
        XCTAssertFalse(session.waitingForPairing)
        pause(0.08)
        XCTAssertTrue(session.waitingForPairing)
        XCTAssertEqual(session.saveState, .saving)
        pause(0.2)
        XCTAssertFalse(session.waitingForPairing)
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(sim.cfg.intervalMin, 30)
    }


    func testTestReminderAndNotificationHook() {
        let (session, sim, spy, clock) = makeSession()
        var fired = 0, ended = 0
        session.onReminderStarted = { _ in fired += 1 }
        session.onReminderEnded = { ended += 1 }
        session.start()
        XCTAssertTrue(session.canRemindNow)
        session.send(.testReminder)
        XCTAssertEqual(spy.writes.last { $0.0 == .control }?.1, Data([5]))
        XCTAssertEqual(session.status?.reminding, true)
        guard case .done = session.controlStates[.testReminder] else { return XCTFail() }
        XCTAssertEqual(fired, 1)
        XCTAssertFalse(session.canRemindNow, "already reminding")
        XCTAssertEqual(session.nextReminder(at: clock.date), .remindingNow)
        sim.pressButton()
        XCTAssertEqual(session.status?.reminding, false)
        XCTAssertEqual(ended, 1)
    }

    func testScheduledReminderFiresAfterInterval() {
        let (session, sim, _, clock) = makeSession()
        var fired = 0
        session.onReminderStarted = { _ in fired += 1 }
        session.start()
        session.edit { $0.intervalMin = 5 }
        session.flushSettings()
        XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(300))
        for _ in 0..<61 { clock.date += 5; sim.tick() }
        XCTAssertEqual(fired, 1)
        XCTAssertEqual(session.status?.reminding, true)
    }

    func testReminderThatGivesUpStartsAgainAndIsStillOneBanner() {
        let (session, sim, _, clock) = makeSession()
        var fired = 0, ended = 0, sawGap = false
        var effects: [SimulatedCoaster.Effect] = []
        sim.onEffect = { effects.append($0) }
        session.onReminderStarted = { _ in fired += 1 }
        session.onReminderEnded = { ended += 1 }
        session.start()
        session.edit { $0.intervalMin = 5; $0.quietStart = 0; $0.quietEnd = 0 }
        session.flushSettings()
        for _ in 0..<(61 + 365) {
            clock.date += 5; sim.tick()
            if fired == 1 && session.status?.reminding == false { sawGap = true }
        }
        XCTAssertTrue(sawGap, "the reminder did give up for a moment")
        XCTAssertEqual(session.status?.reminding, true, "and started again at once")
        XCTAssertEqual(fired, 1, "no second banner")
        XCTAssertEqual(ended, 0)
        XCTAssertEqual(effects.filter { $0 == .chirp(loudness: 100) }.count, 1)
        XCTAssertEqual(effects.filter { $0 == .chirpAgain(loudness: 100) }.count, 5)
        XCTAssertEqual(effects.filter { $0 == .vibrate(force: 100) }.count, 1)
        sip(sim, clock)
        XCTAssertEqual(session.status?.reminding, false)
        XCTAssertEqual(ended, 1)
    }

    func testReminderAlreadyRunningOnConnectGetsItsBanner() {
        let clock = Clock()
        let sim = makeSim(clock)
        let (first, _) = makeSession(on: sim, clock)
        first.start()
        first.send(.testReminder)
        first.stop()
        let (second, _) = makeSession(on: sim, clock)
        var fired = 0
        second.onReminderStarted = { _ in fired += 1 }
        second.start()
        XCTAssertEqual(second.status?.reminding, true)
        XCTAssertEqual(fired, 1)
    }

    func testAwayModePausesReminders() {
        let (session, sim, spy, clock) = makeSession()
        var fired = 0
        session.onReminderStarted = { _ in fired += 1 }
        session.start()
        sim.pressButton()
        XCTAssertEqual(session.status?.mode, .away)
        XCTAssertEqual(session.nextReminder(at: clock.date), .pausedAway)
        XCTAssertFalse(session.canRemindNow)
        session.send(.testReminder)
        guard case .failed = session.controlStates[.testReminder] else { return XCTFail("must not claim success while away") }
        XCTAssertTrue(spy.writes.filter { $0.0 == .control }.isEmpty)
        clock.date += 5; sim.tick()
        XCTAssertEqual(session.status?.reminding, false)
        XCTAssertEqual(fired, 0)
    }


    func testCalibrationSurvivesALaterSettingsWrite() {
        let (session, sim, spy, clock) = makeSession()
        session.start()
        sim.takeSip(holdingFor: 30)
        session.send(.calibrateEmpty)
        guard case .done = session.controlStates[.calibrateEmpty] else { return XCTFail("\(String(describing: session.controlStates))") }
        clock.date += 30; sim.tick()
        XCTAssertTrue(sim.bottlePresent)
        session.send(.calibrateWithBottle)
        XCTAssertEqual(spy.writes.filter { $0.0 == .control }.map { $0.1 }, [Data([2]), Data([1])])
        guard case .done = session.controlStates[.calibrateWithBottle] else { return XCTFail("\(String(describing: session.controlStates))") }
        XCTAssertLessThan(sim.cfg.psEmpty, 400)
        XCTAssertGreaterThan(sim.cfg.psBottle, 2600)
        let calibrated = sim.cfg
        XCTAssertTrue(calibrated.isCalibrated)
        session.edit { $0.intervalMin = 90 }
        session.flushSettings()
        XCTAssertEqual(sim.cfg.intervalMin, 90)
        XCTAssertEqual(sim.cfg.psEmpty, calibrated.psEmpty)
        XCTAssertEqual(sim.cfg.psBottle, calibrated.psBottle)
        XCTAssertEqual(session.status?.calibrated, true)
    }

    func testCalibratingWithTheBottleMissingIsCaught() {
        let (session, sim, _, _) = makeSession()
        session.start()
        sim.takeSip(holdingFor: 60)
        session.send(.calibrateEmpty)
        session.send(.calibrateWithBottle)
        guard case .failed(let message) = session.controlStates[.calibrateWithBottle] else {
            return XCTFail("\(String(describing: session.controlStates[.calibrateWithBottle]))")
        }
        XCTAssertTrue(message.contains("reads the same"))
        XCTAssertFalse(sim.cfg.isCalibrated)
        XCTAssertEqual(session.status?.calibrated, false)
    }

    func testButtonRecalibrationIsNotSilentlyUndoneByASettingsChange() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        sim.holdButtonTenSeconds()
        let onDevice = sim.cfg.psEmpty
        XCTAssertGreaterThan(onDevice, 2600)
        clock.date += 5; sim.tick()
        XCTAssertEqual(session.status?.calibrated, false)
        XCTAssertTrue(session.calibrationOutOfStep, "the settings characteristic still shows the old calibration")
        session.edit { $0.intervalMin = 90 }
        session.flushSettings()
        XCTAssertEqual(session.saveState, .failed(CoasterSession.calibrationChanged))
        XCTAssertEqual(sim.cfg.psEmpty, onDevice, "nothing was written over the coaster's calibration")
        XCTAssertEqual(sim.cfg.intervalMin, 60)
        XCTAssertTrue(session.hasUnsentChanges)
        sim.takeSip(holdingFor: 600)
        session.send(.calibrateEmpty)
        guard case .done = session.controlStates[.calibrateEmpty] else { return XCTFail() }
        XCTAssertFalse(session.calibrationOutOfStep)
        XCTAssertEqual(sim.cfg.intervalMin, 90)
        XCTAssertTrue(sim.cfg.isCalibrated)
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
    }

    func testUndoLastSip() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        sip(sim, clock)
        let drinks = session.status!.drinksToday
        let counted = session.history.counted.count
        session.send(.undoLast)
        guard case .done = session.controlStates[.undoLast] else { return XCTFail() }
        XCTAssertEqual(session.status?.drinksToday, drinks - 1)
        XCTAssertEqual(session.history.counted.count, counted - 1)
        XCTAssertEqual(sim.log.count, session.history.records.count, "the coaster keeps the entry; so does the file")
    }

    func testGoalReachedCelebrates() {
        let (session, sim, _, clock) = makeSession(seedHistory: false)
        var reached = 0
        session.onGoalReached = { _ in reached += 1 }
        session.start()
        sim.tick()
        session.edit { $0.goalSips = 2 }
        session.flushSettings()
        for _ in 0..<2 { sip(sim, clock); clock.date += 1 }
        XCTAssertEqual(reached, 1)
        XCTAssertTrue(session.isCelebrating(at: clock.date))
        XCTAssertFalse(session.isCelebrating(at: clock.date + 10))
    }

    func testDisconnectClearsLiveState() {
        let (session, _, _, _) = makeSession()
        session.start()
        XCTAssertNotNil(session.status)
        session.stop()
        XCTAssertNil(session.status)
        XCTAssertFalse(session.isConnected)
        XCTAssertFalse(session.canRemindNow)
        session.send(.findMe)
        guard case .failed = session.controlStates[.findMe] else { return XCTFail() }
        session.start()
        XCTAssertTrue(session.isConnected)
        XCTAssertNotNil(session.status)
    }

    func testOneShortStatusDoesNotLeaveAnErrorUp() {
        let (session, sim, _, clock) = makeSession()
        session.start()
        sim.onEvent?(.notify(.status, Data(count: 20)))
        XCTAssertNotNil(session.protocolError)
        clock.date += 5; sim.tick()
        XCTAssertNil(session.protocolError)
    }


    func testLogRingCapsAt256AndStillSyncs() {
        let (session, sim, spy, clock) = makeSession()
        session.start()
        session.edit { $0.minLiftMs = 1000 }
        session.flushSettings()
        let before = session.history.records.count
        let drinksBefore = Int(session.status!.drinksToday)
        for _ in 0..<300 { sip(sim, clock, holding: 2); clock.date += 1; sim.tick() }
        XCTAssertEqual(sim.log.count, 256)
        XCTAssertEqual(session.status?.logCount, 256)
        let drinks = Int(session.status!.drinksToday) - drinksBefore
        XCTAssertEqual(drinks, 300)
        XCTAssertEqual(session.history.records.count - before, drinks)
        XCTAssertEqual(spy.logRequests.last, 1)
    }

    func fullRing() -> (SimulatedCoaster, HistoryStore, Clock) {
        let clock = Clock()
        let sim = makeSim(clock)
        let history = HistoryStore(fileURL: nil)
        let (session, _) = makeSession(on: sim, clock, history: history)
        session.start()
        session.edit { $0.minLiftMs = 1000 }
        session.flushSettings()
        for _ in 0..<260 { sip(sim, clock, holding: 2); clock.date += 1; sim.tick() }
        XCTAssertEqual(sim.log.count, 256)
        XCTAssertEqual(history.lastLogCount, 256)
        session.stop()
        return (sim, history, clock)
    }

    func testFullRingReconnectStartsWithASmallDownload() {
        let (sim, history, clock) = fullRing()
        let stored = history.records.count
        let (session, spy) = makeSession(on: sim, clock, history: history)
        session.start()
        XCTAssertEqual(spy.logRequests, [32], "nothing new: the short burst reaches entries the app already has")
        XCTAssertEqual(history.records.count, stored)
        if case .upToDate = session.syncState {} else { XCTFail("\(session.syncState)") }
    }

    func testFullRingReconnectGrowsTheDownloadUntilItReachesKnownSips() {
        let (sim, history, clock) = fullRing()
        let stored = history.records.count
        for _ in 0..<100 { sip(sim, clock, holding: 2); clock.date += 1; sim.tick() }
        let (session, spy) = makeSession(on: sim, clock, history: history)
        session.start()
        XCTAssertEqual(spy.logRequests, [32, 128])
        XCTAssertEqual(history.records.count, stored + 100)
        if case .upToDate = session.syncState {} else { XCTFail("\(session.syncState)") }
    }

    func testStalledDownloadIsRetriedOnceThenReportedWithoutPromises() {
        let (session, sim, spy, _) = makeSession()
        sim.logStreamLimit = 10
        session.start()
        let all = sim.log.count
        pause(0.3)
        XCTAssertEqual(spy.logRequests, [all, all, 32], "once more, then the newest few on their own")
        guard case .failed(let message) = session.syncState else { return XCTFail("\(session.syncState)") }
        XCTAssertTrue(message.contains("can't resume"), message)
        XCTAssertFalse(message.contains("next sync"))
        XCTAssertEqual(session.history.lastLogCount, 0, "not recorded as downloaded")
        XCTAssertGreaterThan(session.history.records.count, 0, "what did arrive is kept")
        pause(0.1)
        XCTAssertEqual(spy.logRequests.count, 3, "and it does not keep hammering")
    }

    func testStalledLongDownloadFallsBackToTheNewestSips() {
        let (session, sim, spy, _) = makeSession()
        sim.logStreamLimit = 40
        session.start()
        let all = sim.log.count
        XCTAssertGreaterThan(all, 80)
        pause(0.3)
        XCTAssertEqual(spy.logRequests, [all, all, 32])
        guard case .failed(let message) = session.syncState else { return XCTFail("\(session.syncState)") }
        XCTAssertTrue(message.contains("newest 32"), message)
        XCTAssertEqual(session.history.records.count, Set(sim.log.prefix(40) + sim.log.suffix(32)).count)
        XCTAssertEqual(session.history.records.last?.t, sim.log.last?.t)
    }

    func testIgnoredLogRequestIsReported() {
        let (session, sim, _, _) = makeSession()
        sim.ignoredWrites = [.log]
        session.start()
        pause(0.3)
        guard case .failed(let message) = session.syncState else { return XCTFail("\(session.syncState)") }
        XCTAssertTrue(message.contains("sent none"), message)
    }

    func testSipsLoggedBeforeTheClockWasSetAreDatedFromTheUptime() {
        let clock = Clock()
        let sim = makeSim(clock, seedHistory: false)
        clock.date += 60
        sip(sim, clock)
        let firstAt = clock.date
        clock.date += 600
        sip(sim, clock)
        let secondAt = clock.date
        XCTAssertEqual(sim.log.map(\.t), [64, 668], "logged on the uptime clock")
        clock.date += 300
        sim.tick()
        let (session, _) = makeSession(on: sim, clock)
        session.start()
        XCTAssertEqual(session.history.records.map(\.date), [firstAt, secondAt])
        XCTAssertEqual(session.history.undatedSkipped, 0)
        session.syncLog(everything: true)
        XCTAssertEqual(session.history.records.count, 2)
        XCTAssertEqual(session.history.undatedSkipped, 0)
    }

    func testUndatedSipsFromAnEarlierPowerUpStaySkippedAndAreCountedOnce() {
        let clock = Clock()
        let sim = makeSim(clock, seedHistory: false)
        clock.date += 500
        sip(sim, clock)
        sim.powerCycle()
        clock.date += 60
        sip(sim, clock)
        let at = clock.date
        clock.date += 20; sim.tick()
        XCTAssertEqual(sim.log.map(\.t), [504, 64])
        let (session, _) = makeSession(on: sim, clock)
        session.start()
        XCTAssertEqual(session.history.records.map(\.date), [at])
        XCTAssertEqual(session.history.undatedSkipped, 1)
        session.syncLog(everything: true)
        session.syncLog(everything: true)
        XCTAssertEqual(session.history.undatedSkipped, 1, "the same entry is not counted again on every download")
    }
}

@MainActor
final class SimulatedCoasterTests: XCTestCase {
    func testWrongSizeSettingsWriteIsStoredButNotApplied() {
        let sim = SimulatedCoaster(model: .original, stateURL: nil, live: false, seed: 1, seedHistory: false)
        sim.start()
        let before = sim.cfg
        var acknowledged = false
        sim.write(.settings, Data(repeating: 7, count: 10)) { error in acknowledged = error == nil }
        XCTAssertTrue(acknowledged, "the write itself succeeds")
        XCTAssertEqual(sim.cfg, before, "the firmware only copies a write of exactly 24 bytes")
        var read = Data()
        sim.read(.settings) { if case .success(let d) = $0 { read = d } }
        XCTAssertEqual(read, Data(repeating: 7, count: 10), "but the Bluetooth stack keeps the written bytes as the value")
    }

    func testSettingsValueGoesStaleAfterCalibrationAndIsFreshAfterPowerCycle() {
        let sim = SimulatedCoaster(model: .original, stateURL: nil, live: false, seed: 1, seedHistory: false)
        sim.start()
        sim.holdButtonTenSeconds()
        var read = Data()
        sim.read(.settings) { if case .success(let d) = $0 { read = d } }
        XCTAssertNotEqual(read, sim.cfg.encoded())
        sim.powerCycle()
        sim.read(.settings) { if case .success(let d) = $0 { read = d } }
        XCTAssertEqual(read, sim.cfg.encoded())
    }
}

final class LogRequestTests: XCTestCase {
    func testEntriesNeeded() {
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 0, lastSyncedCount: 0, onConnect: true, newDrinks: 0), 0)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 40, lastSyncedCount: 0, onConnect: true, newDrinks: 0), 40)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 40, lastSyncedCount: 37, onConnect: true, newDrinks: 0), 3)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 40, lastSyncedCount: 40, onConnect: true, newDrinks: 0), 0)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 5, lastSyncedCount: 40, onConnect: true, newDrinks: 0), 5, "erased coaster")
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 256, lastSyncedCount: 256, onConnect: true, newDrinks: 0), 32, "full ring: count says nothing, start small")
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 256, lastSyncedCount: 0, onConnect: true, newDrinks: 0), 256, "nothing downloaded yet: all of it")
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 256, lastSyncedCount: 256, onConnect: false, newDrinks: 2), 2)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 256, lastSyncedCount: 255, onConnect: false, newDrinks: 1), 1)
        XCTAssertEqual(LogRequest.entriesNeeded(deviceCount: 256, lastSyncedCount: 256, onConnect: false, newDrinks: 0), 0)
    }
}

@MainActor
final class HistoryTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()
    let noon = Date(timeIntervalSince1970: 1_797_940_800)

    func record(daysAgo: Int, hour: Int, second: Int = 0) -> LogEntry {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: noon))!
        return LogEntry(t: UInt32(day.timeIntervalSince1970) + UInt32(hour * 3600 + second), liftMs: 3000)
    }

    func testMergeDropsDuplicatesAndUndated() {
        let store = HistoryStore(fileURL: nil)
        let a = record(daysAgo: 0, hour: 9), b = record(daysAgo: 0, hour: 10)
        XCTAssertEqual(store.merge([a, b]), 2)
        XCTAssertEqual(store.merge([b, a, LogEntry(t: 42, liftMs: 3000)]), 0)
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.undatedSkipped, 1)
        store.merge([LogEntry(t: 42, liftMs: 3000), LogEntry(t: 42, liftMs: 3000)])
        XCTAssertEqual(store.undatedSkipped, 1, "the same undated entry is counted once however often it is downloaded")
    }

    func testUnreadableFileIsSetAsideNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json")
        let damaged = Data("{ \"version\": 1, \"records\": [ {\"t\": 17".utf8)
        try damaged.write(to: url)
        let store = HistoryStore(fileURL: url)
        XCTAssertNotNil(store.loadProblem)
        XCTAssertTrue(store.records.isEmpty)
        store.merge([record(daysAgo: 0, hour: 9)])
        store.save()
        let kept = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains(".bad-") }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: kept[0]), damaged, "the unreadable file is still there, byte for byte")
        XCTAssertEqual(HistoryStore(fileURL: url).records.count, 1)
    }

    func testFileFromANewerVersionIsSetAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("history.json")
        try Data("{\"version\":99,\"lastLogCount\":3,\"records\":[]}".utf8).write(to: url)
        let store = HistoryStore(fileURL: url)
        XCTAssertNotNil(store.loadProblem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testStatsOnlyDependOnRecentRecords() {
        let store = HistoryStore(fileURL: nil)
        var entries: [LogEntry] = []
        for d in 0..<400 { for s in 0..<4 { entries.append(record(daysAgo: d, hour: 10, second: s)) } }
        store.merge(entries)
        XCTAssertEqual(HistoryStats.streak(store.counted, goal: 4, now: noon, calendar: calendar), 400)
        XCTAssertEqual(HistoryStats.perDay(store.counted, days: 14, now: noon, calendar: calendar).map(\.count), Array(repeating: 4, count: 14))
        XCTAssertEqual(HistoryStats.perHour(store.counted, days: 14, now: noon, calendar: calendar)[10].count, 56)
        XCTAssertEqual(HistoryStats.countToday(store.counted, now: noon, calendar: calendar), 4)
    }

    func testPerDayPerHourAndStreak() {
        let store = HistoryStore(fileURL: nil)
        var entries: [LogEntry] = []
        for s in 0..<3 { entries.append(record(daysAgo: 0, hour: 9, second: s)) }
        for d in 1...4 { for s in 0..<5 { entries.append(record(daysAgo: d, hour: 14, second: s)) } }
        for s in 0..<2 { entries.append(record(daysAgo: 5, hour: 8, second: s)) }
        store.merge(entries)
        let days = HistoryStats.perDay(store.records, days: 14, now: noon, calendar: calendar)
        XCTAssertEqual(days.count, 14)
        XCTAssertEqual(days.last?.count, 3)
        XCTAssertEqual(days[12].count, 5)
        XCTAssertEqual(days[8].count, 2)
        XCTAssertEqual(days[0].count, 0)
        let hours = HistoryStats.perHour(store.records, days: 14, now: noon, calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours[14].count, 20)
        XCTAssertEqual(hours[9].count, 3)
        XCTAssertEqual(HistoryStats.streak(store.records, goal: 5, now: noon, calendar: calendar), 4)
        XCTAssertEqual(HistoryStats.streak(store.records, goal: 3, now: noon, calendar: calendar), 5)
        XCTAssertEqual(HistoryStats.streak(store.records, goal: 6, now: noon, calendar: calendar), 0)
        XCTAssertEqual(HistoryStats.countToday(store.records, now: noon, calendar: calendar), 3)
    }

    func testSavesAndLoadsJSON() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = HistoryStore(fileURL: url)
        store.merge([record(daysAgo: 1, hour: 9), record(daysAgo: 0, hour: 9)])
        store.lastLogCount = 2
        XCTAssertTrue(store.markLastUndone(now: noon, calendar: calendar))
        store.save()
        XCTAssertNil(store.lastSaveError)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual((json?["records"] as? [Any])?.count, 2)
        let again = HistoryStore(fileURL: url)
        XCTAssertEqual(again.records, store.records)
        XCTAssertEqual(again.lastLogCount, 2)
        XCTAssertEqual(again.counted.count, 1)
    }
}
