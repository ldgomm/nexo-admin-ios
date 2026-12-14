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
    let canChangePrices: Bool
    let canAdopt: Bool
    let canPublish: Bool
    let canChangeCategory: Bool
    let canArchive: Bool
    @Environment(\.adminCatalogClassificationRepository) private var classificationRepository
    @State private var classificationItem: AdminCatalogControlItem?
    @Environment(\.adminCatalogArchiveRepository) private var archiveRepository
    @Environment(\.adminCatalogCategoryRepository) private var categoryRepository
    @Environment(\.adminCatalogQuantityRepository) private var quantityRepository
    @State private var archiveItem: AdminCatalogControlItem?
    @Environment(\.adminCatalogPublicationRepository) private var publicationRepository
    @State private var publicationItem: AdminCatalogControlItem?
    @Environment(\.adminCatalogAdoptionRepository) private var adoptionRepository
    @Environment(\.adminCatalogPriceRepository) private var priceRepository
    @State private var priceItem: AdminCatalogControlItem?
    @State private var futureTarget: CatalogFuturePriceTarget?
    @State private var importTarget: CatalogPolicyTarget?
    @State private var setupTarget: CatalogPolicyTarget?
    @State private var countTarget: CatalogPolicyTarget?
    @State private var categoryEvidenceTarget: CatalogPolicyTarget?
    @State private var dependencyTarget: CatalogPolicyTarget?
    @State private var unitTarget: CatalogPolicyTarget?
    @State private var packagingTarget: CatalogPolicyTarget?
    @StateObject private var model: AdminCatalogControlViewModel
    @State private var query=""
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminCatalogControlRepository,organizationId: String,itemId: String?=nil,canChangePrices: Bool=false,canAdopt: Bool=false,canPublish: Bool=false,canArchive: Bool=false,canChangeCategory: Bool=false) {
        self.repository=repository;self.organizationId=organizationId;self.itemId=itemId;self.canChangePrices=canChangePrices;self.canAdopt=canAdopt;self.canPublish=canPublish;self.canArchive=canArchive;self.canChangeCategory=canChangeCategory
        _model=StateObject(wrappedValue:AdminCatalogControlViewModel(repository:repository))
    }
    var body: some View {
        List {
            Section {
                if itemId==nil {
                    if canAdopt,let adoptionRepository {
                        NavigationLink("Agregar desde catálogo maestro") {
                            AdminCatalogMasterView(repository:adoptionRepository,organizationId:organizationId)
                        }
                    }
                    if let quantityRepository {
                        NavigationLink("Unidades de medida") { AdminCatalogQuantityView(repository:quantityRepository,organizationId:organizationId) }
                    }
                    if let categoryRepository {
                        NavigationLink("Categorías") { AdminCatalogCategoryView(repository:categoryRepository,organizationId:organizationId) }
                    }
                    if let references = repository as? any AdminCatalogProductReferenceRepository {
                        NavigationLink("Revisar productos desde CSV") {
                            AdminCatalogProductImportView(repository: repository, references: references, organizationId: organizationId)
                                .id(organizationId)
                        }
                    }
                    NavigationLink("Pendientes de publicación externa") {
                        AdminCatalogDiscoveryReviewView(repository: repository, organizationId: organizationId)
                            .id(organizationId)
                    }
                    TextField("Buscar por nombre o código",text:$query).submitLabel(.search).onSubmit { reload() }
                    Button("Buscar") { reload() }.disabled(model.isLoading)
                }
                Text("Consulta los productos y sus precios registrados.").font(.footnote).foregroundStyle(.secondary)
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
                        if let units=repository as? any CatalogPolicyRepository, let membership=model.page?.actorMembershipId {
                            if canChangeCategory {
                                Button("Categoría, origen e historial") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    categoryEvidenceTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                            }
                            if canPublish, CatalogImportActivation.hasHistoryOrDraft(item) {
                                Button(item.status=="DRAFT" ? "Activar producto importado" : "Historial de activación") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    importTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                            }
                            if item.type=="PRODUCT", item.effectiveNow, item.status=="ACTIVE" {
                                Button("Configuración inicial de inventario") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    setupTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                            }
                            if ["PRODUCT","PART","KIT"].contains(item.type) {
                                Button("Conteos con aprobación") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    countTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                            }
                            Menu("Unidad del catálogo") {
                                Button("Consultar procedencia y uso") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    dependencyTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                                Button("Revisar asignación") {
                                    guard let session=try? units.context(organizationId:organizationId) else { reload(); return }
                                    unitTarget=CatalogPolicyTarget(organization:organizationId,membership:membership,session:session,item:item)
                                }
                            }
                        }
                        if let quantityRepository {
                            if let policies=repository as? any CatalogPolicyRepository, let member=model.page?.actorMembershipId,
                               ["PRODUCT","PART","KIT"].contains(item.type) {
                                Button("Configurar presentaciones") {
                                    guard let session=try? policies.context(organizationId:organizationId),
                                          session == (try? quantityRepository.context(organizationId:organizationId)) else { reload(); return }
                                    packagingTarget=CatalogPolicyTarget(organization:organizationId,membership:member,session:session,item:item)
                                }
                            }
                            NavigationLink("Presentaciones y unidades") { AdminCatalogQuantityView(repository:quantityRepository,organizationId:organizationId,mode:.packaging(item.id)) }
                        }
                        if canChangePrices,priceRepository != nil,item.effectiveNow,
                           ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"].contains(item.status) {
                            Button("Cambiar precio") { priceItem=item }
                        }
                        if canChangePrices, let future = priceRepository as? any AdminFuturePriceRepository,
                           let membership = model.page?.actorMembershipId {
                                Button("Precios programados") {
                                    guard let frozen = try? future.context(organizationId:organizationId),
                                          frozen == (try? repository.context(organizationId:organizationId)) else { reload(); return }
                                    futureTarget = .init(organization:organizationId,membership:membership,session:frozen,item:item)
                                }
                        }
                        if canPublish,publicationRepository != nil,item.effectiveNow,item.status=="DRAFT",item.sourceType=="ADOPTED",item.visibility=="PRIVATE" {
                            Button("Activar en catálogo") { publicationItem=item }
                        }
                        if canChangeCategory,classificationRepository != nil,categoryRepository != nil,AdminCatalogClassificationWire.canReview(item) {
                            Button("Cambiar categoría") { classificationItem=item }
                        }
                        if canArchive,archiveRepository != nil,AdminCatalogArchiveWire.canReview(item) {
                            Button("Retirar del catálogo",role:.destructive) { archiveItem=item }
                        }
                        if AdminCatalogSubmissionWire.canReview(item),
                           let submission = repository as? any AdminCatalogSubmissionRepository {
                            AdminCatalogSubmissionAction(repository: submission, organization: organizationId,
                                                         item: item, reload: { reload() })
                                .id(organizationId + "|" + item.id + "|" + String(item.version))
                        }
                        if (item.visibility == "PUBLIC_PENDING_REVIEW" || item.visibility == "PRIVATE"),
                           let reviewer = repository as? any AdminCatalogModerationRepository {
                            AdminCatalogModerationLink(repository: reviewer, org: organizationId, item: item) { reload() }
                                .id("moderation|" + organizationId + "|" + item.id + "|" + String(item.version))
                        }
                        if ["PUBLIC_PENDING_REVIEW","PUBLIC","HIDDEN_TEMPORARILY","SUSPENDED_BY_PLATFORM"].contains(item.visibility),
                           let control = repository as? any AdminCatalogVisibilityRepository {
                            AdminCatalogVisibilityLink(repository: control, org: organizationId, item: item) { reload() }
                                .id("visibility|" + organizationId + "|" + item.id + "|" + String(item.version))
                        }
                        if let history = repository as? any AdminCatalogDiscoveryHistoryRepository {
                            AdminCatalogDiscoveryHistoryLink(repository: history, org: organizationId, item: item)
                                .id("history|" + organizationId + "|" + item.id + "|" + String(item.version))
                        }
                        LabeledContent("Estado",value:item.statusTitle)
                        if let visibility = AdminCatalogDiscoveryStatus(rawValue: item.visibility) {
                            LabeledContent("Visibilidad externa", value: visibility.title)
                        }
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
            case .item(let id): AdminCatalogControlView(repository:repository,organizationId:organizationId,itemId:id,canChangePrices:canChangePrices,canAdopt:canAdopt,canPublish:canPublish,canArchive:canArchive,canChangeCategory:canChangeCategory)
            }
        }
        .sheet(item:$classificationItem,onDismiss: { reload() }) { item in
            if let repository=classificationRepository,let categories=categoryRepository {
                AdminCatalogClassificationView(repository:repository,categories:categories,organizationId:organizationId,item:item)
            }
        }
        .sheet(item:$archiveItem,onDismiss: { reload() }) { item in
            if let repository=archiveRepository {
                AdminCatalogArchiveView(repository:repository,organizationId:organizationId,item:item)
            }
        }
        .sheet(item:$publicationItem,onDismiss: { reload() }) { item in
            if let repository=publicationRepository {
                AdminCatalogPublicationView(repository:repository,organizationId:organizationId,item:item)
            }
        }
        .sheet(item:$importTarget,onDismiss: { reload() }) { target in
            if let policies=repository as? any CatalogPolicyRepository {
                CatalogImportActivationView(target:target,repository:policies)
            }
        }
        .sheet(item:$setupTarget,onDismiss: { reload() }) { target in
            if let policies=repository as? any CatalogPolicyRepository {
                InventoryProductSetupView(target:target,repository:policies)
            }
        }
        .sheet(item:$packagingTarget,onDismiss: { reload() }) { target in
            if let policies=repository as? any CatalogPolicyRepository, let quantityRepository {
                CatalogPackagingView(target:target,repository:policies,quantities:quantityRepository)
            }
        }
        .sheet(item:$countTarget,onDismiss: { reload() }) { target in
            if let policies=repository as? any CatalogPolicyRepository {
                InventoryCountView(target:target,repository:policies)
            }
        }
        .sheet(item:$categoryEvidenceTarget) { target in
            if let units=repository as? any CatalogPolicyRepository {
                CatalogCategoryEvidenceView(target:target,repository:units)
            }
        }
        .sheet(item:$dependencyTarget) { target in
            if let units=repository as? any CatalogPolicyRepository {
                CatalogQuantityDependencyView(target:target,repository:units)
            }
        }
        .sheet(item:$unitTarget,onDismiss: { reload() }) { target in
            if let units=repository as? any CatalogPolicyRepository {
                CatalogUnitAssignmentView(target:target,repository:units)
            }
        }
        .sheet(item:$futureTarget,onDismiss: { reload() }) { target in
            if let future = priceRepository as? any AdminFuturePriceRepository {
                CatalogFuturePriceView(target:target,repository:future)
            }
        }
        .sheet(item:$priceItem,onDismiss: { reload() }) { item in
            if let repository=priceRepository {
                AdminCatalogPriceView(repository:repository,organizationId:organizationId,item:item)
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

import SwiftUI
import Combine

private struct AdminCatalogPriceRepositoryKey:EnvironmentKey { static let defaultValue:(any AdminCatalogPriceRepository)?=nil }
extension EnvironmentValues {
    var adminCatalogPriceRepository:(any AdminCatalogPriceRepository)? {
        get { self[AdminCatalogPriceRepositoryKey.self] }
        set { self[AdminCatalogPriceRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogPriceAttempts {
    struct Attempt { let preview:AdminCatalogPricePreview;let key:String }
    static let shared=AdminCatalogPriceAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogPriceViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogPricePreview?
    @Published private(set) var receipt:AdminCatalogPriceReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogPriceRepository
    private let attempts:AdminCatalogPriceAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogPriceRepository,attempts:AdminCatalogPriceAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogControlItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.context(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogControlItem,amount:String,reason:String) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard let money=AdminCatalogPriceWire.inputAmount(amount),money != AdminCatalogPriceWire.amount(item.priceAmount) else { throw AdminCatalogPriceError.invalidProposal }
            let proposal=AdminCatalogPriceProposal(expectedVersion:item.version,newAmount:money,currency:item.currency,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            try proposal.validate();let context=try repository.context(organizationId:organization)
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogPriceError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogPriceError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogPriceError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogControlItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogPriceError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogPriceError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogPriceError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogPriceError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogControlItem) {
        guard let frozen else { return }
        do { guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogPriceError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogPriceError.contextChanged.errorDescription
    }
}
struct AdminCatalogPriceView:View {
    let organizationId:String;let item:AdminCatalogControlItem
    @StateObject private var model:AdminCatalogPriceViewModel
    @State private var amount="";@State private var reason=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogPriceRepository,organizationId:String,item:AdminCatalogControlItem) {
        self.organizationId=organizationId;self.item=item
        _model=StateObject(wrappedValue:AdminCatalogPriceViewModel(repository:repository))
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(item.name) {
                    LabeledContent("Precio consultado",value:item.priceText)
                    Text("El nuevo precio se aplicará desde la confirmación.").font(.footnote).foregroundStyle(.secondary)
                }
                if model.phase == .editing || model.phase == .preparing {
                    Section("Nuevo precio") {
                        TextField("Importe en "+item.currency,text:$amount).keyboardType(.decimalPad)
                        TextField("Motivo del cambio",text:$reason,axis:.vertical).lineLimit(2...5)
                        Button("Preparar vista previa") { Task { await model.prepare(organization:organizationId,item:item,amount:amount,reason:reason) } }
                    }.disabled(model.busy)
                }
                if let preview=model.preview,model.phase != .receipt {
                    Section("Revisar cambio") {
                        LabeledContent("Precio anterior",value:preview.candidate.currency+" "+preview.candidate.oldAmount)
                        LabeledContent("Precio nuevo",value:preview.candidate.currency+" "+preview.candidate.newAmount)
                        Text(preview.candidate.reason)
                        LabeledContent("Versión revisada",value:String(preview.candidate.expectedVersion))
                        if model.phase == .review {
                            Button("Confirmar nuevo precio") { confirm() }
                            Button("Editar propuesta") { model.edit() }
                        } else if model.phase == .uncertain {
                            Button("Comprobar confirmación") { confirm() }
                        }
                    }.disabled(model.busy)
                }
                if let receipt=model.receipt {
                    Section("Precio confirmado") {
                        LabeledContent("Precio aplicado",value:receipt.currency+" "+receipt.newAmount)
                        Text("El cambio quedó registrado en el historial de precios.")
                        LabeledContent("Versión",value:String(receipt.version))
                        Button("Volver al producto") { dismiss() }
                    }
                }
                if model.busy { ProgressView(model.phase == .preparing ? "Preparando revisión…" : "Confirmando precio…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if model.phase == .blocked { Button("Volver y actualizar producto") { dismiss() } }
            }
            .navigationTitle("Cambiar precio").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy && model.phase != .uncertain {
                    ToolbarItem(placement:.cancellationAction) { Button("Cerrar") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(model.busy || model.phase == .uncertain)
        .task { model.restore(organization:organizationId,item:item) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { model.checkContext(organization:organizationId,item:item) } }
    }
    private func confirm() { Task { await model.confirm(organization:organizationId,item:item) } }
}

// E339 reviewed template adoption
import SwiftUI
import Combine

private struct AdminCatalogAdoptionRepositoryKey:EnvironmentKey { static let defaultValue:(any AdminCatalogAdoptionRepository)?=nil }
extension EnvironmentValues {
    var adminCatalogAdoptionRepository:(any AdminCatalogAdoptionRepository)? {
        get { self[AdminCatalogAdoptionRepositoryKey.self] }
        set { self[AdminCatalogAdoptionRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogAdoptionAttempts {
    struct Attempt { let preview:AdminCatalogAdoptionPreview;let key:String }
    static let shared=AdminCatalogAdoptionAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogAdoptionViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogAdoptionPreview?
    @Published private(set) var receipt:AdminCatalogAdoptionReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogAdoptionRepository
    private let attempts:AdminCatalogAdoptionAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogAdoptionRepository,attempts:AdminCatalogAdoptionAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogMasterItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.context(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogMasterItem,branch:String,profile:String,currency:String,amount:String,reason:String) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard let money=AdminCatalogPriceWire.inputAmount(amount) else { throw AdminCatalogAdoptionError.invalidProposal }
            let proposal=AdminCatalogAdoptionProposal(expectedVersion:item.version,branchId:branch,taxProfileId:profile,newAmount:money,currency:currency,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            try proposal.validate();let context=try repository.context(organizationId:organization)
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogAdoptionError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogAdoptionError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogAdoptionError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogMasterItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogAdoptionError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogAdoptionError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogAdoptionError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogAdoptionError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogMasterItem) {
        guard let frozen else { return }
        do { guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogAdoptionError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogAdoptionError.contextChanged.errorDescription
    }
}

@MainActor final class AdminCatalogMasterViewModel:ObservableObject {
    @Published private(set) var page:AdminCatalogAdoptionOptions?
    @Published private(set) var items:[AdminCatalogMasterItem]=[]
    @Published private(set) var busy=false
    @Published private(set) var message:String?
    private var frozen:String?
    func load(repository:any AdminCatalogAdoptionRepository,organization:String,more:Bool=false) async {
        guard !busy else { return };busy=true;defer { busy=false };message=nil
        do {
            let context=try repository.context(organizationId:organization)
            guard !more || context==frozen else { throw AdminCatalogAdoptionError.contextChanged }
            let after=more ? page?.nextCursor ?? "" : ""
            if more && after.isEmpty { return }
            let value=try await repository.options(organizationId:organization,after:after)
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogAdoptionError.contextChanged }
            try value.validate(organization:organization,after:after)
            if more {
                guard Set(items.map(\.id)).isDisjoint(with:value.items.map(\.id)),value.currency==page?.currency,
                      value.branches==page?.branches,value.taxProfiles==page?.taxProfiles else { throw AdminCatalogAdoptionError.invalidResponse }
                items+=value.items
            } else { items=value.items }
            frozen=context;page=value
        } catch { page=nil;items=[];frozen=nil;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogAdoptionError.unavailable.errorDescription }
    }
}
struct AdminCatalogMasterView:View {
    let repository:any AdminCatalogAdoptionRepository;let organizationId:String
    @StateObject private var model=AdminCatalogMasterViewModel()
    @State private var selected:AdminCatalogMasterItem?
    @Environment(\.scenePhase) private var scenePhase
    var body:some View {
        List {
            Section {
                Text("Agrega una plantilla como borrador privado. Revisa el precio y la configuración antes de confirmar.")
            }
            if let page=model.page {
                if page.branches.isEmpty || page.taxProfiles.isEmpty {
                    Text("Necesitas una sucursal activa y un perfil habilitado en la configuración del negocio.").foregroundStyle(.secondary)
                }
                ForEach(model.items) { item in
                    Button {
                        selected=item
                    } label: {
                        VStack(alignment:.leading) {
                            Text(item.name).foregroundStyle(.primary)
                            Text(item.alreadyAdopted ? "Ya agregado al negocio" : item.unitName).font(.caption).foregroundStyle(.secondary)
                        }
                    }.disabled(item.alreadyAdopted || page.branches.isEmpty || page.taxProfiles.isEmpty)
                }
                if model.items.isEmpty { Text("No hay plantillas disponibles.") }
                if page.nextCursor != nil { Button("Ver más") { Task { await load(more:true) } }.disabled(model.busy) }
            }
            if model.busy { ProgressView("Consultando catálogo…") }
            if let message=model.message { Text(message).foregroundStyle(.orange) }
            Button("Actualizar catálogo") { Task { await load() } }.disabled(model.busy)
        }
        .navigationTitle("Agregar desde catálogo")
        .task { await load() }
        .onChange(of:scenePhase) { _,phase in if phase == .active && selected==nil { Task { await load() } } }
        .sheet(item:$selected,onDismiss: { Task { await load() } }) { item in
            if let page=model.page { AdminCatalogAdoptionView(repository:repository,organizationId:organizationId,item:item,options:page) }
        }
    }
    private func load(more:Bool=false) async { await model.load(repository:repository,organization:organizationId,more:more) }
}
struct AdminCatalogAdoptionView:View {
    let organizationId:String;let item:AdminCatalogMasterItem;let options:AdminCatalogAdoptionOptions
    @StateObject private var model:AdminCatalogAdoptionViewModel
    @State private var branch="";@State private var profile="";@State private var amount="";@State private var reason=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogAdoptionRepository,organizationId:String,item:AdminCatalogMasterItem,options:AdminCatalogAdoptionOptions) {
        self.organizationId=organizationId;self.item=item;self.options=options
        _model=StateObject(wrappedValue:AdminCatalogAdoptionViewModel(repository:repository))
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(item.name) { Text("Se guardará como borrador privado.");LabeledContent("Unidad",value:item.unitName) }
                if model.phase == .editing || model.phase == .preparing {
                    Section("Configurar borrador") {
                        Picker("Sucursal",selection:$branch) {
                            Text("Seleccionar").tag("")
                            ForEach(options.branches) { Text($0.name).tag($0.id) }
                        }
                        Picker("Perfil",selection:$profile) {
                            Text("Seleccionar").tag("")
                            ForEach(options.taxProfiles) { Text($0.name).tag($0.id) }
                        }
                        TextField("Precio en "+options.currency,text:$amount).keyboardType(.decimalPad)
                        TextField("Motivo",text:$reason,axis:.vertical).lineLimit(2...5)
                        Button("Preparar vista previa") { Task { await model.prepare(organization:organizationId,item:item,branch:branch,profile:profile,currency:options.currency,amount:amount,reason:reason) } }
                    }.disabled(model.busy)
                }
                if let preview=model.preview,model.phase != .receipt {
                    Section("Revisar adopción") {
                        LabeledContent("Sucursal",value:preview.candidate.branchName)
                        LabeledContent("Perfil",value:preview.candidate.taxProfileName)
                        LabeledContent("Precio",value:preview.candidate.currency+" "+preview.candidate.newAmount)
                        Text("Borrador · Privado")
                        Text(preview.candidate.reason)
                        if model.phase == .review {
                            Button("Confirmar y crear borrador") { confirm() }
                            Button("Editar propuesta") { model.edit() }
                        } else if model.phase == .uncertain { Button("Comprobar confirmación") { confirm() } }
                    }.disabled(model.busy)
                }
                if model.receipt != nil {
                    Section("Borrador creado") {
                        Text("El producto quedó agregado al catálogo del negocio como borrador privado.")
                        Button("Volver al catálogo") { dismiss() }
                    }
                }
                if model.busy { ProgressView(model.phase == .preparing ? "Preparando revisión…" : "Confirmando adopción…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if model.phase == .blocked { Button("Volver y actualizar catálogo") { dismiss() } }
            }
            .navigationTitle("Adoptar plantilla").navigationBarTitleDisplayMode(.inline)
            .toolbar { if !model.busy && model.phase != .uncertain { ToolbarItem(placement:.cancellationAction) { Button("Cerrar") { dismiss() } } } }
        }
        .interactiveDismissDisabled(model.busy || model.phase == .uncertain)
        .task { model.restore(organization:organizationId,item:item) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { model.checkContext(organization:organizationId,item:item) } }
    }
    private func confirm() { Task { await model.confirm(organization:organizationId,item:item) } }
}

// E340 reviewed operational publication
import SwiftUI
import Combine

private struct AdminCatalogPublicationRepositoryKey:EnvironmentKey { static let defaultValue:(any AdminCatalogPublicationRepository)?=nil }
extension EnvironmentValues {
    var adminCatalogPublicationRepository:(any AdminCatalogPublicationRepository)? {
        get { self[AdminCatalogPublicationRepositoryKey.self] }
        set { self[AdminCatalogPublicationRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogPublicationAttempts {
    struct Attempt { let preview:AdminCatalogPublicationPreview;let key:String }
    static let shared=AdminCatalogPublicationAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogPublicationViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogPublicationPreview?
    @Published private(set) var receipt:AdminCatalogPublicationReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogPublicationRepository
    private let attempts:AdminCatalogPublicationAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogPublicationRepository,attempts:AdminCatalogPublicationAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogControlItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.context(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogControlItem,reason:String) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard item.status=="DRAFT",item.sourceType=="ADOPTED",item.visibility=="PRIVATE",item.effectiveNow else { throw AdminCatalogPublicationError.invalidProposal }
            let proposal=AdminCatalogPublicationProposal(expectedVersion:item.version,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            try proposal.validate();let context=try repository.context(organizationId:organization)
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogPublicationError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogPublicationError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogPublicationError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogControlItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogPublicationError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogPublicationError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogPublicationError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogPublicationError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogControlItem) {
        guard let frozen else { return }
        do { guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogPublicationError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogPublicationError.contextChanged.errorDescription
    }
}
struct AdminCatalogPublicationView:View {
    let organizationId:String;let item:AdminCatalogControlItem
    @StateObject private var model:AdminCatalogPublicationViewModel
    @State private var reason=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogPublicationRepository,organizationId:String,item:AdminCatalogControlItem) {
        self.organizationId=organizationId;self.item=item
        _model=StateObject(wrappedValue:AdminCatalogPublicationViewModel(repository:repository))
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(item.name) {
                    LabeledContent("Precio consultado",value:item.priceText)
                    Text("El producto quedará activo en el catálogo del negocio. La disponibilidad para vender sigue su configuración de inventario.").font(.footnote).foregroundStyle(.secondary)
                }
                if model.phase == .editing || model.phase == .preparing {
                    Section("Activar producto") {
                        TextField("Motivo del cambio",text:$reason,axis:.vertical).lineLimit(2...5)
                        Button("Preparar vista previa") { Task { await model.prepare(organization:organizationId,item:item,reason:reason) } }
                    }.disabled(model.busy)
                }
                if let preview=model.preview,model.phase != .receipt {
                    Section("Revisar cambio") {
                        LabeledContent("Estado",value:"Borrador → Activo")
                        LabeledContent("Precio conservado",value:preview.candidate.currency+" "+preview.candidate.amount)
                        LabeledContent("Sucursal",value:preview.candidate.branchName)
                        Text("Se conserva la visibilidad privada.").font(.footnote)
                        Text(preview.candidate.reason)
                        LabeledContent("Versión revisada",value:String(preview.candidate.expectedVersion))
                        if model.phase == .review {
                            Button("Confirmar activación") { confirm() }
                            Button("Editar propuesta") { model.edit() }
                        } else if model.phase == .uncertain {
                            Button("Comprobar confirmación") { confirm() }
                        }
                    }.disabled(model.busy)
                }
                if let receipt=model.receipt {
                    Section("Producto activado") {
                        LabeledContent("Estado",value:"Activo")
                        Text("La activación quedó registrada. Business aplica sus controles de disponibilidad al vender.")
                        LabeledContent("Versión",value:String(receipt.version))
                        Button("Volver al producto") { dismiss() }
                    }
                }
                if model.busy { ProgressView(model.phase == .preparing ? "Preparando revisión…" : "Confirmando activación…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if model.phase == .blocked { Button("Volver y actualizar producto") { dismiss() } }
            }
            .navigationTitle("Activar en catálogo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy && model.phase != .uncertain {
                    ToolbarItem(placement:.cancellationAction) { Button("Cerrar") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(model.busy || model.phase == .uncertain)
        .task { model.restore(organization:organizationId,item:item) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { model.checkContext(organization:organizationId,item:item) } }
    }
    private func confirm() { Task { await model.confirm(organization:organizationId,item:item) } }
}

// E341 reviewed operational retirement
import SwiftUI
import Combine

private struct AdminCatalogArchiveRepositoryKey:EnvironmentKey { static let defaultValue:(any AdminCatalogArchiveRepository)?=nil }
extension EnvironmentValues {
    var adminCatalogArchiveRepository:(any AdminCatalogArchiveRepository)? {
        get { self[AdminCatalogArchiveRepositoryKey.self] }
        set { self[AdminCatalogArchiveRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogArchiveAttempts {
    struct Attempt { let preview:AdminCatalogArchivePreview;let key:String }
    static let shared=AdminCatalogArchiveAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogArchiveViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogArchivePreview?
    @Published private(set) var receipt:AdminCatalogArchiveReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogArchiveRepository
    private let attempts:AdminCatalogArchiveAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogArchiveRepository,attempts:AdminCatalogArchiveAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogControlItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.context(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogControlItem,reason:String) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard AdminCatalogArchiveWire.canReview(item) else { throw AdminCatalogArchiveError.invalidProposal }
            let proposal=AdminCatalogArchiveProposal(expectedVersion:item.version,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            try proposal.validate();let context=try repository.context(organizationId:organization)
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogArchiveError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogArchiveError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogArchiveError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogControlItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogArchiveError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogArchiveError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogArchiveError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogArchiveError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogControlItem) {
        guard let frozen else { return }
        do { guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogArchiveError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogArchiveError.contextChanged.errorDescription
    }
}
struct AdminCatalogArchiveView:View {
    let organizationId:String;let item:AdminCatalogControlItem
    @StateObject private var model:AdminCatalogArchiveViewModel
    @State private var reason=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogArchiveRepository,organizationId:String,item:AdminCatalogControlItem) {
        self.organizationId=organizationId;self.item=item
        _model=StateObject(wrappedValue:AdminCatalogArchiveViewModel(repository:repository))
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(item.name) {
                    LabeledContent("Precio consultado",value:item.priceText)
                    Text("El producto dejará de estar disponible para nuevas ventas. Sus datos, existencias y operaciones anteriores se conservan.").font(.footnote).foregroundStyle(.secondary)
                }
                if model.phase == .editing || model.phase == .preparing {
                    Section("Retirar producto") {
                        TextField("Motivo del cambio",text:$reason,axis:.vertical).lineLimit(2...5)
                        Button("Preparar vista previa") { Task { await model.prepare(organization:organizationId,item:item,reason:reason) } }
                    }.disabled(model.busy)
                }
                if let preview=model.preview,model.phase != .receipt {
                    Section("Revisar cambio") {
                        LabeledContent("Estado",value:preview.candidate.previousStatusTitle+" → Archivado")
                        LabeledContent("Precio conservado",value:preview.candidate.currency+" "+preview.candidate.amount)
                        LabeledContent("Sucursal",value:preview.candidate.branchName ?? "Compartido en la actividad")
                        Text("Se conserva la visibilidad privada.").font(.footnote)
                        Text(preview.candidate.reason)
                        LabeledContent("Versión revisada",value:String(preview.candidate.expectedVersion))
                        if model.phase == .review {
                            Button("Confirmar retiro",role:.destructive) { confirm() }
                            Button("Editar propuesta") { model.edit() }
                        } else if model.phase == .uncertain {
                            Button("Comprobar confirmación") { confirm() }
                        }
                    }.disabled(model.busy)
                }
                if let receipt=model.receipt {
                    Section("Producto archivado") {
                        LabeledContent("Estado",value:"Archivado")
                        Text("El retiro quedó registrado. El historial del producto sigue disponible.")
                        LabeledContent("Versión",value:String(receipt.version))
                        Button("Volver al producto") { dismiss() }
                    }
                }
                if model.busy { ProgressView(model.phase == .preparing ? "Preparando revisión…" : "Confirmando retiro…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if model.phase == .blocked { Button("Volver y actualizar producto") { dismiss() } }
            }
            .navigationTitle("Retirar del catálogo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy && model.phase != .uncertain {
                    ToolbarItem(placement:.cancellationAction) { Button("Cerrar") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(model.busy || model.phase == .uncertain)
        .task { model.restore(organization:organizationId,item:item) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { model.checkContext(organization:organizationId,item:item) } }
    }
    private func confirm() { Task { await model.confirm(organization:organizationId,item:item) } }
}

// Canonical category references and tenant usage
import SwiftUI
import Combine

private struct AdminCatalogCategoryRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminCatalogCategoryRepository)?=nil
}
extension EnvironmentValues {
    var adminCatalogCategoryRepository: (any AdminCatalogCategoryRepository)? {
        get { self[AdminCatalogCategoryRepositoryKey.self] }
        set { self[AdminCatalogCategoryRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogCategoryViewModel: ObservableObject {
    @Published private(set) var items: [AdminCatalogCategory]=[]
    @Published private(set) var page: AdminCatalogCategoryPage?
    @Published private(set) var nextCursor: String?
    @Published private(set) var isLoading=false
    @Published private(set) var message: String?
    @Published private(set) var verified=false
    private let repository: any AdminCatalogCategoryRepository
    private var generation=0
    private var frozen: String?
    private var appliedQuery=""
    private var membership: String?
    init(repository: any AdminCatalogCategoryRepository) { self.repository=repository }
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
private enum AdminCatalogCategoryRoute:Hashable { case category(String) }
struct AdminCatalogCategoryView:View {
    let repository:any AdminCatalogCategoryRepository;let organizationId:String;let categoryId:String?
    @StateObject private var model:AdminCatalogCategoryViewModel
    @State private var query=""
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogCategoryRepository,organizationId:String,categoryId:String?=nil) {
        self.repository=repository;self.organizationId=organizationId;self.categoryId=categoryId
        _model=StateObject(wrappedValue:AdminCatalogCategoryViewModel(repository:repository))
    }
    var body:some View {
        List {
            Section {
                if categoryId==nil {
                    TextField("Buscar categoría o código",text:$query).submitLabel(.search).onSubmit { reload() }
                    Button("Buscar") { reload() }.disabled(model.isLoading)
                }
                Text("Categorías compartidas de la plataforma. El número de productos corresponde a este negocio e incluye los archivados.").font(.footnote).foregroundStyle(.secondary)
                if model.isLoading { ProgressView("Consultando categorías…") }
                if let message=model.message {
                    Text(message).foregroundStyle(.red)
                    Button("Intentar otra vez") { reload() }.disabled(model.isLoading)
                }
                if model.verified && model.items.isEmpty { Text("No hay categorías para esta búsqueda.").foregroundStyle(.secondary) }
            }
            ForEach(model.items) { category in
                if categoryId==nil {
                    NavigationLink(value:AdminCatalogCategoryRoute.category(category.id)) {
                        VStack(alignment:.leading,spacing:6) {
                            Text(category.name).font(.headline)
                            Text(category.statusTitle+" · "+String(category.assignedItemCount)+" productos").font(.caption)
                            if !category.activePath { Text(category.hierarchyTitle).font(.caption).foregroundStyle(.orange) }
                        }
                    }
                } else {
                    Section(category.name) {
                        LabeledContent("Código",value:category.code)
                        LabeledContent("Estado",value:category.statusTitle)
                        LabeledContent("Productos del negocio",value:String(category.assignedItemCount))
                        LabeledContent("Versión",value:String(category.version))
                        if let description=category.description,!description.isEmpty { Text(description) }
                        Text(category.hierarchyTitle).foregroundStyle(category.activePath ? Color.secondary : Color.orange)
                    }
                    Section("Categorías superiores") {
                        if category.ancestors.isEmpty { Text(category.hierarchyState=="VALID" ? "Categoría principal" : "No hay una jerarquía completa disponible.") }
                        ForEach(category.ancestors.reversed()) { parent in
                            NavigationLink(parent.name,value:AdminCatalogCategoryRoute.category(parent.id))
                        }
                    }
                }
            }
            if model.nextCursor != nil {
                Button("Cargar más categorías") { Task { await model.load(organization:organizationId,query:query,more:true) } }.disabled(model.isLoading)
            }
        }
        .navigationDestination(for:AdminCatalogCategoryRoute.self) { route in
            switch route { case .category(let id): AdminCatalogCategoryView(repository:repository,organizationId:organizationId,categoryId:id) }
        }
        .navigationTitle(categoryId==nil ? "Categorías" : "Detalle de categoría").navigationBarTitleDisplayMode(.inline)
        .task(id:organizationId+"|"+(categoryId ?? "")) { await model.load(organization:organizationId,item:categoryId,query:query) }
        .refreshable { await model.load(organization:organizationId,item:categoryId,query:query) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { reload() } else { model.invalidate() } }
        .onDisappear { model.invalidate() }
    }
    private func reload() { Task { await model.load(organization:organizationId,item:categoryId,query:query) } }
}

// Reviewed category assignment for simple manual items
import SwiftUI
import Combine

private struct AdminCatalogClassificationRepositoryKey:EnvironmentKey { static let defaultValue:(any AdminCatalogClassificationRepository)?=nil }
extension EnvironmentValues {
    var adminCatalogClassificationRepository:(any AdminCatalogClassificationRepository)? {
        get { self[AdminCatalogClassificationRepositoryKey.self] }
        set { self[AdminCatalogClassificationRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogClassificationAttempts {
    struct Attempt { let preview:AdminCatalogClassificationPreview;let key:String }
    static let shared=AdminCatalogClassificationAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogClassificationViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogClassificationPreview?
    @Published private(set) var receipt:AdminCatalogClassificationReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogClassificationRepository
    private let attempts:AdminCatalogClassificationAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogClassificationRepository,attempts:AdminCatalogClassificationAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogControlItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.context(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogControlItem,category:AdminCatalogCategory,reason:String,preservingSource:Bool=false) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard AdminCatalogClassificationWire.canReview(item) else { throw AdminCatalogClassificationError.invalidProposal }
            try category.validate();guard category.activePath else { throw AdminCatalogClassificationError.invalidProposal }
            var proposal=AdminCatalogClassificationProposal(expectedVersion:item.version,categoryId:category.id,categoryVersion:category.version,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            if preservingSource { proposal.preserveSource=item.sourceType }
            try proposal.validate();let context=try repository.context(organizationId:organization)
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogClassificationError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            guard value.candidate.category.name==category.name,value.candidate.category.code==category.code,
                  value.candidate.categoryPath.map(\.id)==[category.id]+category.ancestors.map(\.id),
                  value.candidate.categoryPath.map(\.version)==[category.version]+category.ancestors.map(\.version) else { throw AdminCatalogClassificationError.invalidResponse }
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogClassificationError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogClassificationError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogControlItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogClassificationError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogClassificationError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogClassificationError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogClassificationError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogControlItem) {
        guard let frozen else { return }
        do { guard try repository.context(organizationId:organization)==frozen else { throw AdminCatalogClassificationError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogClassificationError.contextChanged.errorDescription
    }
}
struct AdminCatalogClassificationView:View {
    let organizationId:String;let item:AdminCatalogControlItem
    @StateObject private var model:AdminCatalogClassificationViewModel
    @StateObject private var categories:AdminCatalogCategoryViewModel
    @State private var reason=""
    @State private var query=""
    @State private var selected:AdminCatalogCategory?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogClassificationRepository,categories:any AdminCatalogCategoryRepository,organizationId:String,item:AdminCatalogControlItem) {
        self.organizationId=organizationId;self.item=item
        _model=StateObject(wrappedValue:AdminCatalogClassificationViewModel(repository:repository))
        _categories=StateObject(wrappedValue:AdminCatalogCategoryViewModel(repository:categories))
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(item.name) {
                    LabeledContent("Precio",value:item.priceText)
                    Text("Se conservan el origen, el precio, la unidad y los atributos. La categoría debe admitir todos los valores actuales. Los productos con variantes o familias requieren otra revisión.").font(.footnote).foregroundStyle(.secondary)
                }
                if model.phase == .editing || model.phase == .preparing {
                    Section("Elegir categoría") {
                        TextField("Buscar categoría o código",text:$query).submitLabel(.search).onSubmit { search() }
                        Button("Buscar") { search() }.disabled(categories.isLoading)
                        if let selected { LabeledContent("Seleccionada",value:selected.name) }
                        if categories.isLoading { ProgressView("Consultando categorías…") }
                        if let message=categories.message { Text(message).foregroundStyle(.orange) }
                        if categories.verified && categories.items.isEmpty { Text("No hay categorías para esta búsqueda.") }
                        ForEach(categories.items) { category in
                            Button { selected=category } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    Text(category.name)
                                    Text(category.statusTitle+" · "+category.hierarchyTitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }.disabled(!category.activePath)
                        }
                        if categories.nextCursor != nil {
                            Button("Cargar más categorías") { Task { await categories.load(organization:organizationId,query:query,more:true) } }.disabled(categories.isLoading)
                        }
                    }.disabled(model.busy)
                    Section("Motivo") {
                        TextField("Motivo del cambio",text:$reason,axis:.vertical).lineLimit(2...5)
                        Button("Preparar vista previa") {
                            guard let selected else { return }
                            Task { await model.prepare(organization:organizationId,item:item,category:selected,reason:reason,preservingSource:true) }
                        }.disabled(selected==nil || categories.isLoading || !categories.verified)
                    }.disabled(model.busy)
                }
                if let preview=model.preview,model.phase != .receipt {
                    Section("Revisar cambio") {
                        LabeledContent("Categoría actual",value:preview.candidate.previousCategory?.name ?? "Sin categoría")
                        LabeledContent("Nueva categoría",value:preview.candidate.category.name)
                        if let detail=preview.candidate.preservation {
                            LabeledContent("Origen",value:item.sourceTitle)
                            LabeledContent("Atributos que se conservan",value:String(detail.attributeCount))
                            LabeledContent("Obligatorios en destino",value:String(detail.requiredCount))
                            if let version=detail.templateVersion { LabeledContent("Versión de plantilla",value:version) }
                        }
                        Text(preview.candidate.categoryPath.reversed().map(\.name).joined(separator:" / ")).font(.footnote)
                        LabeledContent("Precio conservado",value:preview.candidate.currency+" "+preview.candidate.amount)
                        LabeledContent("Sucursal",value:preview.candidate.branchName ?? "Compartido en la actividad")
                        Text(preview.candidate.reason)
                        if model.phase == .review {
                            Button("Confirmar categoría") { confirm() }
                            Button("Editar propuesta") { model.edit();search() }
                        } else if model.phase == .uncertain {
                            Button("Comprobar confirmación") { confirm() }
                        }
                    }.disabled(model.busy)
                }
                if let receipt=model.receipt {
                    Section("Categoría actualizada") {
                        LabeledContent("Categoría",value:receipt.candidate.category.name)
                        if let detail=receipt.candidate.preservation {
                            LabeledContent("Origen",value:item.sourceTitle)
                            LabeledContent("Atributos conservados",value:String(detail.attributeCount))
                            LabeledContent("Obligatorios en destino",value:String(detail.requiredCount))
                            if let version=detail.templateVersion { LabeledContent("Versión de plantilla",value:version) }
                        }
                        Text("El cambio quedó registrado.")
                        LabeledContent("Versión",value:String(receipt.version))
                        Button("Volver al producto") { dismiss() }
                    }
                }
                if model.busy { ProgressView(model.phase == .preparing ? "Preparando revisión…" : "Confirmando categoría…") }
                if let message=model.message { Text(message).foregroundStyle(.orange) }
                if model.phase == .blocked { Button("Volver y actualizar producto") { dismiss() } }
            }
            .navigationTitle("Cambiar categoría").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy && model.phase != .uncertain {
                    ToolbarItem(placement:.cancellationAction) { Button("Cerrar") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(model.busy || model.phase == .uncertain)
        .task {
            model.restore(organization:organizationId,item:item)
            if model.phase == .editing { await categories.load(organization:organizationId) }
        }
        .onChange(of:scenePhase) { _,phase in
            if phase == .active { model.checkContext(organization:organizationId,item:item);if model.phase == .editing { search() } }
            else { selected=nil;categories.invalidate() }
        }
        .onChange(of:query) { _,_ in selected=nil;categories.invalidate() }
    }
    private func search() { selected=nil;Task { await categories.load(organization:organizationId,query:query) } }
    private func confirm() { Task { await model.confirm(organization:organizationId,item:item) } }
}

// Canonical quantity definitions and product packaging consultation
import SwiftUI
import Combine

private struct AdminCatalogQuantityRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminCatalogQuantityRepository)?=nil
}
private enum AdminCatalogQuantityRoute:Hashable { case unit(String), preview(String,Int) }
struct AdminCatalogQuantityView:View {
    let repository:any AdminCatalogQuantityRepository;let organizationId:String;let mode:AdminCatalogQuantityMode
    @StateObject private var model:AdminCatalogQuantityViewModel
    @State private var query=""
    @State private var countInput=""
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminCatalogQuantityRepository,organizationId:String,mode:AdminCatalogQuantityMode = .units) {
        self.repository=repository;self.organizationId=organizationId;self.mode=mode
        _model=StateObject(wrappedValue:AdminCatalogQuantityViewModel(repository:repository))
    }
    var body:some View {
        List {
            Section {
                if !mode.isDetail {
                    TextField(mode.isPackaging ? "Buscar presentación" : "Buscar unidad o símbolo",text:$query).submitLabel(.search).onSubmit { reload() }
                    Button("Buscar") { reload() }.disabled(model.isLoading)
                }
                if let count=mode.packageCount {
                    LabeledContent("Presentaciones por calcular",value:String(count))
                    if let page=model.page { LabeledContent("Vigencia consultada",value:date(page.asOf)) }
                } else {
                    Text(mode.isPackaging ? "Consulta las cantidades, conversiones y vigencias definidas para este producto. Una definición vigente no confirma existencias disponibles." : "Unidades de medida del negocio, con sus versiones y reglas de precisión.").font(.footnote).foregroundStyle(.secondary)
                }
                if model.isLoading { ProgressView("Consultando…") }
                if let message=model.message {
                    Text(message).foregroundStyle(.red)
                    Button("Intentar otra vez") { reload() }.disabled(model.isLoading)
                }
                if model.verified && model.units.isEmpty && model.packaging.isEmpty { Text(mode.isPackaging ? "No hay presentaciones para esta búsqueda." : "No hay unidades para esta búsqueda.").foregroundStyle(.secondary) }
            }
            if let product=model.page?.product {
                Section(product.name) {
                    if let u=product.catalogUnit { LabeledContent("Unidad registrada del producto",value:u.name) }
                    else { Text("El producto no tiene una unidad registrada en el catálogo.").foregroundStyle(.secondary) }
                    Text("La unidad registrada y las conversiones de cada presentación se consultan por separado.").font(.footnote).foregroundStyle(.secondary)
                }
                if case .packaging(let productID) = mode {
                    Section("Calcular unidades contenidas") {
                        TextField("Número de presentaciones",text:$countInput).keyboardType(.numberPad)
                        if let count=AdminCatalogQuantityWire.packageCount(countInput) {
                            NavigationLink("Calcular",value:AdminCatalogQuantityRoute.preview(productID,count))
                        } else if !countInput.isEmpty {
                            Text("Ingresa un entero entre 1 y 999999.").font(.footnote)
                        }
                    }
                }
            }
            ForEach(model.units) { unit in
                if mode.isDetail {
                    Section(unit.code) { unitDetail(unit) }
                } else {
                    NavigationLink(value:AdminCatalogQuantityRoute.unit(unit.id)) {
                        VStack(alignment:.leading,spacing:6) {
                            Text(unit.code+" · "+unit.symbol).font(.headline)
                            Text(unit.categoryTitle+" · v"+String(unit.version)).font(.caption)
                            Text(unit.effectiveNow ? "Vigente" : unit.statusTitle+" · Fuera de vigencia").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            ForEach(model.packaging) { p in
                Section(p.code+" · v"+String(p.version)) {
                    LabeledContent("Vigencia",value:p.effectiveNow ? "Vigente" : "Fuera de vigencia")
                    if let calculation=p.calculation {
                        switch calculation.status {
                        case .ready:
                            if let amount=calculation.amount,let target=p.containedUnit {
                                LabeledContent("Cantidad total",value:amount+" "+target.symbol)
                            }
                        case .unavailable: Text("Esta versión no tiene una conversión vigente que pueda utilizarse.").font(.footnote)
                        case .roundingRequired: Text("El resultado necesita redondeo y la unidad exige una cantidad exacta.").font(.footnote)
                        case .outOfRange: Text("La cantidad supera el máximo admitido para la unidad.").font(.footnote)
                        case .precisionLimit: Text("El redondeo al par pierde precisión con esta cantidad.").font(.footnote)
                        }
                    }
                    if p.issues.isEmpty,let s=p.packagingUnit,let t=p.containedUnit {
                        Text("1 "+s.symbol+" = "+p.quantityTitle+" "+t.symbol).font(.headline)
                    } else {
                        Text("Requiere revisión").foregroundStyle(.orange)
                        ForEach(p.issueTitles,id:\.self) { Text($0).font(.footnote) }
                    }
                    if let s=p.packagingUnit { NavigationLink("Unidad de presentación: "+s.code,value:AdminCatalogQuantityRoute.unit(s.id)) }
                    if let t=p.containedUnit { NavigationLink("Unidad contenida: "+t.code,value:AdminCatalogQuantityRoute.unit(t.id)) }
                    if let c=p.conversion { LabeledContent("Versión de conversión",value:String(c.version)) }
                    if let barcode=p.barcode { LabeledContent("Código de barras",value:barcode) }
                    LabeledContent("Desde",value:date(p.validFrom))
                    LabeledContent("Hasta",value:date(p.validUntil))
                }
            }
            if model.nextCursor != nil {
                Button("Cargar más") { Task { await model.load(organization:organizationId,mode:mode,query:query,more:true) } }.disabled(model.isLoading)
            }
        }
        .navigationDestination(for:AdminCatalogQuantityRoute.self) { route in
            switch route {
            case .unit(let id):AdminCatalogQuantityView(repository:repository,organizationId:organizationId,mode:.unit(id))
            case .preview(let id,let count):AdminCatalogQuantityView(repository:repository,organizationId:organizationId,mode:.packagingPreview(id,count))
            }
        }
        .navigationTitle(mode.packageCount != nil ? "Cálculo de presentaciones" : (mode.isPackaging ? "Presentaciones y unidades" : "Unidades de medida")).navigationBarTitleDisplayMode(.inline)
        .task(id:organizationId+"|"+mode.key) { await model.load(organization:organizationId,mode:mode,query:query) }
        .refreshable { await model.load(organization:organizationId,mode:mode,query:query) }
        .onChange(of:scenePhase) { _,phase in if phase == .active { reload() } else { model.invalidate() } }
        .onDisappear { model.invalidate() }
    }
    @ViewBuilder private func unitDetail(_ u:AdminCatalogQuantityUnit)->some View {
        LabeledContent("Símbolo",value:u.symbol)
        LabeledContent("Dimensión",value:u.categoryTitle)
        LabeledContent("Estado",value:u.statusTitle)
        LabeledContent("Versión",value:String(u.version))
        LabeledContent("Decimales",value:String(u.decimalScale))
        LabeledContent("Redondeo",value:u.roundingTitle)
        LabeledContent("Vigencia",value:u.effectiveNow ? "Vigente" : "Fuera de vigencia")
        LabeledContent("Desde",value:date(u.validFrom))
        LabeledContent("Hasta",value:u.validUntil.map(date) ?? "Sin fecha de fin")
    }
    private func date(_ value:String)->String { AdminCatalogControlWire.timestamp(value)?.formatted(date:.abbreviated,time:.shortened) ?? value }
    private func reload() { Task { await model.load(organization:organizationId,mode:mode,query:query) } }
}
extension EnvironmentValues {
    var adminCatalogQuantityRepository: (any AdminCatalogQuantityRepository)? {
        get { self[AdminCatalogQuantityRepositoryKey.self] }
        set { self[AdminCatalogQuantityRepositoryKey.self]=newValue }
    }
}
@MainActor final class AdminCatalogQuantityViewModel: ObservableObject {
    @Published private(set) var units: [AdminCatalogQuantityUnit]=[]
    @Published private(set) var packaging: [AdminCatalogPackagingLevel]=[]
    @Published private(set) var page: AdminCatalogQuantityPage?
    @Published private(set) var nextCursor: String?
    @Published private(set) var isLoading=false
    @Published private(set) var message: String?
    @Published private(set) var verified=false
    private let repository: any AdminCatalogQuantityRepository
    private var generation=0
    private var frozen: String?
    private var appliedQuery=""
    private var appliedMode:AdminCatalogQuantityMode = .units
    private var membership: String?
    init(repository: any AdminCatalogQuantityRepository) { self.repository=repository }
    func invalidate() {
        generation+=1;units=[];packaging=[];page=nil;nextCursor=nil;isLoading=false;message=nil;verified=false;frozen=nil;membership=nil;appliedQuery=""
    }
    func load(organization: String,mode:AdminCatalogQuantityMode = .units,query: String="",more: Bool=false) async {
        if more && (isLoading || nextCursor==nil) { return }
        let cursor=more ? nextCursor : nil
        if !more { invalidate() }
        generation+=1;let request=generation;isLoading=true;message=nil
        defer { if request==generation { isLoading=false } }
        do {
            let context=try repository.context(organizationId:organization)
            if more && (frozen != context || appliedQuery != query || appliedMode != mode) { throw AdminCatalogControlError.contextChanged }
            let value=try await repository.read(organizationId:organization,mode:mode,query:query,after:cursor)
            try value.validate(organization:organization,mode:mode,after:cursor)
            guard request==generation,!Task.isCancelled else { return }
            guard try repository.context(organizationId:organization)==context,!more || membership==value.actorMembershipId else { throw AdminCatalogControlError.contextChanged }
            if more {
                guard Set(units.map(\.id)+packaging.map(\.id)).isDisjoint(with:value.ids),page?.product==value.product else { throw AdminCatalogControlError.invalidResponse }
                units+=value.units;packaging+=value.packaging
            } else { units=value.units;packaging=value.packaging }
            page=value;nextCursor=value.nextCursor;frozen=context;membership=value.actorMembershipId;appliedQuery=query;appliedMode=mode;verified=true
        } catch {
            guard request==generation,!Task.isCancelled else { return }
            units=[];packaging=[];page=nil;nextCursor=nil;verified=false;frozen=nil;membership=nil
            message=(error as? AdminCatalogControlError)?.errorDescription ?? AdminCatalogControlError.unavailable.errorDescription
        }
    }
}
