import CoasterKit
import SwiftUI

struct SipLines: View {
    struct Sip: Hashable, Identifiable {
        var id: UInt64, date: Date
        var place: String?
        var count = 1
        var added: String?
        var ml = 0
    }
    struct Day: Equatable {
        var sips: [Sip], from: Date, to: Date, now: Date
        var next: Date?
        var total: Int { sips.reduce(0) { $0 + $1.count } }
    }
    struct Pick: Equatable { var line: Int, words: String }

    static let box = "sips"
    let day: Day, colours: [Color]
    var goal = Int.max
    @Binding var picked: Pick?
    var isSeen = true
    @Environment(\.ink) private var ink
    @Environment(\.scenePhase) private var phase
    @Environment(\.known) private var known
    @Environment(\.accessibilityReduceMotion) private var calm
    @GestureState private var held = false
    @State private var letGo: Task<Void, Never>?
    @State private var stir = Stir()
    @State private var moves = false

    private let height: CGFloat = 34

    var body: some View {
        GeometryReader { g in
            let row = Row(day, width: g.size.width), rim = 4 - g.frame(in: .named(Self.box)).minY
            VStack(spacing: 4) {
                Color.clear.frame(height: height).contentShape(.rect)
                    .overlay(alignment: .topLeading) { breath(row) }
                    .overlay(alignment: .topLeading) { lines(under: rim) }
                    .highPriorityGesture(DragGesture(minimumDistance: 8).updating($held) { _, on, _ in on = true }.onChanged { follow(row, to: $0.location.x) })
                hours(row)
            }
            .onAppear { stir.act = Act(day, row, ends, at: Stir.clock, calm: calm || known); wake(1.5) }
            .onChange(of: day) { old, new in turn(from: old, to: new, Row(new, width: g.size.width)) }
            .onChange(of: g.size.width) { let t = Stir.clock, young = stir.act.map { t < $0.wave + 0.2 } ?? true; stir.act = Act(day, Row(day, width: g.size.width), ends, at: t, calm: calm || !young); wake(1.5) }
            .onChange(of: colours) { stir.act?.dye(ends, at: Stir.clock); wake(1) }
            .onChange(of: picked) { old, new in stir.act?.light(new?.line, instead: old?.line, at: Stir.clock); wake(0.5) }
            .onChange(of: held) { if !held { release() } }
        }
        .frame(height: height + 18)
    }

    private func lines(under rim: CGFloat) -> some View {
        let above = max(28, 28 - rim), side: CGFloat = 28, moves = moves
        return TimelineView(.animation(paused: !moves)) { frame in
            let t = moves ? frame.date.timeIntervalSinceReferenceDate : .infinity
            Canvas { c, _ in
                c.translateBy(x: side, y: above)
                if let g = stir.ghost, t < g.since + 0.25 { c.drawLayer { l in l.opacity = min(max(1 - (t - g.since) / 0.25, 0), 1); paint(&l, g.act, .infinity, rim) } }
                if let a = stir.act { paint(&c, a, t, rim) }
            }
        }
        .padding(.top, -above).padding(.horizontal, -side).padding(.bottom, -28).allowsHitTesting(false)
    }
    private func breath(_ row: Row) -> some View {
        Breath(colour: colours.last ?? ink.full, height: height, on: isSeen && phase == .active && !calm && !row.lines.contains(row.now))
            .position(x: row.x(row.now), y: height / 2).animation(calm ? nil : .settle, value: row.now).allowsHitTesting(false)
    }

    private func wake(_ seconds: Double) {
        stir.until = max(stir.until, Stir.clock + seconds)
        guard !moves else { return }
        moves = true
        Task { while stir.until > Stir.clock { try? await Task.sleep(for: .seconds(stir.until - Stir.clock)) }; moves = false; stir.ghost = nil }
    }
    private func turn(from old: Day, to new: Day, _ row: Row) {
        let t = Stir.clock
        guard old.from == new.from, old.to == new.to, stir.act != nil else {
            if !calm, let act = stir.act { stir.ghost = (act, t) }
            stir.act = Act(new, row, ends, at: t + (calm ? 0 : 0.1), calm: calm); return wake(1.6)
        }
        if let long = stir.act?.change(to: new, row, won: old.total < goal && new.total >= goal, at: t, calm: calm) { wake(long) }
    }
    private var ends: (Color, Color) { (colours.first ?? ink.full, colours.last ?? ink.full) }

