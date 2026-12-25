import CoasterKit
import SwiftUI
import UIKit

struct HoursSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    #if DEBUG
    @State private var ownWay = ProcessInfo.processInfo.environment["COASTER_SHOW"]?.contains("own-light") == true
    #else
    @State private var ownWay = false
    #endif
    @State private var height = PresentationDetent.height(Self.low)
    static let roomy = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.height ?? 874 > 800
    static let low: CGFloat = roomy ? 584 : 470, tall: CGFloat = roomy ? 606 : 546
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .footnote) private var names: CGFloat = 38
    private var gallery: CGFloat { min(64 + names, 126) }

    var body: some View {
        if let c = model.selected { Held(model.desk.hours) { h in
            let ink = Ink(night: scheme == .dark)
            SheetPage(title: ownWay ? "Your own light" : h.isNew ? "Add a time" : "Change this time", back: ownWay ? { withAnimation(.settle) { ownWay = false } } : nil, spacing: 16, head: 12,
                      foot: AnyView(Button(h.isNew ? "Add" : "Done") { model.finishHours(on: c) }.buttonStyle(SolidButton()).disabled(h.isFull).padding(.horizontal, 28).padding(.vertical, 6))) {
                if ownWay { own(c, h.part).transition(.swap(1)) } else { simple(c, h, ink).transition(.swap(-1)) }
            }
            .presentationDetents([.height(Self.low), .height(Self.tall), .large], selection: $height)
            .onChange(of: h.end != nil && !ownWay, initial: true) { _, wheel in if height != .large { height = .height(wheel ? Self.tall : Self.low) } }
            .onDisappear { model.closeHours(on: c) }
        } }
    }


    @ViewBuilder private func simple(_ c: Coaster, _ h: HoursDraft, _ ink: Ink) -> some View {
        let p = h.part
        (size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Measure.gap)) : AnyLayout(HStackLayout(spacing: Measure.gap))) { tile("From", p.from, .from, h, ink); tile("Until", p.to, .to, h, ink) }
        if let loss = loss(h) { Text(loss).font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
        if let end = h.end {
            TimeWheel(minute: Binding(get: { end == .from ? p.from : p.to }, set: { m in model.changeHours(on: c) { if end == .from { $0.begin(at: m) } else { $0.end(at: m) } } }))
                .frame(height: 124).frame(maxWidth: .infinity).clipped().accessibilityLabel(end == .from ? "From" : "Until")
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.12))))
        }
        let titled = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        titled {
            Text(h.isFull ? "Your coaster can\u{2019}t keep more times than this. Remove one first." : p.isAllDay ? "Ideas for all day and night" : "Ideas for these \(p.length % 60 == 0 ? Times.count(p.length / 60, "hour") : Times.span(minutes: p.length))")
                .font(.label).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
            if !size.isAccessibilitySize { Spacer(minLength: 0) }
            if !h.isFull { LiveSign().fixedSize() }
        }
        let ideas = LookIdea.fitting(from: p.from, length: p.length), mine = h.mine.flatMap { m in ideas.contains { $0.look == m } ? nil : m }
        LookGallery(items: (mine.map { [.init(id: "", name: "Yours", note: LightWords.name($0), look: $0)] } ?? []) + ideas.map { .init(id: $0.name, name: $0.name, note: $0.note, look: $0.look) },
                    chosen: ideas.first { $0.look == p.look }?.name ?? (mine == p.look ? "" : nil), signed: true) { n in
            Touch.settle()
            if let i = ideas.first(where: { $0.name == n }) { model.changeHours(on: c, walk: true) { $0.look = i.look; if !h.ownReminders { $0.calls.reminds = i.reminders } } } else if let mine { model.changeHours(on: c, walk: true) { $0.look = mine } }
        }
        .frame(height: gallery).padding(.horizontal, -28)
        CallsRow(coaster: c, part: p) { edit in model.desk.hours?.ownReminders = true; model.changeHours(on: c) { edit(&$0.calls) } }
        LinkRow(title: "Your own light", value: p.look.effect.word) { Touch.tick(); withAnimation(.settle) { ownWay = true } }
        VStack(alignment: .leading, spacing: 10) {
            RowTitle("On these days")
            DayPicker(days: Binding(get: { p.days }, set: { d in if !d.isEmpty { model.changeHours(on: c) { $0.days = d } } })).padding(.horizontal, -5.5)
        }
        .padding(.top, 8)
        if !h.isNew { Button("Remove this time") { model.removeHours(on: c) }.buttonStyle(GlassButton(wide: true)).padding(.top, 10) }
    }
    private func loss(_ h: HoursDraft) -> String? {
        let l = WeekLight(h.base).losers(to: h.part, over: h.old)
        func names(_ p: [DayPart]) -> String { p.map { LookIdea.name(of: $0.look) ?? LightWords.name($0.look) }.formatted(.list(type: .and)) }
        if !l.gone.isEmpty { return "This replaces \(names(l.gone))." }
        return l.cut.isEmpty ? nil : "This shortens \(names(l.cut))."
    }
    private func tile(_ word: String, _ minute: Int, _ end: HoursDraft.End, _ h: HoursDraft, _ ink: Ink) -> some View {
        let on = h.end == end
        return Button { Touch.tick(); withAnimation(.settle) { model.desk.hours?.end = on ? nil : end } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(word).font(.small).foregroundStyle(on ? ink.page.opacity(0.7) : ink.soft)
                Text(Times.clock(minute: minute)).font(.system(.title2, weight: .regular).width(.expanded)).foregroundStyle(on ? ink.page : ink.full).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
            }
            .padding(.horizontal, 18).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background { InkFill(on: on, radius: Measure.tile) }.glassCard(Measure.tile, chosen: on)
        }
        .buttonStyle(CardButton()).accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityHint("Changes the time")
    }


    @ViewBuilder private func own(_ c: Coaster, _ p: DayPart) -> some View {
        let look = p.look
        LookGallery(items: LightEffect.choices.map { .init(id: $0, name: $0.word, note: $0.meaning, look: sample($0, look, c)) }, chosen: look.effect, signed: true) { e in
            Touch.tick(); model.changeHours(on: c, walk: true) { $0.look.turn(into: e, fallback: c.record.hue) }
        }
        .frame(height: gallery).padding(.horizontal, -28)
        VStack(spacing: 6) {
            if look.effect != .rainbow { ColourStrip(hue: look.hue, saturation: look.saturation) { h, s in model.changeHours(on: c) { $0.look.hue = h; $0.look.saturation = s } } }
            if look.effect.hasTwoColours { HueStrip(hue: Binding(get: { look.hue2 }, set: { v in model.changeHours(on: c) { $0.look.hue2 = v } })).accessibilityLabel("Second colour") }
            Brightness(look: look) { v in model.changeHours(on: c) { $0.look.level = v } }
        }
        if look.effect.moves {
            Choice(options: [LightSpeed.calm, .normal, .lively], chosen: look.speed, title: { $0 == .calm ? "Slow" : $0 == .normal ? "Medium" : "Fast" }) { s in Touch.tick(); model.changeHours(on: c) { $0.look.speed = s } }
                .accessibilityElement(children: .contain).accessibilityLabel("Speed")
        }
    }
    private func sample(_ e: LightEffect, _ look: LightLook, _ c: Coaster) -> LightLook {
        var l = look; l.turn(into: e, fallback: c.record.hue); l.level = max(l.level, 70); if e != look.effect, !e.isScene { l.speed = .normal }
        return l
    }
}

