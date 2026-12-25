import CoasterKit
import SwiftUI

struct SetupPages: View {
    @Environment(AppModel.self) private var model
    @Environment(\.ink) private var ink
    @Environment(\.dynamicTypeSize) private var size
    @State private var top: CGFloat = 999

    var body: some View {
        let s = model.setup, covered = s.isTyping && top < 226
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if s.canGoBack { Button { s.back() } label: { Image(systemName: "chevron.left") }.buttonStyle(RoundButton()).accessibilityLabel("Back") }
                Spacer()
            }
            .frame(height: 48).padding(.top, 8)
            GeometryReader { g in ScrollView { VStack(alignment: .leading, spacing: 0) {
            Color.clear.contentShape(.rect).onTapGesture { s.pressOnScreen() }
                .accessibilityElement().accessibilityLabel("Press the coaster\u{2019}s button").accessibilityAddTraits(.isButton).accessibilityAction { s.pressOnScreen() }
                .accessibilityHidden(!(s.isDemo && (s.step == .wifiButton || s.step == .relayButton)))
            page(s).onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top = $0 }.id(key(s.step)).transition(.turn)
            }.frame(minHeight: g.size.height) }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).scrollClipDisabled() }
        }
        .padding(.horizontal, 28).padding(.bottom, 20)
        .steps(place(s.step), as: \.travel)
        .background { (ink.night ? Color.black : .white).opacity(covered || size.isAccessibilitySize && s.step != .wifiButton && s.step != .relayButton ? 0.92 : 0).animation(.settle, value: covered).ignoresSafeArea().allowsHitTesting(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in s.isTyping = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in s.isTyping = false }
    }
    private func key(_ s: SetupModel.Step) -> String { switch s { case .wifiPassword: "password"; default: "\(s)" } }
    private func place(_ s: SetupModel.Step) -> Int {
        switch s {
        case .welcome: 0; case .often: 1; case .search: 2; case .connecting: 3; case .name: 4; case .empty: 5; case .bottle: 6; case .rhythm: 7
        case .wifiOffer: 8; case .wifiPick: 9; case .wifiPassword: 10; case .wifiButton: 11; case .wifiJoining: 12; case .wifiFailed: 13
        case .relayOffer: 14; case .relayHow: 15; case .relayDetails: 16; case .relayChecking, .relayButton: 17; case .relayFailed: 18; case .done: 19
        }
    }

    @ViewBuilder private func page(_ s: SetupModel) -> some View {
        switch s.step {
        case .welcome:
            Page("Meet Ryvia", "The coaster that glows when it\u{2019}s time for a sip, keeps your timers, and lights your desk the way you like.") {
                Button("Set up my coaster") { s.start(demo: false) }.buttonStyle(SolidButton())
                Button("Try the demo") { s.start(demo: true) }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity)
            }
        case .often:
            Page("How often should it ring?", "It glows, chirps and buzzes when it\u{2019}s time for a sip. You can change this at any time.") {
                HStack(spacing: Measure.gap) { ForEach(SetupModel.oftens, id: \.self) { m in
                    Button { s.choose(often: m) } label: {
                        VStack(spacing: 2) {
                            Text(m < 60 ? "\(m)" : "\(m / 60)").font(.system(size: 28, weight: .light).width(.expanded))
                            Text(m < 60 ? "min" : m == 60 ? "hour" : "hours").font(.system(.footnote, weight: .medium)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        }
                        .frame(height: 84)
                    }
                    .buttonStyle(PaneButton(chosen: s.often == m)).accessibilityLabel("Every " + (m < 60 ? "\(m) minutes" : m == 60 ? "hour" : "2 hours")).accessibilityAddTraits(s.often == m ? .isSelected : [])
                } }
                Button("Continue") { s.oftenDone() }.buttonStyle(SolidButton()).padding(.top, 4)
            }
        case .search: search(s)
        case .connecting: Page("Connecting", "If your iPhone asks to pair, tap Pair.") { EmptyView() }
        case .name: NamePage(setup: s)
        case .empty:
            Page("Take everything off it", "The coaster learns what it looks like without a bottle. Keep your hand away for a moment.", trouble: s.trouble) {
                Button(s.isMeasuring ? "Measuring" : "It\u{2019}s empty") { s.teach(bottle: false) }.buttonStyle(SolidButton()).disabled(s.isMeasuring)
                if !s.isShort { Button("Do this later") { s.skipTeaching() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
            }
        case .bottle: Page("Now put your bottle on", "Stand it in the middle, the way you normally would.", trouble: s.trouble) { Button(s.isMeasuring ? "Measuring" : "It\u{2019}s on") { s.teach(bottle: true) }.buttonStyle(SolidButton()).disabled(s.isMeasuring) }
        case .rhythm: rhythm(s)
        case .wifiOffer:
            Page("Reach it from anywhere", "On Wi\u{2011}Fi you can switch the coaster at the office off from your sofa. Bluetooth keeps working without it.") {
                Button("Set up Wi\u{2011}Fi") { s.wantWiFi() }.buttonStyle(SolidButton())
                Button("Not now") { s.later() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity)
            }
        case .wifiPick: networks(s)
        case .wifiPassword(let n): PasswordPage(setup: s, network: n)
        case .wifiButton, .relayButton: Page("Press the button on your coaster", s.isDemo ? "In the demo, tap the coaster on your screen. A real one waits a minute for its button, so nobody else can change its Wi\u{2011}Fi." : "It glows white beside its button and waits for a minute. That way nobody but you can change its Wi\u{2011}Fi.") { EmptyView() }
        case .wifiJoining: Page("Joining", "The ring fills while the coaster connects.") { EmptyView() }
        case .wifiFailed(let why): Page("It isn\u{2019}t connected yet", why) { Button("Choose the network again") { s.wantWiFi() }.buttonStyle(SolidButton()) }
        case .relayOffer:
            Page("It\u{2019}s on your Wi\u{2011}Fi", model.relay == nil ? "One more step to reach it when you\u{2019}re away. Your iPhone and your coaster need a free mailbox on the internet to leave each other messages. They are sealed, so the mailbox can\u{2019}t read them." : model.hasSharedMailbox ? "One more step to reach it when you\u{2019}re away. There is nothing to sign up for, and what you send is sealed: only your iPhone and your coaster can read it." : "Your mailbox is already set up. Connect this coaster to it too?") {
                Button(model.relay == nil ? "Get a free mailbox" : "Connect it") { s.wantRelay() }.buttonStyle(SolidButton())
                if model.relay != nil, !s.isDemo { Button("Use another mailbox") { s.otherMailbox() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
                if model.couldShareMailbox { Button("Use the app\u{2019}s mailbox") { s.sharedMailbox() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
                if s.isShort { Button("Use another Wi\u{2011}Fi") { s.wantWiFi() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
                Button("Not now") { s.later() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity)
            }
        case .relayHow:
            Page("Three things to do, about five minutes", "Once, for all your coasters.") {
                VStack(alignment: .leading, spacing: 14) {
                    HowStep(1, "Make a free account at HiveMQ Cloud and create the free cluster.")
                    HowStep(2, "Open Manage Cluster, then Access Management. Add a user name and a password that may publish and subscribe.")
                    HowStep(3, "Copy the cluster\u{2019}s address. It ends in .hivemq.cloud.")
                }
                .padding(.bottom, 8)
                if let u = URL(string: "https://console.hivemq.cloud") { Link("Open HiveMQ Cloud", destination: u).buttonStyle(SolidButton()) }
                Button("I have all three") { s.haveMailbox() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity)
            }
        case .relayDetails: RelayPage(setup: s)
        case .relayChecking: Page("Checking your mailbox", "This takes a few seconds.") { EmptyView() }
        case .relayFailed(let why): Page("The mailbox isn\u{2019}t connected yet", why) { Button("Try again") { s.back() }.buttonStyle(SolidButton()); if model.relay != nil, !s.isDemo { Button("Use another mailbox") { s.otherMailbox() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
                if model.couldShareMailbox { Button("Use the app\u{2019}s mailbox") { s.sharedMailbox() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
            Button("Not now") { s.later() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
        case .done: Page("\(s.coaster?.name ?? "Your coaster") is ready", s.isShort ? "Everything is saved on the coaster itself." : "Put your bottle on it. It glows when it\u{2019}s time to drink.") { Button("Done") { s.finish() }.buttonStyle(SolidButton()) }
        }
    }

    private func search(_ s: SetupModel) -> some View {
        let scanner = model.scanner, found = s.found
        let off = scanner.availability == .bluetoothOff, denied = scanner.availability == .unauthorized
        return Page(off ? "Bluetooth is off" : denied ? "Bluetooth isn\u{2019}t allowed" : found.isEmpty ? "Plug in your coaster" : found.count == 1 ? "Found your coaster" : "Which one is it?",
                    off ? "Switch it on in Control Center." : denied ? "Allow it for Ryvia in Settings, then come back." : found.isEmpty ? "Any USB\u{2011}C charger will do. Keep your iPhone near it." : found.count == 1 ? "Tap it to connect." : "The closest one is first.", trouble: s.trouble) {
            ForEach(Array(found.sorted { $0.rssi > $1.rssi }.prefix(4).enumerated()), id: \.element.id) { i, n in
                Button { s.choose(n) } label: { HStack { Text(n.name); Spacer(); Text(n.rssi > -55 ? "Right here" : n.rssi > -75 ? "Close by" : "Further away").foregroundStyle(ink.soft) } }.buttonStyle(GlassButton(wide: true)).padding(.horizontal, 4)
                    .arrive(i).transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            if denied { Button("Open Settings") { openSettings() }.buttonStyle(SolidButton()) }
            if found.isEmpty, !denied, !s.isAdding { Button("Try the demo") { model.startDemo() }.buttonStyle(WordButton()).font(.strong).foregroundStyle(ink.full).frame(maxWidth: .infinity) }
        }
        .animation(.settle, value: found)
        .onChange(of: scanner.availability) { if s.step == .search, scanner.availability != .bluetoothOff, scanner.availability != .unauthorized { s.look() } }
    }

    private func rhythm(_ s: SetupModel) -> some View {
        @Bindable var m = model
        return Page("When should it remind you?", "Outside these hours it only glows, without a sound.") {
            VStack(spacing: 14) {
                TimeRow(title: "My day starts", minute: $m.preferences.wakeMinute)
                TimeRow(title: "My day ends", minute: $m.preferences.sleepMinute)
                if let c = s.coaster, let d = c.session.draft {
                    StepRow(title: "Remind me after", value: Binding(get: { Int(d.intervalMin) }, set: { v in c.session.edit { $0.intervalMin = UInt16(v) } }), steps: [15, 20, 25, 30, 40, 45, 50, 60, 75, 90, 120], words: { Times.span(minutes: $0) })
                    StepRow(title: "Goal for the day", value: Binding(get: { model.goal }, set: { model.setGoal($0) }), steps: Array(1...40), words: { Times.count($0, "sip") })
                }
                PhoneRemindersRow().padding(.top, 12)
            }
            Button("Continue") { s.rhythmDone() }.buttonStyle(SolidButton()).padding(.top, 16)
        }
    }

    private func networks(_ s: SetupModel) -> some View {
        Page(s.networks.isEmpty ? (s.isScanning ? "Looking for Wi\u{2011}Fi" : "No Wi\u{2011}Fi found") : "Choose your Wi\u{2011}Fi", s.networks.isEmpty ? "Your coaster is looking around from where it stands." : "This is what your coaster can hear.", trouble: s.trouble) {
            ScrollView {
                if !s.networks.isEmpty { VStack(spacing: 0) {
                    ForEach(Array(s.networks.enumerated()), id: \.element.id) { i, n in
                        Button { s.pick(n) } label: {
                            HStack(spacing: 12) {
                                Text(n.ssid).foregroundStyle(ink.full).lineLimit(1); Spacer()
                                if n.needsPassword { Image(systemName: "lock.fill").font(.footnote).foregroundStyle(ink.faint) }
                                Image(systemName: "wifi", variableValue: Double(max(0.15, min(1, Double(n.rssi + 90) / 40)))).foregroundStyle(ink.full)
                            }
                            .font(.label).frame(minHeight: 50).contentShape(.rect)
                        }
                        .buttonStyle(WordButton()).accessibilityLabel("\(n.ssid), \(n.rssi > -60 ? "strong" : n.rssi > -75 ? "fair" : "weak") signal")
                        .arrive(min(i, 5)).transition(.opacity)
                    }
                }
                .animation(.settle, value: s.networks).once().transition(.asymmetric(insertion: .identity, removal: .opacity)) }
            }
            .frame(maxHeight: 260).scrollBounceBehavior(.basedOnSize)
            Button("Look again") { Touch.tick(); s.scanWiFi() }.buttonStyle(GlassButton(wide: true)).disabled(s.isScanning).opacity(s.isScanning ? 0.5 : 1)
        }
    }
}

private struct Page<Content: View>: View {
    let title: String, text: String?, trouble: String?
    let content: Content
    @Environment(\.ink) private var ink
    init(_ title: String, _ text: String?, trouble: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.text = text; self.trouble = trouble; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(.title, weight: .light).width(.expanded)).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).arrive(0)
            if let text { Text(text).font(.label).foregroundStyle(ink.soft).fixedSize(horizontal: false, vertical: true).arrive(1) }
            if let trouble { Text(trouble).font(.label).fontWeight(.medium).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
            VStack(spacing: 12) { content }.padding(.top, 14).later().arrive(2, quiet: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).animation(.settle, value: trouble)
    }
}

private struct NamePage: View {
    let setup: SetupModel
    @Environment(\.ink) private var ink
    @State private var name = ""
    private static let ideas = ["Office", "Home", "Bedroom", "Studio"]
    var body: some View {
        Page("Name your coaster", "Each coaster has its own name, light and reminders.") {
            Entry(title: "Name", text: $name, words: true, done: { setup.named(name) })
            HStack(spacing: 8) { ForEach(Self.ideas, id: \.self) { n in Button(n) { Touch.tick(); name = n }.buttonStyle(GlassButton(chosen: name == n, wide: true)) } }
            if let c = setup.coaster { HueStrip(hue: Binding(get: { c.record.hue }, set: { c.record.hue = $0 })) }
            Button("Continue") { setup.named(name) }.buttonStyle(SolidButton()).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { name = setup.coaster?.name ?? "" }
    }
}
private struct PasswordPage: View {
    @Bindable var setup: SetupModel
    let network: NetworkFound
    @FocusState private var typing: Bool
    var body: some View {
        Page(network.ssid, "It goes straight to your coaster over Bluetooth and is kept only there.", trouble: setup.trouble) {
            Entry(title: "Wi\u{2011}Fi password", text: $setup.password, secret: true, done: go).focused($typing)
            Button("Connect") { go() }.buttonStyle(SolidButton()).disabled(setup.password.utf8.count < 8)
        }
        .onAppear { typing = true }
    }
    private func go() { guard setup.password.utf8.count >= 8 else { return }; typing = false; setup.join(network.ssid, setup.password) }
}
private struct RelayPage: View {
    @Bindable var setup: SetupModel
    var body: some View {
        Page("Your mailbox", "Copy these three from your HiveMQ Cloud account.", trouble: setup.trouble) {
            Entry(title: "Cluster address", text: $setup.relayHost, keyboard: .URL)
            Entry(title: "User name", text: $setup.relayUser)
            Entry(title: "Password", text: $setup.relayPassword, secret: true, done: { setup.checkRelay() })
            Button("Connect") { setup.checkRelay() }.buttonStyle(SolidButton()).disabled(setup.relayHost.isEmpty || setup.relayUser.isEmpty || setup.relayPassword.isEmpty)
        }
    }
}
private struct HowStep: View {
    let n: Int, text: String
    @Environment(\.ink) private var ink
    init(_ n: Int, _ t: String) { self.n = n; text = t }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(n)").font(.figure).foregroundStyle(ink.full).frame(minWidth: 22, alignment: .leading)
            Text(text).font(.label).foregroundStyle(ink.full).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
struct Entry: View {
    let title: String
    @Binding var text: String
    var secret = false
    var words = false
    var keyboard = UIKeyboardType.default
    var done: () -> Void = {}
    @State private var shows = false
    @FocusState private var writes: Bool
    @Environment(\.ink) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
        if !text.isEmpty { Text(title).font(.footnote).foregroundStyle(ink.soft).padding(.leading, 20).transition(.opacity).accessibilityHidden(true) }
        HStack {
            Group { if secret, !shows { SecureField(title, text: $text) } else { TextField(title, text: $text) } }
                .textInputAutocapitalization(words ? .words : .never).autocorrectionDisabled().keyboardType(keyboard).submitLabel(.done).onSubmit(done).focused($writes)
            if secret, !text.isEmpty { Button { shows.toggle() } label: { Image(systemName: shows ? "eye.slash" : "eye").foregroundStyle(ink.soft).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(BareButton()).accessibilityLabel(shows ? "Hide" : "Show") }
        }
        .font(.system(.title3)).foregroundStyle(ink.full).padding(.horizontal, 20).frame(minHeight: 56).glassCard(28, round: true)
        .overlay { RoundedRectangle(cornerRadius: 28, style: .circular).strokeBorder(ink.full.opacity(writes ? 0.35 : 0), lineWidth: 1).allowsHitTesting(false).animation(.quick, value: writes) }
        }
        .animation(.quick, value: text.isEmpty)
    }
}
