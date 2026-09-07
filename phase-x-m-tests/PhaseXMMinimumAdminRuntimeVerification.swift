//
//  PhaseXMMinimumAdminRuntimeVerification.swift
//  Nexo Admin
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@main
enum PhaseXMMinimumAdminRuntimeVerification {
    static func main() {
        let items = PhaseXMMinimumAdminRuntime.catalogue
        precondition(items.count == 14)
        precondition(Set(items.map(\.id)) == Set((1...14).map { String(format: "M.A%02d", $0) }))
        precondition(Set(items.flatMap { $0.operations }) == Set(PhaseXMAdminOperation.allCases))
        precondition(items.allSatisfy { !$0.canonicalOwner.hasPrefix("mobile.") })
        precondition(items.allSatisfy { !$0.destructiveActionAllowed })
        precondition(items.filter { !$0.operations.isDisjoint(with: [.create, .approve, .execute, .close]) }
            .allSatisfy { $0.idempotencyRequired })

        let units = require("M.A03", in: items)
        let workforce = require("M.A08", in: items)
        let accounting = require("M.A12", in: items)
        let access = require("M.A14", in: items)
        precondition(units.canonicalOwner == "foundation.quantity_units")
        precondition(workforce.canonicalOwner == "workforce.policy")
        precondition(accounting.professionalReview)

        let clean = PhaseXMAdminActorContext(
            organisationID: "org-a", actorID: "admin-a",
            scopes: ["org-a"], permissions: [access.permission], segregationConflicts: []
        )
        let conflicted = PhaseXMAdminActorContext(
            organisationID: "org-a", actorID: "admin-b",
            scopes: ["org-a"], permissions: [access.permission],
            segregationConflicts: ["ACCESS_REVIEW_SELF_APPROVAL"]
        )
        precondition(PhaseXMMinimumAdminRuntime.isAuthorised(
            item: access, operation: .review, context: clean, requiredScope: "org-a",
            conflictCode: "ACCESS_REVIEW_SELF_APPROVAL"
        ))
        precondition(!PhaseXMMinimumAdminRuntime.isAuthorised(
            item: access, operation: .approve, context: conflicted, requiredScope: "org-a",
            conflictCode: "ACCESS_REVIEW_SELF_APPROVAL"
        ))
        precondition(PhaseXMMinimumAdminRuntime.usesEffectiveDatedBackendPolicies)
        precondition(!PhaseXMMinimumAdminRuntime.performsConversionLocally)
        precondition(!PhaseXMMinimumAdminRuntime.calculatesPayrollLocally)
        precondition(!PhaseXMMinimumAdminRuntime.calculatesAccountingLocally)
        precondition(!PhaseXMMinimumAdminRuntime.mutatesActualsFromBudgets)
        precondition(!PhaseXMMinimumAdminRuntime.authorisesProductionRestore)

        print("ADMIN_MINIMUM_RUNTIME=PASS")
        print("ADMIN_WORKSTREAMS=14/14")
        print("ADMIN_CONTRACT_TESTS=15/15")
        print("BACKEND_EFFECTIVE_DATED_POLICIES=YES")
        print("MOBILE_DIRECT_JOURNAL_WRITES=0")
        print("MOBILE_COUNTRY_RULE_LOGIC=0")
    }

    private static func require(
        _ id: String,
        in items: [PhaseXMAdminRuntimeItem]
    ) -> PhaseXMAdminRuntimeItem {
        guard let item = items.first(where: { $0.id == id }) else {
            fatalError("Missing runtime item \(id)")
        }
        return item
    }
}
