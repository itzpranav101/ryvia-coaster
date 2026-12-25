import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var known: Set<AppModel.Page> = []
    @State private var leaves = false
    @State private var stood = false

    var body: some View {
        let ink = Ink(night: model.isNight)
        ZStack {
            StageView(director: model.director).ignoresSafeArea()
            LampRoom()
            Shade()
            Group {
                switch model.place {
                case .boot where model.isAskingLook: LookChooser().transition(.opacity)
                case .boot: Color.clear.contentShape(.rect).onTapGesture { model.skipFilm() }.accessibilityElement().accessibilityLabel("Skip the opening").accessibilityAddTraits(.isButton).accessibilityAction { model.skipFilm() }.accessibilityHidden(!model.isFilming).transition(.opacity)
                case .setup: SetupPages().transition(.turn)
                case .all: AllCoasters().transition(.turn)
                case .pages: pages(ink).room(hidden).accessibilityHidden(hidden).background { if hidden { Beside { model.sheet = nil } } }.transition(.turn)
                }
            }
        }
        .steps(depth, as: \.rise)
        .environment(\.ink, ink).environment(\.travel, model.travel)
        .preferredColorScheme(model.isLampMode ? .dark : model.preferences.appearance == .automatic ? nil : model.preferences.appearance == .dark ? .dark : .light)
        .overlay { (model.isNight ? Color.black : Color(white: 0.95)).opacity(model.curtain ? 1 : 0).ignoresSafeArea().allowsHitTesting(false) }
        .statusBarHidden(model.place == .boot).persistentSystemOverlays(model.place == .boot ? .hidden : .automatic)
        .tint(ink.full)
        .sheet(item: Bindable(model).sheet) { sheet($0).modifier(SheetInk()).environment(\.sheetMoved, follow).preferredColorScheme(model.isNight ? .dark : .light) }
        .environment(\.sheetLeaves, leaves)
        .onChange(of: model.sheet) { _, new in leaves = false; stood = false; if model.place == .pages { model.director.go(model.director.shot, time: new == nil ? 0.80 : 0.72) } }
        .onChange(of: calm) { model.director.calm = calm }
        .onChange(of: size, initial: true) { model.system(bigText: size.isAccessibilitySize) }
        .onAppear { model.begin(night: scheme == .dark) }
        .onChange(of: scheme) { if !model.isLampMode { model.system(night: scheme == .dark) } }
        .onChange(of: model.isLampMode) { _, on in
            if !on, let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { model.system(night: s.traitCollection.userInterfaceStyle == .dark) }
        }
        .onChange(of: phase) { if phase == .background { model.left() } else if phase == .active { model.cameBack() } }
        .onOpenURL { model.open($0) }
        .background(.black)
    }

    private var hidden: Bool { switch model.sheet { case .settings, .drinks: !leaves; default: false } }
    private func follow(_ y: CGFloat) {
        guard model.place == .pages, let way = way(of: model.sheet) else { return }
        if !stood { stood = y < way.rest + 40 }
        else if !leaves, y > way.rest + 70 { leaves = true; model.director.go(way.free, time: 0.80) }
        else if leaves, y < way.rest + 40 { leaves = false; model.director.go(way.under, time: 0.60) }
    }
    private func way(of sheet: AppModel.Sheet?) -> (rest: CGFloat, under: Shot, free: Shot)? {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        let high = w.bounds.height
        switch sheet {
        case .settings where model.page == .home: return (high - Self.settings * (high - w.safeAreaInsets.top), .settings, size.isAccessibilitySize ? .homeHigh : model.isLampMode ? .homeLamp : .home)
        case .drinks where model.page == .home: return (high - DrinksSheet.tall * (high - w.safeAreaInsets.top), .days, size.isAccessibilitySize ? .homeHigh : .home)
        case .hours where model.page == .light: return (high - HoursSheet.low - w.safeAreaInsets.bottom / 2, .lightAbove(model.desk.shot), .light(model.desk.shot, rows: model.lightRows))
        default: return nil
        }
    }
    private static let settings: CGFloat = 0.66
    private var depth: Int { switch model.place { case .setup: model.setup.isShort || model.setup.isAdding ? 2 : 0; case .all: 1; default: model.isLampMode ? 1 : 0 } }

    private func pages(_ ink: Ink) -> some View {
        VStack(spacing: 0) {
            ZStack {
                switch model.page {
                case .home: HomePage().environment(\.known, known.contains(.home)).transition(.turn)
                case .timer: TimerPage().environment(\.known, known.contains(.timer)).transition(.turn)
                case .days: DaysPage().environment(\.known, known.contains(.days)).transition(.turn)
                case .light: LightPage().environment(\.known, known.contains(.light)).transition(.turn)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { TouchLayer(page: model.page) }
            if !model.isLampMode { PageMenu(ink: ink, light: bead(ink)).arrive(2).environment(\.travel, 0).environment(\.rise, 1).transition(.asymmetric(insertion: .identity, removal: calm ? .opacity : .move(edge: .bottom).combined(with: .opacity))) }
        }
        .animation(.settle, value: model.isLampMode)
        .task(id: [model.page.rawValue, model.selectedID?.uuidString ?? ""]) {
            try? await Task.sleep(for: .seconds(0.7)); if Task.isCancelled { return }
            model.travel = 0
            try? await Task.sleep(for: .seconds(0.7)); if !Task.isCancelled { known.insert(model.page) }
        }
    }

    private func bead(_ ink: Ink) -> Color {
        guard let c = model.selected, c.isOn, c.isReachable, let g = c.glow.last else { return ink.full.opacity(0.5) }
        return Hue.ink(g.hue, g.saturation, night: ink.night)
    }

    @ViewBuilder private func sheet(_ s: AppModel.Sheet) -> some View {
        switch s {
        case .settings(let id): Held(model.coaster(id)) { CoasterSettingsSheet(coaster: $0).presentationDetents([.fraction(Self.settings), .large]).presentationBackgroundInteraction(.enabled(upThrough: .fraction(Self.settings))) }
        case .alarm(let c, let id): Held(model.coaster(c)) { AlarmSheet(coaster: $0, id: id).presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium)) }
        case .hours: HoursSheet().presentationBackgroundInteraction(.enabled(upThrough: .height(HoursSheet.tall)))
        case .ideas: IdeasSheet().presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
        case .alerts: AlertsSheet().presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
        case .app: AppSettingsSheet().presentationDetents([.large])
        case .drinks: DrinksSheet().presentationDetents([.fraction(DrinksSheet.tall), .large]).presentationBackgroundInteraction(.enabled(upThrough: .fraction(DrinksSheet.tall)))
        }
    }
}

