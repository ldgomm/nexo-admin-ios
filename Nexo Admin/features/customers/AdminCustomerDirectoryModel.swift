import Foundation
import Combine

@MainActor
final class AdminCustomerDirectoryModel: ObservableObject {
    typealias Loader = (AdminCustomerFilter, String?, APICommandContext) async throws -> AdminCustomerPage
    @Published private(set) var rows = [AdminCustomerSummary]()
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published private(set) var nextCursor: String?
    @Published private(set) var filter: AdminCustomerFilter?
    private var origin: APICommandContext?
    private var request = UUID()

    func load(_ wanted: AdminCustomerFilter, origin wantedOrigin: APICommandContext, more: Bool = false,
              read: Loader) async {
        let cursor: String?
        if more {
            guard !isLoading, filter == wanted, origin == wantedOrigin, let nextCursor else { return }
            cursor = nextCursor
        } else {
            cursor = nil
            rows.removeAll()
            nextCursor = nil
        }
        let current = UUID()
        request = current
        origin = wantedOrigin
        filter = wanted
        isLoading = true
        error = nil
        defer { if request == current { isLoading = false } }
        do {
            let page = try await read(wanted, cursor, wantedOrigin)
            try Task.checkCancellation()
            guard current == request else { return }
            if let last = rows.last, let first = page.customers.first,
               !last.id.utf8.lexicographicallyPrecedes(first.id.utf8) {
                throw AppError.decoding("The next page overlaps the previous one. Refresh the directory.")
            }
            rows += page.customers
            nextCursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard request == current else { return }
            if error is APICommandError || (error as? AppError) == .unauthorized || (error as? AppError) == .forbidden {
                rows.removeAll()
                nextCursor = nil
            }
            if (error as? AppError) == .forbidden {
                self.error = "This account cannot view the organisation’s customer directory."
            } else if error is APICommandError || (error as? AppError) == .unauthorized {
                self.error = "The session has changed. Reopen the directory."
            } else if let known = error as? AppError, case let .validation(message) = known {
                self.error = message
            } else {
                self.error = "Could not load the customer directory. Try again."
            }
        }
    }
}
