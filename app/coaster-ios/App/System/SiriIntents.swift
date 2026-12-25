import AppIntents
import CoasterKit
import Foundation

nonisolated enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case none, gone, away(String), refused(String)
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .none: "Set up a coaster in the app first."
        case .gone: "That coaster isn\u{2019}t in the app any more."
        case .away(let n): "\(n) is out of reach right now."
        case .refused(let why): "\(why)"
        }
    }
}

struct StartTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start a coaster timer"
    static let description = IntentDescription("Starts a timer that glows on your coaster.")
    @Parameter(title: "Minutes", inclusiveRange: (1, 180)) var minutes: Int
    @Parameter(title: "Coaster") var coaster: CoasterEntity?
    static var parameterSummary: some ParameterSummary { Summary("Start a \(\.$minutes) minute timer on \(\.$coaster)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared, c = try await m.reached(coaster?.id)
        guard await m.startTimer(minutes: minutes, on: c) else { throw SiriError.refused("\(c.name) didn\u{2019}t start the timer. Try again.") }
        return .result(dialog: IntentDialog(stringLiteral: "\(Times.count(minutes, "minute")) on \(c.name)."))
    }
}
struct SwitchCoasterIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch a coaster on or off"
    @Parameter(title: "On") var on: Bool
    @Parameter(title: "Coaster") var coaster: CoasterEntity?
    static var parameterSummary: some ParameterSummary { Summary("Switch \(\.$coaster) on: \(\.$on)") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared, c = try await m.reached(coaster?.id, orRelay: true)
        c.setPower(on)
        let word = on ? "on" : "off"
        switch await m.settled({ c.session.isOn == on }, on: c) {
        case .done: return .result(dialog: IntentDialog(stringLiteral: "\(c.name) is \(word)."))
        case .waiting: return .result(dialog: IntentDialog(stringLiteral: "\(c.name) is offline. It switches \(word) as soon as it\u{2019}s back."))
        case .silent: throw SiriError.refused("\(c.name) didn\u{2019}t answer. Try again.")
        }
    }
}
struct LampIntent: AppIntent {
    static let title: LocalizedStringResource = "Use a coaster as a lamp"
    @Parameter(title: "Lamp on", default: true) var on: Bool
    @Parameter(title: "Coaster") var coaster: CoasterEntity?
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared, c = try await m.reached(coaster?.id, orRelay: true)
        if c.session.isConnected, !c.session.supportsPress { throw SiriError.refused("\(c.name) needs newer software for lamp mode.") }
        c.setLamp(on)
        switch await m.settled({ c.session.isLamp == on }, on: c) {
        case .done: return .result(dialog: IntentDialog(stringLiteral: on ? "\(c.name) is in lamp mode. Drink reminders are off." : c.isOn ? "Lamp mode is off. \(c.name) reminds you to drink again." : "Lamp mode is off. \(c.name) is switched off."))
        case .waiting: return .result(dialog: IntentDialog(stringLiteral: "\(c.name) is offline. It changes as soon as it\u{2019}s back."))
        case .silent: throw SiriError.refused("\(c.name) didn\u{2019}t answer. Try again.")
        }
    }
}
nonisolated extension HandDrink: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Drink"
    static let caseDisplayRepresentations: [HandDrink: DisplayRepresentation] = [.sip: "Extra sip", .glass: "Glass of water", .bottle: "Bottle of water", .coffee: "Coffee", .tea: "Tea", .juice: "Juice", .milk: "Milk", .soft: "Soft drink", .other: "Other drink"]
}
struct AddDrinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a drink"
    static let description = IntentDescription("Adds a drink that your coaster didn\u{2019}t see.")
    @Parameter(title: "Drink", default: .glass) var drink: HandDrink
    @Parameter(title: "Millilitres", description: "Leave it empty for as much as last time.", inclusiveRange: (10, 2000)) var ml: Int?
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$drink)") { \.$ml } }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared
        for _ in 0..<30 { guard m.coasters.contains(where: { $0.reach == .looking }) else { break }; try? await Task.sleep(for: .milliseconds(100)) }
        let e = m.add(drink, ml: ml); m.phone.follow(m)
        return .result(dialog: IntentDialog(stringLiteral: e.kind == .sip ? "Extra sip added. That makes \(Times.count(m.today.total, "sip")) today." : "\(e.name) added, \(e.amount). That makes \(Times.count(m.today.total, "sip")) today."))
    }
}
struct NextSipIntent: AppIntent {
    static let title: LocalizedStringResource = "When is my next sip?"
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = AppModel.shared
        guard let c = m.selected else { throw SiriError.none }
        let count = "You\u{2019}ve had \(Times.count(m.today.total, "sip")) today."
        guard let at = m.nextSip(c) else { return .result(dialog: "\(count) Nothing is due right now.") }
        return .result(dialog: "\(count) The next is due at \(Times.clock(at)).")
    }
}
struct CoasterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartTimerIntent(), phrases: ["Start a timer on \(.applicationName)", "Set a timer on my \(.applicationName)"], shortTitle: "Start a timer", systemImageName: "timer")
        AppShortcut(intent: NextSipIntent(), phrases: ["When is my next sip in \(.applicationName)", "Ask \(.applicationName) about my next sip"], shortTitle: "Next sip", systemImageName: "waterbottle")
        AppShortcut(intent: AddDrinkIntent(), phrases: ["Add a drink in \(.applicationName)", "Add a \(\.$drink) in \(.applicationName)", "Log a \(\.$drink) in \(.applicationName)"], shortTitle: "Add a drink", systemImageName: "plus")
        AppShortcut(intent: SwitchCoasterIntent(), phrases: ["Switch my \(.applicationName)", "Turn my \(.applicationName) on or off"], shortTitle: "On or off", systemImageName: "power")
        AppShortcut(intent: LampIntent(), phrases: ["Use \(.applicationName) as a lamp", "Turn my \(.applicationName) into a lamp"], shortTitle: "Lamp", systemImageName: "lightbulb")
    }
}
