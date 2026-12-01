import SwiftUI

/// Hızlı komut modalının sol listesindeki satır (karar 92): ad (boşsa
/// `Untitled`), kaydedilmemiş değişiklik noktası ve üretim sürerken ilerleme
/// göstergesi.
struct QuickCommandListRow: View {
    let title: String
    let icon: String
    /// Adın yanında soluk ek bilgi ("Not set").
    var detail: String?
    let isSelected: Bool
    let hasChanges: Bool
    let isGenerating: Bool
    let action: () -> Void

    private static let selectedBackgroundOpacity = 0.08

    var body: some View {
        HoverReader { isHovering in
            Button(action: action) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: icon)
                        .font(Theme.Typography.ui(.label))
                        .foregroundStyle(isSelected ? Theme.accentPrimary : Theme.textMuted)
                        .accessibilityHidden(true)
                    Text(displayTitle)
                        .font(Theme.Typography.mono(.body, weight: .medium))
                        .foregroundStyle(foreground(isHovering: isHovering))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let detail {
                        Text(detail)
                            .font(Theme.Typography.captionMono)
                            .foregroundStyle(Theme.textMuted)
                    }
                    Spacer(minLength: 0)
                    trailingMark
                }
                .padding(Theme.Spacing.md)
                .background(background(isHovering: isHovering))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var trailingMark: some View {
        if isGenerating {
            ProgressView().controlSize(.mini)
        } else if hasChanges {
            Circle().fill(Theme.warning)
                .frame(width: Theme.Spacing.sm, height: Theme.Spacing.sm)
                .help("Unsaved changes")
        }
    }

    private var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    private var accessibilityLabel: String {
        var parts = [displayTitle]
        if let detail { parts.append(detail) }
        if isGenerating { parts.append("generating") } else if hasChanges { parts.append("unsaved changes") }
        return parts.joined(separator: ", ")
    }

    private func foreground(isHovering: Bool) -> Color {
        if isSelected { return Theme.accentPrimary }
        return isHovering ? Theme.textPrimary : Theme.textSecondary
    }

    private func background(isHovering: Bool) -> Color {
        if isSelected { return Theme.accentVivid.opacity(Self.selectedBackgroundOpacity) }
        return isHovering ? Theme.bgElevated : .clear
    }
}
