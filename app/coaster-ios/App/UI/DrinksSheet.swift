import CoasterKit
import SwiftUI

struct DrinksSheet: View {
    static let tall: CGFloat = 0.62
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var pouring: HandDrink?
    @State private var ml = 0
    @State private var word = ""
    @State private var latest: UUID?
    @State private var open: UUID?
    @State private var fresh: (kind: HandDrink, turn: Int)?
    @State private var turns = 0

    var body: some View {
        SheetPage(title: pouring?.name ?? "Add a drink", back: pouring == nil ? nil : { Touch.tick(); turn(to: nil) }, spacing: 18, head: 18,
                  foot: pouring.map { k in AnyView(Button { add(k, ml) } label: { Text("Add \(Times.ml(ml))").monospacedDigit() }.buttonStyle(SolidButton()).padding(.horizontal, 28).padding(.vertical, 6)) }, shows: open.map(AnyHashable.init)) {
            if let k = pouring { Pouring(kind: k, ml: $ml, word: $word).transition(calm ? .opacity : .move(edge: .trailing).combined(with: .opacity)) }
            else { choice.transition(calm ? .opacity : .move(edge: .leading).combined(with: .opacity)) }
        }
    }

    private var choice: some View {
        let list = Array(model.handToday.reversed()), columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: size.isAccessibilitySize ? 1 : 3)
        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(HandDrink.allCases) { k in DrinkTile(kind: k, much: k == .sip ? "+1 sip" : Times.ml(model.ml(in: k)), poured: fresh?.kind == k ? fresh?.turn : nil) { if k == .sip { add(k, nil) } else { ml = model.ml(in: k); word = ""; fresh = nil; Touch.settle(); turn(to: k) } } }
            }
            if list.isEmpty {
                Text("Your coaster counts by itself. Add what it didn\u{2019}t see.").font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            } else {
                VStack(spacing: 0) {
                    ForEach(list) { e in
                        HandRow(entry: e, isLatest: e.id == latest, isOpen: e.id == open) { withAnimation(calm ? nil : .spring(duration: 0.42, bounce: 0.12)) { open = open == e.id ? nil : e.id } }
                            .id(e.id)
                            .transition(calm ? .opacity : .asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                    }
                }
                .animation(calm ? .quick : .spring(duration: 0.42, bounce: 0.14), value: list.map(\.id))
            }
        }
    }

    private func turn(to k: HandDrink?) { withAnimation(calm ? .quick : .spring(duration: 0.44, bounce: 0.06)) { pouring = k; open = nil } }
    private func add(_ k: HandDrink, _ ml: Int?) {
        guard k == .sip || pouring == k else { return }
        Touch.settle(); if pouring != nil { turn(to: nil) }
        let e = model.add(k, ml: ml, word: word); latest = e.id; turns += 1; fresh = (k, turns)
        withAnimation(calm ? nil : .spring(duration: 0.42, bounce: 0.12)) { open = nil }
        var says = AttributedString("\(e.title), \(e.amount). \(Times.count(model.today.total, "sip")) today"); says.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(says).post()
    }
}
extension HandEntry {
    var title: String { kind == .sip && sips > 1 ? "Extra sips" : name }
}

private struct DrinkTile: View {
    let kind: HandDrink, much: String
    let poured: Int?
    let tap: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var fill = 0.0
    @State private var thanks = false
    @State private var rest: Task<Void, Never>?
    @State private var seen: Int?
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 6) {
                DrinkSign(kind: kind, poured: fill).frame(width: 40, height: 40)
                VStack(spacing: 1) {
                    Text(kind.name).font(.system(.subheadline, weight: .medium)).foregroundStyle(ink.full)
                    Text(thanks ? "Added" : much).font(.caption).monospacedDigit().foregroundStyle(thanks ? ink.full : ink.soft).contentTransition(.opacity)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 10)
        }
        .buttonStyle(TileButton()).accessibilityLabel(kind == .sip ? "Add an extra sip" : kind.name).accessibilityValue(kind == .sip ? "" : much).accessibilityHint(kind == .sip ? "" : "Choose how much, then add it")
        .onChange(of: poured, initial: true) { _, n in if let n, n != seen { seen = n; pour() } }
    }
    private func pour() {
        rest?.cancel()
        if !calm { withAnimation(.linear(duration: 1.15)) { fill += 1 } }
        withAnimation(.quick) { thanks = true }
        rest = Task { try? await Task.sleep(for: .seconds(1.3)); if !Task.isCancelled { withAnimation(.settle) { thanks = false } } }
    }
}
private struct TileButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.frame(maxWidth: .infinity, minHeight: 96).glassCard(Measure.tile).give(c.isPressed, by: 6) }
}

