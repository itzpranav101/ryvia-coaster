import XCTest
@testable import CoasterKit

extension PressTests {
    typealias Effect = SimulatedCoaster.Effect
    private func strong(_ vibration: UInt8 = 100, _ chirp: UInt8 = 100, _ brightness: UInt8 = 100, isSilent: Bool = false) -> CoasterPress {
        CoasterPress(action: .off, isSilent: isSilent, vibration: vibration, chirp: chirp, brightness: brightness)
    }


    func testEveryStrengthThereIs() throws {
        for v in UInt8.min...UInt8.max {
            let press = strong(v, v, v), sent = try CoasterPress(data: press.encoded())
            XCTAssertEqual([sent.vibration, sent.chirp, sent.brightness], [min(v, 100), min(v, 100), min(max(v, 10), 100)], "never sent what the coaster would refuse")
            for (at, range) in [(10, CoasterPress.vibrationRange), (11, CoasterPress.chirpRange), (12, CoasterPress.brightnessRange)] {
                var bytes = [UInt8](CoasterPress().encoded())
                bytes[at] = v
                let read = try? CoasterPress(data: Data(bytes))
                XCTAssertEqual(read != nil, range.contains(v), "\(v) at \(at)")
                if let read { XCTAssertEqual([UInt8](read.encoded()), bytes); XCTAssertEqual([read.vibration, read.chirp, read.brightness][at - 10], v) }
            }
        }
        XCTAssertEqual([CoasterPress().vibration, CoasterPress().chirp, CoasterPress().brightness], [100, 100, 100])
    }

    func testHowStrongAndHowLoud() {
        for v in UInt8(0)...100 {
            XCTAssertEqual(strong(v).vibrationForce, v); XCTAssertEqual(strong(v, isSilent: true).vibrationForce, min(v, 50))
            XCTAssertEqual(strong(100, v).chirpLoudness, v); XCTAssertEqual(strong(100, v, isSilent: true).chirpLoudness, 0)
        }
    }


    func testARefusedStrengthChangesNothing() {
        let c = make(strong(60, 40, 20))
        for at in 10...12 {
            var bytes = CoasterPress().encoded()
            bytes[at] = 101
            c.write(.press, bytes); XCTAssertEqual(c.sim.press, strong(60, 40, 20))
        }
        c.write(.press, CoasterPress().encoded().prefix(10)); XCTAssertEqual(c.sim.press, strong(60, 40, 20))
        c.forget(); c.write(.press, strong(1, 2, 13).encoded())
        XCTAssertEqual(c.sim.press, strong(1, 2, 13)); XCTAssertEqual(c.all(.press).map(\.data), [strong(1, 2, 13).encoded()], "told once")
        XCTAssertEqual(makeSim(strong(200, 101, 3)).press, strong(100, 100, 10))
    }

    func testTheStrengthsAreKept() throws {
        let url = tempURL("coaster.json"), c = make(stateURL: url)
        c.write(.press, strong(60, 40, 20, isSilent: true).encoded())
        c.sim.powerCycle(); XCTAssertEqual(c.sim.press, strong(60, 40, 20, isSilent: true))
        c.sim.stop()
        XCTAssertEqual(make(stateURL: url).sim.press, strong(60, 40, 20, isSilent: true))
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        file["press"] = Data([1, 1, 0, 1, 1, 20, 125, 100, 0, 0]).base64EncodedString()
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        XCTAssertEqual(make(stateURL: url).sim.press, CoasterPress())
    }

