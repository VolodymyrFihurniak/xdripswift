//
//  VehicleMode.swift
//  xdrip
//
//  Vehicle mode, after xDrip+ (`VehicleMode`, `ActivityRecognizedService`; GPL-3.0, see THIRD_PARTY_NOTICES.md).
//  While the phone is in a vehicle the low alarm limits can be raised (xDrip+ `raise_low_limit_in_vehicle_mode`,
//  18 mg/dL) and every new reading can be spoken (xDrip+ `speak_readings_in_vehicle_mode`).
//
//  xDrip+ learns that it is in a vehicle from Google's activity recognition or from the car's Bluetooth audio
//  device. iOS has no Google service: the motion source is Core Motion's automotive activity (the "Motion & Fitness"
//  permission) and the audio source is the current audio route (CarPlay or a car Bluetooth device the user names).
//
//  Never compiled outside the CI, never tried in a car or on a phone.
//

import AVFoundation
import CoreMotion
import Foundation
import os
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Texts and keys

/// Localised texts of vehicle mode (SettingsViews table, `vehicleMode.` keys).
enum VehicleModeText {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("vehicleMode." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

enum VehicleModeKey {
    /// Master switch. Off by default.
    static let enabled = "vehicleModeEnabled"
    /// Detect driving from Core Motion's automotive activity. On by default once vehicle mode is on.
    static let detectMotion = "vehicleModeDetectMotion"
    /// Detect driving from the audio route (CarPlay, a car Bluetooth device). Off by default.
    static let detectCarAudio = "vehicleModeDetectCarAudio"
    /// Name of the car's Bluetooth audio device, as iOS reports the route. Belongs to this phone, not backed up.
    static let carAudioName = "vehicleModeCarAudioName"
    /// Raise the Very low, Low and Predicted low limits by 18 mg/dL while driving. Off by default.
    static let raiseLow = "vehicleModeRaiseLow"
    /// Speak every new reading while driving. Off by default.
    static let speak = "vehicleModeSpeak"
    /// Read the newest value once when the phone connects to the car. Off by default.
    static let speakOnConnect = "vehicleModeSpeakOnConnect"
    /// A notification when vehicle mode starts. On by default (xDrip+ plays a chime).
    static let notify = "vehicleModeNotify"
    /// Repeat the notification every 90 minutes of driving. On by default (xDrip+ `repeat_sound_in_vehicle_mode`).
    static let repeatNotice = "vehicleModeRepeatNotice"
    /// The detected state as JSON (`VehicleModeSnapshot`). Runtime state, not backed up.
    static let state = "vehicleModeState"
}

extension Notification.Name {
    /// Posted on the main thread when vehicle mode starts or ends.
    static let vehicleModeDidChange = Notification.Name("vehicleModeDidChange")
    /// Posted on the main thread when the phone starts to play to the car and the value should be read.
    static let vehicleModeCarConnected = Notification.Name("vehicleModeCarConnected")
}

// MARK: - Pure types

enum VehicleMotionKind: Int, Codable {
    case unknown = 0
    case stationary = 1
    case walking = 2
    case running = 3
    case cycling = 4
    case automotive = 5
}

enum VehicleMotionConfidence: Int, Comparable {
    case low = 0
    case medium = 1
    case high = 2

    static func < (lhs: VehicleMotionConfidence, rhs: VehicleMotionConfidence) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// One motion type Core Motion reported, with the time it started.
struct VehicleMotionSample: Equatable {
    let date: Date
    let kind: VehicleMotionKind
    let confidence: VehicleMotionConfidence
}

extension VehicleMotionSample {
    /// Core Motion may set several flags at once. A car at a red light can be both automotive and stationary, so
    /// automotive wins, then the movements of a person (cycling, running, walking), then stationary.
    init(activity: CMMotionActivity) {
        let kind: VehicleMotionKind
        if activity.automotive {
            kind = .automotive
        } else if activity.cycling {
            kind = .cycling
        } else if activity.running {
            kind = .running
        } else if activity.walking {
            kind = .walking
        } else if activity.stationary {
            kind = .stationary
        } else {
            kind = .unknown
        }
        let confidence: VehicleMotionConfidence
        switch activity.confidence {
        case .high:
            confidence = .high
        case .medium:
            confidence = .medium
        default:
            confidence = .low
        }
        self.init(date: activity.startDate, kind: kind, confidence: confidence)
    }
}

/// One output of the current audio route.
struct VehicleAudioPort: Equatable {
    /// iOS calls the route of CarPlay and of a wired car connection `carAudio`.
    let isCarAudio: Bool
    let isBluetooth: Bool
    let name: String
}

/// What vehicle mode knows. Stored as JSON in `VehicleModeKey.state`.
struct VehicleModeSnapshot: Codable, Equatable {
    /// Core Motion says the phone is in a vehicle.
    var motionActive = false
    /// The last time the motion source confirmed it, for the safety expiry.
    var motionConfirmedAt: Date?
    /// The audio route is the car's.
    var audioActive = false
    /// When vehicle mode started (either source).
    var activeSince: Date?
    /// When the last "vehicle mode" notification was posted.
    var lastNoticeAt: Date?

    var isActive: Bool { motionActive || audioActive }
}

// MARK: - Rules

/// The decisions of vehicle mode, free of Core Motion and UserDefaults so they can be tested.
/// Expected values in `VehicleModeTests` come from tools/vehicle_mode_reference.py.
enum VehicleModeRules {
    /// xDrip+ `vehicle_mode_adjust_mgdl`.
    static let lowThresholdOffsetMgDl = 18.0
    /// A stop this long (traffic lights excepted) ends the mode. xDrip+ ends it at once on any other activity,
    /// but Google's recogniser keeps "in vehicle" at a red light, Core Motion often does not.
    static let stationaryHold: TimeInterval = 5 * 60
    /// Without a word from the motion source for this long the mode ends by itself (a missed stop).
    static let maximumDuration: TimeInterval = 12 * 3600
    /// xDrip+ repeats its notification after 90 minutes.
    static let repeatInterval: TimeInterval = 90 * 60
    /// How far back Core Motion's history is read. Equal to `maximumDuration`, so a long drive is confirmed again.
    static let historyWindow: TimeInterval = 12 * 3600
    /// The history is read at most this often.
    static let minimumQueryInterval: TimeInterval = 30

    /// The newest sample that counts: a known motion type with at least medium confidence (xDrip+ needs 75 of 100
    /// to start; Core Motion has low, medium and high). A later sample wins a tie.
    static func newestUsable(_ samples: [VehicleMotionSample]) -> VehicleMotionSample? {
        var newest: VehicleMotionSample?
        for sample in samples where sample.kind != .unknown && sample.confidence >= .medium {
            if let current = newest, sample.date < current.date { continue }
            newest = sample
        }
        return newest
    }

    /// Whether the motion source says "in a vehicle". `nil`: no usable sample, so no change.
    /// - automotive: yes
    /// - not active before: no
    /// - walking, running or cycling: the person left the vehicle
    /// - stationary: still driving until the stop has lasted `stationaryHold`
    static func nextMotionState(samples: [VehicleMotionSample], wasActive: Bool, now: Date) -> Bool? {
        guard let last = newestUsable(samples) else { return nil }
        if last.kind == .automotive { return true }
        guard wasActive else { return false }
        switch last.kind {
        case .walking, .running, .cycling:
            return false
        default:
            return now.timeIntervalSince(last.date) < stationaryHold
        }
    }

    /// Seconds until the stop in `samples` has lasted `stationaryHold`, plus one; nil when the newest sample is not a stop.
    static func stationaryRecheckDelay(samples: [VehicleMotionSample], now: Date) -> TimeInterval? {
        guard let last = newestUsable(samples), last.kind == .stationary else { return nil }
        return max(1, stationaryHold - now.timeIntervalSince(last.date) + 1)
    }

    /// Applies what the sources said. `nil` leaves a source as it was; with no word from the motion source for
    /// `maximumDuration` the motion state ends.
    static func updated(_ snapshot: VehicleModeSnapshot, motion: Bool?, audio: Bool?, now: Date) -> VehicleModeSnapshot {
        var result = snapshot
        if let motion {
            result.motionActive = motion
            result.motionConfirmedAt = motion ? now : nil
        } else if result.motionActive {
            let confirmed = result.motionConfirmedAt ?? now
            if now.timeIntervalSince(confirmed) >= maximumDuration {
                result.motionActive = false
                result.motionConfirmedAt = nil
            } else if result.motionConfirmedAt == nil {
                result.motionConfirmedAt = now
            }
        }
        if let audio { result.audioActive = audio }
        if result.isActive {
            if !snapshot.isActive {
                result.activeSince = now
                result.lastNoticeAt = nil
            }
        } else {
            result.activeSince = nil
            result.lastNoticeAt = nil
        }
        return result
    }

    /// xDrip+ `checkVehicleRepeatNotification`: another notice once the last one is more than 90 minutes old.
    static func shouldRepeatNotice(lastNoticeAt: Date?, now: Date) -> Bool {
        guard let lastNoticeAt else { return false }
        return now.timeIntervalSince(lastNoticeAt) > repeatInterval
    }

    /// Whether an audio route is the car's: CarPlay (or a wired car) by itself, a Bluetooth output only when its
    /// name is the one the user gave (case and surrounding spaces ignored).
    static func isCarRoute(ports: [VehicleAudioPort], learnedName: String) -> Bool {
        let wanted = learnedName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ports.contains { port in
            if port.isCarAudio { return true }
            return port.isBluetooth && !wanted.isEmpty
                && port.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
        }
    }

    /// xDrip+ raises every low-side alarm (and its forecast low mark): here Very low, Low and Predicted low.
    static func raisesLowLimit(_ kind: AlertKind) -> Bool {
        switch kind {
        case .verylow, .low, .predictedLow:
            return true
        default:
            return false
        }
    }

    static func effectiveLowThreshold(kind: AlertKind, valueMgDl: Double, vehicleModeActive: Bool, raiseLow: Bool) -> Double {
        vehicleModeActive && raiseLow && raisesLowLimit(kind) ? valueMgDl + lowThresholdOffsetMgDl : valueMgDl
    }

    /// An audio route that flaps (a phone call, a car restart) does not read the value again.
    static let carAnnouncementGap: TimeInterval = 10 * 60

    /// The value is read once when the phone starts to play to the car.
    static func shouldAnnounceOnCar(wasConnected: Bool, isConnected: Bool, lastAnnouncedAt: Date?, now: Date) -> Bool {
        guard isConnected, !wasConnected else { return false }
        guard let lastAnnouncedAt else { return true }
        return now.timeIntervalSince(lastAnnouncedAt) >= carAnnouncementGap
    }
}

// MARK: - Facade

/// What the rest of the app asks: is vehicle mode on, which limit applies, should readings be spoken.
/// Reads UserDefaults only, so any thread may call it.
enum VehicleMode {
    private static func flag(_ key: String, defaultValue: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue
    }

    static var isEnabled: Bool { flag(VehicleModeKey.enabled, defaultValue: false) }
    static var detectsMotion: Bool { flag(VehicleModeKey.detectMotion, defaultValue: true) }
    static var detectsCarAudio: Bool { flag(VehicleModeKey.detectCarAudio, defaultValue: false) }
    static var raisesLowLimits: Bool { flag(VehicleModeKey.raiseLow, defaultValue: false) }
    static var speaksReadingsSetting: Bool { flag(VehicleModeKey.speak, defaultValue: false) }
    static var speaksOnCarConnection: Bool { isEnabled && detectsCarAudio && flag(VehicleModeKey.speakOnConnect, defaultValue: false) }
    static var notifiesOnStart: Bool { flag(VehicleModeKey.notify, defaultValue: true) }
    static var repeatsNotice: Bool { flag(VehicleModeKey.repeatNotice, defaultValue: true) }

    static var carAudioName: String {
        UserDefaults.standard.string(forKey: VehicleModeKey.carAudioName) ?? ""
    }

    static func snapshot() -> VehicleModeSnapshot {
        guard let data = UserDefaults.standard.data(forKey: VehicleModeKey.state),
              let snapshot = try? JSONDecoder().decode(VehicleModeSnapshot.self, from: data) else { return VehicleModeSnapshot() }
        return snapshot
    }

    static func save(_ snapshot: VehicleModeSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: VehicleModeKey.state)
    }

    /// The phone is in a vehicle and vehicle mode is switched on.
    static var isActive: Bool { isEnabled && snapshot().isActive }

    /// The limit a low-side alarm uses now: the alarm's own value, 18 mg/dL higher while driving with the option on.
    static func lowAlarmValueMgDl(for kind: AlertKind, entryValue: Double) -> Double {
        guard isEnabled, VehicleModeRules.raisesLowLimit(kind) else { return entryValue }
        return VehicleModeRules.effectiveLowThreshold(kind: kind, valueMgDl: entryValue, vehicleModeActive: isActive, raiseLow: raisesLowLimits)
    }

    /// New readings are spoken even when "Speak readings" is off (xDrip+ `bg_to_speech || VehicleMode.shouldSpeak()`).
    static var speaksReadings: Bool { isActive && speaksReadingsSetting }
}

// MARK: - Motion permission

enum VehicleModeMotionAccess {
    static var isAvailable: Bool { CMMotionActivityManager.isActivityAvailable() }
    static var status: CMAuthorizationStatus { CMMotionActivityManager.authorizationStatus() }
    /// False once iOS has refused access or this phone cannot recognise motion.
    static var isUsable: Bool { isAvailable && status != .denied && status != .restricted }

    static var statusText: String {
        guard isAvailable else { return VehicleModeText.text("motionUnavailable", "Not available on this phone") }
        switch status {
        case .authorized:
            return VehicleModeText.text("motionAllowed", "Allowed")
        case .denied:
            return VehicleModeText.text("motionDenied", "Not allowed: tap to open Settings")
        case .restricted:
            return VehicleModeText.text("motionRestricted", "Restricted on this phone")
        default:
            return VehicleModeText.text("motionNotAsked", "Not asked yet")
        }
    }

    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

// MARK: - Manager

/// Watches Core Motion and the audio route, keeps `VehicleModeSnapshot` up to date and posts the notices.
/// Created once by `RootApplicationCoordinator`; does nothing while vehicle mode is off.
///
/// Live motion updates only arrive while the app runs (it does, in the background, for the Bluetooth sensor and
/// the audio keep-alive). Every new glucose reading also reads Core Motion's history of the last 12 hours, so
/// a suspended app catches up at its next wake. Everything runs on the main thread.
final class VehicleModeManager {
    static let shared = VehicleModeManager()

    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryVehicleMode)
    private let activityManager = CMMotionActivityManager()
    private static let noticeIdentifier = "VehicleMode-Notice"
    private var started = false
    private var isUpdating = false
    private var lastQuery: Date?
    private var lastCarAnnouncement: Date?
    private var appliedConfiguration: String?
    private var recheck: DispatchWorkItem?

    private init() {}

    /// Starts watching. Safe to call more than once.
    func start() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.start() }
            return
        }
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refresh(force: false)
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.refreshAudio()
        }
        // Switches in Settings only write UserDefaults: look at them when anything in UserDefaults changes.
        // Defaults notifications are delivered on the writer's thread, and an observer queued on `.main` makes a background
        // writer (the Libre 2 unlock count during a reconnect) wait for the main queue: receive inline, hop to main afterwards
        // (`DexcomShareUploadTests.testBackgroundLibreUnlockCountWriteDoesNotWaitForSettingsMainQueue` guards this).
        center.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.configurationMayHaveChanged() }
        }
        applyConfiguration()
    }

    /// A new glucose reading arrived: read the motion history, check the audio route, end a stale mode and
    /// repeat the notice when it is due.
    func processNewReading(now: Date = Date()) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.processNewReading(now: now) }
            return
        }
        guard VehicleMode.isEnabled else { return }
        refresh(force: false, now: now)
        apply(motion: nil, audio: nil, now: now)
        let snapshot = VehicleMode.snapshot()
        if snapshot.isActive, VehicleMode.notifiesOnStart, VehicleMode.repeatsNotice,
           VehicleModeRules.shouldRepeatNotice(lastNoticeAt: snapshot.lastNoticeAt, now: now) {
            let minutes = Int(now.timeIntervalSince(snapshot.activeSince ?? now) / 60)
            postNotice(String(format: VehicleModeText.text("notice.still", "Still in vehicle mode, %ld min so far."), minutes), now: now)
        }
    }

    // MARK: Configuration

    private func configurationMayHaveChanged() {
        if configurationSignature() != appliedConfiguration { applyConfiguration() }
    }

    private func configurationSignature() -> String {
        "\(VehicleMode.isEnabled)-\(VehicleMode.detectsMotion)-\(VehicleMode.detectsCarAudio)"
    }

    private func applyConfiguration() {
        appliedConfiguration = configurationSignature()
        let enabled = VehicleMode.isEnabled
        if enabled, VehicleMode.detectsMotion, VehicleModeMotionAccess.isUsable {
            startUpdates()
        } else {
            stopUpdates()
        }
        // A source that is off no longer keeps the mode on.
        apply(motion: enabled && VehicleMode.detectsMotion ? nil : false,
              audio: enabled && VehicleMode.detectsCarAudio ? nil : false,
              now: Date())
        if enabled {
            refresh(force: true)
        }
    }

    // MARK: Motion

    private func startUpdates() {
        guard !isUpdating else { return }
        isUpdating = true
        // The first start asks for Motion & Fitness access.
        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, let activity else { return }
            self.ingest([VehicleMotionSample(activity: activity)], now: Date())
        }
    }

    private func stopUpdates() {
        guard isUpdating else { return }
        isUpdating = false
        activityManager.stopActivityUpdates()
        recheck?.cancel()
    }

    /// Reads the audio route and the last 12 hours of motion. `force` ignores the 30 second pause between reads.
    func refresh(force: Bool, now: Date = Date()) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refresh(force: force, now: now) }
            return
        }
        refreshAudio()
        guard VehicleMode.isEnabled, VehicleMode.detectsMotion, VehicleModeMotionAccess.isUsable else { return }
        if !force, let lastQuery, now.timeIntervalSince(lastQuery) < VehicleModeRules.minimumQueryInterval { return }
        lastQuery = now
        let from = now.addingTimeInterval(-VehicleModeRules.historyWindow)
        activityManager.queryActivityStarting(from: from, to: now, to: .main) { [weak self] activities, error in
            guard let self else { return }
            if let error {
                trace("in VehicleModeManager, reading the motion history failed: %{public}@", log: self.log, category: ConstantsLog.categoryVehicleMode, type: .error, error.localizedDescription)
                return
            }
            self.ingest((activities ?? []).map { VehicleMotionSample(activity: $0) }, now: Date())
        }
    }

    private func ingest(_ samples: [VehicleMotionSample], now: Date) {
        guard VehicleMode.isEnabled, VehicleMode.detectsMotion else { return }
        let decision = VehicleModeRules.nextMotionState(samples: samples, wasActive: VehicleMode.snapshot().motionActive, now: now)
        apply(motion: decision, audio: nil, now: now)
        // A stop ends the mode only after the hold: look again then, because no new sample may come.
        if decision == true, let delay = VehicleModeRules.stationaryRecheckDelay(samples: samples, now: now) {
            recheck?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.refresh(force: true) }
            recheck = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    // MARK: Audio

    /// The outputs of the audio route the phone plays to now.
    static func currentOutputPorts() -> [VehicleAudioPort] {
        AVAudioSession.sharedInstance().currentRoute.outputs.map { port in
            VehicleAudioPort(
                isCarAudio: port.portType == .carAudio,
                isBluetooth: port.portType == .bluetoothA2DP || port.portType == .bluetoothHFP || port.portType == .bluetoothLE,
                name: port.portName
            )
        }
    }

    /// The name of the Bluetooth audio device the phone plays to now, to offer as the car's name.
    static func currentBluetoothOutputName() -> String? {
        currentOutputPorts().first(where: { $0.isBluetooth })?.name
    }

    private func refreshAudio() {
        guard VehicleMode.isEnabled, VehicleMode.detectsCarAudio else { return }
        let isCar = VehicleModeRules.isCarRoute(ports: Self.currentOutputPorts(), learnedName: VehicleMode.carAudioName)
        apply(motion: nil, audio: isCar, now: Date())
    }

    // MARK: State

    private func apply(motion: Bool?, audio: Bool?, now: Date) {
        let old = VehicleMode.snapshot()
        let new = VehicleModeRules.updated(old, motion: motion, audio: audio, now: now)
        guard new != old else { return }
        let changed = new.isActive != old.isActive
        VehicleMode.save(new)
        if VehicleMode.speaksOnCarConnection,
           VehicleModeRules.shouldAnnounceOnCar(wasConnected: old.audioActive, isConnected: new.audioActive, lastAnnouncedAt: lastCarAnnouncement, now: now) {
            lastCarAnnouncement = now
            // one turn later: at launch this runs before the app is listening
            DispatchQueue.main.async { NotificationCenter.default.post(name: .vehicleModeCarConnected, object: nil) }
        }
        guard changed else { return }
        if new.isActive {
            trace("in VehicleModeManager, vehicle mode started (motion %{public}@, car audio %{public}@)", log: log, category: ConstantsLog.categoryVehicleMode, type: .info, new.motionActive.description, new.audioActive.description)
            if VehicleMode.notifiesOnStart {
                postNotice(VehicleModeText.text("notice.started", "Driving detected. Vehicle mode is on."), now: now)
            }
        } else {
            trace("in VehicleModeManager, vehicle mode ended", log: log, category: ConstantsLog.categoryVehicleMode, type: .info)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.noticeIdentifier])
        }
        NotificationCenter.default.post(name: .vehicleModeDidChange, object: nil)
    }

    private func postNotice(_ body: String, now: Date) {
        let content = UNMutableNotificationContent()
        content.title = VehicleModeText.text("notice.title", "Vehicle mode")
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.noticeIdentifier, content: content, trigger: nil), withCompletionHandler: nil)
        // remember when it was posted: the repeat is counted from here
        var snapshot = VehicleMode.snapshot()
        snapshot.lastNoticeAt = now
        VehicleMode.save(snapshot)
    }
}

