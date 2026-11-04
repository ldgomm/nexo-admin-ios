//
//  AdminCatalogHomeView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import SwiftUI

struct AdminCatalogHomeView: View {
    @ObservedObject var sessionStore: AuthSessionStore
    @StateObject private var viewModel: AdminCatalogViewModel

    init(sessionStore: AuthSessionStore, repository: any AdminCatalogRepository) {
        self.sessionStore = sessionStore
        _viewModel = StateObject(wrappedValue: AdminCatalogViewModel(repository: repository))
    }

    var body: some View {
        NavigationStack {
            PermissionGate(
                permissions: sessionStore.effectivePermissions,
                required: [
                    PermissionCatalog.catalogLocalView,
                    PermissionCatalog.catalogLocalCopyFromMaster,
                    PermissionCatalog.catalogLocalRequestNewItem
                ]
            ) {
                content
                    .navigationTitle("Catálogo retail")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                Task { await viewModel.refresh() }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
            } fallback: {
                EmptyStateView(
                    systemImage: "lock.fill",
                    title: "Sin permiso",
                    message: "Tu usuario no tiene permisos efectivos para administrar catálogo. El backend también validará cada acción."
                )
                .navigationTitle("Catálogo retail")
            }
        }
        .task { await viewModel.load() }
        .alert("Error", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert("Listo", isPresented: Binding(get: { viewModel.successMessage != nil }, set: { if !$0 { viewModel.successMessage = nil } })) {
            Button("OK", role: .cancel) { viewModel.successMessage = nil }
        } message: {
            Text(viewModel.successMessage ?? "")
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if viewModel.isLoading && viewModel.localItems.isEmpty {
                    ProgressView("Cargando catálogo…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    metrics
                    AdminCatalogDiagnosticsCard(
                        diagnostics: viewModel.diagnostics,
                        catalogRevision: nil
                    )
                    shortcuts
                    recentItems
                    recentRequests
                }
            }
            .padding()
        }
        .refreshable { await viewModel.refresh() }
    }

    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            AdminCatalogMetricCard(
                title: "Ítems activos",
                value: "\(viewModel.activeItemsCount)",
                subtitle: "Listos para vender",
                systemImage: "checkmark.seal"
            )
            AdminCatalogMetricCard(
                title: "Solicitudes",
                value: "\(viewModel.pendingRequestsCount)",
                subtitle: "Pendientes o con info requerida",
                systemImage: "tray.full"
            )
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdminCatalogSectionHeader(
                title: "Acciones rápidas",
                subtitle: "Prepara catálogo local sin contaminar el maestro.",
                systemImage: "bolt.fill"
            )
            VStack(spacing: 10) {
                NavigationLink {
                    AdminCatalogLocalItemsView(sessionStore: sessionStore, viewModel: viewModel)
                } label: {
                    shortcutLabel("Catálogo local", "Buscar, editar precio, activar o desactivar", "square.grid.2x2")
                }
                NavigationLink {
                    AdminCatalogMasterSearchView(sessionStore: sessionStore, viewModel: viewModel)
                } label: {
                    shortcutLabel("Copiar desde maestro", "Buscar plantillas gobernadas y copiarlas", "doc.on.doc")
                }
                NavigationLink {
                    AdminCatalogRequestsView(sessionStore: sessionStore, viewModel: viewModel)
                } label: {
                    shortcutLabel("Solicitudes", "Pedir productos o servicios que no existen", "plus.message")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var recentItems: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdminCatalogSectionHeader(
                title: "Catálogo local reciente",
                subtitle: "Copias propias del negocio con precio y tax profile local.",
                systemImage: "shippingbox.fill"
            )
            if viewModel.localItems.isEmpty {
                EmptyStateView(systemImage: "square.grid.2x2", title: "Sin ítems locales", message: "Busca en el catálogo maestro y copia los productos o servicios que el negocio venderá.")
                    .frame(minHeight: 160)
            } else {
                VStack(spacing: 0) {
                    ForEach(viewModel.localItems.prefix(5)) { item in
                        NavigationLink {
                            AdminCatalogLocalItemDetailView(sessionStore: sessionStore, viewModel: viewModel, item: item)
                        } label: {
                            AdminCatalogItemRow(item: item)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private var recentRequests: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdminCatalogSectionHeader(
                title: "Solicitudes recientes",
                subtitle: "Pedidos para crear o vincular nuevos productos/servicios.",
                systemImage: "tray.full.fill"
            )
            if viewModel.requests.isEmpty {
                EmptyStateView(systemImage: "tray", title: "Sin solicitudes", message: "Cuando un producto no exista en el maestro, crea una solicitud para mantener datos limpios.")
                    .frame(minHeight: 130)
            } else {
                VStack(spacing: 0) {
                    ForEach(viewModel.requests.prefix(3)) { request in
                        NavigationLink {
                            AdminCatalogRequestDetailView(viewModel: viewModel, request: request)
                        } label: {
                            AdminCatalogRequestRow(request: request)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private func shortcutLabel(_ title: String, _ subtitle: String, _ systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .frame(width: 34, height: 34)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// E337 canonical catalogue consultation
import SwiftUI
import Combine

private struct AdminCatalogControlRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminCatalogControlRepository)?=nil
}
extension EnvironmentValues {
    var adminCatalogControlRepository: (any AdminCatalogControlRepository)? {
        get { self[AdminCatalogControlRepositoryKey.self] }
        set { self[AdminCatalogControlRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogControlViewModel: ObservableObject {
    @Published private(set) var items: [AdminCatalogControlItem]=[]
    @Published private(set) var page: AdminCatalogControlPage?
    @Published private(set) var nextCursor: String?
    @Published private(set) var isLoading=false
    @Published private(set) var message: String?
    @Published private(set) var verified=false
    private let repository: any AdminCatalogControlRepository
    private var generation=0
    private var frozen: String?
    private var appliedQuery=""
    private var membership: String?
    init(repository: any AdminCatalogControlRepository) { self.repository=repository }
    func invalidate() {
        generation+=1;items=[];page=nil;nextCursor=nil;isLoading=false;message=nil;verified=false;frozen=nil;membership=nil;appliedQuery=""
    }
    func load(organization: String,item: String?=nil,query: String="",more: Bool=false) async {
        if more && (isLoading || nextCursor==nil) { return }
        let cursor=more ? nextCursor : nil
        if !more { invalidate() }
        generation+=1;let request=generation;isLoading=true;message=nil
        defer { if request==generation { isLoading=false } }
        do {
            let context=try repository.context(organizationId:organization)
            if more && (frozen != context || appliedQuery != query) { throw AdminCatalogControlError.contextChanged }
            let value=try await repository.read(organizationId:organization,item:item,query:query,after:cursor)
            try value.validate(organization:organization,item:item,after:cursor)
            guard request==generation,!Task.isCancelled else { return }
            guard try repository.context(organizationId:organization)==context,!more || membership==value.actorMembershipId else { throw AdminCatalogControlError.contextChanged }
            if more {
                guard Set(items.map(\.id)).isDisjoint(with:value.items.map(\.id)) else { throw AdminCatalogControlError.invalidResponse }
                items+=value.items
            } else { items=value.items }
            page=value;nextCursor=value.nextCursor;frozen=context;membership=value.actorMembershipId;appliedQuery=query;verified=true
        } catch {
            guard request==generation,!Task.isCancelled else { return }
            items=[];page=nil;nextCursor=nil;verified=false;frozen=nil;membership=nil
            message=(error as? AdminCatalogControlError)?.errorDescription ?? AdminCatalogControlError.unavailable.errorDescription
        }
    }
}
private enum AdminCatalogControlRoute: Hashable { case item(String) }
struct AdminCatalogControlView: View {
    let repository: any AdminCatalogControlRepository
    let organizationId: String
    let itemId: String?
    @StateObject private var model: AdminCatalogControlViewModel
    @State private var query=""
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminCatalogControlRepository,organizationId: String,itemId: String?=nil) {
        self.repository=repository;self.organizationId=organizationId;self.itemId=itemId
        _model=StateObject(wrappedValue:AdminCatalogControlViewModel(repository:repository))
    }
    var body: some View {
        List {
            Section {
                if itemId==nil {
                    TextField("Buscar por nombre o código",text:$query).submitLabel(.search).onSubmit { reload() }
                    Button("Buscar") { reload() }.disabled(model.isLoading)
                }
                Text("Consulta de productos del negocio. Esta pantalla no modifica precios ni existencias.").font(.footnote).foregroundStyle(.secondary)
                if model.isLoading { ProgressView("Consultando catálogo…") }
                if let message=model.message {
                    Text(message).foregroundStyle(.red)
                    Button("Intentar otra vez") { reload() }.disabled(model.isLoading)
                }
                if model.verified && model.items.isEmpty { Text("No hay productos para esta búsqueda.").foregroundStyle(.secondary) }
            }
            ForEach(model.items) { item in
                if itemId==nil {
                    NavigationLink(value:AdminCatalogControlRoute.item(item.id)) {
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.name).font(.headline)
                            Text(item.priceText)
                            Text(item.statusTitle+" · "+item.sourceTitle).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Section(item.name) {
                        LabeledContent("Precio registrado",value:item.priceText)
                        LabeledContent("Estado",value:item.statusTitle)
                        LabeledContent("Origen",value:item.sourceTitle)
                        if let sku=item.sku { LabeledContent("Código",value:sku) }
                        if let unit=item.unitCode { LabeledContent("Unidad",value:unit) }
                        LabeledContent("Sucursal",value:item.branchName ?? "Compartido en la actividad")
                        LabeledContent("Actividad",value:item.activityName)
                        LabeledContent("Versión",value:String(item.version))
                        LabeledContent("Vigencia desde",value:item.validFrom)
                        if let end=item.validUntil { LabeledContent("Vigencia hasta",value:end) }
                        if !item.effectiveNow { Text("Fuera de la vigencia actual.").foregroundStyle(.orange) }
                    }
                }
            }
            if itemId != nil,let page=model.page {
                Section("Historial de precios") {
                    if !page.canViewPriceHistory { Text("Tu usuario no tiene permiso para consultar el historial.").foregroundStyle(.secondary) }
                    else if page.priceHistory.isEmpty { Text("No hay cambios de precio registrados.").foregroundStyle(.secondary) }
                    ForEach(page.priceHistory) { change in
                        VStack(alignment:.leading,spacing:6) {
                            Text("\(change.currency) \(change.oldAmount) → \(change.newAmount)")
                            Text(change.reason)
                            if let date=AdminCatalogControlWire.timestamp(change.changedAt) { Text(date,format:.dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    if page.priceHistoryTruncated { Text("Se muestran los 20 cambios más recientes.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if model.nextCursor != nil {
                Button("Cargar más productos") { Task { await model.load(organization:organizationId,query:query,more:true) } }.disabled(model.isLoading)
            }
        }
        .navigationDestination(for:AdminCatalogControlRoute.self) { route in
            switch route {
            case .item(let id): AdminCatalogControlView(repository:repository,organizationId:organizationId,itemId:id)
            }
        }
        .navigationTitle(itemId==nil ? "Catálogo del negocio" : "Detalle del producto")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:organizationId+"|"+(itemId ?? "")) { await model.load(organization:organizationId,item:itemId,query:query) }
        .refreshable { await model.load(organization:organizationId,item:itemId,query:query) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { reload() } else { model.invalidate() } }
        .onDisappear { model.invalidate() }
    }
    private func reload() { Task { await model.load(organization:organizationId,item:itemId,query:query) } }
}
