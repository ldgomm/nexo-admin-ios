import SwiftUI
import Combine
import Foundation

struct CatalogFuturePriceTarget: Identifiable {
    let organization: String
    let membership: String
    let session: String
    let item: AdminCatalogControlItem
    var id: String { item.id }
}

@MainActor final class CatalogFuturePriceModel: ObservableObject {
    @Published var amount = "" { didSet { if oldValue != amount { invalidate() } } }
    @Published var date = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970 / 60) * 60 + 86400) { didSet { if oldValue != date { invalidate() } } }
    @Published private(set) var projection: CatalogFuturePrice?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var generation = UUID()

    func invalidate() {
        generation = UUID()
        projection = nil
        message = nil
        busy = false
    }

    func review(_ target: CatalogFuturePriceTarget, repository: any AdminFuturePriceRepository) async {
        guard !busy else { return }
        invalidate()
        let attempt = generation
        busy = true
        defer { if attempt == generation { busy = false } }
        func current() -> Bool {
            !Task.isCancelled && generation == attempt && (try? repository.context(organizationId:target.organization)) == target.session
        }
        do {
            guard current() else { throw AdminCatalogPriceError.contextChanged }
            let proposal = try CatalogFuturePriceInput.make(item:target.item,amount:amount,date:date)
            let response = try await repository.projectPrice(organization:target.organization,itemId:target.item.id,input:proposal)
            guard current() else { throw AdminCatalogPriceError.contextChanged }
            try response.validate(organization:target.organization,membership:target.membership,item:target.item,input:proposal)
            projection = response
        } catch {
            guard attempt == generation else { return }
            if !current() { message = AdminCatalogPriceError.contextChanged.localizedDescription }
            else if case AdminCatalogPriceError.invalidProposal = error {
                message = "Elige una fecha futura e ingresa un precio distinto del actual con hasta seis decimales."
            } else { message = (error as? AdminCatalogPriceError)?.localizedDescription ?? AdminCatalogPriceError.invalidResponse.localizedDescription }
        }
    }
}

struct CatalogFuturePriceView: View {
    let target: CatalogFuturePriceTarget
    let repository: any AdminFuturePriceRepository
    @StateObject private var model = CatalogFuturePriceModel()
    @StateObject private var plans = CatalogPriceScheduleModel()
    @State private var operation: Task<Void,Never>?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Form {
                if let repository = repository as? any CatalogPricePlanRepository,
                   plans.history?.open != nil || plans.applied || plans.uncertain != nil {
                    Section("Artículo") {
                        Text(verbatim:target.item.name).font(.headline)
                        if !plans.applied { LabeledContent("Precio al consultar",value:target.item.priceText) }
                    }
                    CatalogPriceScheduleView(target:target,repository:repository,plans:plans,forecast:model)
                } else {
                Section("Precio y vigencia") {
                    Text(verbatim:target.item.name).font(.headline)
                    LabeledContent("Precio actual",value:target.item.priceText)
                    LabeledContent(target.item.currency) {
                        TextField("Precio propuesto",text:$model.amount)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    DatePicker("Desde",selection:$model.date,in:Date()...,displayedComponents:[.date,.hourAndMinute])
                    Text("Fecha y hora del dispositivo. Esta consulta no programa ni aplica cambios.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Revisar efecto futuro") {
                        guard phase == .active else { return }
                        operation = Task { @MainActor in await model.review(target,repository:repository) }
                    }.disabled(model.busy || model.amount.isEmpty)
                    if model.busy { ProgressView("Consultando vigencias…") }
                    if let message = model.message { Text(message).foregroundStyle(.orange) }
                }
                .disabled(plans.busy)
                if let projection = model.projection { report(projection) }
                if let repo = repository as? any CatalogPricePlanRepository {
                    CatalogPriceScheduleView(target:target,repository:repo,plans:plans,forecast:model)
                }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Precio futuro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Listo") { dismiss() }.disabled(plans.busy) } }
        }
        .privacySensitive()
        .interactiveDismissDisabled(plans.busy)
        .task {
            if let repo = repository as? any CatalogPricePlanRepository {
                await plans.refresh(target,repository:repo)
            }
        }
        .onDisappear { operation?.cancel(); model.invalidate(); plans.clear() }
        .onChange(of:phase) { _, next in
            if next != .active { operation?.cancel(); model.invalidate() }
            if next == .background { model.amount = ""; plans.clear(); dismiss() }
        }
    }

    @ViewBuilder private func report(_ preview: CatalogFuturePrice) -> some View {
        let x = preview.impact
        Section("Proyección") {
            LabeledContent("Precio propuesto",value:"\(x.currency) \(x.newAmount)")
            if let at = CatalogFuturePriceInput.instant(x.effectiveAt), let zone = TimeZone(identifier:x.timeZone) {
                LabeledContent("Hora del negocio") {
                    Text(at,format:.dateTime.year().month().day().hour().minute().timeZone()).environment(\.timeZone,zone)
                }
                Text(verbatim:x.timeZone).font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Actividad",value:target.item.activityName)
            if let branch = target.item.branchName { LabeledContent("Sucursal",value:branch) }
            LabeledContent("Sucursales vigentes",value:String(x.branchCount))
            if x.blockers.isEmpty {
                Label("Precio válido para la fecha consultada",systemImage:"checkmark.circle")
            } else {
                ForEach(x.blockers,id:\.self) { reason in
                    Label(reason.advice,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }
        Section("Efecto en Business") {
            Text(x.catalogAffected ? "El catálogo mostraría el precio propuesto al entrar en vigor." : "La propuesta tiene impedimentos para esta fecha.")
            if !x.taxPackActive {
                Text("El paquete fiscal requiere revisión o está fuera de vigencia. No se puede asegurar la venta.").foregroundStyle(.orange)
            }
            if x.status != "ACTIVE" {
                Text("El producto no está activo. El precio por sí solo no lo habilita para la venta.")
            } else if x.newSalesUsePrice {
                Text("Las nuevas ventas usarían este precio. La venta requiere validar de nuevo los permisos y la disponibilidad.")
            }
            if x.stockCheck == "AT_SALE" { Text("Las existencias se comprueban en el momento de vender.") }
            Text("Se conservan los importes registrados en pedidos, ventas y documentos. La proyección no mueve inventario.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