    private func hours(_ row: Row) -> some View {
        ZStack(alignment: .leading) {
            HStack { Text(clock(day.from)).opacity(row.x(row.now) < 62 ? 0 : 1); Spacer(); Text(clock(day.to)).opacity(row.x(row.now) > row.width - 62 ? 0 : 1) }.foregroundStyle(ink.soft)
            Text("Now").fontWeight(.semibold).foregroundStyle(ink.full).fixedSize().position(x: min(max(row.x(row.now), 14), row.width - 14), y: 7).animation(calm ? nil : .settle, value: row.now)
        }
        .font(.system(size: 11)).monospacedDigit().frame(height: 14)
    }
    private func clock(_ d: Date) -> String { Times.short(minute: Times.minute(of: d)) }

    private func shade(_ order: Int, _ head: Double, _ ends: (Color, Color)) -> Color {
        let i = Double(order), t = head <= i ? 1 : order == 0 ? max(1 - head, 0) : i / head, c = ends.0 == ends.1 ? ends.0 : ends.0.mix(with: ends.1, by: t)
        if t < 0.6 { return c.mix(with: .black, by: (0.6 - t) / 0.6 * (ink.night ? 0.34 : 0.22)) }
        return c.mix(with: .white, by: (t - 0.6) / 0.4 * (ink.night ? 0.42 : 0.12))
    }


    private func follow(_ row: Row, to x: CGFloat) {
        if !calm { stir.act?.hold(at: row.place(x), Stir.clock); wake(0.6) }
        read(row, at: x)
    }
    private func read(_ row: Row, at x: CGFloat) {
        letGo?.cancel()
        let sips = row.lines.enumerated().map { (line: $1, words: words(day.sips[$0])) }
        let next = row.next.flatMap { n in day.next.map { (line: n, words: "Next reminder at \(Times.clock($0))") } }
        guard let near = (sips + (next.map { [$0] } ?? [])).min(by: { abs(row.x($0.line) - x) < abs(row.x($1.line) - x) }) else { return }
        let new = Pick(line: near.line, words: near.words)
        if new != picked { Touch.tick(); withAnimation(.quick) { picked = new } }
    }
    private func words(_ s: Sip) -> String {
        if let a = s.added { return "\(a) at \(Times.clock(s.date))" + (s.ml > 0 ? ", \(Times.ml(s.ml))" : "") }
        return (s.count > 1 ? "\(s.count) sips" : "Sip") + " at \(Times.clock(s.date))" + (s.place.map { ", \($0)" } ?? "")
    }
    private func release() {
        letGo?.cancel()
        stir.act?.free(Stir.clock); wake(1.4)
        letGo = Task { try? await Task.sleep(for: .seconds(1.6)); if !Task.isCancelled { withAnimation(.settle) { picked = nil } } }
    }

    struct Row {
        let width: CGFloat, last: Int, now: Int, next: Int?, lines: [Int], thick: CGFloat
        private let step: Int, start: Int
        init(_ d: Day, width: CGFloat) {
            self.width = max(width, 1)
            let whole = max(d.to.timeIntervalSince(d.from) / 60, 60), most = max(Int(width / 4.4), 8)
            let step = [10, 15, 20, 30].first { Int((whole / Double($0)).rounded(.up)) <= most } ?? 60
            let last = max(Int((whole / Double(step)).rounded(.up)), 1)
            func line(_ t: Date) -> Int { min(max(Int((t.timeIntervalSince(d.from) / 60 / Double(step)).rounded(.down)), 0), last) }
            self.step = step; self.last = last; start = Times.minute(of: d.from); now = line(d.now)
            var at = [Int](repeating: 0, count: d.sips.count), free = last + 1
            for i in d.sips.indices.reversed() { at[i] = max(min(line(d.sips[i].date), free - 1), 0); free = at[i] }
            for i in at.indices.dropFirst() { at[i] = min(max(at[i], at[i - 1] + 1), last) }
            lines = at
            next = d.next.flatMap { n in n > d.now && n <= d.to ? max(line(n), line(d.now) + 1) : nil }.flatMap { $0 <= last ? $0 : nil }
            thick = min(max(self.width / CGFloat(last) * 0.72, 3), 5)
        }
        func x(_ i: Int) -> CGFloat { thick / 2 + (width - thick) * CGFloat(i) / CGFloat(last) }
        func x(at p: Double) -> CGFloat { thick / 2 + (width - thick) * CGFloat(p) / CGFloat(last) }
        func place(_ x: CGFloat) -> Double { Double((x - thick / 2) / max(width - thick, 1)) * Double(last) }
        func isHour(_ i: Int) -> Bool { (start + i * step) % 60 == 0 }
    }
}