private struct Pouring: View {
    let kind: HandDrink
    @Binding var ml: Int
    @Binding var word: String
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var sway = 0.0
    @State private var rest: Task<Void, Never>?
    var body: some View {
        let other = kind == .other, high: CGFloat = other ? 76 : 116
        VStack(spacing: 14) {
            if other {
                HStack { RowTitle("What was it?"); TextField("Name", text: Binding(get: { word }, set: { word = String($0.prefix(20)) })).multilineTextAlignment(.trailing).font(.system(.body, weight: .medium)).submitLabel(.done).foregroundStyle(ink.full) }.frame(minHeight: 36)
            }
            if !size.isAccessibilitySize { DrinkSign(kind: kind, share: Double(ml) / Double(kind == .bottle ? model.preferences.bottleMl : kind.holds), sway: sway, line: 2.4).frame(width: high, height: high).animation(calm ? nil : .spring(duration: 0.42, bounce: 0.24), value: ml).padding(.bottom, 2) }
            Amount(ml: $ml, most: kind.most)
            Text(model.sipInMl).font(.small).foregroundStyle(ink.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .onChange(of: ml) { old, new in
            guard !calm else { return }
            withAnimation(.easeOut(duration: 0.10)) { sway = new > old ? 0.075 : -0.075 }
            rest?.cancel(); rest = Task { try? await Task.sleep(for: .milliseconds(110)); if !Task.isCancelled { withAnimation(.spring(duration: 0.55, bounce: 0.62)) { sway = 0 } } }
        }
    }
}
private extension HandDrink {
    var holds: Int { switch self { case .juice: 300; case .soft: 500; default: 400 } }
}

struct Amount: View {
    @Binding var ml: Int
    let most: Int
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @State private var runs = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                step("minus", -HandLog.notch, "Ten less")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "\(ml)").font(.system(size: 46, weight: .light).width(.expanded)).monospacedDigit().contentTransition(runs ? .identity : .numericText(value: Double(ml)))
                    Text("ml").font(.system(.title3, weight: .regular)).foregroundStyle(ink.soft)
                }
                .foregroundStyle(ink.full).lineLimit(1).minimumScaleFactor(0.6).frame(minWidth: 190)
                .accessibilityElement(children: .ignore).accessibilityLabel("Amount").accessibilityValue(Times.ml(ml)).accessibilityAdjustableAction { d in set(ml + (d == .increment ? 50 : -50)) }
                step("plus", HandLog.notch, "Ten more")
            }
            Ruler(ml: $ml, most: most, runs: $runs)
        }
        .frame(maxWidth: .infinity)
    }
    private func set(_ n: Int) { let n = min(max(n, HandLog.notch), most); if n != ml { runs = false; withAnimation(.quick) { ml = n } } }
    private func step(_ icon: String, _ d: Int, _ says: String) -> some View {
        let on = d < 0 ? ml > HandLog.notch : ml < most
        return Button { Touch.tick(); set(ml + d) } label: { Image(systemName: icon).font(.system(.title3, weight: .medium)).foregroundStyle(ink.full.opacity(on ? 1 : 0.25)).frame(width: 52, height: 52).contentShape(.circle) }.buttonStyle(BareButton()).buttonRepeatBehavior(.enabled).disabled(!on).accessibilityLabel(says)
    }
}

