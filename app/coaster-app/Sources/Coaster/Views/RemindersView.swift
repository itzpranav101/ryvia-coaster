import SwiftUI
import CoasterKit

struct RemindersView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        if session.draft == nil, let problem = LinkProblem(session: session, now: model.clock) {
            DisconnectedView(problem: problem)
        } else if let settings = session.draft {
            VStack(spacing: 0) {
                Form {
                    schedule(session, settings)
                    escalation(session, settings)
                    quietHours(session, settings)
                    colour(session, settings)
                    detection(session, settings)
                    Section {
                        Button("Restore Defaults") {
                            session.restoreDefaults()
                            let d = CoasterPress()
                            session.editPress { ($0.isSilent, $0.vibration, $0.chirp, $0.brightness) = (d.isSilent, d.vibration, d.chirp, d.brightness) }
                        }
                            .help("Put every setting on this page back to how the coaster ships")
                    }
                }
                .formStyle(.grouped)
                Divider()
                SaveStatusBar(session: session)
            }
        } else {
            ProgressView("Reading the coaster's settings…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func binding<T>(_ session: CoasterSession, _ value: T, _ set: @escaping (inout CoasterSettings, T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: { new in session.edit { set(&$0, new) } })
    }


    private func schedule(_ session: CoasterSession, _ s: CoasterSettings) -> some View {
        Section {
            LabeledContent {
                HStack {
                    Slider(value: binding(session, Double(s.intervalMin)) { $0.intervalMin = UInt16($1.rounded()) },
                           in: 5...240, step: 5)
                        .frame(minWidth: 180)
                        .accessibilityLabel("Reminder interval")
                        .accessibilityValue(Format.duration(TimeInterval(s.intervalMin) * 60))
                    Text(Format.duration(TimeInterval(s.intervalMin) * 60))
                        .monospacedDigit()
                        .frame(width: 82, alignment: .trailing)
                }
            } label: {
                Text("Remind me after")
                Text("Counted from your last sip")
            }
            LabeledContent {
                HStack(spacing: 8) {
                    Text("\(s.goalSips) sips").monospacedDigit()
                    Stepper("Daily goal", value: binding(session, Int(s.goalSips)) { $0.goalSips = UInt16($1) }, in: 1...60)
                        .labelsHidden()
                        .accessibilityValue("\(s.goalSips) sips")
                }
            } label: {
                Text("Daily goal")
                Text("About \(Format.litres(model.litres(forSips: Int(s.goalSips)))) at \(model.drinkSizeML) ml a sip. The ring fills as you get there.")
            }
        } header: {
            Text("Schedule")
        }
    }

    private func escalation(_ session: CoasterSession, _ s: CoasterSettings) -> some View {
        func toggle(_ flag: Escalation) -> Binding<Bool> {
            binding(session, s.escalate.contains(flag)) { settings, on in
                if on { settings.escalate.insert(flag) } else { settings.escalate.remove(flag) }
            }
        }
        let press = session.press ?? CoasterPress(), isSilent = press.isSilent
        let chirps = isSilent ? "In silent mode a soft vibration instead, after 1 minute and then every 5 minutes" : "Two soft chirps after 1 minute, then one every 5 minutes"
        let isHeard = s.escalate.contains(.buzz) && (isSilent ? press.vibrationForce : press.chirpLoudness) > 0
        let isFelt = s.escalate.contains(.vibrate) && press.vibrationForce > 0
        return Section {
            Toggle(isOn: toggle(.glow)) {
                Label { Text("Glow"); Text("The ring breathes in your colour straight away") } icon: { Image(systemName: "light.max").frame(width: 26) }
            }
            Toggle(isOn: toggle(.buzz)) {
                Label { Text("Chirp"); Text((isSilent ? press.vibration : press.chirp) > 0 ? chirps : "Nothing comes: the \(isSilent ? "vibration strength" : "chirp volume") below is 0%") } icon: { Image(systemName: "speaker.wave.2").frame(width: 26) }
            }
            Toggle(isOn: toggle(.vibrate)) {
                Label { Text("Vibrate"); Text(press.vibration > 0 ? "One short buzz after 2 minutes" : "Nothing comes: the vibration strength below is 0%") } icon: { Image(systemName: "waveform").frame(width: 26) }
            }
            if session.press != nil {
                Toggle(isOn: Binding(get: { isSilent }, set: { on in session.editPress { $0.isSilent = on } })) {
                    Label { Text("Silent mode"); Text("It never chirps, whatever calls. It vibrates instead, at half strength at most") } icon: { Image(systemName: "speaker.slash").frame(width: 26) }
                }
                strength(session, "Vibration strength", isSilent && press.vibration > CoasterPress.silentVibration ? "At most \(CoasterPress.silentVibration)% while silent mode is on" : "Whatever calls: reminders, timers, alarms",
                         "waveform.path", \.vibration, press.vibration, CoasterPress.vibrationRange, tries: .vibration)
                strength(session, "Chirp volume", isSilent ? "It doesn't chirp while silent mode is on" : "Whatever calls: reminders, timers, alarms, Find My Coaster",
                         "speaker.wave.3", \.chirp, press.chirp, CoasterPress.chirpRange, tries: .chirp)
                strength(session, "Brightness", "Everything the ring shows. In a dark room it gets darker by itself as well",
                         "sun.max", \.brightness, press.brightness, CoasterPress.brightnessRange)
            }
        } header: {
            Text("How it reminds you")
        } footer: {
            if !s.escalate.contains(.glow), !isHeard, !isFelt {
                Label("With glow, chirp and vibrate off\(s.escalate.isEmpty ? "" : " or at 0%"), reminders happen silently and invisibly on the coaster.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                Text(session.isCurrentModel == false
                     ? "A reminder stops when you take a sip or tap the coaster's button. Otherwise it starts over every 30 minutes: glow again, chirps a minute later."
                     : "A reminder stops when you take a sip or tap the coaster's button, or after 30 minutes. If you haven't had a sip, it comes back after the time set above.")
            }
        }
    }

    private func strength(_ session: CoasterSession, _ title: String, _ detail: String, _ symbol: String, _ field: WritableKeyPath<CoasterPress, UInt8> & Sendable,
                          _ value: UInt8, _ range: ClosedRange<UInt8>, tries: CoasterFeel? = nil) -> some View {
        LabeledContent {
            HStack {
                Slider(value: Binding(get: { Double(value) }, set: { new in session.editPress { $0[keyPath: field] = UInt8(new.rounded()) } }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 5) { isMoving in
                    if !isMoving, let tries, session.canFeel(tries) { session.send(.feel(tries)) }
                }
                    .frame(minWidth: 180)
                    .accessibilityLabel(title)
                    .accessibilityValue("\(value) percent")
                Text("\(value)%")
                    .monospacedDigit()
                    .frame(width: 82, alignment: .trailing)
            }
        } label: {
            Label { Text(title); Text(detail) } icon: { Image(systemName: symbol).frame(width: 26) }
        }
    }

    private func quietHours(_ session: CoasterSession, _ s: CoasterSettings) -> some View {
        Section {
            Toggle("Quiet hours", isOn: binding(session, s.quietHoursEnabled) { settings, on in
                if on { settings.quietStart = 22; settings.quietEnd = 7 }
                else { settings.quietEnd = settings.quietStart }
            })
            if s.quietHoursEnabled {
                Picker("From", selection: binding(session, Int(s.quietStart)) { settings, hour in
                    settings.quietStart = UInt8(hour)
                    if settings.quietEnd == settings.quietStart { settings.quietEnd = UInt8((hour + 1) % 24) }
                }) {
                    ForEach(0..<24, id: \.self) { Text(Format.hour($0)).tag($0) }
                }
                Picker("Until", selection: binding(session, Int(s.quietEnd)) { settings, hour in
                    settings.quietEnd = UInt8(hour)
                    if settings.quietEnd == settings.quietStart { settings.quietStart = UInt8((hour + 23) % 24) }
                }) {
                    ForEach(0..<24, id: \.self) { Text(Format.hour($0)).tag($0) }
                }
            }
        } footer: {
            Text("No chirps or vibration during quiet hours. The ring still glows.")
        }
    }

    private func colour(_ session: CoasterSession, _ s: CoasterSettings) -> some View {
        Section {
            LabeledContent("Ring colour") {
                HuePresets(selected: s.hue) { hue in session.edit { $0.hue = hue } }
            }
            LabeledContent("Custom") {
                VStack(spacing: 4) {
                    LinearGradient(colors: stride(from: 0, through: 255, by: 15).map { Color.coasterHue(UInt8($0)) },
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6)
                        .clipShape(Capsule())
                        .padding(.horizontal, 8)
                    Slider(value: binding(session, Double(s.hue)) { $0.hue = UInt8($1.rounded()) }, in: 0...255)
                        .accessibilityLabel("Ring colour")
                        .accessibilityValue(HuePresets.nearest(to: s.hue))
                }
                .frame(minWidth: 240)
            }
            LabeledContent {
                Text(model.session.status.map { "\(Int((RingModel.brightness(lux: Double($0.lux)) * 100).rounded()))% now, for a \(CoasterView.light($0.lux).lowercased()) room" } ?? "Automatic")
                    .foregroundStyle(.secondary)
            } label: {
                Text("Room light")
                Text(session.press == nil ? "The coaster sets its brightness from the light in the room; it has no manual setting" : "In a dark room the ring gets darker by itself, whatever brightness is set above")
            }
        } header: {
            Text("Ring")
        }
    }

    private func detection(_ session: CoasterSession, _ s: CoasterSettings) -> some View {
        Section {
            LabeledContent {
                HStack {
                    Slider(value: binding(session, Double(s.minLiftMs) / 1000) { $0.minLiftMs = UInt16(($1 * 1000).rounded()) },
                           in: 0.5...20, step: 0.5)
                        .frame(minWidth: 180)
                        .accessibilityLabel("Shortest lift that counts")
                        .accessibilityValue("\((Double(s.minLiftMs) / 1000).formatted(.number.precision(.fractionLength(1)))) seconds")
                    Text("\((Double(s.minLiftMs) / 1000).formatted(.number.precision(.fractionLength(1)))) s")
                        .monospacedDigit().frame(width: 82, alignment: .trailing)
                }
            } label: {
                Text("Shortest lift that counts")
                Text("Anything quicker is treated as a nudge")
            }
            LabeledContent {
                HStack {
                    Slider(value: binding(session, Double(s.maxLiftMs) / 60000) { $0.maxLiftMs = UInt32(($1 * 60000).rounded()) },
                           in: 1...30, step: 1)
                        .frame(minWidth: 180)
                        .accessibilityLabel("Longest lift that counts")
                        .accessibilityValue("\(s.maxLiftMs / 60000) minute\(s.maxLiftMs / 60000 == 1 ? "" : "s")")
                    Text(Format.duration(TimeInterval(s.maxLiftMs) / 1000))
                        .monospacedDigit().frame(width: 82, alignment: .trailing)
                }
            } label: {
                Text("Longest lift that counts")
                Text("Longer means you took the bottle away: the time to the next reminder restarts, no sip is counted")
            }
        } header: {
            Text("What counts as a sip")
        }
    }
}

struct HuePresets: View {
    static let all: [(String, UInt8)] = [
        ("Aqua", 140), ("Blue", 170), ("Violet", 195), ("Pink", 225),
        ("Red", 0), ("Orange", 18), ("Yellow", 40), ("Green", 85),
    ]

    static func nearest(to hue: UInt8) -> String {
        func distance(_ a: UInt8, _ b: UInt8) -> Int { let d = abs(Int(a) - Int(b)); return min(d, 256 - d) }
        let best = all.min { distance($0.1, hue) < distance($1.1, hue) }
        guard let best else { return "\(hue)" }
        return best.1 == hue ? best.0 : "near \(best.0.lowercased())"
    }

    let selected: UInt8
    let choose: (UInt8) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Self.all, id: \.1) { name, hue in
                Button { choose(hue) } label: {
                    Circle()
                        .fill(Color.coasterHue(hue))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.primary.opacity(selected == hue ? 0.9 : 0), lineWidth: 2).padding(-3))
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected == hue ? .isSelected : [])
            }
        }
    }
}

