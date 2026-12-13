import SwiftUI

struct InventoryProductSetupView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @StateObject private var model=CatalogPolicyModel<InventoryProductSetup>()
    @State private var page: InventorySetupPage?
    @State private var previous=[String]()
    @State private var selected: String?
    @State private var valuation: InventoryProductSetup.Valuation?
    @State private var threshold=""
    @State private var reason=""
    @State private var command: CatalogPolicyCommand<InventoryProductSetup>?
    @State private var issue: String?
    @State private var loading=false
    @State private var generation=UUID()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Form {
                Section("Producto") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Unidad",value:target.item.unitCode ?? "Sin asignar")
                    if let branch=target.item.branchName { LabeledContent("Sucursal",value:branch) }
                }
                if let receipt=model.receipt {
                    Section("Control de inventario habilitado") {
                        summary(receipt.impact)
                        Text("La ficha se abrió en cero. Registra una recepción o un conteo autorizado para incorporar existencias.")
                        Text(verbatim:receipt.auditId).font(.caption).textSelection(.enabled)
                    }
                } else if let pending=model.uncertain {
                    Section("Confirmación pendiente") {
                        Button("Buscar comprobante") { Task { await model.load(target,repository:repository) } }
                        Button("Reintentar con la misma clave") { command=pending }
                    }.disabled(model.busy)
                } else if let page {
                    if let block=page.blocked { Section { Text(block.description) } }
                    else { proposal(page) }
                }
                if model.busy || loading { ProgressView("Consultando inventario…") }
                if let message=issue ?? model.message {
                    Section {
                        Text(message).foregroundStyle(.orange)
                        if model.uncertain==nil { Button("Actualizar") { Task { await load("") } }.disabled(loading || model.busy) }
                    }
                }
                if let receipt=model.history?.events.first,model.receipt==nil {
                    Section("Configuración original") {
                        summary(receipt.impact)
                        Text(verbatim:receipt.reason)
                        LabeledContent("Responsable",value:receipt.actorMembershipId)
                        Text(verbatim:receipt.result.appliedAt)
                        Text(verbatim:receipt.auditId).font(.caption).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Inventario inicial")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() }.disabled(model.busy) } }
            .confirmationDialog("Abrir ficha de inventario en cero",isPresented:Binding(get:{command != nil},
                set:{ if !$0 { command=nil } }),titleVisibility:.visible,presenting:command) { cmd in
                Button("Habilitar control de inventario") {
                    guard phase == .active else { return }
                    Task { await model.confirm(target,repository:repository,command:cmd) }
                }
                Button("Volver",role:.cancel) {}
            } message: { cmd in
                Text(cmd.review.impact.warehouse.branchName+" · "+cmd.review.impact.warehouse.name+"\n"+cmd.reason)
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(model.busy)
        .task { await load("") }
        .onChange(of:phase) { _,next in
            if next != .active { command=nil }
            if next == .background { clear(); dismiss() }
        }
        .onDisappear { clear() }
    }

    @ViewBuilder private func proposal(_ page: InventorySetupPage) -> some View {
        let row=page.warehouses.first { $0.id==selected }
        let limit=CountWire.normalized(threshold,scale:page.product.scale)
        Section("Bodega del producto") {
            ForEach(page.warehouses) { warehouse in
                Button {
                    selected=warehouse.id; invalidate()
                } label: {
                    HStack {
                        VStack(alignment:.leading) {
                            Text(verbatim:warehouse.name)
                            Text(verbatim:warehouse.branchName+(warehouse.branchDefault ? " · Principal" : "")).font(.caption)
                        }
                        Spacer()
                        if warehouse.id==selected { Image(systemName:"checkmark") }
                    }
                }
            }
            if page.warehouses.isEmpty { Text("No hay bodegas activas en el ámbito de este producto.") }
            if let cursor=previous.last {
                Button("Bodegas anteriores") { previous.removeLast(); Task { await load(cursor) } }
            }
            if let next=page.next { Button("Más bodegas") { previous.append(page.after); Task { await load(next) } } }
        }.disabled(model.locked)
        if let row {
            Section("Política de inventario") {
                Picker("Valoración",selection:$valuation) {
                    Text("Selecciona un método").tag(InventoryProductSetup.Valuation?.none)
                    ForEach(InventoryProductSetup.Valuation.allCases,id:\.self) { mode in
                        Text(mode.title).tag(Optional(mode))
                    }
                }.onChange(of:valuation) { _,_ in invalidate() }
                TextField("Umbral de stock bajo",text:$threshold)
                    .keyboardType(.decimalPad).onChange(of:threshold) { _,_ in invalidate() }
                Text("El umbral activa el aviso de stock bajo. Usa cero para omitir el aviso.").font(.caption)
                Button("Revisar configuración") {
                    guard let limit,let valuation else { return }
                    let fields=InventoryProductSetup.fields(page.product,row,valuation,limit)
                    issue=nil
                    Task {
                        await model.preview(target,repository:repository,input:fields) { effect in
                            guard effect.product==page.product, effect.warehouse==row else { throw AdminCatalogControlError.invalidResponse }
                        }
                    }
                }.disabled(valuation==nil || limit==nil)
            }.disabled(model.locked)
            if let review=model.review, review.impact.warehouse==row, review.impact.valuation==valuation,
               review.impact.threshold==limit {
                Section("Sin existencias iniciales") {
                    summary(review.impact)
                    Text("Se bloquearán las ventas con stock insuficiente. La apertura no registra cantidades, costos ni movimientos.")
                    TextField("Motivo",text:$reason,axis:.vertical)
                    Button("Confirmar configuración…") {
                        do { command=try CatalogPolicyCommand(target,review:review,input:review.impact.input,reason:reason) }
                        catch { invalidate(); issue="Comprueba el motivo y repite la revisión." }
                    }.disabled(!CatalogPolicyReceipt<InventoryProductSetup>.validReason(reason))
                }.disabled(model.locked)
            }
        }
    }

    @ViewBuilder private func summary(_ value: InventoryProductSetup) -> some View {
        LabeledContent("Bodega",value:value.warehouse.name)
        LabeledContent("Sucursal",value:value.warehouse.branchName)
        LabeledContent("Valoración",value:value.valuation.title)
        LabeledContent("Umbral",value:value.threshold+" "+(value.product.unitCode ?? ""))
    }

    private func invalidate() { command=nil; issue=nil; model.invalidateReview() }

    private func clear() {
        generation=UUID(); page=nil; selected=nil; loading=false; model.clear()
        reason=""; threshold=""; valuation=nil; invalidate()
    }

    private func load(_ cursor: String) async {
        guard !loading,!model.locked else { return }
        clear()
        if cursor.isEmpty { previous=[] }
        let current=generation
        loading=true
        defer { if current==generation { loading=false } }
        do {
            let data=try await repository.catalogPolicy(target,path:.inventorySetupContext,operation:.review,
                body:["expectedVersion":String(target.item.version),"after":cursor],key:nil)
            guard !Task.isCancelled, current==generation, try repository.context(organizationId:target.organization)==target.session
            else { throw AdminCatalogControlError.contextChanged }
            let response=try JSONDecoder().decode(CatalogReadReport<InventorySetupPage>.self,from:data)
            _=try response.check(target,path:.inventorySetupContext)
            try response.impact.validate(item:target.item,cursor:cursor)
            await model.load(target,repository:repository)
            guard !Task.isCancelled,current==generation,model.history != nil else { return }
            page=response.impact
        } catch {
            if current==generation { issue=(error as? AdminCatalogControlError)?.localizedDescription ?? AdminCatalogControlError.invalidResponse.localizedDescription }
        }
    }
}