private final class Stir {
    var act: Act?
    var ghost: (act: Act, since: Double)?
    var until = 0.0
    static var clock: Double { Date.now.timeIntervalSinceReferenceDate }
}

private struct Sprung {
    private(set) var from: Double, to: Double
    private var speed = 0.0, since = 0.0, spring = Spring(duration: 0.4, bounce: 0)
    init(_ v: Double) { from = v; to = v }
    func at(_ t: Double) -> Double {
        let s = t - since
        return s <= 0 ? from : s > 3 ? to : spring.value(fromValue: from, toValue: to, initialVelocity: speed, time: s)
    }
    mutating func go(_ v: Double, at t: Double, after wait: Double = 0, _ duration: Double, _ bounce: Double = 0) {
        let s = t - since, here = at(t)
        speed = s <= 0 || s > 3 || wait > 0 ? 0 : spring.velocity(fromValue: from, toValue: to, initialVelocity: speed, time: s)
        from = here; to = v; since = t + wait; spring = Spring(duration: duration, bounce: bounce)
    }
}

private struct Act {
    struct Stand { var line: Sprung, up: Sprung, order: Int }
    struct Ring { var line: Double, at: Double, force: Double }
    static let sweep = 0.42, wait = 0.16, fall = 0.38

    var row: SipLines.Row
    var wave: Double
    var sips: [UInt64: Stand] = [:]
    var sunk: [Stand] = []
    var now: Sprung, next: Sprung, outline = Sprung(0)
    var head: Sprung
    var rings: [Ring] = [], drop: (to: Double, at: Double)?
    var cheer: Double?
    var finger = 0.0, press = Sprung(0), dim = Sprung(0), lit: [Int: Sprung] = [:]
    private var dye: (from: (Color, Color), to: (Color, Color), since: Double)

    init(_ d: SipLines.Day, _ row: SipLines.Row, _ ends: (Color, Color), at t: Double, calm: Bool) {
        self.row = row; wave = calm ? -.infinity : t + 0.16; dye = (ends, ends, -.infinity)
        now = Sprung(Double(row.now)); next = Sprung(Double(row.next ?? 0)); head = Sprung(Double(max(d.sips.count - 1, 0)))
        for (i, s) in d.sips.enumerated() {
            var up = Sprung(calm ? 1 : 0)
            if !calm { up.go(1, at: t, after: 0.20 + Self.sweep * Double(row.lines[i]) / Double(row.last), 0.42, 0.38) }
            sips[s.id] = Stand(line: Sprung(Double(row.lines[i])), up: up, order: i)
        }
        if row.next != nil { if calm { outline = Sprung(1) } else { outline.go(1, at: t, after: 0.66, 0.32, 0.25) } }
    }

