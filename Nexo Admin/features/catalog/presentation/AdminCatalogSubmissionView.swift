import SwiftUI
import Combine

@MainActor
struct AdminCatalogSubmissionAction: View {
    let repository: any AdminCatalogSubmissionRepository
    let organization: String
    let item: AdminCatalogControlItem
    let reload: () -> Void
    @Environment(\.scenePhase) private var scene
    @State private var allowed: Bool?
    @State private var failed = false
    @State private var presented = false
    @State private var request = UUID()

    var body: some View {
        Group {
            if allowed == true {
                Button {
                    presented = true
                } label: {
                    Label("Solicitar revisión externa", systemImage: "paperplane")
                }
            } else if failed {
                Button("Volver a comprobar el permiso de envío") { request = UUID() }
            } else if allowed == false {
                LabeledContent("Revisión externa", value: "Solo consulta")
            } else {
                ProgressView("Comprobando acceso…")
            }
        }
        .task(id: request) {
            let ticket = request
            failed = false
            allowed = nil
            do {
                let canSubmit = try await repository.submissionAccess(organizationId: organization)
                guard ticket == request, !Task.isCancelled else { return }
                allowed = canSubmit
            } catch {
                guard ticket == request, !Task.isCancelled else { return }
                failed = true
            }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active && !presented { request = UUID() }
        }
        .sheet(isPresented: $presented, onDismiss: { request = UUID(); reload() }) {
            AdminCatalogSubmissionView(repository: repository, organizationId: organization, item: item)
        }
    }
}

@MainActor
struct AdminCatalogSubmissionView: View {
    let organizationId: String
    let item: AdminCatalogControlItem
    @StateObject private var model: AdminCatalogSubmissionViewModel
    @State private var reason = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene

    init(repository: any AdminCatalogSubmissionRepository, organizationId: String, item: AdminCatalogControlItem) {
        self.organizationId = organizationId
        self.item = item
        _model = StateObject(wrappedValue: AdminCatalogSubmissionViewModel(repository: repository))
    }

    private var explanation: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(item.name, systemImage: "shippingbox")
                        .font(.headline)
                    LabeledContent("Precio", value: item.priceText)
                    LabeledContent("Sucursal", value: item.branchName ?? "Todas las de la actividad")
                } footer: {
                    Text("El producto seguirá disponible para ventas y permanecerá oculto al público mientras se revisa.")
                }

                if model.phase == .editing || model.phase == .preparing {
                    Section {
                        TextField("Motivo de la solicitud", text: $reason, axis: .vertical)
                            .lineLimit(2...5)
                        Button("Revisar solicitud") {
                            Task { await model.prepare(organization: organizationId, item: item, reason: explanation) }
                        }.disabled(model.busy || !AdminCatalogPriceWire.reason(explanation))
                    } header: {
                        Text("Motivo para el equipo de revisión")
                    } footer: {
                        Text("Escribe de 3 a 2048 caracteres en una sola línea. Omite datos personales.")
                    }
                    .disabled(model.busy)
                }
                if let preview = model.preview, model.phase != .receipt {
                    Section("Antes de enviar") {
                        LabeledContent("Visibilidad actual", value: "Privado")
                        LabeledContent("Después del envío", value: "Pendiente de revisión")
                        LabeledContent("Versión revisada", value: String(preview.candidate.expectedVersion))
                        Text(preview.candidate.reason)
                        if model.phase == .review {
                            Button("Enviar a revisión externa") { confirm() }
                                .buttonStyle(.borderedProminent)
                            Button("Editar motivo") { model.edit() }
                        } else if model.phase == .uncertain {
                            Button("Comprobar el mismo envío") { confirm() }
                        }
                    }.disabled(model.busy)
                }
                if let receipt = model.receipt {
                    Section {
                        Label("Solicitud recibida", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Puedes seguir su estado en Pendientes de publicación externa.")
                        LabeledContent("Versión", value: String(receipt.version))
                        Text(receipt.commandId).font(.caption.monospaced()).textSelection(.enabled)
                        Button("Volver al producto") { dismiss() }
                    }
                }
                if model.busy {
                    ProgressView(model.phase == .preparing ? "Preparando solicitud…" : "Confirmando envío…")
                }
                if let message = model.message { Text(message).foregroundStyle(.secondary) }
                if model.phase == .blocked { Button("Actualizar producto") { dismiss() } }
            }
            .navigationTitle("Revisión externa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(model.phase == .uncertain ? "Cerrar y actualizar" : "Cerrar") { dismiss() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
        .task { model.restore(organization: organizationId, item: item) }
        .onChange(of: scene) { _, phase in
            if phase == .active { model.checkContext(organization: organizationId, item: item) }
        }
    }

    private func confirm() {
        Task { await model.confirm(organization: organizationId, item: item) }
    }
}