struct Beside: View {
    let close: () -> Void
    var body: some View { Color.clear.contentShape(.rect).onTapGesture(perform: close).ignoresSafeArea().accessibilityHidden(true) }
}

private struct PageMenu: View {
    let ink: Ink, light: Color
    @Environment(AppModel.self) private var model
    @State private var middles = [CGFloat](repeating: 0, count: Self.pages.count)
    @State private var ends: CGFloat?
    @State private var begins: CGFloat?
    @State private var finger: CGFloat?
    @State private var over: Int?
    @GestureState private var slides = false
    private static let pages = AppModel.Page.allCases
    private var at: Int { Self.pages.firstIndex(of: model.page) ?? 0 }
    private var reach: CGFloat { if let ends, let begins { max((begins - ends) / 2, 0) + 0.5 } else { 18 } }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.pages.enumerated()), id: \.element) { i, p in
                let on = i == over ?? at
                if i > 0 { Spacer(minLength: 6) }
                Button { model.go(p) } label: {
                    ZStack(alignment: i == 0 ? .leading : i == Self.pages.count - 1 ? .trailing : .center) {
                        Text(p.rawValue).font(.system(.body, weight: .regular)).foregroundStyle(ink.soft).opacity(on ? 0 : 1)
                        Text(p.rawValue).font(.system(.body, weight: .semibold)).foregroundStyle(ink.full).opacity(on ? 1 : 0).accessibilityHidden(true)
                    }
                    .animation(.easeOut(duration: 0.18), value: on).lineLimit(1).frame(minHeight: 52).contentShape(Wide(reach: reach))
                }
                .buttonStyle(.plain).accessibilityLabel(p.rawValue).accessibilityAddTraits(i == at ? [.isSelected, .isButton] : .isButton)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("menu")) } action: { middles[i] = $0.midX; if i == 0 { ends = $0.maxX } else if i == 1 { begins = $0.minX } }
            }
        }
        .padding(.horizontal, Measure.edge).coordinateSpace(.named("menu"))
        .overlay(alignment: .bottom) { Bead(centres: middles, index: at, colour: light, finger: finger).padding(.bottom, 5).allowsHitTesting(false) }
        .contentShape(.rect)
        .highPriorityGesture(DragGesture(minimumDistance: 10, coordinateSpace: .named("menu")).updating($slides) { _, on, _ in on = true }.onChanged { slide(to: $0.location.x) }.onEnded { _ in if let over { model.go(Self.pages[over]) } })
        .onChange(of: slides) { if !slides { finger = nil; over = nil } }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private func slide(to x: CGFloat) {
        guard let first = middles.first, let last = middles.last, first < last else { return }
        let x = min(max(x, first), last), near = middles.indices.min { abs(middles[$0] - x) < abs(middles[$1] - x) } ?? at
        if over == nil { Touch.prepare() }
        if near != over ?? at { Touch.tick() }
        finger = x; over = near
    }
    private struct Wide: Shape { let reach: CGFloat; func path(in r: CGRect) -> Path { Path(r.insetBy(dx: -reach, dy: 0)) } }
}

