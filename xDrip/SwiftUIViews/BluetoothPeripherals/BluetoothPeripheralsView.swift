//
//  BluetoothPeripheralsView.swift
//  xdrip
//
//  Created by Paul Plant on 19/6/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

// MARK: - Navigation

/// Native SwiftUI navigation owner for the Bluetooth tab.
struct BluetoothPeripheralsNavigationView: View {
    @StateObject private var router: BluetoothPeripheralsRouter
    @StateObject private var viewModel: BluetoothPeripheralsViewModel
    @ObservedObject private var novoPenDevices: NovoPenDevicesModel
    @ObservedObject private var careSens: CareSensDual
    @State private var lastSensorHealthDetailRequest = 0

    private let coreDataManager: CoreDataManager
    private let bluetoothPeripheralManager: BluetoothPeripheralManaging
    private let watchManager: WatchManager?
    private let sensorProvider: ActiveSensorProviding?
    private let sensorHealthDetailRequest: Int
    /// The Sensor screen, opened on its calibration when asked with true.
    private let sensorManagement: ((Bool, @escaping () -> Void) -> SensorManagementView)?

    init(
        coreDataManager: CoreDataManager,
        bluetoothPeripheralManager: BluetoothPeripheralManaging,
        watchManager: WatchManager?,
        sensorProvider: ActiveSensorProviding?,
        novoPenDevices: NovoPenDevicesModel,
        careSens: CareSensDual,
        sensorHealthDetailRequest: Int = 0,
        sensorManagement: ((Bool, @escaping () -> Void) -> SensorManagementView)? = nil
    ) {
        self.sensorManagement = sensorManagement
        self.coreDataManager = coreDataManager
        self.bluetoothPeripheralManager = bluetoothPeripheralManager
        self.watchManager = watchManager
        self.sensorProvider = sensorProvider
        self.sensorHealthDetailRequest = sensorHealthDetailRequest
        self.novoPenDevices = novoPenDevices
        self.careSens = careSens
        _router = StateObject(wrappedValue: BluetoothPeripheralsRouter())
        _viewModel = StateObject(wrappedValue: BluetoothPeripheralsViewModel(
            bluetoothPeripheralManager: bluetoothPeripheralManager, watchManager: watchManager,
            sensorProvider: sensorProvider, coreDataManager: coreDataManager
        ))
    }

    var body: some View {
        navigationContent
        .tint(ConstantsAppColors.navigationTint)
        .onAppear(perform: handleSensorHealthDetailRequest)
        .onChange(of: sensorHealthDetailRequest) { _ in handleSensorHealthDetailRequest() }
    }

    @ViewBuilder private var navigationContent: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            NavigationSplitView {
                BluetoothPeripheralsView(viewModel: viewModel, router: router, novoPenDevices: novoPenDevices, careSens: careSens,
                                         sensorManagement: sensorManagement)
                    .navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 430)
            } detail: {
                NavigationStack(path: $router.path) {
                    BluetoothIPadPlaceholderView()
                        .navigationDestination(for: BluetoothPeripheralsRoute.self, destination: destination)
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $router.path) {
                BluetoothPeripheralsView(viewModel: viewModel, router: router, novoPenDevices: novoPenDevices, careSens: careSens,
                                         sensorManagement: sensorManagement)
                    .navigationDestination(for: BluetoothPeripheralsRoute.self, destination: destination)
            }
        }
    }

    @ViewBuilder private func destination(for route: BluetoothPeripheralsRoute) -> some View {
        switch route.destination {
        case .categories:
            AddDeviceView(viewModel: viewModel, router: router, coreDataManager: coreDataManager)

        case .addCareSens:
            CareSensAddView(meter: careSens) {
                router.path = [BluetoothPeripheralsRoute(.careSens)]
            }

        case .pensAndMeters:
            PensAndMetersView(router: router, devices: novoPenDevices, careSens: careSens, coreDataManager: coreDataManager)

        case .careSens:
            CareSensDetailView(meter: careSens, onRemove: router.closeCurrentView)

        case .novoPenTypes:
            NovoPenTypeSelectionView(router: router)

        case let .addNovoPen(model):
            NovoPenAddView(model: model, devices: novoPenDevices) { serial in
                router.path = [BluetoothPeripheralsRoute(.novoPen(serial))]
            }

        case let .novoPen(serial):
            if let pen = novoPenDevices.pens[serial] {
                NovoPenDetailView(
                    serial: serial,
                    pen: pen,
                    devices: novoPenDevices,
                    coreDataManager: coreDataManager,
                    close: router.closeCurrentView
                )
            }

        case .types(.CGM):
            AddDeviceView(viewModel: viewModel, router: router, coreDataManager: coreDataManager, onlySensors: true)

        case let .types(category):
            BluetoothPeripheralTypeSelectionView(category: category, viewModel: viewModel, router: router)

        case let .sensorBrand(brand):
            SensorBrandView(brand: brand, viewModel: viewModel, router: router)

        case .addSibionicsGs3:
            BluetoothPeripheralDetailContainerView(
                bluetoothPeripheral: nil,
                bluetoothPeripheralType: .Sibionics1Type,
                dexcomConfiguration: nil,
                librePairing: nil,
                coreDataManager: coreDataManager,
                bluetoothPeripheralManager: bluetoothPeripheralManager,
                watchManager: watchManager,
                sensorProvider: sensorProvider,
                router: router,
                viewModel: viewModel,
                sensorManagement: sensorManagement,
                addsSibionicsGs3: true
            )

        case let .dexcomConnectionMode(type):
            DexcomConnectionModeSelectionView(type: type, router: router)

        case let .sensorCodeCapture(capture):
            SensorStartCodeView(
                configuration: capture.configuration,
                initialCode: capture.initialCode,
                initialLabel: capture.initialLabel,
                mode: capture.mode,
                onChangeMode: router.closeCurrentView,
                onCancel: router.closeCurrentView,
                onManualEntry: { selectCode in
                    router.showManualSensorCodeEntry(DexcomManualSensorCodeEntry(
                        title: capture.configuration.title,
                        message: capture.configuration.manualEntryMessage,
                        placeholder: capture.configuration.placeholder,
                        onSelect: { code in
                            selectCode(code)
                            router.closeCurrentView()
                        }
                    ))
                },
                onSubmit: { code, label in
                    capture.onSubmit(code, label)
                    if capture.dismissAfterSubmit {
                        router.closeCurrentView()
                    }
                }
            )

        case let .manualSensorCodeEntry(entry):
            SensorManualCodeEntryView(
                title: entry.title,
                message: entry.message,
                placeholder: entry.placeholder,
                onSelect: entry.onSelect
            )

        case let .libreSetup(type, serial):
            LibreSetupView(router: router, type: type, recoverySerial: serial, peripheralManager: bluetoothPeripheralManager)

        case let .peripheral(bluetoothPeripheral, bluetoothPeripheralType, dexcomConfiguration, librePairing):
            BluetoothPeripheralDetailContainerView(
                bluetoothPeripheral: bluetoothPeripheral,
                bluetoothPeripheralType: bluetoothPeripheralType,
                dexcomConfiguration: dexcomConfiguration,
                librePairing: librePairing,
                coreDataManager: coreDataManager,
                bluetoothPeripheralManager: bluetoothPeripheralManager,
                watchManager: watchManager,
                sensorProvider: sensorProvider,
                router: router,
                viewModel: viewModel,
                sensorManagement: sensorManagement
            )

        case let .textEntry(textEntry):
            BluetoothPeripheralTextEntryView(textEntry: textEntry, close: router.closeCurrentView)

        case let .selectionList(selectionList):
            BluetoothPeripheralSelectionListView(selectionList: selectionList, close: router.closeCurrentView)

        case let .readSuccess(display, transmitterTitle):
            TransmitterReadSuccessView(display: display, transmitterTitle: transmitterTitle)

        case let .signalStrength(peripheral):
            BluetoothSignalStrengthView(
                peripheral: peripheral,
                manager: bluetoothPeripheralManager,
                sources: BluetoothConnectionSources(
                    bgReadingsAccessor: BgReadingsAccessor(coreDataManager: coreDataManager),
                    sensorProvider: sensorProvider,
                    batteryHistory: BatteryHistoryManager(coreDataManager: coreDataManager),
                    openReadSuccess: {
                        router.showReadSuccess($0, transmitterTitle: BluetoothPeripheralDetailState.transmitterTitle(of: peripheral))
                    },
                    openBattery: { router.showBatteryHistory(peripheralObjectID: peripheral.blePeripheral.objectID) }
                )
            )

        case let .detailGroup(state, kind):
            BluetoothPeripheralDetailGroupView(state: state, kind: kind)

        case let .batteryHistory(peripheralObjectID):
            BatteryHistoryView(
                peripheralObjectID: peripheralObjectID,
                manager: BatteryHistoryManager(coreDataManager: coreDataManager)
            )
        }
    }

    /// Opens the current transmitter detail only after the user taps its in-app banner.
    private func handleSensorHealthDetailRequest() {
        guard sensorHealthDetailRequest > 0,
              sensorHealthDetailRequest != lastSensorHealthDetailRequest,
              let transmitter = bluetoothPeripheralManager.getCGMTransmitter() as? BluetoothTransmitter,
              let peripheral = bluetoothPeripheralManager.getBluetoothPeripheral(for: transmitter) else { return }

        lastSensorHealthDetailRequest = sensorHealthDetailRequest
        router.path.removeAll()
        router.openPeripheral(peripheral, type: peripheral.bluetoothPeripheralType())
    }
}

