import Foundation

struct AdminCatalogSubmissionAccess: Decodable, Sendable {
    let organizationId: String
    let permission: String
    let canSubmit: Bool
    let canPublish: Bool

    func checked(for organization: String) throws -> Bool {
        guard organizationId == organization, permission == "catalog.discovery.submit", !canPublish else {
            throw AdminCatalogSubmissionError.invalidResponse
        }
        return canSubmit
    }
}

enum AdminCatalogSubmissionError:Error,LocalizedError {
    case invalidProposal,invalidResponse,contextChanged,unavailable,rejected(Int)
    var errorDescription:String? {
        switch self {
        case .invalidProposal:return "Elige un producto activo y privado. Escribe un motivo de al menos tres caracteres."
        case .invalidResponse:return "No se pudo verificar la respuesta."
        case .contextChanged:return "La sesión o el negocio cambió. Vuelve a consultar el producto."
        case .unavailable:return "No se pudo conectar. Inténtalo otra vez."
        case .rejected(let code):
            switch code {
            case 401:return "Tu sesión terminó. Inicia sesión otra vez."
            case 403:return "No tienes permiso para solicitar una revisión externa."
            case 409:return "La solicitud venció o el producto cambió. Actualízalo antes de volver a intentarlo."
            case 429:return "Hay demasiadas revisiones pendientes. Espera unos minutos."
            default:return "No se pudo preparar la solicitud. Revisa los datos."
            }
        }
    }
    var knownRejection:Bool { if case .rejected(let code)=self { return [400,401,403,409,413,415,429].contains(code) };return false }
}
enum AdminCatalogSubmissionWire {
    static let statuses=["ACTIVE"]
    static func canReview(_ item:AdminCatalogControlItem)->Bool {
        item.effectiveNow && item.type=="PRODUCT" && item.status=="ACTIVE" && item.version>0 && item.version<Int.max && item.visibility=="PRIVATE"
    }
}
struct AdminCatalogSubmissionProposal:Codable,Equatable,Sendable {
    let expectedVersion:Int;let reason:String
    func validate() throws {
        guard expectedVersion>0,expectedVersion<Int.max,AdminCatalogPriceWire.reason(reason) else { throw AdminCatalogSubmissionError.invalidProposal }
    }
}
struct AdminCatalogSubmissionCandidate:Codable,Equatable,Sendable {
    let itemId:String;let name:String;let displayName:String;let expectedVersion:Int;let nextVersion:Int
    let branchId:String?;let branchName:String?;let activityId:String
    let amount:String;let currency:String;let reason:String
    let previousVisibility:String;let visible:Bool;let searchable:Bool
    let previousStatus:String;let status:String;let visibility:String;let effectiveMode:String;let sourceHash:String;let scopeHash:String
    func validate() throws {
        guard [itemId,activityId].allSatisfy(AdminCatalogControlWire.id),
              branchId.map(AdminCatalogControlWire.id) ?? true,(branchId == nil)==(branchName == nil),
              branchName.map({ !$0.isEmpty }) ?? true,
              !name.isEmpty,name.count<=256,expectedVersion>0,expectedVersion<Int.max,nextVersion==expectedVersion+1,
              AdminCatalogPriceWire.amount(amount)==amount,currency.range(of:"^[A-Z]{3}$",options:.regularExpression) != nil,
              AdminCatalogPriceWire.reason(reason),AdminCatalogSubmissionWire.statuses.contains(previousStatus),
              status=="ACTIVE",previousVisibility=="PRIVATE",visibility=="PUBLIC_PENDING_REVIEW",
              !visible,!searchable,!displayName.isEmpty,displayName.count<=256,effectiveMode=="ON_CONFIRMATION",
              AdminCatalogPriceWire.hash(sourceHash),AdminCatalogPriceWire.hash(scopeHash) else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}
struct AdminCatalogSubmissionPreview:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let previewId:String;let previewHash:String;let expiresAt:String
    let candidate:AdminCatalogSubmissionCandidate;let submitted:Bool
    func validate(organization:String,item:AdminCatalogControlItem,proposal:AdminCatalogSubmissionProposal,now:Date=Date()) throws {
        try candidate.validate();try proposal.validate()
        guard schemaVersion==1,organizationId==organization,!submitted,AdminCatalogPriceWire.uuid(previewId),AdminCatalogPriceWire.hash(previewHash),
              let expiry=AdminCatalogControlWire.timestamp(expiresAt),expiry>now,expiry.timeIntervalSince(now)<=330,
              AdminCatalogSubmissionWire.canReview(item),candidate.previousStatus==item.status,
              candidate.itemId==item.id,candidate.name==item.localName,candidate.displayName==item.name,candidate.expectedVersion==item.version,candidate.expectedVersion==proposal.expectedVersion,
              candidate.amount==AdminCatalogPriceWire.amount(item.priceAmount),candidate.currency==item.currency,candidate.reason==proposal.reason,
              candidate.branchId==item.branchId,candidate.branchName==item.branchName,candidate.activityId==item.activityId else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}
struct AdminCatalogSubmissionReceipt:Codable,Equatable,Sendable {
    let schemaVersion:Int;let organizationId:String;let itemId:String;let previewId:String;let previewHash:String;let requestKey:String
    let commandId:String;let auditId:String;let catalogRevision:String;let catalogRevisionId:String
    let previousVersion:Int;let version:Int;let candidate:AdminCatalogSubmissionCandidate;let effectiveAt:String;let submitted:Bool
    func validate(organization:String,preview:AdminCatalogSubmissionPreview,key:String) throws {
        try candidate.validate()
        guard schemaVersion==1,organizationId==organization,organizationId==preview.organizationId,submitted,candidate==preview.candidate,
              itemId==candidate.itemId,previousVersion==candidate.expectedVersion,version==candidate.nextVersion,
              previewId==preview.previewId,previewHash==preview.previewHash,requestKey==key,
              [key,commandId,auditId,catalogRevisionId].allSatisfy(AdminCatalogPriceWire.uuid),
              catalogRevision.hasSuffix(":"+catalogRevisionId.replacingOccurrences(of:"-",with:"")),
              catalogRevision.range(of:"^submission:[1-9][0-9]*:[0-9a-f]{32}$",options:.regularExpression) != nil,
              AdminCatalogControlWire.timestamp(effectiveAt) != nil else { throw AdminCatalogSubmissionError.invalidResponse }
    }
}
@MainActor protocol AdminCatalogSubmissionRepository {
    func submissionContext(organizationId:String) throws -> String
    func submissionAccess(organizationId:String) async throws -> Bool
    func preview(organizationId:String,item:AdminCatalogControlItem,proposal:AdminCatalogSubmissionProposal) async throws -> AdminCatalogSubmissionPreview
    func confirm(organizationId:String,itemId:String,preview:AdminCatalogSubmissionPreview,key:String) async throws -> AdminCatalogSubmissionReceipt
}
