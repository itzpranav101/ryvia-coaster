import SwiftUI
import CoasterKit

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding<AppSection?>(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                ForEach(AppSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .tag(section)
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            SectionDetail(section: model.section)
            .navigationTitle(model.section.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.session.send(.testReminder)
                    } label: {
                        Label("Remind Me Now", systemImage: "bell.and.waves.left.and.right")
                    }
                    .help("\(model.session.remindNowHelp) (Command-R)")
                    .disabled(!model.session.canRemindNow)
                }
            }
        }
    }
}

struct SectionDetail: View {
    let section: AppSection

    var body: some View {
        switch section {
        case .today: TodayView()
        case .history: HistoryView()
        case .reminders: RemindersView()
        case .coaster: CoasterView()
        }
    }
}

struct SidebarFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        Button {
            model.section = .coaster
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor(session))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.name).font(.callout).lineLimit(1)
                    Text(stateText(session)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if session.isConnected && !session.isDemo { SignalBars(rssi: session.rssi) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .help("Show connection details")
        .accessibilityLabel("\(session.name), \(stateText(session)). Show connection details.")
    }

    private func dotColor(_ session: CoasterSession) -> Color {
        switch session.link {
        case .connected: return session.isDemo ? .purple : .green
        case .connecting, .scanning: return .orange
        case .idle: return .gray
        default: return .red
        }
    }

    private func stateText(_ session: CoasterSession) -> String {
        switch session.link {
        case .connected: return session.isDemo ? "Simulated, made-up sips" : "Connected"
        case .connecting:
            if session.isDemo { return "Starting" }
            return model.clock.timeIntervalSince(session.linkSince) > LinkProblem.outOfRangeAfter ? "Out of range" : "Connecting…"
        case .scanning: return "Searching"
        case .idle: return "Not connected"
        case .bluetoothOff: return "Bluetooth off"
        case .unauthorized: return "No permission"
        case .unsupported: return "No Bluetooth"
        case .failed: return "Connection problem"
        }
    }
}
