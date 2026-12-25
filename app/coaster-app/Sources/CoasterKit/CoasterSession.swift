import Foundation
import Observation

public enum SaveState: Equatable, Sendable {
    case idle
    case pending
    case saving
    case saved(Date)
    case failed(String)
}

public enum SyncState: Equatable, Sendable {
    case idle
    case syncing(received: Int, expected: Int)
    case upToDate(Date)
    case failed(String)
}

public enum ControlState: Equatable, Sendable {
    case running
    case done(Date)
    case sent(Date)
    case failed(String)
}

@MainActor
@Observable
public final class CoasterSession {
    public private(set) var link: LinkState = .idle
    public private(set) var linkSince = Date()
    public private(set) var status: CoasterStatus?
    public private(set) var statusReceivedAt: Date?
    public private(set) var lastHeardAt: Date?
    public private(set) var deviceSettings: CoasterSettings?
    public private(set) var draft: CoasterSettings?
    public private(set) var saveState: SaveState = .idle
    public private(set) var syncState: SyncState = .idle
    public private(set) var controlStates: [ControlOpcode: ControlState] = [:]
    public private(set) var rssi: Int?
    public private(set) var timeSyncedAt: Date?
    public private(set) var timeSyncError: String?
    public private(set) var protocolError: String?
    public private(set) var waitingForPairing = false
    public private(set) var isCurrentModel: Bool?
    public private(set) var celebratingUntil: Date?

    public private(set) var features: Set<CoasterCharacteristic> = []
    public private(set) var problems: [CoasterCharacteristic: String] = [:]
    public private(set) var timer: CoasterTimer?
    public private(set) var timerReceivedAt: Date?
    public private(set) var presence: CoasterPresence?
    public private(set) var identity: String?
    public private(set) var sharedDay: CoasterSharedDay?
    public private(set) var network: NetworkState?
    public private(set) var networksFound: [NetworkFound] = []
    public private(set) var isScanningNetworks = false
    public var lightNow: LightNow? {
        guard var light = lightHeard else { return nil }
        light.dimmer = dimmer
        return light
    }
    private var lightHeard: LightNow?
    private var dimmer = LightDimmer.full

    public let history: HistoryStore
    @ObservationIgnored public let transport: CoasterTransport
    @ObservationIgnored public var onReminderStarted: ((CoasterStatus) -> Void)?
    @ObservationIgnored public var onReminderEnded: (() -> Void)?
    @ObservationIgnored public var onGoalReached: ((CoasterStatus) -> Void)?
    @ObservationIgnored public var onTimerChanged: ((CoasterTimer) -> Void)?

    public static let notSentYet = "Not sent yet. It will be sent when the coaster reconnects."
    public static let noEffect = "The coaster did not respond to that command."
    #if os(iOS)
    private static let downloadAgain = "Downloading again"
    #else
    private static let downloadAgain = "Download Again"
    #endif
    public static let notKept = "The coaster did not keep the change."
    public static let needsNewerCoaster = "This coaster's software doesn't have that yet."
    public static let feelNeedsBluetooth = "Trying it out needs you at the coaster, connected by Bluetooth."
    static let feelTooLate = "The coaster didn't answer in time."
    static let feelPatience: TimeInterval = 5
    private static let lampRests = "The coaster is a lamp right now. Reminders are resting."
    #if os(iOS)
    public static let calibrationChanged = "Not sent: the coaster's sensor calibration changed outside the app (for example with its 10-second button hold), and sending settings now would put the old one back. Calibrate it again here, then this is sent."
    #else
    public static let calibrationChanged = "Not sent: the coaster's sensor calibration changed outside the app (for example with its 10-second button hold), and sending settings now would put the old one back. Calibrate on the Coaster page, then this is sent."
    #endif

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let timeZone: () -> TimeZone
    @ObservationIgnored private let clockOffset: () -> TimeInterval
    @ObservationIgnored private var lastClockOffset: TimeInterval
    @ObservationIgnored private var clockWatch: ClockWatch?
    @ObservationIgnored private let debounce: TimeInterval
    @ObservationIgnored private let logGrace: TimeInterval
    @ObservationIgnored private let reminderRestartGrace: TimeInterval
    @ObservationIgnored private let pairingHintDelay: TimeInterval
    @ObservationIgnored private let calibrationPoll: TimeInterval
    @ObservationIgnored private let logStall: TimeInterval
    @ObservationIgnored private let pendingURL: URL?
    @ObservationIgnored private var debounceWork: DispatchWorkItem?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var savingInFlight = false
    @ObservationIgnored private var encryptedWritesInFlight = 0
    @ObservationIgnored private var pairingHintWork: DispatchWorkItem?
    @ObservationIgnored private var resyncTimer: Timer?
    @ObservationIgnored private var sentOffset: Int?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var protocolErrorIsFromStatus = false
    @ObservationIgnored private var uptimeAnchor: UptimeAnchor?
    @ObservationIgnored private var anchorIsNeeded = false

    @ObservationIgnored private var logBuffer: [LogEntry] = []
    @ObservationIgnored private var logExpected = 0
    @ObservationIgnored private var logDeviceCount = 0
    @ObservationIgnored private var logRequestID = 0
    @ObservationIgnored private var logRetried = false
    @ObservationIgnored private var logArrived = 0
    @ObservationIgnored private var logFallback: (wanted: Int, got: Int)?
    @ObservationIgnored private var logMayEnlarge = false
    @ObservationIgnored private var logQueuedDrinks: Int?
    @ObservationIgnored private var logTimeout: DispatchWorkItem?

    @ObservationIgnored private var numbered: NumberedDownload?

    @ObservationIgnored private let plan: DraftValue<LightPlan>
    @ObservationIgnored private let alarmList: DraftValue<[CoasterAlarm]>
    @ObservationIgnored private let pressWish: DraftValue<CoasterPress>
    private var lampIsOn = false
    @ObservationIgnored private var lightSender: LightSender!
    @ObservationIgnored private var coasterClock = CoasterClock()
    @ObservationIgnored private var lightNowMadeAt = Date.distantPast
    @ObservationIgnored private var dimmerWork: DispatchWorkItem?
    @ObservationIgnored private var announcedTimer: (timer: CoasterTimer, end: Date?)?
    @ObservationIgnored private var unreadable: Set<CoasterCharacteristic> = []
    @ObservationIgnored private var changeNumber: [CoasterCharacteristic: Int] = [:]
    @ObservationIgnored private var wantedSharedDay: CoasterSharedDay?
    @ObservationIgnored private var refusedSharedDay: (day: CoasterSharedDay, at: Date)?
    @ObservationIgnored private var networkScanWork: DispatchWorkItem?
    @ObservationIgnored private let networkScanLimit: TimeInterval
    @ObservationIgnored private var isPaired = false

    @ObservationIgnored private var reminderAnnounced = false
    @ObservationIgnored private var reminderSeenAt: Date?
    @ObservationIgnored private var reminderEndWork: DispatchWorkItem?

