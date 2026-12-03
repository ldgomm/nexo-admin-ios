import Foundation
import XCTest
@testable import Nexo_Admin

extension XCTestCase {
    func warehouseTestDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
}

@MainActor final class AdminWarehouseRecoveryTests: XCTestCase {
    private let draft = WarehouseRegistrationDraft(branchId: "br_pilot", code: "ALM-02", name: "Almacén de café")
    private let selection = WarehouseDefaultSelection(branchId: "br", warehouseId: "cocina_legacy")

    private func pendingRegistration(_ dir: URL, _ http: WarehouseRegistrationHTTP) async throws -> PendingWarehouseCommand {
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let journal = WarehouseCommandJournal(directory: dir)
        let model = AdminWarehouseRegistrationModel(journal: journal)
        await model.review(draft, client: client, origin: http.scope)
        http.lost = true
        await model.confirm(client: client, origin: http.scope)
        XCTAssertTrue(model.uncertain)
        let scope = try WarehouseCommandScope(client: http, origin: http.scope, branch: draft.branchId, action: .register)
        return try XCTUnwrap(journal.pending(in: scope))
    }

    func testWarehouseRegistrationRecoversTheOriginalRequestAfterReopeningAndRelogin() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let entry = try await pendingRegistration(dir, http)
        let old = try XCTUnwrap(http.sent.last)
        http.scope = .init(organizationId: http.scope.organizationId, userId: http.scope.userId, sessionId: "reopened")
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let journal = WarehouseCommandJournal(directory: dir)
        let restored = AdminWarehouseRegistrationModel(journal: journal)
        restored.restore(branchId: draft.branchId, client: client, origin: http.scope)
        XCTAssertTrue(restored.uncertain)
        XCTAssertEqual(restored.intent?.draft, draft)
        XCTAssertEqual(restored.intent?.key, entry.key)
        XCTAssertEqual(restored.intent?.origin, http.scope)
        XCTAssertEqual(http.sent.count, 2)
        restored.edit()
        await restored.confirm(client: client, origin: http.scope)
        let replay = try XCTUnwrap(http.sent.last)
        XCTAssertEqual(replay.0.warehouseCommandContext, http.scope)
        XCTAssertEqual(old.0.idempotencyKey, replay.0.idempotencyKey)
        XCTAssertTrue(NSDictionary(dictionary: old.1).isEqual(to: replay.1))
        XCTAssertEqual(restored.receipt?.requestId, entry.key)
        XCTAssertNil(try journal.pending(in: entry.scope))
        await restored.confirm(client: client, origin: http.scope)
        XCTAssertEqual(http.sent.count, 3)
    }

    func testWarehouseDefaultRestoresFirstAssignmentOnlyAfterConfirmationAndValidatesItsReceipt() async throws {
        let dir = warehouseTestDirectory(), http = BranchDefaultHTTP()
        http.current = nil
        let client = AdminWarehouseDefaultClient(apiClient: http)
        let model = AdminWarehouseDefaultModel(journal: .init(directory: dir))
        await model.select(selection, client: client, origin: http.origin)
        let key = try XCTUnwrap(model.review?.key)
        let reopened = AdminWarehouseDefaultModel(journal: .init(directory: dir))
        reopened.restore(branchId: selection.branchId, client: client, origin: http.origin)
        XCTAssertNil(reopened.review)
        XCTAssertEqual(http.sent.count, 1)
        http.loseReceipt = true
        await model.confirm(client: client, origin: http.origin)
        reopened.restore(branchId: selection.branchId, client: client, origin: http.origin)
        XCTAssertTrue(reopened.uncertain)
        XCTAssertNil(try XCTUnwrap(reopened.review).result.current)
        XCTAssertEqual(reopened.review?.key, key)
        XCTAssertEqual(http.sent.count, 2)
        http.receiptOverride = ["previousWarehouseId": "wrong"]
        await reopened.confirm(client: client, origin: http.origin)
        XCTAssertNil(reopened.receipt)
        let fresh = AdminWarehouseDefaultModel(journal: .init(directory: dir))
        fresh.restore(branchId: selection.branchId, client: client, origin: http.origin)
        XCTAssertEqual(fresh.review?.key, key)
        http.receiptOverride = [:]
        await fresh.confirm(client: client, origin: http.origin)
        XCTAssertEqual(fresh.receipt?.requestId, key)
        XCTAssertEqual(http.sent.filter { $0.0.path == AdminWarehouseDefaultClient.previewPath }.count, 1)
        let attempts = http.sent.dropFirst()
        XCTAssertEqual(Set(attempts.compactMap { $0.0.idempotencyKey }), [key.uuidString.lowercased()])
        for attempt in attempts { XCTAssertTrue(NSDictionary(dictionary: attempt.1).isEqual(to: try XCTUnwrap(attempts.first).1)) }
        let final = AdminWarehouseDefaultModel(journal: .init(directory: dir))
        final.restore(branchId: selection.branchId, client: client, origin: http.origin)
        XCTAssertNil(final.review)
    }

    func testWarehouseRecoveryScopesStoredDetailsToServerOrganizationUserBranchAndAction() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let original = http.scope, server = http.inventoryServerURL
        http.scope = .init(organizationId: "org", userId: "user", sessionId: "private-test-session")
        http.inventoryServerURL = URL(string: "https://PILOT.example.invalid?session_marker=drop")!
        _ = try await pendingRegistration(dir, http)
        let data = try Data(contentsOf: dir.appendingPathComponent("pending-v1.json"))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("private-test-session"))
        XCTAssertFalse(text.contains("session_marker"))
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let restored = AdminWarehouseRegistrationModel(journal: .init(directory: dir))
        for (org, user, host, branch) in [("other","user",server,draft.branchId), ("org","other",server,draft.branchId),
                ("org","user",URL(string:"https://another.example.invalid")!,draft.branchId), ("org","user",server,"br_other")] {
            http.scope = .init(organizationId: org, userId: user, sessionId: "another-login")
            http.inventoryServerURL = host
            restored.restore(branchId: branch, client: client, origin: http.scope)
            XCTAssertNil(restored.intent)
            XCTAssertNil(restored.receipt)
        }
        http.scope = original
        http.inventoryServerURL = server
        let otherAction = AdminWarehouseDefaultModel(journal: .init(directory: dir))
        otherAction.restore(branchId: draft.branchId, client: .init(apiClient: http), origin: original)
        XCTAssertNil(otherAction.review)
        restored.restore(branchId: draft.branchId, client: client, origin: original)
        XCTAssertEqual(restored.intent?.draft, draft)
        XCTAssertEqual(http.sent.count, 2)
    }

    func testWarehouseConfirmationStopsBeforeTransportWhenTheJournalCannotBeSaved() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let model = AdminWarehouseRegistrationModel(journal: .init(directory: dir))
        await model.review(draft, client: client, origin: http.scope)
        XCTAssertNotNil(model.intent)
        let blocked = dir.deletingLastPathComponent().appendingPathComponent(dir.lastPathComponent, isDirectory: false)
        try Data("unavailable".utf8).write(to: blocked)
        await model.confirm(client: client, origin: http.scope)
        XCTAssertNil(model.receipt)
        XCTAssertNotNil(model.message)
        XCTAssertEqual(http.sent.count, 1)
        XCTAssertEqual(try Data(contentsOf: blocked), Data("unavailable".utf8))
    }

    func testWarehouseRecoveryPreservesAnUnreadableConfirmationAndBlocksReplacement() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        _ = try await pendingRegistration(dir, http)
        let file = dir.appendingPathComponent("pending-v1.json")
        let original = try String(contentsOf: file, encoding: .utf8)
        let damaged = original.replacingOccurrences(of: http.token, with: "invalid")
        XCTAssertNotEqual(damaged, original)
        try Data(damaged.utf8).write(to: file)
        let restored = AdminWarehouseRegistrationModel(journal: .init(directory: dir))
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        restored.restore(branchId: draft.branchId, client: client, origin: http.scope)
        await restored.review(draft, client: client, origin: http.scope)
        await restored.confirm(client: client, origin: http.scope)
        XCTAssertNil(restored.intent)
        XCTAssertNotNil(restored.message)
        XCTAssertEqual(http.sent.count, 2)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), damaged)
    }

    func testWarehouseRecoveryKeepsDeniedRequestsAndRemovesTheRejectedReview() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let entry = try await pendingRegistration(dir, http)
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let journal = WarehouseCommandJournal(directory: dir)
        let model = AdminWarehouseRegistrationModel(journal: journal)
        model.restore(branchId: draft.branchId, client: client, origin: http.scope)
        http.denied = .forbidden
        await model.confirm(client: client, origin: http.scope)
        XCTAssertNil(model.intent)
        XCTAssertEqual(try journal.pending(in: entry.scope), entry)
        http.denied = nil
        model.restore(branchId: draft.branchId, client: client, origin: http.scope)
        http.reject = true
        await model.confirm(client: client, origin: http.scope)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.intent)
        XCTAssertNil(try journal.pending(in: entry.scope))
    }

    func testWarehouseRecoveryDoesNotReinsertARequestFinishedByAnotherScene() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        let first = AdminWarehouseRegistrationModel(journal: .init(directory: dir))
        await first.review(draft, client: client, origin: http.scope)
        let staleKey = try XCTUnwrap(first.intent?.key)
        let entry = try await pendingRegistration(dir, http)
        XCTAssertNotEqual(staleKey, entry.key)
        let before = http.sent.count
        await first.confirm(client: client, origin: http.scope)
        XCTAssertEqual(first.intent?.key, entry.key)
        XCTAssertEqual(http.sent.count, before)
        let second = AdminWarehouseRegistrationModel(journal: .init(directory: dir))
        second.restore(branchId: draft.branchId, client: client, origin: http.scope)
        await first.confirm(client: client, origin: http.scope)
        XCTAssertEqual(first.receipt?.requestId, entry.key)
        await second.confirm(client: client, origin: http.scope)
        XCTAssertNil(second.receipt)
        XCTAssertNil(second.intent)
        XCTAssertEqual(http.sent.count, before + 1)
    }

    func testWarehouseJournalSerializesScenesAndClearsOnlyTheConfirmedAction() async throws {
        let dir = warehouseTestDirectory(), registration = WarehouseRegistrationHTTP(), other = BranchDefaultHTTP()
        let journal = WarehouseCommandJournal(directory: dir), second = WarehouseCommandJournal(directory: dir)
        let entry = try await pendingRegistration(dir, registration)
        let review = try await AdminWarehouseDefaultClient(apiClient: other).preview(selection, origin: other.origin)
        let scope = try WarehouseCommandScope(client: other, origin: other.origin, branch: selection.branchId, action: .branchDefault)
        let independent = PendingWarehouseCommand(scope: scope, key: UUID(), command: .branchDefault(review))
        let receipt: Int = try await journal.confirm(entry, recovering: true) {
            XCTAssertEqual(try second.pending(in: entry.scope), entry)
            do {
                try await second.confirm(entry, recovering: true) { XCTFail("La otra pantalla envió el comando") }
                XCTFail("Se admitió un envío simultáneo")
            } catch { XCTAssertEqual(error as? WarehouseRecoveryError, .inFlight) }
            do {
                let _: Void = try await second.confirm(independent, recovering: false) { throw URLError(.timedOut) }
                XCTFail("Faltó el error de transporte")
            } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
            return 19
        }
        XCTAssertEqual(receipt, 19)
        XCTAssertNil(try second.pending(in: entry.scope))
        XCTAssertEqual(try journal.pending(in: scope), independent)
    }

    func testWarehouseLateConfirmationCannotPublishIntoAnotherLoginOrLoseItsOriginalKey() async throws {
        let dir = warehouseTestDirectory(), http = WarehouseRegistrationHTTP()
        let journal = WarehouseCommandJournal(directory: dir), model = AdminWarehouseRegistrationModel(journal: journal)
        let client = AdminWarehouseRegistrationClient(apiClient: http)
        await model.review(draft, client: client, origin: http.scope)
        let key = try XCTUnwrap(model.intent?.key), owner = http.scope
        http.changeAfter = true
        await model.confirm(client: client, origin: owner)
        XCTAssertNil(model.receipt)
        XCTAssertNil(model.intent)
        let active = try http.currentReadContext()
        model.restore(branchId: draft.branchId, client: client, origin: active)
        XCTAssertNil(model.intent)
        http.changeAfter = false
        http.switched = false
        model.restore(branchId: draft.branchId, client: client, origin: owner)
        XCTAssertEqual(model.intent?.key, key)
        await model.confirm(client: client, origin: owner)
        XCTAssertEqual(model.receipt?.requestId, key)
        http.switched = true
        model.restore(branchId: draft.branchId, client: client, origin: try http.currentReadContext())
        XCTAssertNil(model.receipt)
    }
}
