import Foundation

struct CatalogPolicyTarget: Identifiable {
    let organization: String
    let membership: String
    let session: String
    let item: AdminCatalogControlItem
    var id: String { item.id }
}
enum CatalogPolicyPath: String, Codable, Sendable {
    case unit = "unit-assignment"
    case packaging = "operational-packaging"
    case dependencies = "quantity-dependencies"
    case categoryEvidence = "category-evidence"
    case countContext = "count-context"
    case physicalCount = "physical-count"
    case importActivation = "import-activation"
    case inventorySetupContext = "inventory-setup-context"
    case inventorySetup = "inventory-setup"
}
enum CatalogPolicyOperation: String, Sendable {
    case review = "previews", confirm = "confirmations", history
}
@MainActor protocol CatalogPolicyRepository: AdminCatalogProductReferenceRepository {
    func catalogPolicy(_ target: CatalogPolicyTarget, path: CatalogPolicyPath, operation: CatalogPolicyOperation,
                       body: [String:String], key: String?) async throws -> Data
}

protocol CatalogPolicyImpact: Codable, Equatable, Sendable {
    associatedtype Outcome: Codable, Equatable, Sendable
    static var path: CatalogPolicyPath { get }
    static var confirmation: String { get }
    static var minimumReason: Int { get }
    var itemId: String { get }
    var allowed: Bool { get }
    var input: [String:String] { get }
    func validate(item: AdminCatalogControlItem?, at: Date) throws
    func validate(outcome: Outcome) throws -> Date
}

extension CatalogPolicyImpact {
    static var minimumReason: Int { 3 }
}

struct CatalogPolicyReview<Effect: CatalogPolicyImpact>: Codable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let itemId: String
    let policy: CatalogPolicyPath
    let asOf: String
    let readOnly: Bool
    let canConfirm: Bool
    let reviewToken: String?
    let impact: Effect
    let impactHash: String

    func validate(_ target: CatalogPolicyTarget, input: [String:String], now: Date=Date()) throws {
        try target.item.validate()
        guard schemaVersion==1, readOnly, organizationId==target.organization, actorMembershipId==target.membership,
              itemId==target.id, impact.itemId==itemId, policy==Effect.path, impact.input==input,
              let time=AdminCatalogControlWire.timestamp(asOf), abs(time.timeIntervalSince(now))<300,
              impactHash.utf8.count==64, AdminCatalogPriceWire.hash(impactHash),
              canConfirm==impact.allowed, canConfirm==(reviewToken != nil),
              reviewToken.map({ $0.utf8.count==64 && AdminCatalogPriceWire.hash($0) }) ?? true
        else { throw AdminCatalogControlError.invalidResponse }
        try impact.validate(item:target.item,at:time)
    }
}

struct CatalogPolicyReceipt<Effect: CatalogPolicyImpact>: Codable, Sendable, Identifiable, Equatable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let itemId: String
    let policy: CatalogPolicyPath
    let auditId: String
    let requestKey: String
    let impact: Effect
    let impactHash: String
    let reason: String
    let result: Effect.Outcome
    var id: String { auditId }

    static func validReason(_ value: String) -> Bool {
        (Effect.minimumReason...500).contains(value.unicodeScalars.count) && CatalogPricePlan.validReason(value)
    }

    @discardableResult func validate(_ target: CatalogPolicyTarget) throws -> Date {
        guard schemaVersion==1, organizationId==target.organization, itemId==target.id, impact.itemId==itemId,
              AdminCatalogControlWire.id(actorMembershipId), policy==Effect.path, impact.allowed,
              auditId.utf8.count==36, requestKey.utf8.count==36,
              AdminCatalogPriceWire.uuid(auditId), AdminCatalogPriceWire.uuid(requestKey),
              impactHash.utf8.count==64, AdminCatalogPriceWire.hash(impactHash), Self.validReason(reason)
        else { throw AdminCatalogControlError.invalidResponse }
        let date=try impact.validate(outcome:result)
        try impact.validate(item:nil,at:date)
        return date
    }
}

struct CatalogPolicyHistory<Effect: CatalogPolicyImpact>: Codable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let itemId: String
    let policy: CatalogPolicyPath
    let readOnly: Bool
    let asOf: String
    let hasMore: Bool
    let events: [CatalogPolicyReceipt<Effect>]

    func validate(_ target: CatalogPolicyTarget, now: Date=Date()) throws {
        guard schemaVersion==1, readOnly, organizationId==target.organization, actorMembershipId==target.membership,
              itemId==target.id, policy==Effect.path, let time=AdminCatalogControlWire.timestamp(asOf),
              abs(time.timeIntervalSince(now))<300,
              events.count<=10, !hasMore || events.count==10, Set(events.map(\.auditId)).count==events.count,
              Set(events.map(\.requestKey)).count==events.count else { throw AdminCatalogControlError.invalidResponse }
        var upper=time
        for event in events {
            let date=try event.validate(target)
            guard date<=upper else { throw AdminCatalogControlError.invalidResponse }
            upper=date
        }
    }
}

struct CatalogPolicyCommand<Effect: CatalogPolicyImpact>: Identifiable {
    let id=UUID().uuidString.lowercased()
    let review: CatalogPolicyReview<Effect>
    let session: String
    let reason: String
    let body: [String:String]

    init(_ target: CatalogPolicyTarget, review: CatalogPolicyReview<Effect>, input: [String:String], reason: String,
         now: Date=Date()) throws {
        try review.validate(target,input:input,now:now)
        guard review.canConfirm, let token=review.reviewToken, CatalogPolicyReceipt<Effect>.validReason(reason)
        else { throw AdminCatalogControlError.invalidResponse }
        try review.impact.validate(item:target.item,at:now)
        self.review=review; session=target.session; self.reason=reason
        var fields=input
        fields["impactHash"]=review.impactHash; fields["asOf"]=review.asOf; fields["reviewToken"]=token
        fields["reasonBase64"]=Data(reason.utf8).base64EncodedString(); fields["confirmation"]=Effect.confirmation
        body=fields
    }

    func check(_ receipt: CatalogPolicyReceipt<Effect>, for target: CatalogPolicyTarget) throws {
        let at=try receipt.validate(target)
        guard session==target.session, receipt.requestKey==id, receipt.actorMembershipId==target.membership,
              review.actorMembershipId==target.membership, receipt.organizationId==review.organizationId,
              receipt.itemId==review.itemId, receipt.reason==reason, receipt.impact==review.impact, receipt.impactHash==review.impactHash,
              let checked=AdminCatalogControlWire.timestamp(review.asOf), at>=checked
            else { throw AdminCatalogControlError.invalidResponse }
    }
}