    mutating func change(to d: SipLines.Day, _ new: SipLines.Row, won: Bool, at t: Double, calm: Bool) -> Double? {
        let count = d.sips.count, latest = Double(max(count - 1, 0))
        var long = 0.0, came: [Int] = [], gone = sips
        for s in d.sips { gone[s.id] = nil }
        for (i, s) in d.sips.enumerated() where sips[s.id] == nil {
            if let twin = gone.first(where: { abs($0.value.line.to - Double(new.lines[i])) < 0.5 }) { sips[s.id] = twin.value; sips[twin.key] = nil; gone[twin.key] = nil } else { came.append(i) }
        }
        let isNow = gone.isEmpty && came.count == 1 && came[0] == count - 1 && d.now.timeIntervalSince(d.sips[count - 1].date) < 90, falls = isNow && !calm
        let land = falls ? Self.wait + Self.fall : 0
        row = new; rings.removeAll { t > $0.at + 2 }; sunk.removeAll { $0.up.at(t) < 0.01 }

        for (i, s) in d.sips.enumerated() {
            guard var one = sips[s.id] else { continue }
            let line = Double(new.lines[i]); one.order = i
            if one.line.to != line { if calm { one.line = Sprung(line) } else { one.line.go(line, at: t, after: max(land - 0.1, 0), 0.45, 0.12) }; long = max(long, land + 0.8) }
            sips[s.id] = one
        }
        for (n, i) in came.enumerated() {
            var up = Sprung(0); up.go(1, at: t, after: falls ? land : calm ? 0 : 0.1 + 0.05 * Double(min(n, 8)), calm ? 0.3 : 0.5, calm ? 0 : 0.42)
            sips[d.sips[i].id] = Stand(line: Sprung(Double(new.lines[i])), up: up, order: i); long = max(long, land + 1.3)
        }
        if !calm, let i = came.last {
            let stood = falls ? land : 0.22 + 0.05 * Double(min(came.count - 1, 8))
            rings.append(Ring(line: Double(new.lines[i]), at: t + stood, force: falls ? 1 : 0.5)); long = max(long, stood + 1.1)
            drop = falls ? (Double(new.lines[i]), t + Self.wait) : nil
        }
        if !gone.isEmpty, came.isEmpty { drop = nil; cheer = nil; rings.removeAll { $0.at > t } }
        if won { cheer = t + (calm ? 0.3 : land + 0.15); long = max(long, land + 1.3) }
        for (id, one) in gone { var one = one; one.up.go(0, at: t, 0.4); sunk.append(one); sips[id] = nil; long = max(long, 0.8) }

        if head.to != latest { head.go(latest, at: t, after: land, 0.45); long = max(long, land + 0.8) }
        if now.to != Double(new.now) { if calm { now = Sprung(Double(new.now)) } else { now.go(Double(new.now), at: t, 0.55) }; long = max(long, 0.9) }
        if let n = new.next.map(Double.init) {
            if outline.to == 0 { next = Sprung(n); outline.go(1, at: t, after: falls ? land + 0.2 : 0, 0.34, calm ? 0 : 0.25); long = max(long, land + 0.9) }
            else if next.to != n { if calm { next = Sprung(n) } else { next.go(n, at: t, after: falls ? land + 0.1 : 0, 0.5, 0.12) }; long = max(long, land + 1) }
        } else if outline.to != 0 { outline.go(0, at: t, 0.3); long = max(long, 0.6) }
        return long > 0 ? long : nil
    }


    mutating func hold(at p: Double, _ t: Double) { finger = p; if press.to != 1 { press.go(1, at: t, 0.26, 0.10) } }
    mutating func free(_ t: Double) { if press.to != 0 { press.go(0, at: t, 0.66, 0.40) } }
    mutating func light(_ line: Int?, instead old: Int?, at t: Double) {
        lit = lit.filter { $0.value.to > 0 || $0.value.at(t) > 0.01 }
        if let old { lit[old, default: Sprung(1)].go(0, at: t, 0.3) }
        if let line { lit[line, default: Sprung(0)].go(1, at: t, 0.3) }
        dim.go(line == nil ? 0 : 1, at: t, line == nil ? 0.55 : 0.32)
    }
    mutating func dye(_ new: (Color, Color), at t: Double) { dye = (ends(t), new, t) }
    func ends(_ t: Double) -> (Color, Color) {
        let p = min(max((t - dye.since) / 0.9, 0), 1); if p >= 1 { return dye.to }
        let k = p * p * (3 - 2 * p); return (dye.from.0.mix(with: dye.to.0, by: k), dye.from.1.mix(with: dye.to.1, by: k))
    }


    func cheers(_ p: Double, _ t: Double, calm: Bool) -> Double {
        guard let cheer else { return 0 }
        let s = t - cheer - (calm ? 0 : p / Double(row.last) * 0.55), up = calm ? 0.3 : 0.1, down = calm ? 0.5 : 0.35, at = calm ? s - up : s
        return at <= -up || at >= down ? 0 : 0.5 + 0.5 * cos(at / (at < 0 ? up : down) * .pi)
    }

