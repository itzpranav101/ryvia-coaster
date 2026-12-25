import CoasterKit
import SwiftUI

struct LightPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.ink) private var ink

    var body: some View {
        if let c = model.selected {
            VStack(alignment: .leading, spacing: 0) {
                HStack { Text("Light").font(.display).foregroundStyle(ink.full).accessibilityAddTraits(.isHeader); Spacer(); WhichCoaster() }.frame(minHeight: 44).padding(.top, 14).padding(.horizontal, 28).arrive(0).room(model.sheet == .hours)
                Text(headline(c)).lineLimit(size.isAccessibilitySize ? 2 : 3).minimumScaleFactor(size.isAccessibilitySize ? 0.5 : 1).font(.label).foregroundStyle(ink.soft).padding(.top, 4).padding(.horizontal, 28).contentTransition(.opacity).arrive(1).room(model.sheet == .hours)
                LowerPart {
                    if let plan = c.session.lightPlan {
                        list(c, plan).once().padding(.horizontal, 28).room(model.sheet != nil)
                    } else {
                        Text(c.isReachable ? "Reading the light of your coaster" : "Your lights appear here when \(c.name) is within reach.").font(.label).foregroundStyle(ink.soft).padding(.horizontal, 28).padding(.bottom, 40).arrive(2)
                    }
                }
            }
            .padding(.bottom, 14)
            .id(c.id).transition(.turn)
        }
    }

    @ViewBuilder private func list(_ c: Coaster, _ plan: LightPlan) -> some View {
        let parts = plan.isOn ? WeekLight(plan.periods).parts : []
        VStack(alignment: .leading, spacing: Measure.gap) {
            if parts.isEmpty {
                Text(plan.isOn ? "No lights yet. The ring stays dark until something is due." : "Give parts of your day their own light. Add a time, or start from an idea.").font(.label).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).arrive(2)
                ForEach(Array(LightIdea.all.prefix(2).enumerated()), id: \.element.id) { IdeaRow(idea: $1, brief: size > .large).arrive(3 + $0) }
            } else if parts.count <= 4 || size.isAccessibilitySize { rows(c, parts) }
            else { ScrollView { rows(c, parts).padding(.horizontal, 28) }.scrollIndicators(.hidden).contentMargins(.bottom, 20, for: .scrollContent).frame(height: 330).mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24) } }.padding(.horizontal, -28) }
            Button("Add a time") { model.addHours(on: c) }.buttonStyle(GlassButton(wide: true, tall: true)).arrive(parts.isEmpty ? 5 : min(parts.count, 4) + 2)
        }
        .animation(.settle, value: parts).onChange(of: parts.count, initial: true) { model.lightRows = parts.count }
    }
    private func rows(_ c: Coaster, _ parts: [DayPart]) -> some View {
        VStack(alignment: .leading, spacing: Measure.gap) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                let on = c.isOn && !c.lampOn && p.shines(day: model.weekday, minute: Times.minute(of: model.now)), name = LookIdea.name(of: p.look) ?? LightWords.name(p.look)
                let words = (on ? "Now: " : "") + (p.days == .everyDay ? name : "\(name), \(DayPicker.words(p.days).keepingDays)")
                Button { Touch.settle(); model.openHours(i, on: c) } label: {
                    HStack(spacing: 14) {
                        LookRing(look: p.look, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.isAllDay ? "All day" : "\(Times.short(minute: p.from)) \u{2013} \(Times.short(minute: p.to))").font(.system(.title3, weight: .regular).width(.expanded)).foregroundStyle(ink.full).lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
                            Text(words).font(.small).foregroundStyle(ink.soft).lineLimit(size.isAccessibilitySize ? 3 : 1).multilineTextAlignment(.leading).contentTransition(.opacity).animation(.quick, value: words)
                        }
                        Spacer(minLength: 0)
                        CallsMark(calls: p.calls).font(.system(size: 14, weight: .medium)).foregroundStyle(ink.soft)
                    }
                    .padding(.leading, 12).padding(.trailing, 20).padding(.vertical, 9).glassCard(Measure.card)
                }
                .buttonStyle(CardButton()).accessibilityElement(children: .combine).accessibilityHint("Changes this time").arrive(2 + i)
            }
        }
    }

    private func headline(_ c: Coaster) -> String {
        if c.isReachable, let t = c.liveTimer, c.trying == nil, !c.lampOn || t.phase == .ringing {
            if t.phase == .ringing { return "Your timer is ringing" }
            if t.phase == .paused { return "Timer light, paused" }
            return "Timer light until \(Times.clock(model.now.addingTimeInterval(c.session.timerRemaining(at: model.now) ?? 0)))"
        }
        guard c.isOn else { return "Switched off" }
        if case .failed(let why) = c.session.lightPlanSave, why != Coaster.overtaken { return "\(c.name) is offline. It gets this when it\u{2019}s back" }
        if let l = c.trying, l != nowLook(c) { return "Showing \((LookIdea.name(of: l) ?? LightWords.name(l)).lowercasedFirst)" }
        if c.lampOn { return "Lamp mode is on, so these times are paused" }
        guard c.session.lightPlan != nil else { return "" }
        guard let p = c.session.lightPlan, p.isOn, let h = p.ribbon(on: model.now).first(where: { Times.minute(of: model.now) < $0.to }) else { return "The ring fills with your sips" }
        let until = h.isAllDay ? "" : " until \(Times.clock(minute: h.ends))"
        return (LookIdea.name(of: h.look) ?? LightWords.name(h.look)) + until
    }

    private func nowLook(_ c: Coaster) -> LightLook? {
        guard let p = c.session.lightPlan, let i = p.period(at: model.now, calendar: .current), p.periods.indices.contains(i) else { return nil }
        return p.periods[i].look
    }

}

