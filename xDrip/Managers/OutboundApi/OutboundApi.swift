//
//  OutboundApi.swift
//  xdrip
//
//  Outbound API: sends each new reading to a Telegram bot, to a custom JSON webhook or to an
//  InfluxDB database. Port of the Telegram and custom JSON presets of JugglucoNG OutboundApi /
//  OutboundApiSettings (docs/outbound-api.md). The VK and Delta Chat presets are not ported. The
//  InfluxDB destination is a port of the xDrip+ InfluxDBUploader (measurements, fields and field
//  types), see the "InfluxDB" section below.
//
//  iOS differences from JugglucoNG:
//  - A send happens when the app stores a reading (foreground, or a Bluetooth background wake).
//    There is no background timer, so the Telegram "stale / missed reading" message cannot be
//    posted while readings are missing: it is posted before the next reading that arrives.
//  - Bot tokens, webhook URLs, headers and database credentials are kept in the Keychain; the rest
//    of a destination is a JSON value in UserDefaults and the delivery state (last message id, last
//    result) another one. Neither key is part of backups.
//

import CoreData
import CoreLocation
import Foundation
import os
import Security
import UIKit

// MARK: - Texts

/// Localised texts for the Outbound API (SettingsViews table, `outbound.` keys).
enum OutboundApiTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("outbound." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Model

enum OutboundApiPreset: String, Codable, CaseIterable {
    case telegramBot = "telegram_bot"
    case customJSON = "custom_json"
    case influxDB = "influxdb"

    var defaultName: String {
        switch self {
        case .telegramBot: return OutboundApiTexts.text("presetTelegram", "Telegram bot")
        case .customJSON: return OutboundApiTexts.text("presetWebhook", "Custom JSON webhook")
        case .influxDB: return OutboundApiTexts.text("presetInflux", "InfluxDB")
        }
    }

    /// An InfluxDB write is line protocol, not a message: it has no template.
    var defaultTemplate: String {
        switch self {
        case .telegramBot: return OutboundApiDefaults.chatTemplate
        case .customJSON: return OutboundApiDefaults.webhookTemplate
        case .influxDB: return ""
        }
    }
}

/// When a reading is sent (JugglucoNG trigger modes).
enum OutboundApiTriggerMode: String, Codable, CaseIterable {
    case always = "always"
    case atOrBelow = "at_or_below"
    case atOrAbove = "at_or_above"
    case outsideRange = "outside_range"
}

/// The range status a message can show with `{status}` and `{status_emoji}`.
enum OutboundApiStatus: String {
    case inRange = "in_range"
    case high = "high"
    case low = "low"
    case stale = "stale"
    case missed = "missed"

    var emoji: String {
        switch self {
        case .high: return "\u{1F7E1}"
        case .low: return "\u{1F534}"
        case .stale: return "\u{26A0}\u{FE0F}"
        case .missed: return "\u{26AA}"
        case .inRange: return "\u{1F7E2}"
        }
    }
}

enum OutboundApiDefaults {
    static let chatTemplate = "{status_emoji} {value} {unit} {trend_arrow} {time}"
    static let webhookTemplate = "{value} {unit} {trend_arrow} ({rate_mgdl} mg/dL/min) {time}"
    static let minIntervalMinutes = 5
    static let lowMgdl = 70
    static let highMgdl = 180
    static let refreshWindowMinutes = 15
    static let suppressDeltaBelowMgdl = 1
    static let staleThresholdMinutes = 10
    static let missedThresholdMinutes = 15
    /// A reading older than this is not sent as if it were live.
    static let maxReadingAge: TimeInterval = 15 * 60
    /// Telegram refuses a text longer than this.
    static let telegramTextLimit = 4096
    /// A new InfluxDB destination writes every reading (xDrip+ uploads each one).
    static let influxMinIntervalMinutes = 0
    /// An InfluxDB write also carries the readings since the last successful write, but none older than this.
    static let influxBackfillWindow: TimeInterval = 24 * 60 * 60
    /// The most readings one InfluxDB write carries.
    static let influxMaxReadings = 1500
}

/// One place readings go to. The bot token, webhook URL and headers are not part of it: they are
/// `OutboundApiSecrets`, kept in the Keychain.
struct OutboundApiDestination: Codable, Equatable, Identifiable {
    var id: String
    var enabled: Bool
    var name: String
    var preset: OutboundApiPreset
    /// Telegram: chat ids or @channel names, separated by comma, semicolon or new line.
    var chatId: String
    var messageTemplate: String
    /// Webhook: a raw JSON body with placeholders. Empty sends the standard body.
    var bodyTemplate: String
    /// 0 sends every reading.
    var minIntervalMinutes: Int
    var triggerMode: OutboundApiTriggerMode
    var triggerLowMgdl: Int
    var triggerHighMgdl: Int
    /// Telegram: edit the last message instead of posting a new one while it is recent.
    var refreshInPlaceEnabled: Bool
    var refreshWindowMinutes: Int
    var suppressDeltaBelowMgdl: Int
    /// Telegram: post a note before the next reading when readings were missing for a while.
    var staleEnabled: Bool
    var staleThresholdMinutes: Int
    var missedThresholdMinutes: Int
    /// InfluxDB: the database to write to (the server address is a secret, see `OutboundApiSecrets.url`).
    var influxDatabase: String
    /// InfluxDB: empty writes to the database's default retention policy.
    var influxRetentionPolicy: String
    /// Also gets the message of an alarm that was not acknowledged (`AlarmEscalationManager`),
    /// whether or not the destination is on for readings.
    var receivesEscalations: Bool

    init(id: String = UUID().uuidString,
         enabled: Bool = true,
         name: String,
         preset: OutboundApiPreset,
         chatId: String = "",
         messageTemplate: String = "",
         bodyTemplate: String = "",
         minIntervalMinutes: Int = OutboundApiDefaults.minIntervalMinutes,
         triggerMode: OutboundApiTriggerMode = .always,
         triggerLowMgdl: Int = OutboundApiDefaults.lowMgdl,
         triggerHighMgdl: Int = OutboundApiDefaults.highMgdl,
         refreshInPlaceEnabled: Bool = true,
         refreshWindowMinutes: Int = OutboundApiDefaults.refreshWindowMinutes,
         suppressDeltaBelowMgdl: Int = OutboundApiDefaults.suppressDeltaBelowMgdl,
         staleEnabled: Bool = true,
         staleThresholdMinutes: Int = OutboundApiDefaults.staleThresholdMinutes,
         missedThresholdMinutes: Int = OutboundApiDefaults.missedThresholdMinutes,
         influxDatabase: String = "",
         influxRetentionPolicy: String = "",
         receivesEscalations: Bool = false) {
        self.id = id
        self.enabled = enabled
        self.name = name
        self.preset = preset
        self.chatId = chatId
        self.messageTemplate = messageTemplate
        self.bodyTemplate = bodyTemplate
        self.minIntervalMinutes = minIntervalMinutes
        self.triggerMode = triggerMode
        self.triggerLowMgdl = triggerLowMgdl
        self.triggerHighMgdl = triggerHighMgdl
        self.refreshInPlaceEnabled = refreshInPlaceEnabled
        self.refreshWindowMinutes = refreshWindowMinutes
        self.suppressDeltaBelowMgdl = suppressDeltaBelowMgdl
        self.staleEnabled = staleEnabled
        self.staleThresholdMinutes = staleThresholdMinutes
        self.missedThresholdMinutes = missedThresholdMinutes
        self.influxDatabase = influxDatabase
        self.influxRetentionPolicy = influxRetentionPolicy
        self.receivesEscalations = receivesEscalations
    }

    /// A new destination with the defaults of its preset.
    static func make(preset: OutboundApiPreset) -> OutboundApiDestination {
        OutboundApiDestination(name: preset.defaultName, preset: preset, messageTemplate: preset.defaultTemplate,
                               minIntervalMinutes: preset == .influxDB ? OutboundApiDefaults.influxMinIntervalMinutes
                                                                       : OutboundApiDefaults.minIntervalMinutes)
    }

    // Every field is optional when reading, so a later version can add fields without losing the
    // destinations an earlier one saved.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let preset = OutboundApiPreset(rawValue: (try? container.decode(String.self, forKey: .preset)) ?? "") ?? .customJSON
        self.init(
            id: (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString,
            enabled: (try? container.decode(Bool.self, forKey: .enabled)) ?? false,
            name: (try? container.decode(String.self, forKey: .name)) ?? preset.defaultName,
            preset: preset,
            chatId: (try? container.decode(String.self, forKey: .chatId)) ?? "",
            messageTemplate: (try? container.decode(String.self, forKey: .messageTemplate)) ?? "",
            bodyTemplate: (try? container.decode(String.self, forKey: .bodyTemplate)) ?? "",
            minIntervalMinutes: max((try? container.decode(Int.self, forKey: .minIntervalMinutes)) ?? OutboundApiDefaults.minIntervalMinutes, 0),
            triggerMode: OutboundApiTriggerMode(rawValue: (try? container.decode(String.self, forKey: .triggerMode)) ?? "") ?? .always,
            triggerLowMgdl: (try? container.decode(Int.self, forKey: .triggerLowMgdl)) ?? OutboundApiDefaults.lowMgdl,
            triggerHighMgdl: (try? container.decode(Int.self, forKey: .triggerHighMgdl)) ?? OutboundApiDefaults.highMgdl,
            refreshInPlaceEnabled: (try? container.decode(Bool.self, forKey: .refreshInPlaceEnabled)) ?? true,
            refreshWindowMinutes: (try? container.decode(Int.self, forKey: .refreshWindowMinutes)) ?? OutboundApiDefaults.refreshWindowMinutes,
            suppressDeltaBelowMgdl: (try? container.decode(Int.self, forKey: .suppressDeltaBelowMgdl)) ?? OutboundApiDefaults.suppressDeltaBelowMgdl,
            staleEnabled: (try? container.decode(Bool.self, forKey: .staleEnabled)) ?? true,
            staleThresholdMinutes: (try? container.decode(Int.self, forKey: .staleThresholdMinutes)) ?? OutboundApiDefaults.staleThresholdMinutes,
            missedThresholdMinutes: (try? container.decode(Int.self, forKey: .missedThresholdMinutes)) ?? OutboundApiDefaults.missedThresholdMinutes,
            influxDatabase: (try? container.decode(String.self, forKey: .influxDatabase)) ?? "",
            influxRetentionPolicy: (try? container.decode(String.self, forKey: .influxRetentionPolicy)) ?? "",
            receivesEscalations: (try? container.decode(Bool.self, forKey: .receivesEscalations)) ?? false
        )
    }

    /// The chat ids of a Telegram destination.
    var recipients: [String] {
        chatId.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? preset.defaultName : trimmed
    }

    var resolvedTemplate: String {
        let trimmed = messageTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? preset.defaultTemplate : trimmed
    }
}

/// What must not sit in UserDefaults: the bot token, the webhook or database URL (often holds a key),
/// the headers (often an Authorization value) and the InfluxDB user name and password.
struct OutboundApiSecrets: Codable, Equatable {
    var token = ""
    var url = ""
    var headers = ""
    var username = ""
    var password = ""

    init(token: String = "", url: String = "", headers: String = "", username: String = "", password: String = "") {
        self.token = token
        self.url = url
        self.headers = headers
        self.username = username
        self.password = password
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        token = (try? container.decode(String.self, forKey: .token)) ?? ""
        url = (try? container.decode(String.self, forKey: .url)) ?? ""
        headers = (try? container.decode(String.self, forKey: .headers)) ?? ""
        username = (try? container.decode(String.self, forKey: .username)) ?? ""
        password = (try? container.decode(String.self, forKey: .password)) ?? ""
    }

    var isEmpty: Bool { token.isEmpty && url.isEmpty && headers.isEmpty && username.isEmpty && password.isEmpty }
}

/// The last message of a Telegram chat, so the next reading can edit it.
struct OutboundApiBubble: Codable, Equatable {
    var messageId: Int64
    /// When a reading last arrived for it (also when the reading itself was not sent).
    var sentAt: Date
    var mgdl: Int
}

/// What a destination has done, shown in its settings and used to decide the next send.
struct OutboundApiDestinationState: Codable, Equatable {
    var lastQueuedEventId = ""
    var lastQueuedReadingAt: Date?
    /// When the last reading arrived at this destination, sent or not (drives the stale notice).
    var lastSeenAt: Date?
    var lastAttemptAt: Date?
    var lastSuccessAt: Date?
    var lastResponseCode = 0
    var lastError: String?
    /// Telegram: the last message per chat id.
    var bubbles: [String: OutboundApiBubble] = [:]
    /// InfluxDB: the time of the newest reading the server has accepted, so the next write also
    /// carries the readings a failed write or an offline phone left out.
    var influxWrittenUntil: Date?
    /// InfluxDB: the time of the newest calibration the server has accepted.
    var influxCalibrationsUntil: Date?
    /// The last alarm escalation message sent to this destination, and how it went.
    var lastEscalationAt: Date?
    var lastEscalationSuccessAt: Date?
    var lastEscalationError: String?

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastQueuedEventId = (try? container.decode(String.self, forKey: .lastQueuedEventId)) ?? ""
        lastQueuedReadingAt = try? container.decode(Date.self, forKey: .lastQueuedReadingAt)
        lastSeenAt = try? container.decode(Date.self, forKey: .lastSeenAt)
        lastAttemptAt = try? container.decode(Date.self, forKey: .lastAttemptAt)
        lastSuccessAt = try? container.decode(Date.self, forKey: .lastSuccessAt)
        lastResponseCode = (try? container.decode(Int.self, forKey: .lastResponseCode)) ?? 0
        lastError = try? container.decode(String.self, forKey: .lastError)
        bubbles = (try? container.decode([String: OutboundApiBubble].self, forKey: .bubbles)) ?? [:]
        influxWrittenUntil = try? container.decode(Date.self, forKey: .influxWrittenUntil)
        influxCalibrationsUntil = try? container.decode(Date.self, forKey: .influxCalibrationsUntil)
        lastEscalationAt = try? container.decode(Date.self, forKey: .lastEscalationAt)
        lastEscalationSuccessAt = try? container.decode(Date.self, forKey: .lastEscalationSuccessAt)
        lastEscalationError = try? container.decode(String.self, forKey: .lastEscalationError)
    }
}