// MARK: - Settings

/// Settings > Alerts and notifications > Vehicle mode.
struct VehicleModeSettingsProvider: SettingsNativeSectionProvider {
    enum Group { case main, behaviour, detection, motion, carAudio, explanation }
    let group: Group

    static var screen: SettingsScreen {
        SettingsScreen(
            title: VehicleModeText.text("title", "Vehicle mode"),
            providers: { [VehicleModeSettingsProvider(group: .main), VehicleModeSettingsProvider(group: .behaviour),
                          VehicleModeSettingsProvider(group: .detection), VehicleModeSettingsProvider(group: .explanation)] }
        )
    }

    /// One way of noticing the drive, with its switch and what it needs.
    private static func detectionScreen(_ group: Group, title: String) -> SettingsScreen {
        SettingsScreen(title: title, providers: { [VehicleModeSettingsProvider(group: group)] })
    }

    /// Shown on the Alerts and notifications row.
    static func summary() -> String? {
        guard VehicleMode.isEnabled else { return Texts_Common.off }
        return VehicleMode.isActive ? VehicleModeText.text("driving", "Driving") : Texts_Common.on
    }

    private static func toggleRow(id: String, title: String, key: String, defaultValue: Bool, reloads: Bool = false,
                                  isVisible: Bool = true) -> SettingsRow {
        SettingsRow(
            id: id, title: title,
            control: .toggle(isOn: { UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue },
                             setIsOn: { UserDefaults.standard.set($0, forKey: key) }),
            isVisible: isVisible,
            reloadScope: reloads ? SettingsReloadScope.all : nil
        )
    }

