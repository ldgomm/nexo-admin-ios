//
//  AdminAccountingControlSnapshotValidator.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

enum AdminAccountingControlSnapshotValidationError: Error, Equatable, Sendable {
    case nonBackendSource
    case backendAuthorityMissing
    case incompleteScope
    case organisationMismatch
    case invalidCurrency
    case invalidCount
    case invalidAmount
    case invalidImmutableHash
    case duplicateIdentity
    case crossOrganisationDiagnostic
    case unverifiedCapabilityClaim
    case unsupportedLegalClaim
    case invalidProfessionalPass
    case completeCashAdministrationNotAllowed
    case missingSourceRevision
}

struct AdminAccountingControlSnapshotValidator: Sendable {
    func validate(
        _ snapshot: AdminAccountingControlSnapshot,
        expectedOrganizationId: String?
    ) throws {
        guard snapshot.source == .backend else {
            throw AdminAccountingControlSnapshotValidationError.nonBackendSource
        }
        guard snapshot.backendAuthoritative else {
            throw AdminAccountingControlSnapshotValidationError
                .backendAuthorityMissing
        }
        guard requiredScopeValues(snapshot.scope).allSatisfy(isPresent) else {
            throw AdminAccountingControlSnapshotValidationError.incompleteScope
        }
        if let expectedOrganizationId,
           isPresent(expectedOrganizationId),
           normalized(expectedOrganizationId) != normalized(
            snapshot.scope.organizationId
           ) {
            throw AdminAccountingControlSnapshotValidationError
                .organisationMismatch
        }
        guard normalizedCurrency(
            snapshot.scope.functionalCurrencyCode
        ).count == 3 else {
            throw AdminAccountingControlSnapshotValidationError.invalidCurrency
        }
        guard snapshot.ledger.openExceptionCount >= 0,
              snapshot.accountantWorkflow.blockingFindingsOpen >= 0,
              snapshot.accountantWorkflow.queueCount >= 0,
              snapshot.reconciliations.allSatisfy({
                  $0.blockingIssueCount >= 0
              }) else {
            throw AdminAccountingControlSnapshotValidationError.invalidCount
        }

        try validateAmounts(snapshot)
        try validateImmutableHistory(snapshot)
        try validateOrganisationIsolation(snapshot)
        try validateCountryCapability(snapshot.countryCapability)
        try validateProfessionalStatus(snapshot.accountantWorkflow)

        guard snapshot.completeRegisterAccessAdministrationIncluded == false else {
            throw AdminAccountingControlSnapshotValidationError
                .completeCashAdministrationNotAllowed
        }
        guard isPresent(snapshot.sourceRevision) else {
            throw AdminAccountingControlSnapshotValidationError
                .missingSourceRevision
        }
    }

    private func validateAmounts(
        _ snapshot: AdminAccountingControlSnapshot
    ) throws {
        let expectedCurrency = normalizedCurrency(
            snapshot.scope.functionalCurrencyCode
        )
        let reconciliationAmounts = snapshot.reconciliations.map(\.difference)
        let cashAmounts = snapshot.multiCash.flatMap {
            [$0.expected, $0.counted, $0.variance]
        }
        for amount in reconciliationAmounts + cashAmounts {
            guard normalizedCurrency(amount.currencyCode) == expectedCurrency,
                  isSignedInteger(amount.minorUnits),
                  isPresent(amount.displayValue) else {
                throw AdminAccountingControlSnapshotValidationError.invalidAmount
            }
        }
    }

    private func validateImmutableHistory(
        _ snapshot: AdminAccountingControlSnapshot
    ) throws {
        let auditIds = snapshot.postingAudit.map(\.id)
        let snapshotIds = snapshot.publishedSnapshots.map(\.id)
        guard Set(auditIds).count == auditIds.count,
              Set(snapshotIds).count == snapshotIds.count else {
            throw AdminAccountingControlSnapshotValidationError.duplicateIdentity
        }
        guard snapshot.postingAudit.allSatisfy({
            isSha256($0.immutableAuditSha256)
        }), snapshot.publishedSnapshots.allSatisfy({
            $0.version > 0 && isSha256($0.semanticSha256)
        }) else {
            throw AdminAccountingControlSnapshotValidationError
                .invalidImmutableHash
        }
    }

    private func validateOrganisationIsolation(
        _ snapshot: AdminAccountingControlSnapshot
    ) throws {
        guard snapshot.supportDiagnostics.allSatisfy({
            normalized($0.organizationId) == normalized(
                snapshot.scope.organizationId
            )
        }) else {
            throw AdminAccountingControlSnapshotValidationError
                .crossOrganisationDiagnostic
        }
    }

    private func validateCountryCapability(
        _ capability: AdminAccountingCountryCapabilityOversight
    ) throws {
        let verified = Set(capability.verifiedCapabilityCodes.map(normalized))
        let claimed = Set(capability.claimedCapabilityCodes.map(normalized))
        guard claimed.isSubset(of: verified) else {
            throw AdminAccountingControlSnapshotValidationError
                .unverifiedCapabilityClaim
        }
        if let statement = capability.legalClaimStatement,
           isPresent(statement) {
            guard capability.claimStatus == .verified,
                  !claimed.isEmpty,
                  !capability.verificationEvidenceIds.isEmpty else {
                throw AdminAccountingControlSnapshotValidationError
                    .unsupportedLegalClaim
            }
        }
    }

    private func validateProfessionalStatus(
        _ workflow: AdminAccountingWorkflowOversight
    ) throws {
        if workflow.status == .pass {
            guard workflow.reviewerRoleRecorded,
                  workflow.frameworkContextRecorded,
                  workflow.foundationCheckpoint == .pass,
                  workflow.closeoutCheckpoint == .pass,
                  workflow.blockingFindingsOpen == 0,
                  !workflow.evidenceIds.isEmpty else {
                throw AdminAccountingControlSnapshotValidationError
                    .invalidProfessionalPass
            }
        }
    }

    private func requiredScopeValues(
        _ scope: AdminAccountingControlScope
    ) -> [String] {
        [
            scope.organizationId,
            scope.organizationName,
            scope.legalEntityId,
            scope.legalEntityName,
            scope.ledgerId,
            scope.ledgerName,
            scope.periodId,
            scope.periodLabel,
            scope.localeIdentifier,
            scope.functionalCurrencyCode
        ]
    }

    private func isPresent(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func normalizedCurrency(_ value: String) -> String {
        normalized(value)
    }

    private func isSignedInteger(_ value: String) -> Bool {
        let characters = Array(value)
        guard !characters.isEmpty else { return false }
        let digits = characters.first == "-" ? characters.dropFirst() : characters[...]
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    private func isSha256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy {
            $0.isNumber || ("a"..."f").contains(String($0))
        }
    }
}
