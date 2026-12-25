import CoasterKit
import SwiftUI

struct TimerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var showsEnd = false
    @State private var changed = Date.distantPast
    @ScaledMetric(relativeTo: .body) private var half: CGFloat = 6

    var body: some View {
        if let c = model.selected {
            let _ = model.now, dial = model.dial, running = c.liveTimer != nil, hint = hint(dial, c, running), half = half
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 22) {
                    ForEach(Dial.Kind.allCases, id: \.self) { k in
                        Button { model.setDial(k) } label: { Text(k.rawValue).font(.display).foregroundStyle(k == dial.kind ? ink.full : ink.soft).lineLimit(1).minimumScaleFactor(0.7) }
                            .buttonStyle(WordButton()).accessibilityAddTraits(k == dial.kind ? .isSelected : [])
                    }
                }
                .padding(.top, 14).padding(.horizontal, Measure.edge).arrive(0)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(hint).font(.small).foregroundStyle(ink.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity).animation(.quick, value: hint)
                    Spacer(minLength: 0)
                    WhichCoaster().frame(height: 22).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + half }
                }
                .frame(minHeight: 22).padding(.top, 4).padding(.horizontal, Measure.edge).dynamicTypeSize(...DynamicTypeSize.accessibility1).arrive(1)
                Spacer(minLength: 0)
                ZStack(alignment: .bottom) {
                    if dial.kind == .alarm { AlarmControls(coaster: c).transition(.turn) } else { timerControls(c).transition(.turn) }
                }
                .counts(from: 2).steps(dial.kind == .alarm ? 1 : 0, as: \.travel)
                .padding(.bottom, 14).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .animation(.settle, value: running).animation(.settle, value: dial.kind).animation(.settle, value: c.isReachable)
            .accessibilityHidden(showsEnd).overlay { if showsEnd { Beside { showsEnd = false } } }
            .sheet(isPresented: $showsEnd) { TimerEndSheet().modifier(SheetInk()).presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium)) }
            .id(c.id).transition(.turn)
        }
    }

    private func hint(_ d: Dial, _ c: Coaster, _ running: Bool) -> String {
        if let t = model.timerTrouble { return t }
        if d.kind == .alarm, c.session.alarms == nil { return "Your alarms appear when \(c.name) is within reach" }
        if d.kind == .alarm, case .failed(let why) = c.session.alarmsSave, why != Coaster.overtaken { return "\(c.name) is offline. It gets this when it\u{2019}s back" }
        if d.kind == .timer, !c.isReachable { return running ? "\(c.name) is out of reach. It keeps counting" : "\(c.name) is out of reach" }
        if d.kind == .alarm, !c.isOn { return "Switched off, so alarms don\u{2019}t ring" }
        if d.kind == .alarm { return c.session.alarms?.isEmpty ?? true ? "Turn the silver ring to choose a time" : "Turn the silver ring to change the time" }
        guard running, let t = c.liveTimer else { return "Turn the silver ring to set the minutes" }
        switch t.phase {
        case .ringing: return t.flags.contains(.liftToStop) ? "Lift your bottle to stop it" : "Press the coaster to stop it"
        case .paused: return "Paused at \(Times.countdown(t.remaining))"
        default: return c.lampOn ? "Counting down. The lamp stays on" : t.flags.contains(.holdReminders) ? "No drink reminders until it ends" : "Counting down on your coaster"
        }
    }

    private func timerControls(_ c: Coaster) -> some View {
        let t = c.liveTimer ?? .idle, running = c.liveTimer != nil, word = !running ? "Start" : t.phase == .ringing ? "Done" : "Stop"
        return VStack(spacing: Measure.gap) {
            ZStack(alignment: .bottom) {
                if running { more(t).disabled(!c.isReachable).opacity(c.isReachable ? 1 : 0.45).arrive(2).transition(.turn) } else { minutes.arrive(2).transition(.turn) }
            }
            HStack(spacing: Measure.gap) {
                Button {
                    guard Date.now.timeIntervalSince(changed) > 0.5 else { return }
                    if running { model.timer(.stop) } else { model.startTimer() }
                } label: { Text(word).contentTransition(.opacity).animation(.easeInOut(duration: 0.2), value: word) }
                    .buttonStyle(SolidButton()).disabled(!c.isReachable).opacity(running && !c.isReachable ? 0.45 : 1)
                if !running {
                    Button { Touch.tick(); showsEnd = true } label: { Image(systemName: "ellipsis").fontWeight(.semibold) }
                        .buttonStyle(RoundButton(size: 60)).accessibilityLabel("When the timer ends").transition(calm ? .opacity : Self.beside)
                }
            }
            .animation(calm ? nil : .spring(duration: 0.42, bounce: 0.15), value: running).arrive(3)
        }
        .padding(.horizontal, Measure.edge)
        .onChange(of: running) { changed = .now }
    }
    private static let beside: AnyTransition = {
        let small = AnyTransition.scale(scale: 0.8).combined(with: .opacity)
        return .asymmetric(insertion: small.animation(.easeOut(duration: 0.2).delay(0.12)), removal: small.animation(.easeOut(duration: 0.15)))
    }()

    private var minutes: some View {
        HStack(spacing: 0) {
            ForEach(Dial.presets, id: \.self) { m in
                Button { Touch.tick(); model.setMinutes(m) } label: {
                    Text("\(m)").font(.figure).fontWeight(m == model.dial.minutes ? .medium : .light).foregroundStyle(m == model.dial.minutes ? ink.full : ink.soft).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
                }
                .buttonStyle(WordButton()).accessibilityLabel(Times.count(m, "minute")).accessibilityAddTraits(m == model.dial.minutes ? .isSelected : [])
            }
        }
        .background { Thumb(index: Dial.presets.firstIndex(of: model.dial.minutes), count: Dial.presets.count) }
        .padding(.horizontal, 6).padding(.vertical, 8).glassCard(30, round: true)
    }
    private func more(_ t: CoasterTimer) -> some View {
        HStack(spacing: Measure.gap) {
            Button("5 more minutes") { model.timer(.add(seconds: 300)) }.buttonStyle(GlassButton(wide: true))
            if t.phase != .ringing { Button(t.phase == .paused ? "Resume" : "Pause") { model.timer(t.phase == .paused ? .resume : .pause) }.buttonStyle(GlassButton(chosen: t.phase == .paused, wide: true)) }
        }
    }
}

