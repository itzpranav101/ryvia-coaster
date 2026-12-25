import CoasterKit
import XCTest
@testable import CoasterRemote

final class LampTests: RelayTestCase {
    private var world: World!
    private var hubs: [RelayHub] = []

    override func setUp() async throws { await MainActor.run { world = World() } }
    override func tearDown() async throws {
        await MainActor.run { hubs.forEach { $0.stop() }; hubs = []; world = nil }
    }

    private let blue = LightLook(effect: .breathe, hue: 160, saturation: 220, level: 60, speed: .normal), red = LightLook(hue: 0, level: 50)
    private var nowMs: UInt64 { world.date.unixMs - RelayState.margin }

    private func hub() -> RelayHub { let h = world.hub(); hubs.append(h); return h }
    private func connected(_ press: CoasterPress = CoasterPress(), notes: URL? = nil) async -> (World.Coaster, RemoteLink, CoasterSession) {
        let c = world.coaster(press: press), link = world.link(c, hub(), notes: notes), session = world.session(link)
        c.far.start()
        session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy && session.lightNow != nil }
        await pause(0.08)
        return (c, link, session)
    }
    private func settle(_ c: World.Coaster) { for _ in 0..<8 { world.date += 0.5; c.sim.tick() } }


    func testWhatIsSentAsAWantedState() {
        XCTAssertEqual(RelayCommand.kind(of: .press, CoasterPress().encoded()), .wanted)
        XCTAssertEqual(RelayCommand.kind(of: .lightNow, LightHold.lamp(nil).encoded()), .wanted); XCTAssertEqual(RelayCommand.kind(of: .lightNow, LightHold.lamp(blue).encoded()), .wanted)
        XCTAssertEqual(RelayCommand.kind(of: .lightNow, LightHold.preview(blue).encoded()), .preview)
        XCTAssertNil(RelayCommand.kind(of: .lightNow, Data([5]) + blue.encoded()))
    }

    func testWhichOrdersGoOverTheRelay() {
        for op in UInt8.min...UInt8.max {
            let kind: RelayCommand.Kind? = switch op { case 6...8: .wanted; case 3...5, 9, 11: .action; default: nil }
            XCTAssertEqual(RelayCommand.kind(of: .control, Data([op])), kind, "\(op)")
        }
        XCTAssertNil(RelayCommand.kind(of: .control, Data([9, 9]))); XCTAssertNil(RelayCommand.kind(of: .control, Data([11, 0])))
        for what in CoasterFeel.allCases { XCTAssertNil(RelayCommand.kind(of: .control, CoasterControl.feel(what).encoded)) }
        for length in 0...20 { XCTAssertEqual(RelayCommand.kind(of: .press, CoasterPress().encoded().prefix(length) + Data(count: max(0, length - 13))), length == 13 ? .wanted : nil, "\(length)") }
    }

    func testNoTrialFromFarAway() async throws {
        let (c, link, session) = await connected()
        var effects: [SimulatedCoaster.Effect] = [], answers: [Error?] = []
        c.sim.onEffect = { effects.append($0) }
        for what in CoasterFeel.allCases {
            XCTAssertFalse(session.canFeel(what))
            session.editPress { $0.vibration = 40; $0.chirp = 30 }
            session.send(.feel(what))
            XCTAssertEqual(session.controlStates[.feel(what)], .failed(CoasterSession.feelNeedsBluetooth))
            link.write(.control, CoasterControl.feel(what).encoded) { answers.append($0) }
        }
        await until("the strengths themselves go") { c.sim.press.vibration == 40 && c.sim.press.chirp == 30 && !session.hasUnsentChanges }
        XCTAssertEqual(answers.map { $0 as? TransportError }, [.other(CoasterSession.feelNeedsBluetooth), .other(CoasterSession.feelNeedsBluetooth)])
        for lane in [RelayTopics(c.key).wanted(.control), RelayTopics(c.key).action(.control)] {
            let command = RelayCommand(counter: nowMs + 5000, notAfter: UInt32(world.date.timeIntervalSince1970) + 60, bytes: CoasterControl.feel(.vibration).encoded)
            world.relay.take(RelayMessage(topic: lane, payload: try SealedBox.seal(command.encoded(), topic: lane, with: c.key.toCoaster)))
        }
        await until("refused twice") { c.far.refusals.count == 2 }
        XCTAssertEqual(effects, [])
    }

    func testTheStrengthsFromFarAway() async throws {
        let (c, link, session) = await connected()
        session.editPress { $0.vibration = 55 }; session.editPress { $0.brightness = 30 }
        await until("saved") { !session.hasUnsentChanges && c.sim.press == CoasterPress(vibration: 55, brightness: 30) }
        await until("the picture is as dim") { session.lightNow?.dimmer.goal == 30 }
        world.goOffline(c, link)
        session.editPress { $0.chirp = 0 }; await until("waits") { link.pending == [.press] }
        world.date += 5
        session.editPress { $0.vibration = 0 }
        await until("both in one") { (self.world.waiting(c, .press).flatMap { try? CoasterPress(data: $0.bytes) }) == CoasterPress(vibration: 0, chirp: 0, brightness: 30) }
        XCTAssertEqual(session.press, CoasterPress(vibration: 0, chirp: 0, brightness: 30))
        c.far.isOnline = true
        await until("fetched") { link.isReachable && link.pending.isEmpty && !session.hasUnsentChanges }
        XCTAssertEqual(c.sim.press, CoasterPress(vibration: 0, chirp: 0, brightness: 30)); XCTAssertEqual(session.press, c.sim.press)
    }

    func testTwoPhonesAtTwoSliders() async throws {
        let c = world.coaster(isNear: true, press: CoasterPress()), far = world.session(world.link(c, hub())), near = world.session(BestLink(bluetooth: c.far.bluetooth))
        c.far.start(); far.start(); near.start()
        await until("both there") { [far, near].allSatisfy { $0.isConnected && $0.press != nil && !$0.syncState.isBusy } }
        await pause(0.08)
        near.editPress { $0.vibration = 20 }
        await until("heard far away") { far.press?.vibration == 20 }
        world.date += 5
        far.editPress { $0.brightness = 70 }
        await until("heard nearby") { near.press == CoasterPress(vibration: 20, brightness: 70) }
        world.date += 5
        near.editPress { $0.chirp = 10; $0.brightness = 50 }
        await until("the later one of two") { far.press == CoasterPress(vibration: 20, chirp: 10, brightness: 50) }
        XCTAssertEqual(c.sim.press, near.press); XCTAssertFalse(near.hasUnsentChanges || far.hasUnsentChanges)
    }

    func testNotesFromBeforeTheStrengths() async throws {
        let url = tempURL("notes.json"), old = Data([1, 1, 0, 1, 1, 20, 125, 100, 0, 0]), code = CoasterCharacteristic.press.code
        var notes = RemoteNotes(url: url)
        notes.learn(code, .init(at: 1, bytes: old), keep: true)
        notes.overrides[code] = .init(at: 9_000_000_000_000, bytes: old); notes.wishes[code] = .init(counter: 9_000_000_000_000, madeAt: 1, bytes: old)
        notes.overrides[CoasterCharacteristic.presence.code] = .init(at: 5, bytes: Data([1, 9]))
        let read = RemoteNotes(url: url)
        XCTAssertNil(read.known[code]); XCTAssertNil(read.overrides[code]); XCTAssertNil(read.wishes[code])
        XCTAssertEqual(read.overrides[CoasterCharacteristic.presence.code]?.bytes, Data([1, 9]), "the rest stays")
        let (c, link, session) = await connected(notes: url)
        session.editPress { $0.vibration = 15 }
        await until("saved") { !session.hasUnsentChanges && c.sim.press == CoasterPress(vibration: 15) && link.pending.isEmpty }
    }

    func testTheFullestStateFits() async throws {
        let c = world.coaster("The one by the windo", press: CoasterPress(action: .off, isSilent: true, lamp: blue)), bluetooth = c.far.bluetooth
        c.far.start()
        c.far.isNear = true
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.press) && self.world.state(c)?.isDated == true }
        let plan = LightPlan(isOn: true, periods: (UInt16(0)..<12).map { LightPeriod(startMinute: $0 * 60) })
        let list = (UInt8(0)..<8).map { CoasterAlarm(id: $0, isOn: false, minute: 9) }
        for (what, bytes) in [(.settings, c.sim.cfg.encoded()), (.presence, Data([1, 9])), (.identity, Data("The one by the windo".utf8)), (.lightPlan, plan.encoded()), (.alarms, CoasterAlarm.encoded(list)),
                              (.press, CoasterPress(action: .off, isSilent: true, lamp: blue).encoded()), (.lightNow, LightHold.lamp(red).encoded()), (.control, ControlOpcode.turnOn.encoded)] as [(CoasterCharacteristic, Data)] {
            bluetooth.write(what, bytes) { XCTAssertNil($0) }
        }
        await until("told") { self.world.state(c)?.lastCounters.count == 8 }
        let state = try XCTUnwrap(world.state(c))
        for what in [CoasterCharacteristic.settings, .status, .timer, .presence, .identity, .lightPlan, .alarms, .lightNow, .press] { XCTAssertNotNil(state[what], "\(what)") }
        XCTAssertEqual(state[.press], CoasterPress(action: .off, isLampOn: true, isSilent: true, lamp: red).encoded())
        XCTAssertLessThanOrEqual(try XCTUnwrap(world.relay.retained[RelayTopics(c.key).state]).count + (11 - 8) * 9, 600)
    }


    func testTheLampFromFarAway() async throws {
        let (c, link, session) = await connected()
        XCTAssertTrue(session.supportsPress && link.supports(.press)); XCTAssertEqual(session.press, CoasterPress()); XCTAssertFalse(session.isLamp)
        c.sim.pressButton()
        await until("a tap is seen") { session.isLamp }
        XCTAssertNil(session.nextEvent(at: world.date)); XCTAssertEqual(session.isOn, true)
        settle(c)
        session.setLight(.plan)
        await until("ended") { !c.sim.press.isLampOn && !session.isLamp }
        settle(c)
        session.setLight(.lamp(blue))
        await until("on again") { c.sim.press == CoasterPress(isLampOn: true, lamp: self.blue) && session.isLamp && session.press?.lamp == self.blue }
        session.editPress { $0.action = .off; $0.isSilent = true }
        await until("saved") { !session.hasUnsentChanges && c.sim.press == CoasterPress(action: .off, isLampOn: true, isSilent: true, lamp: self.blue) }
        guard case .saved = session.pressSave else { return XCTFail("\(session.pressSave)") }
        XCTAssertTrue(session.isLamp, "an edit does not end it")
        session.send(.turnOff)
        await until("away") { session.isOn == false && !session.isLamp }
        session.setLight(.lamp(nil))
        await until("whoever asks for a lamp wants light") { c.sim.mode == .atDesk && session.isOn == true && session.isLamp }
        XCTAssertEqual(session.problems, [:]); XCTAssertEqual(c.far.refusals, [])
    }

    func testSkippingAReminderFromFarAway() async throws {
        let (c, link, session) = await connected()
        session.send(.testReminder)
        await until("it reminds") { session.status?.reminding == true && session.controlStates[.testReminder]?.isDone == true }
        settle(c)
        session.send(.skipReminder)
        await until("skipped") { session.controlStates[.skipReminder]?.isDone == true }
        XCTAssertFalse(c.sim.reminding); XCTAssertEqual(session.status?.reminding, false); XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertFalse(session.isLamp)
        XCTAssertEqual(c.far.refusals, [])
        world.goOffline(c, link)
        session.send(.skipReminder)
        await until("said") { if case .failed? = session.controlStates[.skipReminder] { return true } else { return false } }
        XCTAssertEqual(link.pending, []); XCTAssertNil(world.waiting(c, .control))
    }

    func testADrinkElsewhereFromFarAway() async throws {
        let (c, link, session) = await connected()
        func state() -> ControlState? { session.controlStates[.hadDrink] }
        for _ in 0..<20 { world.date += 30; c.sim.tick() }
        let sips = c.sim.drinksToday, logged = c.sim.log.count, counters = c.far.lastCounters
        session.send(.hadDrink)
        await until("the wait begins again") { state()?.isDone == true }
        XCTAssertEqual(c.far.carriedOut.last?.0, .control); XCTAssertEqual(c.far.carriedOut.last?.1, Data([11]))
        XCTAssertEqual(session.status?.sinceDrinkS, 0); XCTAssertEqual(session.nextReminder(at: world.date), .inSeconds(3600))
        XCTAssertEqual(c.sim.drinksToday, sips); XCTAssertEqual(c.sim.log.count, logged)
        XCTAssertEqual(c.far.lastCounters.keys.filter { c.far.lastCounters[$0] != counters[$0] }, [CoasterCharacteristic.control.code], "its own message, and nothing else")
        settle(c); session.send(.testReminder)
        await until("it reminds") { session.status?.reminding == true && session.controlStates[.testReminder]?.isDone == true }
        settle(c); session.send(.hadDrink)
        await until("silent") { !c.sim.reminding && session.status?.reminding == false && state()?.isDone == true }
        XCTAssertEqual(c.far.refusals, [])
        settle(c); session.send(.turnOff)
        await until("away") { session.isOn == false && session.controlStates[.turnOff]?.isDone == true }
        settle(c); session.send(.hadDrink)
        await until("nothing came of it") { if case .sent? = state() { return true } else { return false } }
        world.goOffline(c, link)
        session.send(.hadDrink)
        await until("said") { if case .failed? = state() { return true } else { return false } }
        XCTAssertEqual(link.pending, []); XCTAssertNil(world.waiting(c, .control))
    }

    func testADrinkElsewhereForOlderSoftware() async throws {
        let bus = LossyBus(world.relay.connect()), c = world.coaster(bus: bus), link = world.link(c, hub()), session = world.session(link)
        let orders = RelayTopics(c.key).action(.control)
        bus.loses = { $0.topic == orders }
        c.far.start(); session.start()
        await until("connected") { session.isConnected && !session.syncState.isBusy && session.lightNow != nil }
        await pause(0.08)
        world.sip(c)
        await until("heard of the sip") { session.status?.sinceDrinkS == 0 && session.status?.drinksToday == UInt16(c.sim.drinksToday) }
        await pause(0.08)
        world.date += 1
        session.send(.hadDrink); XCTAssertEqual(session.controlStates[.hadDrink], .running)
        world.date += 20; c.sim.tick()
        await until("nothing came of it") { if case .sent? = session.controlStates[.hadDrink] { return true } else { return false } }
        XCTAssertTrue(session.isConnected && link.isReachable && !link.isSilent); XCTAssertEqual(session.problems, [:]); XCTAssertEqual(session.status?.sinceDrinkS, 0)
        session.send(.turnOff)
        await until("away") { c.sim.mode == .away && session.isOn == false }
    }

    func testStoppingAnAlarmFromFarAwayLeavesTheTimer() async throws {
        let (c, _, session) = await connected()
        let minute = UInt16(Int(world.date.timeIntervalSince1970 / 60) % 1440 + 1)
        session.send(.start(seconds: 1500, hue: 3, flags: []))
        session.editAlarms { $0 = [CoasterAlarm(id: 9, minute: minute)] }; session.flushLight()
        await until("both set") { session.timer?.phase == .running && !session.hasUnsentChanges }
        while !c.sim.isRinging { world.date += 0.5; c.sim.tick() }
        await until("it rings") { session.lightNow?.source == .alarmRinging }
        var done: Bool?
        session.send(.stop) { done = $0 }
        await until("answered") { done != nil }
        XCTAssertEqual(done, true); XCTAssertFalse(c.sim.isRinging); XCTAssertEqual(session.timer?.phase, .running); XCTAssertNil(session.problems[.timer])
    }

    func testWishesForACoasterOutOfReach() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        session.setLight(.lamp(blue)); session.editPress { $0.action = .off }
        await until("both wait") { Set(link.pending) == [.lightNow, .press] }
        await until("shown as wanted") { session.isLamp && session.press == CoasterPress(action: .off, isLampOn: true, lamp: self.blue) }
        session.send(.turnOff)
        await until("the lamp is taken back") { Set(link.pending) == [.control, .press] && self.world.waiting(c, .lightNow) == nil }
        XCTAssertEqual(session.isOn, false); XCTAssertFalse(session.isLamp)
        world.date += 10
        session.setLight(.lamp(red))
        await until("and now the off") { Set(link.pending) == [.lightNow, .press] && self.world.waiting(c, .control) == nil }
        await until("shown") { session.isLamp && session.isOn == true && session.press?.lamp == self.red }
        c.far.isOnline = true
        await until("fetched") { link.pending.isEmpty && c.sim.press.isLampOn && c.sim.press.action == .off }
        XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertEqual(c.sim.press.lamp, red); XCTAssertTrue(session.isLamp)
    }

    func testChangingOnesMindFarAway() async throws {
        for offline in [false, true] { for wait in [0, 0.03] {
            let (c, link, session) = await connected()
            if offline { world.goOffline(c, link) }
            session.editPress { $0.isSilent = true }; session.flushLight()
            if wait > 0 { await pause(wait) }
            session.editPress { $0.isSilent = false; $0.lamp = red }; session.flushLight()
            if offline { await pause(0.1); c.far.isOnline = true }
            await until("settled") { link.isReachable && link.pending.isEmpty && !session.hasUnsentChanges && c.sim.press.lamp == self.red }
            await pause(0.1)
            XCTAssertEqual(c.sim.press, CoasterPress(lamp: red), "\(offline) \(wait)"); XCTAssertEqual(session.press, c.sim.press, "\(offline) \(wait)")
            session.stop()
        } }
    }

    func testTheNewerOfTwoWaitingLooksStays() async throws {
        for pressLast in [false, true] {
            let (c, link, session) = await connected()
            world.goOffline(c, link)
            if pressLast { session.setLight(.lamp(blue)) } else { session.editPress { $0.lamp = blue; $0.isSilent = true } }
            await until("the first waits") { link.pending.count == 1 }
            world.date += 5
            if pressLast { session.editPress { $0.lamp = red; $0.isSilent = true } } else { session.setLight(.lamp(red)) }
            await until("both wait, with one look") {
                let light = self.world.waiting(c, .lightNow).flatMap { try? LightHold(data: $0.bytes) }, press = self.world.waiting(c, .press).flatMap { try? CoasterPress(data: $0.bytes) }
                return Set(link.pending) == [.lightNow, .press] && light == .lamp(pressLast ? nil : self.red) && press?.lamp == self.red && press?.isSilent == true
            }
            XCTAssertEqual(session.press, CoasterPress(isLampOn: true, isSilent: true, lamp: red)); XCTAssertTrue(session.isLamp)
            c.far.isOnline = true
            await until("fetched") { link.isReachable && link.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.press, CoasterPress(isLampOn: true, isSilent: true, lamp: red)); XCTAssertEqual(session.press, c.sim.press)
            XCTAssertFalse(session.hasUnsentChanges)
            session.stop()
        }
    }

    func testAnOldWishForALampDoesNotWakeItUp() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        session.setLight(.lamp(blue))
        await until("waits") { link.pending == [.lightNow] }
        world.date += 600
        c.far.isNear = true
        let bluetooth = c.far.bluetooth
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.control) }
        bluetooth.write(.control, ControlOpcode.turnOff.encoded) { XCTAssertNil($0) }
        c.far.isNear = false
        c.far.isOnline = true
        await until("fetched") { link.isReachable && link.pending.isEmpty }
        await until("shown") { session.isOn == false && !session.isLamp }
        await pause(0.1)
        XCTAssertEqual(c.sim.mode, .away); XCTAssertFalse(c.sim.press.isLampOn); XCTAssertEqual(c.sim.press.lamp, blue, "its look is kept")
    }

    func testAnOldWishForALampStillEndsAHold() async throws {
        for look in [nil, red] {
            let (c, link, session) = await connected(CoasterPress(action: .off))
            session.setLight(.always(blue))
            await until("held") { c.far.carriedOut.contains { $0.0 == .lightNow } }
            settle(c)
            world.goOffline(c, link)
            session.setLight(.lamp(look))
            await until("waits") { link.pending == [.lightNow] }
            world.date += 600
            c.sim.pressButton()
            c.far.isOnline = true
            await until("fetched") { link.isReachable && link.pending.isEmpty }
            await pause(0.1)
            XCTAssertEqual(c.sim.mode, .away); XCTAssertFalse(c.sim.press.isLampOn)
            c.sim.pressButton(); settle(c)
            await until("back") { session.isOn == true && session.lightNow?.source == .gauge }
            session.stop()
        }
    }


    func testATapThatMakesALampCounts() async throws {
        let (c, _, _) = await connected(), light = CoasterCharacteristic.lightNow.code, control = CoasterCharacteristic.control.code
        var counters: [UInt8: UInt64] { c.far.lastCounters.filter { $0.key != CoasterCharacteristic.numberedLog.code } }
        for isLamp in [true, false] {
            world.date += 10
            c.sim.pressButton()
            XCTAssertEqual(c.sim.press.isLampOn, isLamp); XCTAssertEqual(counters, [light: nowMs, control: nowMs], "of the light, and that it is on")
        }
        c.sim.pressButton()
        let before = nowMs
        world.date += 10
        c.far.isNear = true
        let bluetooth = c.far.bluetooth
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.control) }
        bluetooth.write(.control, ControlOpcode.turnOff.encoded) { _ in }
        XCTAssertEqual(counters, [light: before, control: nowMs])
        world.date += 10
        bluetooth.write(.lightNow, LightHold.lamp(nil).encoded()) { _ in }
        XCTAssertEqual(counters, [light: nowMs, control: nowMs], "back at the desk by it")
        let there = nowMs
        world.date += 10
        bluetooth.write(.lightNow, LightHold.lamp(blue).encoded()) { _ in }; bluetooth.write(.lightNow, LightHold.plan.encoded()) { _ in }
        XCTAssertEqual(counters, [light: nowMs, control: there], "written, and there already: only the light")
        world.date += 10
        bluetooth.write(.press, CoasterPress(action: .off).encoded()) { _ in }
        XCTAssertEqual(counters[CoasterCharacteristic.press.code], nowMs); XCTAssertEqual(counters.count, 3)
    }

    func testATapBeatsAnOlderHoldThatWaits() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        session.setLight(.always(red))
        await until("waits") { link.pending == [.lightNow] }
        world.date += 600
        c.sim.pressButton()
        c.far.isOnline = true
        await until("settled") { link.isReachable && link.pending.isEmpty && session.isLamp }
        await pause(0.1)
        XCTAssertTrue(c.sim.press.isLampOn); XCTAssertEqual(c.sim.press.lamp, CoasterPress.standardLamp)
        XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .lightNow })
    }

    func testATapBeatsAnOlderOffThatWaits() async throws {
        for off in [ControlOpcode.turnOff, .offUntilBack] { for ends in [false, true] {
            let (c, link, session) = await connected(), hint = "\(off), ends \(ends)"
            if ends { c.sim.pressButton(); await until("a lamp") { session.isLamp } }
            world.goOffline(c, link)
            session.send(off)
            await until("waits, \(hint)") { link.pending == [.control] && session.isOn == false }
            world.date += 600
            c.sim.pressButton()
            XCTAssertEqual(c.sim.press.isLampOn, !ends)
            c.far.isOnline = true
            await until("settled, \(hint)") { link.isReachable && link.pending.isEmpty && session.isLamp == !ends && session.isOn == true }
            await until("and gone from the relay, \(hint)") { self.world.waiting(c, .control) == nil }
            XCTAssertEqual(c.sim.mode, .atDesk, hint); XCTAssertEqual(c.sim.press.isLampOn, !ends, hint)
            XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .control }, hint)
            session.stop()
        } }
    }

    func testALampOverBluetoothBeatsAnOlderOffThatWaits() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        session.send(.turnOff)
        await until("waits") { link.pending == [.control] }
        world.date += 600
        c.far.isNear = true
        let bluetooth = c.far.bluetooth
        bluetooth.start()
        await until("beside it") { bluetooth.supports(.control) }
        XCTAssertEqual(c.sim.mode, .atDesk)
        bluetooth.write(.lightNow, LightHold.lamp(nil).encoded()) { XCTAssertNil($0) }
        c.far.isNear = false
        c.far.isOnline = true
        await until("settled") { link.isReachable && link.pending.isEmpty && session.isLamp && session.isOn == true }
        await pause(0.1)
        XCTAssertEqual(c.sim.mode, .atDesk); XCTAssertTrue(c.sim.press.isLampOn)
        XCTAssertFalse(c.far.carriedOut.contains { $0.0 == .control })
    }

    func testANewerOffBeatsTheTap() async throws {
        let (c, link, session) = await connected()
        world.goOffline(c, link)
        c.sim.pressButton()
        world.date += 600
        session.send(.turnOff)
        await until("waits") { link.pending == [.control] }
        c.far.isOnline = true
        await until("off") { c.sim.mode == .away && link.pending.isEmpty && session.isOn == false }
        XCTAssertFalse(c.sim.press.isLampOn); XCTAssertFalse(session.isLamp)
    }


    func testFromBluetoothToTheRelayAndBack() async throws {
        let c = world.coaster(isNear: true, press: CoasterPress(lamp: blue)), remote = world.link(c, hub()), link = BestLink(bluetooth: c.far.bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3), session = world.session(link)
        c.far.start()
        session.start()
        await until("near") { session.isConnected && link.route == .bluetooth && session.press != nil && !session.syncState.isBusy }
        session.setLight(.lamp(nil))
        await until("a lamp") { session.isLamp }
        c.far.isNear = false
        await until("far") { link.route == .internet && session.isConnected }
        XCTAssertTrue(session.isLamp, "still, and at once"); XCTAssertEqual(session.press, CoasterPress(isLampOn: true, lamp: blue))
        settle(c)
        c.sim.pressButton()
        await until("ended by hand") { !session.isLamp }
        XCTAssertFalse(session.canFeel(.vibration), "only beside it")
        session.editPress { $0.isSilent = true; $0.vibration = 30; $0.brightness = 40 }
        await until("silent") { c.sim.press.isSilent && !session.hasUnsentChanges }
        world.date += 1
        c.far.isNear = true
        await until("near again") { link.route == .bluetooth && session.isConnected && !session.syncState.isBusy }
        XCTAssertEqual(session.press, CoasterPress(isSilent: true, lamp: blue, vibration: 30, brightness: 40)); XCTAssertEqual(session.press, c.sim.press)
        XCTAssertEqual(session.lightNow?.dimmer.goal, 40)
        var effects: [SimulatedCoaster.Effect] = []
        c.sim.onEffect = { effects.append($0) }
        XCTAssertTrue(session.canFeel(.vibration))
        session.editPress { $0.vibration = 45 }; session.send(.feel(.vibration))
        await until("felt, at the strength just set") { effects == [.vibrateSoftly(force: 45)] }
        session.editPress { $0.chirp = 5; $0.brightness = 90 }; c.far.isNear = false
        await until("handed over") { link.route == .internet && c.sim.press == CoasterPress(isSilent: true, lamp: self.blue, vibration: 45, chirp: 5, brightness: 90) && !session.hasUnsentChanges }
        XCTAssertEqual(session.press, c.sim.press); XCTAssertEqual(effects.count, 1)
    }

    func testTwoDevicesAtOneSetting() async throws {
        let c = world.coaster(isNear: true, beat: 0.1, press: CoasterPress(lamp: blue)), near = world.link(c, hub()), link = world.link(c, hub())
        let phone = world.session(BestLink(bluetooth: c.far.bluetooth, remote: near, handOverLimit: 0.3, patience: 0.3)), mac = world.session(link)
        c.far.start(); phone.start(); mac.start()
        await until("both connected") { [phone, mac].allSatisfy { $0.isConnected && $0.press != nil && $0.lightNow != nil && !$0.syncState.isBusy } }
        func agree(_ wish: CoasterPress, _ what: String) async {
            for _ in 0..<60 where !(c.sim.press == wish && phone.press == wish && mac.press == wish) { world.date += 1; c.sim.tick(); link.updateReach(); near.updateReach(); await pause(0.03) }
            XCTAssertEqual(c.sim.press, wish, what); XCTAssertEqual(phone.press, wish, "\(what), on the iPhone"); XCTAssertEqual(mac.press, wish, "\(what), on the Mac")
            XCTAssertEqual(phone.lightNow?.dimmer.goal, Double(wish.brightness), what); XCTAssertEqual(mac.lightNow?.dimmer.goal, Double(wish.brightness), what)
        }
        var percent: UInt8 = 100
        func drag(to end: UInt8) async { while percent != end { percent = percent > end ? percent - 1 : percent + 1; world.date += 0.05; phone.editPress { $0.brightness = percent }; await pause(0.012) } }
        await drag(to: 80)
        await until("the Mac hears of it") { mac.press?.brightness != 100 }
        mac.editPress { $0.isSilent = true; $0.vibration = 30 }
        await drag(to: 60)
        await until("the Mac's change is there, the finger has not left the slider") { c.sim.press.isSilent && c.sim.press.vibration == 30 }
        await drag(to: 20)
        await agree(CoasterPress(isSilent: true, lamp: blue, vibration: 30, brightness: 20), "after the drag")
        mac.editPress { $0.vibration = 80; $0.chirp = 0 }
        await agree(CoasterPress(isSilent: true, lamp: blue, vibration: 80, chirp: 0, brightness: 20), "the Mac alone")
        var effects: [SimulatedCoaster.Effect] = []
        c.sim.onEffect = { effects.append($0) }
        phone.send(.feel(.vibration)); await until("half is the most while it is silent") { effects == [.vibrateSoftly(force: 50)] }
        phone.editPress { $0.isSilent = false }
        await agree(CoasterPress(lamp: blue, vibration: 80, chirp: 0, brightness: 20), "the iPhone alone")
        phone.send(.feel(.vibration)); await until("then as strong as the Mac set it") { effects == [.vibrateSoftly(force: 50), .vibrate(force: 80)] }
        phone.stop(); mac.stop()
    }

    func testTheLampInAnyWeather() async throws {
        for seed in Self.weather {
            var rng = SplitMix64(seed: seed &+ 1000)
            let c = world.coaster(isNear: true, beat: 0.1, press: CoasterPress()), remote = world.link(c, hub()), link = BestLink(bluetooth: c.far.bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3)
            let session = world.session(link)
            c.far.start()
            session.start()
            await until("connected") { session.isConnected && session.press != nil && session.lightNow != nil && !session.syncState.isBusy }
            var said: [String] = [], wish = CoasterPress()
            for step in 1...50 {
                let look = LightLook(hue: UInt8(step * 4))
                let n = UInt8(step * 2 % 101)
                switch Int.random(in: 0..<17, using: &rng) {
                case 0: c.far.isNear.toggle(); said.append(c.far.isNear ? "near" : "far")
                case 1, 2: c.far.isOnline.toggle(); said.append(c.far.isOnline ? "wifi" : "no wifi")
                case 3, 4: world.date += .random(in: 1...200, using: &rng); remote.updateReach(); c.sim.tick(); said.append("time")
                case 5: wish.lamp = look; session.editPress { $0.lamp = look }; said.append("look \(look.hue)")
                case 6: wish.action = step % 2 == 0 ? .lamp : .off; session.editPress { $0.action = wish.action }; said.append("\(wish.action)")
                case 7: wish.isSilent.toggle(); session.editPress { $0.isSilent = wish.isSilent }; said.append("silent \(wish.isSilent)")
                case 8 where session.isConnected && link.route != .none: session.setLight(.lamp(nil)); said.append("lamp")
                case 9 where session.isConnected: session.setLight(.plan); said.append("plan")
                case 10 where session.isConnected && session.controlStates[.turnOff] != .running: session.send(.turnOff); said.append("off")
                case 11: c.sim.pressButton(); said.append("tap")
                case 12: wish.vibration = n; session.editPress { $0.vibration = n }; said.append("vibration \(n)")
                case 13: wish.chirp = n; session.editPress { $0.chirp = n }; said.append("chirp \(n)")
                case 14: wish.brightness = max(n, 10); session.editPress { $0.brightness = n }; said.append("brightness \(n)")
                case 15: if session.canFeel(.vibration) { session.send(.feel(.vibration)); said.append("feel") }
                default: await pause(.random(in: 0.005...0.06, using: &rng))
                }
                XCTAssertFalse(c.sim.mode == .away && c.sim.press.isLampOn, "never both")
                if Bool.random(using: &rng) { await pause(0.004) }
            }
            c.far.isOnline = true; c.far.isNear = Bool.random(using: &rng)
            said.append(c.far.isNear ? "calm, near" : "calm, far")
            for _ in 0..<30 { world.date += 5; c.sim.tick(); remote.updateReach(); await pause(0.05) }
            let hint = "seed \(seed): \(said.joined(separator: ", "))"
            XCTAssertTrue(session.isConnected && !session.hasUnsentChanges && remote.pending.isEmpty, "\(hint): \(session.link) \(remote.pending) \(session.pressSave)")
            wish.isLampOn = c.sim.press.isLampOn
            XCTAssertEqual(c.sim.press, wish, hint); XCTAssertEqual(session.press, c.sim.press, hint)
            XCTAssertEqual(session.lightNow?.dimmer.goal, Double(wish.brightness), hint); XCTAssertNotEqual(session.controlStates[.feel(.vibration)], .running, hint)
            XCTAssertEqual(session.isLamp, c.sim.press.isLampOn, hint); XCTAssertEqual(session.isOn, c.sim.mode == .atDesk, hint)
            session.stop(); c.far.stop(); hubs.forEach { $0.stop() }; hubs = []
        }
    }
}
