import XCTest
@testable import CoasterKit

final class FirmwareBytesTests: XCTestCase {
    func testSettings() throws {
        XCTAssertEqual([UInt8](CoasterSettings().encoded()), FirmwareBytes.settingsDefault)
        let s = try CoasterSettings(data: Data(FirmwareBytes.settings))
        XCTAssertEqual(s.intervalMin, 45); XCTAssertEqual(s.goalSips, 12)
        XCTAssertEqual(s.minLiftMs, 3000); XCTAssertEqual(s.maxLiftMs, 600_000)
        XCTAssertEqual(s.hue, 200); XCTAssertEqual(s.escalate, [.glow, .vibrate])
        XCTAssertEqual(s.quietStart, 21); XCTAssertEqual(s.quietEnd, 8); XCTAssertEqual(s.tzOffsetMin, -330)
        XCTAssertEqual(s.psEmpty, 310); XCTAssertEqual(s.psBottle, 2680)
        XCTAssertEqual([UInt8](s.encoded()), FirmwareBytes.settings)
        XCTAssertEqual(s.sanitized(), s)
        XCTAssertEqual(FirmwareBytes.settingsEcho, FirmwareBytes.settings)
        XCTAssertEqual(try CoasterSettings(data: Data(FirmwareBytes.settingsAccepted)).psEmpty, 500)
    }

    func testStatusAndLog() throws {
        let s = try CoasterStatus(data: Data(FirmwareBytes.status))
        XCTAssertEqual([UInt8](s.encoded()), FirmwareBytes.status)
        XCTAssertEqual(s.mode, .away); XCTAssertEqual(s.bottle, .lifted); XCTAssertEqual(s.sinceDrinkS, 3600)
        XCTAssertEqual(s.unixTime, 1_800_000_000); XCTAssertEqual(s.logCount, 256)
        let e = LogEntry(t: 1_800_000_123, liftMs: 5000, flags: 1)
        XCTAssertEqual(try LogEntry(data: Data(FirmwareBytes.logEntry)), e)
        XCTAssertEqual([UInt8](e.encoded()), FirmwareBytes.logEntry)
    }

    func testNumberedLog() throws {
        let e = try NumberedLogEntry(data: Data(FirmwareBytes.numberedEntry))
        XCTAssertEqual(e, NumberedLogEntry(number: 70_000, entry: LogEntry(t: 1_800_000_123, liftMs: 5000, flags: 1)))
        XCTAssertFalse(e.isEndMark)
        XCTAssertEqual([UInt8](e.encoded()), FirmwareBytes.numberedEntry)
        let end = try NumberedLogEntry(data: Data(FirmwareBytes.numberedEnd))
        XCTAssertTrue(end.isEndMark); XCTAssertEqual(end.number, 70_001)
        XCTAssertEqual([UInt8](NumberedLogEntry.endMark(next: 70_001).encoded()), FirmwareBytes.numberedEnd)
        XCTAssertEqual([UInt8](NumberedLogEntry.request(from: 70_000)), Array(FirmwareBytes.numberedEntry.prefix(4)))
        XCTAssertThrowsError(try NumberedLogEntry(data: Data(count: 8)))
    }

    func testSmallestCalibrationSpanFollowsTheFirmware() { XCTAssertEqual(CoasterProtocol.minCalibrationSpan, FirmwareBytes.minSpan) }

    func testRingFollowsTheFirmware() {
        XCTAssertEqual(FirmwareBytes.ledDegrees.count, 16)
        for (mine, theirs) in zip(RingModel.ledAngles, FirmwareBytes.ledDegrees) { XCTAssertEqual(mine, theirs, accuracy: 0.006) }
        XCTAssertEqual(FirmwareBytes.gaugeShares.count, 33)
        for (drinks, shares) in FirmwareBytes.gaugeShares.enumerated() {
            for (i, share) in shares.enumerated() {
                XCTAssertEqual(RingModel.share(i, turns: Double(drinks) / 32), share, accuracy: 0.001, "\(drinks) drinks, light \(i)")
            }
            XCTAssertEqual(RingModel.litCount(drinks: drinks, goal: 32), shares.filter { $0 > 0 }.count, "\(drinks) drinks")
        }
        let ranges = [RingModel.reminder, RingModel.gauge, RingModel.gaugeRest, RingModel.party]
        for row in FirmwareBytes.levels {
            for (range, expected) in zip(ranges, row.dropFirst()) {
                XCTAssertEqual(RingModel.level(range, lux: row[0]) * 255, expected, accuracy: 0.05)
            }
        }
    }


