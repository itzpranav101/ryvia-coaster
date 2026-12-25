import CoreMotion
import Foundation
import QuartzCore
import UIKit
import simd

final class StageDirector {
    struct Actor {
        let id: UUID
        var x: Glide, y = Glide(0, time: 1.25)
        var twist = Glide(0, time: 0.45), presence = Glide(1, time: 0.8), writing = Glide(1, time: 0.45), dip = Glide(0, time: 0.30)
        var text = DiscText.blank
        var shown = [SIMD3<Float>](repeating: .zero, count: 16)
        var act = StageAct(), roll = Glide(0, time: 1.1, firm: 0.34)
    }

    private(set) var actors: [Actor] = []
    private(set) var focus = 0
    private(set) var shot: Shot = .bootStart
    var lights: (UUID, CFTimeInterval) -> [SIMD3<Float>] = { _, _ in Array(repeating: .zero, count: 16) }

    private var camera: CameraGlide
    private var dusk = Glide(0, time: 1.2)
    private var night: Glide, studio = Glide(0, time: 1.3)
    private var slide = Glide(0, time: 0.12)
    private var dialTop = false
    private var dialWanted = false, dialAt = 0
    private var dial = Glide(0, time: 0.6), dialGrow = Glide(0, time: 0.9), dialShare = Glide(0, time: 0.35)
    private var dialColour: [Glide] = [Glide(1), Glide(0.4), Glide(0.1)]
    private(set) var aspect: Float = 2.17
    private var bootedAt: CFTimeInterval?, bootLight = SIMD3<Float>(0.1, 0.5, 1)
    private(set) var bootEnds: CFTimeInterval = 0
    private var last: CFTimeInterval?
    private var wander: Float = 0
    var calm = UIAccessibility.isReduceMotionEnabled { didSet { if calm != oldValue { if calm { motion.stopDeviceMotionUpdates(); tilt = .zero; for i in actors.indices { actors[i].act.end() } } else { startMotion() } } } }
    private let motion = CMMotionManager()
    private var tilt = SIMD2<Float>.zero, level: SIMD2<Float>?
    private var walkX = Glide(0, time: 0.42), walkY = Glide(0, time: 0.42), walkRun: Float = 0
    private var roam = Glide(1, time: 1.1), loose = Glide(1, time: 0.5)

    init(night: Bool) {
        self.night = Glide(1, time: 1.0)
        dayNightGoal = night
        camera = CameraGlide(Shot.bootStart.camera(at: 0, aspect: 2.17))
    }
    private var dayNightGoal: Bool


    func cast(_ ids: [UUID]) {
        guard ids != actors.map(\.id) else { return }
        let old = actors
        actors = ids.enumerated().map { n, id in
            let place = Float(n) * Shot.spacing
            var a = old.first { $0.id == id } ?? Actor(id: id, x: Glide(place, time: 1.25))
            a.x.jump(to: place); a.y.jump(to: 0)
            if !old.isEmpty, !old.contains(where: { $0.id == id }) { a.presence.jump(to: 0); a.presence.goal = 1 }
            return a
        }
        focus = min(focus, max(0, actors.count - 1))
        aim(time: 1.0)
    }
    func write(_ text: DiscText, on id: UUID) { if let i = index(id) { actors[i].text = text } }
    func showWriting(_ on: Bool, on id: UUID) { if let i = index(id) { actors[i].writing.goal = on ? 1 : 0 } }
    func dip(_ id: UUID) { if let i = index(id), !calm { actors[i].dip.push(42 - actors[i].dip.velocity) } }
    func appear(_ on: Bool, _ id: UUID, at once: Bool = false) { if let i = index(id) { if once { actors[i].presence.jump(to: on ? 1 : 0) } else { actors[i].presence.goal = on ? 1 : 0 } } }
    func turn(_ id: UUID, by d: Float) { if let i = index(id) { actors[i].twist.goal += d; actors[i].twist.time = 0.09 } }
    func settle(_ id: UUID, at angle: Float, time: Float = 0.8) {
        guard let i = index(id) else { return }
        let turn = 2 * Float.pi, d = (angle - actors[i].twist.goal).remainder(dividingBy: turn)
        guard abs(d) > 1e-4 else { return }
        actors[i].twist.goal += d; actors[i].twist.time = time
    }
    func index(_ id: UUID) -> Int? { actors.firstIndex { $0.id == id } }


