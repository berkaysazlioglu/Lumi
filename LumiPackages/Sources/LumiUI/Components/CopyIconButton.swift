import AppKit
import SwiftUI

/// Metni panoya kopyalayan ikon butonu; kopyalayınca kısa bir süre tik gösterir.
struct CopyIconButton: View {
    private static let confirmation: Duration = .seconds(1.5)

    let text: String
    let label: String
    var size: Theme.Typography.Size = .caption
    var weight: Font.Weight = .bold
    var side: CGFloat? = IconButton.defaultSide
    var cornerRadius: CGFloat = Theme.Radius.sm
    /// Onay tikinin rengi; `nil` = butonun kendi tonu.
    var confirmedColor: Color?

    @State private var didCopy = false

    var body: some View {
        IconButton(
            systemName: didCopy ? "checkmark" : "doc.on.doc",
            label: didCopy ? "Copied" : label,
            size: size,
            weight: weight,
            side: side,
            cornerRadius: cornerRadius
        ) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            didCopy = true
        }
        .transformEnvironment(\.iconButtonTint) { tint in
            guard didCopy, let confirmedColor, let current = tint else { return }
            tint = IconButtonTint(
                rest: confirmedColor, hover: confirmedColor, hoverBackground: current.hoverBackground, fill: current.fill
            )
        }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: Self.confirmation)
            didCopy = false
        }
    }
}
