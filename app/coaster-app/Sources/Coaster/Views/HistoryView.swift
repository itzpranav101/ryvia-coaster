import SwiftUI
import Charts
import CoasterKit

struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        let records = session.history.counted
        let now = model.clock
        let calendar = Calendar.current
        let goal = Int((session.draft ?? session.deviceSettings)?.goalSips ?? session.status?.goal ?? 16)

        if records.isEmpty {
            ContentUnavailableView {
                Label("No sips logged yet", systemImage: "chart.bar.xaxis")
            } description: {
                Text(session.history.loadProblem ?? emptyMessage(session))
            } actions: {
                if session.isConnected {
                    Button("Download History Now") { session.syncLog(everything: true) }
                } else {
                    Button("Choose Coaster…") { model.section = .coaster }
                }
            }
        } else {
            let days = HistoryStats.perDay(records, days: 14, now: now, calendar: calendar)
            let hours = HistoryStats.perHour(records, days: 14, now: now, calendar: calendar)
            let streak = HistoryStats.streak(records, goal: goal, now: now, calendar: calendar)
            let total = days.reduce(0) { $0 + $1.count }
            let activeDays = days.filter { $0.count > 0 }.count
            let best = days.max { $0.count < $1.count }

            ScrollView {
                VStack(spacing: 16) {
                    DemoNotice()
                    if let problem = session.history.loadProblem {
                        NoticeBar(symbol: "exclamationmark.triangle.fill", text: problem, tint: .red)
                    }
                    if !session.isConnected, let problem = LinkProblem(session: session, now: now) {
                        NoticeBar(symbol: problem.symbol, text: "\(problem.title). Showing what was downloaded earlier.", tint: .gray,
                                  actionTitle: problem.action?.title) {
                            if let action = problem.action { model.perform(action) }
                        }
                    }
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            StatTile(title: "Streak", value: streak == 1 ? "1 day" : "\(streak) days",
                                     detail: "Days in a row at \(goal) sips or more", symbol: "flame.fill", tint: .orange)
                            StatTile(title: "Daily average", value: activeDays == 0 ? "0" : (Double(total) / Double(activeDays)).formatted(.number.precision(.fractionLength(1))),
                                     detail: "Over \(activeDays) day\(activeDays == 1 ? "" : "s") with sips", symbol: "sum", tint: .blue)
                            StatTile(title: "Best day", value: "\(best?.count ?? 0) sips",
                                     detail: best.map { $0.day.formatted(.dateTime.weekday(.wide).day().month()) },
                                     symbol: "trophy.fill", tint: .yellow)
                        }
                    }

                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Sips per day").font(.headline)
                            Text("\(days.first?.day.formatted(.dateTime.day().month(.abbreviated)) ?? "") to today. The dashed line is your goal of \(goal).").font(.caption).foregroundStyle(.secondary)
                            Chart {
                                ForEach(days) { day in
                                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("Sips", day.count))
                                        .foregroundStyle(day.count >= goal ? Color.accentColor : Color.accentColor.opacity(0.45))
                                        .cornerRadius(3)
                                        .accessibilityLabel(day.day.formatted(.dateTime.weekday(.wide).day().month()))
                                        .accessibilityValue("\(day.count) sips")
                                }
                                RuleMark(y: .value("Goal", goal))
                                    .foregroundStyle(.secondary)
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                    .annotation(position: .top, alignment: .trailing) {
                                        Text("Goal").font(.caption2).foregroundStyle(.secondary)
                                    }
                            }
                            .chartXAxis {
                                AxisMarks(values: .stride(by: .day)) { _ in
                                    AxisValueLabel(format: .dateTime.day(), centered: true)
                                }
                            }
                            .chartYScale(domain: 0...max(goal + 2, (best?.count ?? 0) + 1))
                            .frame(height: 180)
                        }
                    }

                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("When you drink").font(.headline)
                            Text("Sips by hour of day, last 14 days.").font(.caption).foregroundStyle(.secondary)
                            Chart(hours.filter { $0.count > 0 }) { hour in
                                RectangleMark(xStart: .value("Hour", Double(hour.hour) - 0.36), xEnd: .value("Hour", Double(hour.hour) + 0.36),
                                              yStart: .value("Sips", 0), yEnd: .value("Sips", hour.count))
                                    .foregroundStyle(Color.teal.gradient)
                                    .cornerRadius(2)
                                    .accessibilityLabel(Format.hour(hour.hour))
                                    .accessibilityValue("\(hour.count) sips")
                            }
                            .chartXScale(domain: -0.5...23.5)
                            .chartXAxis {
                                AxisMarks(values: [0.0, 3, 6, 9, 12, 15, 18, 21]) { value in
                                    AxisGridLine()
                                    AxisValueLabel {
                                        if let h = value.as(Double.self) { Text(Format.hour(Int(h))) }
                                    }
                                }
                            }
                            .frame(height: 140)
                        }
                    }

                    footer(session)
                }
                .padding(20)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func emptyMessage(_ session: CoasterSession) -> String {
        if case .syncing = session.syncState { return "Downloading the coaster's log…" }
        if case .failed(let m) = session.syncState { return m }
        if session.isConnected {
            return "Lift your bottle, take a sip and put it back. Each one appears here."
        }
        return "History is downloaded from the coaster whenever it connects."
    }

    private func footer(_ session: CoasterSession) -> some View {
        HStack(spacing: 8) {
            switch session.syncState {
            case .syncing(let received, let expected):
                ProgressView().controlSize(.small)
                Text(expected > 0 ? "Downloading \(received) of \(expected)…" : "Looking for new sips…")
            case .upToDate(let date):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Up to date as of \(date.formatted(date: .omitted, time: .shortened)). \(session.history.records.count) sips stored on this Mac.")
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).fixedSize(horizontal: false, vertical: true)
            case .idle:
                Image(systemName: "internaldrive")
                Text("\(session.history.records.count) sips stored on this Mac.")
            }
            if session.history.undatedSkipped > 0 {
                Text("\(session.history.undatedSkipped) in the coaster's log can't be dated: logged while its clock was not set.")
            }
            if let error = session.history.lastSaveError {
                Text("Couldn't save: \(error)").foregroundStyle(.red)
            }
            Spacer()
            Button("Download Again") { session.syncLog(everything: true) }
                .disabled(!session.isConnected)
                .help("Fetch everything the coaster still holds (Shift-Command-D)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
