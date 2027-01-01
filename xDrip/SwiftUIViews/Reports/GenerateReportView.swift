//
//  GenerateReportView.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import SwiftUI

enum GenerateReportPresentation {
    case modal
    case embedded
}

/// Collects report options and starts PDF generation.
struct GenerateReportView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: GenerateReportViewModel
    private let presentation: GenerateReportPresentation
    private let statisticsManager: StatisticsManager
    @State private var showsExplanation = false
    @State private var showsCSVExport = false

    init(statisticsManager: StatisticsManager, presentation: GenerateReportPresentation = .modal) {
        self.presentation = presentation
        self.statisticsManager = statisticsManager
        _viewModel = StateObject(wrappedValue: GenerateReportViewModel(statisticsManager: statisticsManager))
    }

    @ViewBuilder var body: some View {
        switch presentation {
        case .modal:
            NavigationStack {
                reportForm
                    .navigationTitle(Texts_Common.reportGenerateTitle)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { dismiss() } label: { Image(systemName: "xmark") }
                                .tint(ConstantsAppColors.toolbarNeutralAction)
                                .accessibilityLabel(Texts_Common.close)
                                .disabled(viewModel.isGenerating)
                        }
                    }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
        case .embedded:
            reportForm
        }
    }

    @ViewBuilder private var reportForm: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            reportFormContent
                .fullScreenCover(item: $viewModel.generatedReport, content: reportPreview)
        } else {
            reportFormContent
                .sheet(item: $viewModel.generatedReport, content: reportPreview)
        }
    }

    private var reportFormContent: some View {
        Form {
            kindSection
            periodSection
            if viewModel.kind == .doctor { pagesSection }
            detailsSection
            actionsSection
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showsExplanation = true } label: { Image(systemName: "questionmark") }
                    .tint(ConstantsAppColors.toolbarAction)
                    .accessibilityLabel(Texts_Common.reportExplain)
            }
        }
        .sheet(isPresented: $showsExplanation) { ReportExplanationView() }
        .navigationDestination(isPresented: $showsCSVExport) {
            GlucoseCSVExportView(statisticsManager: statisticsManager)
        }
        .ipadReadableContentWidth(760)
        .disabled(viewModel.isGenerating)
        .overlay {
            if viewModel.isGenerating {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        Text(Texts_Common.reportGeneratingStatus)
                            .font(.headline)
                    }
                    .padding(20)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .task {
            viewModel.loadAvailability()
        }
        .alert(Texts_Common.reportGenerationFailedTitle, isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func reportPreview(_ report: GlucoseReport) -> some View {
        NavigationStack {
            GlucoseReportPreviewView(report: report, password: $viewModel.passwordToOpen)
        }
    }

    // MARK: what it looks like

    /// Who the report is for, and its pages in small.
    private var kindSection: some View {
        Section {
            Picker(Texts_Common.reportFor, selection: $viewModel.kind) {
                Text(Texts_Common.reportForDoctor).tag(GlucoseReportKind.doctor)
                Text(Texts_Common.reportForMe).tag(GlucoseReportKind.personal)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(shownPages, id: \.self) { page in
                        ReportPageThumbnail(page: page)
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
        }
    }

    private var shownPages: [ReportPageThumbnail.Page] {
        guard viewModel.kind == .doctor else { return [.personal] }
        return [.summary] + offeredSections.filter { viewModel.sections.contains($0.section) }.map(\.page)
    }

    // MARK: period

    private var periodSection: some View {
        Section {
            HStack(spacing: 2) {
                ForEach(GlucoseReportPeriod.allCases) { period in
                    periodButton(period)
                }
            }
            .padding(3)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .disabled(viewModel.isLoadingAvailability)
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(Texts_Common.reportDays)
                Spacer(minLength: 8)
                Text(dates)
                    .monospacedDigit()
            }
        } footer: {
            if !viewModel.isLoadingAvailability, GlucoseReportPeriod.allCases.contains(where: { !viewModel.isPeriodAvailable($0) }) {
                Text(Texts_Common.reportGrayPeriods)
            }
        }
    }

    private func periodButton(_ period: GlucoseReportPeriod) -> some View {
        let isSelected = viewModel.selectedPeriod == period
        let isAvailable = viewModel.isPeriodAvailable(period)
        return Button { viewModel.selectedPeriod = period } label: {
            Text(String(period.rawValue))
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.white : (isAvailable ? Color(.colorPrimary) : Color(.colorTertiary)))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Capsule().fill(isSelected ? ConstantsAppColors.accent : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .disabled(!isAvailable)
        .accessibilityLabel(period.optionTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The days the report will cover, as the report itself counts them.
    private var dates: String {
        let window = GlucoseReportWindow.completeDays(viewModel.selectedPeriod.rawValue, now: Date())
        return GlucoseReportFormatting.dateInterval(from: window.start, to: window.lastDay, language: .defaultLanguage)
    }

    // MARK: pages

    private struct OfferedSection: Identifiable {
        let section: GlucoseReportSections
        let title: String
        let page: ReportPageThumbnail.Page
        var id: Int { section.rawValue }
    }

    private var offeredSections: [OfferedSection] {
        var result = [
            OfferedSection(section: .lastSevenDays, title: Texts_Common.reportSectionLastSevenDays, page: .lastSevenDays),
            OfferedSection(section: .dailySummary, title: Texts_Common.reportSectionDailySummary, page: .dailySummary),
            OfferedSection(section: .patterns, title: Texts_Common.reportSectionPatterns, page: .patterns),
            OfferedSection(section: .everyDay, title: Texts_Common.reportSectionEveryDay, page: .everyDay),
            OfferedSection(section: .dataTables, title: Texts_Common.reportSectionDataTables, page: .dataTables)
        ]
        if viewModel.aidReportIsAvailable {
            result.append(OfferedSection(section: .insulinDelivery, title: Texts_Common.reportSectionInsulinDelivery, page: .insulinDelivery))
        }
        return result
    }

    private var pagesSection: some View {
        Section {
            ForEach(offeredSections) { offered in
                pageRow(offered)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(Texts_Common.reportWhatToAdd)
                Spacer(minLength: 8)
                Text(Texts_Common.reportSummaryAlways)
            }
        }
    }

    private func pageRow(_ offered: OfferedSection) -> some View {
        let isIncluded = viewModel.sections.contains(offered.section)
        let count = ReportPageCount.of(offered.section, period: viewModel.selectedPeriod, paperSize: viewModel.paperSize)
        return Button {
            if isIncluded { viewModel.sections.remove(offered.section) } else { viewModel.sections.insert(offered.section) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isIncluded ? ConstantsAppColors.accent : Color(.colorTertiary))
                    .accessibilityHidden(true)
                Text(offered.title)
                    .foregroundStyle(Color(.colorPrimary))
                Spacer(minLength: 8)
                Text(ReportPageCount.text(count, isUpperLimit: ReportPageCount.dependsOnReadings(offered.section)))
                    .font(.footnote)
                    .foregroundStyle(Color(.colorSecondary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isIncluded ? .isSelected : [])
    }

    // MARK: name, paper, language, password

    private var detailsSection: some View {
        Section {
            NavigationLink {
                ReportDetailsView(viewModel: viewModel)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Texts_Common.reportDetails)
                    Text(detailsText)
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
            }
        }
    }

    private var detailsText: String {
        let name = viewModel.patientName.trimmingCharacters(in: .whitespacesAndNewlines)
        return [name.isEmpty ? Texts_Common.reportNoName : name, viewModel.paperSize.title, viewModel.language.title,
                viewModel.hasPasswordToOpen ? Texts_Common.reportWithPassword : Texts_Common.reportWithoutPassword].joined(separator: ", ")
    }

    // MARK: actions

    private var actionsSection: some View {
        Section {
            HStack(spacing: 10) {
                Button { viewModel.generateReport() } label: {
                    Text(generateTitle)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(ConstantsAppColors.navigationTint, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .disabled(!canGenerate)
                .opacity(canGenerate ? 1 : 0.5)
                Button { showsCSVExport = true } label: {
                    Text(verbatim: "CSV")
                        .font(.headline)
                        .foregroundStyle(ConstantsAppColors.accent)
                        .frame(width: 104, height: 52)
                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Texts_Common.csvExport)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var canGenerate: Bool {
        viewModel.isPeriodAvailable(viewModel.selectedPeriod) && !viewModel.isLoadingAvailability
    }

    private var generateTitle: String {
        guard viewModel.kind == .doctor else {
            return String(format: Texts_Common.reportGeneratePagesFormat, ReportPageCount.text(1, isUpperLimit: false))
        }
        let chosen = offeredSections.map(\.section).filter { viewModel.sections.contains($0) }
        let count = ReportPageCount.total(GlucoseReportSections(chosen), period: viewModel.selectedPeriod, paperSize: viewModel.paperSize)
        return String(format: Texts_Common.reportGeneratePagesFormat,
                      ReportPageCount.text(count, isUpperLimit: chosen.contains { ReportPageCount.dependsOnReadings($0) }))
    }
}

/// How many pages the chosen sections take, counted before the report exists.
enum ReportPageCount {
    /// The pages of these sections with the summary, if every day of the period has readings.
    static func total(_ sections: GlucoseReportSections, period: GlucoseReportPeriod, paperSize: GlucoseReportPaperSize) -> Int {
        GlucoseReportPage.plan(sections: sections, paperSize: paperSize, hasReadings: true,
                               chartDayCount: min(period.rawValue, GlucoseReportDetail.maximumChartDays),
                               logDayCount: period.rawValue, hasInsulinDelivery: true).count
    }

    static func of(_ section: GlucoseReportSections, period: GlucoseReportPeriod, paperSize: GlucoseReportPaperSize) -> Int {
        total(section, period: period, paperSize: paperSize) - total([], period: period, paperSize: paperSize)
    }

    /// Days without readings take no room, and a loop's page needs enough of its data, so these can be shorter.
    static func dependsOnReadings(_ section: GlucoseReportSections) -> Bool {
        !section.isDisjoint(with: [.everyDay, .dataTables, .insulinDelivery])
    }

    static func text(_ count: Int, isUpperLimit: Bool) -> String {
        String(format: isUpperLimit ? Texts_Common.reportUpToPagesFormat : Texts_Common.reportPagesFormat, count)
    }
}

/// A page of the report in small: what kind of picture it holds, not its figures.
private struct ReportPageThumbnail: View {
    enum Page: Hashable {
        case summary, lastSevenDays, dailySummary, patterns, everyDay, dataTables, insulinDelivery, personal
    }

    let page: Page

    private static let size = CGSize(width: 100, height: 141)

    private var title: String {
        switch page {
        case .summary: return Texts_Common.reportPageSummary
        case .lastSevenDays: return Texts_Common.reportPageSevenDays
        case .dailySummary: return Texts_Common.reportPageDays
        case .patterns: return Texts_Common.reportPagePatterns
        case .everyDay: return Texts_Common.reportPageEveryDay
        case .dataTables: return Texts_Common.reportPageTables
        case .insulinDelivery: return Texts_Common.reportPageLoop
        case .personal: return Texts_Common.reportPagePersonal
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                draw(in: &context, size: size)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(.separator), lineWidth: 0.5))
            Text(title)
                .font(.caption2)
                .foregroundStyle(Color(.colorSecondary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: Self.size.width)
        }
    }

    // The colours of the printed page, in both themes.
    private static let green = Color(red: 0.13, green: 0.64, blue: 0.29)
    private static let amber = Color(red: 0.79, green: 0.54, blue: 0)
    private static let red = Color(red: 0.84, green: 0.19, blue: 0.19)
    private static let gray = Color(white: 0.9)

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color) {
            context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: min(2, height / 2)), with: .color(color))
        }
        func wave(_ frame: CGRect, phase: CGFloat, color: Color) {
            var path = Path()
            for step in 0...24 {
                let share = CGFloat(step) / 24
                let height = sin(share * .pi * 4 + phase) * 0.32 + sin(share * .pi * 9 + phase) * 0.14
                let point = CGPoint(x: frame.minX + frame.width * share, y: frame.midY - frame.height * height)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(color), lineWidth: 1.2)
        }

        bar(8, 9, 42, 5, Color(white: 0.15))
        bar(8, 17, 26, 3, Color(white: 0.7))
        let inner = size.width - 16
        switch page {
        case .summary, .personal:
            bar(8, 27, inner * 0.06, 7, Self.red)
            bar(8 + inner * 0.07, 27, inner * 0.76, 7, Self.green)
            bar(8 + inner * 0.84, 27, inner * 0.16, 7, Self.amber)
            bar(8, 41, inner, page == .personal ? 30 : 48, Color(white: 0.96))
            bar(8, page == .personal ? 51 : 58, inner, 13, Self.green.opacity(0.2))
            wave(CGRect(x: 8, y: page == .personal ? 43 : 46, width: inner, height: page == .personal ? 26 : 38), phase: 0, color: Self.green)
            let top: CGFloat = page == .personal ? 78 : 96
            for column in 0..<3 { bar(8 + CGFloat(column) * (inner / 3 + 1), top, inner / 3 - 3, 16, Self.gray) }
            for line in 0..<(page == .personal ? 4 : 2) { bar(8, top + 23 + CGFloat(line) * 7, inner * (line.isMultiple(of: 2) ? 0.85 : 0.65), 3, Self.gray) }
        case .lastSevenDays, .everyDay:
            let rows = page == .lastSevenDays ? 7 : 6, columns = page == .lastSevenDays ? 1 : 3
            let width = inner / CGFloat(columns), height = (size.height - 36) / CGFloat(rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let label: CGFloat = columns == 1 ? 13 : 0
                    let frame = CGRect(x: 8 + CGFloat(column) * width + label, y: 27 + CGFloat(row) * height, width: width - label - (columns == 1 ? 0 : 4), height: height - 4)
                    if label > 0 { bar(8, frame.midY - 2, 9, 3, Color(white: 0.5)) }
                    bar(frame.minX, frame.minY, frame.width, frame.height, Self.green.opacity(0.1))
                    wave(frame, phase: CGFloat(row * 2 + column), color: Self.green)
                }
            }
        case .dailySummary:
            for day in 0..<14 {
                let height = 24 + CGFloat((day * 7) % 11)
                bar(8 + CGFloat(day) * inner / 14, 66 - height, inner / 14 - 1.5, height, Self.green)
            }
            for line in 0..<8 { bar(8, 74 + CGFloat(line) * 7.5, inner, 4.5, Self.gray) }
        case .patterns:
            bar(8, 27, inner, 46, Color(white: 0.96))
            for day in 0..<8 {
                let y = 30 + CGFloat(day) * 5.3
                bar(12 + CGFloat((day * 13) % 60), y, 10 + CGFloat((day * 5) % 9), 3, day.isMultiple(of: 4) ? Self.red : Self.amber)
            }
            for line in 0..<7 { bar(8, 82 + CGFloat(line) * 7.5, inner * (line.isMultiple(of: 3) ? 0.6 : 0.95), 4, Self.gray) }
        case .dataTables:
            for row in 0..<12 {
                for column in 0..<5 {
                    bar(8 + CGFloat(column) * inner / 5, 27 + CGFloat(row) * 9, inner / 5 - 3, 5, row == 0 ? Color(white: 0.6) : Self.gray)
                }
            }
        case .insulinDelivery:
            for row in 0..<3 {
                let frame = CGRect(x: 8, y: 27 + CGFloat(row) * 36, width: inner, height: 31)
                bar(frame.minX, frame.minY, frame.width, frame.height, Color(white: 0.96))
                wave(frame, phase: CGFloat(row) * 1.7, color: row == 0 ? Self.green : (row == 1 ? Color.blue : Self.amber))
            }
        }
    }
}

/// What the report holds and where its figures come from, behind the question mark.
private struct ReportExplanationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text(Texts_Common.reportSectionsFooter)
                Text(Texts_Common.reportPeriodFooter)
                Text(Texts_Common.reportPatientFooter)
                Text(Texts_Common.reportPasswordFooter)
                Text(Texts_Common.reportWhereItGoes)
            }
            .navigationTitle(Texts_Common.reportExplain)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(Texts_Common.Ok) { dismiss() }
                }
            }
        }
    }
}

