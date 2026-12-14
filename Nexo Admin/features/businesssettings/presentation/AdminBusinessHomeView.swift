//
//  AdminBusinessHomeView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 2/6/26.
//

import SwiftUI
import UniformTypeIdentifiers
import Combine

struct AdminBusinessHomeView: View {
    @ObservedObject var sessionStore: AuthSessionStore
    @StateObject private var viewModel: AdminBusinessViewModel
    @StateObject private var catalogViewModel: AdminCatalogViewModel
    let profileCapabilityRepository: any AdminProfileCapabilityRepository
    let inventoryRepository: any AdminInventoryRepository
    let procurementRepository: any AdminProcurementRepository
    let foundationRepository: any AdminFoundationRepository
    let financeControlRepository: any AdminFinanceControlRepository
    let accountingControlRepository: any AdminAccountingControlRepository

    @Environment(\.adminCatalogControlRepository) private var catalogControlRepository
    @Environment(\.adminFoundationControlRepository) private var foundationControlRepository

    @State private var selectedFocus: AdminBusinessHomeFocus = .setup

    private let businessHomePermissions: Set<String> = [
        PermissionCatalog.organizationView, "business.full_access"
    ]

    private let catalogPermissions: Set<String> = [
        PermissionCatalog.catalogLocalView,
        PermissionCatalog.catalogLocalCopyFromMaster,
        PermissionCatalog.catalogLocalRequestNewItem
    ]

    private let inventoryPermissions: Set<String> = [
        PermissionCatalog.inventoryView, "business.inventory.view", "business.full_access"
    ]

    init(
        sessionStore: AuthSessionStore,
        repository: any AdminBusinessRepository,
        profileCapabilityRepository: any AdminProfileCapabilityRepository,
        catalogRepository: any AdminCatalogRepository,
        inventoryRepository: any AdminInventoryRepository,
        procurementRepository: any AdminProcurementRepository,
        foundationRepository: any AdminFoundationRepository,
        financeControlRepository: any AdminFinanceControlRepository,
        accountingControlRepository: any AdminAccountingControlRepository
    ) {
        self.sessionStore = sessionStore
        _viewModel = StateObject(wrappedValue: AdminBusinessViewModel(repository: repository))
        _catalogViewModel = StateObject(wrappedValue: AdminCatalogViewModel(repository: catalogRepository))
        self.profileCapabilityRepository = profileCapabilityRepository
        self.inventoryRepository = inventoryRepository
        self.procurementRepository = procurementRepository
        self.foundationRepository = foundationRepository
        self.financeControlRepository = financeControlRepository
        self.accountingControlRepository = accountingControlRepository
    }

