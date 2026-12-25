import SwiftUI
import AppKit
import CoasterKit

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let session = model.session
        let problem = LinkProblem(session: session, now: model.clock)
        VStack(alignment: .leading, spacing: 12) {
            if session.isDemo {
                Label("Demo coaster: these sips are made up", systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(.purple)
            }
            if let status = session.status, session.isConnected {
                HStack(spacing: 14) {
                    LiveRing(session: session) {
                        Text("\(status.drinksToday)")
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    .frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(status.drinksToday) of \(status.goal) sips today")
                            .font(.headline)
                        TimelineView(.periodic(from: .now, by: 1)) { timeline in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(lastSipLine(session, at: timeline.date)).fixedSize(horizontal: false, vertical: true)
                                Text(reminderLine(session, at: timeline.date))
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            } else if let problem {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        if problem.showsProgress { ProgressView().controlSize(.small).frame(width: 26) }
                        else { Image(systemName: problem.symbol).font(.title2).foregroundStyle(.secondary).frame(width: 26) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.title).font(.headline)
                            Text(problem.message).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if let last = session.lastSipDate {
                        Text("From the last download: \(offlineLine(session, last: last))")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Reading the coaster…") }
            }

            Divider()

            if session.isConnected {
                VStack(spacing: 2) {
                    MenuRow(title: "Remind Me Now", symbol: "bell.and.waves.left.and.right", shortcut: "⌘R") {
                        session.send(.testReminder)
                    }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!session.canRemindNow)
                    .help(session.remindNowHelp)
                    MenuRow(title: "Undo Last Sip", symbol: "arrow.uturn.backward", shortcut: "⌘U") {
                        session.send(.undoLast)
                    }
                    .keyboardShortcut("u", modifiers: .command)
                    .disabled(!session.canUndoLastSip)
                    if let failure = controlFailure(session) {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8)
                    }
                }
            } else if let problem {
                VStack(spacing: 2) {
                    if let action = problem.action {
                        MenuRow(title: action.title, symbol: "arrow.clockwise", shortcut: "") { model.perform(action) }
                    }
                    MenuRow(title: "Choose Coaster…", symbol: "circle.dotted.circle", shortcut: "") {
                        model.section = .coaster
                        showMainWindow()
                    }
                }
            }

            Divider()

            VStack(spacing: 2) {
                MenuRow(title: "Open Ryvia", symbol: "macwindow", shortcut: "") { showMainWindow() }
                MenuRow(title: "Settings…", symbol: "gearshape", shortcut: "⌘,") {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut(",", modifiers: .command)
                MenuRow(title: "Quit Ryvia", symbol: "power", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func showMainWindow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func lastSipLine(_ session: CoasterSession, at date: Date) -> String {
        if let last = session.lastSipDate, Calendar.current.isDate(last, inSameDayAs: date) {
            let text = Format.lastSip(last, now: date)
            return "Last sip \(text.when) (\(text.ago))"
        }
        if let last = session.lastSipDate {
            return "No sip yet today. Last: \(Format.lastSip(last, now: date).when)"
        }
        return "No sips logged yet"
    }

    private func offlineLine(_ session: CoasterSession, last: Date) -> String {
        let today = HistoryStats.countToday(session.history.counted, now: model.clock, calendar: .current)
        let text = Format.lastSip(last, now: model.clock)
        return today > 0 ? "\(today) sip\(today == 1 ? "" : "s") today, last at \(text.when)." : "last sip \(text.when)."
    }

    private func controlFailure(_ session: CoasterSession) -> String? {
        for op in [ControlOpcode.testReminder, .undoLast] {
            if case .failed(let message) = session.controlStates[op] { return message }
        }
        return nil
    }

    private func reminderLine(_ session: CoasterSession, at date: Date) -> String {
        if session.isLamp { return "Lamp. Reminders are resting." }
        switch session.nextReminder(at: date) {
        case .inSeconds(let s) where s <= 0: return "Reminder any moment"
        case .inSeconds(let s): return "Next reminder in \(Format.countdown(s))"
        case .remindingNow: return "Reminding now: take a sip"
        case .pausedAway: return "Away: reminders paused"
        case .pausedBottleLifted: return "Bottle lifted"
        case .notCalibrated, .none: return ""
        }
    }
}

private struct MenuRow: View {
    let title: String
    let symbol: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 18)
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(hovering && isEnabled ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}
