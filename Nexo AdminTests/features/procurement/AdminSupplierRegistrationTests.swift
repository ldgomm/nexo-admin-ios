import Foundation
import XCTest
@testable import Nexo_Admin

private final class RegistrationRepository: AdminSupplierRepository, @unchecked Sendable {
    var origin = APICommandContext(organizationId: "org", userId: "actor", sessionId: "session")
    var review = AdminSupplierRegistrationReview(decision: .reviewName, matchCount: 1, matches: [.init(id: "sup_01",name: "Mercado")], reviewToken: String(repeating: "a",count: 64))
    var keys: [String] = []
    var tickets: [String?] = []
    var checks = 0
    var create: (String?) throws -> AdminSupplierMutationResult = { _ in throw AdminSupplierRegistrationError.nameReview }
    func supplierReadContext() throws -> APICommandContext? { origin }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage { .init(suppliers: [], nextCursor: nil, hasMore: false) }
    func getSupplier(id: String) async throws -> AdminSupplier { .fixture(id: id) }
    func reviewSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierRegistrationReview { checks += 1; return review }
    func createSupplier(_ input: AdminSupplierWriteInput, reviewToken: String?) async throws -> AdminSupplierMutationResult {
        keys.append(input.idempotencyKey); tickets.append(reviewToken); return try create(reviewToken)
    }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { try await createSupplier(input, reviewToken: nil) }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    var termKeys: [String] = []
    var termReviews = 0
    var termResult: (String, AdminSupplierTermsDraft) throws -> AdminSupplierMutationResult = { _, _ in throw AppError.transport("Respuesta perdida") }
    func reviewTerms(id: String, draft: AdminSupplierTermsDraft, origin: APICommandContext) async throws -> AdminSupplierTermsReview {
        termReviews += 1
        return .init(supplierId: id, previousTerms: .init(mode: .immediate, netDays: nil, label: nil),
                     terms: draft.terms, expectedVersion: draft.expectedVersion)
    }
    func applyTerms(id: String, draft: AdminSupplierTermsDraft, key: String, origin: APICommandContext) async throws -> AdminSupplierMutationResult {
        termKeys.append(key)
        return try termResult(id, draft)
    }
    var statusReviews = 0
    var statusInputs: [AdminSupplierStatusInput] = []
    var statusResult: (String, AdminSupplierStatusInput) throws -> AdminSupplierMutationResult = { _, _ in throw AppError.transport("Respuesta perdida") }
    func previewStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierStatusReview {
        statusReviews += 1
        return .init(supplierId:id, previousStatus:"ACTIVE",status:input.status.rawValue,expectedVersion:input.expectedVersion)
    }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult {
        statusInputs.append(input)
        return try statusResult(id,input)
    }
}

private final class RegistrationURLProtocol: URLProtocol, @unchecked Sendable {
    private static let sync = NSLock()
    private static var handlers: [String:(URLRequest) throws -> (Int,Data)] = [:]
    static func install(_ host: String, _ handler: ((URLRequest) throws -> (Int,Data))?) {
        sync.lock(); defer { sync.unlock() };handlers[host]=handler
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.sync.lock(); let responder=Self.handlers[request.url?.host ?? ""]; Self.sync.unlock()
        do {
            guard let responder, let url=request.url else { throw URLError(.badURL) }
            let (status,data)=try responder(request)
            let response=HTTPURLResponse(url: url,statusCode: status,httpVersion: "HTTP/1.1",headerFields: ["Content-Type":"application/json","Cache-Control":"no-store"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed);client?.urlProtocol(self,didLoad:data);client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self,didFailWithError:error) }
    }
    override func stopLoading() {}
}

@MainActor
final class AdminSupplierRegistrationTests: XCTestCase {
    private func draft(_ key: String=UUID().uuidString) -> AdminSupplierWriteInput {
        .init(legalName:"Mercado",tradeName:"",identificationType:nil,identificationNumber:"",email:"",phone:"",address:"",categories:[],
              contacts:[],paymentTermsMode:.immediate,netDays:nil,paymentTermsLabel:"",paymentTermsNotes:"",notes:"",expectedVersion:nil,idempotencyKey:key)
    }

