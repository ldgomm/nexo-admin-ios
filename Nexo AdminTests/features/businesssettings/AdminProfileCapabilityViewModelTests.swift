//
//  AdminProfileCapabilityViewModelTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminProfileCapabilityViewModelTests: XCTestCase {
    func testAuthorizationUsesExactBackendPermissionsAndFullAccess() {
        let scoped = AdminProfileCapabilityAuthorization(
            permissions: ["BUSINESS_PROFILES.VIEW", "capabilities.lifecycle.manage"]
        )
        XCTAssertTrue(scoped.canViewBusinessProfiles)
        XCTAssertFalse(scoped.canManageBusinessProfiles)
        XCTAssertFalse(scoped.canViewCapabilities)
        XCTAssertTrue(scoped.canManageCapabilities)
        XCTAssertFalse(scoped.canViewReadiness)

        let full = AdminProfileCapabilityAuthorization(permissions: ["business.full_access"])
        XCTAssertTrue(full.canViewBusinessProfiles)
        XCTAssertTrue(full.canManageBusinessProfiles)
        XCTAssertTrue(full.canViewCapabilities)
        XCTAssertTrue(full.canManageCapabilities)
        XCTAssertTrue(full.canViewReadiness)

        let adminFull = AdminProfileCapabilityAuthorization(permissions: ["ADMIN.FULL_ACCESS"])
        XCTAssertTrue(adminFull.canViewBusinessProfiles)
        XCTAssertTrue(adminFull.canManageBusinessProfiles)
        XCTAssertTrue(adminFull.canViewCapabilities)
        XCTAssertTrue(adminFull.canManageCapabilities)
        XCTAssertTrue(adminFull.canViewReadiness)
    }

    func testNoReadPermissionPublishesForbiddenWithoutCallingRepository() async {
        let repository = AdminProfileCapabilityTestRepository()
        let viewModel = AdminProfileCapabilityViewModel(repository: repository, permissions: [])

        await viewModel.load()

        guard case .forbidden = viewModel.loadState else {
            return XCTFail("Expected forbidden state")
        }
        XCTAssertEqual(repository.totalReadCalls, 0)
    }

    func testEmptyCollectionsAreAValidLoadedState() async {
        let repository = AdminProfileCapabilityTestRepository()
        repository.businessProfiles = []
        repository.capabilityBundles = []
        repository.capabilities = []
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["business_profiles.view", "capabilities.view"]
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertTrue(viewModel.businessProfiles.isEmpty)
        XCTAssertTrue(viewModel.capabilityBundles.isEmpty)
        XCTAssertTrue(viewModel.capabilities.isEmpty)
        XCTAssertNotNil(viewModel.readiness)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testBackendPermissionFailurePublishesForbidden() async {
        let repository = AdminProfileCapabilityTestRepository()
        repository.profileListError = AdminProfileCapabilityTestError.forbidden
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["business_profiles.view"]
        )

        await viewModel.load()

        guard case .forbidden(let message) = viewModel.loadState else {
            return XCTFail("Expected forbidden state")
        }
        XCTAssertTrue(message.lowercased().contains("forbidden"))
    }

    func testTransientLifecycleFailureRetriesWithSameIdempotencyKeyAndReadsBack() async throws {
        let repository = AdminProfileCapabilityTestRepository()
        repository.businessProfiles = [
            AdminProfileCapabilityFixtures.profile(validOperationalContext: false)
        ]
        repository.failNextProfileLifecycle = true
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["business_profiles.view", "business_profiles.lifecycle.manage"]
        )
        await viewModel.load()
        let profile = try XCTUnwrap(viewModel.businessProfiles.first)

        let firstResult = await viewModel.changeBusinessProfileLifecycle(
            profile,
            requestedStatus: "SUPERSEDED",
            reason: "Contrato de reintento",
            effectiveAt: nil
        )

        XCTAssertFalse(firstResult)
        let pendingKey = try XCTUnwrap(viewModel.pendingMutation?.idempotencyKey)
        XCTAssertEqual(repository.profileLifecycleKeys, [pendingKey])

        let retryResult = await viewModel.retryPendingMutation()

        XCTAssertTrue(retryResult)
        XCTAssertEqual(repository.profileLifecycleKeys, [pendingKey, pendingKey])
        XCTAssertNil(viewModel.pendingMutation)
        XCTAssertEqual(viewModel.lastReadBack?.refreshedStatus, "superseded")
        XCTAssertEqual(viewModel.businessProfileHistory[profile.id]?.count, 1)
        XCTAssertTrue(viewModel.successMessage?.contains("reintento idempotente") == true)
    }

    func testLastValidOperationalProfileCannotBeDeactivatedLocally() async throws {
        let repository = AdminProfileCapabilityTestRepository()
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["business_profiles.view", "business_profiles.lifecycle.manage"]
        )
        await viewModel.load()
        let profile = try XCTUnwrap(viewModel.businessProfiles.first)

        let result = await viewModel.changeBusinessProfileLifecycle(
            profile,
            requestedStatus: "INACTIVE",
            reason: "No debe llegar al backend",
            effectiveAt: nil
        )

        XCTAssertFalse(result)
        XCTAssertEqual(repository.profileLifecycleKeys.count, 0)
        XCTAssertEqual(
            viewModel.errorMessage,
            AdminProfileCapabilityContractError.lastOperationalContext.localizedDescription
        )
    }

    func testCapabilityLifecycleAppliesAndReadsBackHistory() async throws {
        let repository = AdminProfileCapabilityTestRepository()
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["capabilities.view", "capabilities.lifecycle.manage"]
        )
        await viewModel.load()
        let capability = try XCTUnwrap(viewModel.capabilities.first)

        let result = await viewModel.changeCapabilityLifecycle(
            capability,
            requestedStatus: "INACTIVE",
            reason: "Mantenimiento controlado",
            effectiveAt: nil
        )

        XCTAssertTrue(result)
        XCTAssertEqual(repository.capabilityLifecycleKeys.count, 1)
        XCTAssertEqual(viewModel.capabilities.first?.status, "inactive")
        XCTAssertEqual(viewModel.capabilityHistory[capability.id]?.count, 1)
        XCTAssertEqual(viewModel.lastReadBack?.lifecycle.resourceType, "capability")
    }

    func testTerminalBackendRejectionIsReadBackAndNotLeftForBlindRetry() async throws {
        let repository = AdminProfileCapabilityTestRepository()
        repository.blockNextCapabilityLifecycle = true
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["capabilities.view", "capabilities.lifecycle.manage"]
        )
        await viewModel.load()
        let capability = try XCTUnwrap(viewModel.capabilities.first)

        let result = await viewModel.changeCapabilityLifecycle(
            capability,
            requestedStatus: "INACTIVE",
            reason: "Intento protegido",
            effectiveAt: nil
        )

        XCTAssertFalse(result)
        XCTAssertNil(viewModel.pendingMutation)
        XCTAssertEqual(repository.capabilityLifecycleKeys.count, 1)
        XCTAssertEqual(viewModel.lastReadBack?.refreshedStatus, capability.status)
        XCTAssertTrue(viewModel.errorMessage?.contains("no aplicó") == true)
    }

    func testOrganizationMismatchFailsClosed() async {
        let repository = AdminProfileCapabilityTestRepository()
        repository.capabilityOrganizationId = "org_other"
        let viewModel = AdminProfileCapabilityViewModel(
            repository: repository,
            permissions: ["business_profiles.view", "capabilities.view"]
        )

        await viewModel.load()

        guard case .failed(let message) = viewModel.loadState else {
            return XCTFail("Expected failed state")
        }
        XCTAssertTrue(message.contains("organizaciones distintas"))
    }
}

