//
//  APIClient.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import Combine
import Foundation

extension Notification.Name {
    static let nexoAdminSessionInvalidated = Notification.Name("com.nexo.admin.session.invalidated")
}

protocol APIClient: Sendable {
    func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response
    func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response
}

protocol APIReadContextProviding: Sendable {
    func currentReadContext() throws -> APICommandContext
}

protocol APIInventoryContextProviding: APIReadContextProviding {
    var inventoryServerURL: URL { get }
}

extension APIInventoryContextProviding {
    func inventoryServerIdentifier() throws -> String {
        guard var location = URLComponents(url: inventoryServerURL, resolvingAgainstBaseURL: false),
              let scheme = location.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = location.host?.lowercased(), !host.isEmpty else { throw AppError.invalidURL }
        location.scheme = scheme
        location.host = host
        location.user = nil
        location.password = nil
        location.query = nil
        location.fragment = nil
        guard let server = location.string else { throw AppError.invalidURL }
        return server
    }
}

struct APIDataResponse: Sendable {
    let data: Data
    let statusCode: Int
    let headers: [String: String]

    func headerValue(_ name: String) -> String? {
        if let value = headers[name] { return value }

        let lowercasedName = name.lowercased()
        for (key, value) in headers where key.lowercased() == lowercasedName {
            return value
        }

        return nil
    }
}

protocol APIDataClient: APIClient {
    func sendData(_ endpoint: APIEndpoint) async throws -> APIDataResponse
}

struct EmptyRequestBody: Encodable, Sendable {}

class DefaultAPIClient: APIDataClient, APIInventoryContextProviding, @unchecked Sendable {
    private let environment: AppEnvironment
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let tokenStore: AuthTokenStorage
    private let organizationSelectionStore: OrganizationSelectionStoring
    private let deviceInfoProvider: DeviceInfoProviding
    
    init(
        environment: AppEnvironment,
        session: URLSession = .shared,
        decoder: JSONDecoder = JSONDecoder.nexo,
        encoder: JSONEncoder = JSONEncoder.nexo,
        tokenStore: AuthTokenStorage,
        organizationSelectionStore: OrganizationSelectionStoring,
        tokenRefreshCoordinator _: TokenRefreshCoordinating,
        deviceInfoProvider: DeviceInfoProviding = DefaultDeviceInfoProvider(
            buildInfo: .current(),
            deviceIdentityStore: UserDefaultsDeviceIdentityStore()
        )
    ) {
        self.environment = environment
        self.session = session
        self.decoder = decoder
        self.encoder = encoder
        self.tokenStore = tokenStore
        self.organizationSelectionStore = organizationSelectionStore
        self.deviceInfoProvider = deviceInfoProvider
    }
    
    func send<Response: Decodable & Sendable>(_ endpoint: APIEndpoint) async throws -> Response {
        try await perform(endpoint, body: Optional<EmptyRequestBody>.none)
    }
    
    func send<Body: Encodable & Sendable, Response: Decodable & Sendable>(_ endpoint: APIEndpoint, body: Body) async throws -> Response {
        try await perform(endpoint, body: body)
    }

    func sendData(_ endpoint: APIEndpoint) async throws -> APIDataResponse {
        try await performData(endpoint)
    }

    var inventoryServerURL: URL { environment.baseURL }

    func currentReadContext() throws -> APICommandContext {
        guard let tokens = try tokenStore.readTokens(),
              let organization = organizationSelectionStore.selectedOrganizationId else {
            throw APICommandError.contextChanged
        }
        let context = APICommandContext(organizationId: organization, userId: tokens.userId, sessionId: tokens.sessionId)
        try context.validate(tokens: tokens, organizationId: organization)
        return context
    }

