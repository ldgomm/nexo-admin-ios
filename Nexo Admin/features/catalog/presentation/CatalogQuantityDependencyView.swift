import SwiftUI

struct CatalogQuantityDependencyView: View {
    let target: CatalogPolicyTarget
    let repository: any CatalogPolicyRepository
    @State private var units=[CatalogProductUnit]()
    @State private var selection: String?
    @State private var report: CatalogQuantityDependencies?
    @State private var errorMessage: String?
    @State private var loading=false
    @State private var generation=UUID()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene

    var body: some View {
        NavigationStack {
            Form {
                Section("Artículo") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Origen",value:target.item.sourceTitle)
                    LabeledContent("Unidad registrada",value:target.item.unitCode ?? "Sin asignar")
                    if let branch=target.item.branchName { LabeledContent("Sucursal",value:branch) }
                    Text("La comparación es de solo lectura. Las unidades de ventas y compras anteriores se conservan.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if !units.isEmpty {
                    Section("Referencia para comparar") {
                        Picker("Unidad",selection:$selection) {
                            Text("La del artículo").tag(String?.none)
                            ForEach(units) { unit in
                                Text(verbatim:unit.code+" · "+unit.name+" · v"+String(unit.version)).tag(Optional(unit.id))
                            }
                        }
                        if selection != nil { Text("Esta selección solo cambia la comparación.").font(.footnote) }
                    }
                }
                if loading { ProgressView("Consultando procedencia…") }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.orange)
                    Button("Volver a consultar") { Task { await load() } }
                }
                if let report { sections(report) }
            }
            .navigationTitle("Procedencia y uso")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() } } }
        }
        .privacySensitive()
        .task(id:selection) { await load() }
        .onChange(of:scene) { _,next in if next == .background { clear(); dismiss() } }
        .onDisappear { clear() }
    }

    @ViewBuilder private func sections(_ x: CatalogQuantityDependencies) -> some View {
        Section("Procedencia") {
            if let v=x.unitVersion {
                LabeledContent("Versión comercial",value:"v"+String(v))
                if !x.unitEffective { caution("La unidad del artículo está fuera de vigencia.") }
            }
            if x.hasTemplate {
                if let v=x.templateVersion { LabeledContent("Plantilla actual",value:"v"+String(v)) }
                LabeledContent("Unidad de la plantilla",value:x.templateUnitCode ?? "Sin asignar")
                if !x.templateEffective { caution("La plantilla no está vigente.") }
                if !x.sourceVersionKnown { caution("La ficha no conserva una versión de origen verificable.") }
                else if !x.sourceVersionMatches { caution("La versión de origen difiere de la plantilla actual.") }
                if !x.identityMatches { caution("Revisa el identificador global, el tipo y la familia.") }
                if let code=x.templateUnitCode, code != x.unitCode { caution("La unidad de la plantilla difiere de la del artículo.") }
            } else { Text("Sin plantilla vinculada.") }
            if x.hasFamily { Text("El artículo pertenece a una familia.") }
            if x.descriptiveUnitFields { Text("Hay etiquetas de unidad en los atributos. La comparación usa únicamente unidades identificadas en el catálogo.").font(.footnote) }
        }
        Section("Uso en el negocio") {
            LabeledContent("Unidad de inventario",value:x.stockUnitCode ?? "Sin política")
            LabeledContent("Control de stock",value:x.tracksInventory ? "Activo" : "Inactivo")
            LabeledContent("Saldos por bodega",value:String(x.balanceCount))
            LabeledContent("Lotes registrados",value:String(x.lotCount))
            LabeledContent("Unidades identificadas",value:String(x.trackedUnits))
            Text(x.approvalPolicy.text).font(.footnote)
            if let v=x.approvalVersion { LabeledContent("Versión de aprobación",value:"v"+String(v)) }
        }
        Section("Referencias históricas y actuales") {
            if let code=x.referenceCode, let v=x.referenceVersion {
                LabeledContent("Unidad comparada",value:code+" · v"+String(v))
                Text("Las diferencias cuentan registros con otra unidad o sin correspondencia. Cada fila se cuenta una vez en su grupo.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Sin una referencia no se pueden contar las diferencias. Selecciona una unidad de catálogo para comparar.")
                    .font(.footnote)
            }
            references("Inventario",x.stockReferences,x.differentStock)
            references("Ventas y documentos",x.saleReferences,x.differentSales)
            references("Compras",x.purchaseReferences,x.differentPurchases)
            LabeledContent("Otros documentos por revisar",value:String(x.otherDocuments))
        }
        Section("Unidades operativas") {
            LabeledContent("Versiones con el mismo código",value:String(x.operationalMatches))
            if let v=x.operationalVersion { LabeledContent("Versión operativa",value:"v"+String(v)) }
            Text(x.operationalAdvice).font(.footnote)
            LabeledContent("Conversiones vinculadas",value:String(x.conversionReferences))
            LabeledContent("Reglas operativas en fecha",value:String(x.activeRules))
        }
    }

    private func caution(_ message: String) -> some View {
        Label(message,systemImage:"exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
    }

    @ViewBuilder private func references(_ title: String,_ total: Int,_ changed: Int?) -> some View {
        VStack(alignment:.leading,spacing:4) {
            LabeledContent(title,value:String(total))
            if let count=changed {
                if count>0 { caution("Referencias diferentes o incompletas · "+String(count)) }
                else if total>0 { Label("Coinciden todas",systemImage:"checkmark.circle").font(.footnote) }
            }
        }
    }

    private func clear() {
        generation=UUID(); report=nil; errorMessage=nil; units=[]; loading=false
    }

    private func load() async {
        let request=UUID()
        generation=request; report=nil; errorMessage=nil; loading=true
        defer { if generation==request { loading=false } }
        do {
            var directory=CatalogProductDirectory(organization:target.organization)
            while !directory.complete {
                guard generation==request, !Task.isCancelled,
                      try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogControlError.contextChanged }
                let page=try await repository.productReference(organizationId:target.organization,after:directory.cursor)
                try directory.receive(page)
                guard directory.membership==target.membership else { throw AdminCatalogControlError.contextChanged }
            }
            let preferred=directory.units.first { $0.id==selection }
            guard selection==nil || preferred != nil else { throw AdminCatalogControlError.invalidResponse }
            let value=try await CatalogQuantityComparison.read(target,from:repository,unit:preferred)
            guard generation==request, !Task.isCancelled else { return }
            units=directory.units; report=value
        } catch {
            guard generation==request, !Task.isCancelled else { return }
            units=[]; report=nil
            errorMessage=(error as? AdminCatalogControlError)?.localizedDescription ?? AdminCatalogControlError.invalidResponse.localizedDescription
        }
    }
}
