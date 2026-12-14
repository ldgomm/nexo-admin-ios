//
//  AdminCatalogAPI.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import Foundation

protocol AdminCatalogAPI: Sendable {
    func listLocalItems(search: AdminCatalogSearchInput) async throws -> AdminCatalogLocalItemsResponseDTO
    func getLocalItem(id: String) async throws -> AdminCatalogLocalItemResponseDTO
    func updateLocalItem(id: String, request: UpdateAdminCatalogLocalItemRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO
    func activateLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO
    func deactivateLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO
    func removeLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO

    func searchMasterTemplates(search: AdminCatalogSearchInput) async throws -> AdminCatalogMasterTemplatesResponseDTO
    func getMasterTemplate(id: String) async throws -> AdminCatalogMasterTemplateResponseDTO
    func copyFromTemplate(_ request: CopyAdminCatalogItemFromTemplateRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO

    func listRequests(search: AdminCatalogSearchInput) async throws -> AdminCatalogRequestsResponseDTO
    func getRequest(id: String) async throws -> AdminCatalogRequestResponseDTO
    func createRequest(_ request: CreateAdminCatalogRequestRequestDTO) async throws -> AdminCatalogRequestResponseDTO

    func listPriceHistory(organizationId: String, itemId: String, limit: Int) async throws -> AdminCatalogPriceHistoryResponseDTO
}

class RemoteAdminCatalogAPI: AdminCatalogAPI, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func listLocalItems(search: AdminCatalogSearchInput) async throws -> AdminCatalogLocalItemsResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items", method: .get, queryItems: queryItems(from: search)))
    }

    func getLocalItem(id: String) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/\(id)", method: .get))
    }

    func updateLocalItem(id: String, request: UpdateAdminCatalogLocalItemRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/\(id)", method: .put), body: request)
    }

    func activateLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/\(id)/activate", method: .post), body: request)
    }

    func deactivateLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/\(id)/deactivate", method: .post), body: request)
    }

    func removeLocalItem(id: String, request: AdminCatalogLocalItemActionRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/\(id)/remove", method: .post), body: request)
    }

    func searchMasterTemplates(search: AdminCatalogSearchInput) async throws -> AdminCatalogMasterTemplatesResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/master/templates", method: .get, queryItems: queryItems(from: search)))
    }

    func getMasterTemplate(id: String) async throws -> AdminCatalogMasterTemplateResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/master/templates/\(id)", method: .get))
    }

    func copyFromTemplate(_ request: CopyAdminCatalogItemFromTemplateRequestDTO) async throws -> AdminCatalogLocalItemResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/local/items/copy-from-template", method: .post), body: request)
    }

    func listRequests(search: AdminCatalogSearchInput) async throws -> AdminCatalogRequestsResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/requests", method: .get, queryItems: requestQueryItems(from: search)))
    }

    func getRequest(id: String) async throws -> AdminCatalogRequestResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/requests/\(id)", method: .get))
    }

    func createRequest(_ request: CreateAdminCatalogRequestRequestDTO) async throws -> AdminCatalogRequestResponseDTO {
        try await apiClient.send(adminEndpoint(path: "/api/v1/admin/catalog/requests", method: .post), body: request)
    }

    func listPriceHistory(organizationId: String, itemId: String, limit: Int) async throws -> AdminCatalogPriceHistoryResponseDTO {
        try await apiClient.send(
            adminEndpoint(
                path: "/organizations/\(organizationId)/catalog/items/\(itemId)/price-history",
                method: .get,
                queryItems: [URLQueryItem(name: "limit", value: "\(limit)")]
            )
        )
    }

    private func adminEndpoint(path: String, method: HTTPMethod, queryItems: [URLQueryItem] = []) -> APIEndpoint {
        APIEndpoint(path: path, method: method, queryItems: queryItems, requiresAuth: true, requiresOrganization: true)
    }

    private func queryItems(from search: AdminCatalogSearchInput) -> [URLQueryItem] {
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: "\(search.limit)")]
        if let value = search.query.trimmedOrNil { items.append(URLQueryItem(name: "q", value: value)) }
        if let value = search.identifier.trimmedOrNil { items.append(URLQueryItem(name: "identifier", value: value)) }
        if let value = search.type.trimmedOrNil { items.append(URLQueryItem(name: "type", value: value)) }
        if let value = search.statuses.trimmedOrNil { items.append(URLQueryItem(name: "statuses", value: value)) }
        return items
    }

    private func requestQueryItems(from search: AdminCatalogSearchInput) -> [URLQueryItem] {
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: "\(search.limit)")]
        if let value = search.query.trimmedOrNil { items.append(URLQueryItem(name: "q", value: value)) }
        if let value = search.type.trimmedOrNil { items.append(URLQueryItem(name: "requestedType", value: value)) }
        if let value = search.statuses.trimmedOrNil { items.append(URLQueryItem(name: "statuses", value: value)) }
        return items
    }
}

