//
//  RootHomeToolbarView.swift
//  xdrip
//
//  Created by Paul Plant on 22/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

/// Home toolbar with commands supplied by the tab and application coordinator.
struct RootHomeToolbarView: View {
    let state: RootHomeState
    let actions: RootHomeActions
    let beginOriginalGlucosePeek: () -> Void
    let endOriginalGlucosePeek: () -> Void

    private enum Layout {
        static let buttonSize: CGFloat = 38
        static let iconSize: CGFloat = 23
        static let horizontalPadding: CGFloat = 8
        static let verticalPadding: CGFloat = 3
    }

    @State private var originalGlucosePeekIsActive = false
    @State private var shouldIgnoreNextPostProcessingTap = false

    var body: some View {
        HStack(spacing: 0) {
            toolbarButton(systemImage: state.controls.snoozeSystemImage, label: Texts_HomeView.snoozeButton, action: actions.showSnooze)
                .contextMenu {
                    ForEach(Array(SensorHealthTestKind.allCases.enumerated()), id: \.offset) { _, testKind in
                        Button(testKind.testMenuTitle) {
                            actions.queueSensorHealthTest(testKind)
                        }
                    }
                }
            toolbarButton(systemImage: "drop", label: "BgReadings", action: actions.showBgReadings)
            sensorToolbarButton()
            postProcessingToolbarButton()
            toolbarButton(systemImage: "slider.horizontal.3", label: Texts_HomeView.showHideItemsTitle, action: actions.showHideItems)
            screenLockToolbarButton()
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, Layout.verticalPadding)
        .frame(maxWidth: .infinity)
    }

    private func sensorToolbarButton() -> some View {
        let isEnabled = state.controls.sensorButtonEnabled

        return Image(systemName: "sensor.tag.radiowaves.forward")
            .font(.system(size: Layout.iconSize, weight: .regular))
            .frame(width: Layout.buttonSize, height: Layout.buttonSize)
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        guard isEnabled else { return }

                        switch result {
                        case .first:
                            actions.toolbarLongPressActivated()
                            actions.showCalibration()
                        case .second:
                            actions.showSensorManagement()
                        }
                    }
            )
            .foregroundStyle(ConstantsAppColors.toolbarIcon)
            .frame(maxWidth: .infinity)
            .opacity(isEnabled ? 1 : 0.35)
            .allowsHitTesting(isEnabled)
            .accessibilityElement()
            .accessibilityLabel(Texts_HomeView.sensor)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                actions.showSensorManagement()
            }
            .accessibilityAction(named: Text(Texts_HomeView.calibrationButton)) {
                actions.showCalibration()
            }
    }

    private func postProcessingToolbarButton() -> some View {
        Image(systemName: state.controls.postProcessingSystemImage)
            .font(.system(size: Layout.iconSize, weight: .regular))
            .frame(width: Layout.buttonSize, height: Layout.buttonSize)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !shouldIgnoreNextPostProcessingTap else {
                    shouldIgnoreNextPostProcessingTap = false
                    return
                }

                actions.showBgAdjustments()
            }
            .simultaneousGesture(originalGlucosePeekGesture())
            .foregroundStyle(ConstantsAppColors.toolbarIcon)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Texts_HomeView.postProcessingTitle)
    }

    private func originalGlucosePeekGesture() -> some Gesture {
        LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, _) = value else { return }
                guard state.controls.postProcessingEnabled, !originalGlucosePeekIsActive else { return }

                originalGlucosePeekIsActive = true
                shouldIgnoreNextPostProcessingTap = true
                actions.toolbarLongPressActivated()
                beginOriginalGlucosePeek()
            }
            .onEnded { _ in
                guard originalGlucosePeekIsActive else { return }

                originalGlucosePeekIsActive = false
                endOriginalGlucosePeek()

                // Do not let release of a completed peek also open the adjustments screen. Clear the
                // guard shortly afterwards if no tap event consumed it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    shouldIgnoreNextPostProcessingTap = false
                }
            }
    }

    /// A tap toggles the full Clock Mode layout. A long press enables the existing silent
    /// keep-awake lock without also firing the tap action when the gesture completes.
    private func screenLockToolbarButton() -> some View {
        Image(systemName: state.isScreenLocked ? "lock.fill" : "lock")
            .font(.system(size: Layout.iconSize, weight: .regular))
            .frame(width: Layout.buttonSize, height: Layout.buttonSize)
            .contentShape(Rectangle())
            .gesture(
                LongPressGesture(minimumDuration: 0.5)
                    .exclusively(before: TapGesture())
                    .onEnded { result in
                        switch result {
                        case .first:
                            actions.keepScreenAwake()
                        case .second:
                            actions.toggleScreenLock()
                        }
                    }
            )
            .foregroundStyle(
                state.isScreenLocked && !state.usesScreenLockNightLayout
                    ? ConstantsAppColors.toolbarLockedIcon
                    : ConstantsAppColors.toolbarIcon
            )
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(state.isScreenLocked ? Texts_HomeView.unlockButton : Texts_HomeView.lockButton)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                actions.toggleScreenLock()
            }
    }

    private func toolbarButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: Layout.iconSize, weight: .regular))
                .frame(width: Layout.buttonSize, height: Layout.buttonSize)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ConstantsAppColors.toolbarIcon)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
    }
}

