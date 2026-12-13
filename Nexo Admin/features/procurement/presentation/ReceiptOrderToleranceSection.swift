import SwiftUI

struct ReceiptOrderToleranceSection: View {
    let receipt: AdminPurchaseReceipt
    let order: AdminPurchaseOrder

    var body: some View {
        Section("Límite de la recepción") {
            if let review=receipt.orderTolerance,review.matches(receipt,order) {
                LabeledContent("Versión de la orden",value:String(review.orderVersion))
                switch review.state {
                case .excess:
                    Text("La cantidad aceptada supera lo pendiente. Corrige el borrador antes de confirmar.").foregroundStyle(.orange)
                case .orderNotOpen:
                    Text("El estado actual de la orden impide confirmar esta recepción.").foregroundStyle(.orange)
                case .review:
                    Text("Revisa las líneas, sus unidades y las bodegas. No se pudo verificar el límite.").foregroundStyle(.orange)
                case .withinLimit:
                    Text("La cantidad aceptada está dentro del límite. El servidor volverá a comprobarla al confirmar.")
                }
                if review.state != .review {
                    Text("El exceso permitido es cero. Las unidades rechazadas siguen pendientes. El borrador no reserva existencias.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(review.lines) { row in
                        VStack(alignment:.leading,spacing:7) {
                            Text(verbatim:order.lines.first(where:{ $0.id==row.orderLine })?.descriptionSnapshot ?? row.orderLine).font(.headline)
                            quantity("Pendiente de la orden",row.outstanding,row.unit)
                            quantity("Aceptada en este borrador",row.accepted,row.unit)
                            quantity("Rechazada en este borrador",row.rejected,row.unit)
                            if row.excess != "0" {
                                quantity("Exceso",row.excess,row.unit).foregroundStyle(.orange)
                            } else if review.state == .withinLimit {
                                quantity("Pendiente tras confirmar",row.remaining,row.unit)
                            }
                        }
                    }
                }
            } else {
                Text("Actualiza la recepción y su orden para verificar el límite.").foregroundStyle(.secondary)
            }
        }
    }
    private func quantity(_ title: String,_ amount: String,_ unit: String) -> some View {
        LabeledContent(title,value:amount+" "+unit)
    }
}