// E337 canonical catalogue consultation
import Foundation

@MainActor final class RemoteAdminCatalogControlRepository: AdminCatalogControlRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogControlError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogControlError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogControlError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func read(organizationId: String,item: String?,query: String,after: String?) async throws -> AdminCatalogControlPage {
        let frozen=try context(organizationId:organizationId)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens=try tokenStore.readTokens(), query.count<=128,
              !query.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              item.map(AdminCatalogControlWire.id) ?? true, after.map(AdminCatalogControlWire.id) ?? true else { throw AdminCatalogControlError.invalidResponse }
        let path="/api/v1/admin/catalog/control/items"+(item.map { "/"+$0 } ?? "")
        guard var url=URLComponents(url:baseURL.appendingNexoPath(path),resolvingAgainstBaseURL:false) else { throw AdminCatalogControlError.invalidResponse }
        if item==nil {
            url.queryItems=[URLQueryItem(name:"q",value:query.trimmingCharacters(in:.whitespacesAndNewlines)),URLQueryItem(name:"limit",value:"25")]
            if let after { url.queryItems?.append(URLQueryItem(name:"after",value:after)) }
        }
        guard let address=url.url else { throw AdminCatalogControlError.invalidResponse }
        var request=URLRequest(url:address,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="GET"; request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organizationId,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        let data: Data; let response: URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organizationId)==frozen else { throw AdminCatalogControlError.contextChanged }; throw AdminCatalogControlError.unavailable }
        guard try context(organizationId:organizationId)==frozen, !Task.isCancelled else { throw AdminCatalogControlError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogControlError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogControlError.rejected(http.statusCode) }
        guard data.count<=262144, http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true,
              let page=try? JSONDecoder().decode(AdminCatalogControlPage.self,from:data) else { throw AdminCatalogControlError.invalidResponse }
        try page.validate(organization:organizationId,item:item,after:after)
        return page
    }
}

// E338 reviewed current-price commands
import Foundation

@MainActor final class RemoteAdminCatalogPriceRepository: AdminCatalogPriceRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogPriceError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogPriceError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogPriceError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPriceProposal) async throws -> AdminCatalogPricePreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"price-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogPricePreview.self,from:data) else { throw AdminCatalogPriceError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPricePreview,key:String) async throws -> AdminCatalogPriceReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.itemId==itemId else { throw AdminCatalogPriceError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"price-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogPriceReceipt.self,from:data) else { throw AdminCatalogPriceError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String,suffix:String,body:Data,key:String?) async throws -> Data {
        let frozen=try context(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              AdminCatalogControlWire.id(item),let tokens=try tokenStore.readTokens() else { throw AdminCatalogPriceError.contextChanged }
        let url=baseURL.appendingNexoPath("/api/v1/admin/catalog/control/items/"+item+"/"+suffix)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organization)==frozen else { throw AdminCatalogPriceError.contextChanged };throw AdminCatalogPriceError.unavailable }
        guard try context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogPriceError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogPriceError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogPriceError.rejected(http.statusCode) }
        guard data.count <= (suffix == "future-price-plans" ? 524288 : 65536),http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?
            .lowercased().split(separator:",").map({ $0.trimmingCharacters(in:.whitespaces) }).contains("no-store")==true else { throw AdminCatalogPriceError.invalidResponse }
        return data
    }
}

extension RemoteAdminCatalogPriceRepository: AdminFuturePriceRepository {
    func projectPrice(organization: String, itemId: String, input: CatalogFuturePriceInput) async throws -> CatalogFuturePrice {
        guard input.expectedVersion > 0, input.expectedVersion < Int.max,
              AdminCatalogPriceWire.amount(input.newAmount) == input.newAmount,
              AdminCatalogQuantityWire.matches(input.currency, "^[A-Z]{3}$"),
              let instant = CatalogFuturePriceInput.instant(input.effectiveAt), instant > Date() else {
            throw AdminCatalogPriceError.invalidProposal
        }
        let body = try JSONSerialization.data(withJSONObject:input.body,options:[.sortedKeys])
        let data = try await send(organization:organization,item:itemId,suffix:"future-price-previews",body:body,key:nil)
        guard let response = try? JSONDecoder().decode(CatalogFuturePrice.self,from:data) else {
            throw AdminCatalogPriceError.invalidResponse
        }
        return response
    }
}

