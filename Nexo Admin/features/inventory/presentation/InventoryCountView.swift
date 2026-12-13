import SwiftUI

struct InventoryCountView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @StateObject private var model=CatalogPolicyModel<PhysicalCount>()
    @State private var page: PhysicalCountPage?
    @State private var previous=[String]()
    @State private var selected: String?
    @State private var document=""
    @State private var quantity=""
    @State private var packagingId: String?
    @State private var reason=""
    @State private var loading=false
    @State private var problem: String?
    @State private var attempt=UUID()
    @State private var command: CatalogPolicyCommand<PhysicalCount>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim:target.item.name).font(.headline)
                    Text("Cada documento corresponde a un saldo de una bodega. Otra persona autorizada debe aprobar la diferencia antes de que se muevan las existencias.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let receipt=model.receipt {
                    Section("Comprobante") {
                        event(receipt)
                        Button("Consultar saldos actualizados") { Task { await load("") } }
                    }
                } else if let pending=model.uncertain {
                    Section("Confirmación pendiente") {
                        Text("Comprueba el recibo antes de crear otro documento.")
                        Button("Buscar recibo") { Task { await model.load(target,repository:repository) } }
                        Button("Reintentar con la misma clave") { command=pending }
                    }.disabled(model.busy)
                } else if let page,model.history != nil {
                    selection(page).disabled(model.busy || loading)
                    if let row=page.balances.first(where:{ $0.id==selected }) {
                        balance(row,page:page).disabled(model.busy || loading)
                    }
                }
                if model.busy || loading { ProgressView("Comprobando el conteo…") }
                if let message=problem ?? model.message {
                    Section {
                        Text(verbatim:message).foregroundStyle(.orange)
                        if model.uncertain==nil {
                            Button("Volver a consultar") { Task { await load("") } }.disabled(loading || model.busy)
                        }
                    }
                }
                if let history=model.history,!history.events.isEmpty {
                    Section(history.hasMore ? "Últimos 10 comprobantes" : "Historial del producto") {
                        ForEach(history.events) { receipt in
                            DisclosureGroup(receipt.impact.document+" · "+receipt.impact.operation.description) { event(receipt) }
                        }
                    }
                }
            }
            .navigationTitle("Conteos con aprobación")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement:.confirmationAction) {
                Button("Listo") { dismiss() }.disabled(model.busy)
            } }
            .confirmationDialog("Confirmar el documento",isPresented:Binding(get:{ command != nil },set:{ if !$0 { command=nil } }),
                                titleVisibility:.visible,presenting:command) { cmd in
                Button(cmd.review.impact.operation.action) {
                    guard scene == .active else { return }
                    Task { await model.confirm(target,repository:repository,command:cmd) }
                }
                Button("Volver",role:.cancel) {}
            } message: { cmd in
                let x=cmd.review.impact
                Text(target.item.name+"\n"+x.balance.label+"\n"+x.document+"\n"+effectText(x))
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(model.busy)
        .task { await load("") }
        .onChange(of:selected) { _,_ in document=""; quantity=""; packagingId=nil; resetReview() }
        .onChange(of:packagingId) { _,_ in quantity=""; resetReview() }
        .onChange(of:document) { _,_ in resetReview() }
        .onChange(of:quantity) { _,_ in resetReview() }
        .onChange(of:scene) { _,next in
            if next != .active { command=nil }
            if next == .background { clear(); dismiss() }
        }
        .onDisappear { clear() }
    }

    @ViewBuilder private func selection(_ page: PhysicalCountPage) -> some View {
        Section("Aprobación") {
            Text(page.approvalPolicy.text)
            if let version=page.approvalVersion { LabeledContent("Versión de la política",value:String(version)) }
        }
        Section("Sucursal y bodega") {
            if page.balances.isEmpty { Text("El producto no tiene saldos en este ámbito.") }
            else {
                Picker("Saldo",selection:$selected) {
                    Text("Seleccionar bodega").tag(String?.none)
                    ForEach(page.balances) { row in
                        Text(verbatim:row.label+(row.occupied ? " · En revisión" : "")).tag(Optional(row.id))
                    }
                }.pickerStyle(.navigationLink)
            }
            if let back=previous.last {
                Button("Bodegas anteriores") { previous.removeLast(); Task { await load(back) } }
            }
            if let next=page.next {
                Button("Más bodegas") { previous.append(page.after); Task { await load(next) } }
            }
        }
    }

    @ViewBuilder private func balance(_ b: PhysicalCountBalance,page: PhysicalCountPage) -> some View {
        Section("Saldo actual") {
            LabeledContent("Existencias",value:b.onHand+" "+b.unitCode)
            LabeledContent("Reservado",value:b.reserved)
            LabeledContent("Dañado",value:b.damaged)
            LabeledContent("Versión del saldo",value:String(b.balanceVersion))
            if let block=b.blocked { Text(block.message).foregroundStyle(.orange) }
        }
        if let pending=b.pending {
            Section("Documento en revisión") {
                LabeledContent("Referencia",value:pending.document)
                LabeledContent("Cantidad original",value:pending.original)
                LabeledContent("Conteo físico",value:pending.counted+" "+b.unitCode)
                if let measurement=pending.measurement { conversion(measurement) }
                Text(verbatim:pending.reason)
                LabeledContent("Solicitud en UTC",value:pending.submittedAt)
                LabeledContent("Vence en UTC",value:pending.expiresAt)
                if !pending.sourceCurrent {
                    Text("La revisión perdió vigencia. Retira o rechaza la solicitud antes de volver a contar.").foregroundStyle(.orange)
                }
                if pending.isRequester {
                    Text("Otra persona debe revisar tu solicitud.").font(.footnote)
                    propose(b,.withdraw,pending.document,pending.counted)
                } else if pending.canDecide {
                    if pending.sourceCurrent { propose(b,.approve,pending.document,pending.counted) }
                    propose(b,.reject,pending.document,pending.counted)
                } else { Text("Tu perfil no puede decidir esta solicitud.") }
            }
        } else if b.occupied {
            Text("Ya existe otro conteo en revisión para este saldo.")
        } else if page.approvalPolicy == .defined && b.blocked==nil {
            Section("Nuevo conteo") {
                TextField("Referencia del documento",text:$document).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Text("Hasta 64 caracteres. Usa mayúsculas y números. Puedes incluir punto, barra, guion o guion bajo.")
                    .font(.footnote).foregroundStyle(.secondary)
                quantityInput(b,choices:(page.presentations ?? []).filter { $0.matches(b) })
            }
        }
        if let review=model.review,review.impact.balance==b {
            Section("Revisar antes de confirmar") {
                summary(review.impact)
                TextField("Motivo de 8 a 500 caracteres",text:$reason,axis:.vertical).lineLimit(2...5)
                Button(review.impact.operation.action) {
                    do {
                        command=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:reason)
                    } catch {
                        resetReview()
                        problem="Vuelve a revisar la propuesta antes de confirmar."
                    }
                }.disabled(!CatalogPolicyReceipt<PhysicalCount>.validReason(reason))
            }
        }
    }

    @ViewBuilder private func quantityInput(_ b: PhysicalCountBalance,choices: [CountPresentation]) -> some View {
        if !choices.isEmpty {
            Picker("Contar en",selection:$packagingId) {
                Text("Unidad de stock · "+b.unitCode).tag(String?.none)
                ForEach(choices) { option in
                    Text(verbatim:option.code+" · "+option.equation).tag(Optional(option.id))
                }
            }
        }
        if let id=packagingId, let choice=choices.first(where:{ $0.id==id }) {
            TextField("Presentaciones completas",text:$quantity).keyboardType(.numberPad)
            Text(verbatim:choice.equation).font(.footnote)
            if let count=AdminCatalogQuantityWire.packageCount(quantity),
               let total=CountMeasurement(packageCount:count,presentation:choice).total {
                LabeledContent("Total en inventario",value:total+" "+b.unitCode)
                if b.accepts(total),CountWire.document(document) {
                    propose(b,.submit,document,total,using:CountMeasurement(packageCount:count,presentation:choice))
                } else {
                    Text("Revisa la referencia y la diferencia. El total debe cubrir lo reservado y lo dañado.").font(.footnote)
                }
            } else {
                Text("Indica entre 1 y 999999 presentaciones enteras. Para un conteo en cero, elige la unidad de stock.").font(.footnote)
            }
        } else {
            TextField("Total contado en "+b.unitCode,text:$quantity).keyboardType(.decimalPad)
            if let amount=CountWire.normalized(quantity,scale:b.scale),b.accepts(amount),CountWire.document(document) {
                propose(b,.submit,document,amount)
            } else {
                Text("Indica una referencia y un total distinto del actual, con hasta "+String(b.scale)+" decimales. Debe cubrir lo reservado y lo dañado.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func conversion(_ measurement: CountMeasurement) -> some View {
        LabeledContent("Presentación",value:measurement.presentation.code)
        LabeledContent("Cantidad de empaques",value:String(measurement.packageCount))
        LabeledContent("Equivalencia",value:measurement.presentation.equation)
        LabeledContent("Vigente hasta en UTC",value:measurement.presentation.validUntil)
    }

    @ViewBuilder private func propose(_ b: PhysicalCountBalance,_ op: PhysicalCount.Operation,_ ref: String,
                                      _ amount: String,using selection: CountMeasurement?=nil) -> some View {
        let measurement=selection ?? b.pending?.measurement
        if let input=b.input(version:target.item.version,action:op,document:ref,amount:amount,measurement:measurement) {
            Button(op == .submit ? "Revisar solicitud" : "Revisar opción · "+op.action) {
                resetReview()
                Task {
                    await model.preview(target,repository:repository,input:input) { x in
                        guard x.balance==b,x.operation==op,x.measurement==measurement,
                              x.approvalPolicy==page?.approvalPolicy,x.approvalVersion==page?.approvalVersion
                        else { throw AdminCatalogControlError.invalidResponse }
                    }
                }
            }.buttonStyle(.borderless)
        }
    }

    private func effectText(_ x: PhysicalCount) -> String {
        switch x.operation {
        case .submit: return "Se enviará el conteo de "+x.counted+" "+x.balance.unitCode+" a revisión. El saldo se conserva."
        case .withdraw,.reject: return "Se cancelará el conteo sin movimiento."
        case .approve: return "Se registrará una diferencia de "+x.variance+" "+x.balance.unitCode+". El saldo quedará en "+x.counted+"."
        }
    }

    @ViewBuilder private func summary(_ x: PhysicalCount) -> some View {
        LabeledContent("Documento",value:x.document)
        LabeledContent("Bodega",value:x.balance.label)
        LabeledContent("Total contado",value:x.counted+" "+x.balance.unitCode)
        if let measurement=x.measurement { conversion(measurement) }
        LabeledContent("Diferencia",value:x.variance+" "+x.balance.unitCode)
        Text(verbatim:effectText(x)).font(.callout)
    }

    @ViewBuilder private func event(_ receipt: CatalogPolicyReceipt<PhysicalCount>) -> some View {
        let x=receipt.impact
        LabeledContent("Estado",value:x.operation.description)
        LabeledContent("Documento",value:x.document)
        LabeledContent("Bodega",value:x.balance.label)
        LabeledContent("Contado",value:x.counted+" "+x.balance.unitCode)
        LabeledContent("Saldo tras la operación",value:receipt.result.balanceAfter+" "+x.balance.unitCode)
        LabeledContent("Registro en UTC",value:receipt.result.recordedAt)
        Text(verbatim:receipt.reason)
        if let measurement=x.measurement { conversion(measurement) }
        if let snapshot=receipt.result.conversionSnapshotId {
            LabeledContent("Registro de conversión",value:snapshot).textSelection(.enabled)
        }
        if let movement=receipt.result.movementId {
            LabeledContent("Movimiento",value:movement).textSelection(.enabled)
        }
        LabeledContent("Solicitud",value:receipt.result.requestId).textSelection(.enabled)
        LabeledContent("Auditoría",value:receipt.auditId).textSelection(.enabled)
    }

    private func resetReview() {
        command=nil; reason=""; problem=nil; model.invalidateReview()
    }
    private func clear() {
        attempt=UUID(); page=nil; previous=[]; selected=nil; reason=""; command=nil
        document=""; quantity=""; packagingId=nil; loading=false; problem=nil; model.clear()
    }
    private func load(_ after: String) async {
        guard !loading,!model.busy,model.uncertain==nil else { return }
        let generation=UUID()
        attempt=generation; page=nil; selected=nil; loading=true; problem=nil
        model.clear(); resetReview()
        if after.isEmpty { previous=[] }
        defer { if generation==attempt { loading=false } }
        do {
            guard try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogControlError.contextChanged }
            let data=try await repository.catalogPolicy(target,path:.countContext,operation:.review,
                body:["expectedVersion":String(target.item.version),"after":after],key:nil)
            guard generation==attempt,!Task.isCancelled,try repository.context(organizationId:target.organization)==target.session
            else { throw AdminCatalogControlError.contextChanged }
            let report=try JSONDecoder().decode(CatalogReadReport<PhysicalCountPage>.self,from:data)
            let at=try report.check(target,path:.countContext)
            try report.impact.validate(item:target.item,cursor:after,at:at)
            await model.load(target,repository:repository)
            guard generation==attempt,model.history != nil else { return }
            page=report.impact
            if report.impact.balances.count==1 { selected=report.impact.balances.first?.id }
        } catch {
            guard generation==attempt,!Task.isCancelled else { return }
            problem=(error as? AdminCatalogControlError)?.localizedDescription ?? AdminCatalogControlError.invalidResponse.localizedDescription
        }
    }
}