enum LightWords {
    static func name(_ l: LightLook) -> String {
        if l.isDark { return "Off" }
        let c = Hue.name(l.hue, l.saturation)
        switch l.effect {
        case .steady: return "\(c) light"
        case .breathe: return "\(c), breathing"
        case .progress: return "\(c), filling with your sips"
        case .countdown: return "\(c), counting down"
        case .drift: return "\(c) into \(Hue.name(l.hue2, l.saturation).lowercased())"
        case .ember: return "Ember in \(c.lowercased())"
        case .wave: return "\(c) wave"
        case .comet: return "\(c) comet"
        case .stars: return "\(c) stars"
        case .rainbow: return "Rainbow"
        case .aurora: return "Northern lights in \(c.lowercased())"
        case .fire: return "Fire in \(c.lowercased())"
        case .ocean: return "Ocean in \(c.lowercased())"
        case .lava: return "Lava lamp in \(c.lowercased())"
        case .rain: return "Rain in \(c.lowercased())"
        case .storm: return "Storm in \(c.lowercased())"
        case .dark: return "Off"
        }
    }
}
extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
    var keepingDays: String { Calendar.current.weekdaySymbols.contains { hasPrefix($0) } ? self : lowercasedFirst }
}

struct ColourStrip: View {
    var hue: UInt8, saturation: UInt8
    let changed: (UInt8, UInt8) -> Void
    var ended: () -> Void = {}
    static let warm = 0.13, whites = 0.19
    private static let table: [(p: Double, hue: Double)] = [(whites, 0), (0.42, 33), (0.55, 66), (0.64, 116), (0.80, 178), (0.90, 206), (1, 255)]
    private static func between(_ v: Double, _ from: (Int) -> Double, _ to: (Int) -> Double) -> Double {
        for i in 1..<table.count where v <= from(i) || i == table.count - 1 { return to(i - 1) + (to(i) - to(i - 1)) * min(max((v - from(i - 1)) / (from(i) - from(i - 1)), 0), 1) }
        return 0
    }
    private static let stops: [Gradient.Stop] = {
        var all: [Gradient.Stop] = [.init(color: Hue.paint(20, 0), location: 0), .init(color: Hue.paint(20, 130), location: warm)]
        for i in 1...40 { let p = warm + (1 - warm) * Double(i) / 40, c = colour(p); all.append(.init(color: Hue.paint(c.0, c.1), location: p)) }
        return all
    }()

