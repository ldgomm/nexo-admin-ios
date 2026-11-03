//
//  AdminFoundationMapperTests.swift
//  Nexo Admin
//
//  Created by José Ruiz on 21/5/26.
//

import XCTest
@testable import Nexo_Admin

class AdminFoundationMapperTests: XCTestCase {
    func testBusinessContextMapperPreservesCriticalRevisionsAndModules() {
        let dto = BusinessContextResponseDTO(
            user: BusinessContextUserResponseDTO(id: "usr_1", displayName: "Admin", email: "admin@nexo.test"),
            organization: BusinessContextOrganizationResponseDTO(id: "org_1", legalName: "Altos", commercialName: "Altos", countryCode: "EC", taxId: "9999999999999", defaultCurrency: "USD", timezone: "America/Guayaquil"),
            branches: [BusinessContextBranchResponseDTO(id: "br_1", code: "001", name: "Matriz", type: "main", status: "active", main: true)],
            activeBranchId: "br_1",
            activities: [BusinessContextActivityResponseDTO(id: "act_1", activityType: "restaurant", workflowMode: "quick_sale", status: "active", requiresScheduling: false)],
            activeModules: ["core.sales", "foundation.idempotency"],
            effectivePermissions: [PermissionCatalog.modulesView],
            catalogRevision: "catrev_1",
            taxConfigurationRevision: "taxrev_1",
            realtime: BusinessContextRealtimeResponseDTO(enabled: false, sseUrl: "/api/v1/realtime/events")
        )

        let domain = dto.toDomain()

        XCTAssertEqual(domain.catalogRevision, "catrev_1")
        XCTAssertEqual(domain.taxConfigurationRevision, "taxrev_1")
        XCTAssertTrue(domain.activeModuleSet.contains("core.sales"))
        XCTAssertEqual(domain.activeBranch?.id, "br_1")
    }
}

import Foundation

