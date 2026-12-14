//
//  AdminSupplierViewModel.swift
//  Nexo Admin
//
//  Created by José Ruiz on 29/7/26.
//
//  27R.N.2 — Permission-gated supplier master state.
//

import Combine
import Foundation

@MainActor
class AdminSupplierViewModel: ObservableObject {
    @Published var query = ""
    @Published var category = ""
    @Published var statusFilter: AdminSupplierStatusFilter = .all

    @Published private(set) var suppliers: [AdminSupplier] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var isSaving = false
    @Published private(set) var hasMore = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var successMessage: String?

    @Published private(set) var nameReview: AdminSupplierRegistrationReview?
    private var reviewedInput: AdminSupplierWriteInput?
    private var formContext: APICommandContext?
    private var hasFormContext = false

    func supplierImportOrigin() throws -> APICommandContext {
        guard canCreate else { throw AppError.forbidden }
        guard let origin = try repository.supplierReadContext() else { throw APICommandError.contextChanged }
        return origin
    }

    func previewSupplierCSV(_ data: Data, origin: APICommandContext) async throws -> SupplierImportReport {
        let source = repository
        return try await AdminSupplierImportPreview.run(data, origin: origin, permissions: permissions,
            current: { try source.supplierReadContext() },
            review: { try await source.reviewSupplier($0, origin: $1) })
    }

    func registerClearSupplierRows(_ report: SupplierImportReport, origin: APICommandContext) async throws -> SupplierImportReport {
        let source = repository
        let outcome: Result<SupplierImportReport, Error>
        do {
            let registered = try await AdminSupplierImportRegistration.apply(report, origin: origin, permissions: permissions,
                current: { try source.supplierReadContext() }, create: { try await source.registerImportRow($0, origin: $1) },
                review: { try await source.reviewSupplier($0, origin: $1) })
            outcome = .success(registered)
        } catch {
            outcome = .failure(error)
        }
        // A lost reply can follow a committed row, so refresh the directory after either outcome.
        if report.clearCount > 0, canCreate, report.origin == origin {
            await refreshImportDirectory(origin)
        }
        return try outcome.get()
    }

    func previewSupplierImportReversal(_ report: SupplierImportReport, origin: APICommandContext) async throws -> SupplierImportReversalPlan {
        let source = repository
        return try await AdminSupplierImportReversal.preview(report, origin: origin, permissions: permissions,
            current: { try source.supplierReadContext() },
            perform: { try await source.importReversal($0, origin: $1, operation: $2) })
    }

    func reverseSupplierImport(_ plan: SupplierImportReversalPlan, origin: APICommandContext) async throws -> SupplierImportReversalPlan {
        let source = repository
        do {
            let result = try await AdminSupplierImportReversal.apply(plan, origin: origin, permissions: permissions,
                current: { try source.supplierReadContext() },
                perform: { try await source.importReversal($0, origin: $1, operation: $2) })
            await refreshImportDirectory(origin)
            return result
        } catch {
            await refreshImportDirectory(origin)
            throw error
        }
    }

    private func refreshImportDirectory(_ origin: APICommandContext) async {
        if !Task.isCancelled, (try? repository.supplierReadContext()) == origin {
            await refresh()
        } else if directoryContext == origin {
            clearDirectory()
        }
    }

    func beginRegistration() {
        clearMessages()
        discardRegistrationReview()
        do {
            formContext = try repository.supplierReadContext()
            hasFormContext = true
        } catch {
            formContext = nil
            hasFormContext = true
            errorMessage = error.userFriendlyMessage
        }
    }

    func discardRegistrationReview() {
        nameReview = nil
        reviewedInput = nil
    }

    private let repository: any AdminSupplierRepository
    private let permissions: Set<String>
    private var nextCursor: String?
    private var activeQuery: AdminSupplierListQuery?
    private var refreshGeneration = 0
    private var directoryContext: APICommandContext?
    private var seenCursors = Set<String>()
    private var detailGeneration = 0
    private var detailContext: APICommandContext?
    @Published private(set) var detail: AdminSupplier?
    @Published private(set) var detailError: String?