    public init(transport: CoasterTransport, history: HistoryStore,
                pendingURL: URL? = nil,
                debounce: TimeInterval = 0.6,
                logGrace: TimeInterval = 0.6,
                reminderRestartGrace: TimeInterval = 12,
                pairingHintDelay: TimeInterval = 3,
                calibrationPoll: TimeInterval = 0.5,
                logStall: TimeInterval = 6,
                lightInterval: TimeInterval = 1.0 / 12,
                networkScanLimit: TimeInterval = 20,
                now: @escaping () -> Date = Date.init,
                clockOffset: @escaping () -> TimeInterval = ClockWatch.offset,
                timeZone: @escaping () -> TimeZone = { TimeZone.current }) {
        self.transport = transport
        self.history = history
        self.pendingURL = pendingURL
        self.debounce = debounce
        self.logGrace = logGrace
        self.reminderRestartGrace = reminderRestartGrace
        self.pairingHintDelay = pairingHintDelay
        self.calibrationPoll = calibrationPoll
        self.logStall = logStall
        self.now = now
        self.timeZone = timeZone
        self.clockOffset = clockOffset
        lastClockOffset = clockOffset()
        self.networkScanLimit = networkScanLimit
        plan = DraftValue(debounce: debounce, now: now, encode: { $0.encoded() }, decode: { try LightPlan(data: $0) })
        alarmList = DraftValue(debounce: debounce, now: now, encode: { CoasterAlarm.encoded($0) }, decode: { try CoasterAlarm.list(data: $0) },
                               differing: { old, new in Set(new.filter { !old.contains($0) }.map { Int($0.id) }) }, rebase: Self.keepFinished)
        pressWish = DraftValue(debounce: debounce, now: now, encode: { Self.lampAside($0).encoded() },
                               decode: { Self.lampAside(try CoasterPress(data: $0)) },
                               differing: { a, b in
                                   Set([a.action != b.action, a.isSilent != b.isSilent, a.lamp != b.lamp, a.vibration != b.vibration, a.chirp != b.chirp, a.brightness != b.brightness]
                                       .enumerated().filter(\.element).map(\.offset))
                               },
                               rebase: { edit, new, touched in
                                   func of(_ part: Int) -> CoasterPress { touched.contains(part) ? edit : new }
                                   return CoasterPress(action: of(0).action, isSilent: of(1).isSilent, lamp: of(2).lamp, vibration: of(3).vibration, chirp: of(4).chirp, brightness: of(5).brightness)
                               })
        linkSince = now()
        plan.pipe = pipe(.lightPlan)
        alarmList.pipe = pipe(.alarms)
        pressWish.pipe = pipe(.press)
        plan.onPendingChanged = { [weak self] in self?.storePending() }
        alarmList.onPendingChanged = { [weak self] in self?.storePending() }
        pressWish.onPendingChanged = { [weak self] in self?.storePending() }
        lightSender = LightSender(gap: lightInterval) { [weak self] data, done in
            guard let self else { return done(TransportError.notConnected) }
            self.encryptedWrite(.lightNow, data) { [weak self] error in
                self?.problems[.lightNow] = error.map(Self.describe)
                done(error)
            }
        }
        loadPending()
        clockWatch = ClockWatch { [weak self] in
            guard let self, !self.followClock() else { return }
            if self.timeZone().secondsFromGMT(for: self.now()) != self.sentOffset { self.syncTime() }
        }
    }

    public convenience init(transport: CoasterTransport, history: HistoryStore, pendingKey: String, now: @escaping () -> Date = Date.init,
                            timeZone: @escaping () -> TimeZone = { TimeZone.current }) {
        self.init(transport: transport, history: history, pendingURL: Self.pendingFile(pendingKey, beside: history), now: now, timeZone: timeZone)
    }
    public static func pendingFile(_ key: String, beside history: HistoryStore) -> URL {
        let folder = history.fileURL?.deletingLastPathComponent() ?? HistoryStore.defaultDirectory(), name = key.replacingOccurrences(of: "/", with: "_")
        let file = folder.appendingPathComponent(name + ".json")
        guard file.lastPathComponent.lowercased() == history.fileURL?.lastPathComponent.lowercased() else { return file }
        return folder.appendingPathComponent(name + "-unsent.json")
    }

    public var isConnected: Bool { link.isConnected }
    public var isDemo: Bool { transport.isDemo }
    public var name: String { transport.displayName }
    public var hasUnsentChanges: Bool { dirty || plan.dirty || alarmList.dirty || pressWish.dirty }


    public func start() {
        isStarted = true
        transport.onEvent = { [weak self] event in self?.handle(event) }
        transport.start()
    }

    public func stop() {
        isStarted = false
        resyncTimer?.invalidate()
        resyncTimer = nil
        if hasUnsentChanges {
            storePending()
            if isConnected { flushSettings() }
        }
        plan.stop()
        alarmList.stop()
        pressWish.stop()
        debounceWork?.cancel()
        logTimeout?.cancel()
        pairingHintWork?.cancel()
        reminderEndWork?.cancel()
        networkScanWork?.cancel()
        lightSender.reset()
        transport.stop()
        transport.onEvent = nil
        setLink(.idle)
        history.save()
    }

    private func setLink(_ state: LinkState) {
        guard state != link else { return }
        let was = link
        link = state
        linkSince = now()
        if state.isConnected && !was.isConnected { didConnect() }
        if !state.isConnected && was.isConnected { didDisconnect() }
    }

    private func handle(_ event: TransportEvent) {
        followClock()
        switch event {
        case .state(let state):
            if state.isConnected && isConnected { return refreshFeatures() }
            setLink(state)
        case .notify(.status, let data):
            applyStatus(data)
        case .notify(.log, let data):
            receiveLog(data)
        case .notify(.numberedLog, let data):
            receiveNumbered(data)
        case .notify(let characteristic, let data):
            receive(characteristic, data)
        case .rssi(let value):
            rssi = value
        }
    }

    @discardableResult
    private func followClock() -> Bool {
        let offset = clockOffset(), shift = offset - lastClockOffset
        lastClockOffset = offset
        guard abs(shift) > 0.5 else { return false }
        linkSince += shift
        lightNowMadeAt += shift
        coasterClock.move(by: shift)
        uptimeAnchor?.at += shift
        for moment in [\CoasterSession.statusReceivedAt, \.lastHeardAt, \.timerReceivedAt, \.celebratingUntil, \.reminderSeenAt] {
            self[keyPath: moment] = self[keyPath: moment]?.addingTimeInterval(shift)
        }
        if let (timer, end) = announcedTimer {
            announcedTimer = (timer, end?.addingTimeInterval(shift))
            if end != nil, isStarted { onTimerChanged?(timer) }
        }
        syncTime()
        return true
    }

    private func heard(at date: Date) { lastHeardAt = max(date, lastHeardAt ?? date) }

    private func didConnect() {
        generation += 1
        protocolError = nil
        timeSyncError = nil
        timeSyncedAt = nil
        controlStates = [:]
        refusedSharedDay = nil
        isCurrentModel = transport.supports(.numberedLog)
        features = Set(CoasterCharacteristic.allCases.filter(transport.supports))
        announcedTimer = nil
        coasterClock = CoasterClock()
        readStatus { [weak self] first in
            guard let self else { return }
            if let first, !first.clockIsSet {
                self.uptimeAnchor = UptimeAnchor(uptime: first.unixTime, at: self.statusReceivedAt ?? self.now())
                self.anchorIsNeeded = true
            } else if let anchor = self.uptimeAnchor, self.now().timeIntervalSince(anchor.at) > 3600 {
                self.uptimeAnchor = nil
            }
            self.syncTime { [weak self] in
                self?.readSettings {
                    self?.readStatus { _ in
                        self?.readNewer(CoasterCharacteristic.newer)
                        self?.syncLog(onConnect: true)
                    }
                }
            }
        }
        if resyncTimer == nil {
            resyncTimer = MainSchedule.every(3600) { [weak self] in self?.syncTime() }
        }
    }

