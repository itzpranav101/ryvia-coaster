import SwiftUI

extension EnvironmentValues {
    @Entry var travel: CGFloat = 0
    @Entry var rise: CGFloat = 1
    @Entry var stands = false
    @Entry var first = 0
}

extension Animation {
    static func press(_ down: Bool) -> Animation { down ? .spring(duration: 0.14, bounce: 0) : .spring(duration: 0.40, bounce: 0.25) }
}

extension View {
    func arrive(_ order: Int, quiet: Bool = false, near: CGFloat? = nil) -> some View { modifier(Arrive(order: order, quiet: quiet, near: near)) }
    func pop(_ order: Int) -> some View { modifier(Pop(order: order)) }
    func once() -> some View { modifier(After(seconds: 0.9, key: \.stands, then: true)) }
    func later() -> some View { modifier(After(seconds: 0.3, key: \.stands, before: true)) }
    func counts(from first: Int) -> some View { modifier(After(seconds: 0.5, key: \.first, then: first)) }
    func steps(_ at: Int, as key: WritableKeyPath<EnvironmentValues, CGFloat>) -> some View { modifier(Steps(at: at, key: key)) }
    func room(_ away: Bool) -> some View { modifier(Room(away: away)) }
    func give(_ pressed: Bool, by points: CGFloat, light: Double = 1) -> some View { modifier(Give(pressed: pressed, points: points, light: light)) }
}

nonisolated private struct Shift: GeometryEffect {
    var x: CGFloat = 0, y: CGFloat = 0
    var less: CGFloat = 0
    var edge = UnitPoint.center
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(x, y), less) }
        set { x = newValue.first.first; y = newValue.first.second; less = newValue.second }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let k = 1 - less / max(size.width, size.height, 2 * less, 1)
        return ProjectionTransform(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: x + size.width * edge.x * (1 - k), ty: y + size.height * edge.y * (1 - k)))
    }
}

private let unseen = 0.011
private let doubleTap = 0.3

private struct Arrive: ViewModifier {
    let order: Int, quiet: Bool, near: CGFloat?
    @Environment(\.travel) private var travel
    @Environment(\.rise) private var rise
    @Environment(\.first) private var first
    @Environment(\.stands) private var stands
    @Environment(\.known) private var known
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var here = false
    @State private var open = false
    func body(content: Content) -> some View {
        let shown = here || stands, away = !shown && !calm, back = travel == 0 && rise < 0, place = max(order - first, 0)
        let one = known && near == nil && travel != 0
        let spring = one ? Animation.spring(duration: 0.40, bounce: 0.06) : near == nil ? .spring(duration: 0.50, bounce: 0.12) : .spring(duration: 0.45, bounce: 0.10)
        let far = near ?? (one ? 24 : back ? 16 : 20 + CGFloat(min(place, 5)) * 7), wait = one ? 0.03 : 0.04 + Double(min(place, 5)) * (back ? 0.02 : 0.035)
        content
            .modifier(Shift(x: away ? travel * far : 0, y: away ? (travel == 0 ? rise * far : one ? 0 : 8) : 0, less: away && near == nil && !one ? 8 : 0,
                            edge: travel > 0 ? .trailing : travel < 0 ? .leading : back ? .top : .bottom).ignoredByLayout())
            .opacity(shown ? 1 : unseen).allowsHitTesting(open || stands)
            .onAppear { withAnimation(stands ? nil : calm ? .easeOut(duration: 0.3) : spring.delay(wait)) { here = true } }
            .task { if !stands { try? await Task.sleep(for: .seconds(quiet || travel == 0 ? max(wait, doubleTap) : wait)) }; open = true }
    }
}

private struct Pop: ViewModifier {
    let order: Int
    @Environment(\.stands) private var stands
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var here = false
    @State private var open = false
    func body(content: Content) -> some View {
        let shown = here || stands
        content.modifier(Shift(less: shown || calm ? 0 : 14).ignoredByLayout()).opacity(shown ? 1 : unseen).allowsHitTesting(open || stands)
            .onAppear { withAnimation(stands ? nil : calm ? .easeOut(duration: 0.3) : .spring(duration: 0.45, bounce: 0.15).delay(0.10 + Double(min(order, 8)) * 0.02)) { here = true } }
            .task { if !stands { try? await Task.sleep(for: .seconds(doubleTap)) }; open = true }
    }
}

private struct After<V>: ViewModifier {
    let seconds: Double, key: WritableKeyPath<EnvironmentValues, V>
    var before: V?, then: V?
    @State private var over = false
    func body(content: Content) -> some View {
        content.transformEnvironment(key) { v in if let new = over ? then : before { v = new } }.task { try? await Task.sleep(for: .seconds(seconds)); over = true }
    }
}