    static func place(_ h: UInt8, _ s: UInt8) -> Double {
        if s <= 130 { return Double(s) / 130 * warm }
        if s < 228, h <= 20 { return warm + (whites - warm) * Double(s - 130) / 98 }
        return between(Double(h), { table[$0].hue }, { table[$0].p })
    }
    static func colour(_ p: Double) -> (UInt8, UInt8) {
        if p <= warm { return (20, UInt8(clamping: Int((p / warm * 130).rounded()))) }
        if p < whites { let t = (p - warm) / (whites - warm); return (UInt8(clamping: Int((20 * (1 - t)).rounded())), UInt8(clamping: Int((130 + 97 * t).rounded()))) }
        return (UInt8(clamping: Int(between(p, { table[$0].p }, { table[$0].hue }).rounded())), 230)
    }

    var body: some View {
        Strip(place: Self.place(hue, saturation), inset: 23, height: 54, set: { p in
            let c = Self.colour(p)
            if Hue.name(c.0, c.1) != Hue.name(hue, saturation) { Touch.tick() }
            if c.0 != hue || c.1 != saturation { changed(c.0, c.1) }
        }, ended: ended) { held in
            Capsule(style: .circular).fill(LinearGradient(stops: Self.stops, startPoint: .leading, endPoint: .trailing)).frame(height: held ? 42 : 36)
        } thumb: { held in
            Circle().fill(Hue.paint(hue, saturation)).overlay { Circle().strokeBorder(.white, lineWidth: 3.5) }.shadow(color: .black.opacity(0.3), radius: 8, y: 2).frame(width: held ? 54 : 44, height: held ? 54 : 44)
        }
        .accessibilityElement().accessibilityLabel("Colour").accessibilityValue(Hue.name(hue, saturation))
        .accessibilityAdjustableAction { d in let c = Self.colour(min(max(Self.place(hue, saturation) + (d == .increment ? 0.04 : -0.04), 0), 1)); changed(c.0, c.1); ended() }
    }
}

struct Brightness: View {
    let look: LightLook
    let changed: (UInt8) -> Void
    var body: some View {
        AmountStrip(title: "Brightness", amount: Binding(get: { Double(look.level) / 100 }, set: { v in let n = UInt8(max(5, Int((v * 100).rounded()))); if n != look.level { changed(n) } }), colours: [Hue.paint(look.hue, look.saturation).opacity(0.12), Hue.paint(look.hue, look.saturation)], least: 0.05)
    }
}

