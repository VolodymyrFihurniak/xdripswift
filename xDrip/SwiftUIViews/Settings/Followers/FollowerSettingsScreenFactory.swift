//
//  FollowerSettingsScreenFactory.swift
//  xdrip
//
//  Created by Paul Plant on 8/8/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// Creates the dedicated child screen for every persisted follower source.
enum FollowerSettingsScreenFactory {
    static func make(
        source: FollowerDataSourceType,
        actions: SelectedFollowerActions
    ) -> SettingsScreen {
        switch source {
        case .nightscout:
            return NightscoutFollowerSettingsScreen.make()
        case .libreLinkUp, .libreLinkUpRussia:
            return LibreLinkUpFollowerSettingsScreen.make(source: source, actions: actions)
        case .dexcomShare:
            return DexcomShareFollowerSettingsScreen.make(actions: actions)
        case .medtrumEasyView:
            return MedtrumEasyViewFollowerSettingsScreen.make(actions: actions)
        case .calendar:
            return SharedCalendarFollowerSettingsScreen.make(refresh: actions.refresh)
        case .careLink:
            return CareLinkFollowerSettingsScreen.make()
        case .jsonURL:
            return JsonFollowerSettingsScreen.make(refresh: actions.refresh)
        }
    }
}

// MARK: - JSON address

/// The JSON address follower's connection status; the address and headers are typed on their own screen.
enum JsonFollowerSettingsScreen {
    static func make(refresh: @escaping () -> Void) -> SettingsScreen {
        SettingsScreen(title: FollowerDataSourceType.jsonURL.description, onlineHelpTopic: FollowerDataSourceType.jsonURL.onlineHelpTopic, providers: {
            [
                FollowerSettingsSectionProvider(title: { Texts_SettingsView.followerSectionConnection }, refreshEvery: 30) { _ in
                    [
                        FollowerConnectionPresentation.bannerRow(id: "jsonFollower.connection.banner", presentation: .resolve(source: .jsonURL)),
                        SettingsRow(
                            id: "jsonFollower.connection.refresh",
                            title: Texts_SettingsView.followerRefresh,
                            icon: SettingsIcon(symbolName: "arrow.clockwise", color: .accentColor),
                            titleColor: .accentColor,
                            accessory: .none,
                            isEnabled: UserDefaults.standard.jsonFollowerHost != nil,
                            action: .run(refresh)
                        ),
                        FollowerSettingsRows.connectionActivityRow()
                    ]
                },
                FollowerSettingsSectionProvider(title: { Texts_SettingsView.jsonFollowerSectionAddress }) { _ in
                    [
                        SettingsRow(
                            id: "jsonFollower.address",
                            title: Texts_SettingsView.jsonFollowerAddress,
                            accessory: .none,
                            control: .custom(content: {
                                AnyView(NavigationLink {
                                    JsonFollowerEditor()
                                } label: {
                                    LabeledContent(Texts_SettingsView.jsonFollowerAddress,
                                                   value: UserDefaults.standard.jsonFollowerHost ?? Texts_SettingsView.valueIsRequired)
                                })
                            })
                        )
                    ]
                },
                FollowerSettingsSectionProvider(title: { Texts_SettingsView.followerSectionProfile }) { _ in
                    [FollowerSettingsRows.aliasRow(id: "jsonFollower.profile.alias")]
                }
            ]
        })
    }
}

