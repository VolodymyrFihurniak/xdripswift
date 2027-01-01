import Foundation
import os
import SwiftUI

fileprivate enum Setting:Int, CaseIterable {
    
    /// should readings be uploaded or not
    case nightscoutEnabled = 0
    
    /// open web view with Nightscout URL
    case openNightscout = 1
    
    /// nightscout follower type
    case nightscoutFollowType = 2
    
    /// nightscout url
    case nightscoutUrl = 3
    
    /// nightscout api key
    case nightscoutAPIKey = 4
    
    /// nightscout api key
    case token = 5
    
    /// port
    case port = 6
    
    /// to allow testing explicitly
    case testUrlAndAPIKey = 7
    
    /// should sensor start time be uploaded to NS yes or no
    case uploadSensorStartTime = 8
    
    /// use nightscout schedule or not
    case useSchedule = 9
    
    /// open uiviewcontroller to edit schedule
    case schedule = 10
    
}

enum NightscoutSettingsRowGroup {
    /// The state with its switch, the test and the way to the site.
    case nightscout
    case access
    case upload
    case schedule
    /// Sending the history again and the way to the technical settings.
    case more
    /// Port, token, API v3 and the AID type, on a screen of their own.
    case technical
}

/// What the app knows about the connection to Nightscout, in a word.
enum NightscoutConnectionStatus {
    case off, noAddress, unchecked, working, lost
    /// Switched on for sending, with nothing to tell whether it works.
    case enabled
    /// A phone that sends has sent nothing for a while, which may only mean that it had nothing to send.
    case quiet

    /// A phone with its own sensor talks to Nightscout when it has a reading to send.
    static let senderPatience: TimeInterval = 20 * 60

    static func current(defaults: UserDefaults = .standard, now: Date = Date()) -> NightscoutConnectionStatus {
        guard defaults.nightscoutEnabled else { return .off }
        guard defaults.nightscoutUrl?.isEmpty == false else { return .noAddress }
        // The time of the last contact belongs to the followed service, so with another one only what was sent tells anything.
        if !defaults.isMaster, defaults.followerDataSourceType != .nightscout {
            guard let sent = defaults.timeStampLatestNightscoutUploadedBgReading else { return .enabled }
            return sent > now.addingTimeInterval(-senderPatience) ? .working : .enabled
        }
        guard let last = defaults.timeStampOfLastFollowerConnection, last > .distantPast else { return .unchecked }
        if defaults.isMaster { return last > now.addingTimeInterval(-senderPatience) ? .working : .quiet }
        return last > now.addingTimeInterval(-Double(ConstantsFollower.secondsUntilFollowerDisconnectWarningNightscout)) ? .working : .lost
    }

    var title: String {
        switch self {
        case .off: return SettingsPageTexts.text("nightscout.off", "Off")
        case .noAddress: return SettingsPageTexts.text("nightscout.noAddress", "Add the address")
        case .unchecked: return SettingsPageTexts.text("nightscout.unchecked", "Not checked yet")
        case .working: return SettingsPageTexts.text("nightscout.working", "Works")
        case .lost: return SettingsPageTexts.text("nightscout.lost", "No connection")
        case .enabled: return Texts_Common.enabled
        case .quiet: return SettingsPageTexts.text("nightscout.quiet", "No recent contact")
        }
    }

    var color: Color {
        switch self {
        case .off, .unchecked, .enabled: return ConstantsAppColors.secondaryText
        case .noAddress, .quiet: return ConstantsAppColors.caution
        case .working: return ConstantsAppColors.normal
        case .lost: return ConstantsAppColors.urgent
        }
    }

    var symbolName: String {
        switch self {
        case .off, .enabled: return "cloud"
        case .noAddress, .unchecked, .quiet: return "questionmark"
        case .working: return "checkmark"
        case .lost: return "xmark"
        }
    }
}

class SettingsViewNightscoutSettingsViewModel {
    
    // MARK: - properties

    private let rowGroup: NightscoutSettingsRowGroup
    
    /// in case info message or errors occur like credential check error, then this closure will be called with title and message
    /// - parameters:
    ///     - first parameter is title
    ///     - second parameter is the message
    ///
    /// the viewcontroller sets it by calling storeMessageHandler
    private var messageHandler: ((String, String) -> Void)?

    /// used to refresh the action rows when the Nightscout connection timestamp changes
    private var sectionReloadClosure: (() -> Void)?

    /// refreshes the relative connection timestamp while the Nightscout actions section is visible
    private var connectionTimestampRefreshTimer: Timer?
    
    /// path to test API Secret
    private let nightscoutAuthTestPath = "/api/v1/experiments/test"
    