/// How the last alarm escalation message to a destination went, a test included.
enum AlarmEscalationCheck: Equatable {
    case never
    case reached(Date)
    case failed(Date, String)

    init(_ state: OutboundApiDestinationState) {
        if let error = state.lastEscalationError, let at = state.lastEscalationAt {
            self = .failed(at, error)
        } else if let at = state.lastEscalationSuccessAt {
            self = .reached(at)
        } else {
            self = .never
        }
    }
}

// MARK: - The reading as a message sees it

struct OutboundApiReading: Equatable {
    var eventId: String
    var sensorId: String
    var timestamp: Date
    var mgdl: Double
    /// mg/dL per minute, nil when the app cannot compute a slope.
    var slopeMgdlPerMinute: Double?
    /// Nightscout trend name (`Flat`, `SingleUp` ...), empty when unknown.
    var trendName: String
    /// The user's unit, for `{value}`.
    var isMmol: Bool
    var test: Bool
    /// The raw value times 1000, as xDrip+ and Nightscout carry it (InfluxDB `filtered` and `unfiltered`).
    var rawScaled: Double? = nil
    /// The value as the sensor delivered it, before calibration, in mg/dL (`{raw}`). nil when the
    /// stored raw value is not a glucose value (raw counts) or there is none.
    var rawMgdl: Double? = nil
    /// What a message can add to the reading (`{iob}`, `{battery}` ...).
    var extras = OutboundApiExtras()

    var roundedMgdl: Int { mgdl.isFinite ? Int(mgdl.rounded()) : 0 }
    var mmol: Double { mgdl * ConstantsBloodGlucose.mgDlToMmoll }
    var timeMillis: Int64 { Int64((timestamp.timeIntervalSince1970 * 1000).rounded()) }
    var trendArrow: String { OutboundApiTrend.arrow(forName: trendName) }

    static func makeEventId(sensorId: String, timeMillis: Int64, mgdl: Int) -> String {
        sensorId + ":" + String(timeMillis) + ":" + String(mgdl)
    }
}

/// One alarm escalation message, as the destinations see it.
struct OutboundApiEscalation: Equatable {
    var reason: AlarmEscalationReason
    var userName: String
    /// When the alarm first went unanswered; nil for a test and for a request for help.
    var startedAt: Date?
    var unacknowledgedSeconds: Int
    /// The text a person reads: the Telegram message, and `message` of the webhook body.
    var message: String
    var reading: OutboundApiReading?
    var location: AlarmEscalationLocation?
    var test: Bool
    var eventId: String
    var createdAt: Date
}

enum OutboundApiTrend {
    /// The arrow of a Nightscout trend name, empty for an unknown one: a flat arrow for a slope the
    /// app could not compute would be wrong (JugglucoNG shows a flat arrow there).
    static func arrow(forName name: String) -> String {
        switch name {
        case "DoubleUp": return "\u{2191}\u{2191}"
        case "SingleUp": return "\u{2191}"
        case "FortyFiveUp": return "\u{2197}"
        case "Flat": return "\u{2192}"
        case "FortyFiveDown": return "\u{2198}"
        case "SingleDown": return "\u{2193}"
        case "DoubleDown": return "\u{2193}\u{2193}"
        default: return ""
        }
    }

    /// The trend name when it is one of the seven known ones, else empty.
    static func knownName(_ name: String) -> String {
        arrow(forName: name).isEmpty ? "" : name
    }
}

// MARK: - What a message can add to the reading

/// Values a message can add to the reading (JugglucoNG `{iob}`, `{cob}`, `{temp}`, `{battery}` and
/// the per-insulin placeholders). Each is read only when a template asks for it.
struct OutboundApiExtras: Equatable {
    /// Insulin on board in units, as the Home screen has it: nil when the app cannot tell (the
    /// treatments could not be read, or an AID status is missing or old), 0 when nothing was logged.
    var iob: Double?
    /// Carbohydrates on board in grams, with the same rules as `iob`.
    var cob: Double?
    /// The sensor's skin temperature in °C, nil for a sensor that has none.
    var temperatureC: Double?
    /// The transmitter's battery, nil when it reports none.
    var battery: TransmitterBatteryInfo?
    /// One entry per insulin, empty unless a template names one.
    var insulins: [OutboundApiInsulin] = []
}

/// The figures of one insulin, for its placeholders.
struct OutboundApiInsulin: Equatable {
    /// The name its placeholders start with (`OutboundApiInsulinTokens.slug`).
    let slug: String
    /// Units and time of the newest dose, nil without one.
    var lastUnits: Double?
    var lastDate: Date?
    /// Whole minutes since the newest dose.
    var minutesAgo: Int?
    /// Units still to act, on the insulin's own curve.
    var iob: Double = 0
    /// Units taken since midnight.
    var today: Double = 0
}

/// JugglucoNG `OutboundApiInsulinTokens`: every insulin has `{name}` (units of the last dose),
/// `{name_time}`, `{name_ago}` (minutes), `{name_iob}` and `{name_today}`, the name being the preset's
/// English name in lower case with every run of other characters collapsed to `_`, so that a template
/// keeps working whatever language the app is in.
enum OutboundApiInsulinTokens {
    static let suffixes = ["", "_time", "_ago", "_iob", "_today"]

    /// The longest action curve, so that no dose with insulin still to act is left out.
    static let window: TimeInterval = {
        let longest = InsulinProfile.allCases.compactMap { InsulinActivityStack.shape(for: $0, units: 10).last?.minute }.max() ?? 0
        return max(TimeInterval(longest) * 60, 24 * 60 * 60)
    }()

    static func slug(for name: String) -> String {
        var slug = ""
        var separator = false
        for character in name.lowercased() {
            if character.isLetter || character.isNumber {
                if separator && !slug.isEmpty { slug.append("_") }
                separator = false
                slug.append(character)
            } else {
                separator = true
            }
        }
        return slug
    }

    /// The preset name of an insulin; the three generic ones are translated on screen, so their
    /// English names are written here.
    static func presetName(of insulin: InsulinProfile) -> String {
        switch insulin {
        case .rapidGeneric: return "Rapid acting (generic)"
        case .longBasalGeneric: return "Long acting (generic)"
        case .ultraLongBasal: return "Ultra-long basal (generic)"
        default: return insulin.displayName
        }
    }

    static func slug(of insulin: InsulinProfile) -> String { slug(for: presetName(of: insulin)) }

    /// Every placeholder name an insulin can have.
    static let placeholderNames: Set<String> = Set(InsulinProfile.allCases.flatMap { insulin in
        OutboundApiInsulinTokens.suffixes.map { OutboundApiInsulinTokens.slug(of: insulin) + $0 }
    })

    /// The figures of every insulin from the logged boluses and basal injections (an entry that names
    /// no insulin counts as the configured default). `onBoard` holds the units left per insulin.
    static func insulins(doses: [ExperimentalTreatment], onBoard: [InsulinProfile: Double], bolusDefault: InsulinProfile,
                         basalDefault: InsulinProfile, now: Date, calendar: Calendar = .current) -> [OutboundApiInsulin] {
        let dayStart = calendar.startOfDay(for: now)
        var taken: [InsulinProfile: OutboundApiInsulin] = [:]
        for dose in doses where dose.date <= now && dose.amount.isFinite && dose.amount > 0 {
            guard let insulin = dose.insulin(bolusDefault: bolusDefault, basalDefault: basalDefault) else { continue }
            var entry = taken[insulin] ?? OutboundApiInsulin(slug: slug(of: insulin))
            if entry.lastDate.map({ dose.date > $0 }) ?? true {
                entry.lastDate = dose.date
                entry.lastUnits = dose.amount
                entry.minutesAgo = max(Int(now.timeIntervalSince(dose.date) / 60), 0)
            }
            if dose.date >= dayStart { entry.today += dose.amount }
            taken[insulin] = entry
        }
        return InsulinProfile.allCases.map { insulin in
            var entry = taken[insulin] ?? OutboundApiInsulin(slug: slug(of: insulin))
            entry.iob = onBoard[insulin] ?? 0
            return entry
        }
    }

    /// The placeholder values: the dose ones stay empty without a dose, the totals read 0.
    static func values(_ insulins: [OutboundApiInsulin], formatTime: (Date) -> String) -> [String: String] {
        var values: [String: String] = [:]
        for insulin in insulins {
            values[insulin.slug] = insulin.lastUnits.map { formatUnits($0) } ?? ""
            values[insulin.slug + "_time"] = insulin.lastDate.map { formatTime($0) } ?? ""
            values[insulin.slug + "_ago"] = insulin.minutesAgo.map { String($0) } ?? ""
            values[insulin.slug + "_iob"] = formatUnits(insulin.iob)
            values[insulin.slug + "_today"] = formatUnits(insulin.today)
        }
        return values
    }

    /// Whole units stay whole ("12"), others keep at most two decimals without trailing zeros.
    static func formatUnits(_ units: Double) -> String {
        guard units.isFinite else { return "0" }
        var text = String(format: "%.2f", (units * 100).rounded() / 100)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }
}

// MARK: - Template

enum OutboundApiTemplate {
    /// The placeholders a template understands, as shown in the settings. Each insulin adds its own
    /// (`OutboundApiInsulinTokens`), and `{journal_iob}` / `{journal_cob}` are JugglucoNG's other names
    /// of `{iob}` and `{cob}`.
    static let tokenNames = [
        "value", "unit", "mgdl", "mmol", "trend", "trend_arrow", "rate_mgdl", "rate_mmol",
        "raw", "raw_mgdl", "raw_mmol", "iob", "cob", "temp", "battery",
        "status", "status_emoji", "time", "timestamp", "sensor", "event_id", "recipient", "test", "message"
    ]

    /// The placeholders that need the treatments to be read.
    static let treatmentNames: Set<String> = ["iob", "cob", "journal_iob", "journal_cob"]

    /// The names of the `{name}` placeholders a template uses, read as `render` reads them.
    static func placeholderNames(in template: String) -> Set<String> {
        let characters = Array(template)
        var names: Set<String> = []
        var index = 0
        while index < characters.count {
            if characters[index] == "{", let close = closingBrace(in: characters, after: index) {
                names.insert(String(characters[(index + 1)..<close]))
                index = close + 1
                continue
            }
            index += 1
        }
        return names
    }

    /// An IOB or COB state as a number: the amount while it is current, nil when the app cannot tell.
    /// - Parameter emptyIsZero: whether an empty treatment log means that nothing is on board; a
    ///   follower that imports no treatments does not know.
    static func amount(of state: TherapyMetricState, at date: Date, emptyIsZero: Bool) -> Double? {
        if state.reason == .noTreatments { return emptyIsZero ? 0 : nil }
        return state.value(at: date)
    }

