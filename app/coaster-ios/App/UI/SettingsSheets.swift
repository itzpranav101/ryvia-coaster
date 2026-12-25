import CoasterKit
import SwiftUI

struct CoasterSettingsSheet: View {
    let coaster: Coaster
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @State private var name = ""
    @State private var forgetting = false
    @FocusState private var naming: Bool

    var body: some View {
        let c = coaster
        SheetPage(title: c.name, spacing: Self.near, head: 26) {
            HStack { RowTitle("Name"); TextField("Name", text: $name).multilineTextAlignment(.trailing).font(.system(.body, weight: .medium)).submitLabel(.done).focused($naming).onSubmit(rename).onChange(of: naming) { if !naming { rename() } } }
            AppearanceRow(note: "For the whole app, not only \(c.name).")
            rule
            if c.session.press != nil { Strengths(coaster: c); SilentRow(coaster: c); rule }
            if let s = c.session.draft { reminders(c, s) } else { Text("The reminder settings appear when \(c.name) is within reach.").font(.label).foregroundStyle(ink.soft) }
            rule
            if c.session.press != nil { PressRows(coaster: c); rule }
            presence(c)
            if c.session.lightPlan != nil {
                LinkRow(title: "How it alerts you", note: "Flash, colour, sound and vibration.") { model.sheet = .alerts }
                LinkRow(title: "Whole-day plans", note: "Ready-made lights from morning to night.") { model.sheet = .ideas }
            }
            LinkRow(title: "Wi\u{2011}Fi", note: wifiNote(c), value: wifiValue(c)) { model.sheet = nil; model.setup.begin(wifiFor: c); model.beginSetup() }
            if !c.record.isDemo { LinkRow(title: "Set up your bottle", note: "So it knows when your bottle is on it. Do this again for a new bottle.") { model.sheet = nil; model.setup.begin(teaching: c); model.beginSetup() } }
            VStack(alignment: .leading, spacing: 12) {
                RowTitle("Its colour in your history", note: "Only in the app. The light of the coaster is set on the Light page.")
                HueStrip(hue: Binding(get: { c.record.hue }, set: { c.record.hue = $0 }))
            }
            VStack(spacing: 12) {
                Button("Flash to find it") { Touch.settle(); c.ask(.findMe) }.buttonStyle(GlassButton(wide: true)).disabled(!c.isReachable)
                if let m = c.missed { Text(m).font(.small).foregroundStyle(ink.soft).transition(.opacity) }
                if c.record.isDemo { Button("Exit the demo") { model.leaveDemo() }.buttonStyle(GlassButton(wide: true)) }
                else { Button("Forget \(c.name)") { forgetting = true }.buttonStyle(GlassButton(wide: true)) }
            }
            if case .failed(let why) = c.session.saveState { Text(why).font(.small).foregroundStyle(ink.soft) }
        }
        .onAppear { name = c.name }
        .confirmationDialog("Forget \(c.name)?", isPresented: $forgetting, titleVisibility: .visible) { Button("Forget it and its history", role: .destructive) { model.forget(c) } } message: { Text("Its sips are removed from this iPhone. The coaster keeps working by itself.") }
    }
    static let near: CGFloat = 20
    private var rule: some View { Rule().padding(.vertical, 8) }
    private func rename() {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)); guard !n.isEmpty, n != coaster.name else { name = coaster.name; return }
        coaster.record.name = n; coaster.session.setIdentity(n)
    }

    @ViewBuilder private func reminders(_ c: Coaster, _ s: CoasterSettings) -> some View {
        StepRow(title: "Remind me after", note: model.preferences.smartPace ? "Smart pace moves it by itself." : nil, value: Binding(get: { Int(s.intervalMin) }, set: { v in c.session.edit { $0.intervalMin = UInt16(v) } }), steps: [10, 15, 20, 25, 30, 40, 45, 50, 60, 75, 90, 105, 120, 150, 180], words: { Times.span(minutes: $0) })
        SwitchRow("Quiet hours", note: s.quietHoursEnabled ? "No sound or vibration, only light." : nil, isOn: Binding(get: { s.quietHoursEnabled }, set: { on in c.session.edit { $0.quietStart = on ? 22 : 0; $0.quietEnd = on ? 7 : 0 } }))
        if s.quietHoursEnabled {
            StepRow(title: "Quiet from", value: Binding(get: { Int(s.quietStart) }, set: { v in c.session.edit { $0.quietStart = UInt8(v) } }), steps: Array(0...23), words: { Times.clock(minute: $0 * 60) })
            StepRow(title: "Until", value: Binding(get: { Int(s.quietEnd) }, set: { v in c.session.edit { $0.quietEnd = UInt8(v) } }), steps: Array(0...23), words: { Times.clock(minute: $0 * 60) })
        }
    }
    @ViewBuilder private func presence(_ c: Coaster) -> some View {
        if let p = c.session.presence {
            SwitchRow("Switch off when I leave", note: "Goes dark by itself when your iPhone is out of reach, and comes back with you. Alarms don\u{2019}t ring meanwhile.", isOn: Binding(get: { p.enabled }, set: { c.session.setPresence(CoasterPresence(enabled: $0, minutes: p.minutes)) }))
            if p.enabled { StepRow(title: "Wait before switching off", value: Binding(get: { Int(p.minutes) }, set: { c.session.setPresence(CoasterPresence(enabled: true, minutes: UInt8($0))) }), steps: [1, 2, 3, 5, 10, 15, 30, 60], words: { Times.span(minutes: $0) }) }
        }
    }
    private func wifiValue(_ c: Coaster) -> String? {
        guard let n = c.session.network else { return c.record.isDemo ? nil : c.remote != nil ? "On" : nil }
        if model.hasOldMailbox(c) { return "Not finished" }
        switch n.phase {
        case .online: return n.ssid
        case .wrongPassword: return "Wrong password"
        case .networkNotFound: return "Out of range"
        case .reachingRelay where !n.relaySaved: return "Not finished"
        case .relayRefused, .relayUnreachable: return n.relaySaved ? "No internet" : "Not finished"
        default: return n.wifiSaved ? "Not connected" : "Set up"
        }
    }
    private func wifiNote(_ c: Coaster) -> String {
        guard let n = c.session.network else { return "Control it from anywhere, even when you\u{2019}re not there." }
        if model.hasOldMailbox(c) { return "One more step to reach it from anywhere again." }
        if n.phase == .online { return "Reachable from anywhere." }
        if SetupModel.needsOnlyMailbox(n) { return "On \(n.ssid). One more step to reach it from anywhere." }
        return "Control it from anywhere, even when you\u{2019}re not there."
    }
}

