import CoasterKit
import CoasterRemote
import CoasterSmart
import Foundation
import Observation
import QuartzCore
import SwiftUI
import simd

@Observable final class AppModel {
    static let shared = AppModel()

    enum Place { case boot, pages, all, setup }
    enum Page: String, CaseIterable { case home = "Coaster", timer = "Timer", days = "History", light = "Light" }
    enum Sheet: Identifiable, Equatable {
        case settings(UUID), alarm(UUID, UInt8), hours, ideas, alerts, app, drinks
        var id: String { "\(self)" }
    }

    private(set) var place = Place.boot
    private(set) var page = Page.home
    var travel: CGFloat = 0
    @ObservationIgnored private var bigText = false
    var sheet: Sheet? { didSet { if sheet != oldValue { aim(); pose() } } }
    private(set) var coasters: [Coaster] = []
    private(set) var selectedID: UUID?
    private(set) var now = Now.date
    private(set) var today = DayMerge([], on: Now.date, calendar: .current)
    private(set) var pace = PacePlan(done: 0, goal: 16, expectedByNow: 0, state: .notStarted, sipsLeft: 16, suggestedIntervalMin: 60, finishTime: nil)
    private(set) var rhythm: Rhythm?
    private(set) var hand = HandLog(file: nil)
    private(set) var handToday: [HandEntry] = []
    private(set) var mlPerSip = SipSize.assumedMl
    var preferences: Preferences { didSet { if preferences != oldValue { Self.save(preferences, "preferences"); preferencesChanged(from: oldValue) } } }

    let dial = Dial()
    let desk = LightDesk()
    let setup = SetupModel()
    let director: StageDirector
    let scanner = CoasterScanner(restoreIdentifier: "com.smartcoaster.phone.central")
    @ObservationIgnored private(set) var hub: RelayHub?
    @ObservationIgnored private var hubAddress: RelayAddress?
    @ObservationIgnored let phone = PhoneSide()
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var daySignature = 0
    @ObservationIgnored private var lastPaceChange = Date.distantPast
    @ObservationIgnored private var systemNight = true
    @ObservationIgnored private(set) var isAway = true
    @ObservationIgnored private var dressed: Set<UUID> = []
    @ObservationIgnored private var arriving: URL?
    var timerTrouble: String?

    init() {
        let p = Self.load(Preferences.self, "preferences") ?? Preferences()
        preferences = p
        director = StageDirector(night: p.appearance != .light)
        setup.model = self
        director.lights = { [weak self] id, t in
            guard let self else { return Array(repeating: .zero, count: 16) }
            if self.place == .setup || self.coaster(id) == nil { if id == self.setup.stageID, let l = self.setup.light(at: t) { return l } }
            return self.coaster(id)?.light(at: t) ?? Array(repeating: .zero, count: 16)
        }
        if UserDefaults.standard.bool(forKey: "relay-unproven") { UserDefaults.standard.removeObject(forKey: "relay-unproven"); preferences.relayHost = ""; Self.save(preferences, "preferences") }
        connectRelay()
        if p.demo { loadDemo() } else { loadSaved() }
        connectRelay()
        phone.alarm.keep(only: coasters.map(\.id))
        #if DEBUG
        rehearse(ProcessInfo.processInfo.environment)
        #endif
        IntentBridge.run = { [weak self] a in await self?.lockScreen(a) }
        startClock()
    }


    func coaster(_ id: UUID) -> Coaster? { coasters.first { $0.id == id } }
    var selected: Coaster? { coasters.first { $0.id == selectedID } ?? coasters.first }
    var selectedIndex: Int { coasters.firstIndex { $0.id == selected?.id } ?? 0 }

    private static var folder: URL { HistoryStore.defaultDirectory() }

    private func loadSaved() {
        hand = HandLog(file: Self.folder.appendingPathComponent("hand.json"))
        let records = Self.load([CoasterRecord].self, "coasters") ?? []
        coasters = records.map { r in make(r) }
        hold(UserDefaults.standard.string(forKey: "selected").flatMap(UUID.init) ?? coasters.first?.id)
        castAll()
        coasters.forEach { $0.session.start() }
    }
    private func make(_ r: CoasterRecord) -> Coaster {
        let link = BestLink(bluetooth: r.bluetooth.map { scanner.link(for: $0) } ?? NowhereLink(name: r.name), remote: remoteLink(for: r))
        let session = CoasterSession(transport: link, history: HistoryStore(fileURL: file("history", r.id)), pendingURL: file("pending", r.id), now: { Now.date })
        let c = Coaster(record: r, session: session, link: link)
        prepare(c); return c
    }
    private func remoteLink(for r: CoasterRecord) -> RemoteLink? {
        guard r.hasRelayKey, let hub, let key = Vault.read("key-\(r.id)").flatMap(RelayKey.init(data:)) else { return nil }
        return RemoteLink(hub: hub, key: key, name: r.name, notesURL: file("relay", r.id))
    }
    private func file(_ kind: String, _ id: UUID) -> URL { Self.folder.appendingPathComponent("\(kind)-\(id).json") }
    private func prepare(_ c: Coaster) {
        c.onRecordChange = { [weak self] _ in self?.saveCoasters() }
        c.session.onReminderStarted = { [weak self, weak c] _ in if let self, let c { self.phone.reminder(from: c, wanted: self.preferences.phoneReminders) } }
        c.session.onTimerChanged = { [weak self, weak c] t in if let self, let c { self.phone.heard(t, on: c, ring: self.rings(for: c)) } }
        c.session.onReminderEnded = { [weak self] in if let self { self.phone.clearReminder(self.coasters) } }
    }
    private func saveCoasters() { if !preferences.demo { Self.save(coasters.map(\.record), "coasters") } }

