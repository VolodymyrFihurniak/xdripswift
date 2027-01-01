//
//  ReportPreviewView.swift
//  xdrip
//
//  Created by Paul Plant on 21/7/26.
//  Copyright © 2026 Johan Degraeve. All rights reserved.
//

import PDFKit
import SwiftUI
import UIKit

/// The finished report: its pages, the file, and what to do with it.
struct GlucoseReportPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let report: GlucoseReport
    /// The password of the setup screen; it is put on the copy that is shared.
    @Binding var password: String
    @State private var page = 1
    @State private var pageCount = 0
    @State private var isEditingPassword = false
    @State private var shareItem: ReportShareItem?
    @State private var isPreparingProtectedShare = false
    @State private var shareErrorMessage: String?

    private var trimmedPassword: String? {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                previewCard
                fileCard
                actions
            }
            .frame(maxWidth: 760)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Texts_Common.reportReadyTitle)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .tint(ConstantsAppColors.toolbarNeutralAction)
                    .accessibilityLabel(Texts_Common.close)
            }
        }
        .onAppear {
            if pageCount == 0 { pageCount = PDFDocument(url: report.pdfURL)?.pageCount ?? 0 }
        }
        .overlay {
            if isPreparingProtectedShare {
                ZStack {
                    Color.black.opacity(0.25)
                        .ignoresSafeArea()
                    ProgressView()
                        .controlSize(.large)
                        .padding(18)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .alert(Texts_Common.reportUnableToPrepareTitle, isPresented: Binding(
            get: { shareErrorMessage != nil },
            set: { if !$0 { shareErrorMessage = nil } }
        )) {
            Button(Texts_Common.Ok, role: .cancel) {}
        } message: {
            Text(shareErrorMessage ?? "")
        }
        .sheet(item: $shareItem) { item in
            ReportShareSheet(url: item.url)
        }
        .sheet(isPresented: $isEditingPassword) {
            NavigationStack {
                ReportPasswordEditView(password: $password)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(Texts_Common.Cancel) { isEditingPassword = false }
                        }
                    }
            }
        }
    }

    // MARK: cards

    private var previewCard: some View {
        VStack(spacing: 10) {
            PDFKitReportView(url: report.pdfURL, page: $page)
                .frame(height: 380)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                if pageCount > 0 {
                    Text(String(format: Texts_Common.reportPageOfFormat, page, pageCount))
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                        .monospacedDigit()
                }
                Spacer(minLength: 8)
                NavigationLink {
                    PDFKitReportView(url: report.pdfURL)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(documentTitle)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label(Texts_Common.reportFullScreen, systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.medium))
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(ConstantsAppColors.urgent)
                    .frame(width: 40, height: 40)
                    .background(ConstantsAppColors.urgent.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.pdfURL.lastPathComponent)
                        .font(.headline)
                        .foregroundStyle(Color(.colorPrimary))
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text([ReportPageCount.text(pageCount, isUpperLimit: false), report.configuration.paperSize.title,
                          report.configuration.language.title].joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(Color(.colorSecondary))
                }
                Spacer(minLength: 0)
            }
            Divider()
            Label(trimmedPassword == nil ? Texts_Common.reportAnyoneCanOpen : Texts_Common.reportSharedWithPassword,
                  systemImage: trimmedPassword == nil ? "exclamationmark.triangle" : "lock.fill")
                .font(.footnote)
                .foregroundStyle(trimmedPassword == nil ? ConstantsAppColors.caution : ConstantsAppColors.normal)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button { prepareShare() } label: {
                Text(Texts_Common.reportShare)
                    .font(.headline)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(ConstantsAppColors.navigationTint, in: Capsule())
                    .contentShape(Capsule())
            }
            .disabled(isPreparingProtectedShare)
            HStack(spacing: 12) {
                // The share sheet of an iPad has its own Print, and the print panel would need a place to point at.
                if UIPrintInteractionController.isPrintingAvailable, UIDevice.current.userInterfaceIdiom == .phone {
                    secondaryButton(Texts_Common.reportPrint, action: printReport)
                }
                secondaryButton(trimmedPassword == nil ? Texts_Common.reportAddPassword : Texts_Common.reportChangePassword) { isEditingPassword = true }
            }
            Button(Texts_Common.reportChangeSections) { dismiss() }
                .font(.subheadline)
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .tint(ConstantsAppColors.accent)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ConstantsAppColors.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .contentShape(Capsule())
        }
    }

    private func printReport() {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = report.pdfURL.deletingPathExtension().lastPathComponent
        controller.printInfo = info
        controller.printingItem = report.pdfURL
        controller.present(animated: true, completionHandler: nil)
    }

    private func prepareShare() {
        guard let password = trimmedPassword else {
            shareItem = ReportShareItem(url: report.pdfURL)
            return
        }

        guard !isPreparingProtectedShare else { return }

        isPreparingProtectedShare = true
        shareErrorMessage = nil

        Task {
            do {
                let protectedURL = try await ReportPDFProtector.passwordProtectedCopy(of: report.pdfURL, password: password)
                shareItem = ReportShareItem(url: protectedURL)
            } catch {
                shareErrorMessage = error.localizedDescription
            }

            isPreparingProtectedShare = false
        }
    }

    private var documentTitle: String {
        let periodTitle = String(format: Texts_Common.reportPeriodTitleFormat, report.configuration.period.rawValue)
        let patientName = report.configuration.patientName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !patientName.isEmpty else {
            return periodTitle
        }

        return String(format: Texts_Common.reportPatientPeriodTitleFormat, patientName, periodTitle)
    }
}