/// Name, paper, language and password. All but the password are remembered.
private struct ReportDetailsView: View {
    @ObservedObject var viewModel: GenerateReportViewModel

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ReportTextFieldEditView(
                        title: Texts_Common.reportPatientName,
                        placeholder: Texts_Common.reportPatientNamePlaceholder,
                        text: $viewModel.patientName,
                        capitalization: .words
                    )
                } label: {
                    ReportSettingRow(title: Texts_Common.reportPatientName, value: viewModel.patientName, placeholder: Texts_Common.reportNotSet)
                }

                NavigationLink {
                    ReportTextFieldEditView(
                        title: Texts_Common.reportPatientID,
                        placeholder: Texts_Common.reportPatientIDPlaceholder,
                        text: $viewModel.patientID,
                        capitalization: .characters
                    )
                } label: {
                    ReportSettingRow(title: Texts_Common.reportPatientID, value: viewModel.patientID, placeholder: Texts_Common.reportNotSet)
                }
            } header: {
                Text(Texts_Common.reportPatientSection)
            } footer: {
                Text(Texts_Common.reportPatientFooter)
            }

            Section {
                Picker(Texts_Common.reportPaperSize, selection: $viewModel.paperSize) {
                    ForEach(GlucoseReportPaperSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                Picker(Texts_Common.reportLanguage, selection: $viewModel.language) {
                    ForEach(GlucoseReportLanguage.allCases) { language in
                        Text(language.title).tag(language)
                    }
                }
            }

            Section {
                NavigationLink {
                    ReportPasswordEditView(password: $viewModel.passwordToOpen)
                } label: {
                    ReportSettingRow(title: Texts_Common.reportPasswordToOpen, value: viewModel.passwordToOpen, placeholder: Texts_Common.reportNone, isPassword: true)
                }
            } footer: {
                Label(viewModel.hasPasswordToOpen ? Texts_Common.reportWillBePasswordProtected : Texts_Common.reportWillNotBePasswordProtected,
                      systemImage: viewModel.hasPasswordToOpen ? "lock.fill" : "lock.slash")
            }
        }
        .ipadReadableContentWidth(760)
        .navigationTitle(Texts_Common.reportDetails)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReportSettingRow: View {
    let title: String
    let value: String
    var placeholder: String?
    var isPassword = false

    var body: some View {
        HStack {
            Text(title)
                .foregroundStyle(.primary)
            Spacer()
            Text(displayValue)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.trailing)
        }
    }

    private var displayValue: String {
        guard !value.isEmpty else {
            return placeholder ?? ""
        }

        guard isPassword else {
            return value
        }

        return String(repeating: "•", count: min(max(value.count, 6), 12))
    }
}

