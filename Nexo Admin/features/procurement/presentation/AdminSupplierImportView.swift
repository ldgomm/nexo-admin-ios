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
                Button("Save CSV template") {
                    export(AdminSupplierImportCSV.template, as: "supplier-template")
                }
            } footer: {
                Text("Use a UTF-8 file with up to 200 suppliers and 256 KiB. A legal name is required. Commas and semicolons are supported.")
            }

            if operation != nil {
                Section {
                    ProgressView("Checking supplier rows…")
                    Button("Cancel preview") { reset() }
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            if let report {
                Section("Preview") {
                    LabeledContent("Source file", value: sourceName)
                    LabeledContent("Clear at preview", value: String(report.clearCount))
                    LabeledContent("Need review", value: String(report.rows.count - report.clearCount))
                    Button("Save row report") {
                        do {
                            guard try viewModel.supplierImportOrigin() == origin else { throw APICommandError.contextChanged }
                            export(report.csv, as: "supplier-preview-" + report.sourceSHA256.prefix(12))
                        } catch { reset(); errorMessage = error.userFriendlyMessage }
                    }
                }
                Section("Source rows") {
                    ForEach(report.rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Line \(row.line) · \(row.name)").font(.headline)
                            if row.findings.isEmpty { Text("Clear at preview") }
                            ForEach(row.findings, id: \.rawValue) { Text($0.title) }
                            if row.matches > 0 { Text("Matching directory entries: \(row.matches)") }
                        }
                    }
                }
            }
        }
        .navigationTitle("Preview supplier CSV")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText]) { selection in
            do { start(try selection.get()) }
            catch { showFileError(error) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText,
                      defaultFilename: exportName) { outcome in
            if case .failure(let error) = outcome { showFileError(error) }
        }
        .onDisappear { reset() }
        .onChange(of: phase) { _, next in
            if next == .background { reset() }
        }
    }

    private func reset() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        report = nil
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
        let id = UUID()
        generation = id
        report = nil
        errorMessage = nil
        operation = Task {
            defer { if generation == id { operation = nil } }
            do {
                guard try viewModel.supplierImportOrigin() == selected else { throw APICommandError.contextChanged }
                let bytes = try await Self.readFile(url)
                let result = try await viewModel.previewSupplierCSV(bytes, origin: selected)
                try Task.checkCancellation()
                guard generation == id, try viewModel.supplierImportOrigin() == selected else { return }
                sourceName = url.lastPathComponent
                report = result
            } catch {
                if generation == id && !Task.isCancelled {
                    errorMessage = (error as? SupplierImportFileError)?.errorDescription ?? error.userFriendlyMessage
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
