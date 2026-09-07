//
//  AdminAccountingControlSurfaceView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import SwiftUI

struct AdminAccountingControlSurfaceView: View {
    @Bindable private var viewModel: AdminAccountingControlViewModel

    init(
        expectedOrganizationId: String?,
        effectivePermissions: Set<String>,
        repository: any AdminAccountingControlRepository
    ) {
        self.viewModel = AdminAccountingControlViewModel(
            expectedOrganizationId: expectedOrganizationId,
            effectivePermissions: effectivePermissions,
            repository: repository
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                hero

                if viewModel.isLoading, viewModel.snapshot == nil {
                    loadingCard
                } else if let snapshot = viewModel.snapshot {
                    scopeCard(snapshot)
                    professionalReviewCard(snapshot)
                    sectionCard(snapshot)
                    legalBoundaryCard(snapshot)
                } else {
                    unavailableCard
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Control contable")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await viewModel.load() }
        .task { await viewModel.loadIfNeeded() }
        .alert(
            "Control contable",
            isPresented: Binding(
                get: {
                    viewModel.errorMessage != nil ||
                        viewModel.successMessage != nil
                },
                set: { isPresented in
                    if !isPresented {
                        viewModel.clearMessages()
                    }
                }
            )
        ) {
            Button("Entendido", role: .cancel) {
                viewModel.clearMessages()
            }
        } message: {
            Text(viewModel.errorMessage ?? viewModel.successMessage ?? "")
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "books.vertical.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .frame(width: 48, height: 48)
                    .background(
                        Color.indigo.opacity(0.12),
                        in: RoundedRectangle(
                            cornerRadius: 16,
                            style: .continuous
                        )
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Supervisión contable")
                        .font(.title2.weight(.bold))

                    Text("Políticas, ledger, auditoría, conciliaciones, cierres, contador, snapshots y multicaja.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            AdminAccountingControlNotice(
                title: "Backend autoritativo",
                message: "Nexo Admin presenta estados y decisiones recibidos; no crea asientos, no recalcula saldos y no reescribe historia.",
                systemImage: "server.rack",
                tint: .indigo
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    Color.indigo.opacity(0.14),
                    Color(uiColor: .secondarySystemGroupedBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
    }

    private var loadingCard: some View {
        AdminAccountingControlCard(
            title: "Cargando",
            subtitle: "Consultando la fuente contable autoritativa.",
            systemImage: "arrow.triangle.2.circlepath"
        ) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }

    private var unavailableCard: some View {
        AdminAccountingControlCard(
            title: "Datos todavía no disponibles",
            subtitle: "La superficie falla de forma cerrada y no inventa valores.",
            systemImage: "lock.shield"
        ) {
            AdminAccountingControlNotice(
                title: "Conexión segura pendiente",
                message: viewModel.errorMessage ??
                    "No se recibió una respuesta contable válida.",
                systemImage: "info.circle",
                tint: .secondary
            )

            Button {
                Task { await viewModel.load() }
            } label: {
                Label("Reintentar", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private func scopeCard(
        _ snapshot: AdminAccountingControlSnapshot
    ) -> some View {
        AdminAccountingControlCard(
            title: "Fuente y alcance",
            subtitle: "Identidad completa recibida del backend.",
            systemImage: "scope"
        ) {
            AdminAccountingControlFactRow(
                title: "Organización",
                value: snapshot.scope.organizationName,
                systemImage: "building.2"
            )
            AdminAccountingControlFactRow(
                title: "Entidad legal",
                value: snapshot.scope.legalEntityName,
                systemImage: "building.columns"
            )
            AdminAccountingControlFactRow(
                title: "Ledger",
                value: snapshot.scope.ledgerName,
                systemImage: "books.vertical"
            )
            AdminAccountingControlFactRow(
                title: "Periodo",
                value: snapshot.scope.periodLabel,
                systemImage: "calendar"
            )
            AdminAccountingControlFactRow(
                title: "Revisión fuente",
                value: snapshot.sourceRevision,
                systemImage: "number"
            )
        }
    }

    private func professionalReviewCard(
        _ snapshot: AdminAccountingControlSnapshot
    ) -> some View {
        let workflow = snapshot.accountantWorkflow
        let statusTitle: String
        let tint: Color
        switch workflow.status {
        case .pass:
            statusTitle = "Validación profesional completa"
            tint = .green
        case .blocked:
            statusTitle = "Validación profesional bloqueada"
            tint = .red
        case .reviewRequired:
            statusTitle = "Revisión de contador pendiente"
            tint = .orange
        }

        return AdminAccountingControlCard(
            title: "Validación profesional",
            subtitle: "Los checkpoints humanos se muestran sin convertir pruebas técnicas en validación contable.",
            systemImage: "person.badge.shield.checkmark"
        ) {
            AdminAccountingControlNotice(
                title: statusTitle,
                message: "Fundamentos: \(workflow.foundationCheckpoint.rawValue) · cierre: \(workflow.closeoutCheckpoint.rawValue) · hallazgos bloqueantes: \(workflow.blockingFindingsOpen).",
                systemImage: "person.text.rectangle",
                tint: tint
            )
        }
    }

    private func sectionCard(
        _ snapshot: AdminAccountingControlSnapshot
    ) -> some View {
        AdminAccountingControlCard(
            title: "Áreas de supervisión",
            subtitle: "Cada área conserva permisos, scope, versión y evidencia.",
            systemImage: "square.grid.2x2"
        ) {
            VStack(spacing: 10) {
                sectionLink(
                    .policyVersions,
                    snapshot: snapshot,
                    title: "Políticas y mapeos",
                    subtitle: "\(snapshot.policyVersions.count) versiones",
                    systemImage: "point.3.connected.trianglepath.dotted"
                )
                sectionLink(
                    .ledgerChartPeriods,
                    snapshot: snapshot,
                    title: "Ledger, plan y periodos",
                    subtitle: snapshot.ledger.periodStatus,
                    systemImage: "books.vertical"
                )
                sectionLink(
                    .postingReversalAudit,
                    snapshot: snapshot,
                    title: "Posting y reversos",
                    subtitle: "\(snapshot.postingAudit.count) eventos auditados",
                    systemImage: "arrow.uturn.backward.circle"
                )
                sectionLink(
                    .reconciliations,
                    snapshot: snapshot,
                    title: "Conciliaciones",
                    subtitle: "\(snapshot.reconciliations.count) controles",
                    systemImage: "arrow.triangle.2.circlepath"
                )
                sectionLink(
                    .closeReopen,
                    snapshot: snapshot,
                    title: "Cierre y reapertura",
                    subtitle: "\(snapshot.closeReopen.count) periodos",
                    systemImage: "lock.rotation"
                )
                sectionLink(
                    .accountantWorkflow,
                    snapshot: snapshot,
                    title: "Flujo del contador",
                    subtitle: "\(snapshot.accountantWorkflow.queueCount) pendientes",
                    systemImage: "person.crop.rectangle.stack"
                )
                sectionLink(
                    .countryCapabilities,
                    snapshot: snapshot,
                    title: "Country pack y capacidades",
                    subtitle: snapshot.countryCapability.packIdentifier,
                    systemImage: "globe.americas.fill"
                )
                sectionLink(
                    .publishedSnapshots,
                    snapshot: snapshot,
                    title: "Snapshots publicados",
                    subtitle: "\(snapshot.publishedSnapshots.count) versiones",
                    systemImage: "doc.on.doc"
                )
                sectionLink(
                    .supportDiagnostics,
                    snapshot: snapshot,
                    title: "Diagnóstico seguro",
                    subtitle: "\(snapshot.supportDiagnostics.count) diagnósticos",
                    systemImage: "stethoscope"
                )
                sectionLink(
                    .verifiedClaims,
                    snapshot: snapshot,
                    title: "Afirmaciones verificadas",
                    subtitle: snapshot.countryCapability.claimStatus.rawValue,
                    systemImage: "checkmark.seal"
                )
                sectionLink(
                    .multiCash,
                    snapshot: snapshot,
                    title: "Supervisión multicaja",
                    subtitle: "\(snapshot.multiCash.count) atribuciones",
                    systemImage: "rectangle.stack.badge.person.crop"
                )
            }
        }
    }

    @ViewBuilder
    private func sectionLink(
        _ section: AdminAccountingControlSection,
        snapshot: AdminAccountingControlSnapshot,
        title: String,
        subtitle: String,
        systemImage: String
    ) -> some View {
        if viewModel.canView(section) {
            NavigationLink {
                AdminAccountingControlDetailView(
                    section: section,
                    snapshot: snapshot
                )
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: systemImage)
                        .foregroundStyle(.indigo)
                        .frame(width: 30)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(12)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func legalBoundaryCard(
        _ snapshot: AdminAccountingControlSnapshot
    ) -> some View {
        AdminAccountingControlCard(
            title: "Límites del alcance",
            subtitle: "La interfaz no amplía capacidades legales ni operativas.",
            systemImage: "checkmark.shield"
        ) {
            AdminAccountingControlNotice(
                title: "Capacidad verificada solamente",
                message: "No se declara cumplimiento oficial o legal fuera de las capacidades verificadas y su evidencia.",
                systemImage: "doc.badge.ellipsis",
                tint: .orange
            )
            AdminAccountingControlNotice(
                title: "Administración completa diferida",
                message: "29R.S supervisa conciliación, diferencias y atribución heredada. La administración integral de cajas y accesos permanece en 31R.",
                systemImage: "rectangle.stack.badge.person.crop",
                tint: snapshot.completeRegisterAccessAdministrationIncluded
                    ? .red
                    : .secondary
            )
        }
    }
}

private struct AdminAccountingControlDetailView: View {
    let section: AdminAccountingControlSection
    let snapshot: AdminAccountingControlSnapshot

    var body: some View {
        List {
            content
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .policyVersions:
            ForEach(snapshot.policyVersions) { item in
                detailRow(
                    item.policyCode,
                    "Política \(item.policyVersion) · mapeo \(item.mappingVersion) · \(item.status)"
                )
            }
        case .ledgerChartPeriods:
            detailRow("Plan de cuentas", snapshot.ledger.chartVersion)
            detailRow("Ledger", snapshot.ledger.ledgerStatus)
            detailRow("Periodo", snapshot.ledger.periodStatus)
            detailRow("Secuencia", snapshot.ledger.journalSequenceStatus)
            detailRow(
                "Excepciones abiertas",
                String(snapshot.ledger.openExceptionCount)
            )
        case .postingReversalAudit:
            ForEach(snapshot.postingAudit) { item in
                detailRow(
                    item.journalEntryId,
                    "\(item.action) · \(item.status) · \(item.actorDisplayName)"
                )
            }
        case .reconciliations:
            ForEach(snapshot.reconciliations) { item in
                detailRow(
                    item.kind,
                    "\(item.status) · diferencia \(item.difference.displayValue)"
                )
            }
        case .closeReopen:
            ForEach(snapshot.closeReopen) { item in
                detailRow(
                    item.periodId,
                    "\(item.status) · checklist \(item.checklistStatus) · reapertura \(item.reopenWorkflowStatus ?? "—")"
                )
            }
        case .accountantWorkflow:
            detailRow(
                "Estado",
                snapshot.accountantWorkflow.status.rawValue
            )
            detailRow(
                "Checkpoint A",
                snapshot.accountantWorkflow.foundationCheckpoint.rawValue
            )
            detailRow(
                "Checkpoint B",
                snapshot.accountantWorkflow.closeoutCheckpoint.rawValue
            )
            detailRow(
                "Marco",
                snapshot.accountantWorkflow.frameworkContext ?? "Pendiente"
            )
        case .countryCapabilities:
            detailRow(
                "Jurisdicción",
                snapshot.countryCapability.jurisdictionCode
            )
            detailRow("Pack", snapshot.countryCapability.packIdentifier)
            detailRow("Versión", snapshot.countryCapability.packVersion)
            detailRow(
                "Capacidades verificadas",
                snapshot.countryCapability.verifiedCapabilityCodes.joined(
                    separator: ", "
                )
            )
        case .publishedSnapshots:
            ForEach(snapshot.publishedSnapshots) { item in
                detailRow(
                    "Versión \(item.version)",
                    "\(item.status) · \(item.semanticSha256.prefix(12))…"
                )
            }
        case .supportDiagnostics:
            ForEach(snapshot.supportDiagnostics) { item in
                detailRow(
                    item.safeSummary,
                    "\(item.status) · \(item.correlationId)"
                )
            }
        case .verifiedClaims:
            detailRow(
                "Estado",
                snapshot.countryCapability.claimStatus.rawValue
            )
            detailRow(
                "Afirmación",
                snapshot.countryCapability.legalClaimStatement ??
                    "Sin afirmación oficial o legal"
            )
        case .multiCash:
            ForEach(snapshot.multiCash) { item in
                detailRow(
                    item.registerId ?? "Atribución heredada",
                    "\(item.reconciliationStatus) · variación \(item.variance.displayValue) · \(item.attributionStatus)"
                )
            }
        }
    }

    private var title: String {
        switch section {
        case .policyVersions: return "Políticas"
        case .ledgerChartPeriods: return "Ledger y periodos"
        case .postingReversalAudit: return "Posting y reversos"
        case .reconciliations: return "Conciliaciones"
        case .closeReopen: return "Cierre y reapertura"
        case .accountantWorkflow: return "Flujo del contador"
        case .countryCapabilities: return "Country pack"
        case .publishedSnapshots: return "Snapshots"
        case .supportDiagnostics: return "Diagnóstico"
        case .verifiedClaims: return "Afirmaciones"
        case .multiCash: return "Multicaja"
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(value)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }
}

private struct AdminAccountingControlCard<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(.indigo)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }
}

private struct AdminAccountingControlNotice: View {
    let title: String
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            tint.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

private struct AdminAccountingControlFactRow: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(title)
                .font(.subheadline)
            Spacer(minLength: 10)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