    func testEveryCallHasTheStrengthsThatAreSet() {
        for isSilent in [false, true] {
            for v in [0, 1, 50, 51, 100] as [UInt8] {
                for loud in [0, 1, 50, 100] as [UInt8] {
                    let c = make(strong(v, loud, isSilent: isSilent)); c.run(2)
                    func heard(_ seconds: TimeInterval, _ start: () -> Void) -> [Effect] {
                        c.forget(); start(); c.run(seconds)
                        return c.effects.map(\.effect)
                    }
                    func timer(_ flags: TimerFlags) -> [Effect] { defer { c.timer(.stop) }; return heard(8) { c.timer(.start(seconds: 1, hue: 0, flags: flags)) } }
                    let soft: [Effect] = v > 0 ? [.vibrateSoftly(force: min(v, 50))] : [], chirp: [Effect] = loud > 0 ? [.chirp(loudness: loud)] : []
                    let shake: [Effect] = v > 0 ? [.vibrate(force: v)] : [], why = "vibration \(v), chirp \(loud), silent \(isSilent)"
                    XCTAssertEqual(timer([.buzz, .vibrate]), isSilent ? soft : chirp + shake, why)
                    XCTAssertEqual(timer([.buzz]), isSilent ? soft : chirp, why)
                    XCTAssertEqual(timer([.vibrate]), isSilent ? soft : shake, why)
                    XCTAssertEqual(timer([]), [], why)
                    XCTAssertEqual(heard(2) { c.write(.control, CoasterControl.findMe.encoded) }, isSilent ? soft : loud > 0 ? [.findMe(loudness: loud)] : [], why)
                    XCTAssertEqual(heard(310) { c.write(.control, CoasterControl.testReminder.encoded) },
                                   isSilent ? soft + soft + soft : chirp + shake + (loud > 0 ? [.chirpAgain(loudness: loud)] : []), why)
                }
            }
        }
    }

    func testAStrengthInTheMiddleOfACall() {
        let c = make(strong()); c.timer(.start(seconds: 1, hue: 0, flags: [.buzz, .vibrate])); c.run(10)
        let began = c.light.changedAtMs
        for (press, expected) in [(strong(30, 20), [.chirp(loudness: 20), .vibrate(force: 30)]), (strong(30, 0), [.vibrate(force: 30)]), (strong(0, 0), []),
                                  (strong(0, 70), [.chirp(loudness: 70)]), (strong(80, 70, isSilent: true), [.vibrateSoftly(force: 50)])] as [(CoasterPress, [Effect])] {
            c.forget(); c.write(.press, press.encoded())
            XCTAssertEqual(c.effects.map(\.effect), [], "nothing at once")
            c.run(20)
            XCTAssertEqual(c.effects.map(\.effect), expected); XCTAssertEqual(c.timer.phase, .ringing); XCTAssertEqual(c.light.changedAtMs, began)
        }
    }

    func testFeel() {
        let c = make(strong(60, 40)); c.run(2)
        func feel(_ bytes: UInt8..., after: () -> Void = {}) -> [Effect] { after(); c.forget(); c.write(.control, Data(bytes)); c.run(3); return c.effects.map(\.effect) }
        XCTAssertEqual(feel(10, 1), [.chirpAgain(loudness: 40)]); XCTAssertEqual(feel(10, 2), [.vibrate(force: 60)])
        for bad in [[10], [10, 0], [10, 3], [10, 255], [10, 1, 0]] as [[UInt8]] {
            c.forget(); XCTAssertNil(c.write(.control, Data(bad)), "accepted, and nothing done"); XCTAssertTrue(c.effects.isEmpty, "\(bad)")
        }
        c.write(.press, strong(0, 0).encoded()); XCTAssertEqual(feel(10, 1), []); XCTAssertEqual(feel(10, 2), [])
        c.write(.press, strong(60, 40, isSilent: true).encoded()); XCTAssertEqual(feel(10, 1), []); XCTAssertEqual(feel(10, 2), [.vibrateSoftly(force: 50)])
        c.write(.press, strong(30, 40, isSilent: true).encoded()); XCTAssertEqual(feel(10, 2), [.vibrateSoftly(force: 30)])
        c.write(.press, strong(60, 40).encoded())
        let before = c.light
        XCTAssertEqual(feel(10, 2).count, 1); XCTAssertEqual(c.light.source, before.source); XCTAssertEqual(c.light.changedAtMs, before.changedAtMs); XCTAssertFalse(c.sim.reminding)
        func both() -> [Effect] { feel(10, 1) + feel(10, 2) }
        c.write(.control, CoasterControl.testReminder.encoded); XCTAssertEqual(both(), [], "a reminder that only glows yet"); XCTAssertTrue(c.sim.reminding)
        c.sim.pressButton()
        c.timer(.start(seconds: 1, hue: 0, flags: [])); c.run(2); XCTAssertTrue(c.sim.isRinging); XCTAssertEqual(both(), []); c.timer(.stop)
        c.write(.control, CoasterControl.findMe.encoded); c.forget(); c.write(.control, CoasterControl.feel(.chirp).encoded); XCTAssertEqual(c.effects.count, 0, "Find it still sounds")
        c.run(1); XCTAssertEqual(both().count, 2)
        c.write(.control, CoasterControl.turnOff.encoded); XCTAssertEqual(both(), []); c.write(.control, CoasterControl.turnOn.encoded)
        c.light(.lamp(nil)); XCTAssertEqual(both().count, 2)
        let old = make(model: .original); old.forget(); old.write(.control, CoasterControl.feel(.vibration).encoded); XCTAssertTrue(old.effects.isEmpty)
    }


