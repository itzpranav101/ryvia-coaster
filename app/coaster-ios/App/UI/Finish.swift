import SwiftUI

enum Measure {
    static let edge: CGFloat = 28
    static let gap: CGFloat = 12
    static let card: CGFloat = 28, pane: CGFloat = 24, tile: CGFloat = 22
}
extension Font {
    static let sign = Font.system(.body, weight: .medium)
}
extension EnvironmentValues {
    @Entry var pressed = false
    @Entry var onSheet = false
    @Entry var known = false
    @Entry var sheetMoved: (CGFloat) -> Void = { _ in }
    @Entry var sheetLeaves = false
}

struct RoundButton: ButtonStyle {
    var size: CGFloat = 48
    var chosen = false
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.sign).foregroundStyle(chosen ? ink.page : ink.full).frame(width: size, height: size)
            .background { InkFill(on: chosen, radius: size / 2, round: true) }
            .glassCard(size / 2, round: true, chosen: chosen)
            .give(c.isPressed, by: 4).opacity(enabled ? 1 : 0.45).animation(.quick, value: chosen).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
struct InkFill: View {
    let on: Bool, radius: CGFloat
    var round = false
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: round ? .circular : .continuous)
        shape.fill(ink.full).scaleEffect(on || calm ? 1 : 0.55).opacity(on ? 1 : 0).animation(.spring(duration: 0.36, bounce: 0.14), value: on).clipShape(shape)
    }
}
struct BareButton: ButtonStyle {
    var by: CGFloat = 4
    func makeBody(configuration c: Configuration) -> some View { c.label.give(c.isPressed, by: by, light: 0.7) }
}
struct Rule: View {
    @Environment(\.ink) private var ink
    @Environment(\.displayScale) private var scale
    var body: some View { Rectangle().fill(ink.hair).frame(height: 2 / max(scale, 1)).accessibilityHidden(true) }
}

struct Choice<T: Hashable>: View {
    let options: [T]
    let chosen: T
    let title: (T) -> String
    var sign: ((T) -> String)?
    let choose: (T) -> Void
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let n = max(options.count, 1), at = options.firstIndex(of: chosen) ?? 0, high = size.isAccessibilitySize, cell: CGFloat = high ? 56 : 44
        (high ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
            ForEach(options, id: \.self) { o in
                let on = o == chosen
                Button { if !on { choose(o) } } label: {
                    HStack(spacing: 6) { if let sign { Image(systemName: sign(o)).imageScale(.small).accessibilityHidden(true) }; Text(title(o)).lineLimit(1).minimumScaleFactor(0.7) }
                        .font(.system(.subheadline, weight: .medium)).foregroundStyle(on ? ink.page : ink.full).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: cell).contentShape(.rect)
                }
                .buttonStyle(BareButton(by: 3)).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.18), value: chosen)
        .background {
            GeometryReader { g in
                let w = high ? g.size.width : g.size.width / CGFloat(n), h = high ? g.size.height / CGFloat(n) : g.size.height
                RoundedRectangle(cornerRadius: cell / 2, style: .circular).fill(ink.full).frame(width: w, height: h)
                    .offset(x: high ? 0 : w * CGFloat(at), y: high ? h * CGFloat(at) : 0).animation(calm ? nil : .spring(duration: 0.38, bounce: 0.16), value: at)
            }
        }
        .padding(3).glassCard(cell / 2 + 3, round: true)
    }
}