/// The address, headers, format and interval of the JSON address follower, saved when leaving the screen.
struct JsonFollowerEditor: View {
    private let store = JsonFollowerSettings.secretStore()
    @State private var address = ""
    @State private var headers = ""
    @State private var format = JsonFollowerFormat.outboundJson
    @State private var pollSeconds = 60
    @State private var stored: OutboundApiSecrets?
    @State private var checking = false
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                TextField("https://", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField(Texts_SettingsView.jsonFollowerHeaders, text: $headers, axis: .vertical)
                    .lineLimit(2 ... 6)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text(Texts_SettingsView.jsonFollowerAddress)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if !address.trimmingCharacters(in: .whitespaces).isEmpty, JsonFollowerParser.normalizedURL(address) == nil {
                        Text(Texts_SettingsView.jsonFollowerInvalidAddress).foregroundStyle(.red)
                    }
                    Text(Texts_SettingsView.jsonFollowerHeadersHint)
                    Text(Texts_SettingsView.jsonFollowerEditorFooter)
                }
            }

            Section {
                Picker(Texts_SettingsView.jsonFollowerFormat, selection: $format) {
                    Text(Texts_SettingsView.jsonFollowerFormatJson).tag(JsonFollowerFormat.outboundJson)
                    Text(Texts_SettingsView.jsonFollowerFormatText).tag(JsonFollowerFormat.glucoWatchText)
                }
                Picker(Texts_SettingsView.jsonFollowerInterval, selection: $pollSeconds) {
                    ForEach(JsonFollowerSettings.pollSecondsChoices, id: \.self) { seconds in
                        Text(Self.intervalTitle(seconds)).tag(seconds)
                    }
                }
            }

            Section {
                Button(Texts_SettingsView.jsonFollowerCheck) {
                    Task { await check() }
                }
                .disabled(checking || JsonFollowerParser.normalizedURL(address) == nil)
                if checking {
                    ProgressView()
                }
                if let result {
                    Text(result).font(.footnote)
                }
            }
        }
        .navigationTitle(FollowerDataSourceType.jsonURL.description)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onDisappear(perform: save)
    }

    private static func intervalTitle(_ seconds: Int) -> String {
        seconds < 60 ? String(format: Texts_SettingsView.jsonFollowerSeconds, seconds) : "\(seconds / 60) \(Texts_Common.minute)"
    }

    private func load() {
        guard stored == nil else { return }
        let secrets = store.load(id: JsonFollowerSettings.secretsID)
        stored = secrets
        address = secrets.url
        headers = secrets.headers
        format = JsonFollowerFormat(rawValue: UserDefaults.standard.jsonFollowerFormat) ?? .outboundJson
        let seconds = UserDefaults.standard.jsonFollowerPollSeconds
        pollSeconds = JsonFollowerSettings.pollSecondsChoices.contains(seconds) ? seconds : 60
    }

    private func save() {
        guard let stored else { return }
        let defaults = UserDefaults.standard
        let settingsChanged = defaults.jsonFollowerFormat != format.rawValue || defaults.jsonFollowerPollSeconds != pollSeconds
        // Written before the revision changes, which is what starts the follower again.
        defaults.jsonFollowerFormat = format.rawValue
        defaults.jsonFollowerPollSeconds = pollSeconds
        let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if url != stored.url || headers != stored.headers {
            JsonFollowerSettings.save(url: url, headers: headers, store: store)
            self.stored = OutboundApiSecrets(url: url, headers: headers)
        } else if settingsChanged {
            JsonFollowerSettings.changed()
        }
    }

    /// Asks the typed address once, without saving anything.
    @MainActor
    private func check() async {
        guard let url = JsonFollowerParser.normalizedURL(address) else { return }
        checking = true
        result = nil
        defer { checking = false }
        do {
            let (data, response) = try await JsonFollowManager.session.data(for: JsonFollowerRequest.make(url: url, headers: headers))
            let payload = try JsonFollowManager.payload(data: data, response: response, format: format)
            let readings = JsonFollowerRequest.followerReadings(payload.readings, now: Date())
            guard let newest = readings.first else {
                result = Texts_SettingsView.jsonFollowerNoReadings
                return
            }
            let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
            result = String(format: Texts_SettingsView.jsonFollowerCheckResult, readings.count,
                            newest.sgv.mgDlToMmolAndToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol),
                            newest.timeStamp.toStringInUserLocale(timeStyle: .short, dateStyle: .none))
        } catch {
            result = JsonFollowManager.message(for: error)
        }
    }
}
