import SwiftUI
import CoasterKit

struct PreferencesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("This Mac") {
                Toggle(isOn: $model.notificationsEnabled) {
                    Text("Show a notification when the coaster reminds me")
                    Text("Handy when the coaster is out of your line of sight")
                }
                if let problem = model.notificationProblem, model.notificationsEnabled {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text("Open Ryvia at login")
                    Text("Starts in the menu bar without opening a window. Keeps the coaster's clock set and your history up to date")
                }
                if let problem = model.launchAtLoginProblem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
                Toggle("Show time since last sip in the menu bar", isOn: $model.showTimeInMenuBar)
            }
            Section("Units") {
                LabeledContent {
                    HStack(spacing: 8) {
                        Text("\(model.drinkSizeML) ml").monospacedDigit()
                        Stepper("One sip is about", value: $model.drinkSizeML, in: 25...500, step: 25)
                            .labelsHidden()
                            .accessibilityValue("\(model.drinkSizeML) millilitres")
                    }
                } label: {
                    Text("One sip is about")
                    Text("The coaster counts lifts, not millilitres. This only turns counts into litres on screen.")
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { model.refreshNotificationStatus() }
    }
}
