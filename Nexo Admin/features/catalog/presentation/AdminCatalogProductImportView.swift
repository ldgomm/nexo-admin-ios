import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CatalogProductReviewModel: ObservableObject {
    @Published private(set) var result: CatalogProductReview?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var generation = UUID()
    private var session: String?

    func clear(_ text: String? = nil) {
        generation = UUID()
        result = nil
        busy = false
        session = nil
        message = text
    }

    func valid(_ context: String?) -> Bool {
        guard let session, context == session else {
            clear(AdminCatalogControlError.contextChanged.localizedDescription)
            return false
        }
        return true
    }

    func review(_ data: Data, organization: String, session: String, catalog: any AdminCatalogControlRepository,
                quantities: any AdminCatalogQuantityRepository) async {
        clear()
        let request = generation
        self.session = session
        busy = true
        defer { if request == generation { busy = false } }
        func checkSession() throws {
            try Task.checkCancellation()
            guard request == generation,
                  try catalog.context(organizationId: organization) == session,
                  try quantities.context(organizationId: organization) == session else {
                throw AdminCatalogControlError.contextChanged
            }
        }
        func snapshot() async throws -> CatalogProductSnapshot {
            var state = CatalogProductSnapshot(organization: organization)
            while !state.catalogDone {
                try checkSession()
                let page = try await catalog.read(organizationId: organization, item: nil, query: "", after: state.catalogCursor)
                try checkSession()
                try state.receive(page)
            }
            while !state.unitsDone {
                try checkSession()
                let page = try await quantities.read(organizationId: organization, mode: .units, query: "", after: state.unitCursor)
                try checkSession()
                try state.receive(page)
            }
            return state
        }
        do {
            try checkSession()
            let file = try CatalogProductCSV(data)
            let first = try await snapshot()
            let second = try await snapshot()
            guard first == second else { throw CatalogProductFileError.changed }
            try checkSession()
            result = try CatalogProductReview(file: file, snapshot: second)
        } catch {
            guard request == generation else { return }
            if let failure = error as? CatalogProductFileError { clear(failure.localizedDescription) }
            else if let failure = error as? AdminCatalogControlError { clear(failure.localizedDescription) }
            else if error is CancellationError { clear() }
            else { clear(CatalogProductFileError.incomplete.localizedDescription) }
        }
    }
}

private struct CatalogProductCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let content: Data
    init(_ content: Data) { self.content = content }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        content = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: content) }
}

struct AdminCatalogProductImportView: View {
    let repository: any AdminCatalogControlRepository
    let quantities: any AdminCatalogQuantityRepository
    let organizationId: String
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = CatalogProductReviewModel()
    @State private var choosing = false
    @State private var selectionContext: String?
    @State private var request: Task<Void, Never>?
    @State private var reading = false
    @State private var exporting = false
    @State private var document: CatalogProductCSVDocument?
    @State private var filename = ""
    @State private var errorsOnly = false
    @State private var notice: String?

    private var context: String? {
        guard let id = try? repository.context(organizationId: organizationId),
              id == (try? quantities.context(organizationId: organizationId)) else { return nil }
        return id
    }

