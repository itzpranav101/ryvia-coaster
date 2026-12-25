import XCTest
@testable import CoasterKit

final class CodecTests: XCTestCase {

    func testSettingsSizeIs24() {
        XCTAssertEqual(CoasterSettings.byteSize, 24)
        XCTAssertEqual(CoasterSettings().encoded().count, 24)
    }

    func testFirmwareDefaultSettingsBytes() {
        let expected: [UInt8] = [
            0x3C, 0x00,
            0x10, 0x00,
            0xD0, 0x07,
            0x00, 0x00,
            0xE0, 0x93, 0x04, 0x00,
            0x8C,
            0x07,
            0x16, 0x07,
            0x00, 0x00, 0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00,
        ]
        XCTAssertEqual([UInt8](CoasterSettings().encoded()), expected)
    }

    func testSettingsFieldOffsets() throws {
        var s = CoasterSettings()
        s.intervalMin = 0x0102
        s.goalSips = 0x0304
        s.minLiftMs = 0x0506
        s.maxLiftMs = 0x0708_090A
        s.hue = 0x0B
        s.escalate = Escalation(rawValue: 0x05)
        s.quietStart = 0x0D
        s.quietEnd = 0x0E
        s.tzOffsetMin = -330
        s.psEmpty = 0x1112
        s.psBottle = 0x1314
        let b = [UInt8](s.encoded())
        XCTAssertEqual(Array(b[0..<2]), [0x02, 0x01])
        XCTAssertEqual(Array(b[2..<4]), [0x04, 0x03])
        XCTAssertEqual(Array(b[4..<6]), [0x06, 0x05])
        XCTAssertEqual(Array(b[6..<8]), [0x00, 0x00], "padding before maxLiftMs")
        XCTAssertEqual(Array(b[8..<12]), [0x0A, 0x09, 0x08, 0x07])
        XCTAssertEqual(b[12], 0x0B)
        XCTAssertEqual(b[13], 0x05)
        XCTAssertEqual(b[14], 0x0D)
        XCTAssertEqual(b[15], 0x0E)
        XCTAssertEqual(Array(b[16..<20]), [0xB6, 0xFE, 0xFF, 0xFF])
        XCTAssertEqual(Array(b[20..<22]), [0x12, 0x11])
        XCTAssertEqual(Array(b[22..<24]), [0x14, 0x13])
        XCTAssertEqual(try CoasterSettings(data: Data(b)), s)
    }

    func testSettingsDecodeIgnoresPaddingGarbage() throws {
        var b = [UInt8](CoasterSettings().encoded())
        b[6] = 0xAA; b[7] = 0x55
        XCTAssertEqual(try CoasterSettings(data: Data(b)), CoasterSettings())
    }

    func testSettingsRejectsWrongSize() {
        XCTAssertThrowsError(try CoasterSettings(data: Data(count: 22)))
        XCTAssertThrowsError(try CoasterSettings(data: Data(count: 25)))
    }

    func testStatusDecode() throws {
        let bytes: [UInt8] = [
            0x07, 0x00,
            0x10, 0x00,
            0x01,
            0x02,
            0x01,
            0x01,
            0x78, 0x0A,
            0xB4, 0x00,
            0x10, 0x0E, 0x00, 0x00,
            0x00, 0xF1, 0x53, 0x65,
            0x00, 0x01,
        ]
        XCTAssertEqual(bytes.count, 22)
        XCTAssertEqual(CoasterStatus.byteSize, 22)
        let s = try CoasterStatus(data: Data(bytes))
        XCTAssertEqual(s.drinksToday, 7)
        XCTAssertEqual(s.goal, 16)
        XCTAssertEqual(s.mode, .away)
        XCTAssertEqual(s.bottle, .lifted)
        XCTAssertTrue(s.reminding)
        XCTAssertTrue(s.calibrated)
        XCTAssertEqual(s.prox, 2680)
        XCTAssertEqual(s.lux, 180)
        XCTAssertEqual(s.sinceDrinkS, 3600)
        XCTAssertEqual(s.unixTime, 1_700_000_000)
        XCTAssertEqual(s.logCount, 256)
        XCTAssertFalse(s.clockIsSet, "exactly the floor is not yet valid (firmware uses >)")
        XCTAssertEqual([UInt8](s.encoded()), bytes)
    }

    func testStatusEnumsMatchFirmwareOrder() {
        XCTAssertEqual(CoasterMode.atDesk.rawValue, 0)
        XCTAssertEqual(CoasterMode.away.rawValue, 1)
        XCTAssertEqual(BottleState.unknown.rawValue, 0)
        XCTAssertEqual(BottleState.on.rawValue, 1)
        XCTAssertEqual(BottleState.lifted.rawValue, 2)
    }

