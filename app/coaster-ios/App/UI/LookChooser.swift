import SwiftUI

struct LookChooser: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    @GestureState private var pulled = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                HStack(spacing: 0) {
                    side("Light", night: false).frame(width: w / 2)
                    side("Dark", night: true).frame(width: w / 2)
                }
                words(w).foregroundStyle(.black).mask(alignment: .leading) { Rectangle().frame(width: w / 2).frame(maxWidth: .infinity, alignment: .leading) }
                words(w).foregroundStyle(.white).mask(alignment: .trailing) { Rectangle().frame(width: w / 2).frame(maxWidth: .infinity, alignment: .trailing) }.accessibilityHidden(true)
            }
            .opacity(model.hasChosenLook ? 0 : 1).animation(.easeOut(duration: 0.22), value: model.hasChosenLook)
            .opacity(pulled ? 0.0 : 1).animation(.quick, value: pulled)
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 14).updating($pulled) { _, on, _ in on = true }.onChanged { v in
                if !pulled { Touch.prepare() }
                model.pullLook(to: 0.5 + v.translation.width / w)
            }.onEnded { v in
                let end = 0.5 + v.predictedEndTranslation.width / w
                if end > 0.72 { model.chooseLook(night: false) } else if end < 0.28 { model.chooseLook(night: true) } else { model.pullLook(to: nil) }
            })
            .onChange(of: pulled) { if !pulled, !model.hasChosenLook { model.pullLook(to: nil) } }
            .allowsHitTesting(!model.hasChosenLook)
        }
        .ignoresSafeArea()
    }
    private func words(_ w: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("Light or dark?").font(.system(.largeTitle, weight: .light).width(.expanded)).minimumScaleFactor(0.6).lineLimit(1).padding(.top, 118).accessibilityAddTraits(.isHeader)
            Spacer()
            Text("You can change it later in the settings").font(.footnote).opacity(0.62).padding(.bottom, 44)
        }
        .frame(maxWidth: .infinity).dynamicTypeSize(...DynamicTypeSize.xxxLarge).allowsHitTesting(false)
    }
    private func side(_ name: String, night: Bool) -> some View {
        Button(name) { model.chooseLook(night: night) }.buttonStyle(Half(night: night)).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityLabel(name)
    }
    private struct Half: ButtonStyle {
        let night: Bool
        func makeBody(configuration c: Configuration) -> some View {
            Color.clear.overlay(alignment: .bottom) {
                c.label.font(.system(.title3, weight: .semibold)).foregroundStyle(night ? .black : .white).frame(maxWidth: .infinity, minHeight: 60).background(night ? .white : .black, in: .capsule(style: .circular))
                    .give(c.isPressed, by: 6, light: 0.88).padding(.horizontal, 22).padding(.bottom, 92)
            }
            .contentShape(.rect)
        }
    }
}
