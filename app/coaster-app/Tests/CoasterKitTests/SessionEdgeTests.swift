import XCTest
@testable import CoasterKit

@MainActor
final class ScriptedLink: CoasterTransport {
    var onEvent: ((TransportEvent) -> Void)?
    var displayName = "Scripted", isDemo = false
    var valuesTakenAt: Date?
    var values: [CoasterCharacteristic: Data] = [
        .settings: CoasterSettings().encoded(), .status: CoasterStatus().encoded(), .timer: CoasterTimer.idle.encoded(),
        .presence: CoasterPresence().encoded(), .identity: Data("Desk".utf8), .sharedDay: CoasterSharedDay(localDay: 0, sipsElsewhere: 0).encoded(),
        .lightPlan: LightPlan().encoded(), .alarms: CoasterAlarm.encoded([]), .lightNow: LightNow(look: .gauge(hue: 3)).encoded()]
    var unreadable: Set<CoasterCharacteristic> = []
    private var written: Set<CoasterCharacteristic> = []
    var failing: [CoasterCharacteristic: Error] = [:]
    var holds: Set<CoasterCharacteristic> = []
    private(set) var held: [(Error?) -> Void] = []
    private(set) var writes: [(CoasterCharacteristic, Data)] = []
    private(set) var isUp = false, starts = 0

    func supports(_ c: CoasterCharacteristic) -> Bool { isUp && (values[c] != nil || [.control, .time].contains(c)) }
    func start() { starts += 1; up() }
    func stop() { down(.idle) }
    func up() { isUp = true; onEvent?(.state(.connected)) }
    func down(_ state: LinkState = .connecting) {
        isUp = false
        written = []
        let all = held; held = []
        all.forEach { $0(TransportError.notConnected) }
        onEvent?(.state(state))
    }
    func answer(_ error: Error? = nil) { let all = held; held = []; all.forEach { $0(error) } }
    func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard isUp else { return completion(.failure(TransportError.notConnected)) }
        guard let v = values[c], !unreadable.contains(c) || written.contains(c) else { return completion(.failure(TransportError.notSupported("that"))) }
        completion(.success(v))
    }
    func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard isUp else { return completion(TransportError.notConnected) }
        writes.append((c, data))
        if let error = failing[c] { return completion(error) }
        written.insert(c)
        if values[c] != nil, c != .status, c != .timer, c != .lightNow { values[c] = data }
        if holds.contains(c) { held.append(completion) } else { completion(nil) }
    }
    func notify(_ c: CoasterCharacteristic, _ data: Data) { values[c] = data; onEvent?(.notify(c, data)) }
    func count(_ c: CoasterCharacteristic) -> Int { writes.filter { $0.0 == c }.count }
}

@MainActor
final class SessionEdgeTests: XCTestCase {
    let clock = Clock()

    final class Offset { var seconds = 0.0, zone = TimeZone.gmt }
    let offset = Offset()
    func setClock(ahead seconds: TimeInterval) {
        clock.date += seconds; offset.seconds += seconds
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
    }