    private func didDisconnect() {
        generation += 1
        status = nil
        statusReceivedAt = nil
        rssi = nil
        waitingForPairing = false
        encryptedWritesInFlight = 0
        pairingHintWork?.cancel()
        pairingHintWork = nil
        logTimeout?.cancel()
        logBuffer = []
        logQueuedDrinks = nil
        if numbered != nil { keepPartOfNumbered() }
        savingInFlight = false
        if !anchorIsNeeded { uptimeAnchor = nil }
        if case .syncing = syncState { syncState = .failed("The coaster disconnected during the download.") }
        if dirty { saveState = .failed(Self.notSentYet) }
        plan.didDisconnect()
        alarmList.didDisconnect()
        pressWish.didDisconnect()
        lightSender.reset()
        lightHeard = nil
        dimmerWork?.cancel()
        dimmer = LightDimmer(percent: dimmer.goal)
        endNetworkScan()
        for (op, state) in controlStates where state == .running {
            controlStates[op] = .failed("The coaster disconnected.")
        }
    }


    public func syncTime(then next: (() -> Void)? = nil) {
        guard isConnected, transport.supports(.time) else { next?(); return }
        let stamp = now(), zone = timeZone()
        let gen = generation
        sentOffset = zone.secondsFromGMT(for: stamp)
        transport.write(.time, TimeSync.encode(date: stamp, timeZone: zone)) { [weak self] error in
            guard let self, gen == self.generation else { return }
            if let error {
                self.timeSyncedAt = nil
                self.timeSyncError = Self.describe(error)
                next?()
                return
            }
            self.readStatus { [weak self] status in
                guard let self, gen == self.generation else { return }
                if let status {
                    let drift = abs(TimeInterval(status.unixTime) - self.now().timeIntervalSince1970)
                    if status.clockIsSet && drift <= 15 {
                        self.timeSyncedAt = stamp
                        self.timeSyncError = nil
                    } else {
                        self.timeSyncedAt = nil
                        self.timeSyncError = "The coaster accepted the time but its clock didn't change. Sips can't be dated until it does."
                    }
                } else {
                    self.timeSyncedAt = nil
                    self.timeSyncError = "Sent the time, but couldn't read the coaster's clock to confirm it."
                }
                next?()
            }
        }
    }


    private func readStatus(then next: ((CoasterStatus?) -> Void)? = nil) {
        guard isConnected else { return }
        let gen = generation
        transport.read(.status) { [weak self] result in
            guard let self, gen == self.generation else { return }
            var decoded: CoasterStatus?
            if case .success(let data) = result { decoded = self.applyStatus(data) }
            next?(decoded)
        }
    }

    @discardableResult
    private func applyStatus(_ data: Data) -> CoasterStatus? {
        var new: CoasterStatus
        do { new = try CoasterStatus(data: data) } catch {
            protocolError = error.localizedDescription
            protocolErrorIsFromStatus = true
            return nil
        }
        if protocolErrorIsFromStatus {
            protocolError = nil
            protocolErrorIsFromStatus = false
        }
        let old = status
        if let old, new.drinksToday > old.drinksToday, new.bottle == .lifted {
            new.bottleRaw = BottleState.on.rawValue
        }
        status = new
        let at = transport.valuesTakenAt ?? now()
        statusReceivedAt = at
        heard(at: at)
        trackReminder(old: old, new: new)
        guard let old else { return new }
        if isCurrentModel == true, old.calibrated != new.calibrated || (old.bottle == .unknown) != (new.bottle == .unknown) {
            refreshCalibration()
        }

        let elsewhere = sipsElsewhereToday
        if new.goal > 0 && Int(old.drinksToday) + elsewhere < Int(new.goal) && Int(new.drinksToday) + elsewhere >= Int(new.goal) {
            if !isLamp { celebratingUntil = now().addingTimeInterval(4) }
            onGoalReached?(new)
        }
        let newDrinks = max(0, Int(new.drinksToday) - Int(old.drinksToday))
        if newDrinks > 0 || new.logCount != old.logCount {
            syncLog(onConnect: false, newDrinks: newDrinks)
        }
        return new
    }

    private func trackReminder(old: CoasterStatus?, new: CoasterStatus) {
        let was = old?.reminding ?? false
        if new.reminding && !was {
            reminderSeenAt = now()
            if let pending = reminderEndWork {
                pending.cancel()
                reminderEndWork = nil
            } else if !reminderAnnounced {
                reminderAnnounced = true
                onReminderStarted?(new)
            }
        } else if !new.reminding && (was || (old == nil && reminderAnnounced)) {
            let ran = reminderSeenAt.map { now().timeIntervalSince($0) } ?? 0
            let sipped = old.map { new.drinksToday > $0.drinksToday } ?? false
            let gaveUp = was && !sipped && new.mode == .atDesk && ran >= CoasterProtocol.reminderGiveUpSeconds - 30
            reminderEndWork?.cancel()
            reminderEndWork = nil
            if gaveUp {
                reminderEndWork = MainSchedule.after(reminderRestartGrace) { [weak self] in
                    guard let self else { return }
                    self.reminderEndWork = nil
                    self.reminderAnnounced = false
                    self.onReminderEnded?()
                }
            } else {
                reminderAnnounced = false
                onReminderEnded?()
            }
        }
    }

    public func reminderClockSeconds(at date: Date) -> TimeInterval? {
        guard let status, let statusReceivedAt else { return nil }
        return TimeInterval(status.sinceDrinkS) + max(0, date.timeIntervalSince(statusReceivedAt))
    }

    public var lastSipDate: Date? { history.lastSip?.date }

    public enum NextReminder: Equatable, Sendable {
        case inSeconds(TimeInterval)
        case remindingNow
        case pausedAway
        case pausedBottleLifted
        case notCalibrated
    }

    public func nextReminder(at date: Date) -> NextReminder? {
        guard let status, let since = reminderClockSeconds(at: date) else { return nil }
        if status.reminding { return .remindingNow }
        if status.mode == .away { return .pausedAway }
        if isLamp { return nil }
        if status.bottle == .lifted { return .pausedBottleLifted }
        if remindersHeld(at: date) { return nil }
        let interval = TimeInterval((draft ?? deviceSettings)?.intervalMin ?? 60) * 60
        return .inSeconds(max(0, interval - since))
    }

    public var canRemindNow: Bool {
        guard isConnected, let status else { return false }
        return !status.reminding && status.mode == .atDesk && !isLamp && controlStates[.testReminder] != .running
    }

    public var remindNowHelp: String {
        guard isConnected, let status else { return "The coaster isn't connected" }
        if status.reminding { return "The coaster is already reminding" }
        if status.mode == .away { return "The coaster doesn't remind while it is set to away" }
        if isLamp { return "The coaster is a lamp right now. Reminders are resting" }
        return "Start a reminder on the coaster now"
    }

    public var canUndoLastSip: Bool {
        isConnected && (status?.drinksToday ?? 0) > 0 && controlStates[.undoLast] != .running
    }

    public func isCelebrating(at date: Date) -> Bool {
        guard let until = celebratingUntil else { return false }
        return date < until
    }


    private func readSettings(then next: (() -> Void)? = nil) {
        guard isConnected else { return }
        let gen = generation
        transport.read(.settings) { [weak self] result in
            guard let self, gen == self.generation else { return }
            switch result {
            case .success(let data):
                do {
                    let s = try CoasterSettings(data: data)
                    self.deviceSettings = s
                    if self.dirty, self.draft != nil {
                        self.flushSettings()
                    } else {
                        self.draft = s
                        self.saveState = .idle
                    }
                } catch {
                    self.protocolError = error.localizedDescription
                    self.protocolErrorIsFromStatus = false
                }
            case .failure(let error):
                self.protocolError = "Couldn't read the settings: \(Self.describe(error))"
                self.protocolErrorIsFromStatus = false
            }
            next?()
        }
    }

