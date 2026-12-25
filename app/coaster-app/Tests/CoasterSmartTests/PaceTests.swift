import CoasterKit
import XCTest
@testable import CoasterSmart

final class PaceTests: XCTestCase {
    let c = calendar()
    func at(_ hour: Int, _ minute: Int = 0) -> Date { date(2026, 6, 10, hour, minute, c) }
    func plan(_ sips: [SipRecord], goal: Int = 16, wake: Int = 7 * 60, sleep: Int = 23 * 60, now: Date, previous: Int? = nil) -> PacePlan {
        Pace.plan(sips: sips, goalSips: goal, wakeMinute: wake, sleepMinute: sleep, now: now, calendar: c, previousInterval: previous)
    }


    func testBeforeGettingUpNothingIsDue() {
        let p = plan([], now: at(5))
        XCTAssertEqual(p.state, .notStarted)
        XCTAssertEqual(p.expectedByNow, 0)
        XCTAssertEqual(p.sipsLeft, 16)
        XCTAssertEqual(p.suggestedIntervalMin, 55)
        XCTAssertEqual(p.finishTime, at(7).addingTimeInterval(15 * 55 * 60))
    }

    func testTheCurveIsGentleAndSymmetrical() {
        XCTAssertEqual(plan([], now: at(14, 30)).expectedByNow, 8, accuracy: 0.0001)
        XCTAssertEqual(plan([], now: at(22)).expectedByNow, 16, accuracy: 0.0001)
        XCTAssertEqual(plan([], now: at(22, 59)).expectedByNow, 16, accuracy: 0.0001)
        XCTAssertLessThan(plan([], now: at(8)).expectedByNow, 16.0 / 15)
        for i in 0..<1000 {
            let x = Double(i) / 1000
            let slope = (Pace.curve(x + 0.001) - Pace.curve(x)) / 0.001
            XCTAssertTrue((0.399...1.301).contains(slope), "\(slope) at \(x)")
            XCTAssertEqual(Pace.curve(x) + Pace.curve(1 - x), 1, accuracy: 1e-12)
        }
        XCTAssertEqual(Pace.curve(-3), 0)
        XCTAssertEqual(Pace.curve(7), 1)
    }

    func testStatesAroundTheExpectedCount() {
        func state(_ done: Int) -> PacePlan.State { plan(sips(done, from: at(7, 10), every: 20), now: at(14, 30)).state }
        XCTAssertEqual(state(10), .ahead)
        XCTAssertEqual(state(9), .onPace)
        XCTAssertEqual(state(8), .onPace)
        XCTAssertEqual(state(7), .onPace, "one sip late is not late")
        XCTAssertEqual(state(6), .behind)
        XCTAssertEqual(state(16), .done)
        XCTAssertEqual(state(20), .done)
    }

    func testDoneKeepsTheMomentItHappenedAndStopsAsking() {
        let p = plan(sips(18, from: at(8), every: 30), now: at(20))
        XCTAssertEqual(p.state, .done)
        XCTAssertEqual(p.done, 18)
        XCTAssertEqual(p.sipsLeft, 0)
        XCTAssertEqual(p.finishTime, at(15, 30), "the 16th sip")
        XCTAssertEqual(p.suggestedIntervalMin, 120)
    }

    func testAfterBedtime() {
        let p = plan(sips(9, from: at(8), every: 60), now: at(23), previous: 20)
        XCTAssertEqual(p.state, .dayOver)
        XCTAssertNil(p.finishTime)
        XCTAssertEqual(p.sipsLeft, 7)
        XCTAssertEqual(p.expectedByNow, 16)
        XCTAssertEqual(p.suggestedIntervalMin, 55, "ready for tomorrow")
        XCTAssertEqual(plan(sips(16, from: at(8), every: 30), now: at(23, 30)).state, .done)
    }


    func testLateStarterIsAskedToCatchUpCalmly() {
        let p = plan([], now: at(15))
        XCTAssertEqual(p.state, .behind)
        XCTAssertEqual(p.suggestedIntervalMin, 30)
        XCTAssertEqual(p.finishTime, at(22, 30))
    }

