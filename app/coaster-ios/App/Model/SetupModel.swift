import CoasterKit
import CoasterRemote
import Foundation
import Observation
import QuartzCore
import SwiftUI
import simd

@Observable final class SetupModel {
    enum Step: Equatable {
        case welcome, often, search, connecting, name, empty, bottle, rhythm
        case wifiOffer, wifiPick, wifiPassword(NetworkFound), wifiButton, wifiJoining, wifiFailed(String)
        case relayOffer, relayHow, relayDetails, relayChecking, relayButton, relayFailed(String)
        case done
    }
    static let ghost = UUID(uuidString: "00000000-0000-0000-0000-0000000000FF")!

    @ObservationIgnored weak var model: AppModel?
    private(set) var step = Step.welcome
    private(set) var coaster: Coaster?
    private(set) var isShort = false
    private(set) var isAdding = false
    private(set) var trouble: String? { didSet { if let trouble, trouble != oldValue { AccessibilityNotification.Announcement(trouble).post() } } }
    var password = ""
    var relayHost = ""
    var relayUser = ""
    var relayPassword = ""

    @ObservationIgnored private var stepBegan = CACurrentMediaTime()
    @ObservationIgnored private var watch: Task<Void, Never>?
    var stageID: UUID { coaster?.id ?? Self.ghost }


    func begin(adding: Bool) { reset(); isAdding = adding; model?.castAll(ghost: true); set(adding ? .search : .welcome); if adding { look() } }
    func begin(wifiFor c: Coaster) { reset(); isShort = true; coaster = c; if let n = c.session.network, Self.needsOnlyMailbox(n) || n.phase == .relayRefused || model?.hasOldMailbox(c) == true { set(.relayOffer) } else { set(.wifiPick); scanWiFi() } }
    static func needsOnlyMailbox(_ n: NetworkState) -> Bool { !n.relaySaved && [.reachingRelay, .relayRefused, .relayUnreachable].contains(n.phase) }
    func begin(teaching c: Coaster) { reset(); isShort = true; coaster = c; set(.empty) }
    private func reset() { goBackToEarlier(); watch?.cancel(); model?.scanner.stopScan(); isMeasuring = false; coaster = nil; isShort = false; isAdding = false; trouble = nil; password = ""; relayPassword = "" }

    func arrive() { frame() }
    private func set(_ s: Step) {
        guard s != step else { frame(); return }
        withAnimation(.settle) { step = s; trouble = nil }
        stepBegan = CACurrentMediaTime(); frame(); model?.pose()
        AccessibilityNotification.ScreenChanged().post()
    }
    var isTyping = false { didSet { if isTyping != oldValue { frame(0.55) } } }
    private func frame(_ time: Float = 1.5) {
        guard let m = model, m.place == .setup else { return }
        let n = m.director.index(stageID)
        let shot: Shot
        switch step {
        case .welcome, .often: shot = .setup
        case .search, .connecting: shot = .setupLow
        case .wifiOffer, .relayOffer: shot = .setup
        case .rhythm, .relayHow: shot = .setupHigh
        case .empty, .bottle: shot = .setupLow
        case .done: shot = .setup
        default: shot = .wifi
        }
        m.director.go(isTyping ? .typing : shot, focus: n, time: time)
    }

    var canGoBack: Bool { switch step { case .welcome, .connecting, .wifiJoining, .relayChecking, .done: false; default: true } }
    func back() {
        Touch.tick(); drop()
        if isShort { switch step { case .wifiPassword, .wifiFailed: set(.wifiPick); return; case .relayHow: set(.relayOffer); return; case .relayDetails: set(.relayHow); return; case .relayFailed: set(relayPassword.isEmpty ? .relayOffer : .relayDetails); return; case .bottle: set(.empty); return; default: finish(); return } }
        switch step {
        case .search: model?.scanner.stopScan(); if isAdding { leave() } else { set(.often) }
        case .often: set(.welcome)
        case .name: set(.search); look()
        case .empty: set(.name)
        case .bottle: set(.empty)
        case .rhythm: set(.empty)
        case .wifiOffer: set(.rhythm)
        case .wifiPick, .wifiButton: set(.wifiOffer)
        case .wifiPassword, .wifiFailed: set(.wifiPick)
        case .relayOffer: set(.wifiOffer)
        case .relayHow, .relayButton: set(.relayOffer)
        case .relayDetails: set(.relayHow)
        case .relayFailed: set(relayPassword.isEmpty ? .relayOffer : .relayDetails)
        default: break
        }
    }
    private func drop() { watch?.cancel(); watch = nil; isMeasuring = false; goBackToEarlier() }
    @ObservationIgnored private var earlier: RelayAddress?
    private func goBackToEarlier() { model?.returnTo(earlier); earlier = nil }
    private(set) var isMeasuring = false
    private func leave() { reset(); model?.castAll(); model?.showAll(true) }