struct CallsRow: View {
    let coaster: Coaster, part: DayPart
    let change: ((inout Calls) -> Void) -> Void
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let c = part.calls, big = size.isAccessibilitySize
        VStack(alignment: .leading, spacing: 10) {
            RowTitle("When it\u{2019}s time to drink", note: CallWords.sentence(for: part, on: coaster)).contentTransition(.opacity).animation(.quick, value: c)
            (big ? AnyLayout(VStackLayout(spacing: Measure.gap)) : AnyLayout(HStackLayout(spacing: Measure.gap))) {
                one("Reminder", "bell.fill", c.reminds, "Drink reminders") { $0.reminds.toggle() }
                Group {
                    one("Chirp", "speaker.wave.2.fill", c.chirps, "Chirp for drink reminders") { $0.chirps.toggle() }
                    one("Vibrate", "dot.radiowaves.left.and.right", c.vibrates, "Vibrate for drink reminders") { $0.vibrates.toggle() }
                }
                .disabled(!c.reminds)
            }
        }
        }
    private func one(_ word: String, _ icon: String, _ on: Bool, _ spoken: String, _ flip: @escaping (inout Calls) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { _ in change(flip) })) {
            HStack(spacing: 5) { Struck(icon: icon, on: on).font(.system(size: 13, weight: .semibold)).frame(width: 18); Text(word).font(.system(.footnote, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7) }
                .foregroundStyle(on ? ink.full : ink.soft)
        }
        .toggleStyle(SmallToggle()).accessibilityLabel(spoken)
    }
}
struct Struck: View {
    let icon: String, on: Bool
    var body: some View {
        Image(systemName: icon)
            .overlay { Capsule().frame(width: 1.6, height: on ? 0 : 19).background { Capsule().frame(width: 4.6, height: on ? 0 : 19).blendMode(.destinationOut) }.rotationEffect(.degrees(-45)) }
            .compositingGroup().animation(.quick, value: on)
    }
}
struct CallsMark: View {
    let calls: Calls
    var body: some View {
        HStack(spacing: 9) {
            if !calls.reminds { Struck(icon: "bell.fill", on: false).accessibilityLabel("No drink reminders") }
            else {
                if !calls.chirps { Struck(icon: "speaker.wave.2.fill", on: false).accessibilityLabel("No chirp") }
                if !calls.vibrates { Struck(icon: "dot.radiowaves.left.and.right", on: false).accessibilityLabel("No vibration") }
            }
        }
    }
}
private struct SmallToggle: ToggleStyle {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        let inside = size.isAccessibilitySize ? AnyLayout(HStackLayout()) : AnyLayout(VStackLayout(spacing: 9))
        return Button { Touch.tick(); withAnimation(.quick) { c.isOn.toggle() } } label: {
            inside { c.label.opacity(enabled ? 1 : 0.45); if size.isAccessibilitySize { Spacer(minLength: 8) }; Toggle("", isOn: .constant(c.isOn)).toggleStyle(InkToggle(bare: true)).labelsHidden().scaleEffect(0.86).frame(height: 28).allowsHitTesting(false).accessibilityHidden(true) }
                .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, size.isAccessibilitySize ? 16 : 10).glassCard(Measure.tile)
        }
        .buttonStyle(CardButton()).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