    /// `{battery}`: the percentage, or the voltage a Dexcom transmitter reports (in units of 10 mV).
    static func batteryText(_ battery: TransmitterBatteryInfo?) -> String {
        switch battery {
        case .percentage(let percentage)? where (0...100).contains(percentage):
            return "\(percentage)%"
        case .dexcom(_, let voltageA, _, _, _, _)? where voltageA > 0:
            return number(Double(voltageA) / 100, decimals: 3) + " V"
        default:
            return ""
        }
    }

    /// Replaces every `{name}` that has a value; an unknown `{name}` stays as written. Values are
    /// inserted once and never scanned again. `escapeJSON` makes a value safe inside a JSON string.
    static func render(_ template: String, values: [String: String], escapeJSON: Bool = false) -> String {
        let characters = Array(template)
        var output = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "{", let close = closingBrace(in: characters, after: index) {
                let name = String(characters[(index + 1)..<close])
                if let value = values[name] {
                    output += escapeJSON ? jsonEscaped(value) : value
                    index = close + 1
                    continue
                }
            }
            output.append(character)
            index += 1
        }
        return output
    }

    /// The index of the `}` ending a placeholder that starts at `open`: the name between them is
    /// not empty and holds no brace or whitespace (JugglucoNG `PLACEHOLDER`).
    private static func closingBrace(in characters: [Character], after open: Int) -> Int? {
        var index = open + 1
        while index < characters.count {
            let character = characters[index]
            if character == "}" { return index > open + 1 ? index : nil }
            if character == "{" || character.isWhitespace { return nil }
            index += 1
        }
        return nil
    }

    /// The text escaped for the inside of a JSON string (no surrounding quotes).
    static func jsonEscaped(_ value: String) -> String {
        var output = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "\u{08}": output += "\\b"
            case "\u{0C}": output += "\\f"
            default:
                if scalar.value < 0x20 {
                    output += String(format: "\\u%04x", scalar.value)
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output
    }

    /// A number with a fixed number of decimals and a dot, without a minus sign on a zero.
    static func number(_ value: Double, decimals: Int) -> String {
        guard value.isFinite else { return "" }
        let text = String(format: "%.\(decimals)f", value)
        if text.hasPrefix("-"), let parsed = Double(text), parsed == 0 { return String(text.dropFirst()) }
        return text
    }

    /// The value of every placeholder for one reading and one recipient.
    static func values(reading: OutboundApiReading, recipient: String, lowMgdl: Int, highMgdl: Int,
                       formatTime: (Date) -> String,
                       formatClock: (Date) -> String = { OutboundApiFormatting.clock($0) }) -> [String: String] {
        let status = OutboundApiTrigger.status(lowMgdl: lowMgdl, highMgdl: highMgdl, mgdl: reading.roundedMgdl)
        var values = OutboundApiInsulinTokens.values(reading.extras.insulins, formatTime: formatClock)
        if let raw = reading.rawMgdl {
            let rawMmol = raw * ConstantsBloodGlucose.mgDlToMmoll
            values["raw"] = reading.isMmol ? number(rawMmol, decimals: 1) : String(Int(raw.rounded()))
            values["raw_mgdl"] = String(Int(raw.rounded()))
            values["raw_mmol"] = number(rawMmol, decimals: 2)
        } else {
            values["raw"] = ""
            values["raw_mgdl"] = ""
            values["raw_mmol"] = ""
        }
        values["iob"] = reading.extras.iob.map { number($0, decimals: 2) } ?? ""
        values["cob"] = reading.extras.cob.map { number($0, decimals: 1) } ?? ""
        values["journal_iob"] = values["iob"]
        values["journal_cob"] = values["cob"]
        values["temp"] = reading.extras.temperatureC.map { number($0, decimals: 1) } ?? ""
        values["battery"] = batteryText(reading.extras.battery)
        values["value"] = reading.isMmol ? number(reading.mmol, decimals: 1) : String(reading.roundedMgdl)
        values["unit"] = reading.isMmol ? "mmol/L" : "mg/dL"
        values["mgdl"] = String(reading.roundedMgdl)
        values["mmol"] = number(reading.mmol, decimals: 2)
        values["trend"] = reading.trendName
        values["trend_arrow"] = reading.trendArrow
        if let slope = reading.slopeMgdlPerMinute {
            values["rate_mgdl"] = number(slope, decimals: 1)
            values["rate_mmol"] = number(slope * ConstantsBloodGlucose.mgDlToMmoll, decimals: 3)
        } else {
            values["rate_mgdl"] = ""
            values["rate_mmol"] = ""
        }
        values["status"] = status.rawValue
        values["status_emoji"] = status.emoji
        values["time"] = formatTime(reading.timestamp)
        values["timestamp"] = String(reading.timeMillis)
        values["sensor"] = reading.sensorId
        values["event_id"] = reading.eventId
        values["recipient"] = recipient
        values["test"] = reading.test ? "true" : "false"
        return values
    }
}

// MARK: - Trigger, interval and decision

enum OutboundApiTrigger {
    /// JugglucoNG `shouldSendForGlucose`. Both thresholds are inclusive.
    static func shouldSend(mode: OutboundApiTriggerMode, lowMgdl: Int, highMgdl: Int, mgdl: Int) -> Bool {
        guard mgdl > 0 else { return false }
        let low = min(max(lowMgdl, 1), 600)
        let high = min(max(highMgdl, 1), 600)
        switch mode {
        case .always: return true
        case .atOrBelow: return mgdl <= low
        case .atOrAbove: return mgdl >= high
        case .outsideRange: return mgdl <= low || mgdl >= high
        }
    }

    /// JugglucoNG `rangeStatus`: below the low threshold is low, above the high one is high.
    static func status(lowMgdl: Int, highMgdl: Int, mgdl: Int) -> OutboundApiStatus {
        guard mgdl > 0 else { return .inRange }
        let low = min(max(lowMgdl, 1), 600)
        let high = min(max(highMgdl, 1), 600)
        if mgdl < low { return .low }
        if mgdl > high { return .high }
        return .inRange
    }
}

enum OutboundApiGateResult: Equatable {
    case allowed
    case duplicate
    case tooSoon
}

enum OutboundApiIntervalGate {
    /// Readings of a sensor that reads every five minutes arrive a few seconds early or late; a
    /// five minute interval must not drop every second one.
    static let slackSeconds: TimeInterval = 10
    /// While power saving applies, a destination gets at most one reading per this many minutes.
    static let powerSavingMinutes = 5

    static func effectiveMinIntervalMinutes(configured: Int, powerSavingThrottle: Bool) -> Int {
        let base = max(configured, 0)
        return powerSavingThrottle ? max(base, powerSavingMinutes) : base
    }

    /// JugglucoNG `shouldQueue`, on the time of the reading instead of the time it arrived.
    static func check(eventId: String, lastEventId: String, readingDate: Date, lastQueuedReadingDate: Date?,
                      minIntervalMinutes: Int) -> OutboundApiGateResult {
        if eventId == lastEventId { return .duplicate }
        guard minIntervalMinutes > 0, let last = lastQueuedReadingDate else { return .allowed }
        let required = TimeInterval(minIntervalMinutes) * 60 - slackSeconds
        return readingDate.timeIntervalSince(last) >= required ? .allowed : .tooSoon
    }
}

enum OutboundApiSkipReason: Equatable {
    case invalidReading
    case oldReading
    case trigger
    case duplicate
    case interval
}

enum OutboundApiDecision: Equatable {
    case send
    case skip(OutboundApiSkipReason)
}

enum OutboundApiPlanner {
    /// Whether a reading goes to a destination now: a usable and recent reading, the trigger, then
    /// the interval gate (JugglucoNG order).
    static func decide(destination: OutboundApiDestination, state: OutboundApiDestinationState, reading: OutboundApiReading,
                       now: Date, powerSavingThrottle: Bool) -> OutboundApiDecision {
        let mgdl = reading.roundedMgdl
        guard mgdl > 0 else { return .skip(.invalidReading) }
        guard now.timeIntervalSince(reading.timestamp) <= OutboundApiDefaults.maxReadingAge else { return .skip(.oldReading) }
        guard OutboundApiTrigger.shouldSend(mode: destination.triggerMode, lowMgdl: destination.triggerLowMgdl,
                                            highMgdl: destination.triggerHighMgdl, mgdl: mgdl) else { return .skip(.trigger) }
        let interval = OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: destination.minIntervalMinutes,
                                                                          powerSavingThrottle: powerSavingThrottle)
        switch OutboundApiIntervalGate.check(eventId: reading.eventId, lastEventId: state.lastQueuedEventId,
                                             readingDate: reading.timestamp, lastQueuedReadingDate: state.lastQueuedReadingAt,
                                             minIntervalMinutes: interval) {
        case .allowed: return .send
        case .duplicate: return .skip(.duplicate)
        case .tooSoon: return .skip(.interval)
        }
    }
}

// MARK: - Telegram message editing and the gap notice

enum OutboundApiBubbleAction: Equatable {
    /// The last message already shows this value: send nothing.
    case suppress(messageId: Int64)
    case edit(messageId: Int64)
    case send
}

enum OutboundApiGapKind: Equatable {
    case stale
    case missed
}

enum OutboundApiBubblePlanner {
    /// JugglucoNG `sendTelegram`: inside the refresh window the last message is edited, or left
    /// alone when the value changed by less than `suppressBelowMgdl`. A test is never suppressed.
    static func plan(refreshEnabled: Bool, windowMinutes: Int, suppressBelowMgdl: Int, bubble: OutboundApiBubble?,
                     mgdl: Int, isTest: Bool, now: Date) -> OutboundApiBubbleAction {
        guard refreshEnabled, let bubble = bubble, bubble.messageId > 0 else { return .send }
        let window = TimeInterval(min(max(windowMinutes, 1), 60) * 60)
        guard now.timeIntervalSince(bubble.sentAt) <= window else { return .send }
        let threshold = min(max(suppressBelowMgdl, 0), 100)
        if !isTest, threshold > 0, abs(mgdl - bubble.mgdl) < threshold { return .suppress(messageId: bubble.messageId) }
        return .edit(messageId: bubble.messageId)
    }

    /// JugglucoNG posts "stale" and "missed" from a timer. iOS has none, so the silence is
    /// noticed when the next reading arrives: `previousSeenAt` is when the one before it did.
    static func gapNotice(enabled: Bool, staleMinutes: Int, missedMinutes: Int, hasBubble: Bool,
                          previousSeenAt: Date?, now: Date) -> OutboundApiGapKind? {
        guard enabled, hasBubble, let previous = previousSeenAt else { return nil }
        let stale = min(max(staleMinutes, 1), 120)
        let missed = min(max(missedMinutes, stale + 1), 240)
        let gap = now.timeIntervalSince(previous)
        if gap >= TimeInterval(missed * 60) { return .missed }
        if gap >= TimeInterval(stale * 60) { return .stale }
        return nil
    }
}

// MARK: - Validation

enum OutboundApiConfigIssue: Equatable {
    case missingToken
    case invalidToken
    case missingChatId
    case invalidChatId
    case missingURL
    case invalidURL
    case missingDatabase
}

enum OutboundApiValidation {
    /// The token as the Bot API wants it: trimmed, without a leading "bot".
    static func normalizedTelegramToken(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("bot") ? String(trimmed.dropFirst(3)) : trimmed
    }

    /// `<bot id>:<secret>`. Anything else could change the path of the request URL.
    static func isTelegramToken(_ token: String) -> Bool {
        let parts = token.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        let digits = Set("0123456789")
        let secret = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        return parts[0].allSatisfy { digits.contains($0) } && parts[1].allSatisfy { secret.contains($0) }
    }

    /// A numeric chat id (negative for groups and channels) or an @channel name.
    static func isTelegramRecipient(_ recipient: String) -> Bool {
        let digits = Set("0123456789")
        if recipient.hasPrefix("@") {
            let name = recipient.dropFirst()
            let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_")
            return !name.isEmpty && name.allSatisfy { allowed.contains($0) }
        }
        let number = recipient.hasPrefix("-") ? recipient.dropFirst() : Substring(recipient)
        return !number.isEmpty && number.allSatisfy { digits.contains($0) }
    }

