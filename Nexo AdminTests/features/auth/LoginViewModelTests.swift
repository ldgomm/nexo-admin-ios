//
//  LoginViewModelTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 20/5/26.
//

import XCTest
@testable import Nexo_Admin

@MainActor
class LoginViewModelTests: XCTestCase {
    func testCanSubmitRequiresEmailAndPassword() {
        let viewModel = LoginViewModel(authCoordinator: makeCoordinator())
        XCTAssertFalse(viewModel.canSubmit)

        viewModel.email = "admin@nexo.local"
        XCTAssertFalse(viewModel.canSubmit)

        viewModel.password = "Secret123!"
        XCTAssertTrue(viewModel.canSubmit)
    }

    func testLoginShowsValidationErrorFromCoordinator() async {
        let tokenStore = InMemoryAuthTokenStore()
        let orgStore = InMemoryOrganizationSelectionStore()
        let sessionStore = AuthSessionStore(tokenStore: tokenStore, organizationSelectionStore: orgStore)
        let repository = MockAuthRepository(loginResult: .failure(AppError.invalidCredentials))
        let coordinator = AuthSessionCoordinator(
            repository: repository,
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: orgStore
        )
        let viewModel = LoginViewModel(authCoordinator: coordinator)
        viewModel.email = "admin@nexo.local"
        viewModel.password = "bad"

        await viewModel.login()

        XCTAssertEqual(viewModel.errorMessage, AppError.invalidCredentials.localizedDescription)
    }

    func testLoginIsSingleFlightWhileFirstRequestIsPending() async {
        let tokenStore = InMemoryAuthTokenStore()
        let orgStore = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org_1")
        let sessionStore = AuthSessionStore(tokenStore: tokenStore, organizationSelectionStore: orgStore)
        let repository = DelayedAuthRepository()
        let coordinator = AuthSessionCoordinator(
            repository: repository,
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: orgStore
        )
        let viewModel = LoginViewModel(authCoordinator: coordinator)
        viewModel.email = "admin@example.invalid"
        viewModel.password = "irrelevant-test-value"

        let first = Task { await viewModel.login() }
        for _ in 0..<100 {
            if await repository.loginCount() == 1 { break }
            await Task.yield()
        }
        await viewModel.login()
        await first.value

        let calls = await repository.loginCount()
        XCTAssertEqual(calls, 1)
    }

    private func makeCoordinator() -> AuthSessionCoordinator {
        let tokenStore = InMemoryAuthTokenStore()
        let orgStore = InMemoryOrganizationSelectionStore()
        let sessionStore = AuthSessionStore(tokenStore: tokenStore, organizationSelectionStore: orgStore)
        return AuthSessionCoordinator(
            repository: MockAuthRepository(),
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: orgStore
        )
    }
}


private actor DelayedAuthRepository: AuthRepository {
    private let delegate = MockAuthRepository()
    private var loginCalls = 0

    func login(email: String, password: String) async throws -> SessionTokens {
        loginCalls += 1
        try await Task.sleep(nanoseconds: 100_000_000)
        return try await delegate.login(email: email, password: password)
    }

    func recoverSessions(email: String, password: String, reason: String) async throws -> SessionTokens {
        try await delegate.recoverSessions(email: email, password: password, reason: reason)
    }

    func loadMe(organizationId: String?) async throws -> MeContext {
        try await delegate.loadMe(organizationId: organizationId)
    }

    func logout(sessionId: String?, reason: String) async throws -> RevokeSessionResponseDTO {
        try await delegate.logout(sessionId: sessionId, reason: reason)
    }

    func loginCount() -> Int { loginCalls }
}
