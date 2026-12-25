import CoasterKit
import XCTest
@testable import CoasterRemote

final class WeatherTests: RelayTestCase {
    @MainActor private final class Witness {
        final class Change: CustomStringConvertible {
            let at: Date, what: CoasterCharacteristic, value: Data, by: String
            var isVague = false
            enum Outcome { case open, done, overtaken, failed }
            var outcome = Outcome.open
            init(_ at: Date, _ what: CoasterCharacteristic, _ value: Data, _ by: String) { self.at = at; self.what = what; self.value = value; self.by = by }
            var description: String { "\(Int(at.timeIntervalSince1970) - 1_797_940_800) \(by) \(what) \(value.prefix(18).hex) \(outcome)\(isVague ? ", vague" : "")" }
        }
        private(set) var changes: [Change] = [], oneOffs: [Date] = []
        private(set) var stubborn: [Change] = []
        var isAsked = false
        let now: () -> Date
        init(now: @escaping () -> Date) { self.now = now }

        static func value(_ what: CoasterCharacteristic, _ bytes: Data) -> Data { what == .settings ? Data(bytes.dropFirst(2).prefix(2)) : what == .press ? Data(bytes.suffix(3)) : bytes }
        static func isChange(_ what: CoasterCharacteristic, _ bytes: Data) -> Bool {
            what == .control ? [ControlOpcode.turnOn.encoded, ControlOpcode.turnOff.encoded].contains(bytes)
                : [.settings, .presence, .identity, .lightPlan, .alarms, .press].contains(what)
        }

        func note(_ what: CoasterCharacteristic, _ bytes: Data, _ by: String, isVague: Bool = false) -> (Error?) -> Void {
            if bytes == ControlOpcode.findMe.encoded { oneOffs.append(now()) }
            guard Self.isChange(what, bytes) else { return { _ in } }
            let change = Change(now(), what, Self.value(what, bytes), by)
            change.isVague = isVague
            if !isAsked, what != .control, changes.contains(where: { $0.by == by && $0.what == what && $0.value == change.value && $0.outcome == .overtaken }) { stubborn.append(change) }
            changes.append(change)
            return { change.outcome = $0 == nil ? .done : $0 as? TransportError == RemoteLink.overtaken ? .overtaken : .failed }
        }

        static let sameTime: TimeInterval = 3.2

        func mayBe(_ what: CoasterCharacteristic) -> [Change] {
            let all = changes.filter { $0.what == what }
            guard let last = all.filter({ $0.outcome == .done && !$0.isVague }).map(\.at).max() else { return [] }
            return all.filter { $0.at >= last - Self.sameTime }
        }
        var wronglyOvertaken: [Change] {
            changes.filter { c in c.outcome == .overtaken && c.by != "B" && !(c.what == .control && oneOffs.contains { $0 >= c.at }) && !changes.contains { $0 !== c && $0.what == c.what && $0.at >= c.at - Self.sameTime && $0.by != c.by } }
        }
    }

    @MainActor private final class Overheard: CoasterTransport {
        private let inner: CoasterTransport, witness: Witness, by: String, isVague: () -> Bool
        init(_ inner: CoasterTransport, _ witness: Witness, by: String, isVague: @escaping () -> Bool = { false }) {
            self.inner = inner; self.witness = witness; self.by = by; self.isVague = isVague
        }
        var onEvent: ((TransportEvent) -> Void)? { get { inner.onEvent } set { inner.onEvent = newValue } }
        var displayName: String { inner.displayName }
        var isDemo: Bool { inner.isDemo }
        var valuesTakenAt: Date? { inner.valuesTakenAt }
        func supports(_ c: CoasterCharacteristic) -> Bool { inner.supports(c) }
        func start() { inner.start() }
        func stop() { inner.stop() }
        func read(_ c: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) { inner.read(c, completion: completion) }
        func write(_ c: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
            let answer = witness.note(c, data, by, isVague: isVague())
            inner.write(c, data) { answer($0); completion($0) }
        }
    }