    init(repository: any AdminSupplierRepository, permissions: Set<String>) {
        self.repository = repository
        self.permissions = permissions
    }

    var canView: Bool { AdminSupplierAccess.canView(permissions) }
    var canViewSensitive: Bool { AdminSupplierAccess.canViewSensitive(permissions) }
    var canCreate: Bool { AdminSupplierAccess.canCreate(permissions) }
    var canUpdate: Bool { AdminSupplierAccess.canUpdate(permissions) }
    var canManageStatus: Bool { AdminSupplierAccess.canManageStatus(permissions) }
    var hasActiveFilters: Bool {
        query.trimmedOrNil != nil || category.trimmedOrNil != nil || statusFilter != .all
    }

    func supplier(id: String) -> AdminSupplier? {
        suppliers.first(where: { $0.id == id })
    }

    func loadIfNeeded() async {
        do {
            if !suppliers.isEmpty, try repository.supplierReadContext() == directoryContext { return }
        } catch { clearDirectory() }
        await refresh()
    }

    func refresh() async {
        guard canView else {
            suppliers = []
            hasMore = false
            errorMessage = "Tu usuario no tiene permiso para consultar proveedores."
            return
        }

        refreshGeneration += 1
        let generation = refreshGeneration
        let request = AdminSupplierListQuery(
            query: query.trimmedOrNil,
            status: statusFilter,
            category: category.trimmedOrNil,
            limit: 50,
            cursor: nil
        )

        if activeQuery != request { suppliers = [] }
        isLoadingMore = false
        seenCursors.removeAll()
        nextCursor = nil
        hasMore = false
        activeQuery = nil
        isLoading = true
        errorMessage = nil
        defer {
            if generation == refreshGeneration { isLoading = false }
        }

        do {
            let context = try repository.supplierReadContext()
            if context != directoryContext { clearDirectory() }
            directoryContext = context
            let page = try await repository.listSuppliers(query: request)
            try Task.checkCancellation()
            guard try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
            guard generation == refreshGeneration else { return }
            suppliers = unique(page.suppliers)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
            if let nextCursor { seenCursors.insert(nextCursor) }
            activeQuery = request
        } catch {
            guard generation == refreshGeneration else { return }
            clearDirectory()
            errorMessage = error.userFriendlyMessage
        }
    }

    func loadMoreIfNeeded(current supplier: AdminSupplier) async {
        guard supplier.id == suppliers.last?.id else { return }
        await loadNextPage()
    }

    func loadNextPage() async {
        guard canView, hasMore, !isLoading, !isLoadingMore,
              let cursor = nextCursor?.trimmedOrNil,
              let activeQuery else { return }

        isLoadingMore = true
        errorMessage = nil
        let generation = refreshGeneration
        defer { if generation == refreshGeneration { isLoadingMore = false } }

        do {
            guard try repository.supplierReadContext() == directoryContext else { throw APICommandError.contextChanged }
            let page = try await repository.listSuppliers(
                query: AdminSupplierListQuery(
                    query: activeQuery.query,
                    status: activeQuery.status,
                    category: activeQuery.category,
                    limit: activeQuery.limit,
                    cursor: cursor
                )
            )
            guard generation == refreshGeneration else { return }
            try Task.checkCancellation()
            guard try repository.supplierReadContext() == directoryContext else { throw APICommandError.contextChanged }
            if let next = page.nextCursor, !seenCursors.insert(next).inserted {
                hasMore = false
                nextCursor = nil
                throw AppError.decoding("La consulta devolvió un cursor repetido. Vuelve a cargar los proveedores.")
            }
            suppliers = unique(suppliers + page.suppliers)
            nextCursor = page.nextCursor
            hasMore = page.hasMore && page.nextCursor?.trimmedOrNil != nil
        } catch {
            guard generation == refreshGeneration else { return }
            if invalidatesDirectory(error) { clearDirectory() }
            errorMessage = error.userFriendlyMessage
        }
    }