private func foundationControlSample(organization: String = "org") -> Data {
    let items: [[String: Any]] = (1...11).map { i in
        ["code": String(format: "F%02d", i), "canonicalOwner": "foundation.test", "contractVersion": 1,
         "contractCurrent": true, "relations": [["relation": "foundation.test", "available": true,
            "boundaryOnly": false, "count": 0, "truncated": false]], "controls": [], "controlHistoryTruncated": false]
    }
    return try! JSONSerialization.data(withJSONObject: ["schemaVersion": 1,"organizationId": organization,
        "actorMembershipId": "mem","readOnly": true,"foundations": items])
}
@MainActor
private final class FoundationControlTestRepository: AdminFoundationControlRepository {
    var failure: AdminFoundationControlError?
    var delayed = false
    var pending: [CheckedContinuation<AdminFoundationControlWorkspace, Error>] = []
    func load(organizationId: String) async throws -> AdminFoundationControlWorkspace {
        if let failure { throw failure }
        if delayed { return try await withCheckedThrowingContinuation { pending.append($0) } }
        return try JSONDecoder().decode(AdminFoundationControlWorkspace.self, from: foundationControlSample(organization: organizationId))
    }
}
private final class FoundationControlURLProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((URLRequest) throws -> (Int, Data, [String: String]))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            do {
                let (status,body,headers) = try XCTUnwrap(Self.handler)(request)
                let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
    }
    override func stopLoading() {}
}
@MainActor
final class AdminFoundationControlTests: XCTestCase {
    func testAllElevenDecodeAndEmptyStateDoesNotClaimConfiguration() throws {
        let value = try JSONDecoder().decode(AdminFoundationControlWorkspace.self, from: foundationControlSample())
        try value.validate(organization: "org")
        XCTAssertEqual(value.foundations.count, 11)
        XCTAssertTrue(value.foundations.allSatisfy { !$0.hasOrganizationRecords && $0.controls.isEmpty })
        XCTAssertThrowsError(try value.validate(organization: "other"))
    }
    func testIncompleteDuplicateOrInflatedCountsAreRejected() throws {
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: foundationControlSample()) as? [String: Any])
        for mutation in 0...2 {
            var object = original
            var items = try XCTUnwrap(object["foundations"] as? [[String: Any]])
            if mutation == 0 { items.removeLast() }
            if mutation == 1 { items[1]["code"] = "F01" }
            if mutation == 2 { items[0]["relations"] = [["relation": "foundation.test","available": true,"boundaryOnly": false,"count": 10001,"truncated": false]] }
            object["foundations"] = items
            let value = try JSONDecoder().decode(AdminFoundationControlWorkspace.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try value.validate(organization: "org"))
        }
    }
    func testReadPermissionReachesBusinessWithoutOrganizationOverview() {
        let policy = AdminAuthorityPolicy(permissions: ["foundations.control.view"], roleCodes: [])
        XCTAssertTrue(policy.canAccess(.business))
        XCTAssertFalse(policy.canAccess(.fiscalSri))
    }
    func testRefreshDenialClearsDataAndCanRecover() async {
        let repository = FoundationControlTestRepository()
        let subject = AdminFoundationControlViewModel(repository: repository)
        await subject.load(organizationId: "org"); XCTAssertNotNil(subject.workspace)
        repository.failure = .rejected(403)
        await subject.load(organizationId: "org")
        XCTAssertNil(subject.workspace); XCTAssertFalse(subject.isLoading); XCTAssertNotNil(subject.message)
        repository.failure = nil
        await subject.load(organizationId: "org")
        XCTAssertEqual(subject.workspace?.foundations.count, 11); XCTAssertFalse(subject.isLoading)
    }
    func testLateResponseCannotRestoreInvalidatedData() async throws {
        let repository = FoundationControlTestRepository(); repository.delayed = true
        let model = AdminFoundationControlViewModel(repository: repository)
        let task = Task { await model.load(organizationId: "org") }
        for _ in 0..<100 where repository.pending.isEmpty { await Task.yield() }
        let continuation = try XCTUnwrap(repository.pending.first)
        model.invalidate()
        continuation.resume(returning: try JSONDecoder().decode(AdminFoundationControlWorkspace.self, from: foundationControlSample()))
        await task.value
        XCTAssertNil(model.workspace); XCTAssertFalse(model.isLoading)
    }
    private func tokens(session: String = "session") -> SessionTokens {
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        return SessionTokens(accessToken: UUID().uuidString, accessTokenExpiresAt: expiry,
            refreshToken: UUID().uuidString, refreshTokenExpiresAt: expiry, sessionId: session, userId: "actor", mustChangePassword: false)
    }
    func testNetworkUsesOrganizationAndNoMutationHeadersOrCache() async throws {
        let t = tokens(), store = InMemoryAuthTokenStore(tokens: tokens())
        try store.saveTokens(t)
        let organization = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let repository = RemoteAdminFoundationControlRepository(baseURL: URL(string: "https://nexo.example.invalid")!, tokenStore: store,
            organizationStore: organization, protocolClasses: [FoundationControlURLProtocol.self])
        FoundationControlURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET"); XCTAssertEqual(request.url?.path, "/api/v1/admin/foundations/workspace")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + t.accessToken)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id")); XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertNil(request.httpBody); XCTAssertNil(request.url?.query); XCTAssertFalse(request.httpShouldHandleCookies)
            return (200,foundationControlSample(),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        let value = try await repository.load(organizationId: "org"); XCTAssertEqual(value.foundations.count, 11)
    }
    func testChangedSessionAndWrongOrganizationResponsesAreRejected() async throws {
        let store = InMemoryAuthTokenStore(tokens: tokens())
        let organization = InMemoryOrganizationSelectionStore(selectedOrganizationId: "org")
        let repository = RemoteAdminFoundationControlRepository(baseURL: URL(string: "https://nexo.example.invalid")!, tokenStore: store,
            organizationStore: organization, protocolClasses: [FoundationControlURLProtocol.self])
        FoundationControlURLProtocol.handler = { _ in
            try store.saveTokens(self.tokens(session: "changed"))
            return (200,foundationControlSample(),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        do { _ = try await repository.load(organizationId: "org"); XCTFail("Changed session accepted") }
        catch { XCTAssertEqual(error as? AdminFoundationControlError, .contextChanged) }
        FoundationControlURLProtocol.handler = { _ in
            (200,foundationControlSample(organization: "other"),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        do { _ = try await repository.load(organizationId: "org"); XCTFail("Foreign organization accepted") }
        catch { XCTAssertEqual(error as? AdminFoundationControlError, .invalidResponse) }
    }
}

private func configurationProposal() -> AdminConfigurationProposal {
    let formatter=ISO8601DateFormatter()
    return AdminConfigurationProposal(kind:.unit,code:"SAMPLE_UNIT",expectedVersion:0,reason:"Configuration test",validFrom:formatter.string(from:Date().addingTimeInterval(-60)),validUntil:formatter.string(from:Date().addingTimeInterval(3600)),values:AdminConfigurationKind.unit.defaults)
}
private func configurationPreview(_ proposal:AdminConfigurationProposal,organization:String="org") -> AdminConfigurationPreview {
    AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),
        candidate:AdminConfigurationCandidate(kind:proposal.kind,code:proposal.code,reference:proposal.kind.rawValue+":"+proposal.code,owner:proposal.kind.owner,version:proposal.expectedVersion+1,effectiveFrom:proposal.validFrom,effectiveUntil:proposal.validUntil,values:proposal.values,
            resolved:proposal.kind == .lifecycle ? AdminConfigurationResolved(
                fromStatus:proposal.values["aggregateType"]=="RESERVATION" ? "HELD" : "ACTIVE",
                toStatus:["RELEASE":"RELEASED","EXPIRE":"EXPIRED","CANCEL":"CANCELLED"][proposal.values["transition"] ?? ""]) : nil),configurationApplied:false)
}
private func configurationReceipt(_ preview:AdminConfigurationPreview,key:UUID) -> AdminConfigurationReceipt {
    let target=UUID()
    return AdminConfigurationReceipt(schemaVersion:1,organizationId:preview.organizationId,previewId:preview.previewId,previewHash:preview.previewHash,commandId:UUID(),requestKey:key,auditId:UUID(),snapshotId:UUID(),targetId:target,targetReference:target.uuidString.lowercased(),kind:preview.candidate.kind,code:preview.candidate.code,version:preview.candidate.version,configurationApplied:true)
}
@MainActor
private final class ConfigurationTestRepository:AdminFoundationConfigurationRepository {
    var current="org|actor|session"
    var keys:[UUID]=[]
    var failure=false
    var afterPreview:(()->Void)?
    var afterConfirm:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview {
        if failure { throw AdminFoundationControlError.rejected(403) }
        afterPreview?();return configurationPreview(proposal,organization:organizationId)
    }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key)
        if failure { throw AdminFoundationControlError.unavailable }
        afterConfirm?();return configurationReceipt(preview,key:key)
    }
}
@MainActor
final class AdminFoundationConfigurationTests:XCTestCase {
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD322Tests-"+UUID().uuidString,isDirectory:true) }
    func testTypedProposalAndPreviewRoundTripWithoutApplying() throws {
        let proposal=configurationProposal();try proposal.validate()
        let preview=configurationPreview(proposal)
        let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
        try decoded.validate(organization:"org",proposal:proposal)
        XCTAssertFalse(decoded.configurationApplied)
        XCTAssertThrowsError(try decoded.validate(organization:"foreign",proposal:proposal))
    }
    func testChangedProposalAndMissingTypedFieldsAreRejected() throws {
        let original=configurationProposal();let preview=configurationPreview(original)
        var altered=original;altered.values["symbol"]="other"
        XCTAssertThrowsError(try preview.validate(organization:"org",proposal:altered))
        altered=original;altered.values["script"]="unexpected"
        XCTAssertThrowsError(try altered.validate())
        altered=original;altered.validUntil=altered.validFrom
        XCTAssertThrowsError(try altered.validate())
    }
    func testReceiptMustMatchPreviewOrganizationAndFrozenKey() throws {
        let preview=configurationPreview(configurationProposal());let key=UUID();let receipt=configurationReceipt(preview,key:key)
        try receipt.validate(organization:"org",preview:preview,key:key)
        XCTAssertThrowsError(try receipt.validate(organization:"foreign",preview:preview,key:key))
        XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:UUID()))
        XCTAssertThrowsError(try receipt.validate(organization:"org",preview:configurationPreview(configurationProposal()),key:key))
    }
    func testCancelPreviewSendsNoConfigurationCommand() async {
        let repository=ConfigurationTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:configurationProposal());XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testUncertainConfirmationRetainsKeyAcrossViewRecreation() async throws {
        let repository=ConfigurationTestRepository();let store=storage()
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:store)
        await model.prepare(organization:"org",proposal:configurationProposal());repository.failure=true
        await model.confirm(organization:"org");let key=try XCTUnwrap(repository.keys.first);XCTAssertNotNil(model.pending)
        let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:store)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt);XCTAssertNil(restored.pending)
    }
    func testChangedContextCannotPublishLatePreviewOrReceipt() async {
        let repository=ConfigurationTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        repository.afterPreview={ repository.current="changed" }
        await model.prepare(organization:"org",proposal:configurationProposal());XCTAssertNil(model.preview)
        repository.current="org|actor|session";repository.afterPreview=nil
        await model.prepare(organization:"org",proposal:configurationProposal())
        repository.afterConfirm={ repository.current="changed" }
        await model.confirm(organization:"org");XCTAssertNil(model.receipt);XCTAssertNotNil(model.pending)
    }
    func testCorruptJournalBlocksFreshCommands() async throws {
        let repository=ConfigurationTestRepository();let store=storage()
        try FileManager.default.createDirectory(at:store,withIntermediateDirectories:true)
        try Data("invalid".utf8).write(to:AdminFoundationConfigurationJournal(root:store).file(repository.current))
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:store);model.restore(organization:"org")
        XCTAssertTrue(model.blocked)
        await model.prepare(organization:"org",proposal:configurationProposal());XCTAssertNil(model.preview)
        await model.confirm(organization:"org");XCTAssertTrue(repository.keys.isEmpty)
    }
    func testNetworkUsesExplicitPostFrozenKeyAndNoScopeOverrides() async throws {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        let tokens=SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
        let store=InMemoryAuthTokenStore(tokens:tokens);let org=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        let repository=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:org,protocolClasses:[FoundationControlURLProtocol.self])
        let proposal=configurationProposal();let preview=configurationPreview(proposal);let key=UUID()
        defer { FoundationControlURLProtocol.handler=nil }
        FoundationControlURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"POST");XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"));XCTAssertNil(request.url?.query)
            if request.url?.path.hasSuffix("previews")==true {
                XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
                return (200,try JSONEncoder().encode(preview),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
            return (200,try JSONEncoder().encode(configurationReceipt(preview,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        let read=try await repository.preview(organizationId:"org",proposal:proposal)
        let result=try await repository.confirm(organizationId:"org",preview:read,key:key)
        XCTAssertTrue(result.configurationApplied)
        FoundationControlURLProtocol.handler=nil
    }
}

private func policyProposal(_ kind:AdminConfigurationKind)->AdminConfigurationProposal {
    var result=configurationProposal();result.kind=kind;result.code="POLICY_TEST";result.values=kind.defaults
    if kind == .retention { result.values["jurisdictionPack"]="EC" }
    return result
}
@MainActor
final class AdminFoundationPolicyTests:XCTestCase {
    private let kinds:[AdminConfigurationKind]=[.workflow,.lifecycle,.calendar,.retention]
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD323Tests-"+UUID().uuidString,isDirectory:true) }
    func testFourPolicyKindsRoundTripAndValidateCanonicalOwner() throws {
        for kind in kinds {
            let proposal=policyProposal(kind);try proposal.validate()
            let preview=configurationPreview(proposal)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
            try decoded.validate(organization:"org",proposal:proposal)
            XCTAssertEqual(decoded.candidate.owner,kind.owner);XCTAssertEqual(kind.routeGroup,"policies")
            let key=UUID();try configurationReceipt(preview,key:key).validate(organization:"org",preview:preview,key:key)
        }
        XCTAssertEqual(AdminConfigurationKind.unit.routeGroup,"configuration")
    }
    func testWorkflowRejectsRemovedSeparationAndUnsupportedQuorum() {
        var p=policyProposal(.workflow);p.values["separation"]="false";XCTAssertThrowsError(try p.validate())
        p=policyProposal(.workflow);p.values["completionPolicy"]="QUORUM";XCTAssertThrowsError(try p.validate())
    }
    func testLifecycleRejectsForcedConsumptionAndWrongAggregate() {
        var p=policyProposal(.lifecycle);p.values["transition"]="CONSUME";XCTAssertThrowsError(try p.validate())
        p=policyProposal(.lifecycle);p.values["aggregateType"]="COMMITMENT";p.values["transition"]="EXPIRE";XCTAssertThrowsError(try p.validate())
    }
    func testCalendarRejectsUnknownZoneDuplicateDaysAndInvalidCutoff() {
        for change in [("timeZoneId","Not/A_Zone"),("workingDays","1,1,2"),("cutOffTime","25:00")] {
            var p=policyProposal(.calendar);p.values[change.0]=change.1;XCTAssertThrowsError(try p.validate())
        }
    }
    func testRetentionRejectsPurgeHistoryLossAndTruncatedReplay() {
        for change in [("purgeAllowed","true"),("immutableHistory","false"),("retentionDays","10")] {
            var p=policyProposal(.retention);p.values[change.0]=change.1;XCTAssertThrowsError(try p.validate())
        }
    }
    func testPolicyCancelSendsNoCommand() async {
        let repository=ConfigurationTestRepository()
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:policyProposal(.calendar));XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testPolicyUncertainConfirmationRetainsFrozenKey() async throws {
        let repository=ConfigurationTestRepository();let directory=storage()
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        await model.prepare(organization:"org",proposal:policyProposal(.retention));repository.failure=true
        await model.confirm(organization:"org");let key=try XCTUnwrap(repository.keys.first)
        let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt);XCTAssertNil(restored.pending)
    }
    func testFourPolicyKindsUsePolicyRoutesAndExplicitFrozenKeys() async throws {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        let tokens=SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
        let store=InMemoryAuthTokenStore(tokens:tokens);let organization=InMemoryOrganizationSelectionStore(selectedOrganizationId:"org")
        let repository=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:organization,protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in kinds {
            let proposal=policyProposal(kind);let expected=configurationPreview(proposal);let key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org")
                XCTAssertNil(request.value(forHTTPHeaderField:"X-Branch-Id"))
                if request.url?.path=="/api/v1/admin/foundations/policies/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
                    return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/policies/confirmations")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(configurationReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let preview=try await repository.preview(organizationId:"org",proposal:proposal)
            let receipt=try await repository.confirm(organizationId:"org",preview:preview,key:key)
            XCTAssertEqual(receipt.kind,kind)
        }
    }
}

private func capabilityProposal(_ kind:AdminConfigurationKind = .capabilityState)->AdminConfigurationProposal {
    var p=configurationProposal();p.kind=kind;p.code="test.capability";p.validUntil="";p.values=kind.defaults
    if kind == .capabilityDependency { p.values["requiredCapabilityCode"]="test.required" }
    return p
}
private func capabilityPreview(_ p:AdminConfigurationProposal,organization:String="org")->AdminConfigurationPreview {
    var candidate=configurationPreview(p,organization:organization).candidate
    candidate.control=AdminCapabilityCandidateControl(capabilityId:UUID(),currentStatus:"DRAFT",requestedStatus:p.values["requestedStatus"],requiredCapabilityId:p.kind == .capabilityDependency ? UUID() : nil,graphHash:String(repeating:"b",count:64))
    return AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),candidate:candidate,configurationApplied:false)
}
private func capabilityReceipt(_ p:AdminConfigurationPreview,key:UUID)->AdminConfigurationReceipt {
    var receipt=configurationReceipt(p,key:key);receipt.capabilityId=p.candidate.control?.capabilityId
    receipt.resultingStatus=p.candidate.kind == .capabilityState ? p.candidate.control?.requestedStatus : p.candidate.control?.currentStatus
    return receipt
}
@MainActor
private final class CapabilityTestRepository:AdminFoundationConfigurationRepository {
    var current="org|actor|session";var keys:[UUID]=[];var failure=false;var afterPreview:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview {
        afterPreview?();return capabilityPreview(proposal,organization:organizationId)
    }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key);if failure { throw AdminFoundationControlError.unavailable };return capabilityReceipt(preview,key:key)
    }
}
@MainActor
final class AdminFoundationCapabilityTests:XCTestCase {
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD324Tests-"+UUID().uuidString,isDirectory:true) }
    func testBothKindsRoundTripBindOwnerGraphAndReceipt() throws {
        for kind in [AdminConfigurationKind.capabilityState,.capabilityDependency] {
            let p=capabilityProposal(kind);try p.validate();let preview=capabilityPreview(p)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
            try decoded.validate(organization:"org",proposal:p);XCTAssertEqual(kind.owner,"platform.capability_graph")
            let key=UUID();try capabilityReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
        }
    }
    func testUnsupportedStatesAndSelfDependencyAreRejected() {
        var p=capabilityProposal();p.values["requestedStatus"]="SUPERSEDED";XCTAssertThrowsError(try p.validate())
        p=capabilityProposal(.capabilityDependency);p.values["requiredCapabilityCode"]=p.code;XCTAssertThrowsError(try p.validate())
        p=capabilityProposal();p.validUntil=p.validFrom;XCTAssertThrowsError(try p.validate())
    }
    func testMissingAndMalformedGraphControlAreRejected() {
        let p=capabilityProposal();XCTAssertThrowsError(try configurationPreview(p).validate(organization:"org",proposal:p))
        var candidate=capabilityPreview(p).candidate
        candidate.control=AdminCapabilityCandidateControl(capabilityId:UUID(),currentStatus:"DRAFT",requestedStatus:"READY",requiredCapabilityId:nil,graphHash:"invalid")
        XCTAssertThrowsError(try candidate.validate(proposal:p))
    }
    func testReceiptCannotClaimAnotherCapabilityOrState() {
        let preview=capabilityPreview(capabilityProposal());let key=UUID()
        var receipt=capabilityReceipt(preview,key:key);receipt.capabilityId=UUID();XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:key))
        receipt=capabilityReceipt(preview,key:key);receipt.resultingStatus="ACTIVE";XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:key))
    }
    func testCancelSendsNoCapabilityCommand() async {
        let repository=CapabilityTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:capabilityProposal());XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testUncertainCapabilityCommandRetainsFrozenKey() async throws {
        let repository=CapabilityTestRepository();let directory=storage();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        await model.prepare(organization:"org",proposal:capabilityProposal());repository.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repository.keys.first);let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt)
    }
    func testChangedContextCannotPublishCapabilityPreview() async {
        let repository=CapabilityTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        repository.afterPreview={repository.current="changed"};await model.prepare(organization:"org",proposal:capabilityProposal());XCTAssertNil(model.preview)
    }
    func testCapabilityRoutesPreserveExplicitConfirmationKey() async throws {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        let tokens=SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
        let repository=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in [AdminConfigurationKind.capabilityState,.capabilityDependency] {
            let proposal=capabilityProposal(kind);let expected=capabilityPreview(proposal);let key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                if request.url?.path=="/api/v1/admin/foundations/capabilities/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/capabilities/confirmations")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(capabilityReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let preview=try await repository.preview(organizationId:"org",proposal:proposal)
            let receipt=try await repository.confirm(organizationId:"org",preview:preview,key:key);XCTAssertEqual(receipt.kind,kind)
        }
    }
}