private struct Thumb: View {
    let index: Int?, count: Int
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var last: Int?
    @State private var place = 0

    var body: some View {
        GeometryReader { g in
            let cell = g.size.width / CGFloat(max(count, 1)), slides = last != nil && index != nil && !calm
            Capsule(style: .circular).fill(ink.full.opacity(ink.night ? 0.16 : 0.09)).frame(width: cell - 4, height: g.size.height).position(x: cell * (CGFloat(index ?? place) + 0.5), y: g.size.height / 2)
                .animation(slides ? .spring(duration: 0.44, bounce: 0.24) : nil, value: index).opacity(index == nil ? 0 : 1).animation(.quick, value: index == nil)
        }
        .onChange(of: index, initial: true) { last = index; if let index { place = index } }
    }
}

private struct AlarmControls: View {
    let coaster: Coaster
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @State private var changed = Date.now
    private var isDoubleTap: Bool { Date.now.timeIntervalSince(changed) < 0.35 }

    var body: some View {
        let list = (coaster.session.alarms ?? []).sorted { $0.minute < $1.minute }, now = list.first { $0.id == model.dial.alarmID }
        VStack(alignment: .leading, spacing: Measure.gap) {
            if !list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Measure.gap) {
                        ForEach(list) { a in
                            Button(Times.clock(minute: Int(a.minute))) { model.chooseAlarm(a) }
                                .buttonStyle(GlassButton(chosen: a.id == model.dial.alarmID)).opacity(a.isOn ? 1 : 0.55)
                                .accessibilityValue(a.isOn ? "On" : "Off")
                        }
                        if list.count < CoasterAlarm.listLimit {
                            Button { model.newAlarm() } label: { Image(systemName: "plus") }.buttonStyle(GlassButton(chosen: now == nil)).accessibilityLabel("New alarm")
                        }
                    }
                    .padding(.horizontal, Measure.edge)
                }
                .scrollClipDisabled().arrive(2)
            }
            DayPicker(days: Binding(get: { model.alarmDays }, set: { model.setAlarmDays($0) })).padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 14).glassCard().padding(.horizontal, Measure.edge).arrive(list.isEmpty ? 2 : 3)
            HStack(spacing: Measure.gap) {
                if let now {
                    Button(now.isOn ? "Switch this alarm off" : "Switch this alarm on") { if !isDoubleTap { model.switchAlarm(now) } }.buttonStyle(GlassButton(chosen: !now.isOn, wide: true, tall: true))
                    Button { Touch.tick(); model.sheet = .alarm(coaster.id, now.id) } label: { Image(systemName: "ellipsis").fontWeight(.semibold) }
                        .buttonStyle(RoundButton(size: 60)).accessibilityLabel("Light, sound and removing")
                } else {
                    Button("Set alarm") { if !isDoubleTap { model.addAlarm() } }.buttonStyle(SolidButton()).disabled(coaster.session.alarms == nil)
                }
            }
            .padding(.horizontal, Measure.edge).arrive(list.isEmpty ? 3 : 4)
        }
        .animation(.settle, value: list).animation(.settle, value: model.dial.alarmID)
        .onChange(of: now == nil) { changed = .now }
    }
}

