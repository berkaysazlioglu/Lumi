import SwiftUI
import UIKit

/// Identifies the image opened full size.
struct ChatViewedImage: Identifiable {
    let id = UUID()
    let image: UIImage

    init?(_ data: Data) {
        guard let image = UIImage(data: data) else { return nil }
        self.image = image
    }
}

/// Full-screen image (decision 222): pinch or double-tap to zoom.
struct ChatImageViewer: View {
    let image: UIImage

    @Environment(\.dismiss) private var dismiss
    @State private var hasCopied = false

    var body: some View {
        ZoomableImage(image: image)
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .top) {
                HStack {
                    button("xmark", "Close") { dismiss() }
                    Spacer()
                    button(hasCopied ? "checkmark" : "doc.on.doc", "Copy image") {
                        UIPasteboard.general.image = image
                        hasCopied = true
                    }
                }
                .padding(.horizontal, 16)
            }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.5), in: Circle())
        }
        .accessibilityLabel(label)
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingImageScrollView { ZoomingImageScrollView(image: image) }
    func updateUIView(_ view: ZoomingImageScrollView, context: Context) {}
}

private final class ZoomingImageScrollView: UIScrollView, UIScrollViewDelegate {
    private static let maxZoom: CGFloat = 6
    private static let doubleTapZoom: CGFloat = 2.5

    private let imageView: UIImageView
    private var laidOutSize = CGSize.zero

    init(image: UIImage) {
        imageView = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = Self.maxZoom
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutSize else { return }
        // First layout or rotation: back to the whole image.
        laidOutSize = bounds.size
        zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        guard zoomScale <= 1 else { return setZoomScale(1, animated: true) }
        let point = tap.location(in: imageView)
        let size = CGSize(width: bounds.width / Self.doubleTapZoom, height: bounds.height / Self.doubleTapZoom)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
