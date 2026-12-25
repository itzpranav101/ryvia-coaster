import CoreBluetooth
import XCTest
@testable import CoasterKit

@MainActor
final class BluetoothTests: XCTestCase {
    final class FakePeripheral: PeripheralPort {
        let identifier = UUID()
        var name: String?
        var state: CBPeripheralState = .disconnected
        var notificationLimit = 182
        weak var events: PeripheralEvents?

        var interface: Result<Set<CoasterCharacteristic>, DiscoveryFailure> = .success(Set(CoasterCharacteristic.allCases))
        var answersDiscovery = true
        var refusesSubscription: Set<CoasterCharacteristic> = []
        var values: [CoasterCharacteristic: Data] = [:]
        var discoveries = 0
        var subscribed: [CoasterCharacteristic] = [], reads: [CoasterCharacteristic] = [], writes: [(CoasterCharacteristic, Data)] = []
        var answersReads = true, answersWrites = true
        var onSubscribe: ((CoasterCharacteristic) -> Void)?
        var ignoresSubscription: Set<CoasterCharacteristic> = []

        init(_ name: String?) { self.name = name }
        func discover() { discoveries += 1; if answersDiscovery { events?.port(self, discovered: interface) } }
        func subscribe(to c: CoasterCharacteristic) {
            subscribed.append(c)
            if ignoresSubscription.contains(c) { return }
            events?.port(self, subscribedTo: c, error: refusesSubscription.contains(c) ? NSError(domain: CBATTErrorDomain, code: 6) : nil)
            onSubscribe?(c)
        }
        func read(_ c: CoasterCharacteristic) { reads.append(c); if answersReads { events?.port(self, value: values[c], for: c, error: nil) } }
        func write(_ c: CoasterCharacteristic, _ d: Data) { writes.append((c, d)); if answersWrites { events?.port(self, wrote: c, error: nil) } }
        func readRSSI() { events?.port(self, rssi: -61) }
        func notify(_ c: CoasterCharacteristic, _ d: Data) { events?.port(self, value: d, for: c, error: nil) }
    }

    final class FakeCentral: CentralPort {
        var state: CBManagerState = .poweredOn
        weak var events: CentralEvents?
        var devices: [FakePeripheral] = []
        var remembered: Set<UUID> = []
        var scans: [Bool] = [], isScanning = false
        var connects: [UUID] = [], cancels: [UUID] = []

        func scan(repeats: Bool) { scans.append(repeats); isScanning = true }
        func stopScan() { isScanning = false }
        func connect(_ port: PeripheralPort) { connects.append(port.identifier); (port as! FakePeripheral).state = .connecting }
        var reportsCancelsLater = false
        func cancel(_ port: PeripheralPort) { cancels.append(port.identifier); if !reportsCancelsLater { drop(port as! FakePeripheral, error: nil) } }
        func known(_ id: UUID) -> PeripheralPort? { remembered.contains(id) ? devices.first { $0.identifier == id } : nil }

        func arrive(_ p: FakePeripheral) { p.state = .connected; events?.centralConnected(p) }
        func drop(_ p: FakePeripheral, error: Error? = NSError(domain: CBErrorDomain, code: CBError.connectionTimeout.rawValue)) {
            let was = p.state
            p.state = .disconnected
            if was == .connected { events?.centralDisconnected(p, error: error) }
        }
        func advertise(_ p: FakePeripheral, rssi: Int = -60) { remembered.insert(p.identifier); events?.centralFound(p, name: p.name ?? "Coaster", rssi: rssi) }
        func turn(_ s: CBManagerState) {
            state = s
            if s != .poweredOn { devices.forEach { $0.state = .disconnected } }
            events?.centralChanged(s)
        }
    }

    @MainActor final class Ear {
        var states: [LinkState] = [], packets: [(CoasterCharacteristic, Data)] = [], rssi: Int?
        init(_ link: CoasterTransport) {
            link.onEvent = { [weak self] e in
                switch e {
                case .state(let s): self?.states.append(s)
                case .notify(let c, let d): self?.packets.append((c, d))
                case .rssi(let r): self?.rssi = r
                }
            }
        }
    }

