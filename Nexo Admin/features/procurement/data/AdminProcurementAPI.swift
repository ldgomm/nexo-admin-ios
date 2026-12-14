//
//  AdminProcurementAPI.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N — Admin procurement read/control, supplier statement and canonical CSV exports.
//

import Foundation

enum AdminProcurementRoutes {
    static let reportCatalog = "/api/v1/admin/procurement/reports"
    static let financeFacts = "/api/v1/admin/procurement/finance-facts"
    static let financeFactsV1ReplayReadiness = "/api/v1/admin/procurement/finance-facts/v1/readiness"
    static let accountingCompleteness = "/api/v1/admin/procurement/accounting-completeness"
    static let suppliers = "/api/v1/admin/procurement/suppliers"
    static let purchaseOrders = "/api/v1/admin/procurement/purchase-orders"
    static let purchaseReceipts = "/api/v1/admin/procurement/purchase-receipts"
    static let supplierDocuments = "/api/v1/admin/procurement/supplier-documents"
    static let payables = "/api/v1/admin/procurement/payables"
    static let payableAging = "\(payables)/aging"
    static let supplierPayments = "/api/v1/admin/procurement/supplier-payments"

    static func report(_ reportType: String) -> String {
        "/api/v1/admin/procurement/reports/\(encodedPathComponent(reportType))"
    }

    static func reportCSV(_ reportType: String) -> String {
        "\(report(reportType))/export.csv"
    }

    static func supplier(_ supplierId: String) -> String {
        "\(suppliers)/\(encodedPathComponent(supplierId))"
    }

    static func supplierTerms(_ supplierId: String) -> String {
        supplier(supplierId) + "/payment-terms"
    }

    static func supplierStatus(_ supplierId: String) -> String {
        "\(supplier(supplierId))/status"
    }

    static func supplierStatement(_ supplierId: String) -> String {
        "\(supplier(supplierId))/statement"
    }

    static func supplierStatementCSV(_ supplierId: String) -> String {
        "\(supplier(supplierId))/statement.csv"
    }

    static func purchaseOrder(_ orderId: String) -> String {
        "\(purchaseOrders)/\(encodedPathComponent(orderId))"
    }

    static func purchaseReceipt(_ receiptId: String) -> String {
        "\(purchaseReceipts)/\(encodedPathComponent(receiptId))"
    }

    static func purchaseReceiptInventoryEffects(_ receiptId: String) -> String {
        "\(purchaseReceipt(receiptId))/inventory-effects"
    }

    static func supplierDocument(_ documentId: String) -> String {
        "\(supplierDocuments)/\(encodedPathComponent(documentId))"
    }

    static func payable(_ payableId: String) -> String {
        "\(payables)/\(encodedPathComponent(payableId))"
    }

    static func supplierPayment(_ paymentId: String) -> String {
        "\(supplierPayments)/\(encodedPathComponent(paymentId))"
    }

    static func voidSupplierPayment(_ paymentId: String) -> String {
        "\(supplierPayment(paymentId))/void"
    }

    private static func encodedPathComponent(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathComponentAllowed) ?? value
    }

    private static let pathComponentAllowed: CharacterSet = {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return allowed
    }()
}

protocol AdminProcurementAPI: AdminSupplierContextProviding, SupplierMatchSource {
    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview
    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO

