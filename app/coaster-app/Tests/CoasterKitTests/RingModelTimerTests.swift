import XCTest
@testable import CoasterKit

final class RingModelTimerTests: XCTestCase {
    var status = CoasterStatus(), settings = CoasterSettings()

    override func setUp() { status.lux = 300; status.drinksToday = 8; status.goal = 16; settings.hue = 140; settings.goalSips = 16 }
    func frame(_ timer: CoasterTimer?, left: TimeInterval? = nil, time: TimeInterval = 0, celebrating: Bool = false) -> [RingModel.LED] {
        RingModel.frame(status: status, settings: settings, celebrating: celebrating, time: time, timer: timer, timerRemaining: left)
    }
    func timer(_ phase: TimerPhase, _ remaining: TimeInterval) -> CoasterTimer { CoasterTimer(phase: phase, hue: 64, total: 600, remaining: remaining) }

    func testWithoutATimerNothingChanges() {
        let plain = RingModel.frame(status: status, settings: settings, celebrating: false, time: 1)
        XCTAssertEqual(frame(nil, time: 1), plain); XCTAssertEqual(frame(.idle, time: 1), plain)
    }

    func testTheArcShrinksInTheTimersColour() {
        let gauge = RingModel.level(RingModel.gauge, lux: 300), rest = RingModel.level(RingModel.gaugeRest, lux: 300)
        for (left, bright) in [(600.0, 16), (300, 8), (37.5, 1), (11, 1)] {
            let f = frame(timer(.running, left))
            XCTAssertTrue(f.allSatisfy { $0.hue == 0.25 })
            XCTAssertEqual(f.filter { $0.level > rest * 1.01 }.count, bright, "\(left) s left")
            XCTAssertEqual(f[0].level, gauge, accuracy: 1e-9, "the light beside the button stays on to the end")
        }
        for left in stride(from: 600.0, through: 0, by: -1) {
            XCTAssertTrue(frame(timer(.running, left)).allSatisfy { $0.level >= rest * 0.23 }, "none dips below the rest")
        }
        XCTAssertEqual(frame(timer(.running, 600), left: 300), frame(timer(.running, 300)), "the time that passed since is counted")
        XCTAssertEqual(frame(timer(.running, 300), time: 0), frame(timer(.running, 300), time: 0.7), "steady")
    }

    func testPausedAndTheLastTenSecondsBreathe() {
        XCTAssertNotEqual(frame(timer(.paused, 300), time: 0), frame(timer(.paused, 300), time: 2))
        XCTAssertEqual(frame(timer(.paused, 300), time: 0)[0].level, frame(timer(.paused, 300), time: 4)[0].level, accuracy: 1e-9)
        XCTAssertGreaterThan(frame(timer(.running, 5))[0].level, frame(timer(.running, 4.5))[0].level * 2, "brightest at every full second")
        XCTAssertEqual(frame(timer(.running, 10.01))[0].level, frame(timer(.running, 9.99))[0].level, accuracy: 1e-3, "it starts without a jump")
        XCTAssertEqual(frame(timer(.running, 10.5))[0].level, frame(timer(.running, 11))[0].level, "not yet")
    }

    func testWhatGoesBeforeWhat() {
        let ringing = timer(.ringing, 0), running = timer(.running, 300)
        status.reminding = true
        XCTAssertEqual(frame(ringing, time: .pi / 2)[3].hue, 0.25); XCTAssertEqual(frame(ringing, time: .pi / 2)[3].level, RingModel.level(RingModel.reminder, lux: 300), accuracy: 1e-6)
        XCTAssertEqual(frame(running, time: 1)[0].hue, 140.0 / 256, "a reminder before the arc")
        settings.escalate = []
        XCTAssertEqual(frame(running, time: 1)[0].hue, 0.25, "one that may not glow leaves the ring to the timer")
        status.reminding = false; status.drinksToday = 16; settings.escalate = .all
        XCTAssertEqual(Set(frame(running, time: 1, celebrating: true).map(\.hue)), [0.25], "the arc before the party")
        status.modeRaw = CoasterMode.away.rawValue
        XCTAssertEqual(frame(running)[0].hue, 0.25, "also while away"); XCTAssertEqual(frame(.idle), Array(repeating: .off, count: 16))
    }
}
