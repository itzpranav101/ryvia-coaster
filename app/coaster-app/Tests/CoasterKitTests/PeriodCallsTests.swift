import XCTest
@testable import CoasterKit

extension PressTests {
    private func calls(_ chirps: Bool, _ vibrates: Bool, from minute: UInt16 = 0, reminders: Bool = true) -> LightPeriod {
        LightPeriod(startMinute: minute, remindersOn: reminders, chirps: chirps, vibrates: vibrates, look: red)
    }
    private func set(_ c: Client, _ periods: LightPeriod..., on: Bool = true) {
        let plan = LightPlan(isOn: on, periods: periods)
        c.write(.lightPlan, plan.encoded()); XCTAssertEqual(c.sim.plan, plan); XCTAssertEqual(c.read(.lightPlan), plan.encoded())
    }
    private func remind(_ c: Client) { c.write(.control, CoasterControl.testReminder.encoded); XCTAssertTrue(c.sim.reminding) }
    private func heard(_ c: Client, since start: Date) -> [String] { c.effects.map { "\(name($0.effect)) \(Int($0.at.timeIntervalSince(start)))" } }
    private func heard(_ c: Client, _ seconds: TimeInterval, step: TimeInterval = 0.5, _ start: () -> Void) -> [String] {
        c.forget(); start(); c.run(seconds, step: step)
        return c.effects.map { name($0.effect) }
    }

    func testWhatAPeriodAllowsComesOnTopOfAllElse() {
        let noon = clock.date
        for bits in 0..<256 {
            clock.date = noon
            func bit(_ i: Int) -> Bool { bits >> i & 1 != 0 }
            let (chirps, vibrates, silent, buzz, shake, quiet) = (bit(0), bit(1), bit(2), bit(3), bit(4), bit(5)), loud: UInt8 = bit(6) ? 0 : 40, force: UInt8 = bit(7) ? 0 : 30
            let c = make(CoasterPress(action: .off, isSilent: silent, vibration: force, chirp: loud))
            var s = c.sim.cfg
            s.escalate = [.glow]; if buzz { s.escalate.insert(.buzz) }; if shake { s.escalate.insert(.vibrate) }
            (s.quietStart, s.quietEnd) = quiet ? (11, 14) : (22, 7)
            c.write(.settings, s.encoded()); set(c, calls(chirps, vibrates))
            let got = heard(c, 310, step: 5) { remind(c) }
            func chirp(_ usual: String) -> [String] {
                guard buzz, !quiet, chirps else { return [] }
                return silent ? vibrates && force > 0 ? ["vibrateSoftly(30)"] : [] : loud > 0 ? ["\(usual)(40)"] : []
            }
            let felt = shake && !quiet && force > 0 && vibrates ? [silent ? "vibrateSoftly(30)" : "vibrate(30)"] : []
            XCTAssertEqual(got, chirp("chirp") + felt + chirp("chirpAgain"),
                           "period \(chirps) \(vibrates), silent \(silent), settings \(buzz) \(shake), quiet \(quiet), chirp \(loud), vibration \(force)")
            XCTAssertTrue(c.sim.reminding); XCTAssertEqual(c.light.source, .drinkReminder)
        }
    }

    func testTheTwoSwitches() {
        for (chirps, vibrates, loud, silent) in [(true, true, ["chirp 60", "vibrate 120", "chirpAgain 300"], ["vibrateSoftly 60", "vibrateSoftly 120", "vibrateSoftly 300"]),
                                                 (true, false, ["chirp 60", "chirpAgain 300"], []), (false, true, ["vibrate 120"], ["vibrateSoftly 120"]), (false, false, [], [])] {
            for isSilent in [false, true] {
                let c = make(CoasterPress(action: .off, isSilent: isSilent, chirp: isSilent ? 0 : 100))
                set(c, calls(chirps, vibrates)); c.run(2); c.forget()
                let start = clock.date
                remind(c); c.run(400)
                XCTAssertEqual(heard(c, since: start), isSilent ? silent : loud, "chirp \(chirps), vibration \(vibrates), silent \(isSilent)")
            }
        }
    }

