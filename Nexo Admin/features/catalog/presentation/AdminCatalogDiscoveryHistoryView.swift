import SwiftUI
import Combine

@MainActor
final class AdminCatalogDiscoveryHistoryModel: ObservableObject {
    @Published private(set) var events: [CatalogHistoryEvent] = []
    @Published private(set) var loading = false
    @Published private(set) var loaded = false
    @Published private(set) var publication: CatalogPublicationReview?
    @Published private(set) var message: String?
    @Published private(set) var next: String?
    private var session: String?
    private var seen = Set<String>()
    private var generation = 0
    private let repository: any AdminCatalogDiscoveryHistoryRepository
    private let org: String
    private let item: AdminCatalogControlItem

    init(repository: any AdminCatalogDiscoveryHistoryRepository, org: String, item: AdminCatalogControlItem) {
        self.repository = repository
        self.org = org
        self.item = item
    }

    func clear() {
        generation += 1
        events = []
        publication = nil
        seen.removeAll()
        loading = false
        loaded = false
        next = nil
        message = nil
        session = nil
    }

    func load(more: Bool = false) async {
        if more {
            guard loaded, !loading, next != nil else { return }
        } else {
            clear()
        }
        let ticket = generation
        let after = next
        loading = true
        defer { if generation == ticket { loading = false } }
        do {
            let identity = try repository.submissionContext(organizationId: org)
            guard !more || session == identity else { throw AdminCatalogSubmissionError.contextChanged }
            let page = try await repository.discoveryHistory(org: org, item: item, after: after)
            guard ticket == generation else { return }
            guard !Task.isCancelled, try repository.submissionContext(organizationId: org) == identity else {
                throw AdminCatalogSubmissionError.contextChanged
            }
            try page.validate(org: org, item: item, after: after)
            if let last = events.last, let first = page.events.first, !last.precedes(first) {
                throw AdminCatalogSubmissionError.invalidResponse
            }
            if let token = page.nextCursor, !seen.insert(token).inserted {
                throw AdminCatalogSubmissionError.invalidResponse
            }
            var snapshot: CatalogPublicationReview?
            if let reader=repository as? any AdminCatalogVisibilityRepository {
                let state=try await reader.visibility(org:org,item:item)
                guard ticket==generation else { return }
                guard !Task.isCancelled,try repository.submissionContext(organizationId:org)==identity else {
                    throw AdminCatalogSubmissionError.contextChanged
                }
                snapshot=try CatalogPublicationReview.check(state,org:org,item:item,events:events+page.events)
                if more, snapshot != publication { throw AdminCatalogSubmissionError.invalidResponse }
            }
            session = identity
            publication = snapshot
            events += page.events
            next = page.nextCursor
            loaded = true
        } catch {
            guard ticket == generation else { return }
            clear()
            switch error {
            case AdminCatalogSubmissionError.rejected(403), AdminCatalogSubmissionError.rejected(401),
                 AdminCatalogSubmissionError.contextChanged:
                message = "La sesión o el acceso cambió. Vuelve a abrir el producto."
            case AdminCatalogSubmissionError.rejected(409), AdminCatalogSubmissionError.invalidResponse:
                message = "Actualiza el producto y vuelve a consultar su historial."
            default:
                message = "No se pudo consultar el historial. Vuelve a intentarlo."
            }
        }
    }
}

@MainActor
struct AdminCatalogDiscoveryHistoryLink: View {
    let repository: any AdminCatalogDiscoveryHistoryRepository
    let org: String
    let item: AdminCatalogControlItem
    @State private var presented = false

    var body: some View {
        Button {
            presented = true
        } label: {
            Label("Historial de visibilidad", systemImage: "clock.arrow.circlepath")
        }
        .buttonStyle(.borderless)
        .sheet(isPresented: $presented) {
            AdminCatalogDiscoveryHistorySheet(repository: repository, org: org, item: item)
        }
    }
}

@MainActor
private struct AdminCatalogDiscoveryHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var model: AdminCatalogDiscoveryHistoryModel
    let item: AdminCatalogControlItem

    init(repository: any AdminCatalogDiscoveryHistoryRepository, org: String, item: AdminCatalogControlItem) {
        self.item = item
        _model = StateObject(wrappedValue: AdminCatalogDiscoveryHistoryModel(repository: repository, org: org, item: item))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(item.name).font(.headline)
                    LabeledContent("Sucursal", value: item.branchName ?? "Todas las de la actividad")
                }
                if let status=model.publication {
                    Section("Estado actual") {
                        Label(status.title,systemImage:status.symbol)
                        Text(status.guidance).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let message = model.message {
                    Section {
                        Text(message)
                        Button("Volver a consultar") { Task { await model.load() } }
                    }
                } else if model.loaded && model.events.isEmpty {
                    Section {
                        Label("Sin cambios registrados", systemImage: "clock")
                        Text("Aquí aparecerán las solicitudes, revisiones y cambios de visibilidad confirmados.")
                            .foregroundStyle(.secondary)
                    }
                } else if !model.events.isEmpty {
                    Section("Más recientes primero") {
                        ForEach(model.events) { event in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: event.kind.symbol).foregroundStyle(.tint).frame(width: 24)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(event.kind.title).font(.headline)
                                    Text(event.transition).font(.subheadline)
                                    if let date = AdminCatalogControlWire.timestamp(event.occurredAt) {
                                        Text(date.formatted(date: .abbreviated, time: .standard) + " · Versión " + String(event.version))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if model.loading {
                    ProgressView("Consultando historial…")
                } else if model.next != nil {
                    Button("Ver cambios anteriores") { Task { await model.load(more: true) } }
                }
            }
            .navigationTitle("Historial de visibilidad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
            .refreshable { await model.load() }
            .task(id: scene) {
                if scene == .active { await model.load() } else { model.clear() }
            }
            .onDisappear { model.clear() }
        }
    }
}
