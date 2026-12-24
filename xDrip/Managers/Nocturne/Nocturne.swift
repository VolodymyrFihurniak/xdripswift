//
//  Nocturne.swift
//  xdrip
//
//  Upload of glucose readings, calibrations, BG checks, insulin, carbs, notes, device events and the phone's
//  battery to a Nocturne instance (the .NET Nightscout, https://github.com/nightscout/nocturne), docs/nocturne.md.
//  Port of the Nocturne uploader of xDrip+ (`nocturne/` package: NocturneUploader, NocturneOAuthService,
//  NocturneConnectHelper; GPL-3.0, NightscoutFoundation/xDrip). JugglucoNG has no counterpart.
//
//  xDrip+ talks to Nocturne through the generated `nocturne-java` SDK; this port builds the same requests by hand
//  from the server's v4 API (`/api/v4/...` controllers and request models, `/api/oauth/...`), read at commit
//  bd8f5d9 of nightscout/nocturne:
//  - sign-in: dynamic client registration (RFC 7591) and the device authorization grant (RFC 8628), form-encoded
//    token calls, refresh token rotation, revocation on sign-out;
//  - every record carries `dataSource` + `syncIdentifier`, which Nocturne upserts on, so sending a record twice
//    updates it and never duplicates it;
//  - bulk endpoints (`.../bulk`, at most 1000 records, one invalid record refuses the whole request).
//
//  iOS differences from xDrip+:
//  - There is no background timer: a sync runs when the app stores a reading (foreground or a Bluetooth background
//    wake), at most once a minute, and is cut short when iOS ends the background time.
//  - Treatments are compared with a local ledger (what was sent, with a fingerprint), so an edit is sent again and
//    a deleted treatment is deleted at Nocturne by its sync identifier (also basal injections, which xDrip+ could
//    not delete when it was written). xDrip+ queues add and delete events instead.
//  - Heart rate, step count and motion tracking are not sent: xDrip+ reads them from Android sensors.
//
//  Written without a Swift compiler and never tried against a Nocturne server.
//

import CoreData
import CryptoKit
import Foundation
import os
import Security
import UIKit

// MARK: - Texts

/// Localised texts for Nocturne (SettingsViews table, `nocturne.` keys).
enum NocturneTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("nocturne." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Constants

enum NocturneDefaults {
    /// Names this app in every record: Nocturne upserts on (dataSource, syncIdentifier).
    static let dataSource = "xdrip4ios"
    static let appName = "xDrip4iOS"
    /// Sent when the client registers; Nocturne shows it next to the client name in its list of connected apps.
    static let clientName = "xDrip4iOS"
    static let softwareId = "org.xdrip4ios.xdripswift"
    static let redirectURI = "org.xdrip4ios.xdripswift://oauth/callback"
    /// Glucose, treatments (BG checks included) and device events (sensor start, site change, phone status).
    static let scope = "glucose.readwrite treatments.readwrite devices.readwrite"
    static let deviceCodeGrant = "urn:ietf:params:oauth:grant-type:device_code"
    /// Nocturne takes at most 1000 records per bulk request.
    static let batchLimit = 1000
    /// Automatic syncs are at least this far apart (xDrip+ uploads on every upload tick).
    static let minimumSyncInterval: TimeInterval = 60
    /// Readings of the last minutes are looked at again, so a late reading with an older time is not missed.
    static let readingOverlap: TimeInterval = 20 * 60
    /// Once an hour the look-back is this long, for a sensor that catches up after a gap.
    static let deepOverlap: TimeInterval = 3 * 3600
    static let deepSweepInterval: TimeInterval = 3600
    static let chunkLength: TimeInterval = 24 * 3600
    static let maxLookback: TimeInterval = 60 * 86_400
    static let defaultBackfillDays = 14
    static let backfillChoices = [1, 3, 7, 14, 30]
    /// Treatments of this many days are compared with the ledger on every run (edits and deletions are noticed).
    static let treatmentWindowDays = 14
    /// Extra requests a run may spend on finding the records Nocturne refuses.
    static let rejectionSearchBudget = 40
    static let phoneStatusInterval: TimeInterval = 5 * 60
    /// A token that ends within this time is renewed first (xDrip+ `getValidAccessToken`).
    static let accessTokenMargin: TimeInterval = 60
    /// Column limits of the server (`ColumnLengths`, `RecordColumnLengths`).
    static let provenanceLimit = 256
    static let insulinTypeLimit = 128
    static let eventTypeLimit = 256
    static let notesLimit = 4096
    static let noteTextLimit = 10_000
    /// A reading outside this range is refused by the server (validated 0 to 10,000).
    static let maximumMgdl = 10_000.0
    /// Poll interval and lifetime used when the server gives none (xDrip+ `startDeviceFlow`).
    static let fallbackPollInterval = 5
    static let fallbackExpiresIn = 300
    static let slowDownStep = 5
}

/// What a run sent, for the settings screen and the tests.
struct NocturneRunResult: Equatable {
    enum Outcome: Equatable {
        case uploaded
        case nothingNew
        case notSignedIn
        case failed(String)
    }

    var outcome: Outcome
    var readings = 0
    var calibrations = 0
    var treatments = 0
    var deleted = 0
    var statusSent = 0
    /// Records Nocturne refused one by one (they are skipped, the run goes on).
    var rejected = 0
}

// MARK: - Failures

enum NocturneFailure: Error, Equatable {
    case notSignedIn
    /// The refresh token is no longer accepted: the person must sign in again.
    case signedOut
    case cancelled
    case unauthorized
    case invalidClient
    case authorizationExpired
    case authorizationDenied
    case authorizationTimedOut
    case http(Int, String)
    case network(String)
    case invalid(String)

    var message: String {
        switch self {
        case .notSignedIn:
            return NocturneTexts.text("failureNotSignedIn", "Not signed in to Nocturne.")
        case .signedOut:
            return NocturneTexts.text("failureSignedOut", "Nocturne no longer accepts this sign-in. Sign in again.")
        case .cancelled:
            return NocturneTexts.text("failureCancelled", "Cancelled.")
        case .unauthorized:
            return NocturneTexts.text("failureUnauthorized", "Nocturne refused the sign-in.")
        case .invalidClient:
            return NocturneTexts.text("failureInvalidClient", "Nocturne does not know this app any more.")
        case .authorizationExpired:
            return NocturneTexts.text("failureAuthorizationExpired", "The code expired before it was approved. Try again.")
        case .authorizationDenied:
            return NocturneTexts.text("failureAuthorizationDenied", "The sign-in was denied.")
        case .authorizationTimedOut:
            return NocturneTexts.text("failureAuthorizationTimedOut", "The sign-in was not approved in time. Try again.")
        case .http(let code, let text):
            return String(format: NocturneTexts.text("failureHttp", "Nocturne answered %d: %@"), code, text)
        case .network(let text):
            return String(format: NocturneTexts.text("failureNetwork", "No connection to Nocturne: %@"), text)
        case .invalid(let text):
            return text
        }
    }

    /// A failure that makes every other call of the run pointless.
    var endsRun: Bool {
        switch self {
        case .notSignedIn, .signedOut, .cancelled, .unauthorized: return true
        default: return false
        }
    }
}

// MARK: - Instance address

/// The address of the Nocturne instance, normalised the way xDrip+ `NocturneOAuthService.getBaseUrl` does it.
enum NocturneInstance {
    /// The host of what follows `http://`, IPv6 brackets kept (xDrip+ `extractHost`).
    static func extractHost(_ rest: String) -> String {
        if rest.hasPrefix("[") {
            if let close = rest.firstIndex(of: "]"), close != rest.startIndex {
                return String(rest[rest.startIndex...close])
            }
            return rest
        }
        let parts = rest.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == ":" || $0 == "/" }
        return parts.first.map(String.init) ?? ""
    }

    /// Private, loopback and link-local hosts, for which plain `http` stays allowed (xDrip+ `isLocalHost`).
    static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased()
        if host.hasPrefix("[") {
            return host.hasPrefix("[::1") || host.hasPrefix("[fc") || host.hasPrefix("[fd") || host.hasPrefix("[fe80")
        }
        if host.hasPrefix("172.") {
            let octets = host.split(separator: ".", omittingEmptySubsequences: false)
            if octets.count > 1, let second = Int(octets[1]), second >= 16, second <= 31 { return true }
        }
        return host == "localhost" || host == "127.0.0.1" || host.hasPrefix("192.168.") || host.hasPrefix("10.")
            || host.hasSuffix(".local")
    }

    /// `https://host[:port][/prefix]` without a trailing slash, or nil when the text is no usable address.
    /// A missing scheme means https; `http` is upgraded to `https` unless the host is a local one, because
    /// Cloudflare-fronted servers refuse form posts whose Origin scheme differs (xDrip+).
    static func baseURL(from typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        let lowered = text.lowercased()
        if lowered.hasPrefix("http://") {
            let rest = String(text.dropFirst(7))
            if !isLocalHost(extractHost(rest)) { text = "https://" + rest }
        } else if !lowered.hasPrefix("https://") {
            return nil
        }
        while text.hasSuffix("/") { text.removeLast() }
        guard let components = URLComponents(string: text), let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil else { return nil }
        return text
    }
}