    func testTheSwitchesMoveNoReminder() {
        let start = clock.date
        func day(_ periods: LightPeriod...) -> (heard: [String], on: [Bool], next: [UInt32]) {
            clock.date = start
            let c = make(CoasterPress(action: .off))
            var s = c.sim.cfg; s.intervalMin = 10; c.write(.settings, s.encoded())
            c.write(.lightPlan, LightPlan(isOn: true, periods: periods).encoded())
            var on: [Bool] = [], next: [UInt32] = []
            for _ in 0..<45 * 12 { c.run(5, step: 5); on.append(c.sim.reminding); next.append(c.light.nextInMs) }
            return (heard(c, since: start), on, next)
        }
        let plain = day(calls(true, true, from: 720)), mixed = day(calls(true, true, from: 720), calls(false, false, from: 725), calls(true, false, from: 737), calls(false, true, from: 755))
        XCTAssertEqual(plain.on.firstIndex(of: true), 119, "after ten minutes"); XCTAssertEqual(plain.on.lastIndex(of: true), 119 + 360, "for thirty")
        XCTAssertEqual(mixed.on, plain.on); XCTAssertEqual(mixed.next, plain.next)
        XCTAssertEqual(plain.heard, ["chirp 665", "vibrate 725", "chirpAgain 900", "chirpAgain 1200", "chirpAgain 1500", "chirpAgain 1800", "chirpAgain 2100"])
        XCTAssertEqual(mixed.heard, ["chirpAgain 1200", "chirpAgain 1500", "chirpAgain 1800"], "nothing from 12:05, chirps from 12:17, none from 12:35 on")
    }

    func testABorderInsideAReminder() {
        for (periods, expected) in [
            ([calls(true, true, from: 720), calls(false, false, from: 723)], ["chirp 60", "vibrate 120"]),
            ([calls(false, false, from: 720), calls(true, true, from: 723)], ["chirpAgain 300", "chirpAgain 600", "chirpAgain 900"]),
            ([calls(true, true, from: 720), calls(false, true, from: 725), calls(true, false, from: 730)], ["chirp 60", "vibrate 120", "chirpAgain 600", "chirpAgain 900"]),
            ([calls(false, true, from: 720), calls(true, false, from: 725), calls(false, false, from: 730)], ["vibrate 120", "chirpAgain 300"]),
            ([calls(true, true, from: 720), calls(true, false, from: 721), calls(false, true, from: 722)], ["chirp 60", "vibrate 120"]),
        ] {
            let c = make(), start = clock.date
            defer { clock.date = start }
            c.write(.lightPlan, LightPlan(isOn: true, periods: periods).encoded()); c.forget(); remind(c)
            for _ in 0..<1840 { c.run(0.5); XCTAssertTrue(c.sim.reminding) }
            XCTAssertEqual(heard(c, since: start), expected)
            XCTAssertEqual(c.light.source, .drinkReminder)
        }
        let c = make(CoasterPress(isSilent: true)), start = clock.date
        set(c, calls(true, true, from: 720), calls(true, false, from: 725), calls(true, true, from: 730)); c.forget(); remind(c); c.run(620)
        XCTAssertEqual(heard(c, since: start), ["vibrateSoftly 60", "vibrateSoftly 120", "vibrateSoftly 600"])
    }

    func testAPlanThatIsWrittenInsideAReminder() {
        let c = make(), start = clock.date
        c.forget(); remind(c); c.run(90)
        set(c, calls(false, false)); c.run(120); set(c, calls(true, false)); c.run(100); set(c, calls(false, false)); c.run(300); set(c, calls(false, false), on: false); c.run(300)
        XCTAssertTrue(c.sim.reminding); XCTAssertEqual(heard(c, since: start), ["chirp 60", "chirpAgain 300", "chirpAgain 900"])
    }

    func testWithoutAPlanEverythingIsAllowed() {
        for plan in [nil, LightPlan(isOn: false, periods: [calls(false, false)])] {
            let c = make()
            if let plan { c.write(.lightPlan, plan.encoded()); XCTAssertEqual(c.sim.plan, plan, "kept, for when it is switched on") }
            XCTAssertEqual(heard(c, 310) { remind(c) }, ["chirp", "vibrate", "chirpAgain"])
        }
        let old = make(model: .original)
        XCTAssertEqual(heard(old, 310) { remind(old) }, ["chirp", "vibrate", "chirpAgain"])
    }