private struct PressRows: View {
    let coaster: Coaster
    var body: some View {
        let c = coaster, l = c.lampLook
        VStack(alignment: .leading, spacing: 14) {
            RowTitle("When you press the coaster", note: c.pressAction == .lamp ? "It goes into lamp mode: only light, no drink reminders. Press again to exit. Your timers and alarms still ring." : "It switches off: no light, no reminders, no alarms. Press again to switch it on.")
            Choice(options: [CoasterPress.Action.lamp, .off], chosen: c.pressAction, title: { $0 == .lamp ? "Lamp mode" : "Switch off" }) { v in Touch.settle(); c.session.editPress { $0.action = v } }
                .accessibilityElement(children: .contain).accessibilityLabel("When you press the coaster")
            if c.pressAction == .lamp {
                ColourStrip(hue: l.hue, saturation: l.saturation) { h, s in c.changeLamp { $0.hue = h; $0.saturation = s } }.accessibilityLabel("Colour of the lamp").padding(.top, 4)
                Brightness(look: l) { v in c.changeLamp { $0.level = v } }
            }
        }
        .animation(.settle, value: c.pressAction)
    }
}
struct AppearanceRow: View {
    var note: String?
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RowTitle("Light or dark mode", note: note)
            Choice(options: [Preferences.Appearance.light, .dark, .automatic], chosen: model.preferences.appearance, title: Self.name, sign: Self.sign) { look in Touch.settle(); model.preferences.appearance = look }
        }
    }
    private static func name(_ a: Preferences.Appearance) -> String { switch a { case .light: "Light"; case .dark: "Dark"; case .automatic: "Automatic" } }
    private static func sign(_ a: Preferences.Appearance) -> String { switch a { case .light: "sun.max.fill"; case .dark: "moon.fill"; case .automatic: "circle.lefthalf.filled" } }
}
struct SilentRow: View {
    @Environment(AppModel.self) private var model
    let coaster: Coaster
    var body: some View {
        SwitchRow("Silent mode", note: "No sound at all. It only vibrates, at 50% or less.", isOn: Binding(get: { coaster.isSilent }, set: { if $0 != coaster.isSilent { model.toggleSilent(coaster) } }))
    }
}

