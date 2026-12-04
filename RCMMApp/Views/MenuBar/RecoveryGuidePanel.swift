import RCMMShared
import SwiftUI

/// 扩展异常恢复引导面板，当 Finder 扩展未启用时显示原因说明和修复操作
///
/// 包含自动轮询检测（每 3 秒），检测到扩展恢复后显示成功确认，5 秒后自动过渡到正常视图。
struct RecoveryGuidePanel: View {
    @Environment(ExtensionHealthMonitor.self) private var healthMonitor
    @Environment(AppFlowCoordinator.self) private var appFlowCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isRecovered = false
    @State private var isActivatingCurrentExtension = false
    @State private var activationError: String?
    @State private var pollTimer: Timer?
    @State private var transitionTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            if isRecovered {
                recoverySuccessContent
                    .transition(.opacity)
            } else {
                recoveryGuideContent
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RCMMColor.surface)
        .tint(RCMMColor.accent)
        .animation(reduceMotion ? nil : RCMMMotion.transition, value: isRecovered)
        .onAppear {
            startPolling()
        }
        .onDisappear {
            stopPolling()
        }
    }

    private var recoveryGuideContent: some View {
        VStack(spacing: 0) {
            header

            RCMMDivider()
                .padding(.vertical, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HealthStatusPanel(status: healthMonitor.extensionStatus)

                    Text(primaryRecoveryText)
                        .font(RCMMFont.secondary)
                        .foregroundStyle(RCMMColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let detail = healthMonitor.extensionStatusDetail {
                        RCMMCodeBlock(text: detail)
                    }

                    if let activationError {
                        RCMMInlineMessage(activationError, kind: .error)
                    }

                    Text(recoveryCommandHint)
                        .font(RCMMFont.caption)
                        .foregroundStyle(RCMMColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if healthMonitor.extensionStatus != .otherBuildEnabled {
                        RCMMCodeBlock(text: PluginKitService.extensionEnableCommand)
                    }

                    Text("必要时请关闭旧的 rcmm 调试/测试版本，并重新启动 Finder")
                        .font(RCMMFont.caption)
                        .foregroundStyle(RCMMColor.textMuted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // MenuBarExtra needs an explicit scroll height to avoid collapsing its content.
            .frame(height: 280)

            RCMMDivider()
                .padding(.vertical, 8)

            primaryAction

            if healthMonitor.extensionStatus == .otherInstallationEnabled {
                Button {
                    appFlowCoordinator.beginExtensionCleanup()
                } label: {
                    Text("清理旧扩展副本…")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .padding(.top, 8)
            }

            HStack(spacing: 8) {
                Button("稍后") {
                    NSApp.keyWindow?.close()
                }
                .buttonStyle(.plain)
                .font(RCMMFont.caption)
                .foregroundStyle(RCMMColor.textMuted)

                Spacer()

                Button("退出 rcmm") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(RCMMFont.caption)
                .foregroundStyle(RCMMColor.textMuted)
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private var primaryAction: some View {
        if healthMonitor.extensionStatus == .otherBuildEnabled {
            Button {
                activateCurrentExtension()
            } label: {
                Text(isActivatingCurrentExtension ? "正在切换…" : "切换到当前版本扩展")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AppPrimaryButtonStyle())
            .disabled(isActivatingCurrentExtension)

            Button {
                PluginKitService.showExtensionManagement()
            } label: {
                Text("打开系统设置")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .padding(.top, 8)
        } else {
            Button {
                PluginKitService.showExtensionManagement()
            } label: {
                Text("打开系统设置")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AppPrimaryButtonStyle())
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                Text("rcmm")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(RCMMColor.textPrimary)
                Text("Finder 扩展需要处理")
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.textMuted)
            }

            Spacer(minLength: 0)
        }
    }

    private var recoverySuccessContent: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 30))
                .foregroundStyle(RCMMColor.success)

            Text("扩展已恢复")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RCMMColor.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            Task { @MainActor in
                let report = PluginKitService.healthReport()
                if report.status == .enabled {
                    stopPolling()
                    withAnimation(reduceMotion ? nil : RCMMMotion.transition) { isRecovered = true }
                    transitionTask = Task {
                        try? await Task.sleep(for: .seconds(5))
                        healthMonitor.refresh()
                    }
                } else {
                    healthMonitor.refresh(report: report)
                }
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        transitionTask?.cancel()
        transitionTask = nil
    }

    private var primaryRecoveryText: String {
        switch healthMonitor.extensionStatus {
        case .otherBuildEnabled:
            return "另一构建版本的 Finder 扩展已启用；两个版本同时工作时会出现重复菜单。请选择当前版本后再试。"
        case .otherInstallationEnabled:
            return "系统当前没有使用这份安装版 rcmm 的 Finder 扩展，因此右键菜单不会出现。请切回当前安装版扩展后再试。"
        case .disabled:
            return "Finder 扩展未启用，右键菜单功能不可用。\n请前往系统设置启用扩展。"
        case .unknown:
            return "扩展状态暂时无法确认。请重新检测，或前往系统设置检查扩展是否启用。"
        case .enabled:
            return "Finder 扩展已启用"
        }
    }

    private var recoveryCommandHint: String {
        switch healthMonitor.extensionStatus {
        case .otherBuildEnabled:
            return "切换会移除旧副本的扩展注册、停用另一构建版本，并重启 Finder"
        case .otherInstallationEnabled:
            return "如果系统设置里没有切回当前安装版，可先执行："
        default:
            return "如果系统设置中没有看到 rcmm，可在终端执行："
        }
    }

    private func activateCurrentExtension() {
        guard !isActivatingCurrentExtension else { return }

        isActivatingCurrentExtension = true
        activationError = nil
        Task { @MainActor in
            do {
                try await healthMonitor.activateCurrentFinderExtension()
            } catch {
                activationError = "切换扩展失败：\(error.localizedDescription)"
            }
            isActivatingCurrentExtension = false
        }
    }
}

#Preview("异常状态") {
    let appModel = AppModel(forPreview: true)
    appModel.extensionHealthMonitor.extensionStatus = .disabled
    return RecoveryGuidePanel()
        .environment(appModel.extensionHealthMonitor)
        .environment(appModel.appFlowCoordinator)
        .frame(width: 360)
}

#Preview("异常状态 - Dark Mode") {
    let appModel = AppModel(forPreview: true)
    appModel.extensionHealthMonitor.extensionStatus = .disabled
    return RecoveryGuidePanel()
        .environment(appModel.extensionHealthMonitor)
        .environment(appModel.appFlowCoordinator)
        .frame(width: 360)
        .preferredColorScheme(.dark)
}
