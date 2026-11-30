//
//  AppContainer.swift
//  Nexo Admin
//
//  Created by José Ruiz on 2/6/26.
//

import Combine

@MainActor
class AppContainer: ObservableObject {
    let environment: AppEnvironment

    let tokenStore: AuthTokenStorage
    let organizationSelectionStore: OrganizationSelectionStoring
    let apiClient: APIClient
    let authRepository: any AuthRepository
    let dashboardRepository: any DashboardRepository
    let adminAccessRepository: any AdminAccessRepository
    let adminOnboardingRepository: any AdminOnboardingRepository
    let adminRoleGrantRepository: any AdminRoleGrantRepository
    let adminBusinessRepository: any AdminBusinessRepository
    let adminProfileCapabilityRepository: any AdminProfileCapabilityRepository
    let adminCatalogPublicationRepository: any AdminCatalogPublicationRepository
    let adminCatalogArchiveRepository: any AdminCatalogArchiveRepository
    let adminCatalogCategoryRepository: any AdminCatalogCategoryRepository
    let adminCatalogQuantityRepository: any AdminCatalogQuantityRepository
    let adminCatalogClassificationRepository: any AdminCatalogClassificationRepository
    let adminCatalogAdoptionRepository: any AdminCatalogAdoptionRepository
    let adminCatalogPriceRepository: any AdminCatalogPriceRepository
    let adminCatalogControlRepository: any AdminCatalogControlRepository
    let adminCatalogRepository: any AdminCatalogRepository
    let adminInventoryRepository: any AdminInventoryRepository
    let adminProcurementRepository: any AdminProcurementRepository
    let adminTaxSriRepository: any AdminTaxSriRepository
    let adminElectronicDocumentRepository: any AdminElectronicDocumentRepository
    let adminOperationsRepository: any AdminOperationsRepository
    let adminFoundationConfigurationRepository: any AdminFoundationConfigurationRepository
    let adminFoundationControlRepository: any AdminFoundationControlRepository
    let adminFoundationRepository: any AdminFoundationRepository
    let adminPublicProjectionRepository: any AdminPublicProjectionRepository
    let adminSupportRepository: any AdminSupportRepository
    let adminRoleTemplateRepository: any AdminRoleTemplateRepository
    let adminBusinessPackagesRepository: any AdminBusinessPackagesRepository
    let adminVerticalsRepository: any AdminVerticalsRepository
    let adminFinanceControlRepository: any AdminFinanceControlRepository
    let adminAccountingControlRepository: any AdminAccountingControlRepository

    @Published var sessionStore: AuthSessionStore
    let authCoordinator: AuthSessionCoordinator

