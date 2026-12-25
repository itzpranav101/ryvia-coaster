import XCTest
@testable import CoasterKit

@MainActor
final class SimulatedNewerTests: XCTestCase {
    @MainActor
    final class Client {
        let sim: SimulatedCoaster, clock: Clock
        private(set) var states: [LinkState] = []
        private(set) var packets: [(c: CoasterCharacteristic, data: Data, at: Date)] = []
        private(set) var effects: [(effect: SimulatedCoaster.Effect, at: Date)] = []

        init(_ sim: SimulatedCoaster, _ clock: Clock) {
            self.sim = sim; self.clock = clock
            sim.onEvent = { [weak self] event in
                guard let self else { return }
                switch event {
                case .state(let s): self.states.append(s)
                case .notify(let c, let d): self.packets.append((c, d, clock.date))
                case .rssi: break
                }
            }
            sim.onEffect = { [weak self] e in self?.effects.append((e, clock.date)) }
        }

        @discardableResult func write(_ c: CoasterCharacteristic, _ d: Data) -> Error? {
            var out: Error?
            sim.write(c, d) { out = $0 }
            return out
        }
        func read(_ c: CoasterCharacteristic) -> Data? {
            var out: Data?
            sim.read(c) { out = try? $0.get() }
            return out
        }
        func syncClock() { write(.time, TimeSync.encode(date: clock.date, timeZone: .gmt)) }
        func timer(_ c: TimerCommand) { write(.timer, c.encoded()) }
        func light(_ h: LightHold) { write(.lightNow, h.encoded()) }
        var timer: CoasterTimer { read(.timer).flatMap { try? CoasterTimer(data: $0) } ?? .idle }
        var status: CoasterStatus { try! CoasterStatus(data: read(.status)!) }
        var light: LightNow { try! LightNow(data: read(.lightNow)!) }
        var network: NetworkState { try! NetworkState(data: read(.network)!) }
        func forget() { packets = []; effects = []; states = [] }
        func noReminders() { var s = sim.cfg; s.intervalMin = 1440; write(.settings, s.encoded()) }
        func all(_ c: CoasterCharacteristic) -> [(data: Data, at: Date)] { packets.filter { $0.c == c }.map { ($0.data, $0.at) } }

        func run(_ seconds: TimeInterval, step: TimeInterval = 0.5) {
            let end = clock.date.addingTimeInterval(seconds)
            while clock.date < end {
                clock.date = min(end, clock.date.addingTimeInterval(step))
                sim.tick()
            }
        }
    }

    let clock = Clock()

    func make(connected: Bool = true, timeSet: Bool = true, stateURL: URL? = nil, history: Bool = false) -> Client {
        let clock = clock
        let sim = SimulatedCoaster(stateURL: stateURL, live: false, seed: 7, seedHistory: history, press: CoasterPress(action: .off), timeZone: .gmt, now: { clock.date })
        sim.personActive = false
        let client = Client(sim, clock)
        if connected { sim.start(); if timeSet { client.syncClock() } }
        return client
    }

    func tempURL(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coaster-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }


    func testTimerCountsDownAndRings() {
        let c = make(); c.run(2)
        c.timer(.start(seconds: 60, hue: 9, flags: [.buzz, .vibrate]))
        XCTAssertEqual(c.timer, CoasterTimer(phase: .running, flags: [.buzz, .vibrate], hue: 9, total: 60, remaining: 60))
        c.forget()
        c.run(59.5)
        XCTAssertEqual(c.light.source, .timer)
        XCTAssertEqual(c.timer.phase, .running)
        XCTAssertEqual(c.timer.remaining, 5, accuracy: 0.6, "as old as the last notification, at most five seconds")
        let told = c.all(.timer).map(\.at)
        XCTAssertEqual(told.count, 11, "every five seconds")
        c.forget()
        c.run(0.5)
        let rang = clock.date
        XCTAssertEqual(c.timer.phase, .ringing)
        XCTAssertEqual(c.all(.timer).count, 1, "told at once")
        XCTAssertTrue(c.sim.isRinging)
        c.run(45)
        XCTAssertEqual(c.effects.map { "\($0.effect) \(Int($0.at.timeIntervalSince(rang)))" },
                       ["chirp(loudness: 100) 0", "vibrate(force: 100) 1", "chirp(loudness: 100) 20", "vibrate(force: 100) 21", "chirp(loudness: 100) 40", "vibrate(force: 100) 41"])
        c.run(130)
        XCTAssertEqual(c.timer.phase, .ringing)
        c.run(5.5)
        XCTAssertEqual(c.timer, .idle, "it gives up by itself")
        XCTAssertFalse(c.sim.isRinging)
        c.forget()
        c.run(60)
        XCTAssertTrue(c.effects.isEmpty)
        XCTAssertTrue(c.all(.timer).isEmpty, "nothing to say while idle")
    }

    func testRingingOnlyMakesTheNoisesItWasAskedFor() {
        let c = make()
        c.timer(.start(seconds: 1, hue: 0, flags: [.vibrate]))
        c.run(30)
        XCTAssertEqual(c.effects.map(\.effect), [.vibrate(force: 100), .vibrate(force: 100)])
        c.timer(.stop); c.forget()
        c.timer(.start(seconds: 1, hue: 0, flags: []))
        c.run(30)
        XCTAssertEqual(c.timer.phase, .ringing)
        XCTAssertTrue(c.effects.isEmpty)
    }

    func testQuietHoursDoNotMuteATimer() {
        let c = make()
        var s = c.sim.cfg
        s.quietStart = 0; s.quietEnd = 23
        c.write(.settings, s.encoded())
        c.timer(.start(seconds: 1, hue: 0, flags: [.buzz]))
        c.run(2)
        XCTAssertEqual(c.effects.map(\.effect), [.chirp(loudness: 100)])
    }