    func testWithoutAClockTheFirstPeriodCounts() {
        for (chirps, vibrates, expected) in [(true, false, ["chirp"]), (false, true, ["vibrate"])] {
            let c = Client(makeSim(), clock); c.sim.start(); noQuietHours(c)
            set(c, calls(chirps, vibrates, from: 1000), calls(!chirps, !vibrates, from: 600))
            XCTAssertEqual(heard(c, 200) { remind(c) }, expected); XCTAssertEqual(c.light.period, 0)
            c.syncClock(); c.run(1)
            XCTAssertEqual(c.light.period, 1); XCTAssertTrue(c.sim.reminding)
            XCTAssertEqual(heard(c, 110) {}, chirps ? [] : ["chirpAgain"], "now the one from 10:00")
        }
    }

    private func noQuietHours(_ c: Client) { var s = c.sim.cfg; s.quietEnd = s.quietStart; c.write(.settings, s.encoded()) }
    func testWithoutAClockQuietHoursMayBeOn() {
        let c = Client(makeSim(), clock); c.sim.start()
        XCTAssertEqual(heard(c, 310) { remind(c) }, []); XCTAssertEqual(c.light.source, .drinkReminder)
        c.write(.control, CoasterControl.skipReminder.encoded); noQuietHours(c)
        XCTAssertEqual(heard(c, 310) { remind(c) }, ["chirp", "vibrate", "chirpAgain"])
    }

    func testATestReminderWhereThereAreNoReminders() {
        for (chirps, vibrates, expected) in [(true, true, ["chirp", "vibrate", "chirpAgain"]), (false, true, ["vibrate"]), (true, false, ["chirp", "chirpAgain"]), (false, false, [])] {
            let c = make(); set(c, calls(chirps, vibrates, reminders: false)); c.run(2)
            XCTAssertEqual(heard(c, 310) { remind(c) }, expected); XCTAssertTrue(c.sim.reminding); XCTAssertEqual(c.light.source, .drinkReminder)
        }
    }

    func testOnlyDrinkRemindersAreMeant() {
        for isSilent in [false, true] {
            for period in [calls(true, true), calls(false, false)] {
                let c = make(CoasterPress(action: .off, isSilent: isSilent)); set(c, period); c.run(2)
                func check(_ expected: [String], _ seconds: TimeInterval = 8, line: UInt = #line, _ start: () -> Void) {
                    let kinds = heard(c, seconds, start).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    XCTAssertEqual(kinds, expected.isEmpty || !isSilent ? expected : ["vibrateSoftly"], "silent \(isSilent), period \(period.chirps)", line: line)
                }
                for (flags, expected) in [([.buzz, .vibrate], ["chirp", "vibrate"]), ([.buzz], ["chirp"]), ([.vibrate], ["vibrate"]), ([], [])] as [(TimerFlags, [String])] {
                    check(expected) { c.timer(.start(seconds: 1, hue: 0, flags: flags)) }
                    c.timer(.stop)
                    let next = UInt16(Int(clock.date.timeIntervalSince1970) / 60 % 1440 + 1)
                    check(expected, 70) { c.write(.alarms, CoasterAlarm.encoded([CoasterAlarm(id: 1, buzz: flags.contains(.buzz), vibrate: flags.contains(.vibrate), minute: next)])) }
                    XCTAssertTrue(c.sim.isRinging); c.sim.pressButton()
                }
                check(["findMe"]) { c.write(.control, CoasterControl.findMe.encoded) }
                check(isSilent ? [] : ["chirpAgain"]) { c.write(.control, CoasterControl.feel(.chirp).encoded) }
                check(["vibrate"]) { c.write(.control, CoasterControl.feel(.vibration).encoded) }
            }
        }
    }

    func testAHeldLightChangesNothing() {
        for hold in [LightHold.untilNextPeriod(blue), .always(blue)] {
            let c = make(); set(c, calls(false, true)); c.light(hold); c.run(2)
            XCTAssertEqual(c.light.look, blue); XCTAssertEqual(heard(c, 310) { remind(c) }, ["vibrate"])
        }
    }

