import CoasterKit
import XCTest
@testable import CoasterSmart

final class DayMergeTests: XCTestCase {
    let c = calendar()
    let desk = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, kitchen = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    let bedroom = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
    lazy var noon = date(2026, 6, 10, 12, 0, c)
    func at(_ hour: Int, _ minute: Int = 0) -> Date { date(2026, 6, 10, hour, minute, c) }

    func testTwoCoastersBecomeOneDay() {
        let m = DayMerge([.init(coaster: desk, sips: [sip(at(9)), sip(at(11)), sip(at(9).addingTimeInterval(-86_400))]),
                          .init(coaster: kitchen, sips: [sip(at(8)), sip(at(10), undone: true), SipRecord(t: 900, liftMs: 4000)]),
                          .init(coaster: bedroom, sips: [])], on: noon, calendar: c)
        XCTAssertEqual(m.day, at(0))
        XCTAssertEqual(m.total, 3)
        XCTAssertEqual(m.sips.map(\.date), [at(8), at(9), at(11)])
        XCTAssertEqual(m.sips.map(\.coaster), [kitchen, desk, desk])
        XCTAssertEqual(m.shares.map(\.coaster), [desk, kitchen, bedroom])
        XCTAssertEqual(m.shares.map(\.sips), [2, 1, 0])
        XCTAssertEqual(m.shares[0].fraction, 2.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(m.sipsElsewhere(than: desk), 1)
        XCTAssertEqual(m.sipsElsewhere(than: bedroom), 3)
        XCTAssertEqual(m.sipsElsewhere(than: UUID()), 3)
    }

    func testAnEmptyDay() {
        let none = DayMerge([], on: noon, calendar: c)
        XCTAssertEqual(none.total, 0)
        XCTAssertEqual(none.shares, [])
        let quiet = DayMerge([.init(coaster: desk, sips: [])], on: noon, calendar: c)
        XCTAssertEqual(quiet.shares, [.init(coaster: desk, sips: 0, fraction: 0)], "not a division by zero")
    }

    func testTheSameCoasterTwiceCountsOnce() {
        let day = sips(5, from: at(8), every: 30)
        let m = DayMerge([.init(coaster: desk, sips: day), .init(coaster: desk, sips: Array(day.dropFirst(2)) + sips(1, from: at(11), every: 1))], on: noon, calendar: c)
        XCTAssertEqual(m.total, 6)
        XCTAssertEqual(m.shares, [.init(coaster: desk, sips: 6, fraction: 1)])
    }

    func testACoasterAddedAgainUnderANewIdCountsOnce() {
        let day = sips(5, from: at(8), every: 30)
        let m = DayMerge([.init(coaster: kitchen, sips: day), .init(coaster: desk, sips: day)], on: noon, calendar: c)
        XCTAssertEqual(m.total, 5)
        XCTAssertEqual(m.shares.map(\.sips), [5, 0], "the one listed first keeps them")
    }

    func testTakenBackAnywhereIsTakenBack() {
        let day = sips(3, from: at(8), every: 30)
        var copy = day
        copy[1].undone = true
        for sources in [[day, copy], [copy, day]] {
            let m = DayMerge(sources.map { .init(coaster: desk, sips: $0) }, on: noon, calendar: c)
            XCTAssertEqual(m.sips.map(\.record), [day[0], day[2]])
        }
    }

    func testTwoSipsInTheSameSecondAreTwoSipsInAFixedOrder() {
        let a = sip(at(9), lift: 3000), b = sip(at(9), lift: 2000)
        let one = DayMerge([.init(coaster: desk, sips: [a]), .init(coaster: kitchen, sips: [b])], on: noon, calendar: c)
        let other = DayMerge([.init(coaster: kitchen, sips: [b]), .init(coaster: desk, sips: [a])], on: noon, calendar: c)
        XCTAssertEqual(one.total, 2)
        XCTAssertEqual(one.sips, other.sips)
        XCTAssertEqual(one.sips.map(\.coaster), [desk, kitchen])
    }

    func testPropertiesOnAnyMixOfCoasters() {
        var rng = Seeded(5)
        let ids = [desk, kitchen, bedroom]
        for round in 0..<150 {
            let c = calendar(zones.randomElement(using: &rng)!)
            let now = Date(timeIntervalSince1970: .random(in: 1_767_225_600...1_798_761_600, using: &rng))
            let whole = randomHistory(&rng, until: now, days: 4)
            var hands: [[SipRecord]] = [[], [], []]
            for s in whole {
                let i = Int.random(in: 0..<3, using: &rng)
                hands[i].append(s)
                if Int.random(in: 0..<5, using: &rng) == 0 { hands[(i + 1) % 3].append(s) }
            }
            let sources = zip(ids, hands).map { DayMerge.Source(coaster: $0, sips: $1) }
            let m = DayMerge(sources, on: now, calendar: c)
            let good = Set(whole.filter { !$0.undone && $0.t > 1_700_000_000 && c.isDate($0.date, inSameDayAs: now) }.map(\.id))
            XCTAssertEqual(Set(m.sips.map(\.id)), good, "round \(round)")
            XCTAssertEqual(m.total, good.count, "each once")
            XCTAssertEqual(m.shares.map(\.sips).reduce(0, +), m.total)
            XCTAssertEqual(m.shares.map(\.fraction).reduce(0, +), m.total == 0 ? 0 : 1, accuracy: 1e-9)
            XCTAssertTrue(zip(m.sips, m.sips.dropFirst()).allSatisfy { $0.record.t <= $1.record.t })
            for share in m.shares { XCTAssertEqual(m.sipsElsewhere(than: share.coaster) + share.sips, m.total) }
            XCTAssertEqual(DayMerge(sources.shuffled(using: &rng), on: now, calendar: c).records.map(\.id).sorted(), m.records.map(\.id).sorted())

            let history = DayMerge.history(sources)
            XCTAssertEqual(HistoryStats.countToday(history, now: now, calendar: c), m.total)
            XCTAssertEqual(Pace.plan(sips: m.records, goalSips: 16, wakeMinute: 420, sleepMinute: 1380, now: now, calendar: c).done, m.total)
            XCTAssertEqual(Rhythm.read(sips: history, goalSips: 16, now: now, calendar: c).days.last?.sips, m.total)
        }
    }
}
