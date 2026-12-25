import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct CoasterWidgets: WidgetBundle {
    var body: some Widget { NextSipWidget(); TimerLiveActivity() }
}

nonisolated func ink(_ hue: UInt8, _ saturation: UInt8 = 230) -> Color {
    let h = Double(hue) / 256 * 6, s = Double(saturation) / 255
    func part(_ k: Double) -> Double { let x = abs((h + k).truncatingRemainder(dividingBy: 6) - 3) - 1; return pow(pow(1 - s * (1 - min(max(x, 0), 1)), 2.6), 1 / 2.2) }
    return Color(.sRGB, red: part(0), green: part(4), blue: part(2))
}


struct WhichCoasterIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Coaster"
    static let description = IntentDescription("Choose which coaster to show.")
    @Parameter(title: "Coaster") var coaster: CoasterEntity?
}
nonisolated struct SipEntry: TimelineEntry { let date: Date; let coaster: CoasterSnapshot?; var named = false }
nonisolated struct SipTimeline: AppIntentTimelineProvider {
    private var sample: CoasterSnapshot {
        var s = CoasterSnapshot(id: UUID(), name: "Office"); let now = Date()
        s.sips = 9; s.goal = 16; s.next = .sip; s.nextFrom = now.addingTimeInterval(-2100); s.nextAt = now.addingTimeInterval(1460)
        s.dayFrom = now.addingTimeInterval(-7 * 3600); s.dayTo = now.addingTimeInterval(8 * 3600); s.marks = (0..<9).map { now.addingTimeInterval(Double(-2100 - $0 * 2700)) }
        return s
    }
    func placeholder(in c: Context) -> SipEntry { SipEntry(date: Date(), coaster: sample) }
    func snapshot(for i: WhichCoasterIntent, in c: Context) async -> SipEntry { SipEntry(date: Date(), coaster: pick(i) ?? (c.isPreview ? sample : nil), named: SharedStore.coasters.count > 1) }
    func timeline(for i: WhichCoasterIntent, in c: Context) async -> Timeline<SipEntry> {
        let now = Date(), s = pick(i), named = SharedStore.coasters.count > 1; var list = [SipEntry(date: now, coaster: s, named: named)]
        if let s, let at = s.nextAt { for d in [at, at.addingTimeInterval(s.next == .sip ? 1800 : 180)] where d > now { list.append(SipEntry(date: d, coaster: s, named: named)) } }
        if var tomorrow = s, let day = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) {
            tomorrow.sips = 0; tomorrow.marks = []; tomorrow.dayFrom = nil; tomorrow.dayTo = nil; tomorrow.isDue = false
            list = list.map { $0.date >= day ? SipEntry(date: $0.date, coaster: tomorrow, named: named) : $0 }
            list.append(SipEntry(date: day, coaster: tomorrow, named: named))
        }
        return Timeline(entries: list.sorted { $0.date < $1.date }, policy: .after(now.addingTimeInterval(3600)))
    }
    private func pick(_ i: WhichCoasterIntent) -> CoasterSnapshot? {
        let all = SharedStore.coasters
        if let id = i.coaster?.id, let mine = all.first(where: { $0.id == id }) { return mine }
        return all.first { $0.isOn && $0.isReachable } ?? all.first
    }
}
struct NextSipWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "next-sip", intent: WhichCoasterIntent.self, provider: SipTimeline()) { NextSipView(entry: $0) }
            .configurationDisplayName("Ryvia").description("Your coaster in its light, counting down to what comes next.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline]).contentMarginsDisabled()
    }
}
private struct NextSipView: View {
    let entry: SipEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode
    private var c: CoasterSnapshot? { entry.coaster }
    private var span: ClosedRange<Date>? { guard let c, c.isOn, let a = c.nextFrom, let b = c.nextAt, b > entry.date, a < b else { return nil }; return a...b }
    private var tone: Color { ink(c?.hue ?? 148, c?.saturation ?? 230) }
    private enum Say { case nothingYet, off, counting(CoasterSnapshot.Next), due(CoasterSnapshot.Next), away, quiet }
    private var say: Say {
        guard let c else { return .nothingYet }
        if !c.isOn { return .off }
        if span != nil { return .counting(c.next ?? .sip) }
        if let next = c.next, let at = c.nextAt, at <= entry.date, entry.date.timeIntervalSince(at) < (next == .sip ? 1800 : 180) { return .due(next) }
        if c.isDue, entry.date.timeIntervalSince(c.updated) < 1800 { return .due(.sip) }
        return c.isReachable ? .quiet : .away
    }
    private var headline: String {
        switch say {
        case .nothingYet: "Ryvia"
        case .off: "Off"
        case .due(.sip): "Drink"
        case .due(.alarm): "Alarm"
        case .due(.timer): "Time\u{2019}s up"
        default: c.map { "\($0.sips)" } ?? ""
        }
    }
    private var words: String {
        switch say {
        case .nothingYet: "Open Ryvia to begin"
        case .off: "Switched off"
        case .counting(.sip): "until your next sip"
        case .counting(.alarm): "until your alarm"
        case .counting(.timer): "left on your timer"
        case .due(.sip): "Time for a sip"
        case .due(.alarm): "Your alarm"
        case .due(.timer): "Time\u{2019}s up"
        case .away: "Out of reach"
        case .quiet: "Nothing is due"
        }
    }
    private var showsCount: Bool { switch say { case .away, .quiet: true; default: false } }
    private func countdown(_ span: ClosedRange<Date>) -> Text { Text(timerInterval: Date.now...max(span.upperBound, Date.now.addingTimeInterval(0.1)), countsDown: true) }
    var body: some View { sized.widgetURL(c.flatMap { URL(string: "coaster://open/\($0.id)") }) }
    @ViewBuilder private var sized: some View {
        switch family {
        case .accessoryInline: if let span { Text("\(c?.next == .alarm ? "Alarm in" : c?.next == .timer ? "Timer" : "Next sip in") \(countdown(span))") } else { Text(words) }
        case .accessoryCircular:
            Group {
                if let span { ProgressView(timerInterval: span, countsDown: true) { EmptyView() } currentValueLabel: { countdown(span).font(.system(size: 13, weight: .medium).width(.condensed)).multilineTextAlignment(.center) }.progressViewStyle(.circular) }
                else { ZStack { AccessoryWidgetBackground(); Image(systemName: c?.isOn == false ? "power" : "waterbottle").font(.title3) } }
            }
            .containerBackground(.clear, for: .widget).accessibilityElement(children: .combine).accessibilityLabel(words)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                if let span { countdown(span).font(.system(.title2, weight: .regular).width(.expanded)); Text(words).font(.caption) } else { Text(words).font(.headline) }
                if let c { Text((entry.named ? "\(c.name), " : "") + "\(c.sips) of \(c.goal) sips").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).containerBackground(.clear, for: .widget)
        case .systemMedium: medium
        default: small
        }
    }
    private func picture(_ kind: String) -> String {
        guard c?.isOn ?? true else { return "\(kind)-off" }
        guard let c else { return "\(kind)-9" }
        return c.saturation < 130 ? "\(kind)-warm" : "\(kind)-\(Int((Double(c.hue) / 16).rounded()) % 16)"
    }
    private var small: some View {
        GeometryReader { g in
            let disc = g.size.width * 0.60
            face(disc).position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .containerBackground(for: .widget) { Image(picture("coaster")).resizable().scaledToFill() }
        .accessibilityElement(children: .combine)
    }
    private func face(_ disc: CGFloat) -> some View {
        ZStack {
            if let span { ProgressView(timerInterval: span, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }.progressViewStyle(.circular).tint(tone).widgetAccentable().frame(width: disc * 0.93, height: disc * 0.93).mask(Circle().strokeBorder(lineWidth: 2.5)).accessibilityHidden(true) }
            VStack(spacing: 2) {
                if entry.named, family == .systemSmall, let c { Text(c.name).font(.system(size: 11)).opacity(0.72).lineLimit(1) }
                if let span { countdown(span).font(.system(size: disc * 0.215, weight: .light).width(.expanded)).minimumScaleFactor(0.6).lineLimit(1).multilineTextAlignment(.center) }
                else { Text(headline).font(.system(size: disc * 0.2, weight: .light).width(.expanded)).minimumScaleFactor(0.6).lineLimit(1) }
                if let c, family == .systemSmall { Text(showsCount ? "of \(c.goal) sips" : "\(c.sips) of \(c.goal)").font(.system(size: 12)).opacity(0.72).accessibilityLabel(showsCount ? "of \(c.goal) sips today" : "\(words), \(c.sips) of \(c.goal) sips today") }
            }
            .foregroundStyle(.white).frame(width: disc * 0.74)
        }
        .frame(width: disc, height: disc)
    }
    private var medium: some View {
        GeometryReader { g in
            let h = g.size.height
            face(h * 0.60).position(x: g.size.width * 0.235, y: h / 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(c?.name ?? "Coaster").font(.system(size: 19, weight: .light).width(.expanded)).lineLimit(1)
                Text(words).font(.system(size: 13)).opacity(0.75).lineLimit(1).padding(.top, 2)
                Spacer(minLength: 6)
                if let c {
                    Text("\(Text("\(c.sips)").font(.system(size: 26, weight: .light).width(.expanded))) of \(c.goal) sips").font(.system(size: 13))
                    if let a = c.dayFrom, let b = c.dayTo, b > a { DayMarks(marks: c.marks, from: a, to: b, now: entry.date).frame(height: 20).padding(.top, 5) }
                }
            }
            .foregroundStyle(mode != .fullColor || scheme == .dark ? .white : .black)
            .padding(.vertical, 19).padding(.trailing, 20)
            .frame(width: g.size.width * 0.5, height: h, alignment: .leading).offset(x: g.size.width * 0.5)
        }
        .containerBackground(for: .widget) { Image(picture("wide")).resizable().scaledToFill() }
        .accessibilityElement(children: .combine)
    }
}
private struct DayMarks: View {
    let marks: [Date], from: Date, to: Date, now: Date
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { c, size in
            let ink: Color = scheme == .dark ? .white : .black, mid = size.height / 2
            func x(_ d: Date) -> CGFloat { CGFloat(min(max(d.timeIntervalSince(from) / to.timeIntervalSince(from), 0), 1)) * (size.width - 2) + 1 }
            func line(_ a: CGPoint, _ b: CGPoint, _ o: Double, _ w: CGFloat) { var p = Path(); p.move(to: a); p.addLine(to: b); c.stroke(p, with: .color(ink.opacity(o)), style: .init(lineWidth: w, lineCap: .round)) }
            line(CGPoint(x: 0, y: mid), CGPoint(x: size.width, y: mid), 0.28, 1)
            for m in marks { line(CGPoint(x: x(m), y: mid - 6), CGPoint(x: x(m), y: mid + 6), 0.95, 2) }
        }
        .accessibilityHidden(true)
    }
}


