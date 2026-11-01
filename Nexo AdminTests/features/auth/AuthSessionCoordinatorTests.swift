//
//  AuthSessionCoordinatorTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 20/5/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
class AuthSessionCoordinatorTests: XCTestCase {
    func testLoginStoresTokensAndAuthenticatesWhenOrganizationIsActive() async throws {
        let tokenStore = InMemoryAuthTokenStore()
        let orgStore = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org_1")
        let sessionStore = AuthSessionStore(tokenStore: tokenStore, organizationSelectionStore: orgStore)
        let repository = MockAuthRepository()
        let coordinator = AuthSessionCoordinator(
            repository: repository,
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: orgStore
        )

        try await coordinator.login(email: "admin@nexo.local", password: "Secret123!")

        XCTAssertEqual(sessionStore.phase, .authenticated)
        XCTAssertEqual(sessionStore.currentUser?.id, "usr_owner")
        XCTAssertEqual(sessionStore.activeOrganization?.id, "org_1")
        XCTAssertNotNil(try tokenStore.readTokens())
    }

    func testLogoutClearsTokensAndOrganization() async throws {
        let tokenStore = InMemoryAuthTokenStore(tokens: SessionTokens(
            accessToken: "a",
            accessTokenExpiresAt: "soon",
            refreshToken: "r",
            refreshTokenExpiresAt: "later",
            sessionId: "s",
            userId: "u",
            mustChangePassword: false
        ))
        let orgStore = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org_1")
        let sessionStore = AuthSessionStore(tokenStore: tokenStore, organizationSelectionStore: orgStore)
        let coordinator = AuthSessionCoordinator(
            repository: MockAuthRepository(),
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: orgStore
        )

        await coordinator.logout()

        XCTAssertEqual(sessionStore.phase, .unauthenticated)
        XCTAssertNil(try tokenStore.readTokens())
        XCTAssertNil(orgStore.selectedOrganizationId)
    }

    func testAuthorityPolicyFiltersReadyTabsAndDeepLinksByEffectivePermission() throws {
        let policy = AdminAuthorityPolicy(
            permissions: ["catalog.view"],
            roleCodes: ["catalog_administrator"],
            readiness: AdminSurfaceReadiness(deployedDestinations: [.home, .business, .fiscalSri])
        )

        XCTAssertTrue(policy.canAccess(.home))
        XCTAssertTrue(policy.isAuthorized(.business))
        XCTAssertTrue(policy.canAccess(.business))
        XCTAssertFalse(policy.isAuthorized(.fiscalSri))
        XCTAssertFalse(policy.canAccess(.fiscalSri))
        XCTAssertFalse(policy.canAccess(.administration))
        XCTAssertEqual(
            policy.safeDestination(for: try XCTUnwrap(URL(string: "nexo-admin://business"))),
            .business
        )
        XCTAssertNil(
            policy.safeDestination(for: try XCTUnwrap(URL(string: "nexo-admin://fiscal")))
        )
    }

    func testAuthorityPolicyTreatsUnknownAndUnauthorizedLinksAsDenied() throws {
        let policy = AdminAuthorityPolicy(permissions: [], roleCodes: ["viewer"])

        XCTAssertNil(
            policy.safeDestination(for: try XCTUnwrap(URL(string: "nexo-admin://users")))
        )
        XCTAssertNil(AdminShellDestination.candidate(from: try XCTUnwrap(URL(string: "nexo-admin://owner"))))
    }

    func testWildcardAuthorizationDoesNotExposeUndeployedAreas() {
        let policy = AdminAuthorityPolicy(permissions: ["*"], roleCodes: ["administrator"])

        XCTAssertEqual(policy.authorizedDestinations, AdminShellDestination.allCases)
        XCTAssertEqual(policy.availableDestinations, [.home, .business])
        XCTAssertEqual(
            policy.authorizedButUnavailableDestinations,
            [.fiscalSri, .modules, .administration]
        )
        XCTAssertTrue(policy.canAccess(.business))
    }

    func testAuthorizedDeepLinkIsDeniedUntilItsSurfaceIsDeployed() throws {
        let policy = AdminAuthorityPolicy(permissions: ["admin.full_access"], roleCodes: ["administrator"])
        let url = try XCTUnwrap(URL(string: "nexo-admin://users"))

        XCTAssertTrue(policy.isAuthorized(.administration))
        XCTAssertFalse(policy.isReady(.administration))
        XCTAssertNil(policy.safeDestination(for: url))
    }

    func testAutomaticRefreshDoesNotRunWithoutDeployedServerRoute() async throws {
        let coordinator = TokenRefreshCoordinator()

        let refreshed = try await coordinator.refreshIfNeeded()

        XCTAssertFalse(refreshed)
    }

}
