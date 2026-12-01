//
//  RootView.swift
//  Nexo Admin
//
//  Created by José Ruiz on 2/6/26.
//

import Combine
import Foundation
import SwiftUI

struct RootView: View {
    @ObservedObject var container: AppContainer
    @ObservedObject private var sessionStore: AuthSessionStore

    init(container: AppContainer) {
        self.container = container
        self._sessionStore = ObservedObject(wrappedValue: container.sessionStore)
    }

    var body: some View {
        Group {
            switch sessionStore.phase {
            case .restoring:
                LaunchLoadingView()

            case .unauthenticated:
                LoginView(
                    viewModel: LoginViewModel(authCoordinator: container.authCoordinator)
                )

            case .needsPasswordChange:
                MandatoryPasswordChangePlaceholderView(
                    onLogout: { Task { await container.authCoordinator.logout() } }
                )

            case .needsOrganization:
                OrganizationSelectorView(
                    viewModel: OrganizationSelectorViewModel(
                        sessionStore: sessionStore,
                        authCoordinator: container.authCoordinator
                    )
                )

            case .authenticated:
                AdminShellView(
                    sessionStore: container.sessionStore,
                    dashboardRepository: container.dashboardRepository,
                    adminAccessRepository: container.adminAccessRepository,
                    adminBusinessRepository: container.adminBusinessRepository,
                    adminProfileCapabilityRepository: container.adminProfileCapabilityRepository,
                    adminCatalogRepository: container.adminCatalogRepository,
                    adminInventoryRepository: container.adminInventoryRepository,
                    adminProcurementRepository: container.adminProcurementRepository,
                    adminTaxSriRepository: container.adminTaxSriRepository,
                    adminElectronicDocumentRepository: container.adminElectronicDocumentRepository,
                    adminOperationsRepository: container.adminOperationsRepository,
                    adminFoundationRepository: container.adminFoundationRepository,
                    adminPublicProjectionRepository: container.adminPublicProjectionRepository,
                    adminSupportRepository: container.adminSupportRepository,
                    adminRoleTemplateRepository: container.adminRoleTemplateRepository,
                    adminBusinessPackagesRepository: container.adminBusinessPackagesRepository,
                    adminVerticalsRepository: container.adminVerticalsRepository,
                    adminFinanceControlRepository: container.adminFinanceControlRepository,
                    adminAccountingControlRepository: container.adminAccountingControlRepository,
                    onChangeOrganization: {
                        Task { await container.authCoordinator.requestOrganizationSelection() }
                    },
                    onRefreshContext: {
                        Task { await container.authCoordinator.refreshActiveOrganizationContext() }
                    },
                    onLogout: {
                        Task { await container.authCoordinator.logout() }
                    }
                )

            case .failed(let message):
                SessionFailureView(
                    message: message,
                    retry: { Task { await container.authCoordinator.restoreSession() } },
                    logout: { Task { await container.authCoordinator.logout() } }
                )
            }
        }
        .environment(\.adminCustomerDirectory, AdminCustomerDirectoryClient(apiClient: container.apiClient))
        .environment(\.adminOnboardingRepository, container.adminOnboardingRepository)
        .environment(\.adminCatalogPriceRepository, container.adminCatalogPriceRepository)
        .environment(\.adminCatalogAdoptionRepository, container.adminCatalogAdoptionRepository)
        .environment(\.adminCatalogPublicationRepository, container.adminCatalogPublicationRepository)
        .environment(\.adminCatalogArchiveRepository, container.adminCatalogArchiveRepository)
        .environment(\.adminCatalogCategoryRepository, container.adminCatalogCategoryRepository)
        .environment(\.adminCatalogQuantityRepository, container.adminCatalogQuantityRepository)
        .environment(\.adminCatalogClassificationRepository, container.adminCatalogClassificationRepository)
        .environment(\.adminCatalogControlRepository, container.adminCatalogControlRepository)
        .environment(\.adminFoundationControlRepository, container.adminFoundationControlRepository)
        .environment(\.adminFoundationConfigurationRepository, container.adminFoundationConfigurationRepository)
        .environment(\.adminRoleGrantRepository, container.adminRoleGrantRepository)
        .animation(.snappy, value: sessionStore.phase)
        .onReceive(NotificationCenter.default.publisher(for: .nexoAdminSessionInvalidated)) { _ in
            sessionStore.clearLocalSession()
        }
    }
}

private struct LaunchLoadingView: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Preparando Nexo Admin…")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SessionFailureView: View {
    let message: String
    let retry: () -> Void
    let logout: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.orange)

            Text("No se pudo restaurar la sesión")
                .font(.title2.bold())

            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            HPrimaryButton(title: "Reintentar", action: retry)

            Button("Cerrar sesión local", action: logout)
                .buttonStyle(.plain)
                .foregroundStyle(.red)
        }
        .padding(28)
    }
}

private struct MandatoryPasswordChangePlaceholderView: View {
    let onLogout: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "lock.rotation")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.orange)

            Text("Cambio de contraseña requerido")
                .font(.title.bold())

            Text("El backend indicó que esta credencial debe cambiar su contraseña antes de continuar. El flujo completo entra en el siguiente corte del módulo Auth.")
                .foregroundStyle(.secondary)

            HPrimaryButton(title: "Cerrar sesión", action: onLogout)
        }
        .padding(28)
    }
}
