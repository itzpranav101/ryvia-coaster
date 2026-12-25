import SwiftUI
import CoasterKit

struct CoasterView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        Form {
            connection(session)
            picker(session)
            if session.isConnected {
                actions(session)
                if session.isDemo, let sim = session.transport as? SimulatedCoaster { demo(sim, session) }
                reported(session)
            }
            buttonHelp(session)
        }
        .formStyle(.grouped)
    }


    private func connection(_ session: CoasterSession) -> some View {
        Section("Connection") {
            if let problem = LinkProblem(session: session, now: model.clock) {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if problem.showsProgress { ProgressView().controlSize(.small) }
                        else { Image(systemName: problem.symbol).foregroundStyle(.orange) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(problem.title)
                            Text(problem.message).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    LinkProblemButton(problem: problem)
                }
            } else {
                LabeledContent("Status") {
                    Label(session.isDemo ? "Demo coaster running" : "Connected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                if !session.isDemo {
                    LabeledContent("Signal") {
                        HStack(spacing: 8) {
                            SignalBars(rssi: session.rssi)
                            Text(Self.strength(session.rssi))
                        }
                        .help(session.rssi.map { "\($0) dBm" } ?? "Not measured yet")
                    }
                }
                LabeledContent("Clock") {
                    if let error = session.timeSyncError {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else if let at = session.timeSyncedAt {
                        Text("Set from this Mac at \(at.formatted(date: .omitted, time: .shortened))")
                    } else {
                        Text("Setting…")
                    }
                }
            }
            SessionNotices(session: session)
        }
    }

    static func strength(_ rssi: Int?) -> String {
        guard let rssi else { return "Measuring…" }
        switch rssi {
        case (-60)...: return "Strong"
        case (-75)...: return "OK"
        default: return "Weak"
        }
    }

    private func picker(_ session: CoasterSession) -> some View {
        Section {
            deviceRow(title: "Demo coaster", subtitle: "A simulated coaster inside the app, with made-up sips. Nothing to plug in.",
                      symbol: "wand.and.stars", selected: model.choice == .demo) { model.selectDemo() }
            if let id = model.selectedBluetoothID, !model.discovered.contains(where: { $0.id == id }) {
                deviceRow(title: session.name, subtitle: "Your coaster. Reconnects automatically; click to reconnect now.",
                          symbol: "circle.dotted.circle", selected: true) { model.reconnect() }
            }
            ForEach(model.discovered) { coaster in
                deviceRow(title: coaster.name, subtitle: "Nearby, signal \(Self.strength(coaster.rssi).lowercased())",
                          symbol: "circle.dotted.circle", selected: model.selectedBluetoothID == coaster.id) {
                    model.select(coaster)
                }
            }
            HStack {
                if model.isScanning {
                    ProgressView().controlSize(.small)
                    Text(model.discovered.isEmpty ? "Looking for coasters nearby…" : "Still looking…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop") { model.stopScan() }
                } else {
                    scanProblem
                    Spacer()
                    Button("Look for Coasters") { model.scan() }
                        .help("Search for real coasters over Bluetooth. macOS may ask for permission the first time.")
                }
            }
        } header: {
            Text("Which coaster")
        } footer: {
            Text("A coaster shows up here whenever it is powered and not connected to another device. If it doesn't, hold its button for 3 seconds: a blue light runs round the ring and it announces itself again. macOS asks to pair the first time you change a setting or use an action; click Connect.")
        }
    }

    @ViewBuilder
    private var scanProblem: some View {
        switch model.bluetoothAvailability {
        case .bluetoothOff:
            Label("Bluetooth is off", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Button(LinkProblem.Action.openBluetoothSettings.title) { model.perform(.openBluetoothSettings) }
        case .unauthorized:
            Label("Ryvia isn't allowed to use Bluetooth", systemImage: "hand.raised").foregroundStyle(.orange)
            Button(LinkProblem.Action.openPrivacySettings.title) { model.perform(.openPrivacySettings) }
        case .unsupported: Label("This Mac has no Bluetooth LE", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        default: EmptyView()
        }
    }

    private func deviceRow(title: String, subtitle: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 22).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }


    private func actions(_ session: CoasterSession) -> some View {
        let press = session.press ?? CoasterPress(), isSilent = press.isSilent
        let mute = (isSilent ? press.vibrationForce : press.chirpLoudness) == 0
        return Section {
            if session.calibrationOutOfStep {
                NoticeBar(symbol: "scope", text: "The coaster's calibration changed outside the app, so the app's copy is out of date. Run Calibrate Empty and Calibrate with Bottle On here to bring them back in line; until then settings changes are held back.")
            }
            controlRow(session, .testReminder, title: "Remind Me Now", symbol: "bell.and.waves.left.and.right",
                       detail: session.canRemindNow || session.controlStates[.testReminder] == .running
                           ? "Starts a real reminder: glow at once\(mute ? "" : isSilent ? ", vibration after a minute" : ", chirps after a minute"). Tap the coaster's button to stop it."
                           : session.remindNowHelp + ".",
                       button: "Remind", disabled: !session.canRemindNow)
            controlRow(session, .findMe, title: "Find My Coaster", symbol: "speaker.wave.3",
                       detail: mute ? "It can't: the \(isSilent ? "vibration strength" : "chirp volume") on the Reminders page is 0%." : isSilent ? "Three short vibrations, as it is in silent mode." : "Three short beeps, so you can tell which one is yours.",
                       sentNote: "Sent. The coaster doesn't report back whether it \(isSilent ? "vibrated" : "beeped").", button: isSilent ? "Vibrate" : "Beep", disabled: mute)
            controlRow(session, .calibrateEmpty, title: "Calibrate Empty", symbol: "circle.dashed",
                       detail: "Take everything off the coaster first. The light blinks white twice. Then calibrate with the bottle on.",
                       runningNote: calibrating, button: "Calibrate",
                       disabled: session.controlStates[.calibrateWithBottle] == .running)
            controlRow(session, .calibrateWithBottle, title: "Calibrate with Bottle On", symbol: "waterbottle",
                       detail: "Put your bottle on the coaster first and leave it still. The light blinks green twice when it has learned it.",
                       runningNote: calibrating, button: "Calibrate",
                       disabled: session.controlStates[.calibrateEmpty] == .running)
            controlRow(session, .undoLast, title: "Undo Last Sip", symbol: "arrow.uturn.backward",
                       detail: "Takes one off today's count.", button: "Undo",
                       disabled: !session.canUndoLastSip)
        } header: {
            Text("Actions")
        }
    }

    private let calibrating = "Measuring. Keep your hands off the coaster until it blinks; in bright sunlight this can take 10 seconds."

    private func controlRow(_ session: CoasterSession, _ opcode: ControlOpcode, title: String, symbol: String,
                            detail: String, runningNote: String? = nil, sentNote: String? = nil, button: String, disabled: Bool = false) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                switch session.controlStates[opcode] {
                case .running: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Done, confirmed by the coaster")
                case .sent: Image(systemName: "paperplane.fill").foregroundStyle(.secondary).accessibilityLabel("Sent")
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityLabel("Failed")
                case .none: EmptyView()
                }
                Button(button) { session.send(opcode) }
                    .disabled(disabled || session.controlStates[opcode] == .running)
                    .accessibilityLabel(title)
            }
        } label: {
            Label {
                Text(title)
                if case .failed(let message) = session.controlStates[opcode] {
                    Text(message).foregroundStyle(.red)
                } else if session.controlStates[opcode] == .running, let runningNote {
                    Text(runningNote)
                } else if case .sent = session.controlStates[opcode], let sentNote {
                    Text(sentNote)
                } else {
                    Text(detail)
                }
            } icon: {
                Image(systemName: symbol).frame(width: 26)
            }
        }
    }

    private func demo(_ sim: SimulatedCoaster, _ session: CoasterSession) -> some View {
        Section {
            LabeledContent {
                Button("Take a Sip") { sim.takeSip() }
                    .disabled(session.status?.bottle == .lifted || session.status?.mode == .away)
            } label: {
                Label { Text("Lift the bottle"); Text("Lifts it for 4 seconds and puts it back. The count goes up when it is back down") }
                    icon: { Image(systemName: "hand.raised").frame(width: 26) }
            }
            LabeledContent {
                Button("Tap Button") { sim.pressButton() }
            } label: {
                Label { Text("Tap the coaster's button"); Text("\(tapSwitches(session)). While it reminds you, a tap stops that") }
                    icon: { Image(systemName: "button.programmable").frame(width: 26) }
            }
        } header: {
            Text("Demo controls")
        } footer: {
            Text("The demo coaster also takes made-up sips by itself every 6 to 22 minutes, and sometimes waits for a reminder first. Its beeps are played as Mac sounds only while this window is open in front of you.")
        }
    }


    private func reported(_ session: CoasterSession) -> some View {
        Section {
            if let status = session.status {
                LabeledContent {
                    switch status.bottle {
                    case .on: Text("Bottle detected")
                    case .lifted: Text("Nothing on the coaster")
                    case .unknown: Text(status.calibrated ? "Not seen yet" : "Not calibrated").foregroundStyle(.orange)
                    }
                } label: {
                    Text("Bottle sensor")
                    Text(sensorCaption(session, status)).monospacedDigit()
                }
                LabeledContent {
                    Text(Self.light(status.lux))
                } label: {
                    Text("Room light")
                    Text("The ring gets darker in a dark room. Rough reading: \(status.lux)").monospacedDigit()
                }
                LabeledContent("Calibrated") {
                    Label(status.calibrated ? "Yes" : "No", systemImage: status.calibrated ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(status.calibrated ? .green : .orange)
                }
                LabeledContent("Coaster's clock") {
                    if status.clockIsSet {
                        Text(Date(timeIntervalSince1970: TimeInterval(status.unixTime)).formatted(date: .abbreviated, time: .standard))
                    } else {
                        Text("Not set").foregroundStyle(.orange)
                    }
                }
                LabeledContent("Sips in its log", value: "\(status.logCount) of \(CoasterProtocol.logCapacity)")
            } else {
                Text("Waiting for the first report…").foregroundStyle(.secondary)
            }
        } header: {
            Text("Reported by the coaster")
        } footer: {
            Text("Updated every 5 seconds. This firmware doesn't report a version number.")
        }
    }

    private func sensorCaption(_ session: CoasterSession, _ status: CoasterStatus) -> String {
        var text = "Reading \(status.prox.formatted())"
        if let s = session.deviceSettings, s.psEmpty > 0 || s.psBottle > 0 {
            text += "; calibrated at \(s.psEmpty.formatted()) empty, \(s.psBottle.formatted()) with bottle"
        }
        return text
    }

    static func light(_ lux: UInt16) -> String {
        switch lux {
        case ..<10: return "Dark"
        case ..<80: return "Dim"
        case ..<500: return "Normal"
        default: return "Bright"
        }
    }

    private func tapSwitches(_ session: CoasterSession) -> String {
        session.press?.action == .lamp ? "Switches between at desk and lamp" : "Switches between at desk and away"
    }

    private func buttonHelp(_ session: CoasterSession) -> some View {
        Section("The button on the coaster") {
            if session.isCurrentModel == false {
                LabeledContent("Tap", value: "Switches between at desk and away; stops a reminder")
                LabeledContent("Hold 3 seconds", value: "A blue light runs round the ring; the coaster announces itself again")
                LabeledContent {
                    Text("Recalibrates the empty coaster")
                } label: {
                    Text("Hold 10 seconds")
                    Text("The app can't see this on an older coaster. Until it is unplugged and plugged in again, the next settings change from the app puts the previous calibration back. Use Calibrate Empty above instead.")
                }
            } else {
                LabeledContent("Tap", value: "\(tapSwitches(session)); stops a reminder")
                LabeledContent("Hold 3 seconds", value: "A blue light runs round the ring; the coaster announces itself again")
                LabeledContent {
                    Text("Recalibrates")
                } label: {
                    Text("Hold 10 seconds")
                    Text("Take the bottle off first. When the light has blinked white, put the bottle on and leave it still until it blinks green.")
                }
            }
        }
    }
}