    func testTimer() throws {
        let flags: TimerFlags = [.holdReminders, .buzz, .vibrate]
        for (bytes, timer) in [
            (FirmwareBytes.timerRunning, CoasterTimer(phase: .running, flags: flags, hue: 140, total: 1500, remaining: 1499)),
            (FirmwareBytes.timerPaused, CoasterTimer(phase: .paused, flags: flags, hue: 140, total: 1500, remaining: 61.234)),
            (FirmwareBytes.timerRinging, CoasterTimer(phase: .ringing, flags: flags, hue: 140, total: 1500, remaining: 0)),
            (FirmwareBytes.timerIdle, .idle),
        ] {
            XCTAssertEqual(try CoasterTimer(data: Data(bytes)), timer)
            XCTAssertEqual([UInt8](timer.encoded()), bytes)
        }
        for (command, bytes) in [
            (TimerCommand.start(seconds: 5400, hue: 200, flags: [.holdReminders, .vibrate, .liftToStop]), FirmwareBytes.timerStart),
            (.pause, FirmwareBytes.timerPause), (.resume, FirmwareBytes.timerResume), (.stop, FirmwareBytes.timerStop),
            (.add(seconds: 300), FirmwareBytes.timerAdd),
        ] { XCTAssertEqual([UInt8](command.encoded()), bytes) }
        XCTAssertEqual(CoasterProtocol.maxTimerSeconds, FirmwareBytes.maxTimerSeconds)
        XCTAssertEqual(CoasterProtocol.ringLimitSeconds, TimeInterval(FirmwareBytes.ringSeconds))
        XCTAssertEqual(CoasterProtocol.ringRepeatSeconds, TimeInterval(FirmwareBytes.ringRepeatSeconds))
    }

    func testTimerWrites() throws {
        try compare(FirmwareBytes.timerWrites) { written, stored in
            let command = TimerCommand(data: written)
            XCTAssertEqual(command != nil, stored != nil, written.hex)
            guard let stored else { return }
            switch command {
            case .start(let seconds, let hue, let flags):
                let t = try CoasterTimer(data: stored)
                XCTAssertEqual(t, CoasterTimer(phase: .running, flags: flags, hue: hue, total: TimeInterval(seconds), remaining: TimeInterval(seconds)), written.hex)
            case .add(let seconds):
                XCTAssertEqual(try CoasterTimer(data: stored).total, TimeInterval(min(100 + seconds, CoasterProtocol.maxTimerSeconds)), written.hex)
            default: XCTAssertEqual(command?.encoded().first, written.first)
            }
        }
    }

    func testStoppingWhileAnAlarmRings() throws {
        let start = Date(timeIntervalSince1970: 0), alarm = CoasterAlarm(id: 1, minute: 0)
        XCTAssertEqual(FirmwareBytes.timerStops.count, 5)
        for (k, theirs) in FirmwareBytes.timerStops.enumerated() {
            var timer = SimulatedTimer(), ringer = SimulatedRinger()
            func at(_ s: TimeInterval) -> Date { start.addingTimeInterval(s) }
            _ = timer.command(.start(seconds: 100, hue: 9, flags: .buzz), &ringer, start)
            if k == 1 { _ = timer.command(.pause, &ringer, at(1)) }
            if k < 3 { ringer.start(.alarm(alarm), .buzz, at: at(50)) } else {
                _ = timer.tick(&ringer, at(100))
                if k == 4 { ringer.start(.alarm(alarm), .buzz, at: at(101)) }
            }
            let end = at(k < 2 ? 60 : 102)
            _ = timer.command(.stop, &ringer, end)
            XCTAssertEqual([UInt8](timer.state(end).encoded()), theirs.state, "\(k)"); XCTAssertEqual(ringer.isOn, theirs.rings, "\(k)")
            XCTAssertEqual(try CoasterTimer(data: Data(theirs.state)).phase, [.running, .paused, .idle, .idle, .idle][k], "\(k)")
        }
    }

