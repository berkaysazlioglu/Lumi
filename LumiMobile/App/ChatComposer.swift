import PhotosUI
import SwiftUI
import LumiMobileKit
import LumiWire

/// The chat's message box: text plus images (decision 222).
struct ChatComposer: View {
    let model: AppModel
    let sessionId: String
    @FocusState.Binding var isFocused: Bool

    @Environment(\.tuiStyle) private var style
    @State private var draft = ""
    @State private var images: [DraftImage] = []
    @State private var preparing = 0
    @State private var isSending = false
    @State private var notice: String?
    @State private var showsPhotos = false
    @State private var picked: [PhotosPickerItem] = []

    private struct DraftImage: Identifiable {
        let id = UUID()
        let image: RemotePastedImage
        let thumbnail: UIImage
    }

    private static let thumbnailSize: CGFloat = 56

    private var room: Int { AppModel.maxImagesPerMessage - images.count - preparing }
    private var canSend: Bool { !isSending && preparing == 0 && (!draft.isEmpty || !images.isEmpty) }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if let status { statusRow(status) }
            if !images.isEmpty { thumbnails }
            HStack(spacing: 8) {
                attachMenu
                TextField("Message…", text: $draft, axis: .vertical)
                    .font(style.swiftUIFont)
                    .lumiField()
                    .lineLimit(1...5)
                    .focused($isFocused)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").imageScale(.large)
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(LumiPalette.background)
        .photosPicker(isPresented: $showsPhotos, selection: $picked, maxSelectionCount: max(1, room),
                      matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            add(items.map { item in { try? await item.loadTransferable(type: Data.self) } })
        }
    }

    // MARK: Parts

    private var status: String? {
        if isSending { return "Sending images…" }
        return preparing > 0 ? "Preparing images…" : notice
    }

    private func statusRow(_ text: String) -> some View {
        HStack(spacing: 6) {
            if isSending || preparing > 0 { ProgressView().controlSize(.mini) }
            Text(text).font(.caption)
            Spacer(minLength: 0)
        }
        .foregroundStyle(LumiPalette.textSecondary)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var attachMenu: some View {
        Menu {
            Button { showsPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            Button(action: pasteImage) { Label("Paste Image", systemImage: "doc.on.clipboard") }
        } label: {
            Image(systemName: "plus.circle").imageScale(.large)
        }
        .disabled(room <= 0 || isSending)
        .accessibilityLabel("Add image")
    }

    private var thumbnails: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(images) { item in
                    Image(uiImage: item.thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(alignment: .topTrailing) {
                            Button { images.removeAll { $0.id == item.id } } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                                    .padding(2)
                            }
                            .accessibilityLabel("Remove image")
                        }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Adding

    private func pasteImage() {
        guard let image = UIPasteboard.general.image, let data = image.pngData() else {
            notice = "There is no image on the clipboard."
            return
        }
        add([{ data }])
    }

    /// Shrinks each image to what the relay carries, off the main thread and in order.
    private func add(_ sources: [@MainActor () async -> Data?]) {
        let accepted = sources.prefix(max(0, room))
        notice = accepted.count < sources.count ? "Up to \(AppModel.maxImagesPerMessage) images per message." : nil
        preparing += accepted.count
        Task {
            for source in accepted {
                let item = await Self.prepare(await source())
                preparing -= 1
                if let item { images.append(item) } else { notice = "An image couldn't be read." }
            }
        }
    }

    private nonisolated static func prepare(_ data: Data?) async -> DraftImage? {
        guard let data, let image = RemoteImageEncoder.encode(data), let full = UIImage(data: image.data) else { return nil }
        let side = await thumbnailSize * 3
        let scale = side / max(1, min(full.size.width, full.size.height))
        let size = CGSize(width: full.size.width * scale, height: full.size.height * scale)
        return DraftImage(image: image, thumbnail: await full.byPreparingThumbnail(ofSize: size) ?? full)
    }

    // MARK: Sending

    private func send() {
        guard canSend else { return }
        notice = nil
        let text = draft
        let sent = images
        draft = ""
        images = []
        guard !sent.isEmpty else {
            // Write text → settle → send Enter via a SEPARATE path (submitText).
            // A combined `text\r` in a single write does not submit in the Claude TUI.
            model.submitText(sessionId, text)
            return
        }
        isSending = true
        Task {
            let outcome = await model.sendMessage(sessionId, text: text, images: sent.map(\.image))
            isSending = false
            guard case .failed(let message, let keepsDraft) = outcome else { return }
            notice = message
            guard keepsDraft else { return }
            // Whatever was typed meanwhile stays, after the message that did not go out.
            draft = [text, draft].filter { !$0.isEmpty }.joined(separator: "\n")
            images = sent + images
        }
    }
}
