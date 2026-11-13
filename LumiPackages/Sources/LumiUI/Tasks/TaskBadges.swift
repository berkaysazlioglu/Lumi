import LumiKit
import SwiftUI

/// Durum, öncelik ve kişi için ortak görsel dil (Tasks planı, Faz 1).
enum TaskPresentation {
    /// Durumun rengi: kaynağın palet rengi, yoksa türün rengi.
    static func color(_ kind: TaskStatusKind, custom: TaskStatusColor? = nil) -> Color {
        if let custom { return color(custom) }
        return switch kind {
        case .backlog: Theme.textMuted
        case .todo: Theme.textSecondary
        case .inProgress: Theme.warning
        case .inReview: Theme.accentPrimary
        case .qa: Theme.ice
        case .done: Theme.success
        case .canceled, .archived: Theme.textMuted
        }
    }

    static func color(_ definition: TaskStatusDefinition) -> Color {
        color(definition.kind, custom: definition.color)
    }

    /// Kaynağın seçebildiği palet — proje kimlik tonları + durum renkleri.
    static func color(_ palette: TaskStatusColor) -> Color {
        switch palette {
        case .blue: Theme.projectColor(.blue)
        case .teal: Theme.projectColor(.teal)
        case .pink: Theme.projectColor(.pink)
        case .orange: Theme.projectColor(.orange)
        case .lime: Theme.projectColor(.lime)
        case .purple: Theme.accentPrimary
        case .red: Theme.error
        case .gray: Theme.textSecondary
        }
    }

    static func icon(_ kind: TaskStatusKind) -> String {
        switch kind {
        case .backlog: "circle.dashed"
        case .todo: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .inReview: "eye.circle"
        case .qa: "checkmark.seal"
        case .done: "checkmark.circle.fill"
        case .canceled: "xmark.circle"
        case .archived: "archivebox"
        }
    }

    static func color(_ priority: TaskPriority) -> Color {
        switch priority {
        case .none: Theme.textMuted
        case .low: Theme.textSecondary
        case .medium: Theme.ice
        case .high: Theme.warning
        case .urgent: Theme.error
        }
    }

    static func icon(_ priority: TaskPriority) -> String {
        switch priority {
        case .none: "minus"
        case .low: "chevron.down"
        case .medium: "equal"
        case .high: "chevron.up"
        case .urgent: "exclamationmark.2"
        }
    }

    /// "5 min ago" biçimi — başlık şeridi ve detay.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 10 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct TaskStatusIcon: View {
    let kind: TaskStatusKind
    var color: TaskStatusColor?
    /// Erişilebilirlik etiketi — kaynağın durum adı.
    var name: String?
    var size: Theme.Typography.Size = .label

    init(kind: TaskStatusKind, color: TaskStatusColor? = nil, name: String? = nil, size: Theme.Typography.Size = .label) {
        self.kind = kind
        self.color = color
        self.name = name
        self.size = size
    }

    init(_ definition: TaskStatusDefinition, size: Theme.Typography.Size = .label) {
        self.init(kind: definition.kind, color: definition.color, name: definition.name, size: size)
    }

    var body: some View {
        Image(systemName: TaskPresentation.icon(kind))
            .font(Theme.Typography.ui(size, weight: .semibold))
            .foregroundStyle(TaskPresentation.color(kind, custom: color))
            .accessibilityLabel(name ?? kind.title)
    }
}

struct TaskPriorityIcon: View {
    let priority: TaskPriority

    var body: some View {
        Image(systemName: TaskPresentation.icon(priority))
            .font(Theme.Typography.ui(.caption, weight: .bold))
            .foregroundStyle(TaskPresentation.color(priority))
            .frame(width: Theme.Row.iconColumn)
            .help("Priority: \(priority.title)")
            .accessibilityLabel("Priority \(priority.title)")
    }
}

/// Atanan kişinin baş harfli yuvarlağı.
struct TaskAvatar: View {
    let user: TaskUser
    var isMe = false

    private static var side: CGFloat { Theme.scaled(18) }

    var body: some View {
        Text(user.initials)
            .font(Theme.Typography.ui(.micro, weight: .bold))
            .foregroundStyle(isMe ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: Self.side, height: Self.side)
            .background(Circle().fill(isMe ? Theme.accentVivid : Theme.bgElevated))
            .overlay(Circle().stroke(Theme.border, lineWidth: Theme.Stroke.hairline))
            .help(isMe ? "\(user.name) (you)" : user.name)
            .accessibilityLabel(isMe ? "Assigned to you" : "Assigned to \(user.name)")
    }
}

/// Atananların üst üste binen avatarları — `limit`'i aşan kişiler `+N`.
struct TaskAvatarStack: View {
    let users: [TaskUser]
    var meID: String?
    var limit = 3

    var body: some View {
        HStack(spacing: -Theme.Spacing.xs) {
            ForEach(users.prefix(limit), id: \.id) { user in
                TaskAvatar(user: user, isMe: user.id == meID)
            }
            if users.count > limit {
                Text("+\(users.count - limit)")
                    .font(Theme.Typography.mono(.caption))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.leading, Theme.Spacing.sm)
            }
        }
        .help(TaskPresentation.assigneeNames(users, meID: meID))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Assigned to \(TaskPresentation.assigneeNames(users, meID: meID))")
    }
}

extension TaskPresentation {
    /// `You`, `Ada`, `Ada +2` — dar hücreler için.
    static func assigneesTitle(_ users: [TaskUser], meID: String?) -> String {
        guard let first = users.first else { return "Unassigned" }
        let name = first.id == meID ? "You" : first.name
        return users.count > 1 ? "\(name) +\(users.count - 1)" : name
    }

    /// Hepsinin adı — ipucu ve VoiceOver için.
    static func assigneeNames(_ users: [TaskUser], meID: String?) -> String {
        users.map { $0.id == meID ? "\($0.name) (you)" : $0.name }.joined(separator: ", ")
    }
}

/// Projenin adı — renk eşleşmesi Faz 3'te Lumi projesinden gelir.
struct TaskProjectChip: View {
    let project: TaskProjectRef

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "folder")
                .font(Theme.Typography.ui(.micro))
                .accessibilityHidden(true)
            Text(project.displayName)
                .lineLimit(1)
        }
        .font(Theme.Typography.mono(.caption))
        .foregroundStyle(Theme.textSecondary)
    }
}

/// Sunucunun bozuk gönderdiği task'in uyarısı.
struct TaskAttentionBadge: View {
    var body: some View {
        Badge(text: "Needs attention", color: Theme.warning)
            .help("The server sent a status missing from its catalog or a broken field. Moving the task writes a valid status.")
    }
}

/// Başlık şeridi ve detaydaki menülü buton: etiket + chevron, tıklayınca
/// `PopoverMenu` açılır.
struct TaskMenuButton<Label: View>: View {
    let items: () -> [PopoverMenu.Item]
    var isEnabled = true
    @ViewBuilder let label: () -> Label

    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: Theme.Spacing.xs) {
                label()
                if isEnabled {
                    Image(systemName: "chevron.down")
                        .font(Theme.Typography.ui(.micro, weight: .bold))
                        .foregroundStyle(Theme.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: Theme.Row.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle(foreground: Theme.textSecondary, hoverBackground: isEnabled ? Theme.bgElevated : .clear))
        .disabled(!isEnabled)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            PopoverMenu(items: items(), dismiss: { isOpen = false })
        }
    }
}