@MainActor final class AdminCatalogSubmissionAttempts {
    struct Attempt { let preview:AdminCatalogSubmissionPreview;let key:String }
    static let shared=AdminCatalogSubmissionAttempts()
    var values:[String:Attempt]=[:]
}
@MainActor final class AdminCatalogSubmissionViewModel:ObservableObject {
    enum Phase:Equatable { case editing,preparing,review,confirming,uncertain,receipt,blocked }
    @Published private(set) var phase:Phase = .editing
    @Published private(set) var preview:AdminCatalogSubmissionPreview?
    @Published private(set) var receipt:AdminCatalogSubmissionReceipt?
    @Published private(set) var message:String?
    private(set) var key:String?
    private let repository:any AdminCatalogSubmissionRepository
    private let attempts:AdminCatalogSubmissionAttempts
    private var frozen:String?
    private var generation=0
    init(repository:any AdminCatalogSubmissionRepository,attempts:AdminCatalogSubmissionAttempts? = nil) { self.repository=repository;self.attempts=attempts ?? .shared }
    var busy:Bool { phase == .preparing || phase == .confirming }
    private func storageKey(_ context:String,_ item:String)->String { context+"|"+item }
    func restore(organization:String,item:AdminCatalogControlItem) {
        guard phase == .editing else { return }
        do {
            let context=try repository.submissionContext(organizationId:organization)
            if let pending=attempts.values[storageKey(context,item.id)] {
                frozen=context;preview=pending.preview;key=pending.key;phase = .uncertain;message="Hay una confirmación sin verificar. Comprueba su resultado antes de preparar otro cambio."
            }
        } catch { block(error) }
    }
    func prepare(organization:String,item:AdminCatalogControlItem,reason:String) async {
        guard phase == .editing else { return }
        restore(organization:organization,item:item);guard phase == .editing else { return }
        generation+=1;let request=generation;phase = .preparing;message=nil
        do {
            guard AdminCatalogSubmissionWire.canReview(item) else { throw AdminCatalogSubmissionError.invalidProposal }
            let proposal=AdminCatalogSubmissionProposal(expectedVersion:item.version,reason:reason.trimmingCharacters(in:.whitespacesAndNewlines))
            try proposal.validate();let context=try repository.submissionContext(organizationId:organization)
            guard try await repository.submissionAccess(organizationId:organization) else { throw AdminCatalogSubmissionError.rejected(403) }
            guard try repository.submissionContext(organizationId:organization)==context, !Task.isCancelled else { throw AdminCatalogSubmissionError.contextChanged }
            let value=try await repository.preview(organizationId:organization,item:item,proposal:proposal)
            guard request==generation else { return }
            guard try repository.submissionContext(organizationId:organization)==context,!Task.isCancelled else { throw AdminCatalogSubmissionError.contextChanged }
            try value.validate(organization:organization,item:item,proposal:proposal)
            frozen=context;preview=value;key=UUID().uuidString.lowercased();phase = .review
        } catch {
            guard request==generation else { return }
            preview=nil;key=nil;frozen=nil
            if case AdminCatalogSubmissionError.contextChanged=error { block(error) }
            else { phase = .editing;message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogSubmissionError.unavailable.errorDescription }
        }
    }
    func edit() { guard phase == .review else { return };generation+=1;preview=nil;key=nil;frozen=nil;message=nil;phase = .editing }
    func confirm(organization:String,item:AdminCatalogControlItem) async {
        guard phase == .review || phase == .uncertain,let preview,let key,let frozen else { return }
        let retry=phase == .uncertain
        if !retry && (AdminCatalogControlWire.timestamp(preview.expiresAt).map { $0<=Date() } ?? true) {
            edit();message="La vista previa venció. Prepara una nueva revisión.";return
        }
        generation+=1;let request=generation;phase = .confirming;message=nil
        do {
            guard preview.candidate.itemId==item.id,try repository.submissionContext(organizationId:organization)==frozen else { throw AdminCatalogSubmissionError.contextChanged }
            attempts.values[storageKey(frozen,item.id)] = .init(preview:preview,key:key)
            let value=try await repository.confirm(organizationId:organization,itemId:item.id,preview:preview,key:key)
            guard request==generation else { return }
            guard try repository.submissionContext(organizationId:organization)==frozen,!Task.isCancelled else { throw AdminCatalogSubmissionError.contextChanged }
            try value.validate(organization:organization,preview:preview,key:key)
            attempts.values.removeValue(forKey:storageKey(frozen,item.id));receipt=value;phase = .receipt
        } catch {
            guard request==generation else { return }
            if case AdminCatalogSubmissionError.contextChanged=error {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error)
            } else if let known=error as? AdminCatalogSubmissionError,known.knownRejection {
                attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(known)
            } else {
                phase = .uncertain;message="No se pudo verificar la confirmación. Comprueba el resultado con el mismo intento."
            }
        }
    }
    func checkContext(organization:String,item:AdminCatalogControlItem) {
        guard let frozen else { return }
        do { guard try repository.submissionContext(organizationId:organization)==frozen else { throw AdminCatalogSubmissionError.contextChanged } }
        catch { attempts.values.removeValue(forKey:storageKey(frozen,item.id));block(error) }
    }
    private func block(_ error:Error) {
        generation+=1;preview=nil;receipt=nil;key=nil;frozen=nil;phase = .blocked
        message=(error as? LocalizedError)?.errorDescription ?? AdminCatalogSubmissionError.contextChanged.errorDescription
    }
}
