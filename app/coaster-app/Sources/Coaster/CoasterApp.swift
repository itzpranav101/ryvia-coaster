import SwiftUI
import AppKit
@preconcurrency import UserNotifications
import CoasterKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private(set) static var startsInBackground = CommandLine.arguments.contains("--background")

    private var termination: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.startsInBackground { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }
        if !Self.startsInBackground, Self.wasLaunchedAsLoginItem {
            Self.startsInBackground = true
            NSApp.setActivationPolicy(.accessory)
        }
        if Self.startsInBackground {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true {
                    window.close()
                }
            }
        }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        termination = source
    }

    private static var wasLaunchedAsLoginItem: Bool {
        func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == code("oapp") else { return false }
        return event.paramDescriptor(forKeyword: code("prdt"))?.enumCodeValue == code("lgit")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared?.shutdown()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

struct CoasterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Ryvia", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 540)
        }
        .defaultSize(width: 980, height: 660)
        .commands { CoasterCommands(model: model) }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView()
                .environment(model)
        }
    }
}

struct MenuBarLabel: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: model.menuBarSymbol)
            if !model.menuBarTitle.isEmpty { Text(model.menuBarTitle).monospacedDigit() }
        }
        .accessibilityLabel(model.menuBarAccessibilityLabel)
    }
}

struct CoasterCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .sidebar) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { model.section = section }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Divider()
        }
        CommandMenu("Coaster") {
            Button("Remind Me Now") { model.session.send(.testReminder) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!model.session.canRemindNow)
            Button("Undo Last Sip") { model.session.send(.undoLast) }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(!model.session.canUndoLastSip)
            Button("Find My Coaster") { model.session.send(.findMe) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!model.session.isConnected)
            Divider()
            Button("Download History Now") { model.session.syncLog(everything: true) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!model.session.isConnected)
        }
    }
}
