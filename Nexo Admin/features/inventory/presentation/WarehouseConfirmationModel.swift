import Combine
import Foundation

@MainActor class WarehouseConfirmationModel<Receipt>: ObservableObject {
    struct ReviewState {
        let entry: PendingWarehouseCommand
        let origin: APICommandContext
    }

    @Published private(set) var reviewed: ReviewState?
    @Published private(set) var receipt: Receipt?
    @Published private(set) var uncertain = false
    @Published private(set) var busy = false
    @Published private(set) var message: String?

    private let retryMessage = "Si la operación ya se aplicó, el servidor devolverá su recibo. Si sigue pendiente, el reintento puede aplicarla."
    private let action: WarehouseAction
    private let journal: WarehouseCommandJournal

    init(action: WarehouseAction, journal: WarehouseCommandJournal) {
        self.action = action
        self.journal = journal
    }

    private func scope(_ client: APIClient, _ origin: APICommandContext, _ branch: String) throws -> WarehouseCommandScope {
        try WarehouseCommandScope(client: client, origin: origin, branch: branch, action: action)
    }

    private func clear() {
        reviewed = nil
        receipt = nil
        uncertain = false
    }

    func editReview() {
        guard !busy, !uncertain, receipt == nil else { return }
        clear()
        message = nil
    }

    @discardableResult func load(branch: String, client: APIClient, origin: APICommandContext) -> Bool {
        guard !busy else { return true }
        do {
            let selected = try scope(client, origin, branch)
            if let entry = try journal.pending(in: selected) {
                reviewed = ReviewState(entry: entry, origin: origin)
                receipt = nil
                uncertain = true
                message = retryMessage
                return true
            }
            if uncertain || (reviewed.map { $0.entry.scope != selected || $0.origin != origin } ?? false) {
                clear()
            }
            return false
        } catch {
            clear()
            message = error.localizedDescription
            return true
        }
    }

    func prepare(branch: String, client: APIClient, origin: APICommandContext, failureMessage: String,
                 preview: () async throws -> WarehouseReviewedCommand) async {
        guard !busy, reviewed == nil, receipt == nil, !load(branch: branch, client: client, origin: origin) else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let selected = try scope(client, origin, branch)
            let command = try await preview()
            guard try scope(client, origin, branch) == selected else { throw APICommandError.contextChanged }
            reviewed = ReviewState(entry: .init(scope: selected, key: UUID(), command: command), origin: origin)
        } catch AppError.validation(let reason) {
            message = reason
        } catch {
            message = failureMessage
        }
    }

    func submit(client: APIClient, origin: APICommandContext,
                send: (WarehouseReviewedCommand, UUID) async throws -> Receipt) async {
        guard !busy, receipt == nil, let state = reviewed, state.origin == origin else { return }
        let entry = state.entry
        guard entry.command.matches(entry.scope) else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            guard try scope(client, origin, entry.scope.branch) == entry.scope else { throw APICommandError.contextChanged }
            receipt = try await journal.confirm(entry, recovering: uncertain) {
                let response = try await send(entry.command, entry.key)
                guard try self.scope(client, origin, entry.scope.branch) == entry.scope else { throw APICommandError.contextChanged }
                return response
            }
            uncertain = false
        } catch {
            if WarehouseRecoveryError.rejected(error) || WarehouseRecoveryError.lostAccess(error) {
                clear()
                message = "La revisión o el acceso cambió. Consulta la bodega antes de continuar."
            } else if error as? WarehouseRecoveryError == .pendingChanged || error as? WarehouseRecoveryError == .inFlight {
                clear()
                busy = false
                load(branch: entry.scope.branch, client: client, origin: origin)
                message = error.localizedDescription
            } else {
                uncertain = true
                message = (error as? WarehouseRecoveryError)?.errorDescription ?? retryMessage
            }
        }
    }
}
