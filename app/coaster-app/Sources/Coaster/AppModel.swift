import SwiftUI
import AppKit
import Observation
import ServiceManagement
@preconcurrency import UserNotifications
import CoasterKit

enum AppSection: String, CaseIterable, Identifiable {
    case today, history, reminders, coaster
    var id: String { rawValue }
    var title: String {
        switch self {
        case .today: return "Today"
        case .history: return "History"
        case .reminders: return "Reminders"
        case .coaster: return "Coaster"
        }
    }
    var symbol: String {
        switch self {
        case .today: return "drop.fill"
        case .history: return "chart.bar.xaxis"
        case .reminders: return "bell.badge"
        case .coaster: return "circle.dotted.circle"
        }
    }
}

enum DeviceChoice: Equatable {
    case demo
    case bluetooth(UUID)
}

@MainActor
@Observable
final class AppModel {
    static weak var shared: AppModel?

    var section: AppSection = .today {
        didSet { if remembersState { UserDefaults.standard.set(section.rawValue, forKey: Keys.section) } }
    }
    private(set) var session: CoasterSession
    private(set) var choice: DeviceChoice
    private(set) var discovered: [DiscoveredCoaster] = []
    private(set) var isScanning = false
    private(set) var bluetoothAvailability: LinkState = .idle
    private(set) var clock = Date()

