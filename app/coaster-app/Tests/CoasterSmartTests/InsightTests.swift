import CoasterKit
import XCTest
@testable import CoasterSmart

final class InsightTests: XCTestCase {
    let c = calendar()
    let british = Locale(identifier: "en_GB"), american = Locale(identifier: "en_US")
    lazy var noon = date(2026, 6, 10, 12, 0, c)

    func facts(_ sips: [SipRecord], goal: Int = 8) -> [Insight] {
        Insight.pick(from: Rhythm.read(sips: sips, goalSips: goal, now: noon, calendar: c))
    }
    func rhythm(counts: [Int], reached: Int = 0, streak: Int = 0) -> Rhythm {
        let start = c.startOfDay(for: noon)
        let days = counts.enumerated().map { i, n in
            DaySummary(day: c.date(byAdding: .day, value: i - counts.count + 1, to: start)!, sips: n, reachedGoal: i >= counts.count - 1 - reached && i < counts.count - 1)
        }
        return Rhythm(hourWeights: Array(repeating: 1.0 / 24, count: 24), days: days, streak: streak)
    }


    func testNothingIsSaidWhenDataIsThin() {
        XCTAssertEqual(facts([]), [])
        XCTAssertEqual(facts([sip(noon)]), [])
        XCTAssertEqual(facts(habit([8, 9, 10, 11, 12, 13, 14, 15, 16], days: 3, before: noon, c)), [], "three days")
        XCTAssertEqual(facts(sips(200, from: date(2026, 6, 10, 0, 1, c), every: 3)), [], "a single wild day")
        XCTAssertEqual(facts(habit([9], days: 15, before: noon, c), goal: 1), [], "a streak of single sips")
        XCTAssertFalse(facts(habit([8, 9, 10, 11, 12, 13, 14, 15, 16], days: 4, before: noon, c)).isEmpty)
    }

    func testTheMostUsefulComesFirst() {
        var all = habit([8, 9, 9.25, 9.5, 9.75, 10, 11, 18, 19, 20, 21], days: 20, before: noon, c)
        all += habit([8.5, 18.5, 19.5, 20.5], days: 20, before: noon, c).filter { $0.date < date(2026, 6, 3, 0, 0, c) }
        let found = facts(all)
        XCTAssertEqual(found.count, 3)
        XCTAssertEqual(found[0], .driestStretch(startHour: 12, endHour: 18))
        guard case let .weekChange(change) = found[1] else { return XCTFail("\(found)") }
        XCTAssertEqual(change, 11.0 / 15 - 1, accuracy: 1e-9)
        XCTAssertEqual(found[2], .streak(days: 20))
    }

    func testSmallChangesAreNotNews() {
        var r = rhythm(counts: Array(repeating: 10, count: 28))
        r.weekChange = 0.09
        XCTAssertEqual(Insight.pick(from: r), [])
        r.weekChange = -0.1
        XCTAssertEqual(Insight.pick(from: r), [.weekChange(-0.1)])
    }

    func testGoalDaysOnlyWithoutAStreakAndNeverAsAReproach() {
        XCTAssertEqual(Insight.pick(from: rhythm(counts: Array(repeating: 10, count: 28), reached: 2, streak: 2)), [.goalDays(reached: 2, of: 7)])
        XCTAssertEqual(Insight.pick(from: rhythm(counts: Array(repeating: 10, count: 28), reached: 5, streak: 5)), [.streak(days: 5)])
        XCTAssertEqual(Insight.pick(from: rhythm(counts: Array(repeating: 10, count: 28))), [], "no word about 0 of 7")
        var away = Array(repeating: 10, count: 28)
        away[22] = 0
        XCTAssertEqual(Insight.pick(from: rhythm(counts: away, reached: 2, streak: 2)), [], "a day away from the coaster says nothing")
    }

    func testYesterdaysGapHasToStandOut() {
        var r = rhythm(counts: Array(repeating: 10, count: 28))
        let start = date(2026, 6, 9, 12, 10, c)
        r.typicalGapMin = 60
        r.days[26].longestGap = DateInterval(start: start, duration: 200 * 60)
        XCTAssertEqual(Insight.pick(from: r), [.yesterdayGap(DateInterval(start: start, duration: 200 * 60)), .typicalGap(minutes: 60)])
        r.typicalGapMin = 90
        XCTAssertEqual(Insight.pick(from: r), [.typicalGap(minutes: 90)])
        r.typicalGapMin = 60
        r.driestStretch = (12, 15)
        XCTAssertEqual(Insight.pick(from: r).first, .driestStretch(startHour: 12, endHour: 15), "one dry stretch is enough")
        XCTAssertFalse(Insight.pick(from: r).contains { if case .yesterdayGap = $0 { true } else { false } })
    }

    func testAnEvenDayHasNoBestHour() {
        let found = facts(habit((8...21).map { Double($0) }, days: 10, before: noon, c), goal: 40)
        XCTAssertEqual(found, [.typicalGap(minutes: 60)])
    }


