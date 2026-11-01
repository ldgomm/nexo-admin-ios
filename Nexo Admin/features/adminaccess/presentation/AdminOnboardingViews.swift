import SwiftUI
import UIKit

private struct AdminOnboardingRepositoryKey: EnvironmentKey {
    static let defaultValue: (any AdminOnboardingRepository)? = nil
}
extension EnvironmentValues {
    var adminOnboardingRepository: (any AdminOnboardingRepository)? {
        get { self[AdminOnboardingRepositoryKey.self] }
        set { self[AdminOnboardingRepositoryKey.self] = newValue }
    }
}

struct AdminInvitationIssueView: View {
    @ObservedObject private var sessionStore: AuthSessionStore
    @StateObject private var model: AdminInvitationIssueViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var copied = false
    @State private var confirmClose = false
    init(repository: any AdminOnboardingRepository, sessionStore: AuthSessionStore, authority: AdminMembershipAuthority) {
        self.sessionStore = sessionStore
        _model = StateObject(wrappedValue: AdminInvitationIssueViewModel(repository: repository, authority: authority,
            currentAuthority: { [weak sessionStore] in sessionStore?.membershipCommandAuthority }))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Organización", value: model.organization)
                    Text("La persona podrá activar una cuenta nueva. Empezará sin roles ni permisos de operación.")
                        .foregroundStyle(.secondary)
                }
                if let receipt = model.receipt {
                    Section("Invitación creada") {
                        Text(model.draft?.email ?? "").privacySensitive()
                        if let expiry = AdminOnboardingContract.date(receipt.expiresAt) {
                            LabeledContent("Vence") { Text(expiry, format: .dateTime.day().month().hour().minute()) }
                        }
                        Button(copied ? "Código copiado" : "Copiar código de activación", systemImage: "doc.on.doc") {
                            copyCode()
                        }.disabled(scenePhase != .active)
                        Text("Comparte el código directamente con la persona invitada. No se envía un correo automáticamente. La copia permanece en el portapapeles local durante cinco minutos para que puedas entregarla.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("Al cerrar esta pantalla, el código dejará de estar disponible aquí. La invitación creada permanece registrada.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Section("Destinatario") {
                        TextField("Correo", text: $model.email)
                            .textContentType(.emailAddress).keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Confirma el correo", text: $model.emailConfirmation)
                            .textContentType(.emailAddress).keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }.disabled(model.draft != nil || model.isBusy || model.invalidated)
                    Section {
                        Button {
                            Task { await model.submit() }
                        } label: {
                            if model.isBusy { ProgressView("Creando invitación…") }
                            else { Text(model.draft == nil ? "Crear invitación" : "Reintentar la misma invitación") }
                        }.disabled(!model.canSubmit)
                    } footer: {
                        if model.draft != nil {
                            Text("Si se perdió la respuesta, reintentar conserva la misma invitación. Al cerrar se pierde el código local; revisa los accesos antes de crear otra.")
                        } else { Text("La invitación vence en 24 horas y admite una sola activación.") }
                    }
                }
                if let message = model.message { Section { Text(message).foregroundStyle(.red) } }
            }
            .navigationTitle("Invitar usuario").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar") {
                    if model.draft != nil { confirmClose = true } else { dismiss() }
                }.disabled(model.isBusy)
            } }
            .confirmationDialog("¿Cerrar la invitación?", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("Cerrar y borrar el código local", role: .destructive) { dismiss() }
                Button("Seguir aquí", role: .cancel) { }
            } message: { Text("Esto no cancela una invitación que el servidor ya haya creado.") }
        }
        .interactiveDismissDisabled(model.isBusy || model.draft != nil)
        .privacySensitive()
        .redacted(reason: scenePhase == .active ? [] : .placeholder)
        .onChange(of: sessionStore.membershipCommandAuthority) { _, _ in
            if !model.contextIsCurrent { model.invalidate(); dismiss() }
        }
        .onDisappear { model.invalidate() }
    }
    private func copyCode() {
        guard let code = try? model.activationCode() else { model.invalidate(); return }
        UIPasteboard.general.setItems([["public.utf8-plain-text": code]],
                                     options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
        copied = true
    }

}

struct AdminInvitationActivationView: View {
    @StateObject private var model: AdminInvitationActivationViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    init(repository: any AdminOnboardingRepository) {
        _model = StateObject(wrappedValue: AdminInvitationActivationViewModel(repository: repository))
    }
    var body: some View {
        NavigationStack {
            Form {
                if model.succeeded {
                    Section {
                        Label("Cuenta activada", systemImage: "checkmark.circle")
                        Text("Ya puedes iniciar sesión con tu correo y contraseña. Tu cuenta empieza sin roles ni permisos de operación.")
                        Button("Volver a iniciar sesión") { dismiss() }
                    }
                } else {
                    Section {
                        SecureField("Código de activación", text: $model.code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if let recipient = model.recipient { LabeledContent("Correo de la invitación", value: recipient) }
                    } header: { Text("Invitación") } footer: { Text("Pega el código que te entregó quien administra tu organización.") }
                    Section {
                        SecureField("Nueva contraseña", text: $model.password).textContentType(.newPassword)
                        SecureField("Confirma la contraseña", text: $model.confirmation).textContentType(.newPassword)
                    } header: { Text("Tu contraseña") } footer: { Text("Usa entre 15 y 128 caracteres. La contraseña no se guarda en el dispositivo.") }
                    Section {
                        Button { Task { await model.submit() } } label: {
                            if model.isBusy { ProgressView("Activando cuenta…") }
                            else { Text("Activar cuenta") }
                        }.disabled(!model.canSubmit)
                    }
                    if let message = model.message {
                        Section {
                            Text(message).foregroundStyle(.red)
                            if model.attempted {
                                Text("Si se perdió la respuesta después de activar, prueba a iniciar sesión con la contraseña que acabas de elegir. Un código utilizado no puede cambiarla.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button("Volver a iniciar sesión") { dismiss() }
                            }
                        }
                    }
                }
            }
            .disabled(model.isBusy)
            .navigationTitle("Activar cuenta").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() }.disabled(model.isBusy) } }
        }
        .interactiveDismissDisabled(model.isBusy)
        .privacySensitive()
        .redacted(reason: scenePhase == .active ? [] : .placeholder)
        .onDisappear { model.invalidate() }
    }
}
