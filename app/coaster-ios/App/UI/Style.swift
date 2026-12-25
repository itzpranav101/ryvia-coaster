import SwiftUI

extension Font {
    static let display = Font.system(.largeTitle, weight: .light).width(.expanded)
    static let figure = Font.system(.title2, weight: .regular).width(.expanded)
    static let label = Font.system(.body, weight: .regular)
    static let strong = Font.system(.body, weight: .semibold)
    static let small = Font.system(.subheadline, weight: .regular)
}

struct Ink {
    let night: Bool
    var full: Color { night ? .white : Color(white: 0.06) }
    var soft: Color { full.opacity(night ? 0.66 : 0.62) }
    var faint: Color { full.opacity(night ? 0.44 : 0.48) }
    var hair: Color { full.opacity(night ? 0.16 : 0.12) }
    var page: Color { night ? .black : .white }
}
extension EnvironmentValues { @Entry var ink = Ink(night: true) }

extension Animation {
    static let settle = Animation.spring(duration: 0.55, bounce: 0.0)
    static let quick = Animation.spring(duration: 0.32, bounce: 0.0)
    static let playful = Animation.spring(duration: 0.45, bounce: 0.22)
}

struct LowerPart<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        if size.isAccessibilitySize {
            GeometryReader { g in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { Spacer(minLength: g.size.height * 0.30); content }.frame(minHeight: g.size.height, alignment: .bottom)
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).scrollClipDisabled()
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0.16), .init(color: .black, location: 0.24)], startPoint: .top, endPoint: .bottom).padding(.horizontal, -28) }
            }
        } else { VStack(alignment: .leading, spacing: 0) { Spacer(minLength: 0); content } }
    }
}

struct InkToggle: ToggleStyle {
    var bare = false
    func makeBody(configuration c: Configuration) -> some View {
        Button { Touch.tick(); withAnimation(.quick) { c.isOn.toggle() } } label: { c.label }
            .buttonStyle(Knob(isOn: c.isOn, bare: bare) { on in Touch.tick(); withAnimation(.quick) { c.isOn = on } })
            .accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}
private struct Knob: ButtonStyle {
    let isOn: Bool, bare: Bool
    let flick: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        HStack(spacing: 12) {
            if !bare { c.label; Spacer(minLength: 0) }
            Track(isOn: isOn, pressed: c.isPressed, flick: flick)
        }
        .contentShape(.rect).opacity(enabled ? 1 : 0.4)
    }
}
private struct Track: View {
    let isOn: Bool, pressed: Bool, flick: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var asked: Bool?
    var body: some View {
        Capsule(style: .circular).fill(ink.full.opacity(isOn ? 1 : 0.16)).frame(width: 54, height: 32)
            .overlay { if calm { knob(false).opacity(isOn ? 0 : 1); knob(true).opacity(isOn ? 1 : 0) } else { knob(isOn, pressed ? 32 : 26) } }
            .animation(calm ? .quick : .playful, value: isOn).animation(.press(pressed), value: pressed)
            .contentShape(.rect).gesture(SidePull(moved: pull, ended: { asked = nil }))
    }
    private func pull(_ x: CGFloat) {
        guard enabled, abs(x) > 9, asked != (x > 0) else { return }
        asked = x > 0; if isOn != (x > 0) { flick(x > 0) }
    }
    private func knob(_ on: Bool, _ width: CGFloat = 26) -> some View {
        Capsule(style: .circular).fill(on ? ink.page : ink.full.opacity(0.62)).shadow(color: .black.opacity(on ? 0.18 : 0), radius: 2, y: 1)
            .frame(width: width).padding(3).frame(maxWidth: .infinity, alignment: on ? .trailing : .leading)
    }
}

struct SolidButton: ButtonStyle {
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(.title3, weight: .semibold)).foregroundStyle(ink.page)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(ink.full.opacity(enabled ? 1 : 0.3), in: .capsule(style: .circular))
            .give(c.isPressed, by: 6, light: 0.88)
            .contentShape(.capsule(style: .circular))
    }
}
struct GlassButton: ButtonStyle {
    var chosen = false
    var wide = false
    var tall = false
    @Environment(\.ink) private var ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(.body, weight: .medium)).foregroundStyle(chosen ? ink.page : ink.full)
            .lineLimit(1).minimumScaleFactor(0.55).allowsTightening(true)
            .padding(.horizontal, wide ? 10 : 20).frame(maxWidth: wide ? .infinity : nil, minHeight: tall ? 60 : 50)
            .background { InkFill(on: chosen, radius: tall ? 30 : 25, round: true) }
            .glassCard(tall ? 30 : 25, round: true, chosen: chosen).give(c.isPressed, by: 6).animation(.quick, value: chosen)
    }
}
struct PaneButton: ButtonStyle {
    var chosen = false
    @Environment(\.ink) private var ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(chosen ? ink.page : ink.full).frame(maxWidth: .infinity, minHeight: 70)
            .background { InkFill(on: chosen, radius: Measure.pane) }
            .glassCard(Measure.pane, chosen: chosen).give(c.isPressed, by: 6).animation(.quick, value: chosen)
    }
}
struct CardButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.give(c.isPressed, by: 6) }
}
struct WordButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.give(c.isPressed, by: 4, light: 0.6).frame(minHeight: 44).contentShape(.rect)
    }
}

struct WordChoice<T: Hashable>: View {
    let options: [T]
    @Binding var chosen: T
    let title: (T) -> String
    var spacing: CGFloat = 24
    var font: Font = .label
    @Environment(\.ink) private var ink
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    ForEach(options, id: \.self) { o in
                        Button { Touch.tick(); withAnimation(.quick) { chosen = o } } label: {
                            Text(title(o)).font(font).fontWeight(o == chosen ? .semibold : .regular).foregroundStyle(o == chosen ? ink.full : ink.soft)
                        }
                        .buttonStyle(WordButton()).id(o)
                        .accessibilityAddTraits(o == chosen ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: chosen) { withAnimation(.settle) { reader.scrollTo(chosen, anchor: .center) } }
        }
    }
}

struct FactLine: View {
    let title: String, value: String
    @Environment(\.ink) private var ink
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(ink.soft); Spacer(minLength: 16)
            Text(value).fontWeight(.medium).foregroundStyle(ink.full).multilineTextAlignment(.trailing)
        }
        .font(.label).accessibilityElement(children: .combine)
    }
}