// MARK: - Time

/// The timestamp format of a record: UTC, RFC 3339, milliseconds, plus the offset of the phone in minutes.
final class NocturneTimeFormatter {
    let timeZone: TimeZone
    private let utcFormatter: DateFormatter

    init(timeZone: TimeZone) {
        self.timeZone = timeZone
        utcFormatter = DateFormatter()
        utcFormatter.locale = Locale(identifier: "en_US_POSIX")
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        utcFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    }

    /// `2023-11-14T22:13:20.500Z`
    func utc(_ date: Date) -> String {
        let totalMilliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded())
        let seconds = totalMilliseconds / 1000
        let rest = Int(totalMilliseconds % 1000)
        return utcFormatter.string(from: Date(timeIntervalSince1970: Double(seconds))) + String(format: ".%03dZ", rest)
    }

    func offsetMinutes(_ date: Date) -> Int {
        timeZone.secondsFromGMT(for: date) / 60
    }
}

// MARK: - Samples

struct NocturneReadingSample: Equatable {
    var id: String
    var date: Date
    var mgdl: Double
    /// mg/dL per millisecond, as `BgReading.calculatedValueSlope`.
    var slope: Double
    var slopeHidden: Bool
    var device: String?
    /// `BgReading.ageAdjustedRawValue`, 0 when the source has none.
    var rawValue: Double
}

struct NocturneCalibrationSample: Equatable {
    var id: String
    var date: Date
    var slope: Double
    var intercept: Double
    var device: String?
}

enum NocturneTreatmentKind: String, Codable, Equatable {
    case bolus
    case carbs
    case basalInjection
    case bgCheck
    case note
    case sensorStart
    case siteChange
    case pumpBatteryChange

    /// The records of a BG check have their own switch in settings, the others share one.
    var isBgCheck: Bool { self == .bgCheck }

    var endpoint: NocturneEndpoint {
        switch self {
        case .bolus: return .bolus
        case .carbs: return .carbIntake
        case .basalInjection: return .basalInjection
        case .bgCheck: return .bgCheck
        case .note: return .note
        case .sensorStart, .siteChange, .pumpBatteryChange: return .deviceEvent
        }
    }

    /// The Nocturne `DeviceEventType` of a device event.
    var deviceEventType: String? {
        switch self {
        case .sensorStart: return "SensorStart"
        case .siteChange: return "SiteChange"
        case .pumpBatteryChange: return "PumpBatteryChange"
        default: return nil
        }
    }
}

struct NocturneTreatmentSample: Equatable {
    var id: String
    var date: Date
    var kind: NocturneTreatmentKind
    var value: Double
    var notes: String?
    var nightscoutEventType: String?
}

struct NocturnePhoneStatus: Equatable {
    var batteryPercent: Int?
    var charging: Bool
}

/// Which treatment entries Nocturne gets, and as what (xDrip+ `routeTreatment`).
enum NocturneTreatmentRouter {
    /// Treatments that came from Nightscout are not sent back (xDrip -> Nocturne -> Nightscout -> xDrip would loop).
    static func isFromNightscout(enteredBy: String?) -> Bool {
        guard let enteredBy = enteredBy else { return false }
        return enteredBy.contains("via Nightscout") || enteredBy.contains("Nightscout Loader")
    }

    /// nil when the entry is not sent: exercise, temp basal and automatic basal have no Nocturne record of the same
    /// shape (an activity record has no sync identifier, so it could be neither updated nor deleted).
    static func kind(for type: TreatmentType, enteredBy: String?) -> NocturneTreatmentKind? {
        if isFromNightscout(enteredBy: enteredBy) { return nil }
        switch type {
        case .Insulin: return .bolus
        case .Carbs: return .carbs
        case .BasalInjection: return .basalInjection
        case .BgCheck: return .bgCheck
        case .Note: return .note
        case .SensorStart: return .sensorStart
        case .SiteChange: return .siteChange
        case .PumpBatteryChange: return .pumpBatteryChange
        default: return nil
        }
    }
}

enum NocturneOrigin {
    /// A stable sync identifier for a treatment: the same entry keeps it when it is edited or gets its Nightscout id.
    static func treatmentId(objectURI: String) -> String {
        let digest = SHA256.hash(data: Data(("treatment|" + objectURI).utf8))
        return "xd-" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Records

/// A Nocturne collection: where records are created in bulk and where one is deleted.
enum NocturneEndpoint: Equatable {
    case sensorGlucose
    case calibration
    case bgCheck
    case bolus
    case basalInjection
    case carbIntake
    case note
    case deviceEvent
    case uploaderSnapshot

    var collectionPath: String {
        switch self {
        case .sensorGlucose: return "/api/v4/glucose/sensor"
        case .calibration: return "/api/v4/glucose/calibrations"
        case .bgCheck: return "/api/v4/observations/bg-checks"
        case .bolus: return "/api/v4/insulin/boluses"
        case .basalInjection: return "/api/v4/insulin/basal-injections"
        case .carbIntake: return "/api/v4/nutrition/carbs"
        case .note: return "/api/v4/observations/notes"
        case .deviceEvent: return "/api/v4/observations/device-events"
        case .uploaderSnapshot: return "/api/v4/device-status/uploader"
        }
    }

    /// The uploader snapshot endpoint takes the array on the collection itself, the others on `/bulk`.
    var bulkPath: String {
        self == .uploaderSnapshot ? collectionPath : collectionPath + "/bulk"
    }

    /// Deletion by `dataSource` + `syncIdentifier`; BG checks have none (they are deleted by the server's id).
    var deleteBySyncIdentifierPath: String? {
        switch self {
        case .bolus, .basalInjection, .carbIntake, .note, .deviceEvent: return collectionPath + "/by-sync-id"
        default: return nil
        }
    }
}

enum NocturneDirection {
    /// xDrip's trend names ("DoubleUp", "NOT COMPUTABLE", "OUT OF RANGE") as Nocturne's `GlucoseDirection`; nil when
    /// the name has no counterpart so the field is left out (xDrip+ `directionFromSlopeName`).
    static func name(forSlopeName slopeName: String) -> String? {
        let normalised = slopeName.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "").lowercased()
        let known = ["None", "DoubleUp", "SingleUp", "FortyFiveUp", "Flat", "FortyFiveDown", "SingleDown", "DoubleDown",
                     "NotComputable", "RateOutOfRange"]
        if normalised == "outofrange" { return "RateOutOfRange" }
        return known.first { $0.lowercased() == normalised }
    }
}

struct NocturneRecordBuilder {
    let time: NocturneTimeFormatter

    init(timeZone: TimeZone) {
        time = NocturneTimeFormatter(timeZone: timeZone)
    }

    /// Rounds to a few decimals so a reading's noise digits stay out of the JSON.
    static func rounded(_ value: Double, places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (value * factor).rounded() / factor
    }

    private func clipped(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) : text
    }

    /// The fields every record has: when, which phone offset, which app and data source.
    private func header(_ date: Date, device: String?) -> [String: Any] {
        var record: [String: Any] = [
            "timestamp": time.utc(date),
            "utcOffset": time.offsetMinutes(date),
            "app": NocturneDefaults.appName,
            "dataSource": NocturneDefaults.dataSource
        ]
        if let device = device?.trimmingCharacters(in: .whitespacesAndNewlines), !device.isEmpty {
            record["device"] = clipped(device, NocturneDefaults.provenanceLimit)
        }
        return record
    }

    /// nil for a value Nocturne would refuse or that is no glucose (0 or less).
    func sensorGlucose(_ sample: NocturneReadingSample) -> [String: Any]? {
        guard sample.mgdl > 0, sample.mgdl <= NocturneDefaults.maximumMgdl, !sample.id.isEmpty else { return nil }
        var record = header(sample.date, device: sample.device ?? NocturneDefaults.appName)
        record["mgdl"] = Self.rounded(sample.mgdl, places: 2)
        record["syncIdentifier"] = clipped(sample.id, NocturneDefaults.provenanceLimit)
        if sample.slopeHidden {
            record["direction"] = "NotComputable"
        } else {
            if let direction = NocturneDirection.name(forSlopeName: BgReading.slopeName(slope: sample.slope, hidden: false)) {
                record["direction"] = direction
            }
            // slope is per millisecond: per minute for the rate, per five minutes for the delta
            record["trendRate"] = Self.rounded(sample.slope * 60_000, places: 2)
            record["delta"] = Self.rounded(sample.slope * 5 * 60_000, places: 2)
        }
        if sample.rawValue > 0 {
            let raw = (sample.rawValue * 1000).rounded()
            record["filtered"] = raw
            record["unfiltered"] = raw
        }
        return record
    }

    func calibration(_ sample: NocturneCalibrationSample) -> [String: Any]? {
        guard sample.slope != 0, sample.slope.isFinite, sample.intercept.isFinite else { return nil }
        var record = header(sample.date, device: sample.device ?? NocturneDefaults.appName)
        record["slope"] = sample.slope
        record["intercept"] = sample.intercept
        return record
    }

