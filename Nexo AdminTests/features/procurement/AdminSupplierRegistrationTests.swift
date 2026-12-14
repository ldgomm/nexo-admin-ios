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

final class RegistrationURLProtocol: URLProtocol, @unchecked Sendable {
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

private final class SupplierProfileTestRepository: AdminSupplierRepository, @unchecked Sendable {
    var origin = APICommandContext(organizationId: "org", userId: "owner", sessionId: "profile")
    var current = AdminSupplier.fixture(id: "sup_001")
    var answers = 0
    var keys: [String] = []
    var confirm: (AdminSupplierWriteInput) throws -> AdminSupplierMutationResult = { _ in throw AppError.transport("Lost response") }

    func supplierReadContext() throws -> APICommandContext? { origin }
    func getSupplier(id: String) async throws -> AdminSupplier { current }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage {
        .init(suppliers: [current], nextCursor: nil, hasMore: false)
    }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func reviewProfile(_ draft: AdminSupplierProfileDraft, origin: APICommandContext) async throws -> AdminSupplierProfileReview {
        answers += 1
        return .init(supplierId: draft.id, expectedVersion: draft.version, changedFields: ["legalName"],
                     previousLegalName: draft.original.legalName, legalName: draft.input.legalName, tradeName: draft.original.tradeName,
                     matchCount: 1, matches: [.init(id: "sup_002", name: "Market")], reviewToken: String(repeating: "a", count: 64))
    }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult {
        guard let approval = input.profileApproval else { throw AppError.forbidden }
        keys.append(approval.key)
        return try confirm(input)
    }
}

extension AdminSupplierRegistrationTests {
    private func profileInput(_ row: AdminSupplier) -> AdminSupplierWriteInput {
        var input = draft()
        input.legalName = "Market"
        input.tradeName = row.tradeName ?? ""
        input.expectedVersion = row.version
        input.identificationType = row.identificationType
        input.identificationNumber = row.identificationNumber ?? ""
        input.phone = row.phone ?? ""
        input.email = row.email ?? ""
        input.address = row.address ?? ""
        input.notes = row.notes ?? ""
        input.categories = row.categories
        input.contacts = (row.contacts ?? []).map {
            AdminSupplierContactInput(serverId: $0.id, name: $0.name, role: $0.role ?? "",
                email: $0.email ?? "", phone: $0.phone ?? "", isPrimary: $0.isPrimary, notes: $0.notes ?? "")
        }
        input.paymentTermsMode = row.paymentTerms.mode
        input.netDays = row.paymentTerms.netDays
        input.paymentTermsLabel = row.paymentTerms.label ?? ""
        input.paymentTermsNotes = row.paymentTerms.notes ?? ""
        return input
    }

    func testSupplierEditExcludesProtectedFieldsAndRequiresAnUnmaskedOriginalAndStableContacts() throws {
        let original = AdminSupplier.fixture()
        let input = profileInput(original)
        let change = try AdminSupplierProfileDraft(original, input, reason: "  Correction  ")
        let data = try JSONEncoder().encode(change)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        let profile = try XCTUnwrap(json["profile"] as? [String:Any])
        XCTAssertEqual(Set(json.keys), ["profile","expectedVersion","reason"])
        XCTAssertEqual(json["reason"] as? String, "Correction")
        XCTAssertEqual(Set(profile.keys), ["legalName","tradeName","notes","paymentTermsNotes","categories","address","email","phone","contacts"])
        XCTAssertTrue(profile["paymentTermsNotes"] is NSNull)
        XCTAssertEqual((profile["contacts"] as? [[String:Any]])?.first?["id"] as? String, "scon_1")
        XCTAssertThrowsError(try AdminSupplierProfileDraft(.fixture(contacts: nil), input, reason: "Review"))
        var altered = input
        altered.contacts.removeAll()
        XCTAssertThrowsError(try AdminSupplierProfileDraft(original, altered, reason: "Review"))
        altered = input
        altered.netDays = 45
        XCTAssertThrowsError(try AdminSupplierProfileDraft(original, altered, reason: "Review"))
        altered = input
        altered.identificationNumber = "EC-10"
        XCTAssertThrowsError(try AdminSupplierProfileDraft(original, altered, reason: "Review"))
        altered = input
        altered.categories = []
        XCTAssertThrowsError(try AdminSupplierProfileDraft(original, altered, reason: "Review"))
        XCTAssertThrowsError(try AdminSupplierProfileDraft(original, input, reason: "  "))
        XCTAssertFalse(AdminSupplierAccess.canUpdate(["suppliers.update","suppliers.view"]))
        XCTAssertFalse(AdminSupplierAccess.canUpdate(["suppliers.update","suppliers.sensitive_view"]))
        XCTAssertTrue(AdminSupplierAccess.canUpdate(["suppliers.view","suppliers.update","suppliers.sensitive_view"]))
    }

