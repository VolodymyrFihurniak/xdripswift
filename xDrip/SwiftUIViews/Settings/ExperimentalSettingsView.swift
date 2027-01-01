//
//  ExperimentalSettingsView.swift
//  xdrip
//
//  Settings > Experimental features, grouped by theme: chart and Home, trend, glucose prediction,
//  treatments and devices, alarms, restricted mode and power saving. The prediction and insulin
//  models are ported from JugglucoNG.
//

import Charts
import SwiftUI
import UIKit
import UserNotifications

extension SettingsViewGroupedSettingsViewModel {
    /// The Experimental features root section.
    static func experimental() -> SettingsViewGroupedSettingsViewModel {
        SettingsViewGroupedSettingsViewModel(
            title: ExperimentalTexts.text("sectionTitle", "Experimental features"),
            // One row per theme. Every setting that explains itself with more than a few words lives on
            // a screen of its own, where its section footer has the whole width.
            rows: [
                SettingsGroupedRow(
                    id: "experimental.chartAndHome",
                    title: ExperimentalTexts.text("chartAndHome", "Chart and Home"),
                    settingsScreen: { ExperimentalSettingsViewModel.chartAndHomeScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.trend",
                    title: ExperimentalTexts.text("trendGroup", "Trend"),
                    isRelevant: {
                        // The trend engine reads the history of this phone's own sensor, whichever it is.
                        let defaults = UserDefaults.standard
                        return defaults.settingsRelevance.showsOwnSensorSettings
                            || defaults.experimentalTrendEngine || defaults.experimentalTrendEngineCausalFilter
                    },
                    detail: { UserDefaults.standard.experimentalTrendEngine ? Texts_Common.on : Texts_Common.off },
                    settingsScreen: { ExperimentalSettingsViewModel.trendScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.prediction",
                    title: ExperimentalTexts.text("prediction", "Glucose prediction"),
                    detail: { UserDefaults.standard.experimentalPredictionEnabled ? Texts_Common.on : Texts_Common.off },
                    settingsScreen: { ExperimentalSettingsViewModel.predictionScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.treatments",
                    title: ExperimentalTexts.text("treatments", "Treatments and devices"),
                    settingsScreen: { ExperimentalSettingsViewModel.treatmentsScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.alerts",
                    title: ExperimentalTexts.text("alerts", "Alarms"),
                    settingsScreen: { ExperimentalSettingsViewModel.alertsScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.restricted",
                    title: ExperimentalTexts.text("restricted", "Restricted mode"),
                    detail: { RestrictedMode.pin() != nil ? Texts_Common.on : Texts_Common.off },
                    settingsScreen: { ExperimentalSettingsViewModel.restrictedScreen }
                ),
                SettingsGroupedRow(
                    id: "experimental.powerSaving",
                    title: ExperimentalTexts.text("powerSaving", "Power saving"),
                    detail: { ExperimentalSettingsViewModel.title(for: UserDefaults.standard.experimentalPowerSavingMode) },
                    settingsScreen: { ExperimentalSettingsViewModel.powerSavingScreen }
                )
            ]
        )
    }
}

/// The Experimental screen: what is on with its state, what is easy to try, and every theme.
@MainActor
enum ExperimentalOverview {
    private struct Feature {
        /// The theme row whose screen holds it, or the feature's own screen.
        let id: String
        let symbolName: String
        let color: Color
        let title: String
        let isOn: () -> Bool
        let state: () -> String
        let screen: () -> SettingsScreen
    }

    /// Simple switches that only show more or ask for less attention. The rest needs its own screen first.
    private static let candidates: [(id: String, group: ExperimentalSettingsViewModel.Group)] = [
        ("experimental.uncertaintyRibbon", .chartRibbon),
        ("experimental.alerts.smartAlerting", .alerts),
        ("experimental.chartCursor", .chartMain),
        ("experimental.chartExtremes", .chartMain),
        ("experimental.sensorDayCounter", .homeSensor),
        ("experimental.homeQuickLog", .chartMain),
        ("experimental.alerts.signalRestored", .alerts)
    ]
    static let maximumCandidates = 4

    private static func isOn(_ row: SettingsRow) -> Bool {
        guard case let .toggle(isOn, _, _)? = row.control else { return false }
        return isOn()
    }

    /// The names of the switched on rows of a theme: two, then how many more.
    private static func namesOn(_ groups: [ExperimentalSettingsViewModel.Group], extra: [String] = []) -> [String] {
        extra + groups.flatMap { ExperimentalSettingsViewModel(group: $0).settingsRows(sectionID: 0) }
            .filter { $0.isVisible && isOn($0) }.map { $0.title }
    }

    nonisolated static func shortList(_ names: [String]) -> String {
        guard names.count > 2 else { return names.joined(separator: ", ") }
        return names.prefix(2).joined(separator: ", ") + String(format: ExperimentalTexts.text("overview.more", " and %d more"), names.count - 2)
    }

    private static func chartNames() -> [String] { namesOn([.chartMain, .chartRibbon, .homeSensor]) }

    private static func alarmNames() -> [String] {
        let defaults = UserDefaults.standard
        var extra: [String] = []
        if ExperimentalQuietWindow.until() != nil { extra.append(ExperimentalTexts.text("quietWindow", "Quiet window")) }
        if defaults.experimentalDeltaRunCount > 0 { extra.append(ExperimentalTexts.text("deltaRun", "Fast change over 5-minute intervals")) }
        if defaults.experimentalSameDirectionSuppressionMinutes > 0 {
            extra.append(ExperimentalTexts.text("sameDirection", "Fast Drop and predicted low: one alarm"))
        }
        return namesOn([.alerts], extra: extra)
    }

    private static func features() -> [Feature] {
        typealias Screens = ExperimentalSettingsViewModel
        let defaults = UserDefaults.standard
        let insulin = ConstantsAppColors.insulinOnBoard
        var features = [
            Feature(id: "prediction", symbolName: "chart.line.uptrend.xyaxis", color: ConstantsAppColors.accent,
                    title: ExperimentalTexts.text("prediction", "Glucose prediction"),
                    isOn: { defaults.experimentalPredictionEnabled }, state: { ExperimentalPredictionVerdict.current().overviewText },
                    screen: { Screens.predictionScreen }),
            Feature(id: "doseCalculator", symbolName: "function", color: insulin, title: ExperimentalTexts.text("doseCalculator", "Dose calculator"),
                    isOn: { defaults.experimentalDoseCalculatorEnabled || defaults.experimentalUncoveredInsulinWarning },
                    state: {
                        defaults.experimentalDoseCalculatorEnabled ? ExperimentalTexts.text("overview.doseCalculator", "under a carb entry")
                            : ExperimentalTexts.text("uncoveredInsulinToggle", "Uncovered insulin warning")
                    }, screen: { Screens.doseCalculatorScreen }),
            Feature(id: "doseHints", symbolName: "lightbulb", color: insulin, title: ExperimentalTexts.text("doseHintsTitle", "Dose hints"),
                    isOn: { defaults.experimentalDoseHintsEnabled }, state: { ExperimentalTexts.text("overview.doseHints", "a line on the Home chart") },
                    screen: { Screens.doseHintsScreen }),
            Feature(id: "insulins", symbolName: "drop.fill", color: insulin, title: ExperimentalTexts.text("overview.insulins", "Insulin curves"),
                    isOn: { defaults.experimentalInsulinsEnabled }, state: { defaults.experimentalBolusInsulin.shortName },
                    screen: { Screens.insulinScreen }),
            Feature(id: "powerSaving", symbolName: "battery.50percent", color: ConstantsAppColors.caution,
                    title: ExperimentalTexts.text("powerSaving", "Power saving"), isOn: { defaults.experimentalPowerSavingMode != .off },
                    state: {
                        defaults.experimentalPowerSavingMode == .automatic ? ExperimentalTexts.text("overview.powerAutomatic", "by itself, when the charge is low")
                            : ExperimentalTexts.text("overview.powerOn", "always, except while charging")
                    }, screen: { Screens.powerSavingScreen })
        ]
        features += [
            Feature(id: "trend", symbolName: "arrow.up.right", color: ConstantsAppColors.accent, title: ExperimentalTexts.text("trendEngine", "Trend engine"),
                    isOn: { defaults.experimentalTrendEngine }, state: { ExperimentalSettingsViewModel.explanation("experimental.trendEngine") ?? "" },
                    screen: { Screens.trendScreen }),
            Feature(id: "foodPhoto", symbolName: "camera.fill", color: ConstantsAppColors.carbsOnBoard, title: ExperimentalTexts.text("foodPhoto.title", "Food photo"),
                    isOn: { defaults.experimentalFoodPhotoEnabled }, state: { ExperimentalTexts.text("overview.foodPhoto", "estimates carbs in a carb entry") },
                    screen: { Screens.foodPhotoScreen }),
            Feature(id: "pens", symbolName: "pencil.tip", color: insulin, title: ExperimentalTexts.text("pens", "Insulin pens"),
                    isOn: { !InsulinPenStore.pens().isEmpty }, state: { count(InsulinPenStore.pens().count) }, screen: { Screens.pensScreen }),
            Feature(id: "meters", symbolName: "drop.triangle", color: ConstantsAppColors.urgent, title: ExperimentalTexts.text("meter.title", "Glucose meters (Bluetooth)"),
                    isOn: { GlucoseMeterStore.meter() != nil }, state: { GlucoseMeterStore.meter()?.name ?? "" }, screen: { Screens.metersScreen }),
            Feature(id: "glucoMen", symbolName: "wave.3.right", color: ConstantsAppColors.urgent, title: ExperimentalTexts.text("glucoMen.title", "GlucoMen (NFC)"),
                    isOn: { !GlucoMenStore.meters().isEmpty }, state: { count(GlucoMenStore.meters().count) }, screen: { Screens.glucoMenScreen }),
            Feature(id: "nightscoutIob", symbolName: "cloud.fill", color: ConstantsAppColors.accent, title: ExperimentalTexts.text("nightscoutIob", "IOB and COB through Nightscout"),
                    isOn: { defaults.experimentalNightscoutIobUpload || defaults.experimentalNightscoutIobFollow },
                    state: { shortList(namesOn([.nightscoutIob])) }, screen: { Screens.nightscoutIobScreen }),
            Feature(id: "healthActivity", symbolName: "figure.run", color: ConstantsAppColors.normal, title: ExperimentalTexts.text("healthActivity.title", "Apple Health activity"),
                    isOn: { !namesOn([.healthActivity]).isEmpty }, state: { shortList(namesOn([.healthActivity])) }, screen: { Screens.healthActivityScreen })
        ]
        features += [
            Feature(id: "alerts", symbolName: "bell.fill", color: ConstantsAppColors.urgent, title: ExperimentalTexts.text("alerts", "Alarms"),
                    isOn: { !alarmNames().isEmpty }, state: { shortList(alarmNames()) }, screen: { Screens.alertsScreen }),
            Feature(id: "chart", symbolName: "house.fill", color: ConstantsAppColors.accent, title: ExperimentalTexts.text("chartAndHome", "Chart and Home"),
                    isOn: { !chartNames().isEmpty }, state: { shortList(chartNames()) }, screen: { Screens.chartAndHomeScreen }),
            Feature(id: "restricted", symbolName: "lock.fill", color: ConstantsAppColors.caution, title: ExperimentalTexts.text("restricted", "Restricted mode"),
                    isOn: { RestrictedMode.pin() != nil }, state: { ExperimentalTexts.text("overview.restricted", "Settings and Devices ask for a PIN") },
                    screen: { Screens.restrictedScreen })
        ]
        return features
    }

    private static func count(_ number: Int) -> String {
        String(format: ExperimentalTexts.text("overview.devices", "devices: %d"), number)
    }

    private static func themeIcon(_ id: String) -> (symbolName: String, color: Color) {
        switch id {
        case "experimental.chartAndHome": return ("house.fill", ConstantsAppColors.accent)
        case "experimental.trend": return ("arrow.up.right", ConstantsAppColors.accent)
        case "experimental.prediction": return ("chart.line.uptrend.xyaxis", ConstantsAppColors.accent)
        case "experimental.treatments": return ("syringe", ConstantsAppColors.insulinOnBoard)
        case "experimental.alerts": return ("bell.fill", ConstantsAppColors.urgent)
        case "experimental.restricted": return ("lock.fill", ConstantsAppColors.caution)
        default: return ("battery.50percent", ConstantsAppColors.caution)
        }
    }

    private static func themeText(_ id: String) -> String {
        func functions(_ groups: [ExperimentalSettingsViewModel.Group]) -> String {
            let rows = groups.flatMap { ExperimentalSettingsViewModel(group: $0).settingsRows(sectionID: 0) }.filter { $0.isVisible }
            return String(format: ExperimentalTexts.text("overview.functions", "Settings: %d"), rows.count)
        }
        switch id {
        case "experimental.chartAndHome": return functions([.chartMain, .chartRibbon, .homeSensor])
        case "experimental.trend": return ExperimentalTexts.text("overview.trend", "how the arrow is worked out")
        case "experimental.prediction": return ExperimentalTexts.text("overview.prediction", "the next hours, and its warnings")
        case "experimental.treatments": return ExperimentalTexts.text("overview.treatments", "insulins, pens, meters, food, activity")
        case "experimental.alerts": return functions([.quietWindow, .alerts])
        case "experimental.restricted": return ExperimentalTexts.text("overview.restrictedTheme", "a PIN for a child's phone")
        default: return ExperimentalTexts.text("overview.powerTheme", "less battery on what can wait")
        }
    }

    static func sections(of themes: SettingsViewGroupedSettingsViewModel, sectionIDBase: Int) -> [SettingsSectionModel] {
        // Chosen once per visit, so a switch stays under the finger after it is turned on.
        let offered = candidates.filter { candidate in
            ExperimentalSettingsViewModel.row(candidate.id, in: candidate.group).map { $0.isVisible && !isOn($0) } ?? false
        }.prefix(maximumCandidates)
        func icon(_ symbolName: String, _ color: Color) -> SettingsIcon {
            SettingsIcon(symbolName: symbolName, color: color, backgroundColor: color.opacity(0.18))
        }
        let on = SettingsSectionModel(id: sectionIDBase) {
            SettingsSection(title: ExperimentalTexts.text("overview.on", "On for you"), rows: features().filter { $0.isOn() }.map { feature in
                SettingsRow(id: "experimental.on." + feature.id, title: feature.title, subtitle: feature.state(), isSearchable: false,
                            icon: icon(feature.symbolName, feature.color), accessory: .disclosure, action: .settingsScreen(feature.screen))
            })
        }
        let offer = SettingsSectionModel(id: sectionIDBase + 1) {
            let rows = offered.compactMap { candidate -> SettingsRow? in
                guard var row = ExperimentalSettingsViewModel.row(candidate.id, in: candidate.group) else { return nil }
                row.isSearchable = false
                row.reloadScope = .all
                return row
            }
            return SettingsSection(title: ExperimentalTexts.text("overview.try", "Worth trying"), rows: rows + [ExperimentalSettingsViewModel.recommendedSetRow()])
        }
        let all = SettingsSectionModel(id: sectionIDBase + 2) {
            SettingsSection(title: ExperimentalTexts.text("overview.themes", "By theme"), rows: themes.settingsRows(sectionID: sectionIDBase).map { theme in
                var row = theme
                let look = themeIcon(row.id)
                row.icon = icon(look.symbolName, look.color)
                row.subtitle = themeText(row.id)
                return row
            })
        }
        return [on, offer, all]
    }
}

struct ExperimentalSettingsViewModel: SettingsNativeSectionProvider {
    enum Group { case chartMain, chartRibbon, homeSensor, trend, predictionMain, predictionHorizon, predictionNumbers, predictionTrend, predictionAdaptive, predictionModel, predictionAlert, predictionAccuracy, predictionNightscout, nightscoutIob, insulins, powerSaving, alerts, quietWindow, doseHints, restricted, pens, meters, meterCalibration, glucoMen, journalCalibration, foodPhoto, healthActivity, doseCalculator, doseNumbers }
    let group: Group

    /// How the Home chart draws glucose, and what Home shows about the sensor.
    static var chartAndHomeScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("chartAndHome", "Chart and Home"),
                       introduction: { ExperimentalTexts.text("chartAndHomeIntroduction", "Experimental. How the Home chart draws glucose, and what Home shows about the sensor.") },
                       providers: { [ExperimentalSettingsViewModel(group: .chartMain), ExperimentalSettingsViewModel(group: .chartRibbon),
                                     ExperimentalSettingsViewModel(group: .homeSensor)] })
    }

    /// JugglucoNG's trend engine and its causal filter.
    static var trendScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("trendGroup", "Trend"),
                       introduction: { ExperimentalTexts.text("trendIntroduction", "Experimental. Changes the trend and the arrow of a sensor this phone reads, never the glucose value.") },
                       providers: { [ExperimentalSettingsViewModel(group: .trend)] })
    }

    /// Insulin curves and pens, glucose meters and sharing insulin on board through Nightscout.
    static var treatmentsScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("treatments", "Treatments and devices"),
                       introduction: { ExperimentalTexts.text("treatmentsIntroduction", "Experimental. Insulin curves and the NovoPen reader, Bluetooth glucose meters, and sharing insulin and carbs on board through Nightscout.") },
                       providers: { [
                           SettingsViewGroupedSettingsViewModel(title: ExperimentalTexts.text("treatmentsInsulin", "Insulin"),
                                                                rows: [ExperimentalSettingsViewModel.insulinsGroupedRow(), ExperimentalSettingsViewModel.pensGroupedRow()]),
                           SettingsViewGroupedSettingsViewModel(title: ExperimentalTexts.text("treatmentsGlucose", "Glucose"),
                                                                rows: [ExperimentalSettingsViewModel.metersGroupedRow(), ExperimentalSettingsViewModel.glucoMenGroupedRow()]),
                           ExperimentalSettingsViewModel(group: .journalCalibration),
                           SettingsViewGroupedSettingsViewModel(title: "Nightscout", rows: [ExperimentalSettingsViewModel.nightscoutIobGroupedRow()]),
                           SettingsViewGroupedSettingsViewModel(title: ExperimentalTexts.text("treatmentsMeals", "Meals"),
                                                                rows: [ExperimentalSettingsViewModel.foodPhotoGroupedRow(), ExperimentalSettingsViewModel.doseCalculatorGroupedRow()]),
                           SettingsViewGroupedSettingsViewModel(title: ExperimentalTexts.text("treatmentsActivity", "Activity"),
                                                                rows: [ExperimentalSettingsViewModel.healthActivityGroupedRow()])
                       ] })
    }

    private static func insulinsGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.insulins",
            title: ExperimentalTexts.text("insulins", "Insulins"),
            detail: { UserDefaults.standard.experimentalInsulinsEnabled ? Texts_Common.on : Texts_Common.off },
            settingsScreen: { ExperimentalSettingsViewModel.insulinScreen }
        )
    }

    private static func pensGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.pens",
            title: ExperimentalTexts.text("pens", "Insulin pens"),
            detail: { String(InsulinPenStore.pens().count) },
            settingsScreen: { ExperimentalSettingsViewModel.pensScreen }
        )
    }

    private static func metersGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.meters",
            title: ExperimentalTexts.text("meter.title", "Glucose meters (Bluetooth)"),
            detail: { GlucoseMeterStore.meter()?.name ?? "" },
            settingsScreen: { ExperimentalSettingsViewModel.metersScreen }
        )
    }

    private static func glucoMenGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.glucoMen",
            title: ExperimentalTexts.text("glucoMen.title", "GlucoMen (NFC)"),
            detail: { String(GlucoMenStore.meters().count) },
            settingsScreen: { ExperimentalSettingsViewModel.glucoMenScreen }
        )
    }

    private static func doseCalculatorGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.doseCalculator",
            title: ExperimentalTexts.text("doseCalculator", "Dose calculator"),
            detail: {
                UserDefaults.standard.experimentalDoseCalculatorEnabled || UserDefaults.standard.experimentalUncoveredInsulinWarning
                    ? Texts_Common.on : Texts_Common.off
            },
            settingsScreen: { ExperimentalSettingsViewModel.doseCalculatorScreen }
        )
    }

    /// Glucy's dose calculator and uncovered insulin warning, with the numbers they use.
    static var doseCalculatorScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("doseCalculator", "Dose calculator"),
                       introduction: { ExperimentalTexts.text("doseCalculatorIntroduction", "Experimental. Works out a dose under a new carb entry and warns about insulin that food does not cover. Arithmetic on your own numbers, never medical advice.") },
                       providers: { [ExperimentalSettingsViewModel(group: .doseCalculator), ExperimentalSettingsViewModel(group: .doseNumbers)] })
    }

    private static func foodPhotoGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.foodPhoto",
            title: ExperimentalTexts.text("foodPhoto.title", "Food photo"),
            detail: { UserDefaults.standard.experimentalFoodPhotoEnabled ? Texts_Common.on : Texts_Common.off },
            settingsScreen: { ExperimentalSettingsViewModel.foodPhotoScreen }
        )
    }

    private static func healthActivityGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.healthActivity",
            title: ExperimentalTexts.text("healthActivity.title", "Apple Health activity"),
            detail: {
                let defaults = UserDefaults.standard
                return defaults.healthActivityWorkoutsEnabled || defaults.healthActivityShowsSteps || defaults.healthActivityShowsHeartRate
                    || defaults.healthActivityShowsBloodPressure || defaults.healthActivityShowsRestingHeartRate
                    ? Texts_Common.on : Texts_Common.off
            },
            settingsScreen: { ExperimentalSettingsViewModel.healthActivityScreen }
        )
    }

    private static func nightscoutIobGroupedRow() -> SettingsGroupedRow {
        SettingsGroupedRow(
            id: "experimental.nightscoutIob",
            title: ExperimentalTexts.text("nightscoutIob", "IOB and COB through Nightscout"),
            detail: { UserDefaults.standard.experimentalNightscoutIobUpload || UserDefaults.standard.experimentalNightscoutIobFollow ? Texts_Common.on : Texts_Common.off },
            settingsScreen: { ExperimentalSettingsViewModel.nightscoutIobScreen }
        )
    }

    /// The forecast itself: how it looks now, how far it reaches, how far off it is, and the person's own numbers.
    /// What is rarely changed is on the screens the last section opens.
    static var predictionScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("prediction", "Glucose prediction"),
                       providers: { [ExperimentalSettingsViewModel(group: .predictionMain), ExperimentalSettingsViewModel(group: .predictionHorizon),
                                     ExperimentalSettingsViewModel(group: .predictionAccuracy), ExperimentalSettingsViewModel(group: .predictionNumbers),
                                     SettingsViewGroupedSettingsViewModel(title: ExperimentalTexts.text("predictionRest", "More"), rows: predictionGroupedRows())] })
    }

    private static func predictionGroupedRows() -> [SettingsGroupedRow] {
        [
            SettingsGroupedRow(
                id: "experimental.prediction.more",
                title: ExperimentalTexts.text("predictionMore", "Learning, body weight, times of day"),
                settingsScreen: { ExperimentalSettingsViewModel.predictionMoreScreen }
            ),
            SettingsGroupedRow(
                id: "experimental.prediction.alerts",
                title: ExperimentalTexts.text("predictedAlertsTitle", "Predicted alerts"),
                settingsScreen: { ExperimentalSettingsViewModel.predictionAlertsScreen }
            ),
            SettingsGroupedRow(
                id: "experimental.prediction.doseHints",
                title: ExperimentalTexts.text("doseHintsTitle", "Dose hints"),
                detail: { UserDefaults.standard.experimentalDoseHintsEnabled ? Texts_Common.on : Texts_Common.off },
                settingsScreen: { ExperimentalSettingsViewModel.doseHintsScreen }
            ),
            SettingsGroupedRow(
                id: "experimental.prediction.nightscoutUpload",
                title: "Nightscout",
                detail: { UserDefaults.standard.experimentalNightscoutPredictionEnabled ? Texts_Common.on : Texts_Common.off },
                settingsScreen: { ExperimentalSettingsViewModel.predictionNightscoutScreen }
            )
        ]
    }

    /// What the forecast takes into account beyond the three numbers.
    static var predictionMoreScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("predictionMoreTitle", "More about the forecast"),
                       providers: { [ExperimentalSettingsViewModel(group: .predictionTrend), ExperimentalSettingsViewModel(group: .predictionAdaptive),
                                     ExperimentalSettingsViewModel(group: .predictionModel)] })
    }

    static var predictionAlertsScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("predictedAlertsTitle", "Predicted alerts"),
                       providers: { [ExperimentalSettingsViewModel(group: .predictionAlert)] })
    }

    static var doseHintsScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("doseHintsTitle", "Dose hints"),
                       providers: { [ExperimentalSettingsViewModel(group: .doseHints)] })
    }

    static var predictionNightscoutScreen: SettingsScreen {
        SettingsScreen(title: "Nightscout", providers: { [ExperimentalSettingsViewModel(group: .predictionNightscout)] })
    }

    static var nightscoutIobScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("nightscoutIob", "IOB and COB through Nightscout"),
                       introduction: { ExperimentalTexts.text("nightscoutIobIntroduction", "Experimental. The phone that logs the treatments can upload its insulin on board and carbs on board to Nightscout, and a phone that follows Nightscout can show them. The layout is JugglucoNG's, so the two apps can follow each other.") },
                       providers: { [ExperimentalSettingsViewModel(group: .nightscoutIob)] })
    }

    static var insulinScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("insulins", "Insulins"),
                       introduction: { ExperimentalTexts.text("insulinsIntroduction", "Experimental. Each insulin has its own action curve, from JugglucoNG's catalogue. A bolus or basal injection uses the insulin named in its notes; the treatment editor offers a choice. Otherwise the defaults below apply.") },
                       providers: { [ExperimentalSettingsViewModel(group: .insulins)] })
    }

    static var metersScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("meter.title", "Glucose meters (Bluetooth)"),
                       introduction: { ExperimentalTexts.text("meter.introduction", "Experimental and not yet confirmed on a real meter. Reads finger-stick readings from a Bluetooth glucose meter (the standard Glucose Profile: Contour Next One, Accu-Chek Guide and Instant, CareSens and others; or OneTouch Verio) and logs them as BG checks.") },
                       providers: { [ExperimentalSettingsViewModel(group: .meters), ExperimentalSettingsViewModel(group: .meterCalibration)] })
    }

    static var glucoMenScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("glucoMen.title", "GlucoMen (NFC)"),
                       introduction: { ExperimentalTexts.text("glucoMen.introduction", "Experimental and not yet confirmed on a real meter. Reads the results stored in a GlucoMen Aero 2K over NFC and logs the glucose results as BG checks and the ketone results as notes. Ported from xDrip+.") },
                       providers: { [ExperimentalSettingsViewModel(group: .glucoMen)] })
    }

    static var foodPhotoScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("foodPhoto.title", "Food photo"),
                       introduction: { ExperimentalTexts.text("foodPhoto.introduction", "Experimental and not yet tried on a real phone. Estimates the carbs of a meal from a photo: the depth camera measures how much food there is and a model says what it is. You always check the result before it is used.") },
                       providers: { [ExperimentalSettingsViewModel(group: .foodPhoto)] })
    }

    static var healthActivityScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("healthActivity.title", "Apple Health activity"),
                       introduction: { ExperimentalTexts.text("healthActivity.introduction", "Experimental and not yet tried on a real phone. Reads your workouts, steps, heart rate and blood pressure from Apple Health. Finished workouts become exercise treatments, with an intensity, that the forecast takes into account. Steps, heart rate and blood pressure are drawn along the bottom of the Home chart, blood pressure also in the Treatments list, and resting heart rate in Statistics. Nothing is written to Apple Health.") },
                       providers: { [ExperimentalSettingsViewModel(group: .healthActivity)] })
    }

    /// When the workouts were last read, in words.
    static func healthActivityLastImportText(now: Date = Date()) -> String {
        guard let lastSync = UserDefaults.standard.object(forKey: HealthActivityKey.lastSync) as? Date else {
            return ExperimentalTexts.text("healthActivity.never", "Not yet")
        }
        return lastSync.daysAndHoursAgo(appendAgo: true)
    }

    static var pensScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("pens", "Insulin pens"),
                       introduction: { ExperimentalTexts.text("pensIntroduction", "Experimental and not yet confirmed on a real pen. Reads the dose log of a NovoPen 6 or NovoPen Echo Plus over NFC, and of an InPen or a Pendiq 2.0 over Bluetooth, and adds the doses to the treatments.") },
                       providers: { [ExperimentalSettingsViewModel(group: .pens)] })
    }

    static var alertsScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("alerts", "Alarms"),
                       introduction: { ExperimentalTexts.text("alertsIntroduction", "Experimental additions to the alarms, from JugglucoNG and xDrip+. All are off by default.") },
                       providers: { [ExperimentalSettingsViewModel(group: .quietWindow), ExperimentalSettingsViewModel(group: .alerts)] })
    }

    static var restrictedScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("restricted", "Restricted mode"),
                       introduction: { ExperimentalTexts.text("restrictedIntroduction", "Experimental. Locks the Settings and Devices tabs behind a PIN, for a child's or another person's phone.") },
                       providers: { [ExperimentalSettingsViewModel(group: .restricted)] })
    }

    static var powerSavingScreen: SettingsScreen {
        SettingsScreen(title: ExperimentalTexts.text("powerSaving", "Power saving"),
                       introduction: { ExperimentalTexts.text("powerSavingIntroduction", "Experimental. Spends less battery on what can wait. Readings, alarms, the predicted low alert and the watch are never slowed down.") },
                       providers: { [ExperimentalSettingsViewModel(group: .powerSaving)] })
    }

    static func title(for mode: ExperimentalPowerSavingMode) -> String {
        switch mode {
        case .off: return ExperimentalTexts.text("powerSavingOff", "Off")
        case .on: return ExperimentalTexts.text("powerSavingOn", "On")
        case .automatic: return ExperimentalTexts.text("powerSavingAutomatic", "Automatic")
        }
    }

    /// Whether power saving applies right now, and why not while charging.
    static func powerSavingStatusText() -> String {
        if ExperimentalPowerSaving.isActive() { return ExperimentalTexts.text("powerSavingActive", "Saving") }
        if UserDefaults.standard.experimentalPowerSavingMode != .off, ExperimentalPowerSaving.battery().charging {
            return ExperimentalTexts.text("powerSavingCharging", "Charging, not saving")
        }
        return ExperimentalTexts.text("powerSavingInactive", "Not saving")
    }

    /// Glucose drawn as dots or as a line.
    static func chartStyleRow() -> SettingsRow {
        SettingsRow(id: "experimental.chartStyle", title: ExperimentalTexts.text("chartStyle", "Glucose on the chart"), accessory: .none,
                    control: .menu(options: {
                        let selected = UserDefaults.standard.experimentalGlucoseChartStyle
                        return ExperimentalGlucoseChartStyle.allCases.map { SettingsMenuOption(title: title(for: $0), isSelected: $0 == selected) }
                    }, selectOption: { index in
                        let styles = ExperimentalGlucoseChartStyle.allCases
                        guard styles.indices.contains(index) else { return }
                        UserDefaults.standard.experimentalGlucoseChartStyle = styles[index]
                    }))
    }

    /// Turns on the experimental features that only show more, after a confirmation.
    static func recommendedSetRow() -> SettingsRow {
        SettingsRow(id: "experimental.recommended", title: ExperimentalTexts.text("recommendedTitle", "Recommended set"),
                    detail: ExperimentalRecommendedSet.isApplied() ? Texts_Common.on : nil,
                    control: .custom(content: { AnyView(ExperimentalRecommendedSetButton()) }))
    }

    /// JugglucoNG's "day N / T" for the sensor on Home.
    static func sensorDayCounterRow() -> SettingsRow {
        SettingsRow(id: "experimental.sensorDayCounter", title: ExperimentalTexts.text("sensorDayCounter", "Sensor day counter"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalSensorDayCounter },
                                     setIsOn: { UserDefaults.standard.experimentalSensorDayCounter = $0 }))
    }

    /// JugglucoNG's trend engine for the slope and arrow of the sensor's readings. Values are untouched.
    static func trendEngineRow() -> SettingsRow {
        SettingsRow(id: "experimental.trendEngine", title: ExperimentalTexts.text("trendEngine", "Trend engine"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalTrendEngine },
                                     setIsOn: { UserDefaults.standard.experimentalTrendEngine = $0 }))
    }

    /// The trend engine reads the readings as JugglucoNG's causal filter estimates them. Needs the trend engine.
    static func trendEngineCausalFilterRow() -> SettingsRow {
        SettingsRow(id: "experimental.trendEngineCausalFilter", title: ExperimentalTexts.text("trendEngineCausalFilter", "Trend engine: causal filter"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalTrendEngineCausalFilter },
                                     setIsOn: { UserDefaults.standard.experimentalTrendEngineCausalFilter = $0 }))
    }

    /// JugglucoNG's cursor on the main chart: time, glucose and the insulin on board at that moment.
    static func chartCursorRow() -> SettingsRow {
        SettingsRow(id: "experimental.chartCursor", title: ExperimentalTexts.text("chartCursor", "Chart cursor"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalChartCursorEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalChartCursorEnabled = $0 }))
    }

    /// Glucy's lowest and highest value of the chart's window, each with a dashed line to its reading.
    static func chartExtremesRow() -> SettingsRow {
        SettingsRow(id: "experimental.chartExtremes", title: ExperimentalTexts.text("chartExtremes", "Lowest and highest values"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalChartExtremesEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalChartExtremesEnabled = $0 }))
    }

    /// Glucy's workout bars and the lines of sensor starts and site changes.
    static func chartEventMarksRow() -> SettingsRow {
        SettingsRow(id: "experimental.chartEvents", title: ExperimentalTexts.text("chartEvents", "Sensor, site and workout marks"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalChartEventMarksEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalChartEventMarksEnabled = $0 }))
    }

    /// Glucy's calendar button on the chart.
    static func chartDateJumpRow() -> SettingsRow {
        SettingsRow(id: "experimental.chartDateJump", title: ExperimentalTexts.text("chartDateJump", "Jump to a date button"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalChartDateJumpEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalChartDateJumpEnabled = $0 }))
    }

    /// Glucy's quick log button on the chart.
    static func homeQuickLogRow() -> SettingsRow {
        SettingsRow(id: "experimental.homeQuickLog", title: ExperimentalTexts.text("homeQuickLog", "Quick log button"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalHomeQuickLogEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalHomeQuickLogEnabled = $0 }))
    }

    /// Glucy's colours of the glucose bands and size of the glucose dots.
    static func glucoseColoursRow() -> SettingsRow {
        let title = ExperimentalTexts.text("colours.open", "Colours and dot size")
        return SettingsRow(id: "experimental.colours", title: title,
                           control: .custom(content: { AnyView(NavigationLink(title) { ExperimentalGlucoseColoursView() }) }))
    }

    /// JugglucoNG's uncertainty ribbon around readings of Sibionics Adaptive V2.
    static func uncertaintyRibbonRow() -> SettingsRow {
        SettingsRow(id: "experimental.uncertaintyRibbon", title: ExperimentalTexts.text("uncertaintyRibbon", "Likely range around readings"),
                    control: .toggle(isOn: { UserDefaults.standard.experimentalUncertaintyRibbonEnabled },
                                     setIsOn: { UserDefaults.standard.experimentalUncertaintyRibbonEnabled = $0 }))
    }

    static func title(for style: ExperimentalGlucoseChartStyle) -> String {
        switch style {
        case .points: return ExperimentalTexts.text("chartStylePoints", "Points")
        case .line: return ExperimentalTexts.text("chartStyleLine", "Line")
        }
    }

    func settingsRows(sectionID: Int) -> [SettingsRow] {
        rows().map { row in
            var row = row
            row.subtitle = row.subtitle ?? Self.explanation(row.id)
            return row
        }
    }

    /// One row of a group, for the overview.
    static func row(_ id: String, in group: Group) -> SettingsRow? {
        ExperimentalSettingsViewModel(group: group).settingsRows(sectionID: 0).first { $0.id == id }
    }

    private func rows() -> [SettingsRow] {
        let defaults = UserDefaults.standard
        switch group {
        case .doseCalculator:
            return [
                SettingsRow(id: "experimental.doseCalculator.enabled", title: ExperimentalTexts.text("doseCalculatorToggle", "Calculator under carb entries"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalDoseCalculatorEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalDoseCalculatorEnabled = $0 }),
                            reloadScope: .all),
                SettingsRow(id: "experimental.doseCalculator.warning", title: ExperimentalTexts.text("uncoveredInsulinToggle", "Uncovered insulin warning"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalUncoveredInsulinWarning },
                                             setIsOn: { UserDefaults.standard.experimentalUncoveredInsulinWarning = $0 }),
                            reloadScope: .all),
                SettingsRow(id: "experimental.doseCalculator.warningNoCarbs", title: ExperimentalTexts.text("uncoveredInsulinNoCarbs", "Also without logged carbs"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalUncoveredInsulinWithoutCarbs },
                                             setIsOn: { UserDefaults.standard.experimentalUncoveredInsulinWithoutCarbs = $0 }),
                            isEnabled: defaults.experimentalUncoveredInsulinWarning)
            ]
        case .doseNumbers:
            let isMgDl = defaults.bloodGlucoseUnitIsMgDl
            let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
            let target = DoseHintCalculator.targetRange
            let sensitivityRange = ExperimentalPredictionModel.insulinSensitivityRange
            return [
                numberRow(id: "experimental.doseCalculator.carbRatio", title: ExperimentalTexts.text("predictionCarbRatio", "Carb ratio (grams per unit)"),
                          value: defaults.experimentalPredictionCarbRatio, unit: "g", fractionDigits: 1,
                          range: ExperimentalPredictionModel.carbRatioRange, isEnabled: true) { value in
                    UserDefaults.standard.experimentalPredictionCarbRatio = value
                },
                numberRow(id: "experimental.doseCalculator.sensitivity", title: ExperimentalTexts.text("predictionSensitivity", "Insulin sensitivity (per unit)"),
                          value: defaults.experimentalPredictionInsulinSensitivityMgDl.mgDlToMmol(mgDl: isMgDl),
                          unit: unit, fractionDigits: isMgDl ? 0 : 1,
                          range: sensitivityRange.lowerBound.mgDlToMmol(mgDl: isMgDl)...sensitivityRange.upperBound.mgDlToMmol(mgDl: isMgDl),
                          isEnabled: true) { value in
                    UserDefaults.standard.experimentalPredictionInsulinSensitivityMgDl = isMgDl ? value : value / ConstantsBloodGlucose.mgDlToMmoll
                },
                numberRow(id: "experimental.doseCalculator.target", title: ExperimentalTexts.text("doseTarget", "Dose target"),
                          value: defaults.experimentalDoseTargetMgDl.mgDlToMmol(mgDl: isMgDl),
                          unit: unit, fractionDigits: isMgDl ? 0 : 1,
                          range: target.lowerBound.mgDlToMmol(mgDl: isMgDl)...target.upperBound.mgDlToMmol(mgDl: isMgDl),
                          isEnabled: true) { value in
                    UserDefaults.standard.experimentalDoseTargetMgDl = isMgDl ? value : value / ConstantsBloodGlucose.mgDlToMmoll
                },
                Self.periodsRow(id: "experimental.doseCalculator.periods")
            ]
        case .chartMain:
            return [Self.chartStyleRow(), Self.chartCursorRow(), Self.chartExtremesRow(), Self.chartEventMarksRow(), Self.chartDateJumpRow(),
                    Self.homeQuickLogRow(), Self.glucoseColoursRow()]
        case .chartRibbon:
            var ribbonRow = Self.uncertaintyRibbonRow()
            // The switch is on by default, so being on does not mean it was set up.
            ribbonRow.isVisible = defaults.settingsRelevance.showsSibionicsSetting(isSetUp: false)
            return [ribbonRow]
        case .homeSensor:
            return [Self.sensorDayCounterRow()]
        case .trend:
            return [Self.trendEngineRow(), Self.trendEngineCausalFilterRow()]
        case .predictionMain:
            return [
                SettingsRow(id: "experimental.prediction.enabled", title: ExperimentalTexts.text("predictionShow", "Show on the chart"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionEnabled = $0 }),
                            reloadScope: .all),
                SettingsRow(id: "experimental.prediction.preview", title: "",
                            control: .custom(content: {
                                let signature = ExperimentalChartInputs.settingsSignature()
                                return AnyView(ExperimentalPredictionPreview(signature: signature))
                            }),
                            isVisible: defaults.experimentalPredictionEnabled)
            ]
        case .predictionHorizon:
            return [
                SettingsRow(id: "experimental.prediction.horizon", title: ExperimentalTexts.text("predictionHorizon", "Forecast length"),
                            control: .segments(options: {
                                let selected = UserDefaults.standard.experimentalPredictionHorizonMinutes
                                return ExperimentalPredictionHorizon.choices.map { SettingsMenuOption(title: Self.hoursText($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = ExperimentalPredictionHorizon.choices
                                guard choices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalPredictionHorizonMinutes = choices[index]
                            }),
                            isEnabled: defaults.experimentalPredictionEnabled, reloadScope: .all)
            ]
        case .predictionTrend:
            return [
                SettingsRow(id: "experimental.prediction.momentum", title: ExperimentalTexts.text("predictionMomentum", "Follow the trend"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionTrendMomentum },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionTrendMomentum = $0 }),
                            isEnabled: defaults.experimentalPredictionEnabled)
            ]
        case .predictionAdaptive:
            var rows = [
                SettingsRow(id: "experimental.prediction.adaptive", title: ExperimentalTexts.text("predictionAdaptive", "Adaptive prediction"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionAdaptive },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.experimentalPredictionAdaptive = isOn
                                                 if isOn, let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager {
                                                     AdaptiveForecastStore.refreshIfDue(coreDataManager: coreDataManager)
                                                 }
                                             }),
                            isEnabled: defaults.experimentalPredictionEnabled, reloadScope: .all),
                SettingsRow(id: "experimental.prediction.blend", title: ExperimentalTexts.text("predictionBlend", "Combine by accuracy"),
                            detail: defaults.experimentalPredictionAccuracyEnabled ? nil
                                : ExperimentalTexts.text("predictionNeedsAccuracy", "Needs Record accuracy"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionBlend },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionBlend = $0 }),
                            isEnabled: defaults.experimentalPredictionEnabled && defaults.experimentalPredictionAdaptive
                                && defaults.experimentalPredictionAccuracyEnabled)
            ]
            if defaults.experimentalPredictionAdaptive || AdaptiveForecastStore.model() != nil {
                rows.append(SettingsRow(id: "experimental.prediction.adaptiveStatus",
                                        title: ExperimentalTexts.text("predictionAdaptiveModel", "Learned model"),
                                        detail: Self.adaptiveStatusText(AdaptiveForecastStore.status())))
                rows.append(SettingsRow(id: "experimental.prediction.adaptiveRelearn",
                                        title: ExperimentalTexts.text("predictionAdaptiveRelearn", "Relearn now"),
                                        control: .custom(content: {
                                            AnyView(Button(ExperimentalTexts.text("predictionAdaptiveRelearn", "Relearn now")) {
                                                AdaptiveForecastStore.reset()
                                                if let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager {
                                                    AdaptiveForecastStore.refreshIfDue(coreDataManager: coreDataManager)
                                                }
                                            })
                                        })))
            }
            return rows
        case .predictionNumbers:
            let isMgDl = defaults.bloodGlucoseUnitIsMgDl
            let unit = isMgDl ? Texts_Common.mgdl : Texts_Common.mmol
            return [
                numberRow(id: "experimental.prediction.sensitivity", title: ExperimentalTexts.text("numbers.sensitivity", "1 U lowers glucose by"),
                          value: defaults.experimentalPredictionInsulinSensitivityMgDl.mgDlToMmol(mgDl: isMgDl),
                          unit: unit, fractionDigits: isMgDl ? 0 : 1,
                          range: ExperimentalPredictionModel.insulinSensitivityRange.lowerBound.mgDlToMmol(mgDl: isMgDl)...ExperimentalPredictionModel.insulinSensitivityRange.upperBound.mgDlToMmol(mgDl: isMgDl),
                          isEnabled: defaults.experimentalPredictionEnabled) { value in
                    UserDefaults.standard.experimentalPredictionInsulinSensitivityMgDl = isMgDl ? value : value / ConstantsBloodGlucose.mgDlToMmoll
                },
                numberRow(id: "experimental.prediction.carbRatio", title: ExperimentalTexts.text("numbers.carbRatio", "1 U covers"),
                          value: defaults.experimentalPredictionCarbRatio, unit: ExperimentalTexts.text("chartNow.grams", "g"), fractionDigits: 1,
                          range: ExperimentalPredictionModel.carbRatioRange, isEnabled: defaults.experimentalPredictionEnabled) { value in
                    UserDefaults.standard.experimentalPredictionCarbRatio = value
                },
                numberRow(id: "experimental.prediction.absorption", title: ExperimentalTexts.text("numbers.absorption", "Absorbed in an hour"),
                          value: defaults.experimentalPredictionCarbAbsorption, unit: ExperimentalTexts.text("chartNow.grams", "g"), fractionDigits: 0,
                          range: ExperimentalPredictionModel.carbAbsorptionRange, isEnabled: defaults.experimentalPredictionEnabled) { value in
                    UserDefaults.standard.experimentalPredictionCarbAbsorption = value
                },
                SettingsRow(id: "experimental.prediction.suggest", title: ExperimentalTexts.text("suggestTitle", "Suggest from history"),
                            control: .custom(content: {
                                AnyView(NavigationLink(ExperimentalTexts.text("suggestTitle", "Suggest from history")) {
                                    ExperimentalParameterSuggestionsView()
                                })
                            }))
            ]
        case .predictionModel:
            return [
                Self.periodsRow(id: "experimental.prediction.periods"),
                bodyWeightRow(),
                bodyWeightFromHealthRow(),
                SettingsRow(id: "experimental.prediction.macros", title: ExperimentalTexts.text("predictionMacros", "Protein and fat"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionMacrosEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionMacrosEnabled = $0 }))
            ]
        case .predictionAlert:
            return [
                SettingsRow(id: "experimental.predictedLow.lead", title: ExperimentalTexts.text("predictedLowLead", "Warn ahead by"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalPredictedLowLeadMinutes
                                return PredictedLowAlert.leadChoices.map { SettingsMenuOption(title: Self.minutesText($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = PredictedLowAlert.leadChoices
                                guard choices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalPredictedLowLeadMinutes = choices[index]
                            })),
                SettingsRow(id: "experimental.predictedLow.evidence", title: ExperimentalTexts.text("predictedLowEvidence", "Consider IOB and recent glucose"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictedLowEvidence },
                                             setIsOn: { UserDefaults.standard.experimentalPredictedLowEvidence = $0 })),
                SettingsRow(id: "experimental.predictedHigh.lead",
                            title: Texts_Alerts.predictedHighAlertTitle + ": " + ExperimentalTexts.text("predictedLowLead", "Warn ahead by"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalPredictedHighLeadMinutes
                                return PredictedLowAlert.leadChoices.map { SettingsMenuOption(title: Self.minutesText($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = PredictedLowAlert.leadChoices
                                guard choices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalPredictedHighLeadMinutes = choices[index]
                            })),
                SettingsRow(id: "experimental.predictedHigh.iobCoverage",
                            title: ExperimentalTexts.text("predictedHighIobCoverage", "Quiet while insulin covers the rise"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictedHighIobCoverage },
                                             setIsOn: { UserDefaults.standard.experimentalPredictedHighIobCoverage = $0 }))
            ]
        case .predictionNightscout:
            return [
                SettingsRow(id: "experimental.prediction.nightscout", title: ExperimentalTexts.text("predictionNightscout", "Upload to Nightscout"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalNightscoutPredictionEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalNightscoutPredictionEnabled = $0 }),
                            isEnabled: !defaults.dataFlowPolicy.importsStatusFromNightscout)
            ]
        case .nightscoutIob:
            let policy = defaults.dataFlowPolicy
            return [
                SettingsRow(id: "experimental.nightscoutIob.upload", title: ExperimentalTexts.text("nightscoutIobUpload", "Upload IOB and COB"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalNightscoutIobUpload },
                                             setIsOn: { UserDefaults.standard.experimentalNightscoutIobUpload = $0 }),
                            isEnabled: !policy.importsStatusFromNightscout),
                SettingsRow(id: "experimental.nightscoutIob.follow", title: ExperimentalTexts.text("nightscoutIobFollow", "Show the main phone's IOB and COB"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalNightscoutIobFollow },
                                             setIsOn: { UserDefaults.standard.experimentalNightscoutIobFollow = $0 }),
                            isEnabled: policy.importsGlucoseFromNightscout && !policy.importsStatusFromNightscout,
                            isVisible: defaults.settingsRelevance.showsRemoteIob(isSetUp: defaults.experimentalNightscoutIobFollow))
            ]
        case .predictionAccuracy:
            return [
                SettingsRow(id: "experimental.accuracy.show", title: ExperimentalTexts.text("accuracyShow", "Prediction accuracy"),
                            control: .custom(content: {
                                AnyView(NavigationLink { ExperimentalPredictionAccuracyView() } label: { ExperimentalPredictionVerdictView() })
                            })),
                SettingsRow(id: "experimental.accuracy.enabled", title: ExperimentalTexts.text("accuracyRecord", "Record accuracy"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionAccuracyEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionAccuracyEnabled = $0 }),
                            reloadScope: .all),
                SettingsRow(id: "experimental.accuracy.range", title: ExperimentalTexts.text("predictionRange", "Show likely range"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalPredictionRange },
                                             setIsOn: { UserDefaults.standard.experimentalPredictionRange = $0 }),
                            isEnabled: defaults.experimentalPredictionEnabled && defaults.experimentalPredictionAccuracyEnabled)
            ]
        case .meters:
            return [
                SettingsRow(id: "experimental.meters.open", title: ExperimentalTexts.text("meter.open", "Meter and readings"),
                            control: .custom(content: {
                                AnyView(NavigationLink(ExperimentalTexts.text("meter.open", "Meter and readings")) { GlucoseMeterSettingsView() })
                            }))
            ]
        case .glucoMen:
            return [
                SettingsRow(id: "experimental.glucoMen.open", title: ExperimentalTexts.text("glucoMen.open", "Meter and scanning"),
                            control: .custom(content: {
                                AnyView(NavigationLink(ExperimentalTexts.text("glucoMen.open", "Meter and scanning")) { GlucoMenSettingsView() })
                            }))
            ]
        case .meterCalibration:
            return [
                SettingsRow(id: "experimental.meterCalibration.mode", title: ExperimentalTexts.text("meterCalibration.title", "Calibrate from meter readings"), accessory: .none,
                            control: .menu(options: {
                                let selected = MeterCalibrationStore.mode()
                                return MeterCalibrationMode.allCases.map { SettingsMenuOption(title: MeterCalibration.title(for: $0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = MeterCalibrationMode.allCases
                                guard choices.indices.contains(index) else { return }
                                MeterCalibrationStore.setMode(choices[index])
                            }),
                            isVisible: defaults.settingsRelevance.showsMeterCalibration(isSetUp: MeterCalibrationStore.mode() != .off))
            ]
        case .journalCalibration:
            return [
                SettingsRow(id: "experimental.journalCalibration", title: ExperimentalTexts.text("journalCalibration.title", "Calibrate from journal checks"),
                            control: .toggle(isOn: { UserDefaults.standard.bool(forKey: JournalCalibration.enabledKey) },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.set(isOn, forKey: JournalCalibration.enabledKey)
                                                 if !isOn { JournalCalibration.clear() }
                                             }))
            ]
        case .foodPhoto:
            return [
                SettingsRow(id: "experimental.foodPhoto.open", title: ExperimentalTexts.text("foodPhoto.open", "Food photo settings"),
                            control: .custom(content: {
                                AnyView(NavigationLink(ExperimentalTexts.text("foodPhoto.open", "Food photo settings")) { FoodPhotoSettingsView() })
                            }))
            ]
        case .healthActivity:
            let available = HealthActivityAccess.isAvailable
            var rows = [
                SettingsRow(id: "experimental.healthActivity.workouts", title: ExperimentalTexts.text("healthActivity.workouts", "Workouts as exercise"),
                            control: .toggle(isOn: { UserDefaults.standard.healthActivityWorkoutsEnabled },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.healthActivityWorkoutsEnabled = isOn
                                                 if isOn { HealthActivityAccess.settingTurnedOn() }
                                             }),
                            isEnabled: available, reloadScope: .all),
                SettingsRow(id: "experimental.healthActivity.steps", title: ExperimentalTexts.text("healthActivity.showSteps", "Steps on the chart"),
                            control: .toggle(isOn: { UserDefaults.standard.healthActivityShowsSteps },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.healthActivityShowsSteps = isOn
                                                 if isOn { HealthActivityAccess.settingTurnedOn() }
                                             }),
                            isEnabled: available),
                SettingsRow(id: "experimental.healthActivity.heartRate", title: ExperimentalTexts.text("healthActivity.showHeartRate", "Heart rate on the chart"),
                            control: .toggle(isOn: { UserDefaults.standard.healthActivityShowsHeartRate },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.healthActivityShowsHeartRate = isOn
                                                 if isOn { HealthActivityAccess.settingTurnedOn() }
                                             }),
                            isEnabled: available),
                SettingsRow(id: "experimental.healthActivity.bloodPressure", title: ExperimentalTexts.text("healthActivity.showBloodPressure", "Blood pressure in list and chart"),
                            control: .toggle(isOn: { UserDefaults.standard.healthActivityShowsBloodPressure },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.healthActivityShowsBloodPressure = isOn
                                                 if isOn { HealthActivityAccess.displaySettingTurnedOn(HealthActivityAccess.bloodPressureReadTypes()) }
                                             }),
                            isEnabled: available),
                SettingsRow(id: "experimental.healthActivity.restingHeartRate", title: ExperimentalTexts.text("healthActivity.showRestingHeartRate", "Resting heart rate in Statistics"),
                            control: .toggle(isOn: { UserDefaults.standard.healthActivityShowsRestingHeartRate },
                                             setIsOn: { isOn in
                                                 UserDefaults.standard.healthActivityShowsRestingHeartRate = isOn
                                                 if isOn { HealthActivityAccess.displaySettingTurnedOn(HealthActivityAccess.restingHeartRateReadTypes()) }
                                             }),
                            isEnabled: available)
            ]
            if !available {
                rows.append(SettingsRow(id: "experimental.healthActivity.unavailable", title: ExperimentalTexts.text("healthActivity.unavailable", "Apple Health is not available on this device."),
                                        accessory: .none))
            }
            if defaults.healthActivityWorkoutsEnabled {
                rows.append(SettingsRow(id: "experimental.healthActivity.lastImport", title: ExperimentalTexts.text("healthActivity.lastImport", "Last read"),
                                        detail: Self.healthActivityLastImportText(), accessory: .none))
                rows.append(SettingsRow(id: "experimental.healthActivity.imported", title: ExperimentalTexts.text("healthActivity.imported", "Workouts imported"),
                                        detail: String(defaults.integer(forKey: HealthActivityKey.importedCount)), accessory: .none))
                if let problem = defaults.string(forKey: HealthActivityKey.lastProblem).flatMap(HealthActivityProblem.init(rawValue:)) {
                    rows.append(SettingsRow(id: "experimental.healthActivity.problem", title: ExperimentalTexts.text("healthActivity.problem", "Problem"),
                                            accessory: .none, control: .warningBanner(message: problem.title)))
                }
                rows.append(SettingsRow(id: "experimental.healthActivity.importNow", title: ExperimentalTexts.text("healthActivity.importNow", "Read workouts now"),
                                        icon: SettingsIcon(symbolName: "arrow.clockwise", color: .accentColor), titleColor: .accentColor,
                                        accessory: .none,
                                        action: .run { NotificationCenter.default.post(name: .healthActivityImportRequested, object: nil) }))
            }
            return rows
        case .pens:
            return [
                SettingsRow(id: "experimental.pens.open", title: ExperimentalTexts.text("pensOpen", "Pens and scanning"),
                            control: .custom(content: {
                                AnyView(NavigationLink(ExperimentalTexts.text("pensOpen", "Pens and scanning")) { InsulinPenSettingsView() })
                            }))
            ]
        case .restricted:
            return [
                SettingsRow(id: "experimental.restricted.pin", title: ExperimentalTexts.text("restrictedPINRow", "PIN"),
                            control: .custom(content: {
                                AnyView(NavigationLink {
                                    RestrictedModeSettingsView()
                                } label: {
                                    LabeledContent(ExperimentalTexts.text("restrictedPINRow", "PIN"),
                                                   value: RestrictedMode.pin() != nil ? Texts_Common.on : ExperimentalTexts.text("notSet", "Not set"))
                                })
                            }))
            ]
        case .doseHints:
            let isMgDl = defaults.bloodGlucoseUnitIsMgDl
            let range = DoseHintCalculator.targetRange
            return [
                SettingsRow(id: "experimental.doseHints.enabled", title: ExperimentalTexts.text("doseHints", "Show dose hints"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalDoseHintsEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalDoseHintsEnabled = $0 }),
                            reloadScope: .all),
                numberRow(id: "experimental.doseHints.target", title: ExperimentalTexts.text("doseTarget", "Dose target"),
                          value: defaults.experimentalDoseTargetMgDl.mgDlToMmol(mgDl: isMgDl),
                          unit: isMgDl ? Texts_Common.mgdl : Texts_Common.mmol, fractionDigits: isMgDl ? 0 : 1,
                          range: range.lowerBound.mgDlToMmol(mgDl: isMgDl)...range.upperBound.mgDlToMmol(mgDl: isMgDl),
                          isEnabled: defaults.experimentalDoseHintsEnabled) { value in
                    UserDefaults.standard.experimentalDoseTargetMgDl = isMgDl ? value : value / ConstantsBloodGlucose.mgDlToMmoll
                },
                SettingsRow(id: "experimental.doseHints.inRange", title: ExperimentalTexts.text("doseHintInRange", "Also correct inside the range"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalDoseHintCorrectInRange },
                                             setIsOn: { UserDefaults.standard.experimentalDoseHintCorrectInRange = $0 }),
                            isEnabled: defaults.experimentalDoseHintsEnabled)
            ]
        case .alerts:
            return [
                SettingsRow(id: "experimental.alerts.muteHighFalling", title: ExperimentalTexts.text("muteHighFalling", "No High alarm while falling"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalMuteHighWhileFalling },
                                             setIsOn: { UserDefaults.standard.experimentalMuteHighWhileFalling = $0 })),
                SettingsRow(id: "experimental.alerts.smartAlerting", title: ExperimentalTexts.text("smartAlerting", "Smart alarms"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalSmartAlerting },
                                             setIsOn: { UserDefaults.standard.experimentalSmartAlerting = $0 })),
                SettingsRow(id: "experimental.alerts.signalRestored", title: ExperimentalTexts.text("signalRestored", "Notify when signal is restored"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalSignalRestoredNotification },
                                             setIsOn: { UserDefaults.standard.experimentalSignalRestoredNotification = $0 })),
                SettingsRow(id: "experimental.alerts.snoozeEndsWhenResolved", title: ExperimentalTexts.text("snoozeEndsWhenResolved", "End snooze when back in range"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalSnoozeEndsWhenResolved },
                                             setIsOn: { UserDefaults.standard.experimentalSnoozeEndsWhenResolved = $0 })),
                SettingsRow(id: "experimental.alerts.trendOncePerEpisode", title: ExperimentalTexts.text("trendOncePerEpisode", "Fast change alarms once per episode"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalTrendAlertOncePerEpisode },
                                             setIsOn: { UserDefaults.standard.experimentalTrendAlertOncePerEpisode = $0 })),
                SettingsRow(id: "experimental.alerts.deltaRun", title: ExperimentalTexts.text("deltaRun", "Fast change over 5-minute intervals"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalDeltaRunCount
                                return Self.deltaRunChoices.map { SettingsMenuOption(title: Self.deltaRunTitle($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                guard Self.deltaRunChoices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalDeltaRunCount = Self.deltaRunChoices[index]
                            })),
                SettingsRow(id: "experimental.alerts.sameDirection", title: ExperimentalTexts.text("sameDirection", "Fast Drop and predicted low: one alarm"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalSameDirectionSuppressionMinutes
                                return Self.sameDirectionChoices.map {
                                    SettingsMenuOption(title: $0 == 0 ? Texts_Common.off : Self.minutesText($0), isSelected: $0 == selected)
                                }
                            }, selectOption: { index in
                                guard Self.sameDirectionChoices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalSameDirectionSuppressionMinutes = Self.sameDirectionChoices[index]
                            })),
                SettingsRow(id: "experimental.alerts.persistentHigh",
                            title: Texts_Alerts.persistentHighAlertTitle + ": " + ExperimentalTexts.text("persistentHighDuration", "Alarm after"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalPersistentHighMinutes
                                return PersistentHighAlert.durationChoices.map { SettingsMenuOption(title: Self.minutesText($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = PersistentHighAlert.durationChoices
                                guard choices.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalPersistentHighMinutes = choices[index]
                            }))
            ]
        case .quietWindow:
            return [
                SettingsRow(id: "experimental.quiet.state", title: ExperimentalTexts.text("quietWindow", "Quiet window"),
                            control: .custom(content: { AnyView(QuietWindowControl()) })),
                SettingsRow(id: "experimental.quiet.mode", title: ExperimentalTexts.text("quietMode", "During the window"), accessory: .none,
                            control: .menu(options: {
                                let selected = ExperimentalQuietWindow.mode()
                                return ExperimentalQuietWindow.Mode.allCases.map { SettingsMenuOption(title: Self.title(for: $0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let modes = ExperimentalQuietWindow.Mode.allCases
                                guard modes.indices.contains(index) else { return }
                                ExperimentalQuietWindow.setMode(modes[index])
                            })),
                SettingsRow(id: "experimental.quiet.breakthrough", title: ExperimentalTexts.text("quietBreakthrough", "Sound anyway after"), accessory: .none,
                            control: .menu(options: {
                                let selected = ExperimentalQuietWindow.breakthroughMinutes()
                                return ExperimentalQuietWindow.breakthroughChoices.map { SettingsMenuOption(title: Self.minutesText($0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let choices = ExperimentalQuietWindow.breakthroughChoices
                                guard choices.indices.contains(index) else { return }
                                ExperimentalQuietWindow.setBreakthroughMinutes(choices[index])
                            })),
                SettingsRow(id: "experimental.quiet.scope", title: ExperimentalTexts.text("quietScope", "Which alarms break through"), accessory: .none,
                            control: .menu(options: {
                                let selected = ExperimentalQuietWindow.scope()
                                return ExperimentalQuietWindow.Scope.allCases.map { SettingsMenuOption(title: Self.title(for: $0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let scopes = ExperimentalQuietWindow.Scope.allCases
                                guard scopes.indices.contains(index) else { return }
                                ExperimentalQuietWindow.setScope(scopes[index])
                            }))
            ]
        case .powerSaving:
            return [
                SettingsRow(id: "experimental.powerSaving.mode", title: ExperimentalTexts.text("powerSavingMode", "Mode"), accessory: .none,
                            control: .menu(options: {
                                let selected = UserDefaults.standard.experimentalPowerSavingMode
                                return ExperimentalPowerSavingMode.allCases.map { SettingsMenuOption(title: Self.title(for: $0), isSelected: $0 == selected) }
                            }, selectOption: { index in
                                let modes = ExperimentalPowerSavingMode.allCases
                                guard modes.indices.contains(index) else { return }
                                UserDefaults.standard.experimentalPowerSavingMode = modes[index]
                            }),
                            reloadScope: .all),
                SettingsRow(id: "experimental.powerSaving.status", title: ExperimentalTexts.text("powerSavingNow", "Now"),
                            detail: Self.powerSavingStatusText())
            ]
        case .insulins:
            return [
                SettingsRow(id: "experimental.insulins.enabled", title: ExperimentalTexts.text("insulinsShow", "Show insulin activity on the chart"),
                            control: .toggle(isOn: { UserDefaults.standard.experimentalInsulinsEnabled },
                                             setIsOn: { UserDefaults.standard.experimentalInsulinsEnabled = $0 }),
                            reloadScope: .all),
                insulinRow(id: "experimental.insulins.bolus", title: ExperimentalTexts.text("insulinBolus", "Bolus insulin"),
                           choices: InsulinProfile.bolusChoices, selected: { UserDefaults.standard.experimentalBolusInsulin },
                           select: { UserDefaults.standard.experimentalBolusInsulin = $0 }),
                insulinRow(id: "experimental.insulins.basal", title: ExperimentalTexts.text("insulinBasal", "Basal insulin"),
                           choices: InsulinProfile.basalChoices, selected: { UserDefaults.standard.experimentalBasalInsulin },
                           select: { UserDefaults.standard.experimentalBasalInsulin = $0 }),
                SettingsRow(id: "experimental.insulins.custom", title: ExperimentalTexts.text("customInsulins", "Custom insulins"),
                            control: .custom(content: {
                                AnyView(NavigationLink {
                                    CustomInsulinsView()
                                } label: {
                                    LabeledContent(ExperimentalTexts.text("customInsulins", "Custom insulins"),
                                                   value: "\(CustomInsulinStore.active().count)")
                                })
                            }))
            ]
        }
    }

    /// Optional body weight; an empty entry clears it.
    private func bodyWeightRow() -> SettingsRow {
        let range = ExperimentalPredictionModel.bodyWeightRange
        let current = UserDefaults.standard.experimentalBodyWeightKg
        let rangeText = String(format: ExperimentalTexts.text("numberRange", "From %@ to %@ %@."),
                               Self.numberText(range.lowerBound, fractionDigits: 0), Self.numberText(range.upperBound, fractionDigits: 0), "kg")
        let source = HealthWeightImport.storedWeightIsFromHealth() ? ", " + HealthActivityRules.enteredBy : ""
        var message = rangeText + " " + ExperimentalTexts.text("bodyWeightMessage", "Leave empty to use the study's reference dose.")
        if UserDefaults.standard.healthActivityWeightEnabled {
            message += " " + ExperimentalTexts.text("bodyWeightHealthNote", "A newer weigh-in in Apple Health replaces what you enter.")
        }
        return SettingsRow(id: "experimental.prediction.bodyWeight", title: ExperimentalTexts.text("bodyWeight", "Body weight"),
                           detail: current.map { "\(Self.numberText($0, fractionDigits: 1)) kg" + source } ?? ExperimentalTexts.text("notSet", "Not set"),
                           accessory: .disclosure, reloadScope: .all,
                           action: .textEntry {
                               SettingsTextEntryContent(
                                   title: ExperimentalTexts.text("bodyWeight", "Body weight"),
                                   message: message,
                                   keyboardType: .decimalPad, text: current.map { Self.numberText($0, fractionDigits: 1) }, placeholder: nil,
                                   fieldTitle: nil, unitText: "kg", actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
                                   action: { entered in
                                       let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
                                       UserDefaults.standard.experimentalBodyWeightKg = trimmed.isEmpty ? nil : Self.parse(trimmed)
                                   },
                                   cancel: nil,
                                   validator: { entered in
                                       let trimmed = entered.trimmingCharacters(in: .whitespacesAndNewlines)
                                       if trimmed.isEmpty { return nil }
                                       guard let value = Self.parse(trimmed), range.contains(value) else { return rangeText }
                                       return nil
                                   })
                           })
    }

    /// Keeps the body weight up to date from Apple Health, as Glucy does from Health Connect.
    private func bodyWeightFromHealthRow() -> SettingsRow {
        SettingsRow(id: "experimental.prediction.bodyWeightHealth", title: ExperimentalTexts.text("bodyWeightHealth", "Weight from Apple Health"),
                    control: .toggle(isOn: { UserDefaults.standard.healthActivityWeightEnabled },
                                     setIsOn: { isOn in
                                         UserDefaults.standard.healthActivityWeightEnabled = isOn
                                         if isOn { HealthActivityAccess.weightSettingTurnedOn() }
                                     }),
                    isEnabled: HealthActivityAccess.isAvailable, reloadScope: .all)
    }

    private func insulinRow(id: String, title: String, choices: [InsulinProfile], selected: @escaping () -> InsulinProfile,
                            select: @escaping (InsulinProfile) -> Void) -> SettingsRow {
        SettingsRow(id: id, title: title, accessory: .none,
                    control: .menuWithSelectionTitle(options: {
                        let current = selected()
                        return choices.map { SettingsMenuOption(title: $0.displayName, isSelected: $0 == current) }
                    }, selectionTitle: { selected().shortName }, selectOption: { index in
                        guard choices.indices.contains(index) else { return }
                        select(choices[index])
                    }))
    }

    /// Opens the time-of-day periods of the carb ratio and sensitivity.
    private static func periodsRow(id: String) -> SettingsRow {
        SettingsRow(id: id, title: ExperimentalTexts.text("predictionPeriods", "Time-of-day periods"),
                    control: .custom(content: {
                        AnyView(NavigationLink {
                            ExperimentalPredictionPeriodsView()
                        } label: {
                            LabeledContent(ExperimentalTexts.text("predictionPeriods", "Time-of-day periods"),
                                           value: UserDefaults.standard.experimentalPredictionPeriods.isEmpty
                                            ? ExperimentalTexts.text("predictionPeriodsNone", "All day the same")
                                            : "\(UserDefaults.standard.experimentalPredictionPeriods.count + 1)")
                        })
                    }))
    }

    private func numberRow(id: String, title: String, value: Double, unit: String, fractionDigits: Int, range: ClosedRange<Double>,
                           isEnabled: Bool, save: @escaping (Double) -> Void) -> SettingsRow {
        let text = Self.numberText(value, fractionDigits: fractionDigits)
        return SettingsRow(id: id, title: title, detail: "\(text) \(unit)", accessory: .disclosure, isEnabled: isEnabled, reloadScope: .all,
                           action: .textEntry {
                               SettingsTextEntryContent(
                                   title: title, message: String(format: ExperimentalTexts.text("numberRange", "From %@ to %@ %@."),
                                                                 Self.numberText(range.lowerBound, fractionDigits: fractionDigits),
                                                                 Self.numberText(range.upperBound, fractionDigits: fractionDigits), unit),
                                   keyboardType: .decimalPad, text: text, placeholder: nil, fieldTitle: nil, unitText: unit,
                                   actionTitle: Texts_Common.Ok, cancelTitle: Texts_Common.Cancel,
                                   action: { entered in
                                       guard let number = Self.parse(entered) else { return }
                                       save(min(max(number, range.lowerBound), range.upperBound))
                                   },
                                   cancel: nil,
                                   validator: { entered in
                                       guard let number = Self.parse(entered), range.contains(number) else {
                                           return String(format: ExperimentalTexts.text("numberRange", "From %@ to %@ %@."),
                                                         Self.numberText(range.lowerBound, fractionDigits: fractionDigits),
                                                         Self.numberText(range.upperBound, fractionDigits: fractionDigits), unit)
                                       }
                                       return nil
                                   })
                           })
    }

    /// Accepts both decimal separators.
    static func parse(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
            .flatMap { $0.isFinite ? $0 : nil }
    }

    static func numberText(_ value: Double, fractionDigits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...fractionDigits)))
    }

    /// JugglucoNG's adaptive prediction summary: learning, learned from N days, or not better yet.
    static func adaptiveStatusText(_ status: AdaptiveForecastStore.Status) -> String {
        switch status {
        case .learning:
            return ExperimentalTexts.text("predictionAdaptiveLearning", "Learning, needs 2 days of readings")
        case .ready(let trainingDays, _, let readsTreatments):
            let learned = String(format: ExperimentalTexts.text("predictionAdaptiveReady", "Learned from %@ days of readings"),
                                 numberText(trainingDays, fractionDigits: 0))
            return readsTreatments ? learned + ", " + ExperimentalTexts.text("predictionAdaptiveReadsTreatments", "with insulin and carbs") : learned
        case .notBetter:
            return ExperimentalTexts.text("predictionAdaptiveNotBetter", "Not better than no change yet, standard shown")
        }
    }

    static let deltaRunChoices = [0, 2, 3, 4, 5, 6]
    static let sameDirectionChoices = [0, 5, 10, 15, 30]

    static func deltaRunTitle(_ count: Int) -> String {
        count == 0 ? ExperimentalTexts.text("deltaRunOff", "Off (last two readings)")
            : String(format: ExperimentalTexts.text("deltaRunCount", "%d intervals in a row"), count)
    }

    static func title(for mode: ExperimentalQuietWindow.Mode) -> String {
        switch mode {
        case .vibrateOnly: return ExperimentalTexts.text("quietVibrateOnly", "Vibrate only")
        case .notificationOnly: return ExperimentalTexts.text("quietNotificationOnly", "Notification only")
        }
    }

    static func title(for scope: ExperimentalQuietWindow.Scope) -> String {
        switch scope {
        case .all: return ExperimentalTexts.text("quietScopeAll", "Every alarm")
        case .veryHighOnly: return ExperimentalTexts.text("quietScopeVeryHigh", "Lows and Very High only")
        }
    }

    /// What a row does, in one sentence under its title. Nil for a row that says it itself.
    static func explanation(_ id: String) -> String? {
        func text(_ key: String, _ english: String) -> String { ExperimentalTexts.text("explain." + key, english) }
        switch id {
        case "experimental.chartStyle": return text("chartStyle", "dots or a line, also in widgets and on the watch")
        case "experimental.chartCursor": return text("chartCursor", "slide a finger to read time, glucose and insulin at that moment")
        case "experimental.chartExtremes": return text("chartExtremes", "the lowest and the highest reading on screen")
        case "experimental.chartEvents": return text("chartEvents", "when a sensor, a site or a workout began")
        case "experimental.chartDateJump": return text("chartDateJump", "a calendar on the Home chart")
        case "experimental.homeQuickLog": return text("homeQuickLog", "carbs, insulin and notes from the Home chart")
        case "experimental.uncertaintyRibbon": return text("uncertaintyRibbon", "a faint band around Sibionics Adaptive V2 readings")
        case "experimental.sensorDayCounter": return text("sensorDayCounter", "“Day 5 / 14” on Home instead of days and hours")
        case "experimental.trendEngine": return text("trendEngine", "the arrow from several readings, not from two")
        case "experimental.trendEngineCausalFilter": return text("trendEngineCausalFilter", "steadier, but a little late; needs the trend engine")
        case "experimental.prediction.enabled": return text("prediction", "a dashed line on from the last reading")
        case "experimental.prediction.momentum": return text("momentum", "goes on with the recent rise or fall")
        case "experimental.prediction.adaptive": return text("adaptive", "a forecast learned from your own readings")
        case "experimental.prediction.blend": return text("blend", "the learned and the standard forecast mixed")
        case "experimental.prediction.macros": return text("macros", "a late rise after a meal that lists them")
        case "experimental.prediction.bodyWeightHealth": return text("bodyWeightHealth", "takes over each new weigh-in")
        case "experimental.prediction.nightscout": return text("nightscout", "the forecast lines of Nightscout show it")
        case "experimental.accuracy.enabled": return text("accuracy", "compares each forecast with what followed, for 14 days")
        case "experimental.accuracy.range": return text("range", "a faint band: eight times in ten glucose ended up inside")
        case "experimental.alerts.muteHighFalling": return text("muteHighFalling", "Very High always alarms")
        case "experimental.alerts.smartAlerting": return text("smartAlerting", "Low and High stay quiet while glucose is already coming back; Very Low and Very High always alarm")
        case "experimental.alerts.signalRestored": return text("signalRestored", "one silent notification when readings come back")
        case "experimental.alerts.snoozeEndsWhenResolved": return text("snoozeEnds", "a new low or high then alarms at once")
        case "experimental.alerts.trendOncePerEpisode": return text("trendOnce", "no repeats while the same change goes on")
        default: return nil
        }
    }

    /// Hours for a narrow choice: 1 h, 1½ h, 2 h.
    static func hoursText(_ minutes: Int) -> String {
        let whole = minutes / 60
        let half = minutes % 60 == 30
        return String(format: ExperimentalTexts.text("hoursShort", "%@ h"), (whole > 0 || !half ? String(whole) : "") + (half ? "½" : ""))
    }

    static func minutesText(_ minutes: Int) -> String {
        DateComponentsFormatter.localizedString(from: DateComponents(minute: minutes), unitsStyle: .short) ?? "\(minutes)"
    }

    func sectionTitle() -> String? {
        switch group {
        case .predictionMain, .predictionTrend, .predictionAlert, .predictionNightscout, .doseHints, .insulins, .powerSaving, .alerts, .restricted, .pens, .meters, .glucoMen, .journalCalibration, .foodPhoto, .nightscoutIob, .trend, .healthActivity: return nil
        case .meterCalibration: return ExperimentalTexts.text("meterCalibration.title", "Calibrate from meter readings")
        case .chartMain: return ExperimentalTexts.text("chartSection", "Main chart")
        case .chartRibbon: return ExperimentalTexts.text("ribbonSection", "Sibionics Adaptive V2")
        case .homeSensor: return ExperimentalTexts.text("sensorSection", "Sensor")
        case .quietWindow: return ExperimentalTexts.text("quietWindow", "Quiet window")
        case .doseCalculator: return nil
        case .doseNumbers: return ExperimentalTexts.text("doseNumbersTitle", "Your numbers")
        case .predictionAdaptive: return ExperimentalTexts.text("predictionAdaptive", "Adaptive prediction")
        case .predictionModel: return ExperimentalTexts.text("predictionModel", "Model")
        case .predictionHorizon: return ExperimentalTexts.text("predictionHorizonTitle", "How far ahead")
        case .predictionNumbers: return ExperimentalTexts.text("doseNumbersTitle", "Your numbers")
        case .predictionAccuracy: return ExperimentalTexts.text("accuracyTitle", "Can you trust it")
        }
    }

    func sectionFooter() -> String? {
        switch group {
        case .chartMain:
            return nil
        case .chartRibbon:
            return ExperimentalTexts.text("ribbonFooter", "Draws a faint band around the readings: the model's own 90 % interval for each minute. Only readings of a Sibionics sensor on the Adaptive V2 glucose model have one. Readings, alarms and uploads are unchanged.")
        case .homeSensor:
            return nil
        case .trend:
            return ExperimentalTexts.text("trendFooter", "Trend engine works out the trend from a regression over the recent readings, as JugglucoNG does, instead of comparing two readings. It does nothing in follower mode. Values, uploads, the delta and the Fast Drop and Fast Rise alarms are not changed.")
                + "\n\n" + ExperimentalTexts.text("trendCausalFooter", "Causal filter first smooths the readings with JugglucoNG's filter, which adds some lag to the trend. It never changes a shown or uploaded value and needs the trend engine.")
        case .predictionMain:
            return ExperimentalTexts.text("predictionEstimate", "An estimate from your recent trend and the carbs, boluses and exercise you log. Never dose insulin from it.")
        case .predictionHorizon, .predictionNumbers: return nil
        case .predictionTrend:
            return ExperimentalTexts.text("predictionMainFooter", "Follow the trend continues the recent rise or fall that your treatments do not explain, fading over about an hour. The forecast starts only from a reading at most 15 minutes old.")
        case .predictionAdaptive:
            return ExperimentalTexts.text("predictionAdaptiveFooter", "Draws a forecast learned from your own readings instead of the standard one, dotted, up to two hours. It learns from the last four weeks, relearns once a day and needs two days of readings; it reads logged insulin and carbs only when that makes it more accurate on your own last two days. Until it is ready, after a gap or a new sensor's first hour, or while it is not better than no change, the standard forecast without the trend is drawn. The predicted low alert and Nightscout keep using the standard forecast.")
                + "\n\n" + ExperimentalTexts.text("predictionBlendFooter", "Combine by accuracy mixes the adaptive and the standard forecast, horizon by horizon, giving more weight to the one whose recorded error has been smaller. It needs Record accuracy and at least 36 compared forecasts of each at 15, 30, 60 and 120 minutes; until then the adaptive forecast alone is drawn.")
        case .predictionModel:
            return ExperimentalTexts.text("predictionMoreFooter", "Periods change your numbers by time of day; each treatment uses the values in force when it was logged. Body weight sharpens the curves of Fiasp and Levemir, which are measured per kilogram. Weight from Apple Health replaces it with each new weigh-in of the last 30 days; if nothing appears, allow Weight for xDrip in Settings > Health > Data Access & Devices. Protein and fat add a late rise for carb entries that list them. Basal and premixed insulins are not part of the forecast, as in JugglucoNG.")
        case .predictionAlert:
            return ExperimentalTexts.text("predictedLowFooter", "Warns when the forecast falls below the alarm value within this time while glucose is still above it. Turn it on and set the value, sound and snooze in Settings > Alerts > Predicted Low. It uses the numbers of the Glucose prediction screen even when the prediction is not drawn.")
                + "\n\n" + ExperimentalTexts.text("predictedHighFooter", "Predicted High warns when the forecast rises above its value within its own time while glucose is still below it; set it in Settings > Alerts > Predicted High. Quiet while insulin covers the rise keeps it silent while the insulin still to act (all of it, including a bolus that has not started working) times the sensitivity is at least the rise above the value: what it would announce is already treated. This never applies to Predicted Low, where insulin makes a low more likely.")
                + "\n\n" + ExperimentalTexts.text("predictedLowEvidenceFooter", "Consider IOB and recent glucose cuts false warnings: the alert then needs a falling trend and carbs on board that do not cover the drop. It warns at once when glucose is within 15 mg/dL (0.8 mmol/L) of the value, would reach it within 10 minutes, or insulin acting in the next 30 minutes explains the drop. With no insulin on board, a fall that only returns from a recent rise waits. Otherwise a second reading must confirm it. The Low and Very Low alarms are not affected.")
        case .predictionNightscout:
            return ExperimentalTexts.text("predictionNightscoutFooter", "Every five minutes the forecast is uploaded as an OpenAPS-style devicestatus, as AAPS does, so Nightscout's forecast lines show it (enable the openaps plugin). Not available while xDrip follows an AID's status from Nightscout. Boluses also upload their chosen insulin as notes, carb entries their protein and fat.")
        case .predictionAccuracy:
            return ExperimentalTexts.text("accuracyFooter", "Keeps the forecast every five minutes for 14 days and compares it with the glucose that followed. If the forecast is often worse than assuming no change, or runs high or low, adjust sensitivity, carb ratio or absorption.")
                + "\n\n" + ExperimentalTexts.text("predictionRangeFooter", "Show likely range draws a faint band around the forecast: where glucose ended up eight times in ten after this kind of forecast, from the recorded errors at 15, 30, 60 and 120 minutes (beyond two hours it keeps widening as an estimate). It appears once every horizon has at least 36 compared forecasts and is updated every hour.")
        case .nightscoutIob:
            let defaults = UserDefaults.standard
            let upload = ExperimentalTexts.text("nightscoutIobFooter", "Upload sends the insulin on board (IOB), how much of it is acting now (eIOB) and the carbs on board (COB) every five minutes while insulin is on board or a value changes, and every ten minutes while everything is zero. They come from the treatments logged on this phone and its insulin curves, only while a rapid insulin dose of the last 24 hours is logged. Not available while xDrip follows an AID's status from Nightscout.")
            guard defaults.settingsRelevance.showsRemoteIob(isSetUp: defaults.experimentalNightscoutIobFollow) else { return upload }
            return upload + "\n\n" + ExperimentalTexts.text("nightscoutIobFollowFooter", "Show the main phone's IOB and COB is for a phone that follows Nightscout and has no treatments of its own to work them out from. It shows the newest upload that is under 15 minutes old, labelled Remote, on the Home screen only. A phone that has its own treatments keeps its own numbers, and remote and local values are never shown together.")
        case .restricted, .pens, .meters, .glucoMen, .foodPhoto: return nil
        case .journalCalibration:
            return ExperimentalTexts.text("journalCalibration.footer", "A new blood glucose check in the journal opens the calibration prompt with its value.")
        case .meterCalibration:
            return ExperimentalTexts.text("meterCalibration.footer", "Ask me: when a meter read brings a new reading, the calibration prompt opens with its value filled in. Automatic: the reading calibrates the sensor by itself, between 5 and 15 minutes after the measurement (the sensor follows the blood a little late), once the trend of the last half hour is steady and the sensor not noisy. Both use the reading as a fingerstick made now, so only a reading that is read soon after the measurement is used: at most 20 minutes for Ask me, and for Automatic within 15 minutes. A reading is not used when it is not newer than the last calibration, is outside 40 to 400 mg/dL (2.2 to 22.2 mmol/L), or, for Automatic, when the sensor has no calibration yet or the last calibration is under an hour old. Works for Sibionics, iCan, AiDex, Anytime, Ottai and CareSens Air in master mode. The meter is read when the app opens, at most every 30 minutes, or with Read now. The result of the last reading is shown on the meter screen.")
        case .healthActivity:
            return ExperimentalTexts.text("healthActivity.footer", "Workouts as exercise reads the finished workouts of the last 14 days when the app opens and about every five minutes while glucose readings arrive, and logs each new one as an exercise treatment starting when the workout started. Its intensity comes from the workout's average METs when it has them (light under 3, vigorous from 6), otherwise from the kind of activity. A workout is skipped when an exercise entry already covers its time, and one you delete or edit is never imported again. Imported workouts are treatments like any other and go to Nightscout with the others. Steps and heart rate are only drawn, never stored or used for the forecast. Blood pressure shows the measurements in Apple Health, with the pulse the same app recorded within a minute, and resting heart rate shows one value a day; both are only shown. Apple Health cannot be read while the phone is locked, and it never tells an app whether reading was allowed: if nothing appears, open Settings > Health > Data Access & Devices > xDrip and allow Workouts, Steps, Heart Rate, Blood Pressure and Resting Heart Rate. iOS 26.5 can leave Blood Pressure out of the permission sheet; turn it on there.")
        case .quietWindow:
            return ExperimentalTexts.text("quietFooter", "For the cinema or a lecture: alarms are still raised and shown, only their sound (and, with Notification only, vibration) is held back. The window always ends, after 24 hours at the most. An alarm that stays raised for the break-through time sounds anyway: a low always, the other alarms as chosen above. Snoozes and thresholds work as usual.")
        case .doseCalculator:
            return ExperimentalTexts.text("doseCalculatorSettingsFooter", "The calculator never uses the preset ratio and sensitivity: set yours below.")
        case .doseNumbers:
            return ExperimentalTexts.text("doseNumbersFooter", "The forecast and the dose hints use the same numbers.")
        case .doseHints:
            return ExperimentalTexts.text("doseHintsFooter", "NOT MEDICAL ADVICE. A line on the Home chart with arithmetic from your logged treatments and the numbers of the Glucose prediction screen: carbs when glucose is falling with insulin on board and would pass below the dose target within 45 minutes (rounded up, at least 5 g), or a correction when glucose is above the range and not coming down (the gap to the target divided by sensitivity, minus all insulin on board, rounded down to 0.5 U). Nothing is hinted within 20 mg/dL (1.1 mmol/L) of the target. It knows nothing about unlogged food, illness or exercise, and a wrong sensitivity or carb ratio makes it wrong. Decide doses with your own rules and your care team's.")
        case .alerts:
            // An array, not a chain of `+`: five long texts would be slow for the type checker.
            let paragraphs: [String] = [
                ExperimentalTexts.text("alertsFooter", "No High alarm while falling: the High alarm stays quiet while glucose is already falling by at least 0.5 mg/dL (0.03 mmol/L) a minute; Very High always alarms. Notify when signal is restored: one silent notification when readings come back after a gap at least as long as the Missed Reading alarm's delay (30 minutes when that alarm is off)."),
                ExperimentalTexts.text("alertsEpisodeFooter", "End snooze when back in range: a snoozed Low, Very Low, High or Very High alarm is unsnoozed once glucose is at least 9 mg/dL (0.5 mmol/L) back on the safe side of its value, so a new episode alarms at once instead of waiting out the old snooze. Snooze All is not affected. Fast change alarms once per episode: Fast Drop and Fast Rise alarm once and then stay quiet until a reading no longer meets their condition."),
                ExperimentalTexts.text("alertsDeltaFooter", "Fast change over 5-minute intervals (GDH, as in JugglucoNG): Fast Drop and Fast Rise alarm when the change per 5 minutes has passed their value for this many intervals in a row, past their trigger level. The change is measured over 5 minutes, so it means the same for a sensor that reads every minute and one that reads every 5 minutes; a change the other way or a gap starts over. Off keeps the comparison of the last two readings. Fast Drop and predicted low, one alarm: once one of them has been snoozed, the other stays quiet for this long."),
                ExperimentalTexts.text("alertsSmartFooter", "Smart alarms (xDrip+ smart alerting): a Low or High alarm is not raised while glucose is already moving back out of its zone. A Low is skipped when glucose has risen by more than 4 mg/dL (0.2 mmol/L) in the last 5 minutes or by more than 10 mg/dL (0.6 mmol/L) in the last 10; a High when it has fallen by more than 1 mg/dL (0.06 mmol/L) in 5 minutes or by more than 2 mg/dL (0.1 mmol/L) in 10. The change is measured over 5 and 10 minutes whatever the sensor's interval, so a sensor that reads every minute and one that reads every 5 minutes mean the same. Nothing is snoozed: the next reading decides again, so the alarm comes as usual when glucose stops recovering. Very Low and Very High always alarm, and so does a Low or High when there are not enough recent readings to see the trend. The High limits are small: a High alarm is skipped as soon as glucose falls at all."),
                ExperimentalTexts.text("alertsPersistentHighFooter", "Persistent High (JugglucoNG): alarms when glucose has stayed above its value for this long without a break, the sign that a correction was not enough. Turn it on and set the value, sound and snooze in Settings > Alerts > Persistent High. It stays quiet while glucose falls by at least 1 mg/dL (0.06 mmol/L) a minute, but a fall that stays above the value does not restart the count. A reading at or below the value, or a gap of more than 30 minutes in the readings, does. A snoozed High alarm does not hold it back.")
            ]
            return paragraphs.joined(separator: "\n\n")
        case .powerSaving:
            return ExperimentalTexts.text("powerSavingFooter", "While it saves: Nightscout, Apple Health and Dexcom Share get one reading every five minutes instead of every reading; the Live Activity and widgets refresh at most every five minutes, at once when glucose leaves the target range; the Home chart redraws its forecast and insulin every five minutes; the adaptive prediction relearns only while charging. Automatic saves while iPhone Low Power Mode is on or the battery is at 25 % or less. Nothing is saved while the phone charges.")
        case .insulins:
            return ExperimentalTexts.text("insulinsFooter", "The chart shows how fast each insulin is working, in units per hour, stacked in its own colour along the bottom. A curve ends where its source stopped measuring; nothing is extrapolated.")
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

/// Edits the time-of-day periods of the prediction model (JugglucoNG `PredictionModelProfileScreen`).
/// Midnight always uses the single values on the previous screen; up to seven more periods follow.
struct ExperimentalPredictionPeriodsView: View {
    @State private var periods = UserDefaults.standard.experimentalPredictionPeriods
    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    var body: some View {
        List {
            Section(footer: Text(ExperimentalTexts.text("predictionPeriodsFooter", "From each start time until the next one these values replace the single ones. Before the first period, and when there are none, the single values apply."))) {
                LabeledContent("00:00", value: summary(carbRatio: UserDefaults.standard.experimentalPredictionCarbRatio,
                                                       sensitivityMgDl: UserDefaults.standard.experimentalPredictionInsulinSensitivityMgDl,
                                                       absorption: UserDefaults.standard.experimentalPredictionCarbAbsorption))
                // Index identity keeps a row stable while its start time is being edited.
                ForEach(periods.indices, id: \.self) { index in
                    let period = $periods[index]
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker(ExperimentalTexts.text("periodStart", "Starts at"), selection: Binding(
                            get: { Self.date(minute: period.wrappedValue.startMinute) },
                            set: { period.wrappedValue.startMinute = Self.minute(of: $0) }), displayedComponents: .hourAndMinute)
                        numberField(ExperimentalTexts.text("predictionSensitivity", "Insulin sensitivity (per unit)"),
                                    value: Binding(get: { isMgDl ? period.wrappedValue.insulinSensitivityMgDl : period.wrappedValue.insulinSensitivityMgDl * ConstantsBloodGlucose.mgDlToMmoll },
                                                   set: { period.wrappedValue.insulinSensitivityMgDl = isMgDl ? $0 : $0 / ConstantsBloodGlucose.mgDlToMmoll }),
                                    unit: isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                        numberField(ExperimentalTexts.text("predictionCarbRatio", "Carb ratio (grams per unit)"), value: period.carbRatio, unit: "g")
                        numberField(ExperimentalTexts.text("predictionAbsorption", "Carb absorption (grams per hour)"), value: period.carbAbsorption, unit: "g/h")
                    }
                }
                .onDelete { periods.remove(atOffsets: $0); save() }
            }
            if periods.count < ExperimentalPredictionPeriod.maximumCount {
                Button(ExperimentalTexts.text("periodAdd", "Add period")) { addPeriod() }
            }
        }
        .navigationTitle(ExperimentalTexts.text("predictionPeriods", "Time-of-day periods"))
        .onDisappear { save() }
    }

    private func numberField(_ title: String, value: Binding<Double>, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", value: value, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }

    private func summary(carbRatio: Double, sensitivityMgDl: Double, absorption: Double) -> String {
        let sensitivity = isMgDl ? sensitivityMgDl : sensitivityMgDl * ConstantsBloodGlucose.mgDlToMmoll
        return "\(ExperimentalSettingsViewModel.numberText(sensitivity, fractionDigits: isMgDl ? 0 : 1)) · 1:\(ExperimentalSettingsViewModel.numberText(carbRatio, fractionDigits: 1)) · \(ExperimentalSettingsViewModel.numberText(absorption, fractionDigits: 0)) g/h"
    }

    /// Splits the longest gap in the day, as JugglucoNG `suggestedSplitMinute`, inheriting its values.
    private func addPeriod() {
        let starts = [0] + periods.map(\.startMinute) + [1440]
        let gaps = zip(starts, starts.dropFirst()).map { ($0, $1 - $0) }
        guard let largest = gaps.max(by: { $0.1 < $1.1 }) else { return }
        let start = min(max(((largest.0 + largest.1 / 2 + 15) / 30) * 30, 1), 1439)
        let inherited = ExperimentalPredictionModel(defaults: .standard).parameters(at: Self.date(minute: start))
        periods.append(ExperimentalPredictionPeriod(startMinute: start, carbRatio: inherited.carbRatio,
                                                    insulinSensitivityMgDl: inherited.insulinSensitivityMgDl, carbAbsorption: inherited.carbAbsorption))
        save()
    }

    private func save() {
        periods = ExperimentalPredictionPeriod.sanitized(periods)
        UserDefaults.standard.experimentalPredictionPeriods = periods
    }

    private static func date(minute: Int) -> Date {
        Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minute * 60))
    }

    private static func minute(of date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}

/// Forecast error by horizon (JugglucoNG `PredictionAnalysisScreen`, simplified).
struct ExperimentalPredictionAccuracyView: View {
    @State private var report: [HorizonAccuracy] = []
    @State private var adaptiveReport: [HorizonAccuracy] = []
    @State private var blendReport: [HorizonAccuracy] = []
    @State private var forecastCount = 0
    @State private var forecasts: [RecordedForecast] = []
    @State private var readings: [(date: Date, mgDl: Double)] = []
    @State private var isLoading = true
    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    var body: some View {
        List {
            if isLoading {
                ProgressView()
            } else if forecastCount == 0 {
                Text(ExperimentalTexts.text("accuracyEmpty", "No forecasts recorded yet. Turn on Record accuracy and come back after a few hours."))
            } else {
                Section(header: adaptiveReport.isEmpty ? nil : Text(ExperimentalTexts.text("accuracyStandard", "Standard forecast")),
                        footer: Text(String(format: ExperimentalTexts.text("accuracyCount", "%ld forecasts recorded. A horizon needs at least %ld compared forecasts to say much."),
                                            forecastCount, PredictionAccuracy.minimumReliableCount))) {
                    horizonRows(report)
                }
                // JugglucoNG records the adaptive forecast from the same reading, so the two compare.
                if !adaptiveReport.isEmpty {
                    Section(header: Text(ExperimentalTexts.text("accuracyAdaptive", "Adaptive forecast")),
                            footer: Text(ExperimentalTexts.text("accuracyAdaptiveFooter", "Recorded from the same readings whenever the adaptive model could answer, whether or not it is drawn."))) {
                        horizonRows(adaptiveReport)
                    }
                }
                if !blendReport.isEmpty {
                    Section(header: Text(ExperimentalTexts.text("accuracyBlend", "Combined forecast")),
                            footer: Text(ExperimentalTexts.text("accuracyBlendFooter", "The adaptive and the standard forecast mixed by their recorded accuracy, recorded whenever both could answer."))) {
                        horizonRows(blendReport)
                    }
                }
                Section {
                    NavigationLink(ExperimentalTexts.text("inspectorTitle", "Past forecasts")) {
                        ExperimentalPredictionInspectorView(moments: PredictionInspector.moments(forecasts), readings: readings)
                    }
                }
                Section {
                    Button(ExperimentalTexts.text("accuracyClear", "Delete recorded forecasts"), role: .destructive) {
                        PredictionAccuracyRecorder.clear()
                        forecasts = []
                        report = []
                        adaptiveReport = []
                        blendReport = []
                        PredictionAccuracySummary.clear()
                        forecastCount = 0
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("accuracyShow", "Prediction accuracy"))
        .task { await load() }
    }

    @ViewBuilder
    private func horizonRows(_ horizons: [HorizonAccuracy]) -> some View {
        ForEach(horizons, id: \.horizonMinutes) { horizon in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(ExperimentalSettingsViewModel.minutesText(horizon.horizonMinutes)).font(.headline)
                    Spacer()
                    Text("n = \(horizon.count)").foregroundStyle(horizon.count < PredictionAccuracy.minimumReliableCount ? Color.orange : Color.secondary)
                }
                if horizon.count > 0 {
                    Text(String(format: ExperimentalTexts.text("accuracyLine", "Error %@ · no change %@ · bias %@"),
                                glucose(horizon.meanAbsoluteError), glucose(horizon.noChangeMeanAbsoluteError), glucose(horizon.bias, signed: true)))
                        .font(.subheadline)
                        .foregroundStyle(horizon.meanAbsoluteError <= horizon.noChangeMeanAbsoluteError ? Color.primary : Color.orange)
                }
            }
        }
    }

    private func glucose(_ mgDl: Double, signed: Bool = false) -> String {
        let value = isMgDl ? mgDl : mgDl * ConstantsBloodGlucose.mgDlToMmoll
        let text = ExperimentalSettingsViewModel.numberText(abs(value), fractionDigits: isMgDl ? 0 : 1)
        let sign = signed ? (value > 0 ? "+" : value < 0 ? "−" : "") : ""
        return sign + text + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    @MainActor
    private func load() async {
        let forecasts = PredictionAccuracyRecorder.load()
        self.forecasts = forecasts
        forecastCount = forecasts.filter(\.isStandard).count
        guard let earliest = forecasts.map(\.origin).min(), let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else {
            isLoading = false
            return
        }
        let readings = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadings(limit: nil, fromDate: earliest.addingTimeInterval(-60), forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }
        self.readings = readings.filter { $0.mgDl > 0 }.sorted { $0.date < $1.date }
        report = PredictionAccuracy.report(forecasts: forecasts.filter(\.isStandard), readings: readings)
        let adaptive = forecasts.filter(\.isAdaptive)
        adaptiveReport = adaptive.isEmpty ? [] : PredictionAccuracy.report(forecasts: adaptive, readings: readings)
        let blend = forecasts.filter(\.isBlend)
        blendReport = blend.isEmpty ? [] : PredictionAccuracy.report(forecasts: blend, readings: readings)
        isLoading = false
    }
}

/// A weigh-in from Apple Health arrives after the switch was tapped (the permission sheet and the read
/// are asynchronous), so the rows are built again when the body weight changes.
struct ExperimentalBodyWeightSettingsRefresh: ViewModifier {
    let isRelevant: Bool
    let refresh: () -> Void
    @AppStorage("experimentalBodyWeightKg") private var bodyWeightKg = 0.0

    func body(content: Content) -> some View {
        content.onChange(of: bodyWeightKg) {
            if isRelevant { refresh() }
        }
    }
}

/// How far off the shown forecast has been, from the hourly summary of the recorded ones.
struct ExperimentalPredictionVerdict: Equatable {
    let horizonMinutes: Int
    /// The length the chart draws.
    let shownMinutes: Int
    let count: Int
    let meanAbsoluteErrorMgDl: Double?
    let isRecording: Bool

    static func current(defaults: UserDefaults = .standard) -> ExperimentalPredictionVerdict {
        let shown = defaults.experimentalPredictionHorizonMinutes
        let horizon = PredictionAccuracy.horizons.last { $0 <= shown } ?? shown
        let models = PredictionAccuracySummary.stored(defaults: defaults)?.models ?? [:]
        // The forecast that the chart draws, as far as its records say; the standard one until then.
        var keys = [RecordedForecast.standardModel]
        if defaults.experimentalPredictionAdaptive {
            keys.insert(RecordedForecast.adaptiveModel, at: 0)
            if defaults.experimentalPredictionBlend { keys.insert(RecordedForecast.blendModel, at: 0) }
        }
        let score = keys.lazy.compactMap { models[$0]?.first { $0.minutes == horizon } }.first
        return ExperimentalPredictionVerdict(horizonMinutes: horizon, shownMinutes: shown, count: score?.count ?? 0, meanAbsoluteErrorMgDl: score?.meanAbsoluteError,
                                             isRecording: defaults.experimentalPredictionAccuracyEnabled)
    }

    var isReliable: Bool { count >= PredictionAccuracy.minimumReliableCount }

    var errorText: String? {
        guard isReliable, let error = meanAbsoluteErrorMgDl else { return nil }
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        return ExperimentalSettingsViewModel.numberText(error.mgDlToMmol(mgDl: isMgDl), fractionDigits: isMgDl ? 0 : 1)
            + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    /// One line for the overview: how far it reaches and how far off it is.
    var overviewText: String {
        let ahead = String(format: ExperimentalTexts.text("verdict.ahead", "%@ ahead"), ExperimentalSettingsViewModel.hoursText(shownMinutes))
        return errorText.map { ahead + ", " + String(format: ExperimentalTexts.text("verdict.offBy", "off by %@"), $0) } ?? ahead
    }

    var title: String {
        if let errorText { return String(format: ExperimentalTexts.text("verdict.title", "Off by %@ on average"), errorText) }
        return isRecording ? ExperimentalTexts.text("verdict.soon", "Too early to say") : ExperimentalTexts.text("accuracyShow", "Prediction accuracy")
    }

    var detail: String {
        if errorText != nil {
            return String(format: ExperimentalTexts.text("verdict.detail", "%@ after the forecast, over the last 14 days"), ExperimentalSettingsViewModel.hoursText(horizonMinutes))
        }
        guard isRecording else { return ExperimentalTexts.text("verdict.off", "Turn on Record accuracy to find out.") }
        return String(format: ExperimentalTexts.text("verdict.counted", "Compared forecasts: %ld of %ld"), min(count, PredictionAccuracy.minimumReliableCount),
                      PredictionAccuracy.minimumReliableCount)
    }
}

struct ExperimentalPredictionVerdictView: View {
    var body: some View {
        let verdict = ExperimentalPredictionVerdict.current()
        VStack(alignment: .leading, spacing: 3) {
            Text(verdict.title)
                .font(.headline)
                .foregroundStyle(ConstantsAppColors.primaryText)
            Text(verdict.detail)
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .padding(.vertical, 4)
    }
}

/// The last three hours and the forecast the Home chart draws right now.
struct ExperimentalPredictionPreview: View {
    /// Changes with every setting that changes the forecast.
    let signature: String

    @State private var readings: [(date: Date, mgDl: Double)] = []
    @State private var plots = GlucoseChartExperimentalPlots()
    @State private var isLoaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(ExperimentalTexts.text("preview.title", "How it looks now"))
                    .foregroundStyle(ConstantsAppColors.secondaryText)
                Spacer(minLength: 8)
                if let end = plots.prediction.last {
                    Text(endText(end))
                        .fontWeight(.semibold)
                        .foregroundStyle(ConstantsAppColors.accent)
                }
            }
            .font(.subheadline)
            if let first = readings.first, let last = readings.last, readings.count > 1 {
                let end = plots.prediction.last?.date ?? last.date
                Canvas { context, size in draw(context, size, start: first.date, end: max(end, last.date)) }
                    .frame(height: 110)
                    .accessibilityHidden(true)
                HStack {
                    Text(first.date.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(max(end, last.date).formatted(date: .omitted, time: .shortened))
                }
                .font(.caption)
                .foregroundStyle(ConstantsAppColors.secondaryText)
            }
            if isLoaded, plots.prediction.isEmpty {
                Text(ExperimentalTexts.text("preview.empty", "There is no forecast now. It starts from a reading at most 15 minutes old."))
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .padding(.vertical, 6)
        .task(id: signature) { await load() }
    }

    private func endText(_ point: GlucoseChartExperimentalPlots.PredictionPoint) -> String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        return String(format: ExperimentalTexts.text("preview.end", "about %@ at %@"),
                      ExperimentalSettingsViewModel.numberText(point.mgDl.mgDlToMmol(mgDl: isMgDl), fractionDigits: isMgDl ? 0 : 1),
                      point.date.formatted(date: .omitted, time: .shortened))
    }

    @MainActor
    private func load() async {
        defer { isLoaded = true }
        guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager else { return }
        let now = Date()
        let start = now.addingTimeInterval(-3 * 3600)
        readings = BgReadingsAccessor(coreDataManager: coreDataManager)
            .getLatestBgReadingSnapshots(limit: nil, fromDate: start, forSensor: nil, ignoreRawData: true, ignoreCalculatedValue: false)
            .map { (date: $0.timeStamp, mgDl: $0.finalValue) }.filter { $0.mgDl > 0 }.sorted { $0.date < $1.date }
        var state = GlucoseChartState.empty(startDate: start, endDate: now)
        state.bgReadingDates = readings.map { $0.date }
        state.bgReadingValues = readings.map { $0.mgDl }
        let computed = await ExperimentalChartInputs.plots(chartState: state, dataStart: start, dataEnd: now, showsInsulin: false)
        guard !Task.isCancelled else { return }
        plots = computed
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, start: Date, end: Date) {
        let defaults = UserDefaults.standard
        let low = defaults.lowMarkValue, high = defaults.highMarkValue
        let values = readings.map { $0.mgDl } + plots.prediction.map { $0.mgDl } + [low, high]
        let bottom = (values.min() ?? low) - 8, top = (values.max() ?? high) + 8
        let span = max(end.timeIntervalSince(start), 1)
        func point(_ date: Date, _ mgDl: Double) -> CGPoint {
            CGPoint(x: size.width * date.timeIntervalSince(start) / span, y: size.height * (top - min(max(mgDl, bottom), top)) / (top - bottom))
        }
        let palette = GlucoseRangePalette.current()
        if high > low {
            let upper = point(start, high).y, lower = point(start, low).y
            context.fill(Path(CGRect(x: 0, y: upper, width: size.width, height: lower - upper)),
                         with: .color(palette.color(GlucoseRangeBand.inRange).opacity(0.14)))
        }
        if plots.predictionRange.count > 1 {
            var band = Path()
            band.addLines(plots.predictionRange.map { point($0.date, $0.upper) } + plots.predictionRange.reversed().map { point($0.date, $0.lower) })
            band.closeSubpath()
            context.fill(band, with: .color(ConstantsAppColors.accent.opacity(0.18)))
        }
        for index in readings.indices.dropFirst() where readings[index].date.timeIntervalSince(readings[index - 1].date) < 16 * 60 {
            var line = Path()
            line.move(to: point(readings[index - 1].date, readings[index - 1].mgDl))
            line.addLine(to: point(readings[index].date, readings[index].mgDl))
            context.stroke(line, with: .color(palette.color(GlucoseRangeBand.of(mgDl: readings[index].mgDl))), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        if plots.prediction.count > 1 {
            var line = Path()
            line.addLines(plots.prediction.map { point($0.date, $0.mgDl) })
            context.stroke(line, with: .color(ConstantsAppColors.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 5]))
        }
    }
}

/// The button of the recommended set, with its confirmation.
struct ExperimentalRecommendedSetButton: View {
    @State private var isConfirming = false
    @State private var isApplied = ExperimentalRecommendedSet.isApplied()

    var body: some View {
        Button(isApplied ? Texts_Common.on : ExperimentalTexts.text("recommendedTurnOn", "Turn on")) {
            isConfirming = true
        }
        .disabled(isApplied)
        .alert(ExperimentalTexts.text("recommendedConfirmTitle", "Turn on the recommended set?"), isPresented: $isConfirming) {
            Button(ExperimentalTexts.text("recommendedTurnOn", "Turn on")) {
                ExperimentalRecommendedSet.apply()
                if let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager {
                    AdaptiveForecastStore.refreshIfDue(coreDataManager: coreDataManager)
                }
                isApplied = true
            }
            Button(Texts_Common.Cancel, role: .cancel) {}
        } message: {
            Text(ExperimentalTexts.text("recommendedConfirmMessage", "Turns on the glucose prediction with the adaptive forecast, accuracy recording, combining by accuracy and the likely range; the insulin activity on the chart; the chart cursor; the likely range around Sibionics Adaptive V2 readings; Consider IOB and recent glucose for the predicted low alert; and automatic power saving. Alarms, dose hints, Nightscout uploads and the chart style stay as they are. Each can be switched off again below."))
        }
    }
}

/// Glucy's "Glucose colors": a palette, own colours for the bands, and the size of the dots on the main chart.
struct ExperimentalGlucoseColoursView: View {
    @State private var palette = GlucoseRangePalette.current()
    @State private var dotScale = UserDefaults.standard.experimentalGlucoseDotScale
    /// What the widgets and the watch last got.
    @State private var published = GlucoseRangePalette.current()

    var body: some View {
        Form {
            Section {
                Picker(ExperimentalTexts.text("colours.preset", "Palette"), selection: Binding(
                    get: { palette.preset },
                    set: { preset in update { $0.choose(preset) } })) {
                    ForEach(GlucoseRangePalette.Preset.allCases) { Text(Self.title($0)).tag($0) }
                }
                ForEach(GlucoseRangeBand.allCases) { band in
                    ColorPicker(Self.title(band), selection: colour(band), supportsOpacity: false)
                }
                if !palette.custom.isEmpty {
                    Button(ExperimentalTexts.text("colours.reset", "Reset colours")) { update { $0.choose($0.preset) } }
                }
            }
            Section(ExperimentalTexts.text("colours.dotSize", "Dot size")) {
                HStack {
                    Slider(value: $dotScale, in: GlucoseDotScale.range, step: GlucoseDotScale.step)
                    Text(dotScale, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("colours.open", "Colours and dot size"))
        .onChange(of: dotScale) { _, scale in UserDefaults.standard.experimentalGlucoseDotScale = scale }
        .onDisappear {
            guard palette != published else { return }
            published = palette
            NotificationCenter.default.post(name: .glucoseColoursDidChange, object: nil)
        }
    }

    private func update(_ change: (inout GlucoseRangePalette) -> Void) {
        change(&palette)
        palette.save()
    }

    private func colour(_ band: GlucoseRangeBand) -> Binding<Color> {
        Binding(get: { palette.color(band) }, set: { colour in
            let rgb = Self.rgb(colour)
            // The picker also writes back the colour it shows.
            guard rgb != Self.rgb(palette.color(band)) else { return }
            update { $0.custom[band] = rgb }
        })
    }

    private static func rgb(_ colour: Color) -> UInt32 {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(colour).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return GlucoseRangePalette.packed(red: Double(red), green: Double(green), blue: Double(blue))
    }

    static func title(_ preset: GlucoseRangePalette.Preset) -> String {
        switch preset {
        case .standard: return ExperimentalTexts.text("colours.preset.standard", "Standard")
        case .muted: return ExperimentalTexts.text("colours.preset.muted", "Muted")
        case .vibrant: return ExperimentalTexts.text("colours.preset.vibrant", "Vibrant")
        case .aurora: return ExperimentalTexts.text("colours.preset.aurora", "Aurora")
        case .gdh: return ExperimentalTexts.text("colours.preset.gdh", "GDH")
        case .colorBlind: return ExperimentalTexts.text("colours.preset.colorBlind", "Colour-blind friendly")
        }
    }

    static func title(_ band: GlucoseRangeBand) -> String {
        switch band {
        case .urgentLow: return ExperimentalTexts.text("colours.band.urgentLow", "Urgent low")
        case .low: return ExperimentalTexts.text("colours.band.low", "Low")
        case .inRange: return ExperimentalTexts.text("colours.band.inRange", "In range")
        case .high: return ExperimentalTexts.text("colours.band.high", "High")
        case .urgentHigh: return ExperimentalTexts.text("colours.band.urgentHigh", "Urgent high")
        }
    }
}

/// Sensitivity and carb ratio estimated from the person's own history (`TherapyParameterEstimator`),
/// per period of the prediction model, each with a button that writes it into the settings.
struct ExperimentalParameterSuggestionsView: View {
    @State private var suggestions: [TherapyParameterEstimator.Suggestion] = []
    @State private var corrections = 0
    @State private var meals = 0
    @State private var applied: Set<TherapyParameterEstimator.Suggestion> = []
    @State private var isLoading = true
    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    var body: some View {
        List {
            if isLoading {
                ProgressView()
            } else {
                Section(footer: Text(String(format: ExperimentalTexts.text("suggestFound", "Found %ld corrections and %ld meals in the last 28 days that are clean enough to read."),
                                            corrections, meals))) {
                    if suggestions.isEmpty {
                        Text(String(format: ExperimentalTexts.text("suggestNone", "Not enough yet: each period needs at least %ld corrections or %ld meals."),
                                    TherapyParameterEstimator.minimumEvents, TherapyParameterEstimator.minimumEvents))
                    }
                    ForEach(suggestions, id: \.self) { suggestion in
                        row(suggestion)
                    }
                }
                Section(footer: Text(ExperimentalTexts.text("suggestFooter", "NOT MEDICAL ADVICE. Estimated only from quiet stretches of your own logged history. A correction is a lone bolus of at least 0.5 U from at least 120 mg/dL (6.7 mmol/L) with no carbs, exercise or other insulin from three hours before to four hours after; a meal is carbs bolused within 30 minutes with nothing else for five hours. Readings must run throughout and stay above 70 mg/dL (3.9 mmol/L). Unlogged food, exercise, illness, stress, sensor error and a wrong basal all bend the numbers. Use changes only the prediction model; discuss your real doses with your care team."))) {
                    EmptyView()
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("suggestTitle", "Suggest from history"))
        .task { await load() }
    }

    private func row(_ suggestion: TherapyParameterEstimator.Suggestion) -> some View {
        let isSensitivity = suggestion.parameter == .sensitivity
        let title = isSensitivity ? ExperimentalTexts.text("predictionSensitivity", "Insulin sensitivity (per unit)")
            : ExperimentalTexts.text("predictionCarbRatio", "Carb ratio (grams per unit)")
        let format = isSensitivity ? ExperimentalTexts.text("suggestSensitivityLine", "Suggested %@, now %@, from %ld corrections")
            : ExperimentalTexts.text("suggestCarbRatioLine", "Suggested %@, now %@, from %ld meals")
        return VStack(alignment: .leading, spacing: 6) {
            Text(periodText(suggestion.periodStartMinute)).font(.caption).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(String(format: format, valueText(suggestion.suggested, suggestion.parameter), valueText(suggestion.current, suggestion.parameter),
                        suggestion.events))
                .font(.subheadline)
            if applied.contains(suggestion) {
                Text(ExperimentalTexts.text("suggestApplied", "Applied")).font(.subheadline).foregroundStyle(.green)
            } else {
                Button(ExperimentalTexts.text("suggestUse", "Use")) {
                    TherapyParameterEstimator.apply(suggestion)
                    applied.insert(suggestion)
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func periodText(_ start: Int?) -> String {
        guard let start else {
            return UserDefaults.standard.experimentalPredictionPeriods.isEmpty
                ? ExperimentalTexts.text("suggestAllDay", "Whole day") : ExperimentalTexts.text("suggestFromMidnight", "From midnight")
        }
        return String(format: ExperimentalTexts.text("suggestFrom", "From %@"), String(format: "%02d:%02d", start / 60, start % 60))
    }

    private func valueText(_ value: Double, _ parameter: TherapyParameterEstimator.Parameter) -> String {
        switch parameter {
        case .sensitivity:
            let shown = isMgDl ? value : value * ConstantsBloodGlucose.mgDlToMmoll
            return ExperimentalSettingsViewModel.numberText(shown, fractionDigits: isMgDl ? 0 : 1) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
        case .carbRatio:
            return ExperimentalSettingsViewModel.numberText(value, fractionDigits: 1) + " g"
        }
    }

    @MainActor
    private func load() async {
        defer { isLoading = false }
        guard let coreDataManager = TherapyMetricsManager.shared.configuredCoreDataManager,
              let history = await TherapyParameterEstimator.load(coreDataManager: coreDataManager) else { return }
        let model = ExperimentalPredictionModel(defaults: .standard)
        let events = await Task.detached(priority: .userInitiated) {
            TherapyParameterEstimator.events(readings: history.readings, treatments: history.treatments, model: model)
        }.value
        corrections = events.filter { $0.parameter == .sensitivity }.count
        meals = events.filter { $0.parameter == .carbRatio }.count
        suggestions = TherapyParameterEstimator.suggestions(events: events, model: model)
    }
}

/// JugglucoNG's prediction inspector: one recorded forecast at a time, drawn over the readings of
/// the hour before and the two hours after, with what it said and what happened at each horizon.
struct ExperimentalPredictionInspectorView: View {
    let moments: [PredictionInspector.Moment]
    let readings: [(date: Date, mgDl: Double)]
    @State private var index = 0
    private let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl

    private struct Point: Identifiable {
        let series: String
        let date: Date
        let mgDl: Double
        var id: String { series + String(date.timeIntervalSince1970) }
    }

    var body: some View {
        List {
            if moments.isEmpty {
                Text(ExperimentalTexts.text("accuracyEmpty", "No forecasts recorded yet. Turn on Record accuracy and come back after a few hours."))
            } else {
                let moment = moments[min(index, moments.count - 1)]
                Section {
                    HStack {
                        Button {
                            index = min(index + 1, moments.count - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(index >= moments.count - 1)
                        .accessibilityLabel(ExperimentalTexts.text("inspectorPrevious", "Earlier forecast"))
                        Spacer()
                        Text(String(format: ExperimentalTexts.text("inspectorForecastAt", "Forecast at %@"),
                                    moment.origin.formatted(date: .abbreviated, time: .shortened)))
                            .font(.headline)
                        Spacer()
                        Button {
                            index = max(index - 1, 0)
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(index == 0)
                        .accessibilityLabel(ExperimentalTexts.text("inspectorNext", "Later forecast"))
                    }
                    .buttonStyle(.borderless)
                    chart(moment)
                        .frame(height: 220)
                }
                Section(footer: Text(ExperimentalTexts.text("inspectorFooter", "Solid: the readings that followed. Dashed: the standard forecast; dotted: the adaptive one. A forecast is compared with the glucose at each horizon, read between two readings when needed."))) {
                    outcomeHeader(hasAdaptive: moment.adaptive != nil)
                    ForEach(PredictionAccuracy.horizons, id: \.self) { horizon in
                        outcomeRow(moment: moment, horizon: horizon)
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("inspectorTitle", "Past forecasts"))
    }

    private func points(_ moment: PredictionInspector.Moment) -> [Point] {
        let start = moment.origin.addingTimeInterval(-60 * 60), end = moment.origin.addingTimeInterval(120 * 60)
        var points = readings.filter { $0.date >= start && $0.date <= end }.map { Point(series: "actual", date: $0.date, mgDl: $0.mgDl) }
        for (series, predicted) in [("standard", moment.standard), ("adaptive", moment.adaptive)] {
            guard let predicted else { continue }
            points.append(Point(series: series, date: moment.origin, mgDl: moment.originMgDl))
            for horizon in predicted.keys.sorted() {
                if let value = predicted[horizon] {
                    points.append(Point(series: series, date: moment.origin.addingTimeInterval(TimeInterval(horizon * 60)), mgDl: value))
                }
            }
        }
        return points
    }

    private func chart(_ moment: PredictionInspector.Moment) -> some View {
        Chart(points(moment)) { point in
            LineMark(x: .value("Time", point.date), y: .value("BG", display(point.mgDl)), series: .value("Series", point.series))
                .foregroundStyle(point.series == "actual" ? Color.primary : ConstantsGlucoseChartSwiftUI.experimentalPredictionColor)
                .lineStyle(point.series == "actual" ? StrokeStyle(lineWidth: 2)
                           : point.series == "adaptive" ? StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.1, 5])
                           : StrokeStyle(lineWidth: 2, dash: [6, 4]))
            if point.series != "actual" {
                PointMark(x: .value("Time", point.date), y: .value("BG", display(point.mgDl)))
                    .symbolSize(18)
                    .foregroundStyle(ConstantsGlucoseChartSwiftUI.experimentalPredictionColor)
            }
        }
        .chartXScale(domain: moment.origin.addingTimeInterval(-60 * 60)...moment.origin.addingTimeInterval(120 * 60))
    }

    private func outcomeHeader(hasAdaptive: Bool) -> some View {
        HStack {
            Text(ExperimentalTexts.text("inspectorIn", "In")).frame(maxWidth: .infinity, alignment: .leading)
            Text(ExperimentalTexts.text("accuracyStandard", "Standard forecast")).frame(maxWidth: .infinity, alignment: .trailing)
            if hasAdaptive {
                Text(ExperimentalTexts.text("accuracyAdaptive", "Adaptive forecast")).frame(maxWidth: .infinity, alignment: .trailing)
            }
            Text(ExperimentalTexts.text("inspectorActual", "Actual")).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(2)
    }

    private func outcomeRow(moment: PredictionInspector.Moment, horizon: Int) -> some View {
        let outcome = PredictionInspector.outcome(origin: moment.origin, horizon: horizon, readings: readings,
                                                  maximumGap: PredictionAccuracy.maximumGap(readings: readings))
        let actualText: String
        switch outcome {
        case .actual(let value): actualText = glucose(value)
        case .pending: actualText = ExperimentalTexts.text("inspectorPending", "waiting")
        case .missing: actualText = ExperimentalTexts.text("inspectorMissing", "no reading")
        }
        return HStack {
            Text(ExperimentalSettingsViewModel.minutesText(horizon)).frame(maxWidth: .infinity, alignment: .leading)
            Text(moment.standard?[horizon].map(glucose) ?? "–").frame(maxWidth: .infinity, alignment: .trailing)
            if moment.adaptive != nil {
                Text(moment.adaptive?[horizon].map(glucose) ?? "–").frame(maxWidth: .infinity, alignment: .trailing)
            }
            Text(actualText).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.callout.monospacedDigit())
    }

    private func display(_ mgDl: Double) -> Double { isMgDl ? mgDl : mgDl * ConstantsBloodGlucose.mgDlToMmoll }

    private func glucose(_ mgDl: Double) -> String {
        ExperimentalSettingsViewModel.numberText(display(mgDl), fractionDigits: isMgDl ? 0 : 1)
    }
}

/// JugglucoNG's glucose meter settings: one paired meter, read on demand and when the app comes
/// back to the foreground; its readings become BG checks.
struct GlucoseMeterSettingsView: View {
    @ObservedObject private var link = GlucoseMeterLink.shared
    @State private var meter = GlucoseMeterStore.meter()
    @State private var pendingSatellite: GlucoseMeterLink.Found?
    @State private var satelliteCode = ""

    var body: some View {
        List {
            if let meter {
                Section(footer: Text(ExperimentalTexts.text("meter.pairedFooter", "Switch the meter on (most do after a measurement) before reading it. Only readings newer than the last one read are fetched; a reading already logged within a minute with the same value is skipped."))) {
                    LabeledContent(ExperimentalTexts.text("meter.paired", "Meter"), value: meter.name)
                    LabeledContent(ExperimentalTexts.text("meter.lastSync", "Last read"),
                                   value: meter.lastSync?.formatted(date: .abbreviated, time: .shortened)
                                       ?? ExperimentalTexts.text("meter.never", "Never"))
                    Button(ExperimentalTexts.text("meter.sync", "Read now")) { link.sync() }
                        .disabled(isBusy)
                    Button(ExperimentalTexts.text("meter.forget", "Forget this meter"), role: .destructive) {
                        link.forget()
                        self.meter = nil
                    }
                }
            } else {
                Section(footer: Text(ExperimentalTexts.text("meter.scanFooter", "Put the meter in pairing mode (see its manual), then search. iOS asks for the meter's PIN when it needs one."))) {
                    if link.state == .scanning {
                        HStack {
                            ProgressView()
                            Text(ExperimentalTexts.text("meter.searching", "Searching…"))
                            Spacer()
                            Button(Texts_Common.Cancel) { link.stopScan() }
                        }
                    } else {
                        Button(ExperimentalTexts.text("meter.search", "Search for meters")) { link.startScan() }
                    }
                    ForEach(link.found) { found in
                        Button {
                            if found.kind == .satellite {
                                satelliteCode = ""
                                pendingSatellite = found
                            } else {
                                link.pair(found)
                                meter = GlucoseMeterStore.meter()
                            }
                        } label: {
                            LabeledContent(found.name, value: found.kind == .verio ? "OneTouch Verio"
                                           : found.kind == .satellite ? "Satellite" : "Glucose Profile")
                        }
                    }
                }
            }
            if let status = statusText {
                Section {
                    HStack {
                        if isBusy { ProgressView() }
                        Text(status)
                    }
                }
            }
            if let outcome = MeterCalibrationStore.lastOutcome() {
                Section(header: Text(ExperimentalTexts.text("meterCalibration.last", "Last meter reading and calibration"))) {
                    Text(MeterCalibration.outcomeText(outcome, glucose: glucoseText(outcome.mgDl),
                                                      time: outcome.measured.formatted(date: .abbreviated, time: .shortened)))
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("meter.title", "Glucose meters (Bluetooth)"))
        .onChange(of: link.state) { meter = GlucoseMeterStore.meter() }
        .alert(ExperimentalTexts.text("meter.satelliteCode", "Code on the meter"),
               isPresented: Binding(get: { pendingSatellite != nil }, set: { if !$0 { pendingSatellite = nil } })) {
            TextField("E1234567", text: $satelliteCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button(Texts_Common.Cancel, role: .cancel) { pendingSatellite = nil }
            Button(ExperimentalTexts.text("meter.pair", "Pair")) {
                if let found = pendingSatellite, SatelliteMeterProtocol.resolvePin(satelliteCode) != nil {
                    link.pair(found, pin: satelliteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
                    meter = GlucoseMeterStore.meter()
                }
                pendingSatellite = nil
            }
        } message: {
            Text(ExperimentalTexts.text("meter.satelliteCodeMessage", "Enter the code printed on the meter (a letter and at least seven digits) or its three-digit PIN."))
        }
        .onDisappear { link.stopScan() }
    }

    private var isBusy: Bool {
        if case .reading = link.state { return true }
        return link.state == .scanning
    }

    private func glucoseText(_ mgDl: Double) -> String {
        let isMgDl = UserDefaults.standard.bloodGlucoseUnitIsMgDl
        return mgDl.mgDlToMmolAndToString(mgDl: isMgDl) + " " + (isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
    }

    private var statusText: String? {
        switch link.state {
        case .idle, .scanning: return nil
        case .reading(let name): return String(format: ExperimentalTexts.text("meter.reading", "Reading %@…"), name)
        case .finished(let imported): return String(format: ExperimentalTexts.text("meter.imported", "%ld new readings logged as BG checks."), imported)
        case .failed(let message): return message
        }
    }
}

// MARK: - Custom insulins

/// The person's own insulins: a name, and when their action starts, peaks and ends.
struct CustomInsulinsView: View {
    @State private var insulins = CustomInsulinStore.active()
    @State private var edited: CustomInsulin?

    var body: some View {
        List {
            Section(footer: Text(ExperimentalTexts.text("customInsulinsFooter",
                                                        "They appear in the insulin pickers. A change also applies to doses already logged."))) {
                ForEach(insulins) { insulin in
                    Button {
                        edited = insulin
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(insulin.name).foregroundStyle(ConstantsAppColors.rowTitleText)
                            Text(Self.summary(of: insulin)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    offsets.map { insulins[$0].id }.forEach { CustomInsulinStore.delete(id: $0) }
                    insulins = CustomInsulinStore.active()
                }
                if insulins.count < CustomInsulinStore.maximumCount {
                    Button {
                        edited = CustomInsulinStore.draft()
                    } label: {
                        Label(ExperimentalTexts.text("customInsulinAdd", "Add insulin"), systemImage: "plus")
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("customInsulins", "Custom insulins"))
        .sheet(item: $edited) { insulin in
            CustomInsulinEditorView(insulin: insulin) { saved in
                CustomInsulinStore.save(saved)
                insulins = CustomInsulinStore.active()
            }
        }
    }

    /// "Bolus · onset 15 min · peak 75 min · lasts 5 h".
    static func summary(of insulin: CustomInsulin) -> String {
        let kind = insulin.isBasal ? ExperimentalTexts.text("customInsulinBasal", "Basal") : ExperimentalTexts.text("customInsulinBolus", "Bolus")
        return String(format: ExperimentalTexts.text("customInsulinSummary", "%@ · onset %@ min · peak %@ min · lasts %@ h"),
                      kind, String(insulin.onsetMinutes), String(insulin.peakMinutes), hoursText(insulin.durationMinutes))
    }

    static func hoursText(_ minutes: Int) -> String {
        (Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
}

/// Adds or changes one custom insulin, with a preview of its action curve.
struct CustomInsulinEditorView: View {
    @State private var insulin: CustomInsulin
    // Text fields, so that Save always sees what is on screen.
    @State private var onset: String
    @State private var peak: String
    @State private var duration: String
    private let others: [CustomInsulin]
    private let isNew: Bool
    private let onSave: (CustomInsulin) -> Void

    @Environment(\.dismiss) private var dismiss

    init(insulin: CustomInsulin, onSave: @escaping (CustomInsulin) -> Void) {
        _insulin = State(initialValue: insulin)
        _onset = State(initialValue: String(insulin.onsetMinutes))
        _peak = State(initialValue: String(insulin.peakMinutes))
        _duration = State(initialValue: CustomInsulinsView.hoursText(insulin.durationMinutes))
        others = CustomInsulinStore.all()
        isNew = insulin.name.isEmpty
        self.onSave = onSave
    }

    /// The insulin as typed; a field that is not a number fails its check.
    private var typed: CustomInsulin {
        var value = insulin
        value.onsetMinutes = Int(onset.trimmingCharacters(in: .whitespaces)) ?? -1
        value.peakMinutes = Int(peak.trimmingCharacters(in: .whitespaces)) ?? -1
        value.durationMinutes = ExperimentalSettingsViewModel.parse(duration)
            .flatMap { $0 > 0 && $0 < 10_000 ? Int(($0 * 60).rounded()) : nil } ?? -1
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(ExperimentalTexts.text("customInsulinName", "Name"), text: $insulin.name)
                        .autocorrectionDisabled()
                    Picker(ExperimentalTexts.text("customInsulinType", "Type"), selection: Binding(
                        get: { insulin.isBasal },
                        set: { isBasal in
                            insulin.isBasal = isBasal
                            insulin.countsTowardPrediction = !isBasal
                        })) {
                        Text(ExperimentalTexts.text("customInsulinBolus", "Bolus")).tag(false)
                        Text(ExperimentalTexts.text("customInsulinBasal", "Basal")).tag(true)
                    }
                    Toggle(ExperimentalTexts.text("customInsulinCounts", "Count in IOB and forecast"), isOn: $insulin.countsTowardPrediction)
                }
                Section(header: Text(ExperimentalTexts.text("customInsulinCurve", "Action curve")), footer: problemText) {
                    numberField(ExperimentalTexts.text("customInsulinOnset", "Onset"), text: $onset, unit: Texts_Common.minuteshort, keyboard: .numberPad)
                    numberField(ExperimentalTexts.text("customInsulinPeak", "Peak"), text: $peak, unit: Texts_Common.minuteshort, keyboard: .numberPad)
                    numberField(ExperimentalTexts.text("customInsulinDuration", "Duration"), text: $duration, unit: Texts_Common.hourshort, keyboard: .decimalPad)
                    if typed.curveProblem == nil {
                        Chart(InsulinCurveCatalogue.customCurve(typed), id: \.minute) { point in
                            LineMark(x: .value("Hours", Double(point.minute) / 60), y: .value("Activity", point.activity))
                        }
                        .chartYAxis(.hidden)
                        .chartXAxisLabel(Texts_Common.hourshort)
                        .frame(height: 120)
                        .accessibilityHidden(true)
                    }
                }
            }
            .navigationTitle(isNew ? ExperimentalTexts.text("customInsulinAdd", "Add insulin") : insulin.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Texts_Common.Cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.save) {
                        onSave(typed)
                        dismiss()
                    }
                    .disabled(typed.problem(others: others) != nil)
                }
            }
        }
    }

    private func numberField(_ title: String, text: Binding<String>, unit: String, keyboard: UIKeyboardType) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("0", text: text)
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 80)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var problemText: some View {
        if let problem = typed.problem(others: others) {
            Text(message(for: problem))
        }
    }

    private func message(for problem: CustomInsulin.Problem) -> String {
        switch problem {
        case .name:
            return ExperimentalTexts.text("customInsulinNameHint", "Enter a name of 2 to 30 characters.")
        case .nameTaken:
            return ExperimentalTexts.text("customInsulinNameTaken", "Another insulin already has this name.")
        case .onset:
            return ExperimentalTexts.text("customInsulinOnsetHint", "Onset: 0 to 720 minutes.")
        case .duration:
            return String(format: ExperimentalTexts.text("customInsulinDurationHint", "Duration: 2 to %@ hours."),
                          String(typed.maximumDuration / 60))
        case .peak:
            return ExperimentalTexts.text("customInsulinPeakHint", "The peak comes at least 5 minutes after the onset and 30 before the end.")
        }
    }
}

// MARK: - Restricted mode

/// JugglucoNG's restricted mode, for a child's or another person's phone: with a PIN set, the
/// Settings and Devices tabs open only after it is entered. Readings, alarms, the chart and
/// treatments stay available. The lock returns when the app goes to the background.
enum RestrictedMode {
    static let pinKey = "experimentalRestrictedModePIN"
    static let pinLength = 4...8

    static func pin(defaults: UserDefaults = .standard) -> String? {
        guard let pin = defaults.string(forKey: pinKey), isValid(pin) else { return nil }
        return pin
    }

    static func isValid(_ pin: String) -> Bool {
        pinLength.contains(pin.count) && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Stores a valid PIN, or removes it with nil. Returns false for an invalid PIN.
    @discardableResult
    static func setPIN(_ pin: String?, defaults: UserDefaults = .standard) -> Bool {
        guard let pin else {
            defaults.removeObject(forKey: pinKey)
            return true
        }
        guard isValid(pin) else { return false }
        defaults.set(pin, forKey: pinKey)
        return true
    }
}

/// Covers its content with a PIN prompt while restricted mode is on and the PIN was not entered.
struct RestrictedModeGate: ViewModifier {
    @AppStorage(RestrictedMode.pinKey) private var storedPIN = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var isUnlocked = false
    @State private var entered = ""
    @State private var wrong = false

    func body(content: Content) -> some View {
        if RestrictedMode.isValid(storedPIN) && !isUnlocked {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(ConstantsAppColors.secondaryText)
                Text(ExperimentalTexts.text("restrictedPrompt", "Enter the PIN to open this tab"))
                    .multilineTextAlignment(.center)
                SecureField(ExperimentalTexts.text("restrictedPIN", "PIN"), text: $entered)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
                if wrong {
                    Text(ExperimentalTexts.text("restrictedWrong", "Wrong PIN")).foregroundStyle(Color.red).font(.footnote)
                }
                Button(ExperimentalTexts.text("restrictedUnlock", "Unlock")) {
                    if entered == storedPIN {
                        isUnlocked = true
                        wrong = false
                    } else {
                        wrong = true
                    }
                    entered = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(entered.isEmpty)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { isUnlocked = false }
                }
        }
    }
}

/// Sets, changes or removes the restricted mode PIN.
struct RestrictedModeSettingsView: View {
    @AppStorage(RestrictedMode.pinKey) private var storedPIN = ""
    @State private var newPIN = ""
    @State private var repeatPIN = ""

    private var canSave: Bool { RestrictedMode.isValid(newPIN) && newPIN == repeatPIN }

    var body: some View {
        List {
            Section(footer: Text(ExperimentalTexts.text("restrictedFooter", "With a PIN set, the Settings and Devices tabs open only after it is entered; the lock returns when the app goes to the background. Readings, alarms, the chart and treatments stay available. 4 to 8 digits. The PIN is stored on this phone without encryption: it keeps settings from being changed by accident, not from a determined person. If it is forgotten, reinstalling the app removes it."))) {
                LabeledContent(ExperimentalTexts.text("restricted", "Restricted mode"),
                               value: RestrictedMode.isValid(storedPIN) ? Texts_Common.on : Texts_Common.off)
                SecureField(ExperimentalTexts.text("restrictedNewPIN", "New PIN"), text: $newPIN).keyboardType(.numberPad)
                SecureField(ExperimentalTexts.text("restrictedRepeatPIN", "Repeat PIN"), text: $repeatPIN).keyboardType(.numberPad)
                Button(ExperimentalTexts.text("restrictedSave", "Set PIN")) {
                    RestrictedMode.setPIN(newPIN)
                    newPIN = ""
                    repeatPIN = ""
                }
                .disabled(!canSave)
                if RestrictedMode.isValid(storedPIN) {
                    Button(ExperimentalTexts.text("restrictedRemove", "Remove PIN"), role: .destructive) {
                        RestrictedMode.setPIN(nil)
                    }
                }
            }
        }
        .navigationTitle(ExperimentalTexts.text("restricted", "Restricted mode"))
    }
}

// MARK: - Quiet window

/// Starts and ends the quiet window and shows how long it still runs.
struct QuietWindowControl: View {
    @State private var until = ExperimentalQuietWindow.until()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let until {
                Text(String(format: ExperimentalTexts.text("quietUntil", "Alarms are quiet until %@"),
                            until.formatted(date: .omitted, time: .shortened)))
                    .foregroundStyle(Color.orange)
                Button(ExperimentalTexts.text("quietEnd", "End now"), role: .destructive) {
                    ExperimentalQuietWindow.end()
                    QuietWindowNotice.ended()
                    self.until = nil
                }
            } else {
                Text(ExperimentalTexts.text("quietOff", "Alarms sound as usual"))
                    .foregroundStyle(.secondary)
                HStack {
                    ForEach(ExperimentalQuietWindow.presetMinutes, id: \.self) { minutes in
                        Button(DateComponentsFormatter.localizedString(
                            from: minutes < 60 ? DateComponents(minute: minutes) : DateComponents(hour: minutes / 60),
                            unitsStyle: .short) ?? "\(minutes)") {
                            let end = ExperimentalQuietWindow.start(minutes: minutes)
                            QuietWindowNotice.started(until: end)
                            until = end
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .onAppear { until = ExperimentalQuietWindow.until() }
    }
}

/// Keeps the quiet window visible outside the app: a silent notification while it runs, replaced
/// by "ended" when it is over (scheduled, so it appears even if the app is not running then).
enum QuietWindowNotice {
    static let identifier = "experimentalQuietWindow"

    static func started(until: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        let running = UNMutableNotificationContent()
        running.title = ExperimentalTexts.text("quietWindow", "Quiet window")
        running.body = String(format: ExperimentalTexts.text("quietUntil", "Alarms are quiet until %@"),
                              until.formatted(date: .omitted, time: .shortened))
        center.add(UNNotificationRequest(identifier: identifier, content: running, trigger: nil), withCompletionHandler: nil)
        let interval = until.timeIntervalSinceNow
        guard interval > 1 else { return }
        center.add(UNNotificationRequest(identifier: identifier, content: endedContent(),
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)),
                   withCompletionHandler: nil)
    }

    static func ended() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.add(UNNotificationRequest(identifier: identifier, content: endedContent(), trigger: nil), withCompletionHandler: nil)
    }

    private static func endedContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = ExperimentalTexts.text("quietWindow", "Quiet window")
        content.body = ExperimentalTexts.text("quietEnded", "The quiet window is over: alarms sound as usual.")
        return content
    }
}