    let central = FakeCentral(), clock = Clock()
    var made = 0

    func hub(repeats: Bool = true, setupLimit: TimeInterval = 15) -> BluetoothHub { BluetoothHub(repeats: repeats, retryDelay: 0.01, setupLimit: setupLimit) { [unowned self] in self.made += 1; return self.central } }
    func scanner() -> CoasterScanner { let clock = clock; return CoasterScanner(hub: hub(), now: { clock.date }) }
    func device(_ name: String?, remembered: Bool = true) -> FakePeripheral {
        let p = FakePeripheral(name)
        central.devices.append(p)
        if remembered { central.remembered.insert(p.identifier) }
        return p
    }
    func pause(_ seconds: TimeInterval) {
        let done = expectation(description: "pause")
        MainSchedule.after(seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 5)
    }
    func failure(_ s: LinkState?) -> String? { if case .failed(let why) = s { return why } else { return nil } }


    func testConnectsSubscribesAndTalks() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        XCTAssertEqual(made, 0, "no Bluetooth, and no prompt, before it is needed")
        link.start()
        XCTAssertEqual(ear.states, [.connecting]); XCTAssertFalse(link.supports(.settings))
        central.arrive(p)
        XCTAssertEqual(ear.states, [.connecting, .connected]); XCTAssertEqual(ear.rssi, -61); XCTAssertEqual(link.displayName, "Office")
        XCTAssertEqual(Set(p.subscribed), Set(CoasterCharacteristic.notifying))
        p.values[.identity] = Data("Office".utf8)
        var got: Data?, wrote = 0
        link.read(.identity) { got = try? $0.get() }
        link.write(.timer, Data([4])) { if $0 == nil { wrote += 1 } }
        XCTAssertEqual(got, Data("Office".utf8)); XCTAssertEqual(wrote, 1); XCTAssertEqual(p.writes.last?.1, Data([4]))
        p.notify(.timer, Data(count: 12))
        XCTAssertEqual(ear.packets.last?.0, .timer)
        XCTAssertTrue(ear.packets.filter { $0.0 == .identity }.isEmpty, "the answer to a read is no notification")
    }

    func testComesBackByItselfHoweverLongItTakes() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start(); central.arrive(p)
        var cut: Error?
        p.answersWrites = false
        link.write(.control, Data([3])) { cut = $0 }
        central.drop(p)
        XCTAssertEqual(cut as? TransportError, .notConnected, "whatever was under way is over")
        XCTAssertEqual(ear.states.last, .connecting); XCTAssertEqual(central.connects.count, 2, "one request that waits, nothing that polls")
        XCTAssertFalse(link.supports(.status))
        central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected); XCTAssertEqual(p.discoveries, 2)
    }

    func testAnUnknownCoasterIsLookedForFirst() {
        let p = device("Office", remembered: false), other = device("Home", remembered: false)
        let s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start()
        XCTAssertEqual(ear.states, [.scanning]); XCTAssertEqual(central.scans, [false], "quietly: every coaster is reported once")
        central.advertise(other)
        XCTAssertTrue(central.connects.isEmpty); XCTAssertTrue(central.isScanning)
        XCTAssertTrue(s.nearby.isEmpty, "that was not a scan for the list")
        central.advertise(p)
        XCTAssertEqual(central.connects, [p.identifier]); XCTAssertFalse(central.isScanning)
        link.stop()
        XCTAssertEqual(ear.states.last, .idle)
    }

    func testSetupThatFailsIsTriedThreeTimes() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        p.interface = .failure(DiscoveryFailure(message: "Couldn't read it.", mayPass: true))
        link.start()
        for attempt in 1...3 {
            XCTAssertEqual(central.connects.count, attempt)
            central.arrive(p)
            XCTAssertEqual(p.state, .disconnected, "let go, not held useless")
            pause(0.03)
        }
        XCTAssertEqual(central.connects.count, 3)
        XCTAssertEqual(failure(ear.states.last), "Couldn't read it.")
        p.interface = .success(Set(CoasterCharacteristic.allCases))
        s.reconnect(p.identifier); central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected, "Try Again starts afresh")
    }

    func testADeviceThatIsNoCoasterIsNotTriedAgain() {
        let p = device("Lamp"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        p.interface = .success([.settings, .status])
        link.start(); central.arrive(p); pause(0.03)
        XCTAssertEqual(central.connects.count, 1); XCTAssertNotNil(failure(ear.states.last))
    }

    func testAnOlderCoasterAndOneThatRefusesANewerNotification() {
        let old = device("Old"), odd = device("Odd"), s = scanner()
        old.interface = .success(CoasterCharacteristic.required.reduce(into: []) { $0.insert($1) })
        odd.refusesSubscription = [.lightNow]
        let a = s.link(for: old.identifier), b = s.link(for: odd.identifier), ea = Ear(a), eb = Ear(b)
        a.start(); b.start(); central.arrive(old); central.arrive(odd)
        XCTAssertEqual(ea.states.last, .connected); XCTAssertFalse(a.supports(.timer)); XCTAssertTrue(a.supports(.log))
        XCTAssertEqual(eb.states.last, .connected); XCTAssertFalse(b.supports(.lightNow)); XCTAssertTrue(b.supports(.timer))
        let bad = device("Bad"); bad.refusesSubscription = [.status]
        let c = s.link(for: bad.identifier), ec = Ear(c)
        c.start(); central.arrive(bad)
        XCTAssertNotNil(failure(ec.states.last), "but not without its status")
    }

    func testARemovedPairingIsNotRetried() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start(); central.arrive(p)
        central.drop(p, error: NSError(domain: CBErrorDomain, code: CBError.peerRemovedPairingInformation.rawValue))
        XCTAssertEqual(failure(ear.states.last), TransportError.pairingRemoved.errorDescription); XCTAssertEqual(central.connects.count, 1)
    }

    func testAValueThatDoesNotFitANotificationIsReadInFull() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        p.notificationLimit = 20
        link.start(); central.arrive(p)
        let whole = LightNow(look: .gauge(hue: 3)).encoded()
        p.values[.lightNow] = whole
        p.notify(.lightNow, whole.prefix(20))
        XCTAssertEqual(ear.packets.map(\.1), [whole], "the cut one is not passed on")
        p.values[.status] = Data(count: 22)
        p.notify(.status, Data(count: 20))
        XCTAssertEqual(ear.packets.last?.1.count, 22)
        p.notify(.timer, Data(count: 12))
        XCTAssertEqual(ear.packets.count, 3)
        let found = NetworkFound(index: 0, count: 1, rssi: -40, needsPassword: true, ssid: "A name of twenty").encoded()
        p.notify(.network, found.prefix(20))
        XCTAssertEqual(ear.packets.last?.1.count, 20); XCTAssertFalse(p.reads.contains(.network))
    }


    func testBluetoothOffAndOnAgain() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        central.state = .unknown
        link.start()
        XCTAssertTrue(central.connects.isEmpty)
        central.turn(.poweredOff)
        XCTAssertEqual(ear.states, [.bluetoothOff]); XCTAssertEqual(s.availability, .bluetoothOff)
        central.turn(.poweredOn); central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected); XCTAssertEqual(s.availability, .idle)
        central.turn(.poweredOff)
        XCTAssertEqual(ear.states.last, .bluetoothOff); XCTAssertFalse(link.supports(.settings))
        link.stop(); central.turn(.poweredOn)
        XCTAssertEqual(central.connects.count, 1, "stopped is stopped")
    }

    func testUnauthorized() {
        let s = scanner(), p = device("Office"), link = s.link(for: p.identifier), ear = Ear(link)
        central.state = .unauthorized
        link.start(); central.turn(.unauthorized)
        XCTAssertEqual(ear.states.last, .unauthorized)
        s.startScan()
        XCTAssertFalse(s.isScanning, "there is nothing to scan with"); XCTAssertEqual(s.availability, .unauthorized)
    }


    func testBluetoothThatRestarts() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start(); central.arrive(p)
        p.answersReads = false; p.answersWrites = false
        var read: Result<Data, Error>?, wrote: Error?
        link.read(.settings) { read = $0 }
        link.write(.control, Data([5])) { wrote = $0 }
        central.turn(.resetting)
        XCTAssertFalse(link.supports(.settings), "nothing can be asked of it now")
        XCTAssertEqual(ear.states.last, .connecting)
        if case .failure? = read {} else { XCTFail("the question was never answered") }
        XCTAssertEqual(wrote as? TransportError, .notConnected)

        p.answersReads = true; p.answersWrites = true
        central.turn(.poweredOn); central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected)
        p.values[.settings] = CoasterSettings().encoded()
        var after: Data?
        link.read(.settings) { after = try? $0.get() }
        XCTAssertEqual(after, CoasterSettings().encoded(), "a question from before does not take the answer")
    }

    func testASessionSurvivesBluetoothThatRestarts() {
        let clock = clock, p = device("Office"), s = scanner()
        p.values = [.settings: CoasterSettings().encoded(), .status: CoasterStatus().encoded(), .timer: CoasterTimer.idle.encoded()]
        let session = CoasterSession(transport: s.link(for: p.identifier), history: HistoryStore(fileURL: nil), now: { clock.date })
        session.start(); central.arrive(p)
        XCTAssertNotNil(session.status)
        p.answersReads = false
        session.syncTime()
        central.turn(.resetting)
        XCTAssertFalse(session.isConnected); XCTAssertNil(session.status)
        p.answersReads = true
        var changed = CoasterSettings(); changed.hue = 77
        p.values[.settings] = changed.encoded()
        central.turn(.poweredOn); central.arrive(p)
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(session.deviceSettings?.hue, 77)
        session.stop()
    }

    func testBluetoothThatGoesAwayDuringSetup() {
        let p = device("Office"), link = PeripheralLink(target: p.identifier, hub: hub(setupLimit: 0.05)), ear = Ear(link)
        p.answersDiscovery = false
        link.start(); central.arrive(p)
        central.turn(.poweredOff)
        pause(0.1)
        XCTAssertEqual(ear.states.last, .bluetoothOff, "not that the coaster didn't finish something")
        central.turn(.poweredOn); central.arrive(p)
        central.turn(.poweredOff); central.turn(.poweredOn)
        pause(0.1)
        XCTAssertEqual(ear.states.last, .connecting); XCTAssertEqual(p.state, .connecting, "still waited for")
        p.answersDiscovery = true
        central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected)
        link.stop()
    }

    func testWhatIsStillInTheQueueAfterStopChangesNothing() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start()
        link.stop()
        let count = ear.states.count
        central.arrive(p)
        XCTAssertEqual(ear.states.count, count, "\(ear.states)"); XCTAssertEqual(ear.states.last, .idle)
        XCTAssertFalse(link.supports(.status)); XCTAssertNil(ear.rssi)
        p.notify(.status, Data(count: 22))
        XCTAssertTrue(ear.packets.isEmpty)

        let q = device("Home"), other = s.link(for: q.identifier), listener = Ear(other)
        q.answersDiscovery = false
        other.start(); central.arrive(q)
        other.stop()
        q.events?.port(q, discovered: q.interface)
        XCTAssertEqual(listener.states.last, .idle); XCTAssertFalse(other.supports(.status))
    }

    func testAConnectionThatCameAfterStopIsUsedByTheNextStart() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        link.start(); link.stop()
        central.arrive(p)
        link.start()
        if p.state != .connected { central.arrive(p) }
        XCTAssertEqual(ear.states.last, .connected); XCTAssertTrue(link.supports(.status))
    }

    func testNothingIsPassedOnBeforeTheLinkIsReady() {
        let p = device("Office"), s = scanner(), link = s.link(for: p.identifier), ear = Ear(link)
        p.onSubscribe = { [unowned p] c in if c == .status { p.notify(.status, Data(count: 22)) } }
        link.start(); central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected)
        XCTAssertTrue(ear.packets.isEmpty, "\(ear.packets.map(\.0)) came before the connection did")
        p.notify(.status, Data(count: 22))
        XCTAssertEqual(ear.packets.count, 1)
    }

    func testASetupThatFailsLeavesNothingInTheSession() {
        let clock = clock, p = device("Office"), s = scanner()
        p.values = [.settings: CoasterSettings().encoded(), .status: CoasterStatus().encoded(), .timer: CoasterTimer.idle.encoded(),
                    .lightNow: LightNow(look: .gauge(hue: 3)).encoded()]
        p.onSubscribe = { [unowned p] c in if let bytes = p.values[c] { p.notify(c, bytes) } }
        p.ignoresSubscription = [.network]
        let session = CoasterSession(transport: s.link(for: p.identifier), history: HistoryStore(fileURL: nil), now: { clock.date })
        session.start(); central.arrive(p); central.drop(p)
        XCTAssertFalse(session.isConnected)
        XCTAssertNil(session.status, "nil while disconnected"); XCTAssertNil(session.lightNow, "nil while disconnected")
        session.stop()
    }

    func testAnotherTargetAnswersWhatWasUnderWay() {
        let a = device("Office"), b = device("Home"), link = BluetoothLink(target: a.identifier, hub: hub(repeats: false)), ear = Ear(link)
        link.start(); central.arrive(a)
        a.answersReads = false; a.answersWrites = false; central.reportsCancelsLater = true
        var read = 0, wrote = 0
        link.read(.settings) { if case .failure = $0 { read += 1 } }
        link.write(.control, Data([5])) { if $0 != nil { wrote += 1 } }
        link.setTarget(b.identifier)
        XCTAssertEqual([read, wrote], [1, 1], "answered exactly once")
        central.drop(a, error: nil)
        link.start(); central.arrive(b)
        XCTAssertEqual(ear.states.last, .connected)
        b.values[.settings] = Data([1])
        var got: Data?
        link.read(.settings) { got = try? $0.get() }
        XCTAssertEqual(got, Data([1])); XCTAssertEqual([read, wrote], [1, 1])
    }

    func testNothingIsKeptAlive() {
        weak var link: PeripheralLink?, session: CoasterSession?, scanner: CoasterScanner?, hub: BluetoothHub?
        let p = device("Office"), clock = clock
        p.values = [.settings: CoasterSettings().encoded(), .status: CoasterStatus().encoded()]
        autoreleasepool {
            let h = self.hub(), s = CoasterScanner(hub: h, now: { clock.date }), l = s.link(for: p.identifier) as! PeripheralLink
            let c = CoasterSession(transport: l, history: HistoryStore(fileURL: nil), debounce: 0.01, now: { clock.date })
            c.start(); s.startScan(); central.arrive(p)
            XCTAssertTrue(c.isConnected)
            c.edit { $0.hue = 9 }; c.setLight(.preview(LightLook(hue: 1))); c.setLight(.preview(LightLook(hue: 2)))
            (link, session, scanner, hub) = (l, c, s, h)
        }
        pause(0.2)
        XCTAssertNil(session); XCTAssertNil(scanner); XCTAssertNil(link); XCTAssertNil(hub)
    }


    func testManyCoastersShareOneCentral() {
        let names = ["Office", "Home", "Studio", "Library"], devices = names.map { device($0) }, s = scanner()
        let links = devices.map { s.link(for: $0.identifier) }, ears = links.map(Ear.init)
        XCTAssertTrue(s.link(for: devices[0].identifier) === links[0], "always the same object for the same coaster")
        links.forEach { $0.start() }
        XCTAssertEqual(made, 1)
        devices.dropLast().forEach(central.arrive)
        XCTAssertEqual(ears.map { $0.states.last! }, [.connected, .connected, .connected, .connecting])
        XCTAssertEqual(links.map(\.displayName), names)
        devices[1].notify(.timer, Data(count: 12))
        XCTAssertEqual(ears.map { $0.packets.count }, [0, 1, 0, 0])
        central.drop(devices[0])
        XCTAssertEqual(ears.map { $0.states.last! }, [.connecting, .connected, .connected, .connecting])
        links[2].stop()
        XCTAssertEqual(ears[1].states.last, .connected); XCTAssertEqual(central.cancels, [devices[2].identifier])
        s.forget(devices[1].identifier)
        XCTAssertEqual(devices[1].state, .disconnected)
        XCTAssertFalse(s.link(for: devices[1].identifier) === links[1])
    }

    func testTwoSessionsOverOneScanner() {
        let clock = clock, s = scanner(), a = device("Office"), b = device("Home")
        for (p, hue) in [(a, UInt8(1)), (b, 2)] {
            var cfg = CoasterSettings(); cfg.hue = hue
            p.values = [.settings: cfg.encoded(), .status: CoasterStatus().encoded(), .timer: CoasterTimer.idle.encoded()]
        }
        let sessions = [a, b].map { CoasterSession(transport: s.link(for: $0.identifier), history: HistoryStore(fileURL: nil), now: { clock.date }) }
        sessions.forEach { $0.start() }; central.arrive(a); central.arrive(b)
        XCTAssertEqual(sessions.map { $0.deviceSettings?.hue }, [1, 2])
        a.values[.timer] = CoasterTimer(phase: .running, total: 60, remaining: 60).encoded()
        sessions[0].send(.start(seconds: 60, hue: 0, flags: []))
        XCTAssertEqual(sessions.map { $0.timer?.phase }, [.running, .idle])
        XCTAssertFalse(b.writes.contains { $0.0 == .timer })
        central.drop(b)
        XCTAssertEqual(sessions.map(\.isConnected), [true, false])
        sessions.forEach { $0.stop() }
    }


    func testScanListsWhatIsNearStrongestFirst() {
        let s = scanner(), a = device("Office"), b = device("Home"), c = device("Studio")
        s.startScan()
        XCTAssertEqual(central.scans, [true], "live signal strengths")
        central.advertise(a, rssi: -70); clock.date += 1
        central.advertise(b, rssi: -50); clock.date += 1
        central.advertise(c, rssi: 127)
        XCTAssertEqual(s.nearby.map(\.name), ["Home", "Office", "Studio"])
        for _ in 0..<30 { clock.date += 0.5; central.advertise(a, rssi: -40) }
        XCTAssertEqual(s.nearby.first?.name, "Office"); XCTAssertEqual(s.nearby.first!.rssi, -40, accuracy: 1)
        clock.date += 1; central.advertise(a, rssi: -90)
        XCTAssertGreaterThan(s.nearby.first { $0.id == a.identifier }!.rssi, -60, "one weak packet is no walk away")
        s.tidy()
        XCTAssertEqual(s.nearby.map(\.name), ["Office"], "the others have not been heard for a while")
        a.name = "Kitchen"; central.advertise(a, rssi: -40)
        XCTAssertEqual(s.nearby.map(\.name), ["Kitchen"], "a new name shows at once")
        s.stopScan()
        XCTAssertFalse(central.isScanning); XCTAssertFalse(s.isScanning)
        clock.date += 1; central.advertise(b)
        XCTAssertEqual(s.nearby.map(\.name), ["Kitchen"])
        s.startScan()
        XCTAssertTrue(s.nearby.isEmpty, "a new scan starts empty")
        s.stopScan()
    }

    func testStoppingTheListDoesNotStopTheSearchForAKnownCoaster() {
        let s = scanner(), p = device("Office", remembered: false), link = s.link(for: p.identifier)
        link.start(); s.startScan(); s.stopScan()
        XCTAssertTrue(central.isScanning); XCTAssertEqual(central.scans.last, false)
        central.advertise(p)
        XCTAssertEqual(central.connects, [p.identifier]); XCTAssertFalse(central.isScanning)
    }

    func testScanAskedForBeforeBluetoothIsReady() {
        let s = scanner()
        central.state = .unknown
        s.startScan()
        XCTAssertTrue(s.isScanning); XCTAssertTrue(central.scans.isEmpty)
        central.turn(.poweredOn)
        XCTAssertEqual(central.scans, [true])
        central.turn(.poweredOff)
        XCTAssertFalse(s.isScanning)
    }


    func testRestoredConnectionsAreTakenOver() {
        let a = device("Office"), b = device("Home"), gone = device("Studio"), h = hub(), clock = clock
        a.state = .connected; b.state = .connecting; gone.state = .connected
        let s = CoasterScanner(hub: h, now: { clock.date })
        central.state = .unknown
        h.open()
        central.events?.centralRestored([a, b, gone])
        XCTAssertEqual(Set(s.restored), [a.identifier, b.identifier, gone.identifier])
        let la = s.link(for: a.identifier), lb = s.link(for: b.identifier), ea = Ear(la), eb = Ear(lb)
        la.start(); lb.start()
        XCTAssertTrue(ea.states.isEmpty)
        central.turn(.poweredOn)
        XCTAssertEqual(ea.states.last, .connected); XCTAssertFalse(central.connects.contains(a.identifier), "it never broke")
        XCTAssertEqual(eb.states.last, .connecting)
        central.arrive(b)
        XCTAssertEqual(eb.states.last, .connected)
        s.forget(gone.identifier)
        XCTAssertEqual(central.cancels, [gone.identifier], "nobody wants this one any more"); XCTAssertEqual(s.restored.count, 2)
    }


    func testBluetoothLinkBehavesAsBefore() {
        let p = device("Office", remembered: false), link = BluetoothLink(target: nil, hub: hub(repeats: false)), ear = Ear(link)
        var found: [[DiscoveredCoaster]] = [], available: [LinkState] = []
        link.onDiscovered = { found.append($0) }; link.onAvailability = { available.append($0) }
        link.scan()
        XCTAssertEqual(central.scans, [false])
        central.advertise(p, rssi: -44)
        XCTAssertEqual(found.last, [DiscoveredCoaster(id: p.identifier, name: "Office", rssi: -44)])
        link.stopScan(); link.setTarget(p.identifier); link.start()
        XCTAssertEqual(link.target, p.identifier)
        central.arrive(p)
        XCTAssertEqual(ear.states, [.connecting, .connected]); XCTAssertEqual(link.displayName, "Office"); XCTAssertTrue(link.supports(.status))
        link.reconnect()
        XCTAssertEqual(p.state, .connecting); central.arrive(p)
        XCTAssertEqual(ear.states.last, .connected)
        central.turn(.poweredOff)
        XCTAssertEqual(available.last, .bluetoothOff); XCTAssertEqual(link.availability, .bluetoothOff)
        link.stop()
        XCTAssertEqual(ear.states.last, .idle)
    }

    func testErrorsSayWhatToDoOnThisDevice() {
        for error in [TransportError.pairingFailed, .pairingRemoved] {
            let text = error.errorDescription!
            #if os(iOS)
            XCTAssertTrue(text.contains("iPhone") || text.contains("Settings"), text); XCTAssertFalse(text.contains("Mac"), text)
            #else
            XCTAssertTrue(text.contains("Mac") || text.contains("System Settings"), text); XCTAssertFalse(text.contains("iPhone"), text)
            #endif
        }
    }
}
