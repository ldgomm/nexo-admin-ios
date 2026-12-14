import SwiftUI

struct CatalogImportActivationView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @StateObject private var model=CatalogPolicyModel<CatalogImportActivation>()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var reason=""
    @State private var issue: String?
    @State private var command: CatalogPolicyCommand<CatalogImportActivation>?

    var body: some View {
        NavigationStack {
            Form {
                Section("Producto importado") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Código",value:target.item.sku ?? "Sin código")
                    LabeledContent("Precio al consultar",value:target.item.priceText)
                }
                if let receipt=model.receipt {
                    Section("Activación confirmada") {
                        Label("Activo en el catálogo privado",systemImage:"checkmark.circle")
                        details(receipt)
                    }
                } else if let attempt=model.uncertain {
                    Section("Respuesta pendiente") {
                        Text("Consulta el comprobante antes de repetir la confirmación.")
                        Button("Buscar comprobante") { Task { await model.load(target,repository:repository) } }
                        Button("Reintentar con la misma clave") { command=attempt }
                    }.disabled(model.busy)
                } else if let history=model.history, history.events.isEmpty {
                    if target.item.status=="DRAFT" { proposal }
                    else { Text("Sin activaciones registradas para este producto.") }
                }
                if model.busy { ProgressView("Comprobando el producto…") }
                if let warning=issue ?? model.message {
                    Section {
                        Text(warning).foregroundStyle(.orange)
                        if model.uncertain==nil {
                            Button("Volver a consultar") {
                                issue=nil
                                Task { await model.load(target,repository:repository) }
                            }.disabled(model.busy)
                        }
                    }
                }
                if let history=model.history, model.receipt==nil, !history.events.isEmpty {
                    Section("Historial de activación") {
                        ForEach(history.events) { event in details(event) }
                    }
                }
            }
            .navigationTitle("Activación en catálogo")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() }.disabled(model.busy) } }
            .confirmationDialog("Activar en el catálogo privado",isPresented:Binding(
                get:{ command != nil },set:{ if !$0 { command=nil } }),titleVisibility:.visible,presenting:command) { cmd in
                Button("Activar producto") {
                    guard phase == .active else { return }
                    Task { await model.confirm(target,repository:repository,command:cmd) }
                }
                Button("Volver",role:.cancel) {}
            } message: { cmd in
                Text(cmd.review.impact.name+" · "+target.item.priceText+"\n"+cmd.review.impact.branchName +
                     "\nEl lote ya no podrá revertirse en conjunto.\n"+cmd.reason)
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(model.busy)
        .task { await model.load(target,repository:repository) }
        .onChange(of:phase) { _,next in
            if next != .active { command=nil }
            if next == .background { model.clear(); reason=""; dismiss() }
        }
        .onDisappear { model.clear(); reason=""; command=nil }
    }

    @ViewBuilder private var proposal: some View {
        Section("Borrador privado") {
            Text("El producto seguirá privado. Para venderlo, Business comprobará las existencias y los demás requisitos de venta.")
            Button("Revisar activación") {
                issue=nil
                Task { await model.preview(target,repository:repository,input:["expectedVersion":String(target.item.version)]) { _ in } }
            }
        }.disabled(model.locked)
        if let review=model.review {
            let effect=review.impact
            Section("Borrador → Activo") {
                source(effect)
                ForEach(effect.blockers,id:\.self) { block in Text(block.description).foregroundStyle(.orange) }
                if review.canConfirm {
                    Text("Esta acción activa solo este artículo. El lote completo ya no podrá revertirse. Las existencias se conservan.")
                        .font(.footnote)
                    TextField("Motivo de la activación",text:$reason,axis:.vertical)
                    Button("Confirmar activación…") {
                        do { command=try CatalogPolicyCommand(target,review:review,input:effect.input,reason:reason) }
                        catch { model.invalidateReview(); issue="Comprueba el motivo y actualiza la revisión." }
                    }.disabled(!CatalogPolicyReceipt<CatalogImportActivation>.validReason(reason))
                }
            }.disabled(model.locked)
        }
    }

    @ViewBuilder private func source(_ effect: CatalogImportActivation) -> some View {
        LabeledContent("Sucursal",value:effect.branchName)
        LabeledContent("Perfil tributario",value:effect.taxProfileName)
        LabeledContent("Unidad",value:effect.unitName+" · v"+String(effect.unitVersion))
        LabeledContent("Línea del CSV",value:String(effect.line))
        LabeledContent("Precio importado",value:effect.currency+" "+effect.originalAmount)
        if effect.priceChanges>0 { LabeledContent("Cambios de precio",value:String(effect.priceChanges)) }
        LabeledContent("Precio al activar",value:effect.currency+" "+effect.amount)
        if let count=effect.categoryChanges,let path=effect.categoryPath {
            LabeledContent("Cambios de categoría",value:String(count))
            LabeledContent("Categoría al activar") {
                Text(verbatim:path.reversed().map { $0.name+" · v"+String($0.version) }.joined(separator:" › "))
            }
        }
        LabeledContent("Lote",value:effect.batchId).font(.caption).textSelection(.enabled)
    }
    @ViewBuilder private func details(_ event: CatalogPolicyReceipt<CatalogImportActivation>) -> some View {
        source(event.impact)
        LabeledContent("Versión",value:String(event.result.version))
        LabeledContent("Responsable",value:event.actorMembershipId)
        Text(verbatim:event.reason)
        Text(verbatim:event.result.appliedAt)
        LabeledContent("Comprobante",value:event.auditId).font(.caption).textSelection(.enabled)
    }
}