    private func invalidatesDirectory(_ error: Error) -> Bool {
        if error is APICommandError { return true }
        if let app = error as? AppError, [.unauthorized, .forbidden, .missingSession].contains(app) { return true }
        do { return try repository.supplierReadContext() != directoryContext } catch { return true }
    }

    func matchSession(_ row: AdminSupplier) -> SupplierMatchSession {
        let origin = canView && detail == row && (directoryContext == nil || directoryContext == detailContext)
            ? detailContext : nil
        return SupplierMatchSession(row: row, repository: repository, origin: origin,
                                    sensitive: canViewSensitive && row.sensitiveFieldsAvailable,
                                    fullAccess: permissions.contains("business.full_access"))
    }

    private func clearDirectory() {
        endProfileChange()
        suppliers = []
        activeQuery = nil
        nextCursor = nil
        seenCursors.removeAll()
        hasMore = false
        directoryContext = nil
        detailContext = nil
        detailGeneration += 1
        detail = nil
        detailError = nil
    }

    func loadDetail(id: String) async {
        endProfileChange()
        detailGeneration += 1
        let generation = detailGeneration
        detail = nil
        detailError = nil
        guard canView else { detailError = "Tu usuario no tiene permiso para consultar proveedores."; return }
        do {
            let context = try repository.supplierReadContext()
            if let directoryContext, context != directoryContext { throw APICommandError.contextChanged }
            let value = try await repository.getSupplier(id: id)
            guard generation == detailGeneration else { return }
            try Task.checkCancellation()
            guard try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
            guard value.id == id else { throw AppError.decoding("La ficha recibida corresponde a otro proveedor.") }
            detailContext = context
            detail = value
            if let index = suppliers.firstIndex(where: { $0.id == id }) { suppliers[index] = value }
        } catch {
            guard generation == detailGeneration else { return }
            if invalidatesDirectory(error) { clearDirectory() }
            if error as? AppError == .notFound { suppliers.removeAll { $0.id == id } }
            detailError = error.userFriendlyMessage
        }
    }

    @discardableResult
    func create(_ input: AdminSupplierWriteInput, confirmingName: Bool = false) async -> Bool {
        guard canCreate else {
            errorMessage = "Tu usuario no tiene permiso para crear proveedores."
            return false
        }
        guard input.expectedVersion == nil, input.idempotencyKey.trimmedOrNil != nil else {
            errorMessage = "La solicitud de alta no es válida."
            return false
        }
        if let message = validate(input) { errorMessage = message; return false }
        guard !isSaving else { return false }
        let token = confirmingName && reviewedInput == input ? nameReview?.reviewToken : nil
        if confirmingName && token == nil {
            discardRegistrationReview()
            errorMessage = "Los datos cambiaron. Revisa de nuevo antes de crear el proveedor."
            return false
        }
        isSaving = true
        errorMessage = nil
        successMessage = nil
        defer { isSaving = false }
        do {
            let context = try repository.supplierReadContext()
            if hasFormContext && formContext != context { throw APICommandError.contextChanged }
            if !hasFormContext { formContext = context; hasFormContext = true }
            do {
                let saved = try await repository.createSupplier(input, reviewToken: token)
                guard try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
                discardRegistrationReview()
                // Keep an active filtered or paginated result in the order returned by the server.
                if activeQuery != nil { await refresh() } else { upsert(saved.supplier) }
                guard try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
                successMessage = saved.idempotencyReplayed == true
                    ? "La operación ya había sido aplicada. Se recuperó el mismo proveedor."
                    : "Proveedor creado y auditado."
                return true
            } catch AdminSupplierRegistrationError.nameReview {
                discardRegistrationReview()
                let review = try await repository.reviewSupplier(input)
                guard try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
                try review.validate()
                switch review.decision {
                case .reviewName: reviewedInput = input; nameReview = review
                case .identityConflict: errorMessage = AdminSupplierRegistrationError.identityConflict.errorDescription
                case .clear: errorMessage = "Las coincidencias cambiaron. Puedes volver a intentar el alta."
                }
                return false
            }
        } catch {
            if invalidatesDirectory(error) { clearDirectory() }
            // A network failure may follow a committed create. Keep the same operation key for the retry.
            if error is AdminSupplierRegistrationError || error is APICommandError { discardRegistrationReview() }
            errorMessage = error.userFriendlyMessage
            return false
        }
    }