    func testTooLateIsSaidAndNotPushed() {
        for now in [at(17), at(20), at(22, 55)] {
            let p = plan([], now: now, previous: 30)
            XCTAssertEqual(p.state, .outOfReach)
            XCTAssertNil(p.finishTime)
            XCTAssertEqual(p.suggestedIntervalMin, 30)
        }
        XCTAssertEqual(plan(sips(5, from: at(17), every: 5), now: at(17, 25)).state, .behind)
    }

    func testTheLastMinutes() {
        let fifteen = sips(15, from: at(7, 30), every: 55)
        let one = plan(fifteen, now: at(22, 58))
        XCTAssertEqual(one.state, .onPace, "a single sip still fits")
        XCTAssertNotNil(one.finishTime)
        XCTAssertLessThan(one.finishTime!, at(23))
        XCTAssertEqual(plan(Array(fifteen.dropLast()), now: at(22, 58)).state, .outOfReach, "two don't")
    }


    func testOnlyTodaysCountingSipsCount() {
        let good = sips(4, from: at(8), every: 60)
        let others = [sip(at(9), lift: 9000, undone: true),
                      SipRecord(t: 40_000, liftMs: 3000),
                      sip(date(2022, 6, 10, 9, 0, c)),
                      sip(at(0).addingTimeInterval(-1)), sip(date(2026, 6, 11, 0, 0, c))]
        let p = plan(others + good, now: at(14))
        XCTAssertEqual(p.done, 4)
        XCTAssertEqual(p, plan(good, now: at(14)))
    }

    func testACoasterClockAFewSecondsAheadIsHarmless() {
        let now = at(14, 30)
        let p = plan(sips(7, from: at(8), every: 50) + [sip(now.addingTimeInterval(20))], now: now)
        XCTAssertEqual(p.done, 8)
        XCTAssertEqual(p.state, .onPace)
        XCTAssertGreaterThanOrEqual(p.finishTime!, now)
        XCTAssertEqual(plan([sip(now.addingTimeInterval(20))], goal: 1, now: now).finishTime, now, "not in the future")
    }

    func testNonsenseGoalsAndHours() {
        XCTAssertEqual(plan([], goal: 0, now: at(12)).goal, 1)
        XCTAssertEqual(plan([], goal: -5, now: at(12)).sipsLeft, 1)
        let huge = plan([], goal: .max, now: at(12))
        XCTAssertEqual(huge.suggestedIntervalMin, 15)
        XCTAssertEqual(huge.sipsLeft, .max)
        XCTAssertEqual(plan([], wake: 7 * 60 - 1440, sleep: 23 * 60 + 2880, now: at(12)), plan([], now: at(12)))
        XCTAssertEqual(plan([], wake: 420, sleep: 1440, now: at(12)), plan([], wake: 420, sleep: 0, now: at(12)))
        XCTAssertEqual(plan([], wake: 480, sleep: 490, now: at(8, 1)).suggestedIntervalMin, 15)
        let always = plan([], wake: 420, sleep: 420, now: at(5))
        XCTAssertGreaterThan(always.expectedByNow, 1)
        XCTAssertEqual(always.state, .behind)
    }

    func testTwoHundredSipsADay() {
        let morning = plan([], goal: 200, now: at(7))
        XCTAssertEqual(morning.state, .notStarted)
        XCTAssertEqual(morning.suggestedIntervalMin, 15, "the shortest there is")
        XCTAssertNotNil(morning.finishTime)
        XCTAssertLessThan(morning.finishTime!, at(23))
        XCTAssertEqual(plan(sips(100, from: at(7), every: 4.4), goal: 200, now: at(14, 30)).state, .onPace)
        XCTAssertEqual(plan(sips(200, from: at(7), every: 4), goal: 200, now: at(21)).state, .done)
        XCTAssertEqual(plan(sips(20, from: at(7), every: 4), goal: 200, now: at(20)).state, .outOfReach)
    }