    @MainActor private final class Phone {
        let name: String, bus: LossyBus, notes: URL
        private(set) var hub: RelayHub, remote: RemoteLink, session: CoasterSession
        private let make: () -> (RelayHub, RemoteLink, CoasterSession)

        init(_ name: String, _ world: World, _ c: World.Coaster, _ witness: Witness, isNear: Bool, ahead: TimeInterval, notes: URL, handsOver: Bool = true) {
            let bus = LossyBus(world.relay.connect()), clock = World.Coaster.Clock()
            clock.ahead = ahead
            (self.name, self.bus, self.notes) = (name, bus, notes)
            make = {
                let hub = RelayHub(bus: bus), remote = world.link(c, hub, notes: notes, clock: clock)
                let bluetooth: CoasterTransport = !isNear ? DeadBluetooth() : handsOver ? Overheard(c.far.bluetooth, witness, by: name + " nearby") : c.far.bluetooth
                let link = BestLink(bluetooth: bluetooth, remote: remote, handOverLimit: 0.3, patience: 0.3)
                return (hub, remote, world.session(Overheard(link, witness, by: name) { ahead < -1 && !remote.isClockKnown }, clock: clock))
            }
            (hub, remote, session) = make()
        }
        func start() { hub.start(); session.start() }
        func stop() { session.stop(); hub.stop() }
        func restart() { stop(); (hub, remote, session) = make(); start() }

        var isBusy: Bool {
            session.controlStates.values.contains(.running) || [session.saveState, session.lightPlanSave, session.alarmsSave, session.pressSave].contains { $0 == .saving || $0 == .pending }
        }
        var isSettled: Bool { session.isConnected && remote.isReachable && !session.hasUnsentChanges && remote.pending.isEmpty && !isBusy }
        var report: String {
            "\(name): \(session.link), reachable \(remote.isReachable), pending \(remote.pending), \(session.saveState) \(session.lightPlanSave) \(session.alarmsSave) \(session.pressSave) \(session.controlStates) \(session.problems)"
        }
    }

    func testTheNewestChangeWinsWhoeverMakesIt() async throws { for seed in Self.weather { await weather(seed, countsOwnChanges: true) } }
    func testTheNewestChangeWinsWithCountersFromTheFuture() async throws { for seed in Self.weather { await weather(seed, countsOwnChanges: true, countedAhead: 7200) } }

