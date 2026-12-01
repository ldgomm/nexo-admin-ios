import Foundation
import Combine

@MainActor
final class AdminCustomerMergeModel: ObservableObject {
    @Published private(set) var command: AdminCustomerMergeRequest?
    @Published private(set) var receipt: AdminCustomerMergeReceipt?
    @Published private(set) var saving = false
    @Published private(set) var needsRefresh = false
    @Published private(set) var message: String?
    private var key: UUID?
    private var scope: APICommandContext?

    func prepare(source: AdminCustomerSummary, match: AdminCustomerMatch, primary: String?, confirmed: Bool,
                 allowed: Bool, origin: APICommandContext) {
        guard allowed, confirmed, command == nil, receipt == nil, !needsRefresh, !saving, match.decision == .pending,
              let primary, AdminCustomerDirectoryClient.eligiblePrimaries(source,match.customer).contains(where:{ $0.id == primary }) else { return }
        let alias = primary == source.id ? match.id : source.id
        command = .init(alias:alias,primary:primary,reviewToken:match.reviewToken)
        scope = origin; key = UUID(); message = nil
    }

    func submit(allowed: Bool, origin: APICommandContext,
                send: (AdminCustomerMergeRequest,UUID,APICommandContext) async throws -> AdminCustomerMergeReceipt) async {
        guard let command, let key, !saving else { return }
        guard allowed, scope == origin else { closeReview("Access changed. Reopen the customer directory."); return }
        saving = true
        defer { saving = false }
        do {
            let result = try await send(command,key,origin)
            guard result.alias == command.alias, result.primary == command.primary,
                  result.reviewToken == command.reviewToken, result.decision == "MERGED" else { throw AppError.decoding("Unconfirmed merge.") }
            receipt = result; self.command = nil; self.key = nil; message = nil
        } catch let error as CustomerMergeConflict {
            closeReview(error.message)
        } catch {
            if error is APICommandError || error as? AppError == .forbidden || error as? AppError == .unauthorized {
                closeReview("Access changed. Reopen the customer directory.")
            } else if error as? AppError == .notFound || error is CustomerMatchRequestError {
                closeReview("The customer review is no longer current. Reopen the customer directory.")
            } else {
                message = "The outcome could not be confirmed. Retry to check the same merge."
            }
        }
    }

    private func closeReview(_ text: String) {
        command = nil; key = nil; needsRefresh = true; message = text
    }
}

@MainActor
final class AdminCustomerLineageModel: ObservableObject {
    @Published private(set) var primary: String?
    @Published private(set) var aliases = [String]()
    @Published private(set) var nextCursor: String?
    @Published private(set) var message: String?
    @Published private(set) var loading = false
    private var customer: String?
    private var context: APICommandContext?
    private var generation = UUID()

    func load(_ selected: String, more: Bool = false, origin: APICommandContext,
              read: (String,String?,APICommandContext) async throws -> AdminCustomerLineage) async {
        if more && (loading || customer != selected || context != origin || nextCursor == nil) { return }
        let cursor = more ? nextCursor : nil
        if !more { clear() }
        customer = selected; context = origin; loading = true; message = nil
        let ticket = UUID()
        generation = ticket
        defer { if generation == ticket { loading = false } }
        do {
            let page = try await read(selected,cursor,origin)
            try Task.checkCancellation()
            guard generation == ticket else { return }
            guard page.customer == selected, !more || page.primary == primary,
                  !more || aliases.last.flatMap({ last in page.aliases.first.map { last.utf8.lexicographicallyPrecedes($0.utf8) } }) != false
            else { throw CustomerMergeConflict.changed }
            primary = page.primary; aliases += page.aliases; nextCursor = page.nextCursor
        } catch is CancellationError { return }
        catch {
            guard generation == ticket else { return }
            clear(); message = "Could not confirm the customer links. Refresh to try again."
        }
    }

    private func clear() { primary = nil; aliases = []; nextCursor = nil }
}