    func testSupplierEditShowsMatchesRequiresASeparateDecisionAndKeepsTheSameRetryKey() async throws {
        let source = SupplierProfileTestRepository()
        let row = source.current
        let vm = AdminSupplierViewModel(repository: source, permissions: ["business.full_access"])
        await vm.refresh()
        await vm.loadDetail(id: row.id)
        vm.beginProfileChange()
        let input = profileInput(row)
        let early = await vm.confirmProfile(row, input: input, reason: "Review")
        XCTAssertFalse(early)
        await vm.reviewProfile(row, input: input, reason: "Review")
        XCTAssertEqual(vm.profileReview?.matches.first?.id, "sup_002")
        XCTAssertTrue(source.keys.isEmpty)
        let lost = await vm.confirmProfile(row, input: input, reason: "Review")
        XCTAssertFalse(lost)
        XCTAssertNotNil(vm.profileReview)
        source.confirm = { command in
            XCTAssertEqual(command.profileApproval?.token, String(repeating: "a", count: 64))
            source.current = .fixture(id: row.id, legalName: "Market", version: 2)
            return .init(supplier: source.current, requestId: UUID().uuidString, idempotencyReplayed: true)
        }
        let recovered = await vm.confirmProfile(row, input: input, reason: "Review")
        XCTAssertTrue(recovered)
        XCTAssertEqual(source.keys.count, 2)
        XCTAssertEqual(Set(source.keys).count, 1)
        XCTAssertEqual(source.answers, 1)
        XCTAssertNil(vm.profileReview)
        XCTAssertEqual(vm.detail?.version, 2)
        XCTAssertEqual(vm.suppliers.first?.legalName, "Market")
    }


    func testSupplierEditDiscardsAChangedFormOrAnotherSessionBeforeAnyRequest() async throws {
        let source = SupplierProfileTestRepository()
        let row = source.current
        let input = profileInput(row)
        let vm = AdminSupplierViewModel(repository: source, permissions: ["business.full_access"])
        await vm.loadDetail(id: row.id)
        vm.beginProfileChange()
        await vm.reviewProfile(row, input: input, reason: "Review")
        var edited = input
        edited.notes = "Changed after preview"
        let altered = await vm.confirmProfile(row, input: edited, reason: "Review")
        XCTAssertFalse(altered)
        XCTAssertNil(vm.profileReview)
        await vm.reviewProfile(row, input: input, reason: "Review")
        XCTAssertNotNil(vm.profileReview)
        source.origin = .init(organizationId: "other", userId: "owner", sessionId: "next")
        let switched = await vm.confirmProfile(row, input: input, reason: "Review")
        XCTAssertFalse(switched)
        XCTAssertNil(vm.detail)
        XCTAssertTrue(source.keys.isEmpty)
        XCTAssertNil(vm.profileReview)
    }

    func testSupplierEditRejectsAnUnrelatedOrStaleReceipt() async throws {
        let source = SupplierProfileTestRepository()
        let row = source.current
        let input = profileInput(row)
        let vm = AdminSupplierViewModel(repository: source, permissions: ["business.full_access"])
        await vm.loadDetail(id: row.id)
        vm.beginProfileChange()
        let draft = try AdminSupplierProfileDraft(row, input, reason: "Review")
        for other in [AdminSupplier.fixture(id: "sup_hidden", legalName: "Market", version: 2),
                      .fixture(id: row.id, legalName: "Other", version: 2),
                      .fixture(id: row.id, legalName: "Market", version: 3),
                      .fixture(id: row.id, legalName: "Market", version: 2, contacts: []),
                      .fixture(id: row.id, legalName: "Market", status: .blocked, version: 2)] {
            XCTAssertThrowsError(try draft.verify(.init(supplier: other, requestId: UUID().uuidString, idempotencyReplayed: false)))
        }
        await vm.reviewProfile(row, input: input, reason: "Review")
        source.current = .fixture(id: row.id, legalName: "New version", version: 2)
        source.confirm = { _ in throw SupplierEditError.stale }
        let saved = await vm.confirmProfile(row, input: input, reason: "Review")
        XCTAssertFalse(saved)
        XCTAssertNil(vm.profileReview)
        XCTAssertEqual(vm.detail?.legalName, "New version")
        XCTAssertEqual(vm.errorMessage, SupplierEditError.stale.errorDescription)
    }


