//
//  AdminShellView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 2/6/26.
//

import SwiftUI

enum AdminShellDestination: String, CaseIterable, Hashable, Identifiable {
    case home
    case business
    case fiscalSri
    case modules
    case administration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Inicio"
        case .business: "Negocio"
        case .fiscalSri: "Fiscal/SRI"
        case .modules: "Módulos"
        case .administration: "Admin"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "rectangle.grid.2x2"
        case .business: "building.2"
        case .fiscalSri: "doc.text.magnifyingglass"
        case .modules: "puzzlepiece.extension"
        case .administration: "person.crop.circle.badge.checkmark"
        }
    }

    static func candidate(from url: URL) -> AdminShellDestination? {
        var rawCandidates = url.pathComponents
        if let host = url.host {
            rawCandidates.insert(host, at: 0)
        }
        let candidates = rawCandidates
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
            .filter { !$0.isEmpty }

        for candidate in candidates {
            switch candidate.lowercased() {
            case "home", "inicio": return .home
            case "business", "negocio", "branches", "activities": return .business
            case "fiscal", "fiscal-sri", "sri", "tax", "documents": return .fiscalSri
            case "modules", "modulos", "capabilities": return .modules
            case "admin", "administration", "access", "users", "roles", "audit", "support":
                return .administration
            default: continue
            }
        }
        return nil
    }
}

struct AdminSurfaceReadiness: Equatable {
    let deployedDestinations: Set<AdminShellDestination>

    init(deployedDestinations: Set<AdminShellDestination>) {
        var normalized = deployedDestinations
        normalized.insert(.home)
        self.deployedDestinations = normalized
    }

    static let current = AdminSurfaceReadiness(deployedDestinations: [.home, .business])

    func isDeployed(_ destination: AdminShellDestination) -> Bool {
        deployedDestinations.contains(destination)
    }
}

struct AdminAuthorityPolicy: Equatable {
    let permissions: Set<String>
    let roleCodes: Set<String>
    let readiness: AdminSurfaceReadiness

