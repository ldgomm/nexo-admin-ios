//
//  AdminAccessReviewViewModelTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 8/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Admin

@MainActor
final class AdminAccessReviewViewModelTests: XCTestCase {
    func testMissingPermissionMakesNoRequest() async {
        let repository = ReviewRepositoryStub()
        let model = AdminAccessReviewViewModel(repository: repository, organizationId: "org_review", permissions: [])
        await model.refresh()
        XCTAssertEqual(model.state, .forbidden)
        let calls = await repository.calls
        XCTAssertEqual(calls, 0)
    }

    func testBusinessFullAccessDoesNotImplyIdentityAdministration() {
        XCTAssertFalse(AdminAccessReviewPolicy.canRead(["business.full_access"]))
        XCTAssertFalse(AdminAccessReviewPolicy.canRead(["credentials.users.view"]))
        XCTAssertTrue(AdminAccessReviewPolicy.canRead(["credentials.access_review.view"]))
        XCTAssertTrue(AdminAccessReviewPolicy.canRead(["admin.full_access"]))
    }

    func testSuccessfulEmptyResponseIsLoadedWithoutClaimingReadiness() async {
        let model = makeModel(ReviewRepositoryStub())
        await model.refresh()
        guard case .loaded(let snapshot) = model.state else { return XCTFail("Expected loaded response") }
        XCTAssertTrue(snapshot.memberships.isEmpty)
        XCTAssertTrue(snapshot.availableActions.isEmpty)
        XCTAssertEqual(snapshot.mode, "READ_ONLY")
    }

    func testForeignOrganizationCannotBeDisplayed() async {
        let repository = ReviewRepositoryStub()
        await repository.setData(reviewFixture.replacingOccurrences(of: "org_review", with: "org_foreign"))
        let model = makeModel(repository)
        await model.refresh()
        guard case .failed = model.state else { return XCTFail("Expected organization mismatch") }
    }

    func testMissingCollectionIsAnErrorInsteadOfAnEmptyCollection() async {
        let repository = ReviewRepositoryStub()
        await repository.setData(reviewFixture.replacingOccurrences(of: "\"sessions\":[],", with: ""))
        let model = makeModel(repository)
        await model.refresh()
        guard case .failed = model.state else { return XCTFail("Expected decoding failure") }
    }

    func testFailedRefreshClearsPreviouslyLoadedData() async {
        let repository = ReviewRepositoryStub()
        let model = makeModel(repository)
        await model.refresh()
        guard case .loaded = model.state else { return XCTFail("Expected initial success") }
        await repository.failNextRead()
        await model.refresh()
        guard case .failed = model.state else { return XCTFail("Stale data survived a failed refresh") }
    }

    func testUnsupportedSchemaAndMutationContractFailClosed() async {
        for invalid in [
            reviewFixture.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":2"),
            reviewFixture.replacingOccurrences(of: "\"availableActions\":[]", with: "\"availableActions\":[\"grant\"]")
        ] {
            let repository = ReviewRepositoryStub()
            await repository.setData(invalid)
            let model = makeModel(repository)
            await model.refresh()
            guard case .failed = model.state else { return XCTFail("Expected contract rejection") }
        }
    }

    func testRetryAfterFailureReadsAgain() async {
        let repository = ReviewRepositoryStub()
        await repository.failNextRead()
        let model = makeModel(repository)
        await model.refresh()
        guard case .failed = model.state else { return XCTFail("Expected failure") }
        await model.refresh()
        guard case .loaded = model.state else { return XCTFail("Expected successful retry") }
        let calls = await repository.calls
        XCTAssertEqual(calls, 2)
    }

    func testRolePermissionHistoryUsesDistinctIdentities() throws {
        let json = """
        [{"code":"test.view","label":"Test","status":"ACTIVE","grantedAt":"2026-08-01","revokedAt":"2026-08-10"},
         {"code":"test.view","label":"Test","status":"ACTIVE","grantedAt":"2026-08-11","revokedAt":null}]
        """
        let records = try JSONDecoder().decode([AdminAccessReviewRolePermission].self, from: Data(json.utf8))
        XCTAssertNotEqual(records[0].id, records[1].id)
    }

    private func makeModel(_ repository: ReviewRepositoryStub) -> AdminAccessReviewViewModel {
        AdminAccessReviewViewModel(repository: repository, organizationId: "org_review", permissions: ["credentials.access_review.view"])
    }
}

