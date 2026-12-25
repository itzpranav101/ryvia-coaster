import CoasterKit
import SwiftUI

struct LampPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    #if DEBUG
    @State private var ideas = ProcessInfo.processInfo.environment["COASTER_SHOW"]?.contains("lamp-ideas") == true
    #else
    @State private var ideas = false
    #endif
    let coaster: Coaster

    var body: some View {
        LowerPart {
            light(coaster).once()
            buttons(coaster).padding(.top, 20)
        }
    }

    private func light(_ c: Coaster) -> some View {
        let l = c.lampLook, all = LookIdea.lamps(at: Times.minute(of: model.now)), big = size.isAccessibilitySize
        return ZStack {
            if ideas {
                VStack(alignment: .leading, spacing: 10) {
                LiveSign()
                LookGallery(items: all.map { .init(id: $0.name, name: $0.name, note: $0.note, look: $0.look) }, chosen: all.first { $0.look == l }?.name, signed: true, ring: 76) { n in
                    if let i = all.first(where: { $0.name == n }) { Touch.settle(); c.changeLamp(flowing: true) { $0 = i.look } }
                }
                .frame(height: big ? 180 : 134).padding(.horizontal, -28)
                }
                .transition(.swap(1))
            } else {
                VStack(spacing: 18) {
                    ColourDrops(look: l) { h, s in c.changeLamp { $0.paint(h, s) } }
                    LampTube(look: l, colours: c.glow.isEmpty ? [(l.hue, l.saturation)] : c.glow) { v in c.changeLamp { $0.level = v } }.arrive(1)
                }
                .transition(.swap(-1))
            }
        }
        .frame(maxWidth: .infinity).frame(height: big ? 216 : 164)
    }

    @ViewBuilder private func buttons(_ c: Coaster) -> some View {
        let big = size.isAccessibilitySize, row = big ? AnyLayout(VStackLayout(spacing: Measure.gap)) : AnyLayout(HStackLayout(spacing: Measure.gap))
        row {
            Button { Touch.tick(); withAnimation(.settle) { ideas.toggle() } } label: { HStack(spacing: 9) { Image(systemName: ideas ? "paintpalette.fill" : "lightbulb.max.fill").imageScale(.medium); Text(ideas ? "Colours" : "Ideas") }.contentTransition(.opacity) }
                .buttonStyle(GlassButton(wide: true, tall: true)).frame(maxWidth: big ? .infinity : 142)
                .accessibilityHint(ideas ? "Shows colour and brightness" : "Shows ready-made lights").arrive(2)
            Button(c.isRinging ? "Stop the ringing" : "Exit lamp mode") { if c.isRinging { model.press(c) } else if c.lampOn { model.toggleLamp(c) } }.buttonStyle(GlassButton(chosen: c.isRinging, wide: true, tall: true)).arrive(2)
        }
        .disabled(!c.canChange).opacity(c.canChange ? 1 : 0.45)
    }
}

private struct ColourDrops: View {
    let look: LightLook
    let changed: (UInt8, UInt8) -> Void
    @State private var every = false
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    private static let colours: [(UInt8, UInt8)] = [(20, 125), (22, 235), (246, 215), (196, 225), (154, 230), (118, 220)]

