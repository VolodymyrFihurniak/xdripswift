import AVFoundation
import CoreData
import UserNotifications
import XCTest
import UIKit
@testable import xdrip

@MainActor
final class RepeatingAlarmTests: XCTestCase {
    private final class Audio: AlarmAudioPlaying {
        var numberOfLoops = 0
        var volume: Float = 1
        weak var delegate: AVAudioPlayerDelegate?
        var starts = 0
        var stops = 0
        var pauses = 0
        var succeeds = true
        func play() -> Bool {
            starts += 1
            return succeeds
        }
        func pause() { pauses += 1 }
        func stop() { stops += 1 }
    }

    private final class AudioHarness {
        var activations = [(Error?) -> Void]()
        var players = [Audio]()
        var vibrationEvents = [() -> Void]()
        var vibrationCancellations = 0
        var delayedStarts = [() -> Void]()
        var delayedStartCancellations = 0
        lazy var sound = SoundPlayer(activateSession: { [unowned self] in self.activations.append($0) }, makePlayer: { [unowned self] _ in
            let audio = Audio()
            self.players.append(audio)
            return audio
        }, scheduleVibration: { [unowned self] action in
            self.vibrationEvents.append(action)
            return { [weak self] in self?.vibrationCancellations += 1 }
        }, scheduleStart: { [unowned self] _, action in
            self.delayedStarts.append(action)
            return { [weak self] in self?.delayedStartCancellations += 1 }
        })
        func activate() { activations.removeFirst()(nil) }
    }

