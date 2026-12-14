import Foundation

/// Reads the supplier directory under the session and organization that initiated the request.
struct AdminSupplierDirectoryClient: Sendable {
    private struct SupplierImportReversalEnvelope: Decodable, Sendable {
        struct Profile: Decodable, Sendable { let id: String; let status: String; let version: Int64 }
        let data: Profile
        let meta: SupplierImportReversalDecision
    }
    let apiClient: any APIClient

    func context() throws -> APICommandContext? {
        try (apiClient as? APIReadContextProviding)?.currentReadContext()
    }

    func list(_ request: AdminSupplierListRequestDTO) async throws -> AdminSupplierListResponseDTO {
        var items = [URLQueryItem(name: "limit", value: String(request.limit))]
        for (key, value) in [("query", request.query), ("status", request.status), ("category", request.category), ("cursor", request.cursor)] {
            if let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty {
                items.append(URLQueryItem(name: key, value: cleaned))
            }
        }
        let page: AdminSupplierListResponseDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.suppliers, items: items)
        guard page.suppliers.count <= request.limit, Set(page.suppliers.map(\.id)).count == page.suppliers.count,
              page.hasMore == (page.nextCursor != nil),
              !page.hasMore || (page.suppliers.count == request.limit && page.nextCursor?.isEmpty == false && page.nextCursor != request.cursor)
        else { throw AppError.decoding("La página de proveedores recibida es inconsistente.") }
        return page
    }

    func detail(id: String) async throws -> AdminSupplierEnvelopeDTO {
        let result: AdminSupplierEnvelopeDTO = try await apiClient.adminProcurementRead(path: AdminProcurementRoutes.supplier(id), items: [])
        guard result.data.id == id else { throw AppError.decoding("La ficha recibida corresponde a otro proveedor.") }
        return result
    }

    func review(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext? = nil) async throws -> AdminSupplierRegistrationReview {
        let result: AdminSupplierRegistrationReview = try await post(input, preview: true, key: nil, review: nil, expectedOrigin: origin)
        try result.validate()
        return result
    }

    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision {
        let path = AdminProcurementRoutes.supplierStatus(request.supplierId)
        let result: SupplierImportReversalDecision
        switch operation {
        case .preview:
            result = try await profileRequest(id: request.supplierId, path: path, input: request, origin: origin, key: nil)
        case .apply:
            let envelope: SupplierImportReversalEnvelope = try await profileRequest(id: request.supplierId, path: path,
                input: request, origin: origin, key: request.registrationId.uuidString.lowercased())
            guard envelope.data.id == request.supplierId, envelope.data.version >= 2,
                  envelope.data.version == 2 ? envelope.data.status == "INACTIVE" : envelope.meta.idempotencyReplayed == true
            else { throw AdminSupplierRegistrationError.invalidResponse }
            result = envelope.meta
        }
        try result.validate(request, operation: operation)
        return result
    }

    func registerImportRow(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> SupplierImportReceipt {
        guard let source = input.importSource else { throw AdminSupplierRegistrationError.invalidDraft }
        let envelope = try await create(input, key: source.commandKey, review: nil, origin: origin)
        guard let id = envelope.meta.requestId.flatMap(UUID.init(uuidString:)) else { throw AdminSupplierRegistrationError.invalidResponse }
        return .init(supplierId: envelope.data.id, requestId: id)
    }

    func create(_ input: AdminSupplierWriteRequestDTO, key: String, review: String?, origin: APICommandContext? = nil) async throws -> AdminSupplierEnvelopeDTO {
        let result: AdminSupplierEnvelopeDTO = try await post(input, preview: false, key: key, review: review, expectedOrigin: origin)
        guard result.data.id.hasPrefix("sup_"), result.data.version >= 1,
              result.meta.requestId.flatMap(UUID.init(uuidString:)) != nil, result.meta.idempotencyReplayed != nil
        else { throw AdminSupplierRegistrationError.invalidResponse }
        return result
    }

    private func post<Response: Decodable & Sendable>(_ input: AdminSupplierWriteRequestDTO, preview: Bool,
                                                       key: String?, review: String?, expectedOrigin: APICommandContext? = nil) async throws -> Response {
        try Task.checkCancellation()
        guard let origin = try context(), expectedOrigin == nil || origin == expectedOrigin else { throw APICommandError.contextChanged }
        let path = AdminProcurementRoutes.suppliers + (preview ? "/preview" : "")
        var endpoint = APIEndpoint(path: path, method: .post, requiresOrganization: true, idempotencyKey: key)
        endpoint.supplierRegistrationContext = origin
        if let review { endpoint.headers["X-Supplier-Review"] = review }
        let result: Response = try await apiClient.send(endpoint, body: input)
        guard try context() == origin else { throw APICommandError.contextChanged }
        return result
    }

    func previewStatus(id: String, input: AdminSupplierStatusRequestDTO) async throws -> AdminSupplierStatusReview {
        let review: AdminSupplierStatusReview = try await profileRequest(id: id, path: AdminProcurementRoutes.supplierStatus(id), input: input, origin: input.origin, key: nil)
        guard review.supplierId == id, review.expectedVersion == input.expectedVersion, review.status == input.status,
              AdminSupplierStatus(rawValue: review.previousStatus) != nil, review.previousStatus != input.status
        else { throw AdminSupplierStatusError.invalidResponse }
        return review
    }

    func changeStatus(id: String, input: AdminSupplierStatusRequestDTO, key: String) async throws -> AdminSupplierEnvelopeDTO {
        let result: AdminSupplierEnvelopeDTO = try await profileRequest(id: id, path: AdminProcurementRoutes.supplierStatus(id), input: input, origin: input.origin, key: key)
        guard result.data.id == id, input.expectedVersion >= 1, input.expectedVersion < Int64.max,
              let version = result.meta.appliedVersion, version == input.expectedVersion + 1,
              result.meta.appliedStatus == input.status, result.data.version >= version,
              result.meta.requestId.flatMap(UUID.init(uuidString:)) != nil, let replay = result.meta.idempotencyReplayed,
              result.data.version == version ? result.data.status == input.status : replay
        else { throw AdminSupplierStatusError.invalidResponse }
        return result
    }

    func supplierLinks(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierLinkPage {
        guard SupplierMatchSummary.validID(id), cursor == nil || cursor.flatMap(SupplierMatchPage.after) != nil
        else { throw SupplierMatchFailure.invalid }
        try Task.checkCancellation()
        guard try context() == origin else { throw APICommandError.contextChanged }
        var items = [URLQueryItem(name: "limit", value: String(SupplierMatchPage.limit))]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        var endpoint = APIEndpoint(path: AdminProcurementRoutes.supplier(id) + "/links", method: .get,
                                   queryItems: items, requiresOrganization: true)
        endpoint.readContext = origin
        let page: SupplierLinkPage = try await apiClient.send(endpoint)
        try Task.checkCancellation()
        guard try context() == origin else { throw APICommandError.contextChanged }
        try page.verify(id: id, cursor: cursor)
        return page
    }

    func previewLink(id: String, request: SupplierLinkRequest, origin: APICommandContext) async throws -> SupplierLinkPreview {
        guard SupplierMatchSummary.validID(id), id != request.candidate, request.confirmation == nil, request.impactToken == nil
        else { throw SupplierMatchFailure.invalid }
        let plan: SupplierLinkPreview = try await profileRequest(id: id,
            path: AdminProcurementRoutes.supplier(id) + "/matches/link", input: request, origin: origin, key: nil)
        guard plan.source.id == id, plan.primary.id == request.candidate, !plan.movesReferences,
              plan.reviewToken == request.reviewToken else { throw SupplierMatchFailure.invalid }
        return plan
    }

    func confirmLink(id: String, request: SupplierLinkRequest, key: UUID, origin: APICommandContext) async throws -> SupplierLinkReceipt {
        guard SupplierMatchSummary.validID(id), id != request.candidate, request.confirmation == "SAME_SUPPLIER_VERIFIED",
              request.impactToken != nil else { throw SupplierMatchFailure.invalid }
        let receipt: SupplierLinkReceipt = try await profileRequest(id: id,
            path: AdminProcurementRoutes.supplier(id) + "/matches/link", input: request, origin: origin,
            key: key.uuidString.lowercased())
        try receipt.verify(id: id, command: request)
        return receipt
    }

    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage {
        guard SupplierMatchSummary.validID(id), cursor == nil || cursor.flatMap(SupplierMatchPage.after) != nil
        else { throw SupplierMatchFailure.invalid }
        try Task.checkCancellation()
        guard try context() == origin else { throw APICommandError.contextChanged }
        var items = [URLQueryItem(name: "limit", value: String(SupplierMatchPage.limit))]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        var endpoint = APIEndpoint(path: AdminProcurementRoutes.supplier(id) + "/matches", method: .get,
                                   queryItems: items, requiresOrganization: true)
        endpoint.readContext = origin
        let page: SupplierMatchPage = try await apiClient.send(endpoint)
        try Task.checkCancellation()
        guard try context() == origin else { throw APICommandError.contextChanged }
        try page.verify(id: id, cursor: cursor)
        return page
    }

    func keepSeparate(id: String, command: SupplierSeparation, key: UUID, origin: APICommandContext) async throws -> SupplierSeparationReceipt {
        guard SupplierMatchSummary.validID(id), command.candidate != id else { throw SupplierMatchFailure.invalid }
        let result: SupplierSeparationReceipt = try await profileRequest(id: id,
            path: AdminProcurementRoutes.supplier(id) + "/matches/keep-separate", input: command, origin: origin,
            key: key.uuidString.lowercased())
        try result.verify(id: id, command: command)
        return result
    }

    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview {
        guard draft.reviewToken == nil else { throw SupplierEditError.invalid }
        let review: AdminSupplierProfileReview = try await profileRequest(id: draft.id,
            path: AdminProcurementRoutes.supplier(draft.id) + "/profile", input: draft, origin: origin, key: nil)
        try review.verify(draft)
        return review
    }

    func updateProfile(_ draft: AdminSupplierProfileDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO {
        guard let token = draft.reviewToken, token.utf8.count == 64,
              token.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil, UUID(uuidString: key) != nil
        else { throw SupplierEditError.locked }
        let result: AdminSupplierEnvelopeDTO = try await profileRequest(id: draft.id,
            path: AdminProcurementRoutes.supplier(draft.id), input: draft, origin: origin, key: key)
        guard result.meta.appliedVersion == draft.version + 1, result.meta.reviewToken == token else { throw SupplierEditError.receipt }
        try draft.verify(result.toDomain())
        return result
    }

    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview {
        let result: AdminSupplierTermsReview = try await profileRequest(id: id, path: AdminProcurementRoutes.supplierTerms(id),
            input: draft, origin: origin, key: nil)
        guard result.matches(id: id, draft: draft) else { throw AdminSupplierTermsError.invalidResponse }
        return result
    }

    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO {
        let result: AdminSupplierEnvelopeDTO = try await profileRequest(id: id, path: AdminProcurementRoutes.supplierTerms(id),
            input: draft, origin: origin, key: key)
        guard result.data.id == id, draft.expectedVersion > 0, draft.expectedVersion < Int64.max,
              let applied = result.meta.appliedVersion, applied == draft.expectedVersion + 1,
              result.meta.appliedTerms == draft.terms, result.meta.requestId.flatMap(UUID.init(uuidString:)) != nil,
              let replay = result.meta.idempotencyReplayed, result.data.version >= applied else { throw AdminSupplierTermsError.invalidResponse }
        let terms = result.data.paymentTerms
        if result.data.version == applied {
            guard terms.mode == draft.terms.mode.rawValue, terms.netDays == draft.terms.netDays, terms.label == draft.terms.label
            else { throw AdminSupplierTermsError.invalidResponse }
        } else if !replay { throw AdminSupplierTermsError.invalidResponse }
        return result
    }

    private func profileRequest<Body: Encodable & Sendable, Response: Decodable & Sendable>(id: String, path: String, input: Body, origin: APICommandContext?, key: String?) async throws -> Response {
        try Task.checkCancellation()
        guard id.range(of: #"^sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}$"#, options: .regularExpression) != nil,
              let current = try context(), origin == nil || current == origin else { throw APICommandError.contextChanged }
        var endpoint = APIEndpoint(path: path + (key == nil ? "/preview" : ""),
                                   method: key != nil && path == AdminProcurementRoutes.supplier(id) ? .put : .post,
                                   requiresOrganization: true, idempotencyKey: key)
        endpoint.supplierChangeContext = current
        let result: Response = try await apiClient.send(endpoint, body: input)
        try Task.checkCancellation()
        guard try context() == current else { throw APICommandError.contextChanged }
        return result
    }

}