nonisolated enum CallWords {
    struct Rest { var chirps = true, vibrates = true, silent = false, quiet = false }
    @MainActor static func sentence(for p: DayPart, on c: Coaster) -> String {
        var r = Rest(silent: c.isSilent)
        if let s = c.session.draft {
            r.chirps = s.escalate.contains(.buzz); r.vibrates = s.escalate.contains(.vibrate)
            r.quiet = s.quietHoursEnabled && stride(from: p.from, to: p.from + p.length, by: DayPart.shortest).allSatisfy { s.isQuiet(hour: $0 / 60 % 24) }
        }
        if let p = c.session.press { r.chirps = r.chirps && p.chirp > 0; r.vibrates = r.vibrates && p.vibration > 0 }
        return sentence(p.calls, r)
    }
    static func sentence(_ c: Calls, _ r: Rest = Rest()) -> String {
        guard c.reminds else { return "No reminder then. Alarms and timers still ring." }
        let chirps = c.chirps && r.chirps && !r.silent && !r.quiet, vibrates = c.vibrates && r.vibrates && !r.quiet
        let does = chirps && vibrates ? "It glows, chirps and vibrates" : chirps ? "It glows and chirps" : vibrates ? "It glows and vibrates" + (r.silent ? " softly" : "") : "It only glows"
        let why = !c.chirps && !c.vibrates || chirps == c.chirps && vibrates == c.vibrates ? nil : r.quiet ? "These are your quiet hours."
            : c.chirps && r.silent ? "Silent mode is on." : c.chirps && !chirps ? c.vibrates && !vibrates ? "Chirp and vibration are off in its settings." : "Chirp is off in its settings." : "Vibration is off in its settings."
        return does + "." + (why.map { " " + $0 } ?? "")
    }
}

struct TimeWheel: UIViewRepresentable {
    @Binding var minute: Int
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIDatePicker {
        let p = UIDatePicker(); p.datePickerMode = .time; p.preferredDatePickerStyle = .wheels; p.minuteInterval = 5
        p.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); p.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        p.addTarget(context.coordinator, action: #selector(Coordinator.turned), for: .valueChanged)
        return p
    }
    func updateUIView(_ p: UIDatePicker, context: Context) {
        context.coordinator.changed = { minute = $0 }
        if Times.minute(of: p.date) != minute / 5 * 5, let d = Calendar.current.date(bySettingHour: minute / 60 % 24, minute: minute % 60, second: 0, of: Now.date) { p.setDate(d, animated: context.coordinator.shown) }
        context.coordinator.shown = true
    }
    final class Coordinator: NSObject {
        var changed: (Int) -> Void = { _ in }, shown = false
        @objc func turned(_ p: UIDatePicker) { changed(Times.minute(of: p.date)) }
    }
}