    public func edit(_ change: (inout CoasterSettings) -> Void) {
        guard var s = draft else { return }
        change(&s)
        s = s.sanitized()
        guard s != draft else { return }
        draft = s
        dirty = true
        storePending()
        saveState = .pending
        debounceWork?.cancel()
        debounceWork = MainSchedule.after(debounce) { [weak self] in self?.flushSettings() }
    }

    public var calibrationOutOfStep: Bool {
        guard isCurrentModel != true, let status, let device = deviceSettings else { return false }
        return status.calibrated != device.isCalibrated
    }

    private var isCalibrating: Bool {
        controlStates[.calibrateWithBottle] == .running || controlStates[.calibrateEmpty] == .running
    }

    public func flushSettings() {
        debounceWork?.cancel()
        debounceWork = nil
        guard dirty, var out = draft else { return }
        guard isConnected else {
            saveState = .failed(Self.notSentYet)
            return
        }
        guard !savingInFlight else { return }
        guard !isCalibrating else { return }
        guard !calibrationOutOfStep else {
            saveState = .failed(Self.calibrationChanged)
            return
        }
        out.tzOffsetMin = Int32(timeZone().secondsFromGMT(for: now()) / 60)
        if let device = deviceSettings {
            out.psEmpty = device.psEmpty
            out.psBottle = device.psBottle
        }
        let sent = draft
        let data = out.encoded()
        savingInFlight = true
        saveState = .saving
        let gen = generation
        encryptedWrite(.settings, data) { [weak self] error in
            guard let self, gen == self.generation else { return }
            if let error {
                self.savingInFlight = false
                if error as? TransportError == .overtaken { return self.giveWay(sent) }
                self.saveState = .failed(Self.describe(error))
                return
            }
            self.transport.read(.settings) { [weak self] result in
                guard let self, gen == self.generation else { return }
                self.savingInFlight = false
                switch result {
                case .success(let echo) where echo == data:
                    self.deviceSettings = out
                    if self.draft == sent {
                        self.dirty = false
                        self.storePending()
                        self.draft = out
                        self.saveState = .saved(self.now())
                    } else {
                        self.flushSettings()
                    }
                case .success:
                    self.saveState = .failed(Self.notKept)
                case .failure(let error):
                    self.saveState = .failed(Self.describe(error))
                }
            }
        }
    }

    private func giveWay(_ sent: CoasterSettings?) {
        guard draft == sent else { return flushSettings() }
        dirty = false
        storePending()
        saveState = .failed(Self.describe(TransportError.overtaken))
        let gen = generation
        transport.read(.settings) { [weak self] result in
            guard let self, gen == self.generation, case .success(let data) = result, let held = try? CoasterSettings(data: data) else { return }
            self.deviceSettings = held
            if !self.dirty { self.draft = held }
        }
    }

    public func retrySave() {
        guard dirty else { return }
        flushSettings()
    }

    public func restoreDefaults() {
        let d = CoasterSettings()
        edit { s in
            s.intervalMin = d.intervalMin; s.goalSips = d.goalSips
            s.minLiftMs = d.minLiftMs; s.maxLiftMs = d.maxLiftMs
            s.hue = d.hue; s.escalate = d.escalate
            s.quietStart = d.quietStart; s.quietEnd = d.quietEnd
        }
    }


    private struct PendingFile: Codable {
        var settings: Data?
        var lightPlan: Data?
        var alarms: Data?
        var press: Data?
        var pressParts: [Int]?
    }

    private func loadPending() {
        guard let pendingURL, let data = try? Data(contentsOf: pendingURL),
              let file = try? JSONDecoder().decode(PendingFile.self, from: data) else { return }
        if let bytes = file.settings, let settings = try? CoasterSettings(data: bytes).sanitized() {
            draft = settings
            dirty = true
            saveState = .failed(Self.notSentYet)
        }
        if let bytes = file.lightPlan { plan.restore(bytes) }
        if let bytes = file.alarms { alarmList.restore(bytes) }
        if let bytes = file.press { pressWish.restore(bytes, parts: file.pressParts) }
    }

    private func storePending() {
        guard let pendingURL else { return }
        guard hasUnsentChanges else {
            try? FileManager.default.removeItem(at: pendingURL)
            return
        }
        try? FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = PendingFile(settings: dirty ? draft?.encoded() : nil, lightPlan: plan.pending,
                               alarms: alarmList.pending, press: pressWish.pending, pressParts: pressWish.pendingParts)
        try? JSONEncoder().encode(file).write(to: pendingURL, options: .atomic)
    }


    public func send(_ opcode: ControlOpcode) {
        guard isConnected else {
            controlStates[opcode] = .failed(Self.describe(TransportError.notConnected))
            return
        }
        guard controlStates[opcode] != .running else { return }
        let before = status
        if opcode == .undoLast, let before, before.drinksToday == 0 {
            controlStates[opcode] = .failed("There is no sip to undo today.")
            return
        }
        if opcode == .testReminder, let before, before.mode == .away {
            controlStates[opcode] = .failed("The coaster doesn't remind while it is set to away.")
            return
        }
        if opcode == .testReminder, isLamp {
            controlStates[opcode] = .failed(Self.lampRests)
            return
        }
        if case .feel = opcode, !supportsPress {
            controlStates[opcode] = .failed(Self.needsNewerCoaster)
            return
        }
        if case .feel = opcode, !features.contains(.time) {
            controlStates[opcode] = .failed(Self.feelNeedsBluetooth)
            return
        }
        controlStates[opcode] = .running
        if isCurrentModel == true && (opcode == .calibrateWithBottle || opcode == .calibrateEmpty) { return calibrate(opcode) }
        let gen = generation
        if case .feel = opcode {
            let asked = now()
            return pressWish.settle { [weak self] problem in
                guard let self, gen == self.generation else { return }
                let problem = problem ?? (self.now().timeIntervalSince(asked) > Self.feelPatience ? Self.feelTooLate : nil)
                if let problem { self.controlStates[opcode] = .failed(problem) } else { self.transmit(opcode, before: before) }
            }
        }
        transmit(opcode, before: before)
    }

    private func transmit(_ opcode: ControlOpcode, before: CoasterStatus?) {
        let gen = generation, asked = now()
        encryptedWrite(.control, opcode.encoded) { [weak self] error in
            guard let self, gen == self.generation else { return }
            if let error {
                self.controlStates[opcode] = .failed(Self.describe(error))
                return
            }
            switch opcode {
            case .calibrateWithBottle, .calibrateEmpty:
                self.adoptCalibration(after: opcode)
            case .findMe, .feel:
                self.controlStates[opcode] = .sent(self.now())
            case .undoLast, .testReminder, .turnOn, .turnOff, .offUntilBack, .skipReminder, .hadDrink:
                self.confirm(opcode, before: before, asked: asked)
            }
        }
    }

    private func confirm(_ opcode: ControlOpcode, before: CoasterStatus?, asked: Date) {
        let gen = generation
        transport.read(.status) { [weak self] result in
            guard let self, gen == self.generation else { return }
            guard case .success(let data) = result, let after = self.applyStatus(data) else {
                self.controlStates[opcode] = .failed("Sent, but couldn't read the coaster's status to confirm it.")
                return
            }
            switch opcode {
            case .testReminder:
                if after.reminding {
                    self.controlStates[opcode] = .done(self.now())
                } else if after.mode == .away {
                    self.controlStates[opcode] = .failed("The coaster doesn't remind while it is set to away.")
                } else if self.isLamp {
                    self.controlStates[opcode] = .failed(Self.lampRests)
                } else {
                    self.controlStates[opcode] = .failed(Self.noEffect)
                }
            case .turnOn, .turnOff, .offUntilBack:
                let wanted: CoasterMode = opcode == .turnOn ? .atDesk : .away
                self.controlStates[opcode] = after.mode == wanted ? .done(self.now()) : .failed(Self.noEffect)
            case .skipReminder:
                self.controlStates[opcode] = after.reminding ? .failed(Self.noEffect) : .done(self.now())
            case .hadDrink:
                let began = self.statusReceivedAt?.addingTimeInterval(-TimeInterval(after.sinceDrinkS)) ?? .distantPast
                let worked = began >= asked && after.mode == .atDesk && !self.isLamp && !after.reminding
                self.controlStates[opcode] = worked ? .done(self.now()) : .sent(self.now())
            case .undoLast:
                if let before, after.drinksToday < before.drinksToday {
                    if self.history.markLastUndone(now: self.now()) { self.history.save() }
                    self.controlStates[opcode] = .done(self.now())
                } else {
                    self.controlStates[opcode] = .failed(Self.noEffect)
                }
            default:
                break
            }
        }
    }