    func testLoopingIsOptInAndConfiguredBeforePlayback() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif")
        XCTAssertEqual(h.players[0].numberOfLoops, 0)
        XCTAssertEqual(h.players[0].starts, 0)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 1)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        XCTAssertEqual(h.players[1].numberOfLoops, -1)
        h.activate()
        XCTAssertEqual(h.players[0].stops, 1)
        XCTAssertTrue(h.sound.isPlaying())
        h.sound.stopPlaying()
    }

    func testDelayedSoundVibratesFirstThenTakesThePlaceOfTheSilence() {
        let h = AudioHarness()
        var vibrations = 0
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatVibration: { vibrations += 1 }, startDelay: 10)
        let sound = h.players[0]
        let silence = h.players[1]
        XCTAssertEqual(sound.numberOfLoops, 0)
        XCTAssertEqual(silence.numberOfLoops, -1)
        h.activate()
        XCTAssertEqual(silence.starts, 1)
        XCTAssertEqual(sound.starts, 0)
        // Even an alarm that does not repeat vibrates until its sound starts.
        XCTAssertEqual(h.vibrationEvents.count, 1)
        h.vibrationEvents[0]()
        XCTAssertEqual(vibrations, 1)
        h.delayedStarts[0]()
        XCTAssertEqual(silence.stops, 1)
        XCTAssertEqual(vibrations, 2)
        h.activate()
        XCTAssertEqual(sound.starts, 1)
        XCTAssertEqual(h.vibrationEvents.count, 1)
        h.sound.setDucked(true)
        XCTAssertEqual(sound.volume, 0.2)
        h.sound.setDucked(false)
        XCTAssertEqual(sound.volume, 1)
        h.sound.stopPlaying()
    }

    func testAnswerDuringTheDelayNeverStartsTheSound() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, startDelay: 5)
        h.activate()
        h.sound.stopPlaying()
        XCTAssertEqual(h.delayedStartCancellations, 1)
        h.delayedStarts[0]()
        XCTAssertTrue(h.activations.isEmpty)
        XCTAssertEqual(h.players[0].starts, 0)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testStoppedOrSupersededActivationCannotStart() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.sound.stopPlaying()
        h.activate()
        XCTAssertEqual(h.players[0].starts, 0)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        XCTAssertEqual(h.players[1].starts, 0)
        h.activate()
        XCTAssertEqual(h.players[2].starts, 1)
        h.sound.stopPlaying()
    }

    func testInterruptionRetainsLoopAndResumesOnlyWhenPermitted() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        XCTAssertEqual(h.players[0].pauses, 1)
        XCTAssertTrue(h.sound.isPlaying())
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 2)
        h.sound.stopPlaying()
    }

    func testAcknowledgementDuringInterruptionPreventsResumption() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.stopPlaying()
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        XCTAssertTrue(h.activations.isEmpty)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testInterruptionCancelsActivationAlreadyInFlight() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 0)
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 1)
        h.sound.stopPlaying()
    }

    func testReplacementDuringInterruptionOnlyResumesNewAlarm() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        XCTAssertEqual(h.activations.count, 1)
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        XCTAssertEqual(h.activations.count, 1)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 1)
        XCTAssertEqual(h.players[1].starts, 1)
        h.sound.stopPlaying()
    }

    func testNewAlarmActivatesWithoutInterruptionEnd() {
        let h = AudioHarness()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.playSound(soundFileName: "xdripalert.aif")
        XCTAssertEqual(h.activations.count, 1)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 1)
        XCTAssertEqual(h.players[0].numberOfLoops, 0)
        h.sound.stopPlaying()
    }

    func testDelayedInterruptionEndDoesNotStopNewAlarm() {
        let h = AudioHarness()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.playSound(soundFileName: "xdripalert.aif")
        h.activate()
        h.sound.handleInterruption(type: .ended, shouldResume: false)
        XCTAssertTrue(h.sound.isPlaying())
        XCTAssertEqual(h.players[0].starts, 1)
        h.sound.stopPlaying()
    }

    func testLoopReleasesOwnershipIfResumptionIsNotPermitted() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.handleInterruption(type: .ended, shouldResume: false)
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertTrue(h.activations.isEmpty)
    }

    func testFailedRecoveryDoesNotBlockNextAlarm() {
        let h = AudioHarness()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.playSound(soundFileName: "xdripalert.aif")
        h.activations.removeFirst()(CocoaError(.fileReadUnknown))
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertEqual(h.players[0].starts, 0)
        h.sound.playSound(soundFileName: "xdripalert.aif")
        h.activate()
        XCTAssertEqual(h.players[1].starts, 1)
        h.sound.stopPlaying()
    }

    func testAnotherInterruptionCancelsRecoveryInFlight() {
        let h = AudioHarness()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.playSound(soundFileName: "xdripalert.aif")
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 0)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testExplicitPreviewResumeActivatesWithoutInterruptionEnd() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.pausePlaying()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.resumePlaying()
        h.activate()
        XCTAssertEqual(h.players[0].starts, 2)
        h.sound.stopPlaying()
    }

    func testOldCompletionCannotStopReplacementPlayer() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "xdripalert.aif", withExtension: ""))
        let first = try AVAudioPlayer(contentsOf: url)
        let second = try AVAudioPlayer(contentsOf: url)
        var players = [first, second]
        let sound = SoundPlayer(activateSession: { _ in }, makePlayer: { _ in players.removeFirst() })
        sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        sound.audioPlayerDidFinishPlaying(first, successfully: true)
        XCTAssertTrue(sound.isPlaying())
        sound.audioPlayerDecodeErrorDidOccur(second, error: CocoaError(.fileReadCorruptFile))
        XCTAssertFalse(sound.isPlaying())
    }

    func testFailuresReleasePlaybackAndCallCompletionOnce() {
        let h = AudioHarness()
        var completions = 0
        h.sound.playSound(soundFileName: "missing-alarm-file", repeatSound: true, onFinished: { completions += 1 })
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertEqual(completions, 1)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, onFinished: { completions += 1 })
        h.players[0].succeeds = false
        h.activate()
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertEqual(completions, 2)
        h.sound.stopPlaying()
        XCTAssertEqual(completions, 2)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, onFinished: { completions += 1 })
        h.activations.removeFirst()(CocoaError(.fileReadUnknown))
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertEqual(completions, 3)
        XCTAssertEqual(h.players[1].starts, 0)
    }

    private func setupAlarm(notificationCenter: TestAlertNotificationCenter = TestAlertNotificationCenter()) -> (CoreDataManager, AlertManager, AlertType, AudioHarness) {
        let core = CoreDataManager(inMemoryModelName: "xdrip")
        let type = AlertType(enabled: true, name: "Repeating alarm", overrideMute: true, snooze: true,
                             snoozePeriod: 30, vibrate: false, soundName: "xDrip", alertEntries: nil,
                             nsManagedObjectContext: core.mainManagedObjectContext, repeatSound: true)
        let h = AudioHarness()
        let manager = AlertManager(coreDataManager: core, soundPlayer: h.sound, notificationCenter: notificationCenter)
        return (core, manager, type, h)
    }

    @discardableResult
    private func present(_ manager: AlertManager, _ type: AlertType, _ kind: AlertKind, sound: String? = "xdripalert.aif", entry: AlertEntry? = nil) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        manager.presentImmediateSound(alertKind: kind, alertType: type, entry: entry, soundFileName: sound, content: content)
        return content
    }

    func testUrgencyProtectionAndSameAlarmDoesNotRestart() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        let content = present(manager, type, .verylow)
        h.activate()
        _ = present(manager, type, .verylow)
        _ = present(manager, type, .low)
        XCTAssertEqual(h.players.count, 1)
        XCTAssertEqual(manager.protectedAlarmNotificationIdentifier, AlertKind.verylow.notificationIdentifier())
        _ = present(manager, type, .fastdrop)
        h.activate()
        XCTAssertEqual(h.players.count, 2)
        manager.stopAlarmSound(alertKind: .verylow, content: content)
        XCTAssertTrue(h.sound.isPlaying())
    }

    func testVibrateFirstNeverDelaysUrgentLowOrAlarmsWithoutSoundOrVibration() {
        func delay(_ kind: AlertKind, configured: Int = 10, vibrates: Bool = true, sound: String? = "a.caf",
                   allows: Bool = true, system: Bool = false) -> TimeInterval {
            AlarmVibrateFirstPolicy.soundDelay(configured: configured, kind: kind, vibrates: vibrates, soundFileName: sound,
                                               allowsVibration: allows, ringsSystemAlarm: system)
        }
        XCTAssertEqual(delay(.low), 10)
        XCTAssertEqual(delay(.high, sound: nil), 10)
        XCTAssertEqual(delay(.verylow), 0)
        XCTAssertEqual(delay(.low, configured: 0), 0)
        XCTAssertEqual(delay(.low, vibrates: false), 0)
        XCTAssertEqual(delay(.low, sound: ""), 0)
        XCTAssertEqual(delay(.low, allows: false), 0)
        XCTAssertEqual(delay(.low, system: true), 0)
    }

    func testVibrateFirstDelaysTheAppSoundOrSendsASecondNotification() async {
        let center = TestAlertNotificationCenter()
        let (core, manager, type, h) = setupAlarm(notificationCenter: center)
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        // Played by the app: the silence first, then the sound.
        manager.presentImmediateSound(alertKind: .low, alertType: type, entry: nil, soundFileName: "xdripalert.aif",
                                      content: UNMutableNotificationContent(), soundDelay: 10)
        XCTAssertEqual(h.players.count, 2)
        XCTAssertEqual(h.delayedStarts.count, 1)
        manager.stopAlarmSound()

        // Not overriding mute: the notification only vibrates and a second one brings the sound.
        type.overridemute = false
        let content = UNMutableNotificationContent()
        content.title = "Low"
        manager.presentImmediateSound(alertKind: .low, alertType: type, entry: nil, soundFileName: "xdripalert.aif",
                                      content: content, soundDelay: 10)
        XCTAssertNotNil(content.sound)
        let identifier = AlarmVibrateFirstPolicy.delayedSoundIdentifier(for: .low)
        var delayed = await center.pendingNotificationRequests().first { $0.identifier == identifier }
        XCTAssertEqual(delayed?.content.title, "Low")
        XCTAssertNotNil(delayed?.content.sound)
        XCTAssertEqual((delayed?.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 10)
        manager.stopAlarmSound(alertKind: .low)
        delayed = await center.pendingNotificationRequests().first { $0.identifier == identifier }
        XCTAssertNil(delayed)
    }

    func testATestAlarmHasItsOwnNotificationAndSnoozesNothing() async {
        let center = TestAlertNotificationCenter()
        let (core, manager, type, h) = setupAlarm(notificationCenter: center)
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        XCTAssertEqual(manager.raiseTestAlarm(alertKind: .low, alertType: type), .raised)
        XCTAssertEqual(h.players.count, 1)
        XCTAssertNil(manager.protectedAlarmNotificationIdentifier)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .low).getSnoozeValue().isSnoozed)
        let requests = await center.pendingNotificationRequests()
        XCTAssertNil(requests.first { $0.identifier == AlertKind.low.notificationIdentifier() })
        let test = requests.first { $0.identifier == AlarmTestPolicy.identifier(for: .low) }
        XCTAssertTrue(test?.content.title.hasPrefix(Texts_Alerts.testAlarmMarker + ": ") == true)
        XCTAssertEqual(test?.content.userInfo[AlarmTestPolicy.userInfoKey] as? Bool, true)
        XCTAssertEqual(test?.content.userInfo[AlertManager.alarmDetailKey] as? String, Texts_Alerts.testAlarmDetail)
    }

    func testARealAlarmTakesThePlaceOfATestAtOnce() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        // Even a test of a more urgent kind does not hold back a real alarm.
        manager.raiseTestAlarm(alertKind: .verylow, alertType: type)
        h.activate()
        _ = present(manager, type, .low)
        XCTAssertEqual(h.players.count, 2)
        XCTAssertEqual(manager.protectedAlarmNotificationIdentifier, AlertKind.low.notificationIdentifier())
    }

    func testNothingIsTestedWhileARealAlarmSounds() async {
        let center = TestAlertNotificationCenter()
        let (core, manager, type, h) = setupAlarm(notificationCenter: center)
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .low)
        h.activate()
        XCTAssertEqual(manager.raiseTestAlarm(alertKind: .high, alertType: type), .alarmSounding)
        XCTAssertEqual(h.players.count, 1)
        let requests = await center.pendingNotificationRequests()
        XCTAssertNil(requests.first { $0.identifier == AlarmTestPolicy.identifier(for: .high) })
    }

    func testTheButtonsOfATestSnoozeNothing() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        manager.raiseTestAlarm(alertKind: .low, alertType: type)
        h.activate()
        let content = UNMutableNotificationContent()
        let picker = manager.createPickerViewData(forAlertKind: .low, content: content, actionHandler: nil, cancelHandler: nil, isTest: true)
        XCTAssertTrue(picker.isTest)
        picker.actionHandler(0)
        XCTAssertFalse(manager.getSnoozeParameters(alertKind: .low).getSnoozeValue().isSnoozed)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testAnAnsweredLowRepeatsOnlyAfterGlucoseRecovered() async {
        let defaults = UserDefaults.standard
        let saved = (defaults.alarmRearmAfterRecovery, defaults.alarmAnsweredEpisodes, defaults.snoozeAllAlertsUntilDate, defaults.isMaster)
        defer {
            defaults.alarmRearmAfterRecovery = saved.0
            defaults.alarmAnsweredEpisodes = saved.1
            defaults.snoozeAllAlertsUntilDate = saved.2
            defaults.isMaster = saved.3
        }
        defaults.alarmRearmAfterRecovery = true
        defaults.alarmAnsweredEpisodes = [:]
        defaults.snoozeAllAlertsUntilDate = nil
        defaults.isMaster = true
        let core = CoreDataManager(inMemoryModelName: ConstantsCoreData.modelName)
        defer { withExtendedLifetime(core) {} }
        let types = AlertTypesAccessor(coreDataManager: core)
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: nil, alertTypesAccessor: types)
        for entry in entries { entry.isDisabled = entry.alertkind != AlertKind.low.rawValue }
        let low = entries.first { $0.alertkind == AlertKind.low.rawValue }!
        low.value = 70
        low.alertType.enabled = true
        low.alertType.soundname = ""
        let center = TestAlertNotificationCenter()
        let manager = AlertManager(coreDataManager: core, soundPlayer: nil, notificationCenter: center, systemAlarms: TestSystemAlarms(allowed: []))

        func lowIsRaised(by value: Double, minutesAgo: Double) async -> Bool {
            let reading = BgReading(timeStamp: Date().addingTimeInterval(-minutesAgo * 60), sensor: nil, calibration: nil,
                                    rawData: value, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
            reading.calculatedValue = value
            manager.unSnooze(alertKind: .low)
            _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 3600)
            let requests = await center.pendingNotificationRequests()
            return requests.contains { $0.identifier == AlertKind.low.notificationIdentifier() }
        }

        let first = await lowIsRaised(by: 65, minutesAgo: 15)
        XCTAssertTrue(first)
        // Snoozed on the alarm screen.
        manager.createPickerViewData(forAlertKind: .low, content: UNMutableNotificationContent(), actionHandler: nil, cancelHandler: nil).actionHandler(0)
        let stillLow = await lowIsRaised(by: 62, minutesAgo: 10)
        XCTAssertFalse(stillLow)
        let recovered = await lowIsRaised(by: 90, minutesAgo: 5)
        XCTAssertFalse(recovered)
        let again = await lowIsRaised(by: 60, minutesAgo: 0)
        XCTAssertTrue(again)
    }

    func testTurnAllOnEndsEverySnoozeAndTheQuietWindow() {
        let defaults = UserDefaults.standard
        let saved = (defaults.snoozeAllAlertsFromDate, defaults.snoozeAllAlertsUntilDate)
        defer {
            defaults.snoozeAllAlertsFromDate = saved.0
            defaults.snoozeAllAlertsUntilDate = saved.1
            ExperimentalQuietWindow.end()
        }
        let (core, manager, _, _) = setupAlarm()
        defer { withExtendedLifetime(core) {} }
        manager.snooze(alertKind: .verylow, snoozePeriodInMinutes: 60, response: nil)
        manager.snooze(alertKind: .high, snoozePeriodInMinutes: 60, response: nil)
        defaults.snoozeAllAlertsFromDate = Date()
        defaults.snoozeAllAlertsUntilDate = Date().addingTimeInterval(600)
        ExperimentalQuietWindow.start(minutes: 30)
        XCTAssertEqual(manager.snoozeStatus(), AlertSnoozeStatus.allSnoozed)

        manager.turnAllAlarmsOn()
        XCTAssertEqual(manager.snoozeStatus(), AlertSnoozeStatus.inactive)
        XCTAssertNil(ExperimentalQuietWindow.until())
    }

    func testTheUrgentLowTellsWhyItCannotSound() {
        let (core, manager, _, _) = setupAlarm()
        defer { withExtendedLifetime(core) {} }
        let entry = manager.currentAlertEntry(forAlertKind: .verylow)
        entry.isDisabled = false
        entry.alertType.enabled = true
        XCTAssertEqual(manager.urgentLowState(), UrgentLowAlarmState.works)
        manager.snooze(alertKind: .verylow, snoozePeriodInMinutes: 60, response: nil)
        guard case .snoozed = manager.urgentLowState() else { return XCTFail("the snooze is not seen") }
        entry.alertType.enabled = false
        XCTAssertEqual(manager.urgentLowState(), UrgentLowAlarmState.typeOff)
        entry.isDisabled = true
        XCTAssertEqual(manager.urgentLowState(), UrgentLowAlarmState.off)
    }

    func testSameRepeatingAlarmRecoversWithoutInterruptionEnd() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .verylow)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        manager.validateRepeatingAlarm()
        manager.validateRepeatingAlarm()
        _ = present(manager, type, .verylow)
        _ = present(manager, type, .verylow)
        XCTAssertEqual(h.players.count, 1)
        XCTAssertEqual(h.activations.count, 1)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 2)
        XCTAssertEqual(manager.protectedAlarmNotificationIdentifier, AlertKind.verylow.notificationIdentifier())
    }

    func testAcknowledgementCancelsRepeatingAlarmRecovery() {
        let (core, manager, type, h) = setupAlarm()
        defer { withExtendedLifetime(core) {} }
        _ = present(manager, type, .verylow)
        h.activate()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        _ = present(manager, type, .verylow)
        manager.stopAlarmSound()
        h.activate()
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        XCTAssertEqual(h.players[0].starts, 1)
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertNil(manager.protectedAlarmNotificationIdentifier)
    }

    func testHigherUrgencyAndSinglePlaybackCanReplaceLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .low)
        h.activate()
        let single = AlertType(enabled: true, name: "Single", overrideMute: true, snooze: true, snoozePeriod: 30,
                               vibrate: false, soundName: nil, alertEntries: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        _ = present(manager, single, .verylow)
        h.activate()
        XCTAssertEqual(h.players.count, 2)
        XCTAssertEqual(h.players[1].numberOfLoops, 0)
        XCTAssertNil(manager.protectedAlarmNotificationIdentifier)
    }

    func testSilentAlarmDoesNotReplaceAndSystemSoundRespectsUrgency() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .low)
        h.activate()
        _ = present(manager, type, .verylow, sound: "")
        XCTAssertEqual(h.players.count, 1)
        let system = AlertType(enabled: true, name: "System", overrideMute: false, snooze: true, snoozePeriod: 30,
                               vibrate: false, soundName: nil, alertEntries: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        XCTAssertNil(present(manager, system, .phonebatterylow, sound: nil).sound)
        XCTAssertTrue(h.sound.isPlaying())
        XCTAssertNotNil(present(manager, system, .verylow, sound: nil).sound)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testObsoleteNotificationAndPickerCannotStopLaterCycle() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        let old = present(manager, type, .low)
        let picker = manager.createPickerViewData(forAlertKind: .low, content: old, actionHandler: nil, cancelHandler: nil)
        manager.stopAlarmSound()
        let current = present(manager, type, .low)
        manager.stopAlarmSound(alertKind: .low, content: old)
        picker.cancelHandler?()
        XCTAssertTrue(h.sound.isPlaying())
        manager.stopAlarmSound(alertKind: .low, content: current)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testPickerConfirmationAndCancellationAcknowledgeOwningLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        let content = present(manager, type, .low)
        manager.createPickerViewData(forAlertKind: .low, content: content, actionHandler: nil, cancelHandler: nil).actionHandler(0)
        XCTAssertFalse(h.sound.isPlaying())
        let next = present(manager, type, .low)
        manager.createPickerViewData(forAlertKind: .low, content: next, actionHandler: nil, cancelHandler: nil).cancelHandler?()
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testDirectSnoozeIsScopedAndSnoozeAllCancelsPendingPlayback() {
        let (core, manager, type, h) = setupAlarm()
        let saved = UserDefaults.standard.snoozeAllAlertsUntilDate
        defer {
            UserDefaults.standard.snoozeAllAlertsUntilDate = saved
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .low)
        manager.snooze(alertKind: .high, snoozePeriodInMinutes: 30, response: nil)
        XCTAssertTrue(h.sound.isPlaying())
        manager.snooze(alertKind: .low, snoozePeriodInMinutes: 30, response: nil)
        XCTAssertFalse(h.sound.isPlaying())
        _ = present(manager, type, .low)
        UserDefaults.standard.snoozeAllAlertsUntilDate = Date().addingTimeInterval(3600)
        XCTAssertFalse(h.sound.isPlaying())
        while !h.activations.isEmpty { h.activate() }
        XCTAssertTrue(h.players.allSatisfy { $0.starts == 0 })
    }

    func testSavedConfigurationChangesStopLoopButThrottleDoesNot() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        core.saveChanges()
        _ = present(manager, type, .low)
        manager.getSnoozeParameters(alertKind: .low).snooze(snoozePeriodInMinutes: 5)
        core.saveChanges()
        XCTAssertTrue(h.sound.isPlaying())
        type.repeatSound = false
        core.saveChanges()
        XCTAssertFalse(h.sound.isPlaying())
        for change in [0, 1, 2] {
            type.enabled = true
            type.overridemute = true
            type.repeatSound = true
            type.soundname = nil
            core.saveChanges()
            _ = present(manager, type, .low)
            if change == 0 { type.enabled = false }
            if change == 1 { type.overridemute = false }
            if change == 2 { type.soundname = "" }
            core.saveChanges()
            XCTAssertFalse(h.sound.isPlaying())
        }
    }

    func testDisabledOwningEntryStopsLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        let entry = AlertEntry(isDisabled: false, value: 80, triggerValue: 0, alertKind: .low, start: 0, alertType: type, nsManagedObjectContext: core.mainManagedObjectContext)
        core.saveChanges()
        _ = present(manager, type, .low, entry: entry)
        entry.isDisabled = true
        core.saveChanges()
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testFreshSafeReadingDoesNotAcknowledgeLoop() {
        let (core, manager, type, h) = setupAlarm()
        let wasMaster = UserDefaults.standard.isMaster
        let until = UserDefaults.standard.snoozeAllAlertsUntilDate
        defer {
            manager.stopAlarmSound()
            UserDefaults.standard.isMaster = wasMaster
            UserDefaults.standard.snoozeAllAlertsUntilDate = until
        }
        UserDefaults.standard.isMaster = true
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: nil, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core))
        for entry in entries { entry.isDisabled = true }
        let reading = BgReading(timeStamp: Date(), sensor: nil, calibration: nil, rawData: 120, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        reading.calculatedValue = 120
        _ = present(manager, type, .low)
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        XCTAssertTrue(h.sound.isPlaying())
        XCTAssertEqual(manager.protectedAlarmNotificationIdentifier, AlertKind.low.notificationIdentifier())
    }

    func testPendingOwningNotificationSurvivesFreshReadingCleanup() async throws {
        let center = TestAlertNotificationCenter()
        let (core, manager, type, h) = setupAlarm(notificationCenter: center)
        let wasMaster = UserDefaults.standard.isMaster
        let until = UserDefaults.standard.snoozeAllAlertsUntilDate
        let identifiers = [AlertKind.low.notificationIdentifier(), AlertKind.high.notificationIdentifier()]
        defer {
            manager.stopAlarmSound()
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            UserDefaults.standard.isMaster = wasMaster
            UserDefaults.standard.snoozeAllAlertsUntilDate = until
        }
        UserDefaults.standard.isMaster = true
        UserDefaults.standard.snoozeAllAlertsUntilDate = nil
        let entries = AlertEntriesAccessor(coreDataManager: core).getAllEntries(forAlertKind: nil, alertTypesAccessor: AlertTypesAccessor(coreDataManager: core))
        for entry in entries { entry.isDisabled = true }
        let reading = BgReading(timeStamp: Date(), sensor: nil, calibration: nil, rawData: 120, deviceName: nil, nsManagedObjectContext: core.mainManagedObjectContext)
        reading.calculatedValue = 120
        let content = present(manager, type, .low)
        content.title = "Looping alarm"
        for identifier in identifiers {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false)))
        }
        let before = await center.pendingNotificationRequests().map(\.identifier)
        XCTAssertTrue(before.contains(identifiers[0]), "The fixture must schedule the owning request")
        _ = manager.checkAlerts(maxAgeOfLastBgReadingInSeconds: 60)
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        XCTAssertTrue(pending.contains(identifiers[0]))
        XCTAssertFalse(pending.contains(identifiers[1]))
        XCTAssertTrue(h.sound.isPlaying())
    }

    func testTerminalFailureAndScheduledKindsNeverRepeat() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        for kind in [AlertKind.sensorTransmitterFailure, .missedreading, .sensorEndingSoon, .sensorExpectedExpiry] {
            _ = present(manager, type, kind)
            h.activate()
            XCTAssertEqual(h.players.last?.numberOfLoops, 0)
            XCTAssertNil(manager.protectedAlarmNotificationIdentifier)
        }
    }

    func testEditorVisibilityDraftAndHiddenValuePreservation() {
        let (core, manager, type, _) = setupAlarm()
        defer { manager.stopAlarmSound() }
        let editor = AlertTypeEditorViewModel(alertType: type, coreDataManager: core, close: {})
        XCTAssertTrue(editor.rows.contains(.repeatSound))
        editor.overrideMute = false
        XCTAssertFalse(editor.rows.contains(.repeatSound))
        XCTAssertTrue(editor.repeatSound)
        editor.overrideMute = true
        editor.soundName = ""
        XCTAssertFalse(editor.rows.contains(.repeatSound))
        editor.soundName = nil
        XCTAssertTrue(editor.rows.contains(.repeatSound))
        editor.repeatSound = false
        XCTAssertTrue(type.repeatSound)
        editor.save()
        XCTAssertFalse(type.repeatSound)
        let draft = AlertTypeEditorViewModel(alertType: nil, coreDataManager: core, close: {})
        XCTAssertFalse(draft.repeatSound)
        XCTAssertFalse(draft.rows.contains(.repeatSound))
    }

    /// The list says who uses a type and whether the mute switch silences it.
    @MainActor
    func testAlarmTypeSummaryNamesAlarmsOnceAndSaysWhetherMuteSilencesIt() {
        let loud = AlertTypeSummary(kinds: [.low, .low, .verylow], enabled: true, soundName: "Siren", vibrate: true, overrideMute: true, repeatSound: true)
        XCTAssertEqual(loud.chips.count, 4)
        XCTAssertEqual(loud.chips.last?.look, .good)
        XCTAssertEqual(AlertTypeSummary.usage([.low, .low]), AlertTypeSummary.usage([.low]))
        let quiet = AlertTypeSummary(kinds: [], enabled: true, soundName: nil, vibrate: false, overrideMute: false, repeatSound: true)
        XCTAssertEqual(quiet.chips.map(\.look), [.plain, .caution])
        // Without a sound there is nothing for the mute switch to silence.
        XCTAssertEqual(AlertTypeSummary(kinds: [], enabled: true, soundName: "", vibrate: true, overrideMute: true, repeatSound: true).chips.count, 2)
        XCTAssertEqual(AlertTypeSummary(kinds: [.high], enabled: false, soundName: nil, vibrate: true, overrideMute: true, repeatSound: true).chips.count, 1)
        // The sound in use is always among the quick ones.
        XCTAssertTrue(AlertTypeEditorViewModel.quickSounds(opened: nil).contains(nil))
        XCTAssertEqual(AlertTypeEditorViewModel.quickSounds(opened: "mine").count, AlertTypeEditorViewModel.quickSoundCount)
    }

    func testForegroundEntryAcknowledgesPendingLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .low)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertFalse(h.sound.isPlaying())
        h.activate()
        XCTAssertEqual(h.players[0].starts, 0)
    }

    func testNotLoopingCleanupKeepsUnacknowledgedLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        _ = present(manager, type, .notlooping)
        _ = manager.checkNotLoopingAlert(deviceStatus: nil)
        XCTAssertTrue(h.sound.isPlaying())
        XCTAssertEqual(manager.protectedAlarmNotificationIdentifier, AlertKind.notlooping.notificationIdentifier())
    }

    func testDeletingOwningEntryStopsLoop() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        let entry = AlertEntry(isDisabled: false, value: 80, triggerValue: 0, alertKind: .low, start: 0, alertType: type, nsManagedObjectContext: core.mainManagedObjectContext)
        core.saveChanges()
        _ = present(manager, type, .low, entry: entry)
        core.mainManagedObjectContext.delete(entry)
        core.saveChanges()
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testBackupServiceExportsAndRestoresRepeatSetting() async throws {
        let core = CoreDataManager(inMemoryModelName: "xdrip")
        _ = AlertType(enabled: true, name: "Backup loop", overrideMute: true, snooze: true, snoozePeriod: 30,
                      vibrate: false, soundName: nil, alertEntries: nil, nsManagedObjectContext: core.mainManagedObjectContext, repeatSound: true)
        XCTAssertTrue(core.saveChangesSynchronously())
        let service = BackupService(coreDataManager: core)
        let created = try await service.createBackup(options: BackupOptions(includesSettings: true, includesAccounts: false, includesBgReadings: false, includesTreatments: false, passphrase: nil))
        defer { try? FileManager.default.removeItem(at: created.url) }
        let inspection = try service.inspectBackup(at: created.url)
        var record = try XCTUnwrap(inspection.payload.alertTypes?.first { $0.name == "Backup loop" })
        XCTAssertEqual(record.repeatSound, true)
        let destination = CoreDataManager(inMemoryModelName: "xdrip")
        let restoreService = BackupService(coreDataManager: destination)
        for repeats in [true, false] {
            record.repeatSound = repeats ? true : nil
            // Keep settings empty so this test restores only its isolated alarm data.
            let payload = BackupPayload(manifest: inspection.payload.manifest, settings: [:], accounts: nil,
                                        alertTypes: [record], bgReadings: [], treatments: [], deviceStatuses: nil, profiles: nil)
            _ = try await restoreService.restore(inspection: BackupInspection(payload: payload), mode: .ignore,
                                                 restoresSettings: true, restoredAccountCategories: [])
            destination.mainManagedObjectContext.reset()
            let restored = try XCTUnwrap(destination.mainManagedObjectContext.fetch(AlertType.fetchRequest()).first)
            XCTAssertEqual(restored.repeatSound, repeats)
            XCTAssertEqual(restored.snoozeperiod, 30)
        }
    }

    func testEveryAlarmTypeFieldTracksChangesAndRevertingClearsDraft() {
        let (core, manager, type, _) = setupAlarm()
        defer { manager.stopAlarmSound() }
        let editor = AlertTypeEditorViewModel(alertType: type, coreDataManager: core, close: {})
        XCTAssertFalse(editor.hasChanges)
        let switches: [ReferenceWritableKeyPath<AlertTypeEditorViewModel, Bool>] = [\.enabled, \.overrideMute, \.repeatSound, \.snooze, \.vibrate]
        for key in switches {
            let saved = editor[keyPath: key]
            editor[keyPath: key] = !saved
            XCTAssertTrue(editor.hasChanges)
            editor[keyPath: key] = saved
            XCTAssertFalse(editor.hasChanges)
        }
        let name = editor.name
        editor.name = "Changed name"
        XCTAssertTrue(editor.hasChanges)
        editor.name = name
        XCTAssertFalse(editor.hasChanges)
        let sound = editor.soundName
        editor.soundName = nil
        XCTAssertTrue(editor.hasChanges)
        editor.soundName = sound
        XCTAssertFalse(editor.hasChanges)
        let snooze = editor.snoozePeriod
        editor.snoozePeriod = 120
        XCTAssertTrue(editor.hasChanges)
        editor.snoozePeriod = snooze
        XCTAssertFalse(editor.hasChanges)
        XCTAssertEqual(type.name, name)
        XCTAssertEqual(type.soundname, sound)
        XCTAssertEqual(type.snoozeperiod, snooze)
    }

    func testUnchangedNewTypeCannotBeSavedAndChangedDraftCan() throws {
        let core = CoreDataManager(inMemoryModelName: "xdrip")
        let count = try core.mainManagedObjectContext.count(for: AlertType.fetchRequest())
        var closes = 0
        let editor = AlertTypeEditorViewModel(alertType: nil, coreDataManager: core, close: { closes += 1 })
        XCTAssertFalse(editor.hasChanges)
        editor.save()
        XCTAssertEqual(closes, 0)
        XCTAssertEqual(try core.mainManagedObjectContext.count(for: AlertType.fetchRequest()), count)
        editor.name = "New alarm type"
        XCTAssertTrue(editor.hasChanges)
        editor.save()
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(editor.hasChanges)
        XCTAssertTrue(try core.mainManagedObjectContext.fetch(AlertType.fetchRequest()).contains { $0.name == "New alarm type" })
    }

    func testPreviewPauseResumeUsesDraftWithoutMarkingItChanged() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            h.sound.stopPlaying()
        }
        let editor = AlertTypeEditorViewModel(alertType: type, coreDataManager: core, soundPlayer: h.sound, close: {})
        editor.togglePreview()
        XCTAssertTrue(editor.isPreviewPlaying)
        XCTAssertFalse(editor.hasChanges)
        XCTAssertEqual(h.players[0].numberOfLoops, -1)
        editor.togglePreview()
        XCTAssertFalse(editor.isPreviewPlaying)
        XCTAssertEqual(h.players[0].pauses, 1)
        h.activate()
        XCTAssertEqual(h.players[0].starts, 0)
        editor.togglePreview()
        h.activate()
        XCTAssertTrue(editor.isPreviewPlaying)
        XCTAssertEqual(h.players.count, 1)
        XCTAssertEqual(h.players[0].starts, 1)
        editor.stopSoundPlayerIfPlaying()
        XCTAssertFalse(editor.isPreviewPlaying)
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertFalse(editor.hasChanges)
    }

    func testPreviewStopsOnDraftChangesAndSilentPreviewIsDisabled() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            h.sound.stopPlaying()
        }
        let editor = AlertTypeEditorViewModel(alertType: type, coreDataManager: core, soundPlayer: h.sound, close: {})
        editor.togglePreview()
        h.activate()
        editor.repeatSound = false
        XCTAssertFalse(editor.isPreviewPlaying)
        XCTAssertFalse(h.sound.isPlaying())
        editor.soundName = ""
        editor.vibrate = false
        XCTAssertFalse(editor.canPreview)
        editor.togglePreview()
        XCTAssertFalse(h.sound.isPlaying())
        XCTAssertTrue(type.repeatSound)
        editor.soundName = nil
        XCTAssertTrue(editor.canPreview)
        editor.enabled = false
        XCTAssertFalse(editor.canPreview)
        XCTAssertEqual(editor.rows, [.enabled, .name])
    }

    func testPausedPreviewCannotResumeAfterStopOrInterruption() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        h.sound.pausePlaying()
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        XCTAssertTrue(h.activations.isEmpty)
        h.sound.stopPlaying()
        h.sound.resumePlaying()
        XCTAssertTrue(h.activations.isEmpty)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testRepeatedVibrationStartsWithAudioAndStopsWithPlayback() {
        let h = AudioHarness()
        var pulses = 0
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, repeatVibration: { pulses += 1 })
        XCTAssertTrue(h.vibrationEvents.isEmpty)
        h.activate()
        XCTAssertEqual(h.vibrationEvents.count, 1)
        h.vibrationEvents[0]()
        XCTAssertEqual(pulses, 1)
        h.sound.stopPlaying()
        XCTAssertEqual(h.vibrationCancellations, 1)
        h.vibrationEvents[0]()
        XCTAssertEqual(pulses, 1)
    }

    func testPausedAndInterruptedVibrationCannotLeakIntoResumedPlayback() {
        let h = AudioHarness()
        var pulses = 0
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, repeatVibration: { pulses += 1 })
        h.activate()
        h.vibrationEvents[0]()
        h.sound.pausePlaying()
        h.vibrationEvents[0]()
        XCTAssertEqual(pulses, 1)
        h.sound.resumePlaying()
        h.activate()
        h.vibrationEvents[0]()
        XCTAssertEqual(pulses, 1)
        h.vibrationEvents[1]()
        XCTAssertEqual(pulses, 2)
        h.sound.handleInterruption(type: .began, shouldResume: false)
        h.vibrationEvents[1]()
        XCTAssertEqual(pulses, 2)
        h.sound.handleInterruption(type: .ended, shouldResume: true)
        h.activate()
        h.vibrationEvents[2]()
        XCTAssertEqual(pulses, 3)
        h.sound.stopPlaying()
        XCTAssertEqual(h.vibrationCancellations, 3)
    }

    func testVibrationRepetitionRequiresLoopingAndSuccessfulAudio() {
        let h = AudioHarness()
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true)
        h.activate()
        XCTAssertTrue(h.vibrationEvents.isEmpty)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatVibration: {})
        h.activate()
        XCTAssertTrue(h.vibrationEvents.isEmpty)
        h.sound.playSound(soundFileName: "xdripalert.aif", repeatSound: true, repeatVibration: {})
        h.players.last?.succeeds = false
        h.activate()
        XCTAssertTrue(h.vibrationEvents.isEmpty)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testReplacementAndSnoozeCancelOwningAlarmVibration() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            withExtendedLifetime(core) {}
        }
        type.vibrate = true
        _ = present(manager, type, .low)
        h.activate()
        XCTAssertEqual(h.vibrationEvents.count, 1)
        type.vibrate = false
        _ = present(manager, type, .verylow)
        h.activate()
        XCTAssertEqual(h.vibrationCancellations, 1)
        XCTAssertEqual(h.vibrationEvents.count, 1)
        manager.stopAlarmSound()
        type.vibrate = true
        _ = present(manager, type, .low)
        h.activate()
        XCTAssertEqual(h.vibrationEvents.count, 2)
        manager.snooze(alertKind: .low, snoozePeriodInMinutes: 30, response: nil)
        XCTAssertEqual(h.vibrationCancellations, 2)
        XCTAssertFalse(h.sound.isPlaying())
    }

    func testPreviewVibrationPausesResumesAndStopsWhenVibrateIsDisabled() {
        let (core, manager, type, h) = setupAlarm()
        defer {
            manager.stopAlarmSound()
            h.sound.stopPlaying()
        }
        type.vibrate = true
        let editor = AlertTypeEditorViewModel(alertType: type, coreDataManager: core, soundPlayer: h.sound, close: {})
        editor.togglePreview()
        h.activate()
        XCTAssertEqual(h.vibrationEvents.count, 1)
        editor.togglePreview()
        XCTAssertEqual(h.vibrationCancellations, 1)
        editor.togglePreview()
        h.activate()
        XCTAssertEqual(h.vibrationEvents.count, 2)
        editor.vibrate = false
        XCTAssertEqual(h.vibrationCancellations, 2)
        XCTAssertFalse(editor.isPreviewPlaying)
    }

    func testLegacyBackupDefaultsToSinglePlaybackAndNewFieldRoundTrips() throws {
        let legacy = Data(#"{"enabled":true,"name":"Low","overrideMute":true,"snooze":true,"snoozePeriod":30,"vibrate":true,"entries":[]}"#.utf8)
        var record = try JSONDecoder().decode(BackupAlertType.self, from: legacy)
        XCTAssertFalse(record.repeatSound ?? false)
        record.repeatSound = true
        XCTAssertEqual(try JSONDecoder().decode(BackupAlertType.self, from: JSONEncoder().encode(record)).repeatSound, true)
    }

    func testV36SQLiteMigrationPreservesSettingsAndDefaultsRepetitionOff() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let models = try XCTUnwrap(Bundle.main.url(forResource: "xdrip", withExtension: "momd"))
        let oldModel = try XCTUnwrap(NSManagedObjectModel(contentsOf: models.appendingPathComponent("xdrip v36.mom")))
        let newModel = try XCTUnwrap(NSManagedObjectModel(contentsOf: models.appendingPathComponent("xdrip v37.mom")))
        let url = directory.appendingPathComponent("migration.sqlite")
        let old = NSPersistentStoreCoordinator(managedObjectModel: oldModel)
        let store = try old.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = old
        let type = NSEntityDescription.insertNewObject(forEntityName: "AlertType", into: context)
        type.setValue("Existing Low", forKey: "name")
        type.setValue(true, forKey: "enabled")
        type.setValue(true, forKey: "overridemute")
        type.setValue(true, forKey: "snooze")
        type.setValue(false, forKey: "vibrate")
        type.setValue(30, forKey: "snoozeperiod")
        type.setValue("Old sound", forKey: "soundname")
        try context.save()
        try old.remove(store)
        let current = NSPersistentStoreCoordinator(managedObjectModel: newModel)
        let migrated = try current.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url,
            options: [NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true])
        defer { try? current.remove(migrated) }
        let destination = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        destination.persistentStoreCoordinator = current
        let restored = try XCTUnwrap(destination.fetch(AlertType.fetchRequest()).first)
        XCTAssertEqual(restored.name, "Existing Low")
        XCTAssertTrue(restored.overridemute)
        XCTAssertEqual(restored.snoozeperiod, 30)
        XCTAssertEqual(restored.soundname, "Old sound")
        XCTAssertFalse(restored.repeatSound)
    }
}