    func testSeveralStrengthsAreOneWrite() throws {
        let sim = makeSim(strong()), spy = SpyTransport(sim), session = connect(spy, debounce: 0.03)
        for v in stride(from: UInt8(100), through: 60, by: -5) { session.editPress { $0.vibration = v } }
        session.editPress { $0.chirp = 40 }; session.editPress { $0.brightness = 20 }
        XCTAssertEqual(session.press, strong(60, 40, 20)); XCTAssertEqual(session.pressSave, .pending); XCTAssertEqual(sim.press, strong())
        pause(0.08)
        XCTAssertEqual(spy.writes.filter { $0.0 == .press }.map(\.1), [strong(60, 40, 20).encoded()])
        XCTAssertEqual(sim.press, strong(60, 40, 20)); XCTAssertTrue(isSaved(session.pressSave)); XCTAssertFalse(session.hasUnsentChanges)
        session.editPress { $0.vibration = 60 }; pause(0.05)
        XCTAssertEqual(spy.writes.filter { $0.0 == .press }.count, 1, "the same again is no change")
        session.editPress { ($0.vibration, $0.chirp, $0.brightness) = (250, 101, 0) }; pause(0.08)
        XCTAssertEqual(sim.press, strong(100, 100, 10)); XCTAssertEqual(session.press, sim.press); XCTAssertTrue(isSaved(session.pressSave), "\(session.pressSave)")
    }

    func testStrengthsOfTwoPhonesOverlap() {
        let edits: [(name: String, set: (inout CoasterPress, UInt8) -> Void)] = [
            ("vibration", { $0.vibration = $1 }), ("chirp", { $0.chirp = $1 }), ("brightness", { $0.brightness = $1 }),
            ("silent", { $0.isSilent = $1 > 50 }), ("action", { $0.action = $1 > 50 ? .off : .lamp }), ("lamp", { $0.lamp = LightLook(hue: $1) })]
        for (i, mine) in edits.enumerated() {
            for (k, theirs) in edits.enumerated() {
                let sim = makeSim(), session = connect(sim, debounce: 60)
                session.editPress { mine.set(&$0, 70) }
                var other = sim.press
                theirs.set(&other, 90)
                sim.write(.press, other.encoded()) { _ in }
                var both = other
                mine.set(&both, 70)
                XCTAssertEqual(session.press, both, "\(mine.name), \(theirs.name)")
                session.flushLight()
                XCTAssertEqual(sim.press, both, "\(mine.name), \(theirs.name)"); XCTAssertFalse(session.hasUnsentChanges)
                if i != k { XCTAssertNotEqual(both, other); XCTAssertNotEqual(both, CoasterPress()) }
            }
        }
    }

    func testStrengthsWaitForTheCoasterAlsoThroughARestartOfTheApp() {
        let url = tempURL("unsent.json"), sim = makeSim(strong()), first = connect(sim, pendingURL: url)
        sim.inRange = false
        first.editPress { $0.vibration = 35 }; first.editPress { $0.brightness = 45 }; first.flushLight()
        XCTAssertEqual(isFailed(first.pressSave), CoasterSession.notSentYet); XCTAssertTrue(first.hasUnsentChanges); first.stop()
        sim.inRange = true
        sim.onEvent = nil; sim.start()
        sim.write(.press, strong(90, 15, 90, isSilent: true).encoded()) { XCTAssertNil($0) }
        sim.stop()
        let second = connect(sim, pendingURL: url, start: false)
        XCTAssertEqual(second.press?.vibration, 35); XCTAssertEqual(second.press?.brightness, 45)
        second.start()
        XCTAssertEqual(sim.press, strong(35, 15, 45, isSilent: true), "what was edited here, and the rest as it is there")
        XCTAssertEqual(second.press, sim.press); XCTAssertFalse(second.hasUnsentChanges)
    }

