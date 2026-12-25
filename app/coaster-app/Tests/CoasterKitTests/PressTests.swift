import XCTest
@testable import CoasterKit

@MainActor
final class PressTests: XCTestCase {
    typealias Client = SimulatedNewerTests.Client
    let clock = Clock()

    func makeSim(_ press: CoasterPress? = nil, model: SimulatedCoaster.Model = .current, stateURL: URL? = nil) -> SimulatedCoaster {
        let clock = clock
        let sim = SimulatedCoaster(model: model, stateURL: stateURL, live: false, seed: 7, seedHistory: false, press: press, timeZone: .gmt, now: { clock.date })
        sim.personActive = false
        return sim
    }
    func make(_ press: CoasterPress? = nil, model: SimulatedCoaster.Model = .current, stateURL: URL? = nil) -> Client {
        let c = Client(makeSim(press, model: model, stateURL: stateURL), clock)
        c.sim.start(); c.syncClock()
        return c
    }
    func connect(_ transport: CoasterTransport, pendingURL: URL? = nil, debounce: TimeInterval = 0.01, start: Bool = true) -> CoasterSession {
        let clock = clock
        let session = CoasterSession(transport: transport, history: HistoryStore(fileURL: nil), pendingURL: pendingURL, debounce: debounce,
                                     logGrace: 0.01, pairingHintDelay: 1, logStall: 0.03, lightInterval: 0.01, now: { clock.date }, timeZone: { .gmt })
        if start { session.start() }
        return session
    }
    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }
    func run(_ sim: SimulatedCoaster, for seconds: TimeInterval) {
        let end = clock.date.addingTimeInterval(seconds)
        while clock.date < end { clock.date = min(end, clock.date.addingTimeInterval(0.5)); sim.tick() }
    }
    func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }
    func isFailed(_ s: SaveState) -> String? { if case .failed(let why) = s { return why } else { return nil } }
    func name(_ e: SimulatedCoaster.Effect) -> String {
        let usual: UInt8, name: String
        switch e {
        case .chirp: (name, usual) = ("chirp", 100)
        case .chirpAgain: (name, usual) = ("chirpAgain", 100)
        case .vibrate: (name, usual) = ("vibrate", 100)
        case .findMe: (name, usual) = ("findMe", 100)
        case .vibrateSoftly: (name, usual) = ("vibrateSoftly", 50)
        }
        return e.percent == usual ? name : "\(name)(\(e.percent))"
    }
    func isSaved(_ s: SaveState) -> Bool { if case .saved = s { return true } else { return false } }

    let warm = CoasterPress.standardLamp
    let blue = LightLook(effect: .breathe, hue: 160, saturation: 220, level: 60, speed: .normal)
    let red = LightLook(effect: .steady, hue: 0, saturation: 255, level: 50)


    func testBytes() throws {
        XCTAssertEqual([UInt8](CoasterPress().encoded()), [2, 0, 0, 0, 1, 20, 125, 100, 0, 0, 100, 100, 100], "never set: a lamp, warm and bright, that is not on, and everything at full strength")
        let p = CoasterPress(action: .off, isLampOn: true, isSilent: true, lamp: LightLook(effect: .drift, hue: 1, saturation: 2, level: 3, hue2: 4, speed: .lively),
                             vibration: 60, chirp: 0, brightness: 10)
        XCTAssertEqual([UInt8](p.encoded()), [2, 1, 1, 1, 5, 1, 2, 3, 4, 2, 60, 0, 10])
        XCTAssertEqual(p.encoded().count, CoasterPress.byteSize)
        for q in [CoasterPress(), p, CoasterPress(isSilent: true), CoasterPress(isLampOn: true)] {
            XCTAssertEqual(try CoasterPress(data: q.encoded()), q)
            XCTAssertEqual(try CoasterPress(data: (Data([9, 9]) + q.encoded()).dropFirst(2)), q, "a slice")
            XCTAssertEqual(try JSONDecoder().decode([CoasterPress].self, from: JSONEncoder().encode([q])), [q])
        }
    }

    func testWhatIsNoPress() throws {
        let good = [UInt8](CoasterPress().encoded())
        XCTAssertThrowsError(try CoasterPress(data: Data())); XCTAssertThrowsError(try CoasterPress(data: Data(good.dropLast())))
        XCTAssertThrowsError(try CoasterPress(data: Data(good + [0])))
        XCTAssertThrowsError(try CoasterPress(data: Data([1] + good[1..<10]))); XCTAssertThrowsError(try CoasterPress(data: Data(good[..<10])), "the ten bytes from before the strengths")
        for (at, value) in [(0, 0), (0, 1), (0, 3), (1, 2), (3, 2), (3, 129), (4, 0), (4, 3), (4, 4), (4, UInt8(LightEffect.allCases.count)), (7, 101), (9, 3), (10, 101), (10, 255), (11, 101), (11, 255), (12, 0), (12, 9), (12, 101), (12, 255)] as [(Int, UInt8)] {
            var bad = good
            bad[at] = value
            XCTAssertThrowsError(try CoasterPress(data: Data(bad)), "\(value) at \(at)")
        }
    }

    func testALampShinesByItself() throws {
        for effect in LightEffect.allCases {
            let look = LightLook(effect: effect, hue: 9, saturation: 90, level: 70), shines = ![.dark, .progress, .countdown].contains(effect)
            XCTAssertEqual(look.canBeLamp, shines, "\(effect)")
            let sent = try CoasterPress(data: CoasterPress(lamp: look).encoded()).lamp
            XCTAssertEqual(sent, shines ? look : LightLook(effect: .steady, hue: 9, saturation: 90, level: 70), "\(effect)")
        }
        XCTAssertEqual(LightHold.lamp(.dark).encoded(), LightHold.lamp(nil).encoded(), "darkness is no lamp")
        XCTAssertEqual(try LightHold(data: LightHold.lamp(LightLook(effect: .progress, hue: 9)).encoded()).look?.effect, .steady)
        XCTAssertNil(LightHold.lamp(nil).look); XCTAssertEqual(LightHold.lamp(red).look, red)
    }


    func testATapMakesALampOfItAndAnotherOneEndsIt() throws {
        let c = make(); c.run(3); c.forget()
        XCTAssertEqual(c.read(.press), CoasterPress().encoded())
        c.sim.pressButton()
        XCTAssertEqual(c.all(.press).map(\.data), [CoasterPress(isLampOn: true).encoded()], "told once")
        XCTAssertEqual(c.read(.press), CoasterPress(isLampOn: true).encoded())
        let n = c.light
        XCTAssertEqual(n.source, .live); XCTAssertEqual(n.look, warm); XCTAssertEqual(n.arrival, .flow); XCTAssertEqual(n.changedAtMs, n.coasterMs)
        XCTAssertEqual(n.before, .gauge(hue: 140)); XCTAssertNil(n.nextKind, "no reminder comes")
        XCTAssertEqual(c.status.mode, .atDesk, "it is not away")
        c.run(61); c.forget()
        XCTAssertEqual(c.light.look, warm)
        c.sim.pressButton()
        XCTAssertEqual(c.all(.press).map(\.data), [CoasterPress().encoded()])
        XCTAssertEqual(c.light.source, .gauge); XCTAssertEqual(c.light.arrival, .flow); XCTAssertEqual(c.light.before, warm)
        XCTAssertEqual(c.status.mode, .atDesk)
        XCTAssertEqual(c.light.nextKind, .drinkReminder); XCTAssertEqual(c.light.nextInMs, 3_600_000, "the reminder clock starts afresh")
    }

    func testTheTapThatSwitchesOffAsBefore() {
        let c = make(CoasterPress(action: .off)); c.run(2)
        c.sim.pressButton()
        XCTAssertEqual(c.status.mode, .away); XCTAssertEqual(c.sim.awayReason, .button); XCTAssertFalse(c.sim.press.isLampOn)
        c.sim.pressButton()
        XCTAssertEqual(c.status.mode, .atDesk); XCTAssertFalse(c.sim.press.isLampOn)
        c.light(.lamp(nil)); c.run(2)
        c.sim.pressButton()
        XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.status.mode, .atDesk, "the lamp ends, and nothing more")
        c.write(.press, CoasterPress().encoded()); c.write(.control, ControlOpcode.turnOff.encoded)
        c.sim.pressButton()
        XCTAssertEqual(c.status.mode, .atDesk); XCTAssertFalse(c.sim.press.isLampOn, "back, but no lamp yet")
        c.sim.pressButton()
        XCTAssertTrue(c.sim.press.isLampOn)
    }

    func testATapBelongsToWhateverCallsFirst() {
        for lampBefore in [false, true] {
            let c = make(); c.run(2)
            if lampBefore { c.sim.pressButton() }
            func expect(_ why: String, line: UInt = #line) {
                XCTAssertEqual(c.sim.press.isLampOn, lampBefore, why, line: line); XCTAssertEqual(c.sim.mode, .atDesk, why, line: line)
            }
            c.timer(.start(seconds: 1, hue: 0, flags: [])); c.run(2)
            XCTAssertTrue(c.sim.isRinging)
            c.sim.pressButton()
            XCTAssertFalse(c.sim.isRinging); expect("it silenced the timer")
            c.write(.network, NetworkCommand.joinWiFi(ssid: "Office", password: "verysecret").encoded())
            XCTAssertTrue(c.network.waitingForButton)
            c.sim.pressButton()
            XCTAssertFalse(c.network.waitingForButton); expect("it allowed the network")
            if !lampBefore {
                c.write(.control, ControlOpcode.testReminder.encoded)
                XCTAssertTrue(c.sim.reminding)
                c.sim.pressButton()
                XCTAssertFalse(c.sim.reminding); expect("it silenced the reminder")
            }
            c.sim.pressButton()
            XCTAssertEqual(c.sim.press.isLampOn, !lampBefore)
        }
    }

    func testALampWhileATimerCounts() {
        let c = make(); c.run(2)
        c.timer(.start(seconds: 100, hue: 50, flags: [.buzz, .vibrate])); c.run(20)
        XCTAssertEqual(c.light.source, .timer)
        c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.source, .live); XCTAssertEqual(c.light.look, warm)
        XCTAssertEqual(c.light.nextKind, .timer); XCTAssertEqual(c.timer.phase, .running, "it counts on")
        c.forget(); c.run(80)
        XCTAssertTrue(c.sim.isRinging); XCTAssertEqual(c.light.source, .timerRinging)
        XCTAssertEqual(c.effects.first?.effect, .chirp(loudness: 100))
        c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.source, .live, "and then it is the lamp again"); XCTAssertEqual(c.timer, .idle)
    }

    func testAnAlarmRingsInTheLampToo() {
        let c = make(); c.sim.pressButton()
        c.write(.alarms, CoasterAlarm.encoded([CoasterAlarm(id: 3, minute: 725, hue: 60)])); c.run(3)
        XCTAssertEqual(c.light.nextKind, .alarm)
        c.run(300)
        XCTAssertEqual(c.light.source, .alarmRinging); XCTAssertEqual(c.light.alarmID, 3)
        c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.look, warm); XCTAssertTrue(c.sim.press.isLampOn)
    }

    func testThePlanGoesOnBelowTheLamp() {
        let c = make(), night = LightLook(effect: .breathe, hue: 200, level: 10)
        c.write(.lightPlan, LightPlan(isOn: true, periods: [LightPeriod(startMinute: 480, remindersOn: false, look: night), LightPeriod(startMinute: 721, look: red),
                                                           LightPeriod(startMinute: 1320, remindersOn: false, look: night)]).encoded())
        c.run(2)
        XCTAssertEqual(c.light.period, 0); XCTAssertNil(c.light.nextKind)
        c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.look, warm)
        c.run(60)
        XCTAssertEqual(c.light.period, 1, "it begins, and is told"); XCTAssertEqual(c.light.look, warm); XCTAssertNil(c.light.nextKind)
        c.run(90 * 60, step: 5)
        XCTAssertFalse(c.sim.reminding); XCTAssertTrue(c.sim.press.isLampOn)
        c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.source, .plan); XCTAssertEqual(c.light.look, red)
        XCTAssertEqual(c.light.nextKind, .drinkReminder); XCTAssertGreaterThan(c.light.nextInMs, 59 * 60_000, "nothing is due at once")
        c.sim.pressButton(); c.run(9 * 3600, step: 5); c.sim.pressButton(); c.run(2)
        XCTAssertEqual(c.light.period, 2); XCTAssertEqual(c.light.look, night); XCTAssertNil(c.light.nextKind)
        c.run(2 * 3600, step: 5)
        XCTAssertFalse(c.sim.reminding); XCTAssertTrue(c.effects.isEmpty)
    }

    func testATapWhileTheTimerIsPaused() {
        let c = make(); c.run(2)
        c.timer(.start(seconds: 100, hue: 50, flags: [.buzz])); c.run(20); c.timer(.pause)
        let left = c.timer.remaining
        c.sim.pressButton(); c.run(5)
        XCTAssertTrue(c.sim.press.isLampOn); XCTAssertEqual(c.timer.phase, .paused); XCTAssertEqual(c.timer.remaining, left); XCTAssertEqual(c.light.look, warm)
        c.sim.pressButton(); c.run(5)
        XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.timer.phase, .paused); XCTAssertEqual(c.sim.mode, .atDesk)
    }

    func testTheOriginalKnowsNoLamp() {
        let c = make(model: .original)
        XCTAssertFalse(c.sim.supports(.press)); XCTAssertNil(c.read(.press)); XCTAssertNotNil(c.write(.press, CoasterPress().encoded()))
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .away); XCTAssertFalse(c.sim.press.isLampOn)
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertTrue(c.all(.press).isEmpty)
    }


    func testNoDrinkReminderInTheLamp() {
        let c = make(); c.run(2)
        c.write(.control, ControlOpcode.testReminder.encoded); c.run(1)
        XCTAssertTrue(c.status.reminding)
        c.light(.lamp(nil))
        XCTAssertFalse(c.status.reminding, "one that is on ends at once"); XCTAssertFalse(c.sim.reminding)
        XCTAssertEqual(c.light.look, warm)
        c.forget()
        c.write(.control, ControlOpcode.testReminder.encoded)
        XCTAssertFalse(c.sim.reminding, "nor for a try")
        c.run(3 * 3600, step: 5)
        XCTAssertTrue(c.effects.isEmpty)
        for s in c.all(.status) { XCTAssertFalse(try CoasterStatus(data: s.data).reminding) }
        for l in c.all(.lightNow) { let n = try! LightNow(data: l.data); XCTAssertNotEqual(n.nextKind, .drinkReminder); XCTAssertEqual(n.source, .live) }
        c.sim.pressButton()
        c.run(3590, step: 5)
        XCTAssertFalse(c.sim.reminding, "nothing is due at once afterwards")
        c.run(20)
        XCTAssertTrue(c.sim.reminding)
    }

    func testSipsCountAndThePartyIsNotShown() {
        let c = make()
        var s = c.sim.cfg
        s.goalSips = 2; c.write(.settings, s.encoded()); c.run(3)
        c.sim.pressButton(); c.run(2)
        for n in 1...2 {
            c.sim.takeSip(holdingFor: 3); c.forget(); c.run(8)
            XCTAssertEqual(c.status.drinksToday, UInt16(n))
            XCTAssertTrue(c.all(.lightNow).allSatisfy { (try? LightNow(data: $0.data))?.source == .live }, "it just goes on shining")
        }
        c.sim.pressButton(); c.run(3)
        XCTAssertEqual(c.light.source, .gauge); XCTAssertEqual(c.light.share, 1, accuracy: 0.001)
    }

    func testWhatEndsTheLamp() {
        let look = LightLook(hue: 99)
        for (hold, source, shown) in [(LightHold.plan, LightSource.gauge, LightLook.gauge(hue: 140)), (.untilNextPeriod(look), .live, look), (.always(look), .live, look)] {
            let c = make(); c.run(3)
            c.sim.pressButton(); c.run(3); c.forget()
            c.light(hold)
            XCTAssertFalse(c.sim.press.isLampOn, "\(hold)"); XCTAssertEqual(c.all(.press).map(\.data), [CoasterPress().encoded()])
            XCTAssertEqual(c.light.source, source); XCTAssertEqual(c.light.look, shown); XCTAssertEqual(c.light.arrival, .flow, "\(hold)")
            c.run(1)
            XCTAssertEqual(c.light.nextKind, .drinkReminder)
        }
        for op in [ControlOpcode.turnOff, .offUntilBack] {
            let c = make(); c.run(3); c.sim.pressButton(); c.run(2); c.forget()
            c.write(.control, op.encoded)
            XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.status.mode, .away); XCTAssertEqual(c.light.source, .dark)
            XCTAssertEqual(c.all(.press).count, 1)
            c.write(.control, ControlOpcode.turnOn.encoded); c.run(2)
            XCTAssertEqual(c.light.source, .gauge, "back, and no lamp")
        }
        let c = make()
        c.write(.presence, CoasterPresence(enabled: true, minutes: 1).encoded())
        c.sim.pressButton(); c.sim.inRange = false; c.run(59)
        XCTAssertTrue(c.sim.press.isLampOn)
        c.run(2)
        XCTAssertEqual(c.sim.awayReason, .presence, "the lamp does not keep it here"); XCTAssertFalse(c.sim.press.isLampOn)
        c.sim.inRange = true
        XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.read(.press), CoasterPress().encoded())
    }

    func testTurningOnWhatIsOnLeavesTheLampAlone() {
        let c = make(); c.sim.pressButton()
        c.write(.control, ControlOpcode.turnOn.encoded); c.write(.control, ControlOpcode.findMe.encoded); c.run(2)
        XCTAssertTrue(c.sim.press.isLampOn)
    }

    func testTheLampTakesThePlaceOfAHold() {
        let c = make(); c.run(3)
        c.light(.always(blue)); c.run(3)
        c.sim.pressButton(); c.run(3)
        XCTAssertEqual(c.light.look, warm)
        c.sim.pressButton(); c.run(3)
        XCTAssertEqual(c.light.source, .gauge, "the hold is gone")
        c.sim.powerCycle(); c.run(3)
        XCTAssertEqual(c.light.source, .gauge, "from the flash too")
    }

    func testAPreviewIsShownOverTheLamp() {
        let c = make(); c.run(3); c.sim.pressButton(); c.run(3); c.forget()
        c.light(.preview(red))
        XCTAssertEqual(c.light.look, red); XCTAssertEqual(c.light.arrival, .quick)
        c.run(9)
        XCTAssertEqual(c.light.look, red)
        c.run(1.5)
        XCTAssertEqual(c.light.look, warm); XCTAssertEqual(c.light.source, .live)
        XCTAssertTrue(c.all(.press).isEmpty, "and changes nothing"); XCTAssertTrue(c.sim.press.isLampOn)
    }

    func testALampWithItsOwnLook() {
        let c = make(); c.run(3); c.forget()
        c.light(.lamp(blue))
        XCTAssertEqual(c.sim.press, CoasterPress(isLampOn: true, lamp: blue), "it is kept"); XCTAssertEqual(c.light.look, blue)
        XCTAssertEqual(c.all(.press).count, 1)
        c.sim.pressButton(); c.sim.pressButton(); c.run(3)
        XCTAssertEqual(c.light.look, blue)
        c.light(.plan); c.light(.lamp(nil)); c.run(3)
        XCTAssertEqual(c.light.look, blue)
        c.forget()
        for bad in [Data([4]) + LightLook(effect: .progress).encoded(), Data([4]) + LightLook(effect: .countdown).encoded(), Data([4, 1, 0, 0, 101, 0, 0]), Data([4, 1, 0]), Data([5, 1, 0, 0, 50, 0, 0])] {
            c.write(.lightNow, bad)
            XCTAssertEqual(c.sim.press, CoasterPress(isLampOn: true, lamp: blue))
        }
        c.sim.pressButton()
        c.write(.lightNow, Data([4]) + LightLook(effect: .progress).encoded())
        XCTAssertFalse(c.sim.press.isLampOn, "refused, so no lamp either")
    }

    func testWhoeverAsksForALampWantsLight() {
        let c = make(); c.run(3)
        c.write(.control, ControlOpcode.turnOff.encoded); c.run(3); c.forget()
        c.light(.lamp(red))
        XCTAssertEqual(c.status.mode, .atDesk); XCTAssertEqual(c.sim.awayReason, .atDesk)
        XCTAssertEqual(c.light.look, red); XCTAssertEqual(c.sim.press, CoasterPress(isLampOn: true, lamp: red))
        c.write(.control, ControlOpcode.turnOff.encoded)
        c.write(.lightNow, Data([4]) + LightLook(effect: .countdown).encoded())
        XCTAssertEqual(c.sim.mode, .away, "a refused one wakes nobody")
    }

    func testWritesToPress() {
        let c = make(); c.run(3); c.forget()
        c.write(.press, CoasterPress(action: .off, isLampOn: true, isSilent: true, lamp: blue).encoded())
        XCTAssertEqual(c.sim.press, CoasterPress(action: .off, isSilent: true, lamp: blue), "but no write turns the lamp on")
        XCTAssertEqual(c.all(.press).map(\.data), [c.sim.press.encoded()]); XCTAssertEqual(c.light.source, .gauge)
        c.light(.lamp(nil)); c.run(3); c.forget()
        c.write(.press, CoasterPress(action: .off, isLampOn: false, isSilent: true, lamp: red).encoded())
        XCTAssertTrue(c.sim.press.isLampOn, "nor off")
        XCTAssertEqual(c.light.look, red); XCTAssertEqual(c.light.before, blue); XCTAssertEqual(c.light.arrival, .quick, "shown at once")
        let kept = c.sim.press
        for (at, value) in [(0, 1), (1, 2), (3, 2), (4, 3), (7, 101), (10, 101), (11, 101), (12, 9)] as [(Int, UInt8)] {
            var bad = [UInt8](CoasterPress(lamp: blue).encoded())
            bad[at] = value
            c.write(.press, Data(bad))
            XCTAssertEqual(c.sim.press, kept); XCTAssertEqual(c.read(.press), kept.encoded())
        }
    }

    func testTheLampFollowsAFinger() {
        let c = make(); c.run(3); c.sim.pressButton(); c.run(3)
        for hue in 0..<40 { c.write(.press, CoasterPress(lamp: LightLook(hue: UInt8(hue * 2))).encoded()); c.run(0.08, step: 0.02) }
        XCTAssertEqual(c.light.look.hue, 78, "it keeps up"); XCTAssertEqual(c.light.arrival, .quick)
        c.run(3); c.sim.pressButton()
        XCTAssertEqual(c.light.arrival, .flow)
    }

    func testAPowerCutAndTheFlash() {
        let url = tempURL("sim.json"), c = make(stateURL: url)
        c.write(.press, CoasterPress(action: .off, isSilent: true, lamp: blue).encoded())
        c.light(.lamp(nil)); c.run(2)
        let kept = CoasterPress(action: .off, isLampOn: true, isSilent: true, lamp: blue)
        c.sim.powerCycle(); c.syncClock(); c.run(3)
        XCTAssertEqual(c.sim.press, kept); XCTAssertEqual(c.light.look, blue)
        XCTAssertNil(c.light.nextKind)
        c.sim.stop()
        let again = make(CoasterPress(), stateURL: url); again.run(3)
        XCTAssertEqual(again.sim.press, kept, "what it holds counts, not what a new one would start with"); XCTAssertEqual(again.light.look, blue)
        again.sim.pressButton(); again.sim.stop()
        XCTAssertEqual(make(stateURL: url).sim.press, CoasterPress(action: .off, isSilent: true, lamp: blue))
    }

    func testThreeHoursAsALampWhileTheAppSlept() throws {
        let c = make(); c.sim.pressButton(); c.sim.personActive = true; c.forget()
        clock.date += 3 * 3600
        c.sim.tick()
        XCTAssertTrue(c.sim.press.isLampOn); XCTAssertFalse(c.sim.reminding); XCTAssertTrue(c.effects.isEmpty)
        XCTAssertGreaterThan(c.sim.drinksToday, 0, "somebody drank all the same")
        XCTAssertEqual(c.light.look, warm); XCTAssertNil(c.light.nextKind)
    }


    func testASilentCoasterVibratesInsteadOfChirping() {
        let c = make(CoasterPress(action: .off, isSilent: true)); c.run(2)
        func heard(_ seconds: TimeInterval, from start: () -> Void) -> [String] {
            c.forget()
            start()
            let began = clock.date
            c.run(seconds)
            return c.effects.map { "\(name($0.effect)) \(Int($0.at.timeIntervalSince(began)))" }
        }
        func timer(_ flags: TimerFlags) -> [String] {
            defer { c.timer(.stop) }
            return heard(25) { c.timer(.start(seconds: 1, hue: 0, flags: flags)) }
        }
        func soft(_ seconds: Int...) -> [String] { seconds.map { "vibrateSoftly \($0)" } }
        XCTAssertEqual(timer([.buzz, .vibrate]), soft(2, 22), "only the vibration is left")
        XCTAssertEqual(timer([.buzz]), soft(1, 21), "in place of the chirp")
        XCTAssertEqual(timer([.vibrate]), soft(2, 22), "and softer than usual here as well")
        XCTAssertEqual(timer([]), [], "who asked for neither gets neither")
        XCTAssertEqual(heard(2) { c.write(.control, ControlOpcode.findMe.encoded) }, soft(0))
        func alarm(_ buzz: Bool, _ vibrate: Bool) -> [String] {
            let minute = Int(clock.date.timeIntervalSince1970 / 60) + 1
            c.write(.alarms, CoasterAlarm.encoded([CoasterAlarm(id: 1, buzz: buzz, vibrate: vibrate, minute: UInt16(minute % 1440))]))
            clock.date = Date(timeIntervalSince1970: Double(minute) * 60 - 1); c.sim.tick()
            defer { c.timer(.stop); c.write(.alarms, CoasterAlarm.encoded([])) }
            return heard(25) {}
        }
        XCTAssertEqual(alarm(true, true), soft(2, 22)); XCTAssertEqual(alarm(true, false), soft(1, 21)); XCTAssertEqual(alarm(false, true), soft(2, 22)); XCTAssertEqual(alarm(false, false), [])
        let reminder = { c.write(.control, ControlOpcode.testReminder.encoded); return }
        XCTAssertEqual(heard(310, from: reminder), soft(60, 120, 300))
        c.sim.pressButton()
        var s = c.sim.cfg
        s.escalate = [.glow, .buzz]; c.write(.settings, s.encoded())
        XCTAssertEqual(heard(310, from: reminder), soft(60, 300)); c.sim.pressButton()
        s.escalate = .glow; c.write(.settings, s.encoded())
        XCTAssertEqual(heard(310, from: reminder), []); c.sim.pressButton()
        s.escalate = .all; s.quietStart = 0; s.quietEnd = 23; c.write(.settings, s.encoded())
        XCTAssertEqual(heard(310, from: reminder), [], "quiet hours still win")
        c.sim.pressButton()
        c.sim.pressButton(); c.run(1)
        XCTAssertEqual(c.sim.mode, .away); XCTAssertEqual(timer([.buzz]), soft(1, 21))
        c.light(.lamp(nil))
        XCTAssertEqual(timer([.buzz]), soft(1, 21))
        c.write(.press, CoasterPress(action: .off).encoded())
        XCTAssertEqual(timer([.buzz]), ["chirp 1", "chirp 21"])
        XCTAssertEqual(timer([.vibrate]), ["vibrate 2", "vibrate 22"], "at full strength again")
    }

    func testSilentInTheMiddleOfACall() {
        let c = make(CoasterPress(action: .off))
        c.timer(.start(seconds: 1, hue: 0, flags: [.buzz, .vibrate])); c.run(10)
        XCTAssertEqual(c.effects.map(\.effect), [.chirp(loudness: 100), .vibrate(force: 100)])
        c.forget(); c.write(.press, CoasterPress(action: .off, isSilent: true).encoded()); c.run(20)
        XCTAssertEqual(c.timer.phase, .ringing); XCTAssertEqual(c.light.source, .timerRinging); XCTAssertEqual(c.effects.map(\.effect), [.vibrateSoftly(force: 50)])
    }

    func testNothingButAWriteEndsSilence() {
        let url = tempURL("coaster.json"), c = make(CoasterPress(isSilent: true), stateURL: url)
        for _ in 0..<5 { c.sim.pressButton(); c.run(1); XCTAssertTrue(c.sim.press.isSilent) }
        for hold in [LightHold.lamp(blue), .plan, .always(red), .preview(blue), .lamp(nil)] { c.light(hold); c.run(1); XCTAssertTrue(c.sim.press.isSilent) }
        for op in [ControlOpcode.turnOff, .turnOn, .offUntilBack, .turnOn, .testReminder, .skipReminder, .hadDrink] { c.write(.control, op.encoded); XCTAssertTrue(c.sim.press.isSilent) }
        clock.date += 86_400; c.sim.tick(); c.sim.powerCycle()
        XCTAssertTrue(c.sim.press.isSilent); XCTAssertTrue(make(stateURL: url).sim.press.isSilent)
        c.write(.press, CoasterPress().encoded().dropLast(9) + Data([0, 1, 2, 3, 4, 5, 100, 100, 100])); XCTAssertTrue(c.sim.press.isSilent, "a refused write is none")
        c.write(.press, CoasterPress().encoded()); XCTAssertFalse(c.sim.press.isSilent)
    }


    func testConnectReadsItWithoutAskingToPair() {
        let sim = makeSim(CoasterPress(action: .off, lamp: blue)), spy = SpyTransport(sim), session = connect(spy)
        XCTAssertTrue(session.supportsPress); XCTAssertEqual(session.press, CoasterPress(action: .off, lamp: blue)); XCTAssertFalse(session.isLamp)
        XCTAssertEqual(session.pressSave, .idle)
        XCTAssertTrue(spy.writes.allSatisfy { !$0.0.writeNeedsEncryption })
    }

    func testAnOlderCoasterGoesOnAsBefore() {
        let sim = makeSim(model: .original), spy = SpyTransport(sim), session = connect(spy), before = spy.writes.count
        XCTAssertFalse(session.supportsPress); XCTAssertNil(session.press); XCTAssertFalse(session.isLamp); XCTAssertNil(session.problems[.press])
        session.editPress { $0.isSilent = true }; session.flushLight(); session.setLight(.lamp(nil))
        XCTAssertEqual(spy.writes.count, before, "nothing is sent that it does not know"); XCTAssertFalse(session.hasUnsentChanges)
        XCTAssertNotNil(session.nextReminder(at: clock.date)); XCTAssertNotNil(session.nextEvent(at: clock.date)); XCTAssertTrue(session.canRemindNow)
        sim.pressButton()
        XCTAssertEqual(session.isOn, false)
    }

    private final class WithoutPress: CoasterTransport {
        let inner: SimulatedCoaster
        init(_ inner: SimulatedCoaster) { self.inner = inner }
        var onEvent: ((TransportEvent) -> Void)? { get { inner.onEvent } set { inner.onEvent = newValue } }
        var displayName: String { inner.displayName }
        var isDemo: Bool { true }
        func supports(_ c: CoasterCharacteristic) -> Bool { c != .press && inner.supports(c) }
        func start() { inner.start() }
        func stop() { inner.stop() }
        func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { inner.read(c, completion: completion) }
        func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) { inner.write(c, data, completion: completion) }
    }
    func testACoasterFromBeforeTheLamp() {
        let sim = makeSim(CoasterPress(action: .off)), session = connect(WithoutPress(sim))
        XCTAssertTrue(session.supportsLightPlan); XCTAssertFalse(session.supportsPress); XCTAssertNil(session.press)
        session.setLight(.lamp(blue)); pause(0.03)
        XCTAssertEqual(session.problems[.lightNow], CoasterSession.needsNewerCoaster); XCTAssertFalse(sim.press.isLampOn)
        session.setLight(.always(blue)); pause(0.03); run(sim, for: 2)
        XCTAssertNil(session.problems[.lightNow]); XCTAssertEqual(session.lightNow?.look, blue)
    }

    func testTheSessionKnowsTheLamp() {
        let sim = makeSim(), session = connect(sim)
        run(sim, for: 3)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .drinkReminder); XCTAssertTrue(session.canRemindNow)
        sim.pressButton()
        XCTAssertTrue(session.isLamp); XCTAssertEqual(session.press?.isLampOn, true); XCTAssertEqual(session.isOn, true)
        XCTAssertNil(session.nextReminder(at: clock.date)); XCTAssertNil(session.nextEvent(at: clock.date), "at once")
        XCTAssertFalse(session.canRemindNow); XCTAssertTrue(session.remindNowHelp.contains("lamp"), session.remindNowHelp)
        session.send(.testReminder)
        guard case .failed(let why)? = session.controlStates[.testReminder] else { return XCTFail("\(String(describing: session.controlStates[.testReminder]))") }
        XCTAssertTrue(why.contains("lamp"), why)
        session.send(.start(seconds: 60, hue: 3, flags: [])); run(sim, for: 1)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .timer)
        session.send(.stop)
        sim.inRange = false
        XCTAssertFalse(session.isLamp, "out of range nobody knows"); XCTAssertEqual(session.press?.isLampOn, true, "as last heard")
        sim.pressButton(); sim.inRange = true
        XCTAssertFalse(session.isLamp); XCTAssertEqual(session.press?.isLampOn, false)
        XCTAssertEqual(session.nextEvent(at: clock.date)?.kind, .drinkReminder)
        XCTAssertEqual(session.problems, [:])
    }

    func testSettingTheLamp() {
        let sim = makeSim(), session = connect(sim)
        session.setLight(.lamp(blue)); pause(0.03); run(sim, for: 2)
        XCTAssertTrue(session.isLamp); XCTAssertEqual(session.press?.lamp, blue); XCTAssertEqual(session.lightNow?.look, blue)
        XCTAssertFalse(session.hasUnsentChanges)
        session.setLight(.plan); pause(0.03)
        XCTAssertFalse(session.isLamp); XCTAssertEqual(session.press?.lamp, blue)
        session.send(.turnOff); session.setLight(.lamp(nil)); pause(0.03); run(sim, for: 3)
        XCTAssertTrue(session.isLamp); XCTAssertEqual(session.isOn, true); XCTAssertEqual(session.lightNow?.look, blue)
        session.send(.turnOff)
        XCTAssertFalse(session.isLamp); XCTAssertEqual(session.press?.isLampOn, false)
    }

    func testTheGoalIsReachedWithoutAPartyInTheLamp() {
        let sim = makeSim(), session = connect(sim)
        var reached = 0
        session.onGoalReached = { _ in reached += 1 }
        session.edit { $0.goalSips = 1 }; pause(0.05)
        sim.pressButton(); sim.takeSip(holdingFor: 3); run(sim, for: 4)
        XCTAssertEqual(session.status?.drinksToday, 1); XCTAssertEqual(reached, 1); XCTAssertNil(session.celebratingUntil)
    }

    func testEditsAreSentOnceAndNeverTurnTheLampOn() throws {
        let sim = makeSim(), spy = SpyTransport(sim), session = connect(spy, debounce: 0.03)
        for level in 1...20 { session.editPress { $0.action = .off; $0.isSilent = true; $0.lamp.level = UInt8(level * 5 - 1); $0.isLampOn = true } }
        XCTAssertEqual(session.pressSave, .pending); XCTAssertEqual(session.press?.lamp.level, 99); XCTAssertEqual(session.press?.isLampOn, false)
        XCTAssertTrue(session.hasUnsentChanges); XCTAssertEqual(sim.press, CoasterPress())
        pause(0.08)
        let sent = spy.writes.filter { $0.0 == .press }.map(\.1)
        XCTAssertEqual(sent.count, 1); XCTAssertFalse(try CoasterPress(data: XCTUnwrap(sent.first)).isLampOn)
        XCTAssertTrue(isSaved(session.pressSave)); XCTAssertFalse(session.hasUnsentChanges)
        XCTAssertEqual(sim.press.action, .off); XCTAssertTrue(sim.press.isSilent); XCTAssertEqual(sim.press.lamp.level, 99); XCTAssertEqual(session.press, sim.press)
        session.setLight(.lamp(nil)); pause(0.03)
        session.editPress { XCTAssertTrue($0.isLampOn); $0.isLampOn = false }
        XCTAssertFalse(session.hasUnsentChanges); XCTAssertTrue(session.isLamp)
        session.editPress { $0.lamp = red }; pause(0.08); run(sim, for: 2)
        XCTAssertFalse(try CoasterPress(data: XCTUnwrap(spy.writes.last { $0.0 == .press }?.1)).isLampOn)
        XCTAssertTrue(session.isLamp); XCTAssertEqual(session.lightNow?.look, red); XCTAssertTrue(isSaved(session.pressSave))
        session.editPress { $0.lamp = blue }; sim.pressButton(); pause(0.08)
        XCTAssertEqual(sim.press, CoasterPress(action: .off, isSilent: true, lamp: blue)); XCTAssertTrue(isSaved(session.pressSave))
    }

    func testALookThatCannotBeALampIsEditedIntoOne() {
        let sim = makeSim(), session = connect(sim)
        session.editPress { $0.lamp = LightLook(effect: .countdown, hue: 77) }; session.flushLight()
        XCTAssertEqual(session.press?.lamp, LightLook(effect: .steady, hue: 77)); XCTAssertEqual(sim.press.lamp, session.press?.lamp); XCTAssertTrue(isSaved(session.pressSave))
    }

    func testEditsWaitForTheCoasterAlsoThroughARestartOfTheApp() {
        let url = tempURL("unsent.json"), sim = makeSim(), first = connect(sim, pendingURL: url)
        sim.pressButton()
        sim.inRange = false
        first.editPress { $0.action = .off; $0.lamp = blue }; first.flushLight()
        XCTAssertEqual(isFailed(first.pressSave), CoasterSession.notSentYet); XCTAssertTrue(first.hasUnsentChanges)
        first.stop()
        sim.inRange = true
        let second = connect(sim, pendingURL: url, start: false)
        XCTAssertEqual(second.press, CoasterPress(action: .off, lamp: blue), "shown before there is a connection"); XCTAssertTrue(second.hasUnsentChanges)
        second.start()
        XCTAssertEqual(sim.press, CoasterPress(action: .off, isLampOn: true, lamp: blue), "the lamp stayed on all the while")
        XCTAssertTrue(second.isLamp); XCTAssertTrue(isSaved(second.pressSave)); XCTAssertFalse(second.hasUnsentChanges)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAnEditFromBeforeTheAppWasClosedStaysOneToo() {
        let url = tempURL("unsent.json"), sim = makeSim(), first = connect(sim, pendingURL: url)
        sim.inRange = false
        first.editPress { $0.isSilent = true }; first.stop()
        sim.inRange = true; sim.encryptedWriteDelay = 60
        let second = connect(sim, pendingURL: url)
        for (action, lamp) in [(CoasterPress.Action.off, blue), (.lamp, red)] {
            sim.onEvent?(.notify(.press, CoasterPress(action: action, lamp: lamp).encoded()))
            XCTAssertEqual(second.press, CoasterPress(action: action, isSilent: true, lamp: lamp)); XCTAssertTrue(second.hasUnsentChanges)
        }
    }

    func testARefusedOrFailedEditIsNotCalledSaved() {
        let sim = makeSim(), session = connect(sim)
        sim.ignoredWrites = [.press]
        session.editPress { $0.isSilent = true }; session.flushLight()
        XCTAssertEqual(isFailed(session.pressSave), CoasterSession.notKept); XCTAssertEqual(session.press?.isSilent, true, "the edit stays")
        sim.ignoredWrites = []; sim.encryptedWriteError = .pairingFailed; session.flushLight()
        XCTAssertEqual(isFailed(session.pressSave), TransportError.pairingFailed.errorDescription)
        sim.encryptedWriteError = nil; session.flushLight()
        XCTAssertTrue(isSaved(session.pressSave)); XCTAssertTrue(sim.press.isSilent)
    }

    func testAnEditKeepsWhatSomebodyElseChanged() {
        let sim = makeSim(), session = connect(sim, debounce: 60)
        session.editPress { $0.lamp = red }
        sim.write(.press, CoasterPress(action: .off, isSilent: true, lamp: blue).encoded()) { _ in }
        XCTAssertEqual(session.press, CoasterPress(action: .off, isSilent: true, lamp: red))
        session.flushLight()
        XCTAssertEqual(sim.press, CoasterPress(action: .off, isSilent: true, lamp: red))
        sim.write(.press, CoasterPress(lamp: blue).encoded()) { _ in }
        XCTAssertEqual(session.press, CoasterPress(lamp: blue), "and without an edit it just shows"); XCTAssertFalse(session.hasUnsentChanges)
    }

    func testAnEditInTheAirDoesNotChaseSomebodyElsesFinger() {
        func press(_ silent: Bool, _ brightness: UInt8, _ vibration: UInt8 = 100) -> CoasterPress { CoasterPress(isSilent: silent, lamp: blue, vibration: vibration, brightness: brightness) }
        func edit(heard: [CoasterPress], there: CoasterPress, more: ((inout CoasterPress) -> Void)? = nil, error: Error?) -> (written: [CoasterPress], session: CoasterSession) {
            let link = ScriptedLink()
            link.values[.press] = press(false, 100).encoded()
            let session = connect(link)
            link.holds = [.press]
            session.editPress { $0.isSilent = true }; session.flushLight()
            for p in heard { link.notify(.press, p.encoded()) }
            if let more { session.editPress(more) }
            link.holds = []; link.values[.press] = there.encoded(); link.answer(error); pause(0.05)
            XCTAssertTrue(isSaved(session.pressSave), "\(session.pressSave)"); XCTAssertFalse(session.hasUnsentChanges)
            return (link.writes.filter { $0.0 == .press }.compactMap { try? CoasterPress(data: $0.1) }, session)
        }
        let finger = [press(false, 80), press(true, 60)]
        for (there, error) in [(press(true, 60), TransportError.overtaken), (press(true, 40), .overtaken), (press(true, 40), nil)] {
            let (written, session) = edit(heard: finger, there: there, error: error)
            XCTAssertEqual(written, [press(true, 100)], "once is enough"); XCTAssertEqual(session.press, there)
        }
        XCTAssertEqual(edit(heard: [press(false, 60)], there: press(false, 60), error: TransportError.overtaken).written, [press(true, 100), press(true, 60)])
        XCTAssertEqual(edit(heard: finger, there: press(true, 60), more: { $0.vibration = 30 }, error: TransportError.overtaken).written, [press(true, 100), press(true, 60, 30)])
        XCTAssertEqual(edit(heard: finger, there: press(true, 60), more: { $0.isSilent = false }, error: TransportError.overtaken).written, [press(true, 100), press(false, 60)])
    }

    func testChangingOnesMindWhileItIsBeingSaved() {
        let start = CoasterPress(lamp: blue)
        for (there, back) in [({ $0.isSilent = true }, { $0.isSilent = false }), ({ $0.action = .off }, { $0.action = .lamp }), ({ $0.lamp = self.red }, { $0.lamp = self.blue }),
                              ({ $0.isSilent = true; $0.lamp = self.red }, { $0.isSilent = false })] as [((inout CoasterPress) -> Void, (inout CoasterPress) -> Void)] {
            let sim = makeSim(start), session = connect(sim)
            sim.encryptedWriteDelay = 0.03
            session.editPress(there); session.flushLight()
            session.editPress(back)
            let wanted = session.press
            pause(0.2)
            XCTAssertEqual(sim.press, wanted); XCTAssertEqual(session.press, wanted); XCTAssertTrue(isSaved(session.pressSave)); XCTAssertFalse(session.hasUnsentChanges)
        }
    }

    func testChangingOnesMindWhileTheConnectionBreaksOff() {
        let sim = makeSim(), session = connect(sim)
        let kept = sim.onEvent
        sim.onEvent = { event in if case .notify(.press, _) = event { return }; kept?(event) }
        sim.encryptedWriteDelay = 0.03
        session.editPress { $0.isSilent = true }; session.flushLight()
        session.editPress { $0.isSilent = false; $0.lamp = red }
        sim.encryptedWriteDelay = 0
        sim.write(.press, CoasterPress(isSilent: true).encoded()) { _ in }
        XCTAssertTrue(sim.press.isSilent)
        sim.onEvent = kept; sim.inRange = false
        pause(0.05)
        sim.inRange = true; pause(0.05)
        XCTAssertEqual(sim.press, CoasterPress(lamp: red)); XCTAssertEqual(session.press, sim.press); XCTAssertFalse(session.hasUnsentChanges)
    }

    func testAnEditOnItsWayDoesNotOvertakeTheLamp() {
        for look in [nil, red] {
            let sim = makeSim(), session = connect(sim, debounce: 60)
            session.editPress { $0.lamp = blue; $0.action = .off }
            session.setLight(.lamp(look)); pause(0.05)
            XCTAssertEqual(sim.press, CoasterPress(action: .off, isLampOn: true, lamp: look ?? blue)); XCTAssertEqual(session.press, sim.press)
            XCTAssertFalse(session.hasUnsentChanges); XCTAssertTrue(isSaved(session.pressSave))
        }
    }

    func testGarbageHarmsNothing() {
        let sim = makeSim(CoasterPress(lamp: blue)), session = connect(sim)
        for bad in [Data(), Data([1]), Data([2, 7]) + CoasterPress().encoded().dropFirst(2), Data([1]) + CoasterPress().encoded()[1..<10], Data(count: 14)] {
            sim.onEvent?(.notify(.press, bad))
            XCTAssertNotNil(session.problems[.press]); XCTAssertEqual(session.press, CoasterPress(lamp: blue)); XCTAssertFalse(session.isLamp)
        }
        XCTAssertTrue(session.isConnected); XCTAssertNil(session.protocolError)
        sim.pressButton()
        XCTAssertNil(session.problems[.press], "forgotten with the next good one"); XCTAssertTrue(session.isLamp)
    }
}