private struct ReportTextFieldEditView: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let capitalization: TextInputAutocapitalization

    var body: some View {
        Form {
            Section {
                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(capitalization)
                    .autocorrectionDisabled()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Also opened from the finished report.
struct ReportPasswordEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var password: String
    @State private var passwordEntry: String
    @State private var confirmationEntry: String

    init(password: Binding<String>) {
        _password = password
        _passwordEntry = State(initialValue: password.wrappedValue)
        _confirmationEntry = State(initialValue: password.wrappedValue)
    }

    var body: some View {
        Form {
            Section {
                SecureField(Texts_Common.reportPasswordFieldPlaceholder, text: $passwordEntry)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField(Texts_Common.reportPasswordConfirmationPlaceholder, text: $confirmationEntry)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text(Texts_Common.reportPasswordFooter)
            }
        }
        .navigationTitle(Texts_Common.reportPasswordToOpen)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(Texts_Common.Ok) {
                    password = passwordEntry.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }
                .tint(ConstantsAppColors.toolbarAction)
                .disabled(!passwordIsValid)
            }
        }
    }

    private var passwordIsValid: Bool {
        let trimmedPassword = passwordEntry.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedConfirmation = confirmationEntry.trimmingCharacters(in: .whitespacesAndNewlines)
        // Two empty fields take away a password that was set.
        return trimmedPassword == trimmedConfirmation && !(trimmedPassword.isEmpty && password.isEmpty)
    }
}