private struct BluetoothIPadPlaceholderView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(Color(.colorTertiary))

            Text(Texts_BluetoothPeripheralsView.screenTitle)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Color(.colorPrimary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
        .accessibilityElement(children: .combine)
    }
}

/// Owns one peripheral detail state for as long as its NavigationStack destination is visible.
private struct BluetoothPeripheralDetailContainerView: View {
    @StateObject private var state: BluetoothPeripheralDetailState
    private let watchManager: WatchManager?
    private let isOnboarding: Bool
    private let closeOnboarding: () -> Void
    private let sensorManagement: ((Bool, @escaping () -> Void) -> SensorManagementView)?
    private let showGroup: (BluetoothPeripheralDetailState, BluetoothPeripheralDetailGroup.Kind) -> Void
    private let addNextSensor: () -> Void
    @State private var showsSensor = false

    init(
        bluetoothPeripheral: BluetoothPeripheral?,
        bluetoothPeripheralType: BluetoothPeripheralType,
        dexcomConfiguration: DexcomAddConfiguration?,
        librePairing: LibreSetupPairing?,
        coreDataManager: CoreDataManager,
        bluetoothPeripheralManager: BluetoothPeripheralManaging,
        watchManager: WatchManager?,
        sensorProvider: ActiveSensorProviding?,
        router: BluetoothPeripheralsRouter,
        viewModel: BluetoothPeripheralsViewModel,
        sensorManagement: ((Bool, @escaping () -> Void) -> SensorManagementView)?,
        addsSibionicsGs3: Bool = false
    ) {
        self.sensorManagement = sensorManagement
        showGroup = { state, kind in router.path.append(BluetoothPeripheralsRoute(.detailGroup(state, kind))) }
        addNextSensor = {
            guard viewModel.validateCanAdd(category: .CGM) else { return }
            router.showPeripheralTypes(category: .CGM)
        }
        self.watchManager = watchManager
        isOnboarding = dexcomConfiguration != nil
        closeOnboarding = {
            router.path.removeAll()
            viewModel.reload()
        }
        _state = StateObject(wrappedValue: BluetoothPeripheralDetailState(
            bluetoothPeripheral: bluetoothPeripheral,
            expectedBluetoothPeripheralType: bluetoothPeripheralType,
            dexcomConfiguration: dexcomConfiguration,
            librePairing: librePairing,
            coreDataManager: coreDataManager,
            bluetoothPeripheralManager: bluetoothPeripheralManager,
            sensorProvider: sensorProvider,
            closeDetailView: {
                if dexcomConfiguration != nil {
                    router.path.removeAll()
                } else {
                    router.closeCurrentView()
                }
                viewModel.reload()
            },
            presentTextEntryView: router.showTextEntry,
            presentSelectionListView: router.showSelectionList,
            presentReadSuccessView: router.showReadSuccess,
            presentBatteryHistoryView: router.showBatteryHistory,
            presentSignalStrengthView: router.showSignalStrength,
            presentLibre3Setup: {
                if let bluetoothPeripheral {
                    bluetoothPeripheralManager.setConnectionEnabled(false, for: bluetoothPeripheral)
                    bluetoothPeripheralManager.setBluetoothTransmitterToNil(forBluetoothPeripheral: bluetoothPeripheral)
                }
                router.path.append(BluetoothPeripheralsRoute(.libreSetup(.Libre3Type, bluetoothPeripheral?.blePeripheral.sensorSerialNumber)))
            },
            addsSibionicsGs3: addsSibionicsGs3
        ))
    }