    func go(_ shot: Shot, focus n: Int? = nil, time: Float = 1.05) {
        self.shot = shot
        if let n { focus = min(max(n, 0), max(0, actors.count - 1)) }
        camera.take(azimuth: walkX, elevation: walkY); walkX.jump(to: 0); walkY.jump(to: 0); walkRun = 0
        if isFlat { for i in actors.indices { actors[i].act.hurryTurn() } }
        gather()
        aim(time: calm ? 0.01 : time)
    }
    private func gather() {
        let n = actors.count, middle = Float(focus) * Shot.spacing
        guard case .overview = shot, n > 1 else {
            for i in actors.indices { actors[i].x.goal = Float(i) * Shot.spacing; actors[i].y.goal = 0 }
            return
        }
        for i in actors.indices {
            let p = Shot.together(i, of: n)
            actors[i].x.goal = middle + p.x; actors[i].y.goal = p.y
            for k in [\Actor.x, \.y] { actors[i][keyPath: k].time = calm ? 0.01 : 1.25 }
        }
    }
    private func aim(time: Float) {
        guard bootedAt == nil else { return }
        camera.go(goalCamera, time: time, arc: !calm)
    }
    private var isFlat: Bool { shot == .timer || shot == .alarms }
    private var focusX: Float { Float(focus) * Shot.spacing }
    private var goalCamera: StageCamera { shot.camera(at: focusX, aspect: aspect) }
    func walk(by d: SIMD2<Float>) { walkRun = 0; walkX.goal = simd_clamp(walkX.goal + d.x, -2.6, 2.6); walkY.goal = simd_clamp(walkY.goal + d.y, -0.22, 0.5); walkY.time = 0.42 }
    func endWalk() { walkY.goal = 0; walkY.time = 0.9 }
    func endWalk(velocity v: SIMD2<Float>) { endWalk(); walkRun = calm || abs(v.x) < 0.15 ? 0 : simd_clamp(v.x, -6, 6) }
    private func stepWalk(_ dt: Float) {
        if walkRun != 0 {
            let k = exp(-dt / 0.42), on = walkX.goal + walkRun * 0.42 * (1 - k)
            walkX.goal = simd_clamp(on, -2.6, 2.6); walkRun = on != walkX.goal || abs(walkRun * k) < 0.01 ? 0 : walkRun * k
        }
        walkX.step(dt); walkY.step(dt)
    }
    func slide(to x: Float) { slide.goal = calm ? 0 : x; slide.time = 0.12 }
    func endSlide() { slide.goal = 0; slide.time = 0.9 }


    func play(_ move: StageMove, on id: UUID) {
        guard let i = index(id), bootedAt == nil else { return }
        var leads = i == focus; if case .overview = shot { leads = false }
        actors[i].act.begin(move, shown: actors[i].shown, colour: bootLight, calm: calm, leads: leads, turns: !isFlat)
    }


    func setNight(_ on: Bool) { dayNightGoal = on; if bootedAt == nil { night.goal = on ? 1 : 0; night.time = 0.9 } }
    var isNight: Bool { dayNightGoal }
    func dim(_ on: Bool) { dusk.goal = on && !dayNightGoal ? 0.30 : 0 }
    func showDial(_ on: Bool, fromTop: Bool = false) { if on { dialTop = fromTop }; dialWanted = on }
    func setDial(share: Double, colour: SIMD3<Float>, time: Float = 0.12) {
        dialShare.goal = Float(share); dialShare.time = time
        for i in 0..<3 { dialColour[i].goal = colour[i]; dialColour[i].time = 0.5 }
    }