    private func performData(_ endpoint: APIEndpoint) async throws -> APIDataResponse {
        let request = try buildRequest(endpoint, body: Optional<EmptyRequestBody>.none)

        #if DEBUG
        debugPrintRequest(request, path: endpoint.path, includeBody: false)
        #endif

        do {
            let delegate = endpoint.frozenContext == nil ? nil : APICommandRedirectPolicy()
            let (data, response) = try await session.data(for: request, delegate: delegate)
            // A late response from the previous session must not clear or update the new one.
            try validateResponseContext(endpoint)

            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.transport("Respuesta HTTP inválida.")
            }

            #if DEBUG
            debugPrintResponse(data: data, httpResponse: httpResponse, urlRequest: request, path: endpoint.path)
            #endif

            if endpoint.bodylessCommandContext != nil,
               !(200..<300).contains(httpResponse.statusCode), httpResponse.statusCode != 401 {
                throw APICommandError.rejected(httpResponse.statusCode)
            }
            if httpResponse.statusCode == 403, isSupplierDirectory(endpoint.path),
               endpoint.path.hasSuffix("/statement.csv"), decodeAPIError(data).error == "step_up_required" {
                throw AppError.validation("Vuelve a iniciar sesión y descarga el estado de cuenta en los siguientes cinco minutos.")
            }
            try validate(httpResponse: httpResponse, data: data, requiresAuth: endpoint.requiresAuth)

            return APIDataResponse(
                data: data,
                statusCode: httpResponse.statusCode,
                headers: httpResponse.nexoStringHeaders
            )
        } catch let commandError as APICommandError {
            throw commandError
        } catch let importError as CustomerImportFailure {
            throw importError
        } catch let mergeError as CustomerMergeConflict {
            throw mergeError
        } catch let matchError as CustomerMatchRequestError {
            throw matchError
        } catch let appError as AppError {
            throw appError
        } catch {
            if AdminCustomerDirectoryClient.isCustomerRoute(endpoint.path) { throw AppError.transport("Could not connect to the customer directory.") }
            if isWarehouseResource(endpoint.path) { throw AppError.transport("No se recibió la respuesta de bodega.") }
            if isPurchaseRecordRead(endpoint.path) { throw AppError.transport("Could not connect to purchasing.") }
            if isSupplierDirectory(endpoint.path) { throw AppError.transport("No se pudo conectar con el directorio de proveedores.") }
            #if DEBUG
            print("❌ API TRANSPORT ERROR")
            print(error.localizedDescription)
            print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
            #endif

            throw AppError.transport(error.localizedDescription)
        }
    }
    
    private func perform<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ endpoint: APIEndpoint,
        body: Body?
    ) async throws -> Response {
        let request = try buildRequest(endpoint, body: body)
        
        #if DEBUG
        debugPrintRequest(request, path: endpoint.path, includeBody: body != nil)
        #endif
        
        do {
            let delegate = endpoint.frozenContext == nil ? nil : APICommandRedirectPolicy()
            let (data, response) = try await session.data(for: request, delegate: delegate)
            // A late response from the previous session must not clear or update the new one.
            try validateResponseContext(endpoint)
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw AppError.transport("Respuesta HTTP inválida.")
            }
            
            #if DEBUG
            debugPrintResponse(data: data, httpResponse: httpResponse, urlRequest: request, path: endpoint.path)
            #endif
            
            if endpoint.bodylessCommandContext != nil,
               !(200..<300).contains(httpResponse.statusCode), httpResponse.statusCode != 401 {
                throw APICommandError.rejected(httpResponse.statusCode)
            }
            if endpoint.warehouseCommandContext != nil, [400,409].contains(httpResponse.statusCode) {
                throw httpResponse.statusCode == 409 ? WarehouseCommandFailure.conflict : WarehouseCommandFailure.invalid
            }
            if endpoint.customerImportContext != nil, [400,409,413].contains(httpResponse.statusCode) {
                let code = httpResponse.statusCode == 413 ? "CUSTOMER_IMPORT_SIZE" : (decodeAPIError(data).error ?? "")
                if code == "CUSTOMER_IMPORT_BUSY" { throw CustomerImportFailure.busy }
                throw CustomerImportFailure.rejected(code)
            }
            if endpoint.customerMatchContext != nil, [400,409].contains(httpResponse.statusCode) {
                if httpResponse.statusCode == 409 && decodeAPIError(data).error == "CUSTOMER_MATCH_RETRY" {
                    throw AppError.transport("The review is busy. Retry the same decision.")
                }
                if endpoint.path == AdminCustomerDirectoryClient.mergePath {
                    throw CustomerMergeConflict(rawValue:decodeAPIError(data).error ?? "") ?? .other
                }
                throw CustomerMatchRequestError.rejected(httpResponse.statusCode)
            }
            if endpoint.supplierChangeContext != nil, [400,409].contains(httpResponse.statusCode) {
                if let code = decodeAPIError(data).error, let failure = SupplierLinkFailure(rawValue: code) { throw failure }
                switch decodeAPIError(data).error {
                case "SUPPLIER_MATCH_RETRY": throw AppError.transport("La revisión sigue en curso. Reintenta la misma decisión.")
                case "SUPPLIER_MATCH_CHANGED", "SUPPLIER_MATCH_ALREADY_REVIEWED", "SUPPLIER_MATCH_KEY_REUSED": throw SupplierMatchFailure.changed
                case "SUPPLIER_MATCH_INPUT_INVALID": throw SupplierMatchFailure.invalid
                case "SUPPLIER_PROFILE_VERSION_CHANGED", "SUPPLIER_PROFILE_REVIEW_CHANGED", "SUPPLIER_PROFILE_KEY_REUSED": throw SupplierEditError.stale
                case "SUPPLIER_PROFILE_SHARED_PARTY": throw SupplierEditError.shared
                case "SUPPLIER_PROFILE_CONTACT_REVIEW": throw SupplierEditError.contacts
                case "SUPPLIER_PROFILE_CATEGORY_REMOVAL": throw SupplierEditError.categories
                case "SUPPLIER_PROFILE_INPUT_INVALID": throw SupplierEditError.invalid
                case "SUPPLIER_PROFILE_UNCHANGED": throw SupplierEditError.unchanged
                case "SUPPLIER_TERMS_VERSION_CHANGED": throw AdminSupplierTermsError.outdated
                case "SUPPLIER_TERMS_UNCHANGED": throw AdminSupplierTermsError.unchanged
                case "SUPPLIER_TERMS_KEY_REUSED": throw AdminSupplierTermsError.keyReused
                case "SUPPLIER_TERMS_INPUT_INVALID": throw AdminSupplierTermsError.invalidInput
                case "SUPPLIER_STATUS_VERSION_CHANGED": throw AdminSupplierStatusError.outdated
                case "SUPPLIER_STATUS_UNCHANGED": throw AdminSupplierStatusError.unchanged
                case "SUPPLIER_STATUS_KEY_REUSED": throw AdminSupplierStatusError.keyReused
                case "SUPPLIER_STATUS_INPUT_INVALID": throw AdminSupplierStatusError.invalidInput
                default: break
                }
            }
            if isSupplierDirectory(endpoint.path), endpoint.method == .post, [400, 409].contains(httpResponse.statusCode) {
                switch decodeAPIError(data).error {
                case "SUPPLIER_NAME_REVIEW_REQUIRED": throw AdminSupplierRegistrationError.nameReview
                case "SUPPLIER_IDENTITY_REVIEW": throw AdminSupplierRegistrationError.identityConflict
                case "SUPPLIER_REGISTRATION_REVIEW_REQUIRED": throw AdminSupplierRegistrationError.manualReview
                case "SUPPLIER_KEY_REUSED": throw AdminSupplierRegistrationError.keyReused
                case "SUPPLIER_DRAFT_INVALID": throw AdminSupplierRegistrationError.invalidDraft
                default: break
                }
            }
            try validate(httpResponse: httpResponse, data: data, requiresAuth: endpoint.requiresAuth)
            
            if Response.self == EmptyResponse.self {
                return EmptyResponse() as! Response
            }
            
            do {
                return try decoder.decode(Response.self, from: data)
            } catch {
                if isWarehouseResource(endpoint.path) { throw AppError.decoding("No se pudo verificar la respuesta de bodega.") }
                if AdminCustomerDirectoryClient.isCustomerRoute(endpoint.path) { throw AppError.decoding("Could not read the customer directory.") }
                if isPurchaseRecordRead(endpoint.path) { throw AppError.decoding("Could not read the purchase record.") }
                if isSupplierDirectory(endpoint.path) {
                    throw AppError.decoding("No se pudo leer la respuesta de proveedores.")
                }
                if request.url?.lastPathComponent == "tracked-units" {
                    throw AppError.decoding("No se pudo leer la respuesta de unidades identificadas.")
                }
                #if DEBUG
                print("❌ DECODING ERROR")
                print(error)
                print("EXPECTED RESPONSE TYPE:", Response.self)
                if String(data: data, encoding: .utf8) != nil {
                    print("RAW BODY:")
                    print(debugBodyString(from: data))
                } else {
                    print("RAW BODY: <\(data.count) bytes>")
                }
                print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
                #endif
                
                throw AppError.decoding(error.localizedDescription)
            }
        } catch let warehouseError as WarehouseCommandFailure {
            throw warehouseError
        } catch let linkError as SupplierLinkFailure {
            throw linkError
        } catch let matchError as SupplierMatchFailure {
            throw matchError
        } catch let editError as SupplierEditError {
            throw editError
        } catch let termsError as AdminSupplierTermsError {
            throw termsError
        } catch let statusError as AdminSupplierStatusError {
            throw statusError
        } catch let supplierError as AdminSupplierRegistrationError {
            throw supplierError
        } catch let commandError as APICommandError {
            throw commandError
        } catch let importError as CustomerImportFailure {
            throw importError
        } catch let mergeError as CustomerMergeConflict {
            throw mergeError
        } catch let matchError as CustomerMatchRequestError {
            throw matchError
        } catch let appError as AppError {
            throw appError
        } catch {
            if AdminCustomerDirectoryClient.isCustomerRoute(endpoint.path) { throw AppError.transport("Could not connect to the customer directory.") }
            if isWarehouseResource(endpoint.path) { throw AppError.transport("No se recibió la respuesta de bodega.") }
            if isPurchaseRecordRead(endpoint.path) { throw AppError.transport("Could not connect to purchasing.") }
            if isSupplierDirectory(endpoint.path) { throw AppError.transport("No se pudo conectar con el directorio de proveedores.") }
            #if DEBUG
            print("❌ API TRANSPORT ERROR")
            print(error.localizedDescription)
            print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
            #endif
            
            throw AppError.transport(error.localizedDescription)
        }
    }
    
    private func validateResponseContext(_ endpoint: APIEndpoint) throws {
        if let context = endpoint.frozenContext {
            try context.validate(tokens: tokenStore.readTokens(), organizationId: organizationSelectionStore.selectedOrganizationId)
        }
    }

    private func buildRequest<Body: Encodable>(_ endpoint: APIEndpoint, body: Body?) throws -> URLRequest {
        let requestTokens: SessionTokens?
        if endpoint.requiresAuth {
            requestTokens = try tokenStore.readTokens()
        } else {
            requestTokens = nil
        }
        let selectedOrganization = organizationSelectionStore.selectedOrganizationId
        if isWarehouseRead(endpoint.path) && !AdminWarehouseAccessClient.accepts(endpoint, hasBody: body != nil, matching: endpoint.path) {
            throw APICommandError.invalidRequest
        }
        if AdminWarehouseCommandRoute.contains(endpoint.path) || endpoint.warehouseCommandContext != nil {
            guard AdminWarehouseCommandRoute.contains(endpoint.path), let origin = endpoint.warehouseCommandContext,
                  endpoint.method == .post, body != nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.queryItems.isEmpty, endpoint.headers.isEmpty, endpoint.branchId == nil, endpoint.catalogRevision == nil,
                  endpoint.readContext == nil, endpoint.bodylessCommandContext == nil, endpoint.inventoryAdjustmentContext == nil,
                  endpoint.customerImportContext == nil, endpoint.customerMatchContext == nil, endpoint.supplierChangeContext == nil,
                  endpoint.supplierRegistrationContext == nil else { throw APICommandError.invalidRequest }
            if AdminWarehouseCommandRoute.isPreview(endpoint.path) {
                guard endpoint.idempotencyKey == nil else { throw APICommandError.invalidRequest }
            } else {
                guard let key = endpoint.idempotencyKey, UUID(uuidString:key)?.uuidString.lowercased() == key else {
                    throw APICommandError.invalidRequest
                }
            }
            try origin.validate(tokens:requestTokens,organizationId:selectedOrganization)
        }
        if endpoint.path == AdminCustomerDirectoryClient.orderLimitPath {
            guard endpoint.requiresAuth, endpoint.requiresOrganization, endpoint.branchId == nil, endpoint.headers.isEmpty else {
                throw APICommandError.invalidRequest
            }
            switch endpoint.method {
            case .get:
                let q = endpoint.queryItems
                guard body == nil, endpoint.readContext != nil, endpoint.customerMatchContext == nil, endpoint.idempotencyKey == nil,
                      q.map(\.name) == ["customer","currency"], q[0].value.map(AdminCustomerDirectoryClient.validRef) == true,
                      q[1].value.map(CustomerCreditReview.currencyCode) == true else { throw APICommandError.invalidRequest }
            case .post:
                guard body != nil, endpoint.customerMatchContext != nil else { throw APICommandError.invalidRequest }
            default: throw APICommandError.invalidRequest
            }
        }
        if [AdminCustomerDirectoryClient.salesOrdersPath,AdminCustomerDirectoryClient.salesLinesPath,AdminCustomerDirectoryClient.salesEvidencePath,AdminCustomerDirectoryClient.salesShipmentsPath,AdminCustomerDirectoryClient.shipmentProofPath].contains(endpoint.path) {
            let lines=endpoint.path != AdminCustomerDirectoryClient.salesOrdersPath
            let parameters=endpoint.queryItems
            let names=parameters.map(\.name)
            let shipment=[AdminCustomerDirectoryClient.salesShipmentsPath,AdminCustomerDirectoryClient.shipmentProofPath].contains(endpoint.path)
            let required=shipment ? ["customer","order","version","line","lineVersion"] : (lines ? ["customer","order","version"] : ["customer"])
            guard endpoint.method == .get, body==nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.readContext != nil, endpoint.customerMatchContext==nil, endpoint.branchId==nil,
                  endpoint.headers.isEmpty, endpoint.idempotencyKey==nil,
                  names==required || names==required+[lines ? "after" : "before"],
                  parameters.first?.value.map(AdminCustomerDirectoryClient.validRef)==true
            else { throw APICommandError.invalidRequest }
            for field in parameters where ["version","lineVersion"].contains(field.name) {
                guard let raw=field.value, let version=Int64(raw), version>0, String(version)==raw else {
                    throw APICommandError.invalidRequest
                }
            }
            for parameter in parameters where ["before","after","order","line"].contains(parameter.name) {
                guard let raw=parameter.value, UUID(uuidString:raw)?.uuidString.lowercased()==raw else {
                    throw APICommandError.invalidRequest
                }
            }
        }
        if [AdminCustomerDirectoryClient.orderCreditPath,AdminCustomerDirectoryClient.limitHistoryPath,AdminCustomerDirectoryClient.termsHistoryPath].contains(endpoint.path) {
            let params = endpoint.queryItems
            let hasCurrency = endpoint.path == AdminCustomerDirectoryClient.limitHistoryPath
            let hasSection = endpoint.path == AdminCustomerDirectoryClient.termsHistoryPath
            let baseNames = ["customer"] + (hasCurrency ? ["currency"] : hasSection ? ["section"] : [])
            let names = params.map(\.name)
            guard endpoint.method == .get, body == nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.readContext != nil, endpoint.branchId == nil, endpoint.headers.isEmpty, endpoint.idempotencyKey == nil,
                  names == baseNames || names == baseNames + ["before"],
                  params.first?.value.map(AdminCustomerDirectoryClient.validRef) == true else { throw APICommandError.invalidRequest }
            if hasCurrency, params[1].value.map(CustomerCreditReview.currencyCode) != true { throw APICommandError.invalidRequest }
            if hasSection, params[1].value.flatMap(PaymentTermsHistorySection.init(rawValue:)) == nil { throw APICommandError.invalidRequest }
            if names.last == "before" {
                guard let value = params.last?.value, UUID(uuidString: value)?.uuidString.lowercased() == value
                else { throw APICommandError.invalidRequest }
            }
        }
        if [AdminCustomerDirectoryClient.statusPath,AdminCustomerDirectoryClient.detailsPath,AdminCustomerDirectoryClient.creditPath,AdminCustomerDirectoryClient.orderTermsPath].contains(endpoint.path) {
            switch endpoint.method {
            case .get:
                guard endpoint.readContext != nil, endpoint.idempotencyKey == nil, endpoint.headers.isEmpty,
                      endpoint.branchId == nil, endpoint.queryItems.count == 1, endpoint.queryItems.first?.name == "customer",
                      endpoint.path != AdminCustomerDirectoryClient.orderTermsPath || endpoint.queryItems.first?.value.map(AdminCustomerDirectoryClient.validRef) == true
                else { throw APICommandError.invalidRequest }
            case .post:
                guard endpoint.path != AdminCustomerDirectoryClient.creditPath, endpoint.customerMatchContext != nil else { throw APICommandError.invalidRequest }
            default: throw APICommandError.invalidRequest
            }
        }
        if let context = endpoint.customerImportContext {
            let preview = [AdminCustomerDirectoryClient.importPreviewPath,AdminCustomerDirectoryClient.reversalPreviewPath].contains(endpoint.path)
            let command = [AdminCustomerDirectoryClient.importRegisterPath,AdminCustomerDirectoryClient.reverseImportPath].contains(endpoint.path)
            guard (preview || command), endpoint.method == .post, body != nil,
                  endpoint.requiresAuth, endpoint.requiresOrganization, endpoint.headers.isEmpty, endpoint.queryItems.isEmpty,
                  endpoint.branchId == nil, endpoint.catalogRevision == nil, endpoint.readContext == nil, endpoint.bodylessCommandContext == nil,
                  endpoint.customerMatchContext == nil, endpoint.inventoryAdjustmentContext == nil, endpoint.supplierRegistrationContext == nil,
                  endpoint.supplierChangeContext == nil, preview ? endpoint.idempotencyKey == nil : endpoint.idempotencyKey.flatMap(UUID.init(uuidString:)) != nil
            else { throw APICommandError.invalidRequest }
            try context.validate(tokens:requestTokens,organizationId:selectedOrganization)
        }
        let salesAction=AdminCustomerDirectoryClient.salesActionPaths.contains(endpoint.path)
        let salesPreview=salesAction && endpoint.path.hasSuffix("/preview")
        if salesAction {
            guard endpoint.customerMatchContext != nil, endpoint.customerImportContext == nil,
                  endpoint.warehouseCommandContext == nil else { throw APICommandError.invalidRequest }
            if let key=endpoint.idempotencyKey, UUID(uuidString:key)?.uuidString.lowercased() != key {
                throw APICommandError.invalidRequest
            }
        }
        if let context = endpoint.customerMatchContext {
            guard salesAction || [AdminCustomerDirectoryClient.separatePath,AdminCustomerDirectoryClient.mergePath,AdminCustomerDirectoryClient.statusPath,AdminCustomerDirectoryClient.detailsPath,AdminCustomerDirectoryClient.orderLimitPath,AdminCustomerDirectoryClient.orderTermsPath].contains(endpoint.path), endpoint.method == .post, body != nil,
                  endpoint.requiresAuth, endpoint.requiresOrganization, endpoint.headers.isEmpty, endpoint.queryItems.isEmpty,
                  endpoint.branchId == nil, endpoint.catalogRevision == nil, endpoint.readContext == nil,
                  endpoint.inventoryAdjustmentContext == nil, endpoint.supplierRegistrationContext == nil,
                  endpoint.supplierChangeContext == nil, endpoint.bodylessCommandContext == nil,
                  salesPreview ? endpoint.idempotencyKey == nil : endpoint.idempotencyKey.flatMap(UUID.init(uuidString:)) != nil
            else { throw APICommandError.invalidRequest }
            try context.validate(tokens:requestTokens,organizationId:selectedOrganization)
        }
        if let context = endpoint.supplierChangeContext {
            let preview = endpoint.path.hasSuffix("/preview")
            let root = #"^/api/v1/admin/procurement/suppliers/sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}"#
            let write = endpoint.method == .put && endpoint.path.range(of: root + #"\z"#, options: .regularExpression) != nil
            let pattern = root + #"/((status|payment-terms)(/preview)?|profile/preview|matches/keep-separate|matches/link(/preview)?)\z"#
            let change = endpoint.method == .post && endpoint.path.range(of: pattern, options: .regularExpression) != nil
            guard write || change, body != nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.warehouseCommandContext == nil, endpoint.customerImportContext == nil, endpoint.customerMatchContext == nil,
                  endpoint.queryItems.isEmpty, endpoint.headers.isEmpty, endpoint.branchId == nil, endpoint.catalogRevision == nil,
                  endpoint.readContext == nil, endpoint.bodylessCommandContext == nil, endpoint.inventoryAdjustmentContext == nil,
                  endpoint.supplierRegistrationContext == nil,
                  preview ? endpoint.idempotencyKey == nil : endpoint.idempotencyKey.flatMap(UUID.init(uuidString:)) != nil
            else { throw APICommandError.invalidRequest }
            try context.validate(tokens: requestTokens, organizationId: selectedOrganization)
        }
        if let context = endpoint.supplierRegistrationContext {
            let base = AdminProcurementRoutes.suppliers
            let preview = endpoint.path == base + "/preview"
            let review = endpoint.headers["X-Supplier-Review"]
            let validHeaders = endpoint.headers.isEmpty || (endpoint.headers.count == 1 && review?.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil)
            guard endpoint.method == .post, body != nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.queryItems.isEmpty, endpoint.branchId == nil, endpoint.catalogRevision == nil,
                  endpoint.readContext == nil, endpoint.bodylessCommandContext == nil, endpoint.inventoryAdjustmentContext == nil,
                  preview || endpoint.path == base, validHeaders,
                  preview ? (endpoint.idempotencyKey == nil && review == nil) : (endpoint.idempotencyKey.flatMap(UUID.init(uuidString:)) != nil)
            else { throw APICommandError.invalidRequest }
            try context.validate(tokens: requestTokens, organizationId: selectedOrganization)
        }
        if let context = endpoint.inventoryAdjustmentContext {
            let parts = endpoint.path.split(separator: "/")
            guard endpoint.method == .post, body != nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.readContext == nil, endpoint.bodylessCommandContext == nil, endpoint.headers.isEmpty,
                  endpoint.queryItems.isEmpty, endpoint.branchId == nil, endpoint.catalogRevision == nil,
                  parts.count == 7, Array(parts.prefix(5)) == ["api", "v1", "business", "inventory", "balances"],
                  UUID(uuidString: String(parts[5])) != nil, parts[6] == "adjustments",
                  endpoint.idempotencyKey.flatMap(UUID.init(uuidString:)) != nil else { throw APICommandError.invalidRequest }
            try context.validate(tokens: requestTokens, organizationId: selectedOrganization)
        }
        if let context = endpoint.readContext {
            guard endpoint.method == .get, body == nil, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.bodylessCommandContext == nil else { throw APICommandError.invalidRequest }
            try context.validate(tokens: requestTokens, organizationId: selectedOrganization)
        }
        if let context = endpoint.bodylessCommandContext {
            try context.validate(tokens: requestTokens, organizationId: selectedOrganization)
            let allowedHeaders: Set<String> = AdminPeriodicCommand.allowedHeaders(path: endpoint.path) ?? ["if-match", "x-reason-code"]
            guard body == nil, endpoint.method == .post, endpoint.requiresAuth, endpoint.requiresOrganization,
                  endpoint.queryItems.isEmpty, endpoint.branchId == nil, endpoint.catalogRevision == nil,
                  endpoint.headers.keys.allSatisfy({ allowedHeaders.contains($0.lowercased()) }),
                  endpoint.headers.count == allowedHeaders.count else { throw APICommandError.invalidRequest }
        }
        let resolvedPath: String
        if endpoint.requiresOrganization,
           endpoint.path.contains("{organizationId}"),
           let organizationId = organizationSelectionStore.selectedOrganizationId?.trimmingCharacters(in: .whitespacesAndNewlines),
           !organizationId.isEmpty {
            resolvedPath = endpoint.path.replacingOccurrences(of: "{organizationId}", with: organizationId)
        } else {
            resolvedPath = endpoint.path
        }

        guard var components = URLComponents(url: environment.baseURL.appendingNexoPath(resolvedPath), resolvingAgainstBaseURL: false) else {
            throw AppError.invalidURL
        }
        
        if !endpoint.queryItems.isEmpty {
            components.queryItems = endpoint.queryItems
            if isWarehouseRead(endpoint.path) || endpoint.path == AdminWarehouseHandlingClient.teamPath || isSupplierDirectory(endpoint.path) || isPurchaseRecordRead(endpoint.path) || AdminCustomerDirectoryClient.isCustomerRoute(endpoint.path) {
                components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            }
        }
        
        guard let url = components.url else {
            throw AppError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if endpoint.bodylessCommandContext == nil && endpoint.readContext == nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        if endpoint.warehouseCommandContext != nil || endpoint.inventoryAdjustmentContext != nil || endpoint.supplierRegistrationContext != nil ||
            endpoint.supplierChangeContext != nil || endpoint.customerMatchContext != nil || endpoint.customerImportContext != nil {
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        request.setValue("NexoAdminIOS", forHTTPHeaderField: APIRequestHeaders.clientApp)
        request.setValue(deviceInfoProvider.deviceId, forHTTPHeaderField: APIRequestHeaders.deviceId)
        request.setValue(deviceInfoProvider.appType, forHTTPHeaderField: APIRequestHeaders.appType)
        request.setValue(deviceInfoProvider.appVersion, forHTTPHeaderField: APIRequestHeaders.appVersion)
        request.setValue(endpoint.correlationId ?? UUID().uuidString.lowercased(), forHTTPHeaderField: APIRequestHeaders.correlationId)
        
        endpoint.headers.forEach { key, value in
            request.setValue(value, forHTTPHeaderField: key)
        }
        
        if endpoint.requiresAuth, let accessToken = requestTokens?.accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        
        if endpoint.requiresOrganization, let organizationId = selectedOrganization {
            request.setValue(organizationId, forHTTPHeaderField: APIRequestHeaders.organizationId)
        }
        
        if let branchId = endpoint.branchId?.trimmingCharacters(in: .whitespacesAndNewlines), !branchId.isEmpty {
            request.setValue(branchId, forHTTPHeaderField: APIRequestHeaders.branchId)
        }
        
        if let idempotencyKey = endpoint.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !idempotencyKey.isEmpty {
            request.setValue(idempotencyKey, forHTTPHeaderField: APIRequestHeaders.idempotencyKey)
        }
        
        if let catalogRevision = endpoint.catalogRevision?.trimmingCharacters(in: .whitespacesAndNewlines), !catalogRevision.isEmpty {
            request.setValue(catalogRevision, forHTTPHeaderField: APIRequestHeaders.catalogRevision)
        }
        
        if let body {
            request.httpBody = try encoder.encode(body)
        }
        
        try validateResponseContext(endpoint)
        return request
    }
    
    private func validate(
        httpResponse: HTTPURLResponse,
        data: Data,
        requiresAuth: Bool
    ) throws {
        switch httpResponse.statusCode {
        case 200..<300:
            return
        case 400:
            throw AppError.validation(decodeAPIError(data).bestMessage)
        case 401:
            if requiresAuth {
                try? tokenStore.clearTokens()
                organizationSelectionStore.clearSelectedOrganization()
                Task { @MainActor in
                    NotificationCenter.default.post(name: .nexoAdminSessionInvalidated, object: nil)
                }
                throw AppError.unauthorized
            }
            throw AppError.invalidCredentials
        case 403:
            let apiError = decodeAPIError(data)
            if isActiveSessionLimit(apiError.error) {
                throw AppError.maxSessionsReached(activeSessionLimitMessage)
            }
            throw AppError.forbidden
        case 404:
            throw AppError.notFound
        case 409:
            let apiError = decodeAPIError(data)
            if isActiveSessionLimit(apiError.error) {
                throw AppError.maxSessionsReached(activeSessionLimitMessage)
            }
            throw AppError.validation(apiError.bestMessage)
        case 422:
            throw AppError.validation(decodeAPIError(data).bestMessage)
        case 423:
            let apiError = decodeAPIError(data)
            if apiError.error == "account_locked_too_many_attempts" {
                throw AppError.accountLocked(apiError.bestMessage)
            }
            throw AppError.validation(apiError.bestMessage)
        case 500..<600:
            throw AppError.server(decodeAPIError(data).bestMessage)
        default:
            throw AppError.unknown(decodeAPIError(data).bestMessage)
        }
    }
    
    private var activeSessionLimitMessage: String {
        "Alcanzaste el límite de cinco sesiones activas. Puedes cerrar las anteriores y continuar de forma segura."
    }

    private func isActiveSessionLimit(_ code: String?) -> Bool {
        switch code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "ACTIVE_SESSION_LIMIT_REACHED", "MAX_SESSIONS_REACHED":
            return true
        default:
            return false
        }
    }

    private func decodeAPIError(_ data: Data) -> APIErrorResponse {
        (try? decoder.decode(APIErrorResponse.self, from: data))
        ?? APIErrorResponse(error: nil, message: String(data: data, encoding: .utf8), details: nil)
    }
    
    private func isWarehouseRead(_ path: String) -> Bool {
        path == AdminWarehouseAccessClient.path || path == AdminWarehousePhysicalClient.readPath ||
            path == WarehousePhysicalReader.assignedPath || path == WarehousePhysicalReader.operationsPath ||
            path == AdminWarehouseDirectoryClient.assignedPath
    }

    private func isWarehouseResource(_ path: String) -> Bool {
        AdminWarehouseCommandRoute.contains(path) || isWarehouseRead(path)
    }

    private func isPurchaseRecordRead(_ path: String) -> Bool {
        let roots = [AdminProcurementRoutes.purchaseOrders, AdminProcurementRoutes.purchaseReceipts, AdminProcurementRoutes.supplierDocuments, AdminProcurementRoutes.payables, AdminProcurementRoutes.supplierPayments]
        return roots.contains(where: { path == $0 || path.hasPrefix($0 + "/") })
    }

    private func isSupplierDirectory(_ path: String) -> Bool {
        let base = "/api/v1/admin/procurement/suppliers"
        return path == base || path.hasPrefix(base + "/")
    }

    #if DEBUG
    private func debugPrintRequest(_ request: URLRequest, path: String, includeBody: Bool) {
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
        print("➡️ API REQUEST")
        print("METHOD:", request.httpMethod ?? "")
        if path == AdminWarehouseHandlingClient.teamPath || isWarehouseResource(path) || isPurchaseRecordRead(path) || AdminCustomerDirectoryClient.isCustomerRoute(path) { return }
        if isSupplierDirectory(path) {
            print("Recurso: proveedores")
            return
        }
        print("URL:", request.url?.absoluteString ?? "")
        print("HEADERS:")
        
        request.allHTTPHeaderFields?
            .sorted { $0.key < $1.key }
            .forEach { key, value in
                print("  \(key): \(redactedHeaderValue(key: key, value: value))")
            }
        
        if includeBody, let body = request.httpBody {
            print("BODY:")
            print(debugBodyString(from: body))
        }
        
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
    }
    
    private func debugPrintResponse(data: Data, httpResponse: HTTPURLResponse, urlRequest: URLRequest, path: String) {
        print("⬅️ API RESPONSE")
        print("STATUS:", httpResponse.statusCode)
        if path == AdminWarehouseHandlingClient.teamPath || isWarehouseResource(path) || isPurchaseRecordRead(path) || AdminCustomerDirectoryClient.isCustomerRoute(path) { return }
        if isSupplierDirectory(path) {
            print("Recurso: proveedores", "BYTES:", data.count)
            return
        }
        print("URL:", urlRequest.url?.absoluteString ?? "")
        
        if let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") {
            print("CONTENT-TYPE:", contentType)
        }
        
        if urlRequest.url?.lastPathComponent == "tracked-units" {
            print("BYTES:", data.count)
        } else if data.isEmpty {
            print("BODY: <empty>")
        } else if String(data: data, encoding: .utf8) != nil {
            print("BODY:")
            print(debugBodyString(from: data))
        } else {
            print("BYTES:", data.count)
        }
        
        print("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
    }
    
    private func redactedHeaderValue(key: String, value: String) -> String {
        let normalizedKey = key.lowercased()
        
        if normalizedKey == "authorization" {
            return value.lowercased().hasPrefix("bearer ")
                ? "Bearer <redacted>"
                : "<redacted>"
        }
        
        if normalizedKey == "cookie"
            || normalizedKey == "set-cookie"
            || normalizedKey.contains("api-key")
            || normalizedKey.contains("apikey") {
            return "<redacted>"
        }
        
        return value
    }
    
    private func debugBodyString(from data: Data) -> String {
        guard !data.isEmpty else {
            return "<empty>"
        }
        
        guard let jsonObject = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return "<non-JSON body redacted: \(data.count) bytes>"
        }
        
        let redactedObject = redactSensitiveValues(in: jsonObject)
        
        if JSONSerialization.isValidJSONObject(redactedObject),
           let prettyData = try? JSONSerialization.data(
            withJSONObject: redactedObject,
            options: [.prettyPrinted, .sortedKeys]
           ),
           let prettyString = String(data: prettyData, encoding: .utf8) {
            return prettyString
        }
        
        return "<JSON body redacted: \(data.count) bytes>"
    }
    
    private func redactSensitiveValues(in object: Any) -> Any {
        switch object {
        case let dictionary as [String: Any]:
            return dictionary.reduce(into: [String: Any]()) { result, entry in
                if isSensitiveJSONKey(entry.key) {
                    result[entry.key] = "<redacted>"
                } else {
                    result[entry.key] = redactSensitiveValues(in: entry.value)
                }
            }
            
        case let array as [Any]:
            return array.map { redactSensitiveValues(in: $0) }
            
        default:
            return object
        }
    }
    
    private func isSensitiveJSONKey(_ key: String) -> Bool {
        let normalizedKey = key.lowercased()
        
        return normalizedKey == "password"
            || normalizedKey == "newpassword"
            || normalizedKey == "oldpassword"
            || normalizedKey == "currentpassword"
            || normalizedKey == "token"
            || normalizedKey == "accesstoken"
            || normalizedKey == "refreshtoken"
            || normalizedKey == "secret"
            || normalizedKey == "clientsecret"
            || normalizedKey == "apikey"
            || normalizedKey == "api_key"
            || normalizedKey == "authorization"
            || normalizedKey == "filebase64"
            || normalizedKey == "contentbase64"
            || normalizedKey == "certificate"
            || normalizedKey == "cert"
            || normalizedKey == "keystore"
            || normalizedKey == "privatekey"
            || normalizedKey.contains("password")
            || normalizedKey.contains("token")
            || normalizedKey.contains("secret")
            || normalizedKey.contains("base64")
            || normalizedKey.contains("certificate")
            || normalizedKey.contains("keystore")
            || normalizedKey.contains("privatekey")
            || normalizedKey.contains("p12")
            || normalizedKey.contains("pfx")
    }
    #endif
}

struct EmptyResponse: Decodable, Sendable {}

private extension HTTPURLResponse {
    var nexoStringHeaders: [String: String] {
        allHeaderFields.reduce(into: [String: String]()) { result, entry in
            guard let value = entry.value as? String else { return }
            result[String(describing: entry.key)] = value
        }
    }
}

extension URLSession: @unchecked Sendable {}

extension JSONDecoder {
    static var nexo: JSONDecoder {
        JSONDecoder()
    }
}

extension JSONEncoder {
    static var nexo: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
