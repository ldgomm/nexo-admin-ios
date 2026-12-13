import Foundation

struct CatalogPricePlan: Codable, Identifiable, Sendable, Equatable {
    enum State: String, Codable, Sendable {
        case scheduled = "SCHEDULED", applied = "APPLIED", cancelled = "CANCELLED"
        var title: String {
            switch self {
            case .scheduled: return "Programado"
            case .applied: return "Aplicado"
            case .cancelled: return "Cancelado"
            }
        }
    }
    let schemaVersion: Int
    let organizationId: String
    let itemId: String
    let actorMembershipId: String
    let auditId: String
    let requestKey: String
    let recordedAt: String
    let state: State
    let priceApplied: Bool
    let planId: String
    let scheduledAt: String
    let scheduledBy: String
    let impactHash: String
    let impact: CatalogFuturePrice.Impact
    let reason: String
    let cancelReason: String?
    let priceReceipt: AdminCatalogPriceReceipt?
    var id: String { auditId }

    static func validReason(_ text: String) -> Bool {
        AdminCatalogPriceWire.reason(text) && text.unicodeScalars.count <= 2048 &&
        !text.unicodeScalars.contains(where:CharacterSet.newlines.contains)
    }

    func validate(organization: String,item: String) throws {
        let x=impact
        let bad=AdminCatalogPriceError.invalidResponse
        guard schemaVersion==1, organizationId==organization, itemId==item, x.organizationId==organization,
              x.itemId==item, AdminCatalogControlWire.id(organization), AdminCatalogControlWire.id(item),
              [actorMembershipId,scheduledBy,x.activityId].allSatisfy({ AdminCatalogControlWire.id($0) }),
              x.branchId.map({ AdminCatalogControlWire.id($0) }) ?? true,
              [planId,auditId,requestKey].allSatisfy({ $0.utf8.count==36 && AdminCatalogPriceWire.uuid($0) }),
              impactHash.utf8.count==64, AdminCatalogPriceWire.hash(impactHash),
              Self.validReason(reason), x.expectedVersion>0, x.expectedVersion<Int.max,
              AdminCatalogPriceWire.amount(x.oldAmount)==x.oldAmount,
              AdminCatalogPriceWire.amount(x.newAmount)==x.newAmount, x.oldAmount != x.newAmount,
              AdminCatalogQuantityWire.matches(x.currency,"^[A-Z]{3}$"),
              ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"].contains(x.status),
              x.blockers.isEmpty, x.catalogAffected, !x.stockChanges, x.historicalAmounts=="UNCHANGED",
              x.newSalesUsePrice==(x.status=="ACTIVE" && x.taxPackActive),
              ["AT_SALE","NOT_TRACKED"].contains(x.stockCheck), x.branchCount>0,
              x.branchId==nil || x.branchCount==1, TimeZone(identifier:x.timeZone) != nil,
              let at=CatalogFuturePriceInput.instant(x.effectiveAt),
              let created=AdminCatalogControlWire.timestamp(scheduledAt), created<at,
              let recorded=AdminCatalogControlWire.timestamp(recordedAt), recorded>=created,
              priceApplied==(state == .applied), (auditId==planId)==(state == .scheduled) else { throw bad }
        switch state {
        case .scheduled:
            guard actorMembershipId==scheduledBy, recorded<=at, cancelReason==nil, priceReceipt==nil else { throw bad }
        case .cancelled:
            guard let cancelReason, Self.validReason(cancelReason), priceReceipt==nil else { throw bad }
        case .applied:
            guard cancelReason==nil, let r=priceReceipt, r.schemaVersion==1, r.priceApplied, r.requestKey==auditId,
                  r.organizationId==organization, r.itemId==item, r.previousVersion==x.expectedVersion,
                  r.version==x.expectedVersion+1, r.oldAmount==x.oldAmount, r.newAmount==x.newAmount,
                  r.currency==x.currency, r.reason==reason, r.effectiveMode=="ON_CONFIRMATION",
                  [r.auditId,r.commandId,r.catalogRevisionId,r.previewId].allSatisfy({ $0.utf8.count==36 && AdminCatalogPriceWire.uuid($0) }),
                  r.previewHash.utf8.count==64, AdminCatalogPriceWire.hash(r.previewHash),
                  AdminCatalogQuantityWire.matches(r.priceHistoryId,"^price_[0-9a-f]{32}$"),
                  AdminCatalogQuantityWire.matches(r.catalogRevision,"^price:[1-9][0-9]*:[0-9a-f]{32}$"),
                  r.catalogRevision.hasSuffix(":"+r.catalogRevisionId.replacingOccurrences(of:"-",with:"")),
                  let posted=AdminCatalogControlWire.timestamp(r.effectiveAt), posted>=at, posted<=recorded else { throw bad }
        }
    }

    func sameProposal(as prior: Self) -> Bool {
        planId==prior.planId && scheduledAt==prior.scheduledAt && scheduledBy==prior.scheduledBy &&
        impact==prior.impact && impactHash==prior.impactHash && reason==prior.reason
    }
}

