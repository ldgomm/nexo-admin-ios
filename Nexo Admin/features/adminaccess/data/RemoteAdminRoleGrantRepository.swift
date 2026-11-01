import Foundation

@MainActor
final class RemoteAdminRoleGrantRepository: AdminRoleGrantRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL, tokenStore: AuthTokenStorage, organizationStore: OrganizationSelectionStoring,
         protocolClasses: [AnyClass]? = nil) {
        self.baseURL = baseURL; self.tokenStore = tokenStore; self.organizationStore = organizationStore
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.httpShouldSetCookies = false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 45
        if let protocolClasses { config.protocolClasses = protocolClasses }
        session = URLSession(configuration: config)
    }
    deinit { session.invalidateAndCancel() }

    func catalog(authority: AdminMembershipAuthority) async throws -> AdminRoleGrantCatalog {
        guard AdminRoleGrantPolicy.canRead(authority) else { throw AdminRoleGrantError.forbidden }
        let request = try request(path: "/api/v1/admin/roles/catalog", method: "GET", authority: authority)
        let data = try await exchange(request, authority: authority)
        guard let catalog = try? JSONDecoder().decode(AdminRoleGrantCatalog.self, from: data) else { throw AdminRoleGrantError.invalidContract }
        try catalog.validate()
        return catalog
    }
    func execute(_ command: AdminRoleGrantCommand, authority: AdminMembershipAuthority) async throws -> AdminRoleGrantReceipt {
        try command.validate()
        guard command.actor == authority.actor, AdminRoleGrantPolicy.permits(authority, command.action) else { throw AdminRoleGrantError.forbidden }
        let path = "/api/v1/admin/memberships/\(command.membershipId)/roles/\(command.role.roleId)/\(command.action.rawValue.lowercased())"
        var request = try request(path: path, method: "POST", authority: authority)
        request.setValue("\"\(command.version)\"", forHTTPHeaderField: "If-Match")
        request.setValue(command.role.roleDefinitionHash, forHTTPHeaderField: "X-Role-Definition-Hash")
        request.setValue(command.reason.rawValue, forHTTPHeaderField: "X-Reason-Code")
        request.setValue(command.id, forHTTPHeaderField: "Idempotency-Key")
        let data = try await exchange(request, authority: authority)
        guard let receipt = try? JSONDecoder().decode(AdminRoleGrantReceipt.self, from: data) else { throw AdminRoleGrantError.invalidContract }
        try receipt.validate(command: command)
        return receipt
    }
    private func validate(_ authority: AdminMembershipAuthority) throws {
        do { try authority.transport.validate(tokens: tokenStore.readTokens(), organizationId: organizationStore.selectedOrganizationId) }
        catch { throw AdminRoleGrantError.contextChanged }
    }
    private func request(path: String, method: String, authority: AdminMembershipAuthority) throws -> URLRequest {
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil, parts.host?.isEmpty == false,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(parts.host ?? "")) else {
            throw AdminRoleGrantError.invalidRequest
        }
        try validate(authority)
        guard let tokens = try tokenStore.readTokens() else { throw AdminRoleGrantError.contextChanged }
        try authority.transport.validate(tokens: tokens, organizationId: organizationStore.selectedOrganizationId)
        var result = URLRequest(url: baseURL.appendingNexoPath(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        result.httpMethod = method; result.httpShouldHandleCookies = false
        result.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        result.setValue(authority.actor.organizationId, forHTTPHeaderField: "X-Organization-Id")
        result.setValue("application/json", forHTTPHeaderField: "Accept")
        result.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        result.setValue("no-cache", forHTTPHeaderField: "Pragma")
        // Grant parameters are added separately; the authenticated actor stays at organization scope.
        return result
    }
    private func exchange(_ request: URLRequest, authority: AdminMembershipAuthority) async throws -> Data {
        try Task.checkCancellation()
        let data: Data; let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: APICommandRedirectPolicy()) }
        catch { try validate(authority); throw AdminRoleGrantError.unconfirmed }
        try validate(authority)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, data.count <= 2_097_152 else { throw AdminRoleGrantError.invalidContract }
        guard http.statusCode == 200 else {
            switch http.statusCode {
            case 400: throw AdminRoleGrantError.invalidRequest
            case 401: throw AdminRoleGrantError.sessionEnded
            case 403: throw AdminRoleGrantError.forbidden
            case 404: throw AdminRoleGrantError.notFound
            case 409:
                struct Failure: Decodable { let error: String }
                let code = (try? JSONDecoder().decode(Failure.self, from: data))?.error
                throw (code == "ADMIN_ROLE_SEGREGATION_CONFLICT" || code == "ADMIN_SCOPE_SEGREGATION_CONFLICT") ? AdminRoleGrantError.segregation : AdminRoleGrantError.conflict
            default: throw AdminRoleGrantError.unconfirmed
            }
        }
        guard http.mimeType == "application/json",
              http.value(forHTTPHeaderField: "Cache-Control")?.lowercased().split(separator: ",").contains(where: {
                  $0.trimmingCharacters(in: .whitespaces) == "no-store"
              }) == true else { throw AdminRoleGrantError.invalidContract }
        return data
    }
}