    private func calibrate(_ opcode: ControlOpcode) {
        guard var blank = deviceSettings else {
            controlStates[opcode] = .failed("The coaster's settings haven't been read yet. Try again in a moment.")
            return
        }
        blank.tzOffsetMin = Int32(timeZone().secondsFromGMT(for: now()) / 60)
        blank.psEmpty = 0
        blank.psBottle = 0
        let gen = generation, bytes = blank.encoded()
        encryptedWrite(.settings, bytes) { [weak self] error in
            guard let self, gen == self.generation else { return }
            if let error { return self.endCalibration(opcode, .failed(Self.describe(error))) }
            self.transport.read(.settings) { [weak self] result in
                guard let self, gen == self.generation else { return }
                guard case .success(let echo) = result, echo == bytes else {
                    return self.endCalibration(opcode, .failed(Self.noEffect))
                }
                self.encryptedWrite(.control, opcode.encoded) { [weak self] error in
                    guard let self, gen == self.generation else { return }
                    if let error { return self.endCalibration(opcode, .failed(Self.describe(error))) }
                    let tries = Int((CoasterProtocol.calibrationLimitSeconds / 0.5).rounded(.up))
                    self.awaitCalibration(opcode, triesLeft: tries)
                }
            }
        }
    }

    private func awaitCalibration(_ opcode: ControlOpcode, triesLeft: Int) {
        let gen = generation
        MainSchedule.after(calibrationPoll) { [weak self] in
            guard let self, gen == self.generation else { return }
            self.transport.read(.settings) { [weak self] result in
                guard let self, gen == self.generation else { return }
                if case .success(let data) = result, let after = try? CoasterSettings(data: data), after.psEmpty != 0 || after.psBottle != 0 {
                    self.adopt(calibrationFrom: after)
                    self.endCalibration(opcode, .done(self.now()))
                } else if triesLeft > 1 {
                    self.awaitCalibration(opcode, triesLeft: triesLeft - 1)
                } else {
                    self.endCalibration(opcode, .failed(opcode == .calibrateWithBottle
                        ? "That didn't work; the coaster keeps its previous calibration. The sensor sees too little difference to the empty coaster: calibrate it empty first, then again with the bottle on."
                        : "That didn't work; the coaster keeps its previous calibration. Strong light may be falling into the sensor: move the coaster into the shade and try again."))
                }
            }
        }
    }

    private func endCalibration(_ opcode: ControlOpcode, _ result: ControlState) {
        controlStates[opcode] = result
        if dirty { flushSettings() }
    }

    private func adopt(calibrationFrom s: CoasterSettings) {
        deviceSettings?.psEmpty = s.psEmpty
        deviceSettings?.psBottle = s.psBottle
        draft?.psEmpty = s.psEmpty
        draft?.psBottle = s.psBottle
    }

    private func refreshCalibration() {
        guard isConnected, !savingInFlight, !isCalibrating else { return }
        let gen = generation
        transport.read(.settings) { [weak self] result in
            guard let self, gen == self.generation, !self.savingInFlight,
                  case .success(let data) = result, let s = try? CoasterSettings(data: data),
                  s.psEmpty != 0 || s.psBottle != 0 else { return }
            self.adopt(calibrationFrom: s)
        }
    }

    private func adoptCalibration(after opcode: ControlOpcode) {
        let gen = generation
        transport.read(.status) { [weak self] result in
            guard let self, gen == self.generation else { return }
            guard case .success(let data) = result, let s = self.applyStatus(data),
                  var device = self.deviceSettings else {
                self.controlStates[opcode] = .failed("Calibrated, but couldn't confirm it. Reconnect before changing settings.")
                return
            }
            if opcode == .calibrateWithBottle { device.psBottle = s.prox } else { device.psEmpty = s.prox }
            device.tzOffsetMin = Int32(self.timeZone().secondsFromGMT(for: self.now()) / 60)
            var out = (self.dirty ? nil : self.draft) ?? device
            out.psEmpty = device.psEmpty
            out.psBottle = device.psBottle
            out.tzOffsetMin = device.tzOffsetMin
            let bytes = out.encoded()
            self.encryptedWrite(.settings, bytes) { [weak self] error in
                guard let self, gen == self.generation else { return }
                if let error {
                    self.controlStates[opcode] = .failed("Calibrated, but couldn't store it safely: \(Self.describe(error))")
                    return
                }
                self.deviceSettings = out
                if !self.dirty { self.draft = out }
                if opcode == .calibrateWithBottle && !out.isCalibrated {
                    self.controlStates[opcode] = .failed("The sensor reads the same with and without the bottle. Calibrate the empty coaster first, then try again with the bottle on.")
                } else {
                    self.controlStates[opcode] = .done(self.now())
                }
                self.readStatus { [weak self] _ in
                    guard let self else { return }
                    if self.dirty { self.flushSettings() }
                }
            }
        }
    }


    public func syncLog(onConnect: Bool = false, newDrinks: Int = 0, everything: Bool = false) {
        guard isConnected, let status else { return }
        if transport.supports(.numberedLog) { return syncNumbered(everything: everything) }
        if case .syncing = syncState {
            if !everything { logQueuedDrinks = (logQueuedDrinks ?? 0) + newDrinks }
            return
        }
        let deviceCount = Int(status.logCount)
        let back = everything ? deviceCount : LogRequest.entriesNeeded(
            deviceCount: deviceCount, lastSyncedCount: history.lastLogCount, onConnect: onConnect, newDrinks: newDrinks)
        guard back > 0 else {
            if history.lastLogCount != deviceCount { history.lastLogCount = deviceCount; history.save() }
            syncState = .upToDate(now())
            return
        }
        logDeviceCount = deviceCount
        logRetried = false
        logArrived = 0
        logFallback = nil
        logMayEnlarge = !everything && onConnect && deviceCount >= CoasterProtocol.logCapacity && back < deviceCount
        requestLog(back: min(back, deviceCount))
    }

    private func requestLog(back: Int) {
        logRequestID += 1
        let id = logRequestID
        logBuffer = []
        logExpected = back
        syncState = .syncing(received: 0, expected: back)
        armLogTimeout(10)
        let gen = generation
        transport.write(.log, LogRequest.encode(back: UInt16(clamping: back))) { [weak self] error in
            guard let self, gen == self.generation, id == self.logRequestID else { return }
            guard case .syncing = self.syncState else { return }
            if let error {
                self.logTimeout?.cancel()
                self.logBuffer = []
                self.syncState = .failed(Self.describe(error))
                return
            }
            self.armLogTimeout(self.logGrace)
        }
    }

