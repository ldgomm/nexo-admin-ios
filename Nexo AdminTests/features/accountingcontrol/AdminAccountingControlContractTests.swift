//
//  AdminAccountingControlContractTests.swift
//  Nexo AdminTests
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

class AdminAccountingControlContractTests: XCTestCase {
    private let validator = AdminAccountingControlSnapshotValidator()

    func testDeclaresAllElevenAdministrativeAccountingSections() {
        XCTAssertEqual(
            Set(AdminAccountingControlSection.allCases),
            Set([
                .policyVersions,
                .ledgerChartPeriods,
                .postingReversalAudit,
                .reconciliations,
                .closeReopen,
                .accountantWorkflow,
                .countryCapabilities,
                .publishedSnapshots,
                .supportDiagnostics,
                .verifiedClaims,
                .multiCash
            ])
        )
    }

    func testReadAccessIsPermissionScoped() {
        let policy = AdminAccountingControlAccessPolicy(
            effectivePermissions: [
                AdminAccountingControlPermission.policyView
            ]
        )

        XCTAssertTrue(policy.canViewSurface)
        XCTAssertTrue(policy.canView(.policyVersions))
        XCTAssertFalse(policy.canView(.multiCash))
        XCTAssertFalse(policy.canView(.postingReversalAudit))
    }

    func testSuperuserCanViewEverySection() {
        let policy = AdminAccountingControlAccessPolicy(
            effectivePermissions: ["*"]
        )

        XCTAssertTrue(
            AdminAccountingControlSection.allCases.allSatisfy(
                policy.canView
            )
        )
    }

    func testDecisionRequiresPermissionAndBackendCapability() {
        let allowed = AdminAccountingControlAccessPolicy(
            effectivePermissions: [
                AdminAccountingControlPermission.reopenRequest
            ]
        )
        let denied = AdminAccountingControlAccessPolicy(
            effectivePermissions: []
        )
        let capabilities = AdminAccountingControlCapabilities(
            canRequestPeriodReopen: true
        )

        XCTAssertTrue(
            allowed.allowsDecision(
                .requestPeriodReopen,
                capabilities: capabilities
            )
        )
        XCTAssertFalse(
            denied.allowsDecision(
                .requestPeriodReopen,
                capabilities: capabilities
            )
        )
        XCTAssertFalse(
            allowed.allowsDecision(
                .requestPeriodReopen,
                capabilities: .init()
            )
        )
    }

    func testAcceptsBackendAuthoritativeScopedSnapshot() {
        XCTAssertNoThrow(
            try validator.validate(
                Self.snapshot(),
                expectedOrganizationId: "org-a"
            )
        )
    }

