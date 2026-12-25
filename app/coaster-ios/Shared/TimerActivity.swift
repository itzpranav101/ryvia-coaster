import ActivityKit
import Foundation

nonisolated struct TimerActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable { var ends: Date; var pausedAt: TimeInterval?; var total: TimeInterval; var ringing: Bool }
    var coaster: UUID
    var name: String
    var hue: UInt8
    var saturation: UInt8 = 230
}

extension TimerActivity.ContentState {
    nonisolated func now(_ stale: Bool) -> Self { var s = self; if stale, pausedAt == nil { s.ringing = true }; return s }
}
