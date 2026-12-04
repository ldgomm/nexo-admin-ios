import SwiftUI

struct AdminWarehouseHandlingView: View {
    @ObservedObject var inventory: AdminInventoryViewModel
    let selection: WarehouseDefaultSelection
    let client: AdminWarehouseHandlingClient
    let origin: APICommandContext
    @StateObject private var model = AdminWarehouseHandlingModel()
    @State private var search = ""
    @State private var members: [WarehouseHandlingMember] = []
    @State private var membersError = false
    @State private var loading = true
    @State private var picked: WarehouseHandlingMember?
    @State private var operation = WarehouseOperation.pick
    @State private var change = WarehouseHandlingChange.grant
    @State private var confirm = false
    @State private var refreshID = UUID()
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    private var authorized: Bool {
        scene == .active && inventory.selectedBranchId == selection.branchId && inventory.warehouseRegistration != nil &&
            (try? client.context()) == origin
    }

    private func loadMembers() async {
        picked=nil
        members=[]; membersError=false; loading=true
        guard authorized else { return }
        do {
            if !search.isEmpty { try await Task.sleep(nanoseconds:250_000_000) }
            let result=try await client.members(search:search,origin:origin)
            guard !Task.isCancelled, authorized else { return }
            members=result; loading=false
        } catch {
            guard !Task.isCancelled, authorized else { return }
            membersError=true; loading=false
        }
    }

    var body: some View {
        Form {
            if authorized {
                if let receipt=model.receipt {
                    Section("Cambio registrado") {
                        Text(receipt.change == .grant ? "Permiso otorgado." : "Permiso retirado.")
                        LabeledContent("Colaborador",value:receipt.userRef)
                        LabeledContent("Operación",value:receipt.operation.title)
                        Button("Listo") { dismiss() }
                    }
                } else if let review=model.review {
                    Section("Revisión") {
                        LabeledContent("Bodega",value:review.warehouseName + " · " + review.warehouseCode)
                        LabeledContent("Colaborador",value:review.userRef)
                        LabeledContent("Acción",value:review.change.title + " · " + review.operation.title)
                        Text(review.explanation)
                        if review.scheduled > 0 { Text("Asignaciones futuras que conservan su fecha de inicio: \(review.scheduled).") }
                        if review.reason == .ready {
                            if review.change == .revoke { LabeledContent("Asignaciones que se cerrarán",value:String(review.active)) }
                            Button(model.uncertain ? "Reintentar la confirmación original" : "Confirmar cambio") { confirm=true }
                        }
                        if !model.uncertain { Button("Volver a elegir") { model.editReview() } }
                    }
                } else {
                    Section("Colaborador") {
                        TextField("Buscar en el equipo",text:$search).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if loading { ProgressView("Buscando colaboradores…") }
                        else if membersError {
                            Text("No se pudo consultar el equipo.")
                            Button("Reintentar") { refreshID=UUID() }
                        } else {
                            Picker("Cuenta",selection:$picked) {
                                Text("Seleccionar").tag(nil as WarehouseHandlingMember?)
                                ForEach(members,id:\.membershipId) { member in
                                    Text(member.displayName + " · " + member.id).tag(Optional(member))
                                }
                            }
                            if members.isEmpty { Text("No se encontraron colaboradores.") }
                            if members.count == 50 { Text("Afina la búsqueda para ver más colaboradores.") }
                        }
                    }
                    Section {
                        Picker("Operación",selection:$operation) {
                            ForEach(WarehouseOperation.allCases.filter { $0 != .transportCost },id:\.self) { op in Text(op.title).tag(op) }
                        }
                        Picker("Acción",selection:$change) {
                            Text("Otorgar").tag(WarehouseHandlingChange.grant)
                            Text("Retirar").tag(WarehouseHandlingChange.revoke)
                        }
                        if let picked {
                            Button("Revisar cambio") {
                                let draft=WarehouseHandlingDraft(branchId:selection.branchId,warehouseId:selection.warehouseId,
                                    membershipId:picked.membershipId,userRef:picked.id,operation:operation,change:change)
                                Task { await model.propose(draft,client:client,origin:origin) }
                            }
                        }
                    } header: { Text("Permiso para toda la bodega") } footer: { Text("La consulta de ubicaciones también requiere acceso al inventario de la sucursal.") }
                }
                if let message=model.message { Text(message) }
                if model.busy { ProgressView() }
            }
        }
        .disabled(model.busy)
        .navigationTitle("Permisos de bodega")
        .privacySensitive()
        .task(id:authorized) {
            if authorized { _=model.load(branch:selection.branchId,client:client.apiClient,origin:origin) }
            else { confirm=false }
        }
        .task(id:[search,String(authorized),refreshID.uuidString]) { await loadMembers() }
        .confirmationDialog("Confirmar el cambio de permiso",isPresented:$confirm) {
            if let review=model.review, authorized {
                Button(review.change.title + " permiso", role: review.change == .revoke ? .destructive : nil) {
                    Task { await model.confirm(client:client,origin:origin) }
                }
            }
            Button("Cancelar",role:.cancel) {}
        } message: {
            if let review=model.review { Text(review.userRef + " · " + review.operation.title + " · " + review.warehouseName) }
        }
    }
}