struct Ruler: View {
    @Binding var ml: Int
    let most: Int
    @Binding var runs: Bool
    private static let gap: CGFloat = 9, height: CGFloat = 58
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var place: ScrollPosition
    init(ml: Binding<Int>, most: Int, runs: Binding<Bool>) { _ml = ml; self.most = most; _runs = runs; _place = State(initialValue: ScrollPosition(x: Self.x(ml.wrappedValue))) }
    private static func x(_ ml: Int) -> CGFloat { CGFloat(ml / HandLog.notch - 1) * gap }
    var body: some View {
        GeometryReader { g in
            let wide = g.size.width
            ScrollView(.horizontal) { marks(wide).frame(width: Self.x(most) + wide, height: Self.height) }
                .scrollIndicators(.hidden).scrollPosition($place).scrollTargetBehavior(Notches(gap: Self.gap))
                .onScrollGeometryChange(for: Int.self) { Int(($0.contentOffset.x / Self.gap).rounded()) } action: { _, n in if runs { take(n) } }
                .onScrollPhaseChange { _, now, c in
                    let ran = runs; runs = now == .tracking || now == .interacting || now == .decelerating
                    if ran, !runs { take(Int((c.geometry.contentOffset.x / Self.gap).rounded())) }
                }
                .onAppear { place.scrollTo(x: Self.x(ml)) }
                .onChange(of: ml) { if !runs { withAnimation(calm ? nil : .quick) { place.scrollTo(x: Self.x(ml)) } } }
                .accessibilityHidden(true)
                .overlay(alignment: .top) { Capsule(style: .circular).fill(ink.full).frame(width: 3, height: 36).allowsHitTesting(false) }
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22), .init(color: .black, location: 0.78), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
        }
        .frame(height: Self.height).padding(.horizontal, -Measure.edge)
    }
    private func take(_ n: Int) {
        let new = min(max((n + 1) * HandLog.notch, HandLog.notch), most); guard new != ml else { return }
        if new % 100 == 0 { Touch.detent(strong: false) } else { Touch.tick() }
        ml = new
    }
    private func marks(_ wide: CGFloat) -> some View {
        let now = ml, full = ink.full, pale = ink.full.opacity(ink.night ? 0.34 : 0.28), soft = ink.soft
        return Canvas { c, s in
            for v in stride(from: HandLog.notch, through: most, by: HandLog.notch) {
                let x = wide / 2 + Self.x(v), hundred = v % 100 == 0, fifty = v % 50 == 0, h: CGFloat = hundred ? 26 : fifty ? 19 : 12, w: CGFloat = fifty ? 2 : 1.5
                c.fill(Path(roundedRect: CGRect(x: x - w / 2, y: 0, width: w, height: h), cornerRadius: w / 2), with: .color(v <= now ? full : pale))
                if hundred { c.draw(Text(verbatim: "\(v)").font(.system(size: 12, weight: v == now ? .semibold : .regular)).monospacedDigit().foregroundStyle(v == now ? full : soft), at: CGPoint(x: x, y: 47)) }
            }
        }
    }
}
private struct Notches: ScrollTargetBehavior {
    let gap: CGFloat
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let from = context.originalTarget.rect.origin.x, far = 50 * gap
        target.rect.origin.x = (min(max(target.rect.origin.x, from - far), from + far) / gap).rounded() * gap
    }
}

