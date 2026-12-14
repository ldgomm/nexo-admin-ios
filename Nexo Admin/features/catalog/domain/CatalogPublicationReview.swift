import Foundation

/// Display only. The visibility command always rechecks the current actor and approval.
struct CatalogPublicationReview: Equatable, Sendable {
    let stage: String
    let title: String
    let guidance: String
    let symbol: String

    static func check(_ state: CatalogVisibilityState,org: String,item: AdminCatalogControlItem,
                      events: [CatalogHistoryEvent]) throws -> Self {
        try state.validate(org:org,item:item)
        let invalid=AdminCatalogSubmissionError.invalidResponse
        let current=events.first
        if let event=current {
            guard event.version<=state.version, event.version>=2,
                  event.version != state.version || event.visibility==state.visibility
            else { throw invalid }
        }
        func requireLatest(_ kind: CatalogHistoryAction) throws {
            guard let event=current, event.kind==kind, event.version==state.version,
                  event.visibility==state.visibility else { throw invalid }
        }
        let hint: String
        let symbol: String
        switch state.stage {
        case "PENDING":
            try requireLatest(.submit)
            symbol="clock"
            hint="La solicitud sigue pendiente. Un revisor independiente debe tomar la decisión."
        case "APPROVED":
            try requireLatest(.approve)
            guard events.count>=2,events[1].kind == .submit,events[1].version==state.version else { throw invalid }
            symbol="checkmark.seal"
            hint=state.operations.contains(.publish)
                ? "La ficha sigue oculta. Puedes revisar su publicación desde el producto."
                : "La ficha sigue oculta. La publicación requiere una persona autorizada distinta de quien aprobó."
        case "PUBLIC":
            try requireLatest(.publish)
            guard events.count>=3,events[1].kind == .approve,events[2].kind == .submit,
                  events[1].version==state.version-1,events[2].version==events[1].version else { throw invalid }
            symbol="eye"
            hint="La ficha muestra el nombre, el precio y la moneda. La búsqueda externa sigue desactivada."
        case "STALE","CHANGED","OBSOLETE","UNVERIFIED":
            symbol="exclamationmark.triangle"
            hint="La revisión anterior no acredita la publicación actual. Consulta el producto antes de volver a solicitarla."
        case "SUSPENDED_BY_PLATFORM":
            symbol="pause.circle"
            hint="La plataforma debe levantar la suspensión. El artículo volverá a ser privado."
        case "PRIVATE":
            symbol="lock"
            hint=current?.kind == .reject
                ? "La solicitud fue rechazada. Revisa las observaciones antes de enviar otra."
                : "El artículo es privado. Una aprobación anterior no permite volver a publicarlo."
        default:
            symbol="eye.slash"
            hint="No hay una ficha externa vigente."
        }
        return Self(stage:state.stage,title:state.title,guidance:hint,symbol:symbol)
    }
}