    func testControlOrders() {
        XCTAssertEqual(FirmwareBytes.relayOrdersThatWait, [ControlOpcode.turnOn, .turnOff, .offUntilBack].map(\.rawValue))
        XCTAssertEqual(FirmwareBytes.relayOrdersNowOrNever, [ControlOpcode.findMe, .undoLast, .testReminder, .skipReminder, .hadDrink].map(\.rawValue))
        XCTAssertEqual(ControlOpcode.allCases.count, 4 + FirmwareBytes.relayOrdersThatWait.count + FirmwareBytes.relayOrdersNowOrNever.count)
    }

    func testPresenceNameAndSharedDay() throws {
        XCTAssertEqual([UInt8](CoasterPresence(enabled: true, minutes: 45).encoded()), FirmwareBytes.presence)
        XCTAssertEqual([UInt8](CoasterPresence().encoded()), FirmwareBytes.presenceDefault)
        XCTAssertEqual([UInt8](CoasterPresence(enabled: true, minutes: 200).sanitized().encoded()), FirmwareBytes.presenceTooLong)
        XCTAssertEqual([UInt8](CoasterPresence(enabled: true, minutes: 0).sanitized().encoded()), FirmwareBytes.presenceTooShort)
        XCTAssertEqual(try CoasterPresence(data: Data(FirmwareBytes.presence)), CoasterPresence(enabled: true, minutes: 45))
        XCTAssertEqual([UInt8](CoasterSharedDay(localDay: 20_811, sipsElsewhere: 7).encoded()), FirmwareBytes.sharedDay)
        XCTAssertEqual(CoasterIdentity.maxBytes, FirmwareBytes.maxName)
        XCTAssertEqual([AwayReason.atDesk, .button, .app, .untilBack, .presence].map(\.rawValue), FirmwareBytes.awayReasons)
        try compare(FirmwareBytes.nameWrites) { written, stored in
            let name = try? CoasterIdentity.decode(written)
            XCTAssertEqual(name.map { Data($0.utf8) }, stored, written.hex)
        }
    }


    func testNetworkStateAndFoundNetworks() throws {
        for (bytes, state) in [
            (FirmwareBytes.networkOff, NetworkState()),
            (FirmwareBytes.networkOnline, NetworkState(phase: .online, rssi: -57, wifiSaved: true, relaySaved: true, ssid: "Home")),
            (FirmwareBytes.networkWaits, NetworkState(waitingForButton: true, tooWarm: true, ssid: "Home")),
        ] {
            XCTAssertEqual(try NetworkMessage(data: Data(bytes)), .state(state))
            XCTAssertEqual([UInt8](state.encoded()), bytes)
        }
        for (bytes, found) in [
            (FirmwareBytes.networkFound0, NetworkFound(index: 0, count: 3, rssi: -48, needsPassword: true, ssid: "Home")),
            (FirmwareBytes.networkFound1, NetworkFound(index: 1, count: 3, rssi: -60, needsPassword: true, needsUserName: true, ssid: "Work")),
            (FirmwareBytes.networkFound2, NetworkFound(index: 2, count: 3, rssi: -80, needsPassword: false, ssid: "Guest")),
            (FirmwareBytes.networkNoneFound, NetworkFound(index: 0, count: 0, rssi: 0, needsPassword: false, ssid: "")),
        ] {
            XCTAssertEqual(try NetworkMessage(data: Data(bytes)), .found(found))
            XCTAssertEqual([UInt8](found.encoded()), bytes)
        }
        XCTAssertEqual([NetworkPhase.off, .joiningWiFi, .reachingRelay, .online, .wrongPassword, .networkNotFound, .relayRefused, .relayUnreachable].map(\.rawValue),
                       FirmwareBytes.networkPhases)
    }

    func testNetworkWrites() throws {
        XCTAssertEqual(NetworkCommand.maxBytes, FirmwareBytes.maxNetworkCommand)
        try compare(FirmwareBytes.networkWrites) { written, stored in
            XCTAssertEqual(NetworkCommand(data: written)?.encoded(), stored, written.hex)
        }
    }