    func session(_ link: CoasterTransport, history: HistoryStore? = nil, lightInterval: TimeInterval = 0.01) -> CoasterSession {
        let clock = clock, offset = offset
        return CoasterSession(transport: link, history: history ?? HistoryStore(fileURL: nil), debounce: 0.01, logGrace: 0.01, logStall: 0.03,
                              lightInterval: lightInterval, now: { clock.date }, clockOffset: { offset.seconds }, timeZone: { offset.zone })
    }
    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }
    func status(sinceDrink: UInt32 = 0, drinks: UInt16 = 0) -> CoasterStatus {
        var s = CoasterStatus()
        s.sinceDrinkS = sinceDrink; s.drinksToday = drinks; s.unixTime = UInt32(clock.date.timeIntervalSince1970); s.bottleRaw = BottleState.on.rawValue
        return s
    }


    func testAStatusFromAWhileAgoIsNotTakenForANewOne() {
        let link = ScriptedLink(), session = session(link), before = clock.date.addingTimeInterval(-1800)
        link.values[.status] = status(sinceDrink: 600).encoded()
        link.valuesTakenAt = before
        session.start()
        XCTAssertEqual(session.lastHeardAt, before)
        XCTAssertEqual(session.statusReceivedAt, before)
        XCTAssertEqual(session.reminderClockSeconds(at: clock.date)!, 2400, accuracy: 0.01)
        XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(1200))
        link.valuesTakenAt = nil
        link.notify(.status, status(sinceDrink: 2400).encoded())
        XCTAssertEqual(session.lastHeardAt, clock.date)
        XCTAssertEqual(session.nextReminder(at: clock.date), .inSeconds(1200), "the same moment either way")
        link.valuesTakenAt = before
        link.notify(.timer, CoasterTimer.idle.encoded())
        XCTAssertEqual(session.lastHeardAt, clock.date)
        session.stop()
    }


    func testATimerGoesOnWhenTheClockIsSet() {
        for ahead in [3600.0, -3600, 20, -20] {
            let link = ScriptedLink(), session = session(link)
            var changes = 0
            session.start()
            link.notify(.timer, CoasterTimer(phase: .running, total: 1500, remaining: 1500).encoded())
            session.onTimerChanged = { _ in changes += 1 }
            clock.date += 100
            XCTAssertEqual(session.timerRemaining(at: clock.date)!, 1400, accuracy: 0.01)
            setClock(ahead: ahead)
            XCTAssertEqual(session.timerRemaining(at: clock.date)!, 1400, accuracy: 0.01, "set by \(ahead)")
            XCTAssertEqual(session.timerReceivedAt!.addingTimeInterval(session.timer!.remaining).timeIntervalSince(clock.date), 1400, accuracy: 0.01)
            XCTAssertEqual(changes, 1, "whoever rings at its end has to know the new time")
            link.down(); clock.date += 100
            setClock(ahead: -ahead)
            XCTAssertEqual(session.timerRemaining(at: clock.date)!, 1300, accuracy: 0.01)
            session.stop()
            clock.date += 100
            changes = 0
            setClock(ahead: ahead)
            XCTAssertEqual(session.timerRemaining(at: clock.date)!, 1200, accuracy: 0.01, "also after stop")
            XCTAssertEqual(changes, 0, "but nobody is told any more")
        }
    }

    func testTheLightAndWhatComesNextGoOnWhenTheClockIsSet() {
        for ahead in [4.0, -4, 7200, -7200] {
            let link = ScriptedLink(), session = session(link)
            var light = LightNow(look: .gauge(hue: 3))
            light.nextKind = .drinkReminder; light.nextInMs = 600_000; light.nextSpanMs = 3_600_000
            func tell(_ ms: UInt32) { var l = light; l.coasterMs = ms; l.nextInMs = 600_000 - (ms - 1000); link.notify(.lightNow, l.encoded()) }
            session.start()
            tell(1000); clock.date += 5; tell(6000)
            let due = session.nextEvent(at: clock.date)!.date.timeIntervalSince(clock.date), ms = session.coasterMs(at: clock.date)!
            setClock(ahead: ahead)
            XCTAssertEqual(session.nextEvent(at: clock.date)?.date.timeIntervalSince(clock.date) ?? 0, due, accuracy: 0.01, "set by \(ahead)")
            XCTAssertEqual(session.coasterMs(at: clock.date)!, ms, accuracy: 1, "the animation does not jump")
            clock.date += 5; tell(11_000)
            XCTAssertEqual(session.coasterMs(at: clock.date)!, 11_000, accuracy: 2)
            XCTAssertEqual(session.nextEvent(at: clock.date)!.date.timeIntervalSince(clock.date), due - 5, accuracy: 0.01)
            session.stop()
        }
    }

    func testTheReminderClockAndTheCoastersOwnFollowTheDevice() {
        let link = ScriptedLink(), session = session(link)
        link.values[.status] = status(sinceDrink: 600).encoded()
        session.start()
        let count = link.count(.time)
        setClock(ahead: -7200)
        XCTAssertEqual(session.reminderClockSeconds(at: clock.date)!, 600, accuracy: 0.01)
        XCTAssertLessThanOrEqual(session.lastHeardAt!, clock.date, "never heard in the future")
        XCTAssertEqual(link.count(.time), count + 1, "its alarms and its light plan go by this time")
        offset.seconds += 0.02; clock.date += 0.02
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(link.count(.time), count + 1)
        offset.zone = TimeZone(secondsFromGMT: 7200)!
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(link.count(.time), count + 2, "another place, another midnight")
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(link.count(.time), count + 2, "it knows that")
        session.stop()
        offset.zone = .gmt
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        XCTAssertEqual(link.count(.time), count + 2)
    }


    func testTheSharedDayIsToldAgainWhenItCannotBeRead() {
        let link = ScriptedLink(), session = session(link)
        session.setSharedDay(sipsElsewhere: 4, on: clock.date)
        link.unreadable = [.sharedDay]
        session.start()
        XCTAssertEqual(link.count(.sharedDay), 1)
        link.down(); link.up()
        XCTAssertEqual(link.count(.sharedDay), 2, "it may have been without power meanwhile")
        XCTAssertEqual(link.writes.last { $0.0 == .sharedDay }?.1, CoasterSharedDay(localDay: CoasterSharedDay.localDay(of: clock.date, timeZone: .gmt), sipsElsewhere: 4).encoded())
        session.stop()
    }

    func testASharedDayThatIsRefusedIsNotSentRoundInCircles() {
        let link = ScriptedLink(), session = session(link)
        link.failing[.sharedDay] = TransportError.other("no")
        session.start()
        for _ in 0..<50 { session.setSharedDay(sipsElsewhere: 3, on: clock.date) }
        XCTAssertLessThanOrEqual(link.count(.sharedDay), 2)
        XCTAssertEqual(session.sipsElsewhereToday, 0, "the coaster does not show them")
        link.failing = [:]
        session.setSharedDay(sipsElsewhere: 4, on: clock.date)
        XCTAssertEqual(session.sipsElsewhereToday, 4, "another number is another try")
        link.failing[.sharedDay] = TransportError.other("no")
        session.setSharedDay(sipsElsewhere: 5, on: clock.date)
        link.failing = [:]
        link.down(); link.up()
        XCTAssertEqual(session.sipsElsewhereToday, 5, "and so is another connection")
        session.stop()
    }

    func testTwoCoastersThatTellEachOtherTheirSipsComeToRest() {
        let a = ScriptedLink(), b = ScriptedLink(), sa = session(a), sb = session(b)
        a.values[.status] = status(drinks: 3).encoded(); b.values[.status] = status(drinks: 5).encoded()
        sa.start(); sb.start()
        func tell() {
            sa.setSharedDay(sipsElsewhere: Int(sb.status?.drinksToday ?? 0), on: clock.date)
            sb.setSharedDay(sipsElsewhere: Int(sa.status?.drinksToday ?? 0), on: clock.date)
        }
        for _ in 0..<20 { tell(); a.notify(.status, status(drinks: 3).encoded()); b.notify(.status, status(drinks: 5).encoded()) }
        XCTAssertEqual([a.count(.sharedDay), b.count(.sharedDay)], [1, 1])
        XCTAssertEqual([sa.sipsElsewhereToday, sb.sipsElsewhereToday], [5, 3], "its own sips are never in what it is told")
        a.notify(.status, status(drinks: 4).encoded())
        for _ in 0..<20 { tell() }
        XCTAssertEqual([a.count(.sharedDay), b.count(.sharedDay)], [1, 2])
        sa.stop(); sb.stop()
    }


    func testUnsentChangesNeverReplaceTheHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("desk.json"), history = HistoryStore(fileURL: file)
        history.merge([LogEntry(t: 1_797_900_000, liftMs: 3000, flags: 0)]); history.save()
        XCTAssertNotEqual(CoasterSession.pendingFile("desk", beside: history).standardizedFileURL, file.standardizedFileURL)
        let clock = clock, link = ScriptedLink()
        let session = CoasterSession(transport: link, history: history, pendingKey: "desk", now: { clock.date }, timeZone: { .gmt })
        session.start(); link.down()
        session.edit { $0.hue = 5 }
        let again = HistoryStore(fileURL: file)
        XCTAssertNil(again.loadProblem); XCTAssertEqual(again.records.count, 1)
        session.stop()
    }


    func testSipsFromBeforeTheClockWasSetSurviveALossDuringTheDownload() {
        let clock = clock, booted = clock.date.addingTimeInterval(-900)
        let link = ScriptedLink(), session = session(link)
        var s = CoasterStatus(); s.unixTime = 900; s.logCount = 3; s.drinksToday = 3
        link.values[.status] = s.encoded(); link.values[.numberedLog] = Data()
        session.start()
        XCTAssertEqual(link.count(.numberedLog), 1)
        s.unixTime = UInt32(clock.date.timeIntervalSince1970)
        link.values[.status] = s.encoded()
        link.down(); clock.date += 5; link.up()
        XCTAssertEqual(link.count(.numberedLog), 2)
        for i in 0..<3 { link.onEvent?(.notify(.numberedLog, NumberedLogEntry(number: UInt32(i), entry: LogEntry(t: UInt32(100 * (i + 1)), liftMs: 3000, flags: 0)).encoded())) }
        link.onEvent?(.notify(.numberedLog, NumberedLogEntry.endMark(next: 3).encoded()))
        XCTAssertEqual(session.history.records.map { $0.date.timeIntervalSince(booted) }, [100, 200, 300])
        XCTAssertEqual(session.history.undatedSkipped, 0)
        session.stop()
    }

    func testTheAnswerFromAConnectionBeforeChangesNothing() {
        let link = ScriptedLink(), session = session(link)
        session.start()
        link.holds = [.presence]
        session.setPresence(CoasterPresence(enabled: true, minutes: 7))
        link.values[.presence] = CoasterPresence(enabled: true, minutes: 40).encoded()
        link.down(); link.up()
        XCTAssertEqual(session.presence?.minutes, 40)
        link.answer()
        XCTAssertEqual(session.presence?.minutes, 40)
        session.stop()
    }

    func testNothingIsHeardAfterStop() {
        let link = ScriptedLink(), session = session(link)
        var heard: [String] = []
        session.onReminderStarted = { _ in heard.append("started") }; session.onReminderEnded = { heard.append("ended") }
        session.onGoalReached = { _ in heard.append("goal") }; session.onTimerChanged = { _ in heard.append("timer") }
        var s = status(); s.reminding = true
        link.values[.status] = s.encoded()
        session.start()
        link.holds = [.timer, .lightNow, .network, .control]
        session.send(.start(seconds: 60, hue: 0, flags: [])) { _ in heard.append("answer") }
        session.setLight(.preview(LightLook(hue: 1))); session.setLight(.preview(LightLook(hue: 2)))
        clock.date += 1790
        s.reminding = false
        link.notify(.status, s.encoded())
        heard = []
        session.stop()
        XCTAssertEqual(heard.filter { $0 != "answer" }, [], "stopping is no news from the coaster")
        heard = []
        let count = link.writes.count
        link.onEvent?(.notify(.timer, CoasterTimer(phase: .ringing, total: 60, remaining: 0).encoded()))
        link.answer()
        pause(0.1)
        XCTAssertEqual(heard, []); XCTAssertEqual(link.writes.count, count, "and nothing is sent")
        XCTAssertNil(session.status); XCTAssertNil(session.lightNow)
    }


    func testTheLastColourArrivesAlsoWhenAWriteFails() {
        let link = ScriptedLink(), session = session(link)
        session.start()
        link.holds = [.lightNow]
        session.setLight(.preview(LightLook(hue: 1)))
        for hue in 2...9 { session.setLight(.preview(LightLook(hue: UInt8(hue)))) }
        link.holds = []
        link.answer(TransportError.other("busy"))
        pause(0.05)
        XCTAssertEqual(link.writes.last { $0.0 == .lightNow }?.1, LightHold.preview(LightLook(hue: 9)).encoded())
        link.failing[.lightNow] = TransportError.other("busy")
        let before = link.count(.lightNow)
        session.setLight(.preview(LightLook(hue: 50)))
        pause(0.2)
        XCTAssertEqual(link.count(.lightNow), before + 2)
        XCTAssertNotNil(session.problems[.lightNow])
        session.stop()
    }
}
