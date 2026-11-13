import SwiftUI
import LumiMobileKit
import LumiWire

/// The Tasks board on the phone (Mac decision 137, mobile addendum): the Mac's
/// board seen through the relay. Visible ⇒ a viewer lease keeps the Mac
/// refreshing; left ⇒ released (no server requests when nobody looks).
struct TasksView: View {
    let model: AppModel
    /// Opens an agent's chat (its terminal id is the phone's session id).
    let openSession: (String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("tasksSource") private var sourceFilter = ""
    @AppStorage("tasksShowDone") private var showDone = false
    @AppStorage("tasksMineOnly") private var mineOnly = false
    /// The task pushed full screen (its own Start sheet and chat live there).
    @State private var selected: TaskRef?
    @State private var starting: TaskSheetItem?
    /// Chat to open once the Start sheet is gone (a push mid-dismiss is dropped).
    @State private var pendingChat: String?
    @State private var creating = false
    @State private var newTitle = ""

    private var activeSource: String? {
        model.taskSources.contains { $0.id == sourceFilter } ? sourceFilter : nil
    }

    private var sections: [TaskList.Section] {
        TaskList.sections(
            model.displayedTasks, sources: model.taskSources, source: activeSource, showClosed: showDone, mineOnly: mineOnly
        ) { model.taskSource($0)?.me?.id }
    }

    private var creatableSource: TaskSourceSummary? {
        let candidates = model.taskSources.filter(\.canCreate)
        return candidates.first { $0.id == activeSource } ?? (activeSource == nil ? candidates.first : nil)
    }

    var body: some View {
        List {
            filters
            ForEach(model.taskSources.filter { activeSource == nil || $0.id == activeSource }) { source in
                if let banner = TaskSourceBanner(source: source) { banner }
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.tasks) { task in
                        row(task)
                    }
                } header: {
                    TaskSectionHeader(section: section)
                }
            }
            if showDone, let truncated = model.tasksSnapshot?.truncatedDone, truncated > 0 {
                Text("\(truncated) older closed tasks are only on your Mac.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .overlay { emptyState }
        .refreshable { model.setTasksVisible(false); model.setTasksVisible(true) }
        .toolbar {
            if creatableSource != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newTitle = ""; creating = true } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New task")
                        .disabled(!model.macOnline)
                }
            }
        }
        .onAppear { model.setTasksVisible(true) }
        .onDisappear { model.setTasksVisible(false) }
        .onChange(of: scenePhase) { _, phase in model.setTasksVisible(phase == .active) }
        .navigationDestination(item: $selected) { ref in
            TaskDetailView(model: model, ref: ref)
        }
        // Start from a row's swipe / menu; the detail screen has its own.
        .sheet(item: $starting, onDismiss: {
            if let chat = pendingChat { openSession(chat) }
            pendingChat = nil
        }) { item in
            TaskStartSheet(model: model, ref: item.ref) { sessionId in
                pendingChat = sessionId
                starting = nil
            }
            .lumiThemed()
        }
        .alert("New Task", isPresented: $creating) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                if let source = creatableSource { model.createTask(source: source.id, title: newTitle) }
            }
        } message: {
            if let source = creatableSource { Text("Added to \(source.name) as Todo.") }
        }
        .alert("Couldn't update task", isPresented: Binding(
            get: { model.taskError != nil },
            set: { if !$0 { model.clearTaskError() } }
        )) {
            Button("OK", role: .cancel) { model.clearTaskError() }
        } message: {
            Text(model.taskError ?? "")
        }
    }

    // MARK: - Filters

    private var filters: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if model.taskSources.count > 1 {
                        Menu {
                            Picker("Source", selection: $sourceFilter) {
                                Text("All Sources").tag("")
                                ForEach(model.taskSources) { Text($0.name).tag($0.id) }
                            }
                        } label: {
                            chip(model.taskSource(sourceFilter)?.name ?? "All Sources", icon: "tray.full", isOn: activeSource != nil)
                        }
                    }
                    Button { mineOnly.toggle() } label: { chip("Mine", icon: "person", isOn: mineOnly) }
                    Button { showDone.toggle() } label: { chip("Done", icon: "checkmark.circle", isOn: showDone) }
                    if let updated = freshness {
                        Text(updated).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    private var freshness: String? {
        let stamps = model.taskSources.compactMap(\.lastUpdated)
        guard let oldest = stamps.min() else { return nil }
        let date = Date(timeIntervalSince1970: oldest / 1000)
        return "Updated " + date.formatted(.relative(presentation: .named))
    }

    private func chip(_ title: String, icon: String, isOn: Bool) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(isOn ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isOn ? LumiPalette.accent.opacity(0.2) : LumiPalette.elevated, in: Capsule())
            .foregroundStyle(isOn ? LumiPalette.accent : .primary)
    }

    // MARK: - Rows

    private func row(_ task: RemoteTask) -> some View {
        let source = model.taskSource(task.source)
        return Button { selected = task.key } label: {
            HStack(spacing: 8) {
                TaskRowView(task: task, status: model.statusDefinition(of: task), me: source?.me, showsSource: activeSource == nil && model.taskSources.count > 1,
                            sourceName: source?.name)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if let next = source?.next(after: task.status) {
                Button { model.moveTask(task.key, to: next.id) } label: {
                    Label(next.name, systemImage: TaskStatusGlyph.icon(next.kind))
                }
                .tint(TaskStatusGlyph.color(next))
            }
        }
        .swipeActions(edge: .trailing) {
            if let terminal = task.agent?.terminalId, task.agent?.state.isActive == true {
                Button { openSession(terminal) } label: { Label("Chat", systemImage: "bubble.left.and.text.bubble.right") }
                    .tint(LumiPalette.accent)
            } else if model.statusDefinition(of: task).kind.canStartAgent {
                Button { starting = TaskSheetItem(ref: task.key) } label: { Label("Start", systemImage: "play.fill") }
                    .tint(LumiPalette.accent)
            }
        }
        .contextMenu { menu(task, source: source) }
    }

    @ViewBuilder
    private func menu(_ task: RemoteTask, source: TaskSourceSummary?) -> some View {
        Menu("Move to") {
            ForEach(model.taskStatuses(of: task.source)) { status in
                Button { model.moveTask(task.key, to: status.id) } label: {
                    Label(status.name, systemImage: TaskStatusGlyph.icon(status.kind))
                }
                .disabled(status.id == task.status)
            }
        }
        if let source, source.canAssign, let me = source.me, !task.isAssigned(to: me.id) {
            Button { model.addTaskAssignee(task.key, me) } label: { Label("Assign to Me", systemImage: "person.crop.circle.badge.checkmark") }
        }
        if let terminal = task.agent?.terminalId {
            Button { openSession(terminal) } label: { Label("Open Chat", systemImage: "bubble.left.and.text.bubble.right") }
        }
        if task.agent?.state.isActive != true, model.statusDefinition(of: task).kind.canStartAgent {
            Button { starting = TaskSheetItem(ref: task.key) } label: { Label("Start with Claude", systemImage: "play.fill") }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.tasksSnapshot == nil || model.taskSources.isEmpty {
            ContentUnavailableView(
                "No task sources",
                systemImage: "checklist",
                description: Text(model.macOnline
                    ? "Connect a task source in Lumi on your Mac (Tasks ▸ Connect Task Source)."
                    : "Your Mac is offline. Tasks appear here once it's back.")
            )
        } else if sections.isEmpty {
            ContentUnavailableView("Nothing here", systemImage: "checkmark.circle",
                                   description: Text(mineOnly ? "No open tasks are assigned to you." : "No open tasks."))
        }
    }
}

/// `● In Progress  3` over a status's tasks.
private struct TaskSectionHeader: View {
    let section: TaskList.Section

    private var definition: RemoteTaskStatusDefinition {
        RemoteTaskStatusDefinition(id: RemoteTaskStatus(section.id), name: section.title, kind: section.kind, color: section.color)
    }

    var body: some View {
        let color = TaskStatusGlyph.color(definition)
        HStack(spacing: 6) {
            TaskStatusGlyph(definition)
            Text(section.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("\(section.tasks.count)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(color.opacity(0.14), in: Capsule())
        }
        .textCase(nil)
    }
}

struct TaskSheetItem: Identifiable {
    let ref: TaskRef
    var id: String { ref.identity }
}

/// A source that can't be read right now — fixed on the Mac, where its token lives.
private struct TaskSourceBanner: View {
    let source: TaskSourceSummary
    private let text: String
    private let color: Color

    init?(source: TaskSourceSummary) {
        self.source = source
        switch source.phase {
        case .ready, .loading: return nil
        case .offline: (text, color) = ("\(source.name) is offline. Showing the last list.", .orange)
        case .failing: (text, color) = ("\(source.name) answered with an error. Details are in Lumi on your Mac.", .red)
        case .reconnect: (text, color) = ("\(source.name) rejected its token. Reconnect it in Lumi on your Mac.", .red)
        case .unsupported: (text, color) = ("\(source.name): \(source.phaseMessage ?? "unsupported")", .red)
        }
    }

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(color)
    }
}