// E339 reviewed template adoption
import Foundation

@MainActor final class RemoteAdminCatalogAdoptionRepository: AdminCatalogAdoptionRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogAdoptionError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogAdoptionError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogAdoptionError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func options(organizationId:String,after:String="") async throws -> AdminCatalogAdoptionOptions {
        guard after.isEmpty || AdminCatalogControlWire.id(after) else { throw AdminCatalogAdoptionError.invalidProposal }
        let data=try await send(organization:organizationId,item:"",suffix:after,body:nil,key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogAdoptionOptions.self,from:data) else { throw AdminCatalogAdoptionError.invalidResponse }
        try value.validate(organization:organizationId,after:after);return value
    }
    func preview(organizationId:String,item:AdminCatalogMasterItem,proposal:AdminCatalogAdoptionProposal) async throws -> AdminCatalogAdoptionPreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"adoption-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogAdoptionPreview.self,from:data) else { throw AdminCatalogAdoptionError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogAdoptionPreview,key:String) async throws -> AdminCatalogAdoptionReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.templateId==itemId else { throw AdminCatalogAdoptionError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"adoption-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogAdoptionReceipt.self,from:data) else { throw AdminCatalogAdoptionError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String,suffix:String,body:Data?,key:String?) async throws -> Data {
        let frozen=try context(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              (item.isEmpty || AdminCatalogControlWire.id(item)),let tokens=try tokenStore.readTokens() else { throw AdminCatalogAdoptionError.contextChanged }
        let route=item.isEmpty ? "/api/v1/admin/catalog/control/templates" : "/api/v1/admin/catalog/control/templates/"+item+"/"+suffix
        var components=URLComponents(url:baseURL.appendingNexoPath(route),resolvingAgainstBaseURL:false)!
        if item.isEmpty && !suffix.isEmpty { components.queryItems=[URLQueryItem(name:"after",value:suffix)] }
        guard let url=components.url else { throw AdminCatalogAdoptionError.invalidProposal }
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod=body==nil ? "GET" : "POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organization)==frozen else { throw AdminCatalogAdoptionError.contextChanged };throw AdminCatalogAdoptionError.unavailable }
        guard try context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogAdoptionError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogAdoptionError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogAdoptionError.rejected(http.statusCode) }
        guard data.count<=262144,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true else { throw AdminCatalogAdoptionError.invalidResponse }
        return data
    }
}

// E340 reviewed operational publication
import Foundation

@MainActor final class RemoteAdminCatalogPublicationRepository: AdminCatalogPublicationRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogPublicationError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogPublicationError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogPublicationError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogPublicationProposal) async throws -> AdminCatalogPublicationPreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"publication-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogPublicationPreview.self,from:data) else { throw AdminCatalogPublicationError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogPublicationPreview,key:String) async throws -> AdminCatalogPublicationReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.itemId==itemId else { throw AdminCatalogPublicationError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"publication-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogPublicationReceipt.self,from:data) else { throw AdminCatalogPublicationError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String,suffix:String,body:Data,key:String?) async throws -> Data {
        let frozen=try context(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              AdminCatalogControlWire.id(item),let tokens=try tokenStore.readTokens() else { throw AdminCatalogPublicationError.contextChanged }
        let url=baseURL.appendingNexoPath("/api/v1/admin/catalog/control/items/"+item+"/"+suffix)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organization)==frozen else { throw AdminCatalogPublicationError.contextChanged };throw AdminCatalogPublicationError.unavailable }
        guard try context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogPublicationError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogPublicationError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogPublicationError.rejected(http.statusCode) }
        guard data.count<=65536,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true else { throw AdminCatalogPublicationError.invalidResponse }
        return data
    }
}

// E341 reviewed operational retirement
import Foundation

