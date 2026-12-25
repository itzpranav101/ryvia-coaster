import XCTest
@testable import CoasterKit

final class NewerCodecTests: XCTestCase {
    func testNewerUUIDsAndRules() {
        let codes: [(CoasterCharacteristic, UInt8)] = [
            (.timer, 0x0A), (.presence, 0x0B), (.identity, 0x0C), (.sharedDay, 0x0D), (.network, 0x0E), (.lightPlan, 0x0F),
            (.alarms, 0x10), (.lightNow, 0x11), (.press, 0x12),
        ]
        for (c, code) in codes {
            XCTAssertEqual(c.rawValue.lowercased(), String(format: "c0a5e0%02x-7b1d-4c1a-9a5e-0c0a57e00001", code))
            XCTAssertEqual(c.code, code)
            XCTAssertEqual(CoasterCharacteristic(code: code), c)
            XCTAssertTrue(c.writeNeedsEncryption, "\(c)")
            XCTAssertFalse(CoasterCharacteristic.required.contains(c), "an older coaster has to keep working")
        }
        XCTAssertNil(CoasterCharacteristic(code: 0x06)); XCTAssertNil(CoasterCharacteristic(code: 0x13))
        XCTAssertEqual(CoasterCharacteristic(code: 0x01), .settings)
        XCTAssertEqual(Set(CoasterCharacteristic.notifying), [.status, .log, .numberedLog, .timer, .network, .lightPlan, .alarms, .lightNow, .press])
    }