    private func weather(_ seed: UInt64, countsOwnChanges: Bool, countedAhead: TimeInterval = 0) async {
        var rng = SplitMix64(seed: seed &* 7919)
        let world = World(), c = world.coaster("Desk", seed: seed, isNear: true, beat: 0.1), witness = Witness { world.date }
        c.far.countsOwnChanges = countsOwnChanges
        c.far.start()
        if countedAhead > 0 {
            c.clock.ahead = countedAhead
            let beside = c.far.bluetooth
            beside.start()
            await until("beside it, seed \(seed)") { beside.supports(.settings) && world.state(c)?.isDated == true }
            for (what, bytes) in [(CoasterCharacteristic.settings, c.sim.cfg.encoded()), (.presence, c.sim.presence.encoded()), (.identity, Data("Desk".utf8)),
                                  (.lightPlan, c.sim.plan.encoded()), (.alarms, CoasterAlarm.encoded(c.sim.alarms)), (.press, c.sim.press.encoded()), (.control, ControlOpcode.turnOn.encoded)] {
                beside.write(what, bytes) { XCTAssertNil($0) }
            }
            XCTAssertEqual(c.far.lastCounters.count, 7)
            c.clock.ahead = 0
            c.sim.write(.time, TimeSync.encode(date: world.date, timeZone: .gmt)) { _ in }
            beside.stop()
            world.sip(c)
        }
        let a = Phone("A", world, c, witness, isNear: true, ahead: 0, notes: tempURL("a.json"), handsOver: countedAhead == 0)
        let b = Phone("B", world, c, witness, isNear: false, ahead: countedAhead > 0 ? 0.1 : [0.1, 0.1, -20, -900].randomElement(using: &rng)!, notes: tempURL("b.json"))
        for p in [a, b] { p.start() }
        await until("connected, seed \(seed)") { [a, b].allSatisfy { $0.session.isConnected && $0.session.deviceSettings != nil && $0.session.lightNow != nil && !$0.session.syncState.isBusy } }
        await pause(0.1)
        var said: [String] = []
        func say(_ what: String) { said.append("\(Int(world.date.timeIntervalSince1970) - 1_797_940_800) \(what)") }

        for step in 1...60 {
            world.date += .random(in: 4...30, using: &rng)
            c.sim.tick()
            for p in [a, b] { p.remote.updateReach() }
            let p = Int.random(in: 0..<3, using: &rng) == 0 ? b : a, n = UInt8(step)
            let what = Int.random(in: 0..<22, using: &rng)
            if countedAhead > 0, [3, 4, 13, 14, 15].contains(what) { continue }
            switch what {
            case 0, 1: c.far.isNear.toggle(); say(c.far.isNear ? "near" : "far")
            case 2: c.far.isOnline.toggle(); say(c.far.isOnline ? "wifi" : "no wifi")
            case 3: world.relay.isUp.toggle(); say(world.relay.isUp ? "relay" : "no relay")
            case 4: p.bus.isStuck.toggle(); say("\(p.name) \(p.bus.isStuck ? "stuck" : "free")")
            case 5: world.date += .random(in: 60...400, using: &rng); c.sim.tick(); say("time")
            case 6: p.session.edit { $0.goalSips = UInt16(step) }; say("\(p.name) goal \(step)")
            case 7: p.session.editAlarms { $0 = [CoasterAlarm(id: 1, isOn: false, minute: UInt16(step))] }; say("\(p.name) alarm \(step)")
            case 8: p.session.editLightPlan { $0.periods = [LightPeriod(startMinute: 0, look: LightLook(hue: n))] }; say("\(p.name) plan \(step)")
            case 9 where p.session.isConnected: p.session.setPresence(CoasterPresence(enabled: false, minutes: n)); say("\(p.name) presence \(step)")
            case 10 where p.session.isConnected: p.session.setIdentity("Desk \(step)"); say("\(p.name) name \(step)")
            case 11, 12:
                let op: ControlOpcode = Bool.random(using: &rng) ? .turnOn : .turnOff
                guard p.session.isConnected, p.session.controlStates[op] != .running else { break }
                p.session.send(op); say("\(p.name) \(op)")
            case 13, 14:
                let was = c.sim.mode
                c.sim.pressButton()
                if c.sim.mode != was { witness.note(.control, (c.sim.mode == .away ? ControlOpcode.turnOff : .turnOn).encoded, "button")(nil) }
                say("button \(c.sim.mode)")
            case 15 where c.far.bluetooth.supports(.settings):
                let what = [CoasterCharacteristic.settings, .presence, .identity, .lightPlan, .alarms, .press, .control].randomElement(using: &rng)!, bytes: Data
                switch what {
                case .settings: var s = c.sim.cfg; s.goalSips = UInt16(step); bytes = s.encoded()
                case .presence: bytes = Data([0, n])
                case .identity: bytes = Data("Desk \(step)".utf8)
                case .lightPlan: bytes = LightPlan(isOn: true, periods: [LightPeriod(startMinute: 0, look: LightLook(hue: n))]).encoded()
                case .alarms: bytes = CoasterAlarm.encoded([CoasterAlarm(id: 1, isOn: false, minute: UInt16(step))])
                case .press: var x = c.sim.press; (x.vibration, x.chirp, x.brightness) = (n, n, 10 + n); bytes = x.encoded()
                default: bytes = (Bool.random(using: &rng) ? ControlOpcode.turnOn : .turnOff).encoded
                }
                c.far.bluetooth.write(what, bytes, completion: witness.note(what, bytes, "guest"))
                say("guest \(what) \(step)")
            case 16 where p.session.isConnected && p.session.controlStates[.findMe] != .running: p.session.send(.findMe); say("\(p.name) find me")
            case 18, 19: p.session.editPress { ($0.vibration, $0.chirp, $0.brightness) = (n, n, 10 + n) }; say("\(p.name) strengths \(step)")
            case 17 where step % 4 == 0: p.restart(); say("\(p.name) restarts")
            default: await pause(.random(in: 0.005...0.06, using: &rng))
            }
            if countedAhead > 0 { await pause(0.04) } else if Bool.random(using: &rng) { await pause(0.015) }
        }

        c.far.isOnline = true; world.relay.isUp = true; c.far.isNear = Bool.random(using: &rng)
        for p in [a, b] { p.bus.isStuck = false }
        say(c.far.isNear ? "calm, near" : "calm, far")
        for round in 1...30 {
            world.date += 5; c.sim.tick()
            for p in [a, b] {
                p.remote.updateReach()
                if round == 14, p.session.hasUnsentChanges { witness.isAsked = true; p.session.flushSettings(); p.session.flushLight(); say("\(p.name) once more") }
            }
            await pause(0.05)
        }
        let sent = world.relay.taken.last { $0.topic.contains("/c/") }.map(\.payload)
        for _ in 1...4 { world.date += 5; c.sim.tick(); await pause(0.05) }

        func hint(_ what: CoasterCharacteristic? = nil) -> String {
            "seed \(seed)\n  \(said.joined(separator: ", "))\n  " + witness.changes.filter { $0.what == what }.map(\.description).joined(separator: "\n  ")
                + "\n  \(a.report)\n  \(b.report)\n  \(world.state(c)?.lastCounters.mapValues { Int($0 / 1000) - 1_797_940_800 } ?? [:])"
        }
        XCTAssertTrue(a.isSettled && b.isSettled, hint())
        XCTAssertEqual(world.relay.taken.last { $0.topic.contains("/c/") }.map(\.payload), sent, "it never comes to rest: \(hint())")
        let holds: [(CoasterCharacteristic, Data)] = [
            (.settings, c.sim.cfg.encoded()), (.presence, c.sim.presence.encoded()), (.identity, Data(c.sim.identity.utf8)), (.lightPlan, c.sim.plan.encoded()),
            (.alarms, CoasterAlarm.encoded(c.sim.alarms)), (.press, c.sim.press.encoded()), (.control, (c.sim.mode == .away ? ControlOpcode.turnOff : .turnOn).encoded),
        ]
        for (what, bytes) in holds {
            let mayBe = witness.mayBe(what)
            if !mayBe.isEmpty { XCTAssertTrue(mayBe.contains { $0.value == Witness.value(what, bytes) }, "\(what) is \(bytes.hex), \(hint(what))") }
            if let k = world.waiting(c, what) { XCTAssertGreaterThanOrEqual(k.counter, c.far.lastCounters[what.code] ?? 0, "\(what), \(hint(what))") }
        }
        XCTAssertEqual(witness.wronglyOvertaken.map(\.description), [], hint())
        XCTAssertEqual(witness.stubborn.map(\.description), [], hint())
        for p in [a, b] {
            XCTAssertEqual(p.session.deviceSettings?.goalSips, c.sim.cfg.goalSips, "\(p.name), \(hint(.settings))")
            XCTAssertEqual(p.session.presence, c.sim.presence, "\(p.name), \(hint(.presence))")
            XCTAssertEqual(p.session.identity, c.sim.identity, "\(p.name), \(hint(.identity))")
            XCTAssertEqual(p.session.lightPlan, c.sim.plan, "\(p.name), \(hint(.lightPlan))")
            XCTAssertEqual(p.session.alarms, c.sim.alarms, "\(p.name), \(hint(.alarms))")
            XCTAssertEqual(p.session.press, c.sim.press, "\(p.name), \(hint(.press))")
            XCTAssertEqual(p.session.isOn, c.sim.mode == .atDesk, "\(p.name), \(hint(.control))")
            p.stop()
        }
        c.far.stop()
    }
}