private enum AdminProfileCapabilityTestError: LocalizedError, Sendable {
    case forbidden
    case transient

    var errorDescription: String? {
        switch self {
        case .forbidden: "FORBIDDEN: business_profiles.view"
        case .transient: "Fallo transitorio simulado"
        }
    }
}

private final class AdminProfileCapabilityTestRepository: AdminProfileCapabilityRepository, @unchecked Sendable {
    let organizationId = "org_test"
    var capabilityOrganizationId = "org_test"
    var businessProfiles = [AdminProfileCapabilityFixtures.profile()]
    var capabilityBundles = [AdminProfileCapabilityFixtures.bundle()]
    var capabilities = [AdminProfileCapabilityFixtures.capability()]
    var profileHistory: [AdminProfileCapabilityHistoryEntry] = []
    var capabilityHistory: [AdminProfileCapabilityHistoryEntry] = []
    var profileListError: Error?
    var failNextProfileLifecycle = false
    var blockNextCapabilityLifecycle = false
    var profileLifecycleKeys: [String] = []
    var capabilityLifecycleKeys: [String] = []
    var totalReadCalls = 0

    func listBusinessProfiles() async throws -> (organizationId: String, items: [AdminGovernanceBusinessProfile]) {
        totalReadCalls += 1
        if let profileListError { throw profileListError }
        return (organizationId, businessProfiles)
    }

