import CoasterKit
import CoasterSmart
import SwiftUI

struct DaysPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var open: Date?
    private static let shown = 14

    var body: some View {
        let all = (0..<Self.shown).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: model.now)) }, days = Array(all.prefix((all.lastIndex { model.history(on: $0).total > 0 } ?? -1) + 1)), axis = axis(days)
        let facts = facts
        GeometryReader { g in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: max(0, g.size.height * 0.37))
                    Text(headline).font(.system(.title2, weight: .light).width(.expanded)).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).arrive(1)
                    ForEach(Array(facts.enumerated()), id: \.offset) { Text($0.element).font(.label).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 8).arrive(2 + $0.offset) }
                    if days.isEmpty {
                        Text("Each time you lift the bottle and put it back, a line appears here.").font(.label).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 8).arrive(2 + facts.count)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            if model.coasters.count > 1 { legend.padding(.bottom, 14) }
                            hours(axis).padding(.leading, names).padding(.trailing, counts).padding(.bottom, 2)
                            ForEach(Array(days.enumerated()), id: \.element) { row($1, axis, order: $0, card: 2 + facts.count) }
                        }
                        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 10).glassCard().padding(.top, 22).arrive(2 + facts.count)
                        Text(model.hand.entries.contains { $0.kind != .sip } ? "Each line is one lift of the bottle, or one drink you added. \(model.sipInMl)" : "Each line is one lift of the bottle, not how much you drank.").font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 14).arrive(3 + facts.count)
                    }
                    Color.clear.frame(height: 44)
                }
                .padding(.horizontal, Measure.edge)
            }
            .scrollIndicators(.hidden)
            .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: g.size.height * 0.08).padding(.top, g.size.height * 0.29); Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 44) } }
        }
        .overlay(alignment: .topLeading) { Text("History").font(.display).foregroundStyle(ink.full).frame(minHeight: 44, alignment: .leading).padding(.top, 14).padding(.horizontal, Measure.edge).accessibilityHidden(true).arrive(0) }
    }

    @ScaledMetric(relativeTo: .subheadline) private var names: CGFloat = 62
    @ScaledMetric(relativeTo: .body) private var counts: CGFloat = 34

    private var headline: String {
        guard let r = model.rhythm else { return "Your sips appear here, day by day" }
        let past = r.days.dropLast().filter { $0.sips > 0 }
        if past.isEmpty { return "Today is your first day" }
        if r.streak >= 2 { return "\(r.streak) days in a row at your goal" }
        let week = past.suffix(7).map(\.sips), sum: Int = week.reduce(0, +), mean = Int((Double(sum) / Double(week.count)).rounded())
        return "About \(Times.count(mean, "sip")) on a usual day"
    }
    private var facts: [String] {
        guard let r = model.rhythm else { return [] }
        return Insight.pick(from: r).filter { if case .streak = $0 { return false }; return true }.prefix(2).map { $0.sentence(locale: .current, calendar: .current) }
    }

    private func axis(_ days: [Date]) -> (Int, Int) {
        var lo = model.preferences.wakeMinute / 60, hi = min((model.preferences.bedMinute + 59) / 60, 24)
        for d in days { for s in model.history(on: d).sips { let h = Calendar.current.component(.hour, from: s.date); lo = min(lo, h); hi = max(hi, h + 1) } }
        return (lo, min(max(hi, lo + 4), 24))
    }
    private func hours(_ a: (Int, Int)) -> some View {
        let step = max(1, Int((Double(a.1 - a.0) / 3).rounded()))
        return GeometryReader { g in
            ForEach(Array(stride(from: a.0, through: a.1, by: step)), id: \.self) { h in
                Text(Times.clock(minute: h * 60).replacingOccurrences(of: ":00", with: "")).font(.caption).foregroundStyle(ink.soft).fixedSize().position(x: g.size.width * CGFloat(h - a.0) / CGFloat(a.1 - a.0), y: 8)
            }
        }
        .frame(height: 18).accessibilityHidden(true)
    }

    private func row(_ day: Date, _ a: (Int, Int), order: Int, card: Int) -> some View {
        let h = model.history(on: day), hand = model.hand.on(day), isToday = Calendar.current.isDateInToday(day), isOpen = open == day
        let from = day.addingTimeInterval(Double(a.0) * 3600), to = day.addingTimeInterval(Double(a.1) * 3600), goal = model.goal, lines = detail(h, day, goal)
        return Button { Touch.tick(); withAnimation(calm ? nil : .spring(duration: 0.42, bounce: 0.12)) { open = isOpen ? nil : day } } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 0) {
                    Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day())).font(.small).foregroundStyle(isToday ? ink.full : ink.soft).lineLimit(1).minimumScaleFactor(0.8).frame(width: names, alignment: .leading)
                    DayDots(dots: h.marks(hand).map { .init(date: $0.date, hue: $0.coaster.map(model.hue)) }, from: from, to: to, height: isOpen ? 40 : 28, coloured: model.coasters.count > 1, order: order, card: card)
                    Text(h.total == 0 ? "\u{2013}" : "\(h.total)").font(.system(.body, weight: h.total >= goal ? .semibold : .regular)).monospacedDigit().foregroundStyle(h.total >= goal ? ink.full : ink.soft).frame(width: counts, alignment: .trailing)
                }
                if isOpen { VStack(alignment: .leading, spacing: 6) { ForEach(lines, id: \.self) { Text($0) } }.font(.small).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).padding(.leading, names).transition(Self.details) }
            }
            .padding(.vertical, 8).contentShape(.rect)
        }
        .buttonStyle(RowButton())
        .accessibilityElement(children: .ignore).accessibilityLabel(isToday ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.wide))).accessibilityValue(([Times.count(h.total, "sip")] + (isOpen ? lines : [shares(h, hand), h.total >= goal ? "goal reached" : nil].compactMap { $0 })).joined(separator: ", "))
        .accessibilityHint(isOpen ? "Hides the details" : "Shows the first and last sip and the longest pause").accessibilityAddTraits(.isButton)
    }

    private static let details = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.10)))

    private func shares(_ h: DayMerge, _ hand: [HandEntry]) -> String? {
        let extra = hand.filter { $0.kind == .sip }.reduce(0) { $0 + $1.sips }, places = h.shares.filter { $0.coaster != HandLog.source }
        let all = places.compactMap { s in model.coaster(s.coaster).map { "\(s.sips) at \($0.name)" } } + (extra > 0 ? [Times.count(extra, "extra sip")] : [])
        return all.count > 1 ? all.joined(separator: ", ") : nil
    }
    private func detail(_ h: DayMerge, _ day: Date, _ goal: Int) -> [String] {
        guard let first = h.sips.first, let last = h.sips.last else { return ["No sips on this day"] }
        let a = Times.clock(first.date), b = Times.clock(last.date)
        var out = [h.total == 1 ? "One sip, at \(a)" : a == b ? "\(Times.count(h.total, "sip")) at \(a)" : "First sip \(a), last \(b)"]
        if let gap = model.rhythm?.days.first(where: { Calendar.current.isDate($0.day, inSameDayAs: day) })?.longestGap, gap.duration > 5400 { out.append("Longest pause \(Times.span(minutes: Int(gap.duration / 60))), from \(Times.clock(gap.start)) to \(Times.clock(gap.end))") }
        out.append(h.total >= goal ? "Goal of \(goal) reached" : "\(goal - h.total) short of \(goal)")
        let hand = model.hand.on(day)
        if let s = shares(h, hand) { out.append(s) }
        if hand.contains(where: { $0.kind != .sip }) { out.append("Added by hand: \(HandDrink.together(hand))") }
        return out
    }
    private var legend: some View {
        HStack(spacing: 18) {
            ForEach(model.coasters) { c in HStack(spacing: 8) { Circle().fill(Hue.ink(c.record.hue, night: ink.night)).frame(width: 9, height: 9); Text(c.name).font(.small).foregroundStyle(ink.soft) } }
            if !model.hand.entries.isEmpty { HStack(spacing: 8) { Circle().fill(ink.soft).frame(width: 9, height: 9); Text("By hand").font(.small).foregroundStyle(ink.soft) } }
        }
        .accessibilityHidden(true)
    }
}

private struct RowButton: ButtonStyle {
    @Environment(\.ink) private var ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ink.full.opacity(0.05)).padding(.horizontal, -8).opacity(c.isPressed ? 1 : 0).animation(.easeOut(duration: c.isPressed ? 0.12 : 0.25), value: c.isPressed) }
    }
}
