import SwiftUI

struct CatalogUnitAssignmentView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @StateObject private var model=CatalogPolicyModel<CatalogUnitAssignment>()
    @State private var units=[CatalogProductUnit]()
    @State private var selection: String?
    @State private var reason=""
    @State private var issue: String?
    @State private var command: CatalogPolicyCommand<CatalogUnitAssignment>?
    @State private var loading=false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private var selected: CatalogProductUnit? { units.first { $0.id==selection } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Unidad de catálogo") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Al consultar",value:target.item.unitCode ?? "Sin unidad")
                    LabeledContent("Versión del artículo",value:String(target.item.version))
                    if let branch=target.item.branchName { LabeledContent("Sucursal",value:branch) }
                    Text("La asignación conserva precios, documentos y existencias. Las presentaciones de compra se gestionan por separado.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let receipt=model.receipt {
                    Section("Unidad asignada") {
                        Label(receipt.impact.unit.name,systemImage:"checkmark.circle")
                        LabeledContent("Nueva versión",value:String(receipt.result.version))
                        Text(verbatim:receipt.result.appliedAt)
                        Text(verbatim:receipt.auditId).font(.caption).textSelection(.enabled)
                    }
                } else if let uncertain=model.uncertain {
                    Section("Confirmación pendiente") {
                        Text("Comprueba si ya existe el recibo antes de volver a enviar la misma solicitud.")
                        Button("Buscar comprobante") { Task { await model.load(target,repository:repository) } }
                        Button("Reintentar con la misma clave") { command=uncertain }
                    }.disabled(model.busy)
                } else if model.history != nil && !loading && issue==nil {
                    if target.item.effectiveNow && ["DRAFT","ACTIVE","PAUSED","OUT_OF_STOCK"].contains(target.item.status) {
                        proposal
                    }
                }
                if loading || model.busy { ProgressView("Comprobando unidades…") }
                if let message=issue ?? model.message {
                    Section {
                        Text(message).foregroundStyle(.orange)
                        if model.uncertain==nil { Button("Actualizar") { Task { await load() } }.disabled(model.busy || loading) }
                    }
                }
                if let history=model.history, !history.events.isEmpty {
                    Section(history.hasMore ? "Últimas 10 asignaciones" : "Asignaciones anteriores") {
                        ForEach(history.events) { event in
                            DisclosureGroup(event.impact.unit.name+" · v"+String(event.result.version)) {
                                LabeledContent("Anterior",value:event.impact.previousCode ?? "Sin unidad")
                                Text(verbatim:event.result.appliedAt)
                                Text(verbatim:event.reason)
                                LabeledContent("Responsable",value:event.actorMembershipId)
                                Text(verbatim:event.auditId).font(.caption).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Unidad del producto")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() }.disabled(model.busy) } }
            .confirmationDialog("Confirmar asignación",isPresented:Binding(get:{ command != nil },
                set:{ if !$0 { command=nil } }),titleVisibility:.visible,presenting:command) { cmd in
                Button("Asignar unidad") {
                    guard phase == .active else { return }
                    Task { await model.confirm(target,repository:repository,command:cmd) }
                }
                Button("Volver",role:.cancel) {}
            } message: { cmd in
                Text(target.item.name+" · "+(cmd.review.impact.previousCode ?? "Sin unidad")+" → "+cmd.review.impact.unit.code+"\n"+cmd.reason)
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(model.busy)
        .task { await load() }
        .onChange(of:phase) { _,next in
            if next != .active { command=nil }
            if next == .background { clear(); dismiss() }
        }
        .onDisappear { clear() }
    }

    @ViewBuilder private var proposal: some View {
        Section("Unidad propuesta") {
            if units.isEmpty { Text("No hay unidades vigentes para seleccionar.") }
            else {
                Picker("Unidad",selection:$selection) {
                    Text("Seleccionar").tag(String?.none)
                    ForEach(units) { unit in
                        Text(verbatim:unit.code+" · "+unit.name+" · v"+String(unit.version)).tag(Optional(unit.id))
                    }
                }.onChange(of:selection) { _,_ in model.invalidateReview(); reason=""; command=nil }
                if let unit=selected {
                    Button("Revisar compatibilidad") {
                        Task {
                            await model.preview(target,repository:repository,input:CatalogUnitAssignment.proposal(target.item.version,unit)) { effect in
                                guard effect.unit==unit else { throw AdminCatalogControlError.invalidResponse }
                            }
                        }
                    }
                }
            }
        }.disabled(model.locked)
        if let review=model.review {
            let x=review.impact
            Section("Efecto en el negocio") {
                LabeledContent("Decimales admitidos",value:String(x.decimalScale))
                if let until=x.unit.validUntil { LabeledContent("Vigente hasta",value:until) }
                LabeledContent("Referencias en inventario",value:String(x.stockReferences))
                LabeledContent("Ventas y documentos",value:String(x.saleReferences))
                LabeledContent("Compras",value:String(x.purchaseReferences))
                LabeledContent("Otros documentos",value:String(x.otherDocuments))
                LabeledContent("Conversiones",value:String(x.conversionReferences))
                ForEach(x.blockers,id:\.self) { b in
                    Label(b.text,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                }
                if review.canConfirm {
                    TextField("Motivo de la asignación",text:$reason,axis:.vertical)
                    Button("Asignar unidad…") {
                        do { command=try CatalogPolicyCommand(target,review:review,input:x.input,reason:reason) }
                        catch { model.invalidateReview(); issue="Actualiza la revisión y comprueba el motivo." }
                    }.disabled(!CatalogPolicyReceipt<CatalogUnitAssignment>.validReason(reason))
                }
            }.disabled(model.locked)
        }
    }

    private func load() async {
        guard !loading, !model.locked else { return }
        loading=true; issue=nil; units=[]; selection=nil; command=nil
        defer { loading=false }
        await model.load(target,repository:repository)
        guard model.history != nil else { return }
        do {
            var directory=CatalogProductDirectory(organization:target.organization)
            while !directory.complete {
                guard !Task.isCancelled, try repository.context(organizationId:target.organization)==target.session else {
                    throw AdminCatalogControlError.contextChanged
                }
                let page=try await repository.productReference(organizationId:target.organization,after:directory.cursor)
                try directory.receive(page)
                guard directory.membership==target.membership, !Task.isCancelled,
                      try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogControlError.contextChanged }
            }
            units=directory.units
        } catch {
            model.clear()
            issue=(error as? AdminCatalogControlError)?.localizedDescription ?? AdminCatalogControlError.invalidResponse.localizedDescription
        }
    }

    private func clear() {
        reason=""; issue=nil; units=[]; selection=nil; command=nil; model.clear()
    }
}
