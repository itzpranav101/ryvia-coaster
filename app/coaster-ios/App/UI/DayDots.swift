import SwiftUI

struct DayDots: View {
    struct Dot: Hashable { var date: Date; var hue: UInt8? }
    var dots: [Dot]
    var from: Date, to: Date
    var height: CGFloat = 28
    var coloured = false
    var order = 0, card = 0
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.known) private var known
    @State private var risen = 0.0

    var body: some View {
        Lines(dots: dots, from: from, to: to, coloured: coloured, ink: ink, risen: calm || known ? 1 : risen)
            .frame(height: height).accessibilityHidden(true)
            .onAppear { withAnimation(.easeOut(duration: 0.45).delay(0.12 + Double(min(card, 5)) * 0.035 + Double(min(order, 8)) * 0.03)) { risen = 1 } }
    }
}
private struct Lines: View, Animatable {
    let dots: [DayDots.Dot], from: Date, to: Date, coloured: Bool, ink: Ink
    var risen: Double
    nonisolated var animatableData: Double { get { risen } set { risen = newValue } }
    var body: some View {
        let ink = ink, risen = risen, coloured = coloured, dots = dots, from = from, to = to
        Canvas { c, size in
            let r: CGFloat = 1.6, w = size.width - 2 * r, near = min(4.6, w / CGFloat(max(dots.count - 1, 1)))
            let shares = dots.map { min(max($0.date.timeIntervalSince(from) / max(to.timeIntervalSince(from), 1), 0), 1) }
            var places = shares.map { r + CGFloat($0) * w }
            for i in places.indices.dropFirst() { places[i] = max(places[i], places[i - 1] + near) }
            var edge = r + w
            for i in places.indices.reversed() { places[i] = min(places[i], edge); edge = places[i] - near }
            for (d, (share, x)) in zip(dots, zip(shares, places)) {
                let up = min(max(risen * 1.9 - Double(share) * 0.9, 0), 1), over = up + sin(up * .pi) * 0.18, h = size.height * 0.56 * CGFloat(over)
                let colour = coloured ? d.hue.map { Hue.ink($0, night: ink.night) } ?? ink.soft : ink.full
                c.fill(Path(roundedRect: CGRect(x: x - r, y: (size.height - h) / 2, width: 2 * r, height: h), cornerRadius: r), with: .color(colour.opacity(up)))
            }
        }
    }
}