@MainActor final class RemoteAdminCatalogArchiveRepository: AdminCatalogArchiveRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogArchiveError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogArchiveError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogArchiveError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogArchiveProposal) async throws -> AdminCatalogArchivePreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"archive-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogArchivePreview.self,from:data) else { throw AdminCatalogArchiveError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogArchivePreview,key:String) async throws -> AdminCatalogArchiveReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.itemId==itemId else { throw AdminCatalogArchiveError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"archive-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogArchiveReceipt.self,from:data) else { throw AdminCatalogArchiveError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String,suffix:String,body:Data,key:String?) async throws -> Data {
        let frozen=try context(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              AdminCatalogControlWire.id(item),let tokens=try tokenStore.readTokens() else { throw AdminCatalogArchiveError.contextChanged }
        let url=baseURL.appendingNexoPath("/api/v1/admin/catalog/control/items/"+item+"/"+suffix)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organization)==frozen else { throw AdminCatalogArchiveError.contextChanged };throw AdminCatalogArchiveError.unavailable }
        guard try context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogArchiveError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogArchiveError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogArchiveError.rejected(http.statusCode) }
        guard data.count<=65536,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true else { throw AdminCatalogArchiveError.invalidResponse }
        return data
    }
}

// Canonical category references and tenant usage
import Foundation

@MainActor final class RemoteAdminCatalogCategoryRepository: AdminCatalogCategoryRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogControlError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogControlError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogControlError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func read(organizationId: String,item: String?,query: String,after: String?) async throws -> AdminCatalogCategoryPage {
        let frozen=try context(organizationId:organizationId)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens=try tokenStore.readTokens(), query.count<=128,
              !query.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              item.map(AdminCatalogControlWire.id) ?? true, after.map(AdminCatalogControlWire.id) ?? true else { throw AdminCatalogControlError.invalidResponse }
        let path="/api/v1/admin/catalog/control/categories"+(item.map { "/"+$0 } ?? "")
        guard var url=URLComponents(url:baseURL.appendingNexoPath(path),resolvingAgainstBaseURL:false) else { throw AdminCatalogControlError.invalidResponse }
        if item==nil {
            url.queryItems=[URLQueryItem(name:"q",value:query.trimmingCharacters(in:.whitespacesAndNewlines)),URLQueryItem(name:"limit",value:"25")]
            if let after { url.queryItems?.append(URLQueryItem(name:"after",value:after)) }
        }
        guard let address=url.url else { throw AdminCatalogControlError.invalidResponse }
        var request=URLRequest(url:address,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="GET"; request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organizationId,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        let data: Data; let response: URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organizationId)==frozen else { throw AdminCatalogControlError.contextChanged }; throw AdminCatalogControlError.unavailable }
        guard try context(organizationId:organizationId)==frozen, !Task.isCancelled else { throw AdminCatalogControlError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogControlError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogControlError.rejected(http.statusCode) }
        guard data.count<=2097152, http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true,
              let page=try? JSONDecoder().decode(AdminCatalogCategoryPage.self,from:data) else { throw AdminCatalogControlError.invalidResponse }
        try page.validate(organization:organizationId,item:item,after:after)
        return page
    }
}

// Reviewed category assignment for simple manual items
import Foundation

@MainActor final class RemoteAdminCatalogClassificationRepository: AdminCatalogClassificationRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogClassificationError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogClassificationError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogClassificationError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogClassificationProposal) async throws -> AdminCatalogClassificationPreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"category-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogClassificationPreview.self,from:data) else { throw AdminCatalogClassificationError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogClassificationPreview,key:String) async throws -> AdminCatalogClassificationReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.itemId==itemId else { throw AdminCatalogClassificationError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"category-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogClassificationReceipt.self,from:data) else { throw AdminCatalogClassificationError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String,suffix:String,body:Data,key:String?) async throws -> Data {
        let frozen=try context(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              AdminCatalogControlWire.id(item),let tokens=try tokenStore.readTokens() else { throw AdminCatalogClassificationError.contextChanged }
        let url=baseURL.appendingNexoPath("/api/v1/admin/catalog/control/items/"+item+"/"+suffix)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="POST";request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organization)==frozen else { throw AdminCatalogClassificationError.contextChanged };throw AdminCatalogClassificationError.unavailable }
        guard try context(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogClassificationError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogClassificationError.invalidResponse }
        guard http.statusCode==200 else {
            if let problem=CatalogCategoryConflict.parse(http,data) { throw AdminCatalogClassificationError.conflict(problem) }
            throw AdminCatalogClassificationError.rejected(http.statusCode)
        }
        guard data.count<=262144,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true else { throw AdminCatalogClassificationError.invalidResponse }
        return data
    }
}

// Canonical quantity definitions and product packaging consultation
import Foundation