// MARK: - Alarm screen

@MainActor
final class AlarmScreenTests: XCTestCase {
    /// Expected lists from a Python port of `AlarmScreenFamily.gridSnoozeMinutes`.
    func testButtonsUnderTheLargeOneLeaveOutItsPeriod() {
        XCTAssertEqual(AlarmScreenFamily(.verylow).gridSnoozeMinutes(defaultMinutes: 30), [10, 15, 45, 60, 120])
        XCTAssertEqual(AlarmScreenFamily(.high).gridSnoozeMinutes(defaultMinutes: 60), [30, 120, 240, 360, 480])
        XCTAssertEqual(AlarmScreenFamily(.missedreading).gridSnoozeMinutes(defaultMinutes: 45), [15, 30, 60, 120, 240])
    }

    func testEveryOneTapPeriodIsASnoozePeriodOfThePicker() {
        for kind in AlertKind.allCases {
            for minutes in AlarmScreenFamily(kind).quickSnoozeMinutes {
                XCTAssertTrue(ConstantsAlerts.snoozeValueMinutes.contains(minutes), "\(kind): \(minutes)")
            }
        }
    }

    func testOnlyThePickerOfAFiredAlarmNamesItsKind() {
        let core = CoreDataManager(inMemoryModelName: "xdrip")
        defer { withExtendedLifetime(core) {} }
        let manager = AlertManager(coreDataManager: core, soundPlayer: nil, notificationCenter: TestAlertNotificationCenter())

        let preSnooze = manager.createPickerViewData(forAlertKind: .low, content: nil, actionHandler: nil, cancelHandler: nil)
        XCTAssertNil(preSnooze.alarmKind)

        let content = UNMutableNotificationContent()
        content.userInfo[AlertManager.alarmDetailKey] = "3.9 → → 3.6 in 20 min"
        let fired = manager.createPickerViewData(forAlertKind: .predictedLow, content: content, actionHandler: nil, cancelHandler: nil)
        XCTAssertEqual(fired.alarmKind, .predictedLow)
        XCTAssertEqual(fired.alarmDetail, "3.9 → → 3.6 in 20 min")
    }