    var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: Keys.notifications)
            if notificationsEnabled && !oldValue { requestNotificationPermission() }
            if !notificationsEnabled { notificationProblem = nil }
        }
    }
    private(set) var notificationProblem: String?
    var drinkSizeML: Int {
        didSet { UserDefaults.standard.set(drinkSizeML, forKey: Keys.drinkSize) }
    }
    var showTimeInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showTimeInMenuBar, forKey: Keys.menuBarTime) }
    }
    private(set) var launchAtLogin = false
    private(set) var launchAtLoginProblem: String?

    @ObservationIgnored private var bluetooth: BluetoothLink?
    @ObservationIgnored private var clockTimer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let storageDirectory: URL
    @ObservationIgnored private let silent: Bool
    @ObservationIgnored private var remembersState: Bool { !silent }
    @ObservationIgnored private let preview: CoasterTransport?

    private enum Keys {
        static let device = "selectedDevice"
        static let notifications = "mirrorReminders"
        static let drinkSize = "drinkSizeML"
        static let menuBarTime = "showTimeInMenuBar"
        static let section = "selectedSection"
    }

    init(storageDirectory: URL = HistoryStore.defaultDirectory(), forceDemo: Bool = false, silent: Bool = false,
         preview: CoasterTransport? = nil, previewHistory: HistoryStore? = nil) {
        self.storageDirectory = storageDirectory
        self.silent = silent
        self.preview = preview
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Keys.drinkSize: 125, Keys.menuBarTime: true])
        notificationsEnabled = silent ? false : defaults.bool(forKey: Keys.notifications)
        drinkSizeML = silent ? 125 : defaults.integer(forKey: Keys.drinkSize)
        showTimeInMenuBar = silent ? true : defaults.bool(forKey: Keys.menuBarTime)

        var initial = DeviceChoice.demo
        if !forceDemo, let saved = defaults.string(forKey: Keys.device), let id = UUID(uuidString: saved) {
            initial = .bluetooth(id)
        }
        var link: BluetoothLink?
        if let preview {
            initial = .bluetooth(UUID(uuidString: "00000000-0000-0000-0000-00000000C0A5")!)
            session = CoasterSession(transport: preview, history: previewHistory ?? HistoryStore(fileURL: nil))
        } else {
            if case .bluetooth(let id) = initial { link = BluetoothLink(target: id) }
            session = Self.makeSession(for: initial, bluetooth: link, in: storageDirectory, silent: silent)
        }
        choice = initial
        bluetooth = link

        if !silent, let name = defaults.string(forKey: Keys.section), let s = AppSection(rawValue: name) { section = s }

        wire()
        session.start()
        if !silent {
            refreshLaunchAtLogin()
            refreshNotificationStatus()
            Self.shared = self
        }

        clockTimer = MainSchedule.every(5) { [weak self] in self?.clock = Date() }

        for name in [NSNotification.Name.NSSystemClockDidChange, NSNotification.Name.NSSystemTimeZoneDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.session.syncTime() }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.session.syncTime() }
        })
    }

    func shutdown() {
        session.stop()
    }


    private static func makeSession(for choice: DeviceChoice, bluetooth: BluetoothLink?,
                                    in dir: URL, silent: Bool) -> CoasterSession {
        switch choice {
        case .demo:
            let sim = SimulatedCoaster(stateURL: dir.appendingPathComponent("demo-coaster.json"))
            if !silent { sim.onEffect = { effect in
                guard Self.mainWindowIsInView else { return }
                switch effect {
                case .chirp, .chirpAgain, .findMe: Self.play("Tink", effect.percent)
                case .vibrate: Self.play("Pop", effect.percent)
                case .vibrateSoftly: break
                }
            } }
            return CoasterSession(transport: sim, history: HistoryStore(fileURL: dir.appendingPathComponent("history-demo.json")),
                                  pendingURL: dir.appendingPathComponent("unsent-settings-demo.json"))
        case .bluetooth(let id):
            let link = bluetooth ?? BluetoothLink(target: id)
            return CoasterSession(transport: link,
                                  history: HistoryStore(fileURL: dir.appendingPathComponent("history-\(id.uuidString).json")),
                                  pendingURL: dir.appendingPathComponent("unsent-settings-\(id.uuidString).json"))
        }
    }

    private static func play(_ name: String, _ percent: UInt8) {
        guard let sound = NSSound(named: name) else { return }
        sound.volume = Float(percent) / 100
        sound.play()
    }

    static var mainWindowIsInView: Bool {
        guard let app = NSApp, !app.isHidden else { return false }
        return app.windows.contains { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible && !$0.isMiniaturized }
    }

    private func wire() {
        session.onReminderStarted = { [weak self] status in self?.postReminder(status) }
        session.onReminderEnded = { [weak self] in self?.clearReminder() }
        bluetooth?.onDiscovered = { [weak self] list in self?.discovered = list }
        bluetooth?.onAvailability = { [weak self] state in
            self?.bluetoothAvailability = state
            if state != .idle { self?.isScanning = false }
        }
    }

    private func switchTo(_ new: DeviceChoice) {
        guard new != choice else { return reconnect() }
        session.stop()
        choice = new
        switch new {
        case .demo: UserDefaults.standard.removeObject(forKey: Keys.device)
        case .bluetooth(let id): UserDefaults.standard.set(id.uuidString, forKey: Keys.device)
        }
        if case .bluetooth(let id) = new {
            if bluetooth == nil { bluetooth = BluetoothLink(target: id) }
            bluetooth?.setTarget(id)
        }
        session = Self.makeSession(for: new, bluetooth: bluetooth, in: storageDirectory, silent: silent)
        wire()
        session.start()
    }

    func selectDemo() { switchTo(.demo) }

    func select(_ coaster: DiscoveredCoaster) {
        stopScan()
        switchTo(.bluetooth(coaster.id))
    }

    func reconnect() {
        if session.link != .idle, case .bluetooth = choice, let bluetooth {
            bluetooth.reconnect()
        } else {
            session.start()
        }
    }

    func scan() {
        guard preview == nil else { return }
        if bluetooth == nil {
            bluetooth = BluetoothLink(target: nil)
            wire()
        }
        isScanning = true
        bluetooth?.scan()
    }

    func stopScan() {
        isScanning = false
        bluetooth?.stopScan()
    }

    var selectedBluetoothID: UUID? {
        if case .bluetooth(let id) = choice { return id }
        return nil
    }

    func setPreview(bluetoothAvailability state: LinkState) { bluetoothAvailability = state }


    func litres(forSips sips: Int) -> Double { Double(sips * drinkSizeML) / 1000 }

    var menuBarSymbol: String {
        guard session.isConnected, let status = session.status else { return "drop" }
        if status.reminding { return "bell.fill" }
        if status.mode == .away { return "moon.fill" }
        if session.isLamp { return "lightbulb.fill" }
        return "drop.fill"
    }

    var menuBarTitle: String {
        guard showTimeInMenuBar, session.isConnected, let status = session.status, status.mode == .atDesk,
              let last = session.lastSipDate else { return "" }
        let since = clock.timeIntervalSince(last)
        guard since < 24 * 3600 else { return "" }
        return Format.compact(since)
    }

    var menuBarAccessibilityLabel: String {
        guard session.isConnected, let status = session.status else { return "Ryvia, not connected" }
        if status.reminding { return "Ryvia, time for a sip" }
        return "Ryvia, \(session.isLamp ? "a lamp right now, " : "")\(status.drinksToday) of \(status.goal) sips today"
    }


    private var canNotify: Bool { !silent && Bundle.main.bundleIdentifier != nil }

    private func requestNotificationPermission() {
        guard canNotify else {
            notificationProblem = silent ? nil : "Notifications need the built Coaster.app."
            return
        }
        Task { @MainActor [weak self] in
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                self?.notificationProblem = granted ? nil : Self.notificationsDenied
            } catch {
                self?.notificationProblem = error.localizedDescription
            }
        }
    }

    private static let notificationsDenied = "Notifications are switched off for Ryvia in System Settings > Notifications, so no banner will appear."

    func refreshNotificationStatus() {
        guard notificationsEnabled else { notificationProblem = nil; return }
        guard canNotify else {
            notificationProblem = silent ? nil : "Notifications need the built Coaster.app."
            return
        }
        Task { @MainActor [weak self] in
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            self?.apply(status)
        }
    }

    private func apply(_ status: UNAuthorizationStatus) {
        guard notificationsEnabled else { return }
        switch status {
        case .authorized, .provisional: notificationProblem = nil
        case .denied: notificationProblem = Self.notificationsDenied
        case .notDetermined:
            notificationProblem = "macOS hasn't been asked to allow notifications yet. Switch this off and on again to be asked."
        @unknown default: notificationProblem = nil
        }
    }

    private func postReminder(_ status: CoasterStatus) {
        guard notificationsEnabled, canNotify else { return }
        let title = "Time for a sip"
        var body = "\(status.drinksToday) of \(status.goal) today."
        if let last = session.lastSipDate, Calendar.current.isDateInToday(last) {
            body = "Last sip at \(last.formatted(date: .omitted, time: .shortened)). " + body
        }
        Task { @MainActor [weak self] in
            let center = UNUserNotificationCenter.current()
            let allowed = await center.notificationSettings().authorizationStatus
            guard allowed == .authorized || allowed == .provisional else {
                self?.apply(allowed)
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            do {
                try await center.add(UNNotificationRequest(identifier: "reminder", content: content, trigger: nil))
            } catch {
                self?.notificationProblem = error.localizedDescription
            }
        }
    }

    private func clearReminder() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["reminder"])
    }


    private func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        if status == .requiresApproval {
            launchAtLoginProblem = "macOS is waiting for your approval. Allow Ryvia under System Settings > General > Login Items."
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginProblem = nil
        } catch {
            launchAtLoginProblem = "macOS wouldn't change this: \(error.localizedDescription) Moving Ryvia to the Applications folder usually helps."
        }
        refreshLaunchAtLogin()
    }

    func openSystemSettings(_ pane: String) {
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}

enum Format {
    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds))
        if s < 60 { return "\(s) s" }
        let m = s / 60
        if m < 60 { return "\(m) min" }
        let h = m / 60, rest = m % 60
        if h >= 48 { return "\(h / 24) days" }
        return rest == 0 ? "\(h) h" : "\(h) h \(rest) min"
    }

    static func compact(_ seconds: TimeInterval) -> String {
        let m = Int(max(0, seconds)) / 60
        if m < 1 { return "now" }
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds.rounded(.up)))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func lastSip(_ date: Date, now: Date, calendar: Calendar = .current) -> (when: String, ago: String) {
        let time = date.formatted(date: .omitted, time: .shortened)
        let ago = duration(now.timeIntervalSince(date)) + " ago"
        if calendar.isDate(date, inSameDayAs: now) { return (time, ago) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return ("Yesterday \(time)", ago)
        }
        return (date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " \(time)", ago)
    }

    static func litres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " L"
    }

    static func hour(_ h: Int) -> String {
        var c = DateComponents()
        c.hour = h
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}
