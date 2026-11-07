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
    @Environment(\.adminCatalogPriceRepository) private var priceRepository
    @State private var priceItem: AdminCatalogControlItem?
    @StateObject private var model: AdminCatalogControlViewModel
    @State private var query=""
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminCatalogControlRepository,organizationId: String,itemId: String?=nil,canChangePrices: Bool=false) {
        self.repository=repository;self.organizationId=organizationId;self.itemId=itemId;self.canChangePrices=canChangePrices
        _model=StateObject(wrappedValue:AdminCatalogControlViewModel(repository:repository))
    }
    var body: some View {
        List {
            Section {
                if itemId==nil {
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
                        if canChangePrices,priceRepository != nil,item.effectiveNow,
                           ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"].contains(item.status) {
                            Button("Cambiar precio") { priceItem=item }
                        }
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
            case .item(let id): AdminCatalogControlView(repository:repository,organizationId:organizationId,itemId:id,canChangePrices:canChangePrices)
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