    let plan = LightPlan(isOn: true, periods: [
        LightPeriod(startMinute: 480, weekdays: .workdays, look: LightLook(effect: .progress, hue: 140, saturation: 230, level: 100, hue2: 28)),
        LightPeriod(startMinute: 1320, remindersOn: false, look: LightLook(effect: .ember, hue: 12, saturation: 250, level: 15, speed: .calm)),
    ], alert: AlertLook(pattern: .orbit, hue: 18, saturation: 240, ownColour: true))
    let alarms = [
        CoasterAlarm(id: 3, vibrate: false, minute: 420, weekdays: .workdays, pattern: .ripple),
        CoasterAlarm(id: 9, isOn: false, buzz: false, liftToStop: false, once: true, usesPeriodColour: true, minute: 1439, weekdays: [], hue: 200, saturation: 100, pattern: .flash),
    ]

    func testLightPlanAndAlarms() throws {
        XCTAssertEqual(try LightPlan(data: Data(FirmwareBytes.lightPlan)), plan)
        XCTAssertEqual([UInt8](plan.encoded()), FirmwareBytes.lightPlan)
        XCTAssertEqual([UInt8](LightPlan().encoded()), FirmwareBytes.lightPlanDefault)
        let longest = LightPlan(isOn: true, periods: (UInt8(0)..<12).map { (i: UInt8) -> LightPeriod in
            let effect = LightEffect(rawValue: UInt8(LightEffect.allCases.count - 12) + i)!, speed = LightSpeed(rawValue: i % 3)!
            let look = LightLook(effect: effect, hue: i * 20, level: 100 - i * 8, hue2: i * 21, speed: speed)
            return LightPeriod(startMinute: UInt16(i) * 120, remindersOn: i % 2 == 1, look: look)
        })
        XCTAssertEqual(longest.periods.count, LightPlan.periodLimit)
        XCTAssertEqual([UInt8](longest.encoded()), FirmwareBytes.lightPlanLongest); XCTAssertEqual(try LightPlan(data: Data(FirmwareBytes.lightPlanLongest)), longest)
        let look = LightLook(effect: .steady, hue: 28, saturation: 160, level: 70, hue2: 28)
        let calls = LightPlan(isOn: true, periods: [
            LightPeriod(startMinute: 540, weekdays: .workdays, chirps: false, look: look), LightPeriod(startMinute: 780, vibrates: false, look: look),
            LightPeriod(startMinute: 1200, chirps: false, vibrates: false, look: look), LightPeriod(startMinute: 1380, remindersOn: false, chirps: false, vibrates: false, look: look)])
        XCTAssertEqual([UInt8](calls.encoded()), FirmwareBytes.lightPlanCalls); XCTAssertEqual(try LightPlan(data: Data(FirmwareBytes.lightPlanCalls)), calls)
        XCTAssertEqual(try CoasterAlarm.list(data: Data(FirmwareBytes.alarms)), alarms)
        XCTAssertEqual([UInt8](CoasterAlarm.encoded(alarms)), FirmwareBytes.alarms)
        XCTAssertEqual([UInt8](CoasterAlarm.encoded([])), FirmwareBytes.alarmsNone)
        XCTAssertEqual(LightEffect.allCases.map(\.rawValue), FirmwareBytes.lightEffects)
        XCTAssertEqual([AlertPattern.breathe, .flash, .orbit, .ripple].map(\.rawValue), FirmwareBytes.alertPatterns)
    }

    func testLightWrites() throws {
        try compare(FirmwareBytes.lightPlanWrites) { written, stored in XCTAssertEqual((try? LightPlan(data: written))?.encoded(), stored, written.hex) }
        try compare(FirmwareBytes.alarmWrites) { written, stored in XCTAssertEqual((try? CoasterAlarm.list(data: written)).map(CoasterAlarm.encoded), stored, written.hex) }
        try compare(FirmwareBytes.lightWrites) { written, stored in XCTAssertEqual((try? LightHold(data: written))?.encoded(), stored, written.hex) }
    }