@MainActor final class RemoteAdminCatalogQuantityRepository: AdminCatalogQuantityRepository {
    private let baseURL: URL
    private let tokenStore: AuthTokenStorage
    private let organizationStore: OrganizationSelectionStoring
    private let session: URLSession
    init(baseURL: URL,tokenStore: AuthTokenStorage,organizationStore: OrganizationSelectionStoring,protocolClasses: [AnyClass]?=nil) {
        self.baseURL=baseURL; self.tokenStore=tokenStore; self.organizationStore=organizationStore
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil; config.httpCookieStorage=nil; config.urlCredentialStorage=nil
        config.httpShouldSetCookies=false; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest=20; config.timeoutIntervalForResource=30
        if let protocolClasses { config.protocolClasses=protocolClasses }
        session=URLSession(configuration:config)
    }
    deinit { session.invalidateAndCancel() }
    func context(organizationId: String) throws -> String {
        guard let tokens=try tokenStore.readTokens() else { throw AdminCatalogControlError.contextChanged }
        let user: String?=tokens.userId; let sessionId: String?=tokens.sessionId
        guard let user, let sessionId else { throw AdminCatalogControlError.contextChanged }
        do { try APICommandContext(organizationId:organizationId,userId:user,sessionId:sessionId).validate(tokens:tokens,organizationId:organizationStore.selectedOrganizationId) }
        catch { throw AdminCatalogControlError.contextChanged }
        return organizationId+"|"+user+"|"+sessionId
    }
    func read(organizationId: String,mode: AdminCatalogQuantityMode,query: String,after: String?) async throws -> AdminCatalogQuantityPage {
        let frozen=try context(organizationId:organizationId)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              let tokens=try tokenStore.readTokens(), query.count<=128,
              !query.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains),
              after.map(AdminCatalogQuantityWire.uuid) ?? true else { throw AdminCatalogControlError.invalidResponse }
        try mode.validate()
        guard !mode.isDetail || (query.isEmpty && after==nil) else { throw AdminCatalogControlError.invalidResponse }
        let path=mode.path
        guard var url=URLComponents(url:baseURL.appendingNexoPath(path),resolvingAgainstBaseURL:false) else { throw AdminCatalogControlError.invalidResponse }
        if !mode.isDetail {
            url.queryItems=[URLQueryItem(name:"q",value:query.trimmingCharacters(in:.whitespacesAndNewlines)),URLQueryItem(name:"limit",value:"25")]
            if let after { url.queryItems?.append(URLQueryItem(name:"after",value:after)) }
            if let count=mode.packageCount { url.queryItems?.append(URLQueryItem(name:"packageCount",value:String(count))) }
        }
        guard let address=url.url else { throw AdminCatalogControlError.invalidResponse }
        var request=URLRequest(url:address,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod="GET"; request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organizationId,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        let data: Data; let response: URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try context(organizationId:organizationId)==frozen else { throw AdminCatalogControlError.contextChanged }; throw AdminCatalogControlError.unavailable }
        guard try context(organizationId:organizationId)==frozen, !Task.isCancelled else { throw AdminCatalogControlError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogControlError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogControlError.rejected(http.statusCode) }
        guard data.count<=2097152, http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true,
              let page=try? JSONDecoder().decode(AdminCatalogQuantityPage.self,from:data) else { throw AdminCatalogControlError.invalidResponse }
        try page.validate(organization:organizationId,mode:mode,after:after)
        return page
    }
}

// E390 shares the selected account, transport and redirect policy with the catalogue reader.
extension RemoteAdminCatalogControlRepository: AdminCatalogSubmissionRepository {
    func submissionContext(organizationId: String) throws -> String {
        do { return try context(organizationId: organizationId) }
        catch { throw AdminCatalogSubmissionError.contextChanged }
    }