    func testStatusRejectsWrongSize() {
        XCTAssertThrowsError(try CoasterStatus(data: Data(count: 24)))
        XCTAssertThrowsError(try CoasterStatus(data: Data(count: 21)))
    }

    func testLogEntryDecode() throws {
        let bytes: [UInt8] = [0x15, 0xCD, 0x5B, 0x67, 0x88, 0x13, 0x02, 0x00]
        XCTAssertEqual(LogEntry.byteSize, 8)
        let e = try LogEntry(data: Data(bytes))
        XCTAssertEqual(e.t, 0x675B_CD15)
        XCTAssertEqual(e.liftMs, 5000)
        XCTAssertEqual(e.flags, 2)
        XCTAssertTrue(e.hasValidTime)
        XCTAssertEqual([UInt8](e.encoded()), bytes)
        XCTAssertThrowsError(try LogEntry(data: Data(count: 7)))
    }

    func testLogEntryFromBeforeClockWasSet() throws {
        let e = try LogEntry(data: Data([0x2A, 0, 0, 0, 0xD0, 0x07, 0, 0]))
        XCTAssertFalse(e.hasValidTime)
    }

    func testTimeSyncBytes() {
        let d = TimeSync.encode(unix: 1_797_897_600, tzOffsetMin: -480)
        XCTAssertEqual([UInt8](d), [0x80, 0xBD, 0x29, 0x6B, 0x20, 0xFE, 0xFF, 0xFF])
        XCTAssertEqual(TimeSync.byteSize, 8)
        let zone = TimeZone(secondsFromGMT: 5 * 3600 + 1800)!
        let viaDate = TimeSync.encode(date: Date(timeIntervalSince1970: 1_797_897_600.9), timeZone: zone)
        XCTAssertEqual([UInt8](viaDate), [0x80, 0xBD, 0x29, 0x6B, 0x4A, 0x01, 0x00, 0x00])
    }

    func testControlOpcodes() {
        XCTAssertEqual(ControlOpcode.calibrateWithBottle.encoded, Data([1]))
        XCTAssertEqual(ControlOpcode.calibrateEmpty.encoded, Data([2]))
        XCTAssertEqual(ControlOpcode.findMe.encoded, Data([3]))
        XCTAssertEqual(ControlOpcode.undoLast.encoded, Data([4]))
        XCTAssertEqual(ControlOpcode.testReminder.encoded, Data([5]))
        XCTAssertEqual(ControlOpcode.turnOn.encoded, Data([6]))
        XCTAssertEqual(ControlOpcode.turnOff.encoded, Data([7]))
        XCTAssertEqual(ControlOpcode.offUntilBack.encoded, Data([8]))
        XCTAssertEqual(ControlOpcode.skipReminder.encoded, Data([9]))
        XCTAssertEqual(CoasterControl.feel(.chirp).encoded, Data([10, 1])); XCTAssertEqual(CoasterControl.feel(.vibration).encoded, Data([10, 2]))
        XCTAssertEqual(ControlOpcode.hadDrink.encoded, Data([11]))
        XCTAssertEqual(ControlOpcode.allCases.count, 12)
        XCTAssertEqual(Set(ControlOpcode.allCases.map(\.encoded)).count, 12)
        for op in ControlOpcode.allCases { XCTAssertEqual(ControlOpcode(data: op.encoded), op) }
        XCTAssertEqual(ControlOpcode(data: Data([9, 9, 3]).dropFirst(2)), .findMe, "a slice"); XCTAssertEqual(ControlOpcode(data: Data([9, 11]).dropFirst()), .hadDrink)
        for op in UInt8(1)...9 { XCTAssertEqual(ControlOpcode(data: Data([op, 7]))?.rawValue, op, "the first byte decides") }
        for bad in [[], [0], [12], [255], [11, 0], [11, 11], [11, 0, 0], [10], [10, 0], [10, 3], [10, 1, 0], [10, 1, 1]] as [[UInt8]] { XCTAssertNil(ControlOpcode(data: Data(bad)), "\(bad)") }
    }

    func testLogRequestBytes() {
        XCTAssertEqual([UInt8](LogRequest.encode(back: 256)), [0x00, 0x01])
        XCTAssertEqual([UInt8](LogRequest.encode(back: 3)), [0x03, 0x00])
    }