    private static func customRow<Content: View>(id: String, title: String, @ViewBuilder content: @escaping () -> Content) -> SettingsRow {
        SettingsRow(id: id, title: title, accessory: .none, control: .custom(content: { AnyView(content()) }))
    }

    private static var carAudioTitle: String {
        VehicleMode.carAudioName.isEmpty ? VehicleModeText.text("screen.carAudio", "Car audio") : VehicleMode.carAudioName
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        switch group {
        case .main:
            return [Self.customRow(id: "vehicleMode.enabled", title: VehicleModeText.text("enable", "Vehicle mode")) { VehicleModeStateRow() }]
        case .behaviour:
            return [
                Self.customRow(id: "vehicleMode.raiseLow", title: VehicleModeText.text("raiseLow", "Raise low alarm limits")) {
                    VehicleModeToggleRow(title: VehicleModeText.text("screen.raiseLow", "Lows sound earlier"), detail: VehicleModeFormat.raisedLimits(),
                                         key: VehicleModeKey.raiseLow, defaultValue: false)
                },
                Self.customRow(id: "vehicleMode.speak", title: VehicleModeText.text("speak", "Speak readings")) {
                    VehicleModeToggleRow(title: VehicleModeText.text("speak", "Speak readings"),
                                         detail: VehicleModeText.text("screen.speakDetail", "every reading, in the voice of the Speak readings settings"),
                                         key: VehicleModeKey.speak, defaultValue: false)
                },
                Self.customRow(id: "vehicleMode.notify", title: VehicleModeText.text("notify", "Notify when it starts")) {
                    VehicleModeToggleRow(title: VehicleModeText.text("notify", "Notify when it starts"), key: VehicleModeKey.notify, defaultValue: true)
                },
                Self.customRow(id: "vehicleMode.repeatNotice", title: VehicleModeText.text("repeatNotice", "Remind every 90 minutes")) {
                    VehicleModeToggleRow(title: VehicleModeText.text("repeatNotice", "Remind every 90 minutes"), key: VehicleModeKey.repeatNotice,
                                         defaultValue: true, needsStartNotice: true)
                }
            ]
        case .detection:
            let motionTitle = VehicleModeText.text("screen.motion", "Movement of the phone")
            let motionWorks = !VehicleMode.detectsMotion || VehicleModeMotionAccess.isUsable
            return [
                SettingsRow(id: "vehicleMode.motion", title: motionTitle,
                            detail: motionWorks ? (VehicleMode.detectsMotion ? Texts_Common.on : Texts_Common.off) : VehicleModeText.text("screen.noAccess", "no access"),
                            icon: SettingsIcon(symbolName: "figure.walk.motion", color: ConstantsAppColors.accent),
                            detailColor: motionWorks ? nil : ConstantsAppColors.caution, accessory: .disclosure,
                            action: .settingsScreen { Self.detectionScreen(.motion, title: motionTitle) }),
                SettingsRow(id: "vehicleMode.carAudio", title: Self.carAudioTitle,
                            detail: VehicleMode.detectsCarAudio ? Texts_Common.on : Texts_Common.off,
                            icon: SettingsIcon(symbolName: "car.fill", color: ConstantsAppColors.accent), accessory: .disclosure,
                            action: .settingsScreen { Self.detectionScreen(.carAudio, title: VehicleModeText.text("screen.carAudio", "Car audio")) }),
                SettingsRow(id: "vehicleMode.carPlay", title: VehicleModeText.text("screen.carPlay", "CarPlay or a cable"),
                            detail: VehicleMode.detectsCarAudio ? VehicleModeText.text("screen.byItself", "by itself") : Texts_Common.off,
                            icon: SettingsIcon(symbolName: "cable.connector", color: ConstantsAppColors.accent), accessory: .none)
            ]
        case .explanation:
            return [Self.customRow(id: "vehicleMode.explanation", title: VehicleModeText.text("screen.explain", "How it works")) {
                DisclosureGroup(VehicleModeText.text("screen.explain", "How it works")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(VehicleModeText.text("enableFooter", "When this is on, the phone looks for the signs of driving you chose. The motion type is read on the phone only, nothing is sent anywhere."))
                        Text(VehicleModeText.text("behaviourFooter", "Raise low alarm limits: while driving the Very low, Low and Predicted low alarms go off 18 mg/dL (1 mmol/L) earlier, as in xDrip+. The High alarms and the chart do not change. Speak readings: every new reading is spoken while driving, even when Speak readings is off and outside its daily schedule; the language, trend, delta and interval come from the Speak readings settings."))
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }]
        case .motion:
            return [
                Self.toggleRow(id: "vehicleMode.detectMotion", title: VehicleModeText.text("detectMotion", "Detect driving by motion"),
                               key: VehicleModeKey.detectMotion, defaultValue: true, reloads: true),
                SettingsRow(id: "vehicleMode.motionAccess", title: VehicleModeText.text("motionAccess", "Motion & Fitness access"),
                            detail: VehicleModeMotionAccess.statusText, accessory: .none,
                            isVisible: VehicleMode.detectsMotion, reloadScope: .all,
                            action: .run { VehicleModeMotionAccess.openSettings() })
            ]
        case .carAudio:
            return [
                Self.toggleRow(id: "vehicleMode.detectCarAudio", title: VehicleModeText.text("detectCarAudio", "Detect car audio"),
                               key: VehicleModeKey.detectCarAudio, defaultValue: false, reloads: true),
                Self.toggleRow(id: "vehicleMode.speakOnConnect", title: VehicleModeText.text("speakOnConnect", "Speak the value on connecting"),
                               key: VehicleModeKey.speakOnConnect, defaultValue: false, isVisible: VehicleMode.detectsCarAudio),
                SettingsRow(id: "vehicleMode.carDevice", title: VehicleModeText.text("carDevice", "Car Bluetooth device"),
                            detail: VehicleMode.carAudioName.isEmpty ? VehicleModeText.text("notSet", "Not set") : VehicleMode.carAudioName,
                            accessory: .disclosure, isVisible: VehicleMode.detectsCarAudio, reloadScope: .all,
                            action: .textEntry {
                                SettingsTextEntryContent(
                                    title: VehicleModeText.text("carDevice", "Car Bluetooth device"),
                                    message: VehicleModeText.text("carDeviceMessage", "Name of the Bluetooth audio device of your car. Connect the phone to the car first and its name is filled in. Leave empty to forget it."),
                                    keyboardType: .default,
                                    text: VehicleModeManager.currentBluetoothOutputName() ?? VehicleMode.carAudioName,
                                    placeholder: nil, fieldTitle: nil, unitText: nil,
                                    actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
                                    action: { entered in
                                        UserDefaults.standard.set(entered.trimmingCharacters(in: .whitespacesAndNewlines), forKey: VehicleModeKey.carAudioName)
                                        VehicleModeManager.shared.refresh(force: true)
                                    },
                                    cancel: nil, validator: nil)
                            })
            ]
        }
    }

    func sectionTitle() -> String? {
        switch group {
        case .behaviour: return VehicleModeText.text("screen.behaviour", "What changes while driving")
        case .detection: return VehicleModeText.text("screen.detection", "How the phone notices")
        case .main, .motion, .carAudio, .explanation: return nil
        }
    }

    func sectionFooter() -> String? {
        switch group {
        case .main, .behaviour, .explanation:
            return nil
        case .detection:
            return VehicleModeText.text("screen.detectionFooter", "Walking, or a stop of five minutes or more, ends the mode.")
        case .motion:
            return VehicleModeText.text("motionFooter", "iOS recognises the motion type (walking, running, cycling, driving) on the phone and needs access to Motion & Fitness. Walking, or a stop of five minutes or more, ends vehicle mode.")
        case .carAudio:
            return VehicleModeText.text("carAudioFooter", "CarPlay and a wired car connection are recognised by themselves. A car that connects by Bluetooth is recognised by the name above. Vehicle mode is on while the phone plays to the car.")
        }
    }

    private func row(at index: Int) -> SettingsRow? {
        let rows = settingsRows(sectionID: 0)
        return rows.indices.contains(index) ? rows[index] : nil
    }

    func settingsRowText(index: Int) -> String { row(at: index)?.title ?? "" }
    func accessoryType(index: Int) -> SettingsAccessory { .none }
    func detailedText(index: Int) -> String? { row(at: index)?.detail }
    func numberOfRows() -> Int { settingsRows(sectionID: 0).count }
    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }
    func isEnabled(index: Int) -> Bool { row(at: index)?.isEnabled ?? false }
    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}
    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}
}