    #if DEBUG
    func show(_ s: Step) { set(s) }
    #endif


    static let oftens = [15, 30, 60, 120]
    var often: Int { model?.preferences.often ?? 60 }
    @ObservationIgnored private var toDemo = false
    @ObservationIgnored private var turnsBefore = 0.0
    @ObservationIgnored private var chosenAt = CACurrentMediaTime()
    func start(demo: Bool) { Touch.settle(); toDemo = demo; turnsBefore = 0; chosenAt = CACurrentMediaTime() + 0.35; set(.often) }
    func choose(often m: Int) {
        guard m != often || model?.preferences.often == nil else { return }
        turnsBefore = turns(at: CACurrentMediaTime()); model?.preferences.often = m; chosenAt = CACurrentMediaTime(); Touch.detent(strong: true)
    }
    func oftenDone() { model?.preferences.often = often; if toDemo { model?.startDemo() } else { Touch.settle(); look() } }
    private func turns(at t: CFTimeInterval) -> Double {
        let x = simd_clamp((t - chosenAt) / 0.9, 0, 1), k = 1 - pow(1 - x, 4)
        return turnsBefore + (Double(often) / 60 - turnsBefore) * k
    }


    var found: [NearbyCoaster] {
        guard let model else { return [] }
        let done = Set(model.coasters.filter { $0.record.isSetUp == true }.compactMap(\.record.bluetooth)), list = model.scanner.nearby.filter { !done.contains($0.id) }
        let half = model.coasters.filter { $0.record.isSetUp != true && !$0.record.isDemo && $0.session.isConnected }.compactMap { c in c.record.bluetooth.map { NearbyCoaster(id: $0, name: c.name, rssi: -50) } }
        return list + half.filter { h in !list.contains { $0.id == h.id } }
    }
    func look() { set(.search); model?.scanner.startScan() }
    func choose(_ n: NearbyCoaster) {
        guard let model else { return }
        Touch.done(); model.scanner.stopScan(); set(.connecting)
        var isNew = false
        if let known = model.coasters.first(where: { $0.record.bluetooth == n.id }) { coaster = known }
        else {
            let used = Set(model.coasters.map(\.record.hue)), hue = [UInt8(148), 12, 96, 200, 30].first { !used.contains($0) } ?? 148
            isNew = true
            coaster = model.add(CoasterRecord(bluetooth: n.id, name: n.name == CoasterProtocol.advertisedName ? ["Office", "Home", "Bedroom"].first { s in !model.coasters.contains { $0.name == s } } ?? "Coaster" : n.name, hue: hue))
        }
        wait(20, for: { [weak self] in self?.coaster?.session.isConnected == true && self?.coaster?.session.deviceSettings != nil }) { [weak self] ok in
            guard let self else { return }
            if ok { Touch.done(); self.set(.name) } else {
                if isNew, let c = self.coaster { self.coaster = nil; self.model?.remove(c); self.model?.castAll(ghost: true) }
                self.set(.search); self.trouble = "It didn\u{2019}t answer. Hold your iPhone close to the coaster and try again."; self.model?.scanner.startScan() }
        }
    }
    func named(_ name: String) {
        guard let c = coaster else { return }
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        if !n.isEmpty { c.record.name = n; c.session.setIdentity(n) }
        c.record.isSetUp = true
        if !isAdding, let m = model?.preferences.often { c.session.edit { $0.intervalMin = UInt16(m) } }
        c.session.syncTime(); model?.owesGoal(c); set(.empty)
    }


    func teach(bottle: Bool) {
        guard let c = coaster else { return }
        let op: ControlOpcode = bottle ? .calibrateWithBottle : .calibrateEmpty
        c.session.send(op); isMeasuring = true
        wait(16, for: { switch c.session.controlStates[op] { case .done?, .sent?, .failed?: true; default: false } }) { [weak self] ok in
            guard let self else { return }
            self.isMeasuring = false
            if case .failed(let why)? = c.session.controlStates[op] { Touch.problem(); self.trouble = why; return }
            guard ok else { Touch.problem(); self.trouble = "The coaster didn\u{2019}t answer. Try once more."; return }
            Touch.done()
            if bottle { if self.isShort { self.finish() } else { self.set(.rhythm) } } else { self.set(.bottle) }
        }
    }
    func skipTeaching() { drop(); set(.rhythm) }
    func rhythmDone() {
        if let p = model?.preferences { let q = Times.quiet(from: p.sleepMinute, until: p.wakeMinute); coaster?.session.edit { $0.quietStart = q.start; $0.quietEnd = q.end } }
        set(.wifiOffer)
    }


