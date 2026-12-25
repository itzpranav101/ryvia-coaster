import CoasterKit
import Foundation
import QuartzCore
import Testing
import simd
@testable import Coaster

private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }

@Suite struct WordsForTime {
    @Test func countdownRoundsUp() {
        #expect(Times.countdown(1458) == "24:18")
        #expect(Times.countdown(0.2) == "0:01")
        #expect(Times.countdown(0) == "0:00")
        #expect(Times.countdown(-5) == "0:00")
        #expect(Times.countdown(3599.4) == "1:00:00")
        #expect(Times.countdown(5058) == "1:24:18")
    }
    @Test func spans() {
        #expect(Times.span(minutes: 45) == "45 min"); #expect(Times.span(minutes: 60) == "1 h"); #expect(Times.span(minutes: 80) == "1 h 20 min")
        #expect(Times.count(1, "sip") == "1 sip"); #expect(Times.count(0, "sip") == "0 sips")
    }
    @Test func minutesWrapRoundMidnight() { #expect(Times.clock(minute: 1500) == Times.clock(minute: 60)); #expect(Times.clock(minute: -60) == Times.clock(minute: 1380)) }
}

@Suite struct TurningTheShell {
    private func dial(_ k: Dial.Kind) -> Dial { let d = Dial(); d.kind = k; d.minutes = 25; d.alarmMinute = 15 * 60; return d }