    func testPress() throws {
        let press = CoasterPress(action: .off, isLampOn: true, lamp: LightLook(effect: .breathe, hue: 60, saturation: 200, level: 80, speed: .lively))
        XCTAssertEqual(try CoasterPress(data: Data(FirmwareBytes.press)), press); XCTAssertEqual([UInt8](press.encoded()), FirmwareBytes.press)
        XCTAssertEqual([UInt8](CoasterPress().encoded()), FirmwareBytes.pressDefault)
        XCTAssertEqual([CoasterPress.Action.lamp, .off].map(\.rawValue), FirmwareBytes.pressActions)
        let silent = CoasterPress(action: .off, isSilent: true, lamp: press.lamp)
        XCTAssertEqual(try CoasterPress(data: Data(FirmwareBytes.pressSilent)), silent); XCTAssertEqual([UInt8](silent.encoded()), FirmwareBytes.pressSilent)
        let dimmed = CoasterPress(action: .off, lamp: press.lamp, vibration: 30, chirp: 0, brightness: 45)
        XCTAssertEqual(try CoasterPress(data: Data(FirmwareBytes.pressStrengths)), dimmed); XCTAssertEqual([UInt8](dimmed.encoded()), FirmwareBytes.pressStrengths)
        try compare(FirmwareBytes.pressWrites) { written, stored in
            var press = try? CoasterPress(data: written)
            press?.isLampOn = true
            XCTAssertEqual(press?.encoded(), stored, written.hex)
        }
    }

    func testLampMoments() throws {
        let m = try FirmwareBytes.lampMoments.map { try LightNow(data: Data($0)) }
        for (n, bytes) in zip(m, FirmwareBytes.lampMoments) { XCTAssertEqual([UInt8](n.encoded()), bytes) }
        XCTAssertEqual(m.map(\.source), [.gauge, .live, .live, .live, .live, .live, .timerRinging, .live, .live, .live, .gauge])
        guard m.count == 11 else { return }
        let lamp = LightLook(effect: .breathe, hue: 60, saturation: 200, level: 80, speed: .lively), other = LightLook(effect: .breathe, hue: 90, saturation: 200, level: 80, speed: .lively)
        XCTAssertEqual([1, 2, 3, 4, 5, 7, 9].map { m[$0].look }, [lamp, lamp, other, other, other, other, other])
        XCTAssertEqual(m[1].arrival, .flow); XCTAssertEqual(m[1].before, .gauge(hue: 140)); XCTAssertEqual(m[3].arrival, .quick); XCTAssertEqual(m[10].arrival, .flow)
        for i in [1, 2, 3, 4, 5, 7, 8, 9] { XCTAssertNotEqual(m[i].nextKind, .drinkReminder, "\(i)") }
        XCTAssertEqual(m[5].nextKind, .timer); XCTAssertEqual(m[8].look.effect, .steady); XCTAssertEqual(m[10].nextKind, .drinkReminder)
    }

    @MainActor
    func testTheSimulatedLampIsTheFirmwares() throws {
        let lamp = LightLook(effect: .breathe, hue: 60, saturation: 200, level: 80, speed: .lively), other = LightLook(effect: .breathe, hue: 90, saturation: 200, level: 80, speed: .lively)
        var light = SimulatedLight(), input = SimulatedLight.Input(), out: [LightNow] = []
        input.ms = 5000; input.progress = 0.25; input.lux = 300; input.reminderInMs = 1_800_000; input.reminderSpanMs = 3_600_000
        func run(_ ms: Int) {
            for _ in 0..<(ms / 20) { input.ms += 20; input.reminderInMs = input.reminderInMs.map { max(0, $0 - 20) }; _ = light.tick(input) }
            out.append(light.packet)
        }
        run(3000); light.take(.lamp(lamp), at: input.ms); run(100); run(2000)
        light.take(CoasterPress(action: .off, lamp: other)); run(40); run(2000)
        input.timer = CoasterTimer(phase: .running, hue: 200, total: 300, remaining: 150); input.reminding = true; input.party = true; run(2000)
        input.reminding = false; input.party = false; input.timer = CoasterTimer(phase: .ringing, hue: 200, total: 300, remaining: 0); run(600)
        input.timer = .idle; run(1500)
        light.take(.preview(LightLook(hue: 1, saturation: 200, level: 80, speed: .calm)), at: input.ms); run(1000); run(12_000); light.take(.plan, at: input.ms); run(2000)
        let theirs = try FirmwareBytes.lampMoments.map { try LightNow(data: Data($0)) }
        XCTAssertEqual(out.count, theirs.count)
        for (i, (mine, his)) in zip(out, theirs).enumerated() {
            XCTAssertEqual(mine.source, his.source, "\(i)"); XCTAssertEqual(mine.look, his.look, "\(i)"); XCTAssertEqual(mine.before, his.before, "\(i)")
            XCTAssertEqual(mine.arrival, his.arrival, "\(i)"); XCTAssertEqual(mine.changedAtMs, his.changedAtMs, "\(i)"); XCTAssertEqual(mine.nextKind, his.nextKind, "\(i)")
        }
    }