    func testSupplierCreateRequiresSeparateHumanConsentForEqualNames() async {
        let repo=RegistrationRepository()
        let vm=AdminSupplierViewModel(repository:repo,permissions:["suppliers.view","suppliers.create"])
        let input=draft()
        vm.beginRegistration()
        let first=await vm.create(input)
        XCTAssertFalse(first);XCTAssertEqual(repo.tickets.count,1);XCTAssertNil(repo.tickets[0]);XCTAssertEqual(vm.nameReview?.matchCount,1)
        repo.create = { token in
            XCTAssertEqual(token,String(repeating:"a",count:64))
            return .init(supplier:.fixture(id:"sup_created"),requestId:UUID().uuidString,idempotencyReplayed:false)
        }
        let second=await vm.create(input,confirmingName:true)
        XCTAssertTrue(second);XCTAssertNil(vm.nameReview);XCTAssertEqual(repo.keys,[input.idempotencyKey,input.idempotencyKey])
    }

    func testSupplierCreateRejectsApprovalForEditedDraftOrNewOrganization() async {
        let repo=RegistrationRepository();let vm=AdminSupplierViewModel(repository:repo,permissions:["business.full_access"])
        var input=draft();vm.beginRegistration()
        _ = await vm.create(input)
        input.legalName="Otro nombre"
        let edited=await vm.create(input,confirmingName:true)
        XCTAssertFalse(edited);XCTAssertEqual(repo.keys.count,1);XCTAssertNil(vm.nameReview)
        repo.origin = .init(organizationId:"otra",userId:"actor",sessionId:"otra")
        let changed=await vm.create(input)
        XCTAssertFalse(changed);XCTAssertEqual(repo.keys.count,1)
    }

    func testSupplierCreateRetriesLostResponseWithOriginalKeyBeforeMatching() async {
        let repo=RegistrationRepository();let vm=AdminSupplierViewModel(repository:repo,permissions:["business.full_access"]);let input=draft()
        repo.create = { _ in throw AppError.transport("Se perdió la respuesta") }
        let lost=await vm.create(input);XCTAssertFalse(lost)
        repo.create = { _ in .init(supplier:.fixture(id:"sup_receipt"),requestId:UUID().uuidString,idempotencyReplayed:true) }
        let recovered=await vm.create(input)
        XCTAssertTrue(recovered);XCTAssertEqual(repo.keys,[input.idempotencyKey,input.idempotencyKey]);XCTAssertEqual(repo.checks,0)
        XCTAssertEqual(vm.suppliers.map(\.id),["sup_receipt"])
    }

    func testSupplierIdentityConflictHasNoOverrideAndDoesNotPublishRows() async {
        let repo=RegistrationRepository();let vm=AdminSupplierViewModel(repository:repo,permissions:["business.full_access"])
        repo.create = { _ in throw AdminSupplierRegistrationError.identityConflict }
        let created=await vm.create(draft())
        XCTAssertFalse(created);XCTAssertNil(vm.nameReview);XCTAssertTrue(vm.suppliers.isEmpty);XCTAssertEqual(repo.checks,0)
        XCTAssertEqual(vm.errorMessage,AdminSupplierRegistrationError.identityConflict.errorDescription)
    }

    func testSupplierRegistrationUsesAuthenticatedPOSTAndMapsConflictCode() async throws {
        let host=UUID().uuidString.lowercased()+".invalid"
        let cfg=URLSessionConfiguration.ephemeral;cfg.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let token=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"fixture-r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",
                                sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:token),
                                 organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let api=RemoteAdminProcurementAPI(apiClient:net);let input=draft()
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST");XCTAssertNil(req.url?.query)
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            if req.url?.path.hasSuffix("/preview")==true {
                XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
                return (200,Data(#"{"decision":"CLEAR","matchCount":0,"matches":[],"reviewToken":null}"#.utf8))
            }
            XCTAssertEqual(req.url?.path,"/api/v1/admin/procurement/suppliers")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),input.idempotencyKey)
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Supplier-Review"),String(repeating:"b",count:64))
            return (409,Data(#"{"error":"SUPPLIER_NAME_REVIEW_REQUIRED"}"#.utf8))
        }
        let pre=try await api.reviewSupplier(input.toDTO());XCTAssertEqual(pre.decision,.clear)
        do { _ = try await api.createSupplier(input.toDTO(),idempotencyKey:input.idempotencyKey,reviewToken:String(repeating:"b",count:64));XCTFail("Faltó revisión") }
        catch AdminSupplierRegistrationError.nameReview {}
    }
}