private let reviewFixture = """
{"schemaVersion":1,"organizationId":"org_review","generatedAt":"2026-09-08T20:00:00Z",
 "mode":"READ_ONLY","availableActions":[],"memberships":[],"roles":[],"permissions":[],
 "sessions":[],"assignments":[],"segregationRules":[],"reviews":[]}
"""

private actor ReviewRepositoryStub: AdminAccessReviewReading {
    private var data = Data(reviewFixture.utf8)
    private var failNext = false
    private(set) var calls = 0

    func setData(_ value: String) { data = Data(value.utf8) }
    func failNextRead() { failNext = true }
    func accessReviewSnapshot() async throws -> AdminAccessReviewSnapshot {
        calls += 1
        if failNext { failNext = false; throw AdminAccessReviewError.unavailable }
        return try JSONDecoder().decode(AdminAccessReviewSnapshot.self, from: data)
    }
}

@MainActor
final class AdminPeriodicReviewTests: XCTestCase {
    private func data(_ name: String) -> Data { Data(base64Encoded: PeriodicSamples.values[name]!)! }
    private func workspace() throws -> AdminPeriodicWorkspace { try JSONDecoder().decode(AdminPeriodicWorkspace.self, from: data("workspace")) }
    private func authority() throws -> AdminMembershipAuthority {
        let value = try workspace()
        return AdminMembershipAuthority(actor: .init(organizationId: value.organizationId, userId: "usr_review_creator", membershipId: value.actorMembershipId), sessionId: "test-session", permissions: ["credentials.access_review.view", "credentials.access_review.manage"])
    }
    func testActualPostgreSQLWorkspaceAndClosedExportDecode() throws {
        let value = try workspace()
        try value.validate(organization: value.organizationId, actorMembership: value.actorMembershipId)
        XCTAssertEqual(value.campaigns.count, 1)
        XCTAssertEqual(value.campaigns[0].targets[0].assignment.permissions[0].code, "business.catalog.view")
        let receipt = try JSONDecoder().decode(AdminPeriodicReceipt.self, from: data("export"))
        XCTAssertFalse(try receipt.exportData().isEmpty)
    }
    func testForeignOrganizationAndActorAreRejected() throws {
        let value = try workspace()
        XCTAssertThrowsError(try value.validate(organization: "foreign", actorMembership: value.actorMembershipId))
        XCTAssertThrowsError(try value.validate(organization: value.organizationId, actorMembership: "foreign"))
    }
    func testExportCannotIgnoreContentHash() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data("export")) as? [String: Any])
        object["content"] = "{}"
        let receipt = try JSONDecoder().decode(AdminPeriodicReceipt.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertThrowsError(try receipt.exportData())
    }
    func testClosedCampaignRequiresEveryDecision() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data("workspace")) as? [String: Any])
        var campaigns = try XCTUnwrap(object["campaigns"] as? [[String: Any]])
        campaigns[0]["status"] = "CLOSED"; object["campaigns"] = campaigns
        let value = try JSONDecoder().decode(AdminPeriodicWorkspace.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertThrowsError(try value.validate(organization: value.organizationId, actorMembership: value.actorMembershipId))
    }
    func testUnknownActionAndScopeHeadersAreRejected() throws {
        let auth = try authority()
        let unknown = AdminPeriodicCommand(id: UUID().uuidString, actor: auth.actor, sessionId: auth.sessionId, action: "GRANT", headers: [:])
        XCTAssertThrowsError(try unknown.endpoint(context: auth.transport))
        let invalid = AdminPeriodicCommand(id: UUID().uuidString, actor: auth.actor, sessionId: auth.sessionId, action: "EXPORT", headers: ["X-Review-Campaign-Id": UUID().uuidString, "X-Organization-Id": "other"])
        XCTAssertThrowsError(try invalid.endpoint(context: auth.transport))
    }
    func testRetryPreservesStoredIntentAcrossViewRecreation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let auth = try authority(); let stub = PeriodicFailureStub(value: try workspace())
        let model = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: directory)
        await model.refresh(current: { auth })
        await model.run(action: "CREATE", headers: ["X-Review-Membership-Id": "member", "X-Review-Reviewer-Membership-Id": "reviewer", "X-Review-Due-At": "2099-01-01T00:00:00Z"], current: { auth })
        let first = try XCTUnwrap(model.pending)
        let restored = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: directory)
        XCTAssertEqual(first, restored.pending)
        await restored.retry(current: { auth })
        let commands = await stub.commands
        XCTAssertEqual(commands.map(\.id), [first.id, first.id])
        XCTAssertNil(restored.exportedData)
    }
    func testCorruptPendingJournalBlocksAnotherCommand() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let auth = try authority(); let stub = PeriodicFailureStub(value: try workspace())
        let model = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: directory)
        await model.refresh(current: { auth })
        let headers = ["X-Review-Membership-Id": "member", "X-Review-Reviewer-Membership-Id": "reviewer", "X-Review-Due-At": "2099-01-01T00:00:00Z"]
        await model.run(action: "CREATE", headers: headers, current: { auth })
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("invalid".utf8).write(to: file)
        let restored = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: directory)
        XCTAssertTrue(restored.journalBlocked)
        await restored.refresh(current: { auth })
        await restored.run(action: "CREATE", headers: headers, current: { auth })
        let commands = await stub.commands
        XCTAssertEqual(commands.count, 1)
    }
    func testChangedContextDoesNotSendOrPublishOldWorkspace() async throws {
        let auth = try authority(); let stub = PeriodicFailureStub(value: try workspace())
        let model = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        await model.refresh(current: { nil })
        XCTAssertNil(model.workspace)
        let calls = await stub.reads
        XCTAssertEqual(calls, 0)
    }
    func testContextChangedDuringReadDiscardsReceivedWorkspace() async throws {
        let auth = try authority(); let stub = PeriodicFailureStub(value: try workspace())
        let model = AdminPeriodicReviewViewModel(repository: stub, authority: auth, journalDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var contextReads = 0
        await model.refresh(current: { contextReads += 1; return contextReads == 1 ? auth : nil })
        let calls = await stub.reads
        XCTAssertEqual(calls, 1); XCTAssertNil(model.workspace)
    }
}
private actor PeriodicFailureStub: AdminPeriodicReviewRepository {
    let value: AdminPeriodicWorkspace
    var commands: [AdminPeriodicCommand] = []
    var reads = 0
    init(value: AdminPeriodicWorkspace) { self.value = value }
    func periodicReviewWorkspace() async throws -> AdminPeriodicWorkspace { reads += 1; return value }
    func executePeriodicReview(_ command: AdminPeriodicCommand, context: APICommandContext) async throws -> AdminPeriodicReceipt {
        commands.append(command); throw URLError(.timedOut)
    }
}

