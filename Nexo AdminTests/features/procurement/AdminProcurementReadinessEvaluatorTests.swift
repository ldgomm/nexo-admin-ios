//
//  AdminProcurementReadinessEvaluatorTests.swift
//  Nexo AdminTests
//
//  Created by José Ruiz on 29/7/26.
//

import XCTest
@testable import Nexo_Admin

class AdminProcurementReadinessEvaluatorTests: XCTestCase {
    func testExactBackendContractsAndModulesAreReady() async throws {
        let report = try await makeReport(contracts: .fixture())

        XCTAssertTrue(report.isReady)
        XCTAssertEqual(report.blockedCount, 0)
        XCTAssertEqual(report.reportCount, 10)
        XCTAssertEqual(report.matchingPayableCount, 2)
        XCTAssertEqual(report.financeFactCount, 4)
        XCTAssertEqual(report.financeSourceFactSchemaVersion, 1)
        XCTAssertEqual(report.financeSourceFactTypeCount, 9)
        XCTAssertEqual(report.accountingCompletenessMatrix?.totalItemCount, 33)
        XCTAssertEqual(report.accountingCompletenessMatrix?.passExistingCount, 20)
        XCTAssertEqual(report.accountingCompletenessMatrix?.futureGapCount, 10)
        XCTAssertEqual(report.accountingCompletenessMatrix?.notApplicableCount, 3)
        XCTAssertEqual(
            report.accountingCompletenessMatrix?.items.first { $0.id == "SERVICE_PERIOD" }?.classification,
            .documentFutureGap
        )
    }

    func testBackendReconciliationFailureBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(payableReconciled: false))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "payables.reconciled" && $0.status == .blocked })
    }

    func testAccountingEntryGenerationInside27RBlocksBoundary() async throws {
        let report = try await makeReport(contracts: .fixture(accountingEntriesGenerated: true))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "accounting.not-generated" && $0.status == .blocked })
    }

    func testBackendBranchScopeMismatchBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(branchId: "br_other"))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "payables.contract" && $0.status == .blocked })
        XCTAssertTrue(report.checks.contains { $0.id == "finance-facts.contract" && $0.status == .blocked })
        XCTAssertTrue(report.checks.contains { $0.id == "finance-source-facts-v1.contract" && $0.status == .blocked })
    }

    func testReplayBoundaryFailureBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(replayReadOnly: false))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "finance-source-facts-v1.boundary" && $0.status == .blocked })
    }

    func testReplayCursorMismatchBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(replayHasMore: true, replayNextCursorAvailable: false))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "finance-source-facts-v1.cursor" && $0.status == .blocked })
    }

    func testAccountingCompletenessVersionMismatchBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(accountingMatrixVersion: "unexpected"))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "accounting-completeness.contract" && $0.status == .blocked })
    }

    func testAccountingCompletenessBoundaryFailureBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(accountingMatrixReadOnly: false))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "accounting-completeness.boundary" && $0.status == .blocked })
    }

    func testUnexpectedCatalogImplementationBlocksReadiness() async throws {
        let report = try await makeReport(contracts: .fixture(catalogImplementationOverride: "unexpected"))

        XCTAssertFalse(report.isReady)
        XCTAssertTrue(report.checks.contains { $0.id == "catalog.complete" && $0.status == .blocked })
    }

    func testLimitedRoleCreatesPermissionWarningsWithoutRecalculatingBackendHealth() async throws {
        let foundation = AdminFoundationTestRepository.procurementReady()
        let context = foundation.contextResult
        foundation.contextResult = AdminBusinessContext(
            user: context.user,
            organization: context.organization,
            branches: context.branches,
            activeBranchId: context.activeBranchId,
            activities: context.activities,
            activeModules: context.activeModules,
            effectivePermissions: [PermissionCatalog.reportsDashboardView],
            catalogRevision: context.catalogRevision,
            taxConfigurationRevision: context.taxConfigurationRevision,
            realtime: context.realtime
        )

        let report = try await GetAdminProcurementReadinessReportUseCase(
            foundationRepository: foundation,
            procurementRepository: AdminProcurementTestRepository(),
            evaluator: AdminProcurementReadinessEvaluator(generatedAt: { Date(timeIntervalSince1970: 0) })
        ).execute()

        XCTAssertTrue(report.isReady)
        XCTAssertGreaterThan(report.warningCount, 0)
        XCTAssertEqual(report.openPayableBalance?.amount, Decimal(string: "125.40"))
    }

    func testInactivePurchasesModuleProducesBlockedReportWithoutCallingProcurement() async throws {
        let foundation = AdminFoundationTestRepository.procurementReady()
        let context = foundation.contextResult
        foundation.contextResult = AdminBusinessContext(
            user: context.user,
            organization: context.organization,
            branches: context.branches,
            activeBranchId: context.activeBranchId,
            activities: context.activities,
            activeModules: ["core.reports"],
            effectivePermissions: context.effectivePermissions,
            catalogRevision: context.catalogRevision,
            taxConfigurationRevision: context.taxConfigurationRevision,
            realtime: context.realtime
        )
        foundation.modulesResult = AdminModulesResult(
            organizationId: "org_1",
            modules: foundation.modulesResult.modules.map {
                $0.code == "module.purchases" ? $0.copy(active: false) : $0
            }
        )
        foundation.readinessResult = AdminModuleReadinessResult(
            organizationId: "org_1",
            readiness: foundation.readinessResult.readiness.map {
                $0.code == "module.purchases"
                    ? AdminModuleReadinessItem(code: $0.code, ready: false, active: false, missingDependencies: [], warnings: [], blockers: [])
                    : $0
            }
        )
        let procurement = AdminProcurementTestRepository()

        let report = try await GetAdminProcurementReadinessReportUseCase(
            foundationRepository: foundation,
            procurementRepository: procurement
        ).execute()

        XCTAssertFalse(report.isReady)
        XCTAssertNil(report.reportCount)
        XCTAssertTrue(procurement.requests.isEmpty)
        XCTAssertTrue(report.checks.contains { $0.id == "backend.available" && $0.status == .blocked })
    }

    private func makeReport(
        contracts: AdminProcurementContractSnapshot
    ) async throws -> AdminProcurementReadinessReport {
        try await GetAdminProcurementReadinessReportUseCase(
            foundationRepository: AdminFoundationTestRepository.procurementReady(),
            procurementRepository: AdminProcurementTestRepository(result: .success(contracts)),
            evaluator: AdminProcurementReadinessEvaluator(generatedAt: { Date(timeIntervalSince1970: 0) })
        ).execute()
    }
}

