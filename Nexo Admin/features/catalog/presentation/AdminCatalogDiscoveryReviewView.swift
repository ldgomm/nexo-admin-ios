import SwiftUI

struct AdminCatalogDiscoveryReviewView: View {
    let repository: any AdminCatalogControlRepository
    let organizationId: String
    @StateObject private var model: AdminCatalogControlViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(repository: any AdminCatalogControlRepository, organizationId: String) {
        self.repository = repository
        self.organizationId = organizationId
        _model = StateObject(wrappedValue: AdminCatalogControlViewModel(repository: repository))
    }

    var body: some View {
        let review = AdminCatalogDiscoveryReview(items: model.items, hasMore: model.nextCursor != nil)
        List {
            if model.isLoading { ProgressView("Consultando catálogo…") }
            if let message = model.message {
                Text(message)
                Button("Volver a consultar") { Task { await load() } }
            }
            if model.verified {
                if let message = review.emptyMessage { Text(message).foregroundStyle(.secondary) }
                ForEach(review.pending) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline)
                        Text(item.branchName ?? item.activityName)
                        Text("Estado en el negocio · " + item.statusTitle)
                            .font(.caption).foregroundStyle(.secondary)
                        if let control = repository as? any AdminCatalogVisibilityRepository {
                            AdminCatalogVisibilityLink(repository: control, org: organizationId, item: item) {
                                Task { await load() }
                            }
                            .id("visibility|" + organizationId + "|" + item.id + "|" + String(item.version))
                        }
                        if let reviewer = repository as? any AdminCatalogModerationRepository {
                            AdminCatalogModerationLink(repository: reviewer, org: organizationId, item: item) {
                                Task { await load() }
                            }
                        }
                    }
                }
                if review.hasMore {
                    Button("Revisar la página siguiente") { Task { await load(more: true) } }
                        .disabled(model.isLoading)
                }
            }
        }
        .navigationTitle("Pendientes de publicación")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase == .active ? organizationId : nil) {
            guard scenePhase == .active else {
                model.invalidate()
                return
            }
            await load()
        }
        .refreshable { await load() }
        .onDisappear { model.invalidate() }
    }

    private func load(more: Bool = false) async {
        await model.load(organization: organizationId, more: more)
    }
}