    private func receiveLog(_ data: Data) {
        guard case .syncing = syncState else { return }
        guard let entry = try? LogEntry(data: data) else {
            protocolError = CodecError.wrongSize(what: "log entry", expected: LogEntry.byteSize, got: data.count).localizedDescription
            protocolErrorIsFromStatus = false
            return
        }
        logBuffer.append(entry)
        heard(at: now())
        if logBuffer.count >= logExpected {
            finishLog()
        } else {
            syncState = .syncing(received: logBuffer.count, expected: logExpected)
            armLogTimeout(2.5)
        }
    }

    private func armLogTimeout(_ seconds: TimeInterval) {
        logTimeout?.cancel()
        logTimeout = MainSchedule.after(seconds) { [weak self] in self?.finishLog() }
    }

    private func finishLog() {
        logTimeout?.cancel()
        logTimeout = nil
        guard case .syncing = syncState else { return }
        let got = logBuffer
        let expected = logExpected
        logBuffer = []
        logArrived += got.count
        let reachedKnownGround = got.first.map { history.contains($0) } ?? false
        history.merge(got, anchor: uptimeAnchor)

        if got.count < expected {
            history.save()
            if !logRetried {
                logRetried = true
                return requestLog(back: expected)
            }
            if logFallback == nil, expected > LogRequest.probeCount {
                logFallback = (expected, got.count)
                logRetried = true
                return requestLog(back: LogRequest.probeCount)
            }
            let wanted = logFallback?.wanted ?? expected
            syncState = .failed(logArrived == 0
                ? "The coaster acknowledged the request but sent none of its \(wanted) log entries."
                : "The coaster stopped part-way through its log (\(wanted) entries), so some sips may be missing here. \(Self.downloadAgain) repeats the request; this older coaster can't resume or send the log in pieces.")
            logQueuedDrinks = nil
            return
        }

        if let fallback = logFallback {
            history.save()
            syncState = .failed("Only the newest \(expected) sips could be downloaded. The coaster stopped after \(fallback.got) of \(fallback.wanted) when asked for more; this older coaster can't resume or send the log in pieces.")
            logQueuedDrinks = nil
            return
        }

        if logMayEnlarge && !reachedKnownGround && expected < logDeviceCount {
            return requestLog(back: min(logDeviceCount, expected * 4))
        }

        history.lastLogCount = logDeviceCount
        history.save()
        anchorIsNeeded = false
        syncState = .upToDate(now())
        if let queued = logQueuedDrinks {
            logQueuedDrinks = nil
            syncLog(onConnect: false, newDrinks: max(queued, 1))
        }
    }


    private struct NumberedDownload {
        var checks: LogPosition?
        var next: UInt32
        var entries: [NumberedLogEntry] = []
        var stalls = 0
        var again = false
    }

    private func syncNumbered(everything: Bool) {
        if case .syncing = syncState { numbered?.again = true; return }
        let known = everything ? nil : history.logPosition
        numbered = NumberedDownload(checks: known, next: known.map { $0.next &- 1 } ?? 0)
        requestNumbered()
    }

    private func requestNumbered() {
        guard let download = numbered else { return }
        logRequestID += 1
        let id = logRequestID, gen = generation
        syncState = .syncing(received: download.entries.count, expected: download.checks == nil ? Int(status?.logCount ?? 0) : 0)
        armNumberedTimeout()
        transport.write(.numberedLog, NumberedLogEntry.request(from: download.next)) { [weak self] error in
            guard let self, let error, gen == self.generation, id == self.logRequestID, self.numbered != nil else { return }
            self.stopNumbered(Self.describe(error))
        }
    }

    private func armNumberedTimeout() {
        logTimeout?.cancel()
        logTimeout = MainSchedule.after(logStall) { [weak self] in
            guard let self, self.numbered != nil else { return }
            self.numbered?.stalls += 1
            if self.numbered!.stalls < 3 { self.requestNumbered() }
            else { self.stopNumbered("The coaster stopped sending its log. What arrived is kept, and the next download carries on from there.") }
        }
    }

    private func receiveNumbered(_ data: Data) {
        guard var download = numbered else { return }
        guard let e = try? NumberedLogEntry(data: data) else {
            protocolError = CodecError.wrongSize(what: "numbered log entry", expected: NumberedLogEntry.byteSize, got: data.count).localizedDescription
            protocolErrorIsFromStatus = false
            return
        }
        heard(at: now())
        if let known = download.checks {
            download.checks = nil
            if known.isLast(e) {
                download.next = known.next
                numbered = download
                return armNumberedTimeout()
            }
            if e.isEndMark || e.number < known.next {
                download.next = 0
                numbered = download
                return requestNumbered()
            }
        }
        if e.isEndMark { numbered = download; return finishNumbered(next: e.number) }
        guard e.number >= download.next else { return }
        download.entries.append(e)
        download.next = e.number &+ 1
        download.stalls = 0
        numbered = download
        if case .syncing(_, let expected) = syncState { syncState = .syncing(received: download.entries.count, expected: expected) }
        armNumberedTimeout()
    }

    private func finishNumbered(next: UInt32) {
        guard let download = numbered else { return }
        logTimeout?.cancel()
        numbered = nil
        history.merge(download.entries.map(\.entry), anchor: uptimeAnchor)
        if let last = download.entries.last { history.logPosition = LogPosition(after: last) }
        else if next == 0 { history.logPosition = nil }
        history.lastLogCount = Int(status?.logCount ?? 0)
        history.save()
        anchorIsNeeded = false
        syncState = .upToDate(now())
        if download.again { syncNumbered(everything: false) }
    }

    private func stopNumbered(_ message: String) {
        logTimeout?.cancel()
        keepPartOfNumbered()
        syncState = .failed(message)
    }

    private func keepPartOfNumbered() {
        guard let download = numbered else { return }
        numbered = nil
        let dated = Array(download.entries.prefix { $0.entry.hasValidTime })
        guard let last = dated.last else { return }
        history.merge(dated.map(\.entry))
        history.logPosition = LogPosition(after: last)
        history.save()
    }


    public var supportsTimer: Bool { features.contains(.timer) }
    public var supportsPresence: Bool { features.contains(.presence) }
    public var supportsIdentity: Bool { features.contains(.identity) }
    public var supportsNetwork: Bool { features.contains(.network) }
    public var supportsLightPlan: Bool { features.contains(.lightPlan) }
    public var supportsAlarms: Bool { features.contains(.alarms) }
    public var supportsPress: Bool { features.contains(.press) }

    public var isOn: Bool? { status.map { $0.mode == .atDesk } }

    private func refreshFeatures() {
        let had = features
        features = Set(CoasterCharacteristic.allCases.filter(transport.supports))
        isCurrentModel = transport.supports(.numberedLog)
        readNewer(CoasterCharacteristic.newer.filter { !had.contains($0) || $0 == .timer || $0 == .lightNow })
    }

    private func readNewer(_ list: [CoasterCharacteristic]) {
        for c in list where transport.supports(c) {
            switch c {
            case .lightPlan: plan.didConnect()
            case .alarms: alarmList.didConnect()
            case .press: pressWish.didConnect()
            case .network: if isPaired { refreshNetwork() }
            default: readBack(c)
            }
        }
    }

    private func readBack(_ c: CoasterCharacteristic, then next: ((Data?) -> Void)? = nil) {
        guard isConnected else { return }
        let gen = generation
        transport.read(c) { [weak self] result in
            guard let self, gen == self.generation else { return }
            let data = try? result.get()
            if let data { self.receive(c, data) }
            if c == .sharedDay, next == nil {
                if data == nil { self.sharedDay = nil }
                self.sendSharedDay()
            }
            next?(data)
        }
    }