    func testStayingUpPastMidnight() {
        let wake = 10 * 60, sleep = 2 * 60
        let evening = plan(sips(15, from: at(10), every: 50), wake: wake, sleep: sleep, now: at(23))
        XCTAssertEqual(evening.state, .onPace)
        XCTAssertLessThan(evening.finishTime!, date(2026, 6, 11, 0, 0, c))
        let night = plan([], wake: wake, sleep: sleep, now: at(0, 30))
        XCTAssertEqual(night.state, .notStarted)
        XCTAssertEqual(night.expectedByNow, 0)
        XCTAssertEqual(plan([], wake: wake, sleep: sleep, now: at(10)).state, .notStarted)
        let head = plan(sips(2, from: at(0, 10), every: 30), wake: wake, sleep: sleep, now: at(1, 30))
        XCTAssertEqual(head.done, 2)
        XCTAssertEqual(head.state, .ahead)
        XCTAssertGreaterThan(head.finishTime!, at(20))
    }

    func testNightShift() {
        let wake = 20 * 60, sleep = 10 * 60
        let start = plan([], wake: wake, sleep: sleep, now: at(0))
        XCTAssertEqual(start.state, .notStarted)
        XCTAssertEqual(start.suggestedIntervalMin, 45)
        let morning = plan(sips(12, from: at(0, 30), every: 45), wake: wake, sleep: sleep, now: at(9, 50))
        XCTAssertEqual(morning.state, .onPace)
        XCTAssertGreaterThan(morning.finishTime!, at(20), "the rest comes after sleeping")
        XCTAssertLessThan(morning.finishTime!, date(2026, 6, 11, 0, 0, c))
        let asleep = plan(sips(12, from: at(0, 30), every: 45), wake: wake, sleep: sleep, now: at(15))
        XCTAssertEqual(asleep.state, .onPace)
        let last = plan(sips(15, from: at(0, 30), every: 30), wake: wake, sleep: sleep, now: at(15))
        XCTAssertEqual(last.finishTime, at(20))
        XCTAssertEqual(asleep.expectedByNow, plan([], wake: wake, sleep: sleep, now: at(10)).expectedByNow, accuracy: 1e-9)
    }


    func testDaysOnWhichTheClocksChange() {
        for (month, day, hours) in [(3, 29, 23.0), (10, 25, 25.0), (6, 10, 24.0)] {
            let whole = c.wholeDay(date(2026, month, day, 12, 0, c))
            XCTAssertEqual(whole.duration, hours * 3600)
            let awake = WakingHours(wake: 7 * 60, sleep: 23 * 60).parts(of: whole, calendar: c)
            XCTAssertEqual(awake, [DateInterval(start: date(2026, month, day, 7, 0, c), end: date(2026, month, day, 23, 0, c))], "\(month)")
            let night = WakingHours(wake: 20 * 60, sleep: 10 * 60).parts(of: whole, calendar: c)
            XCTAssertEqual(night.map(\.duration), [(hours - 14) * 3600, 4 * 3600.0])
        }
        let jump = WakingHours(wake: 150, sleep: 23 * 60).parts(of: c.wholeDay(date(2026, 3, 29, 12, 0, c)), calendar: c)
        XCTAssertEqual(jump.count, 1)
        XCTAssertEqual(c.component(.hour, from: jump[0].start), 3)
    }

    func testDaysWithoutAMidnight() {
        let cairo = calendar("Africa/Cairo")
        let noon = date(2026, 4, 24, 12, 0, cairo)
        let whole = cairo.wholeDay(noon)
        XCTAssertEqual(cairo.component(.hour, from: whole.start), 1)
        XCTAssertEqual(WakingHours(wake: 7 * 60, sleep: 23 * 60).parts(of: whole, calendar: cairo),
                       [DateInterval(start: date(2026, 4, 24, 7, 0, cairo), end: date(2026, 4, 24, 23, 0, cairo))])
        let p = Pace.plan(sips: [sip(date(2026, 4, 23, 23, 30, cairo)), sip(date(2026, 4, 24, 8, 0, cairo))], goalSips: 16,
                          wakeMinute: 420, sleepMinute: 1380, now: noon, calendar: cairo)
        XCTAssertEqual(p.done, 1)
    }

    func testTravel() {
        let evening = sips(5, from: at(20), every: 10)
        let tokyo = calendar("Asia/Tokyo"), la = calendar("America/Los_Angeles")
        for (zone, done) in [(tokyo, 5), (la, 5)] {
            let p = Pace.plan(sips: evening, goalSips: 16, wakeMinute: 420, sleepMinute: 1380, now: at(21), calendar: zone)
            XCTAssertEqual(p.done, done)
            XCTAssertEqual(p.done, HistoryStats.countToday(evening, now: at(21), calendar: zone))
        }
        let morning = sips(3, from: at(8), every: 10)
        XCTAssertEqual(Pace.plan(sips: morning, goalSips: 16, wakeMinute: 420, sleepMinute: 1380, now: at(21), calendar: tokyo).done, 0)
    }