private func recoveryProposal(_ kind:AdminConfigurationKind = .jobRetry)->AdminConfigurationProposal {
    var p=configurationProposal();p.kind=kind;p.code=kind == .jobRetry ? "12345678-1234-4234-8234-123456789012" : "test.consumer";p.validUntil="";p.values=kind.defaults
    return p
}
private func recoveryPreview(_ p:AdminConfigurationProposal,organization:String="org")->AdminConfigurationPreview {
    var candidate=configurationPreview(p,organization:organization).candidate
    candidate.recovery=AdminRecoveryCandidateControl(resourceId:p.kind == .jobRetry ? UUID(uuidString:p.code)! : UUID(),resourceVersion:p.kind == .jobRetry ? Int(p.values["jobVersion"]!)! : 0,currentStatus:p.kind == .jobRetry ? "RETRY" : "ACTIVE",resultingStatus:p.kind == .jobRetry ? "READY" : "MATERIALIZED",itemCount:1,sourceHash:String(repeating:"b",count:64))
    return AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),candidate:candidate,configurationApplied:false)
}
private func recoveryReceipt(_ p:AdminConfigurationPreview,key:UUID)->AdminConfigurationReceipt {
    let base=configurationReceipt(p,key:key);let target=p.candidate.kind == .jobRetry ? p.candidate.recovery!.resourceId : base.targetId!
    var r=AdminConfigurationReceipt(schemaVersion:base.schemaVersion,organizationId:base.organizationId,previewId:base.previewId,previewHash:base.previewHash,commandId:base.commandId,requestKey:base.requestKey,auditId:base.auditId,snapshotId:base.snapshotId,targetId:target,targetReference:target.uuidString.lowercased(),kind:base.kind,code:base.code,version:base.version,configurationApplied:true)
    r.recoveredResourceId=p.candidate.recovery?.resourceId;r.resultingStatus=p.candidate.recovery?.resultingStatus;r.affectedItems=p.candidate.recovery?.itemCount
    return r
}
@MainActor
private final class RecoveryTestRepository:AdminFoundationConfigurationRepository {
    var current="org|actor|session";var keys:[UUID]=[];var failure=false;var afterPreview:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview { afterPreview?();return recoveryPreview(proposal,organization:organizationId) }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key);if failure { throw AdminFoundationControlError.unavailable };return recoveryReceipt(preview,key:key)
    }
}
@MainActor
final class AdminFoundationRecoveryTests:XCTestCase {
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD325Tests-"+UUID().uuidString,isDirectory:true) }
    func testBothKindsRoundTripBindResourceAndReceipt() throws {
        for kind in [AdminConfigurationKind.jobRetry,.eventReplay] {
            let p=recoveryProposal(kind);try p.validate();let preview=recoveryPreview(p)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview));try decoded.validate(organization:"org",proposal:p)
            let key=UUID();try recoveryReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
        }
    }
    func testInvalidJobVersionAndUnboundedReplayAreRejected() {
        var p=recoveryProposal();p.values["jobVersion"]="0";XCTAssertThrowsError(try p.validate())
        p=recoveryProposal(.eventReplay);p.values["toSequence"]="1001";XCTAssertThrowsError(try p.validate())
        p=recoveryProposal(.eventReplay);p.values["fromSequence"]="2";XCTAssertThrowsError(try p.validate())
        p=recoveryProposal();p.validUntil=p.validFrom;XCTAssertThrowsError(try p.validate())
    }
    func testMissingAndMalformedRecoveryControlAreRejected() {
        let p=recoveryProposal();XCTAssertThrowsError(try configurationPreview(p).validate(organization:"org",proposal:p))
        var c=recoveryPreview(p).candidate;c.recovery=AdminRecoveryCandidateControl(resourceId:UUID(),resourceVersion:1,currentStatus:"RETRY",resultingStatus:"READY",itemCount:1,sourceHash:"invalid")
        XCTAssertThrowsError(try c.validate(proposal:p))
    }
    func testReceiptCannotClaimDifferentResourceCountOrExecution() {
        let preview=recoveryPreview(recoveryProposal(.eventReplay));let key=UUID()
        var r=recoveryReceipt(preview,key:key);r.recoveredResourceId=UUID();XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
        r=recoveryReceipt(preview,key:key);r.resultingStatus="COMPLETED";XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
        r=recoveryReceipt(preview,key:key);r.affectedItems=999;XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
    }
    func testCancelSendsNoRecoveryCommand() async {
        let repository=RecoveryTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:recoveryProposal());XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testUncertainRecoveryRetainsFrozenKey() async throws {
        let repository=RecoveryTestRepository();let directory=storage();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        await model.prepare(organization:"org",proposal:recoveryProposal());repository.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repository.keys.first);let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt)
    }
    func testChangedContextCannotPublishRecoveryPreview() async {
        let repository=RecoveryTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        repository.afterPreview={repository.current="changed"};await model.prepare(organization:"org",proposal:recoveryProposal());XCTAssertNil(model.preview)
    }
    func testRecoveryRoutesPreserveExplicitConfirmationKey() async throws {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        let tokens=SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
        let repository=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in [AdminConfigurationKind.jobRetry,.eventReplay] {
            let proposal=recoveryProposal(kind);let expected=recoveryPreview(proposal);let key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                if request.url?.path=="/api/v1/admin/foundations/recoveries/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/recoveries/confirmations");XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(recoveryReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let preview=try await repository.preview(organizationId:"org",proposal:proposal)
            let receipt=try await repository.confirm(organizationId:"org",preview:preview,key:key);XCTAssertEqual(receipt.kind,kind)
        }
    }
}

private let workflowKinds:[AdminConfigurationKind]=[.workflowApprover,.workflowApproverRevoke,.workflowDelegate,.workflowDelegateRevoke,.workflowEscalate]
private func workflowProposal(_ kind:AdminConfigurationKind = .workflowApprover)->AdminConfigurationProposal {
    var p=configurationProposal();p.kind=kind;p.code="12345678-1234-4234-8234-123456789012";p.values=kind.defaults
    if kind.workflowImmediate { p.validUntil="" }
    if p.values["actorId"] != nil { p.values["actorId"]="12345678-1234-4234-8234-123456789013" }
    return p
}
private func workflowPreview(_ p:AdminConfigurationProposal,organization:String="org")->AdminConfigurationPreview {
    var candidate=configurationPreview(p,organization:organization).candidate
    let states:[AdminConfigurationKind:[String]]=[.workflowApprover:["UNASSIGNED","ASSIGNED"],.workflowApproverRevoke:["ASSIGNED","REVOKED"],.workflowDelegate:["UNASSIGNED","DELEGATED"],.workflowDelegateRevoke:["DELEGATED","REVOKED"],.workflowEscalate:["PENDING","ESCALATED"]]
    candidate.workflow=AdminWorkflowCandidateControl(resourceId:UUID(uuidString:p.code)!,actorId:UUID(uuidString:p.values["actorId"] ?? "12345678-1234-4234-8234-123456789013")!,scope:"purchase.approve",currentStatus:states[p.kind]![0],resultingStatus:states[p.kind]![1],sourceHash:String(repeating:"b",count:64))
    return AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),candidate:candidate,configurationApplied:false)
}
private func workflowReceipt(_ p:AdminConfigurationPreview,key:UUID)->AdminConfigurationReceipt {
    let base=configurationReceipt(p,key:key);let target=p.candidate.kind.workflowImmediate ? p.candidate.workflow!.resourceId : base.targetId!
    var r=AdminConfigurationReceipt(schemaVersion:base.schemaVersion,organizationId:base.organizationId,previewId:base.previewId,previewHash:base.previewHash,commandId:base.commandId,requestKey:key,auditId:base.auditId,snapshotId:base.snapshotId,targetId:target,targetReference:target.uuidString.lowercased(),kind:base.kind,code:base.code,version:base.version,configurationApplied:true)
    r.workflowResourceId=p.candidate.workflow?.resourceId;r.workflowActorId=p.candidate.workflow?.actorId;r.workflowStatus=p.candidate.workflow?.resultingStatus
    return r
}
@MainActor
private final class WorkflowTestRepository:AdminFoundationConfigurationRepository {
    var current="org|actor|session";var keys:[UUID]=[];var failure=false;var afterPreview:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview { afterPreview?();return workflowPreview(proposal,organization:organizationId) }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key);if failure { throw AdminFoundationControlError.unavailable };return workflowReceipt(preview,key:key)
    }
}
@MainActor
final class AdminFoundationWorkflowTests:XCTestCase {
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD326Tests-"+UUID().uuidString,isDirectory:true) }
    func testFiveKindsRoundTripBindResourceActorAndReceipt() throws {
        for kind in workflowKinds {
            let p=workflowProposal(kind);try p.validate();let preview=workflowPreview(p)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview));try decoded.validate(organization:"org",proposal:p)
            let key=UUID();try workflowReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
        }
    }
    func testInvalidActorAndUnboundedGrantAreRejected() {
        var p=workflowProposal();p.values["actorId"]="unknown";XCTAssertThrowsError(try p.validate())
        p=workflowProposal();p.validUntil="";XCTAssertThrowsError(try p.validate())
        p=workflowProposal(.workflowDelegate);p.validUntil=ISO8601DateFormatter().string(from:Date().addingTimeInterval(91*86400));XCTAssertThrowsError(try p.validate())
        p=workflowProposal(.workflowEscalate);p.validUntil=p.validFrom;XCTAssertThrowsError(try p.validate())
        p=workflowProposal();p.values["script"]="hidden";XCTAssertThrowsError(try p.validate())
    }
    func testMissingAndMismatchedWorkflowControlAreRejected() {
        let p=workflowProposal();XCTAssertThrowsError(try configurationPreview(p).validate(organization:"org",proposal:p))
        var c=workflowPreview(p).candidate;c.workflow=AdminWorkflowCandidateControl(resourceId:UUID(uuidString:p.code)!,actorId:UUID(),scope:"purchase.approve",currentStatus:"UNASSIGNED",resultingStatus:"ASSIGNED",sourceHash:String(repeating:"b",count:64))
        XCTAssertThrowsError(try c.validate(proposal:p))
        c=workflowPreview(p).candidate;c.workflow=AdminWorkflowCandidateControl(resourceId:UUID(),actorId:UUID(uuidString:p.values["actorId"]!)!,scope:"purchase.approve",currentStatus:"UNASSIGNED",resultingStatus:"ASSIGNED",sourceHash:String(repeating:"b",count:64))
        XCTAssertThrowsError(try c.validate(proposal:p))
    }
    func testReceiptCannotClaimAnotherActorResourceOrApproval() {
        let preview=workflowPreview(workflowProposal(.workflowEscalate));let key=UUID()
        var r=workflowReceipt(preview,key:key);r.workflowResourceId=UUID();XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
        r=workflowReceipt(preview,key:key);r.workflowActorId=UUID();XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
        r=workflowReceipt(preview,key:key);r.workflowStatus="APPROVED";XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
        r=workflowReceipt(preview,key:key);r.affectedItems=1;XCTAssertThrowsError(try r.validate(organization:"org",preview:preview,key:key))
    }
    func testCancelSendsNoWorkflowCommand() async {
        let repository=WorkflowTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:workflowProposal());XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testUncertainWorkflowRetainsFrozenKey() async throws {
        let repository=WorkflowTestRepository();let directory=storage();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        await model.prepare(organization:"org",proposal:workflowProposal());repository.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repository.keys.first);let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:directory)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt)
    }
    func testChangedContextCannotPublishWorkflowPreview() async {
        let repository=WorkflowTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:storage())
        repository.afterPreview={repository.current="changed"};await model.prepare(organization:"org",proposal:workflowProposal());XCTAssertNil(model.preview)
    }
    func testWorkflowRoutesPreserveExplicitConfirmationKey() async throws {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        let tokens=SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
        let repository=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in workflowKinds {
            let proposal=workflowProposal(kind);let expected=workflowPreview(proposal);let key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                if request.url?.path=="/api/v1/admin/foundations/workflows/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/workflows/confirmations");XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(workflowReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let preview=try await repository.preview(organizationId:"org",proposal:proposal)
            let receipt=try await repository.confirm(organizationId:"org",preview:preview,key:key);XCTAssertEqual(receipt.kind,kind)
        }
    }
}