struct LookPaint: View {
    let look: LightLook
    @Environment(\.ink) private var ink
    var body: some View {
        let a = Hue.paint(look.hue, look.saturation), k = 0.35 + 0.65 * Double(look.level) / 100
        ZStack {
            Rectangle().fill(ink.night ? Color(white: 1, opacity: 0.13) : Color(white: 0.27))
            Group {
                switch look.effect {
                case .dark: EmptyView()
                case .steady: Rectangle().fill(a)
                case .breathe: LinearGradient(colors: [a.opacity(0.4), a, a.opacity(0.4)], startPoint: .top, endPoint: .bottom)
                case .progress: LinearGradient(colors: [a, a, a.opacity(0.35)], startPoint: .leading, endPoint: .trailing)
                case .countdown: LinearGradient(colors: [a.opacity(0.35), a, a], startPoint: .leading, endPoint: .trailing)
                case .drift, .aurora, .ocean, .lava, .rain, .storm: LinearGradient(colors: [a, Hue.paint(look.hue2, look.saturation)], startPoint: .leading, endPoint: .trailing)
                case .wave: LinearGradient(colors: [a.opacity(0.35), a, a.opacity(0.35), a, a.opacity(0.35)], startPoint: .leading, endPoint: .trailing)
                case .comet: LinearGradient(stops: [.init(color: a.opacity(0.22), location: 0), .init(color: a, location: 0.82), .init(color: a.opacity(0.22), location: 0.92)], startPoint: .leading, endPoint: .trailing)
                case .stars: Canvas { c, s in
                    c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(a.opacity(0.32)))
                    for n in 0..<Int(s.width / 9 + 1) { let y = CGFloat((n * 37 + 11) % 100) / 100, r = CGFloat(1 + n * 7 % 3) * 0.75; c.fill(Path(ellipseIn: CGRect(x: CGFloat(n) * 9 + 3 - r, y: 6 + y * (s.height - 12) - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.92))) }
                }
                case .rainbow: LinearGradient(colors: (0...8).map { Hue.paint(UInt8(truncatingIfNeeded: Int(look.hue) + $0 * 32), look.saturation) }, startPoint: .leading, endPoint: .trailing)
                case .ember, .fire: RadialGradient(colors: [a, a.opacity(0.45)], center: .init(x: 0.35, y: 0.9), startRadius: 0, endRadius: 70)
                }
            }
            .opacity(look.isDark ? 0 : k)
        }
    }
}


struct IdeaRow: View {
    let idea: LightIdea
    var brief = false
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    var body: some View {
        Button { model.use(idea) } label: {
            HStack(spacing: 16) {
                GeometryReader { g in
                    let parts = LightPlan(isOn: true, periods: idea.periods).ribbon(on: model.now)
                    HStack(spacing: 1.5) { ForEach(parts) { p in LookPaint(look: p.look).frame(width: max(3, g.size.width * CGFloat(p.to - p.from) / 1440 - 1.5)) } }
                }
                .frame(width: 92, height: 34).clipShape(.rect(cornerRadius: 12))
                RowTitle(idea.name, note: brief ? nil : idea.note).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(WordButton())
    }
}
struct IdeasSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        SheetPage(title: "Whole-day plans") {
            Text("Each one replaces your times. Your own are kept here.").font(.label).foregroundStyle(.secondary)
            if let c = model.selected, let mine = model.desk.kept(for: c.id), mine != c.session.lightPlan?.periods { IdeaRow(idea: LightIdea(name: "Your own", note: "The times you made yourself.", periods: mine)) }
            if let c = model.selected, let mine = model.desk.kept(for: c.id, as: .changed), mine != c.session.lightPlan?.periods, mine != model.desk.kept(for: c.id) { IdeaRow(idea: LightIdea(name: "Your last one", note: "A ready-made day, the way you changed it.", periods: mine)) }
            ForEach(LightIdea.all) { IdeaRow(idea: $0) }
        }
    }
}

