import SwiftUI

struct CatalogPackagingView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    let quantities: any AdminCatalogQuantityRepository
    @StateObject private var model=CatalogPolicyModel<CatalogPackaging>()
    @State private var draft=CatalogPackagingDraft()
    @State private var directory=CatalogPackagingDirectory()
    @State private var loading=false
    @State private var issue: String?
    @State private var reason=""
    @State private var command: CatalogPolicyCommand<CatalogPackaging>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Form {
                Section("Producto") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Unidad de venta",value:target.item.unitCode ?? "Sin asignar")
                    LabeledContent("Versión",value:String(target.item.version))
                    if let branch=target.item.branchName { LabeledContent("Sucursal",value:branch) }
                    Text("Cada versión tiene su propio periodo de vigencia. El registro conserva las cantidades de inventario, compras y ventas.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let receipt=model.receipt {
                    Section("Presentación registrada") { event(receipt) }
                } else if let uncertain=model.uncertain {
                    Section("Confirmación pendiente") {
                        Text("Busca el recibo para comprobar si se registró la presentación.")
                        Button("Buscar recibo") { Task { await model.load(target,repository:repository) } }
                        Button("Reintentar con la misma clave") { command=uncertain }
                    }.disabled(model.busy)
                } else if model.history != nil && !loading && issue==nil {
                    if target.item.status != "ACTIVE" || !target.item.effectiveNow {
                        Text("Solo puedes registrar presentaciones para un producto activo y vigente.")
                    } else if target.item.unitCode==nil {
                        Text("Revisa primero la unidad del catálogo en la ficha del producto.")
                    } else if directory.units.isEmpty {
                        Text("No hay unidades de presentación vigentes para cantidades enteras. Revisa las unidades de medida en Fundamentos.")
                    } else { editor }
                }
                if loading || model.busy { ProgressView("Comprobando presentaciones…") }
                if let error=issue ?? model.message {
                    Section {
                        Text(error).foregroundStyle(.orange)
                        if model.uncertain==nil { Button("Actualizar") { Task { await load() } }.disabled(model.busy || loading) }
                    }
                }
                if let history=model.history, !history.events.isEmpty {
                    Section(history.hasMore ? "Últimos 10 registros desde el catálogo" : "Registros desde el catálogo") {
                        ForEach(history.events) { value in
                            DisclosureGroup(value.impact.code+" · v"+String(value.impact.packageVersion)) { event(value) }
                        }
                    }
                }
            }
            .navigationTitle("Configurar presentaciones")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() }.disabled(model.busy) } }
            .confirmationDialog("Registrar esta versión",isPresented:Binding(get:{ command != nil },set:{ if !$0 { command=nil } }),
                                titleVisibility:.visible,presenting:command) { cmd in
                Button("Registrar presentación") {
                    guard phase == .active else { return }
                    Task { await model.confirm(target,repository:repository,command:cmd) }
                }
                Button("Volver",role:.cancel) {}
            } message: { cmd in
                let x=cmd.review.impact
                Text(target.item.name+"\n"+x.code+" · v"+String(x.packageVersion)+"\n"+x.equation+"\n"+x.validFrom+" – "+x.validUntil)
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(model.busy)
        .task { await load() }
        .onChange(of:draft) { _,_ in model.invalidateReview(); reason=""; command=nil }
        .onChange(of:phase) { _,next in
            if next != .active { command=nil }
            if next == .background { clear(); dismiss() }
        }
        .onDisappear { clear() }
    }

    @ViewBuilder private var editor: some View {
        Section("Nueva versión") {
            if !directory.latest.isEmpty {
                Menu("Usar una presentación anterior") {
                    ForEach(directory.latest.keys.sorted(),id:\.self) { code in
                        if let previous=directory.latest[code] {
                            Button(code+" · v"+String(previous.version)) { prefill(previous) }
                        }
                    }
                }
            }
            TextField("Código de presentación",text:$draft.code).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Text("Hasta 32 caracteres. Empieza con una letra mayúscula y usa mayúsculas, números o guiones bajos.")
                .font(.footnote).foregroundStyle(.secondary)
            Picker("Presentación",selection:$draft.selection) {
                Text("Seleccionar").tag(String?.none)
                ForEach(directory.units) { unit in
                    Text(verbatim:unit.code+" · "+unit.symbol+" · v"+String(unit.version)).tag(Optional(unit.id))
                }
            }
            TextField("Cantidad por presentación",text:$draft.quantity).keyboardType(.decimalPad)
            TextField("Código de barras opcional (8 a 14 dígitos)",text:$draft.barcode).keyboardType(.numberPad)
            DatePicker("Desde",selection:$draft.start,in:Date()...,displayedComponents:[.date,.hourAndMinute])
            DatePicker("Hasta",selection:$draft.end,displayedComponents:[.date,.hourAndMinute])
            Text("Horarios de este dispositivo. La revisión muestra las fechas exactas en UTC. El periodo termina al comenzar la hora final.")
                .font(.footnote).foregroundStyle(.secondary)
            if let unit=directory.units.first(where:{ $0.id==draft.selection }),
               let input=try? draft.input(target.item,unit:unit) {
                Button("Revisar presentación") {
                    Task {
                        await model.preview(target,repository:repository,input:input) { effect in
                            guard effect.packagingUnit.matches(unit) else { throw AdminCatalogControlError.invalidResponse }
                        }
                    }
                }
            } else {
                Text("Comprueba el código, la presentación y la cantidad. Las dos fechas deben ser futuras y cubrir un periodo de hasta diez años.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.disabled(model.locked)
        if let review=model.review {
            let x=review.impact
            Section("Efecto de la versión "+String(x.packageVersion)) {
                summary(x)
                if let base=x.catalogUnit { LabeledContent("Catálogo",value:base.code+" · v"+String(base.version)) }
                if let u=x.containedUnit { LabeledContent("Unidad operativa",value:u.code+" · v"+String(u.version)) }
                LabeledContent("Referencias de inventario",value:String(x.stockReferences))
                LabeledContent("Ventas y documentos",value:String(x.saleReferences))
                LabeledContent("Compras",value:String(x.purchaseReferences))
                LabeledContent("Otros documentos",value:String(x.otherDocuments))
                LabeledContent("Conversiones anteriores",value:String(x.conversionReferences))
                ForEach(x.blockers,id:\.self) { blocker in
                    Label(blocker.advice,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                }
                if review.canConfirm {
                    TextField("Motivo (8 a 500 caracteres)",text:$reason,axis:.vertical)
                    Button("Registrar versión…") {
                        do { command=try CatalogPolicyCommand(target,review:review,input:x.input,reason:reason) }
                        catch { model.invalidateReview(); issue="Actualiza la revisión y comprueba el motivo y las fechas." }
                    }.disabled(!CatalogPolicyReceipt<CatalogPackaging>.validReason(reason))
                }
            }.disabled(model.locked)
        }
    }

    @ViewBuilder private func summary(_ x: CatalogPackaging) -> some View {
        Text(verbatim:x.equation).font(.headline)
        LabeledContent("Versión de la presentación",value:x.code+" · v"+String(x.packageVersion))
        if !x.barcode.isEmpty { LabeledContent("Código de barras",value:x.barcode) }
        LabeledContent("Desde (UTC)",value:x.validFrom)
        LabeledContent("Hasta (UTC)",value:x.validUntil)
    }

    @ViewBuilder private func event(_ receipt: CatalogPolicyReceipt<CatalogPackaging>) -> some View {
        summary(receipt.impact)
        Text(verbatim:receipt.reason)
        LabeledContent("Responsable",value:receipt.actorMembershipId)
        LabeledContent("Registro",value:receipt.result.appliedAt)
        LabeledContent("Comprobante",value:receipt.auditId).font(.caption).textSelection(.enabled)
        LabeledContent("Conversión",value:receipt.result.conversionId).font(.caption).textSelection(.enabled)
    }

    private func prefill(_ previous: AdminCatalogPackagingLevel) {
        draft.code=previous.code; draft.quantity=previous.quantityTitle; draft.barcode=previous.barcode ?? ""
        draft.selection=directory.units.first { $0.id==previous.packagingUnitId }?.id
        if let until=AdminCatalogControlWire.timestamp(previous.validUntil), until>Date() {
            draft.start=Date(timeIntervalSince1970:until.timeIntervalSince1970.rounded(.up))
            if draft.start>=draft.end { draft.end=draft.start.addingTimeInterval(86400*365) }
        }
    }

    private func load() async {
        guard !loading, !model.locked else { return }
        loading=true; issue=nil; command=nil; directory=CatalogPackagingDirectory()
        defer { loading=false }
        await model.load(target,repository:repository)
        guard model.history != nil, target.item.unitCode != nil, target.item.status=="ACTIVE" else { return }
        do { directory=try await CatalogPackagingDirectory.load(target,from:quantities) }
        catch {
            model.clear()
            issue=(error as? AdminCatalogControlError)?.localizedDescription ?? AdminCatalogControlError.invalidResponse.localizedDescription
        }
    }

    private func clear() {
        reason=""; issue=nil; command=nil; draft=CatalogPackagingDraft(); directory=CatalogPackagingDirectory(); model.clear()
    }
}