    /// for trace
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryCGMG5)

    init(rowGroup: NightscoutSettingsRowGroup = .nightscout) {
        self.rowGroup = rowGroup
    }

    deinit {
        connectionTimestampRefreshTimer?.invalidate()
    }
    
    // MARK: - Native SwiftUI rows

    func settingsSectionFooter() -> String? {
        guard UserDefaults.standard.nightscoutEnabled else { return nil }
        switch rowGroup {
        case .upload:
            return UserDefaults.standard.settingsRelevance.showsNightscoutGlucoseUpload ? Texts_SettingsView.nightscoutUploadEveryReadingFooter : nil
        case .technical:
            return followerReadsNightscout ? Texts_SettingsView.nightscoutFollowerApiV3Footer : nil
        default:
            return nil
        }
    }

    /// the API v3 setting applies to a follower whose data source is Nightscout
    private var followerReadsNightscout: Bool {
        return !UserDefaults.standard.isMaster && UserDefaults.standard.followerDataSourceType == .nightscout
    }

    func settingsSectionTitle() -> String? {
        switch rowGroup {
        case .nightscout, .more, .technical:
            return nil
        case .access:
            return SettingsPageTexts.text("nightscout.access", "Access")
        case .upload:
            return SettingsPageTexts.text("nightscout.upload", "What to send")
        case .schedule:
            return SettingsPageTexts.text("nightscout.when", "When")
        }
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        let nightscoutEnabled = UserDefaults.standard.nightscoutEnabled
        let masterModeRowsVisible = nightscoutEnabled && UserDefaults.standard.isMaster
        let sensorStartTimeRowVisible = masterModeRowsVisible || (nightscoutEnabled && isLibreLinkUpFollower)
        // AID parsing belongs to Nightscout only while Nightscout owns therapy imports.
        // CareLink therapy mode keeps Nightscout available as an export destination without
        // allowing both services to compete for pump state.
        let nightscoutOwnsTherapyImports = UserDefaults.standard.dataFlowPolicy.therapyDataSource == .nightscout
        let followTypes = NightscoutFollowType.allCasesForList
        var followTypeRow = nativeSettingsRow(
            id: "nightscout.followType",
            index: Setting.nightscoutFollowType.rawValue,
            sectionID: sectionID,
            isVisible: nightscoutEnabled && nightscoutOwnsTherapyImports
        )
        followTypeRow.accessory = .none
        followTypeRow.control = .menu(
            options: {
                followTypes.map {
                    SettingsMenuOption(
                        title: $0 == .openAPS ? "Trio/iAPS/AAPS" : $0.description,
                        isSelected: $0 == UserDefaults.standard.nightscoutFollowType
                    )
                }
            },
            selectOption: { index in
                guard followTypes.indices.contains(index) else { return }
                let oldFollowType = UserDefaults.standard.nightscoutFollowType
                let newFollowType = followTypes[index]
                guard newFollowType != oldFollowType else { return }
                UserDefaults.standard.nightscoutFollowType = newFollowType
                trace(
                    "Nightscout follower type was changed from '%{public}@' to '%{public}@'",
                    log: self.log,
                    category: ConstantsLog.categoryNightscoutSettingsViewModel,
                    type: .info,
                    troubleshooting: .standard(.configuration(.aidFollowerChanged(TroubleshootingAIDFollowerMode(newFollowType)))),
                    oldFollowType.description,
                    newFollowType.description
                )
            }
        )

        switch rowGroup {
        case .nightscout:
            return [statusRow]
        case .access:
            var keyRow = nativeSettingsRow(id: "nightscout.apiKey", index: Setting.nightscoutAPIKey.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled)
            keyRow.detail = UserDefaults.standard.nightscoutAPIKey == nil ? keyRow.detail : SettingsPageTexts.text("nightscout.keySaved", "saved")
            return [
                nativeSettingsRow(id: "nightscout.url", index: Setting.nightscoutUrl.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                keyRow
            ]
        case .upload:
            return [
                SettingsRow(
                    id: "nightscout.uploadEveryReading",
                    title: Texts_SettingsView.nightscoutUploadEveryReading,
                    control: .toggle(
                        isOn: { UserDefaults.standard.storeFrequentReadingsInNightscout },
                        setIsOn: { UserDefaults.standard.storeFrequentReadingsInNightscout = $0 }
                    ),
                    isVisible: nightscoutEnabled && UserDefaults.standard.settingsRelevance.showsNightscoutGlucoseUpload
                ),
                nativeSettingsRow(id: "nightscout.uploadSensorStartTime", index: Setting.uploadSensorStartTime.rawValue, sectionID: sectionID, isVisible: sensorStartTimeRowVisible)
            ]
        case .schedule:
            var timesRow = nativeSettingsRow(
                id: "nightscout.schedule",
                index: Setting.schedule.rawValue,
                sectionID: sectionID,
                isVisible: masterModeRowsVisible && UserDefaults.standard.nightscoutUseSchedule
            )
            timesRow.subtitle = SettingsPageTexts.text("nightscout.times", "Exact times, add or remove")
            let scheduleToggle = settingsToggle(index: Setting.useSchedule.rawValue)
            return [
                SettingsRow(
                    id: "nightscout.useSchedule",
                    title: settingsRowText(index: Setting.useSchedule.rawValue),
                    control: .segments(options: {
                        [
                            SettingsMenuOption(title: SettingsPageTexts.text("nightscout.always", "Always"), isSelected: !UserDefaults.standard.nightscoutUseSchedule),
                            SettingsMenuOption(title: SettingsPageTexts.text("nightscout.bySchedule", "By schedule"), isSelected: UserDefaults.standard.nightscoutUseSchedule)
                        ]
                    }, selectOption: { scheduleToggle?.setIsOn($0 == 1) }),
                    isVisible: masterModeRowsVisible
                ),
                SettingsRow(
                    id: "nightscout.scheduleStrip",
                    title: "",
                    control: .custom(content: { AnyView(DayScheduleStrip(timeSchedule: self)) }),
                    isVisible: timesRow.isVisible
                ),
                timesRow
            ]
        case .more:
            return [
                // xDrip+ "Nightscout Backfill": send the stored history again from a chosen date
                SettingsRow(
                    id: "nightscout.sendHistoryAgain",
                    title: NightscoutBackfillTexts.title,
                    accessory: .none,
                    control: .custom(content: {
                        AnyView(NavigationLink {
                            NightscoutBackfillView()
                        } label: {
                            NightscoutBackfillRowLabel()
                        })
                    }),
                    isVisible: nightscoutEnabled && UserDefaults.standard.nightscoutUrl != nil
                ),
                SettingsRow(
                    id: "nightscout.technical",
                    title: SettingsPageTexts.text("nightscout.technical", "More"),
                    subtitle: SettingsPageTexts.text("nightscout.technical.detail", "AID type, port, token, API v3"),
                    accessory: .disclosure,
                    isVisible: nightscoutEnabled,
                    action: .settingsScreen {
                        SettingsScreen(title: SettingsPageTexts.text("nightscout.technical", "More"), onlineHelpTopic: .nightscoutService,
                                       providers: { [SettingsViewNightscoutSettingsViewModel(rowGroup: .technical)] })
                    }
                )
            ]
        case .technical:
            return [
                followTypeRow,
                nativeSettingsRow(id: "nightscout.token", index: Setting.token.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                nativeSettingsRow(id: "nightscout.port", index: Setting.port.rawValue, sectionID: sectionID, isVisible: nightscoutEnabled),
                SettingsRow(
                    id: "nightscout.followerApiV3",
                    title: Texts_SettingsView.nightscoutFollowerApiV3,
                    control: .toggle(
                        isOn: { UserDefaults.standard.nightscoutFollowerUseApiV3 },
                        setIsOn: { [weak self] isOn in
                            UserDefaults.standard.nightscoutFollowerUseApiV3 = isOn
                            self?.resetLastConnectionTimestamp()
                        }
                    ),
                    isVisible: nightscoutEnabled && followerReadsNightscout
                )
            ]
        }
    }

    /// Whether Nightscout works, its switch, the test and the way to the site. The last known good connection decides,
    /// not the latest failed check.
    private var statusRow: SettingsRow {
        let toggle = settingsToggle(index: Setting.nightscoutEnabled.rawValue)
        return SettingsRow(
            id: "nightscout.enabled",
            title: Texts_SettingsView.sectionTitleNightscout,
            searchTerms: [Texts_SettingsView.testUrlAndAPIKey, Texts_SettingsView.openNightscout],
            control: .status {
                let defaults = UserDefaults.standard
                let status = NightscoutConnectionStatus.current(defaults: defaults)
                var lines: [String] = []
                let followsOther = !defaults.isMaster && defaults.followerDataSourceType != .nightscout
                if !followsOther, status == .working || status == .lost || status == .quiet, let text = self.nightscoutLastConnectionText, !text.isEmpty {
                    lines.append(String(format: SettingsPageTexts.text("nightscout.lastConnection", "last contact %@"), text))
                }
                if status != .off, defaults.isMaster || followsOther, let sent = defaults.timeStampLatestNightscoutUploadedBgReading {
                    lines.append(String(format: SettingsPageTexts.text("nightscout.sent", "last reading sent: %@"), SharingOverview.time(sent)))
                }
                let isOn = defaults.nightscoutEnabled
                let hasAddress = defaults.nightscoutUrl != nil
                return SettingsStatusCard(
                    symbolName: status.symbolName,
                    color: status.color,
                    title: status.title,
                    titleColor: status == .working || status == .lost ? status.color : nil,
                    lines: lines,
                    toggle: toggle.map { (isOn: $0.isOn, setIsOn: $0.setIsOn, confirmation: $0.confirmation) },
                    buttons: isOn ? [
                        SettingsRowButton(id: "test", title: SettingsPageTexts.text("nightscout.test", "Check"), style: .plain, isEnabled: hasAddress,
                                          action: self.action(.testUrlAndAPIKey)),
                        SettingsRowButton(id: "open", title: SettingsPageTexts.text("nightscout.open", "Open the site"), style: .plain, isEnabled: hasAddress,
                                          action: self.action(.openNightscout))
                    ] : []
                )
            },
            reloadScope: .all
        )
    }

    private func action(_ setting: Setting) -> SettingsRowAction {
        .legacy(action: { self.onRowSelect(index: setting.rawValue) }, rowIndex: setting.rawValue, viewModel: self)
    }

    /// Shows how long ago Nightscout last had a known good connection. This uses
    /// the same timestamp as the root-view follower connection indicator. The
    /// current formatter is minute-based, so very recent checks appear as 0m ago.
    private var nightscoutLastConnectionText: String? {
        guard let lastConnection = UserDefaults.standard.timeStampOfLastFollowerConnection else {
            return nil
        }

        guard lastConnection > .distantPast else {
            return ""
        }

        return lastConnection.daysAndHoursAgo(appendAgo: true)
    }

    // MARK: - private functions
    
    /// test the nightscout url and api key and send result to messageHandler
    private func testNightscoutCredentials() {
        
        // follower reads through API v3 are tested through API v3
        if NightscoutFollowerV3.isActive {
            testNightscoutCredentialsWithApiV3()
            return
        }
        
        // unwrap siteUrl and apiKey
        guard var siteUrl = UserDefaults.standard.nightscoutUrl else {return}
        
        // add port number if it exists
        if UserDefaults.standard.nightscoutPort != 0 {
            siteUrl += ":" + UserDefaults.standard.nightscoutPort.description
        }
                
        if let url = URL(string: siteUrl) {
            
            let testURL = url.appendingPathComponent(nightscoutAuthTestPath)
            
            var request = URLRequest(url: testURL)
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.setValue("application/json", forHTTPHeaderField:"Accept")
            
            // if the API_SECRET is present, then hash it and pass it via http header. If it's missing but there is a token, then send this as plain text to allow the authentication check.
            if let apiKey = UserDefaults.standard.nightscoutAPIKey {
                
                request.setValue(apiKey.sha1(), forHTTPHeaderField:"api-secret")
                
            } else if let token = UserDefaults.standard.nightscoutToken {
                
                request.setValue(token, forHTTPHeaderField:"api-secret")
                
            }
            
            let task = URLSession.shared.dataTask(with: request, completionHandler: { (data, response, error) in
                
                trace("in testNightscoutCredentials, finished task", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info)
                
                if let error = error {
                    
                    if error.localizedDescription.hasPrefix("A server with the specified hostname could not be found") {
                    
                        print("in testNightscoutCredentials, error = URL/Hostname not found!")
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, error.localizedDescription)
                        
                        self.callMessageHandlerInMainThread(title: "URL/Hostname not found!", message: error.localizedDescription)
                        
                        return
                        
                    } else {
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, error.localizedDescription)
                        
                        self.callMessageHandlerInMainThread(title: TextsNightscout.verificationErrorAlertTitle, message: error.localizedDescription)
                        
                        return
                        
                    }
                }
                
                if let httpResponse = response as? HTTPURLResponse, let data = data {
                    
                    let errorMessage = String(data: data, encoding: .utf8)
                        ?? HTTPURLResponse.localizedString(forStatusCode: httpResponse.statusCode)
                    
                    switch httpResponse.statusCode {
                        
                    case (200...299):
                        
                        trace("in testNightscoutCredentials, successful", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info)

                        // A successful manual check proves that the current
                        // Nightscout URL/authentication settings are valid, so
                        // we can use the shared follower connection timestamp as
                        // the row's last-known-good connection value.
                        UserDefaults.standard.timeStampOfLastFollowerConnection = Date()
                        self.callSectionReloadClosureInMainThread()
                        
                        self.callMessageHandlerInMainThread(title: TextsNightscout.verificationSuccessfulAlertTitle, message: TextsNightscout.verificationSuccessfulAlertBody)
                        
                    case (400):
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                        
                        self.callMessageHandlerInMainThread(title: "400: Bad Request", message: errorMessage)
                        
                    case (401):
                        
                        if UserDefaults.standard.nightscoutAPIKey != nil {
                            
                            trace("in testNightscoutCredentials, API_SECRET is not valid, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                            
                            self.callMessageHandlerInMainThread(title: "API_SECRET is not valid", message: errorMessage)
                            
                        } else if UserDefaults.standard.nightscoutAPIKey == nil && UserDefaults.standard.nightscoutToken != nil {
                            
                            trace("in testNightscoutCredentials, Token is not valid, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                            
                            self.callMessageHandlerInMainThread(title: "Token is not valid", message: errorMessage)
                            
                        } else {
                            
                            trace("in testNightscoutCredentials, URL responds OK but authentication method is missing and cannot be checked", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info)
                            
                            self.callMessageHandlerInMainThread(title: TextsNightscout.verificationSuccessfulAlertTitle, message: "URL responds OK but authentication method is missing and cannot be checked!")
                            
                        }
                    
                    case (403):
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                        
                        self.callMessageHandlerInMainThread(title: "403: Forbidden Request", message: errorMessage)
                        
                    case (404):
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                        
                        self.callMessageHandlerInMainThread(title: "404: Page Not Found", message: errorMessage)
                        
                    default:
                        
                        trace("in testNightscoutCredentials, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, errorMessage)
                        
                        self.callMessageHandlerInMainThread(title: TextsNightscout.verificationErrorAlertTitle, message: errorMessage)
                        
                    }
                    
                }
                
            })
            
            trace("in testNightscoutCredentials, calling task.resume", log: log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info)
            task.resume()
        }
    }
    
    /// test the Nightscout connection through API v3 (follower setting) and send the result to messageHandler: the access token is exchanged
    /// for a bearer token, then the newest glucose entry is read, so a token that lacks a permission is named in the answer
    /// ("Missing permission api:entries:read")
    private func testNightscoutCredentialsWithApiV3() {
        
        guard var siteUrl = UserDefaults.standard.nightscoutUrl else {return}
        
        // add port number if it exists
        if UserDefaults.standard.nightscoutPort != 0 {
            siteUrl += ":" + UserDefaults.standard.nightscoutPort.description
        }
        
        guard let baseURL = URL(string: siteUrl), var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {return}
        
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        components.path = basePath + "/api/v3/entries"
        components.queryItems = NightscoutFollowerV3.entriesQueryItems(count: 1, type: "sgv", gteMillis: nil, ltMillis: nil)
        
        guard let url = components.url else {return}
        
        let accessToken = UserDefaults.standard.nightscoutToken
        let apiSecretHash = UserDefaults.standard.nightscoutAPIKey?.sha1()
        
        Task { [weak self] in
            
            // a test has to ask the server, not the cache
            NightscoutFollowerV3.tokens.clear()
            
            let authorization = await NightscoutFollowerV3.authorization(baseURL: baseURL, accessToken: accessToken, apiSecretHash: apiSecretHash)
            
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request = authorization.apply(to: request)
            
            guard let self = self else { return }
            
            do {
                
                let (data, response) = try await URLSession.shared.data(for: request)
                
                guard let httpResponse = response as? HTTPURLResponse else { return }
                
                let serverMessage = NightscoutFollowerV3.serverMessage(from: data)
                
                switch httpResponse.statusCode {
                    
                case (200...299):
                    
                    trace("in testNightscoutCredentialsWithApiV3, successful", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info)
                    
                    UserDefaults.standard.timeStampOfLastFollowerConnection = Date()
                    self.callSectionReloadClosureInMainThread()
                    
                    self.callMessageHandlerInMainThread(title: TextsNightscout.verificationSuccessfulAlertTitle, message: TextsNightscout.verificationSuccessfulAlertBody)
                    
                case (401):
                    
                    trace("in testNightscoutCredentialsWithApiV3, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, serverMessage)
                    
                    if accessToken?.trimmingCharacters(in: .whitespaces).toNilIfLength0() != nil {
                        self.callMessageHandlerInMainThread(title: "Token is not valid", message: serverMessage)
                    } else {
                        self.callMessageHandlerInMainThread(title: TextsNightscout.verificationErrorAlertTitle, message: Texts_SettingsView.nightscoutApiV3NeedsToken)
                    }
                    
                case (403):
                    
                    trace("in testNightscoutCredentialsWithApiV3, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, serverMessage)
                    
                    self.callMessageHandlerInMainThread(title: "403: Forbidden Request", message: serverMessage)
                    
                case (404):
                    
                    trace("in testNightscoutCredentialsWithApiV3, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, serverMessage)
                    
                    self.callMessageHandlerInMainThread(title: "404: Page Not Found", message: Texts_SettingsView.nightscoutApiV3NotFound)
                    
                default:
                    
                    trace("in testNightscoutCredentialsWithApiV3, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, serverMessage)
                    
                    self.callMessageHandlerInMainThread(title: TextsNightscout.verificationErrorAlertTitle, message: serverMessage)
                    
                }
                
            } catch {
                
                trace("in testNightscoutCredentialsWithApiV3, error = %{public}@", log: self.log, category: ConstantsLog.categoryNightscoutSettingsViewModel, type: .info, error.localizedDescription)
                
                self.callMessageHandlerInMainThread(title: TextsNightscout.verificationErrorAlertTitle, message: error.localizedDescription)
                
            }
            
        }
        
    }
    
    private func callMessageHandlerInMainThread(title: String, message: String) {
        
        // unwrap messageHandler
        guard let messageHandler = messageHandler else {return}
        
        DispatchQueue.main.async {
            messageHandler(title, message)
        }
        
    }

    private func callSectionReloadClosureInMainThread() {
        guard let sectionReloadClosure = sectionReloadClosure else { return }

        // Settings callbacks can be triggered from URLSession or timer work, so
        // keep the SwiftUI refresh safely on the main thread.
        DispatchQueue.main.async {
            sectionReloadClosure()
        }
    }

    /// Starts a small UI-only refresh timer so the connection age and status dot
    /// keep ageing while the Nightscout settings screen remains open.
    private func startConnectionTimestampRefreshTimer() {
        guard rowGroup == .nightscout else { return }

        connectionTimestampRefreshTimer?.invalidate()
        connectionTimestampRefreshTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.sectionReloadClosure?()
        }
    }

    /// Clears the last known good connection when the Nightscout connection
    /// settings change, because the previous success no longer proves that the
    /// new URL, secret, token, port or enabled state can connect.
    private func resetLastConnectionTimestamp() {
        UserDefaults.standard.timeStampOfLastFollowerConnection = .distantPast
        callSectionReloadClosureInMainThread()
    }
    
}

/// conforms to SettingsViewModelProtocol for all nightscout settings in the first sections screen
extension SettingsViewNightscoutSettingsViewModel: SettingsViewModelProtocol {

    func storeRowReloadClosure(rowReloadClosure: ((Int) -> Void)) {}

    func storeSectionReloadClosure(sectionReloadClosure: @escaping (() -> Void)) {
        self.sectionReloadClosure = sectionReloadClosure
        startConnectionTimestampRefreshTimer()
    }
    

    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {
        self.messageHandler = messageHandler
    }
    
   func completeSettingsViewRefreshNeeded(index: Int) -> Bool {
        return false
    }
    
    func isEnabled(index: Int) -> Bool {
        return true
    }
    
    func onRowSelect(index: Int) -> SettingsSelectedRowAction {
        
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
            
        case .nightscoutEnabled:
            return SettingsSelectedRowAction.nothing
            
        case .nightscoutFollowType:
                // data to be displayed in list from which user needs to pick a live activity type
                var data = [String]()
                var selectedRow: Int?
                var index = 0
                
            let currentNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                
                // get all Nightscout follower types and add the description to data. Search for the type that matches the FightscoutFollowerType that is currently stored in userdefaults.
                for nightscoutFollowType in NightscoutFollowType.allCasesForList {
                    
                    data.append(nightscoutFollowType.descriptionExpanded)
                    
                    if nightscoutFollowType == currentNightscoutFollowType {
                        selectedRow = index
                    }
                    index += 1
                }
                
                return SettingsSelectedRowAction.selectFromList(title: Texts_SettingsView.labelNightscoutFollowType, data: data, selectedRow: selectedRow, actionTitle: nil, cancelTitle: nil, actionHandler: {(index:Int) in
                    
                    // we'll set this here so that we can use it in the else statement for logging
                    let oldNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                    
                    if index != selectedRow {
                        
                        UserDefaults.standard.nightscoutFollowType = NightscoutFollowType(forRowAt: index) ?? .none
                        
                        let newNightscoutFollowType = UserDefaults.standard.nightscoutFollowType
                        
                        trace(
                            "Nightscout follower type was changed from '%{public}@' to '%{public}@'",
                            log: self.log,
                            category: ConstantsLog.categoryNightscoutSettingsViewModel,
                            type: .info,
                            troubleshooting: .standard(.configuration(.aidFollowerChanged(TroubleshootingAIDFollowerMode(newNightscoutFollowType)))),
                            oldNightscoutFollowType.description,
                            newNightscoutFollowType.description
                        )
                    }
                }, cancelHandler: nil, didSelectRowHandler: nil)
            
        case .nightscoutUrl:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.labelNightscoutUrl, message: Texts_SettingsView.giveNightscoutUrl, keyboardType: .URL, text: UserDefaults.standard.nightscoutUrl != nil ? UserDefaults.standard.nightscoutUrl : ConstantsNightscout.defaultNightscoutUrl, placeHolder: nil, actionTitle: nil, cancelTitle: nil, actionHandler: {(nightscouturl: String) in
                
                // if user gave empty string then set to nil
                // if not nil, and if not starting with http or https, add https, and remove ending /
                var enteredURL = nightscouturl.toNilIfLength0()
                
                // assuming that the enteredURL isn't nil, isn't the default value and hasn't been entered without a valid scheme
                if enteredURL != nil && enteredURL != ConstantsNightscout.defaultNightscoutUrl  && !enteredURL!.startsWith("https://http") {
                    
                    // if self doesn't start with http or https, then add https. This might not make sense, but it will guard against throwing fatal errors when trying to get the scheme of the Endpoint
                    if !enteredURL!.startsWith("http://") && !enteredURL!.startsWith("https://") {
                        enteredURL = "https://" + enteredURL!
                    }
                    
                    // if url ends with /, remove it
                    if enteredURL!.last == "/" {
                        enteredURL!.removeLast()
                    }
                    
                    // remove the api path if it exists - useful for people pasting in xDrip+ Base URLs
                    enteredURL = enteredURL!.replacingOccurrences(of: "/api/v1", with: "")
                    
                    // if we've got a valid URL, then let's break it down
                    if let enteredURLComponents = URLComponents(string: enteredURL!) {
                        
                        // pull the port info if it exists and set the port
                        if let port = enteredURLComponents.port {
                            UserDefaults.standard.nightscoutPort = port
                        }
                        
                        // pull the "user" info if it exists and use it to set the API_SECRET
                        if let user = enteredURLComponents.user {
                            UserDefaults.standard.nightscoutAPIKey = user.toNilIfLength0()
                        }
                        
                        // if the user has pasted in a URL with a token, then let's parse it out and use it
                        if let token = enteredURLComponents.queryItems?.first(where: { $0.name == "token" })?.value {
                            UserDefaults.standard.nightscoutToken = token.toNilIfLength0()
                        }
                        
                        // finally, let's make a clean URL with just the scheme and host. We don't need to add anything else as this is basically the only thing we were asking for in the first place.
                        var nighscoutURLComponents = URLComponents()
                        nighscoutURLComponents.scheme = "https"
                        nighscoutURLComponents.host = enteredURLComponents.host?.lowercased()
                        
                        UserDefaults.standard.nightscoutUrl = nighscoutURLComponents.string!
                        
                    }
                    
                } else {
                    
                    // there must be something wrong with the URL the user is trying to add, so let's just ignore it
                    UserDefaults.standard.nightscoutUrl = nil
                    
                }

                self.resetLastConnectionTimestamp()
                
            }, cancelHandler: nil, inputValidator: nil)

        case .nightscoutAPIKey:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.labelNightscoutAPIKey, message:  Texts_SettingsView.giveNightscoutAPIKey, keyboardType: .credential, text: UserDefaults.standard.nightscoutAPIKey, placeHolder: "MyAPISecret123", actionTitle: nil, cancelTitle: nil, actionHandler: {(apiKey: String) in
                UserDefaults.standard.nightscoutAPIKey = apiKey.trimmingCharacters(in: .whitespaces).toNilIfLength0()
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)

        case .port:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.nightscoutPort, message: nil, keyboardType: .numberPad, text: UserDefaults.standard.nightscoutPort != 0 ? UserDefaults.standard.nightscoutPort.description : nil, placeHolder: "1337", fieldTitle: Texts_SettingsView.enterNightscoutPortNumber, actionTitle: nil, cancelTitle: nil, actionHandler: {(port: String) in
                if let port = port.trimmingCharacters(in: .whitespaces).toNilIfLength0() {
                    UserDefaults.standard.nightscoutPort = Int(port) ?? 0
                } else {
                    UserDefaults.standard.nightscoutPort = 0
                }
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)
        
        case .token:
            return SettingsSelectedRowAction.askText(title: Texts_SettingsView.nightscoutToken, message: Texts_SettingsView.giveNightscoutToken, keyboardType: .credential, text: UserDefaults.standard.nightscoutToken, placeHolder: "readable-3f033c4515e623c2", actionTitle: nil, cancelTitle: nil, actionHandler: {(token: String) in
                UserDefaults.standard.nightscoutToken = token.trimmingCharacters(in: .whitespaces).toNilIfLength0()
                self.resetLastConnectionTimestamp()
            }, cancelHandler: nil, inputValidator: nil)
            
        case .testUrlAndAPIKey:
            return .callFunction { [weak self] in
                guard let self else { return }

                // show info that test is started, through the messageHandler
                if let messageHandler = self.messageHandler {
                    messageHandler(TextsNightscout.nightscoutAPIKeyAndURLStartedTitle, TextsNightscout.nightscoutAPIKeyAndURLStartedBody)
                }

                self.testNightscoutCredentials()
            }
            
        case .openNightscout:
            guard let nightscoutURL = UserDefaults.standard.nightscoutUrl,
                  let url = URL(string: nightscoutURL),
                  var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                return .nothing
            }

            if UserDefaults.standard.nightscoutPort != 0 {
                components.port = UserDefaults.standard.nightscoutPort
            }

            if let token = UserDefaults.standard.nightscoutToken {
                components.queryItems = [URLQueryItem(name: "token", value: token)]
            }

            guard let url = components.url else { return .nothing }

            return .openURL(url)

        case .useSchedule:
            return .nothing
            
        case .schedule:
            return .performSegue(withIdentifier: SettingsSegueIdentifier.settingsToSchedule.rawValue, sender: self)
            
        case .uploadSensorStartTime:
            return SettingsSelectedRowAction.nothing
        }
    }
    
    func sectionTitle() -> String? {
        return Texts_SettingsView.sectionTitleNightscout
    }

    func numberOfRows() -> Int {
        
        // if nightscout upload not enabled then only first row is shown
        if UserDefaults.standard.nightscoutEnabled {
            
            // Follower mode normally shows only the connection and action rows.
            // LibreLinkUp also exposes the sensor-start option because it supplies the timestamp.
            if !UserDefaults.standard.isMaster {
                return isLibreLinkUpFollower ? 9 : 8
            }
            
            // if schedule not enabled then show all rows except the last which is to edit the schedule
            if !UserDefaults.standard.nightscoutUseSchedule {
                return Setting.allCases.count - 1
            }
            
            return Setting.allCases.count
            
        } else {
            return 1
        }
    }

    /// LibreLinkUp is currently the only follower service that supplies an authoritative
    /// sensor start timestamp, so the Nightscout option must remain hidden for other sources.
    private var isLibreLinkUpFollower: Bool {
        guard !UserDefaults.standard.isMaster else { return false }

        return UserDefaults.standard.followerDataSourceType == .libreLinkUp || UserDefaults.standard.followerDataSourceType == .libreLinkUpRussia
    }

    func settingsRowText(index: Int) -> String {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutEnabled:
            return Texts_Common.enable
        case .nightscoutFollowType:
            return Texts_SettingsView.labelNightscoutFollowType
        case .nightscoutUrl:
            return Texts_SettingsView.labelNightscoutUrl
        case .nightscoutAPIKey:
            return Texts_SettingsView.labelNightscoutAPIKey
        case .port:
            return Texts_SettingsView.nightscoutPort
        case .token:
            return Texts_SettingsView.nightscoutToken
        case .useSchedule:
            return Texts_SettingsView.enableSchedule
        case .schedule:
            return Texts_SettingsView.schedule
        case .uploadSensorStartTime:
            return Texts_SettingsView.uploadSensorStartTime
        case .testUrlAndAPIKey:
            return Texts_SettingsView.testUrlAndAPIKey
        case .openNightscout:
            return Texts_SettingsView.openNightscout
        }
    }
    
    func accessoryType(index: Int) -> SettingsAccessory {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutFollowType, .nightscoutUrl, .nightscoutAPIKey, .port, .token, .schedule:
            return .disclosure
        case .openNightscout:
            return UserDefaults.standard.nightscoutUrl == nil ? .none : .disclosure
        default:
            return .none
        }
    }
    
    func detailedText(index: Int) -> String? {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }
        
        switch setting {
        case .nightscoutFollowType:
            return UserDefaults.standard.nightscoutFollowType.description
        case .nightscoutUrl:
            return UserDefaults.standard.nightscoutUrl ?? Texts_SettingsView.valueIsRequired
        case .nightscoutAPIKey:
            return UserDefaults.standard.nightscoutAPIKey?.obscured() ?? nil
        case .port:
            return UserDefaults.standard.nightscoutPort != 0 ? UserDefaults.standard.nightscoutPort.description : nil
        case .token:
            return UserDefaults.standard.nightscoutToken?.obscured() ?? ""
        case .openNightscout:
            return UserDefaults.standard.nightscoutUrl == nil ? Texts_HomeView.nightscoutURLMissing : nil
        default:
            return nil
        }
    }

    func settingsToggle(index: Int) -> SettingsToggleControl? {
        guard let setting = Setting(rawValue: index) else { fatalError("Unexpected Section") }

        switch setting {
        case .nightscoutEnabled:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.nightscoutEnabled },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("nightscoutEnabled changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.nightscoutEnabled = isOn
                    self.resetLastConnectionTimestamp()
                }
            )
        case .useSchedule:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.nightscoutUseSchedule },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("useSchedule changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.nightscoutUseSchedule = isOn
                }
            )
        case .uploadSensorStartTime:
            return SettingsToggleControl(
                isOn: { UserDefaults.standard.uploadSensorStartTimeToNS },
                setIsOn: { [weak self] isOn in
                    guard let self else { return }
                    trace("uploadSensorStartTime changed by user to %{public}@", log: self.log, category: ConstantsLog.categorySettingsViewNightscoutSettingsViewModel, type: .info, isOn.description)
                    UserDefaults.standard.uploadSensorStartTimeToNS = isOn
                }
            )
        default:
            return nil
        }
    }
    
    
}

