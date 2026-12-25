import XCTest
@testable import CoasterKit

final class DimmerTests: XCTestCase {
    typealias Light = LightEngine.Light
    private func now(_ look: LightLook, _ source: LightSource = .plan, pattern: AlertPattern = .breathe, share: Double = 0.4, room: UInt8 = 255, percent: Double) -> LightNow {
        LightNow(source: source, look: look, changedAtMs: 0xC000_0000, patternByte: pattern.rawValue, share: share, room: room, dimmer: LightDimmer(percent: percent))
    }
    private func film(_ now: LightNow) -> [Light] { stride(from: 0.0, to: 9000, by: 90).flatMap { LightEngine.picture(now, at: $0) } }
    private func top(_ c: Light) -> Double { max(c.r, c.g, c.b) }
    private func sum(_ all: [Light]) -> Double { all.reduce(0) { $0 + $1.r + $1.g + $1.b } }
    private let forPeople: [LightSource] = [.plan, .live, .gauge, .timer, .timerRinging, .alarmRinging, .drinkReminder, .goalParty]
    private let signals: [LightSource] = [.pairing, .calibration, .test]

    func testDimmedIsTheSameLookAtALowerLevel() {
        for effect in LightEffect.allCases {
            for (level, percent, same) in [(UInt8(100), 50.0, UInt8(0)), (51, 50, 26), (100, 10, 0), (11, 10, 2), (1, 10, 1), (21, 75, 16), (0, 40, 0)] {
                let look = LightLook(effect: effect, hue: 30, saturation: 210, level: level, hue2: 190, speed: .lively)
                var lower = look
                lower.level = same
                if level == 100 { XCTAssertLessThan(sum(film(now(look, percent: percent))), max(0.001, sum(film(now(look, percent: 100))))); continue }
                for (a, b) in zip(film(now(look, percent: percent)), film(now(lower, percent: 100))) {
                    if top(b) < 2.7 {
                        XCTAssertGreaterThan(top(a), top(b) - 1e-9); XCTAssertLessThan(top(a), 2.7 + 1e-9)
                        if top(b) > 0 { XCTAssertEqual(a.r * top(b), b.r * top(a), accuracy: 1e-9); XCTAssertEqual(a.b * top(b), b.b * top(a), accuracy: 1e-9) }
                        continue
                    }
                    XCTAssertEqual(a.r, b.r, accuracy: 1e-9); XCTAssertEqual(a.g, b.g, accuracy: 1e-9); XCTAssertEqual(a.b, b.b, accuracy: 1e-9)
                }
            }
        }
    }

    func testNoJumpAnywhereOnTheWay() {
        for source in forPeople {
            for pattern in AlertPattern.allCases {
                for room in [UInt8(0), 255] {
                    let look = LightLook(effect: source == .gauge ? .progress : .breathe, hue: 140, saturation: 230)
                    for at in [0.0, 700, 1900] {
                        var last = LightEngine.picture(now(look, source, pattern: pattern, room: room, percent: 100), at: at)
                        for percent in stride(from: 99.75, through: 10, by: -0.25) {
                            let next = LightEngine.picture(now(look, source, pattern: pattern, room: room, percent: percent), at: at)
                            for (a, b) in zip(last, next) { XCTAssertLessThan(abs(top(a) - top(b)), max(0.03, top(a) * 0.02), "\(source) \(pattern) \(percent)") }
                            last = next
                        }
                    }
                }
            }
        }
    }

    func testDarkerWithEveryStepAndNeverOut() {
        for source in forPeople {
            let calls = source.isAlert || source == .goalParty
            for effect in calls ? [.steady] : LightEffect.allCases where effect != .dark {
                for pattern in calls ? AlertPattern.allCases : [.breathe] {
                    for (level, room) in [(UInt8(1), UInt8(0)), (5, 0), (100, 0), (100, 255)] {
                        let look = LightLook(effect: effect, hue: 18, saturation: 240, level: level, hue2: 160), full = film(now(look, source, pattern: pattern, room: room, percent: 100))
                        var last = sum(full)
                        for percent in [75.0, 50, 25, 10] {
                            let dim = film(now(look, source, pattern: pattern, room: room, percent: percent)), all = sum(dim)
                            XCTAssertLessThan(all, last * 1.0005, "\(source) \(effect) \(level) \(pattern) \(percent)"); last = all
                            for (a, b) in zip(full, dim) where top(a) > 0 { XCTAssertGreaterThan(top(b), min(2.7, top(a)) * 0.99,
                                                                                                   "\(source) \(effect) \(level) \(pattern) \(percent)") }
                        }
                        if level == 100 || calls { XCTAssertLessThan(last, sum(full) * 0.75, "\(source) \(effect) \(pattern): it can be seen") }
                    }
                }
            }
        }
    }

