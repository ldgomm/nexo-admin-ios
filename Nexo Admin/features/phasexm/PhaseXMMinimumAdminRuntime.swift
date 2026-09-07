//
//  PhaseXMMinimumAdminRuntime.swift
//  Nexo Admin
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

public enum PhaseXMAdminOperation: String, CaseIterable, Hashable, Sendable {
    case create
    case review
    case approve
    case execute
    case close
    case report
}

public struct PhaseXMAdminRuntimeItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let permission: String
    public let canonicalOwner: String
    public let contractPath: String
    public let operations: Set<PhaseXMAdminOperation>
    public let professionalReview: Bool
    public let destructiveActionAllowed: Bool
    public let idempotencyRequired: Bool

    public init(
        id: String,
        title: String,
        permission: String,
        canonicalOwner: String,
        contractPath: String,
        operations: Set<PhaseXMAdminOperation>,
        professionalReview: Bool = false,
        destructiveActionAllowed: Bool = false,
        idempotencyRequired: Bool = true
    ) {
        self.id = id
        self.title = title
        self.permission = permission
        self.canonicalOwner = canonicalOwner
        self.contractPath = contractPath
        self.operations = operations
        self.professionalReview = professionalReview
        self.destructiveActionAllowed = destructiveActionAllowed
        self.idempotencyRequired = idempotencyRequired
    }
}

public struct PhaseXMAdminActorContext: Hashable, Sendable {
    public let organisationID: String
    public let actorID: String
    public let scopes: Set<String>
    public let permissions: Set<String>
    public let segregationConflicts: Set<String>

    public init(
        organisationID: String,
        actorID: String,
        scopes: Set<String>,
        permissions: Set<String>,
        segregationConflicts: Set<String>
    ) {
        self.organisationID = organisationID
        self.actorID = actorID
        self.scopes = scopes
        self.permissions = permissions
        self.segregationConflicts = segregationConflicts
    }
}

public enum PhaseXMMinimumAdminRuntime {
    public static let catalogue: [PhaseXMAdminRuntimeItem] = [
        .init(id: "M.A01", title: "Enterprise dimensions", permission: "dimensions.admin",
              canonicalOwner: "platform.enterprise_dimensions", contractPath: "/admin/runtime/dimensions",
              operations: [.create, .review, .approve, .close, .report]),
        .init(id: "M.A02", title: "Workflow policies", permission: "workflow.policy.admin",
              canonicalOwner: "foundation.workflow", contractPath: "/admin/runtime/workflow-policies",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A03", title: "Units and conversions", permission: "units.conversion.admin",
              canonicalOwner: "foundation.quantity_units", contractPath: "/admin/runtime/units",
              operations: [.create, .review, .approve, .close, .report]),
        .init(id: "M.A04", title: "Calendars and jobs", permission: "jobs.replay.admin",
              canonicalOwner: "foundation.scheduler_jobs", contractPath: "/admin/runtime/jobs",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A05", title: "Reservation and capabilities", permission: "capability.policy.admin",
              canonicalOwner: "foundation.reservation_capabilities", contractPath: "/admin/runtime/capabilities",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A06", title: "Import and data quality", permission: "data_quality.merge.review",
              canonicalOwner: "foundation.import_quality", contractPath: "/admin/runtime/import-quality",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A07", title: "Sequences, fields and retention", permission: "foundation.configuration.admin",
              canonicalOwner: "foundation.sequence_fields_retention", contractPath: "/admin/runtime/foundation-config",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A08", title: "Workforce policies", permission: "workforce.policy.admin",
              canonicalOwner: "workforce.policy", contractPath: "/admin/runtime/workforce",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A09", title: "Logistics configuration", permission: "logistics.configuration.admin",
              canonicalOwner: "logistics.configuration", contractPath: "/admin/runtime/logistics",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A10", title: "Imports and production", permission: "production.configuration.admin",
              canonicalOwner: "production_import.configuration", contractPath: "/admin/runtime/production-imports",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A11", title: "Budgets and metrics", permission: "budget.metric.admin",
              canonicalOwner: "finance_reporting.budgets_metrics", contractPath: "/admin/runtime/budgets-metrics",
              operations: [.create, .review, .approve, .close, .report]),
        .init(id: "M.A12", title: "Advanced accounting review", permission: "accounting.professional.review",
              canonicalOwner: "corporate_accounting.review", contractPath: "/admin/runtime/accounting-review",
              operations: [.review, .approve, .report], professionalReview: true),
        .init(id: "M.A13", title: "Reports, exports and continuity", permission: "continuity.review.admin",
              canonicalOwner: "reporting_continuity", contractPath: "/admin/runtime/reports-continuity",
              operations: [.create, .review, .approve, .execute, .close, .report]),
        .init(id: "M.A14", title: "Access administration", permission: "access.review.admin",
              canonicalOwner: "identity.rbac_audit", contractPath: "/admin/runtime/access",
              operations: [.create, .review, .approve, .execute, .close, .report])
    ]

    public static func isAuthorised(
        item: PhaseXMAdminRuntimeItem,
        operation: PhaseXMAdminOperation,
        context: PhaseXMAdminActorContext,
        requiredScope: String,
        conflictCode: String? = nil
    ) -> Bool {
        guard item.operations.contains(operation) else { return false }
        guard context.permissions.contains(item.permission) else { return false }
        guard context.scopes.contains(requiredScope) else { return false }
        if let conflictCode, context.segregationConflicts.contains(conflictCode) { return false }
        return true
    }

    public static var usesEffectiveDatedBackendPolicies: Bool { true }
    public static var performsConversionLocally: Bool { false }
    public static var calculatesPayrollLocally: Bool { false }
    public static var calculatesAccountingLocally: Bool { false }
    public static var mutatesActualsFromBudgets: Bool { false }
    public static var authorisesProductionRestore: Bool { false }
}

#if canImport(SwiftUI)
@available(iOS 16.0, macOS 13.0, *)
public struct PhaseXMMinimumAdminRuntimeView: View {
    private let visibleItems: [PhaseXMAdminRuntimeItem]
    private let open: (PhaseXMAdminRuntimeItem) -> Void

    public init(
        visibleItems: [PhaseXMAdminRuntimeItem],
        open: @escaping (PhaseXMAdminRuntimeItem) -> Void
    ) {
        self.visibleItems = visibleItems
        self.open = open
    }

    public var body: some View {
        List(visibleItems) { item in
            Button {
                open(item)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                    Text(item.canonicalOwner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("phase-x-m-admin-\(item.id)")
        }
        .navigationTitle("Administración ERP")
    }
}
#endif