    func testSentences() {
        let gap = DateInterval(start: date(2026, 6, 9, 12, 10, c), end: date(2026, 6, 9, 15, 30, c).addingTimeInterval(20))
        let expected: [(Insight, british: String, american: String)] = [
            (.driestStretch(startHour: 14, endHour: 17), "You sip least between 14:00 and 17:00.", "You sip least between 2 PM and 5 PM."),
            (.driestStretch(startHour: 9, endHour: 12), "You sip least between 09:00 and 12:00.", "You sip least between 9 AM and noon."),
            (.driestStretch(startHour: 22, endHour: 0), "You sip least between 22:00 and 00:00.", "You sip least between 10 PM and midnight."),
            (.bestHour(10), "You sip most between 10:00 and 11:00.", "You sip most between 10 AM and 11 AM."),
            (.bestHour(23), "You sip most between 23:00 and 00:00.", "You sip most between 11 PM and midnight."),
            (.yesterdayGap(gap), "Yesterday the coaster noticed no sips for 3 hours 20 minutes, from 12:10 to 15:30.",
             "Yesterday the coaster noticed no sips for 3 hours 20 minutes, from 12:10 PM to 3:30 PM."),
        ]
        for (fact, gb, us) in expected {
            XCTAssertEqual(fact.sentence(locale: british, calendar: c), gb)
            XCTAssertEqual(fact.sentence(locale: american, calendar: c), us)
        }
        let same: [(Insight, String)] = [
            (.weekChange(0.2), "You took 20% more sips in the last 7 full days than in the 7 before."),
            (.weekChange(-0.156), "You took 16% fewer sips in the last 7 full days than in the 7 before."),
            (.weekChange(1.5), "You took 150% more sips in the last 7 full days than in the 7 before."),
            (.weekChange(0.001), "You took about as many sips in the last 7 full days as in the 7 before."),
            (.streak(days: 5), "You have reached your goal 5 days in a row."),
            (.goalDays(reached: 1, of: 7), "You reached your goal on 1 of the last 7 full days."),
            (.typicalGap(minutes: 47), "You usually go about 45 minutes between sips."),
            (.typicalGap(minutes: 1), "You usually go about 1 minute between sips."),
            (.typicalGap(minutes: 59), "You usually go about 1 hour between sips."),
            (.typicalGap(minutes: 125), "You usually go about 2 hours 5 minutes between sips."),
        ]
        for (fact, words) in same {
            XCTAssertEqual(fact.sentence(locale: british, calendar: c), words)
            XCTAssertEqual(fact.sentence(locale: american, calendar: c), words)
        }
    }

    func testTheClockFollowsThePersonAndTheWordsStayEnglish() {
        let fact = Insight.driestStretch(startHour: 14, endHour: 17)
        for id in ["de_DE", "fr_FR", "ja_JP"] {
            XCTAssertEqual(fact.sentence(locale: Locale(identifier: id), calendar: c), "You sip least between 14:00 and 17:00.", id)
        }
        XCTAssertEqual(fact.sentence(locale: Locale(identifier: "en_AU"), calendar: c), "You sip least between 2 pm and 5 pm.")
        for id in ["ko_KR", "ar_EG", "hi_IN"] {
            XCTAssertEqual(fact.sentence(locale: Locale(identifier: id), calendar: c), "You sip least between 2 PM and 5 PM.", id)
        }
        var components = Locale.Components(identifier: "en_GB")
        components.hourCycle = .oneToTwelve
        XCTAssertEqual(fact.sentence(locale: Locale(components: components), calendar: c), "You sip least between 2 pm and 5 pm.")
        components = Locale.Components(identifier: "en_US")
        components.hourCycle = .zeroToTwentyThree
        XCTAssertEqual(fact.sentence(locale: Locale(components: components), calendar: c), "You sip least between 14:00 and 17:00.")
    }

    func testTimesAreInTheTimeZoneOfTheCalendar() {
        let gap = Insight.yesterdayGap(DateInterval(start: date(2026, 6, 9, 12, 10, c), end: date(2026, 6, 9, 15, 30, c)))
        XCTAssertTrue(gap.sentence(locale: british, calendar: calendar("Asia/Kathmandu")).hasSuffix("from 15:55 to 19:15."))
    }

    func testAnyHistoryGivesAtMostThreeCleanSentences() {
        var rng = Seeded(11), said = 0
        for round in 0..<200 {
            let c = calendar(zones.randomElement(using: &rng)!)
            let now = Date(timeIntervalSince1970: .random(in: 1_767_225_600...1_798_761_600, using: &rng))
            let r = Rhythm.read(sips: randomHistory(&rng, until: now, days: .random(in: 0...40, using: &rng)), goalSips: .random(in: 1...30, using: &rng), now: now, calendar: c)
            let found = Insight.pick(from: r)
            XCTAssertLessThanOrEqual(found.count, 3)
            XCTAssertEqual(found, Insight.pick(from: r), "the same every time")
            said += found.count
            for fact in found {
                for locale in [british, american] {
                    let words = fact.sentence(locale: locale, calendar: c)
                    XCTAssertTrue(words.hasPrefix("You ") || words.hasPrefix("Yesterday "), words)
                    XCTAssertTrue(words.hasSuffix(".") && !words.contains("  ") && !words.contains("Optional") && !words.contains("-"), "round \(round): \(words)")
                    for number in ["1 days", "1 hours", "1 minutes"] { XCTAssertNil(words.range(of: "\\b\(number)\\b", options: .regularExpression), words) }
                }
            }
        }
        XCTAssertGreaterThan(said, 200)
    }
}
