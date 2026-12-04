import RCMMShared
import SwiftUI

/// 错误展示横幅，在弹出窗口中显示最近的执行错误和恢复建议
struct ErrorBannerView: View {
    @Environment(AppCoordinator.self) private var appCoordinator
    @Environment(MenuConfigStore.self) private var configStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAutoRepair = true

    /// 最多展示 3 条最近的错误，避免弹出窗口过高
    private var displayedErrors: [ErrorRecord] {
        Array(configStore.errorRecords.suffix(3))
    }

    var body: some View {
        VStack(spacing: 8) {
            if let message = appCoordinator.autoRepairMessage, showAutoRepair {
                autoRepairBanner(message: message)
                    .transition(.opacity)
            }

            ForEach(displayedErrors) { record in
                errorRow(record: record)
            }

            if !configStore.errorRecords.isEmpty {
                actionBar
            }
        }
        .animation(reduceMotion ? nil : RCMMMotion.transition, value: showAutoRepair)
    }

    private func autoRepairBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(RCMMFont.smallIcon)
                .foregroundStyle(RCMMColor.success)
                .frame(width: 16, height: 16)

            Text(message)
                .font(RCMMFont.caption)
                .foregroundStyle(RCMMColor.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            try? await Task.sleep(for: .seconds(5))
            showAutoRepair = false
            appCoordinator.clearAutoRepairMessage()
        }
    }

    private func errorRow(record: ErrorRecord) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(RCMMFont.smallIcon)
                .foregroundStyle(RCMMColor.error)
                .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 4) {
                if let context = record.context {
                    Text(context)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(RCMMColor.textPrimary)
                }

                Text(record.message)
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.error)
                    .textSelection(.enabled)

                Text(recoveryAdvice(for: record))
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.textMuted)
            }
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            OpenSettingsButton(
                preAction: {
                    ActivationPolicyManager.activateAsRegularApp()
                },
                postAction: {
                    dismiss()
                    ActivationPolicyManager.refocusSettingsAfterMenuAction()
                }
            ) {
                Text("打开设置")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AppPrimaryButtonStyle())
            .controlSize(.small)

            Button {
                appCoordinator.dismissAllErrors()
            } label: {
                Text("忽略全部")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func recoveryAdvice(for record: ErrorRecord) -> String {
        switch record.kind {
        case .scriptCompile:
            return "请在设置中检查命令内容"
        case .scriptPublish:
            return "请检查脚本目录权限后重试"
        case .scriptLoad:
            return "请重试；如仍失败，请打开设置检查"
        case .scriptExecution:
            return "请检查菜单配置和目标路径"
        case .menuRouting:
            return "请重新打开 Finder 右键菜单后再试"
        case nil:
            return "请在设置中检查菜单配置"
        }
    }
}

#Preview("有错误") {
    let appModel = AppModel(forPreview: true)

    appModel.appCoordinator.configStore.errorRecords = [
        ErrorRecord(
            source: "extension",
            message: "脚本执行失败: exit code 1",
            context: "VS Code",
            kind: .scriptExecution
        ),
        ErrorRecord(
            source: "extension",
            message: "脚本文件不存在或无法加载: vscode.scpt",
            context: "VS Code",
            kind: .scriptLoad
        ),
    ]

    return ErrorBannerView()
        .environment(appModel.appCoordinator)
        .environment(appModel.appCoordinator.configStore)
        .frame(width: 240)
        .padding()
}

#Preview("有自动修复消息") {
    let appModel = AppModel(forPreview: true)

    appModel.appCoordinator.configStore.errorRecords = [
        ErrorRecord(
            source: "extension",
            message: "脚本文件不存在或无法加载: vscode.scpt",
            context: "VS Code",
            kind: .scriptLoad
        ),
    ]
    appModel.appCoordinator.autoRepairMessage = "已自动修复脚本文件"

    return ErrorBannerView()
        .environment(appModel.appCoordinator)
        .environment(appModel.appCoordinator.configStore)
        .frame(width: 240)
        .padding()
}

#Preview("无错误") {
    let appModel = AppModel(forPreview: true)

    return ErrorBannerView()
        .environment(appModel.appCoordinator)
        .environment(appModel.appCoordinator.configStore)
        .frame(width: 240)
        .padding()
}