extension AdminProcurementReadinessEvaluatorTests {
    private var procurementOrigin: APICommandContext {
        APICommandContext(organizationId: "org_1", userId: "usr_1", sessionId: "ses_1")
    }

    private func purchaseContext(_ modules: [String], _ grants: Set<String>) -> AdminBusinessContext {
        let context = AdminFoundationTestRepository.procurementReady().contextResult
        return AdminBusinessContext(user: context.user, organization: context.organization, branches: context.branches,
            activeBranchId: context.activeBranchId, activities: context.activities, activeModules: modules,
            effectivePermissions: grants, catalogRevision: context.catalogRevision,
            taxConfigurationRevision: context.taxConfigurationRevision, realtime: context.realtime)
    }

    func testPurchasingControlsRequireTheCurrentOrganisationUserSessionAndModule() {
        let origin = procurementOrigin
        let grants: Set<String> = [PermissionCatalog.all]
        for codes in [[], ["core.reports"], ["module.purchases.old"], ["module.purchases "]] {
            XCTAssertEqual(AdminPurchasingEntry.checked(purchaseContext(codes, grants), expected: origin,
                after: origin, permissions: grants), .inactive)
        }
        let context = purchaseContext(["module.purchases"], grants)
        for changed in [APICommandContext(organizationId: "org_2", userId: "usr_1", sessionId: "ses_1"),
                        APICommandContext(organizationId: "org_1", userId: "usr_2", sessionId: "ses_1"),
                        APICommandContext(organizationId: "org_1", userId: "usr_1", sessionId: "ses_2")] {
            XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: origin, after: changed, permissions: grants), .unavailable)
        }
        let other = APICommandContext(organizationId: "org_2", userId: "usr_1", sessionId: "ses_1")
        XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: other, after: other, permissions: grants), .unavailable)
        XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: origin, after: nil, permissions: grants), .unavailable)
    }

    func testPurchasingControlsCanOnlyNarrowPermissionsWhenRefreshingTheBusinessContext() {
        let origin = procurementOrigin
        let limited: Set<String> = ["suppliers.view"]
        let all: Set<String> = [PermissionCatalog.all]
        let context = purchaseContext(["module.purchases"], limited)
        XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: origin, after: origin, permissions: all),
                       .ready(permissions: limited, reports: false))
        XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: origin, after: origin,
            permissions: ["suppliers.view", "suppliers.create"]), .ready(permissions: limited, reports: false))
        XCTAssertEqual(AdminPurchasingEntry.checked(context, expected: origin, after: origin, permissions: ["payables.view"]),
                       .ready(permissions: [], reports: false))
        let broad = purchaseContext(["module.purchases", "core.reports"], all)
        XCTAssertEqual(AdminPurchasingEntry.checked(broad, expected: origin, after: origin, permissions: limited),
                       .ready(permissions: limited, reports: true))
    }

    func testPurchasingReadinessDoesNotTreatAStaleModuleListAsAnActiveContext() async throws {
        let foundation = AdminFoundationTestRepository.procurementReady()
        let procurement = AdminProcurementTestRepository()
        foundation.contextResult = purchaseContext(["core.reports"], [PermissionCatalog.all])
        let report = try await GetAdminProcurementReadinessReportUseCase(foundationRepository: foundation,
            procurementRepository: procurement).execute()
        XCTAssertFalse(report.isReady)
        XCTAssertTrue(procurement.requests.isEmpty)
    }

    func testPurchasingReadinessRejectsMissingInactiveOrDuplicateModuleAndReadinessRecords() {
        let foundation = AdminFoundationTestRepository.procurementReady()
        let modules = foundation.modulesResult.modules
        let states = foundation.readinessResult.readiness
        func valid(_ entries: [AdminResolvedModule], _ readiness: [AdminModuleReadinessItem]) -> Bool {
            AdminProcurementReadinessEvaluator().canQueryBackend(foundation: .init(context: foundation.contextResult,
                modules: entries, readiness: readiness))
        }
        XCTAssertTrue(valid(modules, states))
        XCTAssertFalse(valid([], states))
        XCTAssertFalse(valid(modules, []))
        XCTAssertFalse(valid(modules + modules, states))
        XCTAssertFalse(valid(modules, states + states))
        XCTAssertFalse(valid(modules.map { $0.code == "module.purchases" ? $0.copy(active: false) : $0 }, states))
        XCTAssertFalse(valid(modules, states.map {
            $0.code == "core.reports" ? AdminModuleReadinessItem(code: $0.code, ready: true, active: false,
                missingDependencies: [], warnings: [], blockers: []) : $0
        }))
    }
}