    func testSupplierEditHTTPUsesScopedPreviewThenAnAuthenticatedPutWithMatchingReceipt() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration: cfg)
        defer { RegistrationURLProtocol.install(host, nil); session.invalidateAndCancel() }
        let token = SessionTokens(accessToken: "fixture", accessTokenExpiresAt: "2099-01-01T00:00:00Z", refreshToken: "fixture-r",
                                  refreshTokenExpiresAt: "2099-01-01T00:00:00Z", sessionId: "s", userId: "u", mustChangePassword: false)
        let env = AppEnvironment(baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin", apiVersion: "v1", buildConfiguration: .debug)
        let client = DefaultAPIClient(environment: env, session: session, tokenStore: InMemoryAuthTokenStore(tokens: token),
            organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), tokenRefreshCoordinator: TokenRefreshCoordinator())
        let api = RemoteAdminProcurementAPI(apiClient: client)
        let row = AdminSupplier.fixture(id: "sup_001", contacts: [])
        let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
        let key = UUID().uuidString
        let review = String(repeating: "b", count: 64)
        let preview: [String:Any] = ["supplierId": row.id, "expectedVersion": 1, "changedFields": ["legalName"],
            "previousLegalName": row.legalName, "legalName": "Market", "tradeName": row.tradeName!, "matchCount": 0, "matches": [], "reviewToken": review]
        let record: [String:Any] = ["id": row.id, "legalName": "Market", "tradeName": row.tradeName!,
            "identificationType": row.identificationType!.rawValue, "identificationNumber": row.identificationNumber!,
            "email": row.email!, "phone": row.phone!, "address": row.address!, "notes": row.notes!,
            "categories": row.categories, "contacts": [], "paymentTerms": ["mode": "NET_DAYS","netDays": 30] as [String:Any],
            "defaultCurrency": "USD", "status": "ACTIVE", "createdAt": row.createdAt, "createdBy": row.createdBy,
            "updatedAt": row.updatedAt, "updatedBy": row.updatedBy, "version": 2]
        let receipt: [String:Any] = ["requestId": UUID().uuidString,"idempotencyReplayed": false,"appliedVersion": 2,"reviewToken": review]
        let evidence = try JSONSerialization.data(withJSONObject: ["data": record, "meta": receipt])
        let plan = try JSONSerialization.data(withJSONObject: preview)
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertNil(request.url?.query)
            if request.httpMethod == "POST" {
                XCTAssertEqual(request.url?.path, "/api/v1/admin/procurement/suppliers/sup_001/profile/preview")
                XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                return (200, plan)
            }
            XCTAssertEqual(request.httpMethod, "PUT")
            XCTAssertEqual(request.url?.path, "/api/v1/admin/procurement/suppliers/sup_001")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key)
            return (200, evidence)
        }
        let input = profileInput(row)
        let draft = try AdminSupplierProfileDraft(row, input, reason: "Correction")
        let result = try await api.reviewProfile(draft, origin: origin)
        let command = try AdminSupplierProfileDraft(row, input, reason: "Correction", reviewToken: result.reviewToken)
        let edited = try await api.updateSupplier(command, key: key, origin: origin)
        XCTAssertEqual(edited.data.version, 2)
        RegistrationURLProtocol.install(host) { _ in (409, Data(#"{"error":"SUPPLIER_PROFILE_REVIEW_CHANGED"}"#.utf8)) }
        do {
            _ = try await api.updateSupplier(command, key: key, origin: origin)
            XCTFail("An obsolete review must be rejected")
        } catch SupplierEditError.stale {}
    }
}

private final class SupplierMatchTestRepository: AdminSupplierRepository, @unchecked Sendable {
    var origin = APICommandContext(organizationId: "org", userId: "actor", sessionId: "s")
    let row = AdminSupplier.fixture(id: "sup_001")
    var pages: [SupplierMatchPage] = []
    var cursors: [String?] = []
    var keys: [UUID] = []
    var confirm: (SupplierSeparation) throws -> SupplierSeparationReceipt = { _ in throw AppError.transport("Lost response") }
    func supplierReadContext() throws -> APICommandContext? { origin }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage { .init(suppliers: [row], nextCursor: nil, hasMore: false) }
    func getSupplier(id: String) async throws -> AdminSupplier { row }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage {
        guard self.origin == origin, id == row.id, !pages.isEmpty else { throw AppError.forbidden }
        cursors.append(cursor)
        return pages.removeFirst()
    }
    func keepSeparate(id: String, command: SupplierSeparation, key: UUID, origin: APICommandContext) async throws -> SupplierSeparationReceipt {
        guard self.origin == origin, id == row.id else { throw AppError.forbidden }
        keys.append(key)
        return try confirm(command)
    }
}

extension AdminSupplierRegistrationTests {
    private func candidate(_ id: String = "sup_002", signals: [SupplierMatchSignal] = [.name, .email],
                           token: String? = String(repeating: "a", count: 64)) -> SupplierMatchCandidate {
        .init(supplier: .init(id: id, name: "Market", status: "ACTIVE", version: 4), signals: signals, state: .pending, reviewToken: token)
    }
    private func matchPage(_ rows: [SupplierMatchCandidate], cursor: String? = nil,
                           sensitive: Bool = true, decisions: Bool = true, version: Int64 = 1) -> SupplierMatchPage {
        .init(source: .init(id: "sup_001", name: AdminSupplier.fixture().legalName, status: "ACTIVE", version: version),
              candidates: rows, nextCursor: cursor, sensitiveVisible: sensitive, canDecide: decisions)
    }

    private func matchSession(_ repo: SupplierMatchTestRepository, grants: Set<String> = ["business.full_access"]) async -> SupplierMatchSession {
        let vm = AdminSupplierViewModel(repository: repo, permissions: grants)
        await vm.refresh()
        await vm.loadDetail(id: repo.row.id)
        return vm.matchSession(repo.row)
    }

    func testSupplierMatchValidatesScopedPagesSignalsAndMaskedReceipts() throws {
        let row = candidate()
        let masked = candidate(signals: [.name], token: nil)
        try matchPage([masked], sensitive: false, decisions: false).verify(id: "sup_001", cursor: nil)
        for page in [matchPage([candidate("sup_001")]), matchPage([row, row]), matchPage([candidate("sup_003"), row]),
                     matchPage([candidate("sup_x\n")]), matchPage([candidate(signals: [])]), matchPage([candidate(signals: [.email, .email])]),
                     matchPage([candidate(token: "bad")]), matchPage([masked]), matchPage([row], cursor: "bad"),
                     matchPage([row], decisions: false), matchPage([candidate(token: nil)], sensitive: false, decisions: false)] {
            XCTAssertThrowsError(try page.verify(id: "sup_001", cursor: nil))
        }
        XCTAssertThrowsError(try SupplierSeparation(row.reviewed, reason: .distinct))
        XCTAssertThrowsError(try SupplierSeparation(candidate(signals: [.identifier]), reason: .shared))
        let command = try SupplierSeparation(row, reason: .shared)
        let data = try JSONEncoder().encode(command)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:String])
        XCTAssertEqual(Set(fields.keys), ["candidate","reviewToken","reason"])
        let wrong = SupplierSeparationReceipt(source: "sup_001", candidate: "sup_003", reviewToken: command.reviewToken,
            reason: .shared, decisionId: UUID(), decision: "KEPT_SEPARATE", idempotencyReplayed: false)
        XCTAssertThrowsError(try wrong.verify(id: "sup_001", command: command))
    }

    func testSupplierMatchReadsAllPagesRefusesStaleDetailsAndClearsAfterSessionSwitch() async throws {
        let repo = SupplierMatchTestRepository()
        let cursor = String(repeating: "b", count: 64) + ":sup_031"
        repo.pages = [matchPage((2...31).map { candidate(String(format: "sup_%03d", $0)) }, cursor: cursor),
                      matchPage([candidate("sup_032")]), matchPage([candidate()], version: 2), matchPage([candidate()])]
        let session = await matchSession(repo)
        await session.load()
        XCTAssertEqual(session.nextCursor, cursor)
        await session.load(more: true)
        XCTAssertEqual(repo.cursors, [nil, cursor])
        XCTAssertEqual(session.candidates.count, 31)
        XCTAssertNil(session.nextCursor)
        await session.load()
        XCTAssertTrue(session.candidates.isEmpty)
        XCTAssertEqual(session.errorMessage, SupplierMatchFailure.changed.errorDescription)
        await session.load()
        session.select(candidate())
        XCTAssertNotNil(session.selected)
        repo.origin = APICommandContext(organizationId: "other", userId: "actor", sessionId: "s")
        await session.decide(reason: .distinct)
        XCTAssertNil(session.selected)
        XCTAssertTrue(session.candidates.isEmpty)
        XCTAssertTrue(repo.keys.isEmpty)
    }

    func testSupplierMatchExplicitDecisionRecoversOneReceiptAfterLostResponse() async throws {
        let repo = SupplierMatchTestRepository()
        let row = candidate()
        repo.pages = [matchPage([row])]
        let session = await matchSession(repo)
        await session.load()
        await session.decide(reason: .shared)
        XCTAssertTrue(repo.keys.isEmpty)
        session.select(row)
        XCTAssertTrue(repo.keys.isEmpty)
        await session.decide(reason: .shared)
        XCTAssertEqual(session.pending?.reason, .shared)
        let receiptID = UUID()
        repo.confirm = { command in
            .init(source: "sup_001", candidate: command.candidate, reviewToken: command.reviewToken, reason: command.reason,
                  decisionId: receiptID, decision: "KEPT_SEPARATE", idempotencyReplayed: true)
        }
        session.cancelSelection()
        XCTAssertEqual(session.selected, row)
        await session.decide(reason: .shared)
        XCTAssertEqual(repo.keys.count, 2)
        XCTAssertEqual(Set(repo.keys).count, 1)
        XCTAssertNil(session.pending)
        XCTAssertEqual(session.confirmation?.decisionId, receiptID)
        XCTAssertEqual(session.candidates, [row.reviewed])
        session.select(row)
        XCTAssertNil(session.selected)
    }

    func testSupplierMatchReadOnlyAndRevokedAccessPreventDecisionsAndRemovePrivateInformation() async throws {
        let repo = SupplierMatchTestRepository()
        let row = candidate()
        let masked = candidate(signals: [.name], token: nil)
        repo.pages = [matchPage([masked], sensitive: false, decisions: false), matchPage([row]), matchPage([row])]
        let limited = await matchSession(repo, grants: ["suppliers.view"])
        await limited.load()
        XCTAssertEqual(limited.candidates, [masked])
        limited.select(masked)
        XCTAssertNil(limited.selected)
        await limited.load()
        XCTAssertTrue(limited.candidates.isEmpty)
        let full = await matchSession(repo)
        await full.load()
        full.select(row)
        repo.confirm = { _ in throw AppError.forbidden }
        await full.decide(reason: .distinct)
        XCTAssertEqual(repo.keys.count, 1)
        XCTAssertNil(full.selected)
        XCTAssertNil(full.pending)
        XCTAssertTrue(full.candidates.isEmpty)
        XCTAssertFalse(full.canDecide)
    }

    func testSupplierMatchHTTPPinsTheOrganisationAndChecksTheDecisionReceiptAndStaleResponse() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration: cfg)
        defer { RegistrationURLProtocol.install(host, nil); session.invalidateAndCancel() }
        let token = SessionTokens(accessToken: "fixture", accessTokenExpiresAt: "2099-01-01T00:00:00Z", refreshToken: "fixture-r",
                                  refreshTokenExpiresAt: "2099-01-01T00:00:00Z", sessionId: "s", userId: "u", mustChangePassword: false)
        let env = AppEnvironment(baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin", apiVersion: "v1", buildConfiguration: .debug)
        let client = DefaultAPIClient(environment: env, session: session, tokenStore: InMemoryAuthTokenStore(tokens: token),
            organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), tokenRefreshCoordinator: TokenRefreshCoordinator())
        let api = RemoteAdminProcurementAPI(apiClient: client)
        let repo = RemoteAdminProcurementRepository(api: api)
        let row = candidate()
        let cmd = try SupplierSeparation(row, reason: .distinct)
        let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
        let key = UUID()
        let page = matchPage([row])
        let result = SupplierSeparationReceipt(source: "sup_001", candidate: cmd.candidate, reviewToken: cmd.reviewToken,
            reason: cmd.reason, decisionId: UUID(), decision: "KEPT_SEPARATE", idempotencyReplayed: false)
        let data = try JSONEncoder().encode(page)
        let receipt = try JSONEncoder().encode(result)
        let path = "/api/v1/admin/procurement/suppliers/sup_001/matches"
        RegistrationURLProtocol.install(host) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            if request.httpMethod == "GET" {
                XCTAssertEqual(request.url?.path, path)
                XCTAssertEqual(request.url?.query, "limit=30")
                XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
                return (200, data)
            }
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, path + "/keep-separate")
            XCTAssertNil(request.url?.query)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key.uuidString.lowercased())
            return (200, receipt)
        }
        let loaded = try await repo.supplierMatches(id: "sup_001", cursor: nil, origin: origin)
        XCTAssertEqual(loaded, page)
        let received = try await repo.keepSeparate(id: "sup_001", command: cmd, key: key, origin: origin)
        XCTAssertEqual(received, result)
        RegistrationURLProtocol.install(host) { _ in (409, Data(#"{"error":"SUPPLIER_MATCH_CHANGED"}"#.utf8)) }
        do {
            _ = try await repo.keepSeparate(id: "sup_001", command: cmd, key: key, origin: origin)
            XCTFail("An old review cannot be accepted")
        } catch SupplierMatchFailure.changed {}
    }
}

private final class SupplierLinkTestRepository: AdminSupplierRepository, @unchecked Sendable {
    var origin = APICommandContext(organizationId: "org", userId: "actor", sessionId: "s")
    let row = AdminSupplier.fixture(id: "sup_001", status: .inactive, version: 2)
    var page: SupplierMatchPage?
    var links: [SupplierLinkPage] = []
    var plan: SupplierLinkPreview?
    var requests = [SupplierLinkRequest]()
    var keys = [UUID]()
    var confirm: (SupplierLinkRequest) throws -> SupplierLinkReceipt = { _ in throw AppError.transport("Lost response") }
    func supplierReadContext() throws -> APICommandContext? { origin }
    func listSuppliers(query: AdminSupplierListQuery) async throws -> AdminSupplierPage { .init(suppliers: [row], nextCursor: nil, hasMore: false) }
    func getSupplier(id: String) async throws -> AdminSupplier { row }
    func createSupplier(_ input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func changeSupplierStatus(id: String, input: AdminSupplierStatusInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func updateSupplier(id: String, input: AdminSupplierWriteInput) async throws -> AdminSupplierMutationResult { throw AppError.forbidden }
    func supplierMatches(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierMatchPage {
        guard self.origin == origin, let page else { throw AppError.forbidden }
        return page
    }
    func supplierLinks(id: String, cursor: String?, origin: APICommandContext) async throws -> SupplierLinkPage {
        guard self.origin == origin, !links.isEmpty else { throw AppError.forbidden }
        return links.removeFirst()
    }
    func previewLink(id: String, request: SupplierLinkRequest, origin: APICommandContext) async throws -> SupplierLinkPreview {
        guard self.origin == origin, id == row.id, let plan else { throw AppError.forbidden }
        requests.append(request)
        return plan
    }
    func confirmLink(id: String, request: SupplierLinkRequest, key: UUID, origin: APICommandContext) async throws -> SupplierLinkReceipt {
        guard self.origin == origin, id == row.id else { throw AppError.forbidden }
        requests.append(request)
        keys.append(key)
        return try confirm(request)
    }
}

extension AdminSupplierRegistrationTests {
    private func linkExample(_ repo: SupplierLinkTestRepository, moves: Bool = false, orders: Int = 4) -> SupplierLinkPreview {
        let source = SupplierMatchSummary(id: repo.row.id, name: repo.row.legalName, status: "INACTIVE", version: 2)
        let pair = candidate()
        let counts = SupplierReferenceCounts(orders: orders, receipts: 2, documents: 1, payables: 1, payments: 1, imports: 1, provenance: 0)
        let plan = SupplierLinkPreview(source: source, primary: pair.supplier, reviewToken: pair.reviewToken!,
            impactToken: String(repeating: "d", count: 64), previousLinks: 0, sourceReferences: counts,
            primaryReferences: .init(orders: 1, receipts: 0, documents: 0, payables: 0, payments: 0, imports: 0, provenance: 0),
            movesReferences: moves)
        repo.plan = plan
        repo.page = .init(source: source, candidates: [pair], nextCursor: nil, sensitiveVisible: true, canDecide: true)
        return plan
    }

    private func linkSession(_ repo: SupplierLinkTestRepository) async -> SupplierMatchSession {
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        await vm.loadDetail(id: repo.row.id)
        let session = vm.matchSession(repo.row)
        await session.load()
        return session
    }

    func testSupplierLinkPreviewRejectsMovingReferencesStaleProfilesAndInvalidCounts() throws {
        let repo = SupplierLinkTestRepository()
        let pair = candidate()
        let plan = linkExample(repo)
        try plan.verify(row: repo.row, pair: pair)
        let proposed = try SupplierLinkRequest(pair)
        let reviewed = try SupplierLinkRequest(confirming: plan, row: repo.row, pair: pair)
        func keys(_ request: SupplierLinkRequest) throws -> Set<String> {
            Set(try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String:String]).keys)
        }
        XCTAssertEqual(try keys(proposed), ["candidate","reviewToken"])
        XCTAssertEqual(try keys(reviewed), ["candidate","reviewToken","confirmation","impactToken"])
        XCTAssertThrowsError(try plan.verify(row: .fixture(id: repo.row.id, status: .inactive, version: 3), pair: pair))
        XCTAssertThrowsError(try plan.verify(row: repo.row, pair: candidate("sup_003")))
        XCTAssertThrowsError(try linkExample(repo, moves: true).verify(row: repo.row, pair: pair))
        XCTAssertThrowsError(try linkExample(repo, orders: -1).verify(row: repo.row, pair: pair))
        XCTAssertThrowsError(try SupplierLinkRequest(pair.reviewed))
        let wrong = SupplierLinkReceipt(source: repo.row.id, candidate: pair.id, reviewToken: plan.reviewToken,
            impactToken: String(repeating: "e", count: 64), decisionId: UUID(), decision: "MERGED", idempotencyReplayed: false)
        XCTAssertThrowsError(try wrong.verify(id: repo.row.id, command: reviewed))
    }

    func testSupplierLinkNeedsExplicitDirectionAndRecoversOneDecisionOnRetry() async throws {
        let repo = SupplierLinkTestRepository()
        let plan = linkExample(repo)
        let session = await linkSession(repo)
        await session.confirmLink()
        XCTAssertTrue(repo.requests.isEmpty)
        await session.reviewLink(candidate())
        XCTAssertEqual(session.linkPlan, plan)
        XCTAssertEqual(repo.requests.count, 1)
        XCTAssertNil(repo.requests.first?.confirmation)
        XCTAssertTrue(repo.keys.isEmpty)
        await session.decide(reason: .distinct)
        XCTAssertNil(session.pending)
        await session.confirmLink()
        XCTAssertTrue(session.linkPending)
        session.cancelSelection()
        XCTAssertEqual(session.linkPlan, plan)
        let receipt = SupplierLinkReceipt(source: repo.row.id, candidate: plan.primary.id, reviewToken: plan.reviewToken,
            impactToken: plan.impactToken, decisionId: UUID(), decision: "MERGED", idempotencyReplayed: true)
        repo.confirm = { _ in receipt }
        await session.confirmLink()
        XCTAssertEqual(repo.keys.count, 2)
        XCTAssertEqual(Set(repo.keys).count, 1)
        XCTAssertEqual(repo.requests[1], repo.requests[2])
        XCTAssertEqual(repo.requests[1].confirmation, "SAME_SUPPLIER_VERIFIED")
        XCTAssertNil(session.linkPlan)
        XCTAssertEqual(session.linkReceipt, receipt)
        XCTAssertTrue(session.candidates.isEmpty)
    }

    func testSupplierLinkRejectsDifferentSessionsAndServerConflictBeforeTrustingAReceipt() async throws {
        let repo = SupplierLinkTestRepository()
        _ = linkExample(repo)
        let session = await linkSession(repo)
        await session.reviewLink(candidate())
        repo.confirm = { _ in throw SupplierLinkFailure.identifiers }
        await session.confirmLink()
        XCTAssertEqual(session.errorMessage, SupplierLinkFailure.identifiers.errorDescription)
        XCTAssertNil(session.linkPlan)
        XCTAssertNil(session.linkReceipt)
        XCTAssertFalse(session.linkPending)
        await session.load()
        await session.reviewLink(candidate())
        repo.origin = APICommandContext(organizationId: "org", userId: "actor", sessionId: "renewal")
        await session.confirmLink()
        XCTAssertNil(session.selected)
        XCTAssertNil(session.linkPlan)
        XCTAssertEqual(repo.keys.count, 1)
    }

    func testSupplierLinkDirectoryValidatesAliasDirectionPagesAndRevocation() async throws {
        let repo = SupplierLinkTestRepository()
        let draft = linkExample(repo)
        let session = await linkSession(repo)
        let directory = SupplierLinkDirectory(session: session)
        let rows = (3...32).map { SupplierMatchSummary(id: String(format: "sup_%03d", $0), name: "Trade", status: "INACTIVE", version: 2) }
        let cursor = String(repeating: "d", count: 64) + ":sup_031"
        repo.links = [.init(source: draft.source, primary: draft.primary, aliases: [draft.source] + rows.dropLast(), nextCursor: cursor),
                      .init(source: draft.source, primary: draft.primary, aliases: [rows.last!], nextCursor: nil)]
        await directory.load()
        XCTAssertTrue(directory.isAlias)
        XCTAssertEqual(directory.nextCursor, cursor)
        await directory.load(more: true)
        XCTAssertEqual(directory.aliases.count, 31)
        XCTAssertNil(directory.nextCursor)
        await directory.load()
        XCTAssertNil(directory.primary)
        XCTAssertTrue(directory.aliases.isEmpty)
        for aliases in [[draft.primary],[draft.source, draft.source],[]] {
            let invalid = SupplierLinkPage(source: draft.source, primary: draft.primary, aliases: aliases, nextCursor: nil)
            XCTAssertThrowsError(try invalid.verify(id: repo.row.id, cursor: nil))
        }
    }

    func testSupplierLinkHTTPSeparatesReadsPreviewsAndAuthenticatedConfirmation() async throws {
        let host = UUID().uuidString.lowercased() + ".invalid"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [RegistrationURLProtocol.self]
        let session = URLSession(configuration: cfg)
        defer { RegistrationURLProtocol.install(host, nil); session.invalidateAndCancel() }
        let token = SessionTokens(accessToken: "fixture", accessTokenExpiresAt: "2099-01-01T00:00:00Z", refreshToken: "fixture-r",
                                  refreshTokenExpiresAt: "2099-01-01T00:00:00Z", sessionId: "s", userId: "u", mustChangePassword: false)
        let env = AppEnvironment(baseURL: URL(string: "https://" + host)!, appName: "Nexo Admin", apiVersion: "v1", buildConfiguration: .debug)
        let client = DefaultAPIClient(environment: env, session: session, tokenStore: InMemoryAuthTokenStore(tokens: token),
            organizationSelectionStore: InMemoryOrganizationSelectionStore(selectedOrganizationId: "org"), tokenRefreshCoordinator: TokenRefreshCoordinator())
        let api = RemoteAdminProcurementAPI(apiClient: client)
        let repo = RemoteAdminProcurementRepository(api: api)
        let sample = SupplierLinkTestRepository()
        let plan = linkExample(sample)
        let pair = candidate()
        let key = UUID()
        let origin = APICommandContext(organizationId: "org", userId: "u", sessionId: "s")
        let page = SupplierLinkPage(source: plan.source, primary: plan.source, aliases: [], nextCursor: nil)
        let receipt = SupplierLinkReceipt(source: plan.source.id, candidate: pair.id, reviewToken: plan.reviewToken,
            impactToken: plan.impactToken, decisionId: UUID(), decision: "MERGED", idempotencyReplayed: false)
        let base = "/api/v1/admin/procurement/suppliers/sup_001"
        let link = base + "/matches/link"
        let encoder = JSONEncoder()
        let replies = try [base + "/links": encoder.encode(page), link + "/preview": encoder.encode(plan), link: encoder.encode(receipt)]
        RegistrationURLProtocol.install(host) { request in
            let path = try XCTUnwrap(request.url?.path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Organization-Id"), "org")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Branch-Id"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), path == link ? key.uuidString.lowercased() : nil)
            XCTAssertEqual(request.httpMethod, path.hasSuffix("/links") ? "GET" : "POST")
            XCTAssertEqual(request.url?.query, path.hasSuffix("/links") ? "limit=30" : nil)
            return (200, try XCTUnwrap(replies[path]))
        }
        let loaded = try await repo.supplierLinks(id: plan.source.id, cursor: nil, origin: origin)
        XCTAssertEqual(loaded, page)
        let checked = try await repo.previewLink(id: plan.source.id, request: SupplierLinkRequest(pair), origin: origin)
        XCTAssertEqual(checked, plan)
        let cmd = try SupplierLinkRequest(confirming: checked, row: sample.row, pair: pair)
        let received = try await repo.confirmLink(id: plan.source.id, request: cmd, key: key, origin: origin)
        XCTAssertEqual(received, receipt)
        RegistrationURLProtocol.install(host) { _ in (409, Data(#"{"error":"SUPPLIER_LINK_IDENTIFIERS"}"#.utf8)) }
        do {
            _ = try await repo.confirmLink(id: plan.source.id, request: cmd, key: key, origin: origin)
            XCTFail("A conflicting identifier must prevent a link")
        } catch SupplierLinkFailure.identifiers {}
    }
}

extension AdminSupplierRegistrationTests {
    private func commercialProfile(_ original: AdminSupplier, version: Int64, currency: String = "EUR",
                                   days: Int = 30, categories: [String] = ["insumos"]) -> AdminSupplier {
        .init(id: original.id, legalName: original.legalName, tradeName: original.tradeName,
              identificationType: original.identificationType, identificationNumber: original.identificationNumber,
              email: original.email, phone: original.phone, address: original.address, categories: categories, contacts: original.contacts,
              paymentTerms: .init(mode: .netDays, netDays: days, label: nil, notes: nil), defaultCurrency: currency,
              status: original.status, notes: original.notes, createdAt: original.createdAt, createdBy: original.createdBy,
              updatedAt: original.updatedAt, updatedBy: original.updatedBy, version: version)
    }

    func testSupplierEditRecoveryAfterBusinessChangesPreservesCurrencyAndReferences() throws {
        let row = commercialProfile(.fixture(), version: 4)
        let draft = try AdminSupplierProfileDraft(row, profileInput(row), reason: "Change")
        let request = UUID().uuidString
        let later = commercialProfile(row, version: 6, days: 45)
        try draft.verify(.init(supplier: later, requestId: request, idempotencyReplayed: true))
        for different in [commercialProfile(row, version: 6, currency: "USD"), commercialProfile(row, version: 6, categories: []),
                          commercialProfile(.fixture(contacts: []), version: 6)] {
            XCTAssertThrowsError(try draft.verify(.init(supplier: different, requestId: request, idempotencyReplayed: true)))
        }
        let invalid = commercialProfile(row, version: 4, currency: "eur")
        XCTAssertThrowsError(try AdminSupplierProfileDraft(invalid, profileInput(invalid), reason: "Edit"))
    }

    func testSupplierEditReloadsTermsFromBusinessBeforeAnotherAttempt() async throws {
        let repo = SupplierProfileTestRepository()
        let row = commercialProfile(repo.current, version: 4)
        repo.current = row
        let vm = AdminSupplierViewModel(repository: repo, permissions: ["business.full_access"])
        await vm.loadDetail(id: row.id)
        vm.beginProfileChange()
        let input = profileInput(row)
        await vm.reviewProfile(row, input: input, reason: "Fix")
        repo.current = commercialProfile(row, version: 5, days: 60)
        repo.confirm = { _ in throw SupplierEditError.stale }
        let saved = await vm.confirmProfile(row, input: input, reason: "Fix")
        XCTAssertFalse(saved)
        XCTAssertEqual(vm.detail?.paymentTerms.netDays, 60)
        XCTAssertEqual(vm.detail?.defaultCurrency, "EUR")
        XCTAssertNil(vm.profileReview)
        let repeated = await vm.confirmProfile(row, input: input, reason: "Fix")
        XCTAssertFalse(repeated)
        XCTAssertEqual(repo.keys.count, 1)
    }
}