    func testLightNow() throws {
        let n = try LightNow(data: Data(FirmwareBytes.lightNow))
        XCTAssertEqual([UInt8](n.encoded()), FirmwareBytes.lightNow)
        XCTAssertEqual(n.coasterMs, 4_000_000_001); XCTAssertEqual(n.source, .alarmRinging); XCTAssertEqual(n.period, 1)
        XCTAssertEqual(n.look, LightLook(effect: .breathe, hue: 28)); XCTAssertEqual(n.before, plan.periods[1].look)
        XCTAssertEqual(n.changedAtMs, 3_999_999_000); XCTAssertEqual(n.pattern, .ripple); XCTAssertEqual(n.alarmID, 3)
        XCTAssertEqual(n.share, 1); XCTAssertEqual(n.beforeShare, 128 / 255.0, accuracy: 1e-9)
        XCTAssertEqual(n.nextInMs, 1_800_000); XCTAssertEqual(n.nextSpanMs, 3_600_000); XCTAssertEqual(n.nextKind, .drinkReminder)
        XCTAssertEqual(n.nextHue, 140); XCTAssertEqual(n.nextSaturation, 231); XCTAssertEqual(n.room, 180); XCTAssertEqual(n.heat, 254)
        XCTAssertEqual([LightSource.dark, .plan, .gauge, .timer, .timerRinging, .alarmRinging, .drinkReminder, .goalParty, .pairing, .calibration, .live, .test].map(\.rawValue),
                       FirmwareBytes.lightSources)
        XCTAssertEqual([NextEventKind.drinkReminder, .alarm, .timer].map(\.rawValue), FirmwareBytes.nextKinds)
    }

    func testLightNowThroughAMorning() throws {
        let m = try FirmwareBytes.lightNowMoments.map { try LightNow(data: Data($0)) }
        for (n, bytes) in zip(m, FirmwareBytes.lightNowMoments) { XCTAssertEqual([UInt8](n.encoded()), bytes) }
        XCTAssertEqual(m.map(\.source), [.gauge, .plan, .alarmRinging, .plan, .timer, .timer, .drinkReminder, .live, .goalParty, .plan, .pairing, .dark])
        guard m.count == 12 else { return }
        XCTAssertNil(m[0].period); XCTAssertEqual(m[0].look, .gauge(hue: 140)); XCTAssertEqual(m[0].share, 0.25, accuracy: 0.001)
        XCTAssertEqual(m[0].nextKind, .drinkReminder); XCTAssertEqual(m[0].nextInMs, 1_797_000)
        XCTAssertEqual(m[1].period, 1); XCTAssertEqual(m[1].look, plan.periods[1].look); XCTAssertEqual(m[1].nextKind, .alarm); XCTAssertEqual(m[1].nextInMs, 58_000)
        XCTAssertEqual(m[2].alarmID, 3); XCTAssertEqual(m[2].pattern, .ripple); XCTAssertEqual(m[2].look.hue, 28)
        XCTAssertNil(m[3].alarmID); XCTAssertNil(m[3].pattern); XCTAssertEqual(m[3].arrival, .afterAlert(.ripple))
        XCTAssertEqual(m[4].share, 0.5, accuracy: 0.001); XCTAssertEqual(m[4].look.speed, .normal); XCTAssertEqual(m[4].nextKind, .timer)
        XCTAssertEqual(m[5].look.speed, .calm, "paused")
        XCTAssertEqual(m[6].pattern, .orbit); XCTAssertEqual(m[6].look.hue, 18, "the alert colour of the plan")
        XCTAssertEqual(m[7].look, LightLook(effect: .drift, hue: 60, saturation: 200, level: 80, hue2: 90, speed: .lively))
        XCTAssertEqual(m[9].arrival, .after(.goalParty)); XCTAssertEqual(m[11].arrival, .after(.pairing))
        XCTAssertNil(m[11].nextKind); XCTAssertEqual(m[11].heat, 128)
    }


