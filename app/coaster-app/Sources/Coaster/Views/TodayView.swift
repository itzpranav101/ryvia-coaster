import SwiftUI
import Charts
import CoasterKit

struct TodayView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        let live = session.isConnected ? session.status : nil
        let problem = LinkProblem(session: session, now: model.clock)
        let sips = todaysSips(session)
        if live == nil, let problem, sips.isEmpty {
            DisconnectedView(problem: problem)
        } else if live == nil, problem == nil {
            ProgressView("Reading the coaster…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    DemoNotice()
                    if let problem, live == nil { offlineNotice(session, problem) }
                    SessionNotices(session: session)
                    if let status = live {
                        if !status.calibrated {
                            NoticeBar(symbol: "scope", text: "The coaster doesn't know what your bottle looks like yet, so it can't count sips.",
                                      actionTitle: "Calibrate…") { model.section = .coaster }
                        } else if !status.clockIsSet {
                            NoticeBar(symbol: "clock.badge.exclamationmark", text: session.timeSyncError ?? "Setting the coaster's clock…")
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) {
                            hero(session, live, sips, ringSize: 300).frame(width: 330)
                            VStack(spacing: 12) {
                                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                                    GridRow { timeTiles(session, live) }
                                    GridRow { stateTiles(session, live) }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 380)
                                lower(session, live, sips)
                            }
                        }
                        VStack(spacing: 12) {
                            HStack(alignment: .center, spacing: 16) {
                                hero(session, live, sips, ringSize: 150).frame(width: 170)
                                VStack(spacing: 12) { timeTiles(session, live) }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                                GridRow { stateTiles(session, live) }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            lower(session, live, sips)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func todaysSips(_ session: CoasterSession) -> [SipRecord] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: model.clock)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? model.clock
        var out: [SipRecord] = []
        for sip in session.history.counted.reversed() {
            if sip.date < start { break }
            if sip.date < end { out.append(sip) }
        }
        return out.reversed()
    }

    private func goal(_ session: CoasterSession, _ live: CoasterStatus?) -> Int? {
        if let live { return Int(live.goal) }
        return (session.draft ?? session.deviceSettings).map { Int($0.goalSips) }
    }

    private func offlineNotice(_ session: CoasterSession, _ problem: LinkProblem) -> some View {
        let since = session.lastHeardAt.map { "what was downloaded at \($0.formatted(date: .omitted, time: .shortened))" }
            ?? "what was downloaded earlier"
        return HStack(spacing: 10) {
            NoticeBar(symbol: problem.symbol, text: "\(problem.title). Showing \(since).", tint: .gray,
                      actionTitle: problem.action?.title ?? "Choose Coaster…") {
                if let action = problem.action { model.perform(action) } else { model.section = .coaster }
            }
        }
    }


    private func hero(_ session: CoasterSession, _ live: CoasterStatus?, _ sips: [SipRecord], ringSize: CGFloat) -> some View {
        let goal = goal(session, live)
        let drinks = live.map { Int($0.drinksToday) } ?? sips.count
        let compact = ringSize < 200
        return VStack(spacing: 8) {
            ZStack {
                if live != nil {
                    LiveRing(session: session) { EmptyView() }
                } else {
                    RingView(leds: offlineRing(session, drinks: drinks, goal: goal)).opacity(0.45)
                }
                VStack(spacing: compact ? 0 : 2) {
                    Text("\(drinks)")
                        .font(.system(size: compact ? 34 : 58, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(goal.map { "of \($0) sips" } ?? "sips today")
                        .font(compact ? .caption : .headline)
                        .foregroundStyle(.secondary)
                    if !compact, let goal {
                        Text("\(Format.litres(model.litres(forSips: drinks))) of \(Format.litres(model.litres(forSips: goal)))")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .animation(.default, value: drinks)
            }
            .frame(width: ringSize, height: ringSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(goal.map { "\(drinks) of \($0) sips today" } ?? "\(drinks) sips today")
            .accessibilityValue(live == nil ? "Coaster not connected" : ringCaption(for: session, at: model.clock))

            if !compact {
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    Text(summaryLine(session, live, at: timeline.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            if let goal, drinks >= goal, goal > 0 {
                Label(compact ? "Goal reached" : "Goal reached, \(displayName)!", systemImage: "checkmark.seal.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.green)
            }
        }
    }

    private func offlineRing(_ session: CoasterSession, drinks: Int, goal: Int?) -> [RingModel.LED] {
        var status = CoasterStatus()
        status.drinksToday = UInt16(clamping: drinks)
        status.lux = 200
        var settings = session.draft ?? session.deviceSettings ?? CoasterSettings()
        if let goal { settings.goalSips = UInt16(clamping: goal) }
        return RingModel.frame(status: status, settings: settings, celebrating: false, time: 0, brightness: Double(session.press?.brightness ?? 100))
    }

    private func summaryLine(_ session: CoasterSession, _ live: CoasterStatus?, at date: Date) -> String {
        var parts: [String] = []
        if let last = session.lastSipDate {
            parts.append("Last sip \(Format.lastSip(last, now: date).when)")
        } else {
            parts.append("No sips logged yet")
        }
        if live != nil, session.isLamp {
            parts.append("lamp, reminders are resting")
        } else if live != nil {
            switch session.nextReminder(at: date) {
            case .inSeconds(let s) where s <= 0: parts.append("reminder any moment")
            case .inSeconds(let s): parts.append("next reminder \(date.addingTimeInterval(s).formatted(date: .omitted, time: .shortened))")
            case .remindingNow: parts.append("reminding now")
            case .pausedAway: parts.append("reminders paused while away")
            case .pausedBottleLifted: parts.append("bottle is off the coaster")
            case .notCalibrated, .none: break
            }
        }
        return parts.joined(separator: " · ")
    }

    private var displayName: String { "Pranav" }


    @ViewBuilder
    private func timeTiles(_ session: CoasterSession, _ live: CoasterStatus?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            lastSipTile(session, live, at: timeline.date)
        }
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            reminderTile(session, live, at: timeline.date)
        }
    }

    @ViewBuilder
    private func stateTiles(_ session: CoasterSession, _ live: CoasterStatus?) -> some View {
        bottleTile(live)
        modeTile(session, live)
    }

    private func lower(_ session: CoasterSession, _ live: CoasterStatus?, _ sips: [SipRecord]) -> some View {
        VStack(spacing: 12) {
            if let status = live {
                Card {
                    HStack(spacing: 10) {
                        Button {
                            session.send(.testReminder)
                        } label: {
                            Label("Remind Me Now", systemImage: "bell.and.waves.left.and.right")
                        }
                        .disabled(!session.canRemindNow)
                        .help(session.remindNowHelp)

                        Button {
                            session.send(.undoLast)
                        } label: {
                            Label("Undo Last Sip", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(!session.canUndoLastSip)
                        .help("Take one sip off today's count, for when moving the bottle was counted by mistake")

                        Spacer()
                        controlFeedback(session)
                    }
                }
                if status.reminding {
                    NoticeBar(symbol: "bell.fill",
                              text: "Reminding now. Take a sip, or tap the button on the coaster to dismiss it.", tint: .accentColor)
                }
            }
            todayTimeline(sips)
        }
    }

    private func lastSipTile(_ session: CoasterSession, _ live: CoasterStatus?, at date: Date) -> StatTile {
        if let last = session.lastSipDate, Calendar.current.isDate(last, inSameDayAs: date) {
            let text = Format.lastSip(last, now: date)
            return StatTile(title: "Last sip", value: text.when, detail: text.ago, symbol: "drop.fill", tint: .blue)
        }
        if live != nil, let elapsed = session.reminderClockSeconds(at: date) {
            let earlier = session.lastSipDate.map { "Last sip: \(Format.lastSip($0, now: date).when). " } ?? ""
            return StatTile(title: "Reminder clock", value: Format.duration(elapsed),
                            detail: "No sip yet today. \(earlier)It restarted when you sat down, plugged in or dismissed a reminder.",
                            symbol: "clock", tint: .blue)
        }
        if let last = session.lastSipDate {
            let text = Format.lastSip(last, now: date)
            return StatTile(title: "Last sip", value: text.when, detail: text.ago, symbol: "drop.fill", tint: .blue)
        }
        return StatTile(title: "Last sip", value: "None logged", symbol: "drop", tint: .gray)
    }

    private func todayTimeline(_ sips: [SipRecord]) -> some View {
        let calendar = Calendar.current
        let now = model.clock
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Today so far").font(.headline)
                if sips.isEmpty {
                    Text("No sips downloaded yet today. Each one shows up here as a mark.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                } else {
                    Chart {
                        ForEach(sips) { sip in
                            RuleMark(x: .value("Time", sip.date))
                                .foregroundStyle(Color.accentColor)
                                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                .accessibilityLabel("Sip")
                                .accessibilityValue(sip.date.formatted(date: .omitted, time: .shortened))
                        }
                        RuleMark(x: .value("Time", now))
                            .foregroundStyle(.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .accessibilityLabel("Now")
                    }
                    .chartXScale(domain: start...end)
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.hour())
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 56)
                }
            }
        }
    }

    @ViewBuilder
    private func controlFeedback(_ session: CoasterSession) -> some View {
        let states = [session.controlStates[.testReminder], session.controlStates[.undoLast]].compactMap { $0 }
        if states.contains(.running) {
            ProgressView().controlSize(.small)
        } else if let failure = states.compactMap({ state -> String? in
            if case .failed(let m) = state { return m } else { return nil }
        }).first {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.red).lineLimit(2)
        }
    }

    private func bottleTile(_ live: CoasterStatus?) -> StatTile {
        guard let status = live else {
            return StatTile(title: "Bottle", value: "Unknown", detail: "Coaster not connected", symbol: "waterbottle", tint: .gray)
        }
        switch status.bottle {
        case .on:
            return StatTile(title: "Bottle", value: "On the coaster", symbol: "waterbottle.fill", tint: .teal)
        case .lifted:
            return StatTile(title: "Bottle", value: "Lifted", detail: "Put it back within a few minutes to count the sip",
                            symbol: "waterbottle", tint: .orange)
        case .unknown:
            return StatTile(title: "Bottle", value: status.calibrated ? "Not seen yet" : "Not calibrated",
                            symbol: "questionmark.circle", tint: .gray)
        }
    }

    private func modeTile(_ session: CoasterSession, _ live: CoasterStatus?) -> StatTile {
        guard let status = live else {
            return StatTile(title: "Mode", value: "Unknown", detail: "Coaster not connected", symbol: "desktopcomputer", tint: .gray)
        }
        switch status.mode {
        case .atDesk where session.isLamp:
            return StatTile(title: "Mode", value: "Lamp", detail: "Reminders are resting. Tap the coaster's button to end it",
                            symbol: "lightbulb.fill", tint: .yellow)
        case .atDesk:
            return StatTile(title: "Mode", value: "At desk",
                            detail: session.press?.action == .lamp ? "Tap the coaster's button to make it a lamp" : "Tap the coaster's button when you leave",
                            symbol: "desktopcomputer", tint: .green)
        case .away:
            return StatTile(title: "Mode", value: "Away", detail: "Ring off, reminders paused. Tap the button when you're back",
                            symbol: "moon.fill", tint: .indigo)
        }
    }

    private func reminderTile(_ session: CoasterSession, _ live: CoasterStatus?, at date: Date) -> StatTile {
        guard live != nil else {
            return StatTile(title: "Next reminder", value: "Unknown", detail: "The coaster keeps reminding on its own",
                            symbol: "bell.slash", tint: .gray)
        }
        if session.isLamp {
            return StatTile(title: "Next reminder", value: "Resting", detail: "While the coaster is a lamp", symbol: "bell.slash", tint: .gray)
        }
        switch session.nextReminder(at: date) {
        case .inSeconds(let s) where s <= 0:
            return StatTile(title: "Next reminder", value: "Any moment", symbol: "bell", tint: .orange)
        case .inSeconds(let s):
            return StatTile(title: "Next reminder", value: date.addingTimeInterval(s).formatted(date: .omitted, time: .shortened),
                            detail: "in \(Format.countdown(s))", symbol: "bell", tint: .orange)
        case .remindingNow:
            return StatTile(title: "Next reminder", value: "Now", detail: session.press?.isSilent == true ? "Glow first, then vibration" : "Glow first, then sound, then vibration",
                            symbol: "bell.fill", tint: .orange)
        case .pausedAway:
            return StatTile(title: "Next reminder", value: "Paused", detail: "While you're away", symbol: "bell.slash", tint: .gray)
        case .pausedBottleLifted:
            return StatTile(title: "Next reminder", value: "Paused", detail: "While the bottle is off the coaster",
                            symbol: "bell.slash", tint: .gray)
        case .notCalibrated, .none:
            return StatTile(title: "Next reminder", value: "Unknown", symbol: "bell.slash", tint: .gray)
        }
    }
}
