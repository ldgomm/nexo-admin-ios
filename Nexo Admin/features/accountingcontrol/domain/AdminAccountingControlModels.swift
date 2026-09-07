//
//  AdminAccountingControlModels.swift
//  Nexo Admin
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

enum AdminAccountingControlSource: String, Codable, Equatable, Sendable {
    case backend = "BACKEND"
}

enum AdminAccountingControlSection: String, CaseIterable, Codable, Hashable, Sendable {
    case policyVersions
    case ledgerChartPeriods
    case postingReversalAudit
    case reconciliations
    case closeReopen
    case accountantWorkflow
    case countryCapabilities
    case publishedSnapshots
    case supportDiagnostics
    case verifiedClaims
    case multiCash
}

enum AdminAccountingProfessionalValidationStatus: String, Codable, Equatable, Sendable {
    case reviewRequired = "REVIEW_REQUIRED"
    case blocked = "BLOCKED"
    case pass = "PASS"
}

enum AdminAccountingCheckpointStatus: String, Codable, Equatable, Sendable {
    case notRun = "NOT_RUN"
    case reviewRequired = "REVIEW_REQUIRED"
    case blocked = "BLOCKED"
    case pass = "PASS"
}

enum AdminAccountingCapabilityClaimStatus: String, Codable, Equatable, Sendable {
    case unverified = "UNVERIFIED"
    case verified = "VERIFIED"
}

enum AdminAccountingControlDecisionKind: String, Codable, Equatable, Sendable {
    case requestPeriodReopen = "REQUEST_PERIOD_REOPEN"
    case recordAccountantWorkflowDecision = "RECORD_ACCOUNTANT_WORKFLOW_DECISION"
    case requestSnapshotSupersession = "REQUEST_SNAPSHOT_SUPERSESSION"
    case acknowledgeSupportDiagnostic = "ACKNOWLEDGE_SUPPORT_DIAGNOSTIC"
}

struct AdminAccountingControlScope: Codable, Equatable, Sendable {
    let organizationId: String
    let organizationName: String
    let legalEntityId: String
    let legalEntityName: String
    let ledgerId: String
    let ledgerName: String
    let periodId: String
    let periodLabel: String
    let localeIdentifier: String
    let functionalCurrencyCode: String
}

struct AdminAccountingExactAmount: Codable, Equatable, Sendable {
    let currencyCode: String
    let minorUnits: String
    let displayValue: String
}

struct AdminAccountingPolicyVersionOversight: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let policyCode: String
    let policyVersion: String
    let mappingVersion: String
    let status: String
    let effectiveFrom: String
    let supersedesVersionId: String?
    let evidenceIds: [String]
}

struct AdminAccountingLedgerOversight: Codable, Equatable, Sendable {
    let chartVersion: String
    let ledgerStatus: String
    let periodStatus: String
    let journalSequenceStatus: String
    let openExceptionCount: Int
    let evidenceIds: [String]
}

struct AdminAccountingPostingAuditItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let journalEntryId: String
    let action: String
    let status: String
    let actorDisplayName: String
    let occurredAt: String
    let immutableAuditSha256: String
    let evidenceIds: [String]
}

struct AdminAccountingReconciliationOversight: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: String
    let status: String
    let difference: AdminAccountingExactAmount
    let blockingIssueCount: Int
    let evidenceIds: [String]
}

struct AdminAccountingCloseReopenOversight: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let periodId: String
    let status: String
    let checklistStatus: String
    let reopenWorkflowStatus: String?
    let lastDecisionActorDisplayName: String?
    let evidenceIds: [String]
}

struct AdminAccountingWorkflowOversight: Codable, Equatable, Sendable {
    let reviewerRoleRecorded: Bool
    let frameworkContextRecorded: Bool
    let frameworkContext: String?
    let foundationCheckpoint: AdminAccountingCheckpointStatus
    let closeoutCheckpoint: AdminAccountingCheckpointStatus
    let blockingFindingsOpen: Int
    let status: AdminAccountingProfessionalValidationStatus
    let queueCount: Int
    let evidenceIds: [String]
}