    var body: some View {
        NavigationStack {
            if canViewBusinessOverview {
                content
                    .navigationTitle("Negocio")
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar { toolbarContent }
                    .task(id: selectedFocus) { await loadForSelectedFocus() }
                    .refreshable { await refreshAll() }
            } else if canViewCatalog {
                VStack(spacing: 20) {
                    catalogControlDestination
                    if canViewProfileCapabilities {
                        NavigationLink("Perfiles y capacidades") {
                            AdminProfileCapabilityGovernanceView(repository: profileCapabilityRepository,
                                permissions: sessionStore.effectivePermissions)
                        }
                    }
                    if canViewFoundationControls {
                        NavigationLink("Fundamentos compartidos") { foundationControlDestination }
                    }
                }
                .navigationTitle("Negocio")
            } else if canViewFoundationControls {
                VStack {
                    if canViewProfileCapabilities {
                        NavigationLink("Perfiles y capacidades") {
                            AdminProfileCapabilityGovernanceView(repository: profileCapabilityRepository,
                                permissions: sessionStore.effectivePermissions)
                        }
                    }
                    foundationControlDestination
                }
            } else if canViewProfileCapabilities {
                AdminProfileCapabilityGovernanceView(
                    repository: profileCapabilityRepository,
                    permissions: sessionStore.effectivePermissions
                )
            } else {
                permissionDeniedContent
                    .navigationTitle("Negocio")
            }
        }
        .safeAreaInset(edge: .top) {
            if let feedback = feedbackMessage {
                AdminBusinessFeedbackBanner(
                    kind: feedback.kind,
                    message: feedback.message,
                    dismiss: dismissMessages
                )
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: feedbackMessage?.message)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            NexoAdminUXRefreshButton(isLoading: isBusy) {
                Task { await refreshAll() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading && viewModel.overview == nil {
            NexoAdminUXLoadingState(
                title: "Preparando el negocio…",
                message: "Estamos cargando configuración, catálogo y readiness."
            )
            .background(Color(.systemGroupedBackground))
        } else if let overview = viewModel.overview {
            loadedContent(overview)
        } else if let error = viewModel.errorMessage ?? catalogViewModel.errorMessage {
            centeredState(
                systemImage: "wifi.exclamationmark",
                title: "No se pudo cargar el negocio",
                message: error,
                actionTitle: "Reintentar",
                action: { Task { await refreshAll() } }
            )
        } else {
            centeredState(
                systemImage: "building.2.crop.circle",
                title: "Sin datos de negocio",
                message: "No encontramos la configuración de la organización activa. Revisa la sesión, la conexión o vuelve a cargar.",
                actionTitle: "Volver a cargar",
                action: { Task { await refreshAll() } }
            )
        }
    }

    private var permissionDeniedContent: some View {
        centeredState(
            systemImage: "lock.fill",
            title: "Sin permiso",
            message: "Tu usuario no tiene permisos para ver la configuración del negocio. El backend también valida cada acción.",
            actionTitle: nil,
            action: nil
        )
    }

    private func centeredState(
        systemImage: String,
        title: String,
        message: String,
        actionTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        VStack {
            Spacer(minLength: 24)
            NexoAdminUXEmptyState(
                systemImage: systemImage,
                title: title,
                message: message,
                actionTitle: actionTitle,
                action: action
            )
            .padding(.horizontal, 20)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func loadedContent(_ overview: AdminBusinessOverview) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                NexoAdminUXHeroCard(
                    eyebrow: "Panel del negocio",
                    title: overview.business.displayName,
                    subtitle: overview.business.fiscalSummary,
                    systemImage: "building.2.crop.circle",
                    badgeTitle: heroBadgeTitle(for: overview),
                    badgeSystemImage: overview.ready ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                    isBusy: isBusy
                )

                AdminBusinessFocusPicker(selection: $selectedFocus, canViewCatalog: canViewCatalog)

                if selectedFocus.includes(.setup) {
                    AdminBusinessPriorityCard(
                        overview: overview,
                        primaryAction: primaryAction(from: overview.nextActions),
                        readinessDestination: {
                            AdminBusinessReadinessView(viewModel: viewModel)
                        }
                    )

                    AdminBusinessMetricStrip(counts: overview.counts)

                    operationsSection
                }

                if selectedFocus.includes(.catalog), canViewCatalog {
                    NavigationLink("Consultar catálogo del negocio") { catalogControlDestination }
                }

                if selectedFocus.includes(.platform) {
                    platformSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
    }
    
    private func heroBadgeTitle(for overview: AdminBusinessOverview) -> String {
        if overview.ready {
            return "Operable · \(overview.business.status.title)"
        }

        return overview.overallStatus.title
    }

    private var operationsSection: some View {
        NexoAdminUXCard {
            NexoAdminUXSectionHeader(
                "Configuración operativa",
                subtitle: "Lo necesario para que Business venda, cobre y emita sin depender de soporte.",
                systemImage: "building.2"
            )

            VStack(spacing: 10) {
                NexoAdminUXNavigationTile(
                    title: "Datos del negocio",
                    subtitle: "Razón social, nombre comercial, moneda y zona horaria.",
                    systemImage: "building.columns"
                ) {
                    AdminBusinessProfileView(
                        viewModel: viewModel,
                        permissions: sessionStore.effectivePermissions
                    )
                }

                NexoAdminUXNavigationTile(
                    title: "Actividades",
                    subtitle: "Retail, technology, hardware, bookstore, service repair or mixed.",
                    systemImage: "square.stack.3d.up"
                ) {
                    AdminActivitiesView(
                        viewModel: viewModel,
                        permissions: sessionStore.effectivePermissions
                    )
                }

                NexoAdminUXNavigationTile(
                    title: "Sucursales y ubicación",
                    subtitle: "Dirección, privacidad, horario y puntos operativos.",
                    systemImage: "mappin.and.ellipse"
                ) {
                    AdminBranchesView(
                        viewModel: viewModel,
                        permissions: sessionStore.effectivePermissions
                    )
                }

                NexoAdminUXNavigationTile(
                    title: "Puntos de emisión",
                    subtitle: "Establecimiento, punto de emisión, secuencial y estado.",
                    systemImage: "number.square"
                ) {
                    AdminEmissionPointsView(
                        viewModel: viewModel,
                        permissions: sessionStore.effectivePermissions
                    )
                }

                if canViewInventory {
                    NexoAdminUXNavigationTile(
                        title: "Inventario Pro",
                        subtitle: "Configura control, stock mínimo, existencias y auditoría por sucursal.",
                        systemImage: "shippingbox.and.arrow.backward"
                    ) {
                        AdminInventoryView(
                            repository: inventoryRepository,
                            branches: viewModel.branches,
                            activities: viewModel.activities,
                            permissions: sessionStore.effectivePermissions
                        )
                    }
                }

                if canViewProcurement {
                    NexoAdminUXNavigationTile(
                        title: "Compras y proveedores",
                        subtitle: "Órdenes, recepciones, documentos, cuentas por pagar, pagos y conciliación.",
                        systemImage: "shippingbox.and.arrow.forward"
                    ) {
                        AdminProcurementHomeView(
                            foundationRepository: foundationRepository,
                            procurementRepository: procurementRepository,
                            permissions: sessionStore.effectivePermissions,
                            expected: APICommandContext(organizationId: sessionStore.activeOrganization?.id ?? "",
                                userId: sessionStore.currentUser?.id ?? "", sessionId: sessionStore.currentSession?.id ?? "")
                        )
                        .id((sessionStore.activeOrganization?.id ?? "") + "|" +
                            (sessionStore.currentUser?.id ?? "") + "|" +
                            (sessionStore.currentSession?.id ?? "") + "|" +
                            sessionStore.effectivePermissions.sorted().joined(separator: ","))
                    }
                }

                if canViewFinanceControl {
                    NexoAdminUXNavigationTile(
                        title: "Control financiero",
                        subtitle: "Entidades, políticas, periodos, importaciones, conciliación, cutover y evidencia.",
                        systemImage: "chart.line.text.clipboard"
                    ) {
                        AdminFinanceControlSurfaceView(
                            effectivePermissions: sessionStore.effectivePermissions,
                            repository: financeControlRepository
                        )
                    }
                }

                if canViewAccountingControl {
                    NexoAdminUXNavigationTile(
                        title: "Control contable",
                        subtitle: "Políticas, ledger, auditoría, conciliaciones, cierres, contador, snapshots y multicaja.",
                        systemImage: "books.vertical.fill"
                    ) {
                        AdminAccountingControlSurfaceView(
                            expectedOrganizationId: sessionStore.activeOrganization?.id
                                ?? sessionStore.selectedOrganizationId,
                            effectivePermissions: sessionStore.effectivePermissions,
                            repository: accountingControlRepository
                        )
                    }
                }


                NexoAdminUXNavigationTile(
                    title: "Readiness operativo",
                    subtitle: "Checklist humano antes de vender, cobrar y emitir documentos.",
                    systemImage: "checklist.checked"
                ) {
                    AdminBusinessReadinessView(viewModel: viewModel)
                }
            }
        }
    }

    private var platformSection: some View {
        NexoAdminUXCard {
            NexoAdminUXSectionHeader(
                "Plataforma",
                subtitle: "Módulos activos, contexto operativo y readiness técnico del negocio.",
                systemImage: "puzzlepiece.extension"
            )

            if canViewProfileCapabilities {
                NexoAdminUXNavigationTile(
                    title: "Perfiles y capacidades",
                    subtitle: "Relaciones, readiness, historial y ciclo de vida gobernado.",
                    systemImage: "person.3.sequence.fill"
                ) {
                    AdminProfileCapabilityGovernanceView(
                        repository: profileCapabilityRepository,
                        permissions: sessionStore.effectivePermissions
                    )
                }
            }

            if canViewFoundationControls {
                NexoAdminUXNavigationTile(title: "Fundamentos compartidos",
                    subtitle: "Estado e historial de los once fundamentos de la organización.",
                    systemImage: "square.grid.3x3") {
                    foundationControlDestination
                }
            }

            NexoAdminUXNavigationTile(
                title: "Módulos y foundation",
                subtitle: "Business Context, módulos activos, catalog revision, realtime y problemas técnicos.",
                systemImage: "puzzlepiece.extension"
            ) {
                AdminFoundationHomeView(
                    viewModel: AdminFoundationViewModel(
                        repository: foundationRepository,
                        permissions: sessionStore.effectivePermissions
                    )
                )
            }
        }
    }

    private var canViewFoundationControls: Bool {
        sessionStore.effectivePermissions.contains("foundations.control.view")
    }
    @ViewBuilder
    private var foundationControlDestination: some View {
        if let foundationControlRepository {
            AdminFoundationControlView(repository: foundationControlRepository,
                organizationId: sessionStore.activeOrganization?.id ?? "", canConfigure: sessionStore.effectivePermissions.contains("foundations.configuration.manage"))
            .id((sessionStore.activeOrganization?.id ?? "") + "|" +
                (sessionStore.currentUser?.id ?? "") + "|" +
                (sessionStore.currentSession?.id ?? "") + "|" +
                sessionStore.effectivePermissions.sorted().joined(separator: ","))
        } else { Text("No se pudo preparar la consulta de fundamentos.") }
    }

    @ViewBuilder
    private var catalogControlDestination: some View {
        if let repository = catalogControlRepository,
           let organization = sessionStore.activeOrganization?.id {
            AdminCatalogControlView(repository: repository, organizationId: organization,
                canChangePrices: sessionStore.effectivePermissions.contains("catalog.price.manage"),
                canAdopt: sessionStore.effectivePermissions.contains("catalog.adopt"),
                canPublish: sessionStore.effectivePermissions.contains("catalog.local.publish"),
                canArchive: sessionStore.effectivePermissions.contains("catalog.local.archive"),
                canChangeCategory: sessionStore.effectivePermissions.contains("catalog.category.change"))
                .id(organization + "|" + (sessionStore.currentUser?.id ?? "") + "|" + (sessionStore.currentSession?.id ?? "") + "|" +
                    sessionStore.effectivePermissions.sorted().joined(separator: ","))
        } else { Text("Selecciona un negocio para consultar su catálogo.") }
    }

    private var canViewBusinessOverview: Bool {
        PermissionSet(values: sessionStore.effectivePermissions).canAny(businessHomePermissions)
    }

    private var canViewProfileCapabilities: Bool {
        AdminProfileCapabilityAuthorization(
            permissions: sessionStore.effectivePermissions
        ).canReadAnything
    }

    private var canViewCatalog: Bool {
        sessionStore.effectivePermissions.contains("catalog.local.view")
    }

    private var canViewInventory: Bool {
        PermissionSet(values: sessionStore.effectivePermissions).canAny(inventoryPermissions)
    }

    private var canViewProcurement: Bool {
        let permissions = sessionStore.effectivePermissions
        return AdminSupplierAccess.canView(permissions)
            || AdminPurchaseOrderAccess.canView(permissions)
            || AdminPurchaseReceiptAccess.canView(permissions)
            || AdminSupplierDocumentAccess.canView(permissions)
            || AdminPayableAccess.canEnter(permissions)
            || AdminSupplierPaymentAccess.canView(permissions)
            || AdminSupplierStatementAccess.canView(permissions)
            || AdminProcurementExportAccess.canViewCatalog(permissions)
            || AdminProcurementReadinessAccess.allows(permissions)
    }

    private var canViewFinanceControl: Bool {
        AdminFinanceControlAccessPolicy(
            effectivePermissions: sessionStore.effectivePermissions
        ).canViewSurface
    }


    private var canViewAccountingControl: Bool {
        AdminAccountingControlAccessPolicy(
            effectivePermissions: sessionStore.effectivePermissions
        ).canViewSurface
    }

    private var isBusy: Bool {
        viewModel.isLoading || catalogViewModel.isLoading
    }

    private var feedbackMessage: AdminBusinessFeedback? {
        if let error = viewModel.errorMessage ?? catalogViewModel.errorMessage {
            return AdminBusinessFeedback(kind: .error, message: error)
        }
        if let success = viewModel.successMessage ?? catalogViewModel.successMessage {
            return AdminBusinessFeedback(kind: .success, message: success)
        }
        return nil
    }

    private func loadForSelectedFocus() async {
        if viewModel.overview == nil {
            await viewModel.load()
        }
        // Catalogue reads are owned by the verified catalogue destination.
    }

    private func refreshAll() async {
        await viewModel.refresh()
        // The catalogue destination manages its own refresh and session context.
    }

    private func dismissMessages() {
        viewModel.errorMessage = nil
        viewModel.successMessage = nil
        catalogViewModel.errorMessage = nil
        catalogViewModel.successMessage = nil
    }

    private func primaryAction(from actions: [AdminBusinessNextAction]) -> AdminBusinessNextAction? {
        actions.first(where: { $0.required }) ?? actions.first
    }
}

private enum AdminBusinessHomeFocus: String, CaseIterable, Identifiable {
    case setup
    case catalog
    case platform
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .setup:
            return "Base"
        case .catalog:
            return "Catálogo"
        case .platform:
            return "Plataforma"
        case .all:
            return "Todo"
        }
    }

    func includes(_ focus: AdminBusinessHomeFocus) -> Bool {
        self == .all || self == focus
    }
}

private struct AdminBusinessFeedback: Equatable {
    let kind: AdminBusinessFeedbackKind
    let message: String
}

private enum AdminBusinessFeedbackKind: Equatable {
    case success
    case error

    var tone: NexoAdminUXInlineMessage.Tone {
        switch self {
        case .success:
            return .success
        case .error:
            return .danger
        }
    }

    var title: String {
        switch self {
        case .success:
            return "Listo"
        case .error:
            return "No se pudo completar"
        }
    }
}

private struct AdminBusinessFeedbackBanner: View {
    let kind: AdminBusinessFeedbackKind
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            NexoAdminUXInlineMessage(
                title: kind.title,
                message: message,
                tone: kind.tone
            )

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.thinMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar mensaje")
        }
    }
}

private struct AdminBusinessFocusPicker: View {
    @Binding var selection: AdminBusinessHomeFocus
    let canViewCatalog: Bool

