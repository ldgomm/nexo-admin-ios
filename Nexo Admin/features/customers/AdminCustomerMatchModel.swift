import Foundation
import Combine

@MainActor
final class AdminCustomerMatchModel: ObservableObject {
    typealias Read = (String,String?,APICommandContext) async throws -> AdminCustomerMatchPage
    typealias Save = (AdminCustomerSeparateRequest,UUID,APICommandContext) async throws -> AdminCustomerSeparateReceipt
    @Published private(set) var source: AdminCustomerSummary?
    @Published private(set) var rows = [AdminCustomerMatch]()
    @Published private(set) var nextCursor: String?
    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var message: String?
    @Published private(set) var pending: AdminCustomerSeparateRequest?
    private var key: UUID?
    private var generation = UUID()
    private var origin: APICommandContext?

    func load(_ ref: String, origin scope: APICommandContext, more: Bool = false, read: Read) async {
        let cursor: String?
        if more {
            guard !saving, !loading, source?.id == ref, origin == scope, let nextCursor else { return }
            cursor = nextCursor
        } else {
            if saving && origin == scope && source?.id == ref { return }
            cursor = nil
            source = nil; rows = []; nextCursor = nil; pending = nil; key = nil; saving = false
        }
        let ticket = UUID()
        generation = ticket; origin = scope; loading = true; message = nil
        defer { if generation == ticket { loading = false } }
        do {
            let page = try await read(ref,cursor,scope)
            try Task.checkCancellation()
            guard generation == ticket else { return }
            guard page.source.id == ref, cursor == nil || source == page.source else { throw CustomerMatchRequestError.rejected(409) }
            if let last=rows.last, let first=page.candidates.first, !last.id.utf8.lexicographicallyPrecedes(first.id.utf8) {
                throw CustomerMatchRequestError.rejected(409)
            }
            source=page.source; rows += page.candidates; nextCursor=page.nextCursor
        } catch is CancellationError { return }
        catch { if generation == ticket { report(error,writing:false) } }
    }

    func prepare(_ match: AdminCustomerMatch, reason: CustomerSeparateReason, allowed: Bool) {
        guard allowed, !loading, !saving, let source,
              let current=rows.first(where:{ $0.id==match.id && $0.reviewToken==match.reviewToken && $0.decision == .pending }),
              current.reasons.contains(reason), pending == nil else { return }
        pending = .init(source:source.id,candidate:current.id,reviewToken:current.reviewToken,reason:reason)
        key=UUID(); message=nil
    }
    func cancel() { if !saving { pending=nil; key=nil; message=nil } }
    func confirm(allowed: Bool, origin scope: APICommandContext, save: Save) async {
        guard allowed, origin == scope else { report(AppError.forbidden,writing:true); return }
        guard !loading, !saving, let pending, let key else { return }
        let ticket=generation
        saving=true; message=nil
        defer { if generation==ticket { saving=false } }
        do {
            let receipt = try await save(pending,key,scope)
            try Task.checkCancellation()
            guard generation==ticket else { return }
            guard receipt.decision == .separate, receipt.source==pending.source, receipt.candidate==pending.candidate,
                  receipt.reviewToken==pending.reviewToken, receipt.reason==pending.reason,
                  let i=rows.firstIndex(where:{ $0.id==pending.candidate }) else { throw AppError.decoding("Invalid decision receipt.") }
            rows[i]=rows[i].markedSeparate(); self.pending=nil; self.key=nil; message="Decision recorded."
        } catch is CancellationError { return }
        catch { if generation==ticket { report(error,writing:true) } }
    }
    private func report(_ error: Error, writing: Bool) {
        if error is APICommandError || error as? AppError == .unauthorized || error as? AppError == .forbidden {
            rows=[]; source=nil; nextCursor=nil; pending=nil; key=nil; message="Access changed. Reopen the customer directory."
        } else if error as? AppError == .notFound || error is CustomerMatchRequestError {
            rows=[]; source=nil; nextCursor=nil; pending=nil; key=nil; message="The review has changed. Refresh to see the latest customer records."
        } else {
            message=writing ? "The decision could not be confirmed. Retry to check the same request." : "Could not load possible matches. Try again."
        }
    }
}