    var body: some View {
        let own = !Self.colours.contains { $0.0 == look.hue && $0.1 == look.saturation } || look.effect == .rainbow
        HStack(spacing: 0) {
            if every { ColourStrip(hue: look.hue, saturation: look.saturation, changed: changed).padding(.trailing, 6).transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing))) } else {
                ForEach(Array(Self.colours.enumerated()), id: \.element.0) { i, one in
                    let (h, s) = one
                    let on = !own && h == look.hue && s == look.saturation, p = Hue.ink(h, s)
                    Button { Touch.settle(); changed(h, s) } label: {
                        Circle().fill(RadialGradient(colors: [p.mix(with: .white, by: 0.45), p.mix(with: .white, by: 0.20), p], center: UnitPoint(x: 0.42, y: 0.36), startRadius: 0, endRadius: 25))
                            .modifier(Drop(on: on, glow: p))
                    }
                    .buttonStyle(BareButton()).accessibilityLabel(Hue.name(h, s)).accessibilityAddTraits(on ? .isSelected : []).pop(i)
                }
                .transition(.opacity)
            }
            Button { Touch.tick(); withAnimation(.settle) { every.toggle() } } label: {
                Circle().fill(AngularGradient(colors: (0...8).map { Hue.ink(UInt8(truncatingIfNeeded: $0 * 32), 215) }, center: .center))
                    .overlay { Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: 17)) }
                    .overlay { if every { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.black.opacity(0.7)) } }
                    .modifier(Drop(on: own && !every, glow: .clear))
            }
            .buttonStyle(BareButton()).frame(maxWidth: every ? 52 : .infinity).accessibilityLabel(every ? "Fewer colours" : "Every colour").pop(6)
        }
        .frame(height: 50)
        .background { ring(own ? Self.colours.count : Self.colours.firstIndex { $0.0 == look.hue && $0.1 == look.saturation } ?? 0) }
    }
    private func ring(_ i: Int) -> some View {
        GeometryReader { g in
            Circle().strokeBorder(.white, lineWidth: 2.5).frame(width: 48, height: 48).pop(i).position(x: g.size.width / CGFloat(Self.colours.count + 1) * (CGFloat(i) + 0.5), y: g.size.height / 2)
                .animation(calm ? nil : .spring(duration: 0.46, bounce: 0.28), value: i)
        }
        .opacity(every ? 0 : 1).allowsHitTesting(false)
    }
    private struct Drop: ViewModifier {
        let on: Bool, glow: Color
        @Environment(\.accessibilityReduceMotion) private var calm
        func body(content: Content) -> some View {
            content.frame(width: on && !calm ? 34 : 38, height: on && !calm ? 34 : 38).shadow(color: glow.opacity(on ? 0.9 : 0.45), radius: on ? 14 : 8)
                .frame(maxWidth: .infinity, minHeight: 50).contentShape(.rect).animation(.playful, value: on)
        }
    }
}

private struct LampTube: View {
    let look: LightLook, colours: [(hue: UInt8, saturation: UInt8)]
    let changed: (UInt8) -> Void
    @State private var held = false
    @State private var from: Double?
    @State private var filled = 0.0
    @State private var taken = false
    @Environment(\.stands) private var stands
    @Environment(\.accessibilityReduceMotion) private var calm
    private static func shades(_ c: Color) -> [Color] {
        (0...8).map { i in let t = Double(i) / 4 - 1; return t < 0 ? c.mix(with: .black, by: 0.36 * t * t) : c.mix(with: .white, by: 0.48 * t * t) }
    }
    @Environment(\.ink) private var ink

