import CoasterKit
import CoasterSmart
import SwiftUI

struct HomePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.travel) private var travel
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if let c = model.selected {
            let lamp = model.isLampMode
            VStack(alignment: .leading, spacing: 0) {
                CoasterHeader(coaster: c, isLamp: lamp).id(calm && lamp).transition(.opacity).arrive(0)
                ZStack(alignment: .bottom) {
                    if lamp { LampPage(coaster: c).padding(.bottom, 20).transition(.turn) } else {
                        LowerPart {
                            today(c).arrive(1)
                            actions(c).padding(.top, Measure.gap)
                        }
                        .padding(.bottom, 14).transition(.turn)
                    }
                }
            }
            .padding(.horizontal, Measure.edge)
            .id(c.id).transition(.turn)
        }
    }

    private func today(_ c: Coaster) -> some View {
        return VStack(alignment: .leading, spacing: 14) {
            if size.isAccessibilitySize {
                let d = c.disc(now: model.now)
                Text([d.big, d.small.replacingOccurrences(of: "\n", with: " ")].filter { !$0.isEmpty }.joined(separator: " ")).font(.figure).monospacedDigit().foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true)
            }
            Button { model.go(.days) } label: {
                SipsCard(day: line(c), goal: model.goal, state: c.isDue || more ? nil : state(model.pace), sentence: c.isDue ? "Take a sip, put it back, and it stops" : sentence(model.pace), glow: c.glow, isSeen: model.sheet == nil, corner: more)
            }
            .buttonStyle(CardButton()).accessibilityHint("Shows your days").animation(.settle, value: model.today.total)
            .overlay(alignment: .topTrailing) {
                if more { Button("+1 sip") { Touch.settle(); model.add(.sip); used = model.now; AccessibilityNotification.Announcement("One more sip. \(Times.count(model.today.total, "sip")) today").post() }.buttonStyle(MoreButton()).padding(.top, 8).padding(.trailing, 12).transition(calm ? .opacity : .scale(scale: 0.8, anchor: .trailing).combined(with: .opacity)).accessibilityLabel("Add one more sip to the last one") }
            }
            .animation(calm ? .quick : .spring(duration: 0.40, bounce: 0.22), value: more)
        }
    }

    private var more: Bool { !size.isAccessibilitySize && (model.lastLift(within: 15) != nil || model.now.timeIntervalSince(used) < 5 && model.lastLift(within: 300) != nil) }
    @State private var used = Date.distantPast

    private func line(_ c: Coaster) -> SipLines.Day {
        let cal = Calendar.current, several = model.coasters.count > 1, now = cal.dateInterval(of: .minute, for: model.now)?.start ?? model.now
        let from = cal.dateInterval(of: .hour, for: model.wake)?.start ?? model.wake
        let to = cal.dateInterval(of: .hour, for: model.sleep.addingTimeInterval(-1))?.end ?? model.sleep
        return .init(sips: model.today.marks(model.handToday).map { s in .init(id: s.id, date: s.date, place: several ? s.coaster.flatMap(model.coaster).map { "at \($0.name)" } : nil, count: s.sips, added: s.added, ml: s.ml) },
                     from: from, to: to, now: now, next: c.isOn && c.isReachable && !c.lampOn && !c.isDue ? model.nextSip(c).map { cal.dateInterval(of: .minute, for: $0)?.start ?? $0 } : nil)
    }

    private func state(_ p: PacePlan) -> String? {
        switch p.state { case .notStarted, .dayOver, .outOfReach: nil; case .done: "Goal reached"; case .ahead: "Ahead"; case .onPace: "On plan"; case .behind: "A bit behind" }
    }
    private func sentence(_ p: PacePlan) -> String {
        switch p.state {
        case .notStarted: "Your first sip starts the day"
        case .done: "More is a bonus"
        case .dayOver: "It starts fresh tomorrow"
        case .outOfReach: "Too late for \(p.goal) today"
        case .ahead, .onPace, .behind: p.finishTime.map { "Goal around \(Times.clock($0))" } ?? "\(p.sipsLeft) to go"
        }
    }

    private var drink: some View { Button("Add a drink") { Touch.settle(); model.sheet = .drinks }.buttonStyle(GlassButton(wide: true)).padding(.top, Measure.gap).arrive(3) }

    @ViewBuilder private func actions(_ c: Coaster) -> some View {
        if c.reach == .notAllowed {
            Button("Open Settings") { openSettings() }.buttonStyle(SolidButton()).arrive(2); drink
        } else if case .trouble = c.reach {
            Button("Try again") { model.tryAgain(c) }.buttonStyle(SolidButton()).arrive(2); drink
        } else {
            if size.isAccessibilitySize, c.isRinging || c.isDue {
                Button(c.isRinging ? "Stop the ringing" : "Skip this one") { model.press(c) }.buttonStyle(SolidButton()).padding(.bottom, Measure.gap)
            }
            HStack(spacing: 10) {
                Button { Touch.settle(); model.sheet = .drinks } label: { word("Drink", "plus") }.buttonStyle(PaneButton()).accessibilityLabel("Add a drink").arrive(travel < 0 ? 5 : 2)
                Group {
                    Button { if !c.lampOn { model.toggleLamp(c) } } label: { word("Lamp", "lightbulb") }.buttonStyle(PaneButton(chosen: c.lampOn)).accessibilityAddTraits(c.lampOn ? .isSelected : []).accessibilityHint("Only light, no drink reminders, until you exit").arrive(travel < 0 ? 4 : 3)
                    Button { model.openAlarms() } label: { word("Alarm", "alarm") }.buttonStyle(PaneButton()).arrive(travel < 0 ? 3 : 4)
                    Button { model.toggleSilent(c) } label: { word("Silent", c.isSilent ? "bell.slash.fill" : "bell.slash") }.buttonStyle(PaneButton(chosen: c.isSilent)).accessibilityAddTraits(c.isSilent ? .isSelected : []).accessibilityHint("No chirps, only a soft vibration").arrive(travel < 0 ? 2 : 5)
                }
                .disabled(!c.canChange).opacity(c.canChange ? 1 : 0.45)
            }
        }
    }
    @ViewBuilder private func word(_ t: String, _ picture: String) -> some View {
        if size.isAccessibilitySize { Image(systemName: picture).font(.system(size: 26, weight: .medium)).accessibilityLabel(t) }
        else { VStack(spacing: 5) { Image(systemName: picture).font(.system(size: picture == "lightbulb" ? 17 : 19, weight: .medium)).contentTransition(.symbolEffect(.replace)).symbolEffect(.bounce, value: calm ? "" : picture).frame(height: 24); Text(t).font(.system(.footnote, weight: .medium)) } }
    }
}

