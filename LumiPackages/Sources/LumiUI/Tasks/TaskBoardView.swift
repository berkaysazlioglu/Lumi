import LumiKit
import LumiState
import SwiftUI

/// Board: kolonlar kaynağın durum kataloğudur (tek kaynakta birebir, birden
/// çok kaynakta türe göre birleşik). Kart kolonlar arası sürüklenince durum
/// iyimser olarak değişir. Kolonlar alana sığdıkça genişler, sığmazsa yatay
/// kayar; kolon başlığından daraltılır (arşiv türü varsayılan daraltılmış).
struct TaskBoardView: View {
    let store: TasksStore

    static var columnMinWidth: CGFloat { Theme.scaled(220) }
    static var columnMaxWidth: CGFloat { Theme.scaled(380) }
    static var collapsedWidth: CGFloat { Theme.scaled(40) }

    var body: some View {
        GeometryReader { proxy in
            let columns = store.columns
            let collapsed = Set(columns.filter(store.isCollapsed).map(\.key))
            let width = Self.expandedWidth(
                available: proxy.size.width - Theme.Spacing.xl * 2,
                expanded: columns.count - collapsed.count, collapsed: collapsed.count
            )
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Theme.Spacing.lg) {
                    ForEach(columns) { column in
                        if collapsed.contains(column.key) {
                            TaskBoardCollapsedColumn(store: store, column: column)
                                .frame(width: Self.collapsedWidth)
                        } else {
                            TaskBoardColumn(store: store, column: column)
                                .frame(width: width, alignment: .top)
                        }
                    }
                }
                .frame(height: max(0, proxy.size.height - Theme.Spacing.xl * 2), alignment: .top)
                .padding(Theme.Spacing.xl)
            }
            .scrollIndicators(.automatic, axes: .horizontal)
        }
    }

    /// Açık kolonların genişliği: alanı eşit paylaşır, [min, max] aralığında
    /// kalır — sığmayan Board yatay kayar.
    static func expandedWidth(available: CGFloat, expanded: Int, collapsed: Int) -> CGFloat {
        guard expanded > 0 else { return columnMinWidth }
        let gaps = CGFloat(expanded + collapsed - 1) * Theme.Spacing.lg
        let share = (available - gaps - CGFloat(collapsed) * collapsedWidth) / CGFloat(expanded)
        return min(columnMaxWidth, max(columnMinWidth, share))
    }
}

/// Kolonun sürükle-bırak hedefi: kart kolonun durumuna (birleşik görünümde
/// kaynağın o türdeki ilk durumuna) taşınır; kaynakta o tür yoksa reddedilir.
private struct TaskColumnDrop: ViewModifier {
    let store: TasksStore
    let column: TaskBoard.Column
    @Binding var isTargeted: Bool

    func body(content: Content) -> some View {
        content.dropDestination(for: String.self) { payloads, _ in
            let keys = payloads.compactMap(TaskKey.init(transferValue:))
            var moved = false
            for key in keys where store.move(key, toColumn: column.key) {
                moved = true
            }
            return moved
        } isTargeted: { isTargeted = $0 }
    }
}

/// Daraltılmış kolon: ikon + sayı şeridi; tıklayınca açılır, bırakma hedefi kalır.
private struct TaskBoardCollapsedColumn: View {
    let store: TasksStore
    let column: TaskBoard.Column

    @State private var isTargeted = false

    var body: some View {
        Button { store.setCollapsed(column, false) } label: {
            VStack(spacing: Theme.Spacing.md) {
                Image(systemName: "chevron.right.2")
                    .font(Theme.Typography.ui(.micro, weight: .bold))
                    .foregroundStyle(Theme.textMuted)
                TaskStatusIcon(kind: column.kind, color: column.color, name: column.title)
                Text("\(column.totalCount)")
                    .font(Theme.Typography.mono(.label))
                    .foregroundStyle(Theme.textMuted)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.Spacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isTargeted ? Theme.bgElevated : Theme.bgSurface)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .stroke(
                    isTargeted ? TaskPresentation.color(column.kind, custom: column.color) : Theme.border,
                    lineWidth: Theme.Stroke.hairline
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .modifier(TaskColumnDrop(store: store, column: column, isTargeted: $isTargeted))
        .help("\(column.title) — \(column.totalCount) tasks. Click to expand.")
        .accessibilityLabel("\(column.title), \(column.totalCount) tasks, collapsed")
        .accessibilityHint("Expands the column")
    }
}

private struct TaskBoardColumn: View {
    let store: TasksStore
    let column: TaskBoard.Column

    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            header
            ScrollView(.vertical) {
                LazyVStack(spacing: Theme.Spacing.sm) {
                    ForEach(column.entries) { entry in
                        TaskCardView(store: store, entry: entry)
                    }
                    if column.hiddenCount > 0 {
                        Button("Show \(column.hiddenCount) more") { store.showAllDone = true }
                            .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                            .font(Theme.Typography.labelMono)
                            .padding(.vertical, Theme.Spacing.sm)
                    }
                    if column.entries.isEmpty {
                        Text(isTargeted ? "Drop here" : "No tasks")
                            .font(Theme.Typography.labelMono)
                            .foregroundStyle(Theme.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xxl)
                    }
                }
                .padding(Theme.Spacing.xxs)
            }
        }
        .padding(Theme.Spacing.md)
        .background(isTargeted ? Theme.bgElevated : Theme.bgSurface)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg)
                .stroke(
                    isTargeted ? TaskPresentation.color(column.kind, custom: column.color) : Theme.border,
                    lineWidth: Theme.Stroke.hairline
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .modifier(TaskColumnDrop(store: store, column: column, isTargeted: $isTargeted))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.title), \(column.totalCount) tasks")
    }

    /// Kolonun `+`'ı: bu kolona task açabilen bir kaynak varsa.
    private var canCreateHere: Bool {
        store.creatableSources.contains { TaskBoard.status(for: column.key, in: store.catalog(of: $0.id)) != nil }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            TaskStatusIcon(kind: column.kind, color: column.color, name: column.title)
            Text(column.title)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Text("\(column.totalCount)")
                .font(Theme.Typography.mono(.label))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
            Spacer(minLength: 0)
            if column.kind.isClosed, store.showAllDone, column.totalCount > TaskBoard.doneLimit {
                Button("Show recent") { store.showAllDone = false }
                    .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                    .font(Theme.Typography.captionMono)
            }
            if canCreateHere {
                IconButton(systemName: "plus", label: "New task in \(column.title)") {
                    store.beginNewTask(in: column.key)
                }
            }
            IconButton(systemName: "chevron.left.2", label: "Collapse \(column.title)") {
                store.setCollapsed(column, true)
            }
        }
        .padding(.horizontal, Theme.Spacing.xs)
    }
}

