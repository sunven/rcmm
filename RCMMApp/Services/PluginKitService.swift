import FinderSync
import Foundation
import os.log
import RCMMShared

enum PluginKitService {
    private static let logger = Logger(subsystem: "com.sunven.rcmm", category: "health")
    private static let pluginKitExecutable = URL(fileURLWithPath: "/usr/bin/pluginkit")
    private static let killAllExecutable = URL(fileURLWithPath: "/usr/bin/killall")

    static var appDisplayName: String {
        RuntimeConfiguration.appDisplayName
    }

    static var extensionBundleID: String {
        RuntimeConfiguration.finderExtensionBundleID
    }

    static var extensionEnableCommand: String {
        "pluginkit -e use -i \(extensionBundleID)"
    }

    static var isExtensionEnabled: Bool {
        let report = healthReport()
        let enabled = report.status == .enabled
        logger.debug("Extension 状态检测: \(enabled ? "已启用" : "未启用")")
        return enabled
    }

    /// 健康检测：查询 Finder Extension 注册状态，返回 ExtensionStatus 枚举值
    ///
    /// 优先使用 `pluginkit` 判断系统当前真正接管的是哪一份 Finder 扩展。
    /// 只有在 `pluginkit` 不可用时，才回退到 `FIFinderSyncController.isExtensionEnabled`。
    ///
    /// `.unknown` 作为健康监控的初始默认值，表示应用启动后尚未执行首次检测的状态。
    static func checkHealth() -> ExtensionStatus {
        let report = healthReport()
        logger.info("健康检测: Extension 状态 = \(report.status.rawValue)")
        return report.status
    }

    static func showExtensionManagement() {
        logger.info("跳转系统设置 - Extension 管理页面")
        FIFinderSyncController.showExtensionManagementInterface()
    }

    static func restartFinder(
        commandRunner: SystemCommandRunning = SystemCommandRunner()
    ) throws {
        logger.info("手动重启 Finder")

        let result = try commandRunner.run(
            executable: killAllExecutable,
            arguments: ["Finder"]
        )

        guard result.terminationStatus == 0 else {
            let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let failureReason = stderr.isEmpty
                ? "killall Finder 退出码：\(result.terminationStatus)"
                : stderr
            logger.error("重启 Finder 失败：\(failureReason, privacy: .public)")
            throw NSError(
                domain: "PluginKitService",
                code: Int(result.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: failureReason]
            )
        }
    }

    static func activateCurrent(
        extensionBundleID: String = RuntimeConfiguration.finderExtensionBundleID,
        currentExtensionPath: String? = PluginKitService.currentExtensionPath(),
        commandRunner: SystemCommandRunning = SystemCommandRunner()
    ) throws {
        guard let currentExtensionPath else {
            throw activationError("当前应用中的 Finder 扩展不存在，请重新安装 rcmm。")
        }

        _ = try runPluginKitCommand(
            arguments: ["-a", currentExtensionPath],
            commandRunner: commandRunner
        )
        try runPluginKitElection("use", bundleID: extensionBundleID, commandRunner: commandRunner)

        var currentOutput = try runPluginKitCommand(
            arguments: ["-m", "-ADv", "-i", extensionBundleID],
            commandRunner: commandRunner
        )
        let enabledPaths = ExtensionInstallHealthResolver.enabledExtensionPaths(from: currentOutput)
        let normalizedCurrentPath = SharedPaths.normalizedPath(currentExtensionPath)
        guard enabledPaths.contains(normalizedCurrentPath) else {
            throw activationError("系统尚未启用当前安装版扩展。请在系统设置中检查；若列表中没有 rcmm，请重新安装带完整签名的应用。")
        }

        // Elections apply to every copy sharing a bundle ID. Remove only the old
        // registrations after the current copy is accepted; keep all app files.
        let otherPaths = enabledPaths.filter { $0 != normalizedCurrentPath }
        for path in otherPaths {
            _ = try runPluginKitCommand(
                arguments: ["-r", path],
                commandRunner: commandRunner
            )
        }
        if !otherPaths.isEmpty {
            currentOutput = try runPluginKitCommand(
                arguments: ["-m", "-ADv", "-i", extensionBundleID],
                commandRunner: commandRunner
            )
        }
        let currentReport = ExtensionInstallHealthResolver.resolve(
            currentExtensionPath: currentExtensionPath,
            currentProcessExtensionEnabled: false,
            pluginKitOutput: currentOutput
        )
        guard currentReport.status == .enabled else {
            throw activationError("当前版本的扩展注册尚未稳定，旧副本可能仍在运行。请退出其他 rcmm 副本后重试。")
        }

        // Only disable the other build after confirming that this installation is usable.
        if let siblingBundleID = RuntimeConfiguration.siblingFinderExtensionBundleID(
            for: extensionBundleID
        ) {
            try runPluginKitElection(
                "ignore",
                bundleID: siblingBundleID,
                commandRunner: commandRunner
            )
            let siblingOutput = try runPluginKitCommand(
                arguments: ["-m", "-ADv", "-i", siblingBundleID],
                commandRunner: commandRunner
            )
            guard ExtensionInstallHealthResolver.enabledExtensionPaths(from: siblingOutput).isEmpty else {
                throw activationError("另一构建版本的扩展仍处于启用状态，请在系统设置中停用后重试。")
            }
        }

        try restartFinder(commandRunner: commandRunner)
    }

