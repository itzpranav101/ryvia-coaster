import CoasterKit
import SwiftUI

struct AllCoasters: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink

    var body: some View {
        GeometryReader { g in
            let full = CGSize(width: g.size.width, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
            ZStack(alignment: .topLeading) {
                ForEach(Array(model.coasters.enumerated()), id: \.element.id) { i, c in
                    let s = model.director.spot(of: i, in: full)
                    Button { model.approach(c) } label: { Circle().fill(.clear).contentShape(.circle) }
                        .frame(width: s.radius * 2.6, height: s.radius * 2.6).position(x: s.centre.x, y: s.centre.y - g.safeAreaInsets.top)
                        .accessibilityLabel(c.name).accessibilityValue(c.situation(now: model.now)).accessibilityHint("Opens this coaster")
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        Text("Your coasters").font(.display).foregroundStyle(ink.full).lineLimit(1).minimumScaleFactor(0.6).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Close") { Touch.tick(); model.showAll(false) }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full)
                    }
                    .padding(.top, 14).arrive(0)
                    Text(sum).font(.label).foregroundStyle(ink.soft).padding(.top, 4).contentTransition(.opacity).animation(.quick, value: sum).arrive(1)
                    Spacer()
                    VStack(spacing: 22) { ForEach(Array(model.coasters.enumerated()), id: \.element.id) { row($1).arrive(2 + $0) } }
                    HStack(spacing: Measure.gap) {
                        Button("Add a coaster") { model.setup.begin(adding: true); model.beginSetup() }.buttonStyle(GlassButton(wide: true))
                        Button("App settings") { model.sheet = .app }.buttonStyle(GlassButton(wide: true))
                    }
                    .padding(.top, 28).arrive(2 + model.coasters.count)
                }
                .padding(.horizontal, Measure.edge).padding(.bottom, 20).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
        }
    }
    private var sum: String {
        let on = model.coasters.filter { $0.isOn && $0.isReachable }.count
        return on == model.coasters.count ? (on == 1 ? "On and connected" : "All on and connected") : on == 0 ? "None of them is on" : "\(on) of \(model.coasters.count) on"
    }
    private func row(_ c: Coaster) -> some View {
        let light = c.isOn && c.isReachable ? Hue.ink(c.accent.hue, c.accent.saturation, night: ink.night) : ink.faint
        return HStack(spacing: 14) {
            Button { model.approach(c) } label: {
                HStack(spacing: 14) {
                    Capsule().fill(light).frame(width: 4, height: 40).animation(.easeInOut(duration: 0.35), value: light)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.name).font(.system(.title3, weight: .regular).width(.expanded)).foregroundStyle(ink.full)
                        Text(c.situation(now: model.now)).font(.small).foregroundStyle(ink.soft).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(WordButton()).accessibilityHidden(true)
            Toggle("\(c.name) on", isOn: Binding(get: { c.isOn }, set: { _ in model.togglePower(c) })).toggleStyle(InkToggle(bare: true)).disabled(!c.canChange)
        }
    }
}