struct AlertsSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let c = model.selected, let plan = c.session.lightPlan {
            let hue = plan.alert.ownColour ? plan.alert.hue : c.accent.hue, sat = plan.alert.ownColour ? plan.alert.saturation : c.accent.saturation
            SheetPage(title: "How it alerts you") {
                Text("What your coaster does when a drink reminder or a timer is due. Alarms can have their own.").font(.label).foregroundStyle(.secondary)
                PatternPicker(pattern: Binding(get: { plan.alert.pattern }, set: { v in model.alert(on: c) { $0.pattern = v } }), hue: hue, saturation: sat)
                SwitchRow("Use the colour that is on at that time", note: "Off lets you pick one colour for drink reminders. A timer rings in its own colour.", isOn: Binding(get: { !plan.alert.ownColour }, set: { v in model.alert(on: c) { $0.ownColour = !v } }))
                if plan.alert.ownColour { ColourStrip(hue: plan.alert.hue, saturation: plan.alert.saturation) { h, s in model.alert(on: c) { $0.hue = h; $0.saturation = s } } }
                if c.session.supportsPress { SilentRow(coaster: c) }
                if let s = c.session.draft, !c.isSilent {
                    SwitchRow("Chirp for drink reminders", note: c.chirpNote, isOn: Binding(get: { s.escalate.contains(.buzz) }, set: { v in c.session.edit { if v { $0.escalate.insert(.buzz) } else { $0.escalate.remove(.buzz) } } }))
                    SwitchRow("Vibrate for drink reminders", note: c.vibrationNote, isOn: Binding(get: { s.escalate.contains(.vibrate) }, set: { v in c.session.edit { if v { $0.escalate.insert(.vibrate) } else { $0.escalate.remove(.vibrate) } } }))
                }
                Button("Try it on \(c.name)") { Touch.settle(); c.ask(.testReminder) }.buttonStyle(SolidButton()).disabled(!c.isReachable || !c.isOn || c.lampOn)
                if c.isReachable, c.lampOn || !c.isOn { Text(c.isOn ? "Exit lamp mode to try it." : "Switch the coaster on to try it.").font(.small).foregroundStyle(.secondary) }
                else if let m = c.missed { Text(m).font(.small).foregroundStyle(.secondary).transition(.opacity) }
            }
            .onChange(of: [Int(plan.alert.pattern.rawValue), Int(hue), Int(sat)], initial: true) { model.tryAlert(plan.alert.pattern, hue: hue, saturation: sat, on: c) }
            .onDisappear { model.tryAlert(nil, on: c) }
        }
    }
}

struct PatternPicker: View {
    @Binding var pattern: AlertPattern
    var hue: UInt8, saturation: UInt8
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        HStack(spacing: 0) {
            ForEach(AlertPattern.allCases, id: \.self) { p in
                let on = p == pattern
                Button { Touch.tick(); withAnimation(.quick) { pattern = p } } label: {
                    VStack(spacing: 10) {
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: calm)) { t in ring(p, calm ? 0.35 : t.date.timeIntervalSinceReferenceDate) }.frame(width: 62, height: 62).opacity(on ? 1 : 0.6)
                        Text(p.word).font(.small).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? ink.full : ink.soft)
                    }
                    .frame(maxWidth: .infinity).contentShape(.rect)
                }
                .buttonStyle(BareButton()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    private func ring(_ p: AlertPattern, _ t: Double) -> some View {
        let colour = Hue.ink(hue, saturation)
        return Canvas { c, s in
            let r: CGFloat = min(s.width, s.height) / 2 - 5
            for i in 0..<16 {
                let turn = (Double(i) + 0.5) / 16, k = Self.level(p, t, turn), a = CGFloat(turn * 2 * Double.pi + Double.pi / 2)
                let x: CGFloat = s.width / 2 + CoreGraphics.cos(a) * r, y: CGFloat = s.height / 2 + CoreGraphics.sin(a) * r
                c.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(colour.opacity(0.14 + 0.86 * k)))
            }
        }
    }
    nonisolated private static func level(_ p: AlertPattern, _ t: Double, _ turn: Double) -> Double {
        switch p {
        case .breathe: return 0.5 - 0.5 * cos(t * 2 * Double.pi / 2.4)
        case .flash: let w: Double = 0.5 - 0.5 * cos(t * 2 * Double.pi); return pow(w, 2.4)
        case .orbit:
            var d: Double = (t / 1.5).truncatingRemainder(dividingBy: 1) - turn; if d < 0 { d += 1 }
            return pow(max(0, 1 - d / 0.5), 2)
        case .ripple:
            let u: Double = abs((t / 2).truncatingRemainder(dividingBy: 1) * 2 - 1), side: Double = min(turn, 1 - turn) * 2
            return pow(max(0, 1 - abs(side - (1 - u)) / 0.35), 1.5)
        }
    }
}