    private var visibleCases: [AdminBusinessHomeFocus] {
        AdminBusinessHomeFocus.allCases.filter { focus in
            focus != .catalog || canViewCatalog
        }
    }

    var body: some View {
        Picker("Sección", selection: $selection) {
            ForEach(visibleCases) { focus in
                Text(focus.title).tag(focus)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: canViewCatalog) { _, newValue in
            if !newValue && selection == .catalog {
                selection = .setup
            }
        }
        .accessibilityLabel("Filtrar secciones del negocio")
    }
}

private struct AdminBusinessPriorityCard<ReadinessDestination: View>: View {
    let overview: AdminBusinessOverview
    let primaryAction: AdminBusinessNextAction?
    let readinessDestination: () -> ReadinessDestination

    var body: some View {
        NexoAdminUXCard {
            NexoAdminUXSectionHeader(
                "Prioridad ahora",
                subtitle: overview.ready ? "La base operativa está lista. Mantén el readiness revisado antes del piloto." : "Resuelve primero lo que bloquea operación, ventas o emisión documental.",
                systemImage: overview.ready ? "checkmark.seal" : "exclamationmark.triangle"
            )

            if let primaryAction {
                AdminBusinessActionSummary(action: primaryAction)
            } else {
                NexoAdminUXInlineMessage(
                    title: "Sin pendientes críticos",
                    message: "La configuración mínima está lista. El siguiente paso es validar el flujo real desde Business.",
                    tone: .success
                )
            }

            NexoAdminUXNavigationTile(
                title: "Ver readiness completo",
                subtitle: "Revisa checks, bloqueos y recomendaciones antes del piloto.",
                systemImage: "checklist.checked"
            ) {
                readinessDestination()
            }
        }
    }
}

private struct AdminBusinessActionSummary: View {
    let action: AdminBusinessNextAction

    var body: some View {
        NexoAdminUXInlineMessage(
            title: action.required ? "Bloqueante · \(action.status.title)" : "Recomendado · \(action.status.title)",
            message: "\(action.action)\n\(action.code.readableSnakeCase)",
            tone: action.required ? .danger : .warning
        )
    }
}

private struct AdminBusinessMetricStrip: View {
    let counts: AdminBusinessFoundationCounts

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            NexoAdminUXMetricTile(
                title: "Actividades",
                value: "\(counts.activeActivities)/\(counts.totalActivities)",
                subtitle: "activas configuradas",
                systemImage: "square.stack.3d.up"
            )
            NexoAdminUXMetricTile(
                title: "Sucursales",
                value: "\(counts.activeBranches)/\(counts.totalBranches)",
                subtitle: "puntos operativos",
                systemImage: "mappin.and.ellipse"
            )
            NexoAdminUXMetricTile(
                title: "Emisión",
                value: "\(counts.activeEmissionPoints)/\(counts.totalEmissionPoints)",
                subtitle: "puntos SRI",
                systemImage: "number.square"
            )
            NexoAdminUXMetricTile(
                title: "Readiness",
                value: "\(counts.readyChecks)/\(counts.readinessChecks)",
                subtitle: "checks listos",
                systemImage: "checklist.checked"
            )
        }
    }
}

private struct AdminBusinessCatalogPanel: View {
    @ObservedObject var sessionStore: AuthSessionStore
    @ObservedObject var viewModel: AdminCatalogViewModel

    var body: some View {
        NexoAdminUXCard {
            NexoAdminUXSectionHeader(
                "Catálogo del negocio",
                subtitle: "Lo que Business puede vender. El maestro se copia; precio e impuestos se gobiernan localmente.",
                systemImage: "square.grid.2x2"
            )

            if viewModel.isLoading && viewModel.localItems.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Cargando catálogo…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                catalogSummary
                AdminCatalogDiagnosticsCard(
                    diagnostics: viewModel.diagnostics,
                    catalogRevision: nil
                )
                catalogActions
                recentCatalogItems
                recentCatalogRequests
            }
        }
    }

    private var catalogSummary: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            NexoAdminUXMetricTile(
                title: "Ítems activos",
                value: "\(viewModel.activeItemsCount)",
                subtitle: "listos para vender",
                systemImage: "checkmark.seal"
            )
            NexoAdminUXMetricTile(
                title: "Solicitudes",
                value: "\(viewModel.pendingRequestsCount)",
                subtitle: "pendientes o con información requerida",
                systemImage: "tray.full"
            )
        }
    }

    private var catalogActions: some View {
        VStack(spacing: 10) {
            NexoAdminUXNavigationTile(
                title: "Catálogo local",
                subtitle: "Buscar, editar precio, tax profile, activar o desactivar.",
                systemImage: "shippingbox"
            ) {
                AdminCatalogLocalItemsView(sessionStore: sessionStore, viewModel: viewModel)
            }

            NexoAdminUXNavigationTile(
                title: "Copiar desde maestro",
                subtitle: "Traer productos gobernados sin ensuciar datos globales.",
                systemImage: "doc.on.doc"
            ) {
                AdminCatalogMasterSearchView(sessionStore: sessionStore, viewModel: viewModel)
            }

            NexoAdminUXNavigationTile(
                title: "Solicitudes de catálogo",
                subtitle: "Pedir productos o servicios que no existen en el maestro.",
                systemImage: "plus.message"
            ) {
                AdminCatalogRequestsView(sessionStore: sessionStore, viewModel: viewModel)
            }
        }
    }

    private var recentCatalogItems: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdminBusinessSubsectionHeader(title: "Productos recientes", count: viewModel.localItems.count)

            if viewModel.localItems.isEmpty {
                NexoAdminUXInlineMessage(
                    title: "Sin catálogo local",
                    message: "Copia productos del maestro o crea una solicitud para preparar lo que Business podrá vender.",
                    tone: .info
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.localItems.prefix(4).enumerated()), id: \.element.id) { index, item in
                        NavigationLink {
                            AdminCatalogLocalItemDetailView(
                                sessionStore: sessionStore,
                                viewModel: viewModel,
                                item: item
                            )
                        } label: {
                            AdminCatalogItemRow(item: item)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < min(viewModel.localItems.count, 4) - 1 {
                            Divider()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var recentCatalogRequests: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdminBusinessSubsectionHeader(title: "Solicitudes recientes", count: viewModel.requests.count)

            if viewModel.requests.isEmpty {
                NexoAdminUXInlineMessage(
                    title: "Sin solicitudes pendientes",
                    message: "Cuando falte un producto o servicio del maestro, quedará aquí para seguimiento.",
                    tone: .success
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.requests.prefix(3).enumerated()), id: \.element.id) { index, request in
                        NavigationLink {
                            AdminCatalogRequestDetailView(viewModel: viewModel, request: request)
                        } label: {
                            AdminCatalogRequestRow(request: request)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < min(viewModel.requests.count, 3) - 1 {
                            Divider()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }
}

private struct AdminBusinessSubsectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text("\(count)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.10), in: Capsule())
            Spacer(minLength: 0)
        }
    }
}

private struct AdminFoundationControlRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminFoundationControlRepository)? = nil
}
extension EnvironmentValues {
    var adminFoundationControlRepository: (any AdminFoundationControlRepository)? {
        get { self[AdminFoundationControlRepositoryKey.self] }
        set { self[AdminFoundationControlRepositoryKey.self] = newValue }
    }
}