@MainActor
final class AdminFoundationLifecycleCanonicalTests:XCTestCase {
    private func proposal(_ aggregate:String="COMMITMENT",_ transition:String="RELEASE")->AdminConfigurationProposal {
        var p=policyProposal(.lifecycle);p.values["aggregateType"]=aggregate;p.values["transition"]=transition
        return p
    }
    private func changed(_ preview:AdminConfigurationPreview,_ states:AdminConfigurationResolved?)->AdminConfigurationPreview {
        var candidate=preview.candidate;candidate.resolved=states
        return AdminConfigurationPreview(schemaVersion:preview.schemaVersion,organizationId:preview.organizationId,
            previewId:preview.previewId,previewHash:preview.previewHash,expiresAt:preview.expiresAt,candidate:candidate,configurationApplied:false)
    }
    func testAllFourCanonicalPolicyEdgesRoundTrip() throws {
        for (aggregate,transition,from,to) in [("RESERVATION","RELEASE","HELD","RELEASED"),("RESERVATION","EXPIRE","HELD","EXPIRED"),("COMMITMENT","RELEASE","ACTIVE","RELEASED"),("COMMITMENT","CANCEL","ACTIVE","CANCELLED")] {
            let p=proposal(aggregate,transition);let preview=configurationPreview(p)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
            try decoded.validate(organization:"org",proposal:p)
            XCTAssertEqual(decoded.candidate.resolved?.fromStatus,from);XCTAssertEqual(decoded.candidate.resolved?.toStatus,to)
            let key=UUID();try configurationReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
        }
    }
    func testLegacyOpenCommitmentPreviewIsRejected() {
        let p=proposal();let preview=changed(configurationPreview(p),AdminConfigurationResolved(fromStatus:"OPEN",toStatus:"RELEASED"))
        XCTAssertThrowsError(try preview.validate(organization:"org",proposal:p))
    }
    func testMissingAndWrongCanonicalStatesAreRejected() {
        let p=proposal()
        for states in [nil,AdminConfigurationResolved(fromStatus:nil,toStatus:"RELEASED"),AdminConfigurationResolved(fromStatus:"ACTIVE",toStatus:nil),AdminConfigurationResolved(fromStatus:"HELD",toStatus:"RELEASED"),AdminConfigurationResolved(fromStatus:"ACTIVE",toStatus:"CANCELLED")] {
            XCTAssertThrowsError(try changed(configurationPreview(p),states).validate(organization:"org",proposal:p))
        }
    }
    func testCanonicalStatesCannotCrossAggregateTypes() {
        let p=proposal("RESERVATION","EXPIRE")
        XCTAssertThrowsError(try changed(configurationPreview(p),AdminConfigurationResolved(fromStatus:"ACTIVE",toStatus:"EXPIRED")).validate(organization:"org",proposal:p))
        var invalid=proposal();invalid.values["transition"]="EXPIRE";XCTAssertThrowsError(try invalid.validate())
    }
    func testDecodedServerCommitmentResolutionIsValidated() throws {
        let p=proposal();let preview=configurationPreview(p)
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(preview)) as? [String:Any])
        var candidate=try XCTUnwrap(json["candidate"] as? [String:Any]);candidate["resolved"]=["fromStatus":"OPEN","toStatus":"RELEASED"];json["candidate"]=candidate
        let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertThrowsError(try decoded.validate(organization:"org",proposal:p))
    }
    func testValidCommitmentPolicyCanCancelWithoutSendingCommand() async {
        let repository=ConfigurationTestRepository()
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NexoD327-"+UUID().uuidString,isDirectory:true)
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:folder)
        await model.prepare(organization:"org",proposal:proposal());XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repository.keys.isEmpty)
    }
    func testUncertainCommitmentConfirmationRetainsFrozenKey() async throws {
        let repository=ConfigurationTestRepository()
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NexoD327-"+UUID().uuidString,isDirectory:true)
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:folder)
        await model.prepare(organization:"org",proposal:proposal());repository.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repository.keys.first)
        let restored=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:folder)
        restored.restore(organization:"org");repository.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key,key]);XCTAssertNotNil(restored.receipt)
    }
    func testHistoricalPendingCommitmentRecoversOnlyItsFrozenReceipt() async throws {
        let repository=ConfigurationTestRepository()
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NexoD327Legacy-"+UUID().uuidString,isDirectory:true)
        let p=proposal();let preview=changed(configurationPreview(p),nil);let key=UUID()
        XCTAssertThrowsError(try preview.validate(organization:"org",proposal:p))
        let intent=AdminConfigurationPending(context:repository.current,organizationId:"org",proposal:p,preview:preview,key:key)
        try AdminFoundationConfigurationJournal(root:folder).save(intent)
        let model=AdminFoundationConfigurationViewModel(repository:repository,journalDirectory:folder)
        model.restore(organization:"org");XCTAssertFalse(model.blocked);XCTAssertEqual(model.pending?.key,key)
        await model.confirm(organization:"org")
        XCTAssertEqual(repository.keys,[key]);XCTAssertNotNil(model.receipt);XCTAssertNil(model.pending)
    }

}

