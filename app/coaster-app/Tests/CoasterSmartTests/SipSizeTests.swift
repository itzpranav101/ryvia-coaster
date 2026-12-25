import CoasterKit
import XCTest
@testable import CoasterSmart

final class SipSizeTests: XCTestCase {
    let c = calendar()
    lazy var now = date(2026, 6, 10, 18, 0, c)

    func bottles(_ counts: [Int], minutesPerSip: Double = 20) -> (refills: [Date], sips: [SipRecord]) {
        var at = now.addingTimeInterval(-Double(counts.reduce(0, +) + 1) * minutesPerSip * 60)
        var refills = [at], sips: [SipRecord] = []
        for n in counts {
            for _ in 0..<n { at += minutesPerSip * 60; sips.append(sip(at)) }
            refills.append(at)
        }
        return (refills, sips)
    }
    func estimate(_ data: (refills: [Date], sips: [SipRecord]), capacity: Double = 600) -> SipEstimate {
        SipSize.estimate(capacityMl: capacity, refills: data.refills, sips: data.sips, now: now)
    }

    func testAssumedUntilABottleIsEmptied() {
        let assumed = SipEstimate(mlPerSip: 50, confidence: .assumed, refillsUsed: 0)
        XCTAssertEqual(estimate(([], [])), assumed)
        XCTAssertEqual(estimate(([], sips(20, from: now.addingTimeInterval(-90_000), every: 30))), assumed)
        XCTAssertEqual(estimate(([now.addingTimeInterval(-3600)], sips(20, from: now.addingTimeInterval(-90_000), every: 30))), assumed, "one tap has no beginning")
        XCTAssertEqual(estimate(([], []), capacity: 20).mlPerSip, 20, "never more than the bottle holds")
    }

    func testLearnsStepByStep() {
        let one = estimate(bottles([30]))
        XCTAssertEqual(one, SipEstimate(mlPerSip: 35, confidence: .learning, refillsUsed: 1))
        let first = bottles([30])
        XCTAssertEqual(estimate((first.refills, [sip(first.refills[0])] + first.sips)), one, "the sip that emptied the bottle before is not from this one")
        let three = estimate(bottles([30, 30, 30]))
        XCTAssertEqual(three.mlPerSip, 27.5, accuracy: 1e-9)
        XCTAssertEqual(three.confidence, .learning)
        XCTAssertEqual(estimate(bottles([30, 28, 32, 30])), SipEstimate(mlPerSip: 20, confidence: .learned, refillsUsed: 4))
    }

    func testAForgottenTapAndAHalfFullBottleDontPullItAlong() {
        let e = estimate(bottles([30, 60, 29, 31, 14, 30, 30]))
        XCTAssertEqual(e.mlPerSip, 20, accuracy: 1e-9)
        XCTAssertEqual(e.confidence, .learned)
    }

    func testBottlesThatDontAgreeStayLearning() {
        let e = estimate(bottles([10, 60, 25, 100, 12, 45]))
        XCTAssertEqual(e.confidence, .learning)
        XCTAssertEqual(e.refillsUsed, 6)
    }

    func testDoubleTapsAndImpossibleBottlesAreLeftOut() {
        var data = bottles([30, 30, 30, 30])
        data.refills += data.refills.map { $0.addingTimeInterval(4) }
        XCTAssertEqual(estimate(data), SipEstimate(mlPerSip: 20, confidence: .learned, refillsUsed: 4))
        XCTAssertEqual(estimate(bottles([1, 2, 3])).confidence, .assumed, "200 ml or more in one lift")
        XCTAssertEqual(estimate(bottles([150], minutesPerSip: 5)).confidence, .assumed, "4 ml")
        XCTAssertEqual(estimate(bottles([30], minutesPerSip: 120)).confidence, .assumed, "no bottle lasts two and a half days")
    }

    func testOnlyRecentTapsAndCountingSips() {
        var data = bottles([30, 30, 30, 30])
        let clean = estimate(data)
        data.sips += data.sips.map { SipRecord(t: $0.t + 60, liftMs: 9000, undone: true) } + [SipRecord(t: 77, liftMs: 3000)]
        XCTAssertEqual(estimate(data), clean)
        data.refills += [now.addingTimeInterval(9000), Date(timeIntervalSince1970: 0)]
        XCTAssertEqual(estimate(data), clean)
        XCTAssertEqual(SipSize.estimate(capacityMl: 600, refills: data.refills, sips: data.sips, now: now.addingTimeInterval(70 * 86_400)).confidence, .assumed)
    }

    func testNonsenseCapacity() {
        for capacity: Double in [0, -500, .nan, .infinity, -Double.infinity] {
            XCTAssertEqual(estimate(bottles([30, 30, 30, 30]), capacity: capacity), SipEstimate(mlPerSip: 50, confidence: .assumed, refillsUsed: 0))
        }
    }

    func testProperties() {
        var rng = Seeded(9)
        for _ in 0..<500 {
            let size = Double.random(in: 10...80, using: &rng), capacity = Double.random(in: 300...1500, using: &rng)
            let counts = (0..<Int.random(in: 4...20, using: &rng)).map { _ in max(1, Int((capacity / size * .random(in: 0.85...1.15, using: &rng)).rounded())) }
            let data = bottles(counts, minutesPerSip: 8)
            let e = estimate(data, capacity: capacity)
            XCTAssertEqual(e.confidence, .learned)
            XCTAssertEqual(e.mlPerSip, size, accuracy: size * 0.3)
            let raw = SipSize.estimate(capacityMl: .random(in: 1...5000, using: &rng), refills: data.refills.shuffled(using: &rng).dropLast(3),
                                       sips: data.sips.shuffled(using: &rng), now: now)
            XCTAssertTrue((1...150).contains(raw.mlPerSip), "\(raw)")
            XCTAssertEqual(raw.confidence == .assumed, raw.refillsUsed == 0)
        }
    }
}
