import ActivityKit
import AlarmKit
import Foundation
import SwiftUI

final class PhoneAlarm {
    nonisolated struct Info: AlarmMetadata {}
    private struct Set: Codable { var alarm: UUID; var at: Date }
    private var sets: [String: Set] {
        get { UserDefaults.standard.data(forKey: "phoneAlarms").flatMap { try? JSONDecoder().decode([String: Set].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "phoneAlarms") }
    }

    func ask() async -> Bool { ((try? await AlarmManager.shared.requestAuthorization()) ?? .denied) == .authorized }
    var allowed: Bool? { switch AlarmManager.shared.authorizationState { case .authorized: true; case .denied: false; default: nil } }
    var isAllowed: Bool { AlarmManager.shared.authorizationState == .authorized }

    func ring(for coaster: UUID, at date: Date, name: String, hue: UInt8) {
        let key = coaster.uuidString
        if let old = sets[key], abs(old.at.timeIntervalSince(date)) < 3 { return }
        clear(coaster)
        guard isAllowed, date.timeIntervalSinceNow > 1 else { return }
        let new = UUID(); sets[key] = Set(alarm: new, at: date)
        let alert = AlarmPresentation.Alert(title: "Time\u{2019}s up on \(name)", stopButton: AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark"))
        let looks = AlarmAttributes<Info>(presentation: AlarmPresentation(alert: alert), tintColor: Hue.ink(hue))
        Task { [weak self] in
            do { _ = try await AlarmManager.shared.schedule(id: new, configuration: .alarm(schedule: .fixed(date), attributes: looks, stopIntent: StopTimerIntent(coaster))) }
            catch { if self?.sets[key]?.alarm == new { self?.sets[key] = nil } }
            if self?.sets[key]?.alarm != new { try? AlarmManager.shared.cancel(id: new) }
        }
    }
    func clear(_ coaster: UUID) {
        guard let old = sets[coaster.uuidString] else { return }
        sets[coaster.uuidString] = nil
        try? AlarmManager.shared.stop(id: old.alarm); try? AlarmManager.shared.cancel(id: old.alarm)
    }
    func keep(only ids: [UUID]) { for k in sets.keys where !ids.map(\.uuidString).contains(k) { if let id = UUID(uuidString: k) { clear(id) } } }
}