import CryptoKit
private let archiveSource=UUID(uuidString:"10000000-0000-0000-0000-000000000001")!
private let archiveManifest=UUID(uuidString:"10000000-0000-0000-0000-000000000002")!
private let archivePolicyID=UUID(uuidString:"10000000-0000-0000-0000-000000000003")!
private let archiveRetention=UUID(uuidString:"10000000-0000-0000-0000-000000000004")!
private let archiveHold=UUID(uuidString:"10000000-0000-0000-0000-000000000005")!
private let archiveContent="{\"schemaVersion\":1,\"organizationId\":\"org\",\"source\":{\"id\":\"10000000-0000-0000-0000-000000000001\",\"snapshot_version\":1,\"label\":\"Configuración ágil\"}}"
private var archiveHash:String { SHA256.hash(data:Data(archiveContent.utf8)).map { String(format:"%02x",$0) }.joined() }
private func archiveProposal(_ kind:AdminConfigurationKind = .archivePolicy)->AdminConfigurationProposal {
    var p=configurationProposal();p.kind=kind;p.values=kind.defaults
    p.code=kind == .archivePolicy ? "CONFIG_ARCHIVE" : (kind == .configurationArchive ? archiveSource : kind == .legalHoldRelease ? archiveHold : archiveManifest).uuidString.lowercased()
    if kind.archiveImmediate { p.validUntil="" }
    if kind == .archivePolicy { p.values["retentionPolicyId"]=archiveRetention.uuidString.lowercased() }
    if kind == .configurationArchive { p.values["archivePolicyId"]=archivePolicyID.uuidString.lowercased() }
    return p
}
private func archivePreview(_ p:AdminConfigurationProposal,organization:String="org")->AdminConfigurationPreview {
    var candidate=configurationPreview(p,organization:organization).candidate
    let policy=p.kind == .archivePolicy
    let states:[AdminConfigurationKind:(String,String)]=[.archivePolicy:("NEW","ACTIVE"),.configurationArchive:("LIVE","SEALED"),.legalHoldPlace:("UNHELD","ACTIVE"),.legalHoldRelease:("ACTIVE","RELEASED"),.archiveRestore:("SEALED","RESTORED")]
    candidate.archive=AdminArchiveCandidateControl(resourceId:policy ? archiveRetention : UUID(uuidString:p.code)!,sourceId:policy ? archiveRetention : archiveSource,sourceVersion:1,
        manifestId:(policy || p.kind == .configurationArchive) ? nil : archiveManifest,policyId:policy ? nil : archivePolicyID,
        currentStatus:states[p.kind]!.0,resultingStatus:states[p.kind]!.1,itemCount:policy ? 0 : 1,byteCount:policy ? 0 : Data(archiveContent.utf8).count,
        contentHash:policy ? nil : archiveHash,copyOnly:true,sourceHash:String(repeating:"c",count:64))
    return AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),candidate:candidate,configurationApplied:false)
}
private func archiveReceipt(_ p:AdminConfigurationPreview,key:UUID)->AdminConfigurationReceipt {
    let base=configurationReceipt(p,key:key)
    let target=p.candidate.kind == .legalHoldRelease ? archiveHold : p.candidate.kind == .configurationArchive ? archiveManifest : base.targetId!
    var result=AdminConfigurationReceipt(schemaVersion:1,organizationId:p.organizationId,previewId:p.previewId,previewHash:p.previewHash,commandId:base.commandId,requestKey:key,auditId:base.auditId,snapshotId:base.snapshotId,targetId:target,targetReference:target.uuidString.lowercased(),kind:p.candidate.kind,code:p.candidate.code,version:p.candidate.version,configurationApplied:true)
    let control=p.candidate.archive!
    result.archiveSourceId=control.sourceId;result.archiveSourceVersion=control.sourceVersion
    result.archiveManifestId=p.candidate.kind == .configurationArchive ? target : control.manifestId
    result.archiveStatus=control.resultingStatus;result.archiveContentHash=control.contentHash;result.copyOnly=true
    return result
}
private func archiveExport(_ receipt:AdminConfigurationReceipt)->AdminArchiveExport {
    AdminArchiveExport(schemaVersion:1,organizationId:receipt.organizationId,restoreId:receipt.targetId!,manifestId:archiveManifest,sourceId:archiveSource,sourceVersion:1,checksum:archiveHash,byteCount:Data(archiveContent.utf8).count,itemCount:1,copyOnly:true,content:archiveContent)
}
@MainActor
private final class ArchiveTestRepository:AdminFoundationConfigurationRepository,AdminFoundationArchiveRepository {
    var current="org|actor|session";var keys:[UUID]=[];var failure=false;var exportFailure=false
    var afterExport:(()->Void)?;var afterPreview:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview {
        afterPreview?();return archivePreview(proposal,organization:organizationId)
    }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key);if failure { throw AdminFoundationControlError.unavailable };return archiveReceipt(preview,key:key)
    }
    func restoreExport(organizationId:String,receipt:AdminConfigurationReceipt)async throws->AdminArchiveExport {
        if exportFailure { throw AdminFoundationControlError.rejected(403) };afterExport?();return archiveExport(receipt)
    }
}
@MainActor
final class AdminFoundationArchiveTests:XCTestCase {
    let kinds:[AdminConfigurationKind]=[.archivePolicy,.configurationArchive,.legalHoldPlace,.legalHoldRelease,.archiveRestore]
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD328-"+UUID().uuidString,isDirectory:true) }
    private func tokens(session:String="session")->SessionTokens {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:session,userId:"actor",mustChangePassword:false)
    }
    func testAllFiveCommandsRoundTripBindOwnerSourceAndReceipt() throws {
        for kind in kinds {
            let proposal=archiveProposal(kind);try proposal.validate();let preview=archivePreview(proposal)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
            try decoded.validate(organization:"org",proposal:proposal)
            let key=UUID();try archiveReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
            XCTAssertEqual(kind.owner,"foundation.retention");XCTAssertEqual(kind.routeGroup,"archives")
        }
    }
    func testPolicyBoundsUnknownFieldsAndIdentifiersAreRejected() {
        for values in [["archiveAfterDays":"-1"],["restoreSlaHours":"721"],["restoreSlaHours":"0"],["retentionPolicyId":"bad"],["unexpected":"bad"]] {
            var p=archiveProposal();p.values.merge(values) { _,new in new };XCTAssertThrowsError(try p.validate())
        }
        var p=archiveProposal(.configurationArchive);p.code="CONFIGURATION";XCTAssertThrowsError(try p.validate())
        p=archiveProposal(.archiveRestore);p.validUntil=p.validFrom;XCTAssertThrowsError(try p.validate())
    }
    func testMissingArchiveControlAndForeignReceiptAreRejected() {
        for kind in kinds {
            let p=archiveProposal(kind);XCTAssertThrowsError(try configurationPreview(p).validate(organization:"org",proposal:p))
            let preview=archivePreview(p),key=UUID();var receipt=archiveReceipt(preview,key:key)
            receipt.archiveSourceId=UUID();XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:key))
            receipt=archiveReceipt(preview,key:key);receipt.copyOnly=false;XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:key))
            receipt=archiveReceipt(preview,key:key);receipt.archiveManifestId=UUID();XCTAssertThrowsError(try receipt.validate(organization:"org",preview:preview,key:key))
        }
    }
    func testExportValidatesActualUTF8BytesAndImmutableSourceIdentity() throws {
        let receipt=archiveReceipt(archivePreview(archiveProposal(.archiveRestore)),key:UUID()),exported=archiveExport(receipt)
        let data=try exported.validatedData(organization:"org",restore:receipt.targetId!,expectedSource:archiveSource,expectedVersion:1,expectedManifest:archiveManifest,expectedHash:archiveHash)
        XCTAssertEqual(data,Data(archiveContent.utf8));XCTAssertGreaterThan(data.count,archiveContent.count)
        let document=AdminArchiveDocument(data:data)
        XCTAssertEqual(document.data,data)
    }
    func testCorruptExportWrongTenantWrongManifestAndWrongVersionAreRejected() throws {
        let receipt=archiveReceipt(archivePreview(archiveProposal(.archiveRestore)),key:UUID())
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(archiveExport(receipt))) as? [String:Any])
        let mutations:[[String:Any]] = [["content":archiveContent+" "],["organizationId":"foreign"],["manifestId":UUID().uuidString],["sourceVersion":2],["byteCount":1],["copyOnly":false],["checksum":String(repeating:"0",count:64)],["sourceId":UUID().uuidString],["restoreId":UUID().uuidString]]
        for mutation in mutations {
            var changed=object;changed.merge(mutation) { _,new in new }
            let exported=try JSONDecoder().decode(AdminArchiveExport.self,from:JSONSerialization.data(withJSONObject:changed))
            XCTAssertThrowsError(try exported.validatedData(organization:"org",restore:receipt.targetId!,expectedSource:archiveSource,expectedVersion:1,expectedManifest:archiveManifest,expectedHash:archiveHash))
        }
    }
    func testCancelDoesNotSendArchiveMutation() async {
        let repo=ArchiveTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:archiveProposal(.legalHoldPlace));XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repo.keys.isEmpty)
    }
    func testUnknownConfirmationReusesSameFrozenKeyAfterReload() async throws {
        let repo=ArchiveTestRepository(),directory=storage();defer { try? FileManager.default.removeItem(at:directory) }
        let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:directory)
        await model.prepare(organization:"org",proposal:archiveProposal(.archiveRestore));repo.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repo.keys.first);let restored=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:directory)
        restored.restore(organization:"org");repo.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repo.keys,[key,key]);XCTAssertEqual(restored.receipt?.archiveStatus,"RESTORED")
    }
    func testRevokedExportClearsPreviousBytesAndRecovers() async {
        let repo=ArchiveTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:archiveProposal(.archiveRestore));await model.confirm(organization:"org")
        await model.loadExport(organization:"org");XCTAssertNotNil(model.exportData)
        repo.exportFailure=true;await model.loadExport(organization:"org");XCTAssertNil(model.exportData)
        repo.exportFailure=false;await model.loadExport(organization:"org");XCTAssertEqual(model.exportData,Data(archiveContent.utf8))
        model.invalidate();XCTAssertNil(model.exportData)
    }
    func testChangedSessionCannotPublishLateExportOrPreview() async {
        let repo=ArchiveTestRepository();let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:storage())
        await model.prepare(organization:"org",proposal:archiveProposal(.archiveRestore));await model.confirm(organization:"org")
        repo.afterExport={repo.current="changed"};await model.loadExport(organization:"org");XCTAssertNil(model.exportData)
        repo.afterPreview={repo.current="changed-again"};await model.prepare(organization:"org",proposal:archiveProposal());XCTAssertNil(model.preview)
    }
    func testNetworkRoutesAllFiveKindsAndExplicitIdempotencyKeys() async throws {
        let repo=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in kinds {
            let proposal=archiveProposal(kind),expected=archivePreview(proposal),key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                if request.url?.path=="/api/v1/admin/foundations/archives/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/archives/confirmations")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(archiveReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let preview=try await repo.preview(organizationId:"org",proposal:proposal)
            let receipt=try await repo.confirm(organizationId:"org",preview:preview,key:key);XCTAssertEqual(receipt.kind,kind)
        }
    }
    func testExportGETHasNoBodyOrMutationKeyAndNoCache() async throws {
        let repo=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        let receipt=archiveReceipt(archivePreview(archiveProposal(.archiveRestore)),key:UUID())
        defer { FoundationControlURLProtocol.handler=nil }
        FoundationControlURLProtocol.handler={ request in
            XCTAssertEqual(request.httpMethod,"GET");XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/archives/restores/"+receipt.targetId!.uuidString.lowercased())
            XCTAssertNil(request.httpBody);XCTAssertNil(request.url?.query);XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"))
            XCTAssertEqual(request.value(forHTTPHeaderField:"X-Organization-Id"),"org");XCTAssertEqual(request.value(forHTTPHeaderField:"Cache-Control"),"no-store")
            XCTAssertFalse(request.httpShouldHandleCookies)
            return (200,try JSONEncoder().encode(archiveExport(receipt)),["Content-Type":"application/json","Cache-Control":"no-store"])
        }
        let exported=try await repo.restoreExport(organizationId:"org",receipt:receipt);XCTAssertEqual(exported.content,archiveContent)
    }
    func testExportNetworkRejectsDenialMissingCacheAndChangedSession() async throws {
        let store=InMemoryAuthTokenStore(tokens:tokens())
        let repo=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:store,organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        let receipt=archiveReceipt(archivePreview(archiveProposal(.archiveRestore)),key:UUID())
        defer { FoundationControlURLProtocol.handler=nil }
        for mode in 0..<3 {
            FoundationControlURLProtocol.handler={ _ in
                if mode==2 { try store.saveTokens(self.tokens(session:"changed")) }
                return (mode==0 ? 403 : 200,try JSONEncoder().encode(archiveExport(receipt)),mode==1 ? ["Content-Type":"application/json"] : ["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            do { _=try await repo.restoreExport(organizationId:"org",receipt:receipt);XCTFail("Unsafe export accepted") }
            catch { XCTAssertEqual(error as? AdminFoundationControlError,mode==0 ? .rejected(403) : mode==1 ? .invalidResponse : .contextChanged) }
        }
    }
}

private let evidenceSource=UUID(uuidString:"10000000-0000-0000-0000-000000000011")!
private let evidenceNote=UUID(uuidString:"10000000-0000-0000-0000-000000000012")!
private let evidenceRef=UUID(uuidString:"10000000-0000-0000-0000-000000000013")!
private func evidenceProposal(_ kind:AdminConfigurationKind = .evidencePolicy)->AdminConfigurationProposal {
    var p=configurationProposal();p.kind=kind;p.values=kind.defaults
    p.code=kind == .evidencePolicy ? "ADMIN_CONFIGURATION" : (kind == .evidenceNoteEdit ? evidenceNote : evidenceSource).uuidString.lowercased()
    if kind.evidenceImmediate { p.validUntil="" }
    if kind == .evidenceNoteAdd || kind == .evidenceNoteEdit { p.values["body"]="Revisión con Ñ, acentos y MAYÚSCULAS." }
    if kind == .evidenceNoteEdit { p.values["sourceId"]=evidenceSource.uuidString.lowercased() }
    if kind == .evidenceAttachment { p.values["evidenceRefId"]=evidenceRef.uuidString.lowercased() }
    return p
}
private func evidencePreview(_ p:AdminConfigurationProposal,organization:String="org")->AdminConfigurationPreview {
    var candidate=configurationPreview(p,organization:organization).candidate
    let policy=p.kind == .evidencePolicy
    candidate.evidence=AdminEvidenceCandidateControl(sourceId:policy ? nil : evidenceSource,sourceVersion:policy ? nil : 1,threadId:policy ? nil : UUID(),policyId:policy ? nil : UUID(),policyVersion:policy ? nil : 2,commentId:p.kind == .evidenceNoteEdit ? evidenceNote : nil,evidenceRefId:p.kind == .evidenceAttachment ? evidenceRef : nil,contentHash:policy ? nil : p.kind == .evidenceAttachment ? String(repeating:"b",count:64) : SHA256.hash(data:Data(p.values["body"]!.utf8)).map { String(format:"%02x",$0) }.joined(),resultVersion:policy ? p.expectedVersion+1 : p.kind == .evidenceNoteEdit ? 2 : 1,historyPreserved:true,sourceHash:String(repeating:"c",count:64))
    return AdminConfigurationPreview(schemaVersion:1,organizationId:organization,previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:ISO8601DateFormatter().string(from:Date().addingTimeInterval(300)),candidate:candidate,configurationApplied:false)
}
private func evidenceReceipt(_ preview:AdminConfigurationPreview,key:UUID)->AdminConfigurationReceipt {
    let base=configurationReceipt(preview,key:key),kind=preview.candidate.kind
    let target=kind == .evidenceNoteEdit ? evidenceNote : base.targetId!
    var result=AdminConfigurationReceipt(schemaVersion:1,organizationId:preview.organizationId,previewId:preview.previewId,previewHash:preview.previewHash,commandId:base.commandId,requestKey:key,auditId:base.auditId,snapshotId:base.snapshotId,targetId:target,targetReference:target.uuidString.lowercased(),kind:kind,code:preview.candidate.code,version:preview.candidate.version,configurationApplied:true)
    result.evidenceControl=preview.candidate.evidence;return result
}
@MainActor
private final class EvidenceTestRepository:AdminFoundationConfigurationRepository {
    var current="org|actor|session";var keys:[UUID]=[];var failure=false;var denied=false;var afterPreview:(()->Void)?
    func context(organizationId:String)throws->String { current }
    func preview(organizationId:String,proposal:AdminConfigurationProposal)async throws->AdminConfigurationPreview {
        if denied { throw AdminFoundationControlError.rejected(403) };afterPreview?();return evidencePreview(proposal,organization:organizationId)
    }
    func confirm(organizationId:String,preview:AdminConfigurationPreview,key:UUID)async throws->AdminConfigurationReceipt {
        keys.append(key);if failure { throw AdminFoundationControlError.unavailable };return evidenceReceipt(preview,key:key)
    }
}
@MainActor
final class AdminFoundationEvidenceTests:XCTestCase {
    let kinds:[AdminConfigurationKind]=[.evidencePolicy,.evidenceNoteAdd,.evidenceNoteEdit,.evidenceAttachment]
    private func storage()->URL { FileManager.default.temporaryDirectory.appendingPathComponent("NexoD329-"+UUID().uuidString,isDirectory:true) }
    private func tokens()->SessionTokens {
        let expiry=ISO8601DateFormatter().string(from:Date().addingTimeInterval(3600))
        return SessionTokens(accessToken:"token",accessTokenExpiresAt:expiry,refreshToken:"refresh",refreshTokenExpiresAt:expiry,sessionId:"session",userId:"actor",mustChangePassword:false)
    }
    func testAllFourCommandsBindSourcePolicyAndReceipt() throws {
        for kind in kinds {
            let p=evidenceProposal(kind);try p.validate();let preview=evidencePreview(p)
            let decoded=try JSONDecoder().decode(AdminConfigurationPreview.self,from:JSONEncoder().encode(preview))
            try decoded.validate(organization:"org",proposal:p);let key=UUID();try evidenceReceipt(decoded,key:key).validate(organization:"org",preview:decoded,key:key)
            XCTAssertEqual(kind.routeGroup,"evidence");XCTAssertEqual(kind.owner,"foundation.evidence")
        }
    }
    func testPolicyBoundsAndExactFieldsRejectUnsafeOptions() {
        for changes in [["maxNoteCharacters":"2001"],["maxAttachmentBytes":"104857601"],["allowNotes":"1"],["allowedMediaTypes":"text/plain,text/plain"],["allowedMediaTypes":"text/plain,application/pdf"],["allowedMediaTypes":"application/x-executable"],["deleteHistory":"true"]] {
            var p=evidenceProposal();p.values.merge(changes) { _,n in n };XCTAssertThrowsError(try p.validate())
        }
        var p=evidenceProposal();p.code="OTHER_OWNER";XCTAssertThrowsError(try p.validate())
    }
    func testNotesPreserveCaseUTF8AndAllowMoreThanLegacy160Characters() throws {
        var p=evidenceProposal(.evidenceNoteAdd);p.values["body"]=String(repeating:"Ñá ABC ",count:90)
        try p.validate();let preview=evidencePreview(p);try preview.validate(organization:"org",proposal:p)
        let roundtrip=try JSONDecoder().decode(AdminConfigurationProposal.self,from:JSONEncoder().encode(p))
        XCTAssertEqual(roundtrip.values["body"],p.values["body"])
        p.values["body"]=String(repeating:"x",count:2001);XCTAssertThrowsError(try p.validate())
    }
    func testSecretMaterialBlankNotesAndInvalidIdentifiersAreRejected() {
        for text in ["  ","Bearer "+String(repeating:"a",count:20),["-----BEGIN", "PRIVATE KEY-----"].joined(separator:" ")] {
            var p=evidenceProposal(.evidenceNoteAdd);p.values["body"]=text;XCTAssertThrowsError(try p.validate())
        }
        var p=evidenceProposal(.evidenceAttachment);p.values["evidenceRefId"]="https://untrusted.invalid";XCTAssertThrowsError(try p.validate())
        p=evidenceProposal(.evidenceNoteEdit);p.values["commentVersion"]="0";XCTAssertThrowsError(try p.validate())
    }
    func testMissingControlAndContentHashTamperingAreRejected() {
        let p=evidenceProposal(.evidenceNoteAdd),preview=evidencePreview(p)
        XCTAssertThrowsError(try configurationPreview(p).validate(organization:"org",proposal:p))
        var changed=preview.candidate.evidence!;changed.contentHash=String(repeating:"0",count:64)
        XCTAssertThrowsError(try changed.validate(proposal:p));changed=preview.candidate.evidence!;changed.sourceId=UUID()
        XCTAssertThrowsError(try changed.validate(proposal:p));changed=preview.candidate.evidence!;changed.historyPreserved=false
        XCTAssertThrowsError(try changed.validate(proposal:p))
    }
    func testReceiptCannotChangeHistorySourcePolicyOrReference() {
        for kind in kinds {
            let p=evidencePreview(evidenceProposal(kind)),key=UUID();var receipt=evidenceReceipt(p,key:key)
            receipt.evidenceControl?.sourceHash=String(repeating:"0",count:64);XCTAssertThrowsError(try receipt.validate(organization:"org",preview:p,key:key))
            receipt=evidenceReceipt(p,key:key);receipt.evidenceControl=nil;XCTAssertThrowsError(try receipt.validate(organization:"org",preview:p,key:key))
        }
    }
    func testCancelNeverSubmitsEvidenceMutation() async {
        let repo=EvidenceTestRepository(),dir=storage();defer { try? FileManager.default.removeItem(at:dir) }
        let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:dir)
        await model.prepare(organization:"org",proposal:evidenceProposal(.evidenceNoteAdd));XCTAssertNotNil(model.preview)
        model.cancelPreview();XCTAssertNil(model.preview);XCTAssertTrue(repo.keys.isEmpty)
    }
    func testUncertainConfirmationKeepsExactKeyAfterReload() async throws {
        let repo=EvidenceTestRepository(),dir=storage();defer { try? FileManager.default.removeItem(at:dir) }
        let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:dir)
        await model.prepare(organization:"org",proposal:evidenceProposal(.evidenceAttachment));repo.failure=true;await model.confirm(organization:"org")
        let key=try XCTUnwrap(repo.keys.first),restored=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:dir)
        restored.restore(organization:"org");repo.failure=false;await restored.confirm(organization:"org")
        XCTAssertEqual(repo.keys,[key,key]);XCTAssertTrue(restored.receipt?.evidenceControl?.historyPreserved==true)
    }
    func testSessionChangeAndDenialDoNotPublishStalePreview() async {
        let repo=EvidenceTestRepository(),dir=storage();defer { try? FileManager.default.removeItem(at:dir) }
        let model=AdminFoundationConfigurationViewModel(repository:repo,journalDirectory:dir)
        repo.afterPreview={repo.current="other-session"};await model.prepare(organization:"org",proposal:evidenceProposal());XCTAssertNil(model.preview)
        repo.afterPreview=nil;repo.denied=true;await model.prepare(organization:"org",proposal:evidenceProposal());XCTAssertNil(model.preview)
    }
    func testRemoteRoutesAllKindsAndRequiresExplicitConfirmationKey() async throws {
        let repo=RemoteAdminFoundationConfigurationRepository(baseURL:URL(string:"https://nexo.example.invalid")!,tokenStore:InMemoryAuthTokenStore(tokens:tokens()),organizationStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),protocolClasses:[FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler=nil }
        for kind in kinds {
            let p=evidenceProposal(kind),expected=evidencePreview(p),key=UUID()
            FoundationControlURLProtocol.handler={ request in
                XCTAssertEqual(request.httpMethod,"POST");XCTAssertNil(request.url?.query)
                if request.url?.path=="/api/v1/admin/foundations/evidence/previews" {
                    XCTAssertNil(request.value(forHTTPHeaderField:"Idempotency-Key"));return (200,try JSONEncoder().encode(expected),["Content-Type":"application/json","Cache-Control":"no-store"])
                }
                XCTAssertEqual(request.url?.path,"/api/v1/admin/foundations/evidence/confirmations")
                XCTAssertEqual(request.value(forHTTPHeaderField:"Idempotency-Key"),key.uuidString.lowercased())
                return (200,try JSONEncoder().encode(evidenceReceipt(expected,key:key)),["Content-Type":"application/json","Cache-Control":"no-store"])
            }
            let actual=try await repo.preview(organizationId:"org",proposal:p);XCTAssertEqual(actual,expected)
            let receipt=try await repo.confirm(organizationId:"org",preview:actual,key:key);XCTAssertEqual(receipt.evidenceControl,actual.candidate.evidence)
        }
    }
}