    func submissionAccess(organizationId: String) async throws -> Bool {
        let data = try await send(organization: organizationId, item: nil,
                                  suffix: "discovery-submission-access", body: nil, key: nil)
        let access = try JSONDecoder().decode(AdminCatalogSubmissionAccess.self, from: data)
        return try access.checked(for: organizationId)
    }

    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogSubmissionProposal) async throws -> AdminCatalogSubmissionPreview {
        try proposal.validate()
        let data=try await send(organization:organizationId,item:item.id,suffix:"discovery-submission-previews",body:JSONEncoder().encode(proposal),key:nil)
        guard let value=try? JSONDecoder().decode(AdminCatalogSubmissionPreview.self,from:data) else { throw AdminCatalogSubmissionError.invalidResponse }
        try value.validate(organization:organizationId,item:item,proposal:proposal);return value
    }
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogSubmissionPreview,key:String) async throws -> AdminCatalogSubmissionReceipt {
        guard AdminCatalogPriceWire.uuid(key),preview.organizationId==organizationId,preview.candidate.itemId==itemId else { throw AdminCatalogSubmissionError.invalidProposal }
        let body=try JSONSerialization.data(withJSONObject:["previewId":preview.previewId,"previewHash":preview.previewHash])
        let data=try await send(organization:organizationId,item:itemId,suffix:"discovery-submission-confirmations",body:body,key:key)
        guard let value=try? JSONDecoder().decode(AdminCatalogSubmissionReceipt.self,from:data) else { throw AdminCatalogSubmissionError.invalidResponse }
        try value.validate(organization:organizationId,preview:preview,key:key);return value
    }
    private func send(organization:String,item:String?,suffix:String,body:Data?,key:String?) async throws -> Data {
        let frozen=try submissionContext(organizationId:organization)
        guard let parts=URLComponents(url:baseURL,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              parts.scheme=="https" || (parts.scheme=="http" && ["localhost","127.0.0.1","::1","[::1]"].contains(parts.host ?? "")),
              item.map(AdminCatalogControlWire.id) ?? true,let tokens=try tokenStore.readTokens() else { throw AdminCatalogSubmissionError.contextChanged }
        let url=baseURL.appendingNexoPath("/api/v1/admin/catalog/control/"+(item.map { "items/"+$0+"/" } ?? "")+suffix)
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody=body;request.httpShouldHandleCookies=false
        request.setValue("Bearer "+tokens.accessToken,forHTTPHeaderField:"Authorization")
        request.setValue(organization,forHTTPHeaderField:"X-Organization-Id")
        request.setValue("application/json",forHTTPHeaderField:"Accept");request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("no-store",forHTTPHeaderField:"Cache-Control")
        if let key { request.setValue(key,forHTTPHeaderField:"Idempotency-Key") }
        let data:Data;let response:URLResponse
        do { (data,response)=try await session.data(for:request,delegate:APICommandRedirectPolicy()) }
        catch { guard try submissionContext(organizationId:organization)==frozen else { throw AdminCatalogSubmissionError.contextChanged };throw AdminCatalogSubmissionError.unavailable }
        guard try submissionContext(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogSubmissionError.contextChanged }
        guard let http=response as? HTTPURLResponse else { throw AdminCatalogSubmissionError.invalidResponse }
        guard http.statusCode==200 else { throw AdminCatalogSubmissionError.rejected(http.statusCode) }
        guard data.count<=65536,http.mimeType=="application/json",http.value(forHTTPHeaderField:"Cache-Control")?.lowercased().contains("no-store")==true else { throw AdminCatalogSubmissionError.invalidResponse }
        return data
    }
}

// E391 reuses the authenticated session and redirect policy of the selected catalogue.
extension RemoteAdminCatalogControlRepository: AdminCatalogModerationRepository {
    func moderation(org: String, item: AdminCatalogControlItem) async throws -> CatalogModerationState {
        let data = try await send(organization: org, item: item.id, suffix: "discovery-moderation", body: nil, key: nil)
        let state = try JSONDecoder().decode(CatalogModerationState.self, from: data)
        try state.validate(org: org, item: item)
        return state
    }

    func previewDecision(org: String, item: AdminCatalogControlItem, state: CatalogModerationState,
                         proposal: CatalogModerationProposal) async throws -> CatalogModerationPreview {
        try state.validate(org: org, item: item)
        try proposal.validate(state: state)
        let data = try await send(organization: org, item: item.id, suffix: "discovery-moderation-previews",
                                  body: JSONEncoder().encode(proposal), key: nil)
        let preview = try JSONDecoder().decode(CatalogModerationPreview.self, from: data)
        try preview.validate(org: org, item: item, state: state, proposal: proposal)
        return preview
    }

    func confirmDecision(org: String, preview: CatalogModerationPreview, key: String) async throws -> CatalogModerationReceipt {
        guard preview.organizationId == org, !preview.decided, AdminCatalogPriceWire.uuid(key),
              AdminCatalogPriceWire.uuid(preview.previewId), AdminCatalogPriceWire.hash(preview.previewHash),
              !preview.candidate.visible, !preview.candidate.searchable
        else { throw AdminCatalogSubmissionError.invalidProposal }
        let command = ["previewId": preview.previewId, "previewHash": preview.previewHash]
        let data = try await send(organization: org, item: preview.candidate.itemId, suffix: "discovery-moderation-confirmations",
                                  body: JSONEncoder().encode(command), key: key)
        let receipt = try JSONDecoder().decode(CatalogModerationReceipt.self, from: data)
        try receipt.validate(org: org, preview: preview, key: key)
        return receipt
    }
}