/// Board kartı. Yalnız kaynağın okuyabildiği alanlar çizilir.
struct TaskCardView: View {
    let store: TasksStore
    let entry: TaskEntry

    private var item: TaskItem { entry.item }
    private var info: TaskSourceInfo? { store.info(of: entry.source) }
    private var isSelected: Bool { store.selectedTask == entry.key }
    private var showsSource: Bool { store.filter.source == nil && store.sources.count > 1 }
    /// Birleşik (türe göre) görünümde kaynağın kendi durum adı kolon adından farklıysa.
    private var showsSourceStatus: Bool {
        store.singleVisibleSource == nil && store.statusName(of: entry) != store.statusKind(of: entry).title
    }

    var body: some View {
        HoverReader { isHovering in
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    Text(item.id)
                        .font(Theme.Typography.mono(.caption))
                        .foregroundStyle(Theme.textMuted)
                    if item.needsAttention { TaskAttentionBadge() }
                    Spacer(minLength: 0)
                    if info?.canRead(.priority) == true, let priority = item.priority, priority != .none {
                        TaskPriorityIcon(priority: priority)
                    }
                }
                Text(item.title)
                    .font(Theme.Typography.ui(.body, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if info?.canRead(.labels) == true, !item.labels.isEmpty {
                    labels
                }
                if let link = store.agentLink(for: entry.key) {
                    TaskAgentChip(link: link)
                }
                footer
            }
            .padding(Theme.Spacing.lg)
            .background(isHovering || isSelected ? Theme.bgElevated : Theme.bgDeep)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .stroke(isSelected ? Theme.accentVivid : Theme.border.opacity(0.6), lineWidth: Theme.Stroke.hairline)
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay(alignment: .topTrailing) {
                if isHovering, store.agentLink(for: entry.key)?.state.isActive != true, store.canStartAgent(on: entry.key) {
                    IconButton(systemName: "play.fill", label: "Start with Claude", side: Theme.scaled(22)) {
                        store.beginStart(entry.key)
                    }
                    .background(Theme.bgElevated)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sm))
                    .padding(Theme.Spacing.sm)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { store.selectedTask = isSelected ? nil : entry.key }
            .draggable(entry.key.transferValue) {
                Text(item.title)
                    .font(Theme.Typography.bodyMono)
                    .padding(Theme.Spacing.md)
                    .background(Theme.bgElevated)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var labels: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(item.labels.prefix(2), id: \.self) { label in
                Badge(text: label, color: Theme.accentCyan, shape: .capsule)
            }
            if item.labels.count > 2 {
                Text("+\(item.labels.count - 2)")
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.sm) {
            if info?.canRead(.project) == true, let project = item.project {
                TaskProjectChip(project: project)
            }
            if showsSourceStatus {
                Text(store.statusName(of: entry))
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .help("Status in \(store.state(of: entry.source)?.source.name ?? "the source")")
            }
            if showsSource, let source = store.state(of: entry.source) {
                Text(source.source.name)
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if info?.canRead(.images) == true, !item.images.isEmpty {
                Label("\(item.images.count)", systemImage: "photo")
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .labelStyle(.titleAndIcon)
                    .help("\(item.images.count) image(s) — open the task to see them")
            }
            if info?.canRead(.dueDate) == true, let due = item.dueDate {
                Label(TaskPresentation.day(due), systemImage: "calendar")
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .labelStyle(.titleAndIcon)
            }
            if info?.canRead(.assignee) == true, let assignee = item.assignee {
                TaskAvatar(user: assignee, isMe: assignee.id == info?.me?.id)
            }
        }
    }
}