@MainActor
final class AdminFoundationExecutionTests:XCTestCase {
    private func proposal(_ kind:AdminConfigurationKind = .jobSchedule)->AdminConfigurationProposal {
        var values=kind.defaults
        if kind == .jobSchedule { values["sourceSnapshotId"]="11111111-1111-4111-8111-111111111111";values["calendarId"]="22222222-2222-4222-8222-222222222222";values["localDate"]="2026-11-02" }
        return AdminConfigurationProposal(kind:kind,code:kind == .jobSchedule ? "REVIEW_PLAN" : "33333333-3333-4333-8333-333333333333",expectedVersion:0,reason:"Revisión autorizada del registro",validFrom:"2026-11-02T12:00:00Z",validUntil:"",values:values)
    }
    private func control()->AdminExecutionCandidateControl {
        AdminExecutionCandidateControl(resourceId:nil,sourceId:UUID(uuidString:"11111111-1111-4111-8111-111111111111"),sourceHash:String(repeating:"a",count:64),itemCount:1,
            occurrences:[AdminExecutionOccurrence(ordinal:1,localDate:"2026-11-02",scheduledAt:"2026-11-02T14:00:00Z")],resultingStatus:"READY",adapter:"administration.configuration.integrity.v1",stateHash:String(repeating:"b",count:64),historyPreserved:true,duplicateEffects:0)
    }
    func testAllExecutionOperationsUseBoundedExecutionRoute() throws {
        for kind:AdminConfigurationKind in [.jobSchedule,.jobExecute,.jobCancel,.eventConsume,.eventReplayExecute] {
            XCTAssertEqual(kind.routeGroup,"executions");XCTAssertTrue(kind.isExecution);try proposal(kind).validate()
        }
    }
    func testScheduleRejectsUnknownAndMissingFields() {
        var p=proposal();p.values["script"]="anything";XCTAssertThrowsError(try p.validate())
        p=proposal();p.values.removeValue(forKey:"calendarId");XCTAssertThrowsError(try p.validate())
    }
    func testScheduleBoundsAndRecurrenceAreStrict() {
        for (key,value) in [("occurrenceLimit","32"),("maxAttempts","6"),("localTime","24:30"),("recurrence","CRON"),("sourceSnapshotId","wrong")] {
            var p=proposal();p.values[key]=value;XCTAssertThrowsError(try p.validate())
        }
        var p=proposal();p.values["occurrenceLimit"]="2";XCTAssertThrowsError(try p.validate())
        p.values["recurrence"]="WORKING_DAILY";XCTAssertNoThrow(try p.validate())
    }
    func testExecutionVersionsAndBatchCountsAreBounded() {
        for kind:AdminConfigurationKind in [.jobExecute,.jobCancel,.eventConsume,.eventReplayExecute] {
            var p=proposal(kind);p.values[p.values.keys.first!]="0";XCTAssertThrowsError(try p.validate())
        }
        var p=proposal(.eventConsume);p.values["itemCount"]="2";XCTAssertThrowsError(try p.validate())
        p=proposal(.eventReplayExecute);p.values["itemCount"]="101";XCTAssertThrowsError(try p.validate())
    }
    func testCandidateRequiresKnownAdapterAndNoDuplicateEffects() throws {
        try control().validate(proposal:proposal())
        var c=control();c.adapter="finance.post";XCTAssertThrowsError(try c.validate(proposal:proposal()))
        c=control();c.duplicateEffects=1;XCTAssertThrowsError(try c.validate(proposal:proposal()))
        c=control();c.historyPreserved=false;XCTAssertThrowsError(try c.validate(proposal:proposal()))
    }
    func testCandidateRejectsReorderedOrDuplicatedOccurrences() {
        var p=proposal();p.values["recurrence"]="WORKING_DAILY";p.values["occurrenceLimit"]="2"
        var c=control();c.itemCount=2;c.occurrences.append(c.occurrences[0]);XCTAssertThrowsError(try c.validate(proposal:p))
        c.occurrences[1]=AdminExecutionOccurrence(ordinal:2,localDate:"2026-11-03",scheduledAt:"2026-11-02T13:00:00Z");XCTAssertThrowsError(try c.validate(proposal:p))
    }
    func testCandidateRequiresExactSourceAndStateHash() {
        var c=control();c.sourceId=UUID();XCTAssertThrowsError(try c.validate(proposal:proposal()))
        c=control();c.stateHash="invalid";XCTAssertThrowsError(try c.validate(proposal:proposal()))
    }
    func testExecutionCandidateBindsExactTarget() {
        let p=proposal(.jobExecute)
        var c=control();c.resourceId=UUID(uuidString:p.code);c.occurrences=[];c.resultingStatus="COMPLETED"
        XCTAssertNoThrow(try c.validate(proposal:p));c.resourceId=UUID();XCTAssertThrowsError(try c.validate(proposal:p))
    }
    func testScheduleResultBindsEveryJobToItsPreview() {
        let id=UUID();var r=AdminExecutionResult(status:"READY",itemCount:1,scheduleId:id,jobs:[AdminExecutionJob(id:UUID(),ordinal:1,scheduledAt:"2026-11-02T14:00:00Z")])
        XCTAssertNoThrow(try r.validate(control:control(),kind:.jobSchedule,target:id))
        r.jobs![0].scheduledAt="2026-11-03T14:00:00Z";XCTAssertThrowsError(try r.validate(control:control(),kind:.jobSchedule,target:id))
    }
    func testReplayReceiptMustAccountForEveryItem() {
        let id=UUID();var c=control();c.resourceId=id;c.sourceId=nil;c.sourceHash=nil;c.itemCount=2;c.occurrences=[];c.resultingStatus="COMPLETED"
        var r=AdminExecutionResult(status:"COMPLETED",itemCount:2,appliedCount:1,skippedCount:1)
        XCTAssertNoThrow(try r.validate(control:c,kind:.eventReplayExecute,target:id))
        r.skippedCount=0;XCTAssertThrowsError(try r.validate(control:c,kind:.eventReplayExecute,target:id))
    }
    func testExecutionReceiptRequiresDistinctEvidenceIdentities() {
        let id=UUID();var c=control();c.resourceId=id;c.occurrences=[];c.resultingStatus="COMPLETED"
        var r=AdminExecutionResult(status:"COMPLETED",itemCount:1,executionId:UUID(),eventId:UUID(),resultId:UUID(),resultHash:String(repeating:"c",count:64))
        XCTAssertNoThrow(try r.validate(control:c,kind:.jobExecute,target:id))
        r.eventId=r.resultId;XCTAssertThrowsError(try r.validate(control:c,kind:.jobExecute,target:id))
    }
    func testUnexpectedResultFieldsAreRejected() {
        let id=UUID();var c=control();c.resourceId=id;c.occurrences=[];c.resultingStatus="CANCELLED"
        let r=AdminExecutionResult(status:"CANCELLED",itemCount:1,eventId:UUID())
        XCTAssertThrowsError(try r.validate(control:c,kind:.jobCancel,target:id))
    }
}