    func rise(_ p: Double, _ t: Double) -> (up: Double, crest: Double) {
        let s = t - wave - p / Double(row.last) * Self.sweep
        if s <= 0 { return (0, 0) }; if s >= 0.32 { return (1, 0) }
        let a = min(s / 0.18, 1), b = sin(s / 0.32 * .pi); return (a * a * (3 - 2 * a), b * b)
    }
    func swell(_ p: Double, _ force: Double) -> Double { let d = abs(p - finger); return d >= 5.5 ? 0 : force * (0.5 + 0.5 * cos(d / 5.5 * .pi)) }
    func ripple(_ p: Double, _ t: Double) -> Double {
        var sum = 0.0
        for r in rings { let d = abs(p - r.line), s = t - r.at - d / 42; if s > 0, s < 1, d < 24 { sum += r.force * 1.92 * exp(-d / 7 - 7 * s) * sin(s / 0.44 * 2 * .pi) } }
        return sum
    }
}

extension SipLines {
    private struct Bar { var rect: CGRect, colour: Color, alpha: Double, strong: Double }

    private func paint(_ c: inout GraphicsContext, _ a: Act, _ t: Double, _ rim: CGFloat) {
        let row = a.row, tall = Double(height), night = ink.night, ends = a.ends(t), bright = ends.1, head = a.head.at(t), force = a.press.at(t), dim = a.dim.at(t)
        func bar(_ p: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: row.x(at: p) - w / 2, y: (tall - h) / 2, width: w, height: max(h, 0)) }

        var free = [Double](repeating: 1, count: row.last + 1)
        func cover(_ p: Double, _ k: Double) {
            let i = Int(p.rounded(.down)), f = p - Double(i)
            if free.indices.contains(i) { free[i] *= 1 - k * (1 - f) }
            if f > 0, free.indices.contains(i + 1) { free[i + 1] *= 1 - k * f }
        }

        let all = (Array(a.sips.values) + a.sunk).sorted { $0.order < $1.order }
        var bars: [Bar] = []
        for s in all {
            let p = s.line.at(t), up = s.up.at(t); guard up > 0.002 else { continue }
            let own = a.lit[Int(p.rounded())]?.at(t) ?? 0, big = calm ? 0 : max(own, a.swell(p, force)), low = tall * 0.17, full = tall * 0.82
            let cheer = a.cheers(p, t, calm: calm), grown = calm ? full : (low + (full - low) * up) * (1 + 0.2 * max(big, cheer)) + tall * 0.10 * a.ripple(p, t)
            let shown = min(calm ? up : up * 5, 1), newest = max(1 - abs(Double(s.order) - head), 0)
            cover(p, min(up * 4, 1))
            bars.append(Bar(rect: bar(p, Double(row.thick) + 1.5 * big, grown), colour: shade(s.order, head, ends).mix(with: bright, by: cheer).mix(with: .white, by: cheer * (night ? 0.45 : 0.12)), alpha: shown * (1 - 0.62 * dim * (1 - own)), strong: max(newest, own, cheer)))
        }
        let next = a.next.at(t), outline = a.outline.at(t); cover(next, min(max(outline, 0), 1))
        let now = a.now.at(t), at = min(max(Int(now.rounded(.down)), 0), row.last), part = now - Double(at)
        let open = free[at] * (1 - part) + (at < row.last ? free[at + 1] * part : 0); cover(now, 1)