    private func receive(_ c: CoasterCharacteristic, _ data: Data) {
        do {
            switch c {
            case .timer: applyTimer(try CoasterTimer(data: data))
            case .presence: presence = try CoasterPresence(data: data)
            case .identity: identity = try CoasterIdentity.decode(data)
            case .sharedDay: sharedDay = try CoasterSharedDay(data: data)
            case .network: applyNetwork(try NetworkMessage(data: data))
            case .lightPlan: try plan.receive(data)
            case .alarms: try alarmList.receive(data)
            case .press:
                try pressWish.receive(data)
                hearPress(data)
            case .lightNow:
                let new = try LightNow(data: data), at = transport.valuesTakenAt ?? now()
                coasterClock.hear(new.coasterMs, at: at)
                lightNowMadeAt = coasterClock.date(of: new.coasterMs, near: at) ?? at
                lightHeard = new
            case .settings, .status, .log, .time, .control, .numberedLog: return
            }
            heard(at: transport.valuesTakenAt ?? now())
            if unreadable.remove(c) != nil { problems[c] = nil }
        } catch {
            unreadable.insert(c)
            problems[c] = error.localizedDescription
        }
    }

    private func pipe(_ c: CoasterCharacteristic) -> CharacteristicPipe {
        CharacteristicPipe(
            isConnected: { [weak self] in self?.isConnected ?? false },
            isSupported: { [weak self] in self?.transport.supports(c) ?? false },
            write: { [weak self] data, done in
                guard let self else { return }
                let gen = self.generation
                self.encryptedWrite(c, data) { [weak self] error in if gen == self?.generation { done(error) } }
            },
            read: { [weak self] done in
                guard let self else { return }
                let gen = self.generation
                self.transport.read(c) { [weak self] result in
                    guard let self, gen == self.generation else { return }
                    if c == .press, case .success(let data) = result { self.hearPress(data) }
                    done(result)
                }
            })
    }

    private func change(_ c: CoasterCharacteristic, to data: Data, then: @escaping (Bool) -> Void) {
        guard isConnected else {
            problems[c] = Self.describe(TransportError.notConnected)
            return then(false)
        }
        guard transport.supports(c) else {
            problems[c] = Self.needsNewerCoaster
            return then(false)
        }
        changeNumber[c, default: 0] += 1
        let number = changeNumber[c]!
        let finish = { [weak self] (problem: String?) in
            guard let self, number == self.changeNumber[c] else { return }
            self.problems[c] = problem
            then(problem == nil)
            if problem != nil { self.readBack(c) { _ in } }
        }
        let gen = generation
        encryptedWrite(c, data) { [weak self] error in
            guard let self else { return }
            guard gen == self.generation else { return finish(Self.describe(TransportError.notConnected)) }
            if let error { return finish(Self.describe(error)) }
            self.transport.read(c) { [weak self] result in
                guard let self else { return }
                guard gen == self.generation else { return finish(Self.describe(TransportError.notConnected)) }
                switch result {
                case .success(let echo): finish(echo == data ? nil : Self.notKept)
                case .failure(let error): finish(Self.describe(error))
                }
            }
        }
    }


    public func send(_ command: TimerCommand, completion: ((Bool) -> Void)? = nil) {
        func fail(_ why: String) { problems[.timer] = why; completion?(false) }
        guard isConnected else { return fail(Self.describe(TransportError.notConnected)) }
        guard transport.supports(.timer) else { return fail(Self.needsNewerCoaster) }
        guard command.isValid else { return fail("A timer can be 1 second to 24 hours long.") }
        let before = timer, alarmRang = lightHeard?.source == .alarmRinging, gen = generation
        encryptedWrite(.timer, command.encoded()) { [weak self] error in
            guard let self else { return }
            guard gen == self.generation else { return fail(Self.describe(TransportError.notConnected)) }
            if let error { return fail(Self.describe(error)) }
            self.transport.read(.timer) { [weak self] result in
                guard let self else { return }
                guard gen == self.generation else { return fail(Self.describe(TransportError.notConnected)) }
                guard case .success(let data) = result, let after = try? CoasterTimer(data: data) else {
                    return fail("Sent, but couldn't read the coaster's timer to confirm it.")
                }
                self.applyTimer(after)
                guard Self.shows(after, command, before: before, alarmRang: alarmRang) else { return fail(Self.noEffect) }
                self.problems[.timer] = nil
                completion?(true)
            }
        }
    }

    private static func shows(_ after: CoasterTimer, _ command: TimerCommand, before: CoasterTimer?, alarmRang: Bool) -> Bool {
        switch command {
        case .start(let seconds, _, _): return after.phase != .idle && abs(after.total - Double(seconds)) < 0.5
        case .pause: return after.phase == .paused
        case .resume: return after.phase == .running || after.phase == .ringing
        case .stop: return after.phase == .idle || (alarmRang && after.phase != .ringing)
        case .add: return after.phase == .running || after.phase == .paused
        }
    }

    private func applyTimer(_ new: CoasterTimer) {
        let at = transport.valuesTakenAt ?? now()
        timer = new
        timerReceivedAt = at
        let end = new.phase == .running ? at.addingTimeInterval(new.remaining) : nil
        if let (old, oldEnd) = announcedTimer, old.phase == new.phase, old.flags == new.flags, old.hue == new.hue, old.total == new.total {
            switch (end, oldEnd) {
            case let (end?, oldEnd?) where abs(end.timeIntervalSince(oldEnd)) <= 1.5: return
            case (nil, nil) where old.remaining == new.remaining: return
            default: break
            }
        }
        announcedTimer = (new, end)
        onTimerChanged?(new)
    }

    public func timerRemaining(at date: Date) -> TimeInterval? {
        guard let timer, let timerReceivedAt else { return nil }
        switch timer.phase {
        case .idle: return nil
        case .running: return max(0, timer.remaining - max(0, date.timeIntervalSince(timerReceivedAt)))
        case .paused: return timer.remaining
        case .ringing: return 0
        }
    }


    public func setPresence(_ new: CoasterPresence) {
        let old = presence, wanted = new.sanitized()
        presence = wanted
        change(.presence, to: wanted.encoded()) { [weak self] ok in if !ok { self?.presence = old } }
    }

    public func setIdentity(_ name: String) {
        guard let wanted = CoasterIdentity.clean(name) else {
            problems[.identity] = "A name needs at least one letter or number."
            return
        }
        let old = identity
        identity = wanted
        change(.identity, to: Data(wanted.utf8)) { [weak self] ok in if !ok { self?.identity = old } }
    }

    public func setSharedDay(sipsElsewhere: Int, on date: Date) {
        wantedSharedDay = CoasterSharedDay(localDay: CoasterSharedDay.localDay(of: date, timeZone: timeZone()),
                                           sipsElsewhere: UInt16(clamping: sipsElsewhere))
        if isConnected { sendSharedDay() }
    }

    private func sendSharedDay() {
        guard let wanted = wantedSharedDay, wanted.localDay == CoasterSharedDay.localDay(of: now(), timeZone: timeZone()),
              wanted != sharedDay, transport.supports(.sharedDay) else { return }
        if let refused = refusedSharedDay, refused.day == wanted, abs(now().timeIntervalSince(refused.at)) < 60 { return }
        let old = sharedDay
        sharedDay = wanted
        change(.sharedDay, to: wanted.encoded()) { [weak self] ok in
            guard let self else { return }
            if !ok { self.sharedDay = old }
            self.refusedSharedDay = ok ? nil : (wanted, self.now())
        }
    }

    public var sipsElsewhereToday: Int {
        guard let day = sharedDay, day.localDay == CoasterSharedDay.localDay(of: now(), timeZone: timeZone()) else { return 0 }
        return Int(day.sipsElsewhere)
    }