    func testARaisedAlarmKeepsItsScreenAndTakesTheNewActions() {
        let saved = UserDefaults.standard.preferLargeSnoozeScreen
        defer { UserDefaults.standard.preferLargeSnoozeScreen = saved }
        UserDefaults.standard.preferLargeSnoozeScreen = true
        let stateModel = RootTabStateModel()

        stateModel.presentPicker(picker(.low))
        let screen = stateModel.alarmScreen
        XCTAssertEqual(screen?.kind, .low)
        XCTAssertNil(stateModel.pickerData)

        let newer = picker(.low)
        stateModel.presentPicker(newer)
        XCTAssertTrue(stateModel.alarmScreen === screen)
        XCTAssertTrue(stateModel.alarmScreen?.pickerViewData === newer)

        stateModel.presentPicker(picker(.verylow))
        XCTAssertEqual(stateModel.alarmScreen?.kind, .verylow)
        XCTAssertFalse(stateModel.alarmScreen === screen)
    }

    func testPreSnoozeAndTheSmallSettingKeepThePickerSheet() {
        let saved = UserDefaults.standard.preferLargeSnoozeScreen
        defer { UserDefaults.standard.preferLargeSnoozeScreen = saved }
        UserDefaults.standard.preferLargeSnoozeScreen = true
        let preSnooze = RootTabStateModel()
        preSnooze.presentPicker(picker(nil))
        XCTAssertNil(preSnooze.alarmScreen)
        XCTAssertNotNil(preSnooze.pickerData)

        UserDefaults.standard.preferLargeSnoozeScreen = false
        let small = RootTabStateModel()
        small.presentPicker(picker(.low))
        XCTAssertNil(small.alarmScreen)
        XCTAssertNotNil(small.pickerData)
    }