    func testAStrengthChangedAgainWhileTheConnectionBreaksOff() {
        for last in [100, 20] as [UInt8] {
            let sim = makeSim(strong()), session = connect(sim), kept = sim.onEvent
            sim.onEvent = { if case .notify(.press, _) = $0 { return }; kept?($0) }
            sim.encryptedWriteDelay = 0.03
            session.editPress { $0.vibration = 50 }; session.flushLight()
            session.editPress { $0.vibration = last }
            sim.encryptedWriteDelay = 0; sim.write(.press, strong(50).encoded()) { _ in }
            sim.onEvent = kept; sim.inRange = false; pause(0.05); sim.inRange = true; pause(0.05)
            XCTAssertEqual(sim.press, strong(last)); XCTAssertEqual(session.press, sim.press); XCTAssertFalse(session.hasUnsentChanges)
        }
    }

    private func state(_ session: CoasterSession, _ what: CoasterFeel) -> String {
        switch session.controlStates[.feel(what)] {
        case .sent: return "sent"
        case .failed(let why): return why
        case .running: return "running"
        case .done: return "done"
        case nil: return "nothing"
        }
    }

    func testTheStrengthGoesFirstAndThenTheTrial() {
        for delay in [0, 0.03] {
            let sim = makeSim(strong()), spy = SpyTransport(sim), session = connect(spy, debounce: 60)
            var effects: [Effect] = []
            sim.onEffect = { effects.append($0) }
            sim.encryptedWriteDelay = delay
            session.editPress { $0.vibration = 25; $0.chirp = 15 }
            session.send(.feel(.vibration)); session.send(.feel(.chirp))
            XCTAssertEqual(state(session, .chirp), delay > 0 ? "running" : "sent")
            pause(0.25)
            XCTAssertEqual(effects, [.vibrate(force: 25), .chirpAgain(loudness: 15)])
            XCTAssertEqual(state(session, .vibration), "sent"); XCTAssertEqual(state(session, .chirp), "sent")
            XCTAssertEqual(spy.writes.map(\.0).filter { $0 == .press || $0 == .control }, [.press, .control, .control]); XCTAssertTrue(isSaved(session.pressSave))
            session.send(.feel(.vibration)); pause(0.05)
            XCTAssertEqual(effects.last, .vibrate(force: 25), "and without an edit at once"); XCTAssertEqual(effects.count, 3)
        }
    }

    func testATrialThatCannotBe() {
        let sim = makeSim(strong()), session = connect(sim, debounce: 60)
        var effects: [Effect] = []
        sim.onEffect = { effects.append($0) }
        sim.ignoredWrites = [.press]
        session.editPress { $0.vibration = 25 }; session.send(.feel(.vibration)); pause(0.05)
        XCTAssertEqual(state(session, .vibration), CoasterSession.notKept); XCTAssertEqual(effects, [])
        sim.ignoredWrites = []; sim.encryptedWriteError = .pairingFailed
        session.send(.feel(.vibration)); pause(0.05); XCTAssertEqual(state(session, .vibration), TransportError.pairingFailed.errorDescription); XCTAssertEqual(effects, [])
        sim.encryptedWriteError = nil
        session.send(.feel(.vibration)); pause(0.05); XCTAssertEqual(state(session, .vibration), "sent"); XCTAssertEqual(effects, [.vibrate(force: 25)])
        sim.encryptedWriteDelay = 0.03
        session.editPress { $0.vibration = 35 }; session.send(.feel(.vibration)); sim.inRange = false; pause(0.05)
        XCTAssertNotEqual(state(session, .vibration), "running")
        clock.date += 3600; sim.encryptedWriteDelay = 0; sim.inRange = true; pause(0.05)
        XCTAssertEqual(sim.press.vibration, 35); XCTAssertEqual(effects.count, 1)
        sim.inRange = false; session.send(.feel(.vibration)); XCTAssertEqual(state(session, .vibration), TransportError.notConnected.errorDescription)
        sim.inRange = true; sim.encryptedWriteDelay = 0.03
        session.editPress { $0.vibration = 45 }; session.send(.feel(.vibration)); clock.date += 6; pause(0.1)
        XCTAssertEqual(sim.press.vibration, 45); XCTAssertEqual(state(session, .vibration), CoasterSession.feelTooLate); XCTAssertEqual(effects.count, 1)
        let old = makeSim(model: .original), spy = SpyTransport(old), without = connect(spy), before = spy.writes.count
        without.send(.feel(.chirp)); XCTAssertEqual(state(without, .chirp), CoasterSession.needsNewerCoaster); XCTAssertEqual(spy.writes.count, before)
        XCTAssertFalse(without.canFeel(.chirp)); XCTAssertFalse(without.canFeel(.vibration))
    }