// MARK: - Settings rows

enum VehicleModeFormat {
    /// "by 1.0 mmol/L: 3.0 becomes 4.0, 3.9 becomes 4.9", with the limits of this time of day.
    static func raisedLimits(limits: [Double]? = nil, isMgDl: Bool = UserDefaults.standard.bloodGlucoseUnitIsMgDl) -> String {
        func text(_ mgDl: Double) -> String { mgDl.mgDlToMmolAndToString(mgDl: isMgDl) }
        let offset = VehicleModeRules.lowThresholdOffsetMgDl
        let head = String(format: VehicleModeText.text("screen.raisedByFormat", "by %1$@ %2$@"), text(offset), isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
        let current = limits ?? [AlertKind.verylow, .low].compactMap { AlarmLimitLookup.currentMgDl($0) }
        guard !current.isEmpty else { return head }
        let steps = current.map { String(format: VehicleModeText.text("screen.becomesFormat", "%1$@ becomes %2$@"), text($0), text($0 + offset)) }
        return head + ": " + steps.joined(separator: ", ")
    }

    /// Since when, and what said so. Nil while not driving.
    static func since(_ snapshot: VehicleModeSnapshot, time: (Date) -> String) -> String? {
        guard snapshot.isActive, let start = snapshot.activeSince else { return nil }
        let source = snapshot.motionActive ? VehicleModeText.text("screen.byMotion", "by the movement of the phone") : VehicleModeText.text("screen.byAudio", "by the car audio")
        return String(format: VehicleModeText.text("screen.sinceFormat", "since %1$@, %2$@"), time(start), source)
    }
}

/// The state now, with the master switch.
private struct VehicleModeStateRow: View {
    @AppStorage(VehicleModeKey.enabled) private var isEnabled = false
    @State private var snapshot = VehicleMode.snapshot()