    @Test func aFullTurnIsAnHour() {
        let d = dial(.timer); d.beginTurn()
        var shell: Float = 0; for _ in 0..<360 { shell += d.turn(by: 1.0 / 360).shell }
        #expect(d.minutes == 85); #expect(abs(shell - 2 * .pi) < 0.01)
    }
    @Test func smallMovementsAddUp() {
        let d = dial(.timer); d.beginTurn()
        for _ in 0..<1000 { _ = d.turn(by: 1.0 / 6000) }
        #expect(d.minutes == 35)
    }
    @Test func theTimerStopsAtBothEnds() {
        let d = dial(.timer); d.beginTurn()
        for _ in 0..<600 { _ = d.turn(by: 0.01) }; #expect(d.minutes == Dial.most)
        for _ in 0..<1200 { _ = d.turn(by: -0.01) }; #expect(d.minutes == 1)
        _ = d.turn(by: 4.0 / 60); #expect(d.minutes == 5)
    }
    @Test func theShellHardlyMovesAtTheStop() {
        let d = dial(.timer); d.minutes = Dial.most; d.beginTurn()
        let moved = Double(abs(d.turn(by: 0.1).shell)); #expect(moved < 0.126)
    }
    @Test func aTurnIsTwelveHoursOnTheAlarm() {
        let d = dial(.alarm); d.beginTurn()
        for _ in 0..<720 { _ = d.turn(by: 1.0 / 720) }; #expect(d.alarmMinute == 3 * 60)
        #expect(d.alarmMinute % 5 == 0)
        for _ in 0..<720 { _ = d.turn(by: -1.0 / 720) }; #expect(d.alarmMinute == 15 * 60)
    }
    @Test func alarmsGoRoundMidnight() {
        let d = dial(.alarm); d.alarmMinute = 23 * 60 + 55; d.beginTurn(); _ = d.turn(by: 5.0 / 720); #expect(d.alarmMinute == 0)
        d.beginTurn(); _ = d.turn(by: -5.0 / 720); #expect(d.alarmMinute == 23 * 60 + 55)
    }
    @Test func theDiscSaysWhatWillHappen() {
        let d = dial(.timer), t = day(2026, 12, 24, 15, 20)
        #expect(d.disc(now: t).big == "25:00"); #expect(d.disc(now: t).small.contains(Times.clock(day(2026, 12, 24, 15, 45))))
        d.minutes = 90; #expect(d.disc(now: t).big == "1:30:00")
        d.kind = .alarm; d.alarmMinute = 16 * 60; #expect(d.disc(now: t).small.contains("40 min from now"))
        d.alarmMinute = 15 * 60; #expect(d.disc(now: t).small.contains("23 h 40 min from now"))
    }
}

@Suite struct TheDayRibbon {
    @Test func everyIdeaCoversTheWholeDay() {
        for idea in LightIdea.all {
            let r = LightPlan(isOn: true, periods: idea.periods).ribbon(on: day(2026, 12, 24))
            #expect(r.first?.from == 0, "\(idea.name)"); #expect(r.last?.to == 1440, "\(idea.name)")
            for (a, b) in zip(r, r.dropFirst()) { #expect(a.to == b.from, "\(idea.name)"); #expect(a.period != b.period, "\(idea.name)") }
        }
    }
    @Test func theNightBeforeRunsOn() {
        let r = LightPlan(isOn: true, periods: LightIdea.all[0].periods).ribbon(on: day(2026, 12, 24))
        #expect(r.map(\.from) == [0, 540, 1080, 1380]); #expect(r.first?.period == r.last?.period)
    }
    @Test func ideasFitOnTheCoaster() throws {
        for idea in LightIdea.all {
            let p = LightPlan(isOn: true, periods: idea.periods), back = try LightPlan(data: p.encoded())
            #expect(back.periods == p.periods, "\(idea.name)"); #expect(p.periods.count <= LightPlan.periodLimit, "\(idea.name)")
        }
    }
    @Test func aDarkPartBecomesVisibleWhenItGetsAnEffect() {
        for e in LightEffect.choices where e != .dark {
            var l = LightLook.dark; l.turn(into: e, fallback: 148)
            #expect(l.effect == e); #expect(l.level > 0, "\(e)")
        }
    }
}

@Suite struct TheRelayAddress {
    private func host(_ s: String) -> RelayAddress? { SetupModel.address(s, "me", "secret") }
    @Test func pastedAddressesAreCleaned() {
        #expect(host("  Abc123.s1.eu.hivemq.cloud ")?.host == "abc123.s1.eu.hivemq.cloud")
        #expect(host("mqtts://abc.example.com:8883/mqtt")?.host == "abc.example.com")
        #expect(host("abc.example.com:8884")?.port == 8884)
        #expect(host("abc.example.com:1883")?.port == 8883)
    }
    @Test func nonsenseIsRefused() { for s in ["", "   ", "localhost", "https://", "two words.com"] { #expect(host(s) == nil, "\(s)") } }
}

@Suite struct Colours {
    @Test func namesNeverMissing() { for h in 0...255 { for s in [0, 60, 130, 230, 255] { #expect(!Hue.name(UInt8(h), UInt8(s)).isEmpty) } } }
    @Test func theLampsWarmWhiteIsNotCalledOrange() { #expect(Hue.name(20, 125) == "Warm white" && Hue.name(22, 235) == "Orange") }
    @Test func theStripGivesBackWhatItShows() {
        for i in stride(from: 0.0, through: 1.0, by: 0.01) {
            let c = ColourStrip.colour(i); #expect(abs(ColourStrip.place(c.0, c.1) - i) < 0.015, "\(i)")
        }
        #expect(ColourStrip.colour(1).0 == 255)
        for h in 0...255 { let c = ColourStrip.colour(ColourStrip.place(UInt8(h), 230)); #expect(abs(Int(c.0) - h) <= 1, "\(h)") }
        #expect(ColourStrip.colour(0).1 == 0)
    }
}

@MainActor @Suite(.serialized) struct TheDemo {
    private func pair() async throws -> (SimulatedCoaster, Coaster) {
        let sim = SimulatedCoaster(seed: 5), id = UUID()
        let c = Coaster(record: CoasterRecord(id: id, name: "Test", hue: 148, isDemo: true), session: CoasterSession(transport: sim, history: HistoryStore(fileURL: nil)), link: sim, pretend: sim)
        c.session.start()
        for _ in 0..<60 where c.session.lightPlan == nil || c.session.draft == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.session.lightPlan != nil)
        return (sim, c)
    }
    @Test func aTimerStartsAndStops() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        c.session.send(.start(seconds: 600, hue: 15, flags: .all))
        for _ in 0..<40 where c.session.timer?.isIdle ?? true { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.session.timer?.phase == .running); #expect(abs((c.session.timerRemaining(at: Date()) ?? 0) - 600) < 5)
        c.session.send(.stop)
        for _ in 0..<40 where !(c.session.timer?.isIdle ?? false) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.session.timer?.isIdle == true)
    }
    @Test func anEarlySipStartsTheCountdownOver() async throws {
        let (sim, c) = try await pair(); defer { c.session.stop() }
        func left() -> TimeInterval? { if case .inSeconds(let s)? = c.session.nextReminder(at: Date()) { s } else { nil } }
        let whole = Double(c.session.draft!.intervalMin) * 60
        for _ in 0..<40 where left() == nil { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .seconds(2)); let before = try #require(left()); #expect(before < whole - 1)
        sim.takeSip(holdingFor: 2.5)
        for _ in 0..<80 where (left() ?? 0) <= before { try await Task.sleep(for: .milliseconds(100)) }
        #expect((left() ?? 0) > whole - 2)
    }
    @Test func offAndOnAgain() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        c.setPower(false); #expect(!c.isOn)
        for _ in 0..<40 where c.session.isOn != false { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.session.isOn == false); c.setPower(true); #expect(c.isOn)
        for _ in 0..<40 where c.session.isOn != true { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.session.isOn == true)
    }
    @Test func aTapThatNeverArrivesIsSaid() async throws {
        let (sim, c) = try await pair(); defer { c.session.stop() }
        sim.ignoredWrites = [.control]; c.setPower(false); #expect(!c.isOn); #expect(c.missed == nil)
        for _ in 0..<90 where c.missed == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(c.missed != nil); #expect(c.isOn); #expect(c.situation(now: Date()) == c.missed)
        sim.ignoredWrites = []; c.setPower(false); #expect(c.missed == nil)
        try await Task.sleep(for: .seconds(7)); #expect(c.missed == nil); #expect(c.session.isOn == false)
    }
    @Test func theLampComesBackAfterTryingAColour() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        func settle(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .milliseconds(100)) } }
        c.setLamp(true); try await settle { c.session.isLamp && c.session.lightNow?.source == .live }
        #expect(c.lampOn)
        let lamp = c.lampLook
        c.tryOn(LightLook(hue: 96, saturation: 255, level: 80), flowing: false); try await Task.sleep(for: .milliseconds(600))
        c.tryOn(nil, flowing: false); try await Task.sleep(for: .seconds(5))
        #expect(c.lampOn); #expect(c.session.lightNow?.look == lamp)
        c.setLamp(false); try await Task.sleep(for: .seconds(5))
        #expect(!c.lampOn)
        c.tryOn(LightLook(hue: 96, saturation: 255, level: 80), flowing: false); try await Task.sleep(for: .milliseconds(600))
        c.tryOn(nil, flowing: false); try await Task.sleep(for: .seconds(1))
        #expect(!c.lampOn)
    }
    private func settle(_ done: () -> Bool) async throws { for _ in 0..<60 where !done() { try await Task.sleep(for: .milliseconds(100)) } }

    private func isKept(_ c: Coaster) -> Bool { if case .saved = c.session.pressSave { true } else { false } }