    var body: some View {
        BluetoothPeripheralDetailView(state: state, watchManager: watchManager, showGroup: { showGroup(state, $0) },
                                      showSensor: sensorManagement == nil ? nil : { showsSensor = true })
            .navigationBarBackButtonHidden(isOnboarding)
            .toolbar {
                if isOnboarding {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: closeOnboarding) {
                            Image(systemName: "chevron.left")
                        }
                        .foregroundStyle(ConstantsAppColors.toolbarNeutralAction)
                    }
                }
            }
            .sheet(isPresented: $showsSensor) {
                sensorManagement?(false) {
                    showsSensor = false
                    addNextSensor()
                }
                .ipadSheetMinimumSize(width: 680, height: 720)
            }
    }
}

// MARK: - Peripheral List

/// The sensor in use as a card, the other devices under it, and the ones out of use folded away.
struct BluetoothPeripheralsView: View {
    private enum SensorSheet: String, Identifiable {
        case calibration, sensor
        var id: Self { self }
    }

    @ObservedObject var viewModel: BluetoothPeripheralsViewModel
    @ObservedObject var router: BluetoothPeripheralsRouter
    @ObservedObject var novoPenDevices: NovoPenDevicesModel
    @ObservedObject var careSens: CareSensDual
    let sensorManagement: ((Bool, @escaping () -> Void) -> SensorManagementView)?
    @AppStorage(UserDefaults.Key.hideInactiveBluetoothDevices.rawValue) private var hideInactiveDevices = true
    @State private var sensorSheet: SensorSheet?

    private var showsPensAndMeters: Bool {
        PensAndMetersView.hasDevices(pens: novoPenDevices.pens, careSensIsRegistered: careSens.isRegistered)
    }

    /// The next sensor, and a current one while it has no card of its own.
    private var otherSensorRows: [BluetoothPeripheralListRow] {
        let cardID = viewModel.sensorCard?.row.id
        return viewModel.sections.filter { $0.category == .CGM }.flatMap(\.activeRows).filter { $0.id != cardID }
    }

    private var otherDeviceRows: [BluetoothPeripheralListRow] {
        viewModel.sections.filter { $0.category != .CGM }.flatMap(\.activeRows)
    }

    var body: some View {
        let inactiveRows = viewModel.sections.flatMap(\.inactiveRows)
        let hasOtherDevices = !otherDeviceRows.isEmpty || showsPensAndMeters
            || viewModel.sensorCard?.facts.supportsWatch == true

        List {
            if let card = viewModel.sensorCard {
                Section {
                    TimelineView(.periodic(from: .now, by: 20)) { context in
                        BluetoothSensorCardView(
                            card: card,
                            now: context.date,
                            open: { open(row: card.row) },
                            calibrate: sensorManagement == nil ? nil : { sensorSheet = .calibration },
                            showSensor: sensorManagement == nil ? nil : { sensorSheet = .sensor }
                        )
                    }
                    .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))
                    .listRowBackground(sensorCardBackground(card))
                }
            } else if otherSensorRows.isEmpty && !hasOtherDevices {
                Text(inactiveRows.isEmpty ? Texts_BluetoothPeripheralsView.noBluetoothPeripheralsConfigured : Texts_CareSens.noActiveDevices)
                    .foregroundStyle(Color(.colorSecondary))
            }

