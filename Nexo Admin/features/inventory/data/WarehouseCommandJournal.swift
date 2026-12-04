import Foundation

enum WarehouseAction: String, Codable, Hashable, Sendable {
    case register, branchDefault, physicalLocation, handling
}

struct WarehouseCommandScope: Codable, Hashable, Sendable {
    let server, organization, user, branch: String
    let action: WarehouseAction

    init(client: APIClient, origin: APICommandContext, branch: String, action: WarehouseAction) throws {
        guard let provider = client as? APIInventoryContextProviding, try provider.currentReadContext() == origin,
              !origin.organizationId.isEmpty, !origin.userId.isEmpty, !origin.sessionId.isEmpty,
              WarehouseDefaultSelection.validReference(branch) else { throw APICommandError.contextChanged }
        server = try provider.inventoryServerIdentifier()
        organization = origin.organizationId
        user = origin.userId
        self.branch = branch
        self.action = action
    }
}

enum WarehouseReviewedCommand: Equatable, Codable, Sendable {
    case register(WarehouseRegistrationPreview)
    case branchDefault(WarehouseDefaultReview)
    case physicalLocation(WarehousePhysicalReview)
    case handling(WarehouseHandlingReview)

    func matches(_ scope: WarehouseCommandScope) -> Bool {
        switch self {
        case .register(let preview):
            return scope.action == .register && preview.branchId == scope.branch &&
                preview.available && preview.matches(preview.draft)
        case .handling(let review):
            return scope.action == .handling && scope.branch == review.branchId && review.reason == .ready && review.matches(review.draft)
        case .physicalLocation(let review):
            return scope.action == .physicalLocation && scope.branch == review.current.branchId &&
                review.reviewToken != nil && review.matches(review.current.selection, address: review.proposed)
        case .branchDefault(let review):
            return scope.action == .branchDefault && review.branchId == scope.branch &&
                review.reviewToken != nil && review.matches(review.selection)
        }
    }
}

struct PendingWarehouseCommand: Codable, Equatable, Sendable {
    let scope: WarehouseCommandScope
    let key: UUID
    let command: WarehouseReviewedCommand
}

enum WarehouseRecoveryError: Error, Equatable, LocalizedError {
    case storage, pendingChanged, inFlight

    var errorDescription: String? {
        switch self {
        case .storage: return "No se pudo leer o guardar la confirmación en este dispositivo. Vuelve a abrir esta pantalla."
        case .pendingChanged: return "La confirmación pendiente cambió. Consulta el resultado antes de continuar."
        case .inFlight: return "Esta confirmación ya se está enviando desde otra pantalla."
        }
    }

    static func lostAccess(_ error: Error) -> Bool {
        error as? APICommandError == .contextChanged || error as? AppError == .unauthorized || error as? AppError == .forbidden
    }

    static func rejected(_ error: Error) -> Bool {
        error is WarehouseCommandFailure || error as? AppError == .notFound
    }
}

// Only explicit confirmations reach this journal. The server verifies their original review and idempotency key.
struct WarehouseCommandJournal: Sendable {
    static let shared = WarehouseCommandJournal()
    private let file: URL

    private struct Lease: Hashable {
        let file: URL
        let scope: WarehouseCommandScope
    }
    @MainActor private static var inFlight = Set<Lease>()

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WarehouseConfirmations", isDirectory: true)
        file = base.standardizedFileURL.appendingPathComponent("pending-v1.json")
    }

    private func records() throws -> [PendingWarehouseCommand] {
        do {
            let entries = try JSONDecoder().decode([PendingWarehouseCommand].self, from: Data(contentsOf: file))
            guard Set(entries.map(\.scope)).count == entries.count,
                  entries.allSatisfy({ $0.command.matches($0.scope) }) else { throw WarehouseRecoveryError.storage }
            return entries
        } catch {
            let cause = error as NSError
            if (cause.domain == NSCocoaErrorDomain && cause.code == CocoaError.Code.fileReadNoSuchFile.rawValue) ||
                (cause.domain == NSPOSIXErrorDomain && cause.code == Int(POSIXErrorCode.ENOENT.rawValue)) { return [] }
            throw WarehouseRecoveryError.storage
        }
    }

    private func save(_ entries: [PendingWarehouseCommand]) throws {
        do {
            var directory = file.deletingLastPathComponent()
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            #if os(iOS)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            #endif
            let data = try JSONEncoder().encode(entries)
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        } catch { throw WarehouseRecoveryError.storage }
    }

    @MainActor func pending(in scope: WarehouseCommandScope) throws -> PendingWarehouseCommand? {
        try records().first { $0.scope == scope }
    }

    @MainActor private func remove(_ entry: PendingWarehouseCommand) throws {
        var rows = try records()
        guard let i = rows.firstIndex(of: entry) else { throw WarehouseRecoveryError.pendingChanged }
        rows.remove(at: i)
        try save(rows)
    }

    @MainActor func confirm<Receipt>(_ entry: PendingWarehouseCommand, recovering: Bool,
                                    send: () async throws -> Receipt) async throws -> Receipt {
        guard entry.command.matches(entry.scope) else { throw APICommandError.invalidRequest }
        let lease = Lease(file: file, scope: entry.scope)
        guard Self.inFlight.insert(lease).inserted else { throw WarehouseRecoveryError.inFlight }
        defer { Self.inFlight.remove(lease) }
        var rows = try records()
        if let stored = rows.first(where: { $0.scope == entry.scope }) {
            guard stored == entry else { throw WarehouseRecoveryError.pendingChanged }
        } else {
            // A stale scene cannot reinsert a request that another scene has already resolved.
            guard !recovering else { throw WarehouseRecoveryError.pendingChanged }
            rows.append(entry)
            try save(rows)
        }

        let receipt: Receipt
        do { receipt = try await send() }
        catch {
            if WarehouseRecoveryError.rejected(error) { try remove(entry) }
            throw error
        }
        try remove(entry)
        return receipt
    }
}
