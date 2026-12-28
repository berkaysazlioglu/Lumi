import LumiKit
import LumiState
import SwiftUI

/// Composer'ın alt satırı (karar 214): `+` · izin modu · Plan | model · context ·
/// gönder. Yalnız ajandan bağımsız durumları çizer. Dar kartta sırayla küçülür;
/// en dar hâlde izin ve context `…` panelindedir — model ve gönder hep görünür.
struct TerminalChatComposerToolbar: View {
    let meta: TerminalMeta
    let store: TerminalChatStore
    let composer: TerminalChatComposer
    let send: TerminalChatSendState
    let onAttach: () -> Void
    let onSend: () -> Void
    /// Sohbetin sonuna çıktı düşüren komut gönderildi.
    let onCommandSent: () -> Void

    /// Yer daraldıkça artan sıkışma.
    private enum Fit: Int, CaseIterable, Comparable {
        case full
        /// Çip etiketleri ve effort adı gizlenir.
        case compact
        /// İzin modu, plan ve context `…` paneline iner.
        case overflow

        static func < (lhs: Fit, rhs: Fit) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    @State private var showsMore = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Fit.allCases, id: \.rawValue) { row($0) }
        }
    }

    private func row(_ fit: Fit) -> some View {
        HStack(spacing: Theme.Spacing.xxs) {
            TerminalChatIconButton(
                systemName: "plus", label: "Attach files", side: Theme.Chat.Dock.controlSide, size: .title, action: onAttach
            )
            if fit < .overflow {
                permission
                if permissionState?.isPlanMode == true { TerminalChatPlanChip(isCompact: fit == .compact, action: leavePlan) }
            } else if permissionState != nil || contextTokens != nil {
                moreButton
            }
            Spacer(minLength: 0)
            HStack(spacing: fit == .full ? Theme.Spacing.sm : Theme.Spacing.xxs) {
                model(isCompact: fit > .full)
                if fit < .overflow { context }
                TerminalChatSendButton(role: send.role, help: send.help, isEnabled: send.isEnabled, action: onSend)
            }
        }
        .frame(height: Theme.Chat.Dock.controlSide)
    }

    // MARK: - İzin ve plan

    private var permissionState: TerminalChatPermissionState? { store.permissionState(for: meta.id) }

    @ViewBuilder
    private var permission: some View {
        // Plan modunda yerini çip tutar: aynı simge iki kez çizilmez.
        if let permissionState, !permissionState.isPlanMode {
            TerminalChatPermissionPicker(state: permissionState, onPick: pickPermission)
        }
    }

    private func pickPermission(_ optionID: String) {
        Task { await store.pickPermission(optionID, in: meta.id) }
    }

    private func leavePlan() {
        Task {
            await store.leavePlanMode(meta.id)
            store.focusComposer(meta.id)
        }
    }

    // MARK: - Model

    @ViewBuilder
    private func model(isCompact: Bool) -> some View {
        if let state = store.modelState(for: meta.id) {
            TerminalChatModelPill(
                state: state, agentName: store.agentName(for: meta.id),
                pickedModelID: composer.pickedModelID, pickedEffortID: composer.pickedEffortID, isCompact: isCompact,
                onPickModel: { store.chooseModel($0, in: meta.id) },
                onPickEffort: { store.chooseEffort($0, in: meta.id) },
                onToggleFast: { Task { await store.toggleFast(meta.id) } },
                onClose: { store.focusComposer(meta.id) }
            )
        }
    }

    // MARK: - Context

    private var session: TerminalChatStore.Session? { store.session(for: meta.id) }
    private var contextTokens: Int? { session?.contextTokens }
    private var contextWindow: Int? { composer.contextWindow ?? session?.contextWindow }
    private var isIdle: Bool { store.composerAvailability(meta.id) == .ready(isWorking: false) && !composer.isSending }

    @ViewBuilder
    private var context: some View {
        if let contextTokens {
            TerminalChatContextRing(
                tokens: contextTokens, window: contextWindow, isIdle: isIdle, commands: contextCommands, onCommand: runCommand
            )
        }
    }

    private var contextCommands: [TerminalChatContextCard.Command] {
        let compact = TerminalChatContextCard.Command(
            title: "Compact conversation", icon: "rectangle.compress.vertical", text: "/" + TerminalChatSlashCommands.compactName
        )
        guard meta.chatProvider != .codex else { return [compact] }
        return [compact, .init(title: "Show details", icon: "chart.bar", text: "/context")]
    }

    private func runCommand(_ text: String) {
        Task { if await store.sendCommand(text, to: meta.id) { onCommandSent() } }
    }

    // MARK: - Dar kart

    private var moreButton: some View {
        TerminalChatIconButton(
            systemName: "ellipsis", label: "More chat controls", side: Theme.Chat.Dock.iconSide, size: .base
        ) { showsMore.toggle() }
            .popover(isPresented: $showsMore, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    if let permissionState {
                        TerminalChatPermissionList(state: permissionState) {
                            showsMore = false
                            pickPermission($0)
                        }
                        if permissionState.isPlanMode {
                            TerminalChatPlanChip(isCompact: false) {
                                showsMore = false
                                leavePlan()
                            }
                            .padding([.horizontal, .bottom], Theme.Spacing.lg)
                        }
                    }
                    if let contextTokens {
                        Rectangle().fill(Theme.Chat.Dock.separator).frame(height: Theme.Stroke.hairline)
                        TerminalChatContextCard(
                            tokens: contextTokens, window: contextWindow, isIdle: isIdle, commands: contextCommands
                        ) {
                            showsMore = false
                            runCommand($0)
                        }
                    }
                }
                .frame(width: Theme.Chat.Dock.permissionWidth)
                .background(Theme.Chat.popover)
            }
    }
}

/// Plan modu açıkken görünen çip; tık moddan çıkar.
struct TerminalChatPlanChip: View {
    let isCompact: Bool
    let action: () -> Void

    var body: some View {
        HoverReader { isHovering in
            Button(action: action) {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: isHovering ? "xmark" : "pencil.and.ruler")
                        .frame(width: Theme.Chat.Dock.glyphColumn)
                        .accessibilityHidden(true)
                    if !isCompact { Text("Plan") }
                }
                .font(Theme.Chat.Dock.control)
                .foregroundStyle(Theme.Chat.textStrong)
                .padding(.horizontal, Theme.Spacing.sm)
                .frame(height: Theme.Chat.Dock.chipHeight)
                .background(
                    isHovering ? Theme.Chat.hover : Theme.Chat.Dock.button, in: RoundedRectangle(cornerRadius: Theme.Radius.lg)
                )
                .contentShape(Rectangle())
                .fixedSize()
            }
            .buttonStyle(.plain)
        }
        .help("Exit plan mode")
        .accessibilityLabel("Plan mode — exit")
    }
}
