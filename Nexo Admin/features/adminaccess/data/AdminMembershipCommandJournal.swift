//
//  AdminMembershipCommandJournal.swift
//  Nexo Admin
//
//  Created by José Ruiz on 9/9/26.
//

import CryptoKit
import Foundation

struct AdminMembershipCommandRecord: Codable, Equatable {
    let command: AdminMembershipCommand
    var receipt: AdminMembershipReceipt?
}

@MainActor
protocol AdminMembershipCommandJournaling: AnyObject {
    func load(actor: AdminMembershipActor, membershipId: String) throws -> AdminMembershipCommandRecord?
    func save(_ record: AdminMembershipCommandRecord) throws
    func archive(_ record: AdminMembershipCommandRecord) throws
    func acquire(actor: AdminMembershipActor, membershipId: String) -> Bool
    func release(actor: AdminMembershipActor, membershipId: String)
}

// Only public intent/receipt identifiers are persisted. Credentials are never included.
// An unreadable journal blocks new commands instead of silently losing an uncertain intent.
@MainActor
final class AdminMembershipCommandJournal: AdminMembershipCommandJournaling {
    static let shared = AdminMembershipCommandJournal()
    private static var leases: Set<String> = []
    private let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MembershipCommands", isDirectory: true)
    }

    private func key(actor: AdminMembershipActor, membershipId: String) -> String {
        let data = try! JSONEncoder().encode([actor.organizationId, actor.userId, actor.membershipId, membershipId])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func file(actor: AdminMembershipActor, membershipId: String) -> URL {
        root.appendingPathComponent(key(actor: actor, membershipId: membershipId) + ".json")
    }

    func load(actor: AdminMembershipActor, membershipId: String) throws -> AdminMembershipCommandRecord? {
        let url = file(actor: actor, membershipId: membershipId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let value = try JSONDecoder().decode(AdminMembershipCommandRecord.self, from: Data(contentsOf: url))
        try value.command.validate()
        guard value.command.actor == actor, value.command.membershipId == membershipId else {
            throw APICommandError.contextChanged
        }
        if let receipt = value.receipt { try receipt.validate(command: value.command) }
        return value
    }

    private func write(_ record: AdminMembershipCommandRecord, to url: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let data = try JSONEncoder().encode(record)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func save(_ record: AdminMembershipCommandRecord) throws {
        try record.command.validate()
        if let existing = try load(actor: record.command.actor, membershipId: record.command.membershipId) {
            guard existing.command == record.command,
                  existing.receipt == nil || existing.receipt == record.receipt else {
                throw APICommandError.invalidRequest
            }
        }
        if let receipt = record.receipt { try receipt.validate(command: record.command) }
        try write(record, to: file(actor: record.command.actor, membershipId: record.command.membershipId))
    }

    func archive(_ record: AdminMembershipCommandRecord) throws {
        guard try load(actor: record.command.actor, membershipId: record.command.membershipId) == record else {
            throw APICommandError.invalidRequest
        }
        // Keep a durable local record even when the user ends tracking without a receipt.
        let target = root.appendingPathComponent("history-" + record.command.id + ".json")
        try write(record, to: target)
        try FileManager.default.removeItem(at: file(actor: record.command.actor, membershipId: record.command.membershipId))
    }

    func acquire(actor: AdminMembershipActor, membershipId: String) -> Bool {
        Self.leases.insert(file(actor: actor, membershipId: membershipId).path).inserted
    }

    func release(actor: AdminMembershipActor, membershipId: String) {
        Self.leases.remove(file(actor: actor, membershipId: membershipId).path)
    }
}
