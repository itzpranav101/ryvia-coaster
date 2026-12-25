import XCTest
@testable import CoasterKit

@MainActor
final class CurrentModelTests: XCTestCase {
    var clock = Clock()

    func makeSim(seedHistory: Bool = true, model: SimulatedCoaster.Model = .current) -> SimulatedCoaster {
        let clock = clock
        let sim = SimulatedCoaster(model: model, stateURL: nil, live: false, seed: 42, seedHistory: seedHistory, press: CoasterPress(action: .off), now: { clock.date })
        sim.personActive = false
        return sim
    }

    func connect(_ sim: SimulatedCoaster, history: HistoryStore? = nil, start: Bool = true) -> (CoasterSession, SpyTransport) {
        let clock = clock, spy = SpyTransport(sim)
        let session = CoasterSession(transport: spy, history: history ?? HistoryStore(fileURL: nil),
                                     debounce: 0.01, logGrace: 0.01, pairingHintDelay: 1, calibrationPoll: 0.01, logStall: 0.03,
                                     now: { clock.date }, timeZone: { TimeZone(secondsFromGMT: 3600)! })
        if start { session.start() }
        return (session, spy)
    }

    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }

    func pass(_ sim: SimulatedCoaster, _ seconds: TimeInterval) { clock.date += seconds; sim.tick() }

    func sip(_ sim: SimulatedCoaster) { sim.takeSip(holdingFor: 4); pass(sim, 4) }

    func testOldCoasterWorksWithoutTheNumberedLog() {
        let sim = makeSim(model: .original), (session, spy) = connect(sim)
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(session.isCurrentModel, false)
        XCTAssertNil(session.protocolError)
        XCTAssertEqual(session.history.records.count, Set(sim.log).count, "history comes through the old log")
        let used = Set(spy.writes.map(\.0))
        XCTAssertEqual(used, [.time, .log])
        XCTAssertNil(session.history.logPosition)
    }


    func testCalibrationIsDoneOnlyWhenTheCoasterHasFinished() {
        let sim = makeSim(), (session, _) = connect(sim)
        let before = sim.cfg
        session.send(.calibrateWithBottle)
        pause(0.06)
        XCTAssertEqual(session.controlStates[.calibrateWithBottle], .running, "acknowledged, but still measuring")
        XCTAssertEqual(sim.cfg, before)
        session.edit { $0.intervalMin = 90 }
        session.flushSettings()
        XCTAssertEqual(sim.cfg.intervalMin, 60)
        pass(sim, 1.5)
        pause(0.06)
        guard case .done = session.controlStates[.calibrateWithBottle] else {
            return XCTFail("\(String(describing: session.controlStates))")
        }
        XCTAssertEqual(session.deviceSettings?.psBottle, sim.cfg.psBottle)
        XCTAssertEqual(sim.cfg.intervalMin, 90)
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
    }

    func testFailedCalibrationIsReported() {
        let sim = makeSim(), (session, _) = connect(sim)
        sim.takeSip(holdingFor: 600)
        let before = sim.cfg
        session.send(.calibrateWithBottle)
        pass(sim, 1.5)
        pause(0.8)
        guard case .failed = session.controlStates[.calibrateWithBottle] else {
            return XCTFail("\(String(describing: session.controlStates))")
        }
        XCTAssertEqual(sim.cfg.psBottle, before.psBottle)
        XCTAssertTrue(sim.cfg.isCalibrated, "the old calibration stays in use")
        XCTAssertEqual(session.deviceSettings?.psBottle, before.psBottle, "and in the app")
        session.edit { $0.goalSips = 9 }
        session.flushSettings()
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(sim.cfg.psBottle, before.psBottle)
    }

    func testButtonCalibrationReachesTheAppAndSurvivesASettingsWrite() {
        let sim = makeSim(), (session, _) = connect(sim)
        sim.takeSip(holdingFor: 10)
        sim.holdButtonTenSeconds()
        pass(sim, 2); pass(sim, 9); pass(sim, 2); pass(sim, 1)
        XCTAssertTrue(sim.cfg.isCalibrated)
        XCTAssertEqual(session.deviceSettings?.psEmpty, sim.cfg.psEmpty)
        XCTAssertEqual(session.deviceSettings?.psBottle, sim.cfg.psBottle)
        XCTAssertFalse(session.calibrationOutOfStep)
        let own = sim.cfg
        session.edit { $0.goalSips = 9 }
        session.flushSettings()
        guard case .saved = session.saveState else { return XCTFail("\(session.saveState)") }
        XCTAssertEqual(sim.cfg.goalSips, 9)
        XCTAssertEqual(sim.cfg.psEmpty, own.psEmpty); XCTAssertEqual(sim.cfg.psBottle, own.psBottle)
    }


    func testDismissedReminderWaitsOneInterval() {
        let sim = makeSim(), (session, _) = connect(sim)
        for _ in 0..<61 { pass(sim, 60) }
        XCTAssertEqual(session.status?.reminding, true)
        sim.pressButton()
        XCTAssertEqual(session.status?.reminding, false)
        XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(3600))
        pass(sim, 5)
        XCTAssertEqual(session.status?.reminding, false)
    }


    func requests(_ spy: SpyTransport) -> [UInt32] {
        spy.writes.filter { $0.0 == .numberedLog }.map { ByteReader($0.1).u32(0) }
    }

    func testNumberedLogFetchesAllThenOnlyWhatIsNew() {
        let sim = makeSim(), history = HistoryStore(fileURL: nil)
        let (session, spy) = connect(sim, history: history)
        let all = UInt32(sim.log.count)
        XCTAssertEqual(requests(spy), [0])
        XCTAssertTrue(spy.logRequests.isEmpty, "the old log request is not used")
        XCTAssertEqual(history.records.count, Set(sim.log).count)
        XCTAssertEqual(history.logPosition?.next, all)
        sip(sim)
        XCTAssertEqual(requests(spy), [0, all - 1], "from the last known drink on")
        XCTAssertEqual(history.records.last?.date, clock.date)
        XCTAssertEqual(history.logPosition?.next, all + 1)
        session.stop()
        let count = history.records.count
        let (second, spy2) = connect(sim, history: history)
        XCTAssertEqual(requests(spy2), [all])
        XCTAssertEqual(history.records.count, count)
        guard case .upToDate = second.syncState else { return XCTFail("\(second.syncState)") }
    }

    func testStoppedDownloadCarriesOnWhereItStopped() {
        let sim = makeSim()
        sim.logStreamLimit = 40
        let (session, spy) = connect(sim)
        let all = sim.log.count
        XCTAssertGreaterThan(all, 80)
        pause(0.5)
        XCTAssertEqual(requests(spy), stride(from: 0, through: all, by: 40).map { UInt32($0) })
        XCTAssertEqual(session.history.records.count, Set(sim.log).count)
        guard case .upToDate = session.syncState else { return XCTFail("\(session.syncState)") }
    }

    func testSilentDownloadIsReported() {
        let sim = makeSim()
        sim.ignoredWrites = [.numberedLog]
        let (session, spy) = connect(sim)
        pause(0.4)
        guard case .failed = session.syncState else { return XCTFail("\(session.syncState)") }
        XCTAssertEqual(requests(spy).count, 3)
        sim.ignoredWrites = []
        session.syncLog()
        guard case .upToDate = session.syncState else { return XCTFail("\(session.syncState)") }
    }

    func testWrappedLogWhileAwayIsDownloadedWhole() {
        let sim = makeSim(), history = HistoryStore(fileURL: nil)
        connect(sim, history: history).0.stop()
        let before = history.records.count
        for _ in 0..<300 { sip(sim); pass(sim, 1) }
        let (session, spy) = connect(sim, history: history)
        XCTAssertEqual(requests(spy).count, 1)
        XCTAssertEqual(history.records.count, before + 256, "all the coaster still had")
        XCTAssertNil(session.protocolError)
    }

    func testReplacedLogIsNoticed() {
        let history = HistoryStore(fileURL: nil)
        let old = makeSim(seedHistory: false)
        connect(old, history: history).0.stop()
        for _ in 0..<3 { sip(old); pass(old, 60) }
        connect(old, history: history).0.stop()
        XCTAssertEqual(history.logPosition?.next, 3)
        let fresh = makeSim(seedHistory: false)
        let (s, _) = connect(fresh, history: history)
        XCTAssertEqual(history.records.count, 3)
        for _ in 0..<5 { sip(fresh); pass(fresh, 60) }
        XCTAssertEqual(history.records.count, 8)
        XCTAssertEqual(history.logPosition?.next, 5)
        s.stop()
        let third = makeSim(seedHistory: false)
        connect(third).0.stop()
        for _ in 0..<7 { sip(third); pass(third, 60) }
        let (_, spy) = connect(third, history: history)
        XCTAssertEqual(requests(spy), [4, 0])
        XCTAssertEqual(history.records.count, 15)
    }

    func testDrinksFromBeforeTheClockWasSetAreDated() {
        let sim = makeSim(seedHistory: false)
        pass(sim, 60); sip(sim)
        let at = clock.date
        pass(sim, 300)
        let (session, _) = connect(sim)
        XCTAssertEqual(session.history.records.map(\.date), [at])
        pass(sim, 5)
        XCTAssertEqual(session.status?.drinksToday, 1, "and counted for today")
        session.stop()
        let (second, _) = connect(sim, history: session.history)
        XCTAssertEqual(second.history.records.count, 1)
        XCTAssertEqual(second.history.undatedSkipped, 0)
    }

    func testLogPositionIsStored() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let sim = makeSim()
        connect(sim, history: HistoryStore(fileURL: url)).0.stop()
        XCTAssertEqual(HistoryStore(fileURL: url).logPosition?.next, UInt32(sim.log.count))
    }
}