    func testTheTapThatSilencesDoesNothingElse() {
        let c = make()
        c.write(.control, ControlOpcode.testReminder.encoded)
        c.timer(.start(seconds: 1, hue: 0, flags: []))
        c.run(2)
        XCTAssertTrue(c.sim.reminding)
        c.sim.pressButton()
        XCTAssertEqual(c.timer, .idle)
        XCTAssertTrue(c.sim.reminding, "the reminder is still there")
        XCTAssertEqual(c.sim.mode, .atDesk)
        c.sim.pressButton()
        XCTAssertFalse(c.sim.reminding, "the next tap dismisses it")
        XCTAssertEqual(c.sim.mode, .atDesk)
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .away)
    }

    func testLiftingTheBottleSilencesOnlyWhenAsked() {
        let c = make()
        c.timer(.start(seconds: 1, hue: 0, flags: []))
        c.run(5)
        c.sim.takeSip(holdingFor: 4); c.run(5)
        XCTAssertEqual(c.timer.phase, .ringing)
        XCTAssertEqual(c.sim.drinksToday, 1)
        c.timer(.stop)
        c.timer(.start(seconds: 1, hue: 0, flags: [.liftToStop]))
        c.run(5)
        c.sim.takeSip(holdingFor: 4)
        XCTAssertEqual(c.timer, .idle, "the moment it is lifted")
        c.run(5)
        XCTAssertEqual(c.sim.drinksToday, 2, "and it was a sip all the same")
    }

    func testPauseResumeAdd() {
        let c = make()
        c.timer(.pause); c.timer(.resume); c.timer(.add(seconds: 60))
        XCTAssertEqual(c.timer, .idle, "nothing there to pause or prolong")
        c.timer(.start(seconds: 100, hue: 0, flags: []))
        c.run(30)
        c.timer(.pause)
        XCTAssertEqual(c.timer.phase, .paused); XCTAssertEqual(c.timer.remaining, 70, accuracy: 0.01)
        c.run(600)
        XCTAssertEqual(c.timer.remaining, 70, accuracy: 0.01)
        c.timer(.add(seconds: 20))
        XCTAssertEqual(c.timer.phase, .paused); XCTAssertEqual(c.timer.total, 120); XCTAssertEqual(c.timer.remaining, 90, accuracy: 0.01)
        c.timer(.resume); c.run(80)
        XCTAssertEqual(c.timer.phase, .running)
        c.run(10)
        XCTAssertEqual(c.timer.phase, .ringing)
        c.timer(.add(seconds: 300))
        XCTAssertEqual(c.timer, CoasterTimer(phase: .running, flags: [], hue: 0, total: 300, remaining: 300))
        XCTAssertFalse(c.sim.isRinging)
        c.timer(.start(seconds: 86_400, hue: 0, flags: []))
        c.run(10); c.timer(.add(seconds: 86_400))
        XCTAssertEqual(c.timer.total, 86_400, "never more than a day")
        XCTAssertLessThanOrEqual(c.timer.remaining, 86_400)
    }

    func testStopSilencesTheAlarmAndLeavesTheTimer() {
        let noon = clock.date
        for paused in [false, true] {
            clock.date = noon
            let c = make(); c.noReminders()
            c.timer(.start(seconds: 1500, hue: 9, flags: [.buzz])); c.run(1)
            if paused { c.timer(.pause) }
            set(c, alarm(3, in: 1)); c.run(65)
            XCTAssertEqual(c.light.source, .alarmRinging); XCTAssertTrue(c.sim.isRinging)
            c.forget(); c.timer(.stop)
            XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(c.light.source, .timer)
            XCTAssertEqual(c.timer.phase, paused ? .paused : .running); XCTAssertEqual(c.timer.remaining, paused ? 1499 : 1434, accuracy: 0.6); XCTAssertEqual(c.timer.total, 1500)
            XCTAssertEqual(c.all(.timer).count, 1, "a fresh state all the same")
            c.run(30); XCTAssertTrue(c.effects.isEmpty)
            c.timer(.stop)
            XCTAssertEqual(c.timer, .idle, "and the next one ends it")
        }
    }

    func testStopEndsBothWhenTheTimerRingsToo() {
        let noon = clock.date
        var c = make(); c.noReminders(); set(c, alarm(3, in: 1)); c.run(50)
        c.timer(.start(seconds: 5, hue: 9, flags: [])); c.run(8)
        XCTAssertEqual(c.timer.phase, .ringing)
        c.run(7); XCTAssertEqual(c.light.source, .alarmRinging)
        c.timer(.stop); XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(c.timer, .idle)
        clock.date = noon
        c = make(); c.noReminders(); set(c, alarm(3, in: 1)); c.timer(.start(seconds: 70, hue: 9, flags: [])); c.run(68)
        XCTAssertEqual(c.light.source, .alarmRinging)
        clock.date += 3; c.timer(.stop)
        XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(c.timer, .idle)
        c.run(30); XCTAssertFalse(c.sim.isRinging)
        clock.date = noon
        c = make(); set(c, alarm(3, in: 1)); c.run(65); XCTAssertTrue(c.sim.isRinging)
        c.timer(.stop); XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(c.timer, .idle)
    }


    func testSkipIsATapOnTheReminder() {
        let c = make(), tapped = make()
        for x in [c, tapped] { x.write(.control, ControlOpcode.testReminder.encoded) }
        for _ in 0..<90 { clock.date += 1; c.sim.tick(); tapped.sim.tick() }
        XCTAssertTrue(c.status.reminding); XCTAssertEqual(c.light.source, .drinkReminder)
        clock.date += 0.5
        c.forget(); c.write(.control, ControlOpcode.skipReminder.encoded); tapped.sim.pressButton()
        XCTAssertFalse(c.sim.reminding); XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertEqual(c.status.sinceDrinkS, 0, "the next wait begins")
        XCTAssertEqual(c.light.source, .gauge); XCTAssertEqual(c.light.nextKind, .drinkReminder); XCTAssertEqual(c.light.nextInMs, 3_600_000); XCTAssertEqual(c.light.nextInMs, tapped.light.nextInMs)
        XCTAssertFalse(c.all(.status).isEmpty)
        c.run(3599); XCTAssertFalse(c.sim.reminding)
        c.run(2); XCTAssertTrue(c.sim.reminding)
    }

    func testSkipDoesNothingElse() {
        let c = make()
        c.run(600)
        c.write(.control, ControlOpcode.skipReminder.encoded)
        XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.status.sinceDrinkS, 600, "none is on: the wait goes on")
        c.write(.control, ControlOpcode.testReminder.encoded); c.timer(.start(seconds: 1, hue: 0, flags: [])); c.run(2)
        c.write(.control, ControlOpcode.skipReminder.encoded)
        XCTAssertFalse(c.sim.reminding); XCTAssertEqual(c.timer.phase, .ringing)
        c.timer(.stop); c.write(.control, ControlOpcode.turnOff.encoded); c.write(.control, ControlOpcode.skipReminder.encoded)
        XCTAssertEqual(c.sim.awayReason, .app)
        c.light(.lamp(nil)); c.write(.control, ControlOpcode.skipReminder.encoded)
        XCTAssertTrue(c.sim.press.isLampOn)
    }


    func testHadDrinkStartsTheWaitAsASipDoes() {
        let c = make(), sipped = make()
        for _ in 0..<600 { clock.date += 1; c.sim.tick(); sipped.sim.tick() }
        clock.date += 0.5
        c.forget(); c.write(.control, ControlOpcode.hadDrink.encoded)
        XCTAssertEqual(c.status.sinceDrinkS, 0); XCTAssertEqual(c.light.nextKind, .drinkReminder); XCTAssertEqual(c.light.nextInMs, 3_600_000); XCTAssertFalse(c.all(.status).isEmpty)
        sipped.sim.takeSip(holdingFor: 4); sipped.run(4.5)
        XCTAssertEqual(sipped.status.sinceDrinkS, 0); XCTAssertEqual(sipped.status.drinksToday, 1)
        XCTAssertEqual(c.status.drinksToday, 0, "it counts nothing"); XCTAssertEqual(c.sim.log, []); XCTAssertEqual(c.status.logCount, 0)
        c.forget()
        c.run(3595); XCTAssertFalse(c.sim.reminding)
        c.run(5.5); XCTAssertTrue(c.sim.reminding)
        c.run(90); clock.date += 0.5; c.forget(); c.write(.control, ControlOpcode.hadDrink.encoded)
        XCTAssertFalse(c.sim.reminding); XCTAssertEqual(c.status.sinceDrinkS, 0); XCTAssertEqual(c.light.source, .gauge); XCTAssertEqual(c.light.nextInMs, 3_600_000)
        c.run(3599); XCTAssertFalse(c.sim.reminding); XCTAssertEqual(c.effects.map(\.effect), [])
        c.run(2); XCTAssertTrue(c.sim.reminding)
        c.write(.control, ControlOpcode.skipReminder.encoded); c.run(300); c.write(.control, ControlOpcode.hadDrink.encoded); XCTAssertEqual(c.status.sinceDrinkS, 0)
        XCTAssertEqual(c.status.drinksToday, 0); XCTAssertEqual(c.sim.log, [])
    }

    func testHadDrinkDoesNothingElse() {
        let c = make()
        c.run(600)
        for wrong in [[11, 0], [11, 11], [11, 0, 0]] as [[UInt8]] { c.write(.control, Data(wrong)); XCTAssertEqual(c.status.sinceDrinkS, 600, "\(wrong)") }
        c.write(.control, ControlOpcode.turnOff.encoded); c.run(60)
        XCTAssertNil(c.write(.control, ControlOpcode.hadDrink.encoded)); XCTAssertEqual(c.sim.awayReason, .app); XCTAssertEqual(c.status.sinceDrinkS, 660)
        c.light(.lamp(nil)); c.run(60)
        XCTAssertNil(c.write(.control, ControlOpcode.hadDrink.encoded)); XCTAssertTrue(c.sim.press.isLampOn); XCTAssertEqual(c.status.sinceDrinkS, 60)
        c.light(.plan); c.run(1)
        c.write(.settings, { var s = c.sim.cfg; s.goalSips = 1; return s.encoded() }())
        c.timer(.start(seconds: 100, hue: 0, flags: [.holdReminders])); c.run(50); c.write(.control, ControlOpcode.hadDrink.encoded)
        XCTAssertEqual(c.timer.phase, .running); XCTAssertEqual(c.status.sinceDrinkS, 0); XCTAssertEqual(c.light.source, .timer)
        c.run(51); XCTAssertEqual(c.timer.phase, .ringing); c.write(.control, ControlOpcode.hadDrink.encoded); XCTAssertEqual(c.timer.phase, .ringing); XCTAssertTrue(c.sim.isRinging)
        c.timer(.stop); c.write(.control, ControlOpcode.hadDrink.encoded); XCTAssertEqual(c.light.source, .gauge)
    }

    func testInvalidTimerWritesChangeNothing() {
        let c = make()
        c.timer(.start(seconds: 100, hue: 5, flags: []))
        c.write(.timer, TimerCommand.start(seconds: 0, hue: 9, flags: []).encoded())
        c.write(.timer, Data([4]))
        c.write(.timer, Data([77, 0, 0, 0, 1, 0, 0, 0]))
        XCTAssertEqual(c.timer.hue, 5); XCTAssertEqual(c.timer.phase, .running)
    }

    func testTimerRunsWhileAwayAndSurvivesAClockChangeButNotAPowerCut() {
        let c = make()
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .away); c.run(2)
        XCTAssertEqual(c.light.source, .dark)
        c.timer(.start(seconds: 60, hue: 40, flags: [.buzz]))
        c.write(.time, TimeSync.encode(unix: UInt32(clock.date.timeIntervalSince1970) + 5000, tzOffsetMin: 0))
        c.run(59)
        XCTAssertEqual(c.light.source, .timer, "a timer shows while away too")
        XCTAssertEqual(c.timer.phase, .running)
        c.run(1)
        XCTAssertEqual(c.timer.phase, .ringing); XCTAssertEqual(c.effects.map(\.effect), [.chirp(loudness: 100)])
        XCTAssertEqual(c.sim.mode, .away)
        c.timer(.start(seconds: 60, hue: 40, flags: []))
        c.sim.powerCycle()
        XCTAssertEqual(c.timer, .idle)
    }

    func testTimerHoldsReminders() {
        let c = make()
        c.write(.control, ControlOpcode.testReminder.encoded)
        c.timer(.start(seconds: 30, hue: 0, flags: []))
        XCTAssertTrue(c.sim.reminding, "stays without the flag")
        c.timer(.stop)
        c.timer(.start(seconds: 3600, hue: 0, flags: [.holdReminders]))
        XCTAssertFalse(c.sim.reminding, "dropped with it")
        c.run(3599, step: 1)
        XCTAssertFalse(c.sim.reminding)
        XCTAssertEqual(c.light.nextKind, .timer)
        c.run(2, step: 0.5)
        XCTAssertEqual(c.timer.phase, .ringing); XCTAssertFalse(c.sim.reminding)
        c.sim.pressButton(); c.run(1)
        XCTAssertTrue(c.sim.reminding, "it comes as soon as the timer is gone")
    }


    func alarm(_ id: UInt8, in minutes: Int, once: Bool = false, on: Bool = true, days: Weekdays = .everyDay, hue: UInt8 = 28) -> CoasterAlarm {
        CoasterAlarm(id: id, isOn: on, once: once, minute: UInt16((12 * 60 + minutes) % 1440), weekdays: days, hue: hue, pattern: .orbit)
    }
    func set(_ c: Client, _ alarms: CoasterAlarm...) { c.write(.alarms, CoasterAlarm.encoded(alarms)) }

    func testAlarmRingsAtItsMinute() {
        let c = make()
        c.noReminders()
        set(c, alarm(3, in: 2))
        XCTAssertEqual(try CoasterAlarm.list(data: c.read(.alarms)!), [alarm(3, in: 2)])
        c.run(1)
        XCTAssertEqual(c.light.nextKind, .alarm); XCTAssertEqual(Double(c.light.nextInMs), 119_500, accuracy: 500)
        c.forget()
        c.run(118.5)
        XCTAssertFalse(c.sim.isRinging)
        c.run(1)
        XCTAssertTrue(c.sim.isRinging)
        XCTAssertEqual(c.light.source, .alarmRinging); XCTAssertEqual(c.light.alarmID, 3)
        XCTAssertEqual(c.light.pattern, .orbit); XCTAssertEqual(c.light.look.hue, 28)
        XCTAssertEqual(c.timer, .idle, "an alarm is no timer")
        c.sim.pressButton()
        XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(c.sim.mode, .atDesk)
        c.run(2)
        XCTAssertEqual(c.light.nextKind, .drinkReminder, "tomorrow's alarm is further away than the reminder")
        c.run(120)
        XCTAssertFalse(c.sim.isRinging, "once a day")
    }

    func testOneOffAlarmSwitchesItselfOff() throws {
        let c = make()
        set(c, alarm(1, in: 1, once: true, days: []), alarm(2, in: 600))
        c.forget(); c.run(61)
        XCTAssertTrue(c.sim.isRinging)
        let told = try XCTUnwrap(c.all(.alarms).last)
        XCTAssertEqual(try CoasterAlarm.list(data: told.data).map(\.isOn), [false, true])
        c.timer(.stop)
        XCTAssertFalse(c.sim.isRinging, "stop silences an alarm too")
    }

    func testAlarmsThatMustNotRing() {
        var c = make()
        c.sim.pressButton()
        set(c, alarm(1, in: 1)); c.run(61)
        XCTAssertFalse(c.sim.isRinging, "not while away")
        c = make(timeSet: false)
        set(c, alarm(1, in: 1)); c.run(120)
        XCTAssertFalse(c.sim.isRinging, "not without a clock")
        XCTAssertNotEqual(c.light.nextKind, .alarm)
        c = make()
        set(c, alarm(1, in: 1, on: false), alarm(2, in: 1, days: .weekend)); c.run(90)
        XCTAssertFalse(c.sim.isRinging, "neither switched off nor on another day")
        c = make()
        let minute = Int(clock.date.timeIntervalSince1970 / 60) % 1440
        set(c, CoasterAlarm(id: 1, minute: UInt16((minute + 30) % 1440)))
        c.write(.time, TimeSync.encode(unix: UInt32(clock.date.timeIntervalSince1970) + 40 * 60, tzOffsetMin: 0))
        c.run(60)
        XCTAssertFalse(c.sim.isRinging, "a clock that jumps past it makes nobody jump")
    }

    func testTwoAlarmsAtTheSameMinute() {
        let c = make()
        set(c, alarm(8, in: 1), alarm(2, in: 1)); c.run(61)
        XCTAssertEqual(c.light.alarmID, 8, "the first in the list")
        c.sim.pressButton(); c.run(30)
        XCTAssertFalse(c.sim.isRinging, "and the other one is not made up for")
    }

    func testWhoeverRingsLaterTakesOver() {
        let c = make()
        c.timer(.start(seconds: 50, hue: 0, flags: []))
        set(c, alarm(1, in: 1)); c.run(55)
        XCTAssertEqual(c.timer.phase, .ringing)
        c.run(6)
        XCTAssertEqual(c.timer, .idle); XCTAssertEqual(c.light.alarmID, 1)
        c.sim.pressButton()
        XCTAssertFalse(c.sim.isRinging, "one tap ends both")
    }

    func testAJumpOfTheClockRingsOnlyWhatIsDueNow() {
        func alarms(_ minutes: UInt16...) -> [CoasterAlarm] { minutes.enumerated().map { CoasterAlarm(id: UInt8($0.offset), once: true, minute: $0.element) } }
        let monday = 4 * 1440
        var c = SimulatedAlarmClock()
        c.list = alarms(600, 630)
        XCTAssertNil(c.tick(minute: monday + 590, away: false).rings, "the first look only sets it going")
        let late = c.tick(minute: monday + 631, away: false)
        XCTAssertEqual(late.rings?.id, 1, "a minute late still rings, half an hour late does not")
        XCTAssertTrue(late.changed); XCTAssertEqual(c.list.map(\.isOn), [false, false], "but both had their turn")
        c = SimulatedAlarmClock(); c.list = alarms(600)
        _ = c.tick(minute: monday + 590, away: false)
        XCTAssertNil(c.tick(minute: monday + 602, away: false).rings)
        c = SimulatedAlarmClock(); c.list = [CoasterAlarm(id: 0, minute: 600)]
        _ = c.tick(minute: monday + 599, away: false)
        XCTAssertNotNil(c.tick(minute: monday + 600, away: false).rings)
        XCTAssertNil(c.tick(minute: monday + 599, away: false).rings)
        XCTAssertNil(c.tick(minute: monday + 600, away: false).rings, "a clock put right by a little rings nothing twice")
    }

    func testAlarmListIsTakenAsAWholeOrNotAtAll() {
        let c = make()
        set(c, alarm(1, in: 5))
        var bad = CoasterAlarm.encoded([alarm(2, in: 6), alarm(3, in: 7)])
        bad[9 + 8] = 9
        c.write(.alarms, bad)
        XCTAssertEqual(c.sim.alarms, [alarm(1, in: 5)])
    }


    let morning = LightLook(effect: .steady, hue: 20, saturation: 120, level: 80)
    let evening = LightLook(effect: .ember, hue: 10, saturation: 240, level: 40)
    func plan(remindersInFirst: Bool = true, second: Bool = true) -> LightPlan {
        LightPlan(isOn: true, periods: [LightPeriod(startMinute: 720, remindersOn: remindersInFirst, look: morning),
                                        LightPeriod(startMinute: 730, remindersOn: second, look: evening)],
                  alert: AlertLook(pattern: .ripple, hue: 200, saturation: 250, ownColour: true))
    }

    func testWithoutAPlanTheRingShowsTheDay() {
        let c = make()
        XCTAssertEqual(c.sim.plan, LightPlan())
        c.run(2)
        XCTAssertEqual(c.light.source, .gauge); XCTAssertNil(c.light.period)
        XCTAssertEqual(c.light.look, .gauge(hue: 140)); XCTAssertEqual(c.light.share, 0)
        c.sim.takeSip(holdingFor: 3); c.run(5)
        XCTAssertEqual(c.light.share, 1.0 / 16, accuracy: 0.001)
        XCTAssertEqual(c.light.nextKind, .drinkReminder)
        XCTAssertEqual(c.light.nextSpanMs, 3_600_000)
    }

    func testPeriodsFollowTheClock() {
        let c = make()
        c.write(.lightPlan, plan().encoded())
        XCTAssertEqual(try LightPlan(data: c.read(.lightPlan)!), plan())
        c.run(3)
        XCTAssertEqual(c.light.source, .plan); XCTAssertEqual(c.light.period, 0); XCTAssertEqual(c.light.look, morning)
        c.forget()
        c.run(597)
        let n = c.light
        XCTAssertEqual(n.period, 1); XCTAssertEqual(n.look, evening); XCTAssertEqual(n.before, morning)
        XCTAssertEqual(n.arrival, .flow); XCTAssertEqual(n.changedAtMs, n.coasterMs, "it begins to flow in right now")
        c.write(.lightPlan, LightPlan().encoded()); c.run(3)
        XCTAssertEqual(c.light.source, .gauge)
    }

    func testADayInTwelveParts() {
        let c = make()
        let long = LightPlan(isOn: true, periods: (UInt8(0)..<12).map { (i: UInt8) -> LightPeriod in
            let look = LightLook(effect: i % 2 == 0 ? .wave : .rainbow, hue: i * 20 + 3, saturation: 200 + i)
            return LightPeriod(startMinute: 720 + UInt16(i) * 2, look: look)
        })
        c.write(.lightPlan, long.encoded()); XCTAssertEqual(try LightPlan(data: c.read(.lightPlan)!), long)
        c.run(3)
        for i in 0..<12 {
            XCTAssertEqual(c.light.period, i); XCTAssertEqual(c.light.look, long.periods[i].look)
            c.write(.control, ControlOpcode.testReminder.encoded); c.run(2)
            XCTAssertEqual(c.light.source, .drinkReminder)
            XCTAssertEqual(c.light.look.hue, UInt8(i * 20 + 3), "an alert takes the colour of its period, of a rainbow the one it starts with")
            XCTAssertEqual(c.light.look.saturation, UInt8(200 + i))
            c.write(.lightPlan, long.encoded()); c.sim.pressButton(); c.run(118)
        }
    }

    func testAFingerOnEitherColourOfALightWithTwo() {
        for effect in [LightEffect.aurora, .ocean, .lava, .rain, .storm] {
            for second in [false, true] {
                let c = make()
                func look(_ v: Int) -> LightLook { LightLook(effect: effect, hue: second ? 90 : UInt8(v), hue2: second ? UInt8(v) : 200) }
                c.light(.preview(look(0))); c.run(2, step: 0.02)
                for i in 1...20 { c.light(.preview(look(i * 3))); c.run(0.04, step: 0.02) }
                XCTAssertEqual(c.light.look, look(60), "it keeps up"); XCTAssertEqual(c.light.before.effect, effect)
                XCTAssertLessThan(abs(Int(second ? c.light.before.hue2 : c.light.before.hue) - 60), 12, "\(effect) goes on from a light close to it")
                XCTAssertEqual(second ? c.light.before.hue : c.light.before.hue2, second ? 90 : 200)
            }
        }
    }

    func testAFingerOnTheColourOfARainbow() {
        let c = make()
        c.light(.preview(LightLook(effect: .rainbow, hue: 0))); c.run(2, step: 0.02)
        for i in 1...60 { c.light(.preview(LightLook(effect: .rainbow, hue: UInt8(i * 3)))); c.run(0.04, step: 0.02) }
        XCTAssertEqual(c.light.look, LightLook(effect: .rainbow, hue: 180), "it keeps up"); XCTAssertEqual(c.light.before.effect, .rainbow)
        XCTAssertLessThan(abs(Int(c.light.before.hue) - 180), 12, "and goes on from a rainbow close to it")
    }

    func testAPlanWithoutAClockShowsItsFirstPeriod() {
        let c = make(timeSet: false)
        var p = plan()
        p.periods[0].startMinute = 1000
        c.write(.lightPlan, p.encoded()); c.run(3)
        XCTAssertEqual(c.light.period, 0)
        c.syncClock(); c.run(1)
        XCTAssertEqual(c.light.period, 0, "12:00: the one from 16:40 yesterday")
        p.periods[1].startMinute = 700
        c.write(.lightPlan, p.encoded()); c.run(1)
        XCTAssertEqual(c.light.period, 1)
    }

    func testABadPlanIsRefusedAsAWhole() {
        let c = make()
        c.write(.lightPlan, plan().encoded()); c.forget()
        var bad = plan().encoded()
        bad[8 + 10 + 7] = 101
        c.write(.lightPlan, bad)
        c.write(.lightPlan, plan().encoded().dropLast())
        XCTAssertEqual(c.sim.plan, plan())
        XCTAssertEqual(c.all(.lightPlan).last?.data, plan().encoded(), "it says what it kept")
    }

    func testAPeriodWithoutRemindersIsQuiet() {
        let c = make()
        c.write(.control, ControlOpcode.testReminder.encoded); c.run(2)
        XCTAssertEqual(c.light.source, .drinkReminder)
        c.write(.lightPlan, plan(remindersInFirst: false).encoded()); c.run(1)
        XCTAssertFalse(c.sim.reminding, "one that was on ends")
        XCTAssertNil(c.light.nextKind)
        var s = c.sim.cfg
        s.intervalMin = 5; c.write(.settings, s.encoded())
        c.run(590)
        XCTAssertFalse(c.sim.reminding, "none in ten minutes")
        c.run(20)
        XCTAssertFalse(c.sim.reminding, "the next period starts with a fresh interval")
        XCTAssertEqual(c.light.nextKind, .drinkReminder)
        XCTAssertEqual(Double(c.light.nextInMs), 290_000, accuracy: 12_000)
        c.run(300)
        XCTAssertTrue(c.sim.reminding)
        XCTAssertEqual(c.light.pattern, .ripple); XCTAssertEqual(c.light.look.hue, 200, "the plan's own alert colour")
    }

    func testPreviewEndsByItself() {
        let c = make(); c.run(3)
        let red = LightLook(effect: .steady, hue: 0, saturation: 255, level: 60)
        c.light(.preview(red))
        XCTAssertEqual(c.light.source, .live); XCTAssertEqual(c.light.look, red); XCTAssertEqual(c.light.arrival, .quick)
        c.run(8); c.light(.preview(red)); c.run(9)
        XCTAssertEqual(c.light.source, .live, "ten seconds after the last one, not the first")
        c.run(1.5)
        XCTAssertEqual(c.light.source, .gauge); XCTAssertEqual(c.light.before, red)
        XCTAssertEqual(c.light.arrival, .flow)
    }

    func testHolds() {
        let url = tempURL("sim.json"), c = make(stateURL: url)
        c.noReminders()
        c.write(.lightPlan, plan().encoded()); c.run(3)
        let lamp = LightLook(effect: .steady, hue: 30, saturation: 90, level: 100)
        c.light(.untilNextPeriod(lamp)); c.run(60)
        XCTAssertEqual(c.light.look, lamp); XCTAssertEqual(c.light.source, .live)
        c.run(600)
        XCTAssertEqual(c.light.look, evening, "the next period ends it")
        c.light(.always(lamp)); c.run(86_400 / 24, step: 60)
        XCTAssertEqual(c.light.look, lamp)
        c.sim.powerCycle(); c.run(3)
        XCTAssertEqual(c.light.look, lamp, "kept through a power cut")
        c.light(.untilNextPeriod(evening)); c.sim.powerCycle(); c.syncClock(); c.run(3)
        XCTAssertEqual(c.light.source, .plan, "this one is not")
        c.light(.always(lamp)); c.sim.stop()
        let again = make(stateURL: url); again.run(3)
        XCTAssertEqual(again.light.look, lamp, "and through the app's restart")
        again.light(.plan); again.run(3)
        XCTAssertEqual(again.light.source, .plan)
    }

    func testAwayIsDarkExceptForAPreview() {
        let c = make()
        let lamp = LightLook(effect: .steady, hue: 30, saturation: 90, level: 100)
        c.sim.pressButton(); c.run(3)
        c.light(.always(lamp)); c.run(3)
        XCTAssertEqual(c.light.source, .dark); XCTAssertTrue(c.light.look.isDark)
        c.light(.preview(lamp))
        c.run(2)
        XCTAssertEqual(c.light.source, .live)
        c.run(12)
        XCTAssertEqual(c.light.source, .dark)
        c.light(.always(lamp)); c.sim.pressButton(); c.run(3)
        XCTAssertEqual(c.light.look, lamp, "it was kept and shows now")
    }

    func testLightNowIsSentEveryFiveSecondsAndCountsOn() throws {
        let c = make(); c.run(3); c.forget()
        c.run(60)
        let list = try c.all(.lightNow).map { try LightNow(data: $0.data) }
        XCTAssertEqual(list.count, 12)
        for (a, b) in zip(list, list.dropFirst()) { XCTAssertEqual(b.coasterMs - a.coasterMs, 5000) }
        for (n, sent) in zip(list, c.all(.lightNow)) { XCTAssertEqual(Double(n.coasterMs) / 1000, sent.at.timeIntervalSince(clock.date) + 63, accuracy: 0.01) }
    }

    func testNothingJumpsWhenLightsFollowQuickly() throws {
        let c = make(); c.run(3); c.forget()
        c.write(.lightPlan, plan().encoded())
        c.timer(.start(seconds: 1, hue: 90, flags: []))
        c.run(6, step: 0.05)
        let list = try c.all(.lightNow).map { try LightNow(data: $0.data) }
        var last = try XCTUnwrap(list.first)
        for n in list.dropFirst() where n.changedAtMs != last.changedAtMs {
            XCTAssertEqual(n.before, last.look, "a light always starts from the one that was on")
            let length = last.source.isAlert ? 300 : 1200
            XCTAssertGreaterThanOrEqual(Int(n.changedAtMs) - Int(last.changedAtMs), length)
            last = n
        }
        XCTAssertEqual(list.last?.source, .timerRinging)
    }


    func op(_ c: Client, _ op: ControlOpcode) { c.write(.control, op.encoded) }

    func testOnAndOff() {
        let c = make()
        op(c, .turnOff)
        XCTAssertEqual(c.status.mode, .away); XCTAssertEqual(c.sim.awayReason, .app)
        c.run(4000, step: 5)
        XCTAssertFalse(c.sim.reminding)
        op(c, .turnOn)
        XCTAssertEqual(c.status.mode, .atDesk)
        c.run(10)
        XCTAssertFalse(c.sim.reminding, "the reminder clock starts afresh")
        op(c, .turnOff); c.sim.pressButton()
        XCTAssertEqual(c.sim.awayReason, .atDesk, "a tap brings it back too")
    }

    func testOffUntilBack() {
        let c = make()
        op(c, .offUntilBack)
        XCTAssertEqual(c.sim.awayReason, .untilBack)
        c.run(60)
        XCTAssertEqual(c.status.mode, .away, "the phone that is connected now does not count")
        c.sim.inRange = false; c.run(600)
        XCTAssertEqual(c.sim.mode, .away)
        c.sim.inRange = true
        XCTAssertEqual(c.status.mode, .atDesk)
        op(c, .turnOff); c.sim.inRange = false; c.run(5); c.sim.inRange = true
        XCTAssertEqual(c.status.mode, .away)
    }

    func testPresence() {
        let c = make()
        c.write(.presence, CoasterPresence(enabled: true, minutes: 2).encoded())
        XCTAssertEqual(c.read(.presence), Data([1, 2]))
        c.run(600)
        XCTAssertEqual(c.sim.mode, .atDesk, "never while a phone is connected")
        c.sim.inRange = false
        c.run(119); XCTAssertEqual(c.sim.mode, .atDesk)
        c.run(2); XCTAssertEqual(c.sim.mode, .away); XCTAssertEqual(c.sim.awayReason, .presence)
        c.sim.inRange = true
        XCTAssertEqual(c.status.mode, .atDesk, "back with the phone")

        c.sim.inRange = false; c.run(130)
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .atDesk)
        c.run(600)
        XCTAssertEqual(c.sim.mode, .atDesk, "and it does not leave again until a phone has been there")
        c.sim.pressButton()
        c.sim.inRange = true
        XCTAssertEqual(c.sim.mode, .away, "away by hand is no business of the phone")
    }

    func testPresenceWaitsForATimerAndForAFirstPhone() {
        let c = make()
        c.write(.presence, CoasterPresence(enabled: true, minutes: 1).encoded())
        c.timer(.start(seconds: 600, hue: 0, flags: []))
        c.sim.inRange = false; c.run(599)
        XCTAssertEqual(c.sim.mode, .atDesk, "somebody waits for this timer")
        c.sim.powerCycle(); c.run(600)
        XCTAssertEqual(c.sim.mode, .atDesk, "since the power came back no phone has been there")
    }


    func testNameIsKept() {
        let url = tempURL("sim.json"), c = make(stateURL: url)
        XCTAssertEqual(c.read(.identity), Data("Coaster".utf8)); XCTAssertEqual(c.sim.displayName, "Demo coaster")
        c.write(.identity, Data("Kitchen".utf8))
        c.write(.identity, Data("a\nb".utf8)); c.write(.identity, Data(repeating: 0x61, count: 21)); c.write(.identity, Data())
        XCTAssertEqual(c.read(.identity), Data("Kitchen".utf8)); XCTAssertEqual(c.sim.displayName, "Kitchen")
        c.sim.stop()
        XCTAssertEqual(make(stateURL: url).sim.displayName, "Kitchen")
    }

    func testSipsElsewhereCountTowardsTheRingButNotTheStatus() {
        let c = make(), today = CoasterSharedDay.localDay(of: clock.date, timeZone: .gmt)
        c.write(.sharedDay, CoasterSharedDay(localDay: today, sipsElsewhere: 8).encoded()); c.run(2)
        XCTAssertEqual(c.status.drinksToday, 0)
        XCTAssertEqual(c.light.share, 0.5, accuracy: 0.001)
        c.write(.sharedDay, CoasterSharedDay(localDay: today, sipsElsewhere: 20).encoded()); c.run(1)
        XCTAssertNotEqual(c.light.source, .goalParty, "a number from the phone starts no party")
        c.write(.sharedDay, CoasterSharedDay(localDay: today, sipsElsewhere: 15).encoded()); c.run(1)
        c.sim.takeSip(holdingFor: 3); c.run(4)
        XCTAssertEqual(c.light.source, .goalParty, "the sip that completes the goal does")
        c.run(6)
        XCTAssertEqual(c.light.source, .gauge)
        XCTAssertEqual(c.light.arrival, .after(.goalParty))
        c.write(.sharedDay, CoasterSharedDay(localDay: today - 1, sipsElsewhere: 15).encoded()); c.run(1)
        XCTAssertEqual(c.sim.sipsElsewhere, 0, "yesterday's number")
    }


    func send(_ c: Client, _ command: NetworkCommand) { c.write(.network, command.encoded()) }
    let key = Data(repeating: 7, count: 32)

    func testScan() throws {
        let c = make(); c.forget()
        send(c, .scan); c.run(5)
        let found = try c.all(.network).compactMap { p -> NetworkFound? in if case .found(let f) = try NetworkMessage(data: p.data) { return f } else { return nil } }
        XCTAssertEqual(found.map(\.ssid), ["Home Wi-Fi", "Office", "Office staff", "Guest", "Printer setup"])
        XCTAssertEqual(found.map(\.index), Array(0..<5)); XCTAssertEqual(Set(found.map(\.count)), [5])
        XCTAssertEqual(found.map(\.rssi), found.map(\.rssi).sorted(by: >), "strongest first")
        XCTAssertFalse(found[2].canJoin); XCTAssertFalse(found[3].needsPassword)
        c.sim.removeNetworksAround(); c.forget()
        send(c, .scan); c.run(5)
        XCTAssertEqual(try NetworkMessage(data: try XCTUnwrap(c.all(.network).last).data), .found(NetworkFound(index: 0, count: 0, rssi: 0, needsPassword: false, ssid: "")))
    }

    func testJoiningNeedsOneTapThatDoesNothingElse() {
        let c = make()
        send(c, .joinWiFi(ssid: "Home Wi-Fi", password: "12345678")); c.run(5)
        XCTAssertTrue(c.network.waitingForButton); XCTAssertEqual(c.network.phase, .off); XCTAssertFalse(c.network.wifiSaved)
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .atDesk)
        XCTAssertFalse(c.network.waitingForButton); XCTAssertEqual(c.network.phase, .joiningWiFi)
        send(c, .setRelay(RelayAddress(host: "relay.example.org"), key: key))
        XCTAssertFalse(c.network.waitingForButton)
        c.run(10)
        XCTAssertEqual(c.network, NetworkState(phase: .online, rssi: -48, wifiSaved: true, relaySaved: true, ssid: "Home Wi-Fi"))
        send(c, .setRelay(RelayAddress(host: "refused.example.org"), key: key))
        XCTAssertTrue(c.network.waitingForButton)
        c.sim.pressButton(); c.run(5)
        XCTAssertEqual(c.network.phase, .relayRefused)
        send(c, .setRelay(RelayAddress(host: "unreachable.example.org"), key: key)); c.sim.pressButton(); c.run(5)
        XCTAssertEqual(c.network.phase, .relayUnreachable)
    }

    func testNobodyTapsTheButton() {
        let c = make()
        send(c, .joinWiFi(ssid: "Home Wi-Fi", password: "12345678")); c.run(59)
        XCTAssertTrue(c.network.waitingForButton)
        c.forget(); c.run(2)
        XCTAssertFalse(c.network.waitingForButton); XCTAssertFalse(c.network.wifiSaved)
        XCTAssertEqual(c.all(.network).count, 1, "the app hears that it is over")
        c.sim.pressButton()
        XCTAssertEqual(c.sim.mode, .away, "the tap means what it always means again")
    }

    func testWhatGoesWrongWhenJoining() {
        func join(_ ssid: String, _ password: String) -> NetworkState {
            let c = make()
            send(c, .joinWiFi(ssid: ssid, password: password)); c.sim.pressButton(); c.run(10)
            return c.network
        }
        XCTAssertEqual(join("Home Wi-Fi", "wrongpass").phase, .wrongPassword)
        XCTAssertEqual(join("Home Wi-Fi", "").phase, .wrongPassword)
        XCTAssertEqual(join("Office staff", "12345678").phase, .wrongPassword, "asks for a user name")
        XCTAssertEqual(join("Somewhere else", "12345678").phase, .networkNotFound)
        XCTAssertEqual(join("Guest", "").phase, .reachingRelay, "joined, no relay yet")
    }

    func testSwitchingOffAndForgetting() {
        let c = make()
        send(c, .joinWiFi(ssid: "Office", password: "12345678")); c.sim.pressButton()
        send(c, .setRelay(RelayAddress(host: "relay.example.org"), key: key)); c.run(10)
        send(c, .enable(false))
        XCTAssertEqual(c.network, NetworkState(phase: .off, wifiSaved: true, relaySaved: true, ssid: "Office"), "off, details kept")
        send(c, .enable(true)); c.run(10)
        XCTAssertEqual(c.network.phase, .online)
        send(c, .forget); c.run(5)
        XCTAssertEqual(c.network.phase, .online, "not without a tap")
        c.sim.pressButton()
        XCTAssertEqual(c.network, NetworkState())
        XCTAssertEqual(c.sim.networksAround.count, 5)
    }

    func testSecretsAreNeverKept() throws {
        let url = tempURL("sim.json"), c = make(stateURL: url)
        send(c, .joinWiFi(ssid: "Office", password: "verysecretword")); c.sim.pressButton()
        send(c, .setRelay(RelayAddress(host: "relay.example.org", user: "someone", password: "othersecret"), key: Data(repeating: 0x5A, count: 32)))
        c.run(10); c.sim.stop()
        let kept = try String(contentsOf: url, encoding: .utf8)
        for secret in ["verysecretword", "othersecret", "someone", "relay.example.org", Data(repeating: 0x5A, count: 30).base64EncodedString()] {
            XCTAssertFalse(kept.contains(secret), secret)
        }
        let again = make(stateURL: url)
        again.run(10)
        XCTAssertEqual(again.network.phase, .online, "and yet it comes back online after a restart")
    }


    func testOutOfRangeAndBack() {
        let c = make()
        XCTAssertEqual(c.states, [.connected])
        c.sim.takeSip(holdingFor: 3); c.run(4)
        c.sim.inRange = false
        XCTAssertEqual(c.states, [.connected, .connecting], "it waits, as a real link does")
        XCTAssertNil(c.read(.status)); XCTAssertNotNil(c.write(.control, Data([3])))
        c.forget()
        c.sim.takeSip(holdingFor: 3); c.run(30)
        XCTAssertTrue(c.packets.isEmpty, "nobody hears it")
        XCTAssertEqual(c.sim.drinksToday, 2, "but it counts on")
        c.sim.inRange = true
        XCTAssertEqual(c.states, [.connected])
        XCTAssertEqual(c.status.drinksToday, 2)
        c.sim.stop()
        c.sim.inRange = false; c.sim.inRange = true
        XCTAssertEqual(c.states, [.connected, .idle], "a session that was stopped stays stopped")
    }

    func testStartedOutOfRange() {
        let c = make(connected: false)
        c.sim.inRange = false
        c.sim.start()
        XCTAssertEqual(c.states, [.connecting])
        c.sim.inRange = true
        XCTAssertEqual(c.states, [.connecting, .connected])
    }

    func testCatchesUpAfterAPause() throws {
        let c = make()
        c.sim.personActive = true
        c.timer(.start(seconds: 600, hue: 0, flags: [.buzz]))
        set(c, alarm(1, in: 30, once: true))
        c.forget()
        clock.date += 3 * 3600
        c.sim.tick()
        XCTAssertTrue(c.effects.isEmpty, "no noise about things long past")
        XCTAssertEqual(c.timer, .idle); XCTAssertFalse(c.sim.isRinging)
        XCTAssertFalse(c.sim.alarms[0].isOn)
        XCTAssertGreaterThan(c.sim.drinksToday, 3); XCTAssertLessThan(c.sim.drinksToday, 30)
        let times = c.sim.log.map(\.t)
        XCTAssertEqual(times, times.sorted())
        XCTAssertGreaterThan(times.last! - times.first!, 3600, "spread over the time, not all at once")
        XCTAssertLessThanOrEqual(Double(times.last!), clock.date.timeIntervalSince1970)
        XCTAssertEqual(c.all(.status).count, 1, "one word about it all")
        XCTAssertEqual(c.status.drinksToday, UInt16(c.sim.drinksToday))
        XCTAssertEqual(try LightNow(data: XCTUnwrap(c.all(.lightNow).last).data).coasterMs, UInt32(3 * 3600 * 1000))
    }

    func testCatchesUpOverNight() {
        let c = make()
        c.sim.personActive = true
        clock.date += 20 * 3600
        c.sim.tick()
        let night = c.sim.log.filter { let h = $0.t / 3600 % 24; return h >= 23 || h < 8 }
        XCTAssertEqual(night.count, 0, "nobody drinks at night")
        XCTAssertLessThan(c.sim.drinksToday, 3, "a new day has begun")
    }

    func testATimerThatEndsDuringAShortPauseStillRings() {
        let c = make()
        c.timer(.start(seconds: 300, hue: 0, flags: [.buzz])); c.forget()
        clock.date += 330
        c.sim.tick()
        XCTAssertEqual(c.timer.phase, .ringing)
        c.run(15)
        XCTAssertEqual(c.effects.map(\.effect), [.chirp(loudness: 100)], "at its next turn, 40 s after it began")
    }


    func testSeveralAreDifferentAndDoNotTouchEachOther() {
        let clock = clock
        var blue = CoasterSettings(); blue.hue = 160; blue.goalSips = 10
        let a = SimulatedCoaster(live: false, seed: 1, name: "Office", settings: blue, timeZone: .gmt, now: { clock.date })
        let b = SimulatedCoaster(live: false, seed: 2, name: "Home", timeZone: .gmt, now: { clock.date })
        a.personActive = false; b.personActive = false
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual([a.displayName, b.displayName], ["Office", "Home"])
        XCTAssertEqual([a.cfg.hue, b.cfg.hue], [160, 140]); XCTAssertEqual(a.cfg.goalSips, 10)
        XCTAssertNotEqual(a.log, b.log)
        let ca = Client(a, clock), cb = Client(b, clock)
        a.start(); b.start(); ca.syncClock(); cb.syncClock()
        let had = b.drinksToday
        ca.timer(.start(seconds: 60, hue: 1, flags: [])); a.pressButton(); a.takeSip()
        XCTAssertEqual(cb.timer, .idle); XCTAssertEqual(b.mode, .atDesk); XCTAssertTrue(b.bottlePresent); XCTAssertEqual(b.drinksToday, had)
        a.inRange = false
        XCTAssertTrue(b.isLinked)
    }

    func testBackstoryIsBelievableAndTheSameEveryTime() {
        let zone = TimeZone(secondsFromGMT: -7 * 3600)!
        let now = clock.date
        let all = Backstory.sips(days: 84, seed: 5, goal: 16, now: now, timeZone: zone)
        XCTAssertEqual(all, Backstory.sips(days: 84, seed: 5, goal: 16, now: now, timeZone: zone))
        XCTAssertNotEqual(all, Backstory.sips(days: 84, seed: 6, goal: 16, now: now, timeZone: zone))
        XCTAssertEqual(Array(all.suffix(200)), Array(Backstory.sips(days: 40, seed: 5, goal: 16, now: now, timeZone: zone).suffix(200)), "a day does not depend on how many come before it")
        let later = Backstory.sips(days: 85, seed: 5, goal: 16, now: now.addingTimeInterval(86_400), timeZone: zone)
        XCTAssertEqual(later.filter { Double($0.t) <= now.timeIntervalSince1970 }, all)

        XCTAssertTrue(zip(all, all.dropFirst()).allSatisfy { $0.t < $1.t })
        XCTAssertTrue(all.allSatisfy { Double($0.t) <= now.timeIntervalSince1970 && $0.liftMs >= 2000 })
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let days = Dictionary(grouping: all) { calendar.startOfDay(for: Date(timeIntervalSince1970: Double($0.t))) }
        let work = days.filter { !calendar.isDateInWeekend($0.key) && !calendar.isDate($0.key, inSameDayAs: now) }.map(\.value.count)
        let perWorkday = Double(work.reduce(0, +)) / Double(60 - 1), weekend = days.filter { calendar.isDateInWeekend($0.key) }.map(\.value.count)
        let perWeekendDay = Double(weekend.reduce(0, +)) / 24
        XCTAssertGreaterThan(perWorkday, 10); XCTAssertLessThan(perWorkday, 22)
        XCTAssertLessThan(perWeekendDay, perWorkday / 2)
        XCTAssertGreaterThan(Set(work).count, 6, "no two weeks alike")
        let hours = all.map { calendar.component(.hour, from: Date(timeIntervalSince1970: Double($0.t))) }
        XCTAssertTrue(hours.allSatisfy { (8..<24).contains($0) })
        XCTAssertTrue(Backstory.sips(days: 0, seed: 1, now: now).isEmpty)
    }

    func testEveryPacketMakesAPicture() {
        let clock = Clock(), now = clock
        let sim = SimulatedCoaster(live: false, seed: 9, seedHistory: false, timeZone: .gmt, now: { now.date })
        sim.personActive = false
        let c = Client(sim, clock)
        sim.start(); c.syncClock(); c.noReminders()
        func ring() -> [RingModel.LED] {
            let last = c.all(.lightNow).last!, p = try! LightNow(data: last.data)
            return LightEngine.frame(p, at: Double(p.coasterMs) + clock.date.timeIntervalSince(last.at) * 1000)
        }
        func lit() -> Int { let f = ring(), top = f.map(\.level).max()!; return f.filter { $0.level > top * 0.6 }.count }
        c.run(3)
        XCTAssertEqual(Set(ring().map(\.level)).count, 1, "no sip yet: only the faint rest")
        c.timer(.start(seconds: 160, hue: 64, flags: [])); c.run(82, step: 0.1)
        XCTAssertEqual(ring().count, 16); XCTAssertEqual(lit(), 8, "half of the time is left")
        XCTAssertEqual(ring()[0].hue, 0.25, accuracy: 0.02)
        c.run(75, step: 0.1); XCTAssertEqual(c.timer.phase, .running)
        XCTAssertEqual(lit(), 1, "the last seconds: one light, still on")
        c.timer(.stop); c.write(.control, Data([ControlOpcode.turnOff.rawValue])); c.run(3)
        XCTAssertEqual(ring().map(\.level).max(), 0, "off is dark")
        c.write(.control, Data([ControlOpcode.turnOn.rawValue]))
        for effect in LightEffect.allCases {
            c.light(.always(LightLook(effect: effect, hue: 200, level: 80))); c.run(3)
            for (data, _) in c.all(.lightNow) {
                let p = try! LightNow(data: data)
                for later in [0.0, 400, 5000] {
                    let f = LightEngine.frame(p, at: Double(p.coasterMs) + later)
                    XCTAssertTrue(f.count == 16 && f.allSatisfy { $0.level.isFinite && (0...1).contains($0.level) && $0.hue.isFinite }, "\(p)")
                }
            }
            XCTAssertEqual(ring().contains { $0.level > 0 }, effect != .dark, "\(effect)")
            c.forget()
        }
    }

    func testAnAppCanHaveTheOlderSipsToo() {
        let clock = clock
        let sim = SimulatedCoaster(live: false, seed: 5, historyDays: 90, timeZone: .gmt, now: { clock.date })
        let all = Backstory.sips(days: 90, seed: 5, goal: Int(sim.cfg.goalSips), now: clock.date, timeZone: .gmt)
        let history = HistoryStore(fileURL: nil)
        history.merge(all)
        let session = CoasterSession(transport: sim, history: history, now: { clock.date }, timeZone: { .gmt })
        session.start()
        XCTAssertGreaterThan(all.count, 500)
        XCTAssertEqual(history.records.count, all.count, "what the coaster still holds of them is not counted twice")
        session.stop()
    }


    func testLiveItConnectsRingsAndMovesItsLightByItself() {
        let sim = SimulatedCoaster(seed: 3, seedHistory: false), clock = Clock()
        sim.personActive = false
        let c = Client(sim, clock)
        func wait(_ seconds: TimeInterval, until done: @escaping () -> Bool) -> TimeInterval {
            let start = Date(), found = expectation(description: "wait")
            var isDone = false
            let look = MainSchedule.every(0.005) { if !isDone, done() { isDone = true; found.fulfill() } }
            self.wait(for: [found], timeout: seconds)
            look.invalidate()
            return Date().timeIntervalSince(start)
        }
        sim.start()
        XCTAssertEqual(c.states, [.connecting])
        _ = wait(3) { c.states == [.connecting, .connected] }
        XCTAssertTrue(c.light.source == .gauge)
        let linked = Date()
        _ = wait(3) { Date().timeIntervalSince(linked) > 1.3 }
        c.light(.preview(LightLook(hue: 200)))
        XCTAssertLessThan(wait(3) { c.light.source == .live }, 0.25, "it does not wait for the next half second")
        c.timer(.start(seconds: 1, hue: 0, flags: [.buzz]))
        XCTAssertEqual(wait(4) { c.timer.phase == .ringing }, 1, accuracy: 0.2)
        _ = wait(1) { !c.effects.isEmpty }
        sim.pressButton()
        XCTAssertEqual(c.timer, .idle)
        sim.inRange = false
        XCTAssertFalse(sim.isLinked)
        sim.inRange = true
        _ = wait(3) { sim.isLinked }
        sim.stop()
        XCTAssertEqual(c.states.last, .idle)
    }

    func testTheCoasterKeepsOnlyTheNewestSips() {
        let clock = clock
        let sim = SimulatedCoaster(live: false, seed: 5, historyDays: 60, timeZone: .gmt, now: { clock.date })
        XCTAssertEqual(sim.log.count, CoasterProtocol.logCapacity)
        XCTAssertEqual(sim.log, Array(Backstory.sips(days: 60, seed: 5, now: clock.date, timeZone: .gmt).suffix(256)))
        XCTAssertTrue(SimulatedCoaster(live: false, seed: 5, historyDays: 0, timeZone: .gmt, now: { clock.date }).log.isEmpty)
    }

    func testAStateFileFromTheMacAppStillLoads() throws {
        let url = tempURL("demo-coaster.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var cfg = CoasterSettings(); cfg.hue = 77; cfg.psEmpty = 310; cfg.psBottle = 2680
        let old: [String: Any] = ["settings": cfg.encoded().base64EncodedString(), "log": [[1_797_900_000, 4000, 0]], "drinksToday": 3, "dayStamp": 20_809, "away": true]
        try JSONSerialization.data(withJSONObject: old).write(to: url)
        let c = make(stateURL: url)
        XCTAssertEqual(c.sim.cfg.hue, 77); XCTAssertEqual(c.sim.log.count, 1); XCTAssertEqual(c.sim.drinksToday, 3)
        XCTAssertEqual(c.sim.mode, .away); XCTAssertEqual(c.sim.awayReason, .button)
        XCTAssertEqual(c.sim.plan, LightPlan()); XCTAssertEqual(c.sim.displayName, "Demo coaster")
    }

    func testTheOlderModelHasNoneOfIt() {
        let clock = clock
        let sim = SimulatedCoaster(model: .original, live: false, seed: 1, now: { clock.date }), c = Client(sim, clock)
        sim.start()
        for ch in CoasterCharacteristic.newer { XCTAssertFalse(sim.supports(ch)); XCTAssertNotNil(c.write(ch, Data([1]))); XCTAssertNil(c.read(ch)) }
        c.write(.control, ControlOpcode.turnOff.encoded)
        XCTAssertEqual(sim.mode, .atDesk, "an opcode it does not know")
    }

    func testALongLiftIsNoSip() {
        let c = make()
        c.run(1800); c.sim.liftForLong(); c.run(1000)
        XCTAssertTrue(c.sim.bottlePresent)
        XCTAssertEqual(c.sim.drinksToday, 0)
        XCTAssertLessThan(c.status.sinceDrinkS, 1000, "but the reminder clock starts afresh")
    }


    func testACommandRightAfterALongPause() {
        for act in [{ $0.pressButton() }, { $0.write(.presence, Data([1, 9])) { _ in } }, { $0.takeSip() }, { $0.powerCycle() }, { $0.holdButtonTenSeconds() }] as [(SimulatedCoaster) -> Void] {
            let clock = Clock()
            let sim = SimulatedCoaster(live: false, seed: 1, seedHistory: false, timeZone: .gmt, now: { clock.date })
            sim.personActive = false
            sim.start()
            sim.write(.timer, TimerCommand.start(seconds: 900, hue: 1, flags: []).encoded()) { _ in }
            clock.date += 400
            act(sim)
            clock.date += 1
            sim.tick()
            clock.date += 400
            sim.tick()
            XCTAssertTrue(sim.isLinked)
            sim.stop()
        }
    }

    func testTheDevicesClockIsNotThePretendCoasters() throws {
        for ahead in [-7200.0, -3, 5, 7200] {
            let clock = Clock()
            var offset = 1000.0, timer = CoasterTimer.idle, light: LightNow?
            let sim = SimulatedCoaster(live: false, seed: 1, seedHistory: false, timeZone: .gmt, now: { clock.date }, clockOffset: { offset })
            sim.personActive = false
            sim.onEvent = { event in
                if case .notify(.timer, let d) = event, let t = try? CoasterTimer(data: d) { timer = t }
                if case .notify(.lightNow, let d) = event { light = try? LightNow(data: d) }
            }
            sim.start()
            sim.write(.timer, TimerCommand.start(seconds: 600, hue: 1, flags: []).encoded()) { _ in }
            for _ in 0..<20 { clock.date += 0.5; sim.tick() }
            XCTAssertEqual(timer.remaining, 590, accuracy: 0.6)
            let before = try XCTUnwrap(light).coasterMs
            clock.date += ahead; offset += ahead
            for _ in 0..<20 { clock.date += 0.5; sim.tick() }
            XCTAssertEqual(timer.phase, .running); XCTAssertEqual(timer.remaining, 580, accuracy: 0.6, "set by \(ahead)")
            XCTAssertEqual(Double(try XCTUnwrap(light).coasterMs) - Double(before), 10_000, accuracy: 600)
            sim.stop()
        }
    }
}