struct DayPicker: View {
    @Binding var days: Weekdays
    @Environment(\.ink) private var ink
    @State private var width: CGFloat = 0
    var body: some View {
        let words = Self.words(days)
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols, names = Calendar.current.weekdaySymbols, first = Calendar.current.firstWeekday
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let w = (first - 1 + i) % 7 + 1, day = Weekdays(calendarWeekday: w), on = days.contains(day)
                    Button { Touch.tick(); withAnimation(.quick) { if on { days.remove(day) } else { days.insert(day) } } } label: {
                        Text(symbols[w - 1]).font(.system(.body, weight: on ? .semibold : .regular)).foregroundStyle(on ? ink.page : ink.soft)
                    }
                    .buttonStyle(DayMark(on: on)).accessibilityLabel(names[w - 1]).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            Text(words).font(.small).foregroundStyle(ink.soft).contentTransition(.opacity).animation(.quick, value: words).padding(.leading, max(0, (width / 7 - DayMark.size) / 2))
        }
    }
    static func words(_ d: Weekdays) -> String {
        if d.isEmpty { return "Rings once" }
        if d == .everyDay { return "Every day" }
        if d == .workdays { return "Monday to Friday" }
        if d == .weekend { return "Weekends" }
        let names = Calendar.current.shortWeekdaySymbols
        return "Every " + (0..<7).filter { d.contains(day: $0) }.map { names[($0 + 1) % 7] }.formatted(.list(type: .and))
    }
}

private struct DayMark: ButtonStyle {
    static let size: CGFloat = 40
    let on: Bool
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    func makeBody(configuration c: Configuration) -> some View {
        c.label.frame(width: Self.size, height: Self.size)
            .background {
                Circle().fill(ink.full.opacity(0.08)).opacity(c.isPressed && !on ? 1 : 0).animation(.easeOut(duration: c.isPressed ? 0.12 : 0.25), value: c.isPressed)
                Circle().fill(ink.full).scaleEffect(on || calm ? 1 : 0.6).opacity(on ? 1 : 0).animation(on && !calm ? .spring(duration: 0.34, bounce: 0.28) : .easeOut(duration: 0.16), value: on)
            }
            .give(c.isPressed, by: 4).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
    }
}

private struct TimerEndSheet: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var dial = model.dial
        SheetPage(title: "When the timer ends") {
            SwitchRow("Chirp", note: model.selected?.chirpNote, isOn: $dial.flags.has(.buzz))
            SwitchRow("Vibrate", note: model.selected?.vibrationNote, isOn: $dial.flags.has(.vibrate))
            SwitchRow("Stop it by lifting the bottle", isOn: $dial.flags.has(.liftToStop))
            SwitchRow("No drink reminders while it runs", isOn: $dial.flags.has(.holdReminders))
            PermissionRow(title: "Ring on this iPhone too", note: model.selected?.isSilent == true ? "Not while \(model.selected?.name ?? "your coaster") is in silent mode." : "Even when your iPhone is set to silent.", blocked: "iOS is not letting Ryvia set alarms. Allow Alarms for Ryvia in Settings.",
                          wanted: Binding(get: { model.preferences.timerRingsPhone }, set: { model.preferences.timerRingsPhone = $0 }), allowed: { model.phone.alarm.allowed }, ask: { await model.phone.alarm.ask() })
            VStack(alignment: .leading, spacing: 12) {
                SwitchRow("Its own colour", note: "Otherwise it uses the colour your coaster has at that time.", isOn: $dial.ownColour)
                if dial.ownColour { HueStrip(hue: $dial.timerHue).transition(.opacity) }
            }
        }
    }
}
extension Binding where Value: OptionSet & Sendable, Value.Element: Sendable {
    func has(_ e: Value.Element) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue.contains(e) }, set: { if $0 { wrappedValue.insert(e) } else { wrappedValue.remove(e) } })
    }
}