    private var isDriving: Bool { isEnabled && snapshot.isActive }

    private var title: String {
        if !isEnabled { return Texts_Common.disabled }
        return isDriving ? VehicleModeText.text("screen.drivingNow", "Driving now") : VehicleModeText.text("screen.notDrivingNow", "Not driving now")
    }

    private var detail: String {
        if !isEnabled { return VehicleModeText.text("screen.offDetail", "nothing changes while you drive") }
        if let since = VehicleModeFormat.since(snapshot, time: { $0.formatted(date: .omitted, time: .shortened) }) { return since }
        let canNotice = VehicleMode.detectsCarAudio || (VehicleMode.detectsMotion && VehicleModeMotionAccess.isUsable)
        return canNotice ? VehicleModeText.text("screen.waiting", "starts by itself when you drive") : VehicleModeText.text("screen.cannotNotice", "the phone cannot notice: see below")
    }

    var body: some View {
        Toggle(isOn: $isEnabled) {
            HStack(spacing: 14) {
                Image(systemName: "car.fill")
                    .font(.title2)
                    .foregroundStyle(isDriving ? ConstantsAppColors.normal : ConstantsAppColors.secondaryText)
                    .frame(width: 52, height: 52)
                    .background((isDriving ? ConstantsAppColors.normal : ConstantsAppColors.secondaryText).opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(isDriving ? ConstantsAppColors.normal : ConstantsAppColors.primaryText)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .onAppear { snapshot = VehicleMode.snapshot() }
        .onReceive(NotificationCenter.default.publisher(for: .vehicleModeDidChange)) { _ in snapshot = VehicleMode.snapshot() }
    }
}

/// A switch with a line that says what it does. Dimmed while vehicle mode is off.
private struct VehicleModeToggleRow: View {
    let title: String
    var detail: String?
    /// The reminder repeats the start notice, so it needs that one.
    var needsStartNotice = false
    @AppStorage private var isOn: Bool
    @AppStorage(VehicleModeKey.enabled) private var isEnabled = false
    @AppStorage(VehicleModeKey.notify) private var notifiesOnStart = true

    init(title: String, detail: String? = nil, key: String, defaultValue: Bool, needsStartNotice: Bool = false) {
        self.title = title
        self.detail = detail
        self.needsStartNotice = needsStartNotice
        _isOn = AppStorage(wrappedValue: defaultValue, key)
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!isEnabled || (needsStartNotice && !notifiesOnStart))
    }
}
