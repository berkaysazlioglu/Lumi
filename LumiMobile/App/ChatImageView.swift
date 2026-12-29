import SwiftUI
import UIKit
import LumiMobileKit

/// What an image row needs from its chat (decision 222).
struct ChatImageContext {
    let sessionId: String
    /// A row that failed while the Mac was away asks again once it is back.
    let isOnline: Bool
    let load: @MainActor (String) async -> Data?
    let open: @MainActor (Data) -> Void
}

private struct ChatImageContextKey: EnvironmentKey {
    static var defaultValue: ChatImageContext? { nil }
}

extension EnvironmentValues {
    var chatImages: ChatImageContext? {
        get { self[ChatImageContextKey.self] }
        set { self[ChatImageContextKey.self] = newValue }
    }
}

/// One image of a message, asked from the Mac when its row appears. The height never
/// changes, so an arriving image does not move the text being read.
struct ChatImageView: View {
    let id: String

    @Environment(\.chatImages) private var context
    @State private var thumbnail: UIImage?
    @State private var data: Data?
    @State private var hasFailed = false
    @State private var round = 0

    private static let height: CGFloat = 160
    private nonisolated static let maxThumbnailPixels: CGFloat = 1000

    private struct LoadKey: Equatable {
        let id: String
        let round: Int
        let isOnline: Bool
    }

    var body: some View {
        Group {
            if let image = thumbnail ?? cached {
                Button { openFullSize() } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Image")
                .accessibilityHint("Opens the image full size")
            } else if hasFailed {
                Button { round += 1 } label: {
                    Label("Couldn't load image · Tap to retry", systemImage: "photo")
                        .font(.caption)
                        .foregroundStyle(LumiPalette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .background(LumiPalette.elevated, in: RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(LumiPalette.elevated)
                    .overlay { ProgressView() }
                    .accessibilityLabel("Loading image")
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: LoadKey(id: id, round: round, isOnline: context?.isOnline ?? false)) { await load() }
    }

    private var cacheKey: NSString { "\(context?.sessionId ?? "")|\(id)" as NSString }
    private var cached: UIImage? { ChatThumbnails.shared.object(forKey: cacheKey) }

    private func load() async {
        guard thumbnail == nil, cached == nil, let context else { return }
        hasFailed = false
        let loaded = await context.load(id)
        let image = await Self.thumbnail(of: loaded)
        guard !Task.isCancelled else { return }
        guard let image else { hasFailed = true; return }
        ChatThumbnails.shared.setObject(image, forKey: cacheKey)
        data = loaded
        thumbnail = image
    }

    private func openFullSize() {
        guard let context else { return }
        if let data { context.open(data); return }
        // Drawn from the thumbnail cache: the bytes are in the phone's image cache.
        Task {
            guard let loaded = await context.load(id) else { return }
            data = loaded
            context.open(loaded)
        }
    }

    private nonisolated static func thumbnail(of data: Data?) async -> UIImage? {
        guard let data, let image = UIImage(data: data) else { return nil }
        let scale = min(1, maxThumbnailPixels / max(image.size.width, image.size.height, 1))
        return await image.byPreparingThumbnail(ofSize: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    }
}

/// Decoded thumbnails: rows leaving and re-entering the lazy list draw at once.
@MainActor
private enum ChatThumbnails {
    static let shared: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 40
        return cache
    }()
}
