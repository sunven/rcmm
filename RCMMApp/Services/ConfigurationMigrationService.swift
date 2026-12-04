import Foundation
import os.log
import RCMMShared

/// 从旧 App Group 容器迁移配置到新的 Application Scripts 位置。
///
/// 旧版本把共享配置写在 App Group 容器（`~/Library/Group Containers/group.com.sunven.rcmm/`），
/// 但在无付费开发者账号、无 Team ID 前缀、无内嵌 provisioning profile 的情况下，该容器
/// 会触发 macOS 的 App Data（TCC）门禁，任何 App 弹文件选择器都会让 FinderSync 扩展
/// 初始化时反复弹授权提示。
///
/// 新版改为双通道：配置下行走 Application Scripts（扩展只读、App 读写、无 TCC），
/// 错误上行走扩展沙盒容器（两者都可写、无 TCC）。
/// 配置和迁移完成标志在同一事务中写入，失败时保留源文件并允许重试。
final class ConfigurationMigrationService {
    private let logger = Logger(subsystem: "com.sunven.rcmm", category: "migration")
    private let destination: SharedPreferencesStore
    private let legacyURL: () -> URL?

    init(
        fileManager: FileManager = .default,
        destination: SharedPreferencesStore = SharedPreferencesStore(),
        legacyURL: (() -> URL?)? = nil
    ) {
        self.destination = destination
        self.legacyURL = legacyURL ?? {
            SharedPreferencesStore.legacyAppGroupPreferencesURL(fileManager: fileManager)
        }
    }

    @discardableResult
    func migrateIfNeeded() -> Bool {
        do {
            guard try destination.snapshot()["rcmm.migration.completed"] as? Bool != true else { return true }
            let source = try legacyURL().map { try SharedPreferencesStore(propertyListURL: $0).snapshot() } ?? [:]
            try destination.transaction { values in
                guard values["rcmm.migration.completed"] as? Bool != true else { return }
                let hasCurrentMenu = values[SharedKeys.menuEntries] != nil
                for key in [SharedKeys.menuEntries, SharedKeys.legacyMenuItems,
                            SharedKeys.legacyCopyPathEnabled, SharedKeys.applicationIcons,
                            SharedKeys.menuPresentationMode, SharedKeys.scriptPublishStates,
                            SharedKeys.onboardingCompleted] where values[key] == nil {
                    // Never resurrect an older menu alongside a configuration already saved here.
                    if hasCurrentMenu && [SharedKeys.legacyMenuItems, SharedKeys.legacyCopyPathEnabled].contains(key) { continue }
                    values[key] = source[key]
                }
                values["rcmm.migration.completed"] = true
            }
            return true
        } catch {
            logger.error("配置迁移失败，保留原文件并在下次启动重试: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