    func testATestAlarmNeverTakesTheScreenOfARealOne() {
        let saved = UserDefaults.standard.preferLargeSnoozeScreen
        defer { UserDefaults.standard.preferLargeSnoozeScreen = saved }
        UserDefaults.standard.preferLargeSnoozeScreen = true
        let stateModel = RootTabStateModel()
        stateModel.presentPicker(picker(.low))
        let test = picker(.verylow)
        test.isTest = true
        stateModel.presentPicker(test)
        XCTAssertEqual(stateModel.alarmScreen?.kind, .low)
    }

    private func picker(_ kind: AlertKind?) -> PickerViewData {
        let data = PickerViewData(withMainTitle: nil, withSubTitle: nil, withData: ConstantsAlerts.snoozeValueStrings,
                                  selectedRow: 0, withPriority: .high, actionButtonText: nil, cancelButtonText: nil,
                                  onActionClick: { _ in }, onCancelClick: nil, didSelectRowHandler: nil)
        data.alarmKind = kind
        return data
    }
}

final class CustomAlarmSoundTests: XCTestCase {
    func testImportedNamesAreSafeAndUnique() {
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: "Rooster", taken: []), "Rooster")
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: "rooster", taken: ["Rooster"]), "rooster 2")
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: "Rooster", taken: ["rooster", "Rooster 2"]), "Rooster 3")
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: "a/b:c", taken: []), "a-b-c")
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: "  .  ", taken: []), "Sound")
        XCTAssertEqual(CustomAlarmSounds.uniqueName(for: String(repeating: "x", count: 60), taken: []).count, 40)
    }

    func testImportedSoundsAreListedFoundAndDeleted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for file in [CustomAlarmSounds.fileName(for: "b"), CustomAlarmSounds.fileName(for: "A"), "other.caf"] {
            try Data([0]).write(to: directory.appendingPathComponent(file))
        }
        XCTAssertEqual(CustomAlarmSounds.names(in: directory), ["A", "b"])
        XCTAssertEqual(AlarmSoundFiles.fileName(forSoundName: "A", imported: directory), "custom~A.caf")
        XCTAssertEqual(AlarmSoundFiles.fileName(forSoundName: "Gone", imported: directory), "xdripalert.aif")
        XCTAssertEqual(AlarmSoundFiles.fileName(forSoundName: "Nightguard", imported: directory), "Nightguard.caf")
        XCTAssertNotNil(AlarmSoundFiles.url(for: "custom~A.caf", imported: directory))
        XCTAssertNil(AlarmSoundFiles.url(for: "custom~Gone.caf", imported: directory))
        XCTAssertNil(SystemAlarmPolicy.soundFileName("custom~A.caf"))
        CustomAlarmSounds.delete("A", from: directory)
        XCTAssertEqual(CustomAlarmSounds.names(in: directory), ["b"])
    }
}