struct SaveStatusBar: View {
    @Environment(AppModel.self) private var model
    let session: CoasterSession

    private var state: SaveState {
        func rank(_ s: SaveState) -> Int { switch s { case .idle: 0; case .saved: 1; case .pending, .saving: 2; case .failed: 3 } }
        let (a, b) = (session.saveState, session.pressSave)
        if case .saved(let x) = a, case .saved(let y) = b { return .saved(max(x, y)) }
        return rank(b) > rank(a) ? b : a
    }

    var body: some View {
        HStack(spacing: 8) {
            switch state {
            case .idle:
                if session.isConnected {
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    Text("These settings live on the coaster. Changes are sent as you make them.")
                } else {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text("Not connected. Changes are kept on this Mac and sent when the coaster is back.")
                }
            case .pending, .saving:
                ProgressView().controlSize(.small)
                Text("Saving to the coaster…")
            case .saved(let date):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Saved to the coaster at \(date.formatted(date: .omitted, time: .standard))")
            case .failed(let message):
                if message == CoasterSession.notSentYet {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.orange)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                Text(message).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if message == CoasterSession.calibrationChanged {
                    Button("Calibrate…") { model.section = .coaster }
                } else if message != TransportError.overtaken.errorDescription {
                    Button("Try Again") { session.retrySave(); session.flushLight() }
                        .disabled(!session.isConnected)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }
}