    @Published private(set) var profileReview: AdminSupplierProfileReview?
    private var reviewedProfile: (draft: AdminSupplierProfileDraft, approval: SupplierEditApproval)?
    private var profileOrigin: APICommandContext?
    private var profileGeneration = 0

    func beginProfileChange() {
        endProfileChange()
        clearMessages()
        guard canUpdate, detail?.sensitiveFieldsAvailable == true, let context = detailContext,
              (try? repository.supplierReadContext()) == context,
              directoryContext == nil || directoryContext == context else {
            errorMessage = SupplierEditError.locked.errorDescription
            return
        }
        profileOrigin = context
    }

    func discardProfileReview() {
        profileGeneration += 1
        profileReview = nil
        reviewedProfile = nil
    }

    func endProfileChange() {
        discardProfileReview()
        profileOrigin = nil
    }

    private func profileContext(_ row: AdminSupplier) throws -> APICommandContext {
        guard canUpdate, detail == row, let context = profileOrigin,
              detailContext == context, directoryContext == nil || directoryContext == context,
              try repository.supplierReadContext() == context else { throw APICommandError.contextChanged }
        return context
    }

    private func profileFailure(_ error: Error, original: AdminSupplier) async {
        if error is APICommandError || (error as? AppError).map({ [.forbidden, .unauthorized, .missingSession].contains($0) }) == true {
            clearDirectory()
            detailError = error.userFriendlyMessage
        } else if (error as? SupplierEditError) == .stale || (error as? AppError) == .notFound {
            await loadDetail(id: original.id)
        } else if error is SupplierEditError {
            discardProfileReview()
        }
        errorMessage = error.userFriendlyMessage
    }

    func reviewProfile(_ row: AdminSupplier, input: AdminSupplierWriteInput, reason: String) async {
        guard !isSaving else { return }
        clearMessages()
        discardProfileReview()
        let generation = profileGeneration
        isSaving = true
        defer { isSaving = false }
        do {
            let origin = try profileContext(row)
            if let message = validate(input) { errorMessage = message; return }
            let draft = try AdminSupplierProfileDraft(row, input, reason: reason)
            let review = try await repository.reviewProfile(draft, origin: origin)
            guard generation == profileGeneration else { return }
            try Task.checkCancellation()
            guard try profileContext(row) == origin else { throw APICommandError.contextChanged }
            try review.verify(draft)
            let approval = SupplierEditApproval(original: row, reason: draft.reason, origin: origin,
                token: review.reviewToken, key: UUID().uuidString.lowercased())
            reviewedProfile = (draft, approval)
            profileReview = review
        } catch {
            if generation == profileGeneration { await profileFailure(error, original: row) }
        }
    }