    private init(
        environment: AppEnvironment,
        tokenStore: AuthTokenStorage,
        organizationSelectionStore: OrganizationSelectionStoring,
        apiClient: APIClient,
        authRepository: any AuthRepository,
        dashboardRepository: any DashboardRepository,
        adminAccessRepository: any AdminAccessRepository,
        adminBusinessRepository: any AdminBusinessRepository,
        adminProfileCapabilityRepository: any AdminProfileCapabilityRepository,
        adminCatalogRepository: any AdminCatalogRepository,
        adminInventoryRepository: any AdminInventoryRepository,
        adminProcurementRepository: any AdminProcurementRepository,
        adminTaxSriRepository: any AdminTaxSriRepository,
        adminElectronicDocumentRepository: any AdminElectronicDocumentRepository,
        adminOperationsRepository: any AdminOperationsRepository,
        adminFoundationRepository: any AdminFoundationRepository,
        adminPublicProjectionRepository: any AdminPublicProjectionRepository,
        adminSupportRepository: any AdminSupportRepository,
        adminRoleTemplateRepository: any AdminRoleTemplateRepository,
        adminBusinessPackagesRepository: any AdminBusinessPackagesRepository,
        adminVerticalsRepository: any AdminVerticalsRepository,
        adminFinanceControlRepository: any AdminFinanceControlRepository,
        adminAccountingControlRepository: any AdminAccountingControlRepository,
        sessionStore: AuthSessionStore,
        authCoordinator: AuthSessionCoordinator
    ) {
        self.environment = environment
        self.tokenStore = tokenStore
        self.organizationSelectionStore = organizationSelectionStore
        self.apiClient = apiClient
        self.adminOnboardingRepository = RemoteAdminOnboardingRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminFoundationConfigurationRepository = RemoteAdminFoundationConfigurationRepository(baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminFoundationControlRepository = RemoteAdminFoundationControlRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminRoleGrantRepository = RemoteAdminRoleGrantRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.authRepository = authRepository
        self.dashboardRepository = dashboardRepository
        self.adminAccessRepository = adminAccessRepository
        self.adminBusinessRepository = adminBusinessRepository
        self.adminProfileCapabilityRepository = adminProfileCapabilityRepository
        self.adminCatalogPriceRepository = RemoteAdminCatalogPriceRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogAdoptionRepository = RemoteAdminCatalogAdoptionRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogPublicationRepository = RemoteAdminCatalogPublicationRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogArchiveRepository = RemoteAdminCatalogArchiveRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogCategoryRepository = RemoteAdminCatalogCategoryRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogQuantityRepository = RemoteAdminCatalogQuantityRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogClassificationRepository = RemoteAdminCatalogClassificationRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogControlRepository = RemoteAdminCatalogControlRepository(
            baseURL: environment.baseURL, tokenStore: tokenStore, organizationStore: organizationSelectionStore)
        self.adminCatalogRepository = adminCatalogRepository
        self.adminInventoryRepository = adminInventoryRepository
        self.adminProcurementRepository = adminProcurementRepository
        self.adminTaxSriRepository = adminTaxSriRepository
        self.adminElectronicDocumentRepository = adminElectronicDocumentRepository
        self.adminOperationsRepository = adminOperationsRepository
        self.adminFoundationRepository = adminFoundationRepository
        self.adminPublicProjectionRepository = adminPublicProjectionRepository
        self.adminSupportRepository = adminSupportRepository
        self.adminRoleTemplateRepository = adminRoleTemplateRepository
        self.adminBusinessPackagesRepository = adminBusinessPackagesRepository
        self.adminVerticalsRepository = adminVerticalsRepository
        self.adminFinanceControlRepository = adminFinanceControlRepository
        self.adminAccountingControlRepository = adminAccountingControlRepository
        self.sessionStore = sessionStore
        self.authCoordinator = authCoordinator
    }

    static func live(environment: AppEnvironment = .debug) -> AppContainer {
        let keychain = KeychainStore(service: "com.nexo.admin.ios")
        let tokenStore = KeychainAuthTokenStore(keychain: keychain)
        let organizationStore = UserDefaultsOrganizationSelectionStore()
        let deviceIdentityStore = KeychainDeviceIdentityStore(keychain: keychain)
        let buildInfo = BuildInfo.current()
        let deviceInfoProvider = DefaultDeviceInfoProvider(
            buildInfo: buildInfo,
            deviceIdentityStore: deviceIdentityStore
        )

        let refreshCoordinator = TokenRefreshCoordinator(
            environment: environment,
            tokenStore: tokenStore
        )

        let client = DefaultAPIClient(
            environment: environment,
            tokenStore: tokenStore,
            organizationSelectionStore: organizationStore,
            tokenRefreshCoordinator: refreshCoordinator,
            deviceInfoProvider: deviceInfoProvider
        )

        let authAPI = RemoteAuthAPI(apiClient: client)
        let authRepository = RemoteAuthRepository(authAPI: authAPI)

        let dashboardAPI = RemoteDashboardAPI(apiClient: client)
        let dashboardRepository = RemoteDashboardRepository(api: dashboardAPI)

        let adminAccessAPI = RemoteAdminAccessAPI(apiClient: client)
        let adminAccessRepository = RemoteAdminAccessRepository(api: adminAccessAPI)

        let adminBusinessAPI = RemoteAdminBusinessAPI(apiClient: client)
        let adminBusinessRepository = RemoteAdminBusinessRepository(api: adminBusinessAPI)

        let adminProfileCapabilityAPI = RemoteAdminProfileCapabilityAPI(apiClient: client)
        let adminProfileCapabilityRepository = RemoteAdminProfileCapabilityRepository(
            api: adminProfileCapabilityAPI
        )

        let adminCatalogAPI = RemoteAdminCatalogAPI(apiClient: client)
        let adminCatalogRepository = RemoteAdminCatalogRepository(api: adminCatalogAPI)

        let adminInventoryAPI = RemoteAdminInventoryAPI(apiClient: client)
        let adminInventoryRepository = RemoteAdminInventoryRepository(api: adminInventoryAPI)

        let adminProcurementAPI = RemoteAdminProcurementAPI(apiClient: client)
        let adminProcurementRepository = RemoteAdminProcurementRepository(api: adminProcurementAPI)

        let adminTaxSriAPI = RemoteAdminTaxSriAPI(apiClient: client)
        let adminTaxSriRepository = RemoteAdminTaxSriRepository(api: adminTaxSriAPI)

        let adminElectronicDocumentAPI = RemoteAdminElectronicDocumentAPI(apiClient: client)
        let adminElectronicDocumentRepository = RemoteAdminElectronicDocumentRepository(api: adminElectronicDocumentAPI)

        let adminOperationsAPI = RemoteAdminOperationsAPI(apiClient: client)
        let adminOperationsRepository = RemoteAdminOperationsRepository(api: adminOperationsAPI)

        let adminFoundationAPI = RemoteAdminFoundationAPI(apiClient: client)
        let adminFoundationRepository = AdminFoundationRemoteRepository(api: adminFoundationAPI)

        let publicProjectionAPI = RemoteAdminPublicProjectionAPI(apiClient: client)
        let publicProjectionRepository = RemoteAdminPublicProjectionRepository(api: publicProjectionAPI)

        let supportAPI = RemoteAdminSupportAPI(apiClient: client)
        let supportRepository = RemoteAdminSupportRepository(api: supportAPI)

        let roleTemplateRepository = RemoteAdminRoleTemplateRepository(apiClient: client)
        let businessPackagesRepository = RemoteAdminBusinessPackagesRepository(apiClient: client)
        let verticalsAPI = RemoteAdminVerticalsAPI(apiClient: client)
        let verticalsRepository = RemoteAdminVerticalsRepository(api: verticalsAPI)
        let financeControlRepository = AdminFinanceControlAPIRepository(apiClient: client)
        let accountingControlRepository = AdminAccountingControlAPIRepository(apiClient: client)

        let sessionStore = AuthSessionStore(
            tokenStore: tokenStore,
            organizationSelectionStore: organizationStore
        )
        let coordinator = AuthSessionCoordinator(
            repository: authRepository,
            sessionStore: sessionStore,
            tokenStore: tokenStore,
            organizationSelectionStore: organizationStore
        )

        return AppContainer(
            environment: environment,
            tokenStore: tokenStore,
            organizationSelectionStore: organizationStore,
            apiClient: client,
            authRepository: authRepository,
            dashboardRepository: dashboardRepository,
            adminAccessRepository: adminAccessRepository,
            adminBusinessRepository: adminBusinessRepository,
            adminProfileCapabilityRepository: adminProfileCapabilityRepository,
            adminCatalogRepository: adminCatalogRepository,
            adminInventoryRepository: adminInventoryRepository,
            adminProcurementRepository: adminProcurementRepository,
            adminTaxSriRepository: adminTaxSriRepository,
            adminElectronicDocumentRepository: adminElectronicDocumentRepository,
            adminOperationsRepository: adminOperationsRepository,
            adminFoundationRepository: adminFoundationRepository,
            adminPublicProjectionRepository: publicProjectionRepository,
            adminSupportRepository: supportRepository,
            adminRoleTemplateRepository: roleTemplateRepository,
            adminBusinessPackagesRepository: businessPackagesRepository,
            adminVerticalsRepository: verticalsRepository,
            adminFinanceControlRepository: financeControlRepository,
            adminAccountingControlRepository: accountingControlRepository,
            sessionStore: sessionStore,
            authCoordinator: coordinator
        )
    }
}
