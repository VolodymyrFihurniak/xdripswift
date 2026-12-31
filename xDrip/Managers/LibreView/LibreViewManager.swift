//
//  LibreViewManager.swift
//  xdrip
//
//  The app side of the LibreView upload (LibreViewUpload.swift): where the sign-in and the progress are kept, the
//  network, and which sensor and readings are sent. docs/libreview-upload.md
//

import Foundation
import os
import Security
import UIKit

enum LibreViewTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("libreView." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

/// UserDefaults keys, all left out of backups
enum LibreViewDefaultsKeys {
    static let state = "libreViewState"
    static let country = "libreViewCountry"
}

// MARK: - Storage

/// The sign-in and what LibreView handed out for it, in one Keychain item: after first unlock and this device
/// only, so a Bluetooth wake with the phone locked can still upload.
final class LibreViewKeychainSecretStore: LibreViewSecretStoring {
    private let service: String
    private let account = "signin"

    init(service: String = ConstantsHomeView.applicationName + ".libreview") {
        self.service = service
    }

    func load() -> LibreViewSecrets? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(LibreViewSecrets.self, from: data)
    }

    func save(_ secrets: LibreViewSecrets) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(secrets),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery()
            attributes.forEach { item[$0.key] = $0.value }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func delete() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }
}

final class LibreViewDefaultsStateStore: LibreViewStateStoring {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> LibreViewState {
        guard let data = defaults.data(forKey: LibreViewDefaultsKeys.state),
              let state = try? JSONDecoder().decode(LibreViewState.self, from: data) else { return LibreViewState() }
        return state
    }

    func save(_ state: LibreViewState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: LibreViewDefaultsKeys.state)
    }
}

// MARK: - Network

/// Sends over an ephemeral session that follows no redirect.
final class LibreViewURLSessionTransport: LibreViewTransport {
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration, delegate: LibreViewRedirectRefuser(), delegateQueue: nil)
    }()

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// LibreView's addresses do not redirect, and a password or a token must not follow one.
private final class LibreViewRedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// MARK: - Manager

/// Offered every new reading. Does nothing until the person has signed in and switched the upload on, and only sends
/// readings of a Libre 2 or Libre 3 sensor that this phone is connected to itself.
@MainActor final class LibreViewManager {
    static let shared = LibreViewManager()

