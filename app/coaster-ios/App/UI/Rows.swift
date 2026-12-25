import CoasterKit
import SwiftUI

struct SheetInk: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.environment(\.ink, Ink(night: scheme == .dark)) }
}

struct Held<Value: Equatable, Content: View>: View {
    let value: Value?
    @ViewBuilder var content: (Value) -> Content
    @State private var last: Value?
    init(_ value: Value?, @ViewBuilder content: @escaping (Value) -> Content) { self.value = value; self.content = content; _last = State(initialValue: value) }
    var body: some View {
        if let v = value ?? last { content(v).onChange(of: value) { if let value { last = value } } }
    }
}

struct SheetPage<Content: View>: View {
    let title: String
    var back: (() -> Void)?
    var spacing: CGFloat = 26
    var head: CGFloat?
    var foot: AnyView?
    var shows: AnyHashable?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sheetMoved) private var moved
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        let ink = Ink(night: scheme == .dark)
        ScrollViewReader { scroll in ScrollView {
            VStack(alignment: .leading, spacing: head ?? spacing) {
                HStack(alignment: .firstTextBaseline) {
                    if let back { Button(action: back) { Image(systemName: "chevron.left").font(.sign).foregroundStyle(ink.full).frame(width: 34, height: 44, alignment: .leading).contentShape(.rect.size(width: 48, height: 44)) }.buttonStyle(BareButton()).accessibilityLabel("Back") }
                    Text(title).font(.system(.title, weight: .light).width(.expanded)).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.sign).foregroundStyle(ink.soft).frame(width: 48, height: 44, alignment: .trailing).contentShape(.rect) }
                        .buttonStyle(BareButton()).accessibilityLabel("Close")
                }
                .arrive(0, near: 12)
                VStack(alignment: .leading, spacing: spacing) { content }.arrive(1, near: 20).once()
            }
            .padding(.horizontal, Measure.edge).padding(.top, 22).padding(.bottom, 40)
        }
        .onChange(of: shows) { _, id in if let id { withAnimation(calm ? nil : .spring(duration: 0.5, bounce: 0.08)) { scroll.scrollTo(id, anchor: .bottom) } } } }
        .scrollBounceBehavior(.basedOnSize)
        .mask { VStack(spacing: 0) { Rectangle(); if foot != nil { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 16) } }.ignoresSafeArea(edges: foot == nil ? .all : .top) }
        .safeAreaInset(edge: .bottom, spacing: 0) { foot }
        .environment(\.ink, ink).environment(\.travel, 0).environment(\.rise, 1).environment(\.stands, false).environment(\.onSheet, true)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { moved($0) }
        .presentationBackground { Rectangle().fill(.regularMaterial) }
        .presentationDragIndicator(.visible).presentationCornerRadius(38)
    }
}
struct RowTitle: View {
    let text: String; var note: String?
    init(_ t: String, note: String? = nil) { text = t; self.note = note }
    @Environment(\.ink) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text).font(.label).foregroundStyle(ink.full)
            if let note { Text(note).font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
struct SwitchRow: View {
    let title: String; var note: String?
    @Binding var isOn: Bool
    init(_ t: String, note: String? = nil, isOn: Binding<Bool>) { title = t; self.note = note; _isOn = isOn }
    var body: some View { Toggle(isOn: $isOn) { RowTitle(title, note: note).multilineTextAlignment(.leading) }.toggleStyle(InkToggle()).frame(minHeight: 32) }
}
struct PermissionRow: View {
    let title: String, note: String, blocked: String
    var opensSettings = true
    @Binding var wanted: Bool
    let allowed: () async -> Bool?
    let ask: () async -> Bool
    @State private var state: Bool?
    @State private var refused = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.ink) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SwitchRow(title, note: note, isOn: Binding(get: { wanted && state == true }, set: { on in
                guard on else { wanted = false; refused = false; return }
                Task { let ok = await ask(); state = ok; wanted = ok; refused = !ok; if !ok { Touch.problem(); AccessibilityNotification.Announcement(blocked).post() } }
            }))
            if refused {
                Text(blocked).font(.small).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true)
                if opensSettings { Button("Open Settings") { openSettings() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full) }
            }
        }
        .animation(.settle, value: refused)
        .task(id: phase) { state = await allowed(); if wanted, state == false { refused = true } else if state == true { refused = false } }
    }
}
struct StepRow: View {
    let title: String; var note: String?
    @Binding var value: Int
    let steps: [Int]; let words: (Int) -> String
    @Environment(\.ink) private var ink
    private var at: Int { steps.enumerated().min { abs($0.element - value) < abs($1.element - value) }?.offset ?? 0 }
    var body: some View {
        HStack {
            RowTitle(title, note: note); Spacer(minLength: 12)
            HStack(spacing: 2) {
                step("minus", at > 0, "Less") { value = steps[max(0, at - 1)] }
                Text(words(value)).font(.system(.body, weight: .medium)).monospacedDigit().foregroundStyle(ink.full).frame(minWidth: 78).contentTransition(.numericText(value: Double(value)))
                step("plus", at < steps.count - 1, "More") { value = steps[min(steps.count - 1, at + 1)] }
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(words(value))
        .accessibilityAdjustableAction { d in value = d == .increment ? steps[min(steps.count - 1, at + 1)] : steps[max(0, at - 1)] }
    }
    private func step(_ icon: String, _ on: Bool, _ label: String, _ go: @escaping () -> Void) -> some View {
        Button { Touch.tick(); withAnimation(.quick) { go() } } label: { Image(systemName: icon).font(.system(.body, weight: .medium)).foregroundStyle(ink.full.opacity(on ? 1 : 0.25)).frame(width: 44, height: 48).contentShape(.rect) }.buttonStyle(BareButton()).disabled(!on)
    }
}
struct TimeRow: View {
    let title: String; @Binding var minute: Int
    @Environment(\.ink) private var ink
    var body: some View {
        DatePicker(selection: Binding(get: { Calendar.current.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: Now.date) ?? Now.date }, set: { minute = Times.minute(of: $0) }), displayedComponents: .hourAndMinute) { RowTitle(title) }.tint(ink.full)
    }
}
struct LinkRow: View {
    let title: String; var note: String?; var value: String?; let go: () -> Void
    @Environment(\.ink) private var ink
    var body: some View {
        Button(action: go) {
            HStack { RowTitle(title, note: note).multilineTextAlignment(.leading); Spacer(minLength: 12)
                if let value { Text(value).font(.label).foregroundStyle(ink.soft).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(.footnote, weight: .semibold)).foregroundStyle(ink.faint) }
                .frame(minHeight: 36).contentShape(.rect)
        }.buttonStyle(WordButton())
    }
}

struct Strip<Track: View, Thumb: View>: View {
    let place: Double, inset: CGFloat, height: CGFloat
    var least = 0.0
    let set: (Double) -> Void
    let ended: () -> Void
    @ViewBuilder let track: (Bool) -> Track
    @ViewBuilder let thumb: (Bool) -> Thumb
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var held = false
    @State private var pulled: Double?
    @State private var from = 0.0
    var body: some View {
        GeometryReader { g in
            let way = max(g.size.width - 2 * inset, 1)
            ZStack(alignment: .leading) {
                track(held)
                thumb(held).position(x: inset + way * (pulled ?? place), y: g.size.height / 2)
            }
            .frame(maxHeight: .infinity).contentShape(.rect)
            .gesture(SidePull { move in
                if pulled == nil { from = place; Touch.prepare(); withAnimation(calm ? .quick : .playful) { held = true } }
                let p = min(max(from + move / way, least), 1); pulled = p; set(p)
            } ended: {
                guard pulled != nil else { return }
                withAnimation(calm ? .quick : .playful) { held = false; pulled = nil }; ended()
            })
            .simultaneousGesture(SpatialTapGesture().onEnded { t in
                withAnimation(calm ? nil : .spring(duration: 0.34, bounce: 0.12)) { set(min(max((t.location.x - inset) / way, least), 1)) }; ended()
            })
        }
        .frame(height: height)
    }
}

struct HueStrip: View {
    @Binding var hue: UInt8
    var saturation: UInt8 = 230
    var ended: () -> Void = {}
    private static let stops: [Color] = (0...24).map { Hue.paint(UInt8(min(255, $0 * 256 / 24)), 235) }
    var body: some View {
        Strip(place: Double(hue) / 255, inset: 22, height: 50, set: { p in
            let n = UInt8(clamping: Int((p * 255).rounded()))
            if Hue.name(n, 230) != Hue.name(hue, 230) { Touch.tick() }
            if n != hue { hue = n }
        }, ended: ended) { held in
            Capsule(style: .circular).fill(LinearGradient(colors: Self.stops, startPoint: .leading, endPoint: .trailing)).frame(height: held ? 40 : 34).opacity(0.95)
        } thumb: { held in
            Circle().fill(Hue.paint(hue, 235)).overlay { Circle().strokeBorder(.white, lineWidth: 3.5) }.shadow(color: .black.opacity(0.28), radius: 7, y: 2).frame(width: held ? 50 : 42, height: held ? 50 : 42)
        }
        .accessibilityElement().accessibilityLabel("Colour").accessibilityValue(Hue.name(hue, 230))
        .accessibilityAdjustableAction { d in hue = d == .increment ? hue &+ 8 : hue &- 8; ended() }
    }
}
struct AmountStrip: View {
    let title: String; @Binding var amount: Double; let colours: [Color]
    var least = 0.0
    var ended: () -> Void = {}
    var body: some View {
        Strip(place: amount, inset: 22, height: 50, least: least, set: { amount = $0 }, ended: ended) { held in
            Capsule(style: .circular).fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing)).overlay { Capsule(style: .circular).strokeBorder(.gray.opacity(0.25), lineWidth: 0.5) }.frame(height: held ? 40 : 34)
        } thumb: { held in
            Circle().fill(.white).shadow(color: .black.opacity(0.28), radius: 7, y: 2).frame(width: held ? 46 : 38, height: held ? 46 : 38)
        }
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(amount.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { d in amount = min(max(amount + (d == .increment ? 0.1 : -0.1), 0), 1); ended() }
    }
}

struct WhichCoaster: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    var body: some View {
        if model.coasters.count > 1, let c = model.selected {
            Menu {
                Picker("Coaster", selection: Binding(get: { c.id }, set: { Touch.settle(); model.select($0) })) { ForEach(model.coasters) { Text($0.name).tag($0.id) } }
            } label: {
                HStack(spacing: 6) { Text(c.name).font(.label).lineLimit(1); Image(systemName: "chevron.down").font(.system(.footnote, weight: .semibold)).foregroundStyle(ink.faint) }
                    .foregroundStyle(ink.full).frame(minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Which coaster").accessibilityValue(c.name)
        }
    }
}
