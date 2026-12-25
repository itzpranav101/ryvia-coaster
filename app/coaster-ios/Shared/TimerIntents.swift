import ActivityKit
import AppIntents
import Foundation

nonisolated enum IntentBridge {
    enum Action: Sendable { case addFive(UUID), stop(UUID), pause(UUID), resume(UUID) }
    @MainActor static var run: (@MainActor (Action) async -> Void)?
    @MainActor static func act(_ a: Action) async { await run?(a) }
}
struct AddFiveIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add five minutes"
    static let isDiscoverable = false
    @Parameter(title: "Coaster") var coaster: String
    init() {}
    init(_ id: UUID) { coaster = id.uuidString }
    func perform() async throws -> some IntentResult { if let id = UUID(uuidString: coaster) { await IntentBridge.act(.addFive(id)) }; return .result() }
}
struct StopTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the timer"
    static let isDiscoverable = false
    @Parameter(title: "Coaster") var coaster: String
    init() {}
    init(_ id: UUID) { coaster = id.uuidString }
    func perform() async throws -> some IntentResult { if let id = UUID(uuidString: coaster) { await IntentBridge.act(.stop(id)) }; return .result() }
}
struct PauseTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume"
    static let isDiscoverable = false
    @Parameter(title: "Coaster") var coaster: String
    @Parameter(title: "Paused") var paused: Bool
    init() {}
    init(_ id: UUID, paused: Bool) { coaster = id.uuidString; self.paused = paused }
    func perform() async throws -> some IntentResult { if let id = UUID(uuidString: coaster) { await IntentBridge.act(paused ? .resume(id) : .pause(id)) }; return .result() }
}
