import Foundation

// Dedicated transport: no generic API debug-body logging, disk cache, cookies or redirects.
@MainActor
final class RemoteAdminOnboardingRepository: AdminOnboardingRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL, tokenStore: AuthTokenStorage, organizationStore: OrganizationSelectionStoring,
         protocolClasses: [AnyClass]? = nil) {
        self.baseURL = baseURL
        self.tokenStore = tokenStore
        self.organizationStore = organizationStore
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 45
        if let protocolClasses { config.protocolClasses = protocolClasses }
        self.session = URLSession(configuration: config)
    }
    deinit { session.invalidateAndCancel() }

    func issue(_ draft: AdminOnboardingDraft, authority: AdminMembershipAuthority) async throws -> AdminOnboardingIssueReceipt {
        guard AdminOnboardingContract.permits(authority) else { throw AdminOnboardingError.contextChanged }
        try draft.validate()
        try validate(authority.transport)
        struct Body: Encodable { let email: String; let activationToken: String }
        var request = try request(path: "/api/v1/admin/invitations", body: Body(email: draft.email, activationToken: draft.activationToken))
        guard let tokens = try tokenStore.readTokens() else { throw AdminOnboardingError.contextChanged }
        try authority.transport.validate(tokens: tokens, organizationId: organizationStore.selectedOrganizationId)
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(authority.actor.organizationId, forHTTPHeaderField: "X-Organization-Id")
        request.setValue(draft.key, forHTTPHeaderField: "Idempotency-Key")
        let data = try await exchange(request, context: authority.transport)
        guard let receipt = try? JSONDecoder().decode(AdminOnboardingIssueReceipt.self, from: data) else {
            throw AdminOnboardingError.invalidReceipt
        }
        try receipt.validate(organization: authority.actor.organizationId)
        return receipt
    }
    func activate(_ proof: AdminOnboardingProof, password: String) async throws -> AdminOnboardingActivationReceipt {
        try proof.validate()
        guard AdminOnboardingContract.validPassword(password) else { throw AdminOnboardingError.invalidInput }
        struct Body: Encodable {
            let organizationUuid: String; let invitationId: String; let email: String
            let activationToken: String; let newPassword: String
        }
        let request = try request(path: "/api/v1/auth/invitations/activate", body: Body(
            organizationUuid: proof.organizationUuid, invitationId: proof.invitationId, email: proof.email,
            activationToken: proof.activationToken, newPassword: password))
        // Anonymous proof never reads or clears the app's authentication state.
        let data = try await exchange(request, context: nil)
        guard let receipt = try? JSONDecoder().decode(AdminOnboardingActivationReceipt.self, from: data) else {
            throw AdminOnboardingError.invalidReceipt
        }
        try receipt.validate(proof: proof)
        return receipt
    }
    private func validate(_ context: APICommandContext) throws {
        do { try context.validate(tokens: tokenStore.readTokens(), organizationId: organizationStore.selectedOrganizationId) }
        catch { throw AdminOnboardingError.contextChanged }
    }
    private func request<T: Encodable>(path: String, body: T) throws -> URLRequest {
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(parts.host ?? "")) else {
            throw AdminOnboardingError.unavailable
        }
        let data = try JSONEncoder().encode(body)
        guard (1...8192).contains(data.count) else { throw AdminOnboardingError.invalidInput }
        var request = URLRequest(url: baseURL.appendingNexoPath(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = data
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(String(data.count), forHTTPHeaderField: "Content-Length")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        return request
    }
    private func exchange(_ request: URLRequest, context: APICommandContext?) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: APICommandRedirectPolicy())
        } catch {
            if let context { try validate(context) }
            throw AdminOnboardingError.unavailable
        }
        if let context { try validate(context) }
        guard !Task.isCancelled else { throw AdminOnboardingError.unavailable }
        guard let http = response as? HTTPURLResponse else { throw AdminOnboardingError.invalidReceipt }
        guard http.statusCode == 200 else { throw AdminOnboardingError.rejected(http.statusCode) }
        guard data.count <= 16384, http.mimeType == "application/json",
              http.value(forHTTPHeaderField: "Cache-Control")?.lowercased().contains("no-store") == true else {
            throw AdminOnboardingError.invalidReceipt
        }
        return data
    }
}