private enum PeriodicSamples {
 static let values: [String: String] = [
  "workspace": "eyJjYW1wYWlnbnMiOlt7ImR1ZUF0IjoiMjAyNi0xMC0zMVQwMjoxNjoxMCswMDowMCIsInN0YXR1cyI6Ik9QRU4iLCJ0YXJnZXRzIjpbeyJpZCI6IjlkMjdlN2FlLTU2YzUtNGI5ZC04NDAwLWU2NjE5ZTA1MjcyNCIsImF1ZGl0SWQiOm51bGwsImRlY2lzaW9uIjpudWxsLCJkZWNpZGVkQXQiOm51bGwsImFzc2lnbm1lbnQiOnsicG9saWN5IjpbXSwicm9sZUlkIjoicm9sZV9yZXZpZXdfc3ViamVjdCIsInJvbGVDb2RlIjoiUkVWSUVXX1NVQkpFQ1QiLCJyb2xlSGFzaCI6IjhlYzkzNDQ5NWQwYTU2NmU5Y2U0NTJlMzg3Y2NlMjg1ZDgzNjNlMGZkOWY1YmI1YzRhZmQwMjIyYWJlMjVkMzMiLCJyb2xlVXVpZCI6IjAwMDAwMDAwLTAwMDAtMDAwMC0wMDAwLTAwMDAwMDA0Yzc3MyIsInJldm9rZWRBdCI6bnVsbCwic2NvcGVSb3dzIjpbXSwiYXNzaWduZWRBdCI6IjIwMjYtMTAtMzBUMDE6MTY6MTAuMTA5KzAwOjAwIiwicm9sZVN0YXR1cyI6IkFDVElWRSIsInZhbGlkVW50aWwiOm51bGwsInBlcm1pc3Npb25zIjpbeyJjb2RlIjoiYnVzaW5lc3MuY2F0YWxvZy52aWV3Iiwic3RhdHVzIjoiQUNUSVZFIiwiZ3JhbnRlZEF0IjoiMjAyNi0xMC0zMFQwMToxNjoxMC4xMDkrMDA6MDAiLCJyZXZva2VkQXQiOm51bGx9XSwicm9sZVZhbGlkVG8iOm51bGwsInJvbGVWYWxpZEZyb20iOiIyMDI2LTEwLTI5Iiwic2NvcGVkR3JhbnRJZCI6bnVsbH0sInJldm9jYXRpb25SZWNlaXB0IjpudWxsfV0sInZlcnNpb24iOjAsImNyZWF0ZWRBdCI6IjIwMjYtMTAtMzBUMDI6MTY6MTAuMTk1KzAwOjAwIiwiY3JlYXRlZEJ5IjoidXNyX3Jldmlld19jcmVhdG9yIiwiY2FtcGFpZ25JZCI6IjE4ZjAwM2FlLWNjZWQtNDNlMS1hYzY4LTVjZTM4NjUzZjgzNSIsIm1lbWJlcnNoaXBJZCI6Im1lbV9yZXZpZXdfc3ViamVjdCIsInNjaGVtYVZlcnNpb24iOjEsIm9yZ2FuaXphdGlvbklkIjoib3JnX2FsdG9zX2RlbF9tdXJjb19zdGFnaW5nIiwicmV2aWV3ZXJNZW1iZXJzaGlwSWQiOiJtZW1fcmV2aWV3X3Jldmlld2VyIn1dLCJtZW1iZXJzaGlwcyI6W3siaWQiOiJtZW1fb3duZXIiLCJ1c2VySWQiOiJ1c3Jfc3RhZ2luZ19vd25lciIsInJldmlld2VyQ2FuZGlkYXRlIjpmYWxzZX0seyJpZCI6Im1lbV9yZXZpZXdfY3JlYXRvciIsInVzZXJJZCI6InVzcl9yZXZpZXdfY3JlYXRvciIsInJldmlld2VyQ2FuZGlkYXRlIjp0cnVlfSx7ImlkIjoibWVtX3Jldmlld19yZWFkZXIiLCJ1c2VySWQiOiJ1c3JfcmV2aWV3X3JlYWRlciIsInJldmlld2VyQ2FuZGlkYXRlIjpmYWxzZX0seyJpZCI6Im1lbV9yZXZpZXdfcmV2aWV3ZXIiLCJ1c2VySWQiOiJ1c3JfcmV2aWV3X3Jldmlld2VyIiwicmV2aWV3ZXJDYW5kaWRhdGUiOnRydWV9LHsiaWQiOiJtZW1fcmV2aWV3X3N1YmplY3QiLCJ1c2VySWQiOiJ1c3JfcmV2aWV3X3N1YmplY3QiLCJyZXZpZXdlckNhbmRpZGF0ZSI6ZmFsc2V9XSwic2NoZW1hVmVyc2lvbiI6MSwib3JnYW5pemF0aW9uSWQiOiJvcmdfYWx0b3NfZGVsX211cmNvX3N0YWdpbmciLCJhdmFpbGFibGVBY3Rpb25zIjpbIkNSRUFURSIsIkRFQ0lERSIsIkNMT1NFIiwiQ0FOQ0VMIiwiRVhQT1JUIl0sImFjdG9yTWVtYmVyc2hpcElkIjoibWVtX3Jldmlld19jcmVhdG9yIn0=",
  "decision": "eyJhY3Rpb24iOiJERUNJREUiLCJzdGF0dXMiOiJPUEVOIiwiYXVkaXRJZCI6IjM0ODU0MTE5LTUzOGEtNDJhMS05OWU4LWIwYTM2ZjBmZTM1OCIsInZlcnNpb24iOjEsImRlY2lzaW9uIjoiUkVUQUlOIiwidGFyZ2V0SWQiOiI5ZDI3ZTdhZS01NmM1LTRiOWQtODQwMC1lNjYxOWUwNTI3MjQiLCJjb21tYW5kSWQiOiI5NzNlODI1Mi1jYzBjLTQ1MWQtODIzMi04Y2MxZDllMjVkNjYiLCJjYW1wYWlnbklkIjoiMThmMDAzYWUtY2NlZC00M2UxLWFjNjgtNWNlMzg2NTNmODM1IiwibWVtYmVyc2hpcElkIjoibWVtX3Jldmlld19zdWJqZWN0Iiwic2NoZW1hVmVyc2lvbiI6MSwib3JnYW5pemF0aW9uSWQiOiJvcmdfYWx0b3NfZGVsX211cmNvX3N0YWdpbmciLCJyZXZpZXdlck1lbWJlcnNoaXBJZCI6Im1lbV9yZXZpZXdfcmV2aWV3ZXIifQ==",
  "closed": "eyJhY3Rpb24iOiJDTE9TRSIsInN0YXR1cyI6IkNMT1NFRCIsImF1ZGl0SWQiOiI5M2Y1YjBhMy03OTFkLTQ2MTctYWRjNC0zMGViMTljZThkNWQiLCJ2ZXJzaW9uIjoyLCJkZWNpc2lvbiI6bnVsbCwidGFyZ2V0SWQiOm51bGwsImNvbW1hbmRJZCI6IjRlODM0NWJkLTlhNzgtNDg1MC1hOGVjLWFjMjQ2NDBjMTU0NSIsImNhbXBhaWduSWQiOiIxOGYwMDNhZS1jY2VkLTQzZTEtYWM2OC01Y2UzODY1M2Y4MzUiLCJtZW1iZXJzaGlwSWQiOiJtZW1fcmV2aWV3X3N1YmplY3QiLCJzY2hlbWFWZXJzaW9uIjoxLCJvcmdhbml6YXRpb25JZCI6Im9yZ19hbHRvc19kZWxfbXVyY29fc3RhZ2luZyIsInJldmlld2VyTWVtYmVyc2hpcElkIjoibWVtX3Jldmlld19yZXZpZXdlciJ9",
  "export": "eyJhY3Rpb24iOiJFWFBPUlQiLCJzaGEyNTYiOiJlYTcyN2QzODE2ODk0M2Q1Y2MzM2FjMzRjY2IzNTkwYTQ1MDk2MmQyMmE2OGVlZjAzZmIxNmViZjBiNTA1OTI4Iiwic3RhdHVzIjoiQ0xPU0VEIiwiYXVkaXRJZCI6ImZkYzVmZjhhLWE3ODctNDY4Yy05NjA1LTBmNmY5MjYzNWI1ZCIsImNvbnRlbnQiOiJ7XCJkdWVBdFwiOiBcIjIwMjYtMTAtMzFUMDI6MTY6MTArMDA6MDBcIiwgXCJzdGF0dXNcIjogXCJDTE9TRURcIiwgXCJ0YXJnZXRzXCI6IFt7XCJpZFwiOiBcIjlkMjdlN2FlLTU2YzUtNGI5ZC04NDAwLWU2NjE5ZTA1MjcyNFwiLCBcImF1ZGl0SWRcIjogXCIzNDg1NDExOS01MzhhLTQyYTEtOTllOC1iMGEzNmYwZmUzNThcIiwgXCJkZWNpc2lvblwiOiBcIlJFVEFJTlwiLCBcImRlY2lkZWRBdFwiOiBcIjIwMjYtMTAtMzBUMDI6MTY6MTAuNDUxKzAwOjAwXCIsIFwiYXNzaWdubWVudFwiOiB7XCJwb2xpY3lcIjogW10sIFwicm9sZUlkXCI6IFwicm9sZV9yZXZpZXdfc3ViamVjdFwiLCBcInJvbGVDb2RlXCI6IFwiUkVWSUVXX1NVQkpFQ1RcIiwgXCJyb2xlSGFzaFwiOiBcIjhlYzkzNDQ5NWQwYTU2NmU5Y2U0NTJlMzg3Y2NlMjg1ZDgzNjNlMGZkOWY1YmI1YzRhZmQwMjIyYWJlMjVkMzNcIiwgXCJyb2xlVXVpZFwiOiBcIjAwMDAwMDAwLTAwMDAtMDAwMC0wMDAwLTAwMDAwMDA0Yzc3M1wiLCBcInJldm9rZWRBdFwiOiBudWxsLCBcInNjb3BlUm93c1wiOiBbXSwgXCJhc3NpZ25lZEF0XCI6IFwiMjAyNi0xMC0zMFQwMToxNjoxMC4xMDkrMDA6MDBcIiwgXCJyb2xlU3RhdHVzXCI6IFwiQUNUSVZFXCIsIFwidmFsaWRVbnRpbFwiOiBudWxsLCBcInBlcm1pc3Npb25zXCI6IFt7XCJjb2RlXCI6IFwiYnVzaW5lc3MuY2F0YWxvZy52aWV3XCIsIFwic3RhdHVzXCI6IFwiQUNUSVZFXCIsIFwiZ3JhbnRlZEF0XCI6IFwiMjAyNi0xMC0zMFQwMToxNjoxMC4xMDkrMDA6MDBcIiwgXCJyZXZva2VkQXRcIjogbnVsbH1dLCBcInJvbGVWYWxpZFRvXCI6IG51bGwsIFwicm9sZVZhbGlkRnJvbVwiOiBcIjIwMjYtMTAtMjlcIiwgXCJzY29wZWRHcmFudElkXCI6IG51bGx9LCBcInJldm9jYXRpb25SZWNlaXB0XCI6IG51bGx9XSwgXCJ2ZXJzaW9uXCI6IDIsIFwiY3JlYXRlZEF0XCI6IFwiMjAyNi0xMC0zMFQwMjoxNjoxMC4xOTUrMDA6MDBcIiwgXCJjcmVhdGVkQnlcIjogXCJ1c3JfcmV2aWV3X2NyZWF0b3JcIiwgXCJjYW1wYWlnbklkXCI6IFwiMThmMDAzYWUtY2NlZC00M2UxLWFjNjgtNWNlMzg2NTNmODM1XCIsIFwibWVtYmVyc2hpcElkXCI6IFwibWVtX3Jldmlld19zdWJqZWN0XCIsIFwic2NoZW1hVmVyc2lvblwiOiAxLCBcIm9yZ2FuaXphdGlvbklkXCI6IFwib3JnX2FsdG9zX2RlbF9tdXJjb19zdGFnaW5nXCIsIFwicmV2aWV3ZXJNZW1iZXJzaGlwSWRcIjogXCJtZW1fcmV2aWV3X3Jldmlld2VyXCJ9IiwidmVyc2lvbiI6MiwiZGVjaXNpb24iOm51bGwsInRhcmdldElkIjpudWxsLCJjb21tYW5kSWQiOiIyYjg4YzkyNS0yMWUwLTQ3YmMtODg0ZC1iYmEwYjZkYmMyODAiLCJjYW1wYWlnbklkIjoiMThmMDAzYWUtY2NlZC00M2UxLWFjNjgtNWNlMzg2NTNmODM1IiwiY29udGVudFR5cGUiOiJhcHBsaWNhdGlvbi9qc29uIiwibWVtYmVyc2hpcElkIjoibWVtX3Jldmlld19zdWJqZWN0Iiwic2NoZW1hVmVyc2lvbiI6MSwib3JnYW5pemF0aW9uSWQiOiJvcmdfYWx0b3NfZGVsX211cmNvX3N0YWdpbmciLCJyZXZpZXdlck1lbWJlcnNoaXBJZCI6Im1lbV9yZXZpZXdfcmV2aWV3ZXIifQ==",
  "final": "eyJjYW1wYWlnbnMiOlt7ImR1ZUF0IjoiMjAyNi0xMC0zMVQwMjoxNjoxMCswMDowMCIsInN0YXR1cyI6IkNMT1NFRCIsInRhcmdldHMiOlt7ImlkIjoiOWQyN2U3YWUtNTZjNS00YjlkLTg0MDAtZTY2MTllMDUyNzI0IiwiYXVkaXRJZCI6IjM0ODU0MTE5LTUzOGEtNDJhMS05OWU4LWIwYTM2ZjBmZTM1OCIsImRlY2lzaW9uIjoiUkVUQUlOIiwiZGVjaWRlZEF0IjoiMjAyNi0xMC0zMFQwMjoxNjoxMC40NTErMDA6MDAiLCJhc3NpZ25tZW50Ijp7InBvbGljeSI6W10sInJvbGVJZCI6InJvbGVfcmV2aWV3X3N1YmplY3QiLCJyb2xlQ29kZSI6IlJFVklFV19TVUJKRUNUIiwicm9sZUhhc2giOiI4ZWM5MzQ0OTVkMGE1NjZlOWNlNDUyZTM4N2NjZTI4NWQ4MzYzZTBmZDlmNWJiNWM0YWZkMDIyMmFiZTI1ZDMzIiwicm9sZVV1aWQiOiIwMDAwMDAwMC0wMDAwLTAwMDAtMDAwMC0wMDAwMDAwNGM3NzMiLCJyZXZva2VkQXQiOm51bGwsInNjb3BlUm93cyI6W10sImFzc2lnbmVkQXQiOiIyMDI2LTEwLTMwVDAxOjE2OjEwLjEwOSswMDowMCIsInJvbGVTdGF0dXMiOiJBQ1RJVkUiLCJ2YWxpZFVudGlsIjpudWxsLCJwZXJtaXNzaW9ucyI6W3siY29kZSI6ImJ1c2luZXNzLmNhdGFsb2cudmlldyIsInN0YXR1cyI6IkFDVElWRSIsImdyYW50ZWRBdCI6IjIwMjYtMTAtMzBUMDE6MTY6MTAuMTA5KzAwOjAwIiwicmV2b2tlZEF0IjpudWxsfV0sInJvbGVWYWxpZFRvIjpudWxsLCJyb2xlVmFsaWRGcm9tIjoiMjAyNi0xMC0yOSIsInNjb3BlZEdyYW50SWQiOm51bGx9LCJyZXZvY2F0aW9uUmVjZWlwdCI6bnVsbH1dLCJ2ZXJzaW9uIjoyLCJjcmVhdGVkQXQiOiIyMDI2LTEwLTMwVDAyOjE2OjEwLjE5NSswMDowMCIsImNyZWF0ZWRCeSI6InVzcl9yZXZpZXdfY3JlYXRvciIsImNhbXBhaWduSWQiOiIxOGYwMDNhZS1jY2VkLTQzZTEtYWM2OC01Y2UzODY1M2Y4MzUiLCJtZW1iZXJzaGlwSWQiOiJtZW1fcmV2aWV3X3N1YmplY3QiLCJzY2hlbWFWZXJzaW9uIjoxLCJvcmdhbml6YXRpb25JZCI6Im9yZ19hbHRvc19kZWxfbXVyY29fc3RhZ2luZyIsInJldmlld2VyTWVtYmVyc2hpcElkIjoibWVtX3Jldmlld19yZXZpZXdlciJ9XSwibWVtYmVyc2hpcHMiOlt7ImlkIjoibWVtX293bmVyIiwidXNlcklkIjoidXNyX3N0YWdpbmdfb3duZXIiLCJyZXZpZXdlckNhbmRpZGF0ZSI6ZmFsc2V9LHsiaWQiOiJtZW1fcmV2aWV3X2NyZWF0b3IiLCJ1c2VySWQiOiJ1c3JfcmV2aWV3X2NyZWF0b3IiLCJyZXZpZXdlckNhbmRpZGF0ZSI6dHJ1ZX0seyJpZCI6Im1lbV9yZXZpZXdfcmVhZGVyIiwidXNlcklkIjoidXNyX3Jldmlld19yZWFkZXIiLCJyZXZpZXdlckNhbmRpZGF0ZSI6ZmFsc2V9LHsiaWQiOiJtZW1fcmV2aWV3X3Jldmlld2VyIiwidXNlcklkIjoidXNyX3Jldmlld19yZXZpZXdlciIsInJldmlld2VyQ2FuZGlkYXRlIjp0cnVlfSx7ImlkIjoibWVtX3Jldmlld19zdWJqZWN0IiwidXNlcklkIjoidXNyX3Jldmlld19zdWJqZWN0IiwicmV2aWV3ZXJDYW5kaWRhdGUiOmZhbHNlfV0sInNjaGVtYVZlcnNpb24iOjEsIm9yZ2FuaXphdGlvbklkIjoib3JnX2FsdG9zX2RlbF9tdXJjb19zdGFnaW5nIiwiYXZhaWxhYmxlQWN0aW9ucyI6WyJDUkVBVEUiLCJERUNJREUiLCJDTE9TRSIsIkNBTkNFTCIsIkVYUE9SVCJdLCJhY3Rvck1lbWJlcnNoaXBJZCI6Im1lbV9yZXZpZXdfcmV2aWV3ZXIifQ==",
 ]
}