    func confirmProfile(_ row: AdminSupplier, input: AdminSupplierWriteInput, reason: String) async -> Bool {
        guard !isSaving, let review = profileReview, let saved = reviewedProfile else { return false }
        guard row == saved.draft.original, input == saved.draft.input, reason.trimmedOrNil == saved.draft.reason,
              review.reviewToken == saved.approval.token else {
            discardProfileReview()
            return false
        }
        let generation = profileGeneration
        clearMessages()
        isSaving = true
        defer { isSaving = false }
        do {
            let origin = try profileContext(row)
            guard origin == saved.approval.origin else { throw APICommandError.contextChanged }
            try review.verify(saved.draft)
            var command = input
            command.profileApproval = saved.approval
            let result = try await repository.updateSupplier(id: row.id, input: command)
            guard generation == profileGeneration else { return false }
            try Task.checkCancellation()
            guard try profileContext(row) == origin else { throw APICommandError.contextChanged }
            try saved.draft.verify(result)
            endProfileChange()
            upsert(result.supplier)
            successMessage = result.idempotencyReplayed == true
                ? "El cambio ya estaba registrado. La ficha muestra los datos vigentes."
                : "Se actualizó la ficha del proveedor."
            if activeQuery != nil { await refresh() }
            return true
        } catch {
            if generation == profileGeneration { await profileFailure(error, original: row) }
            return false
        }
    }

    @discardableResult
    func update(id: String, input: AdminSupplierWriteInput) async -> Bool {
        guard canUpdate else {
            errorMessage = "Tu usuario no tiene permiso para editar proveedores."
            return false
        }
        guard input.expectedVersion.map({ $0 > 0 }) == true else {
            errorMessage = "Falta la versión vigente del proveedor. Vuelve a cargar antes de guardar."
            return false
        }
        return await mutate(
            input: input,
            operation: { try await self.repository.updateSupplier(id: id, input: input) },
            success: "Proveedor actualizado con control de versión."
        )
    }

    @Published private(set) var termsReview: AdminSupplierTermsReview?
    private var termsOrigin: APICommandContext?
    private var termsGeneration = 0
    private var reviewedTerms: (draft: AdminSupplierTermsDraft, key: String)?
    var canChangeTerms: Bool {
        canView && (permissions.contains("business.full_access") || PermissionSet(permissions).can(PermissionCatalog.suppliersUpdate))
    }

    func beginTermsChange() {
        termsGeneration += 1
        discardTermsReview()
        termsOrigin = try? repository.supplierReadContext()
        clearMessages()
    }

    func discardTermsReview() {
        termsReview = nil
        reviewedTerms = nil
    }

    private func termsContext() throws -> APICommandContext {
        guard canChangeTerms else { throw AppError.forbidden }
        guard let origin = termsOrigin, try repository.supplierReadContext() == origin,
              detailContext == nil || detailContext == origin,
              directoryContext == nil || directoryContext == origin else { throw APICommandError.contextChanged }
        return origin
    }

    private func handleTermsError(_ error: Error, id: String) async {
        if let conflict = error as? AdminSupplierTermsError,
           conflict == .outdated || conflict == .unchanged || conflict == .keyReused {
            discardTermsReview()
            await loadDetail(id: id)
        } else if error is APICommandError || (error as? AppError).map({ [.forbidden, .unauthorized, .missingSession].contains($0) }) == true {
            discardTermsReview()
            clearDirectory()
        }
        errorMessage = error.userFriendlyMessage
    }

    func reviewTerms(id: String, draft: AdminSupplierTermsDraft) async {
        guard !isSaving else { return }
        discardTermsReview()
        guard draft.terms.validDraft, draft.reason.trimmedOrNil != nil, draft.reason.utf16.count <= 1000,
              draft.expectedVersion > 0, draft.expectedVersion < Int64.max else {
            errorMessage = AdminSupplierTermsError.invalidInput.errorDescription
            return
        }
        let generation = termsGeneration
        isSaving = true
        clearMessages()
        defer { isSaving = false }
        do {
            let origin = try termsContext()
            let review = try await repository.reviewTerms(id: id, draft: draft, origin: origin)
            guard generation == termsGeneration else { return }
            guard try termsContext() == origin else { throw APICommandError.contextChanged }
            guard review.matches(id: id, draft: draft) else { throw AdminSupplierTermsError.invalidResponse }
            reviewedTerms = (draft, UUID().uuidString.lowercased())
            termsReview = review
        } catch {
            if generation == termsGeneration { await handleTermsError(error, id: id) }
        }
    }