    @Test func onePressMakesItALampAndTheNextOneBringsTheRemindersBack() async throws {
        let (sim, c) = try await pair(); defer { c.session.stop() }
        try await settle { c.session.nextEvent(at: Date())?.kind == .drinkReminder }
        #expect(c.pressAction == .lamp); #expect(c.disc(now: Date()).sign == "lightbulb")
        c.press(); #expect(c.lampOn)
        try await settle { c.session.isLamp && c.session.lightNow?.source == .live }
        #expect(c.session.isLamp); #expect(c.session.lightNow?.look == CoasterPress.standardLamp)
        #expect(c.session.nextEvent(at: Date())?.kind != .drinkReminder)
        #expect(c.disc(now: Date()).big == "Lamp"); #expect(c.situation(now: Date()).hasSuffix("Reminders are off"))
        c.session.send(.testReminder); try await Task.sleep(for: .seconds(1)); #expect(!c.isDue)
        c.changeLamp { $0.hue = 150; $0.saturation = 255 }; #expect(c.lampLook.hue == 150)
        try await settle { c.session.lightNow?.look.hue == 150 }; #expect(c.session.lightNow?.look.hue == 150); #expect(c.session.isLamp)
        try await Task.sleep(for: .seconds(4.2))
        sim.pressButton(); try await settle { !c.session.isLamp }
        #expect(!c.lampOn); try await settle { c.session.nextEvent(at: Date())?.kind == .drinkReminder }
        #expect(c.session.nextEvent(at: Date())?.kind == .drinkReminder)
        sim.pressButton(); try await settle { c.session.isLamp }; #expect(c.lampOn); #expect(c.lampLook.hue == 150)
    }
    @Test func aPressCanSwitchItOffInstead() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        c.session.editPress { $0.action = .off }; try await settle { isKept(c) }
        #expect(c.disc(now: Date()).sign == "power")
        c.press(); #expect(!c.isOn); try await settle { c.session.isOn == false }; #expect(c.session.isOn == false); #expect(!c.lampOn)
        c.press(); #expect(c.isOn); try await settle { c.session.isOn == true }; #expect(c.session.isOn == true)
    }
    @Test func aPressAnswersWhatCallsBeforeAnythingElse() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        c.session.send(.testReminder); try await settle { c.isDue }; #expect(c.isDue)
        c.press(); try await settle { !c.isDue }; #expect(!c.isDue); #expect(!c.lampOn); #expect(c.isOn)
        c.session.send(.start(seconds: 1, hue: 15, flags: .all)); try await settle { c.isRinging }; #expect(c.isRinging)
        c.press(); try await settle { !c.isRinging }; #expect(!c.isRinging); #expect(!c.lampOn); #expect(c.isOn)
    }
    @Test func strengthsAreKeptAndTriedOut() async throws {
        let (sim, c) = try await pair(); defer { c.session.stop() }
        var heard: [SimulatedCoaster.Effect] = []; sim.onEffect = { heard.append($0) }
        func most(_ light: [SIMD3<Float>]) -> Float { light.map { max($0.x, $0.y, $0.z) }.max() ?? 0 }
        let lamp = c.lampLook; func meant(_ percent: Double) -> Float { most(Hue.stage(LightEngine.frame(look: lamp, at: 100, share: 0.6, brightness: percent))) }
        func shown() async throws -> Float { try await Task.sleep(for: .seconds(2.5)); return most(c.light(at: CACurrentMediaTime())) }
        try await settle { c.session.press != nil && c.session.lightNow != nil }; #expect(c.session.press?.brightness == 100)
        c.setLamp(true); try await settle { c.session.isLamp && c.session.lightNow?.source == .live }; let full = try await shown(); #expect(abs(full / meant(100) - 1) < 0.08, "\(full), meant \(meant(100))")
        c.session.editPress { $0.brightness = 30 }; try await settle { isKept(c) }; #expect(c.session.press?.brightness == 30); let low = try await shown(); #expect(abs(low / meant(30) - 1) < 0.08, "\(low), meant \(meant(30))")
        #expect(low > 0); #expect(low < 0.85 * full); c.setLamp(false); try await settle { !c.session.isLamp }
        c.session.editPress { $0.vibration = 40 }; c.feel(.vibration); try await settle { !heard.isEmpty }; #expect(heard == [.vibrate(force: 40)])
        heard = []; c.session.editPress { $0.chirp = 20 }; c.feel(.chirp); try await settle { !heard.isEmpty }; #expect(heard == [.chirpAgain(loudness: 20)])
        heard = []; c.setSilent(true); c.feel(.chirp); try await Task.sleep(for: .milliseconds(800)); #expect(isKept(c)); #expect(heard.isEmpty)
        #expect(c.session.press?.vibration == 40); #expect(c.session.press?.chirp == 20); #expect(c.session.press?.brightness == 30)
        #expect(c.chirpNote?.contains("silent") == true); #expect(c.vibrationNote == nil)
        c.setSilent(false); c.session.editPress { $0.chirp = 0; $0.vibration = 0 }; try await settle { isKept(c) }; #expect(c.chirpNote?.contains(c.name) == true); #expect(c.vibrationNote?.contains(c.name) == true)
    }
    @Test func silentModeStaysUntilItIsSwitchedOff() async throws {
        let (_, c) = try await pair(); defer { c.session.stop() }
        #expect(!c.isSilent); c.setSilent(true); #expect(c.isSilent)
        try await settle { isKept(c) }; #expect(c.isSilent); #expect(c.pressAction == .lamp); #expect(!c.lampOn)
        c.press(); try await settle { c.session.isLamp }; #expect(c.isSilent)
        c.setSilent(false); try await settle { isKept(c) }; #expect(!c.isSilent); #expect(c.session.isLamp)
    }
}