    /// The Nocturne insulin type of a bolus: only when the entry's notes name a known insulin (the notes are free text).
    private func insulinType(from notes: String?) -> String? {
        guard let notes = notes, InsulinProfile.matching(notes: notes) != nil else { return nil }
        let firstLine = notes.components(separatedBy: .newlines).first ?? notes
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : clipped(trimmed, NocturneDefaults.insulinTypeLimit)
    }

    /// nil when the entry has nothing Nocturne would take (no amount, no text).
    func treatment(_ sample: NocturneTreatmentSample) -> [String: Any]? {
        guard !sample.id.isEmpty else { return nil }
        var record = header(sample.date, device: NocturneDefaults.appName)
        record["syncIdentifier"] = clipped(sample.id, NocturneDefaults.provenanceLimit)
        let notes = sample.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch sample.kind {
        case .bolus:
            guard sample.value > 0, sample.value.isFinite else { return nil }
            record["insulin"] = Self.rounded(sample.value, places: 3)
            record["kind"] = "Manual"
            if let type = insulinType(from: sample.notes) { record["insulinType"] = type }
        case .carbs:
            guard sample.value > 0, sample.value.isFinite else { return nil }
            record["carbs"] = Self.rounded(sample.value, places: 3)
            if let macros = ExperimentalTreatment(date: sample.date, amount: sample.value, kind: .carbs, notes: sample.notes).macros {
                if macros.protein > 0 { record["proteinGrams"] = Self.rounded(macros.protein, places: 3) }
                if macros.fat > 0 { record["fatGrams"] = Self.rounded(macros.fat, places: 3) }
            }
        case .basalInjection:
            guard sample.value > 0, sample.value.isFinite else { return nil }
            record["units"] = Self.rounded(sample.value, places: 3)
            if !notes.isEmpty { record["notes"] = clipped(notes, NocturneDefaults.notesLimit) }
        case .bgCheck:
            guard sample.value > 0, sample.value <= NocturneDefaults.maximumMgdl else { return nil }
            record["glucose"] = Self.rounded(sample.value, places: 2)
            record["units"] = "MgDl"
            record["glucoseType"] = "Finger"
        case .note:
            guard !notes.isEmpty else { return nil }
            let eventType = (sample.nightscoutEventType?.isEmpty == false ? sample.nightscoutEventType : nil) ?? "Note"
            record["text"] = clipped(notes, NocturneDefaults.noteTextLimit)
            record["eventType"] = clipped(eventType, NocturneDefaults.eventTypeLimit)
            record["isAnnouncement"] = eventType == "Announcement"
        case .sensorStart, .siteChange, .pumpBatteryChange:
            guard let type = sample.kind.deviceEventType else { return nil }
            record["eventType"] = type
            if !notes.isEmpty { record["notes"] = clipped(notes, NocturneDefaults.noteTextLimit) }
        }
        return record
    }

    func phoneStatus(_ status: NocturnePhoneStatus, at date: Date) -> [String: Any] {
        var record = header(date, device: NocturneDefaults.appName)
        record["type"] = "phone"
        record["isCharging"] = status.charging
        if let percent = status.batteryPercent { record["battery"] = min(max(percent, 0), 100) }
        return record
    }

    /// The readings Nocturne can take, in order, and how many were left out.
    func readings(_ samples: [NocturneReadingSample]) -> (records: [[String: Any]], skipped: Int) {
        var records: [[String: Any]] = []
        for sample in samples {
            if let record = sensorGlucose(sample) { records.append(record) }
        }
        return (records, samples.count - records.count)
    }
}

/// A record's JSON, with the keys sorted so the same record is always the same bytes (fingerprints, tests).
enum NocturneEncoding {
    static func body(_ records: [[String: Any]]) -> Data {
        data(records)
    }

    static func data(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("[]".utf8)
    }

    static func fingerprint(_ record: [String: Any]) -> String {
        SHA256.hash(data: data(record)).map { String(format: "%02x", $0) }.joined()
    }
}

enum NocturneBatcher {
    static func batches(_ records: [[String: Any]], limit: Int = NocturneDefaults.batchLimit) -> [[[String: Any]]] {
        guard limit > 0, !records.isEmpty else { return [] }
        var result: [[[String: Any]]] = []
        var index = 0
        while index < records.count {
            result.append(Array(records[index..<min(index + limit, records.count)]))
            index += limit
        }
        return result
    }
}

// MARK: - Which data a run looks at

enum NocturneWindow {
    /// Where a run starts: `overlap` before the cursor, or the backfill period when nothing was sent yet.
    static func start(cursor: Date?, now: Date, backfillDays: Int, overlap: TimeInterval) -> Date {
        let earliest = now.addingTimeInterval(-NocturneDefaults.maxLookback)
        if let cursor = cursor {
            return max(min(cursor, now).addingTimeInterval(-overlap), earliest)
        }
        return max(now.addingTimeInterval(-Double(backfillDays) * 86_400), earliest)
    }

    /// Day-long pieces from `start` to `end`: a piece is fetched, sent and then the cursor moves.
    static func chunks(start: Date, end: Date, length: TimeInterval = NocturneDefaults.chunkLength) -> [(from: Date, to: Date)] {
        guard length > 0, start < end else { return [] }
        var result: [(from: Date, to: Date)] = []
        var from = start
        while from < end {
            let to = min(from.addingTimeInterval(length), end)
            result.append((from, to))
            from = to
        }
        return result
    }

    /// Start of the window the treatments are compared over.
    static func treatmentStart(now: Date, backfillDays: Int) -> Date {
        let days = max(NocturneDefaults.treatmentWindowDays, backfillDays)
        return max(now.addingTimeInterval(-Double(days) * 86_400), now.addingTimeInterval(-NocturneDefaults.maxLookback))
    }

    /// The instance and the client the cursors and the ledger belong to.
    static func owner(instance: String, clientId: String) -> String {
        instance + "|" + clientId
    }
}

// MARK: - Treatment ledger

/// What was sent for one treatment.
struct NocturneLedgerEntry: Codable, Equatable {
    var kind: NocturneTreatmentKind
    var fingerprint: String
    var date: Date
    /// Nocturne's own id of a BG check (they cannot be deleted by sync identifier); nil for the other kinds.
    var serverId: String?
}

/// Decides what to send and what to delete from the treatments the phone has and the ledger of what was sent.
enum NocturneTreatmentPlanner {
    struct Current: Equatable {
        var id: String
        var kind: NocturneTreatmentKind
        var fingerprint: String
    }

    struct Deletion: Equatable {
        var id: String
        var entry: NocturneLedgerEntry
    }

    struct Plan: Equatable {
        /// Ids to send, in the order of `current`.
        var upserts: [String] = []
        var deletions: [Deletion] = []
    }

    /// - A treatment the ledger does not know, or whose fingerprint changed, is sent (an upsert replaces the old record).
    /// - A treatment whose kind changed is deleted as the old kind and sent as the new one.
    /// - A ledger entry inside the window whose treatment is gone is deleted at Nocturne. A kind that is switched off
    ///   is not in `activeKinds`: its entries are left alone, switching a kind off never deletes anything.
    static func plan(current: [Current], ledger: [String: NocturneLedgerEntry], windowStart: Date,
                     activeKinds: Set<NocturneTreatmentKind>) -> Plan {
        var plan = Plan()
        var currentKinds: [String: NocturneTreatmentKind] = [:]
        for item in current {
            currentKinds[item.id] = item.kind
            guard let entry = ledger[item.id] else {
                plan.upserts.append(item.id)
                continue
            }
            if entry.kind != item.kind {
                plan.deletions.append(Deletion(id: item.id, entry: entry))
                plan.upserts.append(item.id)
            } else if entry.fingerprint != item.fingerprint {
                plan.upserts.append(item.id)
            }
        }
        for (id, entry) in ledger where currentKinds[id] == nil && entry.date >= windowStart && activeKinds.contains(entry.kind) {
            plan.deletions.append(Deletion(id: id, entry: entry))
        }
        plan.deletions.sort { left, right in
            left.entry.date == right.entry.date ? left.id < right.id : left.entry.date < right.entry.date
        }
        return plan
    }

    /// Entries older than the window (and a day) are forgotten; Nocturne keeps their records.
    static func pruned(_ ledger: [String: NocturneLedgerEntry], windowStart: Date) -> [String: NocturneLedgerEntry] {
        let limit = windowStart.addingTimeInterval(-86_400)
        return ledger.filter { $0.value.date >= limit }
    }
}

// MARK: - Sign-in answers

struct NocturneTokens: Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

/// What `POST /api/oauth/device` answers (RFC 8628).
struct NocturneDeviceAuthorization: Equatable {
    var deviceCode: String
    var userCode: String
    var verificationURI: String
    var verificationURIComplete: String?
    var expiresIn: Int
    var interval: Int

    /// The page the person approves on: the address with the code filled in when the server gave one.
    var approvalURL: URL? {
        if let complete = verificationURIComplete, !complete.isEmpty, let url = URL(string: complete) { return url }
        return URL(string: verificationURI)
    }
}

enum NocturnePollResult: Equatable {
    case success(NocturneTokens)
    case pending
    case slowDown
    case expired
    case denied(String)
}

