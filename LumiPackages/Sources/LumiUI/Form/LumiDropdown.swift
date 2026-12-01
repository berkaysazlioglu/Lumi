import SwiftUI

/// Tema uyumlu açılır seçim (karar 58).
///
/// Native `Picker(.menu)` sistem görünümüyle (mavi chevron kutusu, açık gri
/// zemin) koyu modalın içinde yabancı duruyordu. Bu kontrol tetikleyicisini
/// `LumiTextInput` ile aynı dille çizer, listeyi `PopoverMenu` satırlarıyla
/// `DropdownPanel` içinde açar (ok ucu yok, genişlik en az alan kadar).
/// Liste tembel yüklenen kaynaklardan gelebilsin diye `onOpen` vardır; uzun
/// listelerde tetikleyici açıkken arama alanına dönüşür.
///
/// Durumlar `LumiSegmented` ile aynıdır: dinlenmede `bgDeep`, hover'da
/// `bgElevated` + parlayan chevron, açıkken accent kenarlık, pasifken
/// `Theme.Interaction.disabledOpacity` (hover yok). Liste açılınca seçili
/// satıra kayar — uzun listede (saat, dal) seçim görünür alanın dışında
/// kalıyordu.
struct LumiDropdown<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let label: String
        /// Satırın altında gösterilen açıklama (ör. "current branch").
        var detail: String?
        /// Etiketi kendi yüzüyle çizer (font ailesi önizlemesi) — hem listede
        /// hem seçiliyken tetikleyicide. `nil` → kontrolün yüzü.
        var font: Font?
        var id: String { label }
    }

    let options: [Option]
    @Binding var selection: Value
    var placeholder = "Select"
    /// Liste açıldığında bir kez çağrılır (tembel yükleme).
    var onOpen: (() -> Void)?
    /// Liste boşken gösterilen satır: yükleniyor / hata / sonuç yok.
    var emptyNote: String?
    /// Açıkken tetikleyici arama alanına dönüşsün mü; `nil` → seçenek sayısına
    /// göre (`searchThreshold`). Dar sayı seçicileri (saat) kapatır.
    var isSearchable: Bool?
    /// Listenin sabit genişliği (dar sayı seçicileri: saat, dakika); `nil` →
    /// en az tetikleyici ve `PopoverMenu.width` kadar, içerikle büyür.
    var listWidth: CGFloat?

    @State private var isPresented = false
    @State private var query = ""
    @State private var triggerWidth: CGFloat = 0
    @FocusState private var isSearchFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    /// Uzun dal listeleri ekranı kaplamasın.
    private static var maxListHeight: CGFloat { Theme.scaled(260) }
    /// Bu sayıdan uzun listelerde tetikleyici arama alanına dönüşür.
    private static var searchThreshold: Int { 8 }
    /// Aynı anda çizilen satır tavanı; gerisi arama ile daraltılır.
    private static var maxVisibleOptions: Int { 200 }

    var body: some View {
        trigger
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: DropdownTriggerWidth.self, value: geometry.size.width)
                }
            )
            .onPreferenceChange(DropdownTriggerWidth.self) { width in
                Task { @MainActor in triggerWidth = width }
            }
            .background(DropdownPanel(isPresented: $isPresented) { list })
            .opacity(isEnabled ? 1 : Theme.Interaction.disabledOpacity)
            .onChange(of: isPresented) { _, presented in
                query = ""
                isSearchFocused = presented && searchEnabled
                if presented { onOpen?() }
            }
    }

    private var searchEnabled: Bool { isSearchable ?? (options.count >= Self.searchThreshold) }

    @ViewBuilder
    private var trigger: some View {
        if isPresented && searchEnabled {
            chrome(isHovering: false) {
                TextField(selectedLabel, text: $query)
                    .textFieldStyle(.plain)
                    .font(Theme.Typography.bodyMono)
                    .foregroundStyle(Theme.textPrimary)
                    .focused($isSearchFocused)
                    .onSubmit { if let first = matches.first { select(first) } }
            } icon: {
                Image(systemName: "magnifyingglass")
            }
        } else {
            HoverReader { hovering in
                Button { isPresented = true } label: {
                    chrome(isHovering: hovering && isEnabled) {
                        Text(selectedLabel)
                            .font(selectedOption?.font ?? Theme.Typography.bodyMono)
                            .foregroundStyle(selectedOption == nil ? Theme.textMuted : Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                }
                .buttonStyle(.plain)
            }
            .accessibilityValue(selectedLabel)
        }
    }

    /// Tetikleyicinin ortak kabuğu (metin ve arama hâli aynı görünür).
    private func chrome<Body: View, Icon: View>(
        isHovering: Bool,
        @ViewBuilder content: () -> Body,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            content()
            Spacer(minLength: 0)
            icon()
                .font(Theme.Typography.caption)
                .foregroundStyle(isHovering || isPresented ? Theme.textSecondary : Theme.textMuted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isHovering ? Theme.bgElevated : Theme.bgDeep)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(isPresented ? Theme.accentVivid : Theme.border, lineWidth: Theme.Stroke.hairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .contentShape(Rectangle())
    }

    private var selectedOption: Option? { options.first { $0.value == selection } }
    private var selectedLabel: String { selectedOption?.label ?? placeholder }

    private var matches: [Option] {
        guard !query.isEmpty else { return options }
        return options.filter { $0.label.localizedCaseInsensitiveContains(query) }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                PopoverMenu(
                    items: items,
                    dismiss: { isPresented = false },
                    width: listWidth.map { max($0, triggerWidth) }
                )
            }
            .onAppear {
                // Panel ilk yerleşimini bitirince kaydır: `onAppear` anında
                // boyut henüz `fittingSize`'a oturmamış olabilir.
                guard let index = selectedIndex else { return }
                Task { @MainActor in proxy.scrollTo(index, anchor: .center) }
            }
        }
        .frame(maxHeight: Self.maxListHeight)
        .frame(minWidth: listWidth == nil ? max(triggerWidth, PopoverMenu.width) : nil, alignment: .leading)
        .background(Theme.bgElevated)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
    }

    /// Seçili seçeneğin listedeki satırı (`PopoverMenu` satırları konumla
    /// kimliklenir); aramasız listede seçenek sırasıyla aynıdır.
    private var selectedIndex: Int? {
        guard query.isEmpty else { return nil }
        return LumiDropdownSelection.rowIndex(
            of: selection,
            in: options.map(\.value),
            visibleLimit: Self.maxVisibleOptions
        )
    }

    private var items: [PopoverMenu.Item] {
        let matches = matches
        let shown = matches.prefix(Self.maxVisibleOptions)
        guard !shown.isEmpty else {
            return [.note(query.isEmpty ? (emptyNote ?? "No options") : "No matches for \"\(query)\"")]
        }
        var rows: [PopoverMenu.Item] = shown.map { option in
            .toggle(
                option.detail.map { "\(option.label)  ·  \($0)" } ?? option.label,
                isOn: option.value == selection,
                font: option.font,
                action: { select(option) }
            )
        }
        if matches.count > shown.count {
            rows.append(.note("\(matches.count - shown.count) more — keep typing to narrow the list"))
        }
        return rows
    }

    private func select(_ option: Option) {
        selection = option.value
        isPresented = false
    }
}

/// Seçili satırın konumu (saf, testlenebilir).
enum LumiDropdownSelection {
    /// `values` içinde `selection`'ın satırı; çizilen satır tavanının
    /// dışındaysa ya da seçim listede yoksa `nil` (kaydırılacak satır yok).
    static func rowIndex<Value: Hashable>(of selection: Value, in values: [Value], visibleLimit: Int) -> Int? {
        guard let index = values.firstIndex(of: selection), index < visibleLimit else { return nil }
        return index
    }
}

private struct DropdownTriggerWidth: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

#if DEBUG
#Preview("LumiDropdown") {
    VStack(spacing: Theme.Spacing.lg) {
        LumiDropdown(
            options: [
                .init(value: "main", label: "/main", detail: "current"),
                .init(value: "feature", label: "/main/feature"),
            ],
            selection: .constant("main")
        )
        LumiDropdown(
            options: [.init(value: "a", label: "Disabled")],
            selection: .constant("a")
        )
        .disabled(true)
    }
    .padding(Theme.Spacing.xxl)
    .frame(width: 360)
    .background(Theme.bgSurface)
}
#endif
