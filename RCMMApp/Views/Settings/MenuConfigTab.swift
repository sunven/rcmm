import RCMMShared
import SwiftUI

struct MenuConfigTab: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(SettingsDraftStore.self) private var drafts
    @Environment(AppCoordinator.self) private var appCoordinator
    @Environment(MenuConfigStore.self) private var configStore

    @Binding var selectedEntryID: String?
    var onOpenNewFileSettings: () -> Void = {}
    var onOpenCompositeSettings: (String) -> Void = { _ in }

    @State private var showingAppSelection = false
    @State private var reorderSession: MenuReorderSession?
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragLocation: CGPoint?
    @State private var dragOverlaySize: CGSize = .zero
    @State private var dragGrabOffset: CGSize = .zero
    @State private var entryPendingDeletion: EntryDeletionRequest?

    private enum Layout {
        static let listMinWidth: CGFloat = 380
        static let inspectorMinWidth: CGFloat = 300
        static let inspectorMaxWidth: CGFloat = 336
        static let rowInsets = EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8)
        static let footerPadding = EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    }

    var body: some View {
        let summaries = FinderMenuEntrySummaryBuilder.summaries(
            for: configStore.menuEntries,
            publishStates: configStore.scriptPublishStates
        )

        GeometryReader { geometry in
            HStack(spacing: 0) {
                centerPane(summaries: summaries)
                    .frame(minWidth: Layout.listMinWidth, maxWidth: .infinity, maxHeight: .infinity)

                RCMMDivider(axis: .vertical)

                FinderMenuInspector(
                    summary: summaries.first { $0.id == selectedEntryID },
                    entry: selectedEntry,
                    onOpenNewFileSettings: onOpenNewFileSettings,
                    onOpenCompositeSettings: {
                        guard let selectedEntryID else { return }
                        onOpenCompositeSettings(selectedEntryID)
                    }
                )
                .frame(width: min(Layout.inspectorMaxWidth, max(Layout.inspectorMinWidth, geometry.size.width - Layout.listMinWidth - 1)))
            }
        }
        .sheet(isPresented: $showingAppSelection) {
            AppSelectionSheet { addedIDs in
                if let id = addedIDs.first {
                    selectEntry(id.uuidString)
                }
            }
        }
        .confirmationDialog(
            deletionDialogTitle,
            isPresented: Binding(
                get: { entryPendingDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        entryPendingDeletion = nil
                    }
                }
            )
        ) {
            Button("删除菜单项", role: .destructive) {
                guard let request = entryPendingDeletion else { return }
                removeItem(withID: request.id)
                entryPendingDeletion = nil
            }
            Button("取消", role: .cancel) {
                entryPendingDeletion = nil
            }
        } message: {
            Text("删除后，该菜单项及其配置将不再出现在 Finder 右键菜单中，未保存的修改也会删除")
        }
        .onAppear {
            reconcileSelection()
        }
        .onChange(of: configStore.menuEntries) { _, _ in
            reconcileSelection()
        }
    }

    private var selectedEntry: MenuEntry? {
        guard let selectedEntryID else { return nil }
        return configStore.menuEntries.first { $0.id == selectedEntryID }
    }

    private func centerPane(summaries: [FinderMenuEntrySummary]) -> some View {
        let summariesByID = Dictionary(
            summaries.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        return VStack(spacing: 0) {
            header(summaries: summaries)

            RCMMDivider()

            if configStore.menuEntries.isEmpty {
                emptyState
            } else {
                menuList(summariesByID: summariesByID)
            }

            RCMMDivider()

            toolbar
        }
        .background(RCMMColor.surface)
    }

    private func header(summaries: [FinderMenuEntrySummary]) -> some View {
        let enabledCount = summaries.filter(\.isEnabled).count
        let issueCount = summaries.filter { summary in
            switch summary.statusKind {
            case .failed, .unavailable, .partiallyAvailable, .warning, .syncing:
                return true
            case .ready, .disabled, .system:
                return false
            }
        }.count

        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Finder 菜单")
                    .font(RCMMFont.pageTitle)
                    .foregroundStyle(RCMMColor.textPrimary)
                Text("右键菜单按这里的顺序显示")
                    .font(RCMMFont.secondary)
                    .foregroundStyle(RCMMColor.textMuted)
            }

            Spacer(minLength: 8)

            HStack(alignment: .top, spacing: 20) {
                RCMMMetric(value: "\(summaries.count)", label: "菜单项")
                RCMMMetric(value: "\(enabledCount)", label: "启用")
                if issueCount > 0 {
                    RCMMMetric(value: "\(issueCount)", label: "待处理", tint: RCMMColor.warning)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "list.bullet.rectangle")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(RCMMColor.textFaint)
                .symbolRenderingMode(.hierarchical)

            VStack(spacing: 4) {
                Text("暂无 Finder 菜单项")
                    .font(RCMMFont.emptyTitle)
                    .foregroundStyle(RCMMColor.textPrimary)
                Text("先添加应用或命令，Finder 右键菜单会按这里的顺序显示")
                    .font(RCMMFont.secondary)
                    .foregroundStyle(RCMMColor.textMuted)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 8) {
                Button {
                    showingAppSelection = true
                } label: {
                    Label("添加应用", systemImage: "plus")
                }
                .buttonStyle(AppPrimaryButtonStyle())
                .controlSize(.small)

                Button {
                    let id = appCoordinator.edit { $0.addGitPullCommand() }
                    selectEntry(id.uuidString)
                } label: {
                    Label("Git Pull 命令", systemImage: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func menuList(summariesByID: [String: FinderMenuEntrySummary]) -> some View {
        ZStack(alignment: .topLeading) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(configStore.menuEntries.enumerated()), id: \.element.id) { index, entry in
                        SelectableMenuRow(
                            isSelected: selectedEntryID == entry.id,
                            onSelect: { activateEntry(entry) }
                        ) {
                            if let summary = summariesByID[entry.id] {
                                row(for: entry, at: index, summary: summary)
                            }
                        }
                        .padding(Layout.rowInsets)
                        .opacity(reorderSession?.draggedID == entry.id ? 0.28 : 1)
                        .menuRowFrame(id: entry.id)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            dragOverlay(summariesByID: summariesByID)
        }
        .coordinateSpace(name: MenuListCoordinateSpace.name)
        .onPreferenceChange(MenuRowFramePreferenceKey.self) { frames in
            rowFrames = frames
        }
    }

    @ViewBuilder
    private func dragOverlay(summariesByID: [String: FinderMenuEntrySummary]) -> some View {
        if let session = reorderSession,
           let location = dragLocation,
           let entry = configStore.menuEntries.first(where: { $0.id == session.draggedID }),
           let summary = summariesByID[entry.id] {
            SelectableMenuRow(isSelected: true) {
                row(
                    for: entry,
                    at: configStore.menuEntries.firstIndex(where: { $0.id == session.draggedID }) ?? 0,
                    summary: summary
                )
            }
            .padding(Layout.rowInsets)
            .frame(
                width: dragOverlaySize.width,
                height: dragOverlaySize.height,
                alignment: .leading
            )
            .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
            .position(
                x: location.x - dragGrabOffset.width + dragOverlaySize.width / 2,
                y: location.y - dragGrabOffset.height + dragOverlaySize.height / 2
            )
            .allowsHitTesting(false)
            .zIndex(10)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("显示方式")
                .font(RCMMFont.caption)
                .foregroundStyle(RCMMColor.textMuted)
                .lineLimit(1)
                .fixedSize()

            Picker(
                "右键菜单显示方式",
                selection: Binding(
                    get: { configStore.menuPresentationMode },
                    set: { appCoordinator.updateMenuPresentationMode($0) }
                )
            ) {
                ForEach(MenuPresentationMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(width: 168)
            .layoutPriority(1)

            Spacer(minLength: 4)

            Menu {
                Button("添加应用") {
                    showingAppSelection = true
                }
                Button("Git Pull 命令") {
                    let id = appCoordinator.edit { $0.addGitPullCommand() }
                    selectEntry(id.uuidString)
                }
            } label: {
                Label("添加", systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(AppPrimaryButtonStyle())
            .controlSize(.small)
            .fixedSize()
        }
        .padding(Layout.footerPadding)
        .background(RCMMColor.surfaceSoft)
    }

    private func row(
        for entry: MenuEntry,
        at index: Int,
        summary: FinderMenuEntrySummary
    ) -> some View {
        AlignedMenuRow(position: index + 1, dragGesture: dragGesture(for: entry)) {
            rowContent(for: entry, at: index, summary: summary)
        }
        .onTapGesture {
            activateEntry(entry)
        }
    }

    private func activateEntry(_ entry: MenuEntry) {
        selectedEntryID = entry.id
        if case .composite = entry {
            onOpenCompositeSettings(entry.id)
        }
    }

    @ViewBuilder
    private func rowContent(
        for entry: MenuEntry,
        at index: Int,
        summary: FinderMenuEntrySummary
    ) -> some View {
        switch entry {
        case .builtIn(let item):
            BuiltInListRow(
                item: item,
                summary: summary,
                onMoveUp: index > 0 ? { moveItem(at: index, direction: -1) } : nil,
                onMoveDown: index < configStore.menuEntries.count - 1 ? { moveItem(at: index, direction: 1) } : nil,
                onToggle: { isEnabled in
                    appCoordinator.edit { $0.toggleEntry(for: entry.id, isEnabled: isEnabled) }
                }
            )
        case .custom(let config):
            AppListRow(
                menuItem: config,
                summary: summary,
                hasUnsavedChanges: drafts.hasChanges(.command(config.id)),
                onMoveUp: index > 0 ? { moveItem(at: index, direction: -1) } : nil,
                onMoveDown: index < configStore.menuEntries.count - 1 ? { moveItem(at: index, direction: 1) } : nil,
                onDelete: { requestDeletion(of: entry, title: summary.title) },
                onToggle: { isEnabled in
                    appCoordinator.edit { $0.toggleEntry(for: entry.id, isEnabled: isEnabled) }
                }
            )
        case .composite(let config):
            CompositeListRow(
                config: config,
                summary: summary,
                hasUnsavedChanges: drafts.hasChanges(.composite(config.id)),
                onMoveUp: index > 0 ? { moveItem(at: index, direction: -1) } : nil,
                onMoveDown: index < configStore.menuEntries.count - 1 ? { moveItem(at: index, direction: 1) } : nil,
                onDelete: { requestDeletion(of: entry, title: summary.title) },
                onToggle: { isEnabled in
                    appCoordinator.edit { $0.toggleEntry(for: entry.id, isEnabled: isEnabled) }
                }
            )
        case .newFile(let config):
            NewFileListRow(
                config: config,
                summary: summary,
                onMoveUp: index > 0 ? { moveItem(at: index, direction: -1) } : nil,
                onMoveDown: index < configStore.menuEntries.count - 1 ? { moveItem(at: index, direction: 1) } : nil,
                onToggle: { isEnabled in
                    appCoordinator.edit { $0.toggleEntry(for: entry.id, isEnabled: isEnabled) }
                }
            )
        }
    }

    private func dragGesture(for entry: MenuEntry) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(MenuListCoordinateSpace.name))
            .onChanged { value in
                startDragIfNeeded(for: entry.id, startLocation: value.startLocation)
                dragLocation = value.location

                guard var session = reorderSession else { return }
                if let newOrder = session.drag(toY: value.location.y, rows: currentRowBounds()) {
                    withAnimation(reduceMotion ? nil : RCMMMotion.feedback) {
                        appCoordinator.preview { $0.reorderEntries(toOrder: newOrder) }
                    }
                    selectedEntryID = session.draggedID
                }
                reorderSession = session
            }
            .onEnded { _ in
                defer {
                    reorderSession = nil
                    clearDragOverlay()
                }

                guard let session = reorderSession, session.hasReordered else { return }
                appCoordinator.commitPreview()
                selectedEntryID = session.draggedID
            }
        )
    }

    private func startDragIfNeeded(for entryID: String, startLocation: CGPoint) {
        if reorderSession?.draggedID == entryID {
            return
        }

        if reorderSession != nil {
            cancelReorder()
        }

        reorderSession = MenuReorderSession(
            draggedID: entryID,
            order: configStore.menuEntries.map(\.id)
        )
        if let frame = rowFrames[entryID] {
            dragOverlaySize = frame.size
            dragGrabOffset = CGSize(
                width: startLocation.x - frame.minX,
                height: startLocation.y - frame.minY
            )
        } else {
            dragOverlaySize = .zero
            dragGrabOffset = .zero
        }
        dragLocation = startLocation
        selectEntry(entryID)
    }

    private func clearDragOverlay() {
        dragLocation = nil
        dragOverlaySize = .zero
        dragGrabOffset = .zero
    }

    /// 按纵向位置从上到下取行边界。
    ///
    /// 必须按 `minY` 排序而不是按当前顺序：preview 改变顺序后 `rowFrames` 仍是上一帧的，
    /// 按顺序取会得到非单调的几何序列，命中就会落到错误的位置上。
    /// 任何一行的边界尚未回传则整体作废，避免行数对不上导致索引错位。
    private func currentRowBounds() -> [MenuRowBounds] {
        var frames: [CGRect] = []
        for entry in configStore.menuEntries {
            guard let frame = rowFrames[entry.id] else { return [] }
            frames.append(frame)
        }

        return frames
            .sorted { $0.minY < $1.minY }
            .map { MenuRowBounds(minY: $0.minY, maxY: $0.maxY) }
    }

    private func cancelReorder() {
        guard let session = reorderSession else { return }

        appCoordinator.preview { $0.reorderEntries(toOrder: session.cancelled()) }
        reorderSession = nil
        selectedEntryID = FinderMenuSelection.reconciledSelection(
            currentID: selectedEntryID,
            entries: configStore.menuEntries
        )
    }

    private func moveItem(at index: Int, direction: Int) {
        let movedID = configStore.menuEntries.indices.contains(index) ? configStore.menuEntries[index].id : nil
        let destination = direction < 0 ? index - 1 : index + 2
        appCoordinator.edit { $0.moveEntry(from: IndexSet(integer: index), to: destination) }
        if let movedID {
            selectedEntryID = movedID
        }
    }

    private var deletionDialogTitle: String {
        guard let request = entryPendingDeletion else {
            return "删除菜单项？"
        }
        return "删除“\(request.title)”？"
    }

    private func requestDeletion(of entry: MenuEntry, title: String) {
        entryPendingDeletion = EntryDeletionRequest(id: entry.id, title: title)
    }

    private func removeItem(withID id: String) {
        guard let index = configStore.menuEntries.firstIndex(where: { $0.id == id }) else { return }
        guard configStore.menuEntries.indices.contains(index) else { return }
        let removedID = configStore.menuEntries[index].id
        appCoordinator.edit { $0.removeEntry(at: IndexSet(integer: index)) }
        selectedEntryID = FinderMenuSelection.reconciledSelection(
            currentID: selectedEntryID == removedID ? nil : selectedEntryID,
            entries: configStore.menuEntries,
            deletedIndex: index
        )
    }

    private func selectEntry(_ id: String) {
        selectedEntryID = id
    }

    private func reconcileSelection() {
        selectedEntryID = FinderMenuSelection.reconciledSelection(
            currentID: selectedEntryID,
            entries: configStore.menuEntries
        )
    }

}

private enum MenuRowAlignment {
    static let leadingSlotWidth: CGFloat = 28
    static let rowHeight: CGFloat = RCMMLayout.rowHeight
}

private struct EntryDeletionRequest {
    let id: String
    let title: String
}

private enum MenuListCoordinateSpace {
    static let name = "finder-menu-list"
}

private struct MenuRowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private extension View {
    func menuRowFrame(id: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: MenuRowFramePreferenceKey.self,
                    value: [id: proxy.frame(in: .named(MenuListCoordinateSpace.name))]
                )
            }
        }
    }
}

private struct AlignedMenuRow<Label: View>: View {
    let position: Int
    let dragGesture: AnyGesture<DragGesture.Value>
    @ViewBuilder var label: Label
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ZStack {
                Text("\(position)")
                    .font(RCMMFont.code)
                    .foregroundStyle(RCMMColor.textMuted)
                    .opacity(isHovered ? 0 : 1)
                Image(systemName: "line.3.horizontal")
                    .font(RCMMFont.smallIcon)
                    .foregroundStyle(RCMMColor.textMuted)
                    .opacity(isHovered ? 1 : 0)
            }
                .frame(width: MenuRowAlignment.leadingSlotWidth, height: MenuRowAlignment.rowHeight)
                .contentShape(Rectangle())
                .gesture(dragGesture)
                .onHover { isHovered = $0 }
                .accessibilityLabel("第 \(position) 项，拖动排序")
                .help("拖动调整 Finder 菜单顺序")

            label
        }
    }
}

private struct SelectableMenuRow<Content: View>: View {
    let isSelected: Bool
    var onSelect: () -> Void = {}
    @ViewBuilder var content: Content

    @State private var isHovered = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(backgroundColor)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused ? RCMMColor.accent : (isSelected ? RCMMColor.line : .clear), lineWidth: isFocused ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.return) { onSelect(); return .handled }
            .onKeyPress(.space) { onSelect(); return .handled }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: "选择菜单项", onSelect)
            .animation(reduceMotion ? nil : RCMMMotion.feedback, value: isHovered)
            .animation(reduceMotion ? nil : RCMMMotion.feedback, value: isSelected)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var backgroundColor: Color {
        if isSelected {
            return RCMMColor.surfaceSoft
        }
        if isHovered {
            return RCMMColor.hover
        }
        return .clear
    }
}