    static func enabledExtensionPaths() -> [String] {
        guard let output = pluginKitMatchOutput(bundleID: extensionBundleID) else {
            return []
        }

        return ExtensionInstallHealthResolver.enabledExtensionPaths(from: output)
    }

    static func healthReport() -> ExtensionInstallHealth {
        let currentProcessEnabled = FIFinderSyncController.isExtensionEnabled
        if currentProcessEnabled {
            logger.debug("FinderSync API 检测到当前扩展实例已启用")
        }

        let currentExtensionPath = currentExtensionPath()
        let pluginKitOutput = pluginKitMatchOutput(bundleID: extensionBundleID)
        let siblingPluginKitOutput = RuntimeConfiguration
            .siblingFinderExtensionBundleID(for: extensionBundleID)
            .flatMap { pluginKitMatchOutput(bundleID: $0) }
        let report = ExtensionInstallHealthResolver.resolve(
            currentExtensionPath: currentExtensionPath,
            currentProcessExtensionEnabled: currentProcessEnabled,
            pluginKitOutput: pluginKitOutput,
            siblingPluginKitOutput: siblingPluginKitOutput
        )

        logger.debug(
            """
            健康检测详情:
            currentProcessEnabled=\(currentProcessEnabled, privacy: .public)
            currentExtensionPath=\(currentExtensionPath ?? "nil", privacy: .public)
            enabledExtensionPaths=\(report.enabledExtensionPaths.joined(separator: ", "), privacy: .public)
            """
        )

        if report.status == .otherInstallationEnabled {
            logger.warning("当前安装版扩展未启用，系统正在使用其他 rcmm 扩展路径: \(report.enabledExtensionPaths.joined(separator: ", "))")
        }

        return report
    }

    static func detailMessage(for report: ExtensionInstallHealth) -> String? {
        switch report.status {
        case .enabled:
            return nil
        case .otherBuildEnabled:
            let currentPath = report.currentExtensionPath ?? "未知路径"
            let activePaths = report.enabledExtensionPaths.joined(separator: "\n")
            return """
            检测到另一构建版本的 Finder 扩展已启用。两个版本同时启用时，Finder 会显示重复菜单。
            当前安装路径：
            \(currentPath)

            系统记录的启用路径：
            \(activePaths)

            请切换到当前版本扩展；该操作不会删除任何应用。
            """
        case .disabled:
            if let currentPath = report.currentExtensionPath {
                return """
                当前安装版扩展尚未启用。
                期望路径：
                \(currentPath)
                """
            }
            return "当前安装版扩展尚未启用。"
        case .otherInstallationEnabled:
            let currentPath = report.currentExtensionPath ?? "未知路径"
            let activePaths = report.enabledExtensionPaths.joined(separator: "\n")
            let conflictHint = """
            这通常发生在 Xcode 调试副本或旧安装副本仍被系统记录为启用时。
            Finder 可能不会显示当前这份 rcmm 的右键菜单。请点击“清理旧扩展副本…”后重试。
            """
            if report.enabledExtensionPaths.count > 1 {
                return """
                检测到多份 rcmm Finder 扩展同时处于启用状态。
                当前安装路径：
                \(currentPath)

                系统记录的启用路径：
                \(activePaths)

                \(conflictHint)
                """
            }
            return """
            当前安装版扩展没有被系统接管。
            当前安装路径：
            \(currentPath)

            系统当前启用的 rcmm 扩展路径：
            \(activePaths)

            \(conflictHint)
            """
        case .unknown:
            return "暂时无法读取系统扩展注册状态。"
        }
    }

    static func currentExtensionPath() -> String? {
        let appPath = AppInstallContext.current().currentAppPath
        let path = URL(fileURLWithPath: appPath, isDirectory: true)
            .appendingPathComponent(RuntimeConfiguration.finderExtensionRelativePath)
            .path

        guard FileManager.default.fileExists(atPath: path) else {
            return nil
        }

        return path
    }

    private static func pluginKitMatchOutput(bundleID: String) -> String? {
        let result: SystemCommandResult
        do {
            result = try SystemCommandRunner().run(
                executable: pluginKitExecutable,
                arguments: ["-m", "-ADv", "-i", bundleID]
            )
        } catch {
            logger.error("执行 pluginkit 查询失败: \(error.localizedDescription)")
            return nil
        }

        guard result.terminationStatus == 0 else {
            logger.error("pluginkit 查询失败，退出码: \(result.terminationStatus), stderr: \(result.stderr)")
            return nil
        }

        return result.stdout
    }

    private static func runPluginKitElection(
        _ election: String,
        bundleID: String,
        commandRunner: SystemCommandRunning
    ) throws {
        _ = try runPluginKitCommand(
            arguments: ["-e", election, "-i", bundleID],
            commandRunner: commandRunner
        )
    }

    private static func activationError(_ message: String) -> NSError {
        NSError(domain: "PluginKitService", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func runPluginKitCommand(
        arguments: [String],
        commandRunner: SystemCommandRunning
    ) throws -> String {
        let result = try commandRunner.run(
            executable: pluginKitExecutable,
            arguments: arguments
        )

        guard result.terminationStatus == 0 else {
            let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let failureReason = stderr.isEmpty
                ? "pluginkit 退出码：\(result.terminationStatus)"
                : stderr
            throw NSError(
                domain: "PluginKitService",
                code: Int(result.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: failureReason]
            )
        }
        return result.stdout
    }
}
