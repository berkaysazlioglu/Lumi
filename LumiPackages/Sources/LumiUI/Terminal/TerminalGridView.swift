import LumiKit
import LumiState
import SwiftUI

/// Aktif repo'nun görünür terminal kartlarını GridLayoutMath frame'leriyle dizer.
/// `fit` viewport'a sığar (scroll yok); `scroll` min boyutu koruyup dikey scroll'lanır.
///
/// Grid yalnız kimlikleri ve sırayı bilir (karar 207): her kart kendi
/// terminalinin durumunu, seçimini ve dikkatini kendi hücresinden okur
/// (`TerminalGridCard`) — bir terminalin değişimi öteki kartları ve grid'in
/// kendisini yeniden hesaplatmaz.
struct TerminalGridView: View {
    let terminalIDs: [TerminalID]
    let layout: LumiKit.GridLayout
    let viewProvider: any TerminalViewProviding
    let onFocus: (TerminalID) -> Void
    let onMinimize: (TerminalID) -> Void
    let onMaximize: (TerminalID) -> Void
    let onClose: (TerminalID) -> Void
    /// Karar 97 Edit modu: kartlar sürüklenip başka kartın üstüne bırakılınca
    /// `onSwap` ile takas edilir; terminal gövdeleri tık almaz.
    var isArranging = false
    var onSwap: (TerminalID, TerminalID) -> Void = { _, _ in }
    var onEndArranging: () -> Void = {}
    /// Klavye odağı Edit modundayken başka bir yere geçti (⌘1–9, spawn,
    /// bildirim, Projects ajan satırı…): mod odağı geri ÇALMADAN biter — aksi
    /// hâlde tuşlar karartılmış terminale giderdi.
    var onArrangeFocusLost: () -> Void = {}

    /// `@GestureState`: jest iptal edilince ya da kart sürükleme sırasında
    /// kaldırılınca kendiliğinden sıfırlanır — bayat drop-target vurgusu kalmaz.
    @GestureState private var drag: ArrangeDrag?
    @FocusState private var isArrangeFocused: Bool

    private static let coordinateSpace = "terminalGrid"

    var body: some View {
        grid
            .focusable(isArranging)
            .focused($isArrangeFocused)
            .focusEffectDisabled()
            // Edit modunda klavye odağı terminalden alınır: Esc PTY'ye değil
            // moddan çıkışa gider.
            .onKeyPress(.escape) {
                guard isArranging else { return .ignored }
                onEndArranging()
                return .handled
            }
            .onChange(of: isArranging, initial: true) { _, arranging in
                isArrangeFocused = arranging
            }
            .onChange(of: isArrangeFocused) { wasFocused, isFocused in
                if wasFocused, !isFocused, isArranging { onArrangeFocusLost() }
            }
    }

    private var grid: some View {
        GeometryReader { geometry in
            let frames = GridLayoutMath.frames(
                layout: layout,
                container: geometry.size,
                visibleCount: terminalIDs.count
            )
            if layout.heightMode == .fit {
                placedCards(frames: frames)
            } else {
                ScrollView {
                    placedCards(frames: frames)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: GridLayoutMath.contentHeight(frames: frames),
                            alignment: .topLeading
                        )
                }
            }
        }
    }

    private func placedCards(frames: [CGRect]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(terminalIDs.enumerated()), id: \.element) { index, id in
                if index < frames.count {
                    let frame = frames[index]
                    let isDragged = drag?.id == id
                    TerminalGridCard(
                        id: id,
                        viewProvider: viewProvider,
                        onFocus: { onFocus(id) },
                        onMinimize: { onMinimize(id) },
                        onMaximize: { onMaximize(id) },
                        onClose: { onClose(id) },
                        arrangement: isArranging
                            ? .init(position: index + 1, isDropTarget: dropTargetID(frames: frames) == id)
                            : nil
                    )
                    .frame(width: frame.width, height: frame.height)
                    .scaleEffect(isDragged ? ArrangeDrag.liftScale : 1)
                    .offset(x: frame.minX, y: frame.minY)
                    .offset(isDragged ? drag?.translation ?? .zero : .zero)
                    .zIndex(isDragged ? 1 : 0)
                    .gesture(arrangeGesture(for: id, frames: frames), including: isArranging ? .all : .subviews)
                }
            }
        }
        .coordinateSpace(name: Self.coordinateSpace)
        // Yalnız Edit modunda: spawn/close/minimize'da animasyonlu frame, kare
        // başına terminal resize'ı (SIGWINCH) ve TUI titremesi demekti.
        .animation(isArranging ? Theme.Motion.standardEase : nil, value: terminalIDs)
    }

    // MARK: - Edit modu (karar 97)

    private func arrangeGesture(for id: TerminalID, frames: [CGRect]) -> some Gesture {
        DragGesture(coordinateSpace: .named(Self.coordinateSpace))
            .updating($drag) { value, state, _ in
                state = ArrangeDrag(id: id, translation: value.translation, location: value.location)
            }
            .onEnded { value in
                if let target = targetID(at: value.location, dragged: id, frames: frames) {
                    onSwap(id, target)
                }
            }
    }

    /// Süren sürüklemede imlecin üstünde durduğu kart.
    private func dropTargetID(frames: [CGRect]) -> TerminalID? {
        guard let drag else { return nil }
        return targetID(at: drag.location, dragged: drag.id, frames: frames)
    }

    /// Noktadaki (sürüklenenden farklı) kart.
    private func targetID(at location: CGPoint, dragged: TerminalID, frames: [CGRect]) -> TerminalID? {
        ArrangeDrag.targetIndex(at: location, frames: frames)
            .flatMap { terminalIDs.indices.contains($0) ? terminalIDs[$0] : nil }
            .flatMap { $0 == dragged ? nil : $0 }
    }
}

