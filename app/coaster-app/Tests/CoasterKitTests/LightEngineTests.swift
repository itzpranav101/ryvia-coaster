import XCTest
@testable import CoasterKit

final class LightEngineTests: XCTestCase {
    struct Vectors: Decodable {
        struct One: Decodable { var packet: String, at: UInt32, brightness: Double?, leds: [Double] }
        struct Glide: Decodable { var start: Double, writes: [[Double]], at: [[Double]] }
        var vectors: [One], glides: [Glide]?
    }

    static func file() throws -> Vectors {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("coaster-hw-revE/firmware/test/host/light_vectors.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: file))
    }

    func bytes(_ hex: String) -> Data {
        var d = Data(), rest = Substring(hex)
        while rest.count >= 2 { d.append(UInt8(rest.prefix(2), radix: 16)!); rest = rest.dropFirst(2) }
        return d
    }

    func testEveryLightIsTheOneTheCoasterDraws() throws {
        let vectors = try Self.file().vectors
        XCTAssertGreaterThan(vectors.count, 1225); XCTAssertGreaterThan(vectors.filter { $0.brightness != nil }.count, 200, "dimmed ones")
        var worst = 0.0, dimmed = Set<LightSource>(), seen = Set<LightSource>(), effects = Set<LightEffect>()
        for (i, v) in vectors.enumerated() {
            var now = try LightNow(data: bytes(v.packet))
            XCTAssertEqual(now.encoded(), bytes(v.packet), "vector \(i): the packet comes back byte for byte")
            seen.insert(now.source); effects.insert(now.look.effect)
            if let b = v.brightness { XCTAssertTrue((10...100).contains(b)); now.dimmer = LightDimmer(percent: b); if b < 100 { dimmed.insert(now.source) } }
            let picture = LightEngine.picture(now, at: Double(v.at))
            XCTAssertEqual(picture.count, 16); XCTAssertEqual(v.leds.count, 48)
            for (k, c) in picture.enumerated() {
                for (mine, theirs) in zip([c.r, c.g, c.b], v.leds[(3 * k)...]) {
                    let off = abs(mine - theirs)
                    worst = max(worst, off)
                    if off > 0.01 + theirs * 1e-4 {
                        return XCTFail("vector \(i), light \(k): \(mine), but the coaster has \(theirs). \(now) at \(v.at)")
                    }
                }
            }
        }
        XCTAssertEqual(seen, Set(LightSource.allCases)); XCTAssertEqual(effects, Set(LightEffect.allCases)); XCTAssertEqual(dimmed, Set(LightSource.allCases))
        print("\(vectors.count) pictures, largest difference \(worst) of 255")
    }

    func testTheDimmerMovesAsTheCoastersDoes() throws {
        let glides = try XCTUnwrap(Self.file().glides)
        XCTAssertGreaterThan(glides.count, 2)
        for g in glides {
            var dimmer = LightDimmer(percent: g.start), writes = g.writes[...]
            for moment in g.at.sorted(by: { $0[0] < $1[0] }) {
                while let w = writes.first, w[0] <= moment[0] { dimmer.turn(to: w[1], at: w[0]); writes = writes.dropFirst() }
                XCTAssertEqual(dimmer.percent(at: moment[0]), moment[1], accuracy: 1e-3, "\(g.writes) at \(moment[0])")
            }
        }
    }

    func testTheGaugeWithoutAPlanIsTheOneRingModelDraws() {
        var status = CoasterStatus(), settings = CoasterSettings()
        settings.goalSips = 7; settings.hue = 33
        for (lux, room) in [(3, UInt8(0)), (500, 255)] {
            for sips in 0...8 {
                status.lux = UInt16(lux); status.drinksToday = UInt16(sips)
                let old = RingModel.frame(status: status, settings: settings, celebrating: false, time: 0)
                let now = LightNow(source: .gauge, look: .gauge(hue: 33), changedAtMs: 0xC000_0000, share: Double(sips) / 7, room: room)
                for (a, b) in zip(LightEngine.frame(now, at: 0), old) {
                    XCTAssertEqual(a.hue, b.hue, accuracy: 1e-3); XCTAssertEqual(a.saturation, b.saturation, accuracy: 1e-3)
                    XCTAssertEqual(a.level, b.level, accuracy: 0.5 / 255)
                }
            }
        }
    }

    func testColoursComeBackAsHueAndSaturation() {
        for hue in stride(from: 0, to: 256, by: 5) {
            for saturation in [40, 128, 230, 255] {
                let c = LightEngine.light(LightEngine.mix(hue: UInt8(hue), saturation: UInt8(saturation)), 80)
                let led = LightEngine.led(c)
                XCTAssertEqual(led.hue, Double(hue) / 256, accuracy: 1e-9)
                XCTAssertEqual(led.saturation, Double(saturation) / 255, accuracy: 1e-9)
                XCTAssertEqual(led.level, 80.0 / 255, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(LightEngine.led(.init()), .off)
        XCTAssertEqual(LightEngine.led(.init(r: 9, g: 9, b: 9)).saturation, 0)
    }

    func testTheHeatGuardDimsThePicture() {
        var now = LightNow(look: LightLook(effect: .steady), changedAtMs: 0xC000_0000)
        let full = LightEngine.frame(now, at: 0)[0]
        now.heat = 51
        XCTAssertEqual(LightEngine.frame(now, at: 0)[0].level, full.level / 5, accuracy: 1e-9)
        now.heat = 0
        XCTAssertEqual(LightEngine.frame(now, at: 0), Array(repeating: .off, count: 16))
    }

    func testAPreviewShowsTheLookItselfAtAnyMoment() {
        for effect in LightEffect.allCases {
            let look = LightLook(effect: effect, hue: 20, hue2: 180)
            for seconds in [0, 0.3, 12.34, 801_234_567.89] {
                let frame = LightEngine.frame(look: look, at: seconds, share: 0.5)
                XCTAssertEqual(frame.count, 16)
                XCTAssertEqual(frame.contains { $0.level > 0 }, effect != .dark)
                XCTAssertTrue(frame.allSatisfy { $0.level <= 1 && (0..<1).contains($0.hue) && (0...1).contains($0.saturation) })
            }
        }
        let half = LightEngine.frame(look: LightLook(effect: .progress), at: 0, share: 0.5)
        XCTAssertTrue(half[0..<8].allSatisfy { $0.level > 0.1 }); XCTAssertTrue(half[8...].allSatisfy { $0.level < 0.03 && $0.level > 0 })
        for pattern in AlertPattern.allCases {
            let bright = stride(from: 0, to: 3, by: 0.05).map { LightEngine.frame(alert: pattern, hue: 10, saturation: 200, at: $0).map(\.level).max()! }.max()!
            XCTAssertGreaterThan(bright, 0.8, "an alert is far brighter than the everyday light")
        }
    }

    func testMovementIsSmoothBetweenMillisecondsAndWhereTheClockWraps() {
        for effect in LightEffect.allCases where ![.dark, .steady, .progress, .countdown].contains(effect) {
            let now = LightNow(look: LightLook(effect: effect, hue: 20, hue2: 120, speed: .lively), changedAtMs: 0xC000_0000)
            for start in [1000.0, 4_294_967_290, -5] {
                var last = LightEngine.picture(now, at: start), moved = false
                for i in 1...40 {
                    let next = LightEngine.picture(now, at: start + Double(i) * 0.25)
                    for (a, b) in zip(last, next) {
                        XCTAssertEqual(a.r, b.r, accuracy: 0.05); XCTAssertEqual(a.g, b.g, accuracy: 0.05); XCTAssertEqual(a.b, b.b, accuracy: 0.05)
                        if a != b { moved = true }
                    }
                    last = next
                }
                XCTAssertTrue(moved)
            }
        }
    }


    private func lights(_ look: LightLook, _ seconds: Double) -> [Double] {
        func sum(_ look: LightLook) -> [Double] { LightEngine.picture(LightNow(look: look, changedAtMs: 0xC000_0000), at: seconds * 1000).map { $0.r + $0.g + $0.b } }
        var steady = look; steady.effect = .steady
        return zip(sum(look), sum(steady)).map { $0 / $1 }
    }

    func testAWaveRollsRoundAndNeverGoesDark() {
        for (speed, seconds) in [(LightSpeed.calm, 14.0), (.normal, 8), (.lively, 5)] {
            let look = LightLook(effect: .wave, speed: speed)
            for i in 0..<50 {
                let at = Double(i) * seconds / 50, ring = lights(look, at)
                XCTAssertGreaterThan(ring.min()!, 0.249); XCTAssertLessThan(ring.min()!, 0.35); XCTAssertGreaterThan(ring.max()!, 0.93); XCTAssertLessThan(ring.max()!, 1.001)
                XCTAssertEqual((0..<16).filter { ring[$0] > ring[($0 + 1) % 16] && ring[$0] >= ring[($0 + 15) % 16] }.count, 1, "one crest")
                for (a, b) in zip(ring, lights(look, at + seconds)) { XCTAssertEqual(a, b, accuracy: 1e-3) }
            }
        }
    }

    func testACometPassesEveryLightInTurn() {
        for (speed, seconds) in [(LightSpeed.calm, 12.0), (.normal, 7), (.lively, 4)] {
            var heads: [Int] = []
            for i in 0..<400 {
                let ring = lights(LightLook(effect: .comet, speed: speed), Double(i) * seconds / 400), head = ring.firstIndex(of: ring.max()!)!
                XCTAssertGreaterThan(ring.min()!, 0.14); XCTAssertLessThan(ring.min()!, 0.16)
                for back in 1..<11 { XCTAssertLessThan(ring[(head + 16 - back) % 16], ring[(head + 17 - back) % 16], "the tail falls off") }
                if heads.last != head { heads.append(head) }
            }
            for (a, b) in zip(heads, heads.dropFirst()) { XCTAssertEqual(b, (a + 1) % 16) }
            XCTAssertEqual(Set(heads).count, 16)
        }
    }

    func testStarsShineOneByOneAndFewerWhenCalm() {
        var shining: [Double] = []
        for speed in LightSpeed.allCases {
            var count = 0, seen = Set<Int>()
            for i in 0..<6000 {
                let ring = lights(LightLook(effect: .stars, speed: speed), Double(i) * 0.1), up = (0..<16).filter { ring[$0] > 0.6 }
                XCTAssertGreaterThan(ring.min()!, 0.14); XCTAssertLessThan(ring.max()!, 1.35, "a little whiter, so its weak colours gain")
                XCTAssertFalse(up.contains { ring[$0] > 0.95 && ring[($0 + 1) % 16] > 0.95 }, "neighbours are never at their brightest together")
                count += up.count; seen.formUnion(up)
            }
            XCTAssertEqual(seen.count, 16, "every light has its turn")
            shining.append(Double(count) / 6000)
        }
        XCTAssertGreaterThan(shining[0], 0.4); XCTAssertLessThan(shining[0], shining[1]); XCTAssertLessThan(shining[1], shining[2]); XCTAssertLessThan(shining[2], 5)
        let look = LightLook(effect: .stars, hue: 170, saturation: 255)
        let all = (0..<600).flatMap { LightEngine.frame(look: look, at: Double($0) * 0.1, share: 0) }
        XCTAssertLessThan(all.max { $0.level < $1.level }!.saturation, 0.9); XCTAssertEqual(all.min { $0.level < $1.level }!.saturation, 1, accuracy: 0.01)
    }

    func testARainbowStartsWithItsHueAndHoldsAllColours() {
        for hue in [0, 43, 77, 200] {
            let look = LightLook(effect: .rainbow, hue: UInt8(hue), saturation: 255, speed: .calm), ring = LightEngine.frame(look: look, at: 0, share: 0)
            for (k, led) in ring.enumerated() {
                let off = abs(led.hue - (Double(hue) / 256 + RingModel.ledAngles[k] / 360).truncatingRemainder(dividingBy: 1))
                XCTAssertLessThan(min(off, 1 - off), 0.02, "light \(k)")
            }
            XCTAssertEqual(Set(ring.map { Int($0.hue * 6) % 6 }).count, 6)
            for (a, b) in zip(ring, LightEngine.frame(look: look, at: 90, share: 0)) { XCTAssertEqual(a.level, b.level, accuracy: 0.002) }
        }
    }

    func testTheyKeepToTheirLevelAndNeverFlash() {
        for effect in LightEffect.allCases where effect.rawValue >= LightEffect.wave.rawValue {
            for (level, room) in [(UInt8(1), UInt8(0)), (5, 0), (5, 255), (100, 255)] {
                let now = LightNow(look: LightLook(effect: effect, hue: 18, level: level, speed: .lively), changedAtMs: 0xC000_0000, room: room)
                let film = stride(from: 0.0, to: 20_000, by: 20).map { LightEngine.picture(now, at: $0).map { max($0.r, $0.g, $0.b) } }
                XCTAssertGreaterThan(film.joined().min()!, 2.9, "\(effect) at level \(level)")
                for k in 0..<16 {
                    let light = film.map { $0[k] }, middle = (light.max()! + light.min()!) / 2
                    if light.max()! < light.min()! * 1.01 { continue }
                    let rises = zip(light, light.dropFirst()).filter { $0 < middle && $1 >= middle }.count
                    XCTAssertLessThanOrEqual(rises, 20, "\(effect): at most once a second, light \(k)")
                }
            }
        }
    }


    static let great: [LightLook] = [
        LightLook(effect: .aurora, hue: 100, saturation: 240, hue2: 195), LightLook(effect: .fire, hue: 12, saturation: 240), LightLook(effect: .ocean, hue: 162, hue2: 122),
        LightLook(effect: .lava, hue: 14, saturation: 250, hue2: 200), LightLook(effect: .rain, hue: 168, saturation: 190, hue2: 132), LightLook(effect: .storm, hue: 170, saturation: 250, hue2: 28),
    ]
    private func picture(_ look: LightLook, _ seconds: Double, room: UInt8 = 255) -> [LightEngine.Light] {
        LightEngine.picture(LightNow(look: look, changedAtMs: 0xC000_0000, room: room), at: seconds * 1000)
    }
    private func eye(_ c: LightEngine.Light) -> Double { cbrt(0.164 * c.r + 0.713 * c.g + 0.123 * c.b) }

    func testTheGreatLightsMoveInEveryColourAndNeverGoOut() {
        for var look in Self.great {
            look.speed = .lively
            for hue in stride(from: 0, to: 256, by: 32) {
                for (saturation, room) in [(UInt8(255), UInt8(255)), (128, 255), (0, 255), (255, 0)] {
                    look.hue2 = look.hue2 &- look.hue &+ UInt8(hue); look.hue = UInt8(hue); look.saturation = saturation
                    let film = (0..<240).map { picture(look, Double($0) / 4, room: room) }
                    XCTAssertGreaterThan(film.joined().map { max($0.r, $0.g, $0.b) }.min()!, 2.9)
                    let most = (0..<16).map { k -> Double in
                        let light = film.map { $0[k] }, tones = light.map { LightEngine.tone($0) }
                        func span(_ v: [Double]) -> Double { v.max()! - v.min()! }
                        let far = [span(tones.map(\.l)), span(tones.map(\.a)), span(tones.map(\.b))]
                        return far.map { $0 * $0 }.reduce(0, +).squareRoot() / tones.map(\.l).max()!
                    }.max()!
                    XCTAssertGreaterThan(most, 0.1, "\(look) in a room \(room)")
                }
            }
        }
    }

    func testTheGreatLightsAreBrighterWithEveryLevel() {
        for var look in Self.great {
            for i in 0..<12 {
                let at = Double(i) * 7.3
                var last = 0.0
                for level in 1...100 {
                    look.level = UInt8(level); look.hue = UInt8(i * 21); look.hue2 = UInt8(255 - i * 17)
                    let all = picture(look, at).map { 0.164 * $0.r + 0.713 * $0.g + 0.123 * $0.b }.reduce(0, +)
                    XCTAssertGreaterThan(all, last * 0.997, "\(look)"); last = all
                }
            }
        }
    }

    func testEachOfTheGreatLightsIsWhatItsNameSays() {
        let film = Self.great.map { look in (0..<2400).map { picture(look, Double($0) / 4) } }
        func share(_ film: [[LightEngine.Light]], _ yes: ([LightEngine.Light]) -> Bool) -> Double { Double(film.filter(yes).count) / Double(film.count) }
        XCTAssertGreaterThan(share(film[0]) { r in r.contains { $0.g > 2 * $0.r && $0.g > $0.b } && r.contains { $0.b > $0.g && $0.r > $0.g } }, 0.5, "an aurora is green and violet at once most of the time")
        let hot = film[1].joined().filter { eye($0) > 1.9 }, coals = film[1].joined().filter { eye($0) < 1.2 }
        func green(_ c: [LightEngine.Light]) -> Double { c.map { $0.g / ($0.r + $0.g + $0.b) }.reduce(0, +) / Double(c.count) }
        XCTAssertGreaterThan(hot.count, 100); XCTAssertGreaterThan(coals.count, 100); XCTAssertGreaterThan(green(hot), green(coals) * 2, "flames are yellow, coals red")
        XCTAssertGreaterThan(film[2].joined().map(eye).max()!, 2 * film[2].joined().map(eye).min()!, "crests over the deep")
        XCTAssertGreaterThan(share(film[3]) { r in r.contains { $0.r > 3 * $0.b } && r.contains { $0.b > 3 * $0.g } }, 0.9, "blobs in their liquid")
        for (k, name) in [(4, "drops"), (5, "lightning")] {
            let bright = film[k].map { $0.map(eye).max()! }, rises = zip(bright, bright.dropFirst()).filter { $0 < 1.9 && $1 >= 1.9 }.count
            XCTAssertGreaterThan(rises, 20, name); XCTAssertLessThan(rises, 300, name)
        }
        var fire = Self.great[1]; fire.hue2 = 99
        XCTAssertEqual(picture(fire, 12.3), picture(Self.great[1], 12.3), "a fire has one colour")
        XCTAssertEqual(LightEffect.allCases.filter(\.hasSecondHue), [.drift, .aurora, .ocean, .lava, .rain, .storm])
    }

    func testAChangeStartsWithTheOldLightAndEndsWithTheNewOne() {
        let old = LightLook(effect: .steady, hue: 10), new = LightLook(effect: .steady, hue: 150)
        for (via, length) in [(UInt8(255), 1200.0), (254, 250)] {
            let now = LightNow(coasterMs: 5000, look: new, before: old, changedAtMs: 5000, patternByte: via)
            XCTAssertEqual(LightEngine.arrivalMs(now), length)
            let a = LightEngine.frame(look: old, at: 0, share: 0), b = LightEngine.frame(look: new, at: 0, share: 0)
            func same(_ x: [RingModel.LED], _ y: [RingModel.LED]) -> Bool { zip(x, y).allSatisfy { abs($0.hue - $1.hue) < 1e-6 && abs($0.level - $1.level) < 1e-6 } }
            XCTAssertTrue(same(LightEngine.frame(now, at: 5000), a))
            XCTAssertTrue(same(LightEngine.frame(now, at: 4000), a), "the app's idea of the coaster's clock may be a little behind")
            XCTAssertTrue(same(LightEngine.frame(now, at: 5000 + length), b))
            XCTAssertFalse(same(LightEngine.frame(now, at: 5000 + length / 2), a))
        }
    }

    func testTheArcOfACountdownGoesOnByItself() {
        var now = LightNow(coasterMs: 0xFFFF_FF00, look: LightLook(effect: .countdown), changedAtMs: 0xC000_0000, share: 0.5,
                           nextInMs: 30_000, nextSpanMs: 60_000, nextKind: .drinkReminder)
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040), 0.5, accuracy: 1e-4)
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040 + 6000), 0.4, accuracy: 1e-4, "across the wrap of the clock")
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040 + 90_000), 0, accuracy: 1e-4)
        let last = LightEngine.frame(now, at: 4_294_967_040 + 90_000)
        XCTAssertGreaterThan(last[0].level, last[1].level * 2, "the first light stays on until the coaster says what is next")
        now.nextKind = .timer
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040 + 6000), 0.5, accuracy: 1e-4, "a timer is not what this look waits for")
        now.source = .timer
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040 + 6000), 0.4, accuracy: 1e-4)
        now.look.effect = .progress
        XCTAssertEqual(LightEngine.share(now, at: 4_294_967_040 + 6000), 0.5, accuracy: 1e-4)
    }

    func testASipLetsTheArcGlideToItsNewPlace() {
        let now = LightNow(coasterMs: 1000, source: .gauge, look: .gauge(hue: 140), changedAtMs: 1000, share: 0.75, beforeShare: 0.5)
        let arc = stride(from: 0.0, through: 900, by: 10).map { LightEngine.share(now, at: 1000 + $0) }
        XCTAssertEqual(arc.first!, 0.5, accuracy: 0.003); XCTAssertEqual(arc.last!, 0.75, accuracy: 1e-4)
        for (a, b) in zip(arc, arc.dropFirst()) { XCTAssertGreaterThanOrEqual(b, a); XCTAssertLessThan(b - a, 0.006) }
    }
}