        for i in 0...row.last where free[i] > 0.01 {
            let p = Double(i), r = a.rise(p, t); guard r.up > 0 else { continue }
            let big = a.swell(p, force), ring = a.ripple(p, t), rest = row.isHour(i) ? 0.30 : 0.17
            let h = tall * (rest * r.up + 0.24 * r.crest + 0.40 * big + 0.26 * ring), clear = p < now ? (night ? 0.42 : 0.36) : (night ? 0.16 : 0.13)
            let line = bar(p, 1.3 + 0.7 * big, max(h, 1)), path = Path(roundedRect: line, cornerRadius: line.width / 2), seen = free[i] * r.up
            c.fill(path, with: .color(ink.full.opacity((clear + (0.62 - clear) * 0.6 * big) * seen)))
            if ring > 0.02 { c.fill(path, with: .color(bright.opacity(min(ring * 0.9, 0.8) * seen))) }
        }
        if open > 0.01 {
            let r = a.rise(now, t), line = bar(now, 1.5 + 0.7 * a.swell(now, force), tall * r.up)
            c.fill(Path(roundedRect: line, cornerRadius: line.width / 2), with: .color(ink.full.opacity(open * r.up)))
        }
        if outline > 0.01 {
            let own = row.next.flatMap { a.lit[$0]?.at(t) } ?? 0, k = calm ? 1 : 0.4 + 0.6 * outline, seen = min(outline, 1)
            let line = bar(next, 5.5, tall * (0.56 * k + 0.20 * a.swell(next, force) + 0.08 * a.ripple(next, t))), path = Path(roundedRect: line.insetBy(dx: 0.6, dy: 0.6), cornerRadius: 2.2)
            if own > 0.01 { c.fill(path, with: .color(bright.opacity(0.35 * own * seen))) }
            c.stroke(path, with: .color(bright.opacity(0.9 * seen)), lineWidth: 1.2)
        }

        func glow(_ radius: CGFloat, _ light: @escaping (Bar) -> Double) {
            c.drawLayer { l in
                l.addFilter(.blur(radius: radius))
                for b in bars { let k = light(b) * b.alpha; if k > 0.01 { l.fill(Path(roundedRect: b.rect.insetBy(dx: -2, dy: -2), cornerRadius: b.rect.width / 2 + 2), with: .color(b.colour.opacity(k))) } }
            }
        }
        if !bars.isEmpty { glow(6) { (1 - $0.strong) * (night ? 0.6 : 0.25) }; glow(9) { $0.strong * (night ? 1 : 0.55) } }
        for b in bars {
            let paint = Gradient(colors: [b.colour.mix(with: .white, by: 0.38).opacity(b.alpha), b.colour.opacity(b.alpha), b.colour.mix(with: .white, by: 0.12).opacity(b.alpha)])
            c.fill(Path(roundedRect: b.rect, cornerRadius: b.rect.width / 2), with: .linearGradient(paint, startPoint: CGPoint(x: b.rect.midX, y: b.rect.minY), endPoint: CGPoint(x: b.rect.midX, y: b.rect.maxY)))
        }
        if let d = a.drop { fall(&c, t - d.at, x: row.x(at: d.to), from: rim, to: CGFloat(tall / 2), bright) }
    }

    private func fall(_ c: inout GraphicsContext, _ s: Double, x: CGFloat, from a: CGFloat, to b: CGFloat, _ colour: Color) {
        let u = s / Act.fall, full = min(max(1 + s / Act.wait, 0), 1)
        guard full > 0, u < 1.2 else { return }
        func spot(_ u: Double) -> CGPoint { let u = min(max(u, 0), 1); return CGPoint(x: x, y: a + (b - a) * u * u) }
        func dot(_ p: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        let k = full * full * (3 - 2 * full) * min((1.2 - u) / 0.2, 1), here = spot(u)
        c.drawLayer { l in l.addFilter(.blur(radius: 7)); l.fill(dot(here, 8 * k), with: .color(colour.opacity((ink.night ? 0.95 : 0.6) * k))) }
        let trail = colour.mix(with: .white, by: 0.25)
        for j in (1...20).reversed() { let s = 1 - Double(j) / 21; c.fill(dot(spot(u - Double(j) * 0.012), 3 * s), with: .color(trail.opacity(0.20 * s * k))) }
        c.fill(dot(here, 3.4 * k), with: .color(colour.mix(with: .white, by: ink.night ? 0.72 : 0.35).opacity(k)))
    }
}

private struct Breath: View {
    let colour: Color, height: CGFloat, on: Bool
    @State private var since = Date.now
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !on)) { frame in
            let s = frame.date.timeIntervalSince(since) - 1.2
            Capsule().fill(colour).frame(width: 2.5, height: height)
                .background { Capsule().fill(colour).padding(-2).blur(radius: 6) }
                .opacity(on && s > 0 ? 0.30 - 0.30 * cos(s / 4 * 2 * .pi) : 0)
        }
        .animation(.easeOut(duration: 0.4), value: on).onChange(of: on) { since = .now }
    }
}