// E392 reuses the authenticated session and redirect policy of the selected catalogue.
extension RemoteAdminCatalogControlRepository: AdminCatalogVisibilityRepository {
    func visibility(org: String, item: AdminCatalogControlItem) async throws -> CatalogVisibilityState {
        let data = try await send(organization: org, item: item.id, suffix: "discovery-visibility", body: nil, key: nil)
        let state = try JSONDecoder().decode(CatalogVisibilityState.self, from: data)
        try state.validate(org: org, item: item)
        return state
    }

    func previewVisibility(org: String, item: AdminCatalogControlItem, state: CatalogVisibilityState,
                         proposal: CatalogVisibilityProposal) async throws -> CatalogVisibilityPreview {
        try state.validate(org: org, item: item)
        try proposal.validate(state: state)
        let data = try await send(organization: org, item: item.id, suffix: "discovery-visibility-previews",
                                  body: JSONEncoder().encode(proposal), key: nil)
        let preview = try JSONDecoder().decode(CatalogVisibilityPreview.self, from: data)
        try preview.validate(org: org, item: item, state: state, proposal: proposal)
        return preview
    }

    func confirmVisibility(org: String, preview: CatalogVisibilityPreview, key: String) async throws -> CatalogVisibilityReceipt {
        guard preview.organizationId == org, !preview.applied, AdminCatalogPriceWire.uuid(key),
              AdminCatalogPriceWire.uuid(preview.previewId), AdminCatalogPriceWire.hash(preview.previewHash),
              preview.candidate.visible == (preview.candidate.operation == .publish),
              preview.candidate.visibility == preview.candidate.operation.visibility, !preview.candidate.searchable
        else { throw AdminCatalogSubmissionError.invalidProposal }
        let command = ["previewId": preview.previewId, "previewHash": preview.previewHash]
        let data = try await send(organization: org, item: preview.candidate.itemId, suffix: "discovery-visibility-confirmations",
                                  body: JSONEncoder().encode(command), key: key)
        let receipt = try JSONDecoder().decode(CatalogVisibilityReceipt.self, from: data)
        try receipt.validate(org: org, preview: preview, key: key)
        return receipt
    }
}

extension RemoteAdminCatalogControlRepository: AdminCatalogDiscoveryHistoryRepository {
    func discoveryHistory(org: String, item: AdminCatalogControlItem, after: String?) async throws -> CatalogDiscoveryHistoryPage {
        guard after.map(AdminCatalogPriceWire.hash) ?? true else { throw AdminCatalogSubmissionError.invalidResponse }
        let suffix = "discovery-history" + (after.map { "/" + $0 } ?? "")
        let data = try await send(organization: org, item: item.id, suffix: suffix, body: nil, key: nil)
        let page = try JSONDecoder().decode(CatalogDiscoveryHistoryPage.self, from: data)
        try page.validate(org: org, item: item, after: after)
        return page
    }
}

