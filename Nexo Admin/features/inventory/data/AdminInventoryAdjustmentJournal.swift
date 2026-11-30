import Foundation

struct AdminInventoryAdjustmentContext: Sendable {
    let server: String
    let session: APICommandContext

    func owns(_ record: AdminPendingInventoryAdjustment) -> Bool {
        record.server == server && record.organization == session.organizationId && record.operatorId == session.userId
    }
}

struct AdminPendingInventoryAdjustment: Codable, Equatable, Sendable {
    let server: String
    let organization: String
    let operatorId: String
    let input: AdminInventoryAdjustmentInput
    let createdAt: Date

    func canRetry(at date: Date = Date()) -> Bool {
        // E351 retains command keys for 30 days. A delayed retry must stay inside that window.
        let age = date.timeIntervalSince(createdAt)
        return age >= 0 && age < 30 * 24 * 60 * 60
    }
}

struct AdminInventoryAdjustmentTicket: Sendable {
    let record: AdminPendingInventoryAdjustment
    let fresh: Bool
}

// One protected file contains only unresolved adjustments. The main actor serializes the
// read-modify-write across scenes. Save before sending, and clear only the matching request.
final class AdminInventoryAdjustmentJournal: Sendable {
    static let shared = AdminInventoryAdjustmentJournal()
    private let file: URL
    @MainActor private static var active: Set<String> = []

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("InventoryAdjustments", isDirectory: true)
        file = base.appendingPathComponent("pending.json")
    }

    @MainActor private func records() throws -> [AdminPendingInventoryAdjustment] {
        do {
            return try JSONDecoder().decode([AdminPendingInventoryAdjustment].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    @MainActor private func save(_ items: [AdminPendingInventoryAdjustment]) throws {
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        #if os(iOS)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        #endif
        let data = try JSONEncoder().encode(items)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    @MainActor func pending(_ context: AdminInventoryAdjustmentContext, balance: String) throws -> AdminPendingInventoryAdjustment? {
        try records().first { context.owns($0) && $0.input.balanceId == balance }
    }

    @MainActor func begin(_ input: AdminInventoryAdjustmentInput, in context: AdminInventoryAdjustmentContext,
                          retry: AdminPendingInventoryAdjustment? = nil, now: Date = Date()) throws -> AdminInventoryAdjustmentTicket {
        guard let id = input.balanceId, UUID(uuidString: id) != nil, UUID(uuidString: input.requestId) != nil else {
            throw AppError.validation("Vuelve a seleccionar el saldo que quieres ajustar.")
        }
        var items = try records()
        let existing = items.first { context.owns($0) && $0.input.balanceId == id }
        let record: AdminPendingInventoryAdjustment
        if let retry {
            guard context.owns(retry), retry == existing, retry.input == input else { throw APICommandError.contextChanged }
            guard retry.canRetry(at: now) else { throw AppError.validation("Revisa este ajuste en el historial antes de continuar.") }
            record = retry
        } else {
            guard existing == nil else {
                throw AppError.validation("Ya hay un ajuste por confirmar en este saldo. Abre el ajuste pendiente.")
            }
            record = AdminPendingInventoryAdjustment(server: context.server, organization: context.session.organizationId,
                        operatorId: context.session.userId, input: input, createdAt: now)
            items.append(record)
            try save(items)
        }
        guard Self.active.insert(lease(record)).inserted else { throw AppError.validation("Este ajuste ya se está enviando.") }
        return AdminInventoryAdjustmentTicket(record: record, fresh: existing == nil)
    }

    private func lease(_ record: AdminPendingInventoryAdjustment) -> String { file.path + "/" + record.input.requestId }

    @MainActor func finish(_ ticket: AdminInventoryAdjustmentTicket, resolved: Bool) throws {
        defer { Self.active.remove(lease(ticket.record)) }
        if resolved { try remove(ticket.record) }
    }

    @MainActor func acknowledge(_ record: AdminPendingInventoryAdjustment, in context: AdminInventoryAdjustmentContext) throws {
        guard context.owns(record) else { throw APICommandError.contextChanged }
        guard !Self.active.contains(lease(record)) else { throw AppError.validation("Espera a que termine el envío.") }
        try remove(record)
    }

    @MainActor private func remove(_ record: AdminPendingInventoryAdjustment) throws {
        var items = try records()
        guard let index = items.firstIndex(of: record) else { return }
        items.remove(at: index)
        try save(items)
    }
}