/// Picks the days and shares their readings and treatments as CSV files.
private struct GlucoseCSVExportView: View {
    let statisticsManager: StatisticsManager

    @State private var firstDay = Calendar.current.date(byAdding: .day, value: -13, to: Date()) ?? Date()
    @State private var lastDay = Date()
    @State private var isExporting = false
    @State private var shareItem: GlucoseCSVShareItem?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                DatePicker(Texts_Common.csvFrom, selection: $firstDay, in: ...lastDay, displayedComponents: .date)
                DatePicker(Texts_Common.csvTo, selection: $lastDay, in: firstDay...Date(), displayedComponents: .date)
            } footer: {
                Text(Texts_Common.csvFooter)
            }

            Section {
                Button(action: export) {
                    HStack {
                        Text(Texts_Common.csvExport)
                        Spacer()
                        if isExporting {
                            ProgressView()
                        }
                    }
                }
                .disabled(isExporting)
            }
        }
        .ipadReadableContentWidth(760)
        .navigationTitle(Texts_Common.csvExport)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareItem) { item in
            GlucoseCSVShareSheet(files: item.files)
        }
        .alert(Texts_Common.csvExport, isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func export() {
        guard !isExporting else { return }
        isExporting = true

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: firstDay)
        let lastDayStart = calendar.startOfDay(for: lastDay)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDayStart) ?? lastDay
        let builder = GlucoseCSVBuilder(
            usesMgDl: UserDefaults.standard.bloodGlucoseUnitIsMgDl,
            format: .forLocale(.current)
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("csv-export", isDirectory: true)

        Task {
            do {
                let files = try await statisticsManager.exportCSV(from: start, to: end, builder: builder, directory: directory)
                if files.isEmpty {
                    message = Texts_Common.csvNoData
                } else {
                    shareItem = GlucoseCSVShareItem(files: files)
                }
            } catch {
                message = error.localizedDescription
            }
            isExporting = false
        }
    }
}

private struct GlucoseCSVShareItem: Identifiable {
    let id = UUID()
    let files: [URL]
}

private struct GlucoseCSVShareSheet: UIViewControllerRepresentable {
    let files: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
