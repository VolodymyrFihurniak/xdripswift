//
//  SettingsViewTraceSettingsViewModel.swift
//  xdrip
//
//  Created by Johan Degraeve on 2/5/20.
//  Copyright © 2020 Johan Degraeve. All rights reserved.
//

import Foundation
import SwiftUI

/// Supplies the Activity Log row of the Help screen.
class SettingsViewTraceSettingsViewModel: NSObject, SettingsViewModelProtocol {
    func settingsRows(sectionID: Int) -> [SettingsRow] {
        [SettingsRow(id: "trace.troubleshootingLog", title: Texts_SettingsView.viewActivityLog, searchTerms: [Texts_SettingsView.activityLogSectionTitle], accessory: .disclosure,
                     control: .interactive { perform in AnyView(ActivityLogSettingsRow { perform(.troubleshootingLog) }) },
                     action: .troubleshootingLog)]
    }

    func storeRowReloadClosure(rowReloadClosure: @escaping ((Int) -> Void)) {}

    func storeMessageHandler(messageHandler: @escaping ((String, String) -> Void)) {}

    func sectionTitle() -> String? { Texts_SettingsView.troubleshootingTitle }

    func settingsSectionFooter() -> String? { nil }

    func settingsRowText(index: Int) -> String { Texts_SettingsView.viewActivityLog }

    func accessoryType(index: Int) -> SettingsAccessory { .disclosure }

    func detailedText(index: Int) -> String? { nil }

    func numberOfRows() -> Int { 1 }

    func onRowSelect(index: Int) -> SettingsSelectedRowAction { .nothing }

    func isEnabled(index: Int) -> Bool { true }

    func completeSettingsViewRefreshNeeded(index: Int) -> Bool { false }
}

@MainActor
extension SettingsViewTraceSettingsViewModel {
    /// The report for the developer on one card: when to send it, what to add, how to send it.
    static func issueReportSection(presenter: SettingsActionPresenter) -> SettingsSection {
        SettingsSection(title: SettingsPageTexts.text("help.report", "Report for the developer"), rows: [
            SettingsRow(id: "trace.warning", title: "", control: .custom {
                AnyView(Text(SettingsPageTexts.text("help.reportWhen", "Prepare it when a developer has asked for it: otherwise it stays without an answer."))
                    .font(.subheadline)
                    .foregroundStyle(ConstantsAppColors.primaryText))
            }),
            SettingsRow(id: "trace.includeWatchLogs", title: Texts_SettingsView.includeWatchLogs,
                        control: .custom { AnyView(IssueReportWatchLogsRow(presenter: presenter)) }),
            SettingsRow(id: "trace.send", title: Texts_SettingsView.issueReportTitle,
                        searchTerms: [Texts_SettingsView.sendTraceFile, Texts_SettingsView.shareReport],
                        control: .custom { AnyView(IssueReportSendRow(presenter: presenter)) })
        ])
    }
}

private struct IssueReportWatchLogsRow: View {
    @ObservedObject var presenter: SettingsActionPresenter

    var body: some View {
        Toggle(isOn: Binding(
            get: { presenter.includeTraceWatchLogs }, set: { presenter.confirmTraceWatchLogs($0) }
        )) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Texts_SettingsView.includeWatchLogs)
                        .foregroundStyle(presenter.traceWatchLogsAvailable ? ConstantsAppColors.rowTitleText : ConstantsAppColors.disabledText)
                    Text(SettingsPageTexts.text("help.watchLogs", "when the watch reads the sensor itself"))
                        .font(.footnote)
                        .foregroundStyle(ConstantsAppColors.secondaryText)
                }
                if presenter.preparingTraceEmail {
                    Spacer(minLength: 8)
                    ProgressView().controlSize(.small).accessibilityLabel(Texts_SettingsView.requestingWatchLogs)
                }
            }
        }
        .tint(.green)
        .disabled(!presenter.traceWatchLogsAvailable)
        .onReceive(NotificationCenter.default.publisher(for: DirectWatchSettings.changed)) { _ in
            presenter.traceReportConfigurationChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: DirectWatchSettings.statusChanged)) { _ in
            presenter.traceReportConfigurationChanged()
        }
    }
}

private struct IssueReportSendRow: View {
    @ObservedObject var presenter: SettingsActionPresenter

    var body: some View {
        HStack(spacing: 10) {
            button(presenter.preparingTraceEmail ? Texts_SettingsView.requestingWatchLogs : SettingsPageTexts.text("help.mail", "E-mail"), "envelope", isMain: true) {
                presenter.requestTraceEmail()
            }
            .accessibilityHint(Texts_SettingsView.reportSendFooter)
            button(SettingsPageTexts.text("help.share", "Share"), "square.and.arrow.up", isMain: false) {
                presenter.requestTraceShare()
            }
            .accessibilityHint(Texts_SettingsView.reportShareFooter)
        }
        .padding(.vertical, 4)
        .disabled(presenter.preparingTraceEmail)
    }

    private func button(_ title: String, _ symbolName: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbolName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isMain ? Color.white : ConstantsAppColors.primaryText)
                .background(isMain ? ConstantsAppColors.accent : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(presenter.preparingTraceEmail ? 0.5 : 1)
        }
        // Two buttons in one list row: without a style of its own, a tap anywhere would press both.
        .buttonStyle(.plain)
    }
}
