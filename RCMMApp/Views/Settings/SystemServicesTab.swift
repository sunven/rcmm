import AppKit
import SwiftUI

struct SystemServicesTab: View {
    @Environment(SystemServicesCoordinator.self) private var coordinator
    @State private var searchText = ""

    private var filteredServices: [SystemServiceEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return coordinator.services }
        return coordinator.services.filter {
            $0.title.localizedStandardContains(query)
                || $0.providerName.localizedStandardContains(query)
                || $0.bundleIdentifier.localizedStandardContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RCMMPageHeader(
                title: "系统服务",
                subtitle: "管理文件和文件夹相关的服务，开关会影响当前用户在各应用中的同一服务。"
            ) {
                Button {
                    Task { await coordinator.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(coordinator.isBusy)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(RCMMColor.textMuted)
                TextField("搜索服务或来源应用", text: $searchText)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("搜索系统服务")
                if coordinator.isBusy {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(8)
            .background(RCMMColor.surface, in: RoundedRectangle(cornerRadius: 6))

            serviceList

            VStack(alignment: .leading, spacing: 8) {
                Text("已启用的服务会在所选内容符合要求时显示。若菜单尚未更新，可重新打开菜单或重启 Finder。")
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("系统服务设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.keyboard?Services") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Spacer()
                    Button(coordinator.isRestartingFinder ? "正在重启 Finder" : "重启 Finder") {
                        Task { await coordinator.restartFinder() }
                    }
                    .disabled(coordinator.isBusy)
                }
            }
        }
        .font(RCMMFont.body)
        .controlSize(.small)
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RCMMColor.window)
        .overlay(alignment: .top) {
            feedbackOverlay
        }
        .task { await coordinator.refresh() }
        .task(id: coordinator.notice) {
            guard let notice = coordinator.notice else { return }
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard coordinator.notice == notice, coordinator.errorMessage == nil else { return }
            coordinator.dismissFeedback()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await coordinator.refresh() }
        }
    }

    @ViewBuilder
    private var feedbackOverlay: some View {
        if let message = coordinator.errorMessage ?? coordinator.notice {
            HStack(alignment: .top, spacing: 10) {
                RCMMInlineMessage(message, kind: coordinator.errorMessage == nil ? .success : .error)
                Button {
                    coordinator.dismissFeedback()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(RCMMColor.textMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
                .help("关闭提示")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 480)
            .background(RCMMColor.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(RCMMColor.lineSoft, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
            .padding(.horizontal, 18)
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var serviceList: some View {
        if filteredServices.isEmpty {
            ContentUnavailableView {
                Label(coordinator.isRefreshing ? "正在读取系统服务" : "暂无匹配的服务", systemImage: "gearshape.2")
            } description: {
                Text(searchText.isEmpty ? "刷新以重新读取文件和文件夹相关的服务。" : "尝试其他名称或来源应用。")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredServices) { entry in
                        SystemServiceRow(
                            entry: entry,
                            isChanging: coordinator.changingServiceID == entry.id,
                            isBusy: coordinator.isBusy,
                            onToggle: { enabled in
                                Task { await coordinator.setEnabled(enabled, entry: entry) }
                            }
                        )
                        Divider()
                    }
                }
            }
            .background(RCMMColor.surface, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SystemServiceRow: View {
    let entry: SystemServiceEntry
    let isChanging: Bool
    let isBusy: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.bundlePath))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(RCMMFont.rowTitle)
                    .foregroundStyle(RCMMColor.textPrimary)
                    .textSelection(.enabled)
                Text(entry.providerName)
                    .font(RCMMFont.caption)
                    .foregroundStyle(RCMMColor.textMuted)
                if let detail = entry.detail {
                    Text(detail)
                        .font(RCMMFont.caption)
                        .foregroundStyle(RCMMColor.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .help("\(entry.bundleIdentifier)\n\(entry.bundlePath)")

            Spacer(minLength: 8)
            Text(isChanging ? "正在更新" : entry.state.title)
                .font(RCMMFont.badge)
                .foregroundStyle(statusColor)
            Toggle("启用\(entry.title)", isOn: Binding(
                get: { entry.state == .enabled },
                set: onToggle
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(isBusy || entry.state == .unknown)
            .accessibilityValue(entry.state.title)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var statusColor: Color {
        switch entry.state {
        case .enabled: return RCMMColor.success
        case .disabled: return RCMMColor.textMuted
        case .mixed, .unknown: return RCMMColor.warning
        }
    }
}
