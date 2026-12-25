import CoasterKit
import SwiftUI

struct LookRing: View {
    let look: LightLook
    var size: CGFloat = 60
    var signed = false
    private static let air: CGFloat = 0.12
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        let still = calm || !(look.effect.moves || look.effect == .countdown || look.effect == .progress)
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still)) { t in
            let s = still ? 3.0 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 86400)
            Canvas { c, z in draw(&c, z, LightEngine.frame(look: look, at: s, share: share(s))) }.padding(-size * Self.air)
        }
        .overlay { if signed { sign.foregroundStyle(.white.opacity(0.78)) } }
        .frame(width: size, height: size)
    }
    @ViewBuilder private var sign: some View {
        if look.isLive { Image(systemName: LiveSign.live).font(.system(size: size * 0.17, weight: .semibold)) } else { Circle().frame(width: size * 0.11, height: size * 0.11) }
    }
    private func share(_ t: Double) -> Double {
        let p = (t / 7).truncatingRemainder(dividingBy: 1), up = min(p / 0.8, 1)
        return calm ? 0.65 : look.effect == .progress ? 0.08 + 0.92 * up : 1 - 0.95 * up
    }
    private func draw(_ c: inout GraphicsContext, _ z: CGSize, _ leds: [RingModel.LED]) {
        let m = CGPoint(x: z.width / 2, y: z.height / 2), r = size / 2, disc = r * 0.60
        for (i, l) in leds.enumerated() where l.level > 0 {
            let mix = Hue.light(l.hue, l.saturation), full = 34.6 / Double(mix.x + mix.y + mix.z)
            let k = pow(min(l.level * 255 / full, 1), 0.42), a = (Double(i) + 0.5) / 16 * 2 * .pi
            let p = CGPoint(x: m.x - sin(a) * disc * 1.06, y: m.y + cos(a) * disc * 1.06), w = r * 0.46
            let ink = Hue.ink(UInt8(truncatingIfNeeded: Int(l.hue * 256)), UInt8(clamping: Int(l.saturation * 255)))
            c.fill(Path(ellipseIn: CGRect(x: p.x - w, y: p.y - w, width: 2 * w, height: 2 * w)), with: .radialGradient(Gradient(stops: [.init(color: ink.opacity(0.95 * k), location: 0), .init(color: ink.opacity(0.62 * k), location: 0.30), .init(color: ink.opacity(0.22 * k), location: 0.60), .init(color: ink.opacity(0.07 * k), location: 0.80), .init(color: ink.opacity(0), location: 1)]), center: p, startRadius: 0, endRadius: w))
        }
        let round = Path(ellipseIn: CGRect(x: m.x - disc, y: m.y - disc, width: 2 * disc, height: 2 * disc))
        c.fill(round, with: .color(Color(white: 0.07)))
        c.stroke(round, with: .linearGradient(Gradient(colors: [Color(white: 0.92), Color(white: 0.45), Color(white: 0.78)]), startPoint: CGPoint(x: m.x, y: m.y - disc), endPoint: CGPoint(x: m.x, y: m.y + disc)), lineWidth: r * 0.075)
    }
}

extension LightLook {
    nonisolated var isLive: Bool { effect != .steady && effect != .dark }
}
struct LiveSign: View {
    static let live = "livephoto"
    @Environment(\.ink) private var ink
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) { One(live: true, word: "Live"); One(live: false, word: "Static") }
            .font(.system(.caption, weight: .medium)).foregroundStyle(ink.soft).dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityHidden(true)
    }
    private struct One: View {
        let live: Bool, word: String
        @ScaledMetric(relativeTo: .caption) private var room: CGFloat = 12
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Group { if live { Image(systemName: LiveSign.live).imageScale(.small) } else { Circle().frame(width: room * 7 / 12, height: room * 7 / 12) } }
                    .frame(width: room, height: room).alignmentGuide(.firstTextBaseline) { [room] d in d[VerticalAlignment.center] + room * 0.26 }
                Text(word)
            }
        }
    }
}

struct LookGallery<ID: Hashable>: View {
    struct Item { var id: ID, name: String, note: String, look: LightLook }
    let items: [Item]
    var chosen: ID?
    var signed = false
    var ring: CGFloat = 60
    let choose: (ID) -> Void
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 78

    var body: some View {
        let first = max(min((items.firstIndex { $0.id == chosen } ?? 0) - 2, items.count - 5), 0)
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { n, i in
                        let on = i.id == chosen
                        Button { choose(i.id) } label: {
                            VStack(spacing: 4) {
                                LookRing(look: i.look, size: ring, signed: signed).scaleEffect(calm ? 1 : on ? 1.10 : 0.92)
                                Text(i.name).font(.system(.footnote, weight: on ? .semibold : .regular)).foregroundStyle(on ? ink.full : ink.soft).multilineTextAlignment(.center).dynamicTypeSize(...DynamicTypeSize.accessibility1).lineLimit(2, reservesSpace: false).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(width: min(width * ring / 60, 120), alignment: .top).contentShape(.rect)
                        }
                        .buttonStyle(CardButton()).animation(calm ? .quick : .playful, value: on).pop(min(max(n - first, 0), 6))
                        .accessibilityElement(children: .ignore).accessibilityLabel(i.name).accessibilityValue(signed ? i.look.isLive ? "Live" : "Static" : "").accessibilityHint(i.note).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(.horizontal, 18)
            }
            .scrollBounceBehavior(.basedOnSize).scrollClipDisabled()
            .onChange(of: chosen, initial: true) { if let chosen { withAnimation(.settle) { reader.scrollTo(chosen, anchor: .center) } } }
        }
        .once()
    }
}
