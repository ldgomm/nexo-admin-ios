import Foundation

enum CatalogCategoryConflict: String, Codable, CaseIterable, Sendable {
    case rules = "CLASSIFICATION_RULES_AMBIGUOUS"
    case missing = "CLASSIFICATION_REQUIRED_ATTRIBUTE_MISSING"
    case incompatible = "CLASSIFICATION_ATTRIBUTE_INCOMPATIBLE"
    case invalid = "CLASSIFICATION_ATTRIBUTE_VALUE_INVALID"
    case unit = "CLASSIFICATION_ATTRIBUTE_UNIT_INVALID"
    case template = "CLASSIFICATION_TEMPLATE_REVIEW"
    case source = "CLASSIFICATION_ORIGIN_REVIEW"
    case category = "CLASSIFICATION_CATEGORY_REVIEW"
    case stale = "CLASSIFICATION_PREVIEW_STALE"
    case item = "CLASSIFICATION_ITEM_REVIEW"

    var title: String {
        switch self {
        case .rules: return "Hay definiciones duplicadas en la jerarquía. Revisa los atributos de la categoría y sus niveles superiores."
        case .missing: return "La nueva categoría exige un atributo que falta en el artículo. Elige una categoría compatible."
        case .incompatible: return "La nueva categoría no admite todos los atributos actuales. Revisa sus tipos y unidades."
        case .invalid: return "Un atributo no cumple los valores o límites de la nueva categoría."
        case .unit: return "Revisa la unidad de un atributo. Debe estar vigente y ser compatible con la categoría."
        case .template: return "Comprueba la versión, la unidad y el comprobante de adopción de la plantilla."
        case .source: return "Revisa el origen del artículo y sus relaciones con la plantilla o la familia."
        case .category: return "Vuelve a consultar las categorías. Elige una distinta y con toda la jerarquía activa."
        case .stale: return "La revisión caducó o cambiaron los datos. Consulta el artículo y prepara otra vista previa."
        case .item: return "Actualiza el artículo. Comprueba que sea privado y que no tenga variantes o familias asociadas."
        }
    }

    static func parse(_ response: HTTPURLResponse,_ data: Data) -> Self? {
        guard response.statusCode==409, response.mimeType=="application/json", data.count<=256,
              response.value(forHTTPHeaderField:"Cache-Control")?.lowercased().split(separator:",")
                .contains(where:{ $0.trimmingCharacters(in:.whitespaces)=="no-store" })==true,
              let object=try? JSONDecoder().decode([String:String].self,from:data),
              object.count==1, let code=object["error"] else { return nil }
        return Self(rawValue:code)
    }
}

struct CatalogCategoryEvidence: Codable, Sendable {
    struct Level: Codable, Sendable {
        let id, name, status: String
        let version: Int
    }
    let itemId, sourceType, itemType, status, visibility, activityId: String
    let unitCode, branchId: String?
    let exposed, hasRelations: Bool
    let expectedVersion, attributes, required, missing, ambiguous: Int
    let path: [Level]
    let templateVersionKnown, templateMatches, adoptionLinked: Bool
    let importLinks: Int
    let csvLine: Int?
    let categoryChanges, linkedRevisions: Int
    let lastLinkedVersion: Int?
    let lastLinkedAt: String?
    let matchesLastCategory: Bool

    func validate(_ item: AdminCatalogControlItem, at time: Date) throws {
        let invalid=AdminCatalogControlError.invalidResponse
        guard itemId==item.id, expectedVersion==item.version, activityId==item.activityId,
              branchId==item.branchId, sourceType==item.sourceType, itemType==item.type,
              status==item.status, visibility==item.visibility, unitCode==item.unitCode,
              path.count<=17, Set(path.map(\.id)).count==path.count,
              path.allSatisfy({ AdminCatalogControlWire.id($0.id) && $0.version>0 &&
                  !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count<=256 &&
                  AdminCatalogCategory.statuses.contains($0.status) }),
              [attributes,required,missing,ambiguous,importLinks,categoryChanges,linkedRevisions].allSatisfy({$0>=0}),
              missing<=required, required-missing<=attributes,
              !path.isEmpty || (required==0 && ambiguous==0),
              sourceType=="ADOPTED" || !(templateVersionKnown || templateMatches || adoptionLinked),
              templateVersionKnown || !(templateMatches || adoptionLinked),
              csvLine.map({ sourceType=="IMPORTED" && importLinks==1 && $0>0 }) ?? true,
              linkedRevisions<=categoryChanges, linkedRevisions<expectedVersion,
              (lastLinkedAt != nil)==(linkedRevisions>0), (lastLinkedVersion != nil)==(linkedRevisions>0),
              !matchesLastCategory || (linkedRevisions>0 && !path.isEmpty)
        else { throw invalid }
        if let version=lastLinkedVersion, let stamp=lastLinkedAt {
            guard version>linkedRevisions, version<=expectedVersion,
                  let date=AdminCatalogControlWire.timestamp(stamp), date<=time else { throw invalid }
        }
    }

    @MainActor static func read(_ target: CatalogPolicyTarget,from repository: any CatalogPolicyRepository) async throws -> Self {
        func check() throws {
            guard !Task.isCancelled,try repository.context(organizationId:target.organization)==target.session else {
                throw AdminCatalogControlError.contextChanged
            }
        }
        try check()
        let data=try await repository.catalogPolicy(target,path:.categoryEvidence,operation:.review,
            body:["expectedVersion":String(target.item.version)],key:nil)
        try check()
        let report=try JSONDecoder().decode(CatalogReadReport<Self>.self,from:data)
        let time=try report.check(target,path:.categoryEvidence)
        try report.impact.validate(target.item,at:time)
        return report.impact
    }
}
