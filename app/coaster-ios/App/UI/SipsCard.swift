import CoasterKit
import SwiftUI

extension View {
    func glassCard(_ radius: CGFloat = Measure.card, round: Bool = false, chosen: Bool = false) -> some View { modifier(GlassCard(radius: radius, round: round, chosen: chosen)) }
}
private struct GlassCard: ViewModifier {
    let radius: CGFloat, round: Bool, chosen: Bool
    @Environment(\.ink) private var ink
    @Environment(\.pressed) private var pressed
    @Environment(\.onSheet) private var flat
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceTransparency) private var solid
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: round ? .circular : .continuous), night = ink.night
        content
            .background { pane(shape, night).animation(pressed ? .press(true) : .easeOut(duration: 0.30), value: pressed) }
            .overlay { rim(shape, night).allowsHitTesting(false) }
            .contentShape(shape)
    }
    @ViewBuilder private func pane(_ shape: RoundedRectangle, _ night: Bool) -> some View {
        if flat { shape.fill(ink.full.opacity((night ? 0.09 : 0.055) + (pressed ? 0.05 : 0))) } else {
            Under(shape: shape, night: night, press: pressed ? 1 : 0)
            if solid { shape.fill(night ? Color(white: 0.13) : .white) } else {
                shape.fill(.ultraThinMaterial)
                if night { shape.fill(.black.opacity(0.28)) }
                shape.fill(LinearGradient(colors: [.white.opacity(night ? 0.10 : 0.80), .white.opacity(night ? 0.03 : 0.62)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            shape.fill((night ? Color.white.opacity(0.09) : Color.black.opacity(0.05)).opacity(pressed ? 1 : 0))
        }
    }
    @ViewBuilder private func rim(_ shape: RoundedRectangle, _ night: Bool) -> some View {
        let thin = 2 / max(scale, 1)
        if flat { shape.strokeBorder(ink.full.opacity(chosen ? 0 : night ? 0.10 : 0.05), lineWidth: thin) }
        else if chosen { shape.strokeBorder(LinearGradient(colors: [ink.page.opacity(0.22), ink.page.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: thin) }
        else {
            shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(night ? 0.38 : 1), location: 0), .init(color: .white.opacity(night ? 0.10 : 0.75), location: 0.35), .init(color: .white.opacity(night ? 0.14 : 0.85), location: 1)], startPoint: .top, endPoint: .bottom), lineWidth: thin)
        }
    }
}
private struct Under: View, Animatable {
    let shape: RoundedRectangle, night: Bool
    var press: Double
    nonisolated var animatableData: Double { get { press } set { press = newValue } }
    private static let room: CGFloat = 52
    var body: some View {
        let shape = shape, room = Self.room, soft = (night ? 0.50 : 0.10) * (1 - 0.4 * press), fine = night ? 0.35 : 0.08, down = 13 - 6 * press
        Canvas { c, size in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: room, dy: room)
            c.clip(to: shape.path(in: r), options: .inverse)
            c.drawLayer { l in l.addFilter(.blur(radius: 12)); l.fill(shape.inset(by: 10).path(in: r.offsetBy(dx: 0, dy: down)), with: .color(.black.opacity(soft))) }
            c.drawLayer { l in l.addFilter(.blur(radius: 1.5)); l.fill(shape.path(in: r.offsetBy(dx: 0, dy: 1)), with: .color(.black.opacity(fine))) }
        }
        .padding(-room).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SipsCard: View {
    let day: SipLines.Day, goal: Int
    var state: String?
    let sentence: String
    let glow: [(hue: UInt8, saturation: UInt8)]
    var isSeen = true
    var corner = false
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.dynamicTypeSize) private var size
    @State private var picked: SipLines.Pick?
    @State private var fresh = false
    @State private var thanks: Task<Void, Never>?
    @State private var shown: Face?
    @State private var latest: Face?
    @State private var falls = false

    private struct Face: Equatable { var sips: Int, state: String?, sentence: String }
    private var face: Face { Face(sips: sips, state: state, sentence: sentence) }
    private var sips: Int { day.total }
    private func words(_ f: Face) -> String { picked?.words ?? (fresh ? corner ? "Sip counted. Took two?" : day.next == nil ? "Sip counted" : "Sip counted. Countdown starts over" : f.sentence) }
    private var colours: [Color] { glow.isEmpty ? [ink.full.opacity(0.75)] : glow.map { Hue.ink($0.hue, $0.saturation, night: ink.night) } }

    var body: some View {
        let big = size.isAccessibilitySize, f = shown ?? face
        VStack(alignment: .leading, spacing: 11) {
            if big {
                HStack(alignment: .firstTextBaseline, spacing: 10) { number(f); Text("of \(goal) sips").font(.system(.subheadline, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6) }
                Text(words(f)).font(.footnote).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true)
                if let state = f.state { chip(state, colours.last!) }
            } else { HStack(alignment: .center, spacing: 12) { head(f) } }
            SipLines(day: day, colours: colours, goal: goal, picked: $picked, isSeen: isSeen)
        }
        .foregroundStyle(ink.full).padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named(SipLines.box)).glassCard()
        .onAppear { shown = face; latest = face }
        .onChange(of: face) { old, new in
            latest = new
            guard new.sips != old.sips else { if !falls { withAnimation(.quick) { shown = new } }; return }
            thanks?.cancel()
            guard new.sips == old.sips + 1, let last = day.sips.last, last.count == 1, last.added == nil, day.now.timeIntervalSince(last.date) < 90 else { falls = false; withAnimation(.quick) { shown = new; fresh = false }; return }
            let wait = !calm; falls = wait
            thanks = Task {
                if wait { try? await Task.sleep(for: .seconds(0.50)); if Task.isCancelled { return } }
                falls = false
                withAnimation(calm ? .quick : .spring(duration: 0.42, bounce: 0.18)) { shown = latest }; withAnimation(.quick) { fresh = true }
                try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { withAnimation(.settle) { fresh = false } }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Today")
        .accessibilityValue(["\(Times.count(sips, "sip")) of \(goal)", state, sentence].compactMap { $0 }.joined(separator: ". "))
    }
    @ViewBuilder private func head(_ f: Face) -> some View {
        let words = words(f)
        number(f)
        VStack(alignment: .leading, spacing: 1) {
            Text("of \(goal) sips").font(.system(.subheadline, weight: .semibold))
            Text(words).font(.footnote).foregroundStyle(ink.soft).contentTransition(.opacity).animation(.quick, value: words)
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        Spacer(minLength: 0)
        if corner { Color.clear.frame(width: size >= .xxLarge ? 92 : 72, height: 1) }
        else if let state = f.state, !fresh { chip(state, colours.last!).transition(.opacity) }
    }
    private func number(_ f: Face) -> some View {
        Text("\(f.sips)").font(.system(size: 40, weight: .light).width(.expanded)).contentTransition(calm ? .opacity : .numericText(value: Double(f.sips))).fixedSize().frame(height: 38)
    }
    private func chip(_ words: String, _ colour: Color) -> some View {
        Text(words).font(.system(.caption, weight: .semibold)).lineLimit(1).fixedSize().contentTransition(.opacity)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background { Capsule(style: .circular).fill(colour.opacity(ink.night ? 0.24 : 0.16)) }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
