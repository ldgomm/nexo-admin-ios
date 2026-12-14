import Foundation
import Combine

@MainActor
final class SupplierMatchSession: ObservableObject {
    let row: AdminSupplier
    let repository: any AdminSupplierRepository
    let origin: APICommandContext?
    let sensitive: Bool
    let fullAccess: Bool
    @Published private(set) var candidates: [SupplierMatchCandidate] = []
    @Published private(set) var nextCursor: String?
    @Published private(set) var busy = false
    @Published private(set) var loaded = false
    @Published private(set) var canDecide = false
    @Published private(set) var sensitiveVisible = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var confirmation: SupplierSeparationReceipt?
    @Published private(set) var selected: SupplierMatchCandidate?
    @Published private(set) var pending: SupplierSeparation?
    private var key: UUID?
    private var generation = 0

    init(row: AdminSupplier, repository: any AdminSupplierRepository, origin: APICommandContext?, sensitive: Bool, fullAccess: Bool) {
        self.row = row
        self.repository = repository
        self.origin = origin
        self.sensitive = sensitive
        self.fullAccess = fullAccess
    }

    func context() throws -> APICommandContext {
        try Task.checkCancellation()
        guard let origin, try repository.supplierReadContext() == origin else { throw APICommandError.contextChanged }
        return origin
    }

    @Published private(set) var linkPlan: SupplierLinkPreview?
    @Published private(set) var linkReceipt: SupplierLinkReceipt?
    @Published private(set) var linkPending = false
    private var linkKey: UUID?

    private func clearLink() {
        linkKey = nil
        linkPlan = nil
        linkPending = false
    }

    func reviewLink(_ candidate: SupplierMatchCandidate) async {
        guard !busy, canDecide, fullAccess, selected == nil, candidates.contains(candidate),
              row.status == .inactive, candidate.supplier.status == "ACTIVE", linkReceipt == nil else { return }
        let turn = generation
        busy = true
        errorMessage = nil
        confirmation = nil
        defer { if turn == generation { busy = false } }
        do {
            let origin = try context()
            let request = try SupplierLinkRequest(candidate)
            let plan = try await repository.previewLink(id: row.id, request: request, origin: origin)
            guard turn == generation else { return }
            guard try context() == origin else { throw APICommandError.contextChanged }
            try plan.verify(row: row, pair: candidate)
            selected = candidate
            linkPlan = plan
            linkKey = UUID()
        } catch {
            if turn == generation { handle(error) }
        }
    }

    func confirmLink() async {
        guard !busy, canDecide, fullAccess, let selected, let plan = linkPlan, let linkKey,
              pending == nil, candidates.contains(selected) else { return }
        let turn = generation
        busy = true
        errorMessage = nil
        defer { if turn == generation { busy = false } }
        do {
            let origin = try context()
            let request = try SupplierLinkRequest(confirming: plan, row: row, pair: selected)
            linkPending = true
            let receipt = try await repository.confirmLink(id: row.id, request: request, key: linkKey, origin: origin)
            guard turn == generation else { return }
            guard try context() == origin else { throw APICommandError.contextChanged }
            try receipt.verify(id: row.id, command: request)
            reset()
            linkReceipt = receipt
        } catch {
            if turn == generation { handle(error) }
        }
    }

    func reset() {
        clearLink()
        linkReceipt = nil
        generation += 1
        busy = false
        candidates = []
        nextCursor = nil
        loaded = false
        canDecide = false
        sensitiveVisible = false
        confirmation = nil
        selected = nil
        pending = nil
        key = nil
        errorMessage = nil
    }

    private func handle(_ failure: Error) {
        let lostContext = (try? context()) == nil
        if lostContext || failure is APICommandError || failure is SupplierMatchFailure || failure is SupplierLinkFailure ||
            (failure as? AppError).map({ [.forbidden, .unauthorized, .missingSession, .notFound].contains($0) }) == true {
            reset()
        }
        errorMessage = lostContext ? APICommandError.contextChanged.userFriendlyMessage : failure.userFriendlyMessage
    }

    func load(more: Bool = false) async {
        guard !busy, pending == nil, !linkPending, !more || nextCursor != nil else { return }
        if !more { reset() }
        let turn = generation
        let cursor = nextCursor
        busy = true
        errorMessage = nil
        defer { if turn == generation { busy = false } }
        do {
            let origin = try context()
            let page = try await repository.supplierMatches(id: row.id, cursor: cursor, origin: origin)
            guard generation == turn else { return }
            guard try context() == origin else { throw APICommandError.contextChanged }
            try page.verify(id: row.id, cursor: cursor)
            guard page.source.matches(row) else { throw SupplierMatchFailure.changed }
            guard !page.sensitiveVisible || sensitive,
                  !more || (sensitiveVisible == page.sensitiveVisible && canDecide == (page.canDecide && fullAccess)) else {
                throw APICommandError.contextChanged
            }
            sensitiveVisible = page.sensitiveVisible
            canDecide = fullAccess && page.canDecide
            candidates += page.candidates
            nextCursor = page.nextCursor
            loaded = true
        } catch {
            if generation == turn { handle(error) }
        }
    }

    func select(_ candidate: SupplierMatchCandidate) {
        guard !busy, pending == nil, linkPlan == nil, canDecide, candidate.state == .pending, candidates.contains(candidate) else { return }
        do {
            _ = try context()
            selected = candidate
            errorMessage = nil
            confirmation = nil
        } catch { handle(error) }
    }

    func cancelSelection() {
        if !busy && pending == nil && !linkPending { clearLink(); selected = nil }
    }

    func decide(reason: SupplierSeparation.Reason) async {
        guard !busy, linkPlan == nil, let selected, canDecide, candidates.contains(selected) else { return }
        let turn = generation
        busy = true
        errorMessage = nil
        defer { if turn == generation { busy = false } }
        do {
            let origin = try context()
            let command = try SupplierSeparation(selected, reason: reason)
            guard pending == nil || pending == command else { throw SupplierMatchFailure.invalid }
            let savedKey = key ?? UUID()
            key = savedKey
            pending = command
            let receipt = try await repository.keepSeparate(id: row.id, command: command, key: savedKey, origin: origin)
            guard generation == turn else { return }
            guard try context() == origin else { throw APICommandError.contextChanged }
            try receipt.verify(id: row.id, command: command)
            guard let index = candidates.firstIndex(of: selected) else { throw SupplierMatchFailure.changed }
            candidates[index] = selected.reviewed
            confirmation = receipt
            self.selected = nil
            key = nil
            pending = nil
        } catch {
            if generation == turn { handle(error) }
        }
    }
}
