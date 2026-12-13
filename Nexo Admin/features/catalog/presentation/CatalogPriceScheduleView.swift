import SwiftUI
import Combine

@MainActor final class CatalogPriceScheduleModel: ObservableObject {
    @Published var reason=""
    @Published var cancelReason=""
    @Published private(set) var history: CatalogPricePlanHistory?
    @Published private(set) var uncertain: CatalogPricePlanCommand?
    @Published private(set) var busy=false
    @Published private(set) var message: String?
    @Published private(set) var applied=false
    private var generation=UUID()

    func clear() {
        generation=UUID()
        history=nil; uncertain=nil; busy=false; message=nil
        reason=""; cancelReason=""; applied=false
    }
    func explain(_ error: Error) {
        message=(error as? AdminCatalogPriceError)?.localizedDescription ?? AdminCatalogPriceError.invalidResponse.localizedDescription
    }
    func refresh(_ target: CatalogFuturePriceTarget, repository: any CatalogPricePlanRepository) async {
        guard !busy else { return }
        let attempt=generation
        busy=true; message=nil; history=nil
        defer { if generation==attempt { busy=false } }
        do {
            guard try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogPriceError.contextChanged }
            let result=try await repository.plans(target)
            guard generation==attempt, !Task.isCancelled else { return }
            guard try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogPriceError.contextChanged }
            try result.validate(target)
            if let prior=uncertain, let found=result.events.first(where:{ $0.requestKey==prior.key }) {
                try prior.check(found)
                uncertain=nil; reason=""; cancelReason=""; applied=found.priceApplied
                message="Se recuperó el comprobante de la operación."
            }
            history=result
        } catch {
            guard generation==attempt else { return }
            if (try? repository.context(organizationId:target.organization)) != target.session { clear(); explain(AdminCatalogPriceError.contextChanged) }
            else { explain(error) }
        }
    }

    func send(_ command: CatalogPricePlanCommand, target: CatalogFuturePriceTarget,
              repository: any CatalogPricePlanRepository) async {
        guard !busy, !applied, uncertain==nil || uncertain?.key==command.key else { return }
        let attempt=generation
        busy=true; message=nil
        defer { if attempt==generation { busy=false } }
        do {
            guard command.session==target.session, command.membership==target.membership,
                  command.organization==target.organization, command.item==target.id, !Task.isCancelled,
                  try repository.context(organizationId:target.organization)==target.session else {
                throw AdminCatalogPriceError.contextChanged
            }
            uncertain=command
            let receipt=try await repository.perform(target,command:command)
            guard generation==attempt, !Task.isCancelled else { return }
            guard try repository.context(organizationId:target.organization)==target.session else { throw AdminCatalogPriceError.contextChanged }
            try command.check(receipt)
            uncertain=nil; reason=""; cancelReason=""; applied=receipt.priceApplied
            busy=false
            await refresh(target,repository:repository)
            if generation==attempt, history != nil {
                message=receipt.state.title+" · "+receipt.impact.currency+" "+receipt.impact.newAmount
            }
        } catch {
            guard attempt==generation else { return }
            history=nil
            if (try? repository.context(organizationId:target.organization)) != target.session ||
                (error as? AdminCatalogPriceError).map({ if case .contextChanged=$0 { return true }; return false })==true {
                clear(); explain(AdminCatalogPriceError.contextChanged)
            } else {
                if (error as? AdminCatalogPriceError)?.knownRejection==true { uncertain=nil }
                explain(error)
            }
        }
    }
}

