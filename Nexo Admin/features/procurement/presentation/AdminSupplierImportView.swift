import Foundation
import SwiftUI
import UniformTypeIdentifiers

private struct SupplierImportCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let content: Data

    init(_ text: String) { content = Data(text.utf8) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        content = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: content)
    }
}

struct AdminSupplierImportView: View {
    @ObservedObject var viewModel: AdminSupplierViewModel
    @Environment(\.scenePhase) private var phase
    @State private var picking = false
    @State private var confirmingRegistration = false
    @State private var confirmingReversal = false
    @State private var reversal: SupplierImportReversalPlan?
    @State private var reversalOperation: SupplierImportReversalOperation?
    @State private var selectedReceipt: SupplierImportReceipt?
    @State private var sourceBytes: Data?
    @State private var isRegistering = false
    @State private var exporting = false
    @State private var document = SupplierImportCSVDocument("")
    @State private var exportName = "supplier-template"
    @State private var origin: APICommandContext?
    @State private var report: SupplierImportReport?
    @State private var sourceName = ""
    @State private var errorMessage: String?
    @State private var operation: Task<Void, Never>?
    @State private var generation = UUID()

    var body: some View {
        List {
            Section {
                Button("Choose CSV file") {
                    do {
                        let current = try viewModel.supplierImportOrigin()
                        if origin != current { reset() }
                        origin = current
                        picking = true
                    } catch { reset(); errorMessage = error.userFriendlyMessage }
                }
                .disabled(isRegistering || reversalOperation == .apply)
                Button("Save CSV template") {
                    export(AdminSupplierImportCSV.template, as: "supplier-template")
                }
            } footer: {
                Text("Use a UTF-8 file with up to 200 suppliers and 256 KiB. A legal name is required. Commas and semicolons are supported.")
            }

            if operation != nil {
                Section {
                    if let reversalOperation {
                        ProgressView(reversalOperation == .apply ? "Reversing import…" : "Checking reversal eligibility…")
                    } else {
                        ProgressView(isRegistering ? "Registering suppliers…" : "Checking supplier rows…")
                    }
                    if !isRegistering && reversalOperation != .apply { Button("Cancel preview") { reset() } }
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            if report == nil, operation == nil, sourceBytes != nil {
                Button("Refresh preview") { refreshSource() }
            }
            if let report {
                Section("Preview") {
                    LabeledContent("Source file", value: sourceName)
                    LabeledContent("Clear at preview", value: String(report.clearCount))
                    LabeledContent("Need review", value: String(report.reviewCount))
                    LabeledContent("Already registered", value: String(report.registeredCount))
                    if report.reversedCount > 0 { LabeledContent("Reversed", value: String(report.reversedCount)) }
                    if viewModel.canManageStatus && report.registeredCount + report.reversedCount > 0 {
                        Button("Review import reversal") { runReversal(report, confirmed: nil) }
                            .disabled(operation != nil)
                    }
                    if report.clearCount > 0 {
                        Button("Register clear suppliers (\(report.clearCount))") { confirmingRegistration = true }
                            .disabled(operation != nil)
                    }
                    Button("Save row report") {
                        do {
                            guard try viewModel.supplierImportOrigin() == origin else { throw APICommandError.contextChanged }
                            export(report.csv, as: "supplier-preview-" + report.sourceSHA256.prefix(12))
                        } catch { reset(); errorMessage = error.userFriendlyMessage }
                    }
                }
                if let reversal { reversalSection(reversal, report: report) }
                Section("Source rows") {
                    ForEach(report.rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Line \(row.line) · \(row.name)").font(.headline)
                            if row.reversalId != nil { Text("Import reversed") }
                            if let receipt = row.registered {
                                Button("View registered supplier") { selectedReceipt = receipt }
                            } else if row.findings.isEmpty { Text("Clear at preview") }
                            ForEach(row.findings, id: \.rawValue) { Text($0.title) }
                            if row.matches > 0 { Text("Matching directory entries: \(row.matches)") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Import supplier CSV")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { selection in
            do { start(try selection.get()) }
            catch { showFileError(error) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: exportName) { outcome in
            if case .failure(let error) = outcome { showFileError(error) }
        }
        .sheet(item: $selectedReceipt) { receipt in
            NavigationStack {
                AdminSupplierDetailView(viewModel: viewModel, supplierId: receipt.supplierId)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { selectedReceipt = nil }
                        }
                    }
            }
        }
        .confirmationDialog("Register the clear suppliers?", isPresented: $confirmingRegistration, titleVisibility: .visible) {
            if let report {
                Button(report.clearCount == 1 ? "Register 1 supplier" : "Register \(report.clearCount) suppliers") { apply(report) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each clear row is registered individually. You can reopen this file to check receipts and continue after an interruption.")
        }
        .onDisappear { reset() }
        .onChange(of: phase) { _, next in
            if next == .background { reset() }
        }
    }

    private func reversalSection(_ reversal: SupplierImportReversalPlan, report: SupplierImportReport) -> some View {
        Section("Reversal review") {
            LabeledContent("Eligible", value: String(reversal.eligibleCount))
            LabeledContent("Protected", value: String(reversal.protectedCount))
            ForEach(reversal.rows, id: \.source.line) { row in
                Text("Line \(row.source.line) · \(row.state.description)")
            }
            if reversal.eligibleCount > 0 {
                Button("Reverse eligible rows", role: .destructive) { confirmingReversal = true }
                    .disabled(operation != nil)
                    .confirmationDialog("Reverse the reviewed rows?", isPresented: $confirmingReversal, titleVisibility: .visible) {
                        Button(reversal.eligibleCount == 1 ? "Reverse 1 supplier" : "Reverse \(reversal.eligibleCount) suppliers", role: .destructive) {
                            runReversal(report, confirmed: reversal)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Each eligible supplier will become inactive. Its registration and purchase history are kept. You can reopen this CSV to resume.")
                    }
            }
            Button("Save reversal report") {
                do {
                    guard try viewModel.supplierImportOrigin() == reversal.origin else { throw APICommandError.contextChanged }
                    export(reversal.csv, as: "supplier-reversal-" + reversal.sourceSHA256.prefix(12))
                } catch { reset(); errorMessage = error.userFriendlyMessage }
            }
        }
    }

    private func reset() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        report = nil
        sourceBytes = nil
        isRegistering = false
        confirmingRegistration = false
        confirmingReversal = false
        reversal = nil
        reversalOperation = nil
        selectedReceipt = nil
        document = SupplierImportCSVDocument("")
        sourceName = ""
        errorMessage = nil
        origin = nil
    }

    private func showFileError(_ error: Error) {
        let detail = error as NSError
        if detail.domain != NSCocoaErrorDomain || detail.code != NSUserCancelledError {
            errorMessage = error.localizedDescription
        }
    }

    private func export(_ text: String, as name: String) {
        document = SupplierImportCSVDocument(text)
        exportName = name
        exporting = true
    }

    private func start(_ url: URL) {
        guard let selected = origin else {
            errorMessage = "The session changed while the file was open. Choose the file again."
            return
        }
        operation?.cancel()
        reversal = nil
        reversalOperation = nil
        sourceBytes = nil
        let id = UUID()
        generation = id
        report = nil
        errorMessage = nil
        operation = Task {
            defer { if generation == id { operation = nil } }
            do {
                guard try viewModel.supplierImportOrigin() == selected else { throw APICommandError.contextChanged }
                let bytes = try await Self.readFile(url)
                try Task.checkCancellation()
                guard generation == id else { return }
                sourceBytes = bytes
                sourceName = url.lastPathComponent
                let result = try await viewModel.previewSupplierCSV(bytes, origin: selected)
                try Task.checkCancellation()
                guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                report = result
            } catch {
                if generation == id && !Task.isCancelled {
                    errorMessage = (error as? SupplierImportFileError)?.errorDescription ?? error.userFriendlyMessage
                }
            }
        }
    }

    private func runReversal(_ snapshot: SupplierImportReport, confirmed: SupplierImportReversalPlan?) {
        guard operation == nil, let selected = origin, let data = sourceBytes, viewModel.canManageStatus else { return }
        let id = generation
        errorMessage = nil
        reversal = nil
        reversalOperation = confirmed == nil ? .preview : .apply
        operation = Task {
            defer { if generation == id { reversalOperation = nil; operation = nil } }
            do {
                let checked: SupplierImportReversalPlan
                if let confirmed {
                    checked = try await viewModel.reverseSupplierImport(confirmed, origin: selected)
                    let refreshed = try await viewModel.previewSupplierCSV(data, origin: selected)
                    try Task.checkCancellation()
                    guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                    report = refreshed
                } else {
                    checked = try await viewModel.previewSupplierImportReversal(snapshot, origin: selected)
                }
                try Task.checkCancellation()
                guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                reversal = checked
            } catch {
                if generation == id && !Task.isCancelled {
                    report = nil
                    if let stopped = error as? AdminSupplierImportReversal.InterruptedRow {
                        errorMessage = stopped.localizedDescription
                    } else {
                        errorMessage = "Could not complete the reversal review. Refresh the preview to check the current receipts."
                    }
                }
            }
        }
    }

    private func refreshSource() {
        guard operation == nil, let data = sourceBytes, let selected = origin else { return }
        let id = generation
        errorMessage = nil
        operation = Task {
            defer { if generation == id { operation = nil } }
            do {
                let fresh = try await viewModel.previewSupplierCSV(data, origin: selected)
                try Task.checkCancellation()
                guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                report = fresh
            } catch { if generation == id && !Task.isCancelled { errorMessage = error.userFriendlyMessage } }
        }
    }

    private func apply(_ preview: SupplierImportReport) {
        guard operation == nil, let selected = origin, preview.clearCount > 0 else { return }
        let id = generation
        errorMessage = nil
        isRegistering = true
        reversal = nil
        report = nil
        operation = Task {
            defer { if generation == id { operation = nil; isRegistering = false } }
            do {
                let fresh = try await viewModel.registerClearSupplierRows(preview, origin: selected)
                try Task.checkCancellation()
                guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                report = fresh
            } catch {
                if generation == id && !Task.isCancelled {
                    errorMessage = error.userFriendlyMessage + " Refresh the preview to see which rows were registered."
                }
            }
        }
    }

    private nonisolated static func readFile(_ url: URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        while bytes.count <= AdminSupplierImportCSV.maxBytes {
            try Task.checkCancellation()
            let count = min(32 * 1024, AdminSupplierImportCSV.maxBytes + 1 - bytes.count)
            guard let chunk = try handle.read(upToCount: count), !chunk.isEmpty else { return bytes }
            bytes.append(chunk)
        }
        throw SupplierImportFileError.size
    }
}