    func confirmTerms(id: String) async -> Bool {
        guard !isSaving, let reviewedTerms, let review = termsReview, review.matches(id: id, draft: reviewedTerms.draft) else { return false }
        let generation = termsGeneration
        isSaving = true
        clearMessages()
        defer { isSaving = false }
        do {
            let origin = try termsContext()
            let result = try await repository.applyTerms(id: id, draft: reviewedTerms.draft, key: reviewedTerms.key, origin: origin)
            guard generation == termsGeneration else { return false }
            guard try termsContext() == origin else { throw APICommandError.contextChanged }
            let row = result.supplier
            guard row.id == id, row.version > review.expectedVersion,
                  result.requestId.flatMap(UUID.init(uuidString:)) != nil, let replay = result.idempotencyReplayed else {
                throw AdminSupplierTermsError.invalidResponse
            }
            if row.version == review.expectedVersion + 1 {
                let applied = AdminOrderTerms(mode: row.paymentTerms.mode, netDays: row.paymentTerms.netDays, label: row.paymentTerms.label)
                guard applied == review.terms else { throw AdminSupplierTermsError.invalidResponse }
            } else if !replay { throw AdminSupplierTermsError.invalidResponse }
            if detail?.id == id { detail = row }
            if let index = suppliers.firstIndex(where: { $0.id == id }) { suppliers[index] = row }
            discardTermsReview()
            successMessage = replay ? "El cambio ya se había aplicado. La ficha muestra las condiciones vigentes." : "Condiciones de pago actualizadas para las nuevas órdenes."
            return true
        } catch {
            if generation == termsGeneration { await handleTermsError(error, id: id) }
            return false
        }
    }

    private var statusContext: APICommandContext?
    private var statusFormOpen = false
    private var statusGeneration = 0

    func beginStatusChange() {
        statusGeneration += 1
        statusFormOpen = true
        statusContext = try? repository.supplierReadContext()
        clearMessages()
    }

    private func scopedStatusInput(_ input: AdminSupplierStatusInput) throws -> AdminSupplierStatusInput {
        guard canManageStatus else { throw AppError.forbidden }
        guard input.expectedVersion > 0, input.expectedVersion < Int64.max, input.reason.trimmedOrNil != nil,
              input.reason.utf16.count <= 1000, input.idempotencyKey.trimmedOrNil != nil else { throw AdminSupplierStatusError.invalidInput }
        let origin = try repository.supplierReadContext()
        guard !statusFormOpen || origin == statusContext, directoryContext == nil || origin == directoryContext,
              detailContext == nil || detailContext == origin
        else { throw APICommandError.contextChanged }
        var draft = input
        draft.origin = origin
        return draft
    }

    private func statusError(_ error: Error, id: String, generation: Int) async {
        guard generation == statusGeneration else { return }
        if let error = error as? AdminSupplierStatusError, error == .outdated || error == .unchanged {
            await loadDetail(id: id)
        }
        guard generation == statusGeneration else { return }
        errorMessage = error.userFriendlyMessage
    }

    func previewStatus(id: String, input: AdminSupplierStatusInput) async -> AdminSupplierStatusReview? {
        guard !isSaving else { return nil }
        isSaving = true
        clearMessages()
        let generation = statusGeneration
        defer { isSaving = false }
        do {
            let draft = try scopedStatusInput(input)
            let review = try await repository.previewStatus(id: id, input: draft)
            guard generation == statusGeneration else { return nil }
            guard try repository.supplierReadContext() == draft.origin else { throw APICommandError.contextChanged }
            guard review.supplierId == id, review.status == input.status.rawValue, review.expectedVersion == input.expectedVersion,
                  review.previousStatus != review.status, AdminSupplierStatus(rawValue: review.previousStatus) != nil
            else { throw AdminSupplierStatusError.invalidResponse }
            return review
        } catch {
            await statusError(error, id: id, generation: generation)
            return nil
        }
    }