    static func webhookURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// What is wrong with a destination, nil when it can send.
    static func issue(for destination: OutboundApiDestination, secrets: OutboundApiSecrets) -> OutboundApiConfigIssue? {
        switch destination.preset {
        case .telegramBot:
            let token = normalizedTelegramToken(secrets.token)
            if token.isEmpty { return .missingToken }
            if !isTelegramToken(token) { return .invalidToken }
            let recipients = destination.recipients
            if recipients.isEmpty { return .missingChatId }
            if !recipients.allSatisfy({ isTelegramRecipient($0) }) { return .invalidChatId }
            return nil
        case .customJSON:
            if secrets.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingURL }
            return webhookURL(secrets.url) == nil ? .invalidURL : nil
        case .influxDB:
            if secrets.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingURL }
            if webhookURL(secrets.url) == nil { return .invalidURL }
            return destination.influxDatabase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .missingDatabase : nil
        }
    }

    /// The trigger thresholds are stored in mg/dL and edited in the user's unit.
    static func displayThreshold(mgdl: Int, isMmol: Bool) -> Double {
        isMmol ? (Double(mgdl) * ConstantsBloodGlucose.mgDlToMmoll * 10).rounded() / 10 : Double(mgdl)
    }

    static func thresholdMgdl(display: Double, isMmol: Bool) -> Int {
        isMmol ? Int((display / ConstantsBloodGlucose.mgDlToMmoll).rounded()) : Int(display.rounded())
    }
}

// MARK: - Requests and responses

enum OutboundApiRequestBuilder {
    static var userAgent: String { ConstantsHomeView.applicationName + " outbound API" }

    /// `https://api.telegram.org/bot{token}/{method}`, nil for a token that is not one.
    static func telegramURL(token: String, method: String) -> URL? {
        let normalized = OutboundApiValidation.normalizedTelegramToken(token)
        guard OutboundApiValidation.isTelegramToken(normalized) else { return nil }
        return URL(string: "https://api.telegram.org/bot" + normalized + "/" + method)
    }

    static func telegramRequest(method: String, token: String, payload: [String: Any]) -> URLRequest? {
        guard let url = telegramURL(token: token, method: method) else { return nil }
        var body = payload
        if let text = body["text"] as? String, text.count > OutboundApiDefaults.telegramTextLimit {
            body["text"] = String(text.prefix(OutboundApiDefaults.telegramTextLimit))
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        return jsonRequest(url: url, headers: "", body: data)
    }

    static func webhookRequest(url: URL, headers: String, body: Data) -> URLRequest {
        jsonRequest(url: url, headers: headers, body: body)
    }

    /// An InfluxDB write: line protocol as the body, HTTP Basic authentication when a user name is set,
    /// then the configured headers (an `Authorization: Token ...` header wins over the Basic one).
    static func influxRequest(url: URL, username: String, password: String, headers: String, body: Data) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.httpBody = body
        request.setValue("text/plain; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let authorization = OutboundApiInflux.basicAuthorization(username: username, password: password) {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        for header in parseHeaders(headers) {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        return request
    }

    private static func jsonRequest(url: URL, headers: String, body: Data) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.httpBody = body
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for header in parseHeaders(headers) {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        return request
    }

    /// `Name: value` per line. A line without a name or a value is skipped, and Content-Type
    /// cannot be changed (JugglucoNG `applyHeaders`).
    static func parseHeaders(_ raw: String) -> [(name: String, value: String)] {
        var headers: [(name: String, value: String)] = []
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let separator = trimmed.firstIndex(of: ":"), separator != trimmed.startIndex else { continue }
            let name = trimmed[..<separator].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.isEmpty, name.allSatisfy({ allowed.contains($0) }) else { continue }
            if name.lowercased() == "content-type" { continue }
            headers.append((name: name, value: value))
        }
        return headers
    }