struct AppSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    var body: some View {
        @Bindable var m = model
        SheetPage(title: "App settings", spacing: CoasterSettingsSheet.near, head: 26) {
            AppearanceRow()
            TimeRow(title: "My day starts", minute: $m.preferences.wakeMinute)
            TimeRow(title: "My day ends", minute: $m.preferences.sleepMinute)
            StepRow(title: "Goal for the day", note: model.coasters.count > 1 ? "Sips at all your coasters count." : nil, value: Binding(get: { model.goal }, set: { model.setGoal($0) }), steps: Array(1...40), words: { Times.count($0, "sip") })
            SwitchRow("Smart pace", note: "Shortens or stretches the wait between reminders, so the day ends at your goal.", isOn: $m.preferences.smartPace)
            PhoneRemindersRow()
            if model.phone.hasHealth, !model.preferences.demo {
                PermissionRow(title: "Add water to Health", note: "An estimate from your bottle\u{2019}s size and how often you refill it. A lift is counted, not the amount.", blocked: "Health is not letting Ryvia write. Allow Water for Ryvia in the Health app, under Sharing.", opensSettings: false,
                              wanted: $m.preferences.health, allowed: { model.phone.healthAllowed }, ask: { await model.phone.askForHealth() })
            }
            StepRow(title: "My bottle holds", note: "For a whole bottle you add by hand.", value: $m.preferences.bottleMl, steps: Array(stride(from: 250, through: 2000, by: 50)), words: { "\($0) ml" })
            if model.preferences.health, !model.preferences.demo {
                Button("I just refilled it") { Touch.done(); model.preferences.refills = Array((model.preferences.refills + [Now.date]).suffix(60)) }.buttonStyle(GlassButton(wide: true))
            }
            if let d = Install.ends { Text("This copy works until \(d.formatted(.dateTime.weekday(.wide).day().month(.wide))). To renew it, connect your iPhone to your Mac and press Run in Xcode.").font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true) }
            if !model.director.calm { Button("Play the opening film") { model.playOpening() }.buttonStyle(GlassButton(wide: true)) }
            if model.preferences.demo { Button("Exit the demo") { model.leaveDemo() }.buttonStyle(GlassButton(wide: true)) }
            Text(model.relay == nil ? "Everything stays on this iPhone and on your coasters." : "Everything stays on this iPhone and on your coasters. On its way over the internet it is sealed, so the mailbox can\u{2019}t read it.").font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct PhoneRemindersRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var m = model
        PermissionRow(title: "Remind me on this iPhone too", note: "A quiet notification when it\u{2019}s time for a sip and your coaster is near.", blocked: "iOS is blocking notifications for Ryvia.",
                      wanted: $m.preferences.phoneReminders, allowed: { await model.phone.mayNotify() }, ask: { await model.phone.askForNotifications() })
    }
}

struct AlarmSheet: View {
    let coaster: Coaster, id: UInt8
    @Environment(AppModel.self) private var model
    var body: some View {
        Held(coaster.session.alarms?.first { $0.id == id }) { a in
            let hue = a.usesPeriodColour ? coaster.accent.hue : a.hue, sat = a.usesPeriodColour ? coaster.accent.saturation : a.saturation
            SheetPage(title: "Alarm at \(Times.clock(minute: Int(a.minute)))") {
                TimeRow(title: "Rings at", minute: Binding(get: { Int(a.minute) }, set: { m in model.editAlarm(id, on: coaster) { $0.minute = UInt16(m); $0.isOn = true }; model.dial.alarmMinute = m }))
                PatternPicker(pattern: bind(a.pattern) { $0.pattern = $1 }, hue: hue, saturation: sat)
                SwitchRow("Use the colour that is on at that time", isOn: bind(a.usesPeriodColour) { $0.usesPeriodColour = $1 })
                if !a.usesPeriodColour { ColourStrip(hue: a.hue, saturation: a.saturation) { h, s in model.editAlarm(id, on: coaster) { $0.hue = h; $0.saturation = s } } }
                SwitchRow("Chirp", note: coaster.chirpNote, isOn: bind(a.buzz) { $0.buzz = $1 })
                SwitchRow("Vibrate", note: coaster.vibrationNote, isOn: bind(a.vibrate) { $0.vibrate = $1 })
                SwitchRow("Stop it by lifting the bottle", isOn: bind(a.liftToStop) { $0.liftToStop = $1 })
                Button("Remove this alarm") { model.removeAlarm(id) }.buttonStyle(GlassButton(wide: true))
            }
            .onChange(of: [Int(a.pattern.rawValue), Int(hue), Int(sat)], initial: true) { model.tryAlert(a.pattern, hue: hue, saturation: sat, on: coaster) }
            .onDisappear { model.tryAlert(nil, on: coaster) }
        }
    }
    private func bind<T>(_ v: T, _ set: @escaping (inout CoasterAlarm, T) -> Void) -> Binding<T> { Binding(get: { v }, set: { n in model.editAlarm(id, on: coaster) { set(&$0, n) } }) }
}