final class AlarmTestPolicyTests: XCTestCase {
    func testTestNotificationsAreNeverTakenForRealAlarms() {
        for kind in AlertKind.allCases {
            let identifier = AlarmTestPolicy.identifier(for: kind)
            XCTAssertNotEqual(identifier, kind.notificationIdentifier())
            XCTAssertFalse(AlarmVibrateFirstPolicy.isNotification(identifier, of: kind))
            XCTAssertFalse(AlarmVibrateFirstPolicy.isNotification(AlarmTestPolicy.delayedSoundIdentifier(for: kind), of: kind))
        }
    }

    func testATestNotificationNamesItsAlarm() {
        for kind in AlertKind.allCases {
            XCTAssertEqual(AlarmTestPolicy.kind(of: AlarmTestPolicy.identifier(for: kind)), kind)
            XCTAssertEqual(AlarmTestPolicy.kind(of: AlarmTestPolicy.delayedSoundIdentifier(for: kind)), kind)
            XCTAssertNil(AlarmTestPolicy.kind(of: kind.notificationIdentifier()))
        }
        XCTAssertNil(AlarmTestPolicy.kind(of: "testAlarm.99"))
    }

    func testTheTitleIsMarkedAsATest() {
        XCTAssertEqual(AlarmTestPolicy.title("LOW 3.6 ↘ ", marker: "TEST"), "TEST: LOW 3.6 ↘")
    }
}