    /// The body a webhook gets when it has no body template (the JugglucoNG fields that this app
    /// has, under its own schema name).
    static func standardBody(destination: OutboundApiDestination, reading: OutboundApiReading, message: String,
                             status: OutboundApiStatus) -> Data {
        let displayValue: String = reading.isMmol ? OutboundApiTemplate.number(reading.mmol, decimals: 1) : String(reading.roundedMgdl)
        let displayUnit: String = reading.isMmol ? "mmol/L" : "mg/dL"
        let glucoseMmol: Double = Double(OutboundApiTemplate.number(reading.mmol, decimals: 2)) ?? 0
        var body: [String: Any] = [:]
        body["schema"] = "xdrip.outbound.glucose.v1"
        body["type"] = "glucose"
        body["destination_id"] = destination.id
        body["destination_preset"] = destination.preset.rawValue
        body["event_id"] = reading.eventId
        body["test"] = reading.test
        body["app"] = ConstantsHomeView.applicationName
        body["sensor_id"] = reading.sensorId
        body["timestamp"] = reading.timeMillis
        body["glucose_mgdl"] = reading.roundedMgdl
        body["glucose_mmol"] = glucoseMmol
        body["display_value"] = displayValue
        body["display_unit"] = displayUnit
        body["trend"] = reading.trendName
        body["trend_arrow"] = reading.trendArrow
        body["status"] = status.rawValue
        body["message"] = message
        if let slope = reading.slopeMgdlPerMinute, slope.isFinite {
            body["rate_mgdl_per_min"] = slope
            body["rate_mmol_per_min"] = slope * ConstantsBloodGlucose.mgDlToMmoll
        }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

extension OutboundApiRequestBuilder {
    /// The body a webhook gets for an alarm escalation, schema `xdrip.outbound.escalation.v1`. A body
    /// template is for readings and does not apply here.
    static func escalationBody(destination: OutboundApiDestination, escalation: OutboundApiEscalation) -> Data {
        func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
        var body: [String: Any] = [:]
        body["schema"] = "xdrip.outbound.escalation.v1"
        body["type"] = "escalation"
        body["destination_id"] = destination.id
        body["destination_preset"] = destination.preset.rawValue
        body["event_id"] = escalation.eventId
        body["test"] = escalation.test
        body["app"] = ConstantsHomeView.applicationName
        body["reason"] = escalation.reason.rawValue
        body["user_name"] = escalation.userName
        body["timestamp"] = millis(escalation.createdAt)
        body["unacknowledged_seconds"] = escalation.unacknowledgedSeconds
        if let started = escalation.startedAt { body["started_at"] = millis(started) }
        body["message"] = escalation.message
        if let reading = escalation.reading {
            body["sensor_id"] = reading.sensorId
            body["reading_timestamp"] = reading.timeMillis
            body["glucose_mgdl"] = reading.roundedMgdl
            body["glucose_mmol"] = Double(OutboundApiTemplate.number(reading.mmol, decimals: 2)) ?? 0
            body["display_value"] = reading.isMmol ? OutboundApiTemplate.number(reading.mmol, decimals: 1) : String(reading.roundedMgdl)
            body["display_unit"] = reading.isMmol ? "mmol/L" : "mg/dL"
            body["trend"] = reading.trendName
            body["trend_arrow"] = reading.trendArrow
        }
        if let location = escalation.location {
            body["latitude"] = location.latitude
            body["longitude"] = location.longitude
            if let accuracy = location.accuracy, accuracy >= 0, accuracy.isFinite { body["accuracy_m"] = accuracy }
            body["location_timestamp"] = millis(location.date)
            body["map_url"] = location.mapURL
            if let address = location.address, !address.isEmpty { body["address"] = address }
        }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

struct OutboundApiResponse: Equatable {
    var code: Int
    var ok: Bool
    var retryable: Bool
    var error: String?
    var messageId: Int64?
}

enum OutboundApiResponseParser {
    /// JugglucoNG `executePostOnce` with `parseTelegramError` / `parseTelegramMessageId`: a body
    /// with `"ok": false` is an error whatever the status code says.
    static func telegram(statusCode: Int, body: Data) -> OutboundApiResponse {
        let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        if let root = root, let ok = root["ok"] as? Bool, !ok {
            let apiCode = (root["error_code"] as? Int).flatMap { $0 != 0 ? $0 : nil }
            let description = (root["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Telegram API error"
            let code = apiCode ?? statusCode
            let retryableCodes = [429, 500, 502, 503]
            return OutboundApiResponse(code: code, ok: false,
                                       retryable: retryableCodes.contains(apiCode ?? 0) || code == 429 || code >= 500,
                                       error: description, messageId: nil)
        }
        let ok = (200...299).contains(statusCode)
        var messageId: Int64?
        if ok, let result = root?["result"] as? [String: Any], let id = (result["message_id"] as? NSNumber)?.int64Value, id > 0 {
            messageId = id
        }
        return OutboundApiResponse(code: statusCode, ok: ok, retryable: statusCode == 429 || statusCode >= 500,
                                   error: ok ? nil : errorText(body: body, statusCode: statusCode), messageId: messageId)
    }

    static func webhook(statusCode: Int, body: Data) -> OutboundApiResponse {
        let ok = (200...299).contains(statusCode)
        return OutboundApiResponse(code: statusCode, ok: ok, retryable: statusCode == 429 || statusCode >= 500,
                                   error: ok ? nil : errorText(body: body, statusCode: statusCode), messageId: nil)
    }

    /// InfluxDB answers 204 to a write and `{"error": "..."}` to a refused one (a partial write,
    /// an unknown database, a failed login).
    static func influx(statusCode: Int, body: Data) -> OutboundApiResponse {
        let ok = (200...299).contains(statusCode)
        var error: String?
        if !ok {
            if let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
               let text = (root["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                error = String(text.prefix(500))
            } else {
                error = errorText(body: body, statusCode: statusCode)
            }
        }
        return OutboundApiResponse(code: statusCode, ok: ok, retryable: statusCode == 429 || statusCode >= 500,
                                   error: error, messageId: nil)
    }

    private static func errorText(body: Data, statusCode: Int) -> String {
        let text = String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "HTTP " + String(statusCode) : String(text.prefix(500))
    }
}

enum OutboundApiRedactor {
    /// Hides every secret in a text that is stored or shown (an error text can echo a URL).
    static func redact(_ text: String, secrets: [String]) -> String {
        var result = text
        for secret in secrets.sorted(by: { $0.count > $1.count }) where secret.count >= 4 {
            result = result.replacingOccurrences(of: secret, with: "***")
        }
        return result
    }

    /// Everything of a destination that must never reach a stored or shown text: the token, the URL
    /// and the value of every configured header (an error body can echo any of them). A header value
    /// such as `Bearer abc` is hidden whole and also by its last word, which is the token itself.
    static func hiddenValues(for secrets: OutboundApiSecrets) -> [String] {
        var hidden = [secrets.token, OutboundApiValidation.normalizedTelegramToken(secrets.token), secrets.url,
                      secrets.username, secrets.password]
        for header in OutboundApiRequestBuilder.parseHeaders(secrets.headers) {
            hidden.append(header.value)
            if let lastWord = header.value.split(whereSeparator: { $0 == " " || $0 == "\t" }).last {
                hidden.append(String(lastWord))
            }
        }
        return hidden
    }
}

// MARK: - InfluxDB

/// A fingerstick with the calibration made from it, for the InfluxDB `meter` and `calibration`
/// measurements (xDrip+ `createMeterPoint` / `createCalibrationPoint`).
struct OutboundApiInfluxCalibration: Equatable {
    var timestamp: Date
    /// The fingerstick value in mg/dL.
    var bg: Double
    /// xDrip's own slope and intercept; both are zero for a row that carries no curve.
    var slope: Double
    var intercept: Double
    var deviceName: String

    var timeMillis: Int64 { Int64((timestamp.timeIntervalSince1970 * 1000).rounded()) }
}

/// What one InfluxDB write carries: readings and calibrations, both oldest first.
struct OutboundApiInfluxBatch: Equatable {
    var readings: [OutboundApiReading]
    var calibrations: [OutboundApiInfluxCalibration]
}

/// Line protocol and request helpers of the InfluxDB destination. A port of the xDrip+
/// `InfluxDBUploader`: the same measurements (`glucose`, `meter`, `calibration`), field names, tags and
/// field types, so an existing xDrip+ database and its dashboards keep working (a field written as
/// an integer must stay an integer, InfluxDB refuses a point that changes a field's type).
enum OutboundApiInflux {
    /// Control characters become spaces, a backslash a slash, and a comma, an equals sign or a space
    /// is escaped (tag keys and values, field keys).
    static func escaped(_ text: String) -> String {
        var output = ""
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 {
                output += "\\ "
            } else if scalar == "\\" {
                output += "/"
            } else if scalar == "," || scalar == "=" || scalar == " " {
                output += "\\"
                output.unicodeScalars.append(scalar)
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    /// A string field value: in double quotes, with a quote and a backslash escaped.
    static func quoted(_ text: String) -> String {
        let body = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"" + body + "\""
    }

    /// A float field value: fixed decimals, trailing zeros dropped but one digit kept, so that the
    /// value is never written as an integer; nil for a value that is not finite.
    static func float(_ value: Double, decimals: Int) -> String? {
        guard value.isFinite else { return nil }
        var text = String(format: "%.\(decimals)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.append("0") }
        }
        return text == "-0.0" ? "0.0" : text
    }

    /// The Nightscout trend name, `NONE` when the trend is unknown (as Nightscout and xDrip+ write it).
    static func direction(of reading: OutboundApiReading) -> String {
        let name = OutboundApiTrend.knownName(reading.trendName)
        return name.isEmpty ? "NONE" : name
    }

    /// xDrip+ tags a meter or calibration point with `xDrip-<collection method>`.
    static func deviceTag(_ deviceName: String) -> String {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "xDrip-" + (trimmed.isEmpty ? "iOS" : trimmed)
    }

    /// `glucose` point (xDrip+ `createGlucosePoint`): floats `value_mmol`, `value_mgdl`, `filtered`,
    /// `unfiltered`, `delta` (change per 5 minutes), integers `rssi` (100) and `noise` (1), string
    /// `direction`. `filtered` and `unfiltered` are the raw value times 1000 and are left out when
    /// the reading has none, `delta` when it has no slope. Time in milliseconds.
    static func glucoseLine(_ reading: OutboundApiReading) -> String? {
        guard reading.mgdl.isFinite, reading.mgdl > 0,
              let mmol = float(reading.mmol, decimals: 3), let mgdl = float(reading.mgdl, decimals: 2) else { return nil }
        var fields: [String] = ["value_mmol=\(mmol)", "value_mgdl=\(mgdl)", "direction=\(quoted(direction(of: reading)))"]
        if let raw = reading.rawScaled, let text = float(raw, decimals: 1) {
            fields.append("filtered=\(text)")
            fields.append("unfiltered=\(text)")
        }
        fields.append("rssi=100i")
        fields.append("noise=1i")
        if let slope = reading.slopeMgdlPerMinute, let delta = float(slope * 5, decimals: 3) {
            fields.append("delta=\(delta)")
        }
        return "glucose \(fields.joined(separator: ",")) \(reading.timeMillis)"
    }

    /// `meter` point (xDrip+ `createMeterPoint`): the fingerstick value `mbg` in mg/dL.
    static func meterLine(_ item: OutboundApiInfluxCalibration) -> String? {
        guard item.bg > 0, let value = float(item.bg, decimals: 2) else { return nil }
        let device = escaped(deviceTag(item.deviceName))
        return "meter,device=\(device),type=mbg mbg=\(value) \(item.timeMillis)"
    }

    /// `calibration` point (xDrip+ `createCalibrationPoint`, the same slope and intercept that the
    /// Nightscout `cal` record carries); a row with no curve (slope 0) gets none, as in xDrip+.
    static func calibrationLine(_ item: OutboundApiInfluxCalibration) -> String? {
        guard item.slope != 0, item.slope.isFinite, item.intercept.isFinite,
              let slope = float(1000 / item.slope, decimals: 6),
              let intercept = float(-(item.intercept * 1000) / item.slope, decimals: 6) else { return nil }
        let device = escaped(deviceTag(item.deviceName))
        return "calibration,device=\(device),type=cal slope=\(slope),intercept=\(intercept),scale=1i \(item.timeMillis)"
    }

    /// Readings first, then the meter values, then the calibrations (xDrip+ order).
    static func lines(readings: [OutboundApiReading], calibrations: [OutboundApiInfluxCalibration]) -> [String] {
        var output: [String] = readings.compactMap { glucoseLine($0) }
        output.append(contentsOf: calibrations.compactMap { meterLine($0) })
        output.append(contentsOf: calibrations.compactMap { calibrationLine($0) })
        return output
    }

    static func body(readings: [OutboundApiReading], calibrations: [OutboundApiInfluxCalibration]) -> Data {
        Data(lines(readings: readings, calibrations: calibrations).joined(separator: "\n").utf8)
    }

    private static let queryAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func queryEncoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? ""
    }

    /// `<server address>/write?db=<database>[&rp=<policy>]&precision=ms`. A path in the server address
    /// is kept (a server behind a reverse proxy, as xDrip+ does), a trailing `/write` is not doubled.
    static func writeURL(base raw: String, database: String, retentionPolicy: String) -> URL? {
        guard let base = OutboundApiValidation.webhookURL(raw),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        let name = database.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/write") { path.removeLast("/write".count) }
        components.path = path + "/write"
        var query = "db=" + queryEncoded(name)
        let policy = retentionPolicy.trimmingCharacters(in: .whitespacesAndNewlines)
        if !policy.isEmpty { query += "&rp=" + queryEncoded(policy) }
        query += "&precision=ms"
        components.percentEncodedQuery = query
        components.fragment = nil
        return components.url
    }

    /// HTTP Basic credentials, nil without a user name.
    static func basicAuthorization(username: String, password: String) -> String? {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else { return nil }
        return "Basic " + Data((user + ":" + password).utf8).base64EncodedString()
    }

    /// Whether the readings of a write are done with: accepted, or refused with 400 (a point that
    /// cannot be written, such as a field type conflict, would fail again). Every other answer
    /// (login, missing database, rate limit, server error, no connection) keeps them for the next write.
    static func writeIsFinished(code: Int, ok: Bool) -> Bool {
        ok || code == 400
    }
}

enum OutboundApiInfluxBatchPlanner {
    /// The readings one write carries, oldest first. The newest reading was already approved by the
    /// planner and is always included. Earlier readings (newest first or not) are the ones after
    /// `cursor`, the newest reading that was written, within the backfill window, that pass the
    /// destination's trigger and, thinned by its interval, are at least that far apart. Without a
    /// cursor nothing earlier is sent: the first write is the newest reading only. At most
    /// `influxMaxReadings` are kept, the newest ones.
    static func select(newest: OutboundApiReading, earlier: [OutboundApiReading], destination: OutboundApiDestination,
                       cursor: Date?, now: Date, powerSavingThrottle: Bool) -> [OutboundApiReading] {
        var selected: [OutboundApiReading] = []
        if let cursor = cursor {
            let start = max(cursor, now.addingTimeInterval(-OutboundApiDefaults.influxBackfillWindow))
            let minutes = OutboundApiIntervalGate.effectiveMinIntervalMinutes(configured: destination.minIntervalMinutes,
                                                                               powerSavingThrottle: powerSavingThrottle)
            let spacing = TimeInterval(minutes) * 60 - OutboundApiIntervalGate.slackSeconds
            var lastKept = cursor
            var seen: Set<Int64> = [newest.timeMillis]
            for reading in earlier.sorted(by: { $0.timestamp < $1.timestamp }) {
                guard reading.timestamp > start, reading.timestamp < newest.timestamp, reading.roundedMgdl > 0,
                      seen.insert(reading.timeMillis).inserted else { continue }
                guard OutboundApiTrigger.shouldSend(mode: destination.triggerMode, lowMgdl: destination.triggerLowMgdl,
                                                    highMgdl: destination.triggerHighMgdl, mgdl: reading.roundedMgdl) else { continue }
                if minutes > 0, reading.timestamp.timeIntervalSince(lastKept) < spacing { continue }
                selected.append(reading)
                lastKept = reading.timestamp
            }
        }
        selected.append(newest)
        if selected.count > OutboundApiDefaults.influxMaxReadings {
            selected = Array(selected.suffix(OutboundApiDefaults.influxMaxReadings))
        }
        return selected
    }
}

// MARK: - Secrets

protocol OutboundApiSecretStoring: AnyObject {
    func load(id: String) -> OutboundApiSecrets
    @discardableResult func save(_ secrets: OutboundApiSecrets, id: String) -> Bool
    func delete(id: String)
}

/// One generic-password Keychain item per destination, after first unlock and this device only,
/// so a Bluetooth wake with the phone locked can still send.
final class OutboundApiKeychainSecretStore: OutboundApiSecretStoring {
    private let service: String

    init(service: String = ConstantsHomeView.applicationName + ".outbound") {
        self.service = service
    }

    func load(id: String) -> OutboundApiSecrets {
        var query = baseQuery(id: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let secrets = try? JSONDecoder().decode(OutboundApiSecrets.self, from: data) else { return OutboundApiSecrets() }
        return secrets
    }

    @discardableResult
    func save(_ secrets: OutboundApiSecrets, id: String) -> Bool {
        guard let data = try? JSONEncoder().encode(secrets) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let query = baseQuery(id: id)
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            attributes.forEach { item[$0.key] = $0.value }
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func delete(id: String) {
        SecItemDelete(baseQuery(id: id) as CFDictionary)
    }

    private func baseQuery(id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }
}

/// Keeps secrets in memory only, for tests.
final class OutboundApiMemorySecretStore: OutboundApiSecretStoring {
    private let lock = NSLock()
    private var items: [String: OutboundApiSecrets] = [:]

    func load(id: String) -> OutboundApiSecrets {
        lock.lock()
        defer { lock.unlock() }
        return items[id] ?? OutboundApiSecrets()
    }

    @discardableResult
    func save(_ secrets: OutboundApiSecrets, id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        items[id] = secrets
        return true
    }

    func delete(id: String) {
        lock.lock()
        defer { lock.unlock() }
        items[id] = nil
    }
}

// MARK: - Store

/// The destinations, their secrets and what each has done. Safe to use from any thread.
final class OutboundApiStore {
    static let shared = OutboundApiStore()
    static let destinationsKey = "outboundApiDestinations"
    static let stateKey = "outboundApiState"

    private let defaults: UserDefaults
    private let secretStore: OutboundApiSecretStoring
    private let lock = NSLock()
    private var cachedDestinations: [OutboundApiDestination]?
    private var cachedState: [String: OutboundApiDestinationState]?
    private var cachedSecrets: [String: OutboundApiSecrets] = [:]

    init(defaults: UserDefaults = .standard, secretStore: OutboundApiSecretStoring = OutboundApiKeychainSecretStore()) {
        self.defaults = defaults
        self.secretStore = secretStore
    }

    var destinations: [OutboundApiDestination] {
        lock.lock()
        defer { lock.unlock() }
        return loadDestinations()
    }

    func destination(id: String) -> OutboundApiDestination? {
        destinations.first { $0.id == id }
    }

    func secrets(id: String) -> OutboundApiSecrets {
        lock.lock()
        defer { lock.unlock() }
        return loadSecrets(id: id)
    }

    /// Adds or replaces a destination, and its secrets when given. Nothing is written when
    /// nothing changed.
    func upsert(_ destination: OutboundApiDestination, secrets: OutboundApiSecrets? = nil) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadDestinations()
        if let index = list.firstIndex(where: { $0.id == destination.id }) {
            if list[index] != destination {
                list[index] = destination
                saveDestinations(list)
            }
        } else {
            list.append(destination)
            saveDestinations(list)
        }
        if let secrets = secrets, loadSecrets(id: destination.id) != secrets {
            secretStore.save(secrets, id: destination.id)
            cachedSecrets[destination.id] = secrets
        }
    }

    func remove(id: String) {
        lock.lock()
        defer { lock.unlock() }
        saveDestinations(loadDestinations().filter { $0.id != id })
        var states = loadStates()
        states[id] = nil
        saveStates(states)
        secretStore.delete(id: id)
        cachedSecrets[id] = nil
    }

    func state(id: String) -> OutboundApiDestinationState {
        lock.lock()
        defer { lock.unlock() }
        return loadStates()[id] ?? OutboundApiDestinationState()
    }

    func updateState(id: String, _ change: (inout OutboundApiDestinationState) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var states = loadStates()
        var state = states[id] ?? OutboundApiDestinationState()
        change(&state)
        states[id] = state
        saveStates(states)
    }

    /// The destinations that are on and complete.
    func readyDestinations() -> [(destination: OutboundApiDestination, secrets: OutboundApiSecrets)] {
        lock.lock()
        defer { lock.unlock() }
        var ready: [(destination: OutboundApiDestination, secrets: OutboundApiSecrets)] = []
        for destination in loadDestinations() where destination.enabled {
            let secrets = loadSecrets(id: destination.id)
            if OutboundApiValidation.issue(for: destination, secrets: secrets) == nil {
                ready.append((destination: destination, secrets: secrets))
            }
        }
        return ready
    }

    /// The destinations that get an alarm escalation and are complete. They need not be on for readings.
    func escalationDestinations() -> [(destination: OutboundApiDestination, secrets: OutboundApiSecrets)] {
        lock.lock()
        defer { lock.unlock() }
        var ready: [(destination: OutboundApiDestination, secrets: OutboundApiSecrets)] = []
        for destination in loadDestinations() where destination.receivesEscalations && destination.preset != .influxDB {
            let secrets = loadSecrets(id: destination.id)
            if OutboundApiValidation.issue(for: destination, secrets: secrets) == nil {
                ready.append((destination: destination, secrets: secrets))
            }
        }
        return ready
    }

    // The helpers below expect the lock to be held.

    private func loadDestinations() -> [OutboundApiDestination] {
        if let cached = cachedDestinations { return cached }
        var list: [OutboundApiDestination] = []
        if let data = defaults.data(forKey: Self.destinationsKey),
           let decoded = try? JSONDecoder().decode([OutboundApiDestination].self, from: data) {
            var seen = Set<String>()
            list = decoded.filter { seen.insert($0.id.lowercased()).inserted }
        }
        cachedDestinations = list
        return list
    }

    private func saveDestinations(_ list: [OutboundApiDestination]) {
        cachedDestinations = list
        defaults.set(try? JSONEncoder().encode(list), forKey: Self.destinationsKey)
    }

    private func loadStates() -> [String: OutboundApiDestinationState] {
        if let cached = cachedState { return cached }
        var states: [String: OutboundApiDestinationState] = [:]
        if let data = defaults.data(forKey: Self.stateKey),
           let decoded = try? JSONDecoder().decode([String: OutboundApiDestinationState].self, from: data) {
            states = decoded
        }
        cachedState = states
        return states
    }

    private func saveStates(_ states: [String: OutboundApiDestinationState]) {
        cachedState = states
        defaults.set(try? JSONEncoder().encode(states), forKey: Self.stateKey)
    }

    private func loadSecrets(id: String) -> OutboundApiSecrets {
        if let cached = cachedSecrets[id] { return cached }
        let loaded = secretStore.load(id: id)
        // An empty answer may be a Keychain that is not readable yet: ask again next time.
        if !loaded.isEmpty { cachedSecrets[id] = loaded }
        return loaded
    }
}

// MARK: - Sending

protocol OutboundApiTransport {
    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data)
}

struct OutboundApiURLSessionTransport: OutboundApiTransport {
    private let session: URLSession

    init(session: URLSession = OutboundApiURLSessionTransport.makeSession()) {
        self.session = session
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 45
        return URLSession(configuration: configuration)
    }

    func send(_ request: URLRequest) async throws -> (statusCode: Int, body: Data) {
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (statusCode: code, body: data)
    }
}

struct OutboundApiDeliveryResult: Equatable {
    var ok: Bool
    var code: Int
    var error: String?
    /// Nothing was sent: the last Telegram message already showed this value.
    var suppressed = false
}

/// Sends one reading to one destination and records what happened. A failed send is not retried:
/// the next reading is sent as usual.
final class OutboundApiDispatcher {
    private let store: OutboundApiStore
    private let transport: OutboundApiTransport

    init(store: OutboundApiStore, transport: OutboundApiTransport = OutboundApiURLSessionTransport()) {
        self.store = store
        self.transport = transport
    }

    /// `influx` is the batch an InfluxDB write carries; without it only `reading` is written.
    func deliver(destination: OutboundApiDestination, secrets: OutboundApiSecrets, reading: OutboundApiReading,
                 influx: OutboundApiInfluxBatch? = nil,
                 previousSeenAt: Date?, now: Date, formatTime: @escaping (Date) -> String) async -> OutboundApiDeliveryResult {
        let result: OutboundApiDeliveryResult
        switch destination.preset {
        case .telegramBot:
            var combined: OutboundApiDeliveryResult?
            for recipient in destination.recipients {
                let one = await deliverTelegram(destination: destination, token: secrets.token, recipient: recipient,
                                                reading: reading, previousSeenAt: previousSeenAt, now: now, formatTime: formatTime)
                if combined == nil || (combined?.ok == true && !one.ok) { combined = one }
            }
            result = combined ?? OutboundApiDeliveryResult(ok: false, code: -1,
                                                           error: OutboundApiTexts.text("issueMissingChatId", "Enter a chat ID."))
        case .customJSON:
            result = await deliverWebhook(destination: destination, secrets: secrets, reading: reading, now: now, formatTime: formatTime)
        case .influxDB:
            result = await deliverInflux(destination: destination, secrets: secrets, reading: reading, batch: influx)
        }
        record(result, destination: destination, secrets: secrets, now: now)
        return result
    }

    private func record(_ result: OutboundApiDeliveryResult, destination: OutboundApiDestination, secrets: OutboundApiSecrets, now: Date) {
        guard !result.suppressed else { return }
        let hidden = OutboundApiRedactor.hiddenValues(for: secrets)
        store.updateState(id: destination.id) { state in
            state.lastAttemptAt = now
            state.lastResponseCode = result.code
            if result.ok {
                state.lastSuccessAt = now
                state.lastError = nil
            } else {
                state.lastError = OutboundApiRedactor.redact(result.error ?? "", secrets: hidden)
            }
        }
    }

    // MARK: Telegram

    private func deliverTelegram(destination: OutboundApiDestination, token: String, recipient: String, reading: OutboundApiReading,
                                 previousSeenAt: Date?, now: Date, formatTime: @escaping (Date) -> String) async -> OutboundApiDeliveryResult {
        let bubble = store.state(id: destination.id).bubbles[recipient]
        var mayEdit = true
        if !reading.test, let since = previousSeenAt,
           let gap = OutboundApiBubblePlanner.gapNotice(enabled: destination.staleEnabled, staleMinutes: destination.staleThresholdMinutes,
                                                        missedMinutes: destination.missedThresholdMinutes, hasBubble: bubble != nil,
                                                        previousSeenAt: since, now: now) {
            // The notice is a message of its own, so the reading after it starts a new message.
            _ = await postTelegram(method: "sendMessage", token: token, payload: ["chat_id": recipient, "text": Self.gapText(gap, from: since, to: now)])
            mayEdit = false
        }

        let values = OutboundApiTemplate.values(reading: reading, recipient: recipient, lowMgdl: destination.triggerLowMgdl,
                                                highMgdl: destination.triggerHighMgdl, formatTime: formatTime)
        let text = OutboundApiTemplate.render(destination.resolvedTemplate, values: values)
        let action = OutboundApiBubblePlanner.plan(refreshEnabled: destination.refreshInPlaceEnabled && mayEdit,
                                                   windowMinutes: destination.refreshWindowMinutes,
                                                   suppressBelowMgdl: destination.suppressDeltaBelowMgdl, bubble: bubble,
                                                   mgdl: reading.roundedMgdl, isTest: reading.test, now: now)
        switch action {
        case .suppress:
            // The reading arrived, even though nothing is sent: keep the bubble and the stale clock fresh.
            store.updateState(id: destination.id) { $0.bubbles[recipient]?.sentAt = now }
            return OutboundApiDeliveryResult(ok: true, code: 200, error: nil, suppressed: true)
        case .edit(let messageId):
            let response = await postTelegram(method: "editMessageText", token: token,
                                              payload: ["chat_id": recipient, "message_id": messageId, "text": text])
            if response.ok || response.error?.contains("not modified") == true {
                keepBubble(destination: destination, recipient: recipient, messageId: messageId, reading: reading, now: now)
                return OutboundApiDeliveryResult(ok: true, code: 200, error: nil)
            }
            // A rate limit or a server error keeps the message for the next reading to try again.
            if response.retryable { return Self.result(from: response) }
            // The message is gone or cannot be edited: start a new one.
            store.updateState(id: destination.id) { $0.bubbles[recipient] = nil }
        case .send:
            break
        }

        let response = await postTelegram(method: "sendMessage", token: token, payload: ["chat_id": recipient, "text": text])
        if response.ok, let messageId = response.messageId {
            keepBubble(destination: destination, recipient: recipient, messageId: messageId, reading: reading, now: now)
        }
        return Self.result(from: response)
    }

    private func keepBubble(destination: OutboundApiDestination, recipient: String, messageId: Int64, reading: OutboundApiReading, now: Date) {
        store.updateState(id: destination.id) {
            $0.bubbles[recipient] = OutboundApiBubble(messageId: messageId, sentAt: now, mgdl: reading.roundedMgdl)
        }
    }

    private func postTelegram(method: String, token: String, payload: [String: Any]) async -> OutboundApiResponse {
        guard let request = OutboundApiRequestBuilder.telegramRequest(method: method, token: token, payload: payload) else {
            return OutboundApiResponse(code: -1, ok: false, retryable: false,
                                       error: OutboundApiTexts.text("issueInvalidToken", "The bot token is not valid."), messageId: nil)
        }
        return await perform(request, kind: .telegramBot)
    }

    static func gapText(_ kind: OutboundApiGapKind, from: Date, to: Date) -> String {
        let status: OutboundApiStatus = kind == .missed ? .missed : .stale
        let format = kind == .missed
            ? OutboundApiTexts.text("gapMissed", "Missed readings: none from %@ to %@.")
            : OutboundApiTexts.text("gapStale", "Stale: no reading from %@ to %@.")
        return status.emoji + " " + String(format: format, OutboundApiFormatting.clock(from), OutboundApiFormatting.clock(to))
    }

    // MARK: Webhook

    private func deliverWebhook(destination: OutboundApiDestination, secrets: OutboundApiSecrets, reading: OutboundApiReading,
                                now: Date, formatTime: @escaping (Date) -> String) async -> OutboundApiDeliveryResult {
        guard let url = OutboundApiValidation.webhookURL(secrets.url) else {
            return OutboundApiDeliveryResult(ok: false, code: -1, error: OutboundApiTexts.text("issueInvalidURL", "The web address is not valid."))
        }
        var values = OutboundApiTemplate.values(reading: reading, recipient: "", lowMgdl: destination.triggerLowMgdl,
                                                highMgdl: destination.triggerHighMgdl, formatTime: formatTime)
        let message = OutboundApiTemplate.render(destination.resolvedTemplate, values: values)
        values["message"] = message
        let bodyTemplate = destination.bodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: Data
        if bodyTemplate.isEmpty {
            let status = OutboundApiTrigger.status(lowMgdl: destination.triggerLowMgdl, highMgdl: destination.triggerHighMgdl,
                                                   mgdl: reading.roundedMgdl)
            body = OutboundApiRequestBuilder.standardBody(destination: destination, reading: reading, message: message, status: status)
        } else {
            body = Data(OutboundApiTemplate.render(bodyTemplate, values: values, escapeJSON: true).utf8)
        }
        let request = OutboundApiRequestBuilder.webhookRequest(url: url, headers: secrets.headers, body: body)
        return Self.result(from: await perform(request, kind: .customJSON))
    }

    // MARK: InfluxDB

    /// One write with the batch (or the single reading). The cursors move only when the server has
    /// the points (or refused them for good), never for a test, so a failed write is made up by the next one.
    private func deliverInflux(destination: OutboundApiDestination, secrets: OutboundApiSecrets, reading: OutboundApiReading,
                               batch: OutboundApiInfluxBatch?) async -> OutboundApiDeliveryResult {
        guard let url = OutboundApiInflux.writeURL(base: secrets.url, database: destination.influxDatabase,
                                                   retentionPolicy: destination.influxRetentionPolicy) else {
            let missingDatabase = destination.influxDatabase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return OutboundApiDeliveryResult(ok: false, code: -1, error: missingDatabase
                ? OutboundApiTexts.text("issueMissingDatabase", "Enter the database name.")
                : OutboundApiTexts.text("issueInvalidURL", "The web address is not valid."))
        }
        let readings = batch?.readings ?? [reading]
        let calibrations = batch?.calibrations ?? []
        let body = OutboundApiInflux.body(readings: readings, calibrations: calibrations)
        guard !body.isEmpty else {
            return OutboundApiDeliveryResult(ok: false, code: -1, error: OutboundApiTexts.text("influxNothingToWrite", "There is no usable reading to write."))
        }
        let request = OutboundApiRequestBuilder.influxRequest(url: url, username: secrets.username, password: secrets.password,
                                                              headers: secrets.headers, body: body)
        let response = await perform(request, kind: .influxDB)
        if !reading.test, OutboundApiInflux.writeIsFinished(code: response.code, ok: response.ok) {
            let newestReading = readings.map { $0.timestamp }.max()
            let newestCalibration = calibrations.map { $0.timestamp }.max()
            store.updateState(id: destination.id) { state in
                if let date = newestReading, date > (state.influxWrittenUntil ?? .distantPast) { state.influxWrittenUntil = date }
                if let date = newestCalibration, date > (state.influxCalibrationsUntil ?? .distantPast) { state.influxCalibrationsUntil = date }
            }
        }
        return Self.result(from: response)
    }

    // MARK: Alarm escalation

    /// Sends one alarm escalation message to one destination (every chat of a Telegram destination)
    /// and keeps how it went apart from the readings' state. Never edits a message: each is new.
    func deliverEscalation(destination: OutboundApiDestination, secrets: OutboundApiSecrets, escalation: OutboundApiEscalation,
                           now: Date) async -> OutboundApiDeliveryResult {
        let result: OutboundApiDeliveryResult
        switch destination.preset {
        case .telegramBot:
            var combined: OutboundApiDeliveryResult?
            for recipient in destination.recipients {
                let response = await postTelegram(method: "sendMessage", token: secrets.token,
                                                  payload: ["chat_id": recipient, "text": escalation.message])
                let one = Self.result(from: response)
                if combined == nil || (combined?.ok == true && !one.ok) { combined = one }
            }
            result = combined ?? OutboundApiDeliveryResult(ok: false, code: -1,
                                                           error: OutboundApiTexts.text("issueMissingChatId", "Enter a chat ID."))
        case .customJSON:
            if let url = OutboundApiValidation.webhookURL(secrets.url) {
                let body = OutboundApiRequestBuilder.escalationBody(destination: destination, escalation: escalation)
                let request = OutboundApiRequestBuilder.webhookRequest(url: url, headers: secrets.headers, body: body)
                result = Self.result(from: await perform(request, kind: .customJSON))
            } else {
                result = OutboundApiDeliveryResult(ok: false, code: -1, error: OutboundApiTexts.text("issueInvalidURL", "The webhook URL is not valid."))
            }
        case .influxDB:
            // A database holds readings, not messages: `escalationDestinations()` never offers one.
            result = OutboundApiDeliveryResult(ok: false, code: -1,
                                               error: AlarmEscalationTexts.text("influxNoMessages", "An InfluxDB database cannot carry an alarm message."))
        }
        let hidden = OutboundApiRedactor.hiddenValues(for: secrets)
        store.updateState(id: destination.id) { state in
            state.lastEscalationAt = now
            if result.ok {
                state.lastEscalationSuccessAt = now
                state.lastEscalationError = nil
            } else {
                state.lastEscalationError = OutboundApiRedactor.redact(result.error ?? "", secrets: hidden)
            }
        }
        return result
    }

    // MARK: Shared

    private func perform(_ request: URLRequest, kind: OutboundApiPreset) async -> OutboundApiResponse {
        do {
            let (code, body) = try await transport.send(request)
            switch kind {
            case .telegramBot: return OutboundApiResponseParser.telegram(statusCode: code, body: body)
            case .customJSON: return OutboundApiResponseParser.webhook(statusCode: code, body: body)
            case .influxDB: return OutboundApiResponseParser.influx(statusCode: code, body: body)
            }
        } catch {
            let raw = error.localizedDescription
            let text = kind == .telegramBot
                ? String(format: OutboundApiTexts.text("telegramConnectionFailed", "Telegram Bot API connection failed: %@"), raw)
                : raw
            return OutboundApiResponse(code: -1, ok: false, retryable: true, error: text, messageId: nil)
        }
    }

    private static func result(from response: OutboundApiResponse) -> OutboundApiDeliveryResult {
        OutboundApiDeliveryResult(ok: response.ok, code: response.code, error: response.error)
    }
}

enum OutboundApiFormatting {
    /// The time of day in the user's format.
    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// The date and time in the user's format (`{time}`).
    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

// MARK: - Manager

enum OutboundApiTestOutcome: Equatable {
    case sent
    case notConfigured(OutboundApiConfigIssue)
    case noReading
    case failed(String)
}

/// Reads what the templates of a message ask for beside the reading. IOB and COB are the Home
/// screen's (never the numbers another phone uploaded: those are only shown on screen), the
/// per-insulin figures come from the logged boluses and basal injections with the insulin curves.
@MainActor enum OutboundApiExtrasReader {
    /// A skin temperature further than this from the reading does not belong to it.
    static let temperatureMaxAge: TimeInterval = 30 * 60

    static func read(templates: [String], readingDate: Date, now: Date = Date()) async -> OutboundApiExtras {
        var extras = OutboundApiExtras()
        let names = templates.reduce(into: Set<String>()) { $0.formUnion(OutboundApiTemplate.placeholderNames(in: $1)) }
        if names.contains("battery") { extras.battery = UserDefaults.standard.transmitterBatteryInfo }
        if names.contains("temp"), UserDefaults.standard.cgmTransmitterType == .sibionics2,
           let sample = SibionicsSkinTemperatureStore.activeSeries(now: now).last,
           abs(sample.date.timeIntervalSince(readingDate)) <= temperatureMaxAge {
            extras.temperatureC = sample.celsius
        }
        if !names.isDisjoint(with: OutboundApiTemplate.treatmentNames) {
            let snapshot = await TherapyMetricsManager.shared.snapshotAfterReading(at: now)
            let policy = UserDefaults.standard.dataFlowPolicy
            let emptyIsZero = policy.isMaster || policy.importsTreatmentsFromNightscout || policy.importsTherapyFromCareLink
            extras.iob = OutboundApiTemplate.amount(of: snapshot.iob, at: now, emptyIsZero: emptyIsZero)
            extras.cob = OutboundApiTemplate.amount(of: snapshot.cob, at: now, emptyIsZero: emptyIsZero)
        }
        guard !names.isDisjoint(with: OutboundApiInsulinTokens.placeholderNames),
              let treatments = await TherapyMetricsManager.shared.experimentalTreatments(
                  from: now.addingTimeInterval(-OutboundApiInsulinTokens.window), to: now) else { return extras }
        let model = ExperimentalPredictionModel(defaults: .standard)
        let onBoard = InsulinActivityStack.onBoard(treatments: treatments, at: now, bolusDefault: model.bolusInsulin,
                                                   basalDefault: model.basalInsulin, bodyWeightKg: model.bodyWeightKg)
        extras.insulins = OutboundApiInsulinTokens.insulins(
            doses: treatments, onBoard: Dictionary(uniqueKeysWithValues: onBoard.map { ($0.insulin, $0.units) }),
            bolusDefault: model.bolusInsulin, basalDefault: model.basalInsulin, now: now)
        return extras
    }
}

/// Called by the coordinator when a new reading is stored, next to the Nightscout and Dexcom
/// Share uploads. Sends nothing while no destination is on and complete.
@MainActor final class OutboundApiManager {
    static let shared = OutboundApiManager()

    private let store: OutboundApiStore
    private let dispatcher: OutboundApiDispatcher
    private var bgReadingsAccessor: BgReadingsAccessor?
    private var calibrationsAccessor: CalibrationsAccessor?
    private var managedObjectContext: NSManagedObjectContext?
    private var sending: Set<String> = []
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryOutboundApi)

    init(store: OutboundApiStore = .shared, dispatcher: OutboundApiDispatcher? = nil) {
        self.store = store
        self.dispatcher = dispatcher ?? OutboundApiDispatcher(store: store)
    }

    func configure(bgReadingsAccessor: BgReadingsAccessor) {
        self.bgReadingsAccessor = bgReadingsAccessor
    }

    /// The calibrations an InfluxDB destination writes next to the readings (`meter` and `calibration`).
    func configure(calibrationsAccessor: CalibrationsAccessor, managedObjectContext: NSManagedObjectContext) {
        self.calibrationsAccessor = calibrationsAccessor
        self.managedObjectContext = managedObjectContext
    }

    /// Offers the newest reading to every destination that is on.
    func processNewReading(now: Date = Date()) {
        let ready = store.readyDestinations()
        guard !ready.isEmpty, let reading = latestReading(maxAge: nil, test: false, now: now) else { return }
        let throttle = ExperimentalPowerSaving.isActive() && !ExperimentalPowerSaving.isUrgent(mgDl: reading.mgdl)
        for item in ready {
            let destination = item.destination
            let state = store.state(id: destination.id)
            store.updateState(id: destination.id) { $0.lastSeenAt = now }
            guard !sending.contains(destination.id) else { continue }
            guard OutboundApiPlanner.decide(destination: destination, state: state, reading: reading, now: now,
                                            powerSavingThrottle: throttle) == .send else { continue }
            store.updateState(id: destination.id) {
                $0.lastQueuedEventId = reading.eventId
                $0.lastQueuedReadingAt = reading.timestamp
            }
            let batch = destination.preset == .influxDB
                ? influxBatch(destination: destination, state: state, newest: reading, now: now, powerSavingThrottle: throttle)
                : nil
            send(destination: destination, secrets: item.secrets, reading: reading, influx: batch, previousSeenAt: state.lastSeenAt, now: now)
        }
    }

    /// Sends the newest reading to one destination now, whatever its trigger and interval say.
    func sendTest(destinationId: String, now: Date = Date()) async -> OutboundApiTestOutcome {
        guard let destination = store.destination(id: destinationId) else { return .failed("") }
        let secrets = store.secrets(id: destinationId)
        if let issue = OutboundApiValidation.issue(for: destination, secrets: secrets) { return .notConfigured(issue) }
        guard let newest = latestReading(maxAge: 12 * 60 * 60, test: true, now: now) else { return .noReading }
        let reading = await Self.completed(newest, for: destination, now: now)
        let result = await dispatcher.deliver(destination: destination, secrets: secrets, reading: reading, previousSeenAt: nil,
                                              now: now, formatTime: { OutboundApiFormatting.dateTime($0) })
        return result.ok ? .sent : .failed(store.state(id: destinationId).lastError ?? "")
    }

    /// The reading with what this destination's templates ask for. An InfluxDB write has no template.
    private static func completed(_ reading: OutboundApiReading, for destination: OutboundApiDestination, now: Date) async -> OutboundApiReading {
        guard destination.preset != .influxDB else { return reading }
        var reading = reading
        let templates = destination.preset == .telegramBot
            ? [destination.resolvedTemplate]
            : [destination.resolvedTemplate, destination.bodyTemplate]
        reading.extras = await OutboundApiExtrasReader.read(templates: templates, readingDate: reading.timestamp, now: now)
        return reading
    }

    private func send(destination: OutboundApiDestination, secrets: OutboundApiSecrets, reading: OutboundApiReading,
                      influx: OutboundApiInfluxBatch?, previousSeenAt: Date?, now: Date) {
        sending.insert(destination.id)
        let background = OutboundApiBackgroundTask()
        background.begin()
        let destinationId = destination.id
        let name = destination.resolvedName
        Task { @MainActor [weak self] in
            guard let self = self else {
                background.end()
                return
            }
            let message = await Self.completed(reading, for: destination, now: now)
            let result = await self.dispatcher.deliver(destination: destination, secrets: secrets, reading: message, influx: influx,
                                                       previousSeenAt: previousSeenAt, now: now,
                                                       formatTime: { OutboundApiFormatting.dateTime($0) })
            self.sending.remove(destinationId)
            background.end()
            trace("in OutboundApiManager, destination %{public}@ delivered = %{public}@, code = %{public}@", log: self.log,
                  category: ConstantsLog.categoryOutboundApi, type: result.ok ? .info : .error,
                  name, result.ok.description, result.code.description)
        }
    }

    /// The newest reading as a message sees it, for the alarm escalation. nil when it is older than `maxAge`.
    func currentReading(maxAge: TimeInterval?, now: Date = Date()) -> OutboundApiReading? {
        latestReading(maxAge: maxAge, test: false, now: now)
    }

    private func latestReading(maxAge: TimeInterval?, test: Bool, now: Date) -> OutboundApiReading? {
        guard let accessor = bgReadingsAccessor else { return nil }
        let fromDate: Date? = maxAge.map { now.addingTimeInterval(-$0) }
        guard let newest = accessor.getLatestBgReadings(limit: 1, fromDate: fromDate, forSensor: nil, ignoreRawData: true,
                                                        ignoreCalculatedValue: false).first else { return nil }
        return makeReading(newest, test: test, now: now)
    }

    private func makeReading(_ newest: BgReading, test: Bool, now: Date) -> OutboundApiReading {
        let sensorId = newest.sensor?.id ?? ""
        let mgdl = newest.finalValue
        // the raw value times 1000 as the Nightscout upload carries it: the sensor's own raw value when
        // it has one, else the rounded glucose value
        let rawScaled: Double = newest.ageAdjustedRawValue > 0.0 ? (newest.ageAdjustedRawValue * 1000).rounded() : mgdl.rounded() * 1000
        var reading = OutboundApiReading(
            eventId: "",
            sensorId: sensorId,
            timestamp: newest.timeStamp,
            mgdl: mgdl,
            slopeMgdlPerMinute: newest.hideSlope ? nil : newest.calculatedValueSlope * 60000,
            trendName: OutboundApiTrend.knownName(newest.slopeName),
            isMmol: !UserDefaults.standard.bloodGlucoseUnitIsMgDl,
            test: test,
            rawScaled: rawScaled
        )
        // `{raw}` is a glucose value: raw counts, and a reading without one, leave it empty
        if newest.rawData >= 1 && newest.rawData <= 600 { reading.rawMgdl = newest.rawData }
        reading.eventId = test
            ? "test-" + String(Int64((now.timeIntervalSince1970 * 1000).rounded()))
            : OutboundApiReading.makeEventId(sensorId: sensorId, timeMillis: reading.timeMillis, mgdl: reading.roundedMgdl)
        return reading
    }

    /// The readings and calibrations one InfluxDB write carries: the newest reading, the earlier ones
    /// the server has not accepted yet (`OutboundApiInfluxBatchPlanner`) and the calibrations since the last write.
    private func influxBatch(destination: OutboundApiDestination, state: OutboundApiDestinationState, newest: OutboundApiReading,
                             now: Date, powerSavingThrottle: Bool) -> OutboundApiInfluxBatch {
        var earlier: [OutboundApiReading] = []
        if let cursor = state.influxWrittenUntil, let accessor = bgReadingsAccessor {
            let start = max(cursor, now.addingTimeInterval(-OutboundApiDefaults.influxBackfillWindow))
            earlier = accessor.getLatestBgReadings(limit: OutboundApiDefaults.influxMaxReadings, fromDate: start, forSensor: nil,
                                                   ignoreRawData: true, ignoreCalculatedValue: false)
                .map { makeReading($0, test: false, now: now) }
        }
        let readings = OutboundApiInfluxBatchPlanner.select(newest: newest, earlier: earlier, destination: destination,
                                                            cursor: state.influxWrittenUntil, now: now,
                                                            powerSavingThrottle: powerSavingThrottle)
        let calibrationStart = state.influxCalibrationsUntil ?? now.addingTimeInterval(-OutboundApiDefaults.influxBackfillWindow)
        return OutboundApiInfluxBatch(readings: readings, calibrations: influxCalibrations(since: calibrationStart))
    }

    private func influxCalibrations(since: Date) -> [OutboundApiInfluxCalibration] {
        guard let accessor = calibrationsAccessor, let context = managedObjectContext else { return [] }
        return accessor.getCalibrations(from: since, to: nil, on: context).map {
            OutboundApiInfluxCalibration(timestamp: $0.timeStamp, bg: $0.bg, slope: $0.slope, intercept: $0.intercept,
                                         deviceName: $0.deviceName ?? "")
        }
    }
}

/// Keeps the app running for the few seconds a send needs when a Bluetooth wake has started it.
@MainActor private final class OutboundApiBackgroundTask {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin() {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Outbound API send") { [weak self] in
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

// MARK: - Alarm escalation

/// What a send of an alarm escalation did.
enum AlarmEscalationSendOutcome: Equatable {
    case sent(delivered: Int, total: Int)
    case noDestination
    case failed(String)
}

/// Where the phone is, for the message (xDrip+ `GetLocation`).
@MainActor protocol AlarmEscalationLocating: AnyObject {
    func locate(now: Date) async -> AlarmEscalationLocation?
}

/// Resumes a continuation once, whichever of two callbacks comes first.
private final class AlarmEscalationOneShot<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}

/// Asks CoreLocation for the phone's place when an escalation goes out. The permission is "while
/// using the app": a send during a Bluetooth background wake may get no fresh fix, so the last place
/// seen while the app was open (at most six hours old) is the fallback, dated in the message.
@MainActor final class AlarmEscalationLocator: NSObject, CLLocationManagerDelegate, AlarmEscalationLocating {
    static let shared = AlarmEscalationLocator()
    /// A remembered place is used for at most this long.
    static let maximumCachedAge: TimeInterval = 6 * 60 * 60

    private let manager = CLLocationManager()
    private let store: AlarmEscalationStore
    private var pending: CheckedContinuation<CLLocation?, Never>?
    private var pendingToken = 0

    init(store: AlarmEscalationStore = .shared) {
        self.store = store
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isAuthorized: Bool {
        let status = manager.authorizationStatus
        return status == .authorizedWhenInUse || status == .authorizedAlways
    }

    var isDenied: Bool {
        let status = manager.authorizationStatus
        return status == .denied || status == .restricted
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    /// Looks for the place while the app is open, so that a send in the background has one to fall back on.
    func refresh() {
        guard isAuthorized, pending == nil else { return }
        manager.requestLocation()
    }

    func locate(now: Date) async -> AlarmEscalationLocation? {
        guard isAuthorized else { return nil }
        var place: AlarmEscalationLocation?
        if let fresh = await requestOnce(timeout: 8) {
            place = Self.place(from: fresh)
        } else if let cached = store.lastLocation, now.timeIntervalSince(cached.date) <= Self.maximumCachedAge {
            place = cached
        } else if let known = manager.location, now.timeIntervalSince(known.timestamp) <= Self.maximumCachedAge {
            place = Self.place(from: known)
        }
        guard var found = place else { return nil }
        if found.address == nil {
            found.address = await address(for: found, timeout: 5)
        }
        store.lastLocation = found
        return found
    }

    private static func place(from location: CLLocation) -> AlarmEscalationLocation {
        AlarmEscalationLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                accuracy: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                                date: location.timestamp, address: nil)
    }

    private func requestOnce(timeout: TimeInterval) async -> CLLocation? {
        finishPending(nil)
        pendingToken += 1
        let token = pendingToken
        return await withCheckedContinuation { (continuation: CheckedContinuation<CLLocation?, Never>) in
            pending = continuation
            manager.requestLocation()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self = self, self.pendingToken == token else { return }
                self.finishPending(nil)
            }
        }
    }

    private func finishPending(_ location: CLLocation?) {
        guard let continuation = pending else { return }
        pending = nil
        continuation.resume(returning: location)
    }

    private func received(_ location: CLLocation?) {
        if let location = location, location.horizontalAccuracy >= 0 {
            store.lastLocation = Self.place(from: location)
        }
        finishPending(location)
    }

    /// xDrip+ `getStreetLocation`; nil when the geocoder does not answer in time (it needs the network).
    private func address(for place: AlarmEscalationLocation, timeout: TimeInterval) async -> String? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: place.latitude, longitude: place.longitude)
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            let once = AlarmEscalationOneShot<String?>(continuation)
            geocoder.reverseGeocodeLocation(location) { placemarks, _ in
                let mark = placemarks?.first
                once.resume(AlarmEscalationLocation.addressLine(subThoroughfare: mark?.subThoroughfare,
                                                                thoroughfare: mark?.thoroughfare, locality: mark?.locality))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                geocoder.cancelGeocode()
                once.resume(nil)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor [weak self] in
            self?.received(last)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finishPending(nil)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            NotificationCenter.default.post(name: .alarmEscalationLocationAuthorizationChanged, object: nil)
        }
    }
}

/// xDrip+ Emergency Assist as a message to the Outbound API destinations that are set to get it
/// (iOS cannot send an SMS in the background). The alert pass calls `evaluate` after each reading
/// has been checked for alarms: an alarm that has gone unanswered for the time set sends one message,
/// at most once in three hours per kind of alarm. There is no timer, so nothing is sent while
/// no readings arrive.
@MainActor final class AlarmEscalationManager {
    static let shared = AlarmEscalationManager()

    private let escalationStore: AlarmEscalationStore
    private let outboundStore: OutboundApiStore
    private let dispatcher: OutboundApiDispatcher
    private let locator: AlarmEscalationLocating
    private let readingProvider: @MainActor (Date) -> OutboundApiReading?
    private var sending = false
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryOutboundApi)

    init(escalationStore: AlarmEscalationStore = .shared, outboundStore: OutboundApiStore = .shared,
         dispatcher: OutboundApiDispatcher? = nil, locator: AlarmEscalationLocating? = nil,
         readingProvider: (@MainActor (Date) -> OutboundApiReading?)? = nil) {
        self.escalationStore = escalationStore
        self.outboundStore = outboundStore
        self.dispatcher = dispatcher ?? OutboundApiDispatcher(store: outboundStore)
        self.locator = locator ?? AlarmEscalationLocator.shared
        if let readingProvider = readingProvider {
            self.readingProvider = readingProvider
        } else {
            self.readingProvider = { now in OutboundApiManager.shared.currentReading(maxAge: 60 * 60, now: now) }
        }
    }

    /// Looks at the alarms that wait for an answer and sends the message that is due, if any.
    func evaluate(now: Date = Date()) {
        guard !sending else { return }
        let settings = escalationStore.settings
        guard settings.enabled,
              let due = AlarmEscalationPolicy.due(state: escalationStore.state, settings: settings, now: now),
              let group = due.reason.group else { return }
        guard !outboundStore.escalationDestinations().isEmpty else {
            trace("in AlarmEscalationManager, an alarm is due for a message but no destination gets escalations", log: log,
                  category: ConstantsLog.categoryOutboundApi, type: .info)
            return
        }
        escalationStore.updateState { AlarmEscalationPolicy.markAttempt(&$0, group: group, at: now) }
        sending = true
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let outcome = await self.send(reason: due.reason, startedAt: due.startedAt, test: false, now: now)
            self.sending = false
            self.record(reason: due.reason, outcome: outcome, at: now)
            trace("in AlarmEscalationManager, reason %{public}@ sent = %{public}@", log: self.log, category: ConstantsLog.categoryOutboundApi,
                  type: .info, due.reason.rawValue, String(describing: outcome))
        }
    }

    /// A message that says it is a test, to every destination that gets escalations, whatever the settings say.
    func sendTest(now: Date = Date()) async -> AlarmEscalationSendOutcome {
        let outcome = await send(reason: .testing, startedAt: nil, test: true, now: now)
        record(reason: .testing, outcome: outcome, at: now)
        return outcome
    }

    /// xDrip+ `REQUESTED_ASSISTANCE`: the person asks for help now.
    func requestAssistance(now: Date = Date()) async -> AlarmEscalationSendOutcome {
        let outcome = await send(reason: .requestedAssistance, startedAt: nil, test: false, now: now)
        record(reason: .requestedAssistance, outcome: outcome, at: now)
        return outcome
    }

    /// Builds the message and sends it to every destination that gets escalations.
    func send(reason: AlarmEscalationReason, startedAt: Date?, test: Bool, now: Date) async -> AlarmEscalationSendOutcome {
        let destinations = outboundStore.escalationDestinations()
        guard !destinations.isEmpty else { return .noDestination }
        let settings = escalationStore.settings
        let background = OutboundApiBackgroundTask()
        background.begin()
        defer { background.end() }

        let reading = readingProvider(now)
        // A follower phone is not with the person, so its place would mislead.
        var location: AlarmEscalationLocation?
        if settings.includeLocation, UserDefaults.standard.isMaster {
            location = await locator.locate(now: now)
        }
        let seconds = startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        let message = AlarmEscalationMessage.compose(
            reason: reason, userName: settings.resolvedName, durationText: AlarmEscalationMessage.durationText(seconds: seconds),
            location: location,
            glucoseSummary: AlarmEscalationMessage.glucoseSummary(reading: reading, now: now, clock: { OutboundApiFormatting.clock($0) }),
            appName: ConstantsHomeView.applicationName, now: now, clock: { OutboundApiFormatting.clock($0) })
        let millis = Int64(((startedAt ?? now).timeIntervalSince1970 * 1000).rounded())
        let eventPrefix: String
        if startedAt != nil {
            eventPrefix = "escalation:" + reason.rawValue + ":"
        } else {
            eventPrefix = test ? "test-" : "help-"
        }
        let eventId = eventPrefix + String(millis)
        let escalation = OutboundApiEscalation(reason: reason, userName: settings.resolvedName, startedAt: startedAt,
                                               unacknowledgedSeconds: Int(seconds), message: message, reading: reading,
                                               location: location, test: test, eventId: eventId, createdAt: now)
        var delivered = 0
        var firstError: String?
        for item in destinations {
            let result = await dispatcher.deliverEscalation(destination: item.destination, secrets: item.secrets,
                                                            escalation: escalation, now: now)
            if result.ok {
                delivered += 1
            } else if firstError == nil {
                firstError = OutboundApiRedactor.redact(result.error ?? "", secrets: OutboundApiRedactor.hiddenValues(for: item.secrets))
            }
        }
        return delivered > 0 ? .sent(delivered: delivered, total: destinations.count) : .failed(firstError ?? "")
    }

    private func record(reason: AlarmEscalationReason, outcome: AlarmEscalationSendOutcome, at date: Date) {
        switch outcome {
        case .sent(let delivered, let total):
            escalationStore.updateState { AlarmEscalationPolicy.record(&$0, reason: reason, delivered: delivered, total: total, error: nil, at: date) }
        case .failed(let message):
            let total = outboundStore.escalationDestinations().count
            escalationStore.updateState { AlarmEscalationPolicy.record(&$0, reason: reason, delivered: 0, total: total, error: message, at: date) }
        case .noDestination:
            break
        }
    }
}