    func testTimerCommandBytes() {
        let start = TimerCommand.start(seconds: 5400, hue: 200, flags: [.holdReminders, .vibrate, .liftToStop])
        XCTAssertEqual([UInt8](start.encoded()), [0x01, 0x0D, 0xC8, 0x00, 0x18, 0x15, 0x00, 0x00])
        XCTAssertEqual([UInt8](TimerCommand.pause.encoded()), [2, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual([UInt8](TimerCommand.resume.encoded()), [3, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual([UInt8](TimerCommand.stop.encoded()), [4, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual([UInt8](TimerCommand.add(seconds: 300).encoded()), [5, 0, 0, 0, 0x2C, 1, 0, 0])
        for c in [start, .pause, .resume, .stop, .add(seconds: 86_400)] { XCTAssertEqual(TimerCommand(data: c.encoded()), c) }
    }

    func testTimerCommandsTheCoasterIgnores() {
        XCTAssertNil(TimerCommand(data: TimerCommand.start(seconds: 0, hue: 0, flags: []).encoded()))
        XCTAssertNil(TimerCommand(data: TimerCommand.start(seconds: 86_401, hue: 0, flags: []).encoded()))
        XCTAssertNil(TimerCommand(data: TimerCommand.add(seconds: 0).encoded()))
        XCTAssertNil(TimerCommand(data: Data([9, 0, 0, 0, 1, 0, 0, 0])))
        XCTAssertNil(TimerCommand(data: Data([2, 0, 0, 0, 0, 0, 0])), "seven bytes")
        XCTAssertNil(TimerCommand(data: Data(count: 9)))
        XCTAssertFalse(TimerCommand.start(seconds: -5, hue: 0, flags: []).isValid)
        XCTAssertTrue(TimerCommand.start(seconds: 1, hue: 0, flags: []).isValid)
    }

    func testTimerStateBytes() throws {
        let bytes: [UInt8] = [0x02, 0x07, 0x8C, 0x00, 0x60, 0xE3, 0x16, 0x00, 0x32, 0xEF, 0x00, 0x00]
        let t = try CoasterTimer(data: Data(bytes))
        XCTAssertEqual(t, CoasterTimer(phase: .paused, flags: [.holdReminders, .buzz, .vibrate], hue: 140, total: 1500, remaining: 61.234))
        XCTAssertEqual([UInt8](t.encoded()), bytes)
        XCTAssertEqual(t.share, 61.234 / 1500, accuracy: 1e-9)
        XCTAssertEqual(CoasterTimer.idle.encoded(), Data(count: 12))
        XCTAssertEqual(try CoasterTimer(data: Data(count: 12)), .idle)
        XCTAssertEqual(CoasterTimer.idle.share, 0, "no division by zero")
        XCTAssertThrowsError(try CoasterTimer(data: Data(count: 11)))
        XCTAssertThrowsError(try CoasterTimer(data: Data([4] + bytes.dropFirst())), "a state this app doesn't know")
    }

    func testDataSlicesDecodeToo() throws {
        let long = Data([0xFF, 0xFF]) + CoasterTimer(phase: .running, flags: .buzz, hue: 9, total: 60, remaining: 30).encoded()
        XCTAssertEqual(try CoasterTimer(data: long.dropFirst(2)).remaining, 30)
        let join = Data([0xFF]) + NetworkCommand.joinWiFi(ssid: "Office", password: "12345678").encoded()
        XCTAssertEqual(NetworkCommand(data: join.dropFirst(1)), .joinWiFi(ssid: "Office", password: "12345678"))
        XCTAssertEqual(try NetworkMessage(data: (Data([9, 9]) + NetworkState(phase: .online, rssi: -50, ssid: "Office").encoded()).dropFirst(2)),
                       .state(NetworkState(phase: .online, rssi: -50, ssid: "Office")))
    }

    func testPresenceAndSharedDayBytes() throws {
        XCTAssertEqual([UInt8](CoasterPresence(enabled: true, minutes: 45).encoded()), [0x01, 0x2D])
        XCTAssertEqual(try CoasterPresence(data: Data([0, 5])), CoasterPresence())
        XCTAssertEqual(CoasterPresence(enabled: true, minutes: 0).sanitized().minutes, 1)
        XCTAssertEqual(CoasterPresence(enabled: true, minutes: 200).sanitized().minutes, 60)
        XCTAssertThrowsError(try CoasterPresence(data: Data([1])))
        let day = CoasterSharedDay(localDay: 20_811, sipsElsewhere: 7)
        XCTAssertEqual([UInt8](day.encoded()), [0x4B, 0x51, 0, 0, 7, 0])
        XCTAssertEqual(try CoasterSharedDay(data: day.encoded()), day)
        XCTAssertThrowsError(try CoasterSharedDay(data: Data(count: 8)))
    }

    func testLocalDayTurnsAtLocalMidnight() {
        let midnight = Date(timeIntervalSince1970: 20_811 * 86_400)
        let west = TimeZone(secondsFromGMT: -5 * 3600)!, east = TimeZone(secondsFromGMT: 5 * 3600 + 1800)!
        XCTAssertEqual(CoasterSharedDay.localDay(of: midnight, timeZone: .gmt), 20_811)
        XCTAssertEqual(CoasterSharedDay.localDay(of: midnight.addingTimeInterval(-1), timeZone: .gmt), 20_810)
        XCTAssertEqual(CoasterSharedDay.localDay(of: midnight.addingTimeInterval(5 * 3600 - 1), timeZone: west), 20_810)
        XCTAssertEqual(CoasterSharedDay.localDay(of: midnight.addingTimeInterval(5 * 3600), timeZone: west), 20_811)
        XCTAssertEqual(CoasterSharedDay.localDay(of: midnight.addingTimeInterval(-5.5 * 3600), timeZone: east), 20_811)
    }

    func testNames() throws {
        XCTAssertEqual(CoasterIdentity.clean("  Office \n"), "Office")
        XCTAssertEqual(CoasterIdentity.clean("Ki\u{0007}tchen"), "Kitchen")
        XCTAssertNil(CoasterIdentity.clean(" \t\n"))
        XCTAssertNil(CoasterIdentity.clean(""))
        XCTAssertEqual(CoasterIdentity.clean("The one by the window"), "The one by the windo", "20 bytes")
        let cups = String(repeating: "\u{1F375}", count: 6)
        XCTAssertEqual(CoasterIdentity.clean(cups)?.utf8.count, 20)
        XCTAssertEqual(CoasterIdentity.clean("K\u{00FC}che K\u{00FC}che K\u{00FC}che K")?.utf8.count, 20)
        XCTAssertEqual(try CoasterIdentity.decode(Data("Home".utf8)), "Home")
        for bad in [Data(), Data([0xFF, 0xFE]), Data("a\nb".utf8), Data(repeating: 0x61, count: 21)] {
            XCTAssertThrowsError(try CoasterIdentity.decode(bad))
        }
    }


    let key = Data((1...32).map { UInt8($0) })
    func field(_ s: String) -> [UInt8] { [UInt8(s.utf8.count)] + Array(s.utf8) }

    func testNetworkCommandBytes() {
        XCTAssertEqual([UInt8](NetworkCommand.scan.encoded()), [1])
        XCTAssertEqual([UInt8](NetworkCommand.joinWiFi(ssid: "Home", password: "12345678").encoded()),
                       [2] + field("Home") + field("12345678"))
        XCTAssertEqual([UInt8](NetworkCommand.joinWiFi(ssid: "Guest", password: "").encoded()), [2] + field("Guest") + [0])
        let relay = RelayAddress(host: "relay.example.com", port: 8883, user: "me", password: "pw")
        let expected: [UInt8] = [3, 0xB3, 0x22] + field("relay.example.com") + field("me") + field("pw") + key
        XCTAssertEqual([UInt8](NetworkCommand.setRelay(relay, key: key).encoded()), expected)
        XCTAssertEqual([UInt8](NetworkCommand.forget.encoded()), [4])
        XCTAssertEqual([UInt8](NetworkCommand.enable(true).encoded()), [5, 1])
        XCTAssertEqual([UInt8](NetworkCommand.enable(false).encoded()), [5, 0])
        for c in [NetworkCommand.scan, .joinWiFi(ssid: "Caf\u{00E9}", password: "correct horse"), .setRelay(relay, key: key), .forget, .enable(true), .enable(false)] {
            XCTAssertEqual(NetworkCommand(data: c.encoded()), c)
        }
    }

    func testTheLargestRelayStillFits() {
        let big = RelayAddress(host: String(repeating: "h", count: 64), port: 65_535, user: String(repeating: "u", count: 40), password: String(repeating: "p", count: 64))
        let c = NetworkCommand.setRelay(big, key: key)
        XCTAssertTrue(c.isValid)
        XCTAssertLessThanOrEqual(c.encoded().count, NetworkCommand.maxBytes)
        XCTAssertEqual(NetworkCommand(data: c.encoded()), c)
    }

    func testNetworkCommandsTheCoasterIgnores() {
        let good = NetworkCommand.joinWiFi(ssid: "Home", password: "12345678").encoded()
        XCTAssertNil(NetworkCommand(data: Data()))
        XCTAssertNil(NetworkCommand(data: good.dropLast()))
        XCTAssertNil(NetworkCommand(data: good + [0]))
        XCTAssertNil(NetworkCommand(data: Data([2, 40]) + Data(repeating: 0x61, count: 10)), "a length that runs past the end")
        XCTAssertNil(NetworkCommand(data: Data([1, 0])), "scan with something after it")
        XCTAssertNil(NetworkCommand(data: Data([5])))
        XCTAssertNil(NetworkCommand(data: Data([5, 2])))
        XCTAssertNil(NetworkCommand(data: Data([6])))
        XCTAssertNil(NetworkCommand(data: Data([2, 1, 0xFF, 0])), "not UTF-8")
        func joins(_ ssid: String, _ password: String) -> Bool { NetworkCommand.joinWiFi(ssid: ssid, password: password).isValid }
        XCTAssertFalse(joins("", "12345678"))
        XCTAssertFalse(joins(String(repeating: "a", count: 33), "12345678"))
        XCTAssertFalse(joins("Home", "1234567"))
        XCTAssertFalse(joins("Home", String(repeating: "1", count: 64)))
        XCTAssertFalse(joins("Home", "1234\u{0}5678"), "a zero byte would cut the password short on the coaster")
        XCTAssertTrue(joins("Home", ""))
        func relays(_ host: String, _ port: UInt16 = 8883, _ k: Data? = nil) -> Bool { NetworkCommand.setRelay(RelayAddress(host: host, port: port), key: k ?? key).isValid }
        XCTAssertTrue(relays("relay-1.example_net.org"))
        XCTAssertFalse(relays(""))
        XCTAssertFalse(relays("relay example.org"))
        XCTAssertFalse(relays("mqtts://relay.example.org"))
        XCTAssertFalse(relays("rel\u{00E9}.example.org"))
        XCTAssertFalse(relays("relay.example.org", 0))
        XCTAssertFalse(relays("relay.example.org", 8883, Data(count: 31)))
        XCTAssertFalse(relays("relay.example.org", 8883, Data(count: 32)), "a key of zeros is no key")
    }

    func testSecretsAreNotPrinted() {
        let join = NetworkCommand.joinWiFi(ssid: "Home", password: "topsecret1")
        let relay = NetworkCommand.setRelay(RelayAddress(host: "relay.example.org", user: "someuser", password: "topsecret2"), key: key)
        for text in ["\(join)", "\(relay)", String(reflecting: join), String(reflecting: relay), "\([join, relay])", "\(Optional(relay) as Any)"] {
            XCTAssertFalse(text.contains("topsecret"), text)
            XCTAssertFalse(text.contains("someuser"), text)
        }
    }

    func testNetworkStateBytes() throws {
        let bytes: [UInt8] = [0, 3, 0xCE, 0b111] + field("Office")
        let s = try NetworkState(data: Data(bytes))
        XCTAssertEqual(s, NetworkState(phase: .online, rssi: -50, wifiSaved: true, relaySaved: true, waitingForButton: true, ssid: "Office"))
        XCTAssertEqual([UInt8](s.encoded()), bytes)
        XCTAssertEqual(try NetworkState(data: Data([0, 0, 0, 0, 0])), NetworkState())
        XCTAssertTrue(try NetworkState(data: Data([0, 1, 0, 0b1001, 0])).tooWarm)
        XCTAssertTrue(NetworkPhase.wrongPassword.isProblem); XCTAssertFalse(NetworkPhase.online.isProblem)
        XCTAssertTrue(NetworkPhase.reachingRelay.isWorking); XCTAssertFalse(NetworkPhase.off.isWorking)
    }

    func testNetworkFoundBytes() throws {
        let bytes: [UInt8] = [1, 0, 2, 0xD0, 0b01] + field("Home")
        guard case .found(let f) = try NetworkMessage(data: Data(bytes)) else { return XCTFail() }
        XCTAssertEqual(f, NetworkFound(index: 0, count: 2, rssi: -48, needsPassword: true, ssid: "Home"))
        XCTAssertEqual([UInt8](f.encoded()), bytes)
        XCTAssertTrue(f.canJoin)
        guard case .found(let staff) = try NetworkMessage(data: Data([1, 1, 2, 0xC0, 0b11, 1, 0x41])) else { return XCTFail() }
        XCTAssertTrue(staff.needsUserName); XCTAssertFalse(staff.canJoin)
        guard case .found(let odd) = try NetworkMessage(data: Data([1, 0, 1, 0xC0, 0, 2, 0xFF, 0x41])) else { return XCTFail() }
        XCTAssertFalse(odd.canJoin)
    }

    func testMalformedNetworkMessages() {
        for bad: [UInt8] in [[], [2, 0, 0, 0, 0], [0, 3, 0, 0], [0, 8, 0, 0, 0], [0, 3, 0, 0, 5, 0x41], [0, 3, 0, 0, 1, 0x41, 0x42],
                             [1, 0, 1, 0, 0], [0, 3, 0, 0, 33] + [UInt8](repeating: 0x41, count: 33)] {
            XCTAssertThrowsError(try NetworkMessage(data: Data(bad)), "\(bad)")
        }
        XCTAssertThrowsError(try NetworkState(data: Data([1, 0, 1, 0, 0, 0])), "a scan result is no state")
    }
}