    var body: some View {
        List {
            Section("Archivo de productos") {
                Text("Revisa los datos antes de importar. El archivo se procesa en este dispositivo y el catálogo sigue intacto.")
                Text(CatalogProductCSV.header).font(.body.monospaced()).textSelection(.enabled)
                Text("CSV en UTF-8, separado por comas. Hasta 500 filas y 256 KiB. Usa un punto para los decimales y códigos de unidad vigentes.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Guardar plantilla CSV") {
                    save(Data((CatalogProductCSV.header + "\r\n").utf8), as: "plantilla_productos")
                }
                Button("Elegir archivo CSV") {
                    clear()
                    guard let session = context else { model.clear(AdminCatalogControlError.contextChanged.localizedDescription); return }
                    selectionContext = session
                    choosing = true
                }
                .disabled(reading || model.busy)
                if reading || model.busy {
                    ProgressView(reading ? "Leyendo archivo…" : "Comparando productos y unidades…")
                    Button("Cancelar revisión", role: .cancel) { clear() }
                }
                if let message = model.message { Text(message).foregroundStyle(.red) }
                if let notice { Text(notice).font(.footnote) }
            }
            if let review = model.result {
                summary(review)
                Section("Filas del archivo") {
                    ForEach(errorsOnly ? review.flagged : review.rows) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Línea \(row.id)").font(.caption).foregroundStyle(.secondary)
                            if let name = row.name { Text(verbatim: name).font(.headline) }
                            if let sku = row.sku { Text(verbatim: sku).font(.subheadline.monospaced()) }
                            if let unit = row.unit, let price = row.price, let currency = row.currency {
                                Text(verbatim: "\(currency) \(price) · \(unit)").font(.subheadline)
                            }
                            if row.issues.isEmpty { Label("Sin alertas", systemImage: "checkmark.circle").foregroundStyle(.green) }
                            ForEach(row.issues, id: \.rawValue) { issue in
                                Label(issue.advice, systemImage: "exclamationmark.triangle").font(.callout)
                            }
                        }.privacySensitive()
                    }
                }
            }
        }
        .navigationTitle("Revisar productos")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .plainText]) { outcome in
            guard let session = selectionContext, session == context else { clear(); return }
            selectionContext = nil
            guard case let .success(url) = outcome else { model.clear(CatalogProductFileError.inaccessible.localizedDescription); return }
            load(url, session: session)
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .commaSeparatedText, defaultFilename: filename) { result in
            document = nil
            if case .failure = result { notice = "No se pudo guardar el CSV. Inténtalo de nuevo." }
        }
        .onDisappear { if !choosing && !exporting { clear() } }
        .onChange(of: organizationId) { _, _ in clear() }
        .onChange(of: phase) { _, value in
            if value == .background { clear() }
            else if value == .active, model.result != nil || model.busy { _ = model.valid(context) }
        }
    }

    private func summary(_ review: CatalogProductReview) -> some View {
        Section("Resultado") {
            LabeledContent("Filas revisadas", value: String(review.rows.count))
            LabeledContent("Sin alertas", value: String(review.rows.count - review.flagged.count))
            LabeledContent("Para revisar", value: String(review.flagged.count))
            Text("Comprueba el formato, las unidades y las coincidencias por SKU o nombre. La moneda se revisa solo por formato. Aquí no se crean productos.")
                .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("Huella SHA-256 del archivo") {
                Text(verbatim: review.digest).font(.caption.monospaced()).textSelection(.enabled)
            }
            if !review.flagged.isEmpty {
                Toggle("Solo filas con alertas", isOn: $errorsOnly)
                Button("Guardar informe de errores") {
                    guard model.valid(context) else { return }
                    save(review.report, as: "errores_productos")
                }
                Text("El informe incluye la huella del archivo, el número de línea y el código de cada alerta.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Descartar revisión", role: .destructive) { clear() }
        }
    }

    private func save(_ data: Data, as name: String) {
        notice = nil
        document = CatalogProductCSVDocument(data)
        filename = name
        exporting = true
    }

    private func clear() {
        request?.cancel()
        request = nil
        reading = false
        selectionContext = nil
        errorsOnly = false
        document = nil
        notice = nil
        model.clear()
    }

    private func load(_ url: URL, session: String) {
        reading = true
        let bound = CatalogProductCSV.maxBytes
        request = Task { @MainActor in
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                    guard url.isFileURL, attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                          let count = attrs.fileSize else { throw CatalogProductFileError.inaccessible }
                    guard count <= bound else { throw CatalogProductFileError.size }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    var bytes = Data()
                    while let chunk = try handle.read(upToCount: bound + 1 - bytes.count), !chunk.isEmpty {
                        bytes.append(chunk)
                        guard bytes.count <= bound else { throw CatalogProductFileError.size }
                    }
                    guard bytes.count == count else { throw CatalogProductFileError.inaccessible }
                    return bytes
                }.value
                guard !Task.isCancelled else { return }
                reading = false
                guard session == context else { model.clear(AdminCatalogControlError.contextChanged.localizedDescription); return }
                await model.review(data, organization: organizationId, session: session, catalog: repository, quantities: quantities)
            } catch {
                guard !Task.isCancelled else { return }
                reading = false
                model.clear(((error as? CatalogProductFileError) ?? .inaccessible).localizedDescription)
            }
        }
    }
}