    func loadDemo() {
        coasters.forEach { $0.session.stop() }
        let ids = [UUID(uuidString: "00000000-0000-0000-0000-00000000D001")!, UUID(uuidString: "00000000-0000-0000-0000-00000000D002")!]
        coasters = zip(ids, [("Office", UInt8(148), UInt64(11)), ("Home", UInt8(24), UInt64(29))]).map { id, d in
            for kind in ["demo", "demo-history"] { Self.discard(file(kind, id), unlessFrom: Now.date) }
            let sim = SimulatedCoaster(stateURL: file("demo", id), seed: d.2, settings: Self.demoStart, now: { Now.date })
            let c = Coaster(record: CoasterRecord(id: id, name: d.0, hue: d.1, isDemo: true), session: CoasterSession(transport: sim, history: HistoryStore(fileURL: file("demo-history", id)), now: { Now.date }), link: sim, pretend: sim)
            prepare(c); return c
        }
        let hands = Self.folder.appendingPathComponent("demo-hand.json"); Self.discard(hands, unlessFrom: Now.date); hand = HandLog(file: hands)
        hold(coasters.first?.id); dressed = []
        phone.alarm.keep(only: ids)
        castAll()
        coasters.forEach { $0.session.start() }
    }

    private static let demoStart: CoasterSettings = { var s = CoasterSettings(); s.goalSips = 8; return s }()
    private static func discard(_ url: URL, unlessFrom day: Date) {
        guard let made = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, !Calendar.current.isDate(made, inSameDayAs: Date()) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    private func dressDemo() {
        for c in coasters where c.record.isDemo && !dressed.contains(c.id) && c.session.draft != nil { dressed.insert(c.id); if c.session.draft?.goalSips == 8 { c.session.edit { $0.goalSips = 16; if let m = preferences.often { $0.intervalMin = UInt16(m) } } } }
    }

    func castAll(ghost: Bool = false) {
        director.cast(coasters.map(\.id) + (ghost || coasters.isEmpty ? [SetupModel.ghost] : []))
        focusStage()
    }
    func startDemo() { scanner.stopScan(); preferences.demo = true; loadDemo(); preferences.onboarded = true; enterPages() }
    func leaveDemo() {
        coasters.forEach { $0.session.stop() }; sheet = nil
        preferences.demo = false; loadSaved(); connectRelay(); phone.alarm.keep(only: coasters.map(\.id))
        if coasters.isEmpty { preferences.onboarded = false; setup.begin(adding: false); beginSetup() } else { enterPages() }
    }

    func add(_ c: CoasterRecord) -> Coaster {
        if preferences.demo { coasters.forEach { $0.session.stop() }; coasters = []; preferences.demo = false; phone.alarm.keep(only: []); hand = HandLog(file: Self.folder.appendingPathComponent("hand.json")) }
        let new = make(c)
        coasters.append(new); hold(new.id); saveCoasters()
        castAll(); new.session.start()
        return new
    }
    func remove(_ c: Coaster) {
        sheet = nil; phone.alarm.clear(c.id)
        c.session.stop(); if let b = c.record.bluetooth { scanner.forget(b) }
        Vault.write(nil, "key-\(c.id)")
        for kind in ["history", "pending", "relay"] { try? FileManager.default.removeItem(at: file(kind, c.id)) }
        coasters.removeAll { $0.id == c.id }; saveCoasters(); connectRelay()
        hold(coasters.first?.id)
        castAll()
    }
    func forget(_ c: Coaster) {
        remove(c)
        if coasters.isEmpty { preferences.onboarded = false; setup.begin(adding: false); beginSetup() } else { place = .pages; aim(); pose() }
    }
    private func hold(_ id: UUID?) {
        selectedID = id; UserDefaults.standard.set(id?.uuidString, forKey: "selected")
        desk.hours = nil; dial.alarmID = nil; timerTrouble = nil; daySignature = 0
    }
    func tryAgain(_ c: Coaster) { Touch.settle(); if let b = c.record.bluetooth { scanner.reconnect(b) } }
    func useRelay(_ key: RelayKey?, for c: Coaster) {
        Vault.write(key?.data, "key-\(c.id)"); c.record.hasRelayKey = key != nil; c.record.relay = key == nil ? nil : relayName; connectRelay()
        (c.link as? BestLink)?.use(remoteLink(for: c.record))
    }

    func select(_ id: UUID) {
        guard selectedID != id else { return }
        selected?.tryOn(nil, flowing: false)
        let new = coasters.firstIndex { $0.id == id } ?? 0; travel = place != .pages || new == selectedIndex ? 0 : new > selectedIndex ? 1 : -1
        withAnimation(.settle) { hold(id) }; everySecond(); focusStage()
    }
    func step(by n: Int) {
        let i = selectedIndex + n
        guard coasters.indices.contains(i) else { Touch.detent(strong: false); return }
        Touch.settle(); select(coasters[i].id)
    }


    var relayName: String? { relay.map(Self.name) }
    private static func name(of a: RelayAddress) -> String { "\(a.host):\(a.port) \(a.user)" + (a == SharedMailbox.address ? " " + SharedMailbox.trace(of: a) : "") }
    func returnTo(_ before: RelayAddress?) {
        func uses(_ name: String?) -> Bool { coasters.contains { $0.record.hasRelayKey && $0.record.relay == name } }
        if let before, before != relay, uses(Self.name(of: before)), !uses(relayName) { relay = before }
    }
    var couldShareMailbox: Bool { SharedMailbox.address != nil && !hasSharedMailbox && !preferences.demo }
    func hasOldMailbox(_ c: Coaster) -> Bool { c.record.hasRelayKey && relayName != nil && c.record.relay != relayName }

    var relay: RelayAddress? {
        get {
            guard !preferences.relayHost.isEmpty else { return SharedMailbox.address }
            return RelayAddress(host: preferences.relayHost, port: UInt16(clamping: preferences.relayPort), user: preferences.relayUser, password: Vault.read("relay").flatMap { String(data: $0, encoding: .utf8) } ?? "")
        }
        set {
            let newValue = newValue == SharedMailbox.address ? nil : newValue
            Vault.write(newValue.map { Data($0.password.utf8) }, "relay")
            var p = preferences; p.relayHost = newValue?.host ?? ""; p.relayPort = Int(newValue?.port ?? 8883); p.relayUser = newValue?.user ?? ""; preferences = p
            connectRelay()
        }
    }
    var hasSharedMailbox: Bool { preferences.relayHost.isEmpty && SharedMailbox.address != nil }
    private func connectRelay() {
        let idle = hasSharedMailbox && !coasters.contains { $0.record.hasRelayKey } && !UserDefaults.standard.bool(forKey: "relay-unproven")
        let a = idle ? nil : relay; guard a != hubAddress else { return }
        hub?.stop(); hub = nil; hubAddress = a
        if let a, a.isValid { hub = RelayHub(address: a); hub?.start() }
        for c in coasters where !c.record.isDemo { (c.link as? BestLink)?.use(remoteLink(for: c.record)) }
    }


    func begin(night: Bool) {
        systemNight = night
        guard place == .boot, !booting else { return }
        cameBack()
        let first = selected, hue = first?.record.hue ?? 150
        director.setNight(isNight)
        let isNew = !preferences.onboarded && !UserDefaults.standard.bool(forKey: Self.filmSeen)
        director.filmStarts = { [weak self] skipped in
            if skipped { Touch.endFilm() } else { Touch.startFilm() }
            Task { try? await Task.sleep(for: .milliseconds(100)); self?.curtain = false }
        }
        if isNew { isAskingLook = true; director.ask(); booting = true; return }
        if preferences.onboarded, first != nil { director.boot(light: Hue.light(hue, 230), to: .home) } else { director.boot(light: Hue.light(UInt8(148), 230), to: .setup) }
        if !director.calm { Touch.bootHum() }
        booting = true
    }
    private(set) var isAskingLook = false
    private(set) var hasChosenLook = false
    func pullLook(to x: Double?) { if !hasChosenLook { director.pull(to: x) } }
    func chooseLook(night: Bool) {
        guard isAskingLook, !hasChosenLook else { return }
        hasChosenLook = true; Touch.done(); director.answer(night: night)
        if !director.calm { Touch.prepareFilm() }
        Task {
            try? await Task.sleep(for: .milliseconds(director.calm ? 60 : 780)); director.clear()
            preferences.appearance = night ? .dark : .light
            try? await Task.sleep(for: .milliseconds(420))
            isAskingLook = false; director.endAsking()
            director.boot(light: Hue.light(UInt8(148), 230), to: .setup, film: true)
            isFilming = director.isFilming
        }
    }
    private static let filmSeen = "film-seen"
    private(set) var isFilming = false
    func skipFilm() { guard director.isFilming else { return }; director.skipFilm(); Touch.endFilm() }
    private(set) var curtain = false
    func playOpening() {
        guard !director.calm, !director.isBooting else { return }
        sheet = nil; withAnimation(.easeInOut(duration: 0.35)) { curtain = true }
        Task {
            try? await Task.sleep(for: .milliseconds(420)); Touch.prepareFilm(); try? await Task.sleep(for: .milliseconds(60))
            page = .home; place = .boot
            director.boot(light: Hue.light(selected?.record.hue ?? 148, 230), to: bigText ? .homeHigh : .home, film: true)
            isFilming = director.isFilming
        }
    }
    private var booting = false
    private func startClock() {
        ticking = Task { [weak self] in
            while !Task.isCancelled { guard let self else { return }; self.tick(); try? await Task.sleep(for: .milliseconds(self.isAway ? 5000 : 100)) }
        }
    }
    func cameBack() {
        guard isAway else { return }
        isAway = false; ticking?.cancel(); startClock(); hub?.check()
        for c in coasters { if case .trouble = c.reach, let b = c.record.bluetooth { scanner.reconnect(b) } }
        if preferences.demo == false { Install.remind() }
    }
    func left() { selected?.tryOn(nil, flowing: false); selected?.trial = nil; isAway = true; phone.follow(self) }
    func open(_ u: URL) {
        guard u.scheme == "coaster", let c = UUID(uuidString: u.lastPathComponent).flatMap(coaster) else { return }
        guard place != .boot else { arriving = u; return }
        guard place != .setup else { return }
        sheet = nil; select(c.id)
        if u.host() == "timer" { setDial(.timer); go(.timer) } else { go(.home) }
    }
    func go(_ p: Page) {
        guard p != page || place != .pages else { return }
        Touch.tick()
        if page == .light, p != .light { selected?.tryOn(nil, flowing: true) }
        let all = Page.allCases; travel = place != .pages ? 0 : all.firstIndex(of: p)! > all.firstIndex(of: page)! ? 1 : -1
        withAnimation(.settle) { page = p; place = .pages }
        aim(); pose()
    }
    func enterPages() { travel = 0; withAnimation(.settle) { place = .pages }; aim(); pose(); if let u = arriving { arriving = nil; open(u) } }
    func beginSetup() { withAnimation(.settle) { place = .setup }; setup.arrive() }
    func showAll(_ on: Bool) { travel = 0; withAnimation(.settle) { place = on ? .all : .pages; if on { page = .home } }; aim(); pose(); writeDiscs(now) }
    func approach(_ c: Coaster) { Touch.settle(); select(c.id); showAll(false) }

    private func aim() {
        guard !director.isBooting || place != .boot else { return }
        switch place {
        case .boot: break
        case .setup: break
        case .all: director.go(.overview(count: coasters.count), time: 1.25)
        case .pages:
            if case .settings = sheet { director.go(.settings, time: 1.0); return }
            if sheet == .drinks { director.go(.days, focus: selectedIndex, time: 1.0); return }
            switch page {
            case .home: director.go(homePlace, focus: selectedIndex)
            case .timer: director.go(dialPlace, focus: selectedIndex)
            case .days: director.go(.days, focus: selectedIndex)
            case .light: director.go(lightPlace, focus: selectedIndex, time: 1.25)
            }
        }
    }
    private var dialPlace: Shot { dial.kind == .alarm && !(selected?.session.alarms ?? []).isEmpty ? .alarms : .timer }
    private var homePlace: Shot { bigText ? .homeHigh : isLampMode ? .homeLamp : .home }
    var isLampMode: Bool { place == .pages && page == .home && selected.map { $0.lampOn && $0.isOn && $0.isReachable } == true }
    private func focusStage() { if case .overview = director.shot { return }; director.go(director.shot, focus: selectedIndex, time: 1.0) }
    func walkOn() { desk.shot += 1; if place == .pages, page == .light { director.go(lightPlace, time: 2.2) } }
    private var lightPlace: Shot { sheet == .hours ? .lightAbove(desk.shot) : .light(desk.shot, rows: lightRows) }
    var lightRows = 2 { didSet { if lightRows != oldValue, place == .pages, page == .light { aim() } } }

    var isNight: Bool {
        if isLampMode { return true }
        switch preferences.appearance { case .automatic: return systemNight; case .light: return false; case .dark: return true }
    }
    func system(bigText on: Bool) { guard bigText != on else { return }; bigText = on; if place == .pages { aim() } }
    func system(night: Bool) { systemNight = night; director.setNight(isNight) }


    private func tick() {
        let d = Now.date
        if Int(d.timeIntervalSince1970) != Int(now.timeIntervalSince1970) { now = d; everySecond() }
        if !isAway { writeDiscs(d) }
        if booting, place == .boot, !isAskingLook, CACurrentMediaTime() > director.bootEnds - 0.55 { curtain = false; UserDefaults.standard.set(true, forKey: Self.filmSeen); if preferences.onboarded, selected != nil { enterPages() } else { beginSetup() } }
    }
    private func writeDiscs(_ d: Date) {
        for c in coasters {
            var t = c.disc(now: d)
            if place == .pages, page == .timer, c.id == selected?.id, dial.kind == .alarm || c.liveTimer == nil { t = dial.disc(now: d) }
            if place != .pages || page != .home || sheet == .drinks { t.sign = nil }
            if place == .setup, c.id == setup.stageID { t = setup.disc }
            if place == .all { t = DiscText(big: c.name) }
            if place == .pages, page == .days || sheet == .drinks { let n = today.total; t = DiscText(big: "\(n)", small: sheet == .drinks ? "of \(goal) sips" : n == 1 ? "sip today" : "sips today", arc: min(1, Double(n) / Double(max(goal, 1))), arcColour: Hue.light(c.record.hue, 230)) }
            director.write(t, on: c.id)
        }
        if coaster(setup.stageID) == nil { director.write(setup.disc, on: setup.stageID) }
    }

    private func everySecond() {
        var sign = Int(now.timeIntervalSince1970) / 60
        for part in coasters.map({ $0.session.history.counted.count }) + [hand.version, preferences.bottleMl, preferences.refills.count, goal, preferences.wakeMinute, preferences.sleepMinute] { sign = sign &* 1_000_003 &+ part }
        if sign != daySignature { daySignature = sign; readDay() }
        if preferences.demo { dressDemo() }
        if !isAway { pose(); selected?.keepTrying() }
        for c in coasters { c.notice(); followSilence(c); act(on: c) }
        payGoals()
        phone.follow(self)
    }
    private func readDay() {
        let cal = Calendar.current, sources = sources, all = DayMerge.history(sources), goal = self.goal
        today = DayMerge(sources, on: now, calendar: cal)
        mlPerSip = SipSize.estimate(capacityMl: Double(preferences.bottleMl), refills: preferences.refills, sips: hand.entries.isEmpty ? all : DayMerge.history(coasters.map { .init(coaster: $0.id, sips: $0.session.history.counted) } + [.init(coaster: HandLog.source, sips: HandLog.records(hand.entries.filter { $0.kind == .sip }))]), now: now).mlPerSip
        hand.settle(each: mlPerSip, bottle: preferences.bottleMl); handToday = hand.on(now, cal)
        pace = Pace.plan(sips: all, goalSips: goal, wakeMinute: preferences.wakeMinute, sleepMinute: preferences.sleepMinute, now: now, calendar: cal, previousInterval: selected?.session.draft.map { Int($0.intervalMin) })
        rhythm = Rhythm.read(sips: all, goalSips: goal, now: now, calendar: cal, wakeMinute: preferences.wakeMinute, sleepMinute: preferences.sleepMinute)
        if !hand.entries.isEmpty {
            var last: UInt32 = 0
            let moments = all.filter { s in if s.t == last || s.isByHand && s.t < last &+ 300 { return false }; last = s.t; return true }
            let once = Rhythm.read(sips: moments, goalSips: goal, now: now, calendar: cal, wakeMinute: preferences.wakeMinute, sleepMinute: preferences.sleepMinute)
            rhythm?.hourWeights = once.hourWeights; rhythm?.driestStretch = once.driestStretch; rhythm?.bestHour = once.bestHour; rhythm?.typicalGapMin = once.typicalGapMin
        }
        for c in coasters { let n = today.sipsElsewhere(than: c.id); if coasters.count > 1 || n > 0 || hand.version > 0 || c.session.sipsElsewhereToday > 0 { c.session.setSharedDay(sipsElsewhere: n, on: now) } }
        if preferences.smartPace, now.timeIntervalSince(lastPaceChange) > 20 * 60, [.ahead, .onPace, .behind].contains(pace.state) {
            for c in coasters where c.isReachable && c.isOn {
                if let s = c.session.draft, abs(Int(s.intervalMin) - pace.suggestedIntervalMin) >= 5 { c.session.edit { $0.intervalMin = UInt16(pace.suggestedIntervalMin) }; lastPaceChange = now }
            }
        }
    }
    var goal: Int { preferences.goal ?? selected?.goal ?? 16 }
    func setGoal(_ n: Int) { preferences.goal = n; preferences.goalOwed = Set(coasters.map(\.id)); payGoals() }
    func owesGoal(_ c: Coaster) { if preferences.goal != nil { preferences.goalOwed.insert(c.id) } }
    private func payGoals() {
        guard let n = preferences.goal, !preferences.goalOwed.isEmpty else { return }
        for c in coasters where preferences.goalOwed.contains(c.id) && c.canChange {
            guard let s = c.session.draft else { continue }
            if Int(s.goalSips) != n { c.session.edit { $0.goalSips = UInt16(n) } }
            preferences.goalOwed.remove(c.id)
        }
    }
    func history(on day: Date) -> DayMerge { DayMerge(sources, on: day, calendar: .current) }
    private var sources: [DayMerge.Source] { coasters.map { .init(coaster: $0.id, sips: $0.session.history.counted) } + (hand.entries.isEmpty ? [] : [.init(coaster: HandLog.source, sips: hand.records)]) }


    var sipInMl: String { "For your goal, about \(Times.ml(max(5, Int((mlPerSip / 5).rounded()) * 5))) count as one sip." }
    func ml(in k: HandDrink) -> Int { min(HandLog.fits(preferences.drinkMl[k.rawValue] ?? usual(k)), k.most) }
    private func usual(_ k: HandDrink) -> Int { k.usual ?? preferences.bottleMl }
    @ObservationIgnored private var before: (drink: UUID, kind: HandDrink, ml: Int?)?
    private func remember(_ ml: Int, of k: HandDrink) { let n = ml == usual(k) ? nil : ml; if preferences.drinkMl[k.rawValue] != n { preferences.drinkMl[k.rawValue] = n } }
    @discardableResult func add(_ k: HandDrink, ml: Int? = nil, word: String = "") -> HandEntry {
        now = Now.date
        if daySignature == 0 { readDay() }
        let lift = k == .sip ? lastLift(within: 300).flatMap { Calendar.current.isDate($0, inSameDayAs: now) ? $0 : nil } : nil
        let was = today.total, much = k == .sip ? nil : min(HandLog.fits(ml ?? self.ml(in: k)), k.most), e = hand.add(k, sips: much.map { HandLog.sips(in: $0, each: mlPerSip) } ?? 1, ml: much, word: k == .other ? word : "", at: lift ?? now); handChanged()
        if let much { before = (e.id, k, preferences.drinkMl[k.rawValue]); remember(much, of: k) }
        if lift == nil { for c in coasters where c.canChange && c.isOn && !c.lampOn { c.session.send(.hadDrink) } }
        if let c = selected, c.isReachable { director.play(was < goal && today.total >= goal ? .goal : .sip, on: c.id) }
        return e
    }
    func change(_ e: UUID, _ edit: (inout HandEntry) -> Void) {
        guard let old = hand.entries.first(where: { $0.id == e }) else { return }
        hand.change(e) {
            edit(&$0); if let ml = $0.ml.map(HandLog.fits), ml != old.ml { $0.sips = HandLog.sips(in: ml, each: mlPerSip) }
            if old.inHealth != nil, $0.sips != old.sips || $0.ml != old.ml || $0.at != old.at { $0.inHealth = 0 }
        }
        if (old.inHealth ?? 0) > 0, hand.entries.first(where: { $0.id == e })?.inHealth == 0 { phone.takeBack(old) }
        handChanged()
        if let ml = hand.entries.first(where: { $0.id == e })?.ml, ml != old.ml { remember(ml, of: old.kind) }
    }
    func remove(_ e: UUID) {
        if let old = hand.entries.first(where: { $0.id == e }), (old.inHealth ?? 0) > 0 { phone.takeBack(old) }
        if let b = before, b.drink == e { preferences.drinkMl[b.kind.rawValue] = b.ml; before = nil }
        hand.remove(e); handChanged()
    }
    func lastLift(within s: TimeInterval) -> Date? { coasters.compactMap { $0.session.history.counted.last?.date }.max().flatMap { let ago = now.timeIntervalSince($0); return ago > -2 && ago < s ? $0 : nil } }
    private func handChanged() { daySignature = 0; readDay() }

    private func time(_ minute: Int, on d: Date) -> Date { Calendar.current.date(bySettingHour: min(minute / 60, 23), minute: minute >= 1440 ? 59 : minute % 60, second: 0, of: d) ?? d }
    var wake: Date { min(time(preferences.wakeMinute, on: now), today.sips.first?.date ?? .distantFuture, preferences.bedMinute > 1440 && Times.minute(of: now) < preferences.sleepMinute ? time(0, on: now) : .distantFuture) }
    var sleep: Date { max(time(preferences.bedMinute, on: now), today.sips.last?.date ?? .distantPast, now) }

    func hue(of id: UUID) -> UInt8 { coaster(id)?.record.hue ?? 150 }

    func nextSip(_ c: Coaster) -> Date? {
        guard let e = c.session.nextEvent(at: now) else { return nil }
        if e.kind == .drinkReminder { return e.date }
        if case .inSeconds(let s)? = c.session.nextReminder(at: now) { return now.addingTimeInterval(s) }
        return nil
    }


    private struct Seen { var isThere: Bool, isOn: Bool, isLamp: Bool, isSilent: Bool, calls: Bool, sips: Int, isFull: Bool }
    @ObservationIgnored private var seen: [UUID: Seen] = [:]
    @discardableResult private func act(on c: Coaster) -> Bool {
        let s = Seen(isThere: c.isReachable, isOn: c.isOn, isLamp: c.lampOn, isSilent: c.isSilent, calls: c.isDue || c.isRinging, sips: c.session.history.counted.count, isFull: today.total >= goal)
        guard let old = seen.updateValue(s, forKey: c.id), old.isThere, s.isThere, !isAway, place == .pages || place == .all else { return false }
        let sip = s.sips > old.sips && c.session.history.counted.last.map { abs(now.timeIntervalSince($0.date)) < 15 } == true
        let move: StageMove? = s.isOn != old.isOn ? (s.isOn ? .powerOn : .powerOff) : s.isLamp != old.isLamp ? (s.isLamp ? .lampOn : .lampOff)
            : sip ? (s.isFull && !old.isFull ? .goal : .sip) : s.calls && !old.calls ? .alert : s.isSilent && !old.isSilent ? .silent : nil
        if let move { director.play(move, on: c.id) }
        return move != nil
    }

    func togglePower(_ c: Coaster) { Touch.settle(); c.setPower(!c.isOn); act(on: c) }
    func toggleLamp(_ c: Coaster) { guard c.knowsPress() else { return }; Touch.settle(); travel = 0; c.setLamp(!c.lampOn); pose(); act(on: c) }
    func toggleSilent(_ c: Coaster) { guard c.knowsPress() else { return }; c.setSilent(!c.isSilent); if c.isSilent { Touch.hush() } else { Touch.settle() }; followSilence(c); act(on: c) }
    private func rings(for c: Coaster) -> Bool { preferences.timerRingsPhone && !c.isSilent }
    private func followSilence(_ c: Coaster) {
        guard hushed[c.id] ?? false != c.isSilent else { return }
        hushed[c.id] = c.isSilent; if let t = c.session.timer { phone.heard(t, on: c, ring: rings(for: c)) }
    }
    @ObservationIgnored private var hushed: [UUID: Bool] = [:]
    func press(_ c: Coaster) {
        guard c.canChange else { Touch.problem(); return }
        Touch.press(); travel = 0; director.dip(c.id); c.press(); pose()
        if !act(on: c) { director.play(.press, on: c.id) }
        AccessibilityNotification.Announcement(c.situation(now: Now.date)).post()
    }
    func openAlarms() { setDial(.alarm); go(.timer) }


    func setDial(_ k: Dial.Kind) {
        guard k != dial.kind else { return }
        Touch.tick(); dial.kind = k
        if k == .alarm, dial.alarmID == nil, let a = selected?.session.alarms?.min(by: { $0.minute < $1.minute }) { chooseAlarm(a) }
        if k == .alarm, dial.alarmID == nil { dial.alarmMinute = (Times.minute(of: now) / 60 + 1) % 24 * 60 }
        pose()
    }
    func setMinutes(_ m: Int) { dial.minutes = m; pose() }
    func startTimer() {
        guard let c = selected, c.isReachable else { return }
        let m = dial.minutes; timerTrouble = nil
        Task { if await startTimer(minutes: m, on: c) { Touch.done() } else { Touch.problem(); if selected?.id == c.id { timerTrouble = "\(c.name) didn\u{2019}t answer. Try again." } } }
    }
    func timerHue(on c: Coaster) -> UInt8 { dial.ownColour ? dial.timerHue : c.accent.hue }
    func startTimer(minutes: Int, on c: Coaster) async -> Bool {
        let hue = timerHue(on: c), answer = Answer()
        let ok = await withCheckedContinuation { (wait: CheckedContinuation<Bool, Never>) in
            answer.wait = wait
            c.session.send(.start(seconds: minutes * 60, hue: hue, flags: dial.flags)) { answer.give($0) }
            Task { try? await Task.sleep(for: .seconds(8)); answer.give(false) }
        }
        if ok { phone.timerStarted(on: c, seconds: Double(minutes) * 60, hue: hue) }
        return ok
    }
    private final class Answer { var wait: CheckedContinuation<Bool, Never>?; func give(_ ok: Bool) { wait?.resume(returning: ok); wait = nil } }
    enum Settled { case done, waiting, silent }
    func settled(_ shows: () -> Bool, on c: Coaster) async -> Settled {
        for i in 0..<60 {
            if c.isReachable, !c.isWaiting, shows() { return .done }
            if i > 10, c.isWaiting, !c.isReachable { return .waiting }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return c.isWaiting ? .waiting : .silent
    }
    func timer(_ t: TimerCommand) { if let c = selected { Touch.settle(); timer(t, on: c) } }
    func timer(_ t: TimerCommand, on c: Coaster) {
        timerTrouble = nil
        if t == .stop, c.session.lightNow?.source == .alarmRinging, [.running, .paused].contains(c.session.timer?.phase) { c.session.send(.stop) }
        c.session.send(t) { [weak self] ok in if !ok, let self, self.selected?.id == c.id { Touch.problem(); self.timerTrouble = "\(c.name) didn\u{2019}t answer. Try again." } }
    }

    private func lockScreen(_ a: IntentBridge.Action) async {
        func on(_ id: UUID, _ t: TimerCommand) async {
            if let c = try? await reached(id) { timer(t, on: c) } else if t == .stop { phone.closeCard(id) }
        }
        switch a {
        case .addFive(let id): await on(id, .add(seconds: 300))
        case .stop(let id): await on(id, .stop)
        case .pause(let id): await on(id, .pause)
        case .resume(let id): await on(id, .resume)
        }
    }
    func reached(_ id: UUID?, orRelay: Bool = false) async throws -> Coaster {
        if let id, coaster(id) == nil { throw SiriError.gone }
        guard let c = id.flatMap(coaster) ?? selected else { throw SiriError.none }
        for _ in 0..<80 { if c.isReachable || orRelay && c.canChange { return c }; try? await Task.sleep(for: .milliseconds(100)) }
        throw SiriError.away(c.name)
    }

    private(set) var newAlarmDays: Weekdays = []
    var alarmDays: Weekdays { chosenAlarm.map { $0.once ? [] : $0.weekdays } ?? newAlarmDays }
    var chosenAlarm: CoasterAlarm? { selected?.session.alarms?.first { $0.id == dial.alarmID } }
    func setAlarmDays(_ d: Weekdays) {
        guard let a = chosenAlarm else { newAlarmDays = d; return }
        editAlarm(a.id) { $0.once = d.isEmpty; $0.weekdays = d.isEmpty ? .everyDay : d }
    }
    func editAlarm(_ id: UInt8, on c: Coaster? = nil, _ change: (inout CoasterAlarm) -> Void) {
        (c ?? selected)?.session.editAlarms { list in if let i = list.firstIndex(where: { $0.id == id }) { change(&list[i]) } }
    }
    func chooseAlarm(_ a: CoasterAlarm) { Touch.tick(); dial.alarmID = a.id; dial.alarmMinute = Int(a.minute); pose() }
    func newAlarm() { Touch.tick(); dial.alarmID = nil }
    func addAlarm() {
        guard let c = selected else { return }
        let list = c.session.alarms ?? [], id = CoasterAlarm.freeID(in: list), hue = c.accent.hue, d = newAlarmDays
        let a = CoasterAlarm(id: id, once: d.isEmpty, usesPeriodColour: true, minute: UInt16(dial.alarmMinute), weekdays: d.isEmpty ? .everyDay : d, hue: hue, saturation: 230, pattern: .flash)
        c.session.editAlarms { $0.append(a) }
        dial.alarmID = id; Touch.done()
    }
    func switchAlarm(_ a: CoasterAlarm) { Touch.settle(); editAlarm(a.id) { $0.isOn.toggle() } }
    func removeAlarm(_ id: UInt8) { sheet = nil; dial.alarmID = nil; selected?.session.editAlarms { $0.removeAll { $0.id == id } } }


    func beginTurn() { dial.beginTurn(); Touch.prepare() }
    func turn(by turns: Double) {
        guard let c = selected else { return }
        let r = dial.turn(by: turns)
        director.turn(c.id, by: r.shell)
        if r.stepped { Touch.detent(strong: r.landmark) }
        pose()
    }
    func endTurn() {
        dial.endTurn(); pose()
        if dial.kind == .alarm, let a = chosenAlarm, Int(a.minute) != dial.alarmMinute { editAlarm(a.id) { $0.minute = UInt16(dial.alarmMinute); $0.isOn = true } }
    }
    var canTurn: Bool {
        guard place == .pages, page == .timer, let c = selected else { return false }
        return dial.kind == .alarm ? c.session.alarms != nil : c.isReachable && c.liveTimer == nil
    }

    func pose() {
        if place == .pages, page == .timer, sheet == nil, director.shot == .timer || director.shot == .alarms, director.shot != dialPlace { director.go(dialPlace, time: 0.8) }
        if place == .pages, page == .home, sheet == nil, [.home, .homeLamp].contains(director.shot), director.shot != homePlace { director.go(homePlace, time: 0.8) }
        var low = place == .pages && page == .light || isLampMode || place == .setup && [.empty, .bottle].contains(setup.step)
        if place == .pages, case .settings = sheet { low = true }
        if coaster(setup.stageID) == nil { director.showWriting(!low, on: setup.stageID) }
        guard let c = selected else { return }
        for one in coasters {
            director.showWriting(!low, on: one.id)
            director.appear(one.id == c.id || place == .all || place == .pages && page == .home, one.id)
        }
        director.dim(place == .pages && page == .light); if director.isNight != isNight { director.setNight(isNight) }
        let onDial = place == .pages && page == .timer
        director.showDial(onDial, fromTop: dial.kind == .alarm)
        for other in coasters where other.id != c.id { director.settle(other.id, at: 0); other.dialLight = nil }
        guard onDial else { director.settle(c.id, at: 0); c.dialLight = nil; return }
        if dial.kind == .timer, let t = c.liveTimer {
            let left = c.session.timerRemaining(at: now) ?? t.remaining
            director.settle(c.id, at: Float(left / 3600 * 2 * .pi), time: 1.0); c.dialLight = nil
            director.setDial(share: min(left / 3600, 1), colour: Hue.light(t.hue, 230), time: 1.0)
        } else {
            if !dial.turning { director.settle(c.id, at: dial.angle, time: 0.7) }
            let a = chosenAlarm, hue = dial.kind == .timer ? timerHue(on: c) : a.map { $0.usesPeriodColour ? c.accent.hue : $0.hue } ?? c.accent.hue
            director.setDial(share: dial.share, colour: Hue.light(hue, 230), time: dial.turning ? 0.12 : 0.7)
            c.dialLight = dial.kind == .timer ? (LightLook(effect: .countdown, hue: hue, saturation: 230, level: 100), dial.share) : (LightLook(effect: .steady, hue: hue, saturation: 230, level: 45), 1)
        }
    }

    #if DEBUG
    private func rehearse(_ env: [String: String]) {
        guard let words = env["COASTER_SHOW"]?.split(separator: ",").map(String.init) else { return }
        func has(_ w: String) -> Bool { words.contains(w) }
        UserDefaults.standard.set(!has("film"), forKey: Self.filmSeen)
        if has("fresh") || has("film") {
            for f in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("demo") { try? FileManager.default.removeItem(at: f) }
            preferences = Preferences(); coasters = []; castAll()
            if has("pick-dark") || has("pick-light") { Task { try? await Task.sleep(for: .seconds(3)); chooseLook(night: has("pick-dark")) } }
            return
        }
        preferences.appearance = has("dark") ? .dark : has("light-mode") ? .light : .automatic
        director.setNight(isNight)
        if has("demo"), !preferences.demo { preferences.demo = true; preferences.onboarded = true; loadDemo() }
        Task {
            while place != .pages { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(700))
            if let i = words.compactMap({ $0.hasPrefix("idea") ? Int($0.dropFirst(4)) : nil }).first { use(LightIdea.all[i]) }
            if has("timer") { go(.timer) }; if has("alarms") { openAlarms() }; if has("days") { go(.days) }; if has("light") { go(.light) }; if has("home") { go(.home) }
            if let n = words.compactMap({ $0.hasPrefix("part") ? Int($0.dropFirst(4)) : nil }).first, let c = selected { openHours(n, on: c) }
            if has("late") { try? await Task.sleep(for: .seconds(2)) }
            if let n = words.compactMap({ $0.hasPrefix("min") ? Int($0.dropFirst(3)) : nil }).first { setMinutes(n) }
            if has("start") { startTimer() }; if has("all") { showAll(true) }; if has("second") { select(coasters[1].id) }; if has("off") { selected.map { togglePower($0) } }; if has("lamp") || has("lamp-ideas") { selected.map { toggleLamp($0) } }; if let n = words.compactMap({ $0.hasPrefix("lamp-light") ? Int($0.dropFirst(10)) : nil }).first, let c = selected { c.changeLamp { $0 = LookIdea.lamps(at: Times.minute(of: now))[n].look } }; if has("press") { selected.map { press($0) } }; if has("silent") { selected.map { toggleSilent($0) } }
            if has("sip") { selected?.pretend?.takeSip() }; if has("remind") { selected?.session.send(.testReminder) }
            if has("drinks") || has("drinks-some") { sheet = .drinks; if has("drinks-some") { for k in [HandDrink.sip, .sip, .coffee] { try? await Task.sleep(for: .seconds(1.2)); add(k) } } }
            if has("settings") { selected.map { sheet = .settings($0.id) } }; if has("app") { sheet = .app }; if has("ideas") { sheet = .ideas }; if has("add-time"), let c = selected { addHours(on: c) }; if has("alerts") { sheet = .alerts }
            for (w, s) in [("s-offer", SetupModel.Step.relayOffer), ("s-how", .relayHow), ("s-details", .relayDetails), ("s-rhythm", .rhythm), ("s-name", .name), ("s-search", .search)] where has(w) { if let c = selected { setup.begin(teaching: c); beginSetup(); setup.show(s) } }
            if has("wifi"), let c = selected { setup.begin(wifiFor: c); beginSetup() }; if has("teach"), let c = selected { setup.begin(teaching: c); beginSetup() }; if has("add") { setup.begin(adding: true); beginSetup() }
        }
    }
    #endif


    private func preferencesChanged(from old: Preferences) {
        if old.bottleMl != preferences.bottleMl { preferences.drinkMl[HandDrink.bottle.rawValue] = nil }
        if old.appearance != preferences.appearance { director.setNight(isNight) }
        if old.timerRingsPhone != preferences.timerRingsPhone { for c in coasters { if let t = c.session.timer { phone.heard(t, on: c, ring: rings(for: c)) } } }
        daySignature = 0
    }
    private static func save<T: Encodable>(_ v: T, _ key: String) { UserDefaults.standard.set(try? JSONEncoder().encode(v), forKey: key) }
    private static func load<T: Decodable>(_ t: T.Type, _ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(t, from: $0) } }
}
