import RCMMShared
import SwiftUI

/// 扩展健康状态面板，展示 Finder 扩展当前状态
///
/// 根据 `ExtensionStatus` 显示正常、冲突、未知和异常状态，
/// 同时使用图标变体和颜色传达状态信息（色盲友好）。
struct HealthStatusPanel: View {
    let status: ExtensionStatus

    private var statusIcon: String {
        switch status {
        case .enabled: "checkmark.circle.fill"
        case .otherBuildEnabled, .otherInstallationEnabled: "exclamationmark.circle.fill"
        case .unknown: "exclamationmark.triangle.fill"
        case .disabled: "xmark.circle.fill"
        }
    }

    private var statusColor: Color {
        switch status {
        case .enabled: RCMMColor.success
        case .otherBuildEnabled, .otherInstallationEnabled: RCMMColor.warning
        case .unknown: RCMMColor.warning
        case .disabled: RCMMColor.error
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: statusIcon)
                .font(RCMMFont.icon)
                .foregroundStyle(statusColor)
                .frame(width: 16, height: 16)

            Text(status.statusDescription)
                .font(RCMMFont.body)
                .foregroundStyle(RCMMColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#Preview("已启用") {
    HealthStatusPanel(status: .enabled)
        .padding()
}

#Preview("未知") {
    HealthStatusPanel(status: .unknown)
        .padding()
}

#Preview("另一份安装已启用") {
    HealthStatusPanel(status: .otherInstallationEnabled)
        .padding()
}

#Preview("未启用") {
    HealthStatusPanel(status: .disabled)
        .padding()
}

#Preview("已启用 - Dark Mode") {
    HealthStatusPanel(status: .enabled)
        .padding()
        .preferredColorScheme(.dark)
}

#Preview("未启用 - Dark Mode") {
    HealthStatusPanel(status: .disabled)
        .padding()
        .preferredColorScheme(.dark)
}
