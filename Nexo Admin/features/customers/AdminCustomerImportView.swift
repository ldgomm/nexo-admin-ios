import Foundation
import SwiftUI
import UniformTypeIdentifiers

private struct CustomerImportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let bytes: Data
    init(_ text: String) { bytes=Data(text.utf8) }
    init(configuration: ReadConfiguration) throws {
        guard let bytes=configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes=bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:bytes) }
}

struct AdminCustomerImportView: View {
    let client: AdminCustomerDirectoryClient
    let origin: APICommandContext
    let allowed: Bool
    let onRegistered: () -> Void
    @StateObject private var model = AdminCustomerImportModel()
    @State private var picking=false
    @State private var exporting=false
    @State private var confirming=false
    @State private var document: CustomerImportDocument?
    @State private var exportName="customer-template"
    @State private var fileMessage: String?

    var body: some View {
        List {
            Section("CSV file") {
                Text("Include displayName, identificationType and identificationNumber. Email is optional. Use up to 200 rows in a UTF-8 file.")
                Text("Use cedula, ruc, passport, foreign or unknown for identificationType. Keep leading zeros in identification numbers.")
                    .font(.footnote)
                Button("Save template") { save(AdminCustomerImportFile.header,name:"customer-template") }
                Button("Choose CSV to preview") { fileMessage=nil; picking=true }
                    .disabled(!allowed || model.saving)
            }
            if model.loading { ProgressView("Checking file") }
            if model.saving { ProgressView("Registering customers") }
            if let text=model.message { Text(text) }
            if let text=fileMessage { Text(text) }
            if let report=model.report {
                Section("Review") {
                    switch report.state {
                    case .ready:
                        Text("\(report.rows.count) customer records are ready to register.")
                        if model.ambiguous { Button("Retry the same registration") { Task { await register() } }.disabled(model.saving) }
                        else { Button("Register all customers") { confirming=true }.disabled(model.saving || !allowed) }
                    case .blocked:
                        let count=report.rows.filter { !$0.issues.isEmpty }.count
                        Text("\(count) of \(report.rows.count) rows need attention. Correct the file and preview it again.")
                    case .registered, .reversed:
                        Text(report.state == .registered ? "\(report.rows.count) customer records are registered." : "This import has been reversed.")
                        NavigationLink(report.state == .registered ? "Review import reversal" : "View reversal receipt") {
                            AdminCustomerReversalView(client:client,origin:origin,source:report,allowed:allowed) { receipt in
                                model.acceptReversal(receipt)
                                if report.state == .registered { onRegistered() }
                            }
                        }
                        LabeledContent("Batch",value:report.batchId.uuidString.lowercased()).textSelection(.enabled)
                    }
                    Button("Save row report") {
                        do { try client.matchContext(origin); save(report.csv,name:"customer-import-"+String(report.sourceSHA256.prefix(12))) }
                        catch { fileMessage="Access changed. Reopen the customer directory." }
                    }
                }
                Section("Source rows") {
                    ForEach(report.rows) { row in
                        VStack(alignment:.leading,spacing:5) {
                            Text("Line \(row.line)").font(.headline)
                            if let ref=row.customer { Text(ref).textSelection(.enabled) }
                            else if row.issues.isEmpty { Text("Clear at preview") }
                            ForEach(row.issues,id:\.self) { Text($0.title) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Import customers")
        .fileImporter(isPresented:$picking,allowedContentTypes:[.commaSeparatedText,.plainText]) { outcome in
            guard case .success(let url)=outcome else {
                if case .failure(let e)=outcome, (e as NSError).code != NSUserCancelledError { fileMessage="Could not open the selected file." }
                return
            }
            fileMessage=nil
            Task { await model.preview(allowed:allowed,origin:origin,load:{ try await Self.read(url) }) { try await client.previewImport($0,origin:$1) } }
        }
        .fileExporter(isPresented:$exporting,document:document,contentType:.commaSeparatedText,defaultFilename:exportName) { result in
            if case .failure(let error)=result, (error as NSError).code != NSUserCancelledError { fileMessage="Could not save the CSV." }
        }
        .confirmationDialog("Register every customer in this file?",isPresented:$confirming,titleVisibility:.visible) {
            Button("Confirm registration") { Task { await register() } }
            Button("Cancel",role:.cancel) {}
        } message: { Text("The complete file will be checked again before any customer is registered.") }
    }

    private func save(_ text:String,name:String) { document=CustomerImportDocument(text); exportName=name; exporting=true }
    private func register() async {
        await model.register(confirmed:true,allowed:allowed,origin:origin) { try await client.registerImport($0,review:$1,origin:$2) }
        if model.report?.state == .registered { onRegistered() }
    }
    private nonisolated static func read(_ url: URL) async throws -> Data {
        let access=url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle=try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var bytes=Data()
        while bytes.count <= AdminCustomerImportFile.maxBytes {
            try Task.checkCancellation()
            let n=min(32*1024,AdminCustomerImportFile.maxBytes+1-bytes.count)
            guard let chunk=try handle.read(upToCount:n), !chunk.isEmpty else { return bytes }
            bytes.append(chunk)
        }
        throw CustomerImportFailure.rejected("CUSTOMER_IMPORT_SIZE")
    }
}