private struct HandRow: View {
    let entry: HandEntry, isLatest: Bool, isOpen: Bool
    let toggle: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @State private var ml: Int?
    @State private var top: Int?
    var body: some View {
        let e = entry, big = size.isAccessibilitySize, line = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        let much = ml.map(Times.ml) ?? e.amount
        VStack(alignment: .leading, spacing: 14) {
            line {
                Button { Touch.tick(); toggle() } label: {
                    HStack(spacing: 12) {
                        DrinkSign(kind: e.kind).frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title).font(.label).foregroundStyle(ink.full).lineLimit(1).minimumScaleFactor(0.7)
                            Text(big ? "\(much), \(Times.clock(e.at))" : Times.clock(e.at)).font(.small).foregroundStyle(ink.soft)
                        }
                        Spacer(minLength: 8)
                        if !big { Text(much).font(.system(.body, weight: .medium)).monospacedDigit().foregroundStyle(ink.full).contentTransition(ml == nil ? .numericText() : .identity).animation(.quick, value: e.sips) }
                        if !isLatest || isOpen { Image(systemName: "chevron.down").font(.system(.footnote, weight: .semibold)).foregroundStyle(ink.faint).rotationEffect(.degrees(isOpen ? 180 : 0)) }
                    }
                    .frame(minHeight: 56).contentShape(.rect)
                }
                .buttonStyle(BareButton()).accessibilityElement(children: .ignore).accessibilityLabel(e.title).accessibilityValue("\(much) at \(Times.clock(e.at))").accessibilityHint(isOpen ? "Hides the details" : "Changes or removes it").accessibilityAddTraits(.isButton)
                if isLatest, !isOpen { Button("Undo") { back() }.buttonStyle(UndoButton()).transition(.opacity).accessibilityLabel("Undo \(e.name.lowercased())") }
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 14) {
                    if e.kind == .other { HStack { RowTitle("What was it?"); TextField("Name", text: Binding(get: { e.word ?? "" }, set: { w in model.change(e.id) { $0.word = String(w.prefix(20)) } })).multilineTextAlignment(.trailing).font(.system(.body, weight: .medium)).submitLabel(.done) } }
                    if let was = e.ml { Amount(ml: Binding(get: { ml ?? was }, set: { ml = $0 }), most: top ?? max(e.kind.most, was)).onAppear { top = max(e.kind.most, was) }.onDisappear { top = nil } }
                    else { StepRow(title: "How many", value: Binding(get: { e.sips }, set: { n in model.change(e.id) { $0.sips = n } }), steps: Array(1...HandLog.most), words: { Times.count($0, "sip") }) }
                    DatePicker(selection: Binding(get: { e.at }, set: { t in model.change(e.id) { $0.at = min(t, Now.date) } }), in: Calendar.current.startOfDay(for: model.now)...model.now, displayedComponents: .hourAndMinute) { RowTitle("When") }
                    Button("Remove") { gone() }.buttonStyle(GlassButton(wide: true))
                }
                .padding(.bottom, 14).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.10))))
                .task(id: ml) { try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { keep() } }
                .onDisappear(perform: keep)
            }
        }
        .padding(.vertical, big ? 10 : 0).overlay(alignment: .top) { Rule().opacity(0.6) }
    }
    private func keep() { if let n = ml { ml = nil; model.change(entry.id) { $0.ml = n } } }
    private func back() {
        guard entry.kind == .sip, entry.sips > 1 else { return gone() }
        Touch.tick(); model.change(entry.id) { $0.sips -= 1 }; AccessibilityNotification.Announcement("One sip removed. \(Times.count(model.today.total, "sip")) today").post()
    }
    private func gone() { Touch.tick(); ml = nil; model.remove(entry.id); AccessibilityNotification.Announcement("Removed. \(Times.count(model.today.total, "sip")) today").post() }
}
private struct UndoButton: ButtonStyle {
    @Environment(\.ink) private var ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(.subheadline, weight: .semibold)).foregroundStyle(ink.page).padding(.horizontal, 14).frame(minHeight: 34).background(ink.full, in: .capsule(style: .circular)).give(c.isPressed, by: 4)
            .frame(minHeight: 44).contentShape(.rect)
    }
}


