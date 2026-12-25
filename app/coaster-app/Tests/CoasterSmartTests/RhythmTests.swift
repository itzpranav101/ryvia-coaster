import CoasterKit
import XCTest
@testable import CoasterSmart

final class RhythmTests: XCTestCase {
    let c = calendar()
    lazy var noon = date(2026, 6, 10, 12, 0, c)

    func read(_ sips: [SipRecord], goal: Int = 8, now: Date? = nil, wake: Int? = nil, sleep: Int? = nil) -> Rhythm {
        Rhythm.read(sips: sips, goalSips: goal, now: now ?? noon, calendar: c, wakeMinute: wake, sleepMinute: sleep)
    }
    let even = (8...21).map { Double($0) }


    func testNothingIsKnownWithoutSips() {
        for sips in [[], [SipRecord(t: 5000, liftMs: 3000)], [sip(noon, undone: true)]] {
            let r = read(sips)
            XCTAssertEqual(r.hourWeights, Array(repeating: 0, count: 24))
            XCTAssertEqual(r.days.count, 28)
            XCTAssertTrue(r.days.allSatisfy { $0.sips == 0 && !$0.reachedGoal && $0.first == nil && $0.last == nil && $0.longestGap == nil })
            XCTAssertEqual(r.streak, 0)
            XCTAssertNil(r.driestStretch)
            XCTAssertNil(r.bestHour)
            XCTAssertNil(r.typicalGapMin)
            XCTAssertNil(r.weekChange)
        }
    }

