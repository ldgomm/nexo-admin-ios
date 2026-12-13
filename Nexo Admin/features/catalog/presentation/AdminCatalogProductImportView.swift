import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CatalogProductReviewModel: ObservableObject {
    @Published private(set) var result: CatalogProductReview?
    @Published private(set) var registrationInput: CatalogProductRegistrationModel.Input?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var generation = UUID()
    private var session: String?

    func clear(_ text: String? = nil) {
        generation = UUID()
        result = nil
        registrationInput = nil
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
                references: any AdminCatalogProductReferenceRepository) async {
        clear()
        let request = generation
        self.session = session
        busy = true
        defer { if request == generation { busy = false } }
        func checkSession() throws {
            try Task.checkCancellation()
            guard request == generation,
                  try catalog.context(organizationId: organization) == session,
                  try references.context(organizationId: organization) == session else {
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
                let page = try await references.productReference(organizationId: organization, after: state.unitCursor)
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
            let reviewed = try CatalogProductReview(file: file, snapshot: second)
            guard let membership = second.membership else { throw CatalogProductFileError.incomplete }
            result = reviewed
            registrationInput = .init(organization: organization, membership: membership, session: session, bytes: data, review: reviewed)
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
    let references: any AdminCatalogProductReferenceRepository
    let organizationId: String
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = CatalogProductReviewModel()
    @StateObject private var registration = CatalogProductRegistrationModel()
    @StateObject private var reversal = CatalogProductReversalModel()
    @State private var showingDirectory = false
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
              id == (try? references.context(organizationId: organizationId)) else { return nil }
        return id
    }

    var body: some View {
        List {
            Section("Archivo de productos") {
                Text("La primera revisión se hace en este dispositivo. Podrás elegir si envías el archivo a Nexo para validarlo.")
                Text(CatalogProductCSV.header).font(.body.monospaced()).textSelection(.enabled)
                Text("CSV en UTF-8, separado por comas. Hasta 500 filas y 256 KiB. Usa un punto para los decimales y códigos de unidad vigentes.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Consultar moneda y unidades") { showingDirectory = true }
                    .disabled(model.busy || reading)
                Button("Guardar plantilla CSV") {
                    save(Data((CatalogProductCSV.header + "\r\n").utf8), as: "plantilla_productos")
                }
                Button("Elegir archivo CSV") {
                    clear()
                    guard let session = context else { model.clear(AdminCatalogControlError.contextChanged.localizedDescription); return }
                    selectionContext = session
                    choosing = true
                }
                .disabled(reading || model.busy || registration.busy || reversal.busy)
                if reading || model.busy {
                    ProgressView(reading ? "Leyendo archivo…" : "Comparando productos y unidades…")
                    Button("Cancelar revisión", role: .cancel) { clear() }
                }
                if let message = model.message { Text(message).foregroundStyle(.red) }
                if let notice { Text(notice).font(.footnote) }
            }
            if let review = model.result {
                summary(review)
                if let input = model.registrationInput, let commands = repository as? any AdminProductImportRepository {
                    CatalogProductRegistrationSection(repository: commands, input: input, export: { report in
                        guard model.valid(context) else { return }
                        save(report, as: "errores_servidor_productos")
                    }, model: registration, reversal: reversal).id(input.review.digest)
                }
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
        .sheet(isPresented: $showingDirectory) {
            NavigationStack {
                CatalogProductDirectoryView(references: references, organizationId: organizationId)
                    .id(organizationId)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Listo") { showingDirectory = false }
                        }
                    }
            }
        }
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
        .onDisappear { if !choosing && !exporting && !showingDirectory { clear() } }
        .onChange(of: organizationId) { _, _ in clear() }
        .onChange(of: model.registrationInput?.review.digest) { _, digest in
            if digest == nil { registration.clear(); reversal.clear() }
        }
        .onChange(of: phase) { _, value in
            if value == .background { clear() }
            else if value == .active, model.result != nil || model.busy { _ = model.valid(context) }
        }
    }

    private func summary(_ review: CatalogProductReview) -> some View {
        Section("Revisión local") {
            LabeledContent("Moneda del negocio", value: review.baseCurrency)
            LabeledContent("Unidades vigentes", value: String(review.availableUnitCount))
            if review.availableUnitCount == 0 {
                Text("El catálogo no tiene unidades vigentes. Revisa la configuración antes de corregir el archivo.").foregroundStyle(.orange)
            }
            LabeledContent("Filas revisadas", value: String(review.rows.count))
            LabeledContent("Sin alertas", value: String(review.rows.count - review.flagged.count))
            LabeledContent("Para revisar", value: String(review.flagged.count))
            Text("Se revisaron el formato, la moneda, las unidades del catálogo y las coincidencias por SKU o nombre.")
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
            Button("Descartar revisión", role: .destructive) { clear() }.disabled(registration.busy || reversal.busy)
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
        registration.clear()
        reversal.clear()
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
                await model.review(data, organization: organizationId, session: session, catalog: repository, references: references)
            } catch {
                guard !Task.isCancelled else { return }
                reading = false
                model.clear(((error as? CatalogProductFileError) ?? .inaccessible).localizedDescription)
            }
        }
    }
}

private struct CatalogProductDirectoryView: View {
    let references: any AdminCatalogProductReferenceRepository
    let organizationId: String
    @Environment(\.scenePhase) private var phase
    @State private var directory: CatalogProductDirectory?
    @State private var term = ""
    @State private var message: String?
    @State private var refresh = UUID()

    var body: some View {
        List {
            if let directory, let currency = directory.currency {
                Section("Moneda del negocio") {
                    LabeledContent("Usa este código en moneda", value: currency)
                }
                Section("Unidades del catálogo") {
                    Text("En la columna unidad escribe el código que aparece debajo del nombre. Puedes seleccionarlo para copiarlo.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if directory.units.isEmpty {
                        Text("No hay unidades vigentes en el catálogo. La revisión marcará la unidad de cada producto.")
                    } else {
                        let visible = directory.units.filter {
                            term.isEmpty || $0.name.localizedCaseInsensitiveContains(term) || $0.code.localizedCaseInsensitiveContains(term)
                        }
                        if visible.isEmpty { Text("No se encontraron unidades con ese nombre o código.") }
                        ForEach(visible) { unit in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: unit.name)
                                Text(verbatim: unit.code).font(.body.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if let message {
                Text(message)
                Button("Reintentar") { refresh = UUID() }
            } else { ProgressView("Consultando unidades…") }
        }
        .navigationTitle("Moneda y unidades")
        .searchable(text: $term, prompt: "Nombre o código")
        .task(id: refresh) {
            message = nil
            directory = nil
            guard phase == .active else { return }
            do {
                let frozen = try references.context(organizationId: organizationId)
                var value = CatalogProductDirectory(organization: organizationId)
                while !value.complete {
                    try Task.checkCancellation()
                    let page = try await references.productReference(organizationId: organizationId, after: value.cursor)
                    guard try references.context(organizationId: organizationId) == frozen else {
                        throw AdminCatalogControlError.contextChanged
                    }
                    try value.receive(page)
                }
                guard !Task.isCancelled, phase == .active else { return }
                directory = value
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? AdminCatalogControlError)?.localizedDescription ?? CatalogProductFileError.incomplete.localizedDescription
            }
        }
        .onChange(of: phase) { _, _ in
            term = ""
            directory = nil
            refresh = UUID()
        }
    }
}