    func testEvenStepsForTheEye() {
        for (source, room) in [(LightSource.plan, UInt8(255)), (.goalParty, 255), (.drinkReminder, 255), (.goalParty, 0), (.drinkReminder, 0)] {
            let look = LightLook(effect: .steady, hue: 60, saturation: 0)
            let seen = stride(from: 10.0, through: 100, by: 10).map { cbrt(film(now(look, source, room: room, percent: $0)).map(top).max()!) }, steps = zip(seen, seen.dropFirst()).map { $1 - $0 }
            for s in steps { XCTAssertEqual(s, steps[0], accuracy: steps[0] * 0.02, "\(source)") }
            XCTAssertGreaterThan(steps[0], 0.05)
        }
    }

    func testColoursKeepTheirHue() {
        for source in [LightSource.plan, .drinkReminder, .timerRinging] {
            for hue in stride(from: 0, to: 256, by: 16) {
                for saturation in [UInt8(120), 255] {
                    let look = LightLook(effect: .steady, hue: UInt8(hue), saturation: saturation)
                    func colour(_ percent: Double) -> RingModel.LED { film(now(look, source, percent: percent)).map { LightEngine.led($0) }.max { $0.level < $1.level }! }
                    let full = colour(100), dim = colour(20)
                    XCTAssertLessThan(dim.level, full.level * 0.6)
                    let off = abs(dim.hue - full.hue)
                    XCTAssertLessThan(min(off, 1 - off), 0.02, "\(source) hue \(hue)"); XCTAssertEqual(dim.saturation, full.saturation, accuracy: 0.05)
                }
            }
        }
    }

    func testTheSignalsOfSetupStayAsTheyAre() {
        for source in signals {
            for pattern in 0...3 as ClosedRange<UInt8> {
                var a = now(LightLook(effect: .breathe, hue: 200), source, percent: 100), b = now(LightLook(effect: .breathe, hue: 200), source, percent: 10)
                a.patternByte = pattern; b.patternByte = pattern
                XCTAssertEqual(film(a), film(b), "\(source) \(pattern)")
            }
        }
        for source in forPeople { XCTAssertNotEqual(film(now(LightLook(effect: .steady), source, percent: 100)), film(now(LightLook(effect: .steady), source, percent: 10)), "\(source)") }
    }

    func testAChangeOfLightIsDimmedFromEndToEnd() {
        let old = LightLook(effect: .steady, hue: 10), new = LightLook(effect: .steady, hue: 150)
        var light = LightNow(coasterMs: 5000, look: new, before: old, changedAtMs: 5000, patternByte: 255)
        light.dimmer = LightDimmer(percent: 30)
        let a = LightEngine.frame(look: old, at: 0, share: 0, brightness: 30), b = LightEngine.frame(look: new, at: 0, share: 0, brightness: 30)
        for (at, there) in [(5000.0, a), (5000 + LightEngine.arrivalMs(light), b)] {
            for (x, y) in zip(LightEngine.frame(light, at: at), there) { XCTAssertEqual(x.level, y.level, accuracy: 1e-6); XCTAssertEqual(x.hue, y.hue, accuracy: 1e-6) }
        }
        XCTAssertLessThan(LightEngine.frame(light, at: 5600).map(\.level).max()!, LightEngine.frame(look: old, at: 0, share: 0).map(\.level).max()!)
    }