    func testCanFeel() {
        let sim = makeSim(strong()), session = connect(sim)
        var effects: [Effect] = []
        sim.onEffect = { effects.append($0) }
        func check(_ can: (vibration: Bool, chirp: Bool), _ why: String, line: UInt = #line) {
            for (what, expected) in [(CoasterFeel.vibration, can.vibration), (.chirp, can.chirp)] {
                XCTAssertEqual(session.canFeel(what), expected, "\(what), \(why)", line: line)
                effects = []; session.send(.feel(what)); pause(0.02)
                XCTAssertEqual(!effects.isEmpty, expected, "\(what), \(why)", line: line)
                clock.date += 1; sim.tick()
            }
        }
        run(sim, for: 2); check((true, true), "nothing is on")
        session.editPress { $0.vibration = 0 }; session.flushLight(); check((false, true), "vibration 0")
        session.editPress { $0.vibration = 5; $0.chirp = 0 }; session.flushLight(); check((true, false), "chirp 0")
        session.editPress { $0.chirp = 5; $0.isSilent = true }; session.flushLight(); check((true, false), "silent")
        session.editPress { $0.isSilent = false }; session.flushLight()
        session.send(.testReminder); run(sim, for: 1); check((false, false), "it reminds"); session.send(.skipReminder); run(sim, for: 2)
        session.send(.start(seconds: 1, hue: 0, flags: [])); run(sim, for: 2); check((false, false), "a timer rings"); session.send(.stop); run(sim, for: 2)
        session.send(.turnOff); run(sim, for: 1); check((false, false), "away"); session.send(.turnOn); run(sim, for: 1)
        session.setLight(.lamp(nil)); pause(0.03); run(sim, for: 1); check((true, true), "a lamp")
        sim.inRange = false; XCTAssertFalse(session.canFeel(.vibration)); XCTAssertFalse(session.canFeel(.chirp))
    }


    func testTheLightTheAppDrawsIsAsDimAsTheCoasters() throws {
        let sim = makeSim(strong(100, 100, 40)), session = connect(sim); run(sim, for: 3)
        func drawn(_ later: TimeInterval = 0) throws -> [LightEngine.Light] {
            LightEngine.picture(try XCTUnwrap(session.lightNow), at: try XCTUnwrap(session.coasterMs(at: clock.date.addingTimeInterval(later))))
        }
        func at(_ percent: Double) throws -> [LightEngine.Light] {
            var now = try XCTUnwrap(session.lightNow)
            now.dimmer = LightDimmer(percent: percent)
            return LightEngine.picture(now, at: try XCTUnwrap(session.coasterMs(at: clock.date)))
        }
        XCTAssertEqual(session.lightNow?.dimmer, LightDimmer(percent: 40), "there at once after a connect"); XCTAssertEqual(try drawn(), try at(40))
        XCTAssertNotEqual(try at(40), try at(100))
        session.editPress { $0.brightness = 80 }
        XCTAssertEqual(session.press?.brightness, 80); XCTAssertEqual(session.lightNow?.dimmer.goal, 40, "not sent yet, so it is not lighter yet")
        session.flushLight()
        let dimmer = try XCTUnwrap(session.lightNow?.dimmer), ms = try XCTUnwrap(session.coasterMs(at: clock.date))
        XCTAssertEqual(dimmer.goal, 80); XCTAssertTrue(dimmer.isMoving); XCTAssertEqual(try drawn(), try at(40), "no jump")
        XCTAssertEqual(dimmer.percent(at: ms + 125), 70, accuracy: 0.5); XCTAssertEqual(try drawn(0.25), try at(80))
        pause(0.35)
        XCTAssertEqual(session.lightNow?.dimmer, LightDimmer(percent: 80), "then a view that stands still looks once more")
        sim.write(.press, strong(100, 100, 10).encoded()) { _ in }
        XCTAssertEqual(session.lightNow?.dimmer.goal, 10); XCTAssertEqual(session.press?.brightness, 10)
        XCTAssertEqual(session.lightNow?.encoded(), session.lightNow.map { var n = $0; n.dimmer = .full; return n.encoded() })
        sim.inRange = false; XCTAssertNil(session.lightNow); sim.inRange = true
        XCTAssertEqual(session.lightNow?.dimmer, LightDimmer(percent: 10))
    }
}
