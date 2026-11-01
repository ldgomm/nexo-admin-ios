//
//  AdminProfileCapabilityGovernanceView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import SwiftUI

struct AdminProfileCapabilityGovernanceView: View {
    @StateObject private var viewModel: AdminProfileCapabilityViewModel
    @State private var selectedTab: GovernanceTab = .profiles

    init(
        repository: any AdminProfileCapabilityRepository,
        permissions: Set<String>
    ) {
        let authorization = AdminProfileCapabilityAuthorization(permissions: permissions)
        _viewModel = StateObject(
            wrappedValue: AdminProfileCapabilityViewModel(
                repository: repository,
                permissions: permissions
            )
        )
        _selectedTab = State(
            initialValue: authorization.canViewBusinessProfiles ? .profiles : .capabilities
        )
    }

    var body: some View {
        List {
            permissionSection
            feedbackSection

            Section {
                Picker("Vista", selection: $selectedTab) {
                    ForEach(GovernanceTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }

            stateContent
        }
        .navigationTitle("Perfiles y capacidades")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    if viewModel.isLoading {
                        ProgressView()
                    } else {
                        Label("Actualizar", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isLoading || viewModel.isMutating)
                .accessibilityIdentifier("admin.profile-capability.refresh")
            }
        }
        .task { await viewModel.loadIfNeeded() }
    }

    private var permissionSection: some View {
        Section("Permisos efectivos") {
            GovernancePermissionRow(
                title: "Perfiles",
                read: viewModel.authorization.canViewBusinessProfiles,
                manage: viewModel.authorization.canManageBusinessProfiles
            )
            GovernancePermissionRow(
                title: "Capacidades",
                read: viewModel.authorization.canViewCapabilities,
                manage: viewModel.authorization.canManageCapabilities
            )
            Text("La interfaz oculta acciones sin permiso; el backend vuelve a autorizar cada lectura y cambio.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var feedbackSection: some View {
        if let error = viewModel.errorMessage {
            Section {
                GovernanceMessage(
                    title: "No se completó la operación",
                    message: error,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .red
                )
                if viewModel.pendingMutation != nil {
                    HStack {
                        Button("Reintentar con la misma clave") {
                            Task { await viewModel.retryPendingMutation() }
                        }
                        .disabled(viewModel.isMutating)
                        Spacer()
                        Button("Descartar", role: .destructive) {
                            viewModel.discardPendingMutation()
                        }
                        .disabled(viewModel.isMutating)
                    }
                    Text("El reintento conserva exactamente la misma clave de idempotencia y primero exige read-back del recurso.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let success = viewModel.successMessage {
            Section {
                GovernanceMessage(
                    title: "Operación verificada",
                    message: success,
                    systemImage: "checkmark.seal.fill",
                    tint: .green
                )
                if let readBack = viewModel.lastReadBack {
                    LabeledContent("Estado leído", value: readBack.refreshedStatus.readableSnakeCase)
                    LabeledContent("Eventos de historial", value: "\(readBack.historyCount)")
                }
            }
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch viewModel.loadState {
        case .idle, .loading:
            Section {
                GovernanceStateCard(
                    systemImage: "arrow.triangle.2.circlepath",
                    title: "Cargando gobierno",
                    message: "Leyendo perfiles, capacidades y readiness desde la organización activa.",
                    showsProgress: true,
                    actionTitle: nil,
                    action: nil
                )
            }
        case .forbidden(let message):
            Section {
                GovernanceStateCard(
                    systemImage: "lock.fill",
                    title: "Acceso denegado",
                    message: message,
                    showsProgress: false,
                    actionTitle: nil,
                    action: nil
                )
            }
        case .failed(let message):
            Section {
                GovernanceStateCard(
                    systemImage: "wifi.exclamationmark",
                    title: "No se pudo cargar",
                    message: message,
                    showsProgress: false,
                    actionTitle: "Reintentar",
                    action: { Task { await viewModel.refresh() } }
                )
            }
        case .loaded:
            loadedSections
        }
    }

    @ViewBuilder
    private var loadedSections: some View {
        switch selectedTab {
        case .profiles:
            profilesSections
        case .capabilities:
            capabilitySections
        case .readiness:
            readinessSections
        }
    }

    @ViewBuilder
    private var profilesSections: some View {
        if !viewModel.authorization.canViewBusinessProfiles {
            Section {
                GovernanceStateCard(
                    systemImage: "lock.fill",
                    title: "Perfiles restringidos",
                    message: "Se requiere business_profiles.view.",
                    showsProgress: false,
                    actionTitle: nil,
                    action: nil
                )
            }
        } else if viewModel.businessProfiles.isEmpty {
            Section {
                GovernanceStateCard(
                    systemImage: "person.3.sequence",
                    title: "Sin perfiles",
                    message: "La colección fue leída correctamente y está vacía.",
                    showsProgress: false,
                    actionTitle: "Actualizar",
                    action: { Task { await viewModel.refresh() } }
                )
            }
        } else {
            Section("Perfiles de negocio") {
                ForEach(viewModel.businessProfiles) { profile in
                    NavigationLink {
                        AdminGovernanceBusinessProfileDetailView(
                            viewModel: viewModel,
                            profile: profile
                        )
                    } label: {
                        GovernanceResourceRow(
                            title: profile.displayName,
                            code: profile.profileCode,
                            status: profile.status,
                            issueCount: profile.issueCount,
                            ready: profile.validOperationalContext
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var capabilitySections: some View {
        if !viewModel.authorization.canViewCapabilities {
            Section {
                GovernanceStateCard(
                    systemImage: "lock.fill",
                    title: "Capacidades restringidas",
                    message: "Se requiere capabilities.view.",
                    showsProgress: false,
                    actionTitle: nil,
                    action: nil
                )
            }
        } else {
            Section("Bundles") {
                if viewModel.capabilityBundles.isEmpty {
                    Text("Colección leída correctamente: no hay bundles configurados.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.capabilityBundles) { bundle in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(bundle.displayName).font(.headline)
                                Spacer()
                                GovernanceStatusBadge(status: bundle.status)
                            }
                            Text(bundle.bundleCode).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Text("\(bundle.requiredMemberCount) requeridas · \(bundle.memberCount) miembros · v\(bundle.version)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("Capacidades") {
                if viewModel.capabilities.isEmpty {
                    GovernanceStateCard(
                        systemImage: "puzzlepiece.extension",
                        title: "Sin capacidades",
                        message: "La colección fue leída correctamente y está vacía.",
                        showsProgress: false,
                        actionTitle: "Actualizar",
                        action: { Task { await viewModel.refresh() } }
                    )
                } else {
                    ForEach(viewModel.capabilities) { capability in
                        NavigationLink {
                            AdminGovernanceCapabilityDetailView(
                                viewModel: viewModel,
                                capability: capability
                            )
                        } label: {
                            GovernanceResourceRow(
                                title: capability.capabilityCode,
                                code: capability.ownerDomain,
                                status: capability.status,
                                issueCount: capability.issueCount,
                                ready: capability.ready
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var readinessSections: some View {
        if !viewModel.authorization.canViewReadiness {
            Section {
                GovernanceStateCard(
                    systemImage: "lock.fill",
                    title: "Readiness restringido",
                    message: "Esta lectura requiere business_profiles.view y capabilities.view.",
                    showsProgress: false,
                    actionTitle: nil,
                    action: nil
                )
            }
        } else if let readiness = viewModel.readiness {
            Section("Estado general") {
                GovernanceMessage(
                    title: readiness.ready ? "Gobierno listo" : "Gobierno bloqueado",
                    message: readiness.overallStatus.readableSnakeCase,
                    systemImage: readiness.ready ? "checkmark.seal.fill" : "exclamationmark.octagon.fill",
                    tint: readiness.ready ? .green : .orange
                )
                LabeledContent("Generado", value: readiness.generatedAt)
            }
            Section("Perfiles") {
                GovernanceReadinessAggregateView(value: readiness.businessProfiles)
            }
            Section("Capacidades") {
                GovernanceReadinessAggregateView(value: readiness.capabilities)
            }
        } else {
            Section {
                GovernanceStateCard(
                    systemImage: "checklist.unchecked",
                    title: "Sin snapshot de readiness",
                    message: "El endpoint respondió sin un snapshot utilizable. Vuelve a cargar.",
                    showsProgress: false,
                    actionTitle: "Actualizar",
                    action: { Task { await viewModel.refresh() } }
                )
            }
        }
    }
}

private enum GovernanceTab: String, CaseIterable, Identifiable {
    case profiles
    case capabilities
    case readiness

    var id: String { rawValue }

    var title: String {
        switch self {
        case .profiles: "Perfiles"
        case .capabilities: "Capacidades"
        case .readiness: "Readiness"
        }
    }
}

private struct AdminGovernanceBusinessProfileDetailView: View {
    @ObservedObject var viewModel: AdminProfileCapabilityViewModel
    let profile: AdminGovernanceBusinessProfile

    @State private var selectedStatus: String
    @State private var reason = ""
    @State private var schedulesChange = false
    @State private var effectiveAt = Date().addingTimeInterval(300)
    @State private var confirmsChange = false

    init(viewModel: AdminProfileCapabilityViewModel, profile: AdminGovernanceBusinessProfile) {
        self.viewModel = viewModel
        self.profile = profile
        _selectedStatus = State(initialValue: profile.status.uppercased())
    }

    private var current: AdminGovernanceBusinessProfile {
        viewModel.businessProfiles.first(where: { $0.id == profile.id }) ?? profile
    }

    private var blocksLastContext: Bool {
        selectedStatus != "ACTIVE"
            && current.validOperationalContext
            && viewModel.validOperationalProfileCount <= 1
    }

    var body: some View {
        Form {
            Section("Perfil") {
                LabeledContent("Nombre", value: current.displayName)
                LabeledContent("Código", value: current.profileCode)
                LabeledContent("Estado") { GovernanceStatusBadge(status: current.status) }
                LabeledContent("Definición", value: current.definitionStatus.readableSnakeCase)
                LabeledContent("Bundle", value: current.capabilityBundle.displayName)
                LabeledContent("Versión", value: "\(current.version)")
                LabeledContent("Problemas", value: "\(current.issueCount)")
                LabeledContent(
                    "Contexto operativo",
                    value: current.validOperationalContext ? "Válido" : "No válido"
                )
            }

            GovernanceMutationFeedbackView(viewModel: viewModel, resourceId: current.id)

            if viewModel.authorization.canManageBusinessProfiles {
                lifecycleSection
            } else {
                Section("Ciclo de vida") {
                    GovernanceMessage(
                        title: "Sólo lectura",
                        message: "Se requiere business_profiles.lifecycle.manage para cambiar el estado.",
                        systemImage: "eye.fill",
                        tint: .gray
                    )
                }
            }

            historySection
        }
        .navigationTitle(current.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.loadBusinessProfileHistory(for: current) }
    }

    private var lifecycleSection: some View {
        Section("Cambiar ciclo de vida") {
            Picker("Estado solicitado", selection: $selectedStatus) {
                ForEach(["ACTIVE", "INACTIVE", "SUPERSEDED"], id: \.self) {
                    Text($0.readableSnakeCase).tag($0)
                }
            }
            TextField("Motivo auditable", text: $reason, axis: .vertical)
                .lineLimit(2...5)
            Text("\(reason.trimmingCharacters(in: .whitespacesAndNewlines).count)/500")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Programar cambio", isOn: $schedulesChange)
            if schedulesChange {
                DatePicker(
                    "Fecha efectiva",
                    selection: $effectiveAt,
                    in: Date()...,
                    displayedComponents: [.date, .hourAndMinute]
                )
            }
            Toggle("Confirmo este cambio de gobierno", isOn: $confirmsChange)

            if blocksLastContext {
                GovernanceMessage(
                    title: "Último contexto operativo",
                    message: "Activa otro perfil válido antes de desactivar éste.",
                    systemImage: "shield.lefthalf.filled.badge.checkmark",
                    tint: .orange
                )
            }

            Button {
                Task {
                    let ok = await viewModel.changeBusinessProfileLifecycle(
                        current,
                        requestedStatus: selectedStatus,
                        reason: reason,
                        effectiveAt: schedulesChange ? effectiveAt : nil
                    )
                    if ok {
                        reason = ""
                        confirmsChange = false
                    }
                }
            } label: {
                if viewModel.isMutating {
                    ProgressView()
                } else {
                    Text("Aplicar y verificar read-back")
                }
            }
            .disabled(
                viewModel.isMutating
                    || !confirmsChange
                    || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || reason.trimmingCharacters(in: .whitespacesAndNewlines).count > 500
                    || blocksLastContext
            )
            .accessibilityIdentifier("admin.business-profile.lifecycle.apply")
        }
    }

    @ViewBuilder
    private var historySection: some View {
        Section("Historial") {
            if let error = viewModel.historyErrors[current.id] {
                GovernanceMessage(
                    title: "No se pudo leer el historial",
                    message: error,
                    systemImage: "clock.badge.exclamationmark",
                    tint: .red
                )
                Button("Reintentar historial") {
                    Task { await viewModel.loadBusinessProfileHistory(for: current) }
                }
            } else if let history = viewModel.businessProfileHistory[current.id] {
                if history.isEmpty {
                    Text("Historial leído correctamente: no hay eventos.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(history) { entry in
                        GovernanceHistoryRow(entry: entry)
                    }
                }
            } else {
                HStack { ProgressView(); Text("Leyendo historial…") }
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct AdminGovernanceCapabilityDetailView: View {
    @ObservedObject var viewModel: AdminProfileCapabilityViewModel
    let capability: AdminGovernanceCapability

    @State private var selectedStatus: String
    @State private var reason = ""
    @State private var schedulesChange = false
    @State private var effectiveAt = Date().addingTimeInterval(300)
    @State private var confirmsChange = false

    init(viewModel: AdminProfileCapabilityViewModel, capability: AdminGovernanceCapability) {
        self.viewModel = viewModel
        self.capability = capability
        _selectedStatus = State(initialValue: capability.status.uppercased())
    }

    private var current: AdminGovernanceCapability {
        viewModel.capabilities.first(where: { $0.id == capability.id }) ?? capability
    }

    var body: some View {
        Form {
            Section("Capacidad") {
                LabeledContent("Código", value: current.capabilityCode)
                LabeledContent("Dominio", value: current.ownerDomain)
                LabeledContent("Estado") { GovernanceStatusBadge(status: current.status) }
                LabeledContent("Versión", value: "\(current.version)")
                LabeledContent("Visible en UI", value: current.uiVisible ? "Sí" : "No")
                LabeledContent("Ready", value: current.ready ? "Sí" : "No")
                LabeledContent("Gates", value: "\(current.readyGateCount)/\(current.gateCount)")
                LabeledContent("Dependencias", value: "\(current.dependencyCount)")
                LabeledContent("Problemas", value: "\(current.issueCount)")
            }

            Section("Referencias gobernadas") {
                LabeledContent("Implementación", value: current.implementationRef)
                LabeledContent("Migración", value: current.migrationRef)
                LabeledContent("Permiso", value: current.permissionRef)
                LabeledContent("País", value: current.countryGateRef)
                if let professional = current.professionalGateRef {
                    LabeledContent("Profesional", value: professional)
                }
                LabeledContent("Contabilidad", value: current.accountingGateRef)
            }

            GovernanceMutationFeedbackView(viewModel: viewModel, resourceId: current.id)

            if viewModel.authorization.canManageCapabilities {
                lifecycleSection
            } else {
                Section("Ciclo de vida") {
                    GovernanceMessage(
                        title: "Sólo lectura",
                        message: "Se requiere capabilities.lifecycle.manage para cambiar el estado.",
                        systemImage: "eye.fill",
                        tint: .gray
                    )
                }
            }

            historySection
        }
        .navigationTitle(current.capabilityCode)
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.loadCapabilityHistory(for: current) }
    }

    private var lifecycleSection: some View {
        Section("Cambiar ciclo de vida") {
            Picker("Estado solicitado", selection: $selectedStatus) {
                ForEach(["READY", "ACTIVE", "INACTIVE"], id: \.self) {
                    Text($0.readableSnakeCase).tag($0)
                }
            }
            TextField("Motivo auditable", text: $reason, axis: .vertical)
                .lineLimit(2...5)
            Text("\(reason.trimmingCharacters(in: .whitespacesAndNewlines).count)/500")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle("Programar cambio", isOn: $schedulesChange)
            if schedulesChange {
                DatePicker(
                    "Fecha efectiva",
                    selection: $effectiveAt,
                    in: Date()...,
                    displayedComponents: [.date, .hourAndMinute]
                )
            }
            Toggle("Confirmo este cambio de gobierno", isOn: $confirmsChange)
            Button {
                Task {
                    let ok = await viewModel.changeCapabilityLifecycle(
                        current,
                        requestedStatus: selectedStatus,
                        reason: reason,
                        effectiveAt: schedulesChange ? effectiveAt : nil
                    )
                    if ok {
                        reason = ""
                        confirmsChange = false
                    }
                }
            } label: {
                if viewModel.isMutating {
                    ProgressView()
                } else {
                    Text("Aplicar y verificar read-back")
                }
            }
            .disabled(
                viewModel.isMutating
                    || !confirmsChange
                    || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || reason.trimmingCharacters(in: .whitespacesAndNewlines).count > 500
            )
            .accessibilityIdentifier("admin.capability.lifecycle.apply")
        }
    }

    @ViewBuilder
    private var historySection: some View {
        Section("Historial") {
            if let error = viewModel.historyErrors[current.id] {
                GovernanceMessage(
                    title: "No se pudo leer el historial",
                    message: error,
                    systemImage: "clock.badge.exclamationmark",
                    tint: .red
                )
                Button("Reintentar historial") {
                    Task { await viewModel.loadCapabilityHistory(for: current) }
                }
            } else if let history = viewModel.capabilityHistory[current.id] {
                if history.isEmpty {
                    Text("Historial leído correctamente: no hay eventos.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(history) { entry in
                        GovernanceHistoryRow(entry: entry)
                    }
                }
            } else {
                HStack { ProgressView(); Text("Leyendo historial…") }
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct GovernancePermissionRow: View {
    let title: String
    let read: Bool
    let manage: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Label(read ? "Lectura" : "Sin lectura", systemImage: read ? "eye.fill" : "eye.slash.fill")
                .font(.caption)
                .foregroundStyle(read ? Color.green : Color.gray)
            Label(manage ? "Gestión" : "Sólo lectura", systemImage: manage ? "pencil.circle.fill" : "lock.fill")
                .font(.caption)
                .foregroundStyle(manage ? Color.orange : Color.gray)
        }
    }
}

private struct GovernanceMutationFeedbackView: View {
    @ObservedObject var viewModel: AdminProfileCapabilityViewModel
    let resourceId: String

    var body: some View {
        if let error = viewModel.errorMessage {
            Section("Resultado") {
                GovernanceMessage(
                    title: "Cambio no confirmado",
                    message: error,
                    systemImage: "exclamationmark.triangle.fill",
                    tint: .red
                )
                if viewModel.pendingMutation?.resource.id == resourceId {
                    Button("Reintentar con la misma clave") {
                        Task { await viewModel.retryPendingMutation() }
                    }
                    .disabled(viewModel.isMutating)
                    Button("Descartar reintento", role: .destructive) {
                        viewModel.discardPendingMutation()
                    }
                    .disabled(viewModel.isMutating)
                    Text("El reintento conserva la clave de idempotencia de la solicitud original.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if let success = viewModel.successMessage,
                  viewModel.lastReadBack?.lifecycle.resourceId == resourceId {
            Section("Resultado") {
                GovernanceMessage(
                    title: "Read-back confirmado",
                    message: success,
                    systemImage: "checkmark.seal.fill",
                    tint: .green
                )
                if let readBack = viewModel.lastReadBack {
                    LabeledContent("Estado leído", value: readBack.refreshedStatus.readableSnakeCase)
                    LabeledContent("Eventos de historial", value: "\(readBack.historyCount)")
                }
            }
        }
    }
}

private struct GovernanceResourceRow: View {
    let title: String
    let code: String
    let status: String
    let issueCount: Int
    let ready: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                GovernanceStatusBadge(status: status)
            }
            Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack {
                Label(ready ? "Ready" : "Bloqueado", systemImage: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ready ? Color.green : Color.orange)
                Spacer()
                Text("\(issueCount) problemas")
                    .foregroundStyle(issueCount == 0 ? Color.secondary : Color.red)
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
    }
}

private struct GovernanceStatusBadge: View {
    let status: String

    var body: some View {
        Text(status.readableSnakeCase)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(tint)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var tint: Color {
        switch status.uppercased() {
        case "ACTIVE", "READY": .green
        case "INACTIVE", "SUPERSEDED": .gray
        default: .orange
        }
    }
}

private struct GovernanceHistoryRow: View {
    let entry: AdminProfileCapabilityHistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.resultingStatus.readableSnakeCase).font(.subheadline.weight(.semibold))
                Spacer()
                Text(entry.changedAt).font(.caption2).foregroundStyle(.secondary)
            }
            if let priorStatus = entry.priorStatus {
                Text("\(priorStatus.readableSnakeCase) → \(entry.resultingStatus.readableSnakeCase)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(entry.reason).font(.caption)
            Text("Por \(entry.changedBy) · efectivo \(entry.effectiveAt)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct GovernanceReadinessAggregateView: View {
    let value: AdminProfileCapabilityReadinessAggregate

    var body: some View {
        HStack(spacing: 12) {
            GovernanceMetric(title: "Total", value: value.total, tint: .blue)
            GovernanceMetric(title: "Ready", value: value.ready, tint: .green)
            GovernanceMetric(title: "Bloqueadas", value: value.blocked, tint: .orange)
        }
    }
}

private struct GovernanceMetric: View {
    let title: String
    let value: Int
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            Text("\(value)").font(.title3.bold()).foregroundStyle(tint)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct GovernanceMessage: View {
    let title: String
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct GovernanceStateCard: View {
    let systemImage: String
    let title: String
    let message: String
    let showsProgress: Bool
    let actionTitle: String?
    let action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            if showsProgress {
                ProgressView()
            } else {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
            Text(title).font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }
}
