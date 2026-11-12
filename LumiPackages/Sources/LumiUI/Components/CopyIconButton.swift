import AppKit
import SwiftUI

/// Metni panoya kopyalayan ikon butonu; kopyalayınca kısa bir süre tik gösterir.
struct CopyIconButton: View {
    private static let confirmation: Duration = .seconds(1.5)

    let text: String
    let label: String

    @State private var didCopy = false

    var body: some View {
        IconButton(
            systemName: didCopy ? "checkmark" : "doc.on.doc",
            label: didCopy ? "Copied" : label,
            size: .caption
        ) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            didCopy = true
        }
        .task(id: didCopy) {
            guard didCopy else { return }
            try? await Task.sleep(for: Self.confirmation)
            didCopy = false
        }
    }
}
