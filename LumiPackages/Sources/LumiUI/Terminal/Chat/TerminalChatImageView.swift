import AppKit
import LumiKit
import SwiftUI

/// Chat görseli (karar 192): dosya store'dan tembel çözülür (özgün dosya ya
/// da transkriptteki base64'ün önbellek kopyası), küçük resim ImageIO ile main
/// dışında üretilir ve önbelleklenir; en-boy oranı korunur, büyütülmez. Tık
/// görseli Lumi viewer'ında açar.
struct TerminalChatImageView: View {
    enum Shape {
        /// Sabit kare, görsel içine sığdırılır (kullanıcının ekleri).
        case tile(side: CGFloat)
        /// Görselin oranında, sınırları aşmadan (ajanın baktıkları).
        case fitted(maxWidth: CGFloat, maxHeight: CGFloat)
    }

    let image: TerminalChatImage
    let shape: Shape
    /// Metinde kalan `[Image #N]` — küçük resimde `#N` rozeti.
    var badge: Int?

    @Shell private var shell
    @State private var thumbnail: NSImage?
    @State private var file: URL?
    @State private var didFail = false

    init(image: TerminalChatImage, shape: Shape, badge: Int? = nil) {
        self.image = image
        self.shape = shape
        self.badge = badge
    }

    init(image: TerminalChatImage, maxWidth: CGFloat, maxHeight: CGFloat) {
        self.init(image: image, shape: .fitted(maxWidth: maxWidth, maxHeight: maxHeight))
    }

    /// Boyu bilinmeyen görselin ayrılan kutusu (4:3).
    private static let placeholderRatio: CGFloat = 4.0 / 3

    var body: some View {
        HoverReader { isHovering in
            Button(action: open) { content(isHovering: isHovering && file != nil) }
                .buttonStyle(.plain)
                .disabled(file == nil)
        }
        .help(name)
        .accessibilityLabel(badge.map { "Image #\($0)" } ?? "Image")
        .task(id: image.id) { await load() }
    }

    private var name: String {
        if didFail { return "Preview unavailable" }
        return image.pasteNumber == nil ? file?.lastPathComponent ?? "Image" : "Pasted image"
    }

    private func content(isHovering: Bool) -> some View {
        let size = displaySize
        return ZStack {
            Theme.Chat.background
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                Image(systemName: didFail ? "photo.badge.exclamationmark" : "photo")
                    .font(Theme.Chat.body)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Chat.rowRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Chat.rowRadius)
                .strokeBorder(isHovering ? Theme.Chat.textMuted : Theme.Chat.divider, lineWidth: Theme.Stroke.hairline)
        )
        .overlay(alignment: .topLeading) {
            if let badge {
                Text("#\(badge)")
                    .font(Theme.Chat.badge.weight(.semibold))
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.vertical, Theme.Spacing.xxxs)
                    .background(Theme.Chat.surface, in: Capsule())
                    .padding(Theme.Spacing.xs)
            }
        }
        .contentShape(Rectangle())
    }

    private var displaySize: CGSize {
        switch shape {
        case .tile(let side):
            return CGSize(width: side, height: side)
        case .fitted(let maxWidth, let maxHeight):
            guard let thumbnail else {
                return CGSize(width: min(maxWidth, maxHeight * Self.placeholderRatio), height: maxHeight)
            }
            return Self.fittedSize(thumbnail.size, maxWidth: maxWidth, maxHeight: maxHeight)
        }
    }

    private var maxSide: CGFloat {
        switch shape {
        case .tile(let side): side
        case .fitted(let maxWidth, let maxHeight): max(maxWidth, maxHeight)
        }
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
        let loaded = await ThumbnailCache.thumbnail(for: resolved, maxPixel: Int(maxSide * 2))
        withAnimation(Theme.Motion.standardOut) { thumbnail = loaded }
        didFail = loaded == nil
    }

    private func open() {
        guard let file else { return }
        shell.openImageFile(file)
    }
}

/// Mesaja eklenen görseller: 80pt'lik karolar.
struct TerminalChatImageTiles: View {
    let images: [TerminalChatImage]
    var badges: Set<Int> = []

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.sm) {
            ForEach(images) { image in
                TerminalChatImageView(
                    image: image,
                    shape: .tile(side: Theme.Chat.imageTileSide),
                    badge: image.pasteNumber.flatMap { badges.contains($0) ? $0 : nil }
                )
            }
        }
    }
}

/// Ajanın baktığı ya da ürettiği görseller; araç satırı kapalıyken de görünür.
struct TerminalChatImageStrip: View {
    let images: [TerminalChatImage]

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.lg) {
            ForEach(images) { image in
                TerminalChatImageView(
                    image: image,
                    shape: .fitted(maxWidth: Theme.Chat.toolImageWidth, maxHeight: Theme.Chat.toolImageHeight)
                )
            }
        }
    }
}