    func listCapabilityBundles() async throws -> (organizationId: String, items: [AdminGovernanceCapabilityBundle]) {
        totalReadCalls += 1
        return (capabilityOrganizationId, capabilityBundles)
    }

    func listCapabilities() async throws -> (organizationId: String, items: [AdminGovernanceCapability]) {
        totalReadCalls += 1
        return (capabilityOrganizationId, capabilities)
    }

    func getReadiness() async throws -> AdminProfileCapabilityReadiness {
        totalReadCalls += 1
        return AdminProfileCapabilityFixtures.readiness(organizationId: organizationId)
    }

    func getBusinessProfileHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry]) {
        totalReadCalls += 1
        return (organizationId, profileHistory)
    }

    func getCapabilityHistory(id: String) async throws -> (organizationId: String, items: [AdminProfileCapabilityHistoryEntry]) {
        totalReadCalls += 1
        return (organizationId, capabilityHistory)
    }

    func changeBusinessProfileLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult {
        profileLifecycleKeys.append(idempotencyKey)
        if failNextProfileLifecycle {
            failNextProfileLifecycle = false
            throw AdminProfileCapabilityTestError.transient
        }

        guard let current = businessProfiles.first(where: { $0.id == id }) else {
            throw AdminProfileCapabilityTestError.transient
        }
        let resultingStatus = requestedStatus.lowercased()
        businessProfiles = businessProfiles.map {
            $0.id == id
                ? AdminProfileCapabilityFixtures.profile(status: resultingStatus, validOperationalContext: false)
                : $0
        }
        profileHistory = [
            AdminProfileCapabilityHistoryEntry(
                id: "history_profile_1",
                priorStatus: current.status,
                resultingStatus: resultingStatus,
                effectiveAt: effectiveAt ?? "2026-09-08T15:00:00Z",
                changedAt: "2026-09-08T15:00:01Z",
                changedBy: "user_test",
                reason: reason
            )
        ]
        return AdminProfileCapabilityFixtures.lifecycle(
            resourceType: "businessProfile",
            resourceId: id,
            resourceCode: current.profileCode,
            resourceStatus: resultingStatus,
            reason: reason,
            replayed: profileLifecycleKeys.count > 1
        )
    }

    func changeCapabilityLifecycle(
        id: String,
        requestedStatus: String,
        reason: String,
        effectiveAt: String?,
        idempotencyKey: String
    ) async throws -> AdminProfileCapabilityLifecycleResult {
        capabilityLifecycleKeys.append(idempotencyKey)
        guard let current = capabilities.first(where: { $0.id == id }) else {
            throw AdminProfileCapabilityTestError.transient
        }
        if blockNextCapabilityLifecycle {
            blockNextCapabilityLifecycle = false
            return AdminProfileCapabilityFixtures.lifecycle(
                resourceType: "capability",
                resourceId: id,
                resourceCode: current.capabilityCode,
                resourceStatus: current.status,
                reason: "LAST_VALID_OPERATIONAL_CONTEXT",
                replayed: false,
                planStatus: "blocked",
                result: "blocked"
            )
        }
        let resultingStatus = requestedStatus.lowercased()
        capabilities = capabilities.map {
            $0.id == id ? AdminProfileCapabilityFixtures.capability(status: resultingStatus) : $0
        }
        capabilityHistory = [
            AdminProfileCapabilityHistoryEntry(
                id: "history_capability_1",
                priorStatus: current.status,
                resultingStatus: resultingStatus,
                effectiveAt: effectiveAt ?? "2026-09-08T15:00:00Z",
                changedAt: "2026-09-08T15:00:01Z",
                changedBy: "user_test",
                reason: reason
            )
        ]
        return AdminProfileCapabilityFixtures.lifecycle(
            resourceType: "capability",
            resourceId: id,
            resourceCode: current.capabilityCode,
            resourceStatus: resultingStatus,
            reason: reason,
            replayed: capabilityLifecycleKeys.count > 1
        )
    }
}