@MainActor
final class AdminFoundationDefinitionTests:XCTestCase {
    let a="11111111-1111-4111-8111-111111111111",b="22222222-2222-4222-8222-222222222222",c="33333333-3333-4333-8333-333333333333"
    private func proposal(_ kind:AdminConfigurationKind = .packagingLevel)->AdminConfigurationProposal {
        var values=kind.defaults
        if kind == .packagingLevel { values["productId"]=a;values["packagingUnitId"]=b;values["containedUnitId"]=c;values["containedQuantity"]="12.50" }
        if kind == .tagDefinition { values["displayName"]="Revisado" }
        return AdminConfigurationProposal(kind:kind,code:"TEST_DEFINITION",expectedVersion:0,reason:"Revisión autorizada del registro",validFrom:"2026-11-02T12:00:00Z",validUntil:kind == .scopedSequence ? "" : "2026-11-03T12:00:00Z",values:values)
    }
    private func control(_ kind:AdminConfigurationKind = .packagingLevel)->AdminDefinitionControl {
        var result=AdminDefinitionControl(sourceHash:String(repeating:"a",count:64),historyPreserved:true)
        switch kind {
        case .packagingLevel: result.productId=UUID(uuidString:a);result.packagingUnitId=UUID(uuidString:b);result.containedUnitId=UUID(uuidString:c)
        case .scopedSequence:result.scopeId=UUID(uuidString:a);result.sequenceName="admin.scoped."+String(repeating:"b",count:64)
        case .scopedField:result.permissionScope="business.catalog.view"
        default:break
        };return result
    }
    func testAllDefinitionsUseTheirRouteAndAcceptOnlyTheirFields() throws {
        for kind:AdminConfigurationKind in [.packagingLevel,.scopedSequence,.scopedField,.tagDefinition] {
            var p=proposal(kind);try p.validate();XCTAssertEqual(kind.routeGroup,"definitions");XCTAssertTrue(kind.isDefinition)
            p.values["script"]="x";XCTAssertThrowsError(try p.validate())
        }
    }
    func testPackagingRejectsInvalidQuantitiesUnitsAndBarcode() {
        for (key,value) in [("containedQuantity","0"),("containedQuantity","1e3"),("containedQuantity","1.1234567890123"),("packagingUnitId",c),("productId","invalid"),("barcode","invalid")] {
            var p=proposal();p.values[key]=value;XCTAssertThrowsError(try p.validate())
        }
    }
    func testPackagingControlBindsProductUnitsAndHistory() throws {
        try control().validate(proposal:proposal())
        var d=control();d.productId=UUID();XCTAssertThrowsError(try d.validate(proposal:proposal()))
        d=control();d.historyPreserved=false;XCTAssertThrowsError(try d.validate(proposal:proposal()))
        d=control();d.sourceHash="bad";XCTAssertThrowsError(try d.validate(proposal:proposal()))
    }
    func testScopedSequenceRejectsFiscalResetAndAmbiguousScope() {
        for (key,value) in [("ownerType","INVOICE"),("prefix","TAX"),("scopeId",a),("padding","19"),("initialValue","1.5"),("period","today")] {
            var p=proposal(.scopedSequence);p.values[key]=value;XCTAssertThrowsError(try p.validate())
        }
        var p=proposal(.scopedSequence);p.expectedVersion=1;XCTAssertThrowsError(try p.validate())
    }
    func testSequenceReferenceIncludesScopeOwnerAndPeriod() throws {
        var p=proposal(.scopedSequence);p.values["scopeType"]="BRANCH";p.values["scopeId"]=a;try p.validate()
        XCTAssertEqual(p.definitionReference,"SCOPED_SEQUENCE:BRANCH:"+a+":PURCHASE_ORDER:NONE:TEST_DEFINITION")
        var d=control(.scopedSequence);try d.validate(proposal:p);d.scopeId=UUID();XCTAssertThrowsError(try d.validate(proposal:p))
    }
    func testEveryTypedFieldSupportsExplicitPermission() throws {
        for type in AdminConfigurationProposal.fieldTypes {
            var p=proposal(.scopedField);p.values["valueType"]=type;p.values["enumValues"]=type == "enum" ? "SMALL|LARGE" : "";try p.validate()
        }
    }
    func testFieldRejectsDuplicateEnumWrongPermissionAndExecutableValues() {
        for (key,value) in [("permissionScope","suppliers.view"),("valueType","script"),("enumValues","A"),("indexPolicy","RANGE")] {
            var p=proposal(.scopedField);p.values[key]=value;XCTAssertThrowsError(try p.validate())
        }
        var p=proposal(.scopedField);p.values["valueType"]="enum";p.values["enumValues"]="A|A";XCTAssertThrowsError(try p.validate())
        p=proposal(.scopedField);p.code="TAX_RATE";XCTAssertThrowsError(try p.validate())
    }
    func testFieldReceiptCannotChangeEnumOrderOrPermission() throws {
        var p=proposal(.scopedField);p.values["valueType"]="enum";p.values["enumValues"]="SMALL|LARGE"
        var d=control(.scopedField);d.enumValues=["SMALL","LARGE"];try d.validate(proposal:p)
        d.enumValues=["LARGE","SMALL"];XCTAssertThrowsError(try d.validate(proposal:p))
    }
    func testTagsRejectUnknownDuplicateOwnersAndEmptyNames() {
        for (key,value) in [("ownerTypes","PRODUCT|PRODUCT"),("ownerTypes","TAX"),("displayName"," ")] {
            var p=proposal(.tagDefinition);p.values[key]=value;XCTAssertThrowsError(try p.validate())
        }
    }
    func testDefinitionControlRejectsFieldsFromAnotherKind() {
        var d=control(.tagDefinition);d.scopeId=UUID();XCTAssertThrowsError(try d.validate(proposal:proposal(.tagDefinition)))
        d=control(.scopedField);d.productId=UUID();XCTAssertThrowsError(try d.validate(proposal:proposal(.scopedField)))
    }
    func testCandidateMustBindExactDefinitionAndScopeReference() throws {
        let p=proposal(.scopedSequence)
        var candidate=AdminConfigurationCandidate(kind:p.kind,code:p.code,reference:p.definitionReference,owner:p.kind.owner,version:1,effectiveFrom:p.validFrom,effectiveUntil:nil,values:p.values)
        candidate.definition=control(.scopedSequence);try candidate.validate(proposal:p)
        candidate.definition=nil;XCTAssertThrowsError(try candidate.validate(proposal:p))
    }
    func testPackagingReceiptRequiresConversionAndMatchingControl() throws {
        let p=proposal();var candidate=AdminConfigurationCandidate(kind:p.kind,code:p.code,reference:p.definitionReference,owner:p.kind.owner,version:1,effectiveFrom:p.validFrom,effectiveUntil:p.validUntil,values:p.values)
        candidate.definition=control();let preview=AdminConfigurationPreview(schemaVersion:1,organizationId:"org_test",previewId:UUID(),previewHash:String(repeating:"a",count:64),expiresAt:"2099-01-01T00:00:00Z",candidate:candidate,configurationApplied:false)
        let key=UUID(),target=UUID()
        var receipt=AdminConfigurationReceipt(schemaVersion:1,organizationId:"org_test",previewId:preview.previewId,previewHash:preview.previewHash,commandId:UUID(),requestKey:key,auditId:UUID(),snapshotId:UUID(),targetId:target,targetReference:target.uuidString.lowercased(),kind:p.kind,code:p.code,version:1,configurationApplied:true)
        receipt.definitionControl=control();receipt.packagingConversionId=UUID();try receipt.validate(organization:"org_test",preview:preview,key:key)
        receipt.packagingConversionId=nil;XCTAssertThrowsError(try receipt.validate(organization:"org_test",preview:preview,key:key))
    }
}

@MainActor
final class AdminFoundationImportTests:XCTestCase {
    private func proposal(_ kind:AdminConfigurationKind = .importStage)->AdminConfigurationProposal {
        let formatter=ISO8601DateFormatter()
        let source="{\"schemaVersion\":1,\"rows\":[{\"sourceIdentifier\":\"external-kg\",\"code\":\"KG\",\"category\":\"MASS\",\"symbol\":\"kg\",\"decimalScale\":\"3\",\"rounding\":\"HALF_EVEN\"}]}"
        let values=kind == .importStage ? ["sourceName":"units.json","locale":"es-EC","timeZone":"America/Guayaquil","sourceJson":source] : ["batchId":"11111111-1111-4111-8111-111111111111","duplicatePolicy":"REQUIRE_REVIEW"]
        return AdminConfigurationProposal(kind:kind,code:"IMPORT_TEST",expectedVersion:0,reason:"Revisar importación de unidades",validFrom:formatter.string(from:Date().addingTimeInterval(-60)),validUntil:formatter.string(from:Date().addingTimeInterval(3600)),values:values)
    }
    private func changed(_ original:AdminConfigurationProposal,_ key:String,_ value:String)->AdminConfigurationProposal {
        var values=original.values;values[key]=value
        return AdminConfigurationProposal(kind:original.kind,code:original.code,expectedVersion:original.expectedVersion,reason:original.reason,validFrom:original.validFrom,validUntil:original.validUntil,values:values)
    }
    private func control(_ p:AdminConfigurationProposal)->AdminImportControl {
        let hash=SHA256.hash(data:Data(p.values["sourceJson"]!.utf8)).map({String(format:"%02x",$0)}).joined()
        return AdminImportControl(batchId:nil,fileHash:hash,duplicatePolicy:"REQUIRE_REVIEW",rowCount:1,createCount:1,matchCount:0,errorCount:0,sourceRetained:true,allOrNothing:true,canonicalOwner:"foundation.quantity",masterUpdatesAllowed:false,rows:[AdminImportRow(rowNumber:1,sourceIdentifier:"external-kg",code:"KG",decision:"CREATE",error:nil,targetId:nil)])
    }
    func testThreeImportOperationsUseImportRoutes() { for kind in [AdminConfigurationKind.importStage,.importApply,.importReject] { XCTAssertEqual(kind.routeGroup,"imports");XCTAssertEqual(kind.owner,"foundation.data_quality");XCTAssertTrue(kind.isImport) } }
    func testValidSourceRequiresExplicitContext() throws { try proposal().validate();XCTAssertThrowsError(try changed(proposal(),"locale","").validate());XCTAssertThrowsError(try changed(proposal(),"timeZone","Fake/City").validate()) }
    func testInvalidTemplateAndOversizedSourceAreRejected() { XCTAssertThrowsError(try changed(proposal(),"sourceJson","{}").validate());XCTAssertThrowsError(try changed(proposal(),"sourceJson",String(repeating:"x",count:32769)).validate()) }
    func testSourceFileHashBindsOriginalBytes() throws { let p=proposal();let c=control(p);try c.validate(proposal:p);XCTAssertThrowsError(try c.validate(proposal:changed(p,"sourceJson",p.values["sourceJson"]!+" "))) }
    func testNoImplicitAutomaticMergePolicy() throws { try proposal(.importApply).validate();XCTAssertThrowsError(try changed(proposal(.importApply),"duplicatePolicy","AUTO_MERGE").validate()) }
    func testBatchReferenceMustBeCanonicalUUID() { XCTAssertThrowsError(try changed(proposal(.importApply),"batchId","foreign").validate()) }
    func testRowReportSurvivesEncoding() throws { let p=proposal();let c=control(p);let data=try JSONEncoder().encode(c);let decoded=try JSONDecoder().decode(AdminImportControl.self,from:data);XCTAssertEqual(decoded,c);try decoded.validate(proposal:p) }
    func testStageReceiptCannotClaimCanonicalWrites() throws {
        let c=control(proposal());let id=UUID()
        let good=AdminImportResult(batchId:id,fileHash:c.fileHash,status:"REVIEW_REQUIRED",rowCount:1,errorCount:0,canonicalWrites:0,aliasLinks:0,sourceRetained:true,allOrNothing:true)
        try good.validate(control:c,kind:.importStage,target:id)
        let bad=AdminImportResult(batchId:id,fileHash:c.fileHash,status:"REVIEW_REQUIRED",rowCount:1,errorCount:0,canonicalWrites:1,aliasLinks:0,sourceRetained:true,allOrNothing:true)
        XCTAssertThrowsError(try bad.validate(control:c,kind:.importStage,target:id))
    }
    func testReceiptCannotChangeBatchIdentity() { let c=control(proposal());let result=AdminImportResult(batchId:UUID(),fileHash:c.fileHash,status:"REVIEW_REQUIRED",rowCount:1,errorCount:0,canonicalWrites:0,aliasLinks:0,sourceRetained:true,allOrNothing:true);XCTAssertThrowsError(try result.validate(control:c,kind:.importStage,target:UUID())) }
}