@Suite struct WhatAReminderDoes {
    @Test func everyTimeKeepsItsOwnSwitches() throws {
        let light = LightLook(hue: 150, saturation: 230, level: 80), a = Calls(chirps: false), b = Calls(vibrates: false)
        var work = DayPart(from: 9 * 60, length: 9 * 60, look: light), evening = DayPart(from: 18 * 60, length: 5 * 60, look: light); work.calls = a; evening.calls = b
        let one = try #require(WeekLight([LightPeriod(startMinute: 0, look: .dark)]).placing(work)), both = WeekLight(try #require(WeekLight(one).placing(evening)))
        #expect(both.parts.map(\.calls) == [a, b])
        #expect(both.at(10 * 60).calls == a); #expect(both.at(20 * 60).calls == b); #expect(both.at(3 * 60).calls == Calls())
        let kept = try LightPlan(data: LightPlan(isOn: true, periods: one).encoded()).periods; #expect(kept == one)
        for reminds in [true, false] { for chirps in [true, false] { for vibrates in [true, false] {
            let c = Calls(reminds: reminds, chirps: chirps, vibrates: vibrates), p = LightPeriod(startMinute: 60, calls: c, look: light); #expect(Calls(try LightPeriod(data: p.encoded())) == c)
        } } }
        let cut = WeekLight(try #require(both.placing(DayPart(from: 12 * 60, length: 60, look: .init(hue: 20, saturation: 100, level: 50)))))
        #expect(cut.at(11 * 60).calls == a); #expect(cut.at(12 * 60).calls == Calls()); #expect(cut.at(14 * 60).calls == a)
    }
    @Test func theSentenceSaysWhatWillHappen() {
        typealias R = CallWords.Rest; let s = { (c: Calls, r: R) in CallWords.sentence(c, r) }
        #expect(s(Calls(), R()) == "It glows, chirps and vibrates."); #expect(s(Calls(chirps: false), R()) == "It glows and vibrates.")
        #expect(s(Calls(vibrates: false), R()) == "It glows and chirps."); #expect(s(Calls(chirps: false, vibrates: false), R(silent: true)) == "It only glows.")
        #expect(s(Calls(reminds: false), R(silent: true)) == "No reminder then. Alarms and timers still ring.")
        #expect(s(Calls(), R(silent: true)) == "It glows and vibrates softly. Silent mode is on."); #expect(s(Calls(vibrates: false), R(silent: true)) == "It only glows. Silent mode is on.")
        #expect(s(Calls(), R(quiet: true)) == "It only glows. These are your quiet hours."); #expect(s(Calls(), R(chirps: false)) == "It glows and vibrates. Chirp is off in its settings.")
        #expect(s(Calls(), R(vibrates: false)) == "It glows and chirps. Vibration is off in its settings."); #expect(s(Calls(), R(chirps: false, vibrates: false)) == "It only glows. Chirp and vibration are off in its settings.")
        #expect(s(Calls(chirps: false), R(chirps: false)) == "It glows and vibrates.")
    }
}

@Suite struct TheEndOfTheDay {
    @Test func outsideTheDayTheCoasterMakesNoSound() {
        var s = CoasterSettings()
        func set(_ wake: Int, _ sleep: Int) { let q = Times.quiet(from: sleep, until: wake); s.quietStart = q.start; s.quietEnd = q.end }
        set(8 * 60, 23 * 60); #expect((s.quietStart, s.quietEnd) == (23, 8)); #expect(s.isQuiet(hour: 23) && s.isQuiet(hour: 3) && s.isQuiet(hour: 7)); #expect(!s.isQuiet(hour: 8) && !s.isQuiet(hour: 22))
        set(7 * 60 + 30, 22 * 60 + 30); #expect((s.quietStart, s.quietEnd) == (22, 8))
        set(9 * 60, 24 * 60); #expect((s.quietStart, s.quietEnd) == (0, 9)); #expect(!s.isQuiet(hour: 23) && s.isQuiet(hour: 0))
        set(9 * 60, 25 * 60); #expect((s.quietStart, s.quietEnd) == (1, 9)); #expect(!s.isQuiet(hour: 0) && s.isQuiet(hour: 1))
    }
    @Test func bedtimeAfterMidnightBelongsToTheDayBefore() {
        var p = Preferences(); p.wakeMinute = 8 * 60; p.sleepMinute = 23 * 60
        #expect(p.bedMinute == 23 * 60)
        p.sleepMinute = 60; #expect(p.bedMinute == 25 * 60)
        p.sleepMinute = 0; #expect(p.bedMinute == 24 * 60)
    }
}

@Suite struct TheCameraWalk {
    @Test func itTakesTheShortWayRound() {
        var g = CameraGlide(Shot.light(0, rows: 2).camera(at: 0, aspect: 2.17)); var last = g.now.azimuth, longest: Float = 0
        for n in 1...10 {
            g.go(Shot.light(n, rows: 2).camera(at: 0, aspect: 2.17), time: 1)
            for _ in 0..<240 { g.step(1 / 60) }
            longest = max(longest, abs(g.now.azimuth - last)); last = g.now.azimuth
        }
        #expect(longest < 2.1, "\(longest)")
        #expect(abs(last) > 2 * .pi)
    }
}

@MainActor @Suite struct TheDial {
    @Test func itOpensRoundTheCoasterInFront() {
        let d = StageDirector(night: true), ids = [UUID(), UUID(), UUID()]; d.cast(ids); d.calm = true
        var now = 100.0; func run(_ s: Double) -> StageScene { var p = d.picture(at: now); for _ in 0..<Int(s * 60) { now += 1 / 60; p = d.picture(at: now) }; return p.scene }
        for n in [1, 2, 0] {
            d.go(.timer, focus: n); d.showDial(true)
            let s = run(3); #expect(s.dialOn == n); #expect(s.dial > 0.95); #expect(s.dialGrow > 0.95)
        }
        d.showDial(false); #expect(run(3).dial < 0.05)
    }
}

@Suite struct ReachingFromOutside {
    @Test func onlyTheMailboxIsMissing() {
        #expect(SetupModel.needsOnlyMailbox(NetworkState(phase: .reachingRelay, wifiSaved: true, relaySaved: false)))
        #expect(!SetupModel.needsOnlyMailbox(NetworkState(phase: .reachingRelay, wifiSaved: true, relaySaved: true)))
        #expect(!SetupModel.needsOnlyMailbox(NetworkState(phase: .wrongPassword, wifiSaved: true, relaySaved: false)))
        #expect(!SetupModel.needsOnlyMailbox(NetworkState(phase: .online, wifiSaved: true, relaySaved: true)))
    }
}

@Suite struct TheLockScreenCard {
    @Test func timeIsUpEvenWhenNobodySaysSo() {
        let s = TimerActivity.ContentState(ends: Date(), pausedAt: nil, total: 60, ringing: false)
        #expect(!s.now(false).ringing); #expect(s.now(true).ringing)
        #expect(!TimerActivity.ContentState(ends: Date(), pausedAt: 20, total: 60, ringing: false).now(true).ringing)
    }
}

@Suite struct WhatIsKept {
    @Test func settingsFromAnOlderAppStillOpen() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"wakeMinute":420,"demo":true}"#.utf8))
        #expect(p.wakeMinute == 420); #expect(p.demo); #expect(p.goal == nil); #expect(p.goalOwed.isEmpty); #expect(p.sleepMinute == 1380)
        var q = p; q.goal = 12; q.goalOwed = [UUID()]
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(q)) == q)
    }
    @Test func aCoasterLeftHalfWayCanBeFoundAgain() throws {
        var c = CoasterRecord(bluetooth: UUID(), name: "Office")
        #expect(c.isSetUp == nil); c.isSetUp = true
        #expect(try JSONDecoder().decode(CoasterRecord.self, from: JSONEncoder().encode(c)).isSetUp == true)
    }
}