    init(
        permissions: Set<String>,
        roleCodes: Set<String>,
        readiness: AdminSurfaceReadiness = .current
    ) {
        self.permissions = Set(permissions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        self.roleCodes = Set(roleCodes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        self.readiness = readiness
    }

    var hasNamedRole: Bool { !roleCodes.isEmpty }

    var authorizedDestinations: [AdminShellDestination] {
        AdminShellDestination.allCases.filter { isAuthorized($0) }
    }

    var availableDestinations: [AdminShellDestination] {
        authorizedDestinations.filter { isReady($0) }
    }

    var authorizedButUnavailableDestinations: [AdminShellDestination] {
        authorizedDestinations.filter { !isReady($0) }
    }

    func isAuthorized(_ destination: AdminShellDestination) -> Bool {
        if destination == .home { return true }
        if permissions.contains("*") || permissions.contains("admin.full_access") { return true }

        switch destination {
        case .home:
            return true
        case .business:
            return matches(prefixes: [
                "organization", "business", "branches", "activities", "catalog", "inventory",
                "procurement", "customers", "receivables", "cash", "workforce", "accounting",
                "corporate", "dimensions", "logistics", "production",
                "business_profiles", "capabilities", "foundations"
            ])
        case .fiscalSri:
            return matches(prefixes: ["tax", "sri", "documents", "electronic_documents", "signing"])
        case .modules:
            return matches(prefixes: [
                "modules", "capability", "foundation", "workflow", "units", "jobs",
                "data_quality", "continuity", "vertical"
            ])
        case .administration:
            return matches(prefixes: [
                "credentials", "users", "roles", "identity", "access", "audit", "support", "exports"
            ])
        }
    }

    func isReady(_ destination: AdminShellDestination) -> Bool {
        readiness.isDeployed(destination)
    }

    func canAccess(_ destination: AdminShellDestination) -> Bool {
        isAuthorized(destination) && isReady(destination)
    }

    func safeDestination(for url: URL) -> AdminShellDestination? {
        guard let candidate = AdminShellDestination.candidate(from: url), canAccess(candidate) else {
            return nil
        }
        return candidate
    }

    private func matches(prefixes: [String]) -> Bool {
        permissions.contains { permission in
            prefixes.contains { prefix in
                permission == prefix || permission.hasPrefix(prefix + ".")
            }
        }
    }
}

struct AdminShellView: View {
    @ObservedObject var sessionStore: AuthSessionStore
    @State private var selectedDestination: AdminShellDestination = .home
    @State private var navigationAlertMessage = ""
    @State private var showsNavigationAlert = false

    let dashboardRepository: any DashboardRepository
    let adminAccessRepository: any AdminAccessRepository
    let adminBusinessRepository: any AdminBusinessRepository
    let adminProfileCapabilityRepository: any AdminProfileCapabilityRepository
    let adminCatalogRepository: any AdminCatalogRepository
    let adminInventoryRepository: any AdminInventoryRepository
    let adminProcurementRepository: any AdminProcurementRepository
    let adminTaxSriRepository: any AdminTaxSriRepository
    let adminElectronicDocumentRepository: any AdminElectronicDocumentRepository
    let adminOperationsRepository: any AdminOperationsRepository
    let adminFoundationRepository: any AdminFoundationRepository
    let adminPublicProjectionRepository: any AdminPublicProjectionRepository
    let adminSupportRepository: any AdminSupportRepository
    let adminRoleTemplateRepository: any AdminRoleTemplateRepository
    let adminBusinessPackagesRepository: any AdminBusinessPackagesRepository
    let adminVerticalsRepository: any AdminVerticalsRepository
    let adminFinanceControlRepository: any AdminFinanceControlRepository
    let adminAccountingControlRepository: any AdminAccountingControlRepository
    let onChangeOrganization: () -> Void
    let onRefreshContext: () -> Void
    let onLogout: () -> Void

    private var authorityPolicy: AdminAuthorityPolicy {
        AdminAuthorityPolicy(
            permissions: sessionStore.effectivePermissions,
            roleCodes: Set(sessionStore.roles.map(\.code))
        )
    }

    var body: some View {
        TabView(selection: $selectedDestination) {
            AdminAuthorityHomeView(
                sessionStore: sessionStore,
                policy: authorityPolicy,
                adminAccessRepository: adminAccessRepository,
                onNavigate: selectSafely,
                onChangeOrganization: onChangeOrganization,
                onRefreshContext: onRefreshContext,
                onLogout: onLogout
            )
            .tabItem {
                Label(AdminShellDestination.home.title, systemImage: AdminShellDestination.home.systemImage)
            }
            .tag(AdminShellDestination.home)

            if authorityPolicy.canAccess(.business) {
                AdminBusinessHomeView(
                    sessionStore: sessionStore,
                    repository: adminBusinessRepository,
                    profileCapabilityRepository: adminProfileCapabilityRepository,
                    catalogRepository: adminCatalogRepository,
                    inventoryRepository: adminInventoryRepository,
                    procurementRepository: adminProcurementRepository,
                    foundationRepository: adminFoundationRepository,
                    financeControlRepository: adminFinanceControlRepository,
                    accountingControlRepository: adminAccountingControlRepository
                )
                .tabItem {
                    Label(AdminShellDestination.business.title, systemImage: AdminShellDestination.business.systemImage)
                }
                .tag(AdminShellDestination.business)
            }

            if authorityPolicy.canAccess(.fiscalSri) {
                FiscalSriShellView(
                    sessionStore: sessionStore,
                    taxSriRepository: adminTaxSriRepository,
                    electronicDocumentRepository: adminElectronicDocumentRepository
                )
                .tabItem {
                    Label(AdminShellDestination.fiscalSri.title, systemImage: AdminShellDestination.fiscalSri.systemImage)
                }
                .tag(AdminShellDestination.fiscalSri)
            }

            if authorityPolicy.canAccess(.modules) {
                AdminModulesCenterView(
                    sessionStore: sessionStore,
                    foundationRepository: adminFoundationRepository,
                    businessPackagesRepository: adminBusinessPackagesRepository,
                    verticalsRepository: adminVerticalsRepository
                )
                .tabItem {
                    Label(AdminShellDestination.modules.title, systemImage: AdminShellDestination.modules.systemImage)
                }
                .tag(AdminShellDestination.modules)
            }

            if authorityPolicy.canAccess(.administration) {
                AdminControlCenterView(
                    sessionStore: sessionStore,
                    adminAccessRepository: adminAccessRepository,
                    adminOperationsRepository: adminOperationsRepository,
                    adminPublicProjectionRepository: adminPublicProjectionRepository,
                    adminSupportRepository: adminSupportRepository,
                    adminRoleTemplateRepository: adminRoleTemplateRepository,
                    onChangeOrganization: onChangeOrganization,
                    onLogout: onLogout
                )
                .tabItem {
                    Label(
                        AdminShellDestination.administration.title,
                        systemImage: AdminShellDestination.administration.systemImage
                    )
                }
                .tag(AdminShellDestination.administration)
            }
        }
        .onChange(of: sessionStore.effectivePermissions) { _ in
            enforceVisibleDestination()
        }
        .onChange(of: sessionStore.activeOrganization?.id) { _ in
            selectedDestination = .home
        }
        .onOpenURL(perform: openDeepLink)
        .alert("Navegación protegida", isPresented: $showsNavigationAlert) {
            Button("Entendido", role: .cancel) {}
        } message: {
            Text(navigationAlertMessage)
        }
    }

    private func selectSafely(_ destination: AdminShellDestination) {
        guard authorityPolicy.isAuthorized(destination) else {
            navigationAlertMessage = "Tu perfil no tiene permiso efectivo para abrir esta sección."
            showsNavigationAlert = true
            return
        }
        guard authorityPolicy.isReady(destination) else {
            navigationAlertMessage = "Esta sección está autorizada, pero todavía no está configurada en Server."
            showsNavigationAlert = true
            return
        }
        selectedDestination = destination
    }

    private func openDeepLink(_ url: URL) {
        guard let candidate = AdminShellDestination.candidate(from: url) else {
            navigationAlertMessage = "El enlace no corresponde a una sección conocida de Nexo Admin."
            showsNavigationAlert = true
            return
        }
        guard authorityPolicy.isAuthorized(candidate) else {
            navigationAlertMessage = "El enlace solicita una sección fuera de tus permisos efectivos."
            showsNavigationAlert = true
            return
        }
        guard authorityPolicy.isReady(candidate) else {
            navigationAlertMessage = "El enlace solicita una sección autorizada que aún no está configurada en Server."
            showsNavigationAlert = true
            return
        }
        selectedDestination = candidate
    }

    private func enforceVisibleDestination() {
        if !authorityPolicy.canAccess(selectedDestination) {
            selectedDestination = .home
        }
    }
}

private struct AdminAuthorityHomeView: View {
    @ObservedObject var sessionStore: AuthSessionStore
    let policy: AdminAuthorityPolicy
    let adminAccessRepository: any AdminAccessRepository
    let onNavigate: (AdminShellDestination) -> Void
    let onChangeOrganization: () -> Void
    let onRefreshContext: () -> Void
    let onLogout: () -> Void

    @Environment(\.adminCustomerDirectory) private var customerDirectory

    private var availableAreas: [AdminShellDestination] {
        policy.availableDestinations.filter { $0 != .home }
    }

    private var pendingAreas: [AdminShellDestination] {
        policy.authorizedButUnavailableDestinations.filter { $0 != .home }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    identityCard

                    Text("Áreas disponibles")
                        .font(.title3.bold())

                    if availableAreas.isEmpty {
                        if !AdminAccessReviewPolicy.canRead(sessionStore.effectivePermissions) {
                            unavailableState
                        }
                    } else {
                        ForEach(availableAreas) { destination in
                            Button {
                                onNavigate(destination)
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: destination.systemImage)
                                        .font(.title2)
                                        .frame(width: 32)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(destination.title)
                                            .font(.headline)
                                        Text("Abrir con el alcance efectivo de esta sesión")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(16)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityHint("Abre una sección autorizada y disponible en Server")
                        }
                    }

                    if policy.canAccess(.business), AdminCustomerDirectoryClient.allows(sessionStore.effectivePermissions),
                       let customerDirectory, let org = sessionStore.activeOrganization?.id,
                       let user = sessionStore.currentUser?.id, let session = sessionStore.currentSession?.id {
                        NavigationLink {
                            AdminCustomerDirectoryView(client: customerDirectory,
                                origin: APICommandContext(organizationId: org, userId: user, sessionId: session),
                                canDecide: AdminCustomerDirectoryClient.canRecordMatchDecision(sessionStore.effectivePermissions))
                                .id([org, user, session, sessionStore.effectivePermissions.sorted().joined(separator: ",")])
                        } label: {
                            Label("Customers", systemImage: "person.2")
                        }
                    }

                    if AdminAccessReviewPolicy.canRead(sessionStore.effectivePermissions) {
                        NavigationLink {
                            AdminAccessReviewView(
                                repository: adminAccessRepository,
                                organizationId: sessionStore.activeOrganization?.id ?? "",
                                permissions: sessionStore.effectivePermissions,
                                sessionStore: sessionStore
                            )
                            .id((sessionStore.activeOrganization?.id ?? "") + "|" +
                                (sessionStore.currentUser?.id ?? "") + "|" +
                                (sessionStore.currentSession?.id ?? "") + "|" + String(describing: sessionStore.phase) + "|" +
                                sessionStore.effectivePermissions.sorted().joined(separator: ","))
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "person.badge.shield.checkmark")
                                    .font(.title2).frame(width: 32)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Usuarios y accesos").font(.headline)
                                    Text("Consultar usuarios, roles, sesiones y revisiones")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(16)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }

                    if !pendingAreas.isEmpty {
                        Text("Áreas autorizadas pendientes")
                            .font(.title3.bold())

                        ForEach(pendingAreas) { destination in
                            HStack(spacing: 14) {
                                Image(systemName: destination.systemImage)
                                    .font(.title2)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(destination.title)
                                        .font(.headline)
                                    Text("Autorizada; pendiente de configuración en Server")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "hourglass")
                                    .foregroundStyle(.secondary)
                            }
                            .padding(16)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Esta sección no se puede abrir todavía")
                        }
                    }

                    HStack(spacing: 12) {
                        Button("Actualizar contexto", action: onRefreshContext)
                            .buttonStyle(.bordered)
                        Button("Cambiar organización", action: onChangeOrganization)
                            .buttonStyle(.bordered)
                    }

                    Button("Cerrar sesión", role: .destructive, action: onLogout)
                        .buttonStyle(.borderedProminent)
                }
                .padding()
            }
            .navigationTitle("Administración")
            .refreshable { onRefreshContext() }
        }
    }

    private var identityCard: some View {
        let context = sessionStore.authorityContext
        return VStack(alignment: .leading, spacing: 12) {
            Label("Identidad y alcance", systemImage: "person.text.rectangle")
                .font(.headline)

            identityRow("Usuario", sessionStore.currentUser?.displayName)
            identityRow("Organización", context?.organizationName ?? sessionStore.activeOrganization?.commercialName)
            identityRow("Entidad", context?.entityName ?? sessionStore.activeOrganization?.legalName)
            identityRow("Sucursal", context?.branchName)
            identityRow("Actividad", context?.activityName)
            identityRow("Perfil", context?.profileName ?? sessionStore.roles.first?.name)
            identityRow("Sesión", sessionStore.currentSession?.status)

            Text("\(sessionStore.effectivePermissions.count) permisos efectivos")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel("\(sessionStore.effectivePermissions.count) permisos efectivos")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
    }

    private var unavailableState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                pendingAreas.isEmpty ? "Sin capacidades administrativas" : "Sin áreas desplegadas",
                systemImage: pendingAreas.isEmpty ? "lock.shield" : "hourglass"
            )
            .font(.headline)
            Text(unavailableMessage)
                .foregroundStyle(.secondary)
            Text(pendingAreas.isEmpty
                 ? "Cambia de organización o actualiza el contexto. La app no mostrará accesos aparentes."
                 : "Las áreas pendientes se muestran sin habilitar navegación ni solicitudes de red.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
    }

    private var unavailableMessage: String {
        if !pendingAreas.isEmpty {
            return "Tu sesión tiene permisos efectivos, pero estas áreas todavía no están configuradas en Server."
        }
        return policy.hasNamedRole
            ? "Tu rol está visible, pero Server no concedió permisos efectivos para estas áreas."
            : "No existe un rol administrativo efectivo para el contexto actual."
    }

    @ViewBuilder
    private func identityRow(_ title: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(identityValue(value))
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func identityValue(_ value: String?) -> String {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty else {
            return "No asignado"
        }
        return normalized
    }
}

private struct FiscalSriShellView: View {
    @ObservedObject var sessionStore: AuthSessionStore
    let taxSriRepository: any AdminTaxSriRepository
    let electronicDocumentRepository: any AdminElectronicDocumentRepository

    var body: some View {
        NavigationStack {
            List {
                NavigationLink {
                    AdminTaxSriHomeView(
                        sessionStore: sessionStore,
                        repository: taxSriRepository,
                        electronicDocumentRepository: electronicDocumentRepository
                    )
                } label: {
                    Label("Tributario, firma y SRI", systemImage: "checklist.checked")
                }

                NavigationLink {
                    AdminElectronicDocumentsView(
                        viewModel: AdminElectronicDocumentsViewModel(
                            repository: electronicDocumentRepository,
                            permissions: sessionStore.effectivePermissions
                        )
                    )
                } label: {
                    Label("Comprobantes electrónicos", systemImage: "doc.text.magnifyingglass")
                }
            }
            .navigationTitle("Fiscal/SRI")
        }
    }
}