@MainActor
final class AdminSupplierStatusTests: XCTestCase {
    private let id = "sup_001"
    private func change(key: String = UUID().uuidString) -> AdminSupplierStatusInput {
        AdminSupplierStatusInput(status: .blocked, reason: "  Cambio de contrato  ", expectedVersion: 1, idempotencyKey: key)
    }

    func testSupplierStatusPreviewIsReadOnlyAndPinsTheFormSession() async {
        let repo = RegistrationRepository()
        let vm = AdminSupplierViewModel(repository:repo, permissions:["suppliers.view","suppliers.status_manage"])
        vm.beginStatusChange()
        let draft = change()
        let preview = await vm.previewStatus(id:id,input:draft)
        XCTAssertEqual(preview?.previousStatus,"ACTIVE"); XCTAssertEqual(preview?.status,"BLOCKED")
        XCTAssertEqual(repo.statusReviews,1); XCTAssertEqual(repo.statusInputs.count,0)
        repo.origin = .init(organizationId:"new-org",userId:"new-user",sessionId:"new-session")
        let accepted = await vm.changeStatus(id:id,input:draft)
        XCTAssertFalse(accepted); XCTAssertTrue(repo.statusInputs.isEmpty); XCTAssertTrue(vm.suppliers.isEmpty)
    }

    func testSupplierStatusLostResponseRetriesOriginalKeyAndShowsCurrentState() async {
        let repo=RegistrationRepository()
        let vm=AdminSupplierViewModel(repository:repo,permissions:["business.full_access"])
        vm.beginStatusChange()
        let draft=change()
        let first=await vm.changeStatus(id:id,input:draft)
        XCTAssertFalse(first)
        repo.statusResult = { id, _ in .init(supplier:.fixture(id:id,status:.active,version:3),requestId:UUID().uuidString,idempotencyReplayed:true) }
        let second=await vm.changeStatus(id:id,input:draft)
        XCTAssertTrue(second); XCTAssertEqual(repo.statusInputs.map(\.idempotencyKey),[draft.idempotencyKey,draft.idempotencyKey])
        XCTAssertEqual(vm.suppliers.first?.status,.active); XCTAssertEqual(vm.suppliers.first?.version,3)
    }

    func testSupplierStatusDoesNotPublishLateReplyOrAnotherSupplier() async {
        let repo=RegistrationRepository()
        let vm=AdminSupplierViewModel(repository:repo,permissions:["business.full_access"])
        vm.beginStatusChange()
        repo.statusResult = { _, _ in .init(supplier:.fixture(id:"sup_other",status:.blocked,version:2),requestId:"req",idempotencyReplayed:false) }
        let wrong = await vm.changeStatus(id:id,input:change()); XCTAssertFalse(wrong)
        repo.statusResult = { [weak repo] id, _ in
            repo?.origin = .init(organizationId:"org",userId:"actor",sessionId:"updated-session")
            return .init(supplier:.fixture(id:id,status:.blocked,version:2),requestId:"req",idempotencyReplayed:false)
        }
        let late=await vm.changeStatus(id:id,input:change());XCTAssertFalse(late);XCTAssertTrue(vm.suppliers.isEmpty)
        let reader=AdminSupplierViewModel(repository:repo,permissions:["suppliers.view"])
        XCTAssertFalse(reader.canManageStatus)
        let denied=await reader.previewStatus(id:id,input:change());XCTAssertNil(denied);XCTAssertEqual(repo.statusReviews,0)
    }

