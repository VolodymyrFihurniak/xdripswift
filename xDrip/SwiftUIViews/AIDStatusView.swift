//
//  AIDStatusView.swift
//  xdrip
//
//  Created by Paul Plant on 3/11/24.
//  Copyright © 2024 Johan Degraeve. All rights reserved.
//

import SwiftUI
import Combine

struct AIDStatusView: View {
    // MARK: - environment objects
    
    /// reference to nightscoutSyncManager
    @EnvironmentObject var nightscoutSyncManager: NightscoutSyncManager
    
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
    
    // MARK: - private properties
    
    // store a boolean flag. We'll toggle this with the timer to refresh the view
    @State private var refreshView = false
    
    // save typing
    /// is true if the user is using mg/dL units (pulled from UserDefaults)
    private let isMgDl: Bool = UserDefaults.standard.bloodGlucoseUnitIsMgDl
    
    /// a common string to show in case a property/value is nil
    private let nilString = "-"
    
    /// used to refresh the view every few seconds in case the device status has been updated in the background
    private let timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    
    // MARK: - SwiftUI views

    private var glucoseUnit: String { isMgDl ? Texts_Common.mgdl : Texts_Common.mmol }

    var body: some View {
        let deviceStatus = nightscoutSyncManager.deviceStatus

        NavigationStack {
            List {
                Section {
                    stateCard(deviceStatus)
                }
                .id(refreshView)

                Section {
                    figures(deviceStatus)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section(header: Text("Pump")) {
                    pumpCard(deviceStatus)
                }

                Section(header: Text(LoopStatusTexts.text("more", "More")),
                        footer: Text(LoopStatusTexts.text("footer", "For viewing only: the loop is controlled by its own app."))) {
                    NavigationLink {
                        profileList
                    } label: {
                        link("clock", LoopStatusTexts.text("profile", "Profile"), LoopStatusTexts.text("profile.detail", "basal, sensitivity and ratios by the hour"))
                    }
                    NavigationLink {
                        detailList
                    } label: {
                        link("info.circle", LoopStatusTexts.text("details", "All details"), LoopStatusTexts.text("details.detail", "device, last cycle, answer of the loop"))
                    }
                }
            }
            .ipadReadableContentWidth(920)
            .background(ConstantsAppColors.groupedBackground.ignoresSafeArea())
            .navigationTitle(LoopStatusTexts.text("title", "Loop"))
            .toolbarBackground(ConstantsAppColors.groupedBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SheetCloseButton {
                        self.presentationMode.wrappedValue.dismiss()
                    }
                }
            }
            .onReceive(timer, perform: { _ in
                refreshView.toggle()
            })
        }
    }

    /// Whether the loop works, in the first words.
    private func stateCard(_ deviceStatus: NightscoutDeviceStatus) -> some View {
        let color = deviceStatus.deviceStatusColor()
        return HStack(spacing: 14) {
            deviceStatus.deviceStatusIconImage()
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 52, height: 52)
                .background(color.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(deviceStatus.deviceStatusTitle())
                    .font(.title2.weight(.bold))
                    .foregroundStyle(color)
                if deviceStatus.lastLoopDate != .distantPast {
                    Text(String(format: LoopStatusTexts.text("lastCycle", "last cycle %@"), deviceStatus.lastLoopDate.daysAndHoursAgo(appendAgo: true)))
                        .font(.subheadline)
                }
                if let system = deviceStatus.systemName() {
                    Text(String(format: LoopStatusTexts.text("through", "%@ through Nightscout"),
                                [system, deviceStatus.appVersion?.components(separatedBy: "-").first].compactMap { $0 }.joined(separator: " ")))
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                if let error = deviceStatus.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.urgent)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func figures(_ deviceStatus: NightscoutDeviceStatus) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            figure(LoopStatusTexts.text("iob", "Insulin on board"), deviceStatus.iob?.round(toDecimalPlaces: 2).stringWithoutTrailingZeroes,
                   Texts_TreatmentsView.insulinUnit, ConstantsAppColors.insulinOnBoard)
            figure(LoopStatusTexts.text("cob", "Carbs on board"), deviceStatus.cob?.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes,
                   Texts_TreatmentsView.carbsUnit, ConstantsAppColors.carbsOnBoard)
            figure(LoopStatusTexts.text("basal", "Basal now"), deviceStatus.rate?.round(toDecimalPlaces: 2).description,
                   Texts_TreatmentsView.basalRateUnit, ConstantsAppColors.primaryText)
            figure(LoopStatusTexts.text("eventual", "Where glucose is heading"), deviceStatus.eventualBG?.mgDlToMmolAndToString(mgDl: isMgDl),
                   glucoseUnit, deviceStatus.eventualBG.map { GlucoseRangePalette.current().rangeColor(mgDl: $0) } ?? ConstantsAppColors.primaryText)
        }
    }