private struct MoreButton: ButtonStyle {
    @Environment(\.ink) private var ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(.footnote, weight: .semibold)).foregroundStyle(ink.page).padding(.horizontal, 13).frame(height: 32).background(ink.full, in: .capsule(style: .circular)).give(c.isPressed, by: 4)
            .padding(6).contentShape(.rect)
    }
}

struct CoasterHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    let coaster: Coaster
    var isLamp = false
    private static let round = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.2)), removal: .opacity.animation(.easeOut(duration: 0.15)))

    var body: some View {
        let c = coaster
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Button { Touch.settle(); model.showAll(true) } label: {
                    HStack(alignment: .center, spacing: 9) {
                        Text(c.name).font(.display).foregroundStyle(ink.full).lineLimit(1).minimumScaleFactor(0.6)
                        Image(systemName: "chevron.down").font(.system(.footnote, weight: .semibold)).foregroundStyle(ink.faint)
                    }
                }
                .buttonStyle(WordButton()).accessibilityHint("Shows all your coasters")
                Text(c.situation(now: model.now)).font(.label).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity).animation(.settle, value: c.reach).animation(.settle, value: c.lampOn)
            }
            Spacer()
            VStack(spacing: Measure.gap) {
                if !isLamp { Button { Touch.settle(); model.sheet = .settings(c.id) } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(RoundButton()).accessibilityLabel("Settings for \(c.name)").transition(Self.round) }
                PowerButton(coaster: c)
                if isLamp, c.liveTimer != nil {
                    Button { model.go(.timer) } label: { Image(systemName: "timer") }.buttonStyle(RoundButton()).accessibilityLabel("Timer").transition(Self.round)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.top, 14)
    }
}

struct PowerButton: View {
    @Environment(AppModel.self) private var model
    let coaster: Coaster
    var body: some View {
        let c = coaster
        Button { model.togglePower(c) } label: { Image(systemName: "power") }
            .buttonStyle(RoundButton(chosen: !c.isOn)).disabled(!c.canChange)
            .accessibilityLabel(c.isOn ? "Switch off" : "Switch on")
    }
}

struct Shade: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let on = model.place == .pages && model.page == .home && model.isNight && !model.isLampMode, c = model.selected
        let bright = c.map { $0.isReachable && $0.isOn && ($0.isDue || $0.accent.saturation < 120) } ?? false, top = size.isAccessibilitySize ? 0.34 : 0.54
        LinearGradient(stops: [.init(color: .clear, location: top), .init(color: .black.opacity(0.62), location: top + 0.09), .init(color: .black.opacity(0.62), location: 1)], startPoint: .top, endPoint: .bottom)
            .opacity(on ? bright ? 1 : 0.4 : 0).animation(.settle, value: bright).animation(.settle, value: on).ignoresSafeArea().allowsHitTesting(false)
    }
}

func openSettings() { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