extension SettingsViewNightscoutSettingsViewModel: TimeSchedule {
    
    func serviceName() -> String {
        return "Nightscout"
    }
    
    func getSchedule() -> [Int] {

        var schedule = [Int]()
        
        if let scheduleInSettings = UserDefaults.standard.nightscoutSchedule {
            
            schedule = scheduleInSettings.split(separator: "-").map({Int($0) ?? 0})
            
        }

        return schedule
        
    }
    
    func storeSchedule(schedule: [Int]) {
        
        var scheduleToStore: String?
        
        for entry in schedule {
            
            if scheduleToStore == nil {
                
                scheduleToStore = entry.description
                
            } else {
                
                scheduleToStore = scheduleToStore! + "-" + entry.description
                
            }
            
        }
        
        UserDefaults.standard.nightscoutSchedule = scheduleToStore
        
    }
    
    
}

// MARK: - Send history again

/// Texts of the "Send history again" screen (`NightscoutBackfill`, docs/nightscout-backfill.md). English defaults here, Ukrainian in
/// `uk.lproj/SettingsViews.strings` under `nightscoutBackfill.<key>`.
enum NightscoutBackfillTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("nightscoutBackfill." + key, tableName: "SettingsViews", bundle: .main, value: english, comment: "")
    }

    static var title: String { text("title", "Send History Again") }
    static var introduction: String {
        text("introduction", "Sends the glucose readings, calibrations and treatments stored on this phone to Nightscout again, from the date you choose. Nightscout replaces what it already has, so nothing is duplicated. Use it after the Nightscout database was cleared or moved, or to fill a gap. Keep the app open until it is done.")
    }
    static var startFrom: String { text("startFrom", "Start from") }
    static var sendButton: String { text("sendButton", "Send History") }
    static var confirmTitle: String { text("confirmTitle", "Send history to Nightscout?") }
    /// one %@: the start date and time
    static var confirmMessage: String { text("confirmMessage", "Everything stored on this phone since %@ will be sent again.") }
    static var notConfigured: String { text("notConfigured", "Turn Nightscout on and enter its address and the API secret or token first.") }
    static var treatmentsOnly: String { text("treatmentsOnly", "This phone does not upload glucose to Nightscout in its current mode, so only treatments are sent.") }
    static var lastRun: String { text("lastRun", "Last run") }
    static var status: String { text("status", "Status") }
    static var since: String { text("since", "Since") }
    static var readings: String { text("readings", "Glucose readings sent") }
    static var calibrations: String { text("calibrations", "Calibrations sent") }
    static var treatments: String { text("treatments", "Treatments sent") }
    static var stop: String { text("stop", "Stop") }
    static var resume: String { text("resume", "Continue") }
    static var sendingReadings: String { text("sendingReadings", "Sending glucose readings…") }
    static var sendingCalibrations: String { text("sendingCalibrations", "Sending calibrations…") }
    static var sendingTreatments: String { text("sendingTreatments", "Sending treatments…") }
    static var sendingShort: String { text("sendingShort", "Sending…") }
    /// one %@: when the run finished
    static var finished: String { text("finished", "Finished %@") }
    static var nothingFound: String { text("nothingFound", "Nothing found to send since that date") }
    static var stopped: String { text("stopped", "Stopped. Continue to send the rest.") }
    static var failed: String { text("failed", "Nightscout did not accept the data. Continue to try again.") }
}

