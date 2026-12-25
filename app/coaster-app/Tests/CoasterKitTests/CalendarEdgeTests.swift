import XCTest
@testable import CoasterKit

@MainActor
final class CalendarEdgeTests: XCTestCase {
    static let zones = ["Europe/Berlin", "America/Los_Angeles", "Africa/Cairo", "America/Santiago", "Australia/Lord_Howe", "Asia/Kathmandu", "UTC"]
    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ c: Calendar) -> Date {
        c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    func changes(_ c: Calendar) -> [Date] {
        var all: [Date] = [], at = date(2026, 1, 1, 0, 0, c)
        while let next = c.timeZone.nextDaylightSavingTimeTransition(after: at), next < date(2027, 1, 1, 0, 0, c) { all.append(next); at = next }
        return all
    }


    func testTheDaysBeforeADayWithoutAMidnight() {
        for (zone, year, month, day) in [("Africa/Cairo", 2026, 4, 24), ("America/Santiago", 2026, 9, 6)] {
            let c = calendar(zone), now = date(year, month, day, 12, 0, c)
            XCTAssertEqual(c.component(.hour, from: c.startOfDay(for: now)), 1, "a day like that")
            var records: [SipRecord] = []
            for back in (0..<10).reversed() {
                let noon = c.date(byAdding: .day, value: -back, to: now)!
                records += [c.startOfDay(for: noon).addingTimeInterval(600), noon.addingTimeInterval(-7200), noon.addingTimeInterval(-3600)]
                    .map { SipRecord(t: UInt32($0.timeIntervalSince1970), liftMs: 3000) }
            }
            let days = HistoryStats.perDay(records, days: 10, now: now, calendar: c)
            XCTAssertEqual(days.map(\.count), Array(repeating: 3, count: 10), zone)
            XCTAssertTrue(days.allSatisfy { $0.day == c.startOfDay(for: $0.day) }, zone)
            XCTAssertEqual(HistoryStats.streak(records, goal: 3, now: now, calendar: c), 10, zone)
            XCTAssertEqual(HistoryStats.perHour(records, days: 10, now: now, calendar: c).reduce(0) { $0 + $1.count }, 30, zone)
            for later in 1...3 {
                let then = c.date(byAdding: .day, value: later, to: now)!
                XCTAssertEqual(HistoryStats.perDay(records, days: 10 + later, now: then, calendar: c).map(\.count),
                               Array(repeating: 3, count: 10) + Array(repeating: 0, count: later), zone)
            }
        }
    }

    func testDaysCountTheSameHoweverTheyAreCounted() {
        var rng = SplitMix64(seed: 5)
        for zone in Self.zones {
            let c = calendar(zone)
            for change in changes(c) + [date(2026, 6, 10, 0, 0, c)] {
                for _ in 0..<20 {
                    let now = change.addingTimeInterval(.random(in: -3 * 86_400...3 * 86_400, using: &rng)), goal = Int.random(in: 1...4, using: &rng)
                    var records: [SipRecord] = []
                    for _ in 0..<50 { records.append(SipRecord(t: UInt32(now.timeIntervalSince1970) - UInt32.random(in: 0...691_200, using: &rng), liftMs: 3000)) }
                    records.sort { $0.t < $1.t }
                    let days = HistoryStats.perDay(records, days: 7, now: now, calendar: c), hint = "\(zone) \(now)"
                    XCTAssertEqual(days.map(\.count), days.map { d in records.count { c.isDate($0.date, inSameDayAs: d.day) } }, hint)
                    XCTAssertEqual(Set(days.map { c.dateComponents([.month, .day], from: $0.day) }).count, 7, hint)
                    var streak = 0
                    for (i, d) in days.reversed().enumerated() { if d.count >= goal { streak += 1 } else if i > 0 { break } }
                    let told = HistoryStats.streak(records, goal: goal, now: now, calendar: c)
                    if streak < 6 { XCTAssertEqual(told, streak, hint) } else { XCTAssertGreaterThanOrEqual(told, streak, hint) }
                }
            }
        }
    }


    func testAlarmsAndPeriodsAroundEveryClockChange() {
        var rng = SplitMix64(seed: 6)
        let looks = (0..<4).map { LightLook(hue: UInt8($0)) }
        for zone in Self.zones {
            let c = calendar(zone)
            for change in changes(c) + [date(2026, 6, 10, 0, 0, c)] {
                let from = c.startOfDay(for: change.addingTimeInterval(-2 * 86_400)), minutes = (0..<11 * 1440).map { from.addingTimeInterval(Double($0) * 60) }
                let shown = minutes.map { c.coasterDayAndMinute($0) }
                for _ in 0..<12 {
                    let start = Int.random(in: 0..<2 * 1440, using: &rng), now = minutes[start].addingTimeInterval(.random(in: 0..<60, using: &rng))
                    let hint = "\(zone), \(now)"
                    var alarm = CoasterAlarm(id: 1, minute: UInt16([0, 30, 60, 90, 120, 150, 180, .random(in: 0..<1440, using: &rng)].randomElement(using: &rng)!))
                    alarm.weekdays = Weekdays(rawValue: .random(in: 1...127, using: &rng))
                    let first = (start + 1..<minutes.count).first {
                        shown[$0].minute == Int(alarm.minute) && alarm.weekdays.contains(day: shown[$0].day) && !($0 >= 60 && shown[$0 - 60] == shown[$0]) && !($0 >= 30 && shown[$0 - 30] == shown[$0])
                    }
                    if let first { XCTAssertEqual(alarm.nextDate(after: now, calendar: c), minutes[first], "\(hint): \(alarm)") }

                    let plan = LightPlan(isOn: true, periods: (0..<Int.random(in: 1...4, using: &rng)).map {
                        LightPeriod(startMinute: UInt16([0, 30, 60, 150, .random(in: 0..<1440, using: &rng)].randomElement(using: &rng)!),
                                    weekdays: Weekdays(rawValue: .random(in: 1...127, using: &rng)), look: looks[$0])
                    })
                    let current = plan.period(at: now, calendar: c)
                    let next = (start + 1..<minutes.count).first { plan.period(at: minutes[$0], calendar: c) != current }
                    XCTAssertEqual(plan.nextChange(after: now, calendar: c), next.map { minutes[$0] }, "\(hint): \(plan.periods.map { ($0.startMinute, $0.weekdays) })")
                }
            }
        }
    }
}