    var body: some View {
        let share = Double(look.level) / 100, paint = colours.map { Hue.ink($0.hue, $0.saturation) }, a = paint[0], b = paint.last!
        GeometryReader { g in
            let h = g.size.height, w = h + (g.size.width - h) * max(share - 0.05, 0) / 0.95 * (calm || stands ? 1 : filled) + (taken ? 0.01 : 0)
            ZStack(alignment: .leading) {
                Capsule(style: .circular).fill(.white.opacity(0.09)).overlay { Capsule(style: .circular).strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75) }
                Capsule(style: .circular).fill(LinearGradient(colors: paint.count > 1 ? paint : Self.shades(a), startPoint: .leading, endPoint: .trailing))
                    .overlay { Capsule(style: .circular).fill(LinearGradient(stops: [.init(color: .white.opacity(0.28), location: 0), .init(color: .white.opacity(0.06), location: 0.42), .init(color: .black.opacity(0.12), location: 1)], startPoint: .top, endPoint: .bottom)).blendMode(.softLight) }
                    .frame(width: w).shadow(color: b.opacity(0.30 + 0.50 * share), radius: 10 + 16 * share)
                Image(systemName: share > 0.5 ? "sun.max.fill" : "sun.min.fill").font(.system(size: 21, weight: .medium)).foregroundStyle(.black.opacity(0.55)).contentTransition(.symbolEffect(.replace)).frame(width: h, height: h)
            }
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if !taken { taken = true }
                if from == nil { from = abs(v.startLocation.x - w) < h ? share : nil; if from == nil { from = min(max(0.05 + 0.95 * (v.startLocation.x - h / 2) / (g.size.width - h), 0.05), 1) }; Touch.prepare(); withAnimation(.playful) { held = true } }
                let n = UInt8((min(max(from! + 0.95 * v.translation.width / (g.size.width - h), 0.05), 1) * 100).rounded())
                if n != look.level { if n == 100 || n == 5 { Touch.tick() }; changed(n) }
            }.onEnded { _ in from = nil; withAnimation(.playful) { held = false } })
        }
        .frame(height: 60).scaleEffect(x: held && !calm ? 1.012 : 1, y: held && !calm ? 1.10 : 1)
        .onAppear { withAnimation(.spring(duration: 0.65, bounce: 0.10).delay(0.10)) { filled = 1 } }
        .accessibilityElement().accessibilityLabel("Brightness").accessibilityValue("\(look.level) percent")
        .accessibilityAdjustableAction { d in changed(UInt8(min(max(Int(look.level) + (d == .increment ? 10 : -10), 5), 100))) }
    }
}

struct LampRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var calm
    private static let fall: [Gradient.Stop] = (0...24).map { i in
        let r = Double(i) / 24, up = min(max((r - 0.24) / 0.22, 0), 1)
        return .init(color: .white.opacity(up * up * (3 - 2 * up) * exp(-pow(max(r - 0.34, 0) / 0.34, 2))), location: r)
    }
    var body: some View {
        let on = model.isLampMode, id = model.selected?.id
        GeometryReader { g in
            let r = g.size.height * 0.60
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !on)) { _ in
                AngularGradient(colors: Self.walls(id.map(model.director.shining) ?? []), center: .center, angle: .degrees(90 + 11.25 + 23)).frame(width: 2 * r, height: 2 * r)
            }
            .mask { RadialGradient(stops: Self.fall, center: .center, startRadius: 0, endRadius: r) }
            .scaleEffect(x: 1, y: 0.86).scaleEffect(on || calm ? 1 : 0.55).position(x: g.size.width / 2, y: g.size.height * 0.45)
        }
        .blendMode(.plusLighter).opacity(on ? 0.42 : 0)
        .animation(.easeOut(duration: on ? 0.8 : 0.45), value: on).ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
    private static func walls(_ leds: [SIMD3<Float>]) -> [Color] {
        let n = leds.count; guard n > 0 else { return [.clear, .clear] }
        func up(_ x: Float) -> Double { Double(pow(min(max(x, 0), 1), 1 / 2.2)) }
        func wall(_ i: Int) -> Color {
            let near: SIMD3<Float> = leds[(i + 1) % n] + leds[(i + n - 1) % n], far: SIMD3<Float> = leds[(i + 2) % n] + leds[(i + n - 2) % n]
            var v: SIMD3<Float> = leds[i % n] * 0.28; v += near * 0.22; v += far * 0.14
            return Color(.sRGB, red: up(v.x), green: up(v.y), blue: up(v.z))
        }
        return (0...n).map(wall)
    }
}

extension LightLook {
    mutating func paint(_ h: UInt8, _ s: UInt8) {
        if effect == .rainbow { effect = .steady }
        hue = h; saturation = s
        if effect.hasTwoColours { hue2 = h < 60 ? h &- 34 : h &+ 34 }
    }
}
