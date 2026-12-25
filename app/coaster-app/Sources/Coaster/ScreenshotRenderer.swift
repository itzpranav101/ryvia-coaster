import SwiftUI
import AppKit
import CoasterKit

@MainActor
enum ScreenshotRenderer {
    static func run(folder: URL) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("coaster-screenshots-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("Can't create \(folder.path): \(error.localizedDescription)\n".utf8))
            exit(1)
        }

        let model = AppModel(storageDirectory: scratch, forceDemo: true, silent: true)
        spin(2.0)

        var failures = 0
        func shoot(_ name: String, dark: Bool, size: NSSize, _ view: some View) {
            let url = folder.appendingPathComponent(name + ".png")
            if render(view.environment(model), size: size, dark: dark, to: url) {
                print("wrote \(url.path)")
            } else {
                failures += 1
                FileHandle.standardError.write(Data("failed \(url.path)\n".utf8))
            }
        }

        let window = NSSize(width: 980, height: 660)
        let smallest = NSSize(width: 820, height: 540)
        let panel = NSSize(width: 300, height: 330)
        for section in AppSection.allCases {
            model.section = section
            shoot(section.rawValue, dark: true, size: window, WindowStandIn())
            shoot(section.rawValue + "-light", dark: false, size: window, WindowStandIn())
        }
        model.section = .today
        shoot("today-smallest-window", dark: true, size: smallest, WindowStandIn())
        model.section = .coaster
        shoot("coaster-tall", dark: true, size: NSSize(width: 980, height: 1500), WindowStandIn())
        shoot("menubar", dark: true, size: panel, MenuBarView())
        shoot("menubar-light", dark: false, size: panel, MenuBarView())
        shoot("settings", dark: true, size: NSSize(width: 480, height: 360), PreferencesView())

        model.session.stop()
        spin(0.3)
        model.section = .reminders
        shoot("reminders-disconnected", dark: true, size: window, WindowStandIn())

        func real(_ state: LinkState, sipsToday: Int = 0, hold: Bool = false, current: Bool = true) -> AppModel {
            let link = PreviewTransport(state: state, current: current)
            link.holdsEncryptedWrites = hold
            let history = HistoryStore(fileURL: nil)
            if sipsToday > 0 {
                let now = Date()
                let start = Calendar.current.startOfDay(for: now)
                let span = max(600, now.timeIntervalSince(start) - 4500)
                var entries: [LogEntry] = []
                for i in 0..<sipsToday {
                    let offset: Double = span * Double(i + 1) / Double(sipsToday)
                    let t: Double = start.timeIntervalSince1970 + offset
                    entries.append(LogEntry(t: UInt32(t.rounded()), liftMs: UInt16(3000 + i * 400)))
                }
                history.merge(entries)
            }
            let m = AppModel(storageDirectory: scratch, silent: true, preview: link, previewHistory: history)
            spin(0.2)
            return m
        }
        func shootReal(_ name: String, _ m: AppModel, section: AppSection = .today, size: NSSize? = nil) {
            m.section = section
            let url = folder.appendingPathComponent(name + ".png")
            if render(WindowStandIn().environment(m), size: size ?? window, dark: true, to: url) { print("wrote \(url.path)") }
            else { failures += 1 }
        }
        let states: [(String, LinkState)] = [
            ("state-searching", .scanning),
            ("state-connecting", .connecting),
            ("state-bluetooth-off", .bluetoothOff),
            ("state-no-permission", .unauthorized),
            ("state-failed", .failed(TransportError.pairingRemoved.errorDescription ?? "")),
        ]
        for (name, state) in states {
            shootReal(name, real(state))
        }
        let offline = real(.bluetoothOff, sipsToday: 6)
        shootReal("today-offline", offline)
        shootReal("history-offline", offline, section: .history)
        offline.setPreview(bluetoothAvailability: .bluetoothOff)
        shootReal("coaster-bluetooth-off", offline, section: .coaster)
        let offlinePanel = folder.appendingPathComponent("menubar-offline.png")
        if render(MenuBarView().environment(offline), size: panel, dark: true, to: offlinePanel) { print("wrote \(offlinePanel.path)") }
        else { failures += 1 }

        let stopped = real(.connected, sipsToday: 3)
        stopped.session.stop()
        shootReal("state-not-connected", stopped, section: .reminders)

        shootReal("coaster-old", real(.connected, sipsToday: 5, current: false), section: .coaster, size: NSSize(width: 980, height: 1300))

        let pairing = real(.connected, sipsToday: 7, hold: true)
        pairing.session.send(.findMe)
        spin(3.3)
        shootReal("state-pairing", pairing)
        shootReal("state-pairing-coaster", pairing, section: .coaster)

        try? FileManager.default.removeItem(at: folder.appendingPathComponent("today-disconnected.png"))
        try? FileManager.default.removeItem(at: scratch)
        exit(failures == 0 ? 0 : 1)
    }

    private static func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private static func render(_ view: some View, size: NSSize, dark: Bool, to url: URL) -> Bool {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        spin(0.6)
        host.layoutSubtreeIfNeeded()

        window.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            appearance?.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: host.bounds.size).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        window.close()
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: url)) != nil
    }
}

private struct WindowStandIn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(AppSection.allCases) { section in
                    Label(section.title, systemImage: section.symbol)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(section == model.section ? Color.primary.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.top, 52)
            .safeAreaInset(edge: .bottom, spacing: 0) { SidebarFooter() }
            .frame(width: 190)
            .background(Color.primary.opacity(0.04))
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Text(model.section.title).font(.headline)
                    Spacer()
                    Image(systemName: "bell.and.waves.left.and.right").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .frame(height: 52)
                Divider()
                SectionDetail(section: model.section)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