extension RemoteAdminRoleGrantRepository: AdminScopedRoleGrantRepository {
    func scopedSnapshot(membershipId: String, authority: AdminMembershipAuthority) async throws -> AdminScopeSnapshot {
        guard AdminScopePolicy.canRead(authority) else { throw AdminRoleGrantError.forbidden }
        guard AdminRoleGrantPolicy.identifier(membershipId) else { throw AdminRoleGrantError.invalidRequest }
        let request = try request(path: "/api/v1/admin/memberships/\(membershipId)/scope-grants", method: "GET", authority: authority)
        let data = try await exchange(request, authority: authority)
        guard let result = try? JSONDecoder().decode(AdminScopeSnapshot.self, from: data) else { throw AdminRoleGrantError.invalidContract }
        try result.validate(authority: authority, membershipId: membershipId)
        return result
    }
    func executeScoped(_ command: AdminScopeCommand, authority: AdminMembershipAuthority) async throws -> AdminScopeReceipt {
        try command.validate()
        guard command.actor == authority.actor, AdminScopePolicy.permits(authority, command.action) else { throw AdminRoleGrantError.forbidden }
        let path = "/api/v1/admin/memberships/\(command.membershipId)/roles/\(command.role.roleId)/scope-grants/\(command.action.rawValue.lowercased())"
        var request = try request(path: path, method: "POST", authority: authority)
        request.setValue("\"\(command.version)\"", forHTTPHeaderField: "If-Match")
        request.setValue(command.role.roleDefinitionHash, forHTTPHeaderField: "X-Role-Definition-Hash")
        request.setValue(command.reason.rawValue, forHTTPHeaderField: "X-Reason-Code")
        request.setValue(command.id, forHTTPHeaderField: "Idempotency-Key")
        if command.action == .assign {
            let headers = ["LEGAL_ENTITY": "X-Grant-Legal-Entity-Id", "ACTIVITY": "X-Grant-Activity-Id",
                           "BRANCH": "X-Grant-Branch-Id", "RESOURCE": "X-Grant-Resource", "FIELD": "X-Grant-Field"]
            for term in command.policy {
                guard let header = headers[term.type] else { throw AdminRoleGrantError.invalidRequest }
                request.setValue(term.reference, forHTTPHeaderField: header)
            }
            request.setValue(command.validUntil, forHTTPHeaderField: "X-Grant-Until")
        } else {
            request.setValue(command.grant?.id, forHTTPHeaderField: "X-Scope-Grant-Id")
        }
        let data = try await exchange(request, authority: authority)
        guard let result = try? JSONDecoder().decode(AdminScopeReceipt.self, from: data) else { throw AdminRoleGrantError.invalidContract }
        try result.validate(command: command)
        return result
    }
}
