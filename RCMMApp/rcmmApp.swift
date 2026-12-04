import SwiftUI
import RCMMShared

@main
struct rcmmApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverContainerView()
                .environment(appModel.appCoordinator)
                .environment(appModel.appCoordinator.configStore)
                .alert("配置读写失败", isPresented: Binding(
                    get: { appModel.appCoordinator.configStore.configurationError != nil },
                    set: { if !$0 { appModel.appCoordinator.configStore.configurationError = nil } }
                )) {
                    Button("好", role: .cancel) { appModel.appCoordinator.configStore.configurationError = nil }
                } message: {
                    Text(appModel.appCoordinator.configStore.configurationError ?? "")
                }
                .environment(appModel.extensionHealthMonitor)
                .environment(appModel.appFlowCoordinator)
        } label: {
            MenuBarStatusIcon(status: appModel.extensionHealthMonitor.extensionStatus)
        }
        .menuBarExtraStyle(.window)
        Settings {
            SettingsView()
                .environment(appModel.settingsDraftStore)
                .environment(appModel.appCoordinator)
                .environment(appModel.appCoordinator.configStore)
                .alert("配置读写失败", isPresented: Binding(
                    get: { appModel.appCoordinator.configStore.configurationError != nil },
                    set: { if !$0 { appModel.appCoordinator.configStore.configurationError = nil } }
                )) {
                    Button("好", role: .cancel) { appModel.appCoordinator.configStore.configurationError = nil }
                } message: {
                    Text(appModel.appCoordinator.configStore.configurationError ?? "")
                }
                .environment(appModel.updateCoordinator)
                .environment(appModel.extensionHealthMonitor)
                .environment(appModel.appFlowCoordinator)
                .environment(appModel.applicationDiscoveryCoordinator)
                .environment(appModel.systemServicesCoordinator)
                .onDisappear {
                    ActivationPolicyManager.hideToMenuBar()
                }
        }
    }
}
