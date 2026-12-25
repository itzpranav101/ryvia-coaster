import CoasterKit
import XCTest
@testable import CoasterSmart

final class SmokeTests: XCTestCase {
    func testExtremeInputNeverTraps() {
        let c = calendar()
        let records = [SipRecord(t: 0, liftMs: 0), SipRecord(t: .max, liftMs: .max), SipRecord(t: .max, liftMs: .max),
                       SipRecord(t: 1_700_000_000, liftMs: 1), SipRecord(t: 1_700_000_001, liftMs: 1), SipRecord(t: 1_797_940_800, liftMs: 1)]
        let moments = [Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1_700_000_001), Date(timeIntervalSince1970: 1_797_940_800),
                       Date(timeIntervalSince1970: Double(UInt32.max)), Date(timeIntervalSince1970: Double(UInt32.max) + 90_000)]
        for now in moments {
            for goal in [Int.min, -1, 0, 1, 16, .max] {
                for (wake, sleep) in [(420, 1380), (0, 0), (0, 1440), (1439, 1438), (.min, .max), (.max, .min)] {
                    let p = Pace.plan(sips: records, goalSips: goal, wakeMinute: wake, sleepMinute: sleep, now: now, calendar: c, previousInterval: .max)
                    XCTAssertTrue(Pace.intervals.contains(p.suggestedIntervalMin))
                    XCTAssertTrue(p.expectedByNow.isFinite)
                    let r = Rhythm.read(sips: records, goalSips: goal, now: now, calendar: c, wakeMinute: wake, sleepMinute: sleep)
                    XCTAssertEqual(r.days.count, 28)
                    XCTAssertEqual(Insight.pick(from: r), [])
                }
            }
            XCTAssertLessThanOrEqual(DayMerge([.init(coaster: UUID(), sips: records)], on: now, calendar: c).total, 1)
            XCTAssertEqual(SipSize.estimate(capacityMl: 500, refills: moments, sips: records, now: now).confidence, .assumed)
        }
        XCTAssertEqual(Insight.pick(from: Rhythm(hourWeights: [], days: [], streak: 9, driestStretch: (1, 2), bestHour: 30)), [])
        XCTAssertFalse(Insight.bestHour(-3).sentence(locale: Locale(identifier: ""), calendar: c).isEmpty)
        for odd in [Double.infinity, .nan] { XCTAssertFalse(Insight.weekChange(odd).sentence(locale: Locale(identifier: "en_US"), calendar: c).isEmpty) }
    }

    func testSpeed() {
        let c = calendar(), now = date(2026, 6, 10, 22, 0, c)
        let all = (0..<28).flatMap { sips(60, from: date(2026, 6, 10, 7, 0, c).addingTimeInterval(-Double($0) * 86_400), every: 15) }.sorted { $0.t < $1.t }
        XCTAssertEqual(all.count, 28 * 60)
        func best(_ work: () -> Void) -> Double {
            (0..<20).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                work()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            }.min()!
        }
        let rhythm = best { XCTAssertEqual(Rhythm.read(sips: all, goalSips: 60, now: now, calendar: c).streak, 28) }
        let pace = best { XCTAssertEqual(Pace.plan(sips: all, goalSips: 60, wakeMinute: 420, sleepMinute: 1380, now: now, calendar: c).done, 60) }
        let merge = best { XCTAssertEqual(DayMerge.history([.init(coaster: UUID(), sips: all), .init(coaster: UUID(), sips: all)]).count, 1680) }
        print(String(format: "Rhythm %.2f ms, Pace %.2f ms, DayMerge.history of two %.2f ms", rhythm, pace, merge))
        #if DEBUG
        let limit = 100.0
        #else
        let limit = 10.0
        #endif
        XCTAssertLessThan(rhythm + pace + merge, limit)
    }
}