    private(set) var isAsking = false
    private var cut = Glide(0.5, time: 0.5), asked: CFTimeInterval = 0
    func ask(now: CFTimeInterval = CACurrentMediaTime()) {
        isAsking = true; asked = now; bootedAt = now; bootEnds = .infinity
        cut.jump(to: 0.5); studio.jump(to: 0); studio.goal = 1; studio.time = 1.1; night.jump(to: 0)
        shot = .choice; camera.jump(to: goalCamera)
        for i in actors.indices { actors[i].writing.jump(to: 0); actors[i].presence.jump(to: 1) }
        startMotion()
    }
    func pull(to x: Double?) { guard isAsking else { return }; cut.goal = Float(min(max(x ?? 0.5, 0.06), 0.94)); cut.time = x == nil ? 0.6 : 0.10 }
    func answer(night on: Bool) { guard isAsking else { return }; dayNightGoal = on; cut.goal = on ? 0 : 1; cut.time = calm ? 0.01 : 0.85 }
    func clear() { for i in actors.indices { actors[i].presence.goal = 0; actors[i].presence.time = 0.35 }; if dayNightGoal { studio.goal = 0; studio.time = 0.4 } }
    func endAsking() { isAsking = false; bootedAt = nil; for i in actors.indices { actors[i].presence.jump(to: 1); actors[i].presence.time = 0.8 } }
    private func askingLights(_ t: Double) -> [SIMD3<Float>] {
        let come = Float(simd_clamp((t - 0.35) / 1.2, 0, 1))
        return (0..<16).map { i in
            let p = (Double(i) + 0.5) / 16 + t * 0.045, x = 0.5 - 0.5 * cos(p * 2 * .pi)
            return Hue.light(0.055 - 0.43 * x, 0.92) * come * 0.95
        }
    }


    static let bootTime: CFTimeInterval = 2.35
    private(set) var isFilming = false
    private var filmWaits = false, tapped: CFTimeInterval?
    var filmStarts: (_ isSkipped: Bool) -> Void = { _ in }
    private var filmShot = Shot.setup, filmFocus = 0
    private var filmEnd: StageCamera { filmShot.camera(at: Float(filmFocus) * Shot.spacing, aspect: aspect) }
    func boot(light: SIMD3<Float>, to first: Shot, film: Bool = false, now: CFTimeInterval = CACurrentMediaTime()) {
        bootLight = light; shot = first; isFilming = film && !calm; filmWaits = isFilming; tapped = nil; shotBooted = 0; filmShot = first; filmFocus = focus
        for i in actors.indices { actors[i].x.jump(to: Float(i) * Shot.spacing); actors[i].y.jump(to: 0) }
        for i in actors.indices { actors[i].act.end(); actors[i].roll.jump(to: 0) }
        bootEnds = calm ? now + 0.9 : isFilming ? .infinity : now + Self.bootTime
        bootedAt = now
        camera.jump(to: (calm ? first : Shot.bootStart).camera(at: focusX, aspect: aspect))
        let bright = film && calm && !dayNightGoal
        studio.jump(to: bright ? 1 : 0); night.jump(to: bright ? 0 : 1)
        for i in actors.indices { actors[i].writing.jump(to: 0); if bright { actors[i].presence.jump(to: 0); actors[i].presence.goal = 1 } }
        startMotion()
    }
    var isBooting: Bool { bootedAt != nil }
    func skipFilm(now: CFTimeInterval = CACurrentMediaTime()) {
        guard isFilming, tapped == nil, bootEnds - now > OpeningFilm.shortEnd else { return }
        tapped = now; bootEnds = now + OpeningFilm.shortEnd
    }
    private func filmPicture(_ now: CFTimeInterval) -> OpeningFilm.Picture? {
        guard isFilming, let t0 = bootedAt else { return nil }
        let own = actors.indices.contains(filmFocus) ? lights(actors[filmFocus].id, now) : []
        if let tapped { return OpeningFilm.cutShort(at: tapped - t0, since: now - tapped, end: filmEnd, own: own, night: dayNightGoal) }
        return OpeningFilm.picture(at: now - t0, end: filmEnd, own: own, night: dayNightGoal)
    }

