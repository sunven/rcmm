import AppKit
import SwiftUI

struct SettingsSidebar: View {
    @Binding var selection: SettingsDestination

    private let menuDestinations: [SettingsDestination] = [.finderMenu, .systemServices, .newFile, .compositeCommands]
    private let appDestinations: [SettingsDestination] = [.general, .about]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            productHeader

            navGroup("菜单", destinations: menuDestinations)
                .padding(.top, 24)

            navGroup("应用", destinations: appDestinations)
                .padding(.top, 24)

            Spacer(minLength: 0)
        }
        .frame(width: RCMMLayout.sidebarWidth)
        .background(RCMMColor.window)
        .overlay(alignment: .trailing) {
            RCMMDivider(axis: .vertical)
        }
    }

    private var productHeader: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("rcmm")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(RCMMColor.textPrimary)
                Text("Finder 菜单管理")
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.textMuted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }

    private func navGroup(_ title: String, destinations: [SettingsDestination]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(RCMMFont.caption)
                .foregroundStyle(RCMMColor.textMuted)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            ForEach(destinations) { destination in
                SidebarNavRow(
                    destination: destination,
                    isSelected: selection == destination
                ) {
                    selection = destination
                }
            }
        }
    }
}

private struct SidebarNavRow: View {
    let destination: SettingsDestination
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: destination.systemImage)
                    .font(RCMMFont.icon)
                    .frame(width: 20)

                Text(destination.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))

                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? RCMMColor.accentText : RCMMColor.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundColor)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var backgroundColor: Color {
        if isSelected {
            return RCMMColor.accentSoft
        }
        if isHovered {
            return RCMMColor.hover
        }
        return .clear
    }
}