struct DrinkSign: View {
    let kind: HandDrink
    var poured = 0.0
    var share: Double?
    var sway = 0.0
    var line = 1.7
    @Environment(\.ink) private var ink
    @Environment(AppModel.self) private var model
    var body: some View {
        let night = ink.night, line = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        ZStack {
            Liquid(poured: poured, rest: share.map { kind.level.bottom + (kind.level.top - kind.level.bottom) * min(max($0, 0), 1) } ?? kind.level.rest, sway: sway, bottom: kind.level.bottom, top: kind.level.top)
                .fill(colour(night)).clipShape(Vessel(kind: kind, part: .body))
            Vessel(kind: kind, part: .body).stroke(ink.full, style: line)
            if share == nil || kind != .other { Vessel(kind: kind, part: .more).stroke(ink.full, style: line) }
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
    private func colour(_ night: Bool) -> Color {
        switch kind {
        case .sip, .glass, .bottle: model.selected.map { Hue.ink($0.accent.hue, $0.accent.saturation, night: night) } ?? Color(red: 0.16, green: 0.62, blue: 0.95)
        case .coffee: Color(red: night ? 0.62 : 0.42, green: night ? 0.40 : 0.25, blue: night ? 0.26 : 0.15)
        case .tea: Color(red: 0.86, green: 0.52, blue: 0.16)
        case .juice: Color(red: 1.0, green: 0.62, blue: 0.12)
        case .milk: night ? Color(white: 0.92) : Color(red: 0.90, green: 0.885, blue: 0.85)
        case .soft: Color(red: night ? 0.86 : 0.76, green: 0.20, blue: 0.24)
        case .other: share == nil ? .clear : model.selected.map { Hue.ink($0.accent.hue, $0.accent.saturation, night: night) } ?? ink.soft
        }
    }
}
private extension HandDrink {
    var level: (rest: Double, bottom: Double, top: Double) {
        switch self {
        case .sip: (0.62, 0.90, 0.12); case .glass: (0.48, 0.88, 0.20); case .bottle: (0.56, 0.92, 0.28); case .coffee: (0.56, 0.84, 0.38); case .tea: (0.56, 0.78, 0.41)
        case .juice: (0.50, 0.90, 0.28); case .milk: (0.60, 0.92, 0.40); case .soft: (0.52, 0.91, 0.18); case .other: (1, 0.84, 0.16)
        }
    }
}
private struct Liquid: Shape {
    var poured: Double, rest: Double, sway: Double
    let bottom: Double, top: Double
    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> { get { .init(poured, .init(rest, sway)) } set { poured = newValue.first; rest = newValue.second.first; sway = newValue.second.second } }
    nonisolated func path(in r: CGRect) -> Path {
        let t = poured - poured.rounded(.down)
        let y: Double = t == 0 ? rest : t < 0.16 ? mix(rest, bottom, smooth(t / 0.16)) : t < 0.52 ? mix(bottom, top, smooth((t - 0.16) / 0.36)) : t < 0.70 ? top : mix(top, rest, smooth((t - 0.70) / 0.30))
        let sway = self.sway + (t == 0 ? 0 : sin(t * 5.5 * .pi) * 0.055 * (1 - t)), h = r.height, w = r.width, at = r.minY + h * y
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: at + h * sway))
        p.addCurve(to: CGPoint(x: r.maxX, y: at - h * sway), control1: CGPoint(x: r.minX + w * 0.35, y: at + h * sway * 1.6), control2: CGPoint(x: r.minX + w * 0.65, y: at - h * sway * 1.6))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        return p
    }
    private nonisolated func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
    private nonisolated func smooth(_ x: Double) -> Double { let k = min(max(x, 0), 1); return k * k * (3 - 2 * k) }
}
private struct Vessel: Shape {
    enum Part { case body, more }
    let kind: HandDrink, part: Part
    nonisolated func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 40
        return (part == .body ? vessel : more).applying(CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: r.midX - 20 * k, ty: r.midY - 20 * k))
    }
    private nonisolated static func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
    private nonisolated static func tumbler(_ top: ClosedRange<Double>, _ foot: ClosedRange<Double>, _ a: Double, _ b: Double, round: Double) -> Path {
        var p = Path(); p.move(to: at(top.lowerBound, a)); p.addLine(to: at(top.upperBound, a))
        p.addArc(tangent1End: at(foot.upperBound, b), tangent2End: at(foot.lowerBound, b), radius: round); p.addArc(tangent1End: at(foot.lowerBound, b), tangent2End: at(top.lowerBound, a), radius: round); p.closeSubpath(); return p
    }
    private nonisolated var vessel: Path {
        var p = Path()
        switch kind {
        case .sip:
            p.move(to: Self.at(20, 4)); p.addCurve(to: Self.at(31, 24.5), control1: Self.at(23, 10.5), control2: Self.at(31, 17.5))
            p.addArc(center: Self.at(20, 24.5), radius: 11, startAngle: .zero, endAngle: .degrees(180), clockwise: false)
            p.addCurve(to: Self.at(20, 4), control1: Self.at(9, 17.5), control2: Self.at(17, 10.5)); p.closeSubpath()
        case .glass: p = Self.tumbler(9.5...30.5, 12.5...27.5, 6, 35.5, round: 3.5)
        case .bottle:
            p.move(to: Self.at(16, 10)); p.addLine(to: Self.at(24, 10)); p.addLine(to: Self.at(24, 12.5))
            p.addCurve(to: Self.at(28.5, 20), control1: Self.at(24, 16), control2: Self.at(28.5, 16.5)); p.addLine(to: Self.at(28.5, 34))
            p.addArc(tangent1End: Self.at(28.5, 37), tangent2End: Self.at(11.5, 37), radius: 3); p.addArc(tangent1End: Self.at(11.5, 37), tangent2End: Self.at(11.5, 20), radius: 3)
            p.addLine(to: Self.at(11.5, 20)); p.addCurve(to: Self.at(16, 12.5), control1: Self.at(11.5, 16.5), control2: Self.at(16, 16)); p.closeSubpath()
        case .coffee: p = Self.tumbler(8...27, 9...26, 14.5, 34, round: 6.5)
        case .tea:
            p.move(to: Self.at(6.5, 15.5)); p.addLine(to: Self.at(29.5, 15.5)); p.addCurve(to: Self.at(18, 31), control1: Self.at(29.5, 26), control2: Self.at(25, 31)); p.addCurve(to: Self.at(6.5, 15.5), control1: Self.at(11, 31), control2: Self.at(6.5, 26)); p.closeSubpath()
        case .juice: p = Self.tumbler(11...29, 13...27, 10.5, 36, round: 3)
        case .milk:
            p.move(to: Self.at(11, 16.5)); p.addLine(to: Self.at(29, 16.5)); p.addArc(tangent1End: Self.at(29, 37), tangent2End: Self.at(11, 37), radius: 2); p.addArc(tangent1End: Self.at(11, 37), tangent2End: Self.at(11, 16.5), radius: 2); p.closeSubpath()
        case .soft:
            p.move(to: Self.at(14.5, 4.5)); p.addLine(to: Self.at(25.5, 4.5)); p.addLine(to: Self.at(28.5, 9)); p.addLine(to: Self.at(28.5, 32)); p.addLine(to: Self.at(25.5, 36.5)); p.addLine(to: Self.at(14.5, 36.5)); p.addLine(to: Self.at(11.5, 32)); p.addLine(to: Self.at(11.5, 9)); p.closeSubpath()
        case .other: p.addEllipse(in: CGRect(x: 6.5, y: 6.5, width: 27, height: 27))
        }
        return p
    }
    private nonisolated var more: Path {
        var p = Path()
        switch kind {
        case .sip, .glass: break
        case .bottle: p.addRoundedRect(in: CGRect(x: 15, y: 3.5, width: 10, height: 6.5), cornerSize: CGSize(width: 1.6, height: 1.6))
        case .coffee:
            p.move(to: Self.at(27, 18)); p.addCurve(to: Self.at(26.2, 28.5), control1: Self.at(35, 17), control2: Self.at(35, 28.5))
            for x in [14.0, 21.0] { p.move(to: Self.at(x, 10)); p.addCurve(to: Self.at(x, 4), control1: Self.at(x - 2.4, 8), control2: Self.at(x + 2.4, 6)) }
        case .tea:
            p.move(to: Self.at(29.2, 18)); p.addCurve(to: Self.at(26.4, 26), control1: Self.at(35.5, 17), control2: Self.at(35, 25.5))
            p.move(to: Self.at(9.5, 36)); p.addLine(to: Self.at(26.5, 36)); p.move(to: Self.at(18, 10)); p.addCurve(to: Self.at(18, 4), control1: Self.at(15.6, 8), control2: Self.at(20.4, 6))
        case .juice: p.move(to: Self.at(19, 29)); p.addLine(to: Self.at(24, 5.5)); p.addLine(to: Self.at(29, 3.5))
        case .milk: p.move(to: Self.at(11, 16.5)); p.addLine(to: Self.at(14.5, 9)); p.addLine(to: Self.at(25.5, 9)); p.addLine(to: Self.at(29, 16.5)); p.move(to: Self.at(14.5, 9)); p.addLine(to: Self.at(14.5, 4.5)); p.addLine(to: Self.at(25.5, 4.5)); p.addLine(to: Self.at(25.5, 9))
        case .soft: p.move(to: Self.at(11.5, 9)); p.addLine(to: Self.at(28.5, 9)); p.move(to: Self.at(11.5, 32)); p.addLine(to: Self.at(28.5, 32))
        case .other: p.move(to: Self.at(20, 14)); p.addLine(to: Self.at(20, 26)); p.move(to: Self.at(14, 20)); p.addLine(to: Self.at(26, 20))
        }
        return p
    }
}