    private func bootStep(_ now: CFTimeInterval) {
        guard !isAsking else { return }
        if filmWaits {
            filmWaits = false; bootedAt = now
            if tapped != nil { tapped = now }
            bootEnds = now + (tapped == nil ? OpeningFilm.length : OpeningFilm.shortEnd); filmStarts(tapped != nil)
        }
        guard let t0 = bootedAt else { return }
        let t = now - t0
        if isFilming {
            guard now >= bootEnds else { return }
            isFilming = false; bootedAt = nil; camera.jump(to: filmEnd); camera.go(goalCamera, time: 1.1); studio.jump(to: 1); night.jump(to: dayNightGoal ? 1 : 0)
            for i in actors.indices { actors[i].writing.jump(to: 1) }
            return
        }
        if calm {
            if t > 0.05 { studio.goal = 1; studio.time = 0.8; night.goal = dayNightGoal ? 1 : 0 }
        } else {
            if t > 0.25, camera.isStill || shotBooted == 0 { shotBooted = 1; camera.go(goalCamera, time: 2.6) }
            if t > 1.25, shotBooted == 1 { shotBooted = 2; studio.goal = 1; studio.time = 1.35; night.goal = dayNightGoal ? 1 : 0; night.time = 1.35 }
        }
        if now >= bootEnds { bootedAt = nil; shotBooted = 0; night.goal = dayNightGoal ? 1 : 0; camera.go(goalCamera, time: 1.1); for i in actors.indices { actors[i].writing.goal = 1 } }
    }
    private var shotBooted = 0
    private func bootLights(_ t: Double) -> [SIMD3<Float>] {
        let p = Float(calm ? min(t / 0.6, 1) * 1.4 : (t - 0.55) / 0.95 * 1.25)
        return (0..<16).map { i in
            let from = abs(Float(i < 8 ? i : 15 - i) + 0.5) / 8, x = simd_clamp((p - from) / 0.22, 0, 1), s = x * x * (3 - 2 * x)
            let lead = max(0, 1 - abs(p - from - 0.1) / 0.14) * (p < 1.2 ? 0.7 : 0)
            return bootLight * s * 0.95 + SIMD3(repeating: lead * 0.55) + bootLight * lead * 0.6
        }
    }


    private func startMotion() {
        guard !calm, motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1 / 60; motion.startDeviceMotionUpdates()
    }
    func rest(_ away: Bool) { if away { motion.stopDeviceMotionUpdates(); level = nil; last = nil } else { startMotion() } }
    private func readTilt(_ dt: Float) {
        guard let a = motion.deviceMotion?.attitude else { return }
        let now = SIMD2<Float>(Float(a.roll), Float(a.pitch)), base = level ?? now
        level = simd_mix(base, now, SIMD2(repeating: min(1, dt * 0.35)))
        let goal = simd_clamp((now - base) * 0.34, SIMD2(repeating: -0.10), SIMD2(repeating: 0.10))
        tilt = simd_mix(tilt, goal, SIMD2(repeating: min(1, dt * 9)))
    }


    func resize(aspect a: Float) { guard abs(a - aspect) > 0.001 else { return }; aspect = a; if bootedAt == nil { camera.jump(to: goalCamera) } else { camera.jump(to: (isAsking ? Shot.choice : Shot.bootStart).camera(at: focusX, aspect: a)) } }