// MARK: - Phone header

/// The last treatment typed in the app, for the menu of Home's plus button. It offers the type only.
struct RootHomeLastEntry: Equatable {
    let type: TreatmentType
    /// "last entry: 4.5 U, 19:12".
    let detail: String

    /// How far back the last entry is looked for.
    static let lookBack: TimeInterval = 30 * 24 * 60 * 60

    /// The newest entry that the entry panel could have made. Pump, loop and Nightscout entries do not count.
    @MainActor static func latest(coreDataManager: CoreDataManager, now: Date = Date()) -> RootHomeLastEntry? {
        TreatmentEntryAccessor(coreDataManager: coreDataManager)
            .getLatestTreatments(limit: 100, howOld: lookBack)
            .first { entry in
                !entry.treatmentdeleted && entry.date <= now
                    && (entry.enteredBy == nil || entry.enteredBy == ConstantsHomeView.applicationName)
                    && TreatmentEditorViewModel.supportedTreatmentTypes.contains(entry.treatmentType)
            }
            .map { entry in
                let snapshot = TreatmentSnapshot(treatmentEntry: entry)
                let amount = [snapshot.valueText, snapshot.unitText].compactMap { $0 }.joined(separator: " ")
                let time = SnoozeViewModel.timeText(entry.date, now: now)
                return RootHomeLastEntry(type: entry.treatmentType,
                                         detail: entry.treatmentType == .Note || amount.isEmpty ? time : String(format: Texts_TreatmentsView.entryLastFormat, amount, time))
            }
    }
}

/// The phone's header: the sensor and alarm pills, the date and quick log buttons, and a menu with the actions that
/// were toolbar icons. The night layouts and the iPad keep `RootHomeToolbarView`.
struct RootHomePhoneHeaderView: View {
    let state: RootHomeState
    let actions: RootHomeActions
    /// nil hides the button.
    let goToDate: (() -> Void)?
    let addTreatment: (() -> Void)?
    /// Opens the entry panel with a type chosen from the button's menu.
    var addTreatmentOfType: (TreatmentType) -> Void = { _ in }
    /// The last entry made in the app, first in that menu.
    var lastEntry: RootHomeLastEntry?
    /// The entry panel is open: its button stands out.
    var isAddingTreatment = false
    let peekAtOriginalGlucose: () -> Void

    private enum Layout {
        static let height: CGFloat = 36
        static let spacing: CGFloat = 6
        static let titleSize: CGFloat = 12
        static let detailSize: CGFloat = 10.5
        static let snoozedOpacity: Double = 0.18
    }

    var body: some View {
        HStack(spacing: Layout.spacing) {
            sensorPill
            alarmPill
            Spacer(minLength: 0)
            if let goToDate {
                circleButton("calendar", label: ExperimentalTexts.text("chartDateJump.title", "Go to date"), action: goToDate)
            }
            if let addTreatment {
                addButton(addTreatment)
            }
            moreMenu
        }
        .frame(height: Layout.height)
    }

    /// A tap opens the entry panel. A long press offers the type of the last entry and all the others; no amount is
    /// filled in.
    private func addButton(_ addTreatment: @escaping () -> Void) -> some View {
        Menu {
            if let lastEntry {
                Button {
                    addTreatmentOfType(lastEntry.type)
                } label: {
                    Text(lastEntry.type.asString())
                    Text(lastEntry.detail)
                    Image(systemName: lastEntry.type.iconSystemName)
                }
            }
            Menu {
                ForEach(TreatmentEditorViewModel.supportedTreatmentTypes, id: \.rawValue) { type in
                    menuButton(type.asString(), type.iconSystemName) { addTreatmentOfType(type) }
                }
            } label: {
                Label(Texts_TreatmentsView.entryAllTypes, systemImage: "ellipsis")
            }
        } label: {
            circleLabel("plus", color: isAddingTreatment ? .white : ConstantsAppColors.primaryText,
                        background: isAddingTreatment ? ConstantsAppColors.accent : ConstantsAppColors.card)
        } primaryAction: {
            addTreatment()
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel(Texts_TreatmentsView.addTreatmentTitle)
    }

    // MARK: Pills

    /// A tap opens the sensor screen and a long press the calibration, as the sensor icon did.
    private var sensorPill: some View {
        let pill = state.sensorPill
        let isEnabled = state.controls.sensorButtonEnabled

        return pillLabel(title: pill.title, detail: pill.detail, titleColor: ConstantsAppColors.primaryText,
                         detailColor: pill.detailColor,
                         background: pill.isHighlighted ? ConstantsAppColors.caution.opacity(Layout.snoozedOpacity) : ConstantsAppColors.card) {
            ZStack {
                Circle().fill(pill.dotColor.opacity(0.27)).frame(width: 16, height: 16)
                Circle().fill(pill.dotColor).frame(width: 9, height: 9)
            }
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.35)
                .exclusively(before: TapGesture())
                .onEnded { result in
                    guard isEnabled else { return }

                    switch result {
                    case .first:
                        actions.toolbarLongPressActivated()
                        actions.showCalibration()
                    case .second:
                        actions.showSensorManagement()
                    }
                }
        )
        .allowsHitTesting(isEnabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pill.title)
        .accessibilityValue(sensorAccessibilityValue(pill))
        .accessibilityAddTraits(isEnabled ? .isButton : [])
        .accessibilityAction {
            if isEnabled { actions.showSensorManagement() }
        }
        .accessibilityAction(named: Text(Texts_HomeView.calibrationButton)) {
            if isEnabled { actions.showCalibration() }
        }
    }