/// The PDF: all pages below each other, or one page at a time that turns sideways when `page` is given.
private struct PDFKitReportView: UIViewRepresentable {
    let url: URL
    var page: Binding<Int>?

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.backgroundColor = page == nil ? .systemGroupedBackground : .secondarySystemGroupedBackground
        if page == nil {
            pdfView.displayMode = .singlePageContinuous
            pdfView.displayDirection = .vertical
            pdfView.pageBreakMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        } else {
            pdfView.displayMode = .singlePage
            pdfView.displayDirection = .horizontal
            pdfView.usePageViewController(true)
            context.coordinator.follow(pdfView)
        }
        pdfView.document = PDFDocument(url: url)
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.page = page
        if pdfView.document?.documentURL != url {
            pdfView.document = PDFDocument(url: url)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(page: page) }

    /// Tells the screen which page is showing.
    @MainActor final class Coordinator: NSObject {
        var page: Binding<Int>?

        init(page: Binding<Int>?) {
            self.page = page
        }

        func follow(_ pdfView: PDFView) {
            NotificationCenter.default.addObserver(self, selector: #selector(pageChanged(_:)), name: .PDFViewPageChanged, object: pdfView)
        }

        @objc private func pageChanged(_ notification: Notification) {
            guard let pdfView = notification.object as? PDFView, let document = pdfView.document, let current = pdfView.currentPage else { return }
            let number = document.index(for: current) + 1
            // Not during a view update: the first page is announced while the view is being made.
            Task { @MainActor [weak self] in
                guard let page = self?.page, page.wrappedValue != number else { return }
                page.wrappedValue = number
            }
        }
    }
}

private struct ReportShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ReportShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private enum ReportPDFProtectionError: LocalizedError {
    case unableToOpenPDF
    case unableToWriteProtectedPDF

    var errorDescription: String? {
        switch self {
        case .unableToOpenPDF:
            return Texts_Common.reportPasswordProtectionOpenError
        case .unableToWriteProtectedPDF:
            return Texts_Common.reportPasswordProtectionWriteError
        }
    }
}

private enum ReportPDFProtector {
    static func passwordProtectedCopy(of sourceURL: URL, password: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: sourceURL) else {
                throw ReportPDFProtectionError.unableToOpenPDF
            }

            let protectedURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent + "_Protected_\(UUID().uuidString)")
                .appendingPathExtension("pdf")

            let options: [PDFDocumentWriteOption: Any] = [
                .userPasswordOption: password,
                .ownerPasswordOption: password
            ]

            guard document.write(to: protectedURL, withOptions: options) else {
                throw ReportPDFProtectionError.unableToWriteProtectedPDF
            }

            return protectedURL
        }.value
    }
}