    var networks: [NetworkFound] {
        var seen = Set<String>()
        return (coaster?.session.networksFound ?? []).filter { $0.canJoin }.sorted { $0.rssi > $1.rssi }.filter { seen.insert($0.ssid).inserted }
    }
    var isScanning: Bool { coaster?.session.isScanningNetworks ?? false }
    func wantWiFi() { set(.wifiPick); scanWiFi() }
    func scanWiFi() { trouble = nil; coaster?.session.sendNetwork(.scan) { [weak self] ok in if !ok { self?.trouble = self?.problem } } }
    func pick(_ n: NetworkFound) { Touch.tick(); password = ""; if n.needsPassword { set(.wifiPassword(n)) } else { join(n.ssid, "") } }
    private var problem: String? { coaster?.session.problems[.network] }

    func join(_ ssid: String, _ password: String) {
        guard let c = coaster else { return }
        let from = step
        c.session.sendNetwork(.joinWiFi(ssid: ssid, password: password)) { [weak self] ok in
            guard let self, self.step == from else { return }
            guard ok else { Touch.problem(); self.trouble = self.problem; return }
            self.password = ""; self.set(.wifiButton); self.followJoin(ssid)
        }
    }
    private func followJoin(_ ssid: String) {
        guard let c = coaster else { return }
        let began = Now.date; var asked = false, pressed: Date?, heard = Now.date
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let n = c.session.network, now = Now.date, waited = now.timeIntervalSince(began)
                if waited > 100 { self.fail("The button wasn\u{2019}t pressed, or the network took too long."); return }
                if c.session.isConnected { heard = now } else if now.timeIntervalSince(heard) > 10 { self.fail("The coaster lost its power or went out of reach."); return } else { continue }
                if n?.waitingForButton == true { asked = true; pressed = nil; if self.step != .wifiButton { self.set(.wifiButton) }; continue }
                if asked || waited > 1.5 {
                    if pressed == nil { pressed = now }
                    if let n, n.wifiSaved, n.ssid != ssid, [.reachingRelay, .online, .relayRefused, .relayUnreachable, .off].contains(n.phase) {
                        if now.timeIntervalSince(pressed ?? now) > 4 { self.fail("The button wasn\u{2019}t pressed in time."); return }
                        continue
                    }
                    switch n?.phase {
                    case .joiningWiFi?: if self.step != .wifiJoining { Touch.done(); self.set(.wifiJoining) }
                    case .reachingRelay?, .online?, .relayRefused?, .relayUnreachable?: Touch.done(); self.set(.relayOffer); return
                    case .off?: if n?.wifiSaved == true, self.step == .wifiJoining || waited > 4 { Touch.done(); self.set(.relayOffer); return }
                    case .wrongPassword?: self.fail("That password didn\u{2019}t work. Check capital letters and try again."); return
                    case .networkNotFound?: self.fail("The coaster can\u{2019}t find that network. It uses 2.4 GHz Wi\u{2011}Fi, so a 5 GHz-only network won\u{2019}t show up."); return
                    default: break
                    }
                }
            }
        }
    }
    private func fail(_ why: String) { Touch.problem(); set(.wifiFailed(why)) }


    func wantRelay() {
        if isDemo { if model?.relay != nil { haveMailbox() } else { set(.relayHow) }; return }
        if let r = model?.relay {
            if let c = coaster, c.record.hasRelayKey, let n = c.session.network, n.relaySaved, n.phase != .relayRefused, n.phase != .relayUnreachable, model?.hasOldMailbox(c) == false { Touch.done(); set(.done); return }
            sendRelay(r); return
        }
        relayHost = ""; relayUser = ""; relayPassword = ""; set(.relayHow)
    }
    func haveMailbox() { if isDemo { sendRelay(RelayAddress(host: "relay.example.com", port: 8883, user: "demo", password: "demo")) } else { set(.relayDetails) } }
    func sharedMailbox() { guard let model, let a = SharedMailbox.address, !isDemo else { return }; drop(); relayPassword = ""; earlier = model.relay; model.relay = a; sendRelay(a) }
    func otherMailbox() { drop(); relayHost = ""; relayUser = ""; if let model, !model.hasSharedMailbox, let r = model.relay { relayHost = r.host + (r.port == 8883 ? "" : ":\(r.port)"); relayUser = r.user }; relayPassword = ""; set(.relayDetails) }
    static func address(_ host: String, _ user: String, _ password: String) -> RelayAddress? {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), port: UInt16 = 8883
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        h = h.components(separatedBy: "/").first ?? h
        let parts = h.components(separatedBy: ":"); if parts.count == 2 { h = parts[0]; if let p = UInt16(parts[1]), p != 1883 { port = p } }
        let a = RelayAddress(host: h, port: port, user: user.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        return a.isValid && h.contains(".") ? a : nil
    }
    func checkRelay() {
        guard relayUser.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count <= 40, relayPassword.utf8.count <= 64 else { Touch.problem(); trouble = "The user name can have 40 characters and the password 64."; return }
        guard let model, let a = Self.address(relayHost, relayUser, relayPassword) else { Touch.problem(); trouble = "That doesn\u{2019}t look like a cluster address. It ends in .hivemq.cloud."; return }
        let before = model.relay
        UserDefaults.standard.set(true, forKey: "relay-unproven"); set(.relayChecking); model.relay = a
        wait(15, for: { [.online, .wrongPassword].contains(model.hub?.status ?? .off) }) { [weak self] _ in
            guard let self else { return }
            UserDefaults.standard.removeObject(forKey: "relay-unproven")
            if model.hub?.status == .online { self.earlier = before; self.sendRelay(a) } else {
                let why = model.hub?.status == .wrongPassword ? "The mailbox doesn\u{2019}t know this user name and password. Check both; capital letters count." : "The mailbox didn\u{2019}t answer. Check the cluster address and that your iPhone is online."
                model.relay = before; Touch.problem(); self.set(.relayFailed(why))
            }
        }
    }
    private func sendRelay(_ a: RelayAddress) {
        guard let c = coaster, model != nil else { return }
        let key = RelayKey.generate(), from = step
        c.session.sendNetwork(.setRelay(a, key: key.data)) { [weak self] ok in
            guard let self, self.step == from else { return }
            guard ok else { self.relayFail(self.problem ?? "The coaster didn\u{2019}t take the details."); return }
            self.set(.relayButton); self.followRelay(key)
        }
    }
    private func followRelay(_ key: RelayKey) {
        guard let c = coaster, let model else { return }
        let began = Now.date, wasOnline = c.session.network?.phase == .online; var asked = false, moved = false, pressed: Date?, heard = Now.date
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let n = c.session.network, now = Now.date
                if now.timeIntervalSince(began) > 100 { self.relayFail("The button wasn\u{2019}t pressed in time."); return }
                if c.session.isConnected { heard = now } else if now.timeIntervalSince(heard) > 10 { self.relayFail("The coaster lost its power or went out of reach."); return } else { continue }
                if n?.waitingForButton == true { asked = true; pressed = nil; if self.step != .relayButton { self.set(.relayButton) }; continue }
                guard asked || now.timeIntervalSince(began) > 2.5 else { continue }
                if pressed == nil { pressed = now; if asked, n?.relaySaved == true { Touch.done() } }
                let since = now.timeIntervalSince(pressed ?? now)
                if n?.phase != .online { moved = true }
                if wasOnline, !moved { if since > 6 { self.relayFail("The button wasn\u{2019}t pressed in time."); return }; continue }
                if n?.phase == .online, since > 0.5 { if !self.isDemo { model.useRelay(key, for: c); self.earlier = nil }; Touch.done(); self.set(.done); return }
                if n?.relaySaved == false, since > 2 { self.relayFail("The button wasn\u{2019}t pressed in time."); return }
                if n?.phase == .relayRefused, since > 3 { self.tookNoneOrNew(c); self.relayFail("The mailbox turned the coaster away. Check that its user name may publish and subscribe."); return }
                if since > 25 { self.tookNoneOrNew(c); self.relayFail("The coaster can\u{2019}t reach the mailbox from this Wi\u{2011}Fi."); return }
                if self.step != .relayChecking { self.set(.relayChecking) }
            }
        }
    }
    private func relayFail(_ why: String) { goBackToEarlier(); Touch.problem(); set(.relayFailed(why)) }
    private func tookNoneOrNew(_ c: Coaster) { if c.record.hasRelayKey { c.record.relay = "" } }
    func later() { drop(); set(.done) }
    var isDemo: Bool { coaster?.pretend != nil }
    func pressOnScreen() { guard isDemo, step == .wifiButton || step == .relayButton else { return }; Touch.settle(); coaster?.pretend?.pressButton() }


    func finish() {
        watch?.cancel(); Touch.settle()
        guard let model else { return }
        if let c = coaster { model.select(c.id) }
        model.preferences.onboarded = true
        reset(); model.castAll(); step = .welcome; model.enterPages()
    }

    private func wait(_ seconds: TimeInterval, for ready: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        watch?.cancel()
        watch = Task {
            let end = Now.date.addingTimeInterval(seconds)
            while Now.date < end { if Task.isCancelled { return }; if ready() { then(true); return }; try? await Task.sleep(for: .milliseconds(150)) }
            if !Task.isCancelled { then(false) }
        }
    }


    var disc: DiscText {
        var d = DiscText(); d.arcColour = Hue.light(coaster?.record.hue ?? 148, 230)
        switch step {
        case .welcome: d.big = "Hello"
        case .often: d.big = often < 60 ? "\(often)" : "\(often / 60)"; d.small = often < 60 ? "minutes" : often == 60 ? "hour" : "hours"
        case .search: d.small = model?.scanner.nearby.isEmpty ?? true ? "Looking for\nyour coaster" : "There it is"
        case .connecting: d.small = "Saying hello"
        case .name: d.small = coaster?.name ?? ""
        case .empty: d.small = "Nothing on top"
        case .bottle: d.small = "Bottle on top"
        case .rhythm: d.small = "Your day"
        case .wifiOffer, .wifiPick, .wifiPassword: d.small = "Wi\u{2011}Fi"
        case .wifiButton, .relayButton: d.big = "Press"; d.small = "the button on\nyour coaster"
        case .wifiJoining: d.small = "Joining"
        case .relayOffer, .relayHow, .relayDetails: d.small = "From anywhere"
        case .relayChecking: d.small = "Checking"
        case .wifiFailed, .relayFailed: d.small = "Not yet"
        case .done: d.big = "Ready"
        }
        return d
    }
    func light(at t: CFTimeInterval) -> [SIMD3<Float>]? {
        let hue = coaster?.record.hue ?? 148, c = Hue.light(hue, 230), s = t - stepBegan, calm = Float(0.8 + 0.12 * sin(t * 1.1))
        func ring(_ f: (Double) -> Float) -> [SIMD3<Float>] { RingModel.ledAngles.map { c * f($0 / 360) } }
        func comet(_ speed: Double) -> [SIMD3<Float>] { let h = (t * speed).truncatingRemainder(dividingBy: 1); return ring { a in var d = h - a; if d < 0 { d += 1 }; return Float(pow(max(0, 1 - d / 0.45), 2.2)) + 0.03 } }
        func fill(_ p: Double) -> [SIMD3<Float>] { ring { a in let side = min(a, 1 - a) * 2; return Float(simd_clamp((p - side) / 0.16, 0, 1)) * 0.95 + 0.03 } }
        switch step {
        case .often:
            let x = turns(at: t), first = min(x, 1), second = max(x - 1, 0)
            func upTo(_ p: Double, _ a: Double) -> Float { p >= 1 ? 1 : Float(simd_clamp((p - a) / 0.05 + 0.5, 0, 1)) }
            return ring { a in (0.03 + 0.72 * upTo(first, a) + 0.75 * (second > 0 ? upTo(second * 1.12, a) * Float(0.55 + 0.45 * cos((a - t * 0.5) * 2 * .pi)) : 0)) * (0.9 + calm * 0.12) }
        case .search: return model?.scanner.nearby.isEmpty ?? true ? comet(0.45) : fill(s * 1.2)
        case .connecting, .relayChecking: return comet(0.8)
        case .wifiPick: return isScanning ? comet(0.55) : ring { _ in calm * 0.7 }
        case .wifiButton, .relayButton: let k = Float(0.5 - 0.5 * cos(t * 2 * .pi / 1.6)); return ring { a in let side = min(a, 1 - a) * 2; return (side < 0.30 ? 0.25 + 1.0 * k : 0.04 + 0.05 * k) }
        case .wifiJoining: return fill(1 - exp(-s / 5))
        case .wifiFailed, .relayFailed: return ring { _ in 0.10 }
        case .done: return fill(s * 1.4).map { $0 * (1 + 0.35 * Float(exp(-max(0, s - 0.8) * 2))) }
        default: return ring { _ in calm }
        }
    }
}
