//
//  ManageDataView.swift
//  xdrip
//
//  Created by Paul Plant on 14/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import os
import SwiftUI

// MARK: - Storage Info View

struct StorageInfoView: View {
    @StateObject private var viewModel: StorageInfoViewModel

    init(coreDataManager: CoreDataManager) {
        _viewModel = StateObject(wrappedValue: StorageInfoViewModel(coreDataManager: coreDataManager))
    }

    var body: some View {
        Form {
            if let inventory = viewModel.inventory {
                databaseSection(inventory)
                storedRecordsSection(inventory)
                if let firstDate = viewModel.firstStoredDate,
                   let lastDate = viewModel.lastStoredDate
                {
                    historySection(firstDate: firstDate, lastDate: lastDate)
                }
            }
        }
        .disabled(viewModel.isWorking)
        .overlay {
            if viewModel.isWorking {
                ProgressView(Texts_SettingsView.storageInfoCheckingStatus)
            }
        }
        .alert(Texts_SettingsView.dataManagementStorageInfo, isPresented: errorIsPresented) {
            Button(Texts_Common.Ok) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .tint(ConstantsAppColors.navigationTint)
        .task {
            await viewModel.loadInventoryIfNeeded()
        }
        .refreshable {
            await viewModel.refreshInventory()
        }
    }

    private func databaseSection(_ inventory: CleanDataInventory) -> some View {
        Section {
            LabeledContent(
                Texts_SettingsView.storageInfoDatabaseSize,
                value: ByteCountFormatter.string(fromByteCount: inventory.storeSizeInBytes, countStyle: .file)
            )
            LabeledContent(Texts_SettingsView.storageInfoTrackedRecords, value: viewModel.totalRecordCount.formatted())
        } header: {
            Text(Texts_SettingsView.storageInfoDatabase)
        }
    }

    private func storedRecordsSection(_ inventory: CleanDataInventory) -> some View {
        Section {
            LabeledContent(Texts_SettingsView.cleanDataBgReadings, value: inventory.bgReadings.count.formatted())
            LabeledContent(Texts_SettingsView.cleanDataTreatments, value: inventory.treatments.count.formatted())
            LabeledContent(Texts_SettingsView.cleanDataDeviceStatus, value: inventory.deviceStatus.count.formatted())
            LabeledContent(Texts_SettingsView.cleanDataCalibrations, value: inventory.calibrations.count.formatted())
            LabeledContent(Texts_SettingsView.storageInfoSensors, value: inventory.sensors.formatted())
            LabeledContent(Texts_SettingsView.storageInfoDevices, value: inventory.devices.formatted())
        } header: {
            Text(Texts_SettingsView.cleanDataStoredData)
        }
    }

    private func historySection(firstDate: Date, lastDate: Date) -> some View {
        Section {
            LabeledContent(
                Texts_SettingsView.storageInfoEarliestRecord,
                value: firstDate.formatted(date: .abbreviated, time: .shortened)
            )
            LabeledContent(
                Texts_SettingsView.storageInfoLatestRecord,
                value: lastDate.formatted(date: .abbreviated, time: .shortened)
            )
        } header: {
            Text(Texts_SettingsView.storageInfoHistory)
        } footer: {
            Text(Texts_SettingsView.storageInfoRetentionFooter(UserDefaults.standard.retentionPeriodInDays))
        }
    }

    private var errorIsPresented: Binding<Bool> {
        Binding {
            viewModel.errorMessage != nil
        } set: { isPresented in
            if !isPresented { viewModel.errorMessage = nil }
        }
    }
}

// MARK: - Storage Info View Model

@MainActor
final class StorageInfoViewModel: ObservableObject {
    @Published private(set) var inventory: CleanDataInventory?
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private let service: DataManagementService
    private let log = OSLog(subsystem: ConstantsLog.subSystem, category: ConstantsLog.categoryDataManagement)

    init(coreDataManager: CoreDataManager) {
        service = DataManagementService(coreDataManager: coreDataManager)
    }

    var totalRecordCount: Int {
        guard let inventory else { return 0 }
        return inventory.bgReadings.count
            + inventory.treatments.count
            + inventory.deviceStatus.count
            + inventory.calibrations.count
            + inventory.sensors
            + inventory.devices
    }

    var firstStoredDate: Date? {
        inventoryDates.compactMap(\.firstDate).min()
    }

    var lastStoredDate: Date? {
        inventoryDates.compactMap(\.lastDate).max()
    }

    func loadInventoryIfNeeded() async {
        guard inventory == nil else { return }
        await refreshInventory()
    }

    func refreshInventory() async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        do {
            inventory = try await service.inventory()
            isWorking = false
        } catch {
            trace(
                "in storageInfoInventory, failed. error = %{public}@",
                log: log,
                category: ConstantsLog.categoryDataManagement,
                type: .error,
                error.localizedDescription
            )
            isWorking = false
            errorMessage = error.localizedDescription
        }
    }

    private var inventoryDates: [CleanDataCategoryInventory] {
        guard let inventory else { return [] }
        return [inventory.bgReadings, inventory.treatments, inventory.deviceStatus, inventory.calibrations]
    }
}

// MARK: - Storage bar

/// How many records of each kind are stored, as parts of one bar, on the Data screen.
struct StorageBarView: View {
    @StateObject private var viewModel: StorageInfoViewModel

    init(coreDataManager: CoreDataManager) {
        _viewModel = StateObject(wrappedValue: StorageInfoViewModel(coreDataManager: coreDataManager))
    }

    var body: some View {
        let parts = viewModel.inventory.map { inventory in
            [
                (title: Texts_SettingsView.cleanDataBgReadings, count: inventory.bgReadings.count, color: ConstantsAppColors.accent),
                (title: Texts_SettingsView.cleanDataTreatments, count: inventory.treatments.count, color: ConstantsAppColors.normal),
                (title: Texts_SettingsView.cleanDataDeviceStatus, count: inventory.deviceStatus.count, color: ConstantsAppColors.caution),
                (title: Texts_SettingsView.cleanDataCalibrations, count: inventory.calibrations.count, color: ConstantsAppColors.forecast)
            ]
        } ?? []
        let total = max(parts.reduce(0) { $0 + $1.count }, 1)

        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(parts.filter { $0.count > 0 }, id: \.title) { part in
                        Rectangle()
                            .fill(part.color)
                            .frame(width: max(3, (geometry.size.width - 6) * CGFloat(part.count) / CGFloat(total) - 2))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 14)
            .background(ConstantsAppColors.tertiaryText.opacity(0.2))
            .clipShape(Capsule())
            .accessibilityHidden(true)

            ForEach(parts, id: \.title) { part in
                HStack(spacing: 8) {
                    Circle()
                        .fill(part.color)
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)
                    Text(part.title)
                    Spacer()
                    Text(part.count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }

            if let firstDate = viewModel.firstStoredDate {
                Text(String(format: SettingsPageTexts.text("data.oldest", "Oldest record: %@"), firstDate.formatted(date: .long, time: .omitted)))
                    .font(.footnote)
                    .foregroundStyle(ConstantsAppColors.secondaryText)
            }
        }
        .padding(.vertical, 6)
        // Again on each return to the screen: a deletion, an import or a restore may have changed the numbers.
        .task { await viewModel.refreshInventory() }
    }
}
