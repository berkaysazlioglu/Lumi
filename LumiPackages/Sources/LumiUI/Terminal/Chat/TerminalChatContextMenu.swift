import LumiKit
import LumiState
import SwiftUI

/// Mesajın sağ tık menüsü (karar 214). Liste başına tek yakalayıcı vardır; hangi
/// satırın üstünde olunduğu satır konumlarından bulunur.
struct TerminalChatContextMenuLayer: View {
    let conversationID: TerminalID
    let store: TerminalChatStore
    let documents: TerminalChatDocumentCache
    let positions: ChatRowPositions
    let rowsTop: CGFloat
    let selection: TerminalChatSelection
    /// Alt ajanın sohbeti: cevap, geri sarma ve alıntı yok.
    let isReadOnly: Bool

    @Shell private var shell
    @State private var target: Target?

    private struct Target: Equatable {
        let point: CGPoint
        let entryID: String?
        let selectedText: String?
    }

    var body: some View {
        RightClickCatcher { point in
            selection.dismiss()
            target = Target(
                point: point, entryID: positions.snapshot.row(at: point.y - rowsTop)?.id, selectedText: selection.text
            )
        }
        .popover(
            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
            attachmentAnchor: .rect(.rect(CGRect(origin: target?.point ?? .zero, size: .zero))),
            arrowEdge: .bottom
        ) {
            PopoverMenu(items: items, dismiss: { target = nil }, width: Self.width)
        }
        .accessibilityHidden(true)
    }

    private static var width: CGFloat { Theme.scaled(240) }
    /// Alt menüdeki en fazla kod bloğu / link.
    private static let referenceLimit = 12

    private var items: [PopoverMenu.Item] {
        let entry = target?.entryID.flatMap { id in store.session(for: conversationID)?.entries.first { $0.id == id } }
        let groups = [selectionItems, entry.map(referenceItems) ?? [], entry.map(messageItems) ?? [], viewItems]
        return Array(groups.filter { !$0.isEmpty }.joined(separator: [.divider]))
    }

    private var canWrite: Bool { !isReadOnly && store.composerAvailability(conversationID).acceptsInput }

    private var selectionItems: [PopoverMenu.Item] {
        guard let text = target?.selectedText else { return [] }
        var items: [PopoverMenu.Item] = [.action("Copy", icon: "doc.on.doc") { ToolsPasteboard.copy(text) }]
        if canWrite {
            items.append(.action("Add to Chat", icon: "text.quote") { store.addQuote(text, to: conversationID) })
        }
        return items
    }

    /// Mesajın içindeki kod blokları ve linkler; tekse doğrudan, çoksa alt menüde.
    private func referenceItems(_ entry: TerminalChatEntry) -> [PopoverMenu.Item] {
        guard entry.kind == .message, !entry.text.isEmpty else { return [] }
        let references = TerminalChatReferences(documents.document(for: entry, parser: shell.markdownParser))
        return [
            Self.item("Copy code", icon: "curlybraces", choices: references.codeBlocks.map { code in
                (Self.title(ofCode: code), { ToolsPasteboard.copy(code) })
            }),
            Self.item("Copy link", icon: "link", choices: references.links.map { link in
                (link.title.isEmpty ? link.destination : link.title, { ToolsPasteboard.copy(link.destination) })
            }),
        ].compactMap(\.self)
    }

    private func messageItems(_ entry: TerminalChatEntry) -> [PopoverMenu.Item] {
        guard !entry.copyText.isEmpty, !entry.isPending else { return [] }
        var items: [PopoverMenu.Item] = [
            .action("Copy message", icon: "doc.on.doc") { ToolsPasteboard.copy(entry.copyText) }
        ]
        guard entry.kind == .message, !isReadOnly else { return items }
        items.append(.action("Reply", icon: "arrowshape.turn.up.left", isEnabled: canWrite) {
            store.reply(to: entry.id, in: conversationID)
        })
        guard entry.author == .user else { return items }
        let isIdle = store.composerAvailability(conversationID) == .ready(isWorking: false)
        items.append(.action("Rewind to here", icon: "clock.arrow.circlepath", isEnabled: isIdle) {
            Task { await store.beginRewind(to: entry.id, in: conversationID) }
        })
        if !isIdle { items.append(.note("Available when chat is idle")) }
        return items
    }

    private var viewItems: [PopoverMenu.Item] {
        var items: [PopoverMenu.Item] = [
            .action("Find in chat", icon: "magnifyingglass") { store.openSearch(conversationID) }
        ]
        if !isReadOnly {
            items.append(.action("Show terminal", icon: "terminal") { store.toggle(conversationID) })
        }
        return items
    }

    private static func item(
        _ title: String, icon: String, choices: [(title: String, action: () -> Void)]
    ) -> PopoverMenu.Item? {
        guard let first = choices.first else { return nil }
        guard choices.count > 1 else { return .action(title, icon: icon, action: first.action) }
        return .submenu(title, icon: icon, items: choices.prefix(referenceLimit).map { .action($0.title, action: $0.action) })
    }

    private static func title(ofCode code: String) -> String {
        code.split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? "Code"
    }
}

extension ChatRowPositions.Snapshot {
    /// `y`'yi kapsayan satır; aradaki boşlukta `nil`.
    func row(at y: CGFloat) -> ChatRowPositions.Row? {
        firstRow(below: y).flatMap { $0.minY <= y ? $0 : nil }
    }
}