    public func refreshNetwork() {
        guard transport.supports(.network) else { return }
        readBack(.network) { _ in }
    }

    public func sendNetwork(_ command: NetworkCommand, completion: ((Bool) -> Void)? = nil) {
        func fail(_ why: String) { problems[.network] = why; completion?(false) }
        guard isConnected else { return fail(Self.describe(TransportError.notConnected)) }
        guard transport.supports(.network) else { return fail(Self.needsNewerCoaster) }
        guard command.isValid else {
            if case .joinWiFi(_, let password) = command, !password.isEmpty { return fail("A Wi-Fi password has 8 to 63 characters.") }
            return fail("The coaster can't take these details.")
        }
        if command == .scan {
            isScanningNetworks = true
            networkScanWork?.cancel()
            networkScanWork = MainSchedule.after(networkScanLimit) { [weak self] in self?.endNetworkScan() }
        }
        let gen = generation
        encryptedWrite(.network, command.encoded()) { [weak self] error in
            guard let self else { return }
            let error = gen == self.generation ? error : TransportError.notConnected
            if let error {
                if command == .scan { self.endNetworkScan() }
                return fail(Self.describe(error))
            }
            self.problems[.network] = nil
            if command != .scan { self.refreshNetwork() }
            completion?(true)
        }
    }

    private func applyNetwork(_ message: NetworkMessage) {
        switch message {
        case .state(let state): network = state
        case .found(let found):
            if found.count == 0 { networksFound = []; return endNetworkScan() }
            if found.index == 0 { networksFound = [] }
            networksFound.removeAll { $0.index == found.index }
            networksFound.append(found)
            networksFound.sort { $0.index < $1.index }
            if found.index == found.count - 1 { endNetworkScan() }
        }
    }

    private func endNetworkScan() {
        isScanningNetworks = false
        networkScanWork?.cancel()
        networkScanWork = nil
    }


    public var lightPlan: LightPlan? { plan.draft }
    public var lightPlanSave: SaveState { plan.saveState }
    public var deviceLightPlan: LightPlan? { plan.device }
    public func editLightPlan(_ change: (inout LightPlan) -> Void) { plan.edit(change) }

    public var alarms: [CoasterAlarm]? { alarmList.draft }
    public var alarmsSave: SaveState { alarmList.saveState }
    public func editAlarms(_ change: (inout [CoasterAlarm]) -> Void) { alarmList.edit(change) }

    public var press: CoasterPress? {
        guard supportsPress || !isConnected, var press = pressWish.draft else { return nil }
        press.isLampOn = lampIsOn
        return press
    }
    public var pressSave: SaveState { pressWish.saveState }
    public func editPress(_ change: (inout CoasterPress) -> Void) {
        pressWish.edit { press in
            press.isLampOn = lampIsOn
            change(&press)
        }
    }
    public func canFeel(_ what: CoasterFeel) -> Bool {
        guard isConnected, features.contains(.time), let press, let status, status.mode == .atDesk, !status.reminding,
              timer?.phase != .ringing, lightHeard?.source.isAlert != true else { return false }
        return what == .chirp ? press.chirpLoudness > 0 : press.vibrationForce > 0
    }
    public var isLamp: Bool { isConnected && supportsPress && lampIsOn }

    private func hearPress(_ data: Data) {
        guard let press = try? CoasterPress(data: data) else { return }
        if press.isLampOn != lampIsOn { lampIsOn = press.isLampOn }
        guard Double(press.brightness) != dimmer.goal else { return }
        dimmerWork?.cancel()
        guard let ms = coasterMs(at: transport.valuesTakenAt ?? now()) else { return dimmer = LightDimmer(percent: Double(press.brightness)) }
        dimmer.turn(to: Double(press.brightness), at: ms)
        dimmerWork = MainSchedule.after(LightDimmer.glideMs / 1000) { [weak self] in
            if let self { self.dimmer = LightDimmer(percent: self.dimmer.goal) }
        }
    }
    private static func lampAside(_ press: CoasterPress) -> CoasterPress {
        var press = press
        press.isLampOn = false
        return press
    }

    public func flushLight() { plan.flush(); alarmList.flush(); pressWish.flush() }

    private static func keepFinished(_ edit: [CoasterAlarm], _ new: [CoasterAlarm], _ touched: Set<Int>) -> [CoasterAlarm] {
        edit.map { alarm in
            guard alarm.once, alarm.isOn, !touched.contains(Int(alarm.id)), let now = new.first(where: { $0.id == alarm.id }), !now.isOn else { return alarm }
            return now
        }
    }

    public func setLight(_ hold: LightHold) {
        guard isConnected else { problems[.lightNow] = Self.describe(TransportError.notConnected); return }
        guard transport.supports(.lightNow) else { problems[.lightNow] = Self.needsNewerCoaster; return }
        if case .lamp(let look) = hold {
            guard transport.supports(.press) else { problems[.lightNow] = Self.needsNewerCoaster; return }
            if pressWish.dirty {
                if let look { editPress { $0.lamp = look } }
                pressWish.flush()
            }
        }
        lightSender.send(hold)
    }

    public func coasterMs(at date: Date) -> Double? { lightHeard == nil ? nil : coasterClock.ms(at: date) }

    public func nextEvent(at date: Date) -> NextEvent? {
        if let light = lightHeard {
            guard let kind = light.nextKind, !(isLamp && kind == .drinkReminder) else { return nil }
            let due = lightNowMadeAt.addingTimeInterval(Double(light.nextInMs) / 1000)
            guard due > date.addingTimeInterval(-2) else { return nil }
            return NextEvent(kind: kind, date: due, start: due.addingTimeInterval(-Double(light.nextSpanMs) / 1000),
                             hue: light.nextHue, saturation: light.nextSaturation)
        }
        var found: [NextEvent] = []
        if let timer, timer.phase == .running, let left = timerRemaining(at: date), left > 0 {
            let due = date.addingTimeInterval(left)
            found.append(NextEvent(kind: .timer, date: due, start: due.addingTimeInterval(-timer.total), hue: timer.hue, saturation: 230))
        }
        if case .inSeconds(let left)? = nextReminder(at: date), let settings = draft ?? deviceSettings {
            let due = date.addingTimeInterval(left)
            found.append(NextEvent(kind: .drinkReminder, date: due, start: due.addingTimeInterval(-Double(settings.intervalMin) * 60),
                                   hue: settings.hue, saturation: 230))
        }
        return found.min { $0.date < $1.date }
    }

    private func remindersHeld(at date: Date) -> Bool {
        if let timer, !timer.isIdle, timer.flags.contains(.holdReminders) { return true }
        guard let plan = plan.device, let period = lightHeard?.period, plan.isOn, plan.periods.indices.contains(period) else { return false }
        return !plan.periods[period].remindersOn
    }


    private func encryptedWrite(_ ch: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        encryptedWritesInFlight += 1
        if pairingHintWork == nil {
            pairingHintWork = MainSchedule.after(pairingHintDelay) { [weak self] in
                guard let self else { return }
                self.pairingHintWork = nil
                if self.encryptedWritesInFlight > 0 { self.waitingForPairing = true }
            }
        }
        let gen = generation
        transport.write(ch, data) { [weak self] error in
            if let self, gen == self.generation {
                if error == nil && !self.isPaired {
                    self.isPaired = true
                    if ch != .network { self.refreshNetwork() }
                }
                self.encryptedWritesInFlight = max(0, self.encryptedWritesInFlight - 1)
                if self.encryptedWritesInFlight == 0 {
                    self.pairingHintWork?.cancel()
                    self.pairingHintWork = nil
                    self.waitingForPairing = false
                }
            }
            completion(error)
        }
    }

    public static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
