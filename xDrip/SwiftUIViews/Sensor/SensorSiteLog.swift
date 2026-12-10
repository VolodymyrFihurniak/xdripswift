//
//  SensorSiteLog.swift
//  xdrip
//
//  Where on the body each sensor was worn: a private log kept on the phone, one line per sensor.
//  Port of xDrip+ `NewSensorLocation` / `Sensor.sensor_location` (NightscoutFoundation/xDrip, GPL-3.0), see
//  docs/sensor-site-log.md. xDrip+ asks the same list after a sensor start; here the choice is made (and can be
//  changed) in Sensor Management > Sensor site, and the sensors before it are listed for reference.
//
//  The log only records. It never says where the next sensor should go: that is medical advice the app cannot give.
//  Nothing is uploaded. The key is the sensor's start date, so the entry follows the sensor, not the transmitter.
//

import Foundation
import SwiftUI

// MARK: - Texts

enum SensorSiteTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("sensorSite." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }
}

// MARK: - Model

/// xDrip+'s list, without "I don't wish to share": a log that stays on the phone has nothing to hide, and clearing the
/// entry means the same.
enum SensorSite: String, Codable, CaseIterable {
    case upperArm
    case thigh
    case abdomen
    case lowerBack
    case buttocks
    case other

    var title: String {
        switch self {
        case .upperArm: return SensorSiteTexts.text("upperArm", "Upper arm")
        case .thigh: return SensorSiteTexts.text("thigh", "Thigh")
        case .abdomen: return SensorSiteTexts.text("abdomen", "Belly (abdomen)")
        case .lowerBack: return SensorSiteTexts.text("lowerBack", "Lower back")
        case .buttocks: return SensorSiteTexts.text("buttocks", "Buttocks")
        case .other: return SensorSiteTexts.text("other", "Other")
        }
    }
}

struct SensorSiteEntry: Codable, Equatable {
    /// The sensor's start date in whole seconds since 1970.
    var sensorStart: Int
    var site: SensorSite
    /// The person's own words for `.other`.
    var otherText: String?
    /// When the choice was last made, in whole seconds since 1970.
    var recorded: Int

    /// "Upper arm", or the person's own words for "Other".
    var summary: String {
        if site == .other, let text = otherText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        return site.title
    }

    var sensorStartDate: Date { Date(timeIntervalSince1970: TimeInterval(sensorStart)) }
}

// MARK: - Store

final class SensorSiteLogStore {
    static let shared = SensorSiteLogStore()
    static let defaultsKey = "sensorSiteLog"
    /// The newest sensors kept; older ones are dropped when a new one is added.
    static let maximumEntries = 30
    /// The longest text kept for "Other".
    static let maximumOtherLength = 60

    private let defaults: UserDefaults
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(for sensorStart: Date) -> Int {
        Int(sensorStart.timeIntervalSince1970.rounded())
    }

    /// Every entry, newest sensor first. An unreadable value reads as an empty log.
    var entries: [SensorSiteEntry] {
        lock.lock()
        defer { lock.unlock() }
        return load().sorted { $0.sensorStart > $1.sensorStart }
    }

    func entry(forSensorStart date: Date) -> SensorSiteEntry? {
        let key = Self.key(for: date)
        return entries.first { $0.sensorStart == key }
    }

    /// The sensors before `date` (or all of them), newest first, at most `limit`.
    func recent(limit: Int, excluding date: Date? = nil) -> [SensorSiteEntry] {
        let excluded = date.map { Self.key(for: $0) }
        return Array(entries.filter { $0.sensorStart != excluded }.prefix(limit))
    }

    /// Sets the site of one sensor, replacing an earlier choice for it. Text of an "Other" is trimmed and cut.
    @discardableResult
    func set(_ site: SensorSite, other: String?, forSensorStart date: Date, now: Date = Date()) -> SensorSiteEntry {
        lock.lock()
        defer { lock.unlock() }
        let key = Self.key(for: date)
        var text: String?
        if site == .other, let other {
            let trimmed = String(other.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maximumOtherLength))
            text = trimmed.isEmpty ? nil : trimmed
        }
        let entry = SensorSiteEntry(sensorStart: key, site: site, otherText: text, recorded: Int(now.timeIntervalSince1970.rounded()))
        var all = load().filter { $0.sensorStart != key }
        all.append(entry)
        all.sort { $0.sensorStart > $1.sensorStart }
        save(Array(all.prefix(Self.maximumEntries)))
        return entry
    }

    func clear(forSensorStart date: Date) {
        lock.lock()
        defer { lock.unlock() }
        let key = Self.key(for: date)
        save(load().filter { $0.sensorStart != key })
    }

    private func load() -> [SensorSiteEntry] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([SensorSiteEntry].self, from: data) else { return [] }
        return decoded
    }

    private func save(_ entries: [SensorSiteEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}

// MARK: - Screen

/// Sensor Management > Sensor site: choose where the current sensor is worn, and see where the earlier ones were.
struct SensorSiteView: View {
    let sensorStartDate: Date
    let onChanged: () -> Void

    @State private var entry: SensorSiteEntry?
    @State private var otherText: String

    private let store = SensorSiteLogStore.shared

    init(sensorStartDate: Date, onChanged: @escaping () -> Void) {
        self.sensorStartDate = sensorStartDate
        self.onChanged = onChanged
        let existing = SensorSiteLogStore.shared.entry(forSensorStart: sensorStartDate)
        _entry = State(initialValue: existing)
        _otherText = State(initialValue: existing?.otherText ?? "")
    }

    var body: some View {
        List {
            Section(footer: Text(SensorSiteTexts.text("footer", "A private note kept on this phone for each sensor. It is not uploaded, and the app does not suggest where to place the next sensor."))) {
                ForEach(SensorSite.allCases, id: \.self) { site in
                    Button {
                        choose(site)
                    } label: {
                        HStack {
                            Text(site.title)
                                .foregroundStyle(Color(.colorPrimary))
                            Spacer()
                            if entry?.site == site {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(ConstantsAppColors.toolbarAction)
                            }
                        }
                    }
                }

                if entry?.site == .other {
                    TextField(SensorSiteTexts.text("otherPlaceholder", "Where?"), text: $otherText)
                        .onChange(of: otherText) { _ in saveOtherText() }
                }

                if entry != nil {
                    Button(role: .destructive) {
                        store.clear(forSensorStart: sensorStartDate)
                        entry = nil
                        otherText = ""
                        onChanged()
                    } label: {
                        Text(SensorSiteTexts.text("clear", "Clear"))
                    }
                }
            }

            let previous = store.recent(limit: 10, excluding: sensorStartDate)
            if !previous.isEmpty {
                Section(header: Text(SensorSiteTexts.text("previous", "Earlier sensors"))) {
                    ForEach(previous, id: \.sensorStart) { item in
                        HStack {
                            Text(Self.dateText(item.sensorStartDate))
                                .foregroundStyle(Color(.colorPrimary))
                            Spacer()
                            Text(item.summary)
                                .foregroundStyle(Color(.colorSecondary))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .navigationTitle(SensorSiteTexts.text("title", "Sensor site"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ site: SensorSite) {
        entry = store.set(site, other: site == .other ? otherText : nil, forSensorStart: sensorStartDate)
        onChanged()
    }

    private func saveOtherText() {
        guard entry?.site == .other else { return }
        entry = store.set(.other, other: otherText, forSensorStart: sensorStartDate)
        onChanged()
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
