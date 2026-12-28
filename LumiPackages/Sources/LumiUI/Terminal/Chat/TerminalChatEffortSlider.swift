import LumiState
import SwiftUI

/// Effort kaydırıcısı: hap biçimli iz, seviyelerde durak noktaları, büyük
/// tutamak. Tık ya da sürükleme en yakın durağa oturur ve bırakınca seçer.
struct TerminalChatEffortSlider: View {
    let efforts: [TerminalChatOption]
    let currentID: String?
    let onPick: (String) -> Void

    @State private var dragged: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: Int? { efforts.firstIndex { $0.id == currentID } }
    private var shown: Int? { dragged ?? current }

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            // Sabit genişlik: etiket değişince iz oynamaz.
            Text(shown.map { efforts[$0].title } ?? "Default")
                .font(Theme.Chat.Dock.control.weight(.medium))
                .foregroundStyle(Theme.Chat.textStrong)
                .lineLimit(1)
                .frame(width: Theme.Chat.Dock.effortLabelWidth, alignment: .leading)
            GeometryReader { geometry in track(width: geometry.size.width) }
                .frame(height: Theme.Chat.Dock.thumbSide)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Effort")
        .accessibilityValue(shown.map { efforts[$0].title } ?? "Default")
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1)
        }
    }

    private func track(width: CGFloat) -> some View {
        let thumb = Theme.Chat.Dock.thumbSide
        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Theme.Chat.Dock.track)
                .frame(height: Theme.Chat.Dock.trackHeight)
            if let shown {
                Capsule()
                    .fill(Theme.Chat.accent)
                    .frame(width: center(of: shown, width: width) + Theme.Chat.Dock.trackHeight / 2, height: Theme.Chat.Dock.trackHeight)
            }
            ForEach(efforts.indices, id: \.self) { index in
                Circle()
                    .fill(index < shown ?? 0 ? Theme.Chat.Dock.track : Theme.Chat.Dock.trackStop)
                    .frame(width: Theme.Chat.Dock.trackStopSide, height: Theme.Chat.Dock.trackStopSide)
                    .offset(x: center(of: index, width: width) - Theme.Chat.Dock.trackStopSide / 2)
            }
            if let shown {
                Circle()
                    .fill(Theme.Chat.popover)
                    .overlay(Circle().strokeBorder(Theme.Chat.textMuted, lineWidth: Theme.Stroke.hairline))
                    .frame(width: thumb, height: thumb)
                    .offset(x: center(of: shown, width: width) - thumb / 2)
            }
        }
        .frame(height: thumb)
        .animation(reduceMotion ? nil : Theme.Chat.Dock.slider, value: shown)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { dragged = Self.index(at: $0.location.x, width: width, count: efforts.count) }
                .onEnded { value in
                    pick(Self.index(at: value.location.x, width: width, count: efforts.count))
                    dragged = nil
                }
        )
    }

    private func pick(_ index: Int) {
        guard index != current else { return }
        onPick(efforts[index].id)
    }

    private func step(_ delta: Int) {
        guard let current, efforts.indices.contains(current + delta) else { return }
        pick(current + delta)
    }

    private func center(of index: Int, width: CGFloat) -> CGFloat {
        Self.center(of: index, width: width, count: efforts.count)
    }

    /// Durakların merkezi: uçlarda tutamak izin içinde kalır.
    static func center(of index: Int, width: CGFloat, count: Int) -> CGFloat {
        let radius = Theme.Chat.Dock.thumbSide / 2
        guard count > 1 else { return radius }
        return radius + CGFloat(index) * (width - 2 * radius) / CGFloat(count - 1)
    }

    static func index(at x: CGFloat, width: CGFloat, count: Int) -> Int {
        let radius = Theme.Chat.Dock.thumbSide / 2
        guard count > 1, width > 2 * radius else { return 0 }
        let fraction = (x - radius) / (width - 2 * radius)
        return min(max(Int((fraction * CGFloat(count - 1)).rounded()), 0), count - 1)
    }
}
