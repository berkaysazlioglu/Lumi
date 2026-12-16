import AppKit
import LumiKit
import SwiftUI

/// Chat görseli (karar 192): dosya store'dan tembel çözülür (özgün dosya ya
/// da transkriptteki base64'ün önbellek kopyası), küçük resim ImageIO ile main
/// dışında üretilir ve önbelleklenir; en-boy oranı korunur, büyütülmez. Tık
/// görseli Lumi viewer'ında açar.
struct TerminalChatImageView: View {
    let image: TerminalChatImage
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    /// Metinde kalan `[Image #N]` — küçük resimde `#N` rozeti.
    var badge: Int?

    @Shell private var shell
    @State private var thumbnail: NSImage?
    @State private var file: URL?
    @State private var didFail = false

    /// Yükleme sırasında ayrılan kutunun en fazla oranı.
    private static let placeholderRatio = 0.5

    var body: some View {
        Button(action: open) { content }
            .buttonStyle(.plain)
            .disabled(file == nil)
            .help(file?.lastPathComponent ?? "Image")
            .accessibilityLabel(badge.map { "Image #\($0)" } ?? "Image")
            .task(id: image.id) { await load() }
    }

    private var content: some View {
        let size = displaySize
        return ZStack {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Theme.Chat.bubble
                if didFail {
                    Image(systemName: "photo")
                        .font(Theme.Chat.body)
                        .foregroundStyle(Theme.Chat.textMuted)
                } else {
                    LumiSpinner(color: Theme.Chat.textMuted)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Chat.imageRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Chat.imageRadius)
                .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
        )
        .overlay(alignment: .topLeading) {
            if let badge {
                Text("#\(badge)")
                    .font(Theme.Chat.caption.weight(.semibold))
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .padding(.horizontal, Theme.Spacing.sm)
                    .padding(.vertical, Theme.Spacing.xxs)
                    .background(Theme.Chat.background.opacity(Theme.Chat.pendingOpacity), in: Capsule())
                    .padding(Theme.Spacing.sm)
            }
        }
        .contentShape(Rectangle())
    }

    private var displaySize: CGSize {
        guard let thumbnail else {
            return CGSize(width: maxWidth * Self.placeholderRatio, height: maxHeight * Self.placeholderRatio)
        }
        return Self.fittedSize(thumbnail.size, maxWidth: maxWidth, maxHeight: maxHeight)
    }

    /// Kutuya sığdırılır, en-boy korunur, asla büyütülmez. Küçük resim kutunun
    /// iki katı piksel olarak üretildiği için piksel → nokta yarıya iner.
    static func fittedSize(_ pixels: CGSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return CGSize(width: maxWidth, height: maxHeight) }
        let natural = CGSize(width: pixels.width / 2, height: pixels.height / 2)
        let scale = min(maxWidth / natural.width, maxHeight / natural.height, 1)
        return CGSize(width: natural.width * scale, height: natural.height * scale)
    }

    private func load() async {
        guard let resolved = await shell.terminalChat.imageFile(for: image) else {
            didFail = true
            return
        }
        file = resolved
        let maxPixel = Int(max(maxWidth, maxHeight) * 2)
        thumbnail = await ThumbnailCache.thumbnail(for: resolved, maxPixel: maxPixel)
        didFail = thumbnail == nil
    }

    private func open() {
        guard let file else { return }
        shell.openImageFile(file)
    }
}

/// Bir mesajın görselleri — sığmayan alt satıra iner.
struct TerminalChatImageGrid: View {
    let images: [TerminalChatImage]
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    var badges: Set<Int> = []

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.sm) {
            ForEach(images) { image in
                TerminalChatImageView(
                    image: image,
                    maxWidth: maxWidth,
                    maxHeight: maxHeight,
                    badge: image.pasteNumber.flatMap { badges.contains($0) ? $0 : nil }
                )
            }
        }
    }
}