    func testIntervalDoesNotFlipBetweenTwoSteps() {
        let done = sips(11, from: at(7, 30), every: 50)
        XCTAssertEqual(plan(done, now: at(16, 59)).suggestedIntervalMin, 60)
        XCTAssertEqual(plan(done, now: at(17, 1)).suggestedIntervalMin, 55)
        XCTAssertEqual(plan(done, now: at(17, 1), previous: 60).suggestedIntervalMin, 60)
        XCTAssertEqual(plan(done, now: at(16, 59), previous: 55).suggestedIntervalMin, 55)
        XCTAssertEqual(plan(done, now: at(17, 20), previous: 60).suggestedIntervalMin, 55, "but it does follow")
        XCTAssertEqual(plan([], goal: 40, now: at(7), previous: 25).suggestedIntervalMin, 20)
        for odd in [0, -5, 57, 5, 125, .max, .min] {
            XCTAssertEqual(plan(done, now: at(17, 1), previous: odd).suggestedIntervalMin, 55)
        }
    }

    func testWithoutASipTheIntervalOnlyEverShortens() {
        var rng = Seeded(1)
        for _ in 0..<150 {
            let goal = Int.random(in: 1...40, using: &rng)
            let taken = sips(Int.random(in: 0..<goal, using: &rng), from: at(7), every: 10)
            var previous: Int?, now = max(taken.last?.date ?? at(6), at(6)), steps = 0
            while now < at(23) {
                let p = plan(taken, goal: goal, now: now, previous: previous)
                if let old = previous {
                    XCTAssertLessThanOrEqual(p.suggestedIntervalMin, old, "goal \(goal), \(taken.count) sips, \(now)")
                    if old != p.suggestedIntervalMin { steps += 1 }
                }
                previous = p.suggestedIntervalMin
                now += Double.random(in: 1...400, using: &rng)
            }
            XCTAssertLessThanOrEqual(steps, 21)
        }
    }


    func testPromisesHoldOnAnyDay() {
        var rng = Seeded(2)
        for round in 0..<3000 {
            let c = calendar(zones.randomElement(using: &rng)!)
            let now = Date(timeIntervalSince1970: .random(in: 1_767_225_600...1_798_761_600, using: &rng))
            let today = c.wholeDay(now)
            let goal = Int.random(in: 1...[3, 16, 40, 200].randomElement(using: &rng)!, using: &rng)
            let wake = Int.random(in: 0..<1440, using: &rng), sleep = Int.random(in: 0..<1440, using: &rng)
            let taken = (0..<Int.random(in: 0...(goal + 5), using: &rng)).map { _ in
                sip(now.addingTimeInterval(-.random(in: 0...100_000, using: &rng)), lift: .random(in: 300...60_000, using: &rng))
            }
            let previous = Bool.random(using: &rng) ? Int.random(in: 3...24, using: &rng) * 5 : nil
            func plan(_ now: Date, _ sips: [SipRecord]) -> PacePlan {
                Pace.plan(sips: sips, goalSips: goal, wakeMinute: wake, sleepMinute: sleep, now: now, calendar: c, previousInterval: previous)
            }
            let p = plan(now, taken)
            let hint = "round \(round): \(p), \(wake)-\(sleep), \(now) in \(c.timeZone.identifier)"

            XCTAssertEqual(p.done, taken.count { c.isDate($0.date, inSameDayAs: now) }, hint)
            XCTAssertEqual(p.sipsLeft, max(goal - p.done, 0), hint)
            XCTAssertTrue(Pace.intervals.contains(p.suggestedIntervalMin) && p.suggestedIntervalMin % 5 == 0, hint)
            XCTAssertTrue((0...Double(goal)).contains(p.expectedByNow), hint)
            XCTAssertEqual(p.state == .done, p.done >= goal, hint)
            XCTAssertEqual(p.finishTime == nil, p.state == .outOfReach || p.state == .dayOver, hint)
            if let finish = p.finishTime {
                XCTAssertTrue(finish >= today.start && finish < today.end, hint)
                if p.state == .done { XCTAssertLessThanOrEqual(finish, now, hint) } else { XCTAssertGreaterThanOrEqual(finish, now, hint) }
            }
            if p.done == 0, p.expectedByNow == 0 { XCTAssertEqual(p.state, .notStarted, hint) }

            let later = min(now.addingTimeInterval(.random(in: 0...20_000, using: &rng)), today.end.addingTimeInterval(-1))
            XCTAssertGreaterThanOrEqual(plan(later, taken).expectedByNow, p.expectedByNow - 1e-9, hint)
            XCTAssertEqual(plan(now, (taken + noise(&rng, around: now)).shuffled(using: &rng)), p, hint)
        }
    }

