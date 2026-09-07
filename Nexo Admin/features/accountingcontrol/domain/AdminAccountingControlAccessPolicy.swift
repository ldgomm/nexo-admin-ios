//
//  AdminAccountingControlAccessPolicy.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

enum AdminAccountingControlPermission {
    static let policyView = "accounting.policy.view"
    static let ledgerView = "accounting.ledger.view"
    static let postingAuditView = "accounting.audit.view"
    static let reconciliationView = "accounting.reconciliation.view"
    static let closeView = "accounting.close.view"
    static let reopenRequest = "accounting.reopen.request"
    static let workflowView = "accounting.accountant_workflow.view"
    static let workflowDecision = "accounting.accountant_workflow.decide"
    static let countryCapabilitiesView = "accounting.country_capabilities.view"
    static let snapshotsView = "accounting.snapshots.view"
    static let snapshotSupersessionRequest = "accounting.snapshots.supersede.request"
    static let supportDiagnosticsView = "accounting.support_diagnostics.view"
    static let supportDiagnosticsAcknowledge = "accounting.support_diagnostics.acknowledge"
    static let verifiedClaimsView = "accounting.verified_claims.view"
    static let multiCashView = "accounting.multi_cash_oversight.view"
    static let evidenceView = "accounting.evidence.view"

    static let surfaceReadPermissions: Set<String> = [
        policyView,
        ledgerView,
        postingAuditView,
        reconciliationView,
        closeView,
        workflowView,
        countryCapabilitiesView,
        snapshotsView,
        supportDiagnosticsView,
        verifiedClaimsView,
        multiCashView
    ]
}

struct AdminAccountingControlAccessPolicy: Equatable, Sendable {
    private let effectivePermissions: Set<String>

    init(effectivePermissions: Set<String>) {
        self.effectivePermissions = Set(
            effectivePermissions.compactMap { value in
                let normalized = value.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                return normalized.isEmpty ? nil : normalized
            }
        )
    }

    var canViewSurface: Bool {
        isSuperuser || !effectivePermissions.isDisjoint(
            with: AdminAccountingControlPermission.surfaceReadPermissions
        )
    }

    func canView(_ section: AdminAccountingControlSection) -> Bool {
        isSuperuser || allows(permission(for: section))
    }

    func allowsDecision(
        _ kind: AdminAccountingControlDecisionKind,
        capabilities: AdminAccountingControlCapabilities
    ) -> Bool {
        switch kind {
        case .requestPeriodReopen:
            return allows(AdminAccountingControlPermission.reopenRequest) &&
                capabilities.canRequestPeriodReopen
        case .recordAccountantWorkflowDecision:
            return allows(AdminAccountingControlPermission.workflowDecision) &&
                capabilities.canRecordAccountantWorkflowDecision
        case .requestSnapshotSupersession:
            return allows(
                AdminAccountingControlPermission.snapshotSupersessionRequest
            ) && capabilities.canRequestSnapshotSupersession
        case .acknowledgeSupportDiagnostic:
            return allows(
                AdminAccountingControlPermission.supportDiagnosticsAcknowledge
            ) && capabilities.canAcknowledgeSupportDiagnostic
        }
    }

    func canViewEvidence(
        capabilities: AdminAccountingControlCapabilities
    ) -> Bool {
        allows(AdminAccountingControlPermission.evidenceView) &&
            capabilities.canViewEvidence
    }

    private var isSuperuser: Bool {
        effectivePermissions.contains("*")
    }

    private func allows(_ permission: String) -> Bool {
        isSuperuser || effectivePermissions.contains(permission)
    }

    private func permission(
        for section: AdminAccountingControlSection
    ) -> String {
        switch section {
        case .policyVersions:
            return AdminAccountingControlPermission.policyView
        case .ledgerChartPeriods:
            return AdminAccountingControlPermission.ledgerView
        case .postingReversalAudit:
            return AdminAccountingControlPermission.postingAuditView
        case .reconciliations:
            return AdminAccountingControlPermission.reconciliationView
        case .closeReopen:
            return AdminAccountingControlPermission.closeView
        case .accountantWorkflow:
            return AdminAccountingControlPermission.workflowView
        case .countryCapabilities:
            return AdminAccountingControlPermission.countryCapabilitiesView
        case .publishedSnapshots:
            return AdminAccountingControlPermission.snapshotsView
        case .supportDiagnostics:
            return AdminAccountingControlPermission.supportDiagnosticsView
        case .verifiedClaims:
            return AdminAccountingControlPermission.verifiedClaimsView
        case .multiCash:
            return AdminAccountingControlPermission.multiCashView
        }
    }
}