    func testTheDimmerOnItsWay() {
        var d = LightDimmer(percent: 100)
        d.turn(to: 20, at: 1000)
        XCTAssertEqual([900.0, 1000, 1125, 1250, 9000].map { d.percent(at: $0) }, [100, 100, 40, 20, 20])
        d.turn(to: 60, at: 1125)
        XCTAssertEqual(d.percent(at: 1125), 40, "from where it is"); XCTAssertEqual(d.percent(at: 1375), 60)
        d.turn(to: 60, at: 1200); XCTAssertEqual(d.percent(at: 1375), 60, "the same again does not start it afresh")
        d = LightDimmer(percent: 60); d.turn(to: 10, at: 4_294_967_290); XCTAssertEqual(d.percent(at: 4_294_967_296 + 119), 22.5, accuracy: 0.01, "across the wrap of the clock")
        for finger in 0..<100 { d.turn(to: Double(10 + finger * 7 % 90), at: Double(finger * 30)) }
        var last = d.percent(at: 2970)
        for ms in 2970..<3300 { let next = d.percent(at: Double(ms)); XCTAssertLessThan(abs(next - last), 0.8); last = next }
    }


    func testRingModelDimsAsTheCoasterDoes() {
        var status = CoasterStatus(), settings = CoasterSettings()
        settings.goalSips = 7; settings.hue = 33
        let party = LightLook(effect: .breathe, hue: 33, saturation: 230)
        func most(_ leds: [[RingModel.LED]]) -> Double { leds.joined().map(\.level).max()! }
        func least(_ leds: [[RingModel.LED]]) -> Double { leds.joined().map(\.level).min()! }
        let moments = stride(from: 0.0, to: 10, by: 0.02)
        for (lux, room) in [(3, UInt8(0)), (500, 255)] {
            for percent in [10.0, 33, 50, 99, 100] {
                status = CoasterStatus(); status.lux = UInt16(lux)
                for sips in 0...8 {
                    status.drinksToday = UInt16(sips)
                    let old = RingModel.frame(status: status, settings: settings, celebrating: false, time: 0, brightness: percent)
                    let light = LightNow(source: .gauge, look: .gauge(hue: 33), changedAtMs: 0xC000_0000, share: Double(sips) / 7, room: room, dimmer: LightDimmer(percent: percent))
                    for (a, b) in zip(LightEngine.frame(light, at: 0), old) { XCTAssertEqual(a.level, b.level, accuracy: 0.5 / 255, "\(sips) sips, \(percent)"); XCTAssertEqual(a.hue, b.hue, accuracy: 0.01) }
                    let timer = CoasterTimer(phase: .running, hue: 33, total: 700, remaining: Double(sips.clamped(to: 1...7)) * 100)
                    let arc = RingModel.frame(status: status, settings: settings, celebrating: false, time: 0, timer: timer, brightness: percent)
                    let its = LightNow(source: .timer, look: LightLook(effect: .countdown, hue: 33, saturation: 230), changedAtMs: 0xC000_0000, share: timer.remaining / 700, room: room, dimmer: LightDimmer(percent: percent))
                    for (a, b) in zip(LightEngine.frame(its, at: 0), arc) { XCTAssertEqual(a.level, b.level, accuracy: 0.5 / 255, "timer \(sips), \(percent)") }
                }
                let celebration = moments.map { RingModel.frame(status: status, settings: settings, celebrating: true, time: $0, brightness: percent) }
                let theirs = moments.map { LightEngine.frame(LightNow(source: .goalParty, look: party, changedAtMs: 0xC000_0000, room: room, dimmer: LightDimmer(percent: percent)), at: $0 * 1000) }
                XCTAssertEqual(most(celebration), most(theirs), accuracy: 2.0 / 255, "\(percent)")
                status.reminding = true
                let reminder = moments.map { RingModel.frame(status: status, settings: settings, celebrating: false, time: $0, brightness: percent) }
                let its = moments.map { LightEngine.frame(LightNow(source: .drinkReminder, look: party, changedAtMs: 0xC000_0000, patternByte: 0, room: room, dimmer: LightDimmer(percent: percent)), at: $0 * 1000) }
                XCTAssertEqual(most(reminder), most(its), accuracy: 2.0 / 255, "\(percent)"); XCTAssertEqual(least(reminder), least(its), accuracy: 3.1 / 255, "\(percent)")
                let ringing = moments.map { RingModel.frame(status: status, settings: settings, celebrating: false, time: $0, timer: CoasterTimer(phase: .ringing, hue: 33, total: 9, remaining: 0), brightness: percent) }
                XCTAssertEqual(most(ringing), most(its), accuracy: 2.0 / 255); XCTAssertEqual(least(ringing), least(its), accuracy: 3.1 / 255)
            }
        }
    }
}
private extension Comparable { func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) } }