/// Edit modunda süren tek sürükleme (karar 97).
struct ArrangeDrag: Equatable {
    /// Tutulan kartın hafifçe büyümesi — "elde" olduğunu gösterir.
    static let liftScale: CGFloat = 1.03

    let id: TerminalID
    let translation: CGSize
    /// Grid koordinatında imleç — bırakma hedefi buradan çözülür.
    let location: CGPoint

    /// Noktayı içeren kartın indeksi; boşluğa bırakılırsa nil (takas yok).
    static func targetIndex(at location: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(location) }
    }
}

/// Grid'deki tek kartın durumu: terminalinin hücresini okur ve kartı kurar
/// (karar 207). Terminal ölmüşse (yapı güncellenmeden bir an önce) boş çizilir.
private struct TerminalGridCard: View {
    let id: TerminalID
    let viewProvider: any TerminalViewProviding
    let onFocus: () -> Void
    let onMinimize: () -> Void
    let onMaximize: () -> Void
    let onClose: () -> Void
    let arrangement: TerminalCardView.Arrangement?

    @Shell private var shell

    var body: some View {
        if let cell = shell.terminals.cell(for: id) {
            TerminalCardView(
                meta: cell.meta,
                isActive: cell.isActive,
                isStalled: cell.isStalled,
                isAwaitingDecision: cell.isAwaitingDecision,
                needsAttention: cell.needsAttention,
                viewProvider: viewProvider,
                onFocus: onFocus,
                onMinimize: onMinimize,
                onMaximize: onMaximize,
                onClose: onClose,
                arrangement: arrangement
            )
        }
    }
}

/// Terminal kartı: ortak kart çerçevesi (`TerminalCardChrome`) + ortak header
/// (`TerminalCardHeader`) + canlı terminal. Başlık `TerminalMeta.displayTitle`.
struct TerminalCardView: View {
    let meta: TerminalMeta
    let isActive: Bool
    var isStalled = false
    var isAwaitingDecision = false
    var needsAttention = false
    let viewProvider: any TerminalViewProviding
    let onFocus: () -> Void
    let onMinimize: () -> Void
    let onMaximize: () -> Void
    let onClose: () -> Void
    /// Karar 97: Edit modundaysa kartın sıra bilgisi; normal modda nil.
    var arrangement: Arrangement?

    struct Arrangement: Equatable {
        /// Görünür sıradaki yeri (1 tabanlı) — ⌘ indeksinin karşılığı.
        let position: Int
        /// Sürüklenen kart şu an bunun üstünde: bırakılırsa takas olur.
        let isDropTarget: Bool
    }

    var body: some View {
        TerminalCardChrome(
            isActive: isActive || arrangement?.isDropTarget == true,
            needsAttention: needsAttention,
            terminalID: meta.id
        ) {
            TerminalCardHeader(
                meta: meta,
                isActive: isActive,
                isStalled: isStalled,
                isAwaitingDecision: isAwaitingDecision,
                needsAttention: needsAttention,
                style: .grid,
                zoomIcon: "arrow.up.left.and.arrow.down.right",
                zoomLabel: "Maximize \(meta.displayTitle)",
                onZoom: onMaximize,
                onMinimize: onMinimize,
                onClose: onClose,
                onTap: onFocus,
                isArranging: arrangement != nil
            )
        } content: {
            TerminalHostView(terminalID: meta.id, provider: viewProvider)
                .id(meta.id)
                .padding(Theme.Spacing.md)
                .allowsHitTesting(arrangement == nil)
                .overlay(alignment: .topTrailing) {
                    // Karar 144: Edit modunda karartma çubuğun da üstüne iner.
                    TerminalSearchOverlay(terminalID: meta.id)
                }
                // Karar 152: chat görünümü terminalin üstünü tümüyle örter.
                .overlay { TerminalChatOverlay(meta: meta) }
                .overlay {
                    if let arrangement {
                        ArrangeCardOverlay(position: arrangement.position)
                    }
                }
        }
    }
}

/// Edit modunda terminal gövdesinin üstü: karartma + sıra rozeti + tutamaç.
/// Overlay hit-test'i terminale geçirmez — sürükleme kartın her yerinden başlar.
private struct ArrangeCardOverlay: View {
    /// Terminal içeriği tanınacak kadar görünür kalsın, rozet öne çıksın.
    static let dimOpacity = 0.55

    let position: Int

    var body: some View {
        ZStack {
            Theme.bgDeep.opacity(Self.dimOpacity)
            VStack(spacing: Theme.Spacing.sm) {
                Text("\(position)")
                    .font(Theme.Typography.mono(.display, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(Theme.Typography.ui(.body))
                    .foregroundStyle(Theme.textMuted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position \(position). Drag onto another terminal to swap.")
        }
        .contentShape(Rectangle())
    }
}
