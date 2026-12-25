import XCTest
@testable import CoasterKit

final class LightPlanTests: XCTestCase {
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        c.firstWeekday = 1
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, month: Int = 12, _ calendar: Calendar? = nil) -> Date {
        (calendar ?? utc).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute, second: second))!
    }


    private let planBytes = Data([
        1, 1, 3, 0, 2, 30, 200, 1,
        0xE0, 0x01, 0x1F, 1, 1, 18, 200, 60, 19, 0,
        0x28, 0x05, 0x7F, 0, 6, 8, 240, 20, 9, 1,
        0x9F, 0x05, 0x40, 1, 5, 20, 230, 100, 140, 2,
    ])

    func testPlanBytes() throws {
        let plan = LightPlan(isOn: true, periods: [
            LightPeriod(startMinute: 480, weekdays: .workdays, look: LightLook(effect: .steady, hue: 18, saturation: 200, level: 60, hue2: 19, speed: .calm)),
            LightPeriod(startMinute: 1320, remindersOn: false, look: LightLook(effect: .ember, hue: 8, saturation: 240, level: 20, hue2: 9)),
            LightPeriod(startMinute: 1439, weekdays: .sunday, look: LightLook(effect: .drift, hue: 20, hue2: 140, speed: .lively)),
        ], alert: AlertLook(pattern: .orbit, hue: 30, saturation: 200, ownColour: true))
        XCTAssertEqual(plan.encoded(), planBytes)
        XCTAssertEqual(try LightPlan(data: planBytes), plan)
        XCTAssertEqual(LightPlan().encoded().count, 18)
        XCTAssertFalse(LightPlan().isOn)
    }

    func testAPlanIsRefusedAsAWhole() throws {
        func refused(_ at: Int, _ value: UInt8, line: UInt = #line) {
            var d = planBytes; d[at] = value
            XCTAssertThrowsError(try LightPlan(data: d), "byte \(at) = \(value)", line: line)
        }
        for (at, value) in [(0, 0), (0, 2), (2, 0), (2, 2), (2, 4), (2, 13), (2, 255), (4, 4)] { refused(at, UInt8(value)) }
        for i in 0..<3 {
            for (at, value) in [(1, 6), (2, 128), (4, LightEffect.allCases.count), (7, 101), (9, 3)] { refused(8 + 10 * i + at, UInt8(value)) }
        }
        var late = planBytes; late[8] = 0xA0; late[9] = 5
        XCTAssertThrowsError(try LightPlan(data: late), "1440 is no minute of a day")
        for size in [0, 1, 7, 8, 37, 39, 48] {
            XCTAssertThrowsError(try LightPlan(data: size <= 38 ? planBytes.prefix(size) : planBytes + Data(count: size - 38)), "\(size) bytes") {
                XCTAssertNotNil($0 as? CodecError, "\($0)")
            }
        }
        XCTAssertEqual(LightCodecError.invalid(what: "light plan").errorDescription,
                       "The coaster sent a light plan this app can't read. The firmware and app are out of step.")
    }

    func testADayHasUpToTwelveParts() throws {
        let day = LightPlan(isOn: true, periods: (0..<12).map { LightPeriod(startMinute: UInt16($0 * 120), look: LightLook(effect: .wave, hue: UInt8($0))) })
        let bytes = day.encoded()
        XCTAssertEqual(bytes.count, 128); XCTAssertEqual(try LightPlan(data: bytes), day)
        for i in 0..<12 { XCTAssertEqual(day.period(at: date(21, i * 2, 30), calendar: utc), i) }
        var more = bytes + bytes.suffix(10); more[2] = 13
        XCTAssertThrowsError(try LightPlan(data: more))
        XCTAssertEqual(try LightPlan(data: LightPlan(isOn: true, periods: day.periods + day.periods).encoded()), day)
    }

    func testBitsWithoutAMeaningAreDropped() throws {
        var d = planBytes
        d[1] = 0xFF; d[3] = 9; d[7] = 0xFF; d[11] = 0xF8
        let plan = try LightPlan(data: d)
        XCTAssertTrue(plan.isOn); XCTAssertTrue(plan.alert.ownColour); XCTAssertFalse(plan.periods[0].remindersOn)
        let again = plan.encoded()
        XCTAssertEqual([again[1], again[3], again[7], again[11]], [1, 0, 1, 0])
    }

    func testChirpAndVibrationOfAPeriod() throws {
        for flags in UInt8.min...UInt8.max {
            var d = planBytes; d[21] = flags
            let plan = try LightPlan(data: d), p = plan.periods[1]
            XCTAssertEqual([p.remindersOn, p.chirps, p.vibrates], [flags & 1 != 0, flags & 2 == 0, flags & 4 == 0], "\(flags)")
            d[21] = flags & 7; XCTAssertEqual(plan.encoded(), d, "the rest is dropped, and nothing else changes")
            XCTAssertEqual(LightPeriod(startMinute: 1320, remindersOn: p.remindersOn, chirps: p.chirps, vibrates: p.vibrates, look: p.look), p)
        }
        for p in try LightPlan(data: planBytes).periods + LightPlan().periods + [LightPeriod(startMinute: 0, remindersOn: false)] { XCTAssertTrue(p.chirps && p.vibrates) }
        XCTAssertEqual(LightPeriod(startMinute: 0, chirps: false).encoded()[3], 3); XCTAssertEqual(LightPeriod(startMinute: 0, vibrates: false).encoded()[3], 5)
        XCTAssertNotEqual(LightPeriod(startMinute: 0, chirps: false), LightPeriod(startMinute: 0), "a change of either is one to send")
        XCTAssertNotEqual(LightPeriod(startMinute: 0, vibrates: false), LightPeriod(startMinute: 0))
    }

    func testWhatIsWrittenIsAlwaysAccepted() throws {
        var look = LightLook(level: 200)
        XCTAssertEqual(look.level, 100)
        look.level = 255
        let odd = LightPeriod(startMinute: 5000, weekdays: Weekdays(rawValue: 255), look: look)
        let plan = try LightPlan(data: LightPlan(isOn: true, periods: Array(repeating: odd, count: 20)).encoded())
        XCTAssertEqual(plan.periods.count, 12)
        XCTAssertEqual(plan.periods[0].startMinute, 1439); XCTAssertEqual(plan.periods[0].weekdays, .everyDay); XCTAssertEqual(plan.periods[0].look.level, 100)
        XCTAssertEqual(try LightPlan(data: LightPlan(periods: []).encoded()).periods, LightPlan().periods)
        let alarms = try CoasterAlarm.list(data: CoasterAlarm.encoded((0..<12).map { CoasterAlarm(id: $0, minute: 3000, weekdays: Weekdays(rawValue: 200)) }))
        XCTAssertEqual(alarms.map(\.id), Array(0..<8))
        XCTAssertEqual(alarms[0].minute, 1439); XCTAssertEqual(alarms[0].weekdays, [.thursday, .sunday])
    }

    func testDataThatDoesNotStartAtZero() throws {
        let padded = Data([9, 9, 9]) + planBytes
        XCTAssertEqual(try LightPlan(data: padded.dropFirst(3)), try LightPlan(data: planBytes))
        XCTAssertEqual(try LightHold(data: Data([9, 1, 1, 2, 3, 4, 5, 1]).dropFirst()), .preview(LightLook(hue: 2, saturation: 3, level: 4, hue2: 5)))
    }

    func testAlarmBytes() throws {
        let list = [CoasterAlarm(id: 7, minute: 420, weekdays: .workdays, hue: 40, saturation: 220, pattern: .ripple),
                    CoasterAlarm(id: 200, isOn: false, buzz: false, vibrate: true, liftToStop: false, once: true, usesPeriodColour: true,
                                 minute: 1439, weekdays: [], hue: 1, saturation: 2, pattern: .flash)]
        let bytes = Data([1, 2, 7, 0b00_1111, 0xA4, 0x01, 0x1F, 40, 220, 3, 200, 0b11_0100, 0x9F, 0x05, 0, 1, 2, 1])
        XCTAssertEqual(CoasterAlarm.encoded(list), bytes)
        XCTAssertEqual(try CoasterAlarm.list(data: bytes), list)
        XCTAssertEqual(try CoasterAlarm.list(data: Data([1, 0])), [])
        for (at, value) in [(0, 2), (1, 0), (1, 1), (1, 3), (1, 9), (2, 255), (5, 0x06), (6, 128), (9, 4)] {
            var d = bytes; d[at] = UInt8(value)
            XCTAssertThrowsError(try CoasterAlarm.list(data: d), "byte \(at) = \(value)")
        }
        XCTAssertThrowsError(try CoasterAlarm.list(data: Data())); XCTAssertThrowsError(try CoasterAlarm.list(data: Data([1])))
        var flags = bytes; flags[3] = 0xFF
        XCTAssertEqual(try CoasterAlarm.encoded(CoasterAlarm.list(data: flags))[3], 63)
    }

    func testAFreeNumberForANewAlarm() {
        XCTAssertEqual(CoasterAlarm.freeID(in: []), 0)
        XCTAssertEqual(CoasterAlarm.freeID(in: [0, 1, 3].map { CoasterAlarm(id: $0, minute: 0) }), 2)
        XCTAssertNotEqual(CoasterAlarm.freeID(in: (0..<255).map { CoasterAlarm(id: $0, minute: 0) }), 255, "255 means no alarm")
    }

    func testLightNowBytes() throws {
        let now = LightNow(coasterMs: 0x0403_0201, source: .alarmRinging, period: 2, look: LightLook(effect: .breathe, hue: 11, saturation: 12, level: 13, hue2: 14, speed: .calm),
                           before: LightLook(effect: .drift, hue: 21, saturation: 22, level: 23, hue2: 24, speed: .lively), changedAtMs: 0x0807_0605, patternByte: 3,
                           alarmID: 9, share: 0.5, nextInMs: 0x1211_100F, nextSpanMs: 0x2221_201F, nextKind: .timer, nextHue: 31, nextSaturation: 32,
                           room: 33, heat: 34, beforeShare: 0.2)
        let bytes = Data([1, 2, 3, 4, 5, 2, 2, 11, 12, 13, 14, 0, 5, 21, 22, 23, 24, 2, 5, 6, 7, 8, 3, 9, 0xFF, 0x7F,
                          0x0F, 0x10, 0x11, 0x12, 0x1F, 0x20, 0x21, 0x22, 3, 31, 32, 33, 34, 51])
        XCTAssertEqual(bytes.count, 40)
        XCTAssertEqual(now.encoded(), bytes); XCTAssertEqual(try LightNow(data: bytes), now)
        for (at, value) in [(4, 12), (6, LightEffect.allCases.count), (9, 101), (11, 3), (12, LightEffect.allCases.count), (34, 4)] {
            var d = bytes; d[at] = UInt8(value)
            XCTAssertThrowsError(try LightNow(data: d), "byte \(at) = \(value)")
        }
        for size in [0, 39, 41] { XCTAssertThrowsError(try LightNow(data: Data(count: size))) }
        var none = bytes; none[5] = 255; none[23] = 255; none[34] = 0
        let empty = try LightNow(data: none)
        XCTAssertNil(empty.period); XCTAssertNil(empty.alarmID); XCTAssertNil(empty.nextKind)
        XCTAssertEqual(empty.encoded(), none)
    }

    func testHowALightTookOver() {
        func now(_ source: LightSource, _ byte: UInt8) -> LightNow { LightNow(source: source, look: LightLook(), patternByte: byte) }
        XCTAssertEqual(now(.drinkReminder, 2).pattern, .orbit); XCTAssertEqual(now(.drinkReminder, 2).arrival, .flow)
        XCTAssertNil(now(.plan, 2).pattern); XCTAssertEqual(now(.plan, 2).arrival, .afterAlert(.orbit))
        XCTAssertEqual(now(.plan, 255).arrival, .flow); XCTAssertEqual(now(.live, 254).arrival, .quick)
        XCTAssertEqual(now(.gauge, 247).arrival, .after(.goalParty)); XCTAssertEqual(now(.gauge, 249).arrival, .after(.calibration))
        for byte in [UInt8(4), 100, 240, 242, 250, 251, 253] { XCTAssertEqual(now(.plan, byte).arrival, .flow, "\(byte) means nothing yet") }
    }

    func testHalfTheSipsDoNotLightTheNinthLight() {
        var now = LightNow(source: .gauge, look: .gauge(hue: 9), share: 0.5)
        XCTAssertEqual(now.shareUnits, 32767); XCTAssertLessThan(now.share, 0.5)
        now.share = 3; XCTAssertEqual(now.shareUnits, 65535)
        now.share = -1; XCTAssertEqual(now.shareUnits, 0)
        now.share = 1e-9; XCTAssertEqual(now.shareUnits, 1, "0 is kept for no arc at all")
    }

    func testHoldBytes() throws {
        let look = LightLook(effect: .drift, hue: 1, saturation: 2, level: 3, hue2: 4, speed: .lively)
        for (hold, bytes) in [(LightHold.plan, [0, 0, 0, 0, 0, 0, 0]), (.preview(look), [1, 5, 1, 2, 3, 4, 2]),
                              (.untilNextPeriod(look), [2, 5, 1, 2, 3, 4, 2]), (.always(look), [3, 5, 1, 2, 3, 4, 2]),
                              (.lamp(look), [4, 5, 1, 2, 3, 4, 2]), (.lamp(nil), [4, 0, 0, 0, 0, 0, 0])] {
            XCTAssertEqual(hold.encoded(), Data(bytes.map(UInt8.init)))
            XCTAssertEqual(try LightHold(data: hold.encoded()), hold)
        }
        XCTAssertEqual(try LightHold(data: Data([0, 99, 0, 0, 255, 0, 9])), .plan, "the look that comes with 0 does not matter")
        XCTAssertEqual(try LightHold(data: Data([4, 0, 0, 0, 255, 0, 9])), .lamp(nil), "nor with 4 and no effect: the lamp that is kept")
        for bad in [[5, 1, 0, 0, 0, 0, 0], [4, 3, 0, 0, 0, 0, 0], [4, 4, 0, 0, 0, 0, 0], [4, 1, 0, 0, 101, 0, 0], [4, 1, 0, 0, 0, 0], [1, LightEffect.allCases.count, 0, 0, 0, 0, 0], [2, 1, 0, 0, 101, 0, 0], [3, 1, 0, 0, 0, 0, 3], [1, 1, 0, 0, 0, 0], []] {
            XCTAssertThrowsError(try LightHold(data: Data(bad.map(UInt8.init))))
        }
    }


    func testWeekdays() {
        XCTAssertEqual(Weekdays.monday.rawValue, 1); XCTAssertEqual(Weekdays.sunday.rawValue, 64); XCTAssertEqual(Weekdays.everyDay.rawValue, 127)
        XCTAssertEqual(Weekdays(calendarWeekday: 1), .sunday); XCTAssertEqual(Weekdays(calendarWeekday: 2), .monday); XCTAssertEqual(Weekdays(calendarWeekday: 7), .saturday)
        XCTAssertEqual(Weekdays(day: -1), .sunday)
        XCTAssertEqual(utc.coasterDayAndMinute(date(24, 13, 5, 59)).day, 3); XCTAssertEqual(utc.coasterDayAndMinute(date(24, 13, 5, 59)).minute, 785)
        XCTAssertEqual(utc.coasterDayAndMinute(date(21, 0, 0)).day, 0); XCTAssertEqual(utc.coasterDayAndMinute(date(27, 0, 0)).day, 6)
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 2026
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let day = LightLook(effect: .steady), night = LightLook(effect: .ember)
    private func plan(_ periods: LightPeriod..., on: Bool = true) -> LightPlan { LightPlan(isOn: on, periods: periods) }

    func testAPeriodLastsUntilTheNextOneStarts() {
        let p = plan(LightPeriod(startMinute: 480, weekdays: .workdays, look: day), LightPeriod(startMinute: 1320, look: night))
        for (d, h, m, want) in [(21, 7, 59, 1), (21, 8, 0, 0), (21, 21, 59, 0), (21, 22, 0, 1), (22, 0, 0, 1), (22, 7, 59, 1), (22, 8, 0, 0),
                                (26, 7, 0, 1), (26, 12, 0, 1), (27, 23, 0, 1), (28, 8, 0, 0)] {
            XCTAssertEqual(p.period(at: date(d, h, m), calendar: utc), want, "\(d) December \(h):\(m)")
        }
        var off = p; off.isOn = false
        XCTAssertNil(off.period(at: date(21, 9, 0), calendar: utc)); XCTAssertNil(off.nextChange(after: date(21, 9, 0), calendar: utc))
    }

    func testOncePerWeekNeverAndTwoAtTheSameMinute() {
        let weekly = plan(LightPeriod(startMinute: 0, weekdays: [], look: night), LightPeriod(startMinute: 480, weekdays: .monday, look: day))
        XCTAssertEqual(weekly.period(at: date(21, 7, 59), calendar: utc), 1, "still the one of last Monday")
        XCTAssertNil(weekly.nextChange(after: date(21, 7, 59), calendar: utc), "it only takes over from itself")
        let never = plan(LightPeriod(startMinute: 0, weekdays: [], look: night), LightPeriod(startMinute: 480, weekdays: [], look: day))
        XCTAssertEqual(never.period(at: date(21, 12, 0), calendar: utc), 0)
        XCTAssertNil(never.nextChange(after: date(21, 12, 0), calendar: utc))
        let tie = plan(LightPeriod(startMinute: 600, look: night), LightPeriod(startMinute: 600, look: day), LightPeriod(startMinute: 700, look: day))
        XCTAssertEqual(tie.period(at: date(21, 10, 0), calendar: utc), 0)
        XCTAssertEqual(tie.nextChange(after: date(21, 12, 0), calendar: utc), date(22, 10, 0))
        XCTAssertEqual(tie.nextChange(after: date(21, 10, 0), calendar: utc), date(21, 11, 40))
    }

    func testPeriodsAgainstAWalkThroughTwoWeeks() {
        var r = Dice()
        let start = date(1, 0, 0)
        for round in 0..<12 {
            let periods = (0..<Int.random(in: 1...LightPlan.periodLimit, using: &r)).map { _ in
                LightPeriod(startMinute: UInt16(round % 3 == 0 ? Int.random(in: 0...3, using: &r) * 400 : Int.random(in: 0...1439, using: &r)),
                            weekdays: Weekdays(rawValue: UInt8.random(in: 0...127, using: &r)))
            }
            let p = LightPlan(isOn: true, periods: periods)
            var on: Int?, changes: [(Date, Int)] = []
            for minute in 0..<(14 * 1440) {
                let day = (1 + minute / 1440) % 7
                let starts = periods.firstIndex { Int($0.startMinute) == minute % 1440 && $0.weekdays.contains(day: day) }
                if let starts, starts != on { on = starts; changes.append((start.addingTimeInterval(Double(minute) * 60), starts)) }
                if minute >= 7 * 1440, minute % 97 == 0 || starts != nil {
                    let at = start.addingTimeInterval(Double(minute) * 60 + 30)
                    guard p.period(at: at, calendar: utc) == on ?? 0 else { return XCTFail("\(periods) at \(at): \(String(describing: p.period(at: at, calendar: utc))), not \(on ?? 0)") }
                }
            }
            let from = start.addingTimeInterval(7 * 86400 + 1), next = p.nextChange(after: from, calendar: utc)
            XCTAssertEqual(next, changes.first { $0.0 > from }?.0, "\(periods)")
        }
    }


    func testWhenAnAlarmRingsNext() {
        var a = CoasterAlarm(id: 1, minute: 420, weekdays: .workdays)
        XCTAssertEqual(a.nextDate(after: date(24, 6, 59, 59), calendar: utc), date(24, 7, 0))
        XCTAssertEqual(a.nextDate(after: date(24, 7, 0), calendar: utc), date(25, 7, 0), "its minute has begun")
        XCTAssertEqual(a.nextDate(after: date(25, 7, 0, 1), calendar: utc), date(28, 7, 0), "over the weekend")
        a.weekdays = .thursday
        XCTAssertEqual(a.nextDate(after: date(24, 7, 1), calendar: utc), date(31, 7, 0), "a week later")
        a.weekdays = []
        XCTAssertNil(a.nextDate(after: date(24, 6, 0), calendar: utc))
        a.once = true
        XCTAssertEqual(a.nextDate(after: date(24, 7, 1), calendar: utc), date(25, 7, 0), "once without a day means any day")
        a.weekdays = .sunday
        XCTAssertEqual(a.nextDate(after: date(24, 7, 1), calendar: utc), date(27, 7, 0))
        a.isOn = false
        XCTAssertNil(a.nextDate(after: date(24, 6, 0), calendar: utc))
    }

    func testWhereTheClockChanges() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let skipped = CoasterAlarm(id: 1, minute: 150)
        XCTAssertEqual(skipped.nextDate(after: date(28, 12, 0, month: 3, berlin), calendar: berlin), date(30, 2, 30, month: 3, berlin), "2:30 does not come on the 29th")
        XCTAssertEqual(CoasterAlarm(id: 1, minute: 420).nextDate(after: date(28, 12, 0, month: 3, berlin), calendar: berlin), date(29, 7, 0, month: 3, berlin))
        XCTAssertEqual(CoasterAlarm(id: 1, minute: 420).nextDate(after: date(24, 12, 0, month: 10, berlin), calendar: berlin), date(25, 7, 0, month: 10, berlin))
        let p = plan(LightPeriod(startMinute: 150, look: night), LightPeriod(startMinute: 480, look: day))
        XCTAssertEqual(p.nextChange(after: date(28, 12, 0, month: 3, berlin), calendar: berlin), date(29, 3, 0, month: 3, berlin), "the first minute after the gap")
        XCTAssertEqual(p.period(at: date(29, 3, 0, month: 3, berlin), calendar: berlin), 0)
    }
}