    private func figure(_ title: String, _ value: String?, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(ConstantsAppColors.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? nilString)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(value == nil ? ConstantsAppColors.secondaryText : color)
                Text(unit)
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(ConstantsAppColors.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func pumpCard(_ deviceStatus: NightscoutDeviceStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                pumpFigure(reservoirText(deviceStatus), LoopStatusTexts.text("reservoir", "in the reservoir"), deviceStatus.pumpReservoirColor())
                pumpFigure(percentText(deviceStatus.pumpBatteryPercent), LoopStatusTexts.text("pumpBattery", "pump battery"),
                           deviceStatus.batteryImage(percent: deviceStatus.pumpBatteryPercent)?.color)
                pumpFigure(percentText(deviceStatus.uploaderBatteryPercent), LoopStatusTexts.text("phoneBattery", "phone battery"),
                           deviceStatus.batteryImage(percent: deviceStatus.uploaderBatteryPercent)?.color)
            }
            if let pumpStatus = deviceStatus.pumpStatus {
                Text(pumpStatus.capitalized)
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .padding(.vertical, 4)
    }

    private func pumpFigure(_ value: String, _ title: String, _ color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color ?? ConstantsAppColors.primaryText)
            Text(title)
                .font(.footnote)
                .foregroundStyle(ConstantsAppColors.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func percentText(_ percent: Int?) -> String {
        percent.map { "\($0) %" } ?? nilString
    }

    private func reservoirText(_ deviceStatus: NightscoutDeviceStatus) -> String {
        guard let pumpReservoir = deviceStatus.pumpReservoir else { return nilString }
        if pumpReservoir == ConstantsNightscout.omniPodReservoirFlagNumber { return "50+ " + Texts_TreatmentsView.insulinUnit }
        // show one decimal place if available when less than 10 units
        return pumpReservoir.round(toDecimalPlaces: pumpReservoir < ConstantsHomeView.pumpReservoirUrgent ? 1 : 0).stringWithoutTrailingZeroes
            + " " + Texts_TreatmentsView.insulinUnit
    }

    private func link(_ symbolName: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbolName)
                .foregroundStyle(ConstantsAppColors.accent)
                .frame(width: 32, height: 32)
                .background(ConstantsAppColors.accent.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
    }

    /// Everything Nightscout passes on about the loop.
    private var detailList: some View {
        let deviceStatus = nightscoutSyncManager.deviceStatus
        return List {
            Section(header: Text("System Status")) {
                // if more than a few seconds difference between the last connection and last loop date, then show the connection separately
                if deviceStatus.lastLoopDate.timeIntervalSince(deviceStatus.createdAt) > 5 {
                    row(title: String(localized: "Last cycle"), data: "\(deviceStatus.createdAt.formatted(date: .omitted, time: .shortened)) (\(deviceStatus.createdAt.daysAndHoursAgo(appendAgo: true)))")
                }
                
                // show the last loop date only if it exists
                if deviceStatus.lastLoopDate != .distantPast {
                    row(title: String(localized: "Last loop"), data: "\(deviceStatus.lastLoopDate.formatted(date: .omitted, time: .shortened)) (\(deviceStatus.lastLoopDate.daysAndHoursAgo(appendAgo: true)))")
                    
                    // if not, show the nil string rather than just hiding the row. This gives context.
                } else {
                    row(title: String(localized: "Last loop"), data: nilString)
                }
                
                // show the active profile if available (AAPS)
                if let activeProfile = deviceStatus.activeProfile {
                    row(title: String(localized: "Active profile"), data: activeProfile)
                }
                
                // show the override enabled if application (Loop)
                if let overrideIsActive = deviceStatus.overrideActive, overrideIsActive, let overrideName = deviceStatus.overrideName {
                    if let overrideMaxValue = deviceStatus.overrideMaxValue, let overrideMinValue = deviceStatus.overrideMinValue {
                        row(title: String(localized: "Override"), data: "\(overrideName) (\(overrideMinValue.mgDlToMmolAndToString(mgDl: isMgDl))-\(overrideMaxValue.mgDlToMmolAndToString(mgDl: isMgDl)))")
                    } else {
                        row(title: String(localized: "Override"), data: "\(overrideName)")
                    }
                }
                
                if let error = deviceStatus.error {
                    HStack(spacing: 8) {
                        Text("Error")
                        Spacer()
                        Text(error)
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            
            Section(header: Text("Uploader")) {
                if let deviceName = deviceStatus.deviceName() {
                    row(title: String(localized: "Device"), data: deviceName)
                }
                
                HStack {
                    Text("Battery")
                    
                    Spacer()
                    
                    // show if the uploader is charging (AAPS)
                    if let uploaderBatteryChargingImage = deviceStatus.uploaderBatteryChargingImage() {
                        uploaderBatteryChargingImage.image
                            .foregroundStyle(uploaderBatteryChargingImage.color)
                            .imageScale(.small)
                    }
                    
                    if let uploaderBatteryImage = deviceStatus.batteryImage(percent: deviceStatus.uploaderBatteryPercent) {
                        uploaderBatteryImage.image
                            .foregroundStyle(uploaderBatteryImage.color)
                    }
                    
                    Text("\(deviceStatus.uploaderBatteryPercent?.description ?? nilString) %")
                        .foregroundColor(.secondary)
                }
            }
            
            Section(header: Text("\(deviceStatus.systemName() ?? "AID") Specific")) {
                row(title: String(localized: "Basal rate"), data: (deviceStatus.rate?.round(toDecimalPlaces: 2).description ?? "-") + " " + Texts_TreatmentsView.basalRateUnit)
                
                row(title: String(localized: "Duration"), data: (deviceStatus.duration?.description ?? "-") + " " + Texts_TreatmentsView.exerciseUnit)
                
                if let bolusVolume = deviceStatus.bolusVolume {
                    row(title: String(localized: "Auto-bolus given"), data: bolusVolume.round(toDecimalPlaces: 2).description + " " + Texts_TreatmentsView.insulinUnit)
                }
                
                row(title: String(localized: "IOB"), data: (deviceStatus.iob?.round(toDecimalPlaces: 2).stringWithoutTrailingZeroes ?? nilString) + " " + Texts_TreatmentsView.insulinUnit)
                
                row(title: String(localized: "COB"), data: (deviceStatus.cob?.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes ?? nilString) + " " + Texts_TreatmentsView.carbsUnit)
                
                if let isf = deviceStatus.isf {
                    row(title: String(localized: "ISF"), data: isf.round(toDecimalPlaces: 0).stringWithoutTrailingZeroes)
                }
                
                if let sensitivityRatio = deviceStatus.sensitivityRatio {
                    row(title: String(localized: "Autosens"), data: sensitivityRatio.round(toDecimalPlaces: 1).description)
                }
                
                if let tdd = deviceStatus.tdd {
                    row(title: String(localized: "TDD"), data: tdd.round(toDecimalPlaces: 1).description + " " + Texts_TreatmentsView.insulinUnit)
                }
                
                if let currentTarget = deviceStatus.currentTarget {
                    row(title: String(localized: "Current target"), data: "\(currentTarget.mgDlToMmolAndToString(mgDl: isMgDl)) \(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)")
                }
                
                if let eventualBG = deviceStatus.eventualBG {
                    row(title: String(localized: "Eventual BG"), data: "\(eventualBG.mgDlToMmolAndToString(mgDl: isMgDl)) \(isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)")
                }
                
                if let insulinReq = deviceStatus.insulinReq {
                    row(title: String(localized: "Required insulin"), data: insulinReq.round(toDecimalPlaces: 2).description + " " + Texts_TreatmentsView.insulinUnit)
                }
            }
            
            Section(header: Text("Pump")) {
                // show the pump type if available
                if let pumpModel = deviceStatus.pumpModel {
                    row(title: String(localized: "Model"), data: "\(deviceStatus.pumpManufacturer ?? "") \(pumpModel)")
                }
                
                if let pumpStatus = deviceStatus.pumpStatus {
                    row(title: String(localized: "Status"), data: pumpStatus.capitalized)
                }
                
                HStack {
                    Text(Texts_HomeView.pumpBattery)
                    
                    Spacer()
                    
                    if let pumpBatteryImage = deviceStatus.batteryImage(percent: deviceStatus.pumpBatteryPercent) {
                        pumpBatteryImage.image
                            .foregroundStyle(pumpBatteryImage.color)
                    }
                    
                    Text("\(deviceStatus.pumpBatteryPercent?.description ?? nilString) %")
                        .foregroundColor(.secondary)
                }
                
                if let pumpReservoir = deviceStatus.pumpReservoir, pumpReservoir == ConstantsNightscout.omniPodReservoirFlagNumber {
                    row(title: Texts_HomeView.pumpReservoir, data: "50+ " + Texts_TreatmentsView.insulinUnit)
                    
                } else {
                    if let pumpReservoir = deviceStatus.pumpReservoir {
                        // show one decimal place if available when less than 10 units
                        row(title: Texts_HomeView.pumpReservoir, data: (pumpReservoir.round(toDecimalPlaces: pumpReservoir < ConstantsHomeView.pumpReservoirUrgent ? 1 : 0).stringWithoutTrailingZeroes) + " " + Texts_TreatmentsView.insulinUnit)
                    } else {
                        row(title: Texts_HomeView.pumpReservoir, data: nilString + " " + Texts_TreatmentsView.insulinUnit)
                    }
                }
                
                if let baseBasalRate = deviceStatus.baseBasalRate {
                    row(title: String(localized: "Scheduled basal rate"), data: baseBasalRate.round(toDecimalPlaces: 1).description + " " + Texts_TreatmentsView.basalRateUnit)
                }
            }
            
            if deviceStatus.reason != nil {
                Section(header: Text("\(deviceStatus.systemName() ?? "AID") response")) {
                    if let reasonValuesArray = deviceStatus.reasonValuesArray() {
                        ForEach(reasonValuesArray, id: \.self) { reasonValue in
                            Text(reasonValue.trimmingCharacters(in: .whitespaces))
                                .foregroundStyle(Color(.colorSecondary))
                        }
                        
                    } else {
                        Text("Nothing enacted or suggested in current Nightscout response at \(deviceStatus.updatedDate.formatted(date: .omitted, time: .shortened))")
                    }
                }
            }
            
            // Diagnostic timestamps
            Section(header: Text("Debug")) {
                row(title: String(localized: "Last Nightscout check"), data: deviceStatus.lastCheckedDate.formatted(date: .omitted, time: .standard))
                row(title: String(localized: "Last device status update"), data: deviceStatus.updatedDate.formatted(date: .omitted, time: .standard))
                row(title: String(localized: "Created at"), data: deviceStatus.createdAt.formatted(date: .omitted, time: .standard))
                row(title: String(localized: "Last loop date"), data: deviceStatus.lastLoopDate.formatted(date: .omitted, time: .standard))
            }
        }
        .navigationTitle(LoopStatusTexts.text("details", "All details"))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The loop's profile: its schedules by the hour.
    private var profileList: some View {
        let profile = nightscoutSyncManager.profile
        return VStack {
            if profile.profileName == nil {
                Text("No Profile Data Available")
                    .foregroundStyle(Color(.systemRed))
                    .padding()
            }
            
            List {
                Section(header: Text("Current Profile Information")) {
                    if let profileName = profile.profileName {
                        row(title: String(localized: "Name"), data: profileName)
                    }
                    
                    row(title: String(localized: "Started"), data: profile.startDate != .distantPast ? "\(profile.startDate.daysAndHoursAgo(appendAgo: true))" : nilString)
                    
                    row(title: String(localized: "Stored by"), data: profile.enteredBy ?? nilString)
                    
                    row(title: String(localized: "Timezone"), data: profile.timezone ?? nilString)
                    
                    if let isMgDl = profile.isMgDl {
                        row(title: String(localized: "Units"), data: isMgDl ? Texts_Common.mgdl : Texts_Common.mmol)
                    }
                    
                    if let dia = profile.dia {
                        row(title: String(localized: "DIA"), data: "\(dia.stringWithoutTrailingZeroes) \(Texts_Common.hours)")
                    } else {
                        row(title: String(localized: "DIA"), data: nilString)
                    }
                }
                
                Section(header: Text("Scheduled Basal Rates")) {
                    if let items = profile.basal {
                        ForEach(items, id: \.self) { item in
                            // conver timeAsSecondsFromMidnight to a real start time to show to the user
                            let fromHour = Date().toMidnight().addingTimeInterval(TimeInterval(item.timeAsSecondsFromMidnight))
                            
                            row(title: fromHour.formatted(date: .omitted, time: .shortened), data: "\(item.value.round(toDecimalPlaces: 2).description) \(Texts_TreatmentsView.basalRateUnit)")
                        }
                    } else {
                        Text("No basal rates in profile")
                    }
                }
                
                Section(header: Text("Scheduled ISF")) {
                    if let items = profile.sensitivity {
                        ForEach(items, id: \.self) { item in
                            // conver timeAsSecondsFromMidnight to a real start time to show to the user
                            let fromHour = Date().toMidnight().addingTimeInterval(TimeInterval(item.timeAsSecondsFromMidnight))
                            
                            row(title: fromHour.formatted(date: .omitted, time: .shortened), data: "\(item.value.stringWithoutTrailingZeroes) U")
                        }
                    } else {
                        Text("No ISF stored in profile")
                    }
                }
                
                Section(header: Text("Scheduled Carb Ratios")) {
                    if let items = profile.carbratio {
                        ForEach(items, id: \.self) { item in
                            // conver timeAsSecondsFromMidnight to a real start time to show to the user
                            let fromHour = Date().toMidnight().addingTimeInterval(TimeInterval(item.timeAsSecondsFromMidnight))
                            
                            row(title: fromHour.formatted(date: .omitted, time: .shortened), data: "\(item.value.round(toDecimalPlaces: 1).description) \(Texts_TreatmentsView.carbsUnit)")
                        }
                    } else {
                        Text("No carb ratios stored in profile")
                    }
                }
            }
        }
        .background(ConstantsAppColors.groupedBackground.ignoresSafeArea())
        .navigationTitle(LoopStatusTexts.text("profile", "Profile"))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - private functions
    
    /// returns a row view so that all rows are the same
    /// - parameters:
    ///   - title: the title text
    ///   - data: the value text
    /// - returns:
    ///   - a view with the formatted row inside it
    private func row(title: String, data: String) -> AnyView {
        // wrap the HStack in an AnyView so that it can be returned back to the caller
        let rowView = AnyView(HStack {
            Text(title)
                .foregroundStyle(ConstantsAppColors.rowTitleText)
            Spacer()
            Text(data)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
        })
        
        return rowView
    }
}

/// Texts of the loop screen.
enum LoopStatusTexts {
    static func text(_ key: String, _ english: String) -> String {
        NSLocalizedString("loopStatus." + key, tableName: "HomeView", bundle: .main, value: english, comment: "")
    }
}

struct AIDStatusView_Previews: PreviewProvider {
    static var previews: some View {
        AIDStatusView()
    }
}