    private let secrets: LibreViewSecretStoring
    private let store: LibreViewStateStoring
    private let defaults: UserDefaults
    private let engine: LibreViewEngine
    private var bgReadingsAccessor: BgReadingsAccessor?
    private var currentTask: Task<Void, Never>?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryLibreView)

    init(secrets: LibreViewSecretStoring = LibreViewKeychainSecretStore(),
         store: LibreViewStateStoring = LibreViewDefaultsStateStore(),
         transport: LibreViewTransport = LibreViewURLSessionTransport(),
         defaults: UserDefaults = .standard) {
        self.secrets = secrets
        self.store = store
        self.defaults = defaults
        engine = LibreViewEngine(transport: transport, secrets: secrets, state: store)
    }

    func configure(bgReadingsAccessor: BgReadingsAccessor) {
        self.bgReadingsAccessor = bgReadingsAccessor
    }

    // MARK: Settings

    var state: LibreViewState { store.load() }

    var email: String? { secrets.load()?.email }

    /// nil follows the unit: GB for mmol/L, FR for mg/dL
    var country: LibreViewCountry? {
        get { defaults.string(forKey: LibreViewDefaultsKeys.country).flatMap(LibreViewCountry.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: LibreViewDefaultsKeys.country) }
    }

    func signIn(email: String, password: String) throws {
        var signIn = LibreViewSecrets(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
        // the same account keeps the device ids LibreView already knows this phone by
        if let previous = secrets.load(), previous.email.lowercased() == signIn.email.lowercased() {
            signIn.sessions = previous.sessions.mapValues {
                var session = $0
                session.token = nil
                return session
            }
        }
        try secrets.save(signIn)
        var state = store.load()
        state.retry()
        store.save(state)
    }

    func signOut() {
        currentTask?.cancel()
        secrets.delete()
        store.save(LibreViewState())
    }

    func setEnabled(_ enabled: Bool, now: Date = Date()) {
        var state = store.load()
        if enabled {
            state.enable(at: now)
        } else {
            state.disable()
            currentTask?.cancel()
        }
        store.save(state)
    }

    func retry() {
        var state = store.load()
        state.retry()
        store.save(state)
    }

    // MARK: Readings

    /// Called by the coordinator after a new reading is stored. `sensorAge` is the running sensor's age when the
    /// transmitter gave one with the reading.
    func processNewReading(transmitter: CGMTransmitter?, activeSensor: Sensor?, sensorAge: TimeInterval?, now: Date = Date()) {
        let state = store.load()
        guard state.enabledSince != nil, currentTask == nil, UserDefaults.standard.isMaster,
              let activeSensor, let accessor = bgReadingsAccessor,
              let sensor = sensor(for: transmitter, activeSensor: activeSensor, sensorAge: sensorAge, now: now) else { return }
        // power saving: every five minutes, at once while glucose is outside the target range
        if ExperimentalPowerSaving.isActive(), let last = state.lastSuccess,
           now.timeIntervalSince(last) < ExperimentalPowerSaving.interval,
           !ExperimentalPowerSaving.isUrgent(mgDl: accessor.last(forSensor: activeSensor, includingSuppressed: true)?.finalValue) {
            return
        }

        let phone = phone()
        let background = LibreViewBackgroundTask()
        background.begin { [weak self] in self?.currentTask?.cancel() }
        currentTask = Task { @MainActor [weak self] in
            guard let self else { return background.end() }
            let outcome = await self.engine.sync(sensor: sensor, phone: phone) { since in
                self.readings(of: activeSensor, since: since)
            }
            self.currentTask = nil
            background.end()
            self.note(outcome, family: sensor.family)
        }
    }

    private func sensor(for transmitter: CGMTransmitter?, activeSensor: Sensor, sensorAge: TimeInterval?,
                        now: Date) -> LibreViewSensor? {
        if let libre2 = transmitter as? CGMLibre2Transmitter {
            guard let serial = libre2.activeSensorSerial, !serial.isEmpty else { return nil }
            let activation = sensorAge.flatMap { $0 > 0 ? now.addingTimeInterval(-$0) : nil } ?? activeSensor.startDate
            return LibreViewSensor(family: .libre2, serial: serial, activation: activation)
        }
        if let libre3 = transmitter as? CGMLibre3Transmitter {
            guard !libre3.sensorSerial.isEmpty else { return nil }
            return LibreViewSensor(family: .libre3, serial: libre3.sensorSerial,
                                   activation: libre3.sensorStartDate ?? activeSensor.startDate)
        }
        return nil
    }

    /// The stored readings of the running sensor only, so nothing of another sensor can reach LibreView
    private func readings(of sensor: Sensor, since: Date) -> [LibreViewReading] {
        guard let accessor = bgReadingsAccessor else { return [] }
        let rows = accessor.getLatestBgReadings(limit: nil, fromDate: since, forSensor: sensor, ignoreRawData: true,
                                                ignoreCalculatedValue: false, includingSuppressed: true,
                                                includingStartDate: true)
        guard let newest = rows.first else { return [] }
        // only the current value carries an arrow; the slope is per millisecond
        let trend = accessor.historicalUploadTrend(for: newest)
        return rows.map {
            LibreViewReading(date: $0.timeStamp, mgDl: $0.historicalValue,
                             trend: $0 === newest && !trend.hidden ? trend.slope * 60000 : nil)
        }
    }

    private func phone() -> LibreViewPhone {
        let usesMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        let clock = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return LibreViewPhone(usesMgDl: usesMgDl,
                              lowMgDl: Int(UserDefaults.standard.lowMarkValue.rounded()),
                              highMgDl: Int(UserDefaults.standard.highMarkValue.rounded()),
                              uses24HourClock: !clock.contains("a"),
                              language: language,
                              culture: language + "-" + (Locale.current.region?.identifier ?? "GB"),
                              model: Self.hardwareModel,
                              timeZone: .current,
                              country: country ?? .automatic(usesMgDl: usesMgDl))
    }

    /// "iPhone16,1"
    private static let hardwareModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }()

    /// Never the sign-in, a token or what was sent
    private func note(_ outcome: LibreViewOutcome, family: LibreViewFamily) {
        let text: String
        var type = OSLogType.info
        switch outcome {
        case .off, .notSignedIn, .waiting, .busy, .nothingNew:
            return
        case .needsSignIn:
            text = "needs sign-in"
        case .uploaded(let current, let history):
            text = "uploaded, current value = \(current), history = \(history)"
        case .failed(let error):
            text = "failed, " + error.logDescription
            type = .error
        }
        trace("in LibreViewManager, %{public}@ %{public}@", log: log, category: ConstantsLog.categoryLibreView, type: type,
              family.rawValue, text)
    }
}

extension LibreViewError {
    /// for the app's log: codes only
    var logDescription: String {
        switch self {
        case .network(let description): return "network: " + description
        case .http(let code): return "HTTP \(code)"
        case .invalidResponse: return "answer not understood"
        case .server(let status, _): return "status \(status)"
        case .signInRefused(let status, _): return "sign-in refused, status \(status)"
        case .locked(let seconds): return "locked for \(seconds) s"
        case .staleToken: return "token not accepted"
        case .wrongDevice: return "device not accepted"
        }
    }

    /// for the settings screen
    var message: String {
        switch self {
        case .network(let description):
            return String(format: LibreViewTexts.text("errorNetwork", "No connection to LibreView: %@"), description)
        case .http(let code):
            return String(format: LibreViewTexts.text("errorHTTP", "LibreView answered with error %d."), code)
        case .invalidResponse:
            return LibreViewTexts.text("errorResponse", "LibreView sent an answer the app does not understand.")
        case .server(let status, let reason):
            return String(format: LibreViewTexts.text("errorServer", "LibreView refused the upload (%d %@)."), status, reason)
        case .signInRefused(let status, let reason):
            return String(format: LibreViewTexts.text("errorSignIn", "LibreView did not accept the sign-in (%d %@). Check the e-mail and password, then try again."), status, reason)
        case .locked:
            return LibreViewTexts.text("errorLocked", "LibreView has locked the account for a while. The app waits before trying again.")
        case .staleToken, .wrongDevice:
            return LibreViewTexts.text("errorDevice", "LibreView did not accept this phone.")
        }
    }
}

/// Keeps the app running for the seconds an upload needs when a Bluetooth wake has started it
@MainActor private final class LibreViewBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(onExpiration: @escaping () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "LibreView upload") { [weak self] in
            onExpiration()
            self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        let finished = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(finished)
    }
}