    func testSupplierStatusStaleVersionReloadsDetailBeforeAnotherDecision() async {
        let repo = RegistrationRepository()
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        vm.beginStatusChange()
        repo.statusResult = { _, _ in throw AdminSupplierStatusError.outdated }
        let saved = await vm.changeStatus(id:id,input:change())
        XCTAssertFalse(saved)
        XCTAssertEqual(vm.detail?.id,id)
        XCTAssertNil(vm.successMessage)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertEqual(repo.statusInputs.count,1)
    }

    func testSupplierStatusClientSendsExactScopedPreviewAndConfirmation() async throws {
        let host=UUID().uuidString.lowercased()+".invalid"
        let cfg=URLSessionConfiguration.ephemeral; cfg.protocolClasses=[RegistrationURLProtocol.self]
        let session=URLSession(configuration:cfg)
        defer { RegistrationURLProtocol.install(host,nil); session.invalidateAndCancel() }
        let token=SessionTokens(accessToken:"fixture",accessTokenExpiresAt:"2099-01-01T00:00:00Z",refreshToken:"fixture-r",refreshTokenExpiresAt:"2099-01-01T00:00:00Z",sessionId:"s",userId:"u",mustChangePassword:false)
        let env=AppEnvironment(baseURL:URL(string:"https://"+host)!,appName:"Nexo Admin",apiVersion:"v1",buildConfiguration:.debug)
        let net=DefaultAPIClient(environment:env,session:session,tokenStore:InMemoryAuthTokenStore(tokens:token),
                    organizationSelectionStore:InMemoryOrganizationSelectionStore(selectedOrganizationId:"org"),tokenRefreshCoordinator:TokenRefreshCoordinator())
        let api=RemoteAdminProcurementAPI(apiClient:net)
        let draft=change()
        let preview = #"{"supplierId":"sup_001","previousStatus":"ACTIVE","status":"BLOCKED","expectedVersion":1}"#
        let wire = #"{"data":{"id":"sup_001","legalName":"Proveedor","categories":[],"contacts":null,"paymentTerms":{"mode":"IMMEDIATE","netDays":0},"defaultCurrency":"USD","status":"BLOCKED","createdAt":"2026-01-01","createdBy":"actor","updatedAt":"2026-01-02","updatedBy":"actor","version":2},"meta":{"requestId":"a3a819e2-9816-4312-9848-000000000001","idempotencyReplayed":false,"appliedStatus":"BLOCKED","appliedVersion":2}}"#
        RegistrationURLProtocol.install(host) { req in
            XCTAssertEqual(req.httpMethod,"POST");XCTAssertNil(req.url?.query)
            XCTAssertEqual(req.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            XCTAssertEqual(req.value(forHTTPHeaderField:"X-Organization-Id"),"org")
            if let data=req.httpBody, let body=try JSONSerialization.jsonObject(with:data) as? [String:Any] {
                XCTAssertEqual(Set(body.keys),["status","expectedVersion","reason"])
                XCTAssertEqual(body["reason"] as? String,"Cambio de contrato")
            }
            if req.url?.path.hasSuffix("/status/preview") == true {
                XCTAssertNil(req.value(forHTTPHeaderField:"Idempotency-Key"))
                return (200,Data(preview.utf8))
            }
            XCTAssertEqual(req.url?.path,"/api/v1/admin/procurement/suppliers/sup_001/status")
            XCTAssertEqual(req.value(forHTTPHeaderField:"Idempotency-Key"),draft.idempotencyKey)
            return (200,Data(wire.utf8))
        }
        let reviewed=try await api.previewStatus(id:id,request:draft.toDTO());XCTAssertEqual(reviewed.supplierId,id)
        let applied=try await api.changeSupplierStatus(id:id,request:draft.toDTO(),idempotencyKey:draft.idempotencyKey)
        XCTAssertEqual(applied.meta.appliedVersion,2)
        RegistrationURLProtocol.install(host) { _ in (200,Data(wire.replacingOccurrences(of:"\"appliedVersion\":2",with:"\"appliedVersion\":1").utf8)) }
        do { _ = try await api.changeSupplierStatus(id:id,request:draft.toDTO(),idempotencyKey:draft.idempotencyKey);XCTFail("Se aceptó un recibo ajeno a la versión") }
        catch AdminSupplierStatusError.invalidResponse {}
        RegistrationURLProtocol.install(host) { _ in (409,Data(#"{"error":"SUPPLIER_STATUS_VERSION_CHANGED"}"#.utf8)) }
        do { _ = try await api.previewStatus(id:id,request:draft.toDTO());XCTFail("Faltó el conflicto de versión") }
        catch AdminSupplierStatusError.outdated {}
    }
}

@MainActor
final class AdminSupplierTermsTests: XCTestCase {
    private let id = "sup_001"
    private let draft = AdminSupplierTermsDraft(terms: .init(mode: .netDays, netDays: 30, label: nil),
                                                reason: "Acuerdo por escrito", expectedVersion: 1)

    func testSupplierTermsRequireReviewAndRetryTheReviewedKey() async {
        let repo = RegistrationRepository()
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["suppliers.view", "suppliers.update"])
        vm.beginTermsChange()
        let early = await vm.confirmTerms(id: id)
        XCTAssertFalse(early)
        await vm.reviewTerms(id: id, draft: draft)
        XCTAssertEqual(vm.termsReview?.terms, draft.terms)
        XCTAssertEqual(repo.termReviews, 1)
        XCTAssertTrue(repo.termKeys.isEmpty)
        let wrong = await vm.confirmTerms(id: "sup_other")
        XCTAssertFalse(wrong)
        let lost = await vm.confirmTerms(id: id)
        XCTAssertFalse(lost)
        XCTAssertNotNil(vm.termsReview)
        repo.termResult = { id, _ in .init(supplier: .fixture(id: id, version: 3), requestId: UUID().uuidString, idempotencyReplayed: true) }
        let saved = await vm.confirmTerms(id: id)
        XCTAssertTrue(saved)
        XCTAssertEqual(repo.termKeys.count, 2)
        XCTAssertEqual(Set(repo.termKeys).count, 1)
        XCTAssertNil(vm.termsReview)
    }

    func testSupplierTermsRejectWrongTenantAndRevokedPermission() async {
        let repo = RegistrationRepository()
        for grants: Set<String> in [["suppliers.view"], ["suppliers.update"]] {
            let reader = AdminSupplierViewModel(repository: repo, permissions: grants)
            reader.beginTermsChange()
            await reader.reviewTerms(id: id, draft: draft)
            XCTAssertFalse(reader.canChangeTerms)
            XCTAssertNil(reader.termsReview)
        }
        XCTAssertEqual(repo.termReviews, 0)
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        vm.beginTermsChange()
        await vm.reviewTerms(id: id, draft: draft)
        repo.origin = .init(organizationId: "otro", userId: "u", sessionId: "nueva")
        let accepted = await vm.confirmTerms(id: id)
        XCTAssertFalse(accepted)
        XCTAssertTrue(repo.termKeys.isEmpty)
        XCTAssertNil(vm.termsReview)
    }

    func testSupplierTermsConflictRefreshesDetailAndRequiresAnotherReview() async {
        let repo = RegistrationRepository()
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        vm.beginTermsChange()
        await vm.reviewTerms(id: id, draft: draft)
        repo.termResult = { _, _ in throw AdminSupplierTermsError.outdated }
        let first = await vm.confirmTerms(id: id)
        XCTAssertFalse(first)
        XCTAssertNil(vm.termsReview)
        XCTAssertEqual(vm.detail?.id, id)
        let second = await vm.confirmTerms(id: id)
        XCTAssertFalse(second)
        XCTAssertEqual(repo.termKeys.count, 1)
    }

    func testSupplierTermsValidateBoundsAndIgnoreLateConfirmationFromPreviousSession() async {
        let repo = RegistrationRepository()
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        vm.beginTermsChange()
        for terms in [AdminOrderTerms(mode: .netDays, netDays: 366, label: nil), .init(mode: .immediate, netDays: 9, label: nil),
                      .init(mode: .custom, netDays: nil, label: "  ")] {
            await vm.reviewTerms(id: id, draft: .init(terms: terms, reason: "Revisión", expectedVersion: 1))
        }
        XCTAssertEqual(repo.termReviews, 0)
        await vm.reviewTerms(id: id, draft: draft)
        repo.termResult = { [weak repo] id, _ in
            repo?.origin = .init(organizationId: "org", userId: "actor", sessionId: "nueva")
            return .init(supplier: .fixture(id: id, version: 2), requestId: UUID().uuidString, idempotencyReplayed: false)
        }
        let saved = await vm.confirmTerms(id: id)
        XCTAssertFalse(saved)
        XCTAssertNil(vm.successMessage)
        XCTAssertNil(vm.detail)
    }

    func testSupplierTermsHTTPPreservesScopeAndRejectsAReceiptForAnotherAgreement() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration: cfg)
        defer { RegistrationURLProtocol.install(host, nil); session.invalidateAndCancel() }
        let token = SessionTokens(accessToken: "fixture", accessTokenExpiresAt: "2099-01-01T00:00:00Z", refreshToken: "fixture-r", refreshTokenExpiresAt: "2099-01-01T00:00:00Z", sessionId: "s", userId: "u", mustChangePassword: false)
        let env = AppEnvironment(baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin", apiVersion: "v1", buildConfiguration: .debug)
        let client = DefaultAPIClient(environment: env, session: session, tokenStore: InMemoryAuthTokenStore(tokens: token),
            organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), tokenRefreshCoordinator: TokenRefreshCoordinator())
        let api = RemoteAdminProcurementAPI(apiClient: client)
        let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
        let key = UUID().uuidString
        let preview = #"{"supplierId":"sup_001","previousTerms":{"mode":"IMMEDIATE","netDays":null},"terms":{"mode":"NET_DAYS","netDays":30},"expectedVersion":1}"#
        let applied = #"{"data":{"id":"sup_001","legalName":"P","categories":[],"paymentTerms":{"mode":"NET_DAYS","netDays":30},"defaultCurrency":"USD","status":"ACTIVE","createdAt":"2026-01-01","createdBy":"u","updatedAt":"2026-01-01","updatedBy":"u","version":2},"meta":{"requestId":"a3a819e2-9816-4312-9848-000000000001","idempotencyReplayed":false,"appliedVersion":2,"appliedTerms":{"mode":"NET_DAYS","netDays":30}}}"#
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            if let body = request.httpBody, let json = try JSONSerialization.jsonObject(with: body) as? [String:Any] {
                XCTAssertEqual(Set(json.keys), ["terms", "reason", "expectedVersion"])
            }
            if request.url?.path.hasSuffix("/payment-terms/preview") == true {
                XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                return (200, Data(preview.utf8))
            }
            XCTAssertEqual(request.url?.path, "/api/v1/admin/procurement/suppliers/sup_001/payment-terms")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key)
            return (200, Data(applied.utf8))
        }
        let review = try await api.reviewTerms(id: id, draft: draft, origin: origin)
        XCTAssertEqual(review.expectedVersion, 1)
        let received = try await api.applyTerms(id: id, draft: draft, key: key, origin: origin)
        XCTAssertEqual(received.meta.appliedTerms, draft.terms)
        RegistrationURLProtocol.install(host) { _ in (200, Data(applied.replacingOccurrences(of: "30", with: "45").utf8)) }
        do { _ = try await api.applyTerms(id: id, draft: draft, key: key, origin: origin); XCTFail("Recibo de otro acuerdo") }
        catch AdminSupplierTermsError.invalidResponse {}
        RegistrationURLProtocol.install(host) { _ in (409, Data(#"{"error":"SUPPLIER_TERMS_VERSION_CHANGED"}"#.utf8)) }
        do { _ = try await api.reviewTerms(id: id, draft: draft, origin: origin); XCTFail("Se esperaba conflicto de versión") }
        catch AdminSupplierTermsError.outdated {}
    }
}