            if !otherSensorRows.isEmpty {
                Section { deviceRows(otherSensorRows) }
            } else if viewModel.sensorCard != nil && viewModel.offersNextSensor {
                Section {
                    nextSensorRow
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if hasOtherDevices {
                Section {
                    if let card = viewModel.sensorCard, card.facts.supportsWatch {
                        rowButton { open(row: card.row) } label: {
                            WatchDeviceListRow(status: card.row.directWatchStatus)
                        }
                    }
                    deviceRows(otherDeviceRows)
                    if showsPensAndMeters {
                        rowButton { router.path.append(BluetoothPeripheralsRoute(.pensAndMeters)) } label: {
                            PensAndMetersListRow(pens: NovoPenDevicesModel.canScan ? novoPenDevices.pens : [:], careSens: careSens)
                        }
                    }
                } header: {
                    Text(Texts_BluetoothPeripheralsView.otherDevices)
                        .textCase(nil)
                }
            }

            if !inactiveRows.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: Binding(get: { !hideInactiveDevices }, set: { hideInactiveDevices = !$0 })) {
                        deviceRows(inactiveRows)
                    } label: {
                        HStack(spacing: DeviceListRowLayout.spacing) {
                            DeviceListRowSymbol(image: Image(systemName: BluetoothPeripheralDisplayStatus.notScanning.antennaSystemImage),
                                                color: Color(.colorSecondary))
                            Text(Texts_BluetoothPeripheralsView.inactiveDevices)
                                .foregroundStyle(ConstantsAppColors.rowTitleText)
                            Spacer()
                            Text(verbatim: "\(inactiveRows.count)")
                                .foregroundStyle(ConstantsAppColors.rowDetailText)
                        }
                    }
                    .tint(Color(.colorTertiary))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(Texts_BluetoothPeripheralsView.screenTitle)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                OnlineHelpButton(topic: .devices)

                Button(action: showAddFlow) {
                    Image(systemName: "plus")
                }
                .tint(ConstantsAppColors.toolbarAction)
                .accessibilityLabel(Texts_BluetoothPeripheralsView.selectCategory)
            }
        }
        .alert(item: $viewModel.pendingAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
        .sheet(item: $sensorSheet, onDismiss: viewModel.refreshSensorFacts) { sheet in
            sensorManagement?(sheet == .calibration) {
                sensorSheet = nil
                addNextSensor()
            }
                .ipadSheetMinimumSize(width: 680, height: 720)
        }
        .onAppear(perform: startStatusUpdates)
        .onDisappear(perform: stopStatusUpdates)
    }

    /// Red while the sensor is silent, so the card cannot be taken for a working one.
    private func sensorCardBackground(_ card: BluetoothSensorCard) -> some View {
        Color(.secondarySystemGroupedBackground)
            .overlay(ThemeColor.urgent.opacity(card.facts.status.isSilent(at: Date()) ? 0.14 : 0))
    }

    private func addNextSensor() {
        guard viewModel.validateCanAdd(category: .CGM) else { return }
        router.showPeripheralTypes(category: .CGM)
    }

    /// The place of the sensor that will take over, where the current one allows it.
    private var nextSensorRow: some View {
        Button(action: addNextSensor) {
            HStack(spacing: DeviceListRowLayout.spacing) {
                Image(systemName: "plus")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Color(.systemBlue))
                    .frame(width: DeviceListRowLayout.symbolColumnWidth)
                DeviceListRowText(title: Texts_BluetoothPeripheralsView.nextSensorTitle) {
                    Text(Texts_BluetoothPeripheralsView.nextSensorHint)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color(.colorTertiary), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rowButton<Label: View>(_ action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action, label: label)
            .buttonStyle(.plain)
            .contentShape(Rectangle())
    }

    private func deviceRows(_ rows: [BluetoothPeripheralListRow]) -> some View {
        ForEach(rows) { row in
            rowButton { open(row: row) } label: {
                BluetoothPeripheralListRowView(row: row)
            }
            .listRowBackground(row.connectionStatus.rowBackgroundColor)
        }
    }

    private func showAddFlow() {
        router.showAddPeripheralCategories()
    }

    private func open(row: BluetoothPeripheralListRow) {
        router.openPeripheral(row.bluetoothPeripheral, type: row.bluetoothPeripheral.bluetoothPeripheralType())
    }

    private func startStatusUpdates() {
        viewModel.startStatusUpdates()
    }

    private func stopStatusUpdates() {
        viewModel.stopStatusUpdates()
    }
}

// MARK: - Add Peripheral

/// Everything that can be added, in one list with a search: the sensors worn before, the other sensors by the brand on the box
/// and, unless only a sensor is wanted, what is not a sensor.
struct AddDeviceView: View {
    @ObservedObject var viewModel: BluetoothPeripheralsViewModel
    @ObservedObject var router: BluetoothPeripheralsRouter
    let coreDataManager: CoreDataManager
    var onlySensors = false

    @State private var search = ""
    @State private var usedTypes = [UsedSensorType]()

    /// The names on the boxes of the meters, for the search.
    static let meterNames = CareSensDual.name + " Contour Next One OneTouch One Touch Verio Accu-Chek Guide Instant Satellite GlucoMen"

    private struct OtherDevice: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: Image
        let tint: Color
        let open: () -> Void

        func matches(_ search: String) -> Bool { SensorChoice.matches(search, in: id + " " + title + " " + subtitle) }
    }

    var body: some View {
        // While another sensor works only the sensors that can wait next to it are offered.
        let types = viewModel.bluetoothPeripheralTypes(for: .CGM)
        let used = usedTypes.filter { types.contains($0.choice.type) }
        List {
            if searchText.isEmpty {
                if !used.isEmpty {
                    Section {
                        ForEach(used) { sensor in
                            row(title: sensor.choice.title, subtitle: usedText(sensor), icon: sensorIcon, tint: ThemeColor.normal) {
                                addSensor(sensor.choice)
                            }
                        }
                    } header: {
                        header(Texts_BluetoothPeripheralsView.addDeviceUsed)
                    }
                }

                Section {
                    ForEach(SensorBrand.allCases) { brand in
                        let choices = SensorChoice.choices(for: types.filter { SensorBrand($0) == brand })
                        if choices.count == 1, let choice = choices.first {
                            row(title: choice.title, subtitle: choice.subtitle) { addSensor(choice) }
                        } else if !choices.isEmpty {
                            row(title: brandTitle(brand, count: choices.count), subtitle: brandText(brand, choices)) {
                                guard viewModel.validateCanAdd(category: .CGM) else { return }
                                router.path.append(BluetoothPeripheralsRoute(.sensorBrand(brand)))
                            }
                        }
                    }
                } header: {
                    header(used.isEmpty ? Texts_BluetoothPeripheralsView.addDeviceSensors : Texts_BluetoothPeripheralsView.addDeviceOtherSensors)
                } footer: {
                    if viewModel.addsNextSensor {
                        Text(Texts_BluetoothPeripheralsView.nextSensorAddFooter)
                            .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                    }
                }

                if !onlySensors {
                    Section {
                        ForEach(otherDevices) { otherRow($0) }
                    } header: {
                        header(Texts_BluetoothPeripheralsView.addDeviceNotSensors)
                    }
                }
            } else {
                let found = SensorChoice.choices(for: types).filter { $0.matches(searchText) }
                let foundOthers = onlySensors ? [] : otherDevices.filter { $0.matches(searchText) }
                Section {
                    ForEach(found) { choice in
                        row(title: choice.title, subtitle: choice.subtitle, icon: sensorIcon, tint: ThemeColor.normal) { addSensor(choice) }
                    }
                    ForEach(foundOthers) { otherRow($0) }
                    if found.isEmpty && foundOthers.isEmpty {
                        Text(Texts_BluetoothPeripheralsView.addDeviceNothingFound)
                            .foregroundStyle(Color(.colorSecondary))
                    }
                } footer: {
                    if viewModel.addsNextSensor {
                        Text(Texts_BluetoothPeripheralsView.nextSensorAddFooter)
                            .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(Texts_BluetoothPeripheralsView.addDeviceSearch))
        .autocorrectionDisabled()
        .navigationTitle(Texts_BluetoothPeripheralsView.addDeviceTitle)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(.devices)
        .task {
            usedTypes = await UsedSensorType.load(coreDataManager: coreDataManager, savedTypes: viewModel.savedSensorTypes)
        }
        .alert(item: $viewModel.pendingAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text(Texts_Common.Ok))
            )
        }
    }

    private var searchText: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var sensorIcon: Image { Image(systemName: BluetoothPeripheralCategory.CGM.systemImage()) }

    private var otherDevices: [OtherDevice] {
        var devices = [OtherDevice]()
        if NovoPenDevicesModel.canScan {
            devices.append(OtherDevice(id: "NovoPen Echo", title: Texts_BluetoothPeripheralsView.addDevicePen,
                                       subtitle: String(format: Texts_BluetoothPeripheralsView.addDevicePenHint, NovoPenModel.allCases.count.formatted()),
                                       icon: Image(systemName: "syringe"), tint: Color(.systemBlue)) {
                router.path.append(BluetoothPeripheralsRoute(.novoPenTypes))
            })
        }
        // Every meter is added on that page, each in its own way.
        devices.append(OtherDevice(id: Self.meterNames, title: Texts_BluetoothPeripheralsView.addDeviceMeter,
                                   subtitle: Texts_BluetoothPeripheralsView.addDeviceMeterHint,
                                   icon: Image(decorative: "glucose-meter"), tint: Color(.systemRed)) {
            router.path.append(BluetoothPeripheralsRoute(.pensAndMeters))
        })
        devices.append(OtherDevice(id: "M5Stack M5StickC", title: BluetoothPeripheralCategory.M5Stack.plainTitle,
                                   subtitle: Texts_BluetoothPeripheralsView.addDeviceDisplayHint,
                                   icon: Image(systemName: BluetoothPeripheralCategory.M5Stack.systemImage()), tint: Color(.systemIndigo)) {
            router.showPeripheralTypes(category: .M5Stack)
        })
        devices.append(OtherDevice(id: "Heartbeat OmniPod", title: BluetoothPeripheralCategory.HeartBeat.plainTitle,
                                   subtitle: Texts_BluetoothPeripheralsView.addDeviceWakerHint,
                                   icon: Image(systemName: BluetoothPeripheralCategory.HeartBeat.systemImage()), tint: Color(.systemOrange)) {
            router.showPeripheralTypes(category: .HeartBeat)
        })
        return devices
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(.colorPrimary))
            .textCase(nil)
    }

    private func usedText(_ sensor: UsedSensorType) -> String {
        guard sensor.count > 0 else { return Texts_BluetoothPeripheralsView.addDeviceSaved }
        let count = String(format: Texts_BluetoothPeripheralsView.addDeviceUsedCount, sensor.count.formatted())
        if sensor.isWornNow { return count + ", " + Texts_BluetoothPeripheralsView.addDeviceUsedNow }
        guard let lastStart = sensor.lastStart else { return count }
        return count + ", " + String(format: Texts_BluetoothPeripheralsView.addDeviceUsedLast, SensorSiteView.dateText(lastStart))
    }

    private func brandTitle(_ brand: SensorBrand, count: Int) -> String {
        brand == .more ? String(format: Texts_BluetoothPeripheralsView.addDeviceMoreBrands, count.formatted()) : brand.rawValue
    }

    /// The models of the brand without its name.
    private func brandText(_ brand: SensorBrand, _ choices: [SensorChoice]) -> String {
        switch brand {
        case .dexcom: return choices.compactMap(\.subtitle).joined(separator: "/").replacingOccurrences(of: "/", with: ", ")
        case .libre, .more: return choices.map(\.title).joined(separator: ", ")
        case .sibionics: return choices.map { $0.title.replacingOccurrences(of: "Sibionics ", with: "") }.joined(separator: ", ")
        }
    }

    private func otherRow(_ device: OtherDevice) -> some View {
        row(title: device.title, subtitle: device.subtitle, icon: device.icon, tint: device.tint, action: device.open)
    }

    private func row(title: String, subtitle: String?, icon: Image? = nil, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BluetoothPeripheralSelectionRow(title: title, subtitle: subtitle, icon: icon, tint: tint)
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    private func addSensor(_ choice: SensorChoice) {
        guard viewModel.validateCanAdd(category: .CGM) else { return }
        router.addSensor(choice)
    }
}

/// The sensors of one brand.
private struct SensorBrandView: View {
    let brand: SensorBrand
    @ObservedObject var viewModel: BluetoothPeripheralsViewModel
    @ObservedObject var router: BluetoothPeripheralsRouter

    var body: some View {
        List {
            Section {
                ForEach(SensorChoice.choices(for: viewModel.bluetoothPeripheralTypes(for: .CGM).filter { SensorBrand($0) == brand })) { choice in
                    Button {
                        router.addSensor(choice)
                    } label: {
                        BluetoothPeripheralSelectionRow(title: choice.title, subtitle: choice.subtitle, icon: nil)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(brand == .more ? Texts_BluetoothPeripheralsView.addDeviceOtherSensors : brand.rawValue)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(BluetoothPeripheralCategory.CGM.onlineHelpTopic)
    }
}

/// The steps of adding a Dexcom as bars with the number of the current one.
struct AddDeviceStepsHeader: View {
    let progress: AddDeviceProgress

    var body: some View {
        let text = String(format: Texts_BluetoothPeripheralsView.addDeviceStep, progress.step.formatted(), progress.count.formatted())
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(1...progress.count, id: \.self) { step in
                    Capsule()
                        .fill(step <= progress.step ? AnyShapeStyle(Color(.systemBlue)) : AnyShapeStyle(Color(.colorTertiary).opacity(0.4)))
                        .frame(width: 58, height: 5)
                }
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color(.colorSecondary))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

/// The button at the bottom of a step of adding a device.
struct AddDeviceNextButton: View {
    let title: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .disabled(!isEnabled)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// The two NFC pen models use their own setup route and share the same reader.
private struct NovoPenTypeSelectionView: View {
    @ObservedObject var router: BluetoothPeripheralsRouter

    var body: some View {
        List {
            Section {
                ForEach(NovoPenModel.allCases, id: \.self) { model in
                    Button {
                        router.path.append(BluetoothPeripheralsRoute(.addNovoPen(model)))
                    } label: {
                        BluetoothPeripheralSelectionRow(
                            title: model.title,
                            subtitle: model.doseSpecification,
                            systemImage: "syringe",
                            colourSwatches: model.bodyColours
                        )
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                    .accessibilityHint(model.colourNames)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(Texts_NovoPen.scanResultTitle)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(.devices)
    }
}

/// The displays or the heartbeat devices.
struct BluetoothPeripheralTypeSelectionView: View {
    let category: BluetoothPeripheralCategory

    @Environment(\.openURL) private var openURL
    @ObservedObject var viewModel: BluetoothPeripheralsViewModel
    @ObservedObject var router: BluetoothPeripheralsRouter

    var body: some View {
        List {
            Section {
                ForEach(viewModel.bluetoothPeripheralTypes(for: category), id: \.rawValue) { type in
                    Button {
                        router.openPeripheral(nil, type: type)
                    } label: {
                        BluetoothPeripheralSelectionRow(
                            title: type.selectionTitle,
                            subtitle: type.selectionSubtitle,
                            systemImage: category.systemImage()
                        )
                    }
                    .buttonStyle(.plain)
                    .contentShape(Rectangle())
                }
            } footer: {
                footerView
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor)
        .navigationTitle(category.plainTitle)
        .navigationBarTitleDisplayMode(.large)
        .onlineHelp(category.onlineHelpTopic)
    }

    @ViewBuilder private var footerView: some View {
        switch category {
        case .HeartBeat:
            footerText(Texts_BluetoothPeripheralsView.heartbeatDeviceFooter)
        case .M5Stack:
            VStack(alignment: .leading, spacing: 6) {
                footerText(Texts_BluetoothPeripheralsView.m5StackDeviceFooter)

                Button {
                    if let url = URL(string: "https://m5stack.com") {
                        openURL(url)
                    }
                } label: {
                    Text("m5stack.com")
                }
            }
        case .CGM:
            EmptyView()
        }
    }

    private func footerText(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
            .padding(.bottom, ConstantsUI.listSectionFooterBottomPadding)
    }
}

/// Choose the connection mode before adding a G6 or G7.
private struct DexcomConnectionModeSelectionView: View {
    let type: BluetoothPeripheralType
    @ObservedObject var router: BluetoothPeripheralsRouter

    @State private var selectedMode: DexcomConnectionMode?

    var body: some View {
        List {
            AddDeviceStepsHeader(progress: .mode(type, selectedMode))

            Section {
                modeButton(mode: .primary, title: Texts_BluetoothPeripheralView.primaryModePickerOption)
                modeButton(mode: .coexistence, title: Texts_BluetoothPeripheralView.coexistenceModePickerOption)
            }

            if let selectedMode {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        DexcomConnectionModeDiagram(mode: selectedMode)
                            .padding(.horizontal, 12)
                            .accessibilityHidden(true)

                        Text(selectedMode == .primary
                            ? Texts_BluetoothPeripheralView.primaryModeAddFlowMessage
                            : Texts_BluetoothPeripheralView.coexistenceModeAddFlowMessage)
                            .font(.subheadline)
                            .foregroundStyle(ConstantsAppColors.rowDetailText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } footer: {
                    if type == .DexcomType {
                        Text(Texts_BluetoothPeripheralView.dexcomG6ModeSelectionFooter)
                            .foregroundStyle(ConstantsUI.listSectionFooterTextColor)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ConstantsUI.listBackGroundColor.ignoresSafeArea())
        .navigationTitle(Texts_BluetoothPeripheralView.connectionMode)
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AddDeviceNextButton(title: Texts_BluetoothPeripheralsView.addDeviceNext, isEnabled: selectedMode != nil, action: openNextStep)
        }
    }

    /// Selecting a row only changes the explanation. The button starts the selected flow.
    private func openNextStep() {
        guard let selectedMode else { return }
        let configuration = DexcomAddConfiguration(useOtherApp: selectedMode == .coexistence)
        if AddDeviceProgress.asksForCode(type, selectedMode) {
            captureDexcomG7SensorCode(configuration)
        } else {
            router.showDexcomTransmitterID(type: type, configuration: configuration)
        }
    }

    private func modeButton(mode: DexcomConnectionMode, title: String) -> some View {
        Button {
            selectedMode = mode
        } label: {
            HStack(spacing: 12) {
                Image(systemName: mode.systemImage)
                    .foregroundStyle(mode.color)
                    .font(.title3)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(ConstantsAppColors.rowTitleText)
                Spacer(minLength: 8)
                Image(systemName: selectedMode == mode ? "checkmark.circle.fill" : "checkmark.circle")
                    .foregroundStyle(selectedMode == mode ? Color.green : Color(.colorQuaternary).opacity(0.5))
                    .font(.title3)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedMode == mode ? .isSelected : [])
    }

    private func captureDexcomG7SensorCode(_ configuration: DexcomAddConfiguration) {
        router.showSensorCodeCapture(DexcomSensorCodeCapture(
            configuration: .g7,
            initialCode: "",
            initialLabel: nil,
            dismissAfterSubmit: false,
            mode: .primary,
            onSubmit: { code, label in
                guard code.count == 4 else { return }
                // Keep the pairing code with the selected mode before asking for the Bluetooth name.
                var updatedConfiguration = configuration
                updatedConfiguration.sensorLabel = label ?? DexcomG6SensorLabel(
                    sensorCode: code,
                    lotNumber: "",
                    serialNumber: ""
                )
                router.showDexcomTransmitterID(type: .DexcomG7Type, configuration: updatedConfiguration)
            }
        ))
    }
}

/// Show which app controls the connection and where xDrip receives readings.
private struct DexcomConnectionModeDiagram: View {
    let mode: DexcomConnectionMode

    var body: some View {
        GeometryReader { geometry in
            let appWidth = min(136.0, geometry.size.width * 0.48)
            let sensorX = geometry.size.width - 30
            let connectionEnd = sensorX - 32
            let connectionStart = appWidth + 5

            // The primary connection stays on the top row.
            let primaryY = 32.0

            ZStack(alignment: .topLeading) {
                // The primary connection has an arrow at both ends.
                Path { path in
                    path.move(to: CGPoint(x: connectionStart, y: primaryY))
                    path.addLine(to: CGPoint(x: connectionEnd - 3, y: primaryY))

                    path.move(to: CGPoint(x: connectionStart + 6, y: primaryY - 5))
                    path.addLine(to: CGPoint(x: connectionStart, y: primaryY))
                    path.addLine(to: CGPoint(x: connectionStart + 6, y: primaryY + 5))

                    path.move(to: CGPoint(x: connectionEnd - 9, y: primaryY - 5))
                    path.addLine(to: CGPoint(x: connectionEnd - 3, y: primaryY))
                    path.addLine(to: CGPoint(x: connectionEnd - 9, y: primaryY + 5))
                }
                .stroke(mode == .primary ? ConstantsAppColors.dexcomPrimaryMode : ThemeColor.ink.opacity(0.55), style: StrokeStyle(lineWidth: mode == .primary ? 3.5 : 1.5, lineCap: .round, lineJoin: .round))

                connectionLabel(Texts_BluetoothPeripheralView.primaryMode, width: connectionEnd - connectionStart - 10)
                    .offset(x: connectionStart + 8, y: primaryY - 19)

                if mode == .coexistence {
                    connectionLabel(Texts_BluetoothPeripheralView.coexistenceMode, width: connectionEnd - connectionStart - 10)
                        .offset(x: connectionStart + 8, y: 77)

                    // Draw the dotted line separately so the arrow into xDrip stays solid.
                    Path { path in
                        path.move(to: CGPoint(x: connectionStart, y: 96))
                        path.addLine(to: CGPoint(x: connectionEnd - 3, y: 96))
                    }
                    .stroke(ConstantsAppColors.dexcomCoexistenceMode, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [1, 6]))

                    Path { path in
                        path.move(to: CGPoint(x: connectionStart + 6, y: 91))
                        path.addLine(to: CGPoint(x: connectionStart, y: 96))
                        path.addLine(to: CGPoint(x: connectionStart + 6, y: 101))
                    }
                    .stroke(ConstantsAppColors.dexcomCoexistenceMode, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }

                appTile(ConstantsHomeView.applicationName, width: appWidth, showsAppIcon: true)
                    .position(x: appWidth / 2, y: mode == .primary ? 32 : 96)

                if mode == .coexistence {
                    appTile(Texts_BluetoothPeripheralView.connectionDiagramOtherApp, width: appWidth)
                        .position(x: appWidth / 2, y: 32)
                }

                // In Coexistence mode the sensor spans both app rows so both connections stay straight.
                VStack(spacing: 5) {
                    // Share the category's iOS version fallback so the diagram also works before iOS 26.
                    Image(systemName: BluetoothPeripheralCategory.CGM.systemImage())
                        .font(.system(size: 18))
                        .foregroundStyle(Color.green)
                    Text(verbatim: "Dexcom")
                        .font(.system(size: 12.8))
                        .foregroundStyle(ThemeColor.ink.opacity(0.775))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(width: 60, height: mode == .primary ? 64 : 108)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.green.opacity(0.3), lineWidth: 2)
                }
                .position(x: sensorX, y: mode == .primary ? 32 : 64)
            }
        }
        .frame(height: mode == .primary ? 64 : 128)
    }

    // Allow translated labels to fit the space left between the frames.
    private func connectionLabel(_ title: String, width: CGFloat) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .regular))
            .foregroundStyle(ThemeColor.ink.opacity(0.775))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: max(0, width), alignment: .leading)
    }

    // Use the app icon and mode colour for xDrip, with a neutral frame for Other App.
    private func appTile(_ title: String, width: CGFloat, showsAppIcon: Bool = false) -> some View {
        HStack(spacing: 6) {
            if showsAppIcon {
                Image("AppIconPreview")
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            } else {
                Image(systemName: "apps.iphone")
                    .font(.system(size: 17))
                    .foregroundStyle(ThemeColor.ink.opacity(0.65))
            }
            Text(verbatim: title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ThemeColor.ink.opacity(0.775))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .frame(width: width, height: 44)
        .background(ThemeColor.ink.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(showsAppIcon ? mode.color : ThemeColor.ink.opacity(0.55), lineWidth: showsAppIcon ? 2 : 1)
        }
    }
}

extension SensorStartCodeView.Configuration {
    static let g7 = SensorStartCodeView.Configuration(
        title: Texts_BluetoothPeripheralsView.addDeviceCodeTitle,
        message: Texts_BluetoothPeripheralsView.addDeviceCodeHint,
        placeholder: "----",
        manualEntryMessage: Texts_BluetoothPeripheralView.dexcomG7PairingCodeMessage,
        allowsNoCode: false,
        scanner: .g7,
        nextTitle: Texts_BluetoothPeripheralsView.addDeviceNextSearch,
        showsCancelButton: false,
        noLabelFoundMessage: Texts_BluetoothPeripheralView.dexcomG7NoSensorLabelFound,
        invalidLabelMessage: Texts_BluetoothPeripheralView.dexcomG7InvalidSensorLabelFound
    )
}

// MARK: - Rows

private enum DeviceListRowLayout {
    static let spacing: CGFloat = 12
    static let symbolColumnWidth: CGFloat = 36
}

/// The round symbol at the start of a device row.
private struct DeviceListRowSymbol: View {
    let image: Image
    let color: Color

    var body: some View {
        image
            .font(.system(size: 17))
            .foregroundStyle(color)
            .frame(width: DeviceListRowLayout.symbolColumnWidth, height: DeviceListRowLayout.symbolColumnWidth)
            .background(color.opacity(0.18), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct DeviceListRowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(.colorTertiary))
            .accessibilityHidden(true)
    }
}

/// The sensor in use: how long it lasts, when it last read, its signal, noise and calibration, and the two steps it needs most.
private struct BluetoothSensorCardView: View {
    let card: BluetoothSensorCard
    let now: Date
    let open: () -> Void
    let calibrate: (() -> Void)?
    let showSensor: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Button(action: open) {
                HStack(spacing: 16) {
                    SensorLifeRing(status: card.facts.status, now: now)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(card.row.typeTitle)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(ConstantsAppColors.primaryText)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        SensorStatusLine(status: card.facts.status, connection: card.row.connectionStatus, now: now)
                        if let endText = card.facts.status.endText(at: now) {
                            Text(endText)
                                .font(.subheadline)
                                .foregroundStyle(ConstantsAppColors.secondaryText)
                        }
                        DeviceListRowBadges(row: card.row) {
                            Text(card.row.title)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.tertiaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    DeviceListRowChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if card.hasSession {
                HStack(spacing: 8) {
                    SensorFactTile(title: Texts_BluetoothPeripheralsView.signal, value: card.facts.signal?.title ?? "–",
                                   color: card.facts.signal.map { $0 == .strong ? ConstantsAppColors.primaryText : $0.color } ?? ConstantsAppColors.secondaryText)
                    SensorFactTile(title: Texts_BluetoothPeripheralsView.noise, value: card.facts.noise?.localizedTitle ?? "–",
                                   color: card.facts.noise?.displayColor ?? ConstantsAppColors.secondaryText)
                    SensorFactTile(title: Texts_BluetoothPeripheralsView.calibration, value: calibrationText,
                                   color: card.facts.lastCalibrationAt == nil ? ConstantsAppColors.secondaryText : ConstantsAppColors.primaryText)
                }
            }

            if let showSensor {
                HStack(spacing: 10) {
                    if let calibrate, card.hasSession {
                        Button(action: calibrate) {
                            Label(Texts_HomeView.calibrationButton, systemImage: "drop.fill")
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(.systemBlue))
                    }
                    Button(action: showSensor) {
                        Text(Texts_HomeView.sensorManagementTitle)
                            .frame(maxWidth: card.hasSession ? nil : .infinity, minHeight: 32)
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(ConstantsAppColors.toolbarNeutralAction)
                }
                .font(.body.weight(.semibold))
                .buttonBorderShape(.capsule)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }

    private var calibrationText: String {
        guard let date = card.facts.lastCalibrationAt else { return Texts_BluetoothPeripheralsView.noCalibration }
        return Calendar.current.isDate(date, inSameDayAs: now)
            ? date.toStringInUserLocale(timeStyle: .short, dateStyle: .none)
            : date.formatted(.dateTime.day().month(.abbreviated))
    }
}

extension BluetoothSignalStrength.Band {
    var title: String {
        switch self {
        case .strong: return Texts_BluetoothPeripheralView.signalStrengthStrong
        case .moderate: return Texts_BluetoothPeripheralsView.signalModerate
        case .weak: return Texts_BluetoothPeripheralView.signalStrengthWeak
        }
    }
}

/// The Dexcom mode and the Watch's state before a row's small line.
private struct DeviceListRowBadges<Content: View>: View {
    let row: BluetoothPeripheralListRow
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) {
            if let mode = row.dexcomConnectionMode {
                Image(systemName: mode.systemImage)
                    .foregroundStyle(mode.color)
                    .accessibilityLabel(mode == .coexistence
                        ? Texts_BluetoothPeripheralView.runningInCoexistenceMode
                        : Texts_BluetoothPeripheralView.runningInPrimaryMode)
            }

            if let watchStatus = row.directWatchStatus {
                Image(systemName: ConstantsDirectWatch.watchSymbol)
                    .foregroundStyle(ConstantsDirectWatch.statusColor(for: watchStatus))
                    .accessibilityLabel(watchStatus.title)
            }

            content
        }
    }
}

/// The Apple Watch that can collect the current sensor itself. It is set up on the sensor's own screen.
private struct WatchDeviceListRow: View {
    let status: DirectWatchReadingStatus?

    var body: some View {
        HStack(spacing: DeviceListRowLayout.spacing) {
            DeviceListRowSymbol(image: Image(systemName: ConstantsDirectWatch.watchSymbol),
                                color: status.map(ConstantsDirectWatch.statusColor(for:)) ?? Color(.systemBlue))

            DeviceListRowText(title: "Apple Watch") {
                Text(TextsDirectWatch.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Text(status?.title ?? Texts_Common.disabled)
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            DeviceListRowChevron()
        }
        .contentShape(Rectangle())
    }
}

/// Configured peripheral title, connection state and disclosure presentation.
private struct BluetoothPeripheralListRowView: View {
    let row: BluetoothPeripheralListRow

    var body: some View {
        HStack(spacing: DeviceListRowLayout.spacing) {
            DeviceListRowSymbol(image: symbol, color: row.connectionStatus.isActive ? row.connectionStatus.tintColor : Color(.colorSecondary))

            DeviceListRowText(title: row.title, isActive: row.connectionStatus.isActive) {
                DeviceListRowBadges(row: row) {
                    Text(row.isNextSensor ? String(format: Texts_BluetoothPeripheralsView.nextSensorRowFormat, row.typeTitle) : row.typeTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            Text(row.connectionStatus.statusText)
                .font(.subheadline)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.colorTertiary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// An antenna for a sensor, as before; the other kinds of device keep their own symbol now that they share a list.
    private var symbol: Image {
        let category = row.bluetoothPeripheral.bluetoothPeripheralType().category()
        return Image(systemName: category == .CGM ? row.connectionStatus.antennaSystemImage : category.systemImage(for: row.connectionStatus))
    }
}

/// The title and subtitle typography shared by rows in the Devices list.
private struct DeviceListRowText<Subtitle: View>: View {
    let title: String
    var isActive = false
    @ViewBuilder let subtitle: () -> Subtitle

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .fontWeight(isActive ? .bold : .regular)
                .foregroundStyle(ConstantsAppColors.rowTitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            HStack(spacing: 6, content: subtitle)
                .font(.footnote)
                .foregroundStyle(ConstantsAppColors.rowDetailText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The pens and meters in one row. What waits for the person is named in place of the list.
private struct PensAndMetersListRow: View {
    let pens: [String: NovoPenRegistration]
    @ObservedObject var careSens: CareSensDual

    private var names: String {
        let penNames = pens.sorted { $0.key < $1.key }.map { $0.value.model?.title ?? Texts_NovoPen.scanResultTitle }
        let meterNames = [careSens.isRegistered ? CareSensDual.name : nil, GlucoseMeterStore.meter()?.name,
                          GlucoMenStore.meters().isEmpty ? nil : "GlucoMen"].compactMap { $0 }
        return (penNames + meterNames).joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: DeviceListRowLayout.spacing) {
            DeviceListRowSymbol(image: Image(systemName: "syringe"),
                                color: careSens.status == .syncing ? BluetoothPeripheralDisplayStatus.connected.tintColor : Color(.systemBlue))

            DeviceListRowText(title: Texts_NovoPen.pensAndMeters) {
                if careSens.review != nil {
                    Text(verbatim: "\(CareSensDual.name): \(Texts_CareSens.reviewRequired)")
                        .foregroundStyle(ConstantsAppColors.caution)
                } else {
                    Text(names)
                        .lineLimit(2)
                }
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.colorTertiary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private extension BluetoothPeripheralDisplayStatus {
    var isActive: Bool {
        switch self {
        case .notScanning:
            return false
        case .discovering, .connecting, .reconnecting, .waitingForNextReading, .connected:
            return true
        }
    }

    var statusText: String {
        compactStatusText
    }
}

/// One selectable value used by peripheral detail configuration lists.
private struct BluetoothPeripheralSelectionRow: View {
    let title: String
    let subtitle: String?
    let icon: Image?
    /// Puts the icon on a circle of this color.
    let tint: Color?
    let colourSwatches: [NovoPenBodyColour]

    init(title: String, subtitle: String?, systemImage: String, colourSwatches: [NovoPenBodyColour] = []) {
        self.init(title: title, subtitle: subtitle, icon: Image(systemName: systemImage), colourSwatches: colourSwatches)
    }

    init(title: String, subtitle: String?, icon: Image?, tint: Color? = nil, colourSwatches: [NovoPenBodyColour] = []) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.tint = tint
        self.colourSwatches = colourSwatches
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon, let tint {
                icon
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.18), in: Circle())
            } else if let icon {
                icon
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color(.colorSecondary))
                    .frame(width: 24)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(ConstantsAppColors.rowTitleText)
                    .lineLimit(1)

                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(ConstantsAppColors.rowDetailText)
                        .lineLimit(2)
                }
            }

            Spacer()

            ForEach(colourSwatches.indices, id: \.self) { index in
                PenColourSwatch(colour: colourSwatches[index])
            }

            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(.colorTertiary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
