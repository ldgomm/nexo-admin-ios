//
//  AdminFoundationDTOs.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import Foundation

struct BusinessContextResponseDTO: Decodable, Sendable {
    let user: BusinessContextUserResponseDTO
    let organization: BusinessContextOrganizationResponseDTO
    let branches: [BusinessContextBranchResponseDTO]
    let activeBranchId: String?
    let activities: [BusinessContextActivityResponseDTO]
    let activeModules: [String]
    let effectivePermissions: [String]
    let catalogRevision: String
    let taxConfigurationRevision: String
    let realtime: BusinessContextRealtimeResponseDTO
}

struct BusinessContextUserResponseDTO: Decodable, Sendable {
    let id: String
    let displayName: String
    let email: String
}

struct BusinessContextOrganizationResponseDTO: Decodable, Sendable {
    let id: String
    let legalName: String
    let commercialName: String
    let countryCode: String
    let taxId: String
    let defaultCurrency: String
    let timezone: String
}

struct BusinessContextBranchResponseDTO: Decodable, Sendable {
    let id: String
    let code: String
    let name: String
    let type: String
    let status: String
    let main: Bool
}

struct BusinessContextActivityResponseDTO: Decodable, Sendable {
    let id: String
    let activityType: String
    let workflowMode: String
    let status: String
    let requiresScheduling: Bool
}

struct BusinessContextRealtimeResponseDTO: Decodable, Sendable {
    let enabled: Bool
    let sseUrl: String
}

struct ModulesResponseDTO: Decodable, Sendable {
    let organizationId: String
    let modules: [ResolvedModuleResponseDTO]
}

struct ResolvedModuleResponseDTO: Decodable, Sendable {
    let code: String
    let name: String
    let category: String
    let status: String
    let active: Bool
    let source: String
    let dependencies: [String]
    let compatibleActivityTypes: [String]
    let defaultWorkflowModes: [String]
    let permissions: [String]
    let screens: [String]
    let events: [String]
    let blockedReasons: [String]
}

struct ModuleReadinessResponseDTO: Decodable, Sendable {
    let organizationId: String
    let readiness: [ModuleReadinessItemResponseDTO]
}

struct ModuleReadinessItemResponseDTO: Decodable, Sendable {
    let code: String
    let ready: Bool
    let active: Bool
    let missingDependencies: [String]
    let warnings: [String]
    let blockers: [String]
}

struct ModuleToggleRequestDTO: Encodable, Sendable {
    let reason: String
}