    func testRelayState() throws {
        let d = Data(FirmwareBytes.relayState), r = ByteReader(d)
        XCTAssertLessThanOrEqual(d.count, 571, "has to fit into a sealed message of 600 bytes")
        XCTAssertEqual(d.little(at: 0, 8), 1_798_761_600_500)
        XCTAssertEqual(AwayReason(rawValue: r.u8(8)), .presence); XCTAssertEqual(r.u8(9), 2); XCTAssertEqual(Int8(bitPattern: r.u8(10)), -57)
        XCTAssertEqual(r.u8(11), 2)
        XCTAssertEqual(r.u8(12), CoasterCharacteristic.timer.code); XCTAssertEqual(d.little(at: 13, 8), 1_798_761_600_123)
        XCTAssertEqual(r.u8(21), CoasterCharacteristic.lightPlan.code); XCTAssertEqual(d.little(at: 22, 8), 5)
        var blocks: [CoasterCharacteristic: Data] = [:], codes: [UInt8] = [], at = 30
        while at + 2 <= d.count {
            let end = at + 2 + Int(r.u8(at + 1))
            guard end <= d.count, let c = CoasterCharacteristic(code: r.u8(at)) else { return XCTFail("block at \(at)") }
            codes.append(c.code)
            blocks[c] = Data(d[(at + 2)..<end])
            at = end
        }
        XCTAssertEqual(at, d.count)
        XCTAssertEqual(codes, FirmwareBytes.relayStateCodes)
        XCTAssertEqual(try CoasterSettings(data: XCTUnwrap(blocks[.settings])), try CoasterSettings(data: Data(FirmwareBytes.settings)))
        XCTAssertEqual(try CoasterStatus(data: XCTUnwrap(blocks[.status])), try CoasterStatus(data: Data(FirmwareBytes.status)))
        XCTAssertEqual(try CoasterTimer(data: XCTUnwrap(blocks[.timer])), try CoasterTimer(data: Data(FirmwareBytes.timerPaused)))
        XCTAssertEqual(try CoasterPresence(data: XCTUnwrap(blocks[.presence])), CoasterPresence(enabled: true, minutes: 45))
        XCTAssertEqual(try CoasterIdentity.decode(XCTUnwrap(blocks[.identity])), "Office")
        XCTAssertEqual(try LightPlan(data: XCTUnwrap(blocks[.lightPlan])), plan)
        XCTAssertEqual(try CoasterAlarm.list(data: XCTUnwrap(blocks[.alarms])), alarms)
        XCTAssertEqual(try LightNow(data: XCTUnwrap(blocks[.lightNow])), try LightNow(data: Data(FirmwareBytes.lightNow)))
        XCTAssertEqual(try CoasterPress(data: XCTUnwrap(blocks[.press])), try CoasterPress(data: Data(FirmwareBytes.press)))
        XCTAssertEqual(FirmwareBytes.relayStateEmpty, [0x48, 0xEE, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
    }

    func testRelayLog() throws {
        let d = Data(FirmwareBytes.relayLog)
        XCTAssertEqual(d.little(at: 0, 8), 1_798_761_600_500); XCTAssertEqual(d[8], 2)
        XCTAssertEqual(d.count, 9 + 2 * NumberedLogEntry.byteSize)
        guard d.count == 33 else { return }
        XCTAssertEqual([UInt8](d[9..<21]), FirmwareBytes.numberedEntry); XCTAssertEqual([UInt8](d[21..<33]), FirmwareBytes.numberedEnd)
        XCTAssertTrue(try NumberedLogEntry(data: d[21..<33]).isEndMark)
    }

    private func compare(_ lines: [String], _ check: (_ written: Data, _ stored: Data?) throws -> Void) throws {
        XCTAssertGreaterThan(lines.count, 50)
        for line in lines {
            let parts = line.split(separator: ">", omittingEmptySubsequences: false)
            XCTAssertEqual(parts.count, 2)
            try check(Data(hexDigits: parts[0]), parts[1] == "-" ? nil : Data(hexDigits: parts[1]))
        }
    }
}

private extension Data {
    init(hexDigits: Substring) {
        let c = Array(hexDigits.utf8)
        self.init(stride(from: 0, to: c.count - 1, by: 2).map { UInt8(String(decoding: c[$0...($0 + 1)], as: UTF8.self), radix: 16)! })
    }
    var hex: String { map { String(format: "%02x", $0) }.joined() }
    func little(at offset: Int, _ count: Int) -> UInt64 { self[offset..<(offset + count)].reversed().reduce(0) { $0 << 8 | UInt64($1) } }
}