private enum AdminProfileCapabilityFixtures {
    static func profile(
        status: String = "active",
        validOperationalContext: Bool = true
    ) -> AdminGovernanceBusinessProfile {
        AdminGovernanceBusinessProfile(
            id: "11111111-1111-4111-8111-111111111111",
            profileCode: "retail_ec",
            displayName: "Retail Ecuador",
            status: status,
            version: 1,
            configurationOnly: true,
            effectiveFrom: "2026-09-08T12:00:00Z",
            effectiveTo: nil,
            createdAt: "2026-09-08T12:00:00Z",
            definitionStatus: "complete",
            capabilityBundle: AdminGovernanceCapabilityBundleReference(
                id: "22222222-2222-4222-8222-222222222222",
                bundleCode: "retail_core",
                displayName: "Retail Core",
                status: "active"
            ),
            issueCount: 0,
            validOperationalContext: validOperationalContext
        )
    }

    static func bundle() -> AdminGovernanceCapabilityBundle {
        AdminGovernanceCapabilityBundle(
            id: "22222222-2222-4222-8222-222222222222",
            bundleCode: "retail_core",
            displayName: "Retail Core",
            status: "active",
            version: 1,
            effectiveFrom: "2026-09-08T12:00:00Z",
            effectiveTo: nil,
            memberCount: 1,
            requiredMemberCount: 1
        )
    }

    static func capability(status: String = "ready") -> AdminGovernanceCapability {
        AdminGovernanceCapability(
            id: "33333333-3333-4333-8333-333333333333",
            capabilityCode: "sales.core",
            ownerDomain: "sales",
            status: status,
            version: 1,
            implementationRef: "server:sales",
            migrationRef: "V3104",
            permissionRef: "sales.view",
            countryGateRef: "EC",
            professionalGateRef: nil,
            accountingGateRef: "accounting.ready",
            uiVisible: true,
            effectiveFrom: "2026-09-08T12:00:00Z",
            effectiveTo: nil,
            issueCount: 0,
            ready: true,
            dependencyCount: 0,
            gateCount: 2,
            readyGateCount: 2
        )
    }

    static func readiness(organizationId: String) -> AdminProfileCapabilityReadiness {
        AdminProfileCapabilityReadiness(
            organizationId: organizationId,
            ready: true,
            overallStatus: "ready",
            generatedAt: "2026-09-08T15:00:00Z",
            businessProfiles: AdminProfileCapabilityReadinessAggregate(total: 1, ready: 1, blocked: 0),
            capabilities: AdminProfileCapabilityReadinessAggregate(total: 1, ready: 1, blocked: 0)
        )
    }

    static func lifecycle(
        resourceType: String,
        resourceId: String,
        resourceCode: String,
        resourceStatus: String,
        reason: String,
        replayed: Bool,
        planStatus: String = "applied",
        result: String = "applied"
    ) -> AdminProfileCapabilityLifecycleResult {
        AdminProfileCapabilityLifecycleResult(
            organizationId: "org_test",
            resourceType: resourceType,
            resourceId: resourceId,
            resourceCode: resourceCode,
            resourceStatus: resourceStatus,
            planId: "44444444-4444-4444-8444-444444444444",
            planStatus: planStatus,
            result: result,
            reason: reason,
            effectiveAt: "2026-09-08T15:00:00Z",
            requestedAt: "2026-09-08T14:59:59Z",
            appliedAt: "2026-09-08T15:00:01Z",
            idempotencyReplayed: replayed
        )
    }
}