struct CatalogPricePlanHistory: Codable, Sendable {
    let schemaVersion: Int
    let organizationId: String
    let actorMembershipId: String
    let itemId: String
    let asOf: String
    let events: [CatalogPricePlan]
    let hasMore: Bool
    let readOnly: Bool
    var open: CatalogPricePlan? { events.first.flatMap { $0.state == .scheduled ? $0 : nil } }
    var due: Bool { open.map { $0.impact.effectiveAt.prefix(19) <= asOf.prefix(19) } ?? false }

    func validate(_ target: CatalogFuturePriceTarget, now: Date=Date()) throws {
        let bad=AdminCatalogPriceError.invalidResponse
        guard schemaVersion==1, readOnly, organizationId==target.organization, itemId==target.id,
              actorMembershipId==target.membership, events.count<=10, !hasMore || events.count==10,
              Set(events.map(\.auditId)).count==events.count, Set(events.map(\.requestKey)).count==events.count,
              let checked=AdminCatalogControlWire.timestamp(asOf), abs(checked.timeIntervalSince(now))<300 else { throw bad }
        for (index,event) in events.enumerated() {
            try event.validate(organization:organizationId,item:itemId)
            guard event.recordedAt<=asOf else { throw bad }
            if index>0 {
                let newer=events[index-1]
                guard newer.recordedAt>=event.recordedAt else { throw bad }
                if newer.state == .scheduled {
                    guard event.state != .scheduled else { throw bad }
                } else {
                    guard event.state == .scheduled, newer.sameProposal(as:event) else { throw bad }
                }
            }
        }
        if !hasMore, let oldest=events.last, oldest.state != .scheduled { throw bad }
    }
}

struct CatalogPricePlanCommand: Sendable, Identifiable {
    enum Action: String, Sendable {
        case schedule = "SCHEDULE", activate = "ACTIVATE", cancel = "CANCEL"
        var path: String {
            switch self {
            case .schedule: return "future-price-schedules"
            case .activate: return "future-price-activations"
            case .cancel: return "future-price-cancellations"
            }
        }
        var title: String {
            switch self {
            case .schedule: return "Programar precio"
            case .activate: return "Aplicar precio ahora"
            case .cancel: return "Cancelar programación"
            }
        }
    }
    let organization: String
    let item: String
    let membership: String
    let session: String
    let key=UUID().uuidString.lowercased()
    let action: Action
    let body: [String:String]
    let impact: CatalogFuturePrice.Impact
    let reason: String
    let prior: CatalogPricePlan?
    var id: String { key }

    init(_ target: CatalogFuturePriceTarget, proposal: CatalogFuturePriceInput, preview: CatalogFuturePrice,
         reason: String, now: Date=Date()) throws {
        try preview.validate(organization:target.organization,membership:target.membership,item:target.item,input:proposal,now:now)
        guard preview.state=="PROJECTED", let token=preview.reviewToken, CatalogPricePlan.validReason(reason)
            else { throw AdminCatalogPriceError.invalidProposal }
        organization=target.organization; item=target.id; membership=target.membership; session=target.session
        action = .schedule; impact=preview.impact; prior=nil; self.reason=reason
        var fields=proposal.body
        fields["asOf"]=preview.asOf; fields["impactHash"]=preview.impactHash; fields["reviewToken"]=token
        fields["confirmation"]=action.rawValue; fields["reasonBase64"]=Data(reason.utf8).base64EncodedString()
        body=fields
    }

    init(_ target: CatalogFuturePriceTarget, history: CatalogPricePlanHistory, action: Action, reason: String="") throws {
        try history.validate(target)
        guard let open=history.open, action == .cancel || action == .activate,
              action == .cancel ? CatalogPricePlan.validReason(reason) :
                (history.due && reason.isEmpty && open.impact.expectedVersion==target.item.version && target.item.effectiveNow)
            else { throw AdminCatalogPriceError.invalidProposal }
        organization=target.organization; item=target.id; membership=target.membership; session=target.session
        self.action=action; prior=open; impact=open.impact; self.reason=reason
        var fields=["confirmation":action.rawValue,"planId":open.planId,"impactHash":open.impactHash]
        if action == .cancel { fields["reasonBase64"]=Data(reason.utf8).base64EncodedString() }
        body=fields
    }

    func check(_ receipt: CatalogPricePlan) throws {
        try receipt.validate(organization:organization,item:item)
        guard receipt.actorMembershipId==membership, receipt.requestKey==key, receipt.impact==impact,
              receipt.impactHash==body["impactHash"] else { throw AdminCatalogPriceError.invalidResponse }
        switch action {
        case .schedule:
            guard receipt.state == .scheduled, receipt.reason==reason else { throw AdminCatalogPriceError.invalidResponse }
        case .cancel,.activate:
            guard let prior, receipt.sameProposal(as:prior),
                  action == .activate ? receipt.state == .applied : (receipt.state == .cancelled && receipt.cancelReason==reason)
            else { throw AdminCatalogPriceError.invalidResponse }
        }
    }
}

@MainActor protocol CatalogPricePlanRepository: AdminFuturePriceRepository {
    func plans(_ target: CatalogFuturePriceTarget) async throws -> CatalogPricePlanHistory
    func perform(_ target: CatalogFuturePriceTarget,command: CatalogPricePlanCommand) async throws -> CatalogPricePlan
}