    func testRejectsSelectedOrganisationMismatch() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(),
                expectedOrganizationId: "org-b"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .organisationMismatch
            )
        }
    }

    func testRejectsCrossOrganisationDiagnostic() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(diagnosticOrganizationId: "org-b"),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .crossOrganisationDiagnostic
            )
        }
    }

    func testRejectsCapabilityClaimOutsideVerifiedPack() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(claimedCapabilityCodes: ["UNVERIFIED_OUTPUT"]),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .unverifiedCapabilityClaim
            )
        }
    }

    func testRejectsLegalClaimWithoutVerifiedEvidence() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(
                    capabilityClaimStatus: .unverified,
                    legalClaimStatement: "Official capability"
                ),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .unsupportedLegalClaim
            )
        }
    }

    func testRejectsProfessionalPassWithoutBothHumanCheckpoints() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(
                    professionalStatus: .pass,
                    foundationCheckpoint: .notRun,
                    closeoutCheckpoint: .notRun
                ),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .invalidProfessionalPass
            )
        }
    }

    func testAcceptsProfessionalPassOnlyWithRecordedHumanEvidence() {
        XCTAssertNoThrow(
            try validator.validate(
                Self.snapshot(
                    professionalStatus: .pass,
                    foundationCheckpoint: .pass,
                    closeoutCheckpoint: .pass,
                    reviewerRoleRecorded: true,
                    frameworkContextRecorded: true
                ),
                expectedOrganizationId: "org-a"
            )
        )
    }

    func testRejectsTamperedPostingOrPublishedSnapshotHash() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(immutableSha256: "not-a-sha256"),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .invalidImmutableHash
            )
        }
    }

    func testRejectsCompleteRegisterAccessAdministrationIn29RS() {
        XCTAssertThrowsError(
            try validator.validate(
                Self.snapshot(
                    completeRegisterAccessAdministrationIncluded: true
                ),
                expectedOrganizationId: "org-a"
            )
        ) { error in
            XCTAssertEqual(
                error as? AdminAccountingControlSnapshotValidationError,
                .completeCashAdministrationNotAllowed
            )
        }
    }

    func testAPIContractRequiresOrganisationRevisionAndIdempotency() throws {
        let root = try locateRepositoryRoot()
        let source = try String(
            contentsOf: root.appendingPathComponent(
                "Nexo Admin/features/accountingcontrol/data/AdminAccountingControlAPIRepository.swift"
            ),
            encoding: .utf8
        )
        let models = try String(
            contentsOf: root.appendingPathComponent(
                "Nexo Admin/features/accountingcontrol/domain/AdminAccountingControlModels.swift"
            ),
            encoding: .utf8
        )

        XCTAssertTrue(
            source.contains("/api/v1/admin/accounting/control/snapshot")
        )
        XCTAssertTrue(source.contains("requiresOrganization: true"))
        XCTAssertTrue(source.contains("idempotencyKey:"))
        XCTAssertTrue(models.contains("expectedSourceRevision"))
        XCTAssertTrue(models.contains("evidenceIds"))
    }

    func testFeatureContainsNoCountryDefaultsOrLocalAccountingEngine() throws {
        let root = try locateRepositoryRoot()
        let featureRoot = root
            .appendingPathComponent("Nexo Admin/features/accountingcontrol")
        let source = try swiftSource(in: featureRoot)
        let forbidden = [
            "America/Guayaquil",
            "\"USD\"",
            "\"$\"",
            "country == ",
            ".reduce(",
            "Decimal(",
            "Double(",
            "SRI",
            "completeRegisterAccessAdministrationIncluded: true"
        ]

        for token in forbidden {
            XCTAssertFalse(
                source.contains(token),
                "Forbidden 29R.S token: \(token)"
            )
        }

        XCTAssertTrue(source.contains("case backend = \"BACKEND\""))
        XCTAssertTrue(source.contains("backendAuthoritative"))
        XCTAssertTrue(source.contains("REVIEW_REQUIRED"))
        XCTAssertTrue(source.contains("DEFERRED_TO_29R_U_RUNTIME_WIRING") == false)
        XCTAssertTrue(source.contains("administración integral de cajas y accesos permanece en 31R"))
    }

    func testLiveWiringAndNavigationUseInjectedRepository() throws {
        let root = try locateRepositoryRoot()
        let files = [
            "Nexo Admin/app/AppContainer.swift",
            "Nexo Admin/app/RootView.swift",
            "Nexo Admin/features/shell/AdminShellView.swift",
            "Nexo Admin/features/businesssettings/presentation/AdminBusinessHomeView.swift"
        ]
        let source = try files.map {
            try String(
                contentsOf: root.appendingPathComponent($0),
                encoding: .utf8
            )
        }.joined(separator: "\n")

        XCTAssertTrue(source.contains("adminAccountingControlRepository"))
        XCTAssertTrue(source.contains("AdminAccountingControlAPIRepository"))
        XCTAssertTrue(source.contains("AdminAccountingControlSurfaceView"))
        XCTAssertTrue(source.contains("canViewAccountingControl"))
        XCTAssertTrue(source.contains("Control contable"))
        XCTAssertFalse(
            source.contains("AdminAccountingControlDeferredRepository()")
        )
    }

    private func locateRepositoryRoot() throws -> URL {
        var candidate = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()

        for _ in 0..<8 {
            if FileManager.default.fileExists(
                atPath: candidate.appendingPathComponent("Nexo Admin").path
            ) {
                return candidate
            }
            candidate.deleteLastPathComponent()
        }

        throw NSError(
            domain: "AdminAccountingControlContractTests",
            code: 1
        )
    }

    private func swiftSource(in root: URL) throws -> String {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ) else {
            throw NSError(
                domain: "AdminAccountingControlContractTests",
                code: 2
            )
        }

        var source = ""
        for case let fileURL as URL in enumerator
            where fileURL.pathExtension == "swift" {
            source += try String(contentsOf: fileURL, encoding: .utf8)
            source.append("\n")
        }
        return source
    }

    private static func snapshot(
        diagnosticOrganizationId: String = "org-a",
        claimedCapabilityCodes: [String] = ["ACCOUNTING_PRESENTATION"],
        capabilityClaimStatus: AdminAccountingCapabilityClaimStatus = .verified,
        legalClaimStatement: String? = "Verified accounting presentation capability",
        professionalStatus: AdminAccountingProfessionalValidationStatus = .reviewRequired,
        foundationCheckpoint: AdminAccountingCheckpointStatus = .notRun,
        closeoutCheckpoint: AdminAccountingCheckpointStatus = .notRun,
        reviewerRoleRecorded: Bool = false,
        frameworkContextRecorded: Bool = false,
        immutableSha256: String = String(repeating: "a", count: 64),
        completeRegisterAccessAdministrationIncluded: Bool = false
    ) -> AdminAccountingControlSnapshot {
        let amount = AdminAccountingExactAmount(
            currencyCode: "EUR",
            minorUnits: "0",
            displayValue: "EUR 0.00"
        )
        return AdminAccountingControlSnapshot(
            source: .backend,
            backendAuthoritative: true,
            scope: AdminAccountingControlScope(
                organizationId: "org-a",
                organizationName: "Organisation A",
                legalEntityId: "legal-a",
                legalEntityName: "Legal A",
                ledgerId: "ledger-a",
                ledgerName: "Primary ledger",
                periodId: "period-a",
                periodLabel: "2026-08",
                localeIdentifier: "en_GB",
                functionalCurrencyCode: "EUR"
            ),
            policyVersions: [
                AdminAccountingPolicyVersionOversight(
                    id: "policy-a-v1",
                    policyCode: "GENERAL",
                    policyVersion: "1",
                    mappingVersion: "1",
                    status: "ACTIVE",
                    effectiveFrom: "2026-08-01",
                    supersedesVersionId: nil,
                    evidenceIds: ["ev-policy"]
                )
            ],
            ledger: AdminAccountingLedgerOversight(
                chartVersion: "chart-v1",
                ledgerStatus: "OPEN",
                periodStatus: "REVIEW",
                journalSequenceStatus: "CONTIGUOUS",
                openExceptionCount: 0,
                evidenceIds: ["ev-ledger"]
            ),
            postingAudit: [
                AdminAccountingPostingAuditItem(
                    id: "audit-a",
                    journalEntryId: "journal-a",
                    action: "POST",
                    status: "EXECUTED",
                    actorDisplayName: "Reviewer",
                    occurredAt: "2026-08-03T12:00:00Z",
                    immutableAuditSha256: immutableSha256,
                    evidenceIds: ["ev-audit"]
                )
            ],
            reconciliations: [
                AdminAccountingReconciliationOversight(
                    id: "reconciliation-a",
                    kind: "CASH_TO_LEDGER",
                    status: "PASS",
                    difference: amount,
                    blockingIssueCount: 0,
                    evidenceIds: ["ev-reconciliation"]
                )
            ],
            closeReopen: [
                AdminAccountingCloseReopenOversight(
                    id: "close-a",
                    periodId: "period-a",
                    status: "REVIEW",
                    checklistStatus: "PASS",
                    reopenWorkflowStatus: nil,
                    lastDecisionActorDisplayName: nil,
                    evidenceIds: ["ev-close"]
                )
            ],
            accountantWorkflow: AdminAccountingWorkflowOversight(
                reviewerRoleRecorded: reviewerRoleRecorded,
                frameworkContextRecorded: frameworkContextRecorded,
                frameworkContext: frameworkContextRecorded ? "SME" : nil,
                foundationCheckpoint: foundationCheckpoint,
                closeoutCheckpoint: closeoutCheckpoint,
                blockingFindingsOpen: 0,
                status: professionalStatus,
                queueCount: 2,
                evidenceIds: ["ev-workflow"]
            ),
            countryCapability: AdminAccountingCountryCapabilityOversight(
                jurisdictionCode: "SYN",
                packIdentifier: "synthetic-pack",
                packVersion: "1",
                verifiedCapabilityCodes: ["ACCOUNTING_PRESENTATION"],
                claimedCapabilityCodes: claimedCapabilityCodes,
                claimStatus: capabilityClaimStatus,
                legalClaimStatement: legalClaimStatement,
                verificationEvidenceIds: ["ev-capability"]
            ),
            publishedSnapshots: [
                AdminAccountingPublishedSnapshotOversight(
                    id: "snapshot-a",
                    version: 1,
                    status: "PUBLISHED",
                    semanticSha256: immutableSha256,
                    publishedAt: "2026-08-03T12:00:00Z",
                    supersededBySnapshotId: nil,
                    evidenceIds: ["ev-snapshot"]
                )
            ],
            supportDiagnostics: [
                AdminAccountingSupportDiagnostic(
                    id: "diagnostic-a",
                    organizationId: diagnosticOrganizationId,
                    status: "OPEN",
                    safeSummary: "Scope-safe diagnostic",
                    correlationId: "correlation-a",
                    evidenceIds: ["ev-diagnostic"]
                )
            ],
            multiCash: [
                AdminAccountingMultiCashOversight(
                    id: "cash-a",
                    branchId: "branch-a",
                    registerId: "register-a",
                    sessionId: "session-a",
                    attributionStatus: "ATTRIBUTED",
                    reconciliationStatus: "PASS",
                    expected: amount,
                    counted: amount,
                    variance: amount,
                    legacyAttribution: false,
                    evidenceIds: ["ev-cash"]
                )
            ],
            completeRegisterAccessAdministrationIncluded:
                completeRegisterAccessAdministrationIncluded,
            capabilities: AdminAccountingControlCapabilities(
                canRequestPeriodReopen: true,
                canRecordAccountantWorkflowDecision: true,
                canRequestSnapshotSupersession: true,
                canAcknowledgeSupportDiagnostic: true,
                canViewEvidence: true
            ),
            generatedAt: "2026-08-03T12:00:00Z",
            sourceRevision: "revision-a"
        )
    }
}