struct AdminAccountingCountryCapabilityOversight: Codable, Equatable, Sendable {
    let jurisdictionCode: String
    let packIdentifier: String
    let packVersion: String
    let verifiedCapabilityCodes: [String]
    let claimedCapabilityCodes: [String]
    let claimStatus: AdminAccountingCapabilityClaimStatus
    let legalClaimStatement: String?
    let verificationEvidenceIds: [String]
}

struct AdminAccountingPublishedSnapshotOversight: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let version: Int
    let status: String
    let semanticSha256: String
    let publishedAt: String?
    let supersededBySnapshotId: String?
    let evidenceIds: [String]
}

struct AdminAccountingSupportDiagnostic: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let organizationId: String
    let status: String
    let safeSummary: String
    let correlationId: String
    let evidenceIds: [String]
}

struct AdminAccountingMultiCashOversight: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let branchId: String
    let registerId: String?
    let sessionId: String?
    let attributionStatus: String
    let reconciliationStatus: String
    let expected: AdminAccountingExactAmount
    let counted: AdminAccountingExactAmount
    let variance: AdminAccountingExactAmount
    let legacyAttribution: Bool
    let evidenceIds: [String]
}

struct AdminAccountingControlCapabilities: Codable, Equatable, Sendable {
    let canRequestPeriodReopen: Bool
    let canRecordAccountantWorkflowDecision: Bool
    let canRequestSnapshotSupersession: Bool
    let canAcknowledgeSupportDiagnostic: Bool
    let canViewEvidence: Bool

    init(
        canRequestPeriodReopen: Bool = false,
        canRecordAccountantWorkflowDecision: Bool = false,
        canRequestSnapshotSupersession: Bool = false,
        canAcknowledgeSupportDiagnostic: Bool = false,
        canViewEvidence: Bool = false
    ) {
        self.canRequestPeriodReopen = canRequestPeriodReopen
        self.canRecordAccountantWorkflowDecision = canRecordAccountantWorkflowDecision
        self.canRequestSnapshotSupersession = canRequestSnapshotSupersession
        self.canAcknowledgeSupportDiagnostic = canAcknowledgeSupportDiagnostic
        self.canViewEvidence = canViewEvidence
    }
}

struct AdminAccountingControlSnapshot: Codable, Equatable, Sendable {
    let source: AdminAccountingControlSource
    let backendAuthoritative: Bool
    let scope: AdminAccountingControlScope
    let policyVersions: [AdminAccountingPolicyVersionOversight]
    let ledger: AdminAccountingLedgerOversight
    let postingAudit: [AdminAccountingPostingAuditItem]
    let reconciliations: [AdminAccountingReconciliationOversight]
    let closeReopen: [AdminAccountingCloseReopenOversight]
    let accountantWorkflow: AdminAccountingWorkflowOversight
    let countryCapability: AdminAccountingCountryCapabilityOversight
    let publishedSnapshots: [AdminAccountingPublishedSnapshotOversight]
    let supportDiagnostics: [AdminAccountingSupportDiagnostic]
    let multiCash: [AdminAccountingMultiCashOversight]
    let completeRegisterAccessAdministrationIncluded: Bool
    let capabilities: AdminAccountingControlCapabilities
    let generatedAt: String
    let sourceRevision: String
}

struct AdminAccountingControlDecisionCommand: Codable, Equatable, Sendable {
    let commandId: String
    let kind: AdminAccountingControlDecisionKind
    let targetId: String
    let reason: String
    let expectedSourceRevision: String
    let evidenceIds: [String]
}

struct AdminAccountingControlDecisionReceipt: Codable, Equatable, Sendable {
    let commandId: String
    let status: String
    let evidenceId: String
    let sourceRevision: String
}