final class AlarmRearmPolicyTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func threshold(_ kind: AlertKind) -> Double {
        switch kind {
        case .verylow: return 55
        case .low: return 70
        case .high, .persistentHigh: return 180
        case .veryhigh: return 250
        default: return 0
        }
    }

    private func answered(_ kind: AlertKind, value: Double) -> [String: Double] {
        AlarmRearmPolicy.answering(kind, valueMgDl: value, date: start, thresholdMgDl: threshold, in: [:])
    }

    private func isQuiet(_ kind: AlertKind, _ episodes: inout [String: Double], value: Double, minutes: Double) -> Bool {
        let result = AlarmRearmPolicy.evaluate(kind, valueMgDl: value, thresholdMgDl: threshold(kind),
                                               date: start.addingTimeInterval(minutes * 60), in: episodes)
        episodes = result.episodes
        return result.quiet
    }

    func testAnAnsweredLowStaysQuietUntilGlucoseIsBackPastItsValueByTheMargin() {
        var episodes = answered(.low, value: 65)
        XCTAssertTrue(isQuiet(.low, &episodes, value: 62, minutes: 5))
        XCTAssertTrue(isQuiet(.low, &episodes, value: 78, minutes: 10))
        XCTAssertTrue(isQuiet(.low, &episodes, value: 68, minutes: 15))
        XCTAssertFalse(isQuiet(.low, &episodes, value: 79, minutes: 20))
        XCTAssertFalse(isQuiet(.low, &episodes, value: 65, minutes: 25))
    }

    func testAnAnsweredHighStaysQuietUntilGlucoseIsBackDown() {
        var episodes = answered(.high, value: 200)
        XCTAssertTrue(isQuiet(.high, &episodes, value: 172, minutes: 5))
        XCTAssertFalse(isQuiet(.high, &episodes, value: 171, minutes: 10))
        var persistent = answered(.persistentHigh, value: 200)
        XCTAssertTrue(isQuiet(.persistentHigh, &persistent, value: 190, minutes: 5))
        XCTAssertFalse(isQuiet(.persistentHigh, &persistent, value: 171, minutes: 10))
    }

    func testAnsweringAnUrgentAlarmQuietsTheWeakerOneAndUrgentLowAlwaysRepeats() {
        var high = answered(.veryhigh, value: 260)
        XCTAssertTrue(isQuiet(.veryhigh, &high, value: 255, minutes: 5))
        XCTAssertTrue(isQuiet(.high, &high, value: 230, minutes: 10))
        var low = answered(.verylow, value: 50)
        XCTAssertTrue(isQuiet(.low, &low, value: 60, minutes: 5))
        XCTAssertFalse(isQuiet(.verylow, &low, value: 50, minutes: 10))
    }

    func testAGapInTheReadingsEndsTheEpisode() {
        var episodes = answered(.low, value: 65)
        XCTAssertTrue(isQuiet(.low, &episodes, value: 60, minutes: 30))
        XCTAssertFalse(isQuiet(.low, &episodes, value: 60, minutes: 61))
    }

    func testAnAnswerAfterRecoveryOrToAnotherAlarmQuietsNothing() {
        XCTAssertEqual(answered(.low, value: 90), [:])
        XCTAssertEqual(answered(.missedreading, value: 65), [:])
        XCTAssertEqual(Array(answered(.veryhigh, value: 230).keys), [String(AlertKind.high.rawValue)])
    }
}