    func shining(_ id: UUID) -> [SIMD3<Float>] { actors.first { $0.id == id }?.shown ?? [] }
    struct Picture { var scene: StageScene; var coasters: [StageCoaster]; var texts: [DiscText]; var seen: Set<Int>; var lively: Bool; var glowing: Bool }

    func picture(at now: CFTimeInterval) -> Picture {
        let dt = Float(min(max(now - (last ?? now), 0), 0.05)); last = now
        bootStep(now); readTilt(dt)
        switch shot { case .light, .lightAbove, .choice, .setup, .setupLow: roam.goal = 1; case .home, .homeLamp, .homeHigh, .settings: roam.goal = 0.35; default: roam.goal = 0 }
        loose.goal = isFlat ? 0 : 1
        if dialAt != focus, dial.value < 0.02 { dialAt = focus; dialGrow.jump(to: 0) }
        dial.goal = dialWanted && dialAt == focus ? 1 : 0; dialGrow.goal = dial.goal
        camera.step(dt); cut.step(dt); slide.step(dt); roam.step(dt); loose.step(dt); stepWalk(dt); night.step(dt); dusk.step(dt); studio.step(dt); dial.step(dt); dialGrow.step(dt); dialShare.step(dt)
        for i in 0..<3 { dialColour[i].step(dt) }
        if !calm, bootedAt == nil || isAsking { wander += dt }

        let film = filmPicture(now)
        var own = actors.map { lights($0.id, now) }, lean = SIMD3<Float>.zero
        if bootedAt == nil { for i in actors.indices { own[i] = actors[i].act.step(dt, rest: own[i], night: night.value); lean += actors[i].act.pose.lean * loose.value } }
        var s = StageScene(), c = film?.camera ?? camera.now
        let sway = SIMD2<Float>(sin(wander * 0.23) * 0.085, sin(wander * 0.17 + 1) * 0.022) * roam.value
        c.azimuth += (sway.x + tilt.x) * loose.value + walkX.value + lean.x; c.target.x += slide.value; c.distance *= 1 + lean.z
        c.elevation = simd_clamp(c.elevation + (sway.y - tilt.y * 0.6) * loose.value + walkY.value + lean.y, 0.12, .pi / 2 - 0.0002)
        s.camera = c; s.night = min(1, night.value + dusk.value * (1 - night.value)); s.studio = max(studio.value, 0.0); s.seconds = Float(now.truncatingRemainder(dividingBy: 1000))
        if let film { s.night = film.night; s.studio = film.studio; s.sweep = film.sweep; s.liquid = film.liquid } else if isAsking { s.night = dayNightGoal ? 1 : 0; s.cut = cut.value } else if let b = bootedAt, !calm { s.sweep = -1.7 + Float(now - b) * 1.75 }
        s.dialTop = dialTop; s.dial = dial.value; s.dialGrow = dialGrow.value; s.dialShare = dialShare.value; s.dialColour = SIMD3(dialColour[0].value, dialColour[1].value, dialColour[2].value)

        var lively = !(camera.isStill && slide.isStill && night.isStill && dusk.isStill && studio.isStill && dial.isStill && dialShare.isStill && dialGrow.isStill && roam.isStill && loose.isStill && walkX.isStill && walkY.isStill) || walkRun != 0 || bootedAt != nil
        var glowing = false
        var out: [StageCoaster] = [], texts: [DiscText] = []
        for i in actors.indices {
            actors[i].x.step(dt); actors[i].y.step(dt); lively = lively || !actors[i].x.isStill || !actors[i].y.isStill
            actors[i].twist.step(dt); actors[i].presence.step(dt); actors[i].writing.step(dt); actors[i].dip.step(dt)
            actors[i].roll.goal = calm || bootedAt != nil ? 0 : simd_clamp((camera.speed + slide.velocity - actors[i].x.velocity) * -0.00036, -0.30, 0.30) * loose.goal; actors[i].roll.step(dt)
            lively = lively || !(actors[i].twist.isStill && actors[i].presence.isStill && actors[i].writing.isStill && actors[i].dip.isStill && actors[i].roll.isStill) || actors[i].act.isBusy
            var goal = own[i]
            if let film { goal = i == filmFocus ? film.lights : Array(repeating: .zero, count: 16) } else if isAsking { goal = askingLights(calm ? 20 : now - asked) } else if let b = bootedAt, i == focus { let t = now - b, k = Float(simd_clamp((t - 1.75) / 0.6, 0, 1)), w = bootLights(t); goal = zip(w, goal).map { simd_mix($0, $1, SIMD3(repeating: k)) } } else if bootedAt != nil { goal = Array(repeating: .zero, count: 16) }
            let ease = min(1, dt * 22)
            for k in 0..<16 { let d = goal[k] - actors[i].shown[k]; if simd_length_squared(d) > 1e-8 { actors[i].shown[k] += d * ease; glowing = true } }
            let a = actors[i]; texts.append(a.text)
            if let film { if i == filmFocus { out.append(StageCoaster(x: a.x.value, y: a.y.value, twist: a.twist.value + film.twist, writing: film.writing, face: i, lights: a.shown)) }; continue }
            guard a.presence.value > 0.004 else { continue }
            let move = a.act.pose, side = SIMD2<Float>(cos(c.azimuth), sin(c.azimuth)) * move.push
            out.append(StageCoaster(x: a.x.value + side.x, y: a.y.value + side.y, twist: a.twist.value + a.roll.value + move.turn, presence: a.presence.value, writing: isAsking ? 0 : a.writing.value * max(0, 1 + move.writing) * simd_clamp(s.studio * 1.4, 0, 1), face: i, dip: simd_clamp(a.dip.value + move.dip, 0, 1.3), lights: a.shown))
        }
        if out.count > StageRenderer.mostCoasters {
            let near = out.indices.sorted { abs(out[$0].x - c.target.x) < abs(out[$1].x - c.target.x) }.prefix(StageRenderer.mostCoasters).sorted()
            out = near.map { out[$0] }
        }
        let alone = out.count == 1 || [.home, .homeLamp, .homeHigh].contains(shot) && slide.isStill && abs(camera.speed) < 1
        if film == nil, s.night > 0.5 || alone, let n = out.indices.max(by: { actors[out[$0].face].act.wave.light < actors[out[$1].face].act.wave.light }), case let wave = actors[out[n].face].act.wave, wave.light > 0 {
            out.swapAt(0, n)
            s.liquid = .wave(far: wave.far, light: Moves.tint(actors[out[0].face].act.waveRing, night: s.night) * (wave.light * out[0].presence * (0.7 + 0.3 * s.night)), night: s.night)
        }
        s.dialOn = out.firstIndex { $0.face == dialAt } ?? 0
        return Picture(scene: s, coasters: out, texts: texts, seen: Set(out.filter { $0.presence > 0.01 && $0.writing > 0.01 }.map(\.face)), lively: lively, glowing: glowing)
    }


    func spot(of n: Int? = nil, in size: CGSize) -> (centre: CGPoint, radius: CGFloat) {
        guard size.width > 0 else { return (.zero, 1) }
        let c = goalCamera, i = n ?? focus, x = actors.indices.contains(i) ? actors[i].x.goal : 0, y = actors.indices.contains(i) ? actors[i].y.goal : 0, a = Float(size.height / size.width)
        func point(_ p: SIMD3<Float>) -> CGPoint { let q = c.project(p, aspect: a); return CGPoint(x: CGFloat(q.x + 1) / 2 * size.width, y: CGFloat(1 - q.y) / 2 * size.height) }
        let m = point([x, y, 10]), b = c.basis().right, e = point([x + 55 * b.x, y + 55 * b.y, 10])
        return (m, hypot(e.x - m.x, e.y - m.y))
    }
}