private func historySample(count: Int = 1, more: Bool = false, organization: String = "org", start: Int = 100) throws -> Data {
    let rows: [[String: Any]] = (0..<count).map { offset in
        let n = start - offset
        return ["snapshotId": String(format: "00000000-0000-4000-8000-%012d", n),
                "kind": "UNIT_DEFINITION", "code": "UNIT_\(n)", "version": 1,
                "effectiveFrom": "2026-11-01T00:00:00Z", "effectiveUntil": NSNull(),
                "createdAt": "2026-11-03T10:00:00." + String(format: "%06d", n) + "Z",
                "checksumSha256": String(repeating: "a", count: 64)]
    }
    return try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "organizationId": organization,
        "actorMembershipId": "mem", "foundationCode": "F02", "readOnly": true, "items": rows,
        "hasMore": more, "nextCursor": more ? (rows.last?["snapshotId"] ?? NSNull()) : NSNull()])
}

@MainActor
private final class HistoryTestRepository: AdminFoundationHistoryRepository {
    var current = "org|actor|session"
    var fail: AdminFoundationControlError?
    var data = try! historySample()
    var delayed = false
    var pending: [CheckedContinuation<AdminFoundationHistoryPage, Error>] = []
    func context(organizationId: String) throws -> String { current }
    func history(organizationId: String, section: AdminFoundationSection, after: UUID?) async throws -> AdminFoundationHistoryPage {
        if let fail { throw fail }
        if delayed { return try await withCheckedThrowingContinuation { pending.append($0) } }
        return try JSONDecoder().decode(AdminFoundationHistoryPage.self, from: data)
    }
}

@MainActor
final class AdminFoundationHistoryTests: XCTestCase {
    private func page(_ data: Data) throws -> AdminFoundationHistoryPage {
        try JSONDecoder().decode(AdminFoundationHistoryPage.self, from: data)
    }
    private func changed(_ key: String, _ value: Any) throws -> AdminFoundationHistoryPage {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: historySample()) as? [String: Any])
        object[key] = value
        return try page(JSONSerialization.data(withJSONObject: object))
    }
    func testAllOperationsBelongToExactlyOneOfElevenSections() {
        let grouped = AdminFoundationSection.allCases.flatMap(\.kinds)
        XCTAssertEqual(Set(grouped), Set(AdminConfigurationKind.allCases))
        XCTAssertEqual(grouped.count, AdminConfigurationKind.allCases.count)
        XCTAssertTrue(AdminFoundationSection.allCases.allSatisfy { !$0.kinds.isEmpty })
        XCTAssertEqual(AdminConfigurationKind.importApply.foundationSection, .imports)
        XCTAssertEqual(AdminConfigurationKind.jobRetry.foundationSection, .calendar)
    }
    func testHistoryDecodesAndKeepsExactSnapshotIdentity() throws {
        let value = try page(historySample())
        try value.validate(organization: "org", section: .units)
        XCTAssertEqual(value.items.first?.code, "UNIT_100")
        XCTAssertTrue(value.readOnly); XCTAssertNil(value.nextCursor)
    }
    func testForeignOrganizationAndFoundationRejected() throws {
        XCTAssertThrowsError(try page(historySample()).validate(organization: "other", section: .units))
        XCTAssertThrowsError(try page(historySample()).validate(organization: "org", section: .fields))
        XCTAssertThrowsError(try changed("foundationCode", "F09").validate(organization: "org", section: .fields))
    }
    func testUnknownSchemaAndMutationFlagRejected() throws {
        XCTAssertThrowsError(try changed("schemaVersion", 2).validate(organization: "org", section: .units))
        XCTAssertThrowsError(try changed("readOnly", false).validate(organization: "org", section: .units))
    }
    func testMoreRequiresFullPageAndMatchingLastCursor() throws {
        try page(historySample(count: 10, more: true)).validate(organization: "org", section: .units)
        XCTAssertThrowsError(try changed("hasMore", true).validate(organization: "org", section: .units))
        XCTAssertThrowsError(try page(historySample(count: 11)).validate(organization: "org", section: .units))
        XCTAssertThrowsError(try changed("nextCursor", UUID().uuidString).validate(organization: "org", section: .units))
    }
    func testMicrosecondOrderingDoesNotCollapseToMilliseconds() throws {
        let value = try page(historySample(count: 3))
        try value.validate(organization: "org", section: .units)
        XCTAssertEqual(value.items.map(\.code), ["UNIT_100", "UNIT_99", "UNIT_98"])
    }
    func testDuplicateIdsAndRepeatedCursorRejected() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: historySample()) as? [String: Any])
        let rows = try XCTUnwrap(object["items"] as? [[String: Any]])
        object["items"] = rows + rows
        XCTAssertThrowsError(try page(JSONSerialization.data(withJSONObject: object)).validate(organization: "org", section: .units))
        let value = try page(historySample())
        XCTAssertThrowsError(try value.validate(organization: "org", section: .units, after: value.items[0].id))
    }
    func testModelClearsPrivilegedHistoryOnAuthorizationFailure() async throws {
        let repository = HistoryTestRepository(); let model = AdminFoundationHistoryViewModel(repository: repository)
        await model.load(organization: "org", section: .units); XCTAssertEqual(model.entries.count, 1)
        repository.fail = .rejected(403)
        await model.load(organization: "org", section: .units)
        XCTAssertTrue(model.entries.isEmpty); XCTAssertFalse(model.verified); XCTAssertNotNil(model.message)
    }
    func testPaginationAppendsDisjointRows() async throws {
        let repository = HistoryTestRepository(); repository.data = try historySample(count: 10, more: true)
        let model = AdminFoundationHistoryViewModel(repository: repository)
        await model.load(organization: "org", section: .units)
        repository.data = try historySample(count: 1, start: 90)
        await model.load(organization: "org", section: .units, more: true)
        XCTAssertEqual(model.entries.count, 11); XCTAssertNil(model.nextCursor)
    }
    func testPaginationRejectsContextChangeAndClearsOldRows() async throws {
        let repository = HistoryTestRepository(); repository.data = try historySample(count: 10, more: true)
        let model = AdminFoundationHistoryViewModel(repository: repository)
        await model.load(organization: "org", section: .units)
        repository.current = "org|other|session"
        await model.load(organization: "org", section: .units, more: true)
        XCTAssertTrue(model.entries.isEmpty); XCTAssertFalse(model.verified)
    }
    func testLateResponseCannotRepopulateAfterLeavingScreen() async throws {
        let repository = HistoryTestRepository(); repository.delayed = true
        let model = AdminFoundationHistoryViewModel(repository: repository)
        let task = Task { await model.load(organization: "org", section: .units) }
        while repository.pending.isEmpty { await Task.yield() }
        model.invalidate()
        repository.pending.removeFirst().resume(returning: try page(historySample()))
        await task.value
        XCTAssertTrue(model.entries.isEmpty); XCTAssertFalse(model.verified)
    }
    func testTransportUsesFrozenTenantGetAndNoScopeOverrides() async throws {
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: "token", accessTokenExpiresAt: expiry, refreshToken: "refresh", refreshTokenExpiresAt: expiry, sessionId: "session", userId: "actor", mustChangePassword: false)
        let repo = RemoteAdminFoundationConfigurationRepository(baseURL: URL(string: "https://nexo.example.invalid")!, tokenStore: InMemoryAuthTokenStore(tokens: tokens), organizationStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), protocolClasses: [FoundationControlURLProtocol.self])
        defer { FoundationControlURLProtocol.handler = nil }
        FoundationControlURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/api/v1/admin/foundations/history/F02")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id")); XCTAssertNil(request.httpBody)
            XCTAssertNil(request.url?.query); XCTAssertFalse(request.httpShouldHandleCookies)
            return (200, try historySample(), ["Content-Type": "application/json", "Cache-Control": "no-store"])
        }
        _ = try await repo.history(organizationId: "org", section: .units, after: nil)
    }
    func testImportLargerThanEightKiBReachesServerWithinDeclaredLimit() async throws {
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let tokens = SessionTokens(accessToken: "token", accessTokenExpiresAt: expiry, refreshToken: "refresh", refreshTokenExpiresAt: expiry, sessionId: "session", userId: "actor", mustChangePassword: false)
        let repo = RemoteAdminFoundationConfigurationRepository(baseURL: URL(string: "https://nexo.example.invalid")!, tokenStore: InMemoryAuthTokenStore(tokens: tokens), organizationStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), protocolClasses: [FoundationControlURLProtocol.self])
        let source = "{\"schemaVersion\":1,\"rows\":[{\"sourceIdentifier\":\"kg\",\"code\":\"KG\",\"category\":\"MASS\",\"symbol\":\"kg\",\"decimalScale\":\"3\",\"rounding\":\"HALF_EVEN\"}]}" + String(repeating: " ", count: 20000)
        let proposal = AdminConfigurationProposal(kind: .importStage, code: "IMPORT_LARGE", expectedVersion: 0, reason: "Validar archivo dentro del límite", validFrom: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60)), validUntil: expiry, values: ["sourceName": "units.json", "locale": "es-EC", "timeZone": "America/Guayaquil", "sourceJson": source])
        try proposal.validate()
        var called = false
        defer { FoundationControlURLProtocol.handler = nil }
        FoundationControlURLProtocol.handler = { request in
            called = true
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v1/admin/foundations/imports/previews")
            return (403, Data("{}".utf8), ["Content-Type": "application/json", "Cache-Control": "no-store"])
        }
        do { _ = try await repo.preview(organizationId: "org", proposal: proposal); XCTFail("Expected the simulated server denial") }
        catch { XCTAssertEqual(error as? AdminFoundationControlError, .rejected(403)) }
        XCTAssertTrue(called)
    }

}