private struct TouchLayer: View {
    let page: AppModel.Page
    @Environment(AppModel.self) private var model
    @State private var angle: Double?
    @State private var last: CGPoint?

    var body: some View {
        GeometryReader { g in
            Color.clear.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: page == .timer ? 2 : 8, coordinateSpace: .global).onChanged { moved($0) }.onEnded { ended($0) })
                .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tapped($0.location) })
        }
        .accessibilityElement().accessibilityLabel(label).accessibilityValue(value).accessibilityHidden(page == .days || page == .light)
        .accessibilityActions {
            if let c = model.selected, c.canChange, canPress(c) { Button(pressWords(c)) { model.press(c) } }
            if page == .timer, model.canTurn, model.dial.kind == .alarm {
                Button("One hour later") { model.beginTurn(); model.turn(by: 60.0 / 720); model.endTurn() }
                Button("One hour earlier") { model.beginTurn(); model.turn(by: -60.0 / 720); model.endTurn() }
            }
        }
        .accessibilityAdjustableAction { d in
            guard model.canTurn else { if page == .home { model.step(by: d == .increment ? 1 : -1) }; return }
            model.beginTurn(); model.turn(by: (d == .increment ? 1 : -1) * (model.dial.kind == .timer ? 1.0 / 60 : 5.0 / 720)); model.endTurn()
        }
    }
    private var label: String { page == .timer ? (model.dial.kind == .alarm ? "Alarm dial" : model.canTurn ? "Timer dial" : "Timer on \(model.selected?.name ?? "your coaster")") : page == .home ? model.selected?.name ?? "Coaster" : "Your coaster" }
    private var value: String {
        if page == .timer, model.canTurn { return model.dial.kind == .timer ? Times.count(model.dial.minutes, "minute") : Times.clock(minute: model.dial.alarmMinute) }
        let d = model.selected?.disc(now: model.now); return [d?.big, d?.small.replacingOccurrences(of: "\n", with: " ")].compactMap { $0 }.joined(separator: " ")
    }
    private var screen: CGSize { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.size }.first ?? .zero }

    private func canPress(_ c: Coaster) -> Bool { page == .home || page == .timer && c.isRinging }
    private func tapped(_ p: CGPoint) {
        guard let c = model.selected, canPress(c) else { return }
        let s = model.director.spot(in: screen)
        if hypot(p.x - s.centre.x, p.y - s.centre.y) < s.radius * 0.8 { model.press(c) }
    }
    private func pressWords(_ c: Coaster) -> String {
        c.isRinging ? "Stop the ringing" : c.isDue ? "Skip this reminder" : !c.isOn ? "Switch on" : c.lampOn ? "Exit lamp mode" : c.pressAction == .lamp ? "Lamp mode" : "Switch off"
    }

    private func moved(_ v: DragGesture.Value) {
        switch page {
        case .timer:
            guard model.canTurn else { return }
            let s = model.director.spot(in: screen), p = v.location, a = atan2(p.y - s.centre.y, p.x - s.centre.x)
            if angle == nil {
                let d = hypot(v.startLocation.x - s.centre.x, v.startLocation.y - s.centre.y)
                guard d > s.radius * 0.35, d < s.radius * 1.75 else { return }
                angle = atan2(v.startLocation.y - s.centre.y, v.startLocation.x - s.centre.x); model.beginTurn()
            }
            guard let old = angle else { return }
            var d = a - old; if d > .pi { d -= 2 * .pi }; if d < -.pi { d += 2 * .pi }
            angle = a; model.turn(by: d / (2 * .pi))
        case .home:
            let x = v.translation.width, next = model.coasters.indices.contains(model.selectedIndex + (x < 0 ? 1 : -1))
            guard abs(x) > abs(v.translation.height) else { return }
            model.director.slide(to: Float(-x) * (next ? 0.37 : 0.09))
        case .light:
            let q = last ?? v.startLocation
            model.director.walk(by: [Float(-(v.location.x - q.x)) * 0.0085, Float(v.location.y - q.y) * 0.0035]); last = v.location
        default: break
        }
    }
    private func ended(_ v: DragGesture.Value) {
        if angle != nil { angle = nil; model.endTurn() }
        last = nil; model.director.endSlide()
        if page == .light { model.director.endWalk(velocity: [Float(-v.velocity.width) * 0.0085, Float(v.velocity.height) * 0.0035]) } else { model.director.endWalk() }
        if page == .home, abs(v.translation.width) > 40 || abs(v.predictedEndTranslation.width) > 160, abs(v.translation.width) > abs(v.translation.height) { model.step(by: v.translation.width < 0 ? 1 : -1) }
    }
}