    func testFirstDayEverWithASingleSip() {
        let first = date(2026, 6, 10, 9, 30, c)
        let r = read([sip(first)], goal: 1)
        XCTAssertEqual(r.days.last?.sips, 1)
        XCTAssertEqual(r.days.last?.first, first)
        XCTAssertEqual(r.days.last?.last, first)
        XCTAssertEqual(r.streak, 1)
        XCTAssertEqual(r.days.last?.longestGap, DateInterval(start: first, end: noon), "nothing was measured before the first sip")
        XCTAssertEqual(r.hourWeights.reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertNil(r.driestStretch)
        XCTAssertNil(r.bestHour)
        XCTAssertNil(r.typicalGapMin)
        XCTAssertNil(r.weekChange)
    }


    func testHourWeightsAreSmoothedAcrossMidnight() {
        let r = read(habit([0.25], days: 10, before: noon, c))
        XCTAssertEqual(r.hourWeights[0], 4.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(r.hourWeights[1], 1.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(r.hourWeights[23], 1.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(r.hourWeights[2], 0)
    }

    func testOnlyTheLast28DaysHaveWeight() {
        let old = habit([15], days: 60, before: noon, c).filter { $0.date < date(2026, 5, 14, 0, 0, c) }
        XCTAssertFalse(old.isEmpty)
        XCTAssertEqual(read(old).hourWeights.reduce(0, +), 0)
        XCTAssertEqual(read(old + [sip(date(2026, 5, 14, 9, 30, c))]).hourWeights[9], 4.0 / 6, accuracy: 1e-12, "the 28th day is still in it")
    }

    func testDriestStretchIsTheQuietAfternoonAndNeverTheNight() {
        let r = read(habit([8, 8.5, 9, 9.5, 10, 10.5, 11, 11.5, 18, 18.5, 19, 19.5, 20, 20.5, 21, 21.5], days: 14, before: noon, c))
        XCTAssertEqual(r.driestStretch?.startHour, 12)
        XCTAssertEqual(r.driestStretch?.endHour, 18)
    }

    func testDriestStretchNeedNotBeCompletelyDry() {
        var all = habit((8...21).filter { !(14..<17).contains($0) }.flatMap { [Double($0), Double($0) + 0.5] }, days: 27, before: noon, c)
        all += habit([15.25], days: 9, before: noon, c)
        let r = read(all)
        XCTAssertEqual(r.driestStretch?.startHour, 14)
        XCTAssertEqual(r.driestStretch?.endHour, 17)
    }

    func testAnEvenDayHasNoDriestStretch() {
        XCTAssertNil(read(habit(even, days: 27, before: noon, c)).driestStretch)
        var found = 0
        for seed in 0..<300 {
            var rng = Seeded(UInt64(seed))
            var all: [SipRecord] = []
            for back in 1...Int.random(in: 5...27, using: &rng) {
                let morning = date(2026, 6, 10, 7, 0, c).addingTimeInterval(-Double(back) * 86_400)
                for _ in 0..<Int.random(in: 3...12, using: &rng) { all.append(sip(morning.addingTimeInterval(.random(in: 0..<57_600, using: &rng)))) }
            }
            if read(all).driestStretch != nil { found += 1 }
        }
        XCTAssertLessThanOrEqual(found, 6, "in 300 random months")
    }

    func testTheHoursAwayFromTheCoasterAreNotADryStretch() {
        let work = habit([9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 13.5, 14, 14.5, 15, 15.5, 16, 16.5], days: 20, before: noon, c)
        XCTAssertNil(read(work).driestStretch)
        XCTAssertNil(read(work, wake: 7 * 60, sleep: 23 * 60).driestStretch)
    }

    func testDriestStretchStaysInsideGivenWakingHours() {
        let all = habit([3] + (9...20).flatMap { [Double($0), Double($0) + 0.5] }, days: 20, before: noon, c)
        XCTAssertNil(read(all, wake: 8 * 60, sleep: 23 * 60).driestStretch)
    }

    func testDriestStretchPastMidnight() {
        let all = habit((14...21).flatMap { [Double($0), Double($0) + 0.5] } + [1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5], days: 20, before: noon, c)
        for r in [read(all), read(all, wake: 14 * 60, sleep: 5 * 60)] {
            XCTAssertEqual(r.driestStretch?.startHour, 22)
            XCTAssertEqual(r.driestStretch?.endHour, 1)
        }
    }

    func testBestHour() {
        let all = habit(even + [10.25, 10.5, 10.75], days: 10, before: noon, c)
        XCTAssertEqual(read(all).bestHour, 10)
        XCTAssertNil(read(habit([10, 10.5, 11, 12, 13, 14, 15, 16, 17], days: 2, before: noon, c)).bestHour, "two days are no habit")
        XCTAssertNil(read(habit([10], days: 14, before: noon, c)).bestHour)
    }


    func testTypicalGapLeavesOutTheNight() {
        XCTAssertEqual(read(habit([8, 9, 10, 11, 12, 13], days: 5, before: noon, c)).typicalGapMin, 60)
        XCTAssertEqual(read(habit([8, 8.75, 9.5, 10.25, 11], days: 5, before: noon, c)).typicalGapMin, 45)
        XCTAssertNil(read(habit([8, 9, 10, 11, 12, 13], days: 2, before: noon, c)).typicalGapMin)
        XCTAssertNil(read(habit([9], days: 27, before: noon, c)).typicalGapMin, "one sip a day has no gaps, not gaps of a day")
    }

    func testTypicalGapPastMidnight() {
        let all = habit([20, 21.5, 23, 0.5, 2], days: 20, before: noon, c)
        XCTAssertEqual(read(all).typicalGapMin, 90)
        for hour in [0.5, 20] { XCTAssertNil(read(habit([hour], days: 27, before: noon, c), wake: 600, sleep: 120).typicalGapMin) }
    }

    func testLongestGapInsideWakingHours() {
        let day = { (h: Int, m: Int) in date(2026, 6, 9, h, m, self.c) }
        let before = sips(3, from: date(2026, 6, 8, 9, 0, c), every: 60)
        func gap(_ sips: [SipRecord], wake: Int = 7 * 60, sleep: Int = 23 * 60) -> DateInterval? {
            read(before + sips, wake: wake, sleep: sleep).days[26].longestGap
        }
        XCTAssertEqual(gap([sip(day(8, 0)), sip(day(12, 0)), sip(day(17, 30)), sip(day(20, 0))]), DateInterval(start: day(12, 0), end: day(17, 30)))
        XCTAssertEqual(gap([sip(day(14, 0)), sip(day(18, 0)), sip(day(21, 0))]), DateInterval(start: day(7, 0), end: day(14, 0)), "from getting up")
        XCTAssertEqual(gap([sip(day(8, 0)), sip(day(11, 0))]), DateInterval(start: day(11, 0), end: day(23, 0)), "until going to bed")
        XCTAssertEqual(gap([sip(day(3, 0)), sip(day(15, 0))]), DateInterval(start: day(7, 0), end: day(15, 0)), "a sip in the night doesn't stretch it")
        XCTAssertNil(gap([]), "a day away from the coaster is not a gap")
        XCTAssertEqual(gap([sip(day(1, 0)), sip(day(12, 0)), sip(day(14, 0)), sip(day(18, 0)), sip(day(22, 0))], wake: 600, sleep: 120),
                       DateInterval(start: day(14, 0), end: day(18, 0)))
    }

    func testTodaysGapEndsNow() {
        let all = sips(3, from: date(2026, 6, 9, 9, 0, c), every: 60) + [sip(date(2026, 6, 10, 8, 0, c))]
        XCTAssertEqual(read(all, wake: 420, sleep: 1380).days.last?.longestGap, DateInterval(start: date(2026, 6, 10, 8, 0, c), end: noon))
        let early = date(2026, 6, 10, 5, 0, c)
        XCTAssertNil(read(all + [sip(date(2026, 6, 10, 4, 0, c))], now: early, wake: 420, sleep: 1380).days.last?.longestGap)
    }


    func testWeekChange() {
        func weeks(_ before: Int, _ last: Int) -> [SipRecord] {
            (1...14).flatMap { back in
                sips(back <= 7 ? last : before, from: c.date(byAdding: .day, value: -back, to: date(2026, 6, 10, 8, 0, c))!, every: 30)
            }
        }
        XCTAssertEqual(read(weeks(10, 12)).weekChange!, 0.2, accuracy: 1e-12)
        XCTAssertEqual(read(weeks(10, 5)).weekChange!, -0.5, accuracy: 1e-12)
        XCTAssertEqual(read(weeks(10, 10)).weekChange, 0)
        XCTAssertEqual(read(weeks(10, 12) + sips(20, from: date(2026, 6, 10, 8, 0, c), every: 5)).weekChange!, 0.2, accuracy: 1e-12)
        XCTAssertNil(read(weeks(10, 12).filter { $0.date > date(2026, 5, 28, 0, 0, c) }).weekChange)
        XCTAssertNil(read(weeks(10, 12).filter { $0.date < date(2026, 6, 6, 0, 0, c) }).weekChange)
        XCTAssertNil(read(weeks(1, 8)).weekChange, "eightfold of next to nothing")
    }

    func testStreakIsTheOneOfTheHistoryPage() {
        let all = habit([8, 9, 10, 11, 12, 13, 14, 15], days: 40, before: noon, c)
        XCTAssertEqual(read(all, goal: 8).streak, 40, "longer than the 28 days that are listed")
        XCTAssertEqual(read(all, goal: 9).streak, 0)
        XCTAssertEqual(read(all, goal: 0).streak, 0)
        XCTAssertFalse(read(all, goal: 0).days.contains(where: \.reachedGoal))
        XCTAssertEqual(read(all, goal: 8).days.map(\.reachedGoal), Array(repeating: true, count: 27) + [false])
    }


    func testAgainstASlowReading() {
        var rng = Seeded(7)
        for round in 0..<120 {
            let c = calendar(zones[round % zones.count])
            let now = round % 2 == 0 ? Date(timeIntervalSince1970: .random(in: 1_767_225_600...1_798_761_600, using: &rng))
                : [date(2026, 4, 6, 15, 0, c), date(2026, 4, 25, 9, 0, c), date(2026, 9, 7, 20, 0, c), date(2026, 10, 30, 8, 0, c)].randomElement(using: &rng)!
            let raw = randomHistory(&rng, until: now)
            let goal = Int.random(in: 1...30, using: &rng)
            let wake = Int.random(in: 0..<1440, using: &rng), sleep = Int.random(in: 0..<1440, using: &rng)
            let r = Rhythm.read(sips: raw, goalSips: goal, now: now, calendar: c, wakeMinute: wake, sleepMinute: sleep)
            let good = raw.filter { !$0.undone && $0.t > 1_700_000_000 }.sorted { $0.t < $1.t }
            let hint = "round \(round) in \(c.timeZone.identifier) at \(now)"

            XCTAssertEqual(r.days.count, 28, hint)
            XCTAssertTrue(c.isDate(r.days[27].day, inSameDayAs: now), hint)
            for (a, b) in zip(r.days, r.days.dropFirst()) {
                XCTAssertEqual(b.day, c.startOfDay(for: a.day.addingTimeInterval(36 * 3600)), "\(hint): one day after the other")
            }
            var hours = Array(repeating: 0.0, count: 24), total = 0.0
            for day in r.days {
                XCTAssertEqual(day.day, c.startOfDay(for: day.day), hint)
                let own = good.filter { c.isDate($0.date, inSameDayAs: day.day) }.map(\.date)
                XCTAssertEqual(day.sips, own.count, hint)
                XCTAssertEqual(day.first, own.first, hint)
                XCTAssertEqual(day.last, own.last, hint)
                XCTAssertEqual(day.reachedGoal, own.count >= goal, hint)
                for d in own where d <= now { hours[c.component(.hour, from: d)] += 1; total += 1 }

                let parts = WakingHours(wake: wake, sleep: sleep).parts(of: c.wholeDay(day.day), calendar: c)
                if let gap = day.longestGap {
                    XCTAssertFalse(own.contains { $0 > gap.start && $0 < gap.end }, hint)
                    XCTAssertTrue(parts.contains { $0.start <= gap.start && $0.end >= gap.end }, hint)
                    XCTAssertLessThanOrEqual(gap.end, now, hint)
                }
                for (a, b) in zip(own, own.dropFirst()) where b <= now && parts.contains(where: { $0.start <= a && $0.end >= b }) {
                    XCTAssertGreaterThanOrEqual(day.longestGap?.duration ?? 0, b.timeIntervalSince(a), hint)
                }
            }
            for h in 0..<24 where total > 0 {
                XCTAssertEqual(r.hourWeights[h], (hours[(h + 23) % 24] + 4 * hours[h] + hours[(h + 1) % 24]) / 6 / total, accuracy: 1e-9, hint)
            }
            XCTAssertEqual(r.streak, HistoryStats.streak(good, goal: goal, now: now, calendar: c), hint)
            if let best = r.bestHour { XCTAssertEqual(r.hourWeights[best], r.hourWeights.max(), hint) }
            if let gap = r.typicalGapMin { XCTAssertTrue((1...1440).contains(gap), hint) }
            if let dry = r.driestStretch {
                var h = dry.startHour
                repeat {
                    let start = h * 60, end = start + 60, bed = sleep <= wake ? sleep + 1440 : sleep
                    XCTAssertTrue((start >= wake && end <= bed) || (start + 1440 >= wake && end + 1440 <= bed), "\(hint): \(dry), awake \(wake)-\(sleep)")
                    h = (h + 1) % 24
                } while h != dry.endHour
            }
            XCTAssertEqual(Rhythm.read(sips: (raw + noise(&rng, around: now)).shuffled(using: &rng), goalSips: goal, now: now, calendar: c,
                                       wakeMinute: wake, sleepMinute: sleep), r, hint)
        }
    }

    func testEqualityLooksAtTheStretchToo() {
        let a = Rhythm(hourWeights: [], days: [], streak: 0, driestStretch: (12, 15))
        XCTAssertEqual(a, Rhythm(hourWeights: [], days: [], streak: 0, driestStretch: (12, 15)))
        XCTAssertNotEqual(a, Rhythm(hourWeights: [], days: [], streak: 0, driestStretch: (12, 16)))
        XCTAssertNotEqual(a, Rhythm(hourWeights: [], days: [], streak: 0))
    }
}