@MainActor
final class RemoteAdminFoundationControlRepository: AdminFoundationControlRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL, tokenStore: AuthTokenStorage, organizationStore: OrganizationSelectionStoring, protocolClasses: [AnyClass]? = nil) {
        self.baseURL = baseURL; self.tokenStore = tokenStore; self.organizationStore = organizationStore
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil; configuration.httpCookieStorage = nil; configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false; configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20; configuration.timeoutIntervalForResource = 30
        if let protocolClasses { configuration.protocolClasses = protocolClasses }
        session = URLSession(configuration: configuration)
    }
    deinit { session.invalidateAndCancel() }
    func load(organizationId: String) async throws -> AdminFoundationControlWorkspace {
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens = try tokenStore.readTokens() else {
            throw AdminFoundationControlError.contextChanged
        }
        let storedUser: String? = tokens.userId
        let storedSession: String? = tokens.sessionId
        guard let user = storedUser, let sessionId = storedSession else { throw AdminFoundationControlError.contextChanged }
        let context = APICommandContext(organizationId: organizationId, userId: user, sessionId: sessionId)
        try check(context)
        var request = URLRequest(url: baseURL.appendingNexoPath("/api/v1/admin/foundations/workspace"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"; request.httpShouldHandleCookies = false
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(organizationId, forHTTPHeaderField: "X-Organization-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let data: Data; let response: URLResponse
        do { (data,response) = try await session.data(for: request, delegate: APICommandRedirectPolicy()) }
        catch { try check(context); throw AdminFoundationControlError.unavailable }
        try check(context)
        guard !Task.isCancelled else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw AdminFoundationControlError.invalidResponse }
        guard http.statusCode == 200 else { throw AdminFoundationControlError.rejected(http.statusCode) }
        guard data.count <= 262144, http.mimeType == "application/json",
              http.value(forHTTPHeaderField: "Cache-Control")?.lowercased().contains("no-store") == true else {
            throw AdminFoundationControlError.invalidResponse
        }
        guard let value = try? JSONDecoder().decode(AdminFoundationControlWorkspace.self, from: data) else {
            throw AdminFoundationControlError.invalidResponse
        }
        try value.validate(organization: organizationId)
        return value
    }
    private func check(_ context: APICommandContext) throws {
        do { try context.validate(tokens: tokenStore.readTokens(), organizationId: organizationStore.selectedOrganizationId) }
        catch { throw AdminFoundationControlError.contextChanged }
    }
}

@MainActor
final class RemoteAdminFoundationConfigurationRepository: AdminFoundationConfigurationRepository,AdminFoundationArchiveRepository,AdminFoundationHistoryRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL, tokenStore: AuthTokenStorage, organizationStore: OrganizationSelectionStoring, protocolClasses: [AnyClass]? = nil) {
        self.baseURL=baseURL;self.tokenStore=tokenStore;self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil;config.httpCookieStorage=nil;config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false;config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20;config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminFoundationControlError.contextChanged }
        let storedUser:String?=tokens.userId;let storedSession:String?=tokens.sessionId
        guard let user=storedUser,let session=storedSession else { throw AdminFoundationControlError.contextChanged }
        let context=APICommandContext(organizationId:organizationId,userId:user,sessionId:session)
        try context.validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId)
        return organizationId+"|"+user+"|"+session
    }
    private func send<T: Decodable>(organizationId: String, path: String, body: Data, kind:AdminConfigurationKind, key: UUID? = nil) async throws -> T {
        let frozen=try context(organizationId:organizationId)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false), parts.user == nil,parts.password == nil,parts.query == nil,parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens=try tokenStore.readTokens(),body.count <= (kind.isImport ? 131072 : 8192) else { throw AdminFoundationControlError.contextChanged }
        var request=URLRequest(url:baseURL.appendingNexoPath("/api/v1/admin/foundations/"+kind.routeGroup+"/"+path),cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organizationId,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key.uuidString.lowercased(),forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organizationId)==frozen else { throw AdminFoundationControlError.contextChanged };throw AdminFoundationControlError.unavailable }
        guard try context(organizationId:organizationId)==frozen,!Task.isCancelled else { throw AdminFoundationControlError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminFoundationControlError.invalidResponse }
        guard http.statusCode==200 else { throw AdminFoundationControlError.rejected(http.statusCode) }
        guard data.count <= (kind.isImport ? 262144 : 32768),http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.contains("no-store")==true,
              let decoded=try? JSONDecoder().decode(T.self,from:data) else { throw AdminFoundationControlError.invalidResponse }
        return decoded
    }
    func restoreExport(organizationId:String,receipt:AdminConfigurationReceipt) async throws -> AdminArchiveExport {
        guard receipt.kind == .archiveRestore,receipt.copyOnly==true,let restoreId=receipt.targetId,
            let source=receipt.archiveSourceId,let version=receipt.archiveSourceVersion,let manifest=receipt.archiveManifestId,let checksum=receipt.archiveContentHash else { throw AdminFoundationControlError.invalidResponse }
        let frozen=try context(organizationId:organizationId)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
            parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
            let tokens=try tokenStore.readTokens() else { throw AdminFoundationControlError.contextChanged }
        var request=URLRequest(url:baseURL.appendingNexoPath("/api/v1/admin/foundations/archives/restores/"+restoreId.uuidString.lowercased()),cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="GET";request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organizationId,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        let bytes:Data;let response:URLResponse
        do { (bytes,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organizationId)==frozen else { throw AdminFoundationControlError.contextChanged };throw AdminFoundationControlError.unavailable }
        guard try context(organizationId:organizationId)==frozen,!Task.isCancelled else { throw AdminFoundationControlError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminFoundationControlError.invalidResponse }
        guard http.statusCode==200 else { throw AdminFoundationControlError.rejected(http.statusCode) }
        guard bytes.count<=3*1048576,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.contains("no-store")==true else { throw AdminFoundationControlError.invalidResponse }
        let exported=try JSONDecoder().decode(AdminArchiveExport.self,from:bytes)
        _=try exported.validatedData(organization:organizationId,restore:restoreId,expectedSource:source,expectedVersion:version,expectedManifest:manifest,expectedHash:checksum)
        return exported
    }

    func history(organizationId: String, section: AdminFoundationSection, after: UUID?) async throws -> AdminFoundationHistoryPage {
        let frozen = try context(organizationId: organizationId)
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens = try tokenStore.readTokens() else { throw AdminFoundationControlError.contextChanged }
        let suffix = after.map { "/" + $0.uuidString.lowercased() } ?? ""
        var request = URLRequest(url: baseURL.appendingNexoPath("/api/v1/admin/foundations/history/" + section.rawValue + suffix),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"; request.httpShouldHandleCookies = false
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(organizationId, forHTTPHeaderField: "X-Organization-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let data: Data; let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: APICommandRedirectPolicy()) }
        catch {
            guard try context(organizationId: organizationId) == frozen else { throw AdminFoundationControlError.contextChanged }
            throw AdminFoundationControlError.unavailable
        }
        guard try context(organizationId: organizationId) == frozen, !Task.isCancelled else { throw AdminFoundationControlError.contextChanged }
        guard let http = response as? HTTPURLResponse else { throw AdminFoundationControlError.invalidResponse }
        guard http.statusCode == 200 else { throw AdminFoundationControlError.rejected(http.statusCode) }
        guard data.count <= 131072, http.mimeType == "application/json",
              http.value(forHTTPHeaderField: "Cache-Control")?.contains("no-store") == true,
              let page = try? JSONDecoder().decode(AdminFoundationHistoryPage.self, from: data) else {
            throw AdminFoundationControlError.invalidResponse
        }
        try page.validate(organization: organizationId, section: section, after: after)
        return page
    }

    func preview(organizationId: String, proposal: AdminConfigurationProposal) async throws -> AdminConfigurationPreview {
        try proposal.validate()
        let result:AdminConfigurationPreview=try await send(organizationId:organizationId,path:"previews",body:JSONEncoder().encode(proposal),kind:proposal.kind)
        try result.validate(organization:organizationId,proposal:proposal);return result
    }
    func confirm(organizationId: String, preview: AdminConfigurationPreview, key: UUID) async throws -> AdminConfigurationReceipt {
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId.uuidString.lowercased(),"previewHash":preview.previewHash])
        let result:AdminConfigurationReceipt=try await send(organizationId:organizationId,path:"confirmations",body:body,kind:preview.candidate.kind,key:key)
        try result.validate(organization:organizationId,preview:preview,key:key);return result
    }
}