    @discardableResult
    func changeStatus(id: String, input: AdminSupplierStatusInput) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        clearMessages()
        let generation = statusGeneration
        defer { isSaving = false }
        do {
            let draft = try scopedStatusInput(input)
            let result = try await repository.changeSupplierStatus(id: id, input: draft)
            guard generation == statusGeneration else { return false }
            guard try repository.supplierReadContext() == draft.origin else { throw APICommandError.contextChanged }
            guard result.supplier.id == id, result.supplier.version > draft.expectedVersion,
                  result.supplier.status == draft.status || result.idempotencyReplayed == true && result.supplier.version > draft.expectedVersion + 1
            else { throw AdminSupplierStatusError.invalidResponse }
            upsert(result.supplier)
            successMessage = result.idempotencyReplayed == true
                ? "El cambio ya había sido aplicado. La ficha muestra el estado vigente."
                : "Estado del proveedor actualizado y auditado."
            return true
        } catch {
            await statusError(error, id: id, generation: generation)
            return false
        }
    }

    func clearFilters() async {
        query = ""
        category = ""
        statusFilter = .all
        await refresh()
    }

    func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    private func mutate(
        input: AdminSupplierWriteInput,
        operation: () async throws -> AdminSupplierMutationResult,
        success: String
    ) async -> Bool {
        if let validationMessage = validate(input) {
            errorMessage = validationMessage
            return false
        }
        guard input.idempotencyKey.trimmedOrNil != nil else {
            errorMessage = "No se pudo generar la clave segura de la operación."
            return false
        }
        guard !isSaving else { return false }

        isSaving = true
        errorMessage = nil
        successMessage = nil
        defer { isSaving = false }
        do {
            let result = try await operation()
            upsert(result.supplier)
            successMessage = result.idempotencyReplayed == true
                ? "La operación ya había sido aplicada; se recuperó el mismo proveedor."
                : success
            return true
        } catch {
            errorMessage = error.userFriendlyMessage
            return false
        }
    }

    private func validate(_ input: AdminSupplierWriteInput) -> String? {
        guard input.legalName.trimmedOrNil != nil else {
            return "Ingresa la razón social del proveedor."
        }
        let hasIdentificationType = input.identificationType != nil
        let hasIdentificationNumber = input.identificationNumber.trimmedOrNil != nil
        guard hasIdentificationType == hasIdentificationNumber else {
            return "El tipo y número de identificación deben registrarse juntos."
        }
        guard input.contacts.allSatisfy({ $0.name.trimmedOrNil != nil }) else {
            return "Cada contacto debe tener nombre."
        }
        guard input.contacts.filter(\.isPrimary).count <= 1 else {
            return "Solo un contacto puede ser principal."
        }
        switch input.paymentTermsMode {
        case .immediate:
            break
        case .netDays:
            guard let netDays = input.netDays, (1...365).contains(netDays) else {
                return "El crédito debe estar entre 1 y 365 días."
            }
        case .custom:
            guard input.paymentTermsLabel.trimmedOrNil != nil else {
                return "Describe la condición de pago personalizada."
            }
        }
        return nil
    }

    private func upsert(_ supplier: AdminSupplier) {
        if detail?.id == supplier.id { detail = supplier }
        if let index = suppliers.firstIndex(where: { $0.id == supplier.id }) {
            suppliers[index] = supplier
        } else {
            suppliers.insert(supplier, at: 0)
        }
        if statusFilter.apiValue != nil, statusFilter.apiValue != supplier.status.rawValue {
            suppliers.removeAll(where: { $0.id == supplier.id })
        }
    }

    private func unique(_ values: [AdminSupplier]) -> [AdminSupplier] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.id).inserted }
    }
}