enum NocturneOAuthParser {
    static func tokens(from data: Data, now: Date, fallbackRefreshToken: String?) -> NocturneTokens? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty else { return nil }
        let refresh = (object["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackRefreshToken
        let seconds = (object["expires_in"] as? NSNumber)?.doubleValue ?? 0
        return NocturneTokens(accessToken: access, refreshToken: refresh, expiresAt: now.addingTimeInterval(seconds))
    }

    /// The OAuth `error` code of an answer, "" when the body is no OAuth error (a proxy's or CDN's page).
    static func errorCode(from data: Data) -> String {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "" }
        return object["error"] as? String ?? ""
    }

    static func clientId(from data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = object["client_id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    static func deviceAuthorization(from data: Data) -> NocturneDeviceAuthorization? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let device = object["device_code"] as? String, !device.isEmpty,
              let user = object["user_code"] as? String, !user.isEmpty,
              let uri = object["verification_uri"] as? String, !uri.isEmpty else { return nil }
        let expires = (object["expires_in"] as? NSNumber)?.intValue ?? 0
        let interval = (object["interval"] as? NSNumber)?.intValue ?? 0
        return NocturneDeviceAuthorization(
            deviceCode: device, userCode: user, verificationURI: uri,
            verificationURIComplete: (object["verification_uri_complete"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            // a missing or zero expires_in would make the deadline "now" (xDrip+ falls back to five minutes)
            expiresIn: expires > 0 ? expires : NocturneDefaults.fallbackExpiresIn,
            interval: interval > 0 ? interval : NocturneDefaults.fallbackPollInterval)
    }
}

enum NocturneResponseParser {
    /// A readable message from an error answer: the problem details' `detail` or `title`, the OAuth description, or the
    /// start of the text (a proxy's page).
    static func errorText(from data: Data, status: Int) -> String {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for key in ["detail", "title", "error_description", "error", "message"] {
                if let text = object[key] as? String, !text.isEmpty { return text }
            }
        }
        let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "HTTP " + String(status) : String(text.prefix(200))
    }

    /// `syncIdentifier` -> `id` of the records an answer holds (the written BG checks).
    static func idsBySyncIdentifier(_ data: Data) -> [String: String] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [:] }
        var result: [String: String] = [:]
        for item in array {
            if let sync = item["syncIdentifier"] as? String, let id = item["id"] as? String, !sync.isEmpty, !id.isEmpty {
                result[sync] = id
            }
        }
        return result
    }
}

// MARK: - Session and settings

struct NocturneSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var accessExpiresAt: Date
    var clientId: String
    /// The normalised address the tokens belong to.
    var instanceURL: String

    func isAccessTokenFresh(now: Date, margin: TimeInterval = NocturneDefaults.accessTokenMargin) -> Bool {
        accessExpiresAt.timeIntervalSince(now) > margin
    }
}

protocol NocturneSessionStoring: AnyObject {
    func load() -> NocturneSession?
    @discardableResult func save(_ session: NocturneSession) -> Bool
    func delete()
}

/// One generic-password Keychain item, after first unlock and this device only, so a Bluetooth wake with the
/// phone locked can still upload.
final class NocturneKeychainSessionStore: NocturneSessionStoring {
    private let service: String
    private let account = "session"

    init(service: String = ConstantsHomeView.applicationName + ".nocturne") {
        self.service = service
    }

    func load() -> NocturneSession? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(NocturneSession.self, from: data)
    }

    @discardableResult
    func save(_ session: NocturneSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery()
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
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

/// Keeps the session in memory only, for tests.
final class NocturneMemorySessionStore: NocturneSessionStoring {
    private let lock = NSLock()
    private var session: NocturneSession?

    func load() -> NocturneSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    @discardableResult
    func save(_ session: NocturneSession) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        self.session = session
        return true
    }

    func delete() {
        lock.lock()
        defer { lock.unlock() }
        session = nil
    }
}

struct NocturneSettings: Equatable {
    var enabled = false
    /// The address as it was last signed in with (normalised), or what the person typed.
    var instanceURL = ""
    var uploadReadings = true
    var uploadTreatments = true
    var uploadBgChecks = true
    /// xDrip+ keeps this off too: calibrations only mean something for the xDrip algorithm.
    var uploadCalibrations = false
    var uploadPhoneStatus = false
    var backfillDays = NocturneDefaults.defaultBackfillDays

    /// The treatment kinds the switches allow.
    var activeTreatmentKinds: Set<NocturneTreatmentKind> {
        var kinds: Set<NocturneTreatmentKind> = []
        if uploadTreatments { kinds.formUnion([.bolus, .carbs, .basalInjection, .note, .sensorStart, .siteChange, .pumpBatteryChange]) }
        if uploadBgChecks { kinds.insert(.bgCheck) }
        return kinds
    }
}

/// What the uploads have done. One JSON value in UserDefaults, excluded from backups.
struct NocturneState: Codable, Equatable {
    /// Instance and client the cursors and the ledger belong to.
    var owner: String?
    var readingCursor: Date?
    var calibrationCursor: Date?
    var lastDeepSweepAt: Date?
    var lastStatusAt: Date?
    var lastAttemptAt: Date?
    var lastSuccessAt: Date?
    var lastError: String?
    var uploadedCount = 0
    var deletedCount = 0
    var rejectedCount = 0
    var lastRejection: String?
}

/// The client id Nocturne issued for an instance (`POST /api/oauth/register` issues a new one on every call).
struct NocturneRegistration: Codable, Equatable {
    var instanceURL: String
    var clientId: String
}

/// The settings, the state, the ledger, the registration and the session. Safe to use from any thread.
final class NocturneStore {
    static let shared = NocturneStore()
    static let stateKey = "nocturneState"
    static let ledgerKey = "nocturneTreatmentLedger"
    static let registrationKey = "nocturneRegistration"
    private static let enabledKey = "nocturneUploadEnabled"
    private static let instanceKey = "nocturneInstanceURL"
    private static let readingsKey = "nocturneUploadReadings"
    private static let treatmentsKey = "nocturneUploadTreatments"
    private static let bgChecksKey = "nocturneUploadBgChecks"
    private static let calibrationsKey = "nocturneUploadCalibrations"
    private static let statusKey = "nocturneUploadPhoneStatus"
    private static let backfillKey = "nocturneBackfillDays"

    private let defaults: UserDefaults
    private let sessionStore: NocturneSessionStoring
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, sessionStore: NocturneSessionStoring = NocturneKeychainSessionStore()) {
        self.defaults = defaults
        self.sessionStore = sessionStore
    }

    var settings: NocturneSettings {
        get {
            var result = NocturneSettings()
            result.enabled = defaults.bool(forKey: NocturneStore.enabledKey)
            result.instanceURL = defaults.string(forKey: NocturneStore.instanceKey) ?? ""
            result.uploadReadings = defaults.object(forKey: NocturneStore.readingsKey) as? Bool ?? true
            result.uploadTreatments = defaults.object(forKey: NocturneStore.treatmentsKey) as? Bool ?? true
            result.uploadBgChecks = defaults.object(forKey: NocturneStore.bgChecksKey) as? Bool ?? true
            result.uploadCalibrations = defaults.bool(forKey: NocturneStore.calibrationsKey)
            result.uploadPhoneStatus = defaults.bool(forKey: NocturneStore.statusKey)
            let days = defaults.integer(forKey: NocturneStore.backfillKey)
            result.backfillDays = NocturneDefaults.backfillChoices.contains(days) ? days : NocturneDefaults.defaultBackfillDays
            return result
        }
        set {
            defaults.set(newValue.enabled, forKey: NocturneStore.enabledKey)
            defaults.set(newValue.instanceURL, forKey: NocturneStore.instanceKey)
            defaults.set(newValue.uploadReadings, forKey: NocturneStore.readingsKey)
            defaults.set(newValue.uploadTreatments, forKey: NocturneStore.treatmentsKey)
            defaults.set(newValue.uploadBgChecks, forKey: NocturneStore.bgChecksKey)
            defaults.set(newValue.uploadCalibrations, forKey: NocturneStore.calibrationsKey)
            defaults.set(newValue.uploadPhoneStatus, forKey: NocturneStore.statusKey)
            defaults.set(newValue.backfillDays, forKey: NocturneStore.backfillKey)
        }
    }

    var state: NocturneState {
        get {
            lock.lock()
            defer { lock.unlock() }
            return readState()
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            writeState(newValue)
        }
    }

    func updateState(_ change: (inout NocturneState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var current = readState()
        change(&current)
        writeState(current)
    }

    private func readState() -> NocturneState {
        guard let data = defaults.data(forKey: NocturneStore.stateKey),
              let decoded = try? JSONDecoder().decode(NocturneState.self, from: data) else { return NocturneState() }
        return decoded
    }

    private func writeState(_ value: NocturneState) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: NocturneStore.stateKey)
        }
    }

    /// What was sent for each treatment, by sync identifier.
    var ledger: [String: NocturneLedgerEntry] {
        get {
            lock.lock()
            defer { lock.unlock() }
            guard let data = defaults.data(forKey: NocturneStore.ledgerKey),
                  let decoded = try? JSONDecoder().decode([String: NocturneLedgerEntry].self, from: data) else { return [:] }
            return decoded
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: NocturneStore.ledgerKey)
            }
        }
    }

    var registration: NocturneRegistration? {
        get {
            guard let data = defaults.data(forKey: NocturneStore.registrationKey) else { return nil }
            return try? JSONDecoder().decode(NocturneRegistration.self, from: data)
        }
        set {
            if let value = newValue, let data = try? JSONEncoder().encode(value) {
                defaults.set(data, forKey: NocturneStore.registrationKey)
            } else {
                defaults.removeObject(forKey: NocturneStore.registrationKey)
            }
        }
    }

    var session: NocturneSession? { sessionStore.load() }

    @discardableResult
    func saveSession(_ session: NocturneSession) -> Bool {
        sessionStore.save(session)
    }

    /// Keeps the client registration: a sign-in that ended can be redone with the same client.
    func clearSession() {
        sessionStore.delete()
    }

    /// Forgets the account, the client and everything learnt about what was sent.
    func signOut() {
        sessionStore.delete()
        registration = nil
        lock.lock()
        defaults.removeObject(forKey: NocturneStore.stateKey)
        defaults.removeObject(forKey: NocturneStore.ledgerKey)
        lock.unlock()
    }

    /// Starts the cursors and the ledger over for another instance or client.
    func resetData(owner: String) {
        lock.lock()
        defaults.removeObject(forKey: NocturneStore.ledgerKey)
        var fresh = NocturneState()
        fresh.owner = owner
        writeState(fresh)
        lock.unlock()
    }
}