struct CatalogPriceScheduleView: View {
    let target: CatalogFuturePriceTarget
    let repository: any CatalogPricePlanRepository
    @ObservedObject var plans: CatalogPriceScheduleModel
    @ObservedObject var forecast: CatalogFuturePriceModel
    @State private var pending: CatalogPricePlanCommand?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section("Programación") {
            Text("El precio actual se mantiene hasta que una persona autorizada lo aplique a partir de la fecha indicada.")
                .font(.footnote).foregroundStyle(.secondary)
            if let history=plans.history {
                if let open=history.open {
                    active(open,history:history)
                } else if plans.applied {
                    Label("Se aplicó el precio. Cierra esta vista para actualizar el catálogo.", systemImage:"checkmark.circle")
                } else if let preview=forecast.projection, preview.state=="PROJECTED", preview.reviewToken != nil {
                    TextField("Motivo del cambio",text:$plans.reason,axis:.vertical)
                    Button("Programar precio…") {
                        do {
                            let proposal=try CatalogFuturePriceInput.make(item:target.item,amount:forecast.amount,date:forecast.date)
                            pending=try CatalogPricePlanCommand(target,proposal:proposal,preview:preview,reason:plans.reason)
                        } catch { plans.explain(error) }
                    }.disabled(!CatalogPricePlan.validReason(plans.reason) || plans.uncertain != nil)
                } else {
                    Text("Sin precio pendiente. Revisa una propuesta para programarla.").foregroundStyle(.secondary)
                }
            }
            if let message=plans.message { Text(verbatim:message).font(.callout) }
            if let unresolved=plans.uncertain {
                Text("Falta confirmar la respuesta. Consulta el historial o reintenta la misma solicitud.").foregroundStyle(.orange)
                Button("Reintentar la misma solicitud") { pending=unresolved }
            }
            if plans.busy { ProgressView("Verificando…") }
            Button("Actualizar programación e historial") {
                Task { await plans.refresh(target,repository:repository) }
            }
        }
        .disabled(plans.busy || forecast.busy)
        .confirmationDialog(pending?.action.title ?? "Confirmar",isPresented:Binding(get:{ pending != nil },
            set:{ if !$0 { pending=nil } }),titleVisibility:.visible,presenting:pending) { command in
            Button(command.action.title,role:command.action == .cancel ? .destructive : nil) {
                guard phase == .active else { return }
                forecast.invalidate()
                Task { await plans.send(command,target:target,repository:repository) }
            }
            Button("Volver",role:.cancel) {}
        } message: { command in
            let x=command.impact
            Text(target.item.name+" · "+x.currency+" "+x.oldAmount+" → "+x.newAmount+"\n"+x.effectiveAt +
                 "\n"+(command.action == .activate ? "Se volverán a validar la vigencia y los permisos." : command.reason))
        }
        .onChange(of:phase) { _, next in if next != .active { pending=nil } }
        if let h=plans.history, !h.events.isEmpty {
            Section(h.hasMore ? "Últimos 10 movimientos de precio" : "Historial de programación") {
                ForEach(h.events) { receipt in
                    DisclosureGroup {
                        LabeledContent("Registrado",value:receipt.recordedAt)
                        LabeledContent("Desde",value:receipt.impact.effectiveAt)
                        Text(verbatim:receipt.reason)
                        if let reason=receipt.cancelReason { Text(verbatim:reason) }
                        if let actual=receipt.priceReceipt {
                            LabeledContent("Aplicado",value:actual.effectiveAt)
                            LabeledContent("Versión",value:String(actual.version))
                            Text(verbatim:actual.priceHistoryId)
                        }
                        LabeledContent("Responsable",value:receipt.actorMembershipId)
                        Text(verbatim:receipt.auditId).font(.caption).textSelection(.enabled)
                    } label: {
                        LabeledContent(receipt.state.title,value:receipt.impact.currency+" "+receipt.impact.newAmount)
                    }
                }
            }
        }
    }

    @ViewBuilder private func active(_ open: CatalogPricePlan,history: CatalogPricePlanHistory) -> some View {
        let x=open.impact
        LabeledContent("Precio pendiente",value:x.currency+" "+x.newAmount)
        if let date=CatalogFuturePriceInput.instant(x.effectiveAt), let zone=TimeZone(identifier:x.timeZone) {
            Text(date,format:.dateTime.year().month().day().hour().minute().second().timeZone()).environment(\.timeZone,zone)
        }
        Text(verbatim:open.reason)
        if target.item.version != x.expectedVersion || !target.item.effectiveNow {
            Text("El artículo cambió o ya no está vigente. Cancela la programación para revisarlo de nuevo.").foregroundStyle(.orange)
        } else if history.due {
            Button("Aplicar precio ahora…") {
                do { pending=try CatalogPricePlanCommand(target,history:history,action:.activate) }
                catch { plans.explain(error) }
            }.disabled(plans.uncertain != nil)
        } else {
            Text("La fecha aún no había llegado en la última consulta. Actualiza la programación cuando llegue la hora.").font(.footnote)
        }
        TextField("Motivo de cancelación",text:$plans.cancelReason,axis:.vertical)
        Button("Cancelar programación…",role:.destructive) {
            do { pending=try CatalogPricePlanCommand(target,history:history,action:.cancel,reason:plans.cancelReason) }
            catch { plans.explain(error) }
        }.disabled(!CatalogPricePlan.validReason(plans.cancelReason) || plans.uncertain != nil)
    }
}