    func testABorderToATimeWithoutReminders() {
        for (from, expected) in [(721, []), (722, ["chirp 60"]), (725, ["chirp 60", "vibrate 120"]), (730, ["chirp 60", "vibrate 120", "chirpAgain 300"])] as [(UInt16, [String])] {
            let c = make(), start = clock.date
            defer { clock.date = start }
            var s = c.sim.cfg; s.intervalMin = 1; c.write(.settings, s.encoded())
            c.write(.lightPlan, LightPlan(isOn: true, periods: [calls(true, true, from: 720), calls(true, true, from: from, reminders: false), calls(true, true, from: 740)]).encoded())
            c.forget(); remind(c); c.run(Double(from - 720) * 60)
            XCTAssertEqual(heard(c, since: start), expected, "at the first moment of the next period"); XCTAssertFalse(c.sim.reminding)
            c.run(Double(740 - from) * 60 - 1); XCTAssertFalse(c.sim.reminding); c.forget(); c.run(59)
            XCTAssertFalse(c.sim.reminding); XCTAssertFalse(c.all(.status).contains { (try? CoasterStatus(data: $0.data))?.reminding != false }, "its clock starts afresh")
            c.run(3); XCTAssertTrue(c.sim.reminding)
        }
    }

    func testABottleThatComesBackAfterLongEndsTheReminder() {
        let c = make(); remind(c); c.run(90); c.sim.liftForLong(); c.run(359); XCTAssertTrue(c.sim.reminding)
        XCTAssertEqual(heard(c, 1500) {}, []); XCTAssertFalse(c.sim.reminding); XCTAssertFalse(c.status.reminding); XCTAssertEqual(c.sim.drinksToday, 0)
    }

    func testATestReminderWhereNoneMayCome() {
        let quiet = { TimerCommand.start(seconds: $0, hue: 0, flags: [.holdReminders]) }
        var c = make(); set(c, calls(true, true, reminders: false)); c.run(2); remind(c)
        c.light(.lamp(nil)); XCTAssertFalse(c.sim.reminding, "a lamp has none"); XCTAssertFalse(c.status.reminding)
        XCTAssertEqual(heard(c, 310) {}, [])
        c = make(); c.timer(quiet(600)); c.run(2); remind(c); c.run(30); XCTAssertTrue(c.sim.reminding)
        c.timer(quiet(900)); XCTAssertFalse(c.sim.reminding, "a timer that asks for quiet once more"); XCTAssertEqual(heard(c, 310) {}, [])
        c = make(); c.timer(quiet(900)); c.run(2); remind(c); c.run(30); set(c, calls(false, true, reminders: false)); c.run(2)
        XCTAssertTrue(c.sim.reminding, "they were kept back before"); XCTAssertEqual(heard(c, 310) {}, ["vibrate"])
        set(c, calls(true, true)); c.run(2); XCTAssertFalse(c.sim.reminding, "the reminder clock starts afresh")
    }

    func testNoneInTheLampWhateverThePeriodSays() {
        for period in [calls(true, true), calls(false, false)] {
            let c = make(); set(c, period); c.sim.pressButton(); c.run(2)
            XCTAssertTrue(c.sim.press.isLampOn)
            XCTAssertEqual(heard(c, 310) { c.write(.control, CoasterControl.testReminder.encoded) }, []); XCTAssertFalse(c.sim.reminding)
            c.sim.pressButton(); c.run(2)
            XCTAssertEqual(heard(c, 310) { remind(c) }, period.chirps ? ["chirp", "vibrate", "chirpAgain"] : [], "and afterwards as before")
        }
    }

    func testTheSwitchesAreKept() {
        let url = tempURL("coaster.json"), c = make(stateURL: url), plan = LightPlan(isOn: true, periods: [calls(false, true), calls(true, false, from: 1000, reminders: false)])
        c.write(.lightPlan, plan.encoded())
        XCTAssertEqual(c.all(.lightPlan).last?.data, plan.encoded(), "told as it was written")
        c.sim.powerCycle(); XCTAssertEqual(c.sim.plan, plan)
        c.syncClock(); c.run(2); XCTAssertEqual(heard(c, 310) { remind(c) }, ["vibrate"])
        c.sim.stop(); XCTAssertEqual(make(stateURL: url).sim.plan, plan)
    }
}