private final class Way {
    private var last: Int?
    var side: CGFloat?
    func step(to n: Int) -> CGFloat? { if let last, last != n { side = n > last ? 1 : -1 }; last = n; return side }
}
private struct Steps: ViewModifier {
    let at: Int, key: WritableKeyPath<EnvironmentValues, CGFloat>
    @State private var way = Way()
    @State private var rests = 0
    func body(content: Content) -> some View {
        let _ = rests, side = way.step(to: at)
        content.transformEnvironment(key) { if let side { $0 = side } }
            .task(id: at) { try? await Task.sleep(for: .seconds(0.7)); if !Task.isCancelled, way.side != nil { way.side = nil; rests += 1 } }
    }
}

private struct Room: ViewModifier {
    let away: Bool
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View {
        content.modifier(Shift(y: away && !calm ? 20 : 0).ignoredByLayout()).animation(away ? .quick : .spring(duration: 0.50, bounce: 0.12), value: away)
            .opacity(away ? 0 : 1).animation(.easeOut(duration: 0.25), value: away).allowsHitTesting(!away)
    }
}

private struct Give: ViewModifier {
    let pressed: Bool, points: CGFloat, light: Double
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var down = false
    @State private var since = Date.distantPast
    func body(content: Content) -> some View {
        content.environment(\.pressed, down)
            .modifier(Shift(less: down && !calm ? points : 0).ignoredByLayout()).opacity(down ? (calm ? min(light, 0.75) : light) : 1).animation(.press(down), value: down)
            .onChange(of: pressed) { if pressed { since = .now; down = true } }
            .task(id: pressed) {
                guard !pressed, down else { return }
                try? await Task.sleep(for: .seconds(max(0, 0.10 - Date.now.timeIntervalSince(since)))); if !Task.isCancelled { down = false }
            }
    }
}

private struct Leave: ViewModifier {
    let gone: Bool
    @Environment(\.travel) private var travel
    @Environment(\.rise) private var rise
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View {
        let away = gone && !calm
        content.modifier(Shift(x: away ? -travel * 46 : 0, y: away && travel == 0 ? (rise < 0 ? 40 : -14) : 0, less: away ? 12 : 0).ignoredByLayout()).opacity(gone ? 0 : 1).allowsHitTesting(!gone)
    }
}
private struct Aside: ViewModifier {
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View { content.modifier(Shift(x: calm ? 0 : side * 40).ignoredByLayout()).opacity(side == 0 ? 1 : 0).allowsHitTesting(side == 0) }
}
extension AnyTransition {
    static var turn: AnyTransition { .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.06)), removal: .modifier(active: Leave(gone: true), identity: Leave(gone: false)).animation(.easeIn(duration: 0.17))) }
    static func swap(_ side: CGFloat) -> AnyTransition {
        let aside = AnyTransition.modifier(active: Aside(side: side), identity: Aside(side: 0))
        return .asymmetric(insertion: aside.animation(.spring(duration: 0.50, bounce: 0.10).delay(0.06)), removal: aside.animation(.easeOut(duration: 0.15)))
    }
}

struct Bead: View {
    let centres: [CGFloat], index: Int, colour: Color
    var finger: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.ink) private var ink
    @State private var last: Int?
    private let width: CGFloat = 20

    var body: some View {
        GeometryReader { g in
            if centres.indices.contains(index), centres[index] > 0 {
                if calm {
                    ForEach(centres.indices, id: \.self) { i in drop.frame(width: width).position(x: centres[i], y: g.size.height / 2).opacity(i == index ? 1 : 0) }.animation(.quick, value: index)
                } else {
                    let middle = finger ?? centres[index], wide = finger == nil ? width : width + 8, left = middle - wide / 2, right = g.size.width - middle - wide / 2, forward = index >= last ?? index
                    let quick = Animation.spring(duration: 0.30, bounce: 0.10), slow = Animation.spring(duration: 0.56, bounce: 0.24), held = Animation.interactiveSpring(duration: 0.14)
                    drop.padding(.leading, left).animation(finger != nil ? held : forward ? slow : quick, value: left)
                        .padding(.trailing, right).animation(finger != nil ? held : forward ? quick : slow, value: right)
                }
            }
        }
        .frame(height: 3.5).animation(.easeInOut(duration: 0.6), value: colour).accessibilityHidden(true)
        .onChange(of: index, initial: true) { last = index }
    }
    private var drop: some View { Capsule().fill(colour).shadow(color: colour.opacity(ink.night ? 0.9 : 0.35), radius: ink.night ? 7 : 5).shadow(color: colour.opacity(ink.night ? 0.5 : 0), radius: 14) }
}