@Suite struct TheOpeningFilm {
    private let end = Shot.setup.camera(at: 0, aspect: 2.17), own = Array(repeating: SIMD3<Float>(0.02, 0.32, 1), count: 16)
    private func at(_ t: Double, night: Bool = true) -> OpeningFilm.Picture { OpeningFilm.picture(at: t, end: end, own: own, night: night) }

    @Test(arguments: [true, false]) func itEndsOnTheFirstPage(night: Bool) {
        let p = at(OpeningFilm.length, night: night)
        #expect(simd_length(p.camera.target - end.target) < 0.001); #expect(abs(p.camera.elevation - end.elevation) < 1e-4); #expect(p.camera.azimuth == end.azimuth)
        #expect(abs(p.camera.distance - end.distance) < 0.1); #expect(abs(p.camera.lens - end.lens) < 1e-5); #expect(simd_length(p.camera.shift - end.shift) < 1e-4)
        #expect(p.lights == own); #expect(p.liquid == StageLiquid()); #expect(p.studio == 1); #expect(p.writing == 1); #expect(abs(p.twist) < 1e-5); #expect(p.night == (night ? 1 : 0))
    }
    @Test(arguments: [true, false]) func itRunsSmoothly(night: Bool) {
        #expect(at(0, night: night).lights.allSatisfy { $0 == .zero })
        if night { #expect(at(0).studio == 0) } else { #expect(at(0, night: false).studio == 1); #expect(at(0, night: false).liquid.haze == 1) }
        var a = at(0, night: night)
        for n in 1...Int(OpeningFilm.length * 120) {
            let b = at(Double(n) / 120, night: night), t = Double(n) / 120
            let turn = abs((b.camera.azimuth - a.camera.azimuth).remainder(dividingBy: 2 * .pi))
            #expect(turn < 0.025, "round the coaster at \(t)"); #expect(abs(b.camera.elevation - a.camera.elevation) < 0.012, "height at \(t)")
            #expect(abs(log(b.camera.lens * b.camera.distance) - log(a.camera.lens * a.camera.distance)) < 0.025, "size at \(t)")
            #expect(b.camera.elevation > 0.08); #expect(b.camera.elevation < 1.5)
            #expect(abs(b.liquid.rise - a.liquid.rise) < 0.09, "rim at \(t)"); #expect(abs(b.liquid.form - a.liquid.form) < 0.04, "shell at \(t)")
            #expect(b.lights.allSatisfy { $0.min() >= 0 && $0.max() < 2.5 })
            a = b
        }
    }
    @Test(arguments: [true, false]) func itNeverFlickers(night: Bool) {
        func bright(_ n: Int) -> Float { var sum: Float = 0; for l in at(Double(n) / 60, night: night).lights { sum += simd_dot(l, SIMD3<Float>(0.21, 0.72, 0.07)) }; return sum / 16 }
        let light: [Float] = (0...480).map(bright)
        var turns: [Int] = [], up = true, top: Float = 0, low: Float = 0
        for (n, v) in light.enumerated() {
            if up { top = max(top, v); if v < top - 0.1 { up = false; low = v; turns.append(n) } } else { low = min(low, v); if v > low + 0.1 { up = true; top = v; turns.append(n) } }
        }
        for n in turns { let near = turns.filter { $0 >= n && $0 < n + 60 }; #expect(near.count <= 4) }
    }
    @Test func aTapLeadsToTheSameEnd() {
        for t in [0.3, 2.0, 3.1, 5.0, 7.0] {
            let p = OpeningFilm.cutShort(at: t, since: OpeningFilm.shortEnd, end: end, own: own, night: true), e = at(OpeningFilm.length)
            #expect(p.camera == e.camera); #expect(p.lights == e.lights); #expect(p.studio == 1)
            #expect(OpeningFilm.cutShort(at: t, since: 0.22, end: end, own: own, night: true).studio < 1e-4)
            #expect(OpeningFilm.cutShort(at: t, since: 0.22, end: end, own: own, night: false).liquid.haze > 0.9999)
        }
    }
}

@Suite struct TheFilmOnTheStage {
    private func stage(_ n: Int) -> StageDirector { let d = StageDirector(night: true); d.calm = false; d.cast((0..<n).map { _ in UUID() }); return d }
    private func run(_ d: StageDirector, from: Double, to: Double) -> StageDirector.Picture { var p = d.picture(at: from), t = from; while t < to { t += 1 / 30; p = d.picture(at: t) }; return p }

    @Test(arguments: [0, 1]) func itFilmsTheCoasterNotTheDesk(which: Int) throws {
        let d = stage(2); d.go(.home, focus: which); d.go(.overview(count: 2)); _ = run(d, from: 100, to: 103)
        var started = 0; d.filmStarts = { _ in started += 1 }
        d.boot(light: [0, 0, 1], to: .home, film: true, now: 103)
        for t in [103.5, 106, 110] {
            let p = run(d, from: t, to: t), c = try #require(p.coasters.first)
            #expect(p.coasters.count == 1); #expect(c.face == which); #expect(abs(c.x - Float(which) * Shot.spacing) < 0.01); #expect(c.y == 0); #expect(abs(p.scene.camera.target.x - c.x) < 12)
        }
        #expect(started == 1); #expect(d.isFilming)
        _ = run(d, from: 111, to: 112); #expect(!d.isFilming); #expect(!d.isBooting)
    }
    @Test func afterEveryWalkItComesToRest() {
        let d = stage(2); d.calm = false; d.boot(light: [0, 0, 1], to: .home, now: 10); _ = run(d, from: 10, to: 18); var t = 18.0
        for (shot, one) in [(Shot.timer, 0), (.home, 1), (.lightAbove(0), 1), (.homeLamp, 0), (.home, 0)] {
            d.go(shot, focus: one); let p = run(d, from: t, to: t + 9); t += 9
            #expect(!p.lively, "\(shot)")
        }
    }
    @Test func noFilmPlaysWhereNobodyLooks() {
        let d = stage(1); d.boot(light: [0, 0, 1], to: .setup, film: true, now: 10); #expect(d.bootEnds == .infinity)
        _ = run(d, from: 40, to: 40.5); #expect(d.isFilming); _ = run(d, from: 40.5, to: 50); #expect(!d.isFilming)
    }
    @Test func aBrightRoomStaysBrightWithoutTheFilm() {
        let d = StageDirector(night: false); d.calm = true; d.cast([UUID()]); d.setNight(false); _ = run(d, from: 1, to: 6)
        d.boot(light: [0, 0, 1], to: .home, film: true, now: 6); var t = 6.0
        while t < 8 { t += 1 / 30; #expect(d.picture(at: t).scene.night < 0.05, "at \(t)") }
    }
    @Test func aTapBeforeTheFirstPictureDoesNotWait() {
        let d = stage(1); var skipped: Bool?
        d.filmStarts = { skipped = $0 }
        d.boot(light: [0, 0, 1], to: .setup, film: true, now: 10); d.skipFilm(now: 10.1)
        _ = run(d, from: 11, to: 11.1); #expect(skipped == true); #expect(abs(d.bootEnds - 11 - OpeningFilm.shortEnd) < 0.001)
        _ = run(d, from: 11.1, to: 12); #expect(!d.isFilming)
    }
    @Test func aLinkInTheMiddleDoesNotCutIt() {
        let d = stage(2); d.boot(light: [0, 0, 1], to: .home, film: true, now: 10)
        var last = run(d, from: 10, to: 17.4).scene.camera, t = 17.4
        d.go(.timer, focus: 1)
        while t < 19.5 {
            t += 1 / 60; let c = d.picture(at: t).scene.camera
            #expect(abs(c.elevation - last.elevation) < 0.04, "at \(t)"); #expect(abs(c.target.x - last.target.x) < 40, "at \(t)")
            last = c
        }
    }
}

@Suite struct OneMailboxForEverybody {
    @Test func emptyLinesMeanNone() { #expect(SharedMailbox.read("# notes\naddress =\nuser =\npassword =\n") == nil); #expect(SharedMailbox.read("") == nil); #expect(SharedMailbox.read("address = a.s1.eu.hivemq.cloud\nuser = x\npassword = ") == nil) }
    @Test func threeLinesMakeOne() throws {
        let a = try #require(SharedMailbox.read("# mine\r\nAddress = https://abc.s1.eu.hivemq.cloud:8883/\r\nuser = coasters \r\npassword = a=b#c  \r\n"))
        #expect(a.host == "abc.s1.eu.hivemq.cloud"); #expect(a.port == 8883); #expect(a.user == "coasters"); #expect(a.password == "a=b#c")
    }
    @Test func whatNoCoasterCanKeepIsRefused() { #expect(SharedMailbox.read("address = a.hivemq.cloud\nuser = \(String(repeating: "u", count: 41))\npassword = p") == nil); #expect(SharedMailbox.read("address = nonsense\nuser = u\npassword = p") == nil) }
    @Test func aNewPasswordIsNoticed() {
        let a = RelayAddress(host: "a.hivemq.cloud", port: 8883, user: "u", password: "one"), b = RelayAddress(host: "a.hivemq.cloud", port: 8883, user: "u", password: "two")
        #expect(SharedMailbox.trace(of: a) != SharedMailbox.trace(of: b)); #expect(SharedMailbox.trace(of: a) == SharedMailbox.trace(of: a)); #expect(SharedMailbox.trace(of: a).count == 8); #expect(!SharedMailbox.trace(of: a).contains("one"))
    }
    @Test func theFileInTheAppCanBeRead() throws { let u = try #require(Bundle.main.url(forResource: "Mailbox", withExtension: "txt")); #expect(try String(contentsOf: u, encoding: .utf8).contains("address =")) }
}

@Suite struct HoursOfLight {
    private let lamp = LightLook(effect: .steady, hue: 20, saturation: 100, level: 80), blue = LightLook(effect: .breathe, hue: 150), ember = LightLook(effect: .ember, hue: 10)
    private func h(_ a: Int, _ b: Int, _ l: LightLook, _ d: Weekdays = .everyDay) -> DayPart { DayPart(from: a * 60, length: DayPart.length(from: a * 60, to: b * 60), days: d, look: l) }
    private func plan(_ parts: DayPart...) -> [LightPeriod] { parts.reduce([LightPeriod(startMinute: 0, look: .dark)]) { WeekLight($0).placing($1)! } }
    private func week(_ p: [LightPeriod]) -> [LightLook] { let w = WeekLight(p); return stride(from: 0, to: WeekLight.week, by: 15).map { let l = w.at($0).look; return l.isDark ? .dark : l } }

    @Test func threePartsOfADay() {
        let p = plan(h(0, 7, lamp), h(7, 18, blue), h(18, 23, ember)), r = LightPlan(isOn: true, periods: p).ribbon(day: 2)
        #expect(r.map(\.from) == [0, 420, 1080, 1380]); #expect(r.map(\.look) == [lamp, blue, ember, .dark])
        #expect(r.map(\.ends) == [420, 1080, 1380, 0]); #expect(p.count == 4)
    }
    @Test func theCoasterSeesTheSameDay() {
        let p = LightPlan(isOn: true, periods: plan(h(0, 7, lamp), h(9, 18, blue, .workdays), h(22, 2, ember, .weekend))), w = WeekLight(p.periods)
        for d in 21..<28 { for m in stride(from: 0, to: 1440, by: 15) {
            let date = day(2026, 12, d, m / 60, m % 60), i = p.period(at: date, calendar: .current)!, weekday = (Calendar.current.component(.weekday, from: date) + 5) % 7
            #expect(w.at(weekday * 1440 + m).period == i, "\(d) \(m)")
        } }
    }
    @Test func aShorterEndLeavesTheHoursDark() {
        let p = plan(h(9, 18, blue), h(18, 23, ember)), w = WeekLight(p), i = w.parts.firstIndex { $0.shines(day: 0, minute: 10 * 60) }!
        var s = w.parts[i]; s.end(at: 17 * 60)
        let r = LightPlan(isOn: true, periods: w.placing(s, over: i)!).ribbon(day: 0)
        #expect(r.map(\.from) == [0, 540, 1020, 1080, 1380]); #expect(r[2].isOff)
    }
    @Test func aLongerOneTakesTheTimeOfOthers() {
        let p = plan(h(9, 12, blue), h(12, 14, lamp), h(14, 20, ember)), w = WeekLight(p), i = w.parts.firstIndex { $0.shines(day: 0, minute: 10 * 60) }!
        var s = w.parts[i]; s.end(at: 15 * 60)
        #expect(LightPlan(isOn: true, periods: w.placing(s, over: i)!).ribbon(day: 0).map(\.look) == [.dark, blue, ember, .dark])
    }
    @Test func anAllDayLampIsCutOnceAndStaysOnePiece() {
        let p = plan(h(0, 0, lamp), h(9, 18, blue)), parts = WeekLight(p).parts
        #expect(parts.count == 2); #expect(parts.contains { $0.look == lamp && $0.from == 1080 && $0.to == 540 }); #expect(p.count == 2)
    }
    @Test func onlyOnSomeDays() {
        let p = plan(h(8, 20, lamp), h(12, 14, blue, .saturday)), l = LightPlan(isOn: true, periods: p)
        #expect(l.ribbon(day: 0).map(\.look) == [.dark, lamp, .dark]); #expect(l.ribbon(day: 5).map(\.look) == [.dark, lamp, blue, lamp, .dark])
    }
    @Test func theBeginningTakesTheEndAlong() {
        var s = h(9, 18, lamp); s.begin(at: 10 * 60); #expect(s.to == 18 * 60)
        s.begin(at: 20 * 60); #expect(s.to == 4 * 60); #expect(s.length == 8 * 60)
        s = h(22, 7, lamp); s.begin(at: 23 * 60); #expect(s.length == 8 * 60); s.begin(at: 60); #expect(s.length == 6 * 60)
        s = h(9, 18, lamp); s.begin(at: 0); #expect(s.length == 18 * 60); s.end(at: 0); #expect(s.isAllDay)
    }
    @Test func quietHoursStayQuiet() {
        var night = h(23, 7, lamp); night.calls.reminds = false
        let w = WeekLight(plan(h(7, 23, blue), night)), i = w.parts.firstIndex { $0.shines(day: 0, minute: 60) }!; var s = w.parts[i]; s.end(at: 6 * 60)
        let r = WeekLight(w.placing(s, over: i)!); #expect(r.at(6 * 60 + 30).look.isDark); #expect(!r.at(6 * 60 + 30).calls.reminds); #expect(r.at(8 * 60).calls.reminds)
    }
    @Test func removingLeavesDarkness() {
        let w = WeekLight(plan(h(9, 18, blue))); let p = w.removing(0)!; #expect(p.count == 1); #expect(p[0].look.isDark)
    }
    @Test func theLastOneGoneMeansRemindersAsBefore() {
        var q = h(9, 18, blue); q.calls.reminds = false
        let p = WeekLight(plan(q)).removing(0)!; #expect(p == [LightPeriod(startMinute: 0, look: .dark)]); #expect(p[0].remindersOn)
    }
    @Test func aNewTimeSaysWhatItTakes() {
        let w = WeekLight(plan(h(9, 12, blue), h(12, 14, lamp), h(14, 20, ember)))
        let l = w.losers(to: h(10, 15, lamp)); #expect(l.gone.map(\.look) == [lamp]); #expect(Set(l.cut.map(\.from)) == [540, 840])
        let n = w.losers(to: h(20, 23, lamp)); #expect(n.gone.isEmpty); #expect(n.cut.isEmpty)
        let i = w.parts.firstIndex { $0.look == ember }!; #expect(w.losers(to: h(14, 19, ember), over: i).gone.isEmpty)
    }
    @Test func nothingEverSwitchesRemindersOffInSilence() {
        for idea in LightIdea.all {
            let w = WeekLight(idea.periods)
            for (i, p) in w.parts.enumerated() {
                var tries: [[LightPeriod]?] = [w.parts.count > 1 ? w.removing(i) : nil]
                if !p.isAllDay { var s = p; s.end(at: (p.to + 1440 - 30) % 1440); tries.append(w.placing(s, over: i)); s = p; s.begin(at: (p.from + 30) % 1440); tries.append(w.placing(s, over: i)) }
                for q in tries.compactMap({ $0 }) {
                    let after = WeekLight(q)
                    for m in stride(from: 0, to: WeekLight.week, by: 15) where after.at(m).calls.reminds != w.at(m).calls.reminds { Issue.record("\(idea.name) \(i) at \(m)"); return }
                }
            }
        }
    }
    @Test func anyPlanAnyHours() {
        var g = SystemRandomNumberGenerator(); let looks = [lamp, blue, ember]
        for _ in 0..<1000 {
            var p = [LightPeriod(startMinute: 0, look: .dark)]
            for _ in 0..<Int.random(in: 1...4, using: &g) {
                let a = Int.random(in: 0..<96, using: &g) * 15, new = DayPart(from: a, length: Int.random(in: 1...96, using: &g) * 15, days: [.everyDay, .workdays, .weekend, .monday].randomElement(using: &g)!, look: looks.randomElement(using: &g)!)
                let before = week(p); guard let q = WeekLight(p).placing(new) else { continue }
                let after = week(q); #expect(q.count <= LightPlan.periodLimit)
                #expect((try? LightPlan(data: LightPlan(isOn: true, periods: q).encoded()))?.periods == q)
                for (n, l) in after.enumerated() {
                    let inside = (0..<7).contains { d in new.days.contains(day: d) && [n * 15, n * 15 + WeekLight.week].contains { $0 >= d * 1440 + a && $0 < d * 1440 + a + new.length } }
                    if l != (inside ? new.look : before[n]) { Issue.record("\(new) in \(p)"); return }
                }
                p = q
            }
        }
    }
    @Test func ideasSuitTheHours() {
        func names(_ a: Int, _ b: Int) -> [String] { LookIdea.fitting(from: a * 60, length: DayPart.length(from: a * 60, to: b * 60)).map(\.name) }
        #expect(names(0, 7).first == "Night light"); #expect(names(7, 18).first == "Work light"); #expect(names(18, 23).first == "Sunset")
        for a in 0..<24 { for b in 0..<24 { let n = names(a, b); #expect((3...6).contains(n.count), "\(a) \(b)"); #expect(Set(n).count == n.count) } }
        for h in 0..<24 { let l = LookIdea.lamps(at: h * 60).map(\.name); #expect(Set(l).count == l.count); #expect(Array(l.prefix(6)) == LookIdea.showpieces.map(\.name)); #expect((3...4).contains(LookIdea.lamps(at: h * 60).count { !$0.look.isLive })) }
        for i in LookIdea.showpieces { #expect(i.look.effect.isScene && i.look.canBeLamp && i.look.effect.moves); #expect((try? LightLook(data: i.look.encoded())) == i.look, "\(i.name)"); #expect(LookIdea.name(of: i.look) == i.name) }
        for (_, l) in LookIdea.all { for i in l { #expect((try? LightLook(data: i.look.encoded())) == i.look, "\(i.name)") } }
    }
}

@Suite struct TheLinesOfADay {
    private func line(_ minutes: [Int], from: Int = 8, to: Int = 23, now: Int = 15 * 60 + 20, next: Int? = nil, width: CGFloat = 300) -> SipLines.Row {
        func at(_ m: Int) -> Date { day(2026, 12, 24, m / 60, m % 60) }
        return .init(.init(sips: minutes.enumerated().map { .init(id: UInt64($0), date: at($1)) }, from: at(from * 60), to: at(to * 60), now: at(now), next: next.map(at)), width: width)
    }
    @Test func everySipHasALineOfItsOwn() {
        for sips in [[], [480], [480, 481, 482, 483, 484], [900, 905, 910, 915, 918], [500, 640, 641, 900], Array(stride(from: 480, to: 920, by: 9))] {
            let r = line(sips)
            #expect(r.lines.count == sips.count); #expect(Set(r.lines).count == sips.count); #expect(r.lines == r.lines.sorted())
            #expect(r.lines.allSatisfy { (0...r.last).contains($0) })
        }
    }
    @Test func aSipIsNeverInTheTimeToCome() {
        let r = line([900, 905, 910, 915, 918]); #expect(r.lines.last! <= r.now)
    }
    @Test func theLinesFitAndTheHoursAreTrue() {
        let r = line([600]); #expect(r.x(0) >= 0); #expect(r.x(r.last) <= 300); #expect(r.lines == [8]); #expect(r.isHour(0)); #expect(!r.isHour(1)); #expect(r.isHour(4))
        #expect(CGFloat(line([], from: 0, to: 23, width: 240).last) * 4 <= 240)
    }
    @Test func theNextReminderStandsAfterNow() {
        #expect(line([], next: 15 * 60 + 21).next! > line([]).now); #expect(line([], next: 15 * 60).next == nil); #expect(line([], next: 23 * 60 + 30).next == nil)
    }
}