extension RemoteAdminCatalogControlRepository: AdminCatalogProductReferenceRepository {
    func productReference(organizationId: String, after: String?) async throws -> CatalogProductReferencePage {
        let frozen = try context(organizationId: organizationId)
        guard let origin = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              origin.user == nil, origin.password == nil, origin.query == nil, origin.fragment == nil,
              origin.scheme == "https" || (origin.scheme == "http" && ["localhost","127.0.0.1","::1","[::1]"].contains(origin.host ?? "")),
              let tokens = try tokenStore.readTokens(), after.map(CatalogProductUnit.codeIsValid) ?? true else {
            throw AdminCatalogControlError.invalidResponse
        }
        let path = "/api/v1/admin/catalog/control/product-import-reference"
        guard var parts = URLComponents(url: baseURL.appendingNexoPath(path), resolvingAgainstBaseURL: false) else {
            throw AdminCatalogControlError.invalidResponse
        }
        if let after { parts.queryItems = [URLQueryItem(name: "after", value: after)] }
        guard let url = parts.url else { throw AdminCatalogControlError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(organizationId, forHTTPHeaderField: "X-Organization-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: APICommandRedirectPolicy()) }
        catch {
            guard try context(organizationId: organizationId) == frozen else { throw AdminCatalogControlError.contextChanged }
            throw AdminCatalogControlError.unavailable
        }
        guard try context(organizationId: organizationId) == frozen, !Task.isCancelled else { throw AdminCatalogControlError.contextChanged }
        guard let http = response as? HTTPURLResponse else { throw AdminCatalogControlError.invalidResponse }
        guard http.statusCode == 200 else { throw AdminCatalogControlError.rejected(http.statusCode) }
        let policies = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        guard policies.contains("no-store"), data.count <= 262144, http.mimeType == "application/json",
              let page = try? JSONDecoder().decode(CatalogProductReferencePage.self, from: data) else {
            throw AdminCatalogControlError.invalidResponse
        }
        try page.validate(organization: organizationId, after: after)
        return page
    }
}

extension RemoteAdminCatalogControlRepository: AdminProductImportRepository {
    func importRequest(organization: String, action: CatalogImportRequest, body: [String: String]?, key: String?) async throws -> Data {
        guard (action == .options) == (body == nil), (action == .register || action == .reverse) == (key != nil) else {
            throw AdminCatalogControlError.invalidResponse
        }
        let path = "/api/v1/admin/catalog/control/product-import/" + action.rawValue
        return try await scopedCatalogRequest(organization:organization,path:path,body:body,key:key)
    }
}

extension RemoteAdminCatalogControlRepository: CatalogPolicyRepository {
    func catalogPolicy(_ target: CatalogPolicyTarget, path: CatalogPolicyPath, operation: CatalogPolicyOperation,
                       body: [String:String], key: String?) async throws -> Data {
        guard AdminCatalogControlWire.id(target.id), try context(organizationId:target.organization)==target.session,
              (operation == .confirm)==(key != nil) else { throw AdminCatalogControlError.contextChanged }
        let route="/api/v1/admin/catalog/control/items/"+target.id+"/"+path.rawValue+"-"+operation.rawValue
        return try await scopedCatalogRequest(organization:target.organization,path:route,body:body,key:key)
    }

    private func scopedCatalogRequest(organization: String, path: String, body: [String:String]?, key: String?) async throws -> Data {
        let frozen = try context(organizationId: organization)
        guard let origin = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              origin.user == nil, origin.password == nil, origin.query == nil, origin.fragment == nil,
              origin.scheme == "https" || (origin.scheme == "http" && ["localhost","127.0.0.1","::1","[::1]"].contains(origin.host ?? "")),
              let tokens = try tokenStore.readTokens(),
              key.map({ $0.utf8.count == 36 && AdminCatalogPriceWire.uuid($0) }) ?? true else {
            throw AdminCatalogControlError.invalidResponse
        }
        var request = URLRequest(url: baseURL.appendingNexoPath(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue(organization, forHTTPHeaderField: "X-Organization-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        if let body {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let bytes = try encoder.encode(body)
            guard bytes.count <= 352 * 1024 else { throw CatalogProductFileError.size }
            request.httpBody = bytes
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: APICommandRedirectPolicy()) }
        catch {
            guard try context(organizationId: organization) == frozen else { throw AdminCatalogControlError.contextChanged }
            throw AdminCatalogControlError.unavailable
        }
        guard try context(organizationId: organization) == frozen, !Task.isCancelled else { throw AdminCatalogControlError.contextChanged }
        guard let http = response as? HTTPURLResponse else { throw AdminCatalogControlError.invalidResponse }
        let policies = http.value(forHTTPHeaderField: "Cache-Control")?.lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        guard policies.contains("no-store"), data.count <= 262144, http.mimeType == "application/json" else {
            throw AdminCatalogControlError.invalidResponse
        }
        guard http.statusCode == 200 else { throw AdminCatalogControlError.rejected(http.statusCode) }
        return data
    }
}

extension RemoteAdminCatalogPriceRepository: CatalogPricePlanRepository {
    func plans(_ target: CatalogFuturePriceTarget) async throws -> CatalogPricePlanHistory {
        guard try context(organizationId:target.organization)==target.session else { throw AdminCatalogPriceError.contextChanged }
        let body=try JSONEncoder().encode(["limit":"10"])
        let data=try await send(organization:target.organization,item:target.id,suffix:"future-price-plans",body:body,key:nil)
        let result=try JSONDecoder().decode(CatalogPricePlanHistory.self,from:data)
        try result.validate(target)
        return result
    }
    func perform(_ target: CatalogFuturePriceTarget,command: CatalogPricePlanCommand) async throws -> CatalogPricePlan {
        guard try context(organizationId:target.organization)==target.session,
              command.organization==target.organization, command.item==target.id,
              command.session==target.session, command.membership==target.membership else { throw AdminCatalogPriceError.contextChanged }
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        let data=try await send(organization:target.organization,item:target.id,suffix:command.action.path,
                                body:encoder.encode(command.body),key:command.key)
        let receipt=try JSONDecoder().decode(CatalogPricePlan.self,from:data)
        try command.check(receipt)
        return receipt
    }
}