    func testFollowingThePlanReachesTheGoalInTime() {
        var rng = Seeded(3), followed = 0
        for round in 0..<1500 {
            let c = calendar(zones.randomElement(using: &rng)!)
            let day = c.wholeDay(Date(timeIntervalSince1970: .random(in: 1_767_225_600...1_798_761_600, using: &rng)))
            let goal = Int.random(in: 1...40, using: &rng)
            let wake = Int.random(in: 300...660, using: &rng), sleep = (wake + .random(in: 840...1080, using: &rng)) % 1440
            var now = day.start.addingTimeInterval(.random(in: 0..<80_000, using: &rng))
            var taken: [SipRecord] = [], previous: Int?
            func plan() -> PacePlan {
                Pace.plan(sips: taken, goalSips: goal, wakeMinute: wake, sleepMinute: sleep, now: now, calendar: c, previousInterval: previous)
            }
            var p = plan()
            guard let promised = p.finishTime else { continue }
            followed += 1
            let up = WakingHours(wake: wake, sleep: sleep).parts(of: day, calendar: c).last!
            now = max(now, up.start)
            while p.state != .done, taken.count < goal {
                taken.append(sip(now))
                p = plan()
                previous = p.suggestedIntervalMin
                if p.state != .done { now += Double(p.suggestedIntervalMin * 60) }
                XCTAssertNotEqual(p.state, .outOfReach, "round \(round): goal \(goal) at \(now), \(wake)-\(sleep)")
                XCTAssertNotEqual(p.state, .dayOver, "round \(round): goal \(goal) at \(now), \(wake)-\(sleep)")
                if p.state == .outOfReach || p.state == .dayOver { break }
            }
            XCTAssertEqual(p.state, .done)
            XCTAssertLessThanOrEqual(now, up.end, "round \(round): done too late")
            XCTAssertLessThanOrEqual(promised, up.end)
        }
        XCTAssertGreaterThan(followed, 700, "enough days were really tried")
    }

    func testKeepingToTheSuggestionIsOnPaceAllDay() {
        for goal in 3...45 {
            for firstAfter in [0.0, 30, 55] {
                var taken: [SipRecord] = [], previous: Int?
                var due = at(7).addingTimeInterval(firstAfter * 60), now = at(7)
                while now < at(23), taken.count < goal {
                    if now >= due { taken.append(sip(now)) }
                    let p = plan(taken, goal: goal, now: now, previous: previous)
                    previous = p.suggestedIntervalMin
                    if let last = taken.last { due = last.date.addingTimeInterval(Double(p.suggestedIntervalMin) * 60) }
                    XCTAssertNotEqual(p.state, .behind, "goal \(goal), \(taken.count) sips by \(now), \(p.expectedByNow) due")
                    XCTAssertNotEqual(p.state, .outOfReach)
                    now += 60
                }
                XCTAssertEqual(taken.count, goal, "first sip after \(firstAfter) minutes")
            }
        }
    }

    func testAWholeDayIsNeverOutOfReach() {
        for goal in 1...200 {
            for (wake, sleep) in [(420, 1380), (600, 120), (1200, 600), (480, 490), (0, 0)] {
                let p = plan([], goal: goal, wake: wake, sleep: sleep, now: at(0))
                XCTAssertEqual(p.state, .notStarted, "goal \(goal), \(wake)-\(sleep)")
            }
        }
    }
}