    func getReportCatalog() async throws -> AdminProcurementReportCatalogDTO
    func getSupplierStatement(
        _ request: AdminSupplierStatementRequestDTO
    ) async throws -> AdminSupplierStatementResponseDTO
    func downloadSupplierStatementCSV(
        _ request: AdminSupplierStatementRequestDTO
    ) async throws -> APIDataResponse
    func downloadOperationalReportCSV(
        _ request: AdminProcurementOperationalExportRequestDTO
    ) async throws -> APIDataResponse
    func getOpenOverduePayables(currency: String, branchId: String?) async throws -> AdminProcurementOperationalHealthDTO
    func getFinanceFacts(currency: String, branchId: String?) async throws -> AdminProcurementFinanceHealthDTO
    func getFinanceSourceFactReplayReadiness(
        currency: String,
        branchId: String?
    ) async throws -> AdminProcurementFinanceSourceFactReplayReadinessDTO
    func getAccountingCompletenessMatrix(
        currency: String
    ) async throws -> AdminProcurementAccountingCompletenessMatrixDTO
    func listSuppliers(_ request: AdminSupplierListRequestDTO) async throws -> AdminSupplierListResponseDTO
    func getSupplier(id: String) async throws -> AdminSupplierEnvelopeDTO
    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO) async throws -> AdminSupplierRegistrationReview
    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview
    func registerImportRow(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> SupplierImportReceipt
    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision
    func createSupplier(_ input: AdminSupplierWriteRequestDTO, idempotencyKey: String, reviewToken: String?) async throws -> AdminSupplierEnvelopeDTO
    func createSupplier(
        _ request: AdminSupplierWriteRequestDTO,
        idempotencyKey: String
    ) async throws -> AdminSupplierEnvelopeDTO
    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview
    func updateSupplier(_ draft: AdminSupplierProfileDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO
    func previewStatus(id: String, request: AdminSupplierStatusRequestDTO) async throws -> AdminSupplierStatusReview
    func changeSupplierStatus(
        id: String,
        request: AdminSupplierStatusRequestDTO,
        idempotencyKey: String
    ) async throws -> AdminSupplierEnvelopeDTO
    func listPurchaseOrders(_ request: AdminPurchaseOrderListRequestDTO) async throws -> AdminPurchaseOrderListResponseDTO
    func getPurchaseOrder(id: String) async throws -> AdminPurchaseOrderEnvelopeDTO
    func listPurchaseReceipts(
        _ request: AdminPurchaseReceiptListRequestDTO
    ) async throws -> AdminPurchaseReceiptListResponseDTO
    func getPurchaseReceipt(id: String) async throws -> AdminPurchaseReceiptEnvelopeDTO
    func getPurchaseReceiptInventoryEffects(
        id: String
    ) async throws -> AdminPurchaseReceiptInventoryEffectsEnvelopeDTO
    func listSupplierDocuments(
        _ request: AdminSupplierDocumentListRequestDTO
    ) async throws -> AdminSupplierDocumentListResponseDTO
    func getSupplierDocument(id: String) async throws -> AdminSupplierDocumentEnvelopeDTO
    func listPayables(_ request: AdminPayableListRequestDTO) async throws -> AdminPayableListResponseDTO
    func getPayable(id: String, asOf: String?) async throws -> AdminPayableEnvelopeDTO
    func getPayableAging(_ request: AdminPayableAgingRequestDTO) async throws -> AdminPayableAgingResponseDTO
    func listSupplierPayments(
        _ request: AdminSupplierPaymentListRequestDTO
    ) async throws -> AdminSupplierPaymentListResponseDTO
    func getSupplierPayment(id: String) async throws -> AdminSupplierPaymentEnvelopeDTO
    func voidSupplierPayment(
        id: String,
        request: AdminSupplierPaymentVoidRequestDTO,
        idempotencyKey: String
    ) async throws -> AdminSupplierPaymentEnvelopeDTO
}

struct RemoteAdminProcurementAPI: AdminProcurementAPI {
    let apiClient: APIClient

    func getReportCatalog() async throws -> AdminProcurementReportCatalogDTO {
        try await apiClient.send(endpoint(path: AdminProcurementRoutes.reportCatalog, method: .get))
    }

    func getSupplierStatement(
        _ request: AdminSupplierStatementRequestDTO
    ) async throws -> AdminSupplierStatementResponseDTO {
        guard request.supplierId.range(of: #"^sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil
        else { throw AppError.validation("Identificador de proveedor no válido.") }
        let result: AdminSupplierStatementResponseDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.supplierStatement(request.supplierId),
            items: supplierStatementQueryItems(request, includePagination: true)
        )
        guard result.supplierId == request.supplierId, result.branchId == request.branchId,
              result.currency == request.currency, result.from == request.from, result.to == request.to,
              request.asOf == nil || result.asOf == request.asOf,
              result.lines.count <= request.limit,
              !result.hasMore || (result.nextCursor != request.cursor && result.lines.count == request.limit)
        else { throw AppError.decoding("El estado de cuenta no corresponde a la consulta.") }
        return result
    }

    func downloadSupplierStatementCSV(
        _ request: AdminSupplierStatementRequestDTO
    ) async throws -> APIDataResponse {
        guard let dataClient = apiClient as? any APIDataClient else {
            throw AppError.transport("El cliente HTTP no soporta descarga de archivos.")
        }
        guard request.supplierId.range(of: #"^sup_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil
        else { throw AppError.validation("Identificador de proveedor no válido.") }
        try Task.checkCancellation()
        let provider = apiClient as? APIReadContextProviding
        var download = endpoint(
            path: AdminProcurementRoutes.supplierStatementCSV(request.supplierId),
            method: .get,
            queryItems: supplierStatementQueryItems(request, includePagination: false)
        )
        download.readContext = try provider?.currentReadContext()
        let response = try await dataClient.sendData(download)
        try Task.checkCancellation()
        guard try provider?.currentReadContext() == download.readContext else { throw APICommandError.contextChanged }
        return response
    }

    func downloadOperationalReportCSV(
        _ request: AdminProcurementOperationalExportRequestDTO
    ) async throws -> APIDataResponse {
        guard let dataClient = apiClient as? any APIDataClient else {
            throw AppError.transport("El cliente HTTP no soporta descarga de archivos.")
        }
        return try await dataClient.sendData(
            endpoint(
                path: AdminProcurementRoutes.reportCSV(request.reportType),
                method: .get,
                queryItems: operationalExportQueryItems(request)
            )
        )
    }

    func getOpenOverduePayables(
        currency: String,
        branchId: String?
    ) async throws -> AdminProcurementOperationalHealthDTO {
        try await apiClient.send(
            endpoint(
                path: AdminProcurementRoutes.report("open_overdue_payables"),
                method: .get,
                queryItems: healthQueryItems(currency: currency, branchId: branchId)
            )
        )
    }

    func getFinanceFacts(
        currency: String,
        branchId: String?
    ) async throws -> AdminProcurementFinanceHealthDTO {
        try await apiClient.send(
            endpoint(
                path: AdminProcurementRoutes.financeFacts,
                method: .get,
                queryItems: healthQueryItems(currency: currency, branchId: branchId)
            )
        )
    }

    func getFinanceSourceFactReplayReadiness(
        currency: String,
        branchId: String?
    ) async throws -> AdminProcurementFinanceSourceFactReplayReadinessDTO {
        try await apiClient.send(
            endpoint(
                path: AdminProcurementRoutes.financeFactsV1ReplayReadiness,
                method: .get,
                queryItems: replayReadinessQueryItems(currency: currency, branchId: branchId)
            )
        )
    }

    func getAccountingCompletenessMatrix(
        currency: String
    ) async throws -> AdminProcurementAccountingCompletenessMatrixDTO {
        try await apiClient.send(
            endpoint(
                path: AdminProcurementRoutes.accountingCompleteness,
                method: .get,
                queryItems: [URLQueryItem(name: "currency", value: currency)]
            )
        )
    }

    private var directory: AdminSupplierDirectoryClient { AdminSupplierDirectoryClient(apiClient: apiClient) }

    func supplierReadContext() throws -> APICommandContext? { try directory.context() }

    func listSuppliers(_ request: AdminSupplierListRequestDTO) async throws -> AdminSupplierListResponseDTO {
        try await directory.list(request)
    }

    func getSupplier(id: String) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.detail(id: id)
    }

    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO) async throws -> AdminSupplierRegistrationReview {
        try await directory.review(input)
    }

    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview {
        try await directory.review(input, origin: origin)
    }

    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision {
        try await directory.importReversal(request, origin: origin, operation: operation)
    }

    func registerImportRow(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> SupplierImportReceipt {
        try await directory.registerImportRow(input, origin: origin)
    }

    func createSupplier(_ request: AdminSupplierWriteRequestDTO, idempotencyKey: String) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.create(request, key: idempotencyKey, review: nil)
    }

    func createSupplier(_ input: AdminSupplierWriteRequestDTO, idempotencyKey: String, reviewToken: String?) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.create(input, key: idempotencyKey, review: reviewToken)
    }

    func supplierLinks(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierLinkPage {
        try await directory.supplierLinks(id: id, cursor: cursor, origin: origin)
    }

    func previewLink(id: String, request: SupplierLinkRequest, origin: APICommandContext) async throws -> SupplierLinkPreview {
        try await directory.previewLink(id: id, request: request, origin: origin)
    }

    func confirmLink(id: String, request: SupplierLinkRequest, key: UUID, origin: APICommandContext) async throws -> SupplierLinkReceipt {
        try await directory.confirmLink(id: id, request: request, key: key, origin: origin)
    }

    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage {
        try await directory.supplierMatches(id: id, cursor: cursor, origin: origin)
    }

    func keepSeparate(id: String, command: SupplierSeparation, key: UUID, origin: APICommandContext) async throws -> SupplierSeparationReceipt {
        try await directory.keepSeparate(id: id, command: command, key: key, origin: origin)
    }

    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview {
        try await directory.reviewProfile(draft, origin: origin)
    }

    func updateSupplier(_ draft: AdminSupplierProfileDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.updateProfile(draft, key: key, origin: origin)
    }

    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview {
        try await directory.reviewTerms(id: id, draft: draft, origin: origin)
    }

    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.applyTerms(id: id, draft: draft, key: key, origin: origin)
    }

    func previewStatus(id: String, request: AdminSupplierStatusRequestDTO) async throws -> AdminSupplierStatusReview {
        try await directory.previewStatus(id: id, input: request)
    }

    func changeSupplierStatus(id: String, request: AdminSupplierStatusRequestDTO, idempotencyKey: String) async throws -> AdminSupplierEnvelopeDTO {
        try await directory.changeStatus(id: id, input: request, key: idempotencyKey)
    }

    func listPurchaseOrders(
        _ request: AdminPurchaseOrderListRequestDTO
    ) async throws -> AdminPurchaseOrderListResponseDTO {
        try await AdminPurchaseOrderClient(apiClient: apiClient).list(request)
    }

    func getPurchaseOrder(id: String) async throws -> AdminPurchaseOrderEnvelopeDTO {
        try await AdminPurchaseOrderClient(apiClient: apiClient).detail(id: id)
    }

    func listPurchaseReceipts(
        _ request: AdminPurchaseReceiptListRequestDTO
    ) async throws -> AdminPurchaseReceiptListResponseDTO {
        try await AdminReceiptTraceClient(apiClient: apiClient).list(request)
    }

    func getPurchaseReceipt(id: String) async throws -> AdminPurchaseReceiptEnvelopeDTO {
        try await AdminReceiptTraceClient(apiClient: apiClient).detail(id)
    }

    func getPurchaseReceiptInventoryEffects(id: String) async throws -> AdminPurchaseReceiptInventoryEffectsEnvelopeDTO {
        try await AdminReceiptTraceClient(apiClient: apiClient).effects(id)
    }

    func listSupplierDocuments(
        _ request: AdminSupplierDocumentListRequestDTO
    ) async throws -> AdminSupplierDocumentListResponseDTO {
        let page: AdminSupplierDocumentListResponseDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.supplierDocuments, items: supplierDocumentQueryItems(request))
        guard page.matches(request) else { throw AppError.decoding("La página no coincide con el filtro de documentos.") }
        return page
    }

    func getSupplierDocument(id: String) async throws -> AdminSupplierDocumentEnvelopeDTO {
        guard id.range(of: #"^sdoc_[A-Za-z0-9][A-Za-z0-9._-]{0,122}\z"#, options: .regularExpression) != nil
        else { throw AppError.validation("Identificador de documento no válido.") }
        let page: AdminSupplierDocumentEnvelopeDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.supplierDocument(id), items: [])
        guard page.data.id == id else { throw AppError.decoding("El documento recibido no corresponde a la consulta.") }
        return page
    }

    func listPayables(_ request: AdminPayableListRequestDTO) async throws -> AdminPayableListResponseDTO {
        let page: AdminPayableListResponseDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.payables, items: payableQueryItems(request))
        guard page.matches(request) else { throw AppError.decoding("La lista de cuentas no coincide con los filtros solicitados.") }
        return page
    }

    func getPayable(id: String, asOf: String?) async throws -> AdminPayableEnvelopeDTO {
        var items: [URLQueryItem] = []
        append(&items, name: "asOf", value: asOf)
        guard id.range(of: #"^pbl_[A-Za-z0-9][A-Za-z0-9._-]{0,123}\z"#, options: .regularExpression) != nil else {
            throw AppError.validation("Identificador de cuenta no válido.")
        }
        let receipt: AdminPayableEnvelopeDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.payable(id), items: items)
        guard receipt.data.id == id, receipt.data.validReceipt(asOf: asOf) else {
            throw AppError.decoding("No se pudo verificar la cuenta y su fecha de corte.")
        }
        return receipt
    }

    func getPayableAging(_ request: AdminPayableAgingRequestDTO) async throws -> AdminPayableAgingResponseDTO {
        let report: AdminPayableAgingResponseDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.payableAging, items: payableAgingQueryItems(request))
        guard report.matches(request) else { throw AppError.decoding("Revisa la moneda y la fecha del informe de vencimientos.") }
        return report
    }

    func listSupplierPayments(
        _ request: AdminSupplierPaymentListRequestDTO
    ) async throws -> AdminSupplierPaymentListResponseDTO {
        let page: AdminSupplierPaymentListResponseDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.supplierPayments, items: supplierPaymentQueryItems(request))
        guard page.matches(request) else { throw AppError.decoding("La lista de pagos no corresponde a los filtros solicitados.") }
        return page
    }

    func getSupplierPayment(id: String) async throws -> AdminSupplierPaymentEnvelopeDTO {
        guard id.range(of: #"^spay_[A-Za-z0-9][A-Za-z0-9._-]{0,121}\z"#, options: .regularExpression) != nil else {
            throw AppError.validation("Identificador de pago no válido.")
        }
        let receipt: AdminSupplierPaymentEnvelopeDTO = try await apiClient.adminProcurementRead(
            path: AdminProcurementRoutes.supplierPayment(id), items: [])
        guard receipt.data.id == id, receipt.data.verifiedRead else {
            throw AppError.decoding("No se pudo verificar el pago y sus aplicaciones.")
        }
        return receipt
    }

    func voidSupplierPayment(
        id: String,
        request: AdminSupplierPaymentVoidRequestDTO,
        idempotencyKey: String
    ) async throws -> AdminSupplierPaymentEnvelopeDTO {
        try await apiClient.send(
            endpoint(path: AdminProcurementRoutes.voidSupplierPayment(id), method: .post)
                .withIdempotencyKey(idempotencyKey),
            body: request
        )
    }

    private func endpoint(
        path: String,
        method: HTTPMethod,
        queryItems: [URLQueryItem] = []
    ) -> APIEndpoint {
        APIEndpoint(
            path: path,
            method: method,
            queryItems: queryItems,
            requiresAuth: true,
            requiresOrganization: true
        )
    }

    private func healthQueryItems(currency: String, branchId: String?) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "currency", value: currency),
            URLQueryItem(name: "limit", value: "1")
        ]
        if let branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines), !branchId.isEmpty {
            items.append(URLQueryItem(name: "branchId", value: branchId))
        }
        return items
    }

    private func replayReadinessQueryItems(currency: String, branchId: String?) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "currency", value: currency)]
        if let branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines), !branchId.isEmpty {
            items.append(URLQueryItem(name: "branchId", value: branchId))
        }
        return items
    }

    private func supplierDocumentQueryItems(_ request: AdminSupplierDocumentListRequestDTO) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(request.limit))]
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "supplierId", value: request.supplierId)
        append(&items, name: "documentType", value: request.documentType)
        append(&items, name: "status", value: request.status)
        append(&items, name: "documentDateFrom", value: request.documentDateFrom)
        append(&items, name: "documentDateTo", value: request.documentDateTo)
        append(&items, name: "dueDateFrom", value: request.dueDateFrom)
        append(&items, name: "dueDateTo", value: request.dueDateTo)
        append(&items, name: "query", value: request.query)
        append(&items, name: "cursor", value: request.cursor)
        return items
    }

    private func payableQueryItems(_ request: AdminPayableListRequestDTO) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(request.limit))]
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "supplierId", value: request.supplierId)
        append(&items, name: "effectiveStatus", value: request.effectiveStatus)
        append(&items, name: "dueFrom", value: request.dueFrom)
        append(&items, name: "dueTo", value: request.dueTo)
        append(&items, name: "currency", value: request.currency)
        append(&items, name: "asOf", value: request.asOf)
        append(&items, name: "cursor", value: request.cursor)
        return items
    }

    private func payableAgingQueryItems(_ request: AdminPayableAgingRequestDTO) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "supplierId", value: request.supplierId)
        append(&items, name: "currency", value: request.currency)
        append(&items, name: "asOf", value: request.asOf)
        return items
    }

    private func supplierPaymentQueryItems(
        _ request: AdminSupplierPaymentListRequestDTO
    ) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(request.limit))]
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "supplierId", value: request.supplierId)
        append(&items, name: "status", value: request.status)
        append(&items, name: "paymentFrom", value: request.paymentFrom)
        append(&items, name: "paymentTo", value: request.paymentTo)
        append(&items, name: "method", value: request.method)
        append(&items, name: "query", value: request.query)
        append(&items, name: "cursor", value: request.cursor)
        return items
    }

    private func supplierStatementQueryItems(
        _ request: AdminSupplierStatementRequestDTO,
        includePagination: Bool
    ) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "currency", value: request.currency)]
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "from", value: request.from)
        append(&items, name: "to", value: request.to)
        append(&items, name: "asOf", value: request.asOf)
        if includePagination {
            items.append(URLQueryItem(name: "limit", value: String(request.limit)))
            append(&items, name: "cursor", value: request.cursor)
        }
        return items
    }

    private func operationalExportQueryItems(
        _ request: AdminProcurementOperationalExportRequestDTO
    ) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "currency", value: request.currency)]
        append(&items, name: "branchId", value: request.branchId)
        append(&items, name: "supplierId", value: request.supplierId)
        append(&items, name: "category", value: request.category)
        append(&items, name: "catalogItemId", value: request.catalogItemId)
        append(&items, name: "paymentMethod", value: request.paymentMethod)
        append(&items, name: "attachmentSourceType", value: request.attachmentSourceType)
        append(&items, name: "from", value: request.from)
        append(&items, name: "to", value: request.to)
        append(&items, name: "asOf", value: request.asOf)
        return items
    }

    private func append(_ items: inout [URLQueryItem], name: String, value: String?) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return
        }
        items.append(URLQueryItem(name: name, value: value))
    }
}