struct TimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivity.self) { c in
            let tone = ink(c.attributes.hue, c.attributes.saturation), state = c.state.now(c.isStale)
            HStack(spacing: 18) {
                Dial(state: state, tone: tone).frame(width: 66, height: 66)
                VStack(alignment: .leading, spacing: 3) {
                    Remaining(state: state).font(.system(size: 34, weight: .light).width(.expanded)).monospacedDigit()
                    Text(line(state, c.attributes.name)).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                Button(intent: StopTimerIntent(c.attributes.coaster)) { Image(systemName: state.ringing ? "checkmark" : "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44) }.buttonStyle(.plain).background(.white.opacity(0.16), in: .circle).accessibilityLabel(state.ringing ? "Done" : "Stop")
            }
            .widgetURL(URL(string: "coaster://timer/\(c.attributes.coaster)")).foregroundStyle(.white).padding(18).activityBackgroundTint(.black.opacity(0.82)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { c in
            let tone = ink(c.attributes.hue, c.attributes.saturation), state = c.state.now(c.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Dial(state: state, tone: tone).frame(width: 52, height: 52).padding(.leading, 6) }
                DynamicIslandExpandedRegion(.center) { VStack(alignment: .leading, spacing: 1) { Remaining(state: state).font(.system(size: 30, weight: .light).width(.expanded)).monospacedDigit(); Text(line(state, c.attributes.name)).font(.footnote).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        Button(intent: AddFiveIntent(c.attributes.coaster)) { Text("5 more").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.plain).background(.white.opacity(0.16), in: .capsule)
                        if !state.ringing { Button(intent: PauseTimerIntent(c.attributes.coaster, paused: state.pausedAt != nil)) { Text(state.pausedAt == nil ? "Pause" : "Resume").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.plain).background(.white.opacity(0.16), in: .capsule) }
                        Button(intent: StopTimerIntent(c.attributes.coaster)) { Text(state.ringing ? "Done" : "Stop").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.plain).background(.white.opacity(0.16), in: .capsule)
                    }
                    .font(.system(size: 15, weight: .medium)).padding(.top, 6)
                }
            } compactLeading: { Dial(state: state, tone: tone).frame(width: 22, height: 22) }
            compactTrailing: { Remaining(state: state).font(.system(size: 14, weight: .medium)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1).frame(maxWidth: state.ends.timeIntervalSinceNow > 3600 ? 62 : 46).foregroundStyle(tone) }
            minimal: { Dial(state: state, tone: tone).frame(width: 22, height: 22) }
                .widgetURL(URL(string: "coaster://timer/\(c.attributes.coaster)"))
        }
    }
    private func line(_ s: TimerActivity.ContentState, _ name: String) -> String { s.ringing ? "Time\u{2019}s up on \(name)" : s.pausedAt != nil ? "Paused on \(name)" : "\(name), ends at \(s.ends.formatted(date: .omitted, time: .shortened))" }
}
private struct Remaining: View {
    let state: TimerActivity.ContentState
    var body: some View {
        if state.ringing { Text("0:00") }
        else if let p = state.pausedAt { Text(Duration.seconds(p.rounded(.up)).formatted(.time(pattern: p >= 3600 ? .hourMinuteSecond : .minuteSecond))) }
        else { Text(timerInterval: Date.now...max(state.ends, Date.now.addingTimeInterval(0.1)), countsDown: true).multilineTextAlignment(.leading) }
    }
}
private struct Dial: View {
    let state: TimerActivity.ContentState, tone: Color
    var body: some View {
        ZStack {
            Circle().strokeBorder(tone.opacity(0.22), lineWidth: 4)
            if state.ringing { Circle().strokeBorder(tone, lineWidth: 4) }
            else if let p = state.pausedAt { Circle().inset(by: 2).trim(from: 0, to: state.total > 0 ? p / state.total : 0).stroke(tone.opacity(0.6), style: .init(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90)) }
            else { ProgressView(timerInterval: state.ends.addingTimeInterval(-max(state.total, 1))...state.ends, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }.progressViewStyle(.circular).tint(tone) }
        }
    }
}