    private func sensorAccessibilityValue(_ pill: RootHomeSensorPill) -> String {
        let noise = state.sensorNoise.showsIndicator ? state.sensorNoise.indicatorAccessibilityLabel : ""
        return [pill.detail, noise].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var alarmPill: some View {
        let isSnoozed = state.controls.snoozeStatus != .inactive
        let color = isSnoozed ? ConstantsAppColors.caution : ConstantsAppColors.primaryText
        let detailColor = isSnoozed ? ConstantsAppColors.caution : ConstantsAppColors.secondaryText
        let background = isSnoozed ? ConstantsAppColors.caution.opacity(Layout.snoozedOpacity) : ConstantsAppColors.card

        let pill = RootHomeAlarmPill(status: state.controls.snoozeStatus, snoozed: state.controls.snoozedAlarms,
                                     allUntil: state.controls.allAlarmsSnoozedUntil, time: { SnoozeViewModel.timeText($0) })

        return Button(action: actions.showSnooze) {
            pillLabel(title: pill.title, detail: pill.detail, titleColor: color,
                      detailColor: detailColor, background: background) {
                Image(systemName: isSnoozed ? "bell.slash" : "bell")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 16)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(Array(SensorHealthTestKind.allCases.enumerated()), id: \.offset) { _, testKind in
                Button(testKind.testMenuTitle) {
                    actions.queueSensorHealthTest(testKind)
                }
            }
        }
        .accessibilityLabel(Texts_HomeView.alarms)
        .accessibilityValue(pill.spokenDetail)
    }

    private func pillLabel<Icon: View>(title: String, detail: String, titleColor: Color, detailColor: Color,
                                       background: Color, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 6) {
            icon()
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: Layout.titleSize, weight: .semibold))
                    .foregroundStyle(titleColor)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: Layout.detailSize))
                        .foregroundStyle(detailColor)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .padding(.leading, 9)
        .padding(.trailing, 13)
        .frame(height: Layout.height)
        .background(background, in: Capsule())
        .contentShape(Capsule())
    }

    // MARK: Buttons

    private func circleButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            circleLabel(systemImage, color: ConstantsAppColors.primaryText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func circleLabel(_ systemImage: String, color: Color, background: Color = ConstantsAppColors.card) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(color)
            .frame(width: Layout.height, height: Layout.height)
            .background(background, in: Circle())
            .contentShape(Circle())
    }

    /// The screen is kept on without the night layout: the menu's own icon says so, as the red lock did.
    private var isKeptAwake: Bool {
        state.isScreenLocked && !state.usesScreenLockNightLayout
    }

    private var moreMenu: some View {
        Menu {
            menuActions
        } label: {
            circleLabel(isKeptAwake ? "lock.fill" : "ellipsis",
                        color: isKeptAwake ? ConstantsAppColors.toolbarLockedIcon : ConstantsAppColors.primaryText)
        }
        .accessibilityLabel(Texts_HomeView.moreMenu)
    }

    @ViewBuilder private var menuActions: some View {
        Section {
            menuButton(Texts_BgReadings.glucoseReadingsTitle, "drop", action: actions.showBgReadings)
            if state.controls.sensorButtonEnabled {
                menuButton(Texts_HomeView.sensor, "sensor.tag.radiowaves.forward", action: actions.showSensorManagement)
                menuButton(Texts_HomeView.calibrationButton, "scope", action: actions.showCalibration)
            }
        }
        Section {
            menuButton(Texts_HomeView.postProcessingTitle, state.controls.postProcessingSystemImage, action: actions.showBgAdjustments)
            if state.controls.postProcessingEnabled {
                menuButton(Texts_HomeView.showOriginalGlucose, "eye", action: peekAtOriginalGlucose)
            }
        }
        Section {
            menuButton(Texts_HomeView.showHideItemsTitle, "slider.horizontal.3", action: actions.showHideItems)
            if state.isScreenLocked {
                menuButton(Texts_HomeView.unlockButton, "lock.open", action: actions.toggleScreenLock)
            } else {
                menuButton(Texts_HomeView.nightScreen, "moon", action: actions.toggleScreenLock)
                menuButton(Texts_HomeView.keepScreenOn, "lock", action: actions.keepScreenAwake)
            }
        }
    }

    private func menuButton(_ title: String, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
    }
}