/// The row's right-hand side: nothing while idle, "Sending…" while a run goes on.
struct NightscoutBackfillRowLabel: View {
    @ObservedObject private var center = NightscoutBackfillCenter.shared

    var body: some View {
        LabeledContent(NightscoutBackfillTexts.title, value: center.isRunning ? NightscoutBackfillTexts.sendingShort : "")
    }
}

/// Settings > Nightscout > Upload options > Send History Again (xDrip+ `NightscoutBackfillActivity`): pick a date, confirm, watch the progress.
struct NightscoutBackfillView: View {
    @ObservedObject private var center = NightscoutBackfillCenter.shared
    @State private var startDate = NightscoutBackfill.defaultStart(now: Date())
    @State private var confirming = false

    /// the picker offers the span housekeeping keeps data for, up to now
    private var pickerRange: ClosedRange<Date> {
        let now = Date()
        return NightscoutBackfill.earliestStart(now: now)...now
    }

    private var canStart: Bool {
        if case .ready = center.availability { return !center.isRunning }
        return false
    }

    var body: some View {
        Form {
            Section(footer: Text(NightscoutBackfillTexts.introduction)) {
                DatePicker(NightscoutBackfillTexts.startFrom, selection: $startDate, in: pickerRange, displayedComponents: [.date, .hourAndMinute])
                    .disabled(center.isRunning)
                Button(NightscoutBackfillTexts.sendButton) {
                    confirming = true
                }
                .disabled(!canStart)
            }

            if let note = availabilityNote(center.availability) {
                Section {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let progress = center.progress {
                progressSection(progress)
            }
        }
        .navigationTitle(NightscoutBackfillTexts.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(NightscoutBackfillTexts.confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button(NightscoutBackfillTexts.sendButton) {
                center.start(from: startDate)
            }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(String(format: NightscoutBackfillTexts.confirmMessage, Self.formatted(startDate)))
        }
    }

    private func availabilityNote(_ availability: NightscoutBackfillAvailability) -> String? {
        switch availability {
        case .notConfigured:
            return NightscoutBackfillTexts.notConfigured
        case .ready(let includesGlucose):
            return includesGlucose ? nil : NightscoutBackfillTexts.treatmentsOnly
        }
    }

    @ViewBuilder private func progressSection(_ progress: NightscoutBackfillProgress) -> some View {
        Section(header: Text(NightscoutBackfillTexts.lastRun)) {
            LabeledContent(NightscoutBackfillTexts.status, value: statusText(progress))
            LabeledContent(NightscoutBackfillTexts.since, value: Self.formatted(progress.from))
            if progress.outcome == .running {
                if let fraction = NightscoutBackfill.readingsFraction(progress) {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            if progress.includesGlucose {
                LabeledContent(NightscoutBackfillTexts.readings, value: progress.readingsSent.description)
                LabeledContent(NightscoutBackfillTexts.calibrations, value: progress.calibrationsSent.description)
            }
            LabeledContent(NightscoutBackfillTexts.treatments, value: progress.treatmentsSent.description)
            if center.isRunning {
                Button(NightscoutBackfillTexts.stop, role: .destructive) {
                    center.cancel()
                }
            } else if center.canContinue {
                Button(NightscoutBackfillTexts.resume) {
                    center.resume()
                }
            }
        }
    }

    private func statusText(_ progress: NightscoutBackfillProgress) -> String {
        switch progress.outcome {
        case .running:
            switch progress.stage {
            case .readings: return NightscoutBackfillTexts.sendingReadings
            case .calibrations: return NightscoutBackfillTexts.sendingCalibrations
            case .treatments, .finished: return NightscoutBackfillTexts.sendingTreatments
            }
        case .finished:
            if progress.readingsSent + progress.calibrationsSent + progress.treatmentsSent == 0 {
                return NightscoutBackfillTexts.nothingFound
            }
            return String(format: NightscoutBackfillTexts.finished, Self.formatted(progress.finishedAt ?? progress.startedAt))
        case .stopped:
            return NightscoutBackfillTexts.stopped
        case .failed:
            return NightscoutBackfillTexts.failed
        }
    }

    private static func formatted(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