@MainActor
final class AdminFoundationControlViewModel: ObservableObject {
    @Published private(set) var workspace: AdminFoundationControlWorkspace?
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    private let repository: any AdminFoundationControlRepository
    private var generation = 0
    init(repository: any AdminFoundationControlRepository) { self.repository = repository }
    func invalidate() { generation += 1; workspace = nil; isLoading = false; message = nil }
    func load(organizationId: String) async {
        generation += 1; let request = generation
        workspace = nil; message = nil; isLoading = true
        defer { if generation == request { isLoading = false } }
        do {
            let value = try await repository.load(organizationId: organizationId)
            try value.validate(organization: organizationId)
            guard generation == request, !Task.isCancelled else { return }
            workspace = value
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            workspace = nil
            message = (error as? AdminFoundationControlError)?.errorDescription ?? AdminFoundationControlError.unavailable.errorDescription
        }
    }
}

struct AdminFoundationControlView: View {
    let canConfigure: Bool
    @Environment(\.adminFoundationConfigurationRepository) private var configurationRepository
    @StateObject private var model: AdminFoundationControlViewModel
    let organizationId: String
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminFoundationControlRepository, organizationId: String, canConfigure: Bool = false) {
        self.canConfigure = canConfigure
        self.organizationId = organizationId
        _model = StateObject(wrappedValue: AdminFoundationControlViewModel(repository: repository))
    }
    var body: some View {
        List {
            Section {
                if canConfigure, let configurationRepository {
                    NavigationLink("Configurar fundamentos") {
                        AdminFoundationConfigurationCatalogView(repository: configurationRepository, organizationId: organizationId)
                    }
                }
                Text("Consulta el estado y el historial de los fundamentos de tu organización.")
                    .foregroundStyle(.secondary)
                Button { Task { await model.load(organizationId: organizationId) } } label: {
                    Label(model.isLoading ? "Actualizando…" : "Actualizar estado", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                if model.isLoading { ProgressView("Consultando fundamentos") }
                if let message = model.message { Text(message).foregroundStyle(.red).accessibilityIdentifier("foundation-error") }
            }
            if let workspace = model.workspace {
                ForEach(workspace.foundations) { item in
                    Section(item.code + " · " + item.title) {
                        Label(item.verifiable ? "Estado consultado" : "Requiere revisión",
                              systemImage: item.verifiable ? "checkmark.circle" : "exclamationmark.triangle")
                        Text(item.hasOrganizationRecords ? "Hay registros de esta organización." : "Sin registros de esta organización.")
                            .foregroundStyle(.secondary)
                        if item.controls.isEmpty { Text("Sin historial de configuración registrado.").foregroundStyle(.secondary) }
                        ForEach(item.controls) { control in
                            LabeledContent("Versión \(control.version)", value: status(control.status))
                        }
                        if item.controlHistoryTruncated { Text("Se muestran las 20 versiones más recientes.").foregroundStyle(.secondary) }
                        DisclosureGroup("Detalle técnico") {
                            LabeledContent("Responsable", value: item.canonicalOwner)
                            ForEach(item.relations) { row in
                                LabeledContent(row.relation, value: row.boundaryOnly ? "Fuera del alcance operativo" :
                                    (!row.available ? "No verificable" : "\(row.count ?? 0)\(row.truncated ? "+" : "") registros"))
                                    .font(.caption)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Fundamentos compartidos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: organizationId) { await model.load(organizationId: organizationId) }
        .refreshable { await model.load(organizationId: organizationId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load(organizationId: organizationId) } }
            else { model.invalidate() }
        }
        .onDisappear { model.invalidate() }
    }
    private func status(_ value: String) -> String {
        switch value { case "DRAFT": return "Borrador"; case "ACTIVE": return "Activa";
        case "SUPERSEDED": return "Sustituida"; default: return "Retirada" }
    }
}

import CryptoKit

@MainActor
final class AdminFoundationConfigurationJournal {
    private static var leases:Set<String>=[]
    private let root:URL
    init(root:URL?=nil) {
        self.root=root ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("FoundationConfigurationCommands",isDirectory:true)
    }
    func file(_ context:String)->URL {
        let key=SHA256.hash(data:Data(context.utf8)).map { String(format:"%02x",$0) }.joined()
        return root.appendingPathComponent(key+".json")
    }
    func load(_ context:String)throws->AdminConfigurationPending? {
        let url=file(context)
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        let value=try JSONDecoder().decode(AdminConfigurationPending.self,from:Data(contentsOf:url))
        guard value.context==context else { throw AdminFoundationControlError.contextChanged }
        try value.preview.validate(organization:value.organizationId,proposal:value.proposal,requireCurrent:false,allowHistoricalLifecycle:true)
        return value
    }
    private func write(_ data:Data,to url:URL)throws {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var directory=root;var values=URLResourceValues();values.isExcludedFromBackup=true
        try directory.setResourceValues(values)
        try data.write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        guard try Data(contentsOf:url)==data else { throw AdminFoundationControlError.unavailable }
    }
    func save(_ pending:AdminConfigurationPending)throws {
        if let existing=try load(pending.context),existing != pending { throw AdminFoundationControlError.invalidResponse }
        try write(JSONEncoder().encode(pending),to:file(pending.context))
    }
    func complete(_ pending:AdminConfigurationPending,receipt:AdminConfigurationReceipt)throws {
        guard try load(pending.context)==pending else { throw AdminFoundationControlError.invalidResponse }
        try receipt.validate(organization:pending.organizationId,preview:pending.preview,key:pending.key)
        try write(JSONEncoder().encode(receipt),to:root.appendingPathComponent("receipt-"+receipt.commandId.uuidString.lowercased()+".json"))
        try FileManager.default.removeItem(at:file(pending.context))
    }
    func acquire(_ context:String)->Bool { Self.leases.insert(file(context).path).inserted }
    func release(_ context:String) { Self.leases.remove(file(context).path) }
}

private struct AdminFoundationConfigurationRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminFoundationConfigurationRepository)? = nil
}
extension EnvironmentValues {
    var adminFoundationConfigurationRepository: (any AdminFoundationConfigurationRepository)? {
        get { self[AdminFoundationConfigurationRepositoryKey.self] }
        set { self[AdminFoundationConfigurationRepositoryKey.self]=newValue }
    }
}
@MainActor
final class AdminFoundationConfigurationViewModel: ObservableObject {
    @Published private(set) var preview: AdminConfigurationPreview?
    @Published private(set) var receipt: AdminConfigurationReceipt?
    @Published private(set) var exportData:Data?
    @Published private(set) var pending: AdminConfigurationPending?
    @Published private(set) var busy=false
    @Published private(set) var blocked=false
    @Published private(set) var message: String?
    private let repository: any AdminFoundationConfigurationRepository
    private let journal:AdminFoundationConfigurationJournal
    private var generation=0
    private var proposed: AdminConfigurationProposal?
    init(repository:any AdminFoundationConfigurationRepository,journalDirectory:URL?=nil) {
        self.repository=repository;self.journal=AdminFoundationConfigurationJournal(root:journalDirectory)
    }
    func invalidate() { generation+=1;preview=nil;receipt=nil;exportData=nil;busy=false;proposed=nil;message=nil }
    func restore(organization:String) {
        do {
            let context=try repository.context(organizationId:organization)
            guard let value=try journal.load(context) else { pending=nil;blocked=false;return }
            guard value.context==context,value.organizationId==organization else { throw AdminFoundationControlError.contextChanged }
            pending=value;blocked=false
            message="Hay una confirmación pendiente de comprobar. Reinténtala para recuperar su recibo."
        } catch { blocked=true;message="No se pudo verificar la operación pendiente. No se enviarán cambios nuevos." }
    }
    func prepare(organization:String,proposal:AdminConfigurationProposal) async {
        guard !busy,pending==nil,!blocked else { return }
        generation+=1;let request=generation;busy=true;message=nil;receipt=nil;preview=nil;exportData=nil
        defer { if generation==request { busy=false } }
        do {
            let context=try repository.context(organizationId:organization)
            if let saved=try journal.load(context) { pending=saved;message="Hay una confirmación pendiente de comprobar.";return }
            let value=try await repository.preview(organizationId:organization,proposal:proposal)
            try value.validate(organization:organization,proposal:proposal)
            guard generation==request,!Task.isCancelled,try repository.context(organizationId:organization)==context else { return }
            proposed=proposal;preview=value
        } catch { if generation==request { message="No se pudo preparar la vista previa. Comprueba los valores, la versión y tus permisos." } }
    }
    func confirm(organization:String) async {
        guard !busy,!blocked else { return }
        generation+=1;let request=generation;busy=true;message=nil
        defer { if generation==request { busy=false } }
        do {
            let context=try repository.context(organizationId:organization)
            guard journal.acquire(context) else { message="La operación se está comprobando en otra ventana.";return }
            defer { journal.release(context) }
            let intent:AdminConfigurationPending
            if let pending { intent=pending }
            else if let saved=try journal.load(context) { intent=saved;pending=saved }
            else {
                guard let preview,let proposed else { throw AdminFoundationControlError.invalidResponse }
                try preview.validate(organization:organization,proposal:proposed)
                intent=AdminConfigurationPending(context:context,organizationId:organization,proposal:proposed,preview:preview,key:UUID())
                try journal.save(intent)
                pending=intent
            }
            guard intent.context==context,intent.organizationId==organization else { throw AdminFoundationControlError.contextChanged }
            let value=try await repository.confirm(organizationId:organization,preview:intent.preview,key:intent.key)
            try value.validate(organization:organization,preview:intent.preview,key:intent.key)
            guard generation==request,!Task.isCancelled,try repository.context(organizationId:organization)==context else { return }
            try journal.complete(intent,receipt:value)
            pending=nil;preview=nil;proposed=nil;receipt=value
            message="Operación confirmada. El recibo quedó guardado."
        } catch { if generation==request { message="No se pudo comprobar la confirmación. Reintenta la misma operación para recuperar el resultado." } }
    }
    func loadExport(organization:String) async {
        guard !busy,pending==nil,let receipt,receipt.kind == .archiveRestore,
            let archiveRepository=repository as? any AdminFoundationArchiveRepository else { return }
        generation+=1;let request=generation;busy=true;message=nil;exportData=nil
        defer { if generation==request { busy=false } }
        do {
            let context=try repository.context(organizationId:organization)
            let exported=try await archiveRepository.restoreExport(organizationId:organization,receipt:receipt)
            guard let restore=receipt.targetId,let source=receipt.archiveSourceId,let version=receipt.archiveSourceVersion,
                let manifest=receipt.archiveManifestId,let hash=receipt.archiveContentHash else { throw AdminFoundationControlError.invalidResponse }
            let bytes=try exported.validatedData(organization:organization,restore:restore,expectedSource:source,expectedVersion:version,expectedManifest:manifest,expectedHash:hash)
            guard generation==request,!Task.isCancelled,try repository.context(organizationId:organization)==context else { return }
            exportData=bytes
        } catch { if generation==request { exportData=nil;message="No se pudo verificar la copia. Comprueba tu sesión y tus permisos antes de reintentar." } }
    }
    func clearExport() { exportData=nil }
    func cancelPreview() { guard pending==nil else { return };invalidate() }
}
struct AdminFoundationConfigurationView: View {
    let organizationId:String
    @StateObject private var model:AdminFoundationConfigurationViewModel
    @State private var kind:AdminConfigurationKind = .unit
    @State private var importingSource=false
    @State private var lastImportBatch=""
    @State private var exportFilename="configuracion-recuperada"
    @State private var exporting=false
    @State private var exportDocument:AdminArchiveDocument?
    @State private var exportMessage:String?
    @State private var code=""
    @State private var version="0"
    @State private var reason=""
    @State private var starts=Date().addingTimeInterval(-60)
    @State private var ends=Date().addingTimeInterval(86400*365)
    @State private var values=AdminConfigurationKind.unit.defaults
    @Environment(\.scenePhase) private var scenePhase
    init(repository:any AdminFoundationConfigurationRepository,organizationId:String,initialKind:AdminConfigurationKind = .unit) {
        _kind = State(initialValue: initialKind)
        _values = State(initialValue: initialKind.defaults)
        _code = State(initialValue: initialKind.isImport ? "IMPORT_" + String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(16)) : initialKind == .evidencePolicy ? "ADMIN_CONFIGURATION" : "")
        self.organizationId=organizationId
        _model=StateObject(wrappedValue:AdminFoundationConfigurationViewModel(repository:repository))
    }
    private var proposal:AdminConfigurationProposal {
        let format=ISO8601DateFormatter()
        return AdminConfigurationProposal(kind:kind,code:(kind == .jobRetry || kind.isWorkflowControl || kind.archiveImmediate || kind.evidenceImmediate || (kind.isExecution && kind != .jobSchedule)) ? code.lowercased() : code,expectedVersion:Int(version) ?? -1,reason:reason,
            validFrom:format.string(from:starts),validUntil:(kind == .sequence || kind == .scopedSequence || kind.isCapability || kind.isRecovery || kind.workflowImmediate || kind.archiveImmediate || kind.evidenceImmediate || kind.isExecution) ? "" : format.string(from:ends),values:(kind.isWorkflowControl || kind.isArchive) ? values.mapValues { $0.lowercased() } : values)
    }
    private var validProposal:Bool { do { try proposal.validate();return true } catch { return false } }
    var body:some View {
        Form {
            Section("Configuración") {
                Picker("Tipo",selection:$kind) { ForEach(kind.foundationSection.kinds) { Text($0.title).tag($0) } }
                TextField(kind.isExecution ? kind.executionCodeLabel : kind.isEvidence ? kind.evidenceCodeLabel : kind.isArchive ? kind.archiveCodeLabel : kind.isWorkflowControl ? kind.workflowCodeLabel : kind == .jobRetry ? "Identificador de la tarea" : kind == .eventReplay ? "Código del consumidor registrado" : kind.isCapability ? "Código de la capacidad existente" : "Código",text:$code).textInputAutocapitalization((kind.isCapability || kind.isRecovery || kind.isWorkflowControl || kind.archiveImmediate || kind.evidenceImmediate || (kind.isExecution && kind != .jobSchedule)) ? .never : .characters).autocorrectionDisabled()
                TextField((kind.isCapability || kind.isRecovery || kind.isWorkflowControl || kind.archiveImmediate || kind.evidenceImmediate || kind.isExecution) ? "Revisión de control actual (0 para la primera)" : "Versión actual (0 para crear)",text:$version).keyboardType(.numberPad)
                TextField("Motivo del cambio",text:$reason,axis:.vertical)
                if kind.isImport {
                    Text("Carga hasta 50 unidades. Revisa los errores y las coincidencias antes de aplicar el lote completo. Las unidades existentes conservarán su definición y su historial.").font(.footnote).foregroundStyle(.secondary)
                    if kind == .importStage {
                        DatePicker("Vigente desde",selection:$starts)
                        DatePicker("Vigente hasta",selection:$ends)
                        Button("Seleccionar archivo de unidades") { importingSource=true }
                        Button("Guardar plantilla") {
                            let sample:[String:Any] = ["schemaVersion":1,"rows":[["sourceIdentifier":"kg-origen","code":"KG_IMPORTADO","category":"MASS","symbol":"kg","decimalScale":"3","rounding":"HALF_EVEN"]]]
                            if let bytes=try? JSONSerialization.data(withJSONObject:sample,options:[.prettyPrinted,.sortedKeys]) { exportFilename="plantilla-unidades";exportDocument=AdminArchiveDocument(data:bytes);exporting=true }
                        }
                    }
                } else if kind.isDefinition {
                    Text("Revisa el producto o el ámbito y la vigencia antes de confirmar. Una numeración creada no se reinicia. En opciones de campos y tipos de etiqueta, separa los valores con |.").font(.footnote).foregroundStyle(.secondary)
                    if kind != .scopedSequence {
                        DatePicker("Vigente desde",selection:$starts)
                        DatePicker("Vigente hasta",selection:$ends)
                    }
                } else if kind.isExecution {
                    Text("Programa revisiones de versiones guardadas. La hora corresponde al calendario elegido; las fechas sin esa hora se omiten y, si una hora se repite, se usa la segunda. Cada tarea y cada resultado conservan su recibo. Solo se ejecutan tareas ya vencidas.").font(.footnote).foregroundStyle(.secondary)
                } else if kind.isEvidence {
                    Text("Las notas conservan cada corrección. Solo se vinculan referencias de archivos ya validados y pertenecientes a tu cuenta. La política vigente se comprueba al confirmar.").font(.footnote).foregroundStyle(.secondary)
                    if kind == .evidencePolicy {
                        DatePicker("Vigente desde",selection:$starts)
                        DatePicker("Vigente hasta",selection:$ends)
                    }
                } else if kind.isArchive {
                    Text("Conserva una copia de una versión guardada de configuración. Recuperar la copia permite exportarla; no la vuelve a activar.").font(.footnote).foregroundStyle(.secondary)
                    if kind == .archivePolicy {
                        DatePicker("Vigente desde",selection:$starts)
                        DatePicker("Vigente hasta",selection:$ends)
                    }
                } else if kind.isWorkflowControl {
                    Text(kind == .workflowEscalate ? "Deriva una solicitud vencida a una persona autorizada según el calendario laboral. La decisión de aprobación seguirá pendiente." : "Las concesiones y delegaciones tienen vigencia limitada. Revocarlas bloquea las nuevas decisiones y conserva el historial.").font(.footnote).foregroundStyle(.secondary)
                    if !kind.workflowImmediate {
                        DatePicker("Vigente desde",selection:$starts)
                        DatePicker("Vigente hasta",selection:$ends)
                    }
                } else if kind.isRecovery {
                    Text(kind == .jobRetry ? "Reprograma una tarea fallida y conserva su historial y clave original. El ejecutor de tareas realizará el trabajo." : "Prepara un rango limitado para un consumidor registrado. El consumidor conserva el control de los efectos y su deduplicación.").font(.footnote).foregroundStyle(.secondary)
                } else if kind.isCapability {
                    Text("Se aplicará al confirmar. El servidor comprobará dependencias, requisitos y permisos vigentes.").font(.footnote).foregroundStyle(.secondary)
                } else if kind != .sequence {
                    DatePicker("Vigente desde",selection:$starts)
                    DatePicker("Vigente hasta",selection:$ends)
                } else { Text("Crea una secuencia nueva. No reinicia numeraciones existentes ni modifica numeración fiscal.").font(.footnote).foregroundStyle(.secondary) }
                ForEach(values.keys.sorted().filter({$0 != "sourceJson"}),id:\.self) { key in
                    if let choices=options(key) {
                        Picker(label(key),selection:binding(key)) { ForEach(choices,id:\.self) { Text(optionLabel($0)).tag($0) } }
                    } else if key=="body" { TextField(label(key),text:binding(key),axis:.vertical).lineLimit(3...8) }
                    else { TextField(label(key),text:binding(key)).textInputAutocapitalization(.never).autocorrectionDisabled() }
                }
                if kind == .workflow { Text("Una persona autorizada distinta de quien solicita debe aprobar. Esta configuración no concede accesos ni aprueba operaciones.").font(.footnote).foregroundStyle(.secondary) }
                if kind == .lifecycle { Text("Define una regla de estados. La liberación o expiración sigue a cargo de la operación correspondiente.").font(.footnote).foregroundStyle(.secondary) }
                if kind == .retention { Text("Conserva el historial. No autoriza purgas ni sustituye los requisitos del paquete de jurisdicción.").font(.footnote).foregroundStyle(.secondary) }
                if kind == .conversion { Text("Las unidades deben existir y estar vigentes. Usa el código ORIGEN_TO_DESTINO para la conversión.").font(.footnote).foregroundStyle(.secondary) }
            }.disabled(model.busy || model.pending != nil || model.blocked)
            if model.pending == nil {
                Section {
                    Button("Preparar vista previa") { Task { await model.prepare(organization:organizationId,proposal:proposal) } }
                        .disabled(model.busy || model.blocked || !validProposal)
                }
            }
            if let preview=model.preview {
                Section("Revisar antes de confirmar") {
                    LabeledContent("Configuración",value:preview.candidate.kind.title)
                    LabeledContent("Código",value:preview.candidate.code)
                    LabeledContent("Nueva versión",value:String(preview.candidate.version))
                    if preview.candidate.kind == .lifecycle,let resolved=preview.candidate.resolved {
                        LabeledContent("Estado de origen permitido",value:optionLabel(resolved.fromStatus ?? ""))
                        LabeledContent("Estado de destino permitido",value:optionLabel(resolved.toStatus ?? ""))
                        Text("Se guardará una nueva versión de la política. La liberación, el vencimiento o la cancelación del recurso se ejecutan desde el módulo que lo administra.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let report=preview.candidate.importControl {
                        LabeledContent("Filas",value:String(report.rowCount))
                        LabeledContent("Nuevas unidades",value:String(report.createCount))
                        LabeledContent("Coincidencias por revisar",value:String(report.matchCount))
                        LabeledContent("Errores",value:String(report.errorCount))
                        ForEach(report.rows) { row in VStack(alignment:.leading) { Text("Fila \(row.rowNumber): \(row.code)");Text(row.summary).font(.caption).foregroundStyle(row.error == nil ? Color.secondary : Color.red) } }
                        Button("Exportar informe de validación") { if let bytes=try? JSONEncoder().encode(report) { exportFilename="validacion-importacion-unidades";exportDocument=AdminArchiveDocument(data:bytes);exporting=true } }
                    }
                    if let execution=preview.candidate.execution {
                        LabeledContent("Operaciones previstas",value:String(execution.itemCount))
                        ForEach(execution.occurrences,id:\.ordinal) { occurrence in
                            LabeledContent(occurrence.localDate,value:occurrence.scheduledAt)
                        }
                    }
                    if let evidence=preview.candidate.evidence {
                        if let source=evidence.sourceId { LabeledContent("Configuración de origen",value:source.uuidString.lowercased()).textSelection(.enabled) }
                        if let policy=evidence.policyVersion { LabeledContent("Versión de la política",value:String(policy)) }
                        LabeledContent("Historial",value:"Conservado")
                        if let body=preview.candidate.values["body"] { Text(body).textSelection(.enabled) }
                    }
                    if let archive=preview.candidate.archive {
                        LabeledContent("Versión de origen",value:String(archive.sourceVersion))
                        LabeledContent("Estado actual",value:optionLabel(archive.currentStatus))
                        LabeledContent("Estado al confirmar",value:optionLabel(archive.resultingStatus))
                        if archive.itemCount>0 { LabeledContent("Tamaño de la copia",value:ByteCountFormatter.string(fromByteCount:Int64(archive.byteCount),countStyle:.file)) }
                        Text("El historial se conserva. La configuración activa no se sustituye.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let workflow=preview.candidate.workflow {
                        LabeledContent("Persona autorizada",value:workflow.actorId.uuidString.lowercased())
                        LabeledContent("Alcance de aprobación",value:workflow.scope)
                        LabeledContent("Estado actual",value:optionLabel(workflow.currentStatus))
                        LabeledContent("Estado al confirmar",value:optionLabel(workflow.resultingStatus))
                    }
                    if let recovery=preview.candidate.recovery {
                        LabeledContent("Estado actual",value:optionLabel(recovery.currentStatus))
                        LabeledContent("Estado al confirmar",value:optionLabel(recovery.resultingStatus))
                        LabeledContent("Elementos",value:String(recovery.itemCount))
                    }
                    if let control=preview.candidate.control { LabeledContent("Estado actual",value:optionLabel(control.currentStatus)) }
                    ForEach(preview.candidate.values.keys.sorted().filter({$0 != "sourceJson"}),id:\.self) { key in
                        LabeledContent(label(key),value:optionLabel(preview.candidate.values[key] ?? ""))
                    }
                    Text("Todavía no se ha aplicado ningún cambio. La vista previa caduca en cinco minutos.").font(.footnote)
                    Button("Confirmar configuración") { Task { await model.confirm(organization:organizationId) } }.disabled(model.busy)
                    Button("Cancelar",role:.cancel) { model.cancelPreview() }.disabled(model.busy || model.pending != nil)
                }
            }
            if model.pending != nil {
                Button("Reintentar comprobación") { Task { await model.confirm(organization:organizationId) } }.disabled(model.busy)
            }
            if model.busy { ProgressView("Comprobando configuración") }
            if let message=model.message { Text(message).foregroundStyle(model.receipt == nil ? .secondary : .primary) }
            if let receipt=model.receipt {
                LabeledContent("Versión confirmada",value:String(receipt.version))
                if let imported=receipt.importResult {
                    LabeledContent("Estado del lote",value:imported.status == "APPLIED" ? "Aplicado" : imported.status == "REJECTED" ? "Rechazado" : "Pendiente de revisión")
                    LabeledContent("Lote",value:imported.batchId.uuidString.lowercased()).textSelection(.enabled)
                    if imported.status == "REVIEW_REQUIRED" {
                        Button("Revisar aplicación del lote") { kind = .importApply }
                        Button("Rechazar lote",role:.destructive) { kind = .importReject }
                    }
                }
                if let execution=receipt.executionResult {
                    if let jobs=execution.jobs {
                        ForEach(jobs,id:\.id) { job in LabeledContent("Tarea \(job.ordinal)",value:job.id.uuidString.lowercased()).textSelection(.enabled) }
                    }
                    if let event=execution.eventId { LabeledContent("Evento guardado",value:event.uuidString.lowercased()).textSelection(.enabled) }
                }
                LabeledContent("Referencia de la versión guardada",value:receipt.snapshotId.uuidString.lowercased()).textSelection(.enabled)
                if receipt.kind.isArchive || receipt.kind.isEvidence || receipt.kind.isExecution || receipt.kind.isDefinition,let target=receipt.targetId {
                    LabeledContent("Referencia guardada",value:target.uuidString.lowercased()).textSelection(.enabled)
                }
                if receipt.kind == .archiveRestore {
                    Button("Exportar copia recuperada") { Task { await model.loadExport(organization:organizationId) } }.disabled(model.busy)
                }
            }
            if let exportMessage { Text(exportMessage).font(.footnote) }
        }
        .navigationTitle("Configurar fundamentos")
        .fileImporter(isPresented:$importingSource,allowedContentTypes:[.json]) { result in
            do {
                let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer { if access { url.stopAccessingSecurityScopedResource() } }
                let handle=try FileHandle(forReadingFrom:url);defer { try? handle.close() }
                let bytes=try handle.read(upToCount:32769) ?? Data()
                guard bytes.count<=32768,let text=String(data:bytes,encoding:.utf8) else { throw AdminFoundationControlError.invalidResponse }
                values["sourceJson"]=text;values["sourceName"]=url.lastPathComponent;exportMessage="Archivo cargado. Indica idioma, región y zona horaria; luego prepara la vista previa."
            } catch { exportMessage="No se pudo leer el archivo. Usa la plantilla JSON y un máximo de 32 KB." }
        }
        .onChange(of:model.receipt) { _, receipt in if let imported=receipt?.importResult { lastImportBatch=imported.batchId.uuidString.lowercased() } }
        .fileExporter(isPresented:$exporting,document:exportDocument,contentType:.json,defaultFilename:exportFilename) { result in
            if case .success=result { exportMessage="Copia exportada." } else { exportMessage="La copia no se exportó. Puedes reintentar." }
            exportDocument=nil;model.clearExport()
        }
        .onChange(of:model.exportData) { _, bytes in
            guard let bytes else { return };exportFilename="configuracion-recuperada";exportDocument=AdminArchiveDocument(data:bytes);exporting=true
        }
        .onChange(of:kind) { _, newValue in values=newValue.defaults;if newValue.isImport && newValue != .importStage { values["batchId"]=lastImportBatch };code=newValue.isImport ? "IMPORT_"+String(UUID().uuidString.replacingOccurrences(of:"-",with:"").prefix(16)) : newValue == .evidencePolicy ? "ADMIN_CONFIGURATION" : "";version="0";model.cancelPreview() }
        .onChange(of:values["aggregateType"]) { _, _ in if kind == .lifecycle,let allowed=options("transition"),!allowed.contains(values["transition"] ?? "") { values["transition"]="RELEASE" } }
        .onChange(of:proposal) { _, _ in model.cancelPreview() }
        .task(id:organizationId) { model.restore(organization:organizationId) }
        .onChange(of:scenePhase) { _, phase in if phase != .active { if !exporting && !importingSource { model.invalidate();exportDocument=nil } } else { model.restore(organization:organizationId) } }
        .onDisappear { model.invalidate();exportDocument=nil;exporting=false }
    }
    private func binding(_ key:String)->Binding<String> { Binding(get:{ values[key] ?? "" },set:{ values[key]=$0 }) }
    private func label(_ key:String)->String { ["sourceName":"Nombre del archivo","locale":"Idioma y región (por ejemplo, es-EC)","timeZone":"Zona horaria (por ejemplo, America/Guayaquil)","batchId":"Lote guardado","duplicatePolicy":"Coincidencias exactas","productId":"Identificador del producto","packagingUnitId":"Unidad de empaque","containedUnitId":"Unidad del contenido","containedQuantity":"Cantidad por empaque","barcode":"Código de barras (opcional)","scopeType":"Ámbito","scopeId":"Identificador del ámbito (vacío para organización)","period":"Período (NONE o año)","prefix":"Prefijo","padding":"Dígitos","permissionScope":"Permiso de consulta","enumValues":"Opciones separadas por | (solo enum)","displayName":"Nombre de la etiqueta","ownerTypes":"Tipos separados por |","sourceSnapshotId":"Versión guardada de origen","calendarId":"Calendario de la organización","localDate":"Primera fecha (AAAA-MM-DD)","localTime":"Hora del calendario (HH:MM)","recurrence":"Frecuencia","occurrenceLimit":"Número de tareas (1 a 31)","maxAttempts":"Máximo de intentos (1 a 5)","scheduleVersion":"Versión del plan","itemCount":"Número de eventos","body":"Texto de la nota","sourceVersion":"Versión de configuración","commentVersion":"Versión actual de la nota","sourceId":"Configuración de origen (identificador)","evidenceRefId":"Referencia de evidencia validada","allowNotes":"Permitir notas","allowAttachments":"Permitir adjuntos","maxNoteCharacters":"Máximo de caracteres por nota","maxAttachmentBytes":"Tamaño máximo del adjunto en bytes","allowedMediaTypes":"Tipos de archivo permitidos (ordenados y separados por comas)","retentionPolicyId":"Política de conservación (identificador)","archivePolicyId":"Política de archivo (identificador)","archiveAfterDays":"Antigüedad mínima en días","restoreSlaHours":"Plazo de recuperación en horas","actorId":"Identificador de la persona destinataria","jobVersion":"Versión actual de la tarea","fromSequence":"Secuencia inicial","toSequence":"Secuencia final","requestedStatus":"Nuevo estado","requiredCapabilityCode":"Capacidad requerida (código)","requiredStatus":"Estado requerido","ownerDomain":"Área responsable","requiredScope":"Permiso requerido","completionPolicy":"Aprobación","separation":"Separar solicitante y aprobador","aggregateType":"Recurso","transition":"Regla","timeZoneId":"Zona horaria IANA","workingDays":"Días (1: lunes; 7: domingo)","cutOffTime":"Hora de corte (HH:mm)","jurisdictionPack":"Paquete de jurisdicción","retentionDays":"Días de conservación","replayHorizonDays":"Días de repetición","immutableHistory":"Preservar historial","purgeAllowed":"Autorizar purga","category":"Magnitud","decimalScale":"Decimales","rounding":"Redondeo","symbol":"Símbolo","fromCode":"Unidad de origen","toCode":"Unidad de destino","factor":"Factor exacto","initialValue":"Primer número","ownerType":"Aplicar a","valueType":"Tipo de valor","required":"Obligatorio","indexPolicy":"Búsqueda"][key] ?? key }
    private func options(_ key:String)->[String]? {
        if key == "duplicatePolicy" { return ["REQUIRE_REVIEW","LINK_IDENTICAL"] }
        if kind == .scopedSequence && key == "ownerType" { return AdminConfigurationProposal.sequenceOwners }
        if kind == .scopedField && key == "valueType" { return AdminConfigurationProposal.fieldTypes }
        if kind == .scopedField && key == "permissionScope" { return Array(Set(AdminConfigurationProposal.fieldPermissions.values)).sorted()+["foundations.configuration.manage"] }
        if key == "scopeType" { return ["ORGANIZATION","LEGAL_ENTITY","BRANCH"] }
 if key=="transition" && kind == .lifecycle { return values["aggregateType"]=="COMMITMENT" ? ["RELEASE","CANCEL"] : ["RELEASE","EXPIRE"] };return ["recurrence":["ONCE","WORKING_DAILY"],"allowNotes":["false","true"],"allowAttachments":["false","true"],"requestedStatus":["READY","ACTIVE","INACTIVE"],"requiredStatus":["READY","ACTIVE"],"ownerDomain":["commerce","procurement","inventory","finance","hr","production","logistics"],"completionPolicy":["ANY"],"separation":["true"],"aggregateType":["RESERVATION","COMMITMENT"],"transition":["RELEASE","EXPIRE","CANCEL"],"immutableHistory":["true"],"purgeAllowed":["false"],"category":["MASS","VOLUME","LENGTH","AREA","TIME","COUNT","PACKAGING"],"rounding":["UNNECESSARY","HALF_UP","HALF_EVEN","DOWN","UP"],"ownerType":["PRODUCT","CUSTOMER","SUPPLIER","PURCHASE_ORDER","SALES_ORDER"],"valueType":["text","long_text","integer","exact_decimal","boolean","date","instant"],"required":["false","true"],"indexPolicy":["NONE","EXACT","RANGE"]][key] }
    private func optionLabel(_ value: String) -> String {
        let labels: [String: String] = [
            "ONCE": "Una vez",
            "WORKING_DAILY": "Cada día laborable",
            "NEW": "Nueva",
            "LIVE": "Versión guardada",
            "SEALED": "Archivo sellado",
            "UNHELD": "Sin retención legal",
            "RESTORED": "Copia recuperada",
            "HELD": "Reservado",
            "RELEASED": "Liberado",
            "EXPIRED": "Vencido",
            "CANCELLED": "Cancelado",
            "UNASSIGNED": "Sin asignación",
            "ASSIGNED": "Asignado",
            "DELEGATED": "Delegado",
            "REVOKED": "Revocado",
            "PENDING": "Pendiente",
            "ESCALATED": "Escalado",
            "RETRY": "Pendiente de reintento",
            "DEAD_LETTER": "Intentos agotados",
            "MATERIALIZED": "Replay preparado",
            "READY": "Preparada",
            "ACTIVE": "Activa",
            "INACTIVE": "Inactiva",
            "DRAFT": "Borrador",
            "BLOCKED": "Bloqueada",
            "commerce": "Ventas",
            "procurement": "Compras",
            "inventory": "Inventario",
            "finance": "Finanzas",
            "hr": "Personal",
            "production": "Producción",
            "logistics": "Logística",
            "ANY": "Una persona autorizada",
            "RESERVATION": "Reserva",
            "COMMITMENT": "Compromiso",
            "RELEASE": "Liberación",
            "EXPIRE": "Expiración",
            "CANCEL": "Cancelación",
            "MASS": "Masa",
            "VOLUME": "Volumen",
            "LENGTH": "Longitud",
            "AREA": "Área",
            "TIME": "Tiempo",
            "COUNT": "Cantidad",
            "PACKAGING": "Empaque",
            "UNNECESSARY": "Sin redondeo",
            "HALF_UP": "Mitad hacia arriba",
            "HALF_EVEN": "Mitad al par",
            "DOWN": "Hacia cero",
            "UP": "Alejar de cero",
            "PRODUCT": "Productos",
            "CUSTOMER": "Clientes",
            "SUPPLIER": "Proveedores",
            "PURCHASE_ORDER": "Órdenes de compra",
            "SALES_ORDER": "Órdenes de venta",
            "text": "Texto",
            "long_text": "Texto largo",
            "integer": "Entero",
            "exact_decimal": "Decimal exacto",
            "boolean": "Sí/No",
            "date": "Fecha",
            "instant": "Fecha y hora",
            "false": "No",
            "true": "Sí",
            "NONE": "Sin índice",
            "EXACT": "Exacta",
            "RANGE": "Por rango",
            "REQUIRE_REVIEW": "Bloquear hasta revisar",
            "LINK_IDENTICAL": "Vincular coincidencias idénticas revisadas",
        ]
        return labels[value] ?? value
    }
}

struct AdminArchiveDocument:FileDocument {
    static var readableContentTypes:[UTType] { [.json] }
    let data:Data
    init(data:Data) { self.data=data }
    init(configuration:ReadConfiguration) throws {
        guard let data=configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents:data) }
}

@MainActor
final class AdminFoundationHistoryViewModel: ObservableObject {
    @Published private(set) var entries: [AdminFoundationHistoryEntry] = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    @Published private(set) var verified = false
    @Published private(set) var nextCursor: UUID?
    private let repository: any AdminFoundationHistoryRepository
    private var generation = 0
    private var frozenContext: String?
    private var membership: String?
    init(repository: any AdminFoundationHistoryRepository) { self.repository = repository }
    func invalidate() {
        generation += 1; entries = []; nextCursor = nil; message = nil
        isLoading = false; verified = false; frozenContext = nil; membership = nil
    }
    func load(organization: String, section: AdminFoundationSection, more: Bool = false) async {
        if more && (isLoading || nextCursor == nil) { return }
        let cursor = more ? nextCursor : nil
        if !more { invalidate() }
        generation += 1; let request = generation
        isLoading = true; message = nil
        defer { if generation == request { isLoading = false } }
        do {
            let context = try repository.context(organizationId: organization)
            if more && frozenContext != context { throw AdminFoundationControlError.contextChanged }
            let page = try await repository.history(organizationId: organization, section: section, after: cursor)
            try page.validate(organization: organization, section: section, after: cursor)
            guard generation == request, !Task.isCancelled else { return }
            guard try repository.context(organizationId: organization) == context,
                  !more || membership == page.actorMembershipId else { throw AdminFoundationControlError.contextChanged }
            if more {
                let current = Set(entries.map(\.id))
                guard current.isDisjoint(with: page.items.map(\.id)) else { throw AdminFoundationControlError.invalidResponse }
                if let last = entries.last, let first = page.items.first {
                    guard last.createdAt > first.createdAt || (last.createdAt == first.createdAt && last.id.uuidString > first.id.uuidString) else {
                        throw AdminFoundationControlError.invalidResponse
                    }
                }
                entries += page.items
            } else { entries = page.items }
            frozenContext = context; membership = page.actorMembershipId
            nextCursor = page.nextCursor; verified = true
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            // A failed authorization or response cannot leave previously privileged rows visible.
            entries = []; nextCursor = nil; verified = false; frozenContext = nil; membership = nil
            message = (error as? AdminFoundationControlError)?.errorDescription ?? AdminFoundationControlError.unavailable.errorDescription
        }
    }
}

struct AdminFoundationConfigurationCatalogView: View {
    let repository: any AdminFoundationConfigurationRepository
    let organizationId: String
    var body: some View {
        List {
            Section {
                Text("Elige el área y la operación. Los cambios se preparan en una vista previa y se aplican solo al confirmar.")
                    .foregroundStyle(.secondary)
            }
            ForEach(AdminFoundationSection.allCases) { section in
                Section(section.title) {
                    if let historyRepository = repository as? any AdminFoundationHistoryRepository {
                        NavigationLink {
                            AdminFoundationHistoryView(repository: historyRepository, organizationId: organizationId, section: section)
                        } label: { Label("Consultar historial", systemImage: "clock.arrow.circlepath") }
                    }
                    ForEach(section.kinds) { kind in
                        NavigationLink(kind.title) {
                            AdminFoundationConfigurationView(repository: repository, organizationId: organizationId, initialKind: kind)
                        }
                    }
                }
            }
        }
        .navigationTitle("Configurar fundamentos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AdminFoundationHistoryView: View {
    let organizationId: String
    let section: AdminFoundationSection
    @StateObject private var model: AdminFoundationHistoryViewModel
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminFoundationHistoryRepository, organizationId: String, section: AdminFoundationSection) {
        self.organizationId = organizationId; self.section = section
        _model = StateObject(wrappedValue: AdminFoundationHistoryViewModel(repository: repository))
    }
    var body: some View {
        List {
            Section {
                Text("Versiones confirmadas. La vigencia guardada pertenece a cada versión; el estado operativo actual se consulta en su módulo.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Actualizar historial") { Task { await model.load(organization: organizationId, section: section) } }
                    .disabled(model.isLoading)
                if model.isLoading { ProgressView("Consultando historial") }
                if let message = model.message { Text(message).foregroundStyle(.red) }
                if model.verified && model.entries.isEmpty {
                    Text("Todavía no hay configuraciones confirmadas en esta área.").foregroundStyle(.secondary)
                }
            }
            ForEach(model.entries) { entry in
                Section {
                    DisclosureGroup {
                        AdminFoundationHistoryDetailView(entry: entry)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.kind.title).font(.headline)
                            Text(entry.code).lineLimit(2)
                            Text("Versión \(entry.version)").font(.caption).foregroundStyle(.secondary)
                            if let date = AdminConfigurationProposal.date(entry.createdAt) {
                                Text(date, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if model.nextCursor != nil {
                Button("Cargar versiones anteriores") { Task { await model.load(organization: organizationId, section: section, more: true) } }
                    .disabled(model.isLoading)
            }
        }
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: organizationId) { await model.load(organization: organizationId, section: section) }
        .refreshable { await model.load(organization: organizationId, section: section) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load(organization: organizationId, section: section) } }
            else { model.invalidate() }
        }
        .onDisappear { model.invalidate() }
    }
}

private struct AdminFoundationHistoryDetailView: View {
    let entry: AdminFoundationHistoryEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                LabeledContent("Configuración", value: entry.kind.title)
                LabeledContent("Código", value: entry.code)
                LabeledContent("Versión", value: String(entry.version))
                dateRow("Confirmada", entry.createdAt)
                dateRow("Vigencia desde", entry.effectiveFrom)
                if let end = entry.effectiveUntil { dateRow("Vigencia hasta", end) }
                else { Text("Sin fecha final guardada") }
            }
            Group {
                Text("El historial es de consulta. Esta pantalla no modifica ni vuelve a activar una configuración.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private func dateRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            if let date = AdminConfigurationProposal.date(value) {
                Text(date, format: .dateTime.day().month().year().hour().minute())
            }
        }
    }
}
