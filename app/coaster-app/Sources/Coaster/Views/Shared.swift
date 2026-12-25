import SwiftUI
import CoasterKit

struct Card<Content: View>: View {
    var fillsHeight = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6)))
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var detail: String? = nil
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        Card(fillsHeight: true) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .labelStyle(TintedIconLabelStyle(tint: tint))
                Text(value)
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)\(detail.map { ", \($0)" } ?? "")")
    }
}

struct TintedIconLabelStyle: LabelStyle {
    let tint: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

@MainActor
struct LinkProblem {
    enum Action: Equatable {
        case reconnect, tryAgain, openBluetoothSettings, openPrivacySettings

        var title: String {
            switch self {
            case .reconnect: return "Reconnect"
            case .tryAgain: return "Try Again"
            case .openBluetoothSettings: return "Open Bluetooth Settings"
            case .openPrivacySettings: return "Open Privacy Settings"
            }
        }
    }

    static let outOfRangeAfter: TimeInterval = 20

    var symbol: String
    var title: String
    var message: String
    var showsProgress = false
    var action: Action?

    init?(session: CoasterSession, now: Date = Date()) {
        switch session.link {
        case .connected:
            return nil
        case .idle:
            self.init(symbol: "circle.dotted", title: "\(session.name) is not connected",
                      message: "Ryvia stopped talking to it.", action: .reconnect)
        case .bluetoothOff:
            self.init(symbol: "antenna.radiowaves.left.and.right.slash", title: "Bluetooth is off",
                      message: "Turn Bluetooth on and Ryvia will reconnect by itself.", action: .openBluetoothSettings)
        case .unauthorized:
            self.init(symbol: "hand.raised", title: "Ryvia isn't allowed to use Bluetooth",
                      message: "Allow Ryvia under System Settings > Privacy & Security > Bluetooth.", action: .openPrivacySettings)
        case .unsupported:
            self.init(symbol: "exclamationmark.triangle", title: "No Bluetooth on this Mac",
                      message: "You can still explore the app with the demo coaster.")
        case .scanning:
            self.init(symbol: "dot.radiowaves.left.and.right", title: "Looking for your coaster",
                      message: "Make sure it is plugged in and nearby.", showsProgress: true)
        case .connecting:
            if session.isDemo {
                self.init(symbol: "dot.radiowaves.left.and.right", title: "Starting the demo coaster",
                          message: "One moment.", showsProgress: true)
            } else if now.timeIntervalSince(session.linkSince) > Self.outOfRangeAfter {
                self.init(symbol: "dot.radiowaves.left.and.right", title: "Your coaster is out of range",
                          message: "Ryvia connects by itself as soon as it is plugged in and nearby.", showsProgress: true)
            } else {
                self.init(symbol: "dot.radiowaves.left.and.right", title: "Connecting to your coaster",
                          message: "This takes a few seconds.", showsProgress: true)
            }
        case .failed(let message):
            self.init(symbol: "exclamationmark.triangle", title: "Couldn't connect", message: message, action: .tryAgain)
        }
    }

    private init(symbol: String, title: String, message: String, showsProgress: Bool = false, action: Action? = nil) {
        self.symbol = symbol; self.title = title; self.message = message
        self.showsProgress = showsProgress; self.action = action
    }
}

extension AppModel {
    func perform(_ action: LinkProblem.Action) {
        switch action {
        case .reconnect, .tryAgain: reconnect()
        case .openBluetoothSettings: openSystemSettings("x-apple.systempreferences:com.apple.BluetoothSettings")
        case .openPrivacySettings: openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        }
    }
}

struct LinkProblemButton: View {
    @Environment(AppModel.self) private var model
    let problem: LinkProblem

    var body: some View {
        if let action = problem.action {
            Button(action.title) { model.perform(action) }
        }
    }
}

struct DisconnectedView: View {
    @Environment(AppModel.self) private var model
    let problem: LinkProblem

    var body: some View {
        ContentUnavailableView {
            Label(problem.title, systemImage: problem.symbol)
        } description: {
            Text(problem.message)
        } actions: {
            if problem.showsProgress { ProgressView().controlSize(.small) }
            LinkProblemButton(problem: problem)
            if model.section != .coaster {
                Button("Choose Coaster…") { model.section = .coaster }
            }
        }
    }
}

struct DemoNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.session.isDemo {
            NoticeBar(symbol: "wand.and.stars", text: "This is the demo coaster. Its sips and history are made up.",
                      tint: .purple, actionTitle: model.section == .coaster ? nil : "Connect My Coaster…") {
                model.section = .coaster
            }
        }
    }
}

struct NoticeBar: View {
    let symbol: String
    let text: String
    var tint: Color = .orange
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let actionTitle, let action { Button(actionTitle, action: action) }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct SessionNotices: View {
    let session: CoasterSession
    var body: some View {
        if session.waitingForPairing {
            NoticeBar(symbol: "lock.rotation", text: "Waiting for pairing. If macOS asks to connect to \"Coaster\", click Connect.", tint: .blue)
        }
        if let error = session.protocolError {
            NoticeBar(symbol: "exclamationmark.triangle.fill", text: error, tint: .red)
        }
    }
}

struct SignalBars: View {
    let rssi: Int?

    private var bars: Int {
        guard let rssi else { return 0 }
        switch rssi {
        case (-55)...: return 4
        case (-67)...: return 3
        case (-78)...: return 2
        default: return 1
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= bars ? Color.primary : Color.primary.opacity(0.2))
                    .frame(width: 3, height: CGFloat(3 + i * 3))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rssi == nil ? "Signal unknown" : "Signal \(bars) of 4 bars")
    }
}

extension Color {
    static func coasterHue(_ hue: UInt8, saturation: Double = 0.85, brightness: Double = 0.95) -> Color {
        Color(hue: Double(hue) / 256, saturation: saturation, brightness: brightness)
    }
}
