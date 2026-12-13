import Foundation
import Combine

@MainActor final class CatalogPolicyModel<Effect: CatalogPolicyImpact>: ObservableObject {
    @Published private(set) var busy=false
    @Published private(set) var history: CatalogPolicyHistory<Effect>?
    @Published private(set) var review: CatalogPolicyReview<Effect>?
    @Published private(set) var uncertain: CatalogPolicyCommand<Effect>?
    @Published private(set) var receipt: CatalogPolicyReceipt<Effect>?
    @Published private(set) var message: String?
    private var generation=UUID()
    private var session: String?
    var locked: Bool { busy || receipt != nil || uncertain != nil }

    func invalidateReview() {
        guard uncertain==nil else { return }
        review=nil; message=nil
    }
    func clear() {
        generation=UUID()
        busy=false; history=nil; review=nil; uncertain=nil; receipt=nil; message=nil; session=nil
    }

    private func run(_ target: CatalogPolicyTarget, repository: any CatalogPolicyRepository,
                     task: (@escaping () throws -> Void) async throws -> Void) async {
        guard !busy else { return }
        let attempt=generation
        busy=true; message=nil
        defer { if attempt==generation { busy=false } }
        let current: () throws -> Void = { [weak self] in
            guard let self, self.generation==attempt, !Task.isCancelled,
                  self.session==nil || self.session==target.session,
                  try repository.context(organizationId:target.organization)==target.session else {
                throw AdminCatalogControlError.contextChanged
            }
        }
        do {
            try current()
            session=target.session
            try await task(current)
        } catch {
            guard generation==attempt else { return }
            review=nil
            if (try? repository.context(organizationId:target.organization)) != target.session ||
                session != target.session || Task.isCancelled {
                clear(); message=AdminCatalogControlError.contextChanged.localizedDescription
            } else if let known=error as? AdminCatalogControlError {
                switch known {
                case .contextChanged: clear()
                case .rejected(let code) where [400,401,403,409,413,415,429].contains(code):
                    uncertain=nil
                    if code==401 || code==403 { clear() }
                default: break
                }
                message=known.localizedDescription
            } else { message=AdminCatalogControlError.invalidResponse.localizedDescription }
        }
    }

    func load(_ target: CatalogPolicyTarget,repository: any CatalogPolicyRepository) async {
        await run(target,repository:repository) { current in
            history=nil; review=nil
            let data=try await repository.catalogPolicy(target,path:Effect.path,operation:.history,body:["limit":"10"],key:nil)
            try current()
            let page=try JSONDecoder().decode(CatalogPolicyHistory<Effect>.self,from:data)
            try page.validate(target)
            if let attempt=uncertain, let recovered=page.events.first(where:{ $0.requestKey==attempt.id }) {
                try attempt.check(recovered,for:target)
                uncertain=nil; receipt=recovered
            }
            history=page
        }
    }

    func preview(_ target: CatalogPolicyTarget,repository: any CatalogPolicyRepository,input: [String:String],
                 verify: (Effect) throws -> Void) async {
        guard !locked else { return }
        await run(target,repository:repository) { current in
            review=nil
            let data=try await repository.catalogPolicy(target,path:Effect.path,operation:.review,body:input,key:nil)
            try current()
            let result=try JSONDecoder().decode(CatalogPolicyReview<Effect>.self,from:data)
            try result.validate(target,input:input)
            try verify(result.impact)
            review=result
        }
    }

    func confirm(_ target: CatalogPolicyTarget, repository: any CatalogPolicyRepository,
                 command: CatalogPolicyCommand<Effect>) async {
        guard !busy, receipt==nil, target.session==command.session, target.organization==command.review.organizationId,
              target.id==command.review.itemId, target.membership==command.review.actorMembershipId else { return }
        if let pending=uncertain { guard pending.id==command.id else { return } }
        else {
            guard review?.impactHash==command.review.impactHash, review?.reviewToken==command.review.reviewToken else { return }
            do {
                try command.review.validate(target,input:command.review.impact.input)
                try command.review.impact.validate(item:target.item,at:Date())
            } catch {
                invalidateReview()
                message="La revisión ya no está vigente. Vuelve a consultar el efecto."
                return
            }
        }
        await run(target,repository:repository) { current in
            uncertain=command; review=nil
            let data=try await repository.catalogPolicy(target,path:Effect.path,operation:.confirm,body:command.body,key:command.id)
            try current()
            let value=try JSONDecoder().decode(CatalogPolicyReceipt<Effect>.self,from:data)
            try command.check(value,for:target)
            receipt=value; uncertain=nil
        }
    }
}
