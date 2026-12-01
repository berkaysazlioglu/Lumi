import LumiKit
import SwiftUI

/// Aktif checkout'un favori dosyaları (karar 107). Üretim bölgesinde hızlı
/// komutların (karar 96) SOLUNDA, aynı çerçeveli/dolgusuz dilde durur:
/// `☆ Files ⌄` tıklanınca favoriler alt alta listelenir. Dar pencerede
/// (`ToolbarDensity.compact`) `☆ ⌄`'ya iner.
public struct FavoriteFilesToolbarItem: View {
    @Shell private var shell
    @Environment(\.toolbarDensity) private var density
    @State private var isMenuOpen = false

    public init() {}

    public var body: some View {
        if let target = QuickCommandTarget.active(in: shell) {
            Button { isMenuOpen.toggle() } label: {
                ToolbarControlLabel(icon: "star", title: "Files", showsTitle: density.showsLabels, hasChevron: true)
            }
            .buttonStyle(ToolbarControlStyle.outlined())
            .toolbarControlOutline()
            .help("Favorite files")
            .accessibilityLabel("Favorite files")
            .popover(isPresented: $isMenuOpen, arrowEdge: .bottom) {
                FavoriteFilesMenu(
                    projectPath: target.projectPath,
                    checkoutPath: target.context.path,
                    isCheckoutMissing: target.isMissing,
                    dismiss: { isMenuOpen = false }
                )
            }
        }
    }
}