extension AdminProcurementAPI {
    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview {
        throw AdminSupplierTermsError.invalidResponse
    }

    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierEnvelopeDTO {
        throw AdminSupplierTermsError.invalidResponse
    }


    func previewStatus(id: String, request: AdminSupplierStatusRequestDTO) async throws -> AdminSupplierStatusReview {
        throw AdminSupplierStatusError.invalidResponse
    }

    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO) async throws -> AdminSupplierRegistrationReview {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func reviewSupplier(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> AdminSupplierRegistrationReview {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func importReversal(_ request: SupplierImportReversalRequest, origin: APICommandContext, operation: SupplierImportReversalOperation) async throws -> SupplierImportReversalDecision {
        throw AdminSupplierRegistrationError.invalidResponse
    }

    func registerImportRow(_ input: AdminSupplierWriteRequestDTO, origin: APICommandContext) async throws -> SupplierImportReceipt {
        throw AdminSupplierRegistrationError.invalidResponse
    }
    func createSupplier(_ input: AdminSupplierWriteRequestDTO, idempotencyKey: String, reviewToken: String?) async throws -> AdminSupplierEnvelopeDTO {
        guard reviewToken == nil else { throw AdminSupplierRegistrationError.invalidResponse }
        return try await createSupplier(input, idempotencyKey: idempotencyKey)
    }
}