    func testUUIDsMatchFirmware() {
        XCTAssertEqual(CoasterProtocol.serviceUUID.lowercased(), "c0a5e000-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertEqual(CoasterCharacteristic.settings.rawValue.lowercased(), "c0a5e001-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertEqual(CoasterCharacteristic.status.rawValue.lowercased(), "c0a5e002-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertEqual(CoasterCharacteristic.log.rawValue.lowercased(), "c0a5e003-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertEqual(CoasterCharacteristic.time.rawValue.lowercased(), "c0a5e004-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertEqual(CoasterCharacteristic.control.rawValue.lowercased(), "c0a5e005-7b1d-4c1a-9a5e-0c0a57e00001")
        XCTAssertTrue(CoasterCharacteristic.settings.writeNeedsEncryption)
        XCTAssertTrue(CoasterCharacteristic.control.writeNeedsEncryption)
        XCTAssertFalse(CoasterCharacteristic.time.writeNeedsEncryption)
        XCTAssertFalse(CoasterCharacteristic.log.writeNeedsEncryption)
    }

    func testQuietHoursMatchFirmwareRule() {
        var s = CoasterSettings()
        XCTAssertTrue(s.isQuiet(hour: 23)); XCTAssertTrue(s.isQuiet(hour: 6))
        XCTAssertFalse(s.isQuiet(hour: 7)); XCTAssertFalse(s.isQuiet(hour: 21))
        s.quietStart = 13; s.quietEnd = 15
        XCTAssertTrue(s.isQuiet(hour: 14)); XCTAssertFalse(s.isQuiet(hour: 15))
        s.quietEnd = 13
        XCTAssertFalse(s.quietHoursEnabled)
        XCTAssertFalse((0..<24).contains { s.isQuiet(hour: $0) })
    }

    func testCalibratedRule() {
        var s = CoasterSettings()
        XCTAssertFalse(s.isCalibrated)
        s.psEmpty = 300; s.psBottle = 320
        XCTAssertFalse(s.isCalibrated)
        s.psBottle = 321
        XCTAssertTrue(s.isCalibrated)
    }

    func testSanitizeKeepsFirmwareSafe() {
        var s = CoasterSettings()
        s.goalSips = 0; s.intervalMin = 0; s.minLiftMs = 0; s.maxLiftMs = 0
        s.quietStart = 99; s.escalate = Escalation(rawValue: 0xFF)
        let c = s.sanitized()
        XCTAssertGreaterThanOrEqual(c.goalSips, 1)
        XCTAssertGreaterThanOrEqual(c.intervalMin, 1)
        XCTAssertGreaterThan(c.maxLiftMs, UInt32(c.minLiftMs))
        XCTAssertLessThanOrEqual(c.quietStart, 23)
        XCTAssertEqual(c.escalate, .all)
    }
}

final class RingModelTests: XCTestCase {
    func testNoLightSitsAtTheButtonOrTheSocket() {
        let a = RingModel.ledAngles
        XCTAssertEqual(CoasterProtocol.ledCount, 16)
        XCTAssertEqual(a.count, 16)
        XCTAssertEqual(a, a.sorted())
        XCTAssertEqual(a[0], 11.88, accuracy: 0.01)
        XCTAssertEqual(a[15], 348.12, accuracy: 0.01)
        XCTAssertFalse(a.contains { abs($0 - 180) < 10 })
    }

    func testScenes() {
        var st = CoasterStatus(); var cfg = CoasterSettings()
        st.drinksToday = 8; cfg.goalSips = 16; st.lux = 300
        XCTAssertEqual(RingModel.scene(status: st, settings: cfg, celebrating: false), .gauge)
        let gauge = RingModel.frame(status: st, settings: cfg, celebrating: false, time: 0)
        XCTAssertEqual(RingModel.litCount(drinks: 8, goal: 16), 8)
        XCTAssertEqual(RingModel.litCount(drinks: 7, goal: 16), 7)
        XCTAssertGreaterThan(gauge[7].level, gauge[8].level)
        st.modeRaw = CoasterMode.away.rawValue
        XCTAssertEqual(RingModel.scene(status: st, settings: cfg, celebrating: false), .off)
        st.modeRaw = 0; st.reminding = true
        XCTAssertEqual(RingModel.scene(status: st, settings: cfg, celebrating: false), .reminder)
        cfg.escalate = [.buzz]
        XCTAssertEqual(RingModel.scene(status: st, settings: cfg, celebrating: false), .gauge)
        st.reminding = false; st.drinksToday = 16
        XCTAssertEqual(RingModel.scene(status: st, settings: cfg, celebrating: true), .celebration)
    }
}
