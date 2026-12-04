import SwiftUI

/// 校验提示行：错误/警告图标 + 文案。
struct ValidationIssueRow: View {
    let isError: Bool
    let message: String
    var warningColor: Color = RCMMColor.warning
    var colorText: Bool = false
    var spacing: CGFloat = 8

    var body: some View {
        let tint: Color = isError ? RCMMColor.error : warningColor
        HStack(alignment: .top, spacing: spacing) {
            Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(RCMMFont.smallIcon)
                .foregroundStyle(tint)
                .frame(width: 16, height: 16)

            Text(message)
                .font(RCMMFont.caption)
                .foregroundStyle(colorText ? tint : RCMMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