// MARK: - Requests

enum NocturneForm {
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func encode(_ pairs: [(String, String)]) -> String {
        pairs.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&")
    }
}

enum NocturneRequests {
    /// The `Origin` header is the instance's own address: Cloudflare-fronted instances refuse a POST whose Origin looks
    /// cross-site, and the device authorization answer builds the approval page's address from it.
    private static func make(base: String, path: String, query: [(String, String)] = [], method: String, token: String?,
                             contentType: String?, body: Data?) -> URLRequest? {
        guard var components = URLComponents(string: base + path) else { return nil }
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(base, forHTTPHeaderField: "Origin")
        if let contentType = contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token = token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        return request
    }

    private static func form(base: String, path: String, pairs: [(String, String)]) -> URLRequest? {
        make(base: base, path: path, method: "POST", token: nil, contentType: "application/x-www-form-urlencoded",
             body: Data(NocturneForm.encode(pairs).utf8))
    }

    static func register(base: String) -> URLRequest? {
        let body: [String: Any] = [
            "client_name": NocturneDefaults.clientName,
            "software_id": NocturneDefaults.softwareId,
            "redirect_uris": [NocturneDefaults.redirectURI]
        ]
        return make(base: base, path: "/api/oauth/register", method: "POST", token: nil, contentType: "application/json",
                    body: NocturneEncoding.data(body))
    }

    static func deviceAuthorization(base: String, clientId: String) -> URLRequest? {
        form(base: base, path: "/api/oauth/device", pairs: [("client_id", clientId), ("scope", NocturneDefaults.scope)])
    }

    static func deviceToken(base: String, clientId: String, deviceCode: String) -> URLRequest? {
        form(base: base, path: "/api/oauth/token",
             pairs: [("grant_type", NocturneDefaults.deviceCodeGrant), ("client_id", clientId), ("device_code", deviceCode)])
    }

    static func refresh(base: String, clientId: String, refreshToken: String) -> URLRequest? {
        form(base: base, path: "/api/oauth/token",
             pairs: [("grant_type", "refresh_token"), ("client_id", clientId), ("refresh_token", refreshToken)])
    }

    static func revoke(base: String, refreshToken: String) -> URLRequest? {
        form(base: base, path: "/api/oauth/revoke", pairs: [("token", refreshToken), ("token_type_hint", "refresh_token")])
    }

    static func bulk(base: String, endpoint: NocturneEndpoint, body: Data, token: String) -> URLRequest? {
        make(base: base, path: endpoint.bulkPath, method: "POST", token: token, contentType: "application/json", body: body)
    }

    static func deleteBySyncIdentifier(base: String, endpoint: NocturneEndpoint, syncIdentifier: String, token: String) -> URLRequest? {
        guard let path = endpoint.deleteBySyncIdentifierPath else { return nil }
        return make(base: base, path: path,
                    query: [("dataSource", NocturneDefaults.dataSource), ("syncIdentifier", syncIdentifier)],
                    method: "DELETE", token: token, contentType: nil, body: nil)
    }

    static func deleteById(base: String, endpoint: NocturneEndpoint, id: String, token: String) -> URLRequest? {
        make(base: base, path: endpoint.collectionPath + "/" + NocturneForm.escape(id), method: "DELETE", token: token,
             contentType: nil, body: nil)
    }
}

// MARK: - Transport and client

protocol NocturneTransport {
    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data)
}

struct NocturneURLSessionTransport: NocturneTransport {
    private let session: URLSession

