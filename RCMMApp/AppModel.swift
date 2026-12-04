import Foundation

@MainActor
final class AppModel {
    let appCoordinator: AppCoordinator
    let settingsDraftStore: SettingsDraftStore
    let applicationDiscoveryCoordinator: ApplicationDiscoveryCoordinator
    let extensionHealthMonitor: ExtensionHealthMonitor
    let extensionCleanupCoordinator: ExtensionCleanupCoordinator
    let windowCoordinator: WindowCoordinator
    let updateCoordinator: UpdateCoordinator
    let appFlowCoordinator: AppFlowCoordinator
    let systemServicesCoordinator: SystemServicesCoordinator

    nonisolated static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["RCMM_TESTING"] == "1"
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    init(forPreview: Bool = AppModel.isRunningTests) {
        self.systemServicesCoordinator = SystemServicesCoordinator(
            service: SystemServicesService(),
            restartFinder: { try PluginKitService.restartFinder() }
        )
        let migrationSucceeded = forPreview || ConfigurationMigrationService().migrateIfNeeded()
        let appCoordinator = AppCoordinator(
            forPreview: forPreview,
            configurationLoadError: migrationSucceeded ? nil : "配置迁移失败，原文件已保留。请检查原配置及目录权限后重新启动。"
        )
        self.appCoordinator = appCoordinator
        self.settingsDraftStore = SettingsDraftStore(coordinator: appCoordinator)
        let applicationDiscoveryCoordinator = ApplicationDiscoveryCoordinator(
            addComposite: { composite in
                appCoordinator.edit { $0.addCompositeCommand(composite) }
            }
        )
        self.applicationDiscoveryCoordinator = applicationDiscoveryCoordinator

        let extensionHealthMonitor = ExtensionHealthMonitor()
        self.extensionHealthMonitor = extensionHealthMonitor
        let extensionCleanupCoordinator = ExtensionCleanupCoordinator(
            onFinished: { extensionHealthMonitor.refresh() }
        )
        self.extensionCleanupCoordinator = extensionCleanupCoordinator
        let windowCoordinator = WindowCoordinator()
        self.windowCoordinator = windowCoordinator
        let updateCoordinator = UpdateCoordinator(
            windowCoordinator: windowCoordinator,
            forPreview: forPreview
        )
        self.updateCoordinator = updateCoordinator
        let onOnboardingCompleted = {
            updateCoordinator.scheduleStartupCheckIfNeeded()
        }
        let appFlowCoordinator: AppFlowCoordinator
        if forPreview {
            appFlowCoordinator = AppFlowCoordinator(
                appCoordinator: appCoordinator,
                applicationDiscovery: applicationDiscoveryCoordinator,
                healthMonitor: extensionHealthMonitor,
                cleanupCoordinator: extensionCleanupCoordinator,
                windowCoordinator: windowCoordinator,
                initialOnboardingCompleted: false,
                persistOnboardingCompleted: { _ in },
                onOnboardingCompleted: onOnboardingCompleted
            )
        } else {
            appFlowCoordinator = AppFlowCoordinator(
                appCoordinator: appCoordinator,
                applicationDiscovery: applicationDiscoveryCoordinator,
                healthMonitor: extensionHealthMonitor,
                cleanupCoordinator: extensionCleanupCoordinator,
                windowCoordinator: windowCoordinator,
                onOnboardingCompleted: onOnboardingCompleted
            )
        }
        self.appFlowCoordinator = appFlowCoordinator

        if !forPreview && migrationSucceeded {
            appFlowCoordinator.start()
        }
    }
}