    init(session: URLSession = NocturneURLSessionTransport.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        let (data, response) = try await session.data(for: request)
        return (statusCode: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// What deleting a record at Nocturne came to.
enum NocturneDeleteOutcome: Equatable {
    case deleted
    /// 404: not there (never sent, or already deleted): nothing left to do.
    case notFound
}

/// Talks to Nocturne. Every call either returns or throws a `NocturneFailure`.
final class NocturneClient {
    private let transport: NocturneTransport

    init(transport: NocturneTransport = NocturneURLSessionTransport()) {
        self.transport = transport
    }

    private func perform(_ request: URLRequest?) async throws -> (statusCode: Int, body: Data) {
        guard let request = request else {
            throw NocturneFailure.invalid(NocturneTexts.text("failureInstance", "The Nocturne address is not valid."))
        }
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw NocturneFailure.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw NocturneFailure.cancelled
        } catch {
            throw NocturneFailure.network(error.localizedDescription)
        }
    }

    private func isSuccess(_ status: Int) -> Bool { (200..<300).contains(status) }

    private func httpFailure(_ answer: (statusCode: Int, body: Data)) -> NocturneFailure {
        .http(answer.statusCode, NocturneResponseParser.errorText(from: answer.body, status: answer.statusCode))
    }

    // MARK: Sign-in

    /// Dynamic client registration (RFC 7591). Returns the new client id.
    func register(base: String) async throws -> String {
        let answer = try await perform(NocturneRequests.register(base: base))
        guard isSuccess(answer.statusCode) else { throw httpFailure(answer) }
        guard let id = NocturneOAuthParser.clientId(from: answer.body) else {
            throw NocturneFailure.invalid(NocturneTexts.text("failureNoClient", "Nocturne did not issue a client."))
        }
        return id
    }

    /// Starts the device authorization grant (RFC 8628). `.invalidClient` when the server does not know the client id.
    func startDeviceFlow(base: String, clientId: String) async throws -> NocturneDeviceAuthorization {
        let answer = try await perform(NocturneRequests.deviceAuthorization(base: base, clientId: clientId))
        guard isSuccess(answer.statusCode) else {
            if NocturneOAuthParser.errorCode(from: answer.body) == "invalid_client" { throw NocturneFailure.invalidClient }
            throw httpFailure(answer)
        }
        guard let authorization = NocturneOAuthParser.deviceAuthorization(from: answer.body) else {
            throw NocturneFailure.invalid(NocturneTexts.text("failureNoCode", "Nocturne did not send a sign-in code."))
        }
        return authorization
    }

    /// One poll of the token endpoint. A lost connection or a server error is `pending`: the person may have approved
    /// the code just now, and the poll loop's deadline bounds how long this goes on (xDrip+ `pollForToken`).
    func pollToken(base: String, clientId: String, deviceCode: String, now: Date) async throws -> NocturnePollResult {
        let answer: (statusCode: Int, body: Data)
        do {
            answer = try await perform(NocturneRequests.deviceToken(base: base, clientId: clientId, deviceCode: deviceCode))
        } catch NocturneFailure.cancelled {
            throw NocturneFailure.cancelled
        } catch NocturneFailure.network {
            return .pending
        }
        if isSuccess(answer.statusCode) {
            guard let tokens = NocturneOAuthParser.tokens(from: answer.body, now: now, fallbackRefreshToken: nil) else {
                return .denied(NocturneTexts.text("failureNoToken", "Nocturne did not send a token."))
            }
            return .success(tokens)
        }
        if answer.statusCode >= 500 { return .pending }
        switch NocturneOAuthParser.errorCode(from: answer.body) {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case "expired_token": return .expired
        case "access_denied": return .denied("access_denied")
        case let other: return .denied(other.isEmpty ? "HTTP " + String(answer.statusCode) : other)
        }
    }

    /// Renews the access token. A definitive OAuth refusal (a 4xx whose body is an OAuth error, e.g. `invalid_grant`) is
    /// `.signedOut`; a proxy's plain-text 403 or a lost connection is not (xDrip+ `refreshAccessToken`).
    func refresh(base: String, clientId: String, refreshToken: String, now: Date) async throws -> NocturneTokens {
        let answer = try await perform(NocturneRequests.refresh(base: base, clientId: clientId, refreshToken: refreshToken))
        if !isSuccess(answer.statusCode) {
            if (400..<500).contains(answer.statusCode), !NocturneOAuthParser.errorCode(from: answer.body).isEmpty {
                throw NocturneFailure.signedOut
            }
            throw httpFailure(answer)
        }
        // an answer with no access token must not wipe the one that is held (xDrip+ keeps the old one)
        guard let tokens = NocturneOAuthParser.tokens(from: answer.body, now: now, fallbackRefreshToken: refreshToken) else {
            throw NocturneFailure.invalid(NocturneTexts.text("failureNoToken", "Nocturne did not send a token."))
        }
        return tokens
    }

    /// Best effort: tells Nocturne to forget the refresh token. A failure changes nothing.
    func revoke(base: String, refreshToken: String) async {
        guard let request = NocturneRequests.revoke(base: base, refreshToken: refreshToken) else { return }
        _ = try? await transport.send(request)
    }

    // MARK: Data

    /// Sends records to a bulk endpoint and returns the answer's body. 401 is `.unauthorized`.
    func post(base: String, endpoint: NocturneEndpoint, body: Data, token: String) async throws -> Data {
        let answer = try await perform(NocturneRequests.bulk(base: base, endpoint: endpoint, body: body, token: token))
        if answer.statusCode == 401 { throw NocturneFailure.unauthorized }
        guard isSuccess(answer.statusCode) else { throw httpFailure(answer) }
        return answer.body
    }

    func delete(base: String, request: URLRequest?) async throws -> NocturneDeleteOutcome {
        let answer = try await perform(request)
        if answer.statusCode == 401 { throw NocturneFailure.unauthorized }
        if answer.statusCode == 404 { return .notFound }
        guard isSuccess(answer.statusCode) else { throw httpFailure(answer) }
        return .deleted
    }

    func deleteBySyncIdentifier(base: String, endpoint: NocturneEndpoint, syncIdentifier: String, token: String) async throws
        -> NocturneDeleteOutcome {
        try await delete(base: base, request: NocturneRequests.deleteBySyncIdentifier(
            base: base, endpoint: endpoint, syncIdentifier: syncIdentifier, token: token))
    }

    func deleteById(base: String, endpoint: NocturneEndpoint, id: String, token: String) async throws -> NocturneDeleteOutcome {
        try await delete(base: base, request: NocturneRequests.deleteById(base: base, endpoint: endpoint, id: id, token: token))
    }
}

/// Hands out an access token that is still valid, refreshing it with the refresh token when it is about to end
/// (xDrip+ `getValidAccessToken`).
@MainActor final class NocturneAuthenticator {
    private let store: NocturneStore
    private let client: NocturneClient
    private let clock: () -> Date

    init(store: NocturneStore, client: NocturneClient, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.client = client
        self.clock = clock
    }

    func accessToken(forceRefresh: Bool) async throws -> String {
        guard var session = store.session else { throw NocturneFailure.notSignedIn }
        let now = clock()
        if !forceRefresh && session.isAccessTokenFresh(now: now) { return session.accessToken }
        guard let refreshToken = session.refreshToken, !refreshToken.isEmpty else {
            // nothing to renew with: the token is used while it lasts, then the person must sign in again
            if !forceRefresh && session.accessExpiresAt > now { return session.accessToken }
            store.clearSession()
            throw NocturneFailure.signedOut
        }
        do {
            let tokens = try await client.refresh(base: session.instanceURL, clientId: session.clientId, refreshToken: refreshToken, now: now)
            session.accessToken = tokens.accessToken
            session.refreshToken = tokens.refreshToken ?? refreshToken
            session.accessExpiresAt = tokens.expiresAt
            store.saveSession(session)
            return session.accessToken
        } catch NocturneFailure.signedOut {
            store.clearSession()
            throw NocturneFailure.signedOut
        } catch let failure as NocturneFailure {
            // a refresh that failed for a transient reason: the old token may still do
            if !forceRefresh && session.accessExpiresAt > now { return session.accessToken }
            throw failure
        }
    }
}

/// The wait for the person to approve the code on Nocturne's page (xDrip+ `NocturneConnectHelper` poll loop).
enum NocturneDeviceFlow {
    static func wait(client: NocturneClient, base: String, clientId: String, authorization: NocturneDeviceAuthorization,
                     clock: () -> Date, sleep: (TimeInterval) async throws -> Void) async throws -> NocturneTokens {
        var interval = max(authorization.interval, 1)
        let deadline = clock().addingTimeInterval(TimeInterval(authorization.expiresIn))
        while clock() < deadline {
            try await sleep(TimeInterval(interval))
            try Task.checkCancellation()
            let result = try await client.pollToken(base: base, clientId: clientId, deviceCode: authorization.deviceCode, now: clock())
            switch result {
            case .success(let tokens): return tokens
            case .pending: continue
            case .slowDown: interval += NocturneDefaults.slowDownStep
            case .expired: throw NocturneFailure.authorizationExpired
            case .denied: throw NocturneFailure.authorizationDenied
            }
        }
        throw NocturneFailure.authorizationTimedOut
    }
}

// MARK: - Data source

/// Where the sync reads what to send.
@MainActor protocol NocturneDataSource: AnyObject {
    /// Readings with `after < time <= until`.
    func readings(after: Date, until: Date) -> [NocturneReadingSample]
    func calibrations(after: Date, until: Date) -> [NocturneCalibrationSample]
    /// Every treatment that can be sent with a date of `from` or later, deleted ones left out.
    func treatments(from: Date) -> [NocturneTreatmentSample]
    func phoneStatus() -> NocturnePhoneStatus
}

@MainActor final class NocturneCoreDataSource: NocturneDataSource {
    private let coreDataManager: CoreDataManager
    private let bgReadingsAccessor: BgReadingsAccessor
    private let treatmentEntryAccessor: TreatmentEntryAccessor
    private let calibrationsAccessor: CalibrationsAccessor

    init(coreDataManager: CoreDataManager, bgReadingsAccessor: BgReadingsAccessor) {
        self.coreDataManager = coreDataManager
        self.bgReadingsAccessor = bgReadingsAccessor
        treatmentEntryAccessor = TreatmentEntryAccessor(coreDataManager: coreDataManager)
        calibrationsAccessor = CalibrationsAccessor(coreDataManager: coreDataManager)
    }

    func readings(after: Date, until: Date) -> [NocturneReadingSample] {
        let context = coreDataManager.mainManagedObjectContext
        // the accessor's bounds are exclusive on both sides
        let found = bgReadingsAccessor.getBgReadings(from: after, to: until.addingTimeInterval(0.001), on: context)
        return found.map { reading in
            let trend = bgReadingsAccessor.historicalUploadTrend(for: reading)
            return NocturneReadingSample(id: reading.id, date: reading.timeStamp, mgdl: reading.historicalValue, slope: trend.slope,
                                         slopeHidden: trend.hidden, device: reading.deviceName, rawValue: reading.ageAdjustedRawValue)
        }
    }

    func calibrations(after: Date, until: Date) -> [NocturneCalibrationSample] {
        let context = coreDataManager.mainManagedObjectContext
        let found = calibrationsAccessor.getCalibrations(from: after, to: until.addingTimeInterval(0.001), on: context)
        // a NoCalibrator row has no curve; it never changed a reading
        return found.filter { !$0.isNoCalibratorPlaceholder && $0.slope != 0 }.map {
            NocturneCalibrationSample(id: $0.id, date: $0.timeStamp, slope: $0.slope, intercept: $0.intercept, device: $0.deviceName)
        }
    }

    func treatments(from: Date) -> [NocturneTreatmentSample] {
        let context = coreDataManager.mainManagedObjectContext
        let entries = treatmentEntryAccessor.getTreatments(fromDate: from, toDate: nil, on: context)
        var result: [NocturneTreatmentSample] = []
        for entry in entries {
            // A qualified meter reading (HI, LO) is not a glucose value.
            guard !entry.treatmentdeleted, !entry.isDeleted, !entry.objectID.isTemporaryID, entry.meterReadingQualifier == nil,
                  let kind = NocturneTreatmentRouter.kind(for: entry.treatmentType, enteredBy: entry.enteredBy) else { continue }
            result.append(NocturneTreatmentSample(
                id: NocturneOrigin.treatmentId(objectURI: entry.objectID.uriRepresentation().absoluteString),
                date: entry.date, kind: kind, value: entry.value, notes: entry.notes, nightscoutEventType: entry.nightscoutEventType))
        }
        return result
    }

    func phoneStatus() -> NocturnePhoneStatus {
        let battery = ExperimentalPowerSaving.battery()
        return NocturnePhoneStatus(batteryPercent: battery.level.map { Int(($0 * 100).rounded()) }, charging: battery.charging)
    }
}

// MARK: - Sync

/// Sends what is new: readings day by day behind a cursor, calibrations behind their own cursor, treatments compared
/// with the ledger, and the phone's status now and then.
@MainActor final class NocturneSyncEngine {
    /// What one run has done so far (a class, so the recursive upload can add to it).
    private final class Run {
        var readings = 0
        var calibrations = 0
        var treatments = 0
        var deleted = 0
        var statusSent = 0
        var rejected = 0
        var lastRejection: String?
        var budget = NocturneDefaults.rejectionSearchBudget
        /// The first failure that did not end the run (a stream that failed while the others went on).
        var failure: NocturneFailure?
    }

    private let store: NocturneStore
    private let client: NocturneClient
    private let authenticator: NocturneAuthenticator
    private let source: NocturneDataSource
    private let timeZone: () -> TimeZone
    private let clock: () -> Date

    init(store: NocturneStore, client: NocturneClient, source: NocturneDataSource,
         timeZone: @escaping () -> TimeZone = { TimeZone.current }, clock: @escaping () -> Date = { Date() }) {
        self.store = store
        self.client = client
        self.authenticator = NocturneAuthenticator(store: store, client: client, clock: clock)
        self.source = source
        self.timeZone = timeZone
        self.clock = clock
    }

    func run() async -> NocturneRunResult {
        guard let session = store.session else { return NocturneRunResult(outcome: .notSignedIn) }
        let settings = store.settings
        let now = clock()
        let owner = NocturneWindow.owner(instance: session.instanceURL, clientId: session.clientId)
        if store.state.owner != owner { store.resetData(owner: owner) }
        store.updateState { $0.lastAttemptAt = now }
        let builder = NocturneRecordBuilder(timeZone: timeZone())
        let run = Run()
        var fatal: NocturneFailure?
        do {
            if settings.uploadReadings {
                try await stream(run) { try await self.uploadReadings(session: session, settings: settings, builder: builder, run: run, now: now) }
            }
            if settings.uploadCalibrations {
                try await stream(run) { try await self.uploadCalibrations(session: session, settings: settings, builder: builder, run: run, now: now) }
            }
            if !settings.activeTreatmentKinds.isEmpty {
                try await stream(run) { try await self.syncTreatments(session: session, settings: settings, builder: builder, run: run, now: now) }
            }
            if settings.uploadPhoneStatus {
                try await stream(run) { try await self.uploadPhoneStatus(session: session, builder: builder, run: run, now: now) }
            }
        } catch is CancellationError {
            fatal = .cancelled
        } catch let failure as NocturneFailure {
            fatal = failure
        } catch {
            fatal = .network(error.localizedDescription)
        }
        return finish(run: run, fatal: fatal, now: now)
    }

    /// Runs one stream. A failure that does not end the run is kept and the next stream goes on.
    private func stream(_ run: Run, _ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch let failure as NocturneFailure where !failure.endsRun {
            if run.failure == nil { run.failure = failure }
        }
    }

    private func finish(run: Run, fatal: NocturneFailure?, now: Date) -> NocturneRunResult {
        let error = fatal ?? run.failure
        let sent = run.readings + run.calibrations + run.treatments + run.statusSent
        store.updateState { state in
            state.uploadedCount += sent
            state.deletedCount += run.deleted
            state.rejectedCount += run.rejected
            if let rejection = run.lastRejection { state.lastRejection = rejection }
            if let error = error {
                state.lastError = error.message
            } else {
                state.lastError = nil
                state.lastSuccessAt = now
            }
        }
        var result = NocturneRunResult(outcome: .nothingNew)
        result.readings = run.readings
        result.calibrations = run.calibrations
        result.treatments = run.treatments
        result.deleted = run.deleted
        result.statusSent = run.statusSent
        result.rejected = run.rejected
        if let error = error {
            result.outcome = error == .notSignedIn || error == .signedOut ? .notSignedIn : .failed(error.message)
        } else if sent + run.deleted + run.rejected > 0 {
            result.outcome = .uploaded
        }
        return result
    }

    /// Runs a call with a valid access token; when Nocturne answers 401 the token is renewed and the call made once more.
    private func withToken<T>(_ operation: (String) async throws -> T) async throws -> T {
        let token = try await authenticator.accessToken(forceRefresh: false)
        do {
            return try await operation(token)
        } catch NocturneFailure.unauthorized {
            let fresh = try await authenticator.accessToken(forceRefresh: true)
            return try await operation(fresh)
        }
    }

    /// Sends one batch. A batch Nocturne refuses with 400 is halved until the record it dislikes is alone; that record is
    /// skipped (and counted), the rest goes through.
    private func upload(_ records: [[String: Any]], to endpoint: NocturneEndpoint, session: NocturneSession, run: Run,
                        accepted: ([[String: Any]], Data) -> Void, refused: ([String: Any]) -> Void) async throws {
        let body = NocturneEncoding.body(records)
        do {
            let answer = try await withToken { token in
                try await client.post(base: session.instanceURL, endpoint: endpoint, body: body, token: token)
            }
            accepted(records, answer)
        } catch let failure as NocturneFailure {
            guard case .http(let status, let message) = failure, status == 400 || status == 413 || status == 422 else { throw failure }
            if records.count == 1 {
                run.rejected += 1
                run.lastRejection = message
                refused(records[0])
                return
            }
            guard run.budget > 0 else { throw failure }
            run.budget -= 1
            let middle = records.count / 2
            try await upload(Array(records[..<middle]), to: endpoint, session: session, run: run, accepted: accepted, refused: refused)
            try await upload(Array(records[middle...]), to: endpoint, session: session, run: run, accepted: accepted, refused: refused)
        }
    }

    // MARK: Readings

    private func uploadReadings(session: NocturneSession, settings: NocturneSettings, builder: NocturneRecordBuilder, run: Run, now: Date) async throws {
        let state = store.state
        let deep = state.lastDeepSweepAt.map { now.timeIntervalSince($0) >= NocturneDefaults.deepSweepInterval } ?? true
        let start = NocturneWindow.start(cursor: state.readingCursor, now: now, backfillDays: settings.backfillDays,
                                         overlap: deep ? NocturneDefaults.deepOverlap : NocturneDefaults.readingOverlap)
        for chunk in NocturneWindow.chunks(start: start, end: now) {
            try Task.checkCancellation()
            let built = builder.readings(source.readings(after: chunk.from, until: chunk.to))
            for batch in NocturneBatcher.batches(built.records) {
                try await upload(batch, to: .sensorGlucose, session: session, run: run,
                                 accepted: { sent, _ in run.readings += sent.count }, refused: { _ in })
            }
            store.updateState { $0.readingCursor = chunk.to }
        }
        if deep { store.updateState { $0.lastDeepSweepAt = now } }
    }

    // MARK: Calibrations

    /// Calibrations have no sync identifier at Nocturne: a record sent twice is stored twice. So the cursor moves after each
    /// batch and nothing is looked at twice.
    private func uploadCalibrations(session: NocturneSession, settings: NocturneSettings, builder: NocturneRecordBuilder, run: Run, now: Date) async throws {
        let start = store.state.calibrationCursor ?? NocturneWindow.start(cursor: nil, now: now, backfillDays: settings.backfillDays, overlap: 0)
        let samples = source.calibrations(after: start, until: now)
        var index = 0
        while index < samples.count {
            try Task.checkCancellation()
            let slice = Array(samples[index..<min(index + NocturneDefaults.batchLimit, samples.count)])
            index += NocturneDefaults.batchLimit
            let records = slice.compactMap { builder.calibration($0) }
            if !records.isEmpty {
                try await upload(records, to: .calibration, session: session, run: run,
                                 accepted: { sent, _ in run.calibrations += sent.count }, refused: { _ in })
            }
            if let last = slice.last?.date { store.updateState { $0.calibrationCursor = last } }
        }
        if samples.isEmpty { store.updateState { $0.calibrationCursor = $0.calibrationCursor ?? now } }
    }

    // MARK: Treatments

    private struct Built {
        var sample: NocturneTreatmentSample
        var record: [String: Any]
        var fingerprint: String
    }

    private func syncTreatments(session: NocturneSession, settings: NocturneSettings, builder: NocturneRecordBuilder, run: Run, now: Date) async throws {
        let active = settings.activeTreatmentKinds
        let windowStart = NocturneWindow.treatmentStart(now: now, backfillDays: settings.backfillDays)
        var built: [String: Built] = [:]
        var current: [NocturneTreatmentPlanner.Current] = []
        for sample in source.treatments(from: windowStart) where active.contains(sample.kind) {
            guard built[sample.id] == nil, let record = builder.treatment(sample) else { continue }
            let fingerprint = NocturneEncoding.fingerprint(record)
            built[sample.id] = Built(sample: sample, record: record, fingerprint: fingerprint)
            current.append(NocturneTreatmentPlanner.Current(id: sample.id, kind: sample.kind, fingerprint: fingerprint))
        }
        var ledger = NocturneTreatmentPlanner.pruned(store.ledger, windowStart: windowStart)
        let plan = NocturneTreatmentPlanner.plan(current: current, ledger: ledger, windowStart: windowStart, activeKinds: active)

        // deletions first: a treatment whose kind changed is deleted as the old kind before it is sent as the new one
        for deletion in plan.deletions {
            try Task.checkCancellation()
            do {
                if let outcome = try await delete(deletion, session: session) {
                    ledger[deletion.id] = nil
                    if outcome == .deleted { run.deleted += 1 }
                } else {
                    ledger[deletion.id] = nil
                }
            } catch let failure as NocturneFailure where !failure.endsRun {
                if run.failure == nil { run.failure = failure }
            }
            store.ledger = ledger
        }

        // sends, one bulk request per collection
        var groups: [NocturneEndpoint: [[String: Any]]] = [:]
        var order: [NocturneEndpoint] = []
        for id in plan.upserts {
            guard let item = built[id] else { continue }
            let endpoint = item.sample.kind.endpoint
            if groups[endpoint] == nil { order.append(endpoint) }
            groups[endpoint, default: []].append(item.record)
        }
        for endpoint in order {
            for batch in NocturneBatcher.batches(groups[endpoint] ?? []) {
                try Task.checkCancellation()
                try await upload(batch, to: endpoint, session: session, run: run, accepted: { sent, answer in
                    let serverIds = endpoint == .bgCheck ? NocturneResponseParser.idsBySyncIdentifier(answer) : [:]
                    for record in sent {
                        guard let id = record["syncIdentifier"] as? String, let item = built[id] else { continue }
                        ledger[id] = NocturneLedgerEntry(kind: item.sample.kind, fingerprint: item.fingerprint, date: item.sample.date, serverId: serverIds[id])
                    }
                    run.treatments += sent.count
                    store.ledger = ledger
                }, refused: { record in
                    // refused for good: not sent again until the entry is edited
                    guard let id = record["syncIdentifier"] as? String, let item = built[id] else { return }
                    ledger[id] = NocturneLedgerEntry(kind: item.sample.kind, fingerprint: item.fingerprint, date: item.sample.date, serverId: nil)
                    store.ledger = ledger
                })
            }
        }
        store.ledger = ledger
    }

    /// nil when there is nothing to delete at Nocturne (a BG check whose server id is unknown).
    private func delete(_ deletion: NocturneTreatmentPlanner.Deletion, session: NocturneSession) async throws -> NocturneDeleteOutcome? {
        let endpoint = deletion.entry.kind.endpoint
        if endpoint == .bgCheck {
            guard let serverId = deletion.entry.serverId, !serverId.isEmpty else { return nil }
            return try await withToken { token in
                try await client.deleteById(base: session.instanceURL, endpoint: endpoint, id: serverId, token: token)
            }
        }
        return try await withToken { token in
            try await client.deleteBySyncIdentifier(base: session.instanceURL, endpoint: endpoint, syncIdentifier: deletion.id, token: token)
        }
    }

    // MARK: Phone status

    private func uploadPhoneStatus(session: NocturneSession, builder: NocturneRecordBuilder, run: Run, now: Date) async throws {
        if let last = store.state.lastStatusAt, now.timeIntervalSince(last) < NocturneDefaults.phoneStatusInterval { return }
        let record = builder.phoneStatus(source.phoneStatus(), at: now)
        try await upload([record], to: .uploaderSnapshot, session: session, run: run,
                         accepted: { sent, _ in run.statusSent += sent.count }, refused: { _ in })
        store.updateState { $0.lastStatusAt = now }
    }
}

// MARK: - Manager

/// Called by the coordinator when a new reading is stored, next to the Nightscout and Tidepool uploads. Does nothing
/// until the person has signed in and switched the upload on.
@MainActor final class NocturneManager {
    static let shared = NocturneManager()

    private let store: NocturneStore
    private let client: NocturneClient
    private var source: NocturneDataSource?
    private var running = false
    private var currentTask: Task<Void, Never>?
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryNocturne)
    /// Replaced in tests, so the sign-in poll does not wait in real time.
    var sleep: (TimeInterval) async throws -> Void = { seconds in
        try await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
    }

    init(store: NocturneStore = .shared, client: NocturneClient = NocturneClient()) {
        self.store = store
        self.client = client
    }

    func configure(coreDataManager: CoreDataManager, bgReadingsAccessor: BgReadingsAccessor) {
        source = NocturneCoreDataSource(coreDataManager: coreDataManager, bgReadingsAccessor: bgReadingsAccessor)
    }

    /// For tests.
    func configure(source: NocturneDataSource) {
        self.source = source
    }

    var isSignedIn: Bool { store.session != nil }

    var isRunning: Bool { running }

    /// Offered a new reading: starts a sync when one is due.
    func processNewData(now: Date = Date()) {
        guard store.settings.enabled, store.session != nil, !running else { return }
        let interval = ExperimentalPowerSaving.isActive() ? ExperimentalPowerSaving.interval : NocturneDefaults.minimumSyncInterval
        if let last = store.state.lastAttemptAt, now.timeIntervalSince(last) < interval { return }
        guard let source = source else { return }
        running = true
        let background = NocturneBackgroundTask()
        background.begin { [weak self] in self?.currentTask?.cancel() }
        let engine = NocturneSyncEngine(store: store, client: client, source: source)
        currentTask = Task { @MainActor [weak self] in
            let result = await engine.run()
            self?.running = false
            self?.currentTask = nil
            background.end()
            self?.noteResult(result)
        }
    }

    /// The "Upload now" button: one run, whatever the interval says.
    func uploadNow() async -> NocturneRunResult {
        guard let source = source else { return NocturneRunResult(outcome: .failed(NocturneTexts.text("failureNotReady", "The app is still starting."))) }
        guard !running else { return NocturneRunResult(outcome: .failed(NocturneTexts.text("failureBusy", "An upload is already running."))) }
        running = true
        let result = await NocturneSyncEngine(store: store, client: client, source: source).run()
        running = false
        noteResult(result)
        return result
    }

    /// Forgets how far the readings and calibrations were sent: the next run sends the backfill period again.
    /// Nocturne updates what it already has, so nothing is doubled (calibrations excepted).
    func sendAgain() {
        store.updateState { state in
            state.readingCursor = nil
            state.lastDeepSweepAt = nil
        }
    }

    /// The client id for an instance: the one Nocturne issued before, or a new registration.
    private func issuedClientId(for base: String, forceNew: Bool) async throws -> String {
        if !forceNew, let registration = store.registration, registration.instanceURL == base { return registration.clientId }
        let id = try await client.register(base: base)
        store.registration = NocturneRegistration(instanceURL: base, clientId: id)
        return id
    }

    /// Signs in with the device authorization grant: `onCode` gets the code to show, then the call waits until the
    /// person has approved it on Nocturne's page (or the code ends, or the task is cancelled).
    func signIn(instance typed: String, onCode: @MainActor (NocturneDeviceAuthorization) -> Void) async throws {
        guard let base = NocturneInstance.baseURL(from: typed) else {
            throw NocturneFailure.invalid(NocturneTexts.text("failureInstance", "The Nocturne address is not valid."))
        }
        // another instance: the old sign-in is revoked and what was learnt about it forgotten
        if let existing = store.session, existing.instanceURL != base {
            if let refresh = existing.refreshToken { await client.revoke(base: existing.instanceURL, refreshToken: refresh) }
            store.signOut()
        }
        var settings = store.settings
        settings.instanceURL = base
        store.settings = settings

        var clientId = try await issuedClientId(for: base, forceNew: false)
        let authorization: NocturneDeviceAuthorization
        do {
            authorization = try await client.startDeviceFlow(base: base, clientId: clientId)
        } catch NocturneFailure.invalidClient {
            // the server forgot the client (a revoked registration, a reinstalled server): register again, once
            clientId = try await issuedClientId(for: base, forceNew: true)
            authorization = try await client.startDeviceFlow(base: base, clientId: clientId)
        }
        onCode(authorization)
        let tokens: NocturneTokens
        do {
            tokens = try await NocturneDeviceFlow.wait(client: client, base: base, clientId: clientId, authorization: authorization,
                                                       clock: { Date() }, sleep: sleep)
        } catch is CancellationError {
            throw NocturneFailure.cancelled
        }
        let session = NocturneSession(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken,
                                      accessExpiresAt: tokens.expiresAt, clientId: clientId, instanceURL: base)
        store.resetData(owner: NocturneWindow.owner(instance: base, clientId: clientId))
        store.saveSession(session)
    }

    func signOut() {
        if let session = store.session, let refreshToken = session.refreshToken {
            let client = self.client
            Task { await client.revoke(base: session.instanceURL, refreshToken: refreshToken) }
        }
        currentTask?.cancel()
        store.signOut()
    }

    private func noteResult(_ result: NocturneRunResult) {
        let ok: Bool
        if case .failed = result.outcome { ok = false } else { ok = true }
        trace("in NocturneManager, run readings = %{public}@, calibrations = %{public}@, treatments = %{public}@, deleted = %{public}@, rejected = %{public}@, ok = %{public}@",
              log: log, category: ConstantsLog.categoryNocturne, type: ok ? .info : .error,
              result.readings.description, result.calibrations.description, result.treatments.description,
              result.deleted.description, result.rejected.description, ok.description)
    }
}

/// Keeps the app running for the seconds a sync needs when a Bluetooth wake has started it. When iOS takes the time
/// back, the sync is cancelled and goes on with the next reading.
@MainActor private final class NocturneBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(onExpiration: @escaping () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Nocturne upload") { [weak self] in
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
