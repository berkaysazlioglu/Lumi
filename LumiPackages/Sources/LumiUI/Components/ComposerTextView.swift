import AppKit
import LumiKit
import SwiftUI

/// Chat mesaj kutusunun metin alanı — uzak chat (karar 143 ek) ve terminal
/// chat'i (karar 192) paylaşır.
///
/// SwiftUI'nin dikey `TextField`'ı yerine sarılmış bir `NSTextView`: ↩ gönderir, ⇧↩ / ⌥↩
/// alt satıra iner, IME kompozisyonu sürerken ↩ göndermez, ⌘A tümünü seçer, yapıştırma
/// düz metindir ve çok satırlı yapıştırma anında yerleşir (dikey `TextField` her satırda
/// yeniden ölçüldüğü için birkaç satırlık yapıştırmada saniyelerce donuyordu).
/// Yüksekliği 1…`maxLines` satır arasında içerikle büyür, sonra kayar.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    var textColor: NSColor = Theme.NS.textPrimary
    let maxLines: Int
    /// Boşken de bu kadar satır yüksek (karar 214).
    var minLines = 1
    /// Satır sayısının yanında ikinci üst sınır: kartın yüksekliğinden türer.
    var maxHeight: CGFloat = .infinity
    var lineSpacing: CGFloat = 0
    /// Her artışta alan odaklanır.
    var focusRequest = 0
    /// Görünür olunca bir kez odaklanır. Arka plandaki bir kartın alanı
    /// klavyeyi aktif terminalden almasın diye kapatılabilir (karar 195).
    var focusesWhenShown = true
    let onSubmit: () -> Void
    let onEscape: () -> Bool
    /// Doluysa ↩'in bütün birleşimlerine (⌘↩ dahil) bu karar verir; `false` =
    /// yeni satır açılır. Boşken düz ↩ `onSubmit`'tir.
    var onReturn: ((TerminalChatReturnKey) -> Bool)?
    /// ⇧↑ (1) / ⇧↓ (−1); `true` = tüketildi, seçim genişlemez.
    var onShiftArrow: ((Int) -> Bool)?
    /// Doluysa panodaki / bırakılan görseller metin yerine buraya gider.
    var onImages: (([PasteboardImages.Item]) -> Void)?
    /// Açık bir menü (chat'in `/` menüsü) tuşu tüketirse `true` döner; o zaman
    /// alan tuşu işlemez (karar 196).
    var onMenuKey: ((ComposerMenuKey) -> Bool)?
    /// Doluysa yapıştırılan / bırakılan DOSYALAR (görsel dahil) buraya gider
    /// (karar 211).
    var onFiles: (([URL]) -> Void)?
    /// İmleç taşındı (UTF-16 konumu) — `@dosya` menüsü bunu izler.
    var onCaret: ((Int) -> Void)?
    /// Dışarıdan yazılan metinde imlecin konacağı yer; uygulanınca bildirilir.
    var requestedCaret: Int?
    var onCaretApplied: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> ComposerScrollView {
        let scrollView = ComposerScrollView(maxLines: maxLines)
        let textView = scrollView.textView
        textView.delegate = context.coordinator
        textView.font = font
        textView.textColor = textColor
        textView.insertionPointColor = textColor
        textView.string = text
        scrollView.applyLineSpacing(lineSpacing)
        configure(scrollView)
        scrollView.focusWhenShown = focusesWhenShown
        context.coordinator.lastFocusRequest = focusRequest
        return scrollView
    }

    private func configure(_ scrollView: ComposerScrollView) {
        let textView = scrollView.textView
        textView.onImages = onImages
        textView.onFiles = onFiles
        textView.onReturn = onReturn
        scrollView.setLimits(minLines: minLines, maxHeight: maxHeight)
    }

    func updateNSView(_ scrollView: ComposerScrollView, context: Context) {
        context.coordinator.parent = self
        let textView = scrollView.textView
        configure(scrollView)
        if textView.font != font {
            textView.font = font
            scrollView.invalidateIntrinsicContentSize()
        }
        scrollView.applyLineSpacing(lineSpacing)
        if textView.textColor != textColor {
            textView.textColor = textColor
            textView.insertionPointColor = textColor
        }
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            scrollView.focusSoon()
        }
        // Gönderim taslağı boşaltır; yazım sırasında metin zaten aynıdır.
        guard !textView.hasMarkedText() else { return }
        let isReplaced = textView.string != text
        if isReplaced {
            context.coordinator.isReplacingText = true
            textView.string = text
            scrollView.applyLineSpacing(lineSpacing, force: true)
            context.coordinator.isReplacingText = false
            scrollView.invalidateIntrinsicContentSize()
        }
        guard isReplaced || requestedCaret != nil else { return }
        // Dışarıdan yazılan metinde (komut / dosya tamamlama) imleç istenen
        // yerde, yoksa sonda durur.
        let end = (text as NSString).length
        let caret = NSRange(location: min(requestedCaret ?? end, end), length: 0)
        textView.setSelectedRange(caret)
        textView.scrollRangeToVisible(caret)
        guard requestedCaret != nil else { return }
        let applied = onCaretApplied
        DispatchQueue.main.async { applied() }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        var lastFocusRequest = 0
        /// Metin dışarıdan yazılıyor: ara imleç konumu bildirilmez.
        var isReplacingText = false

        init(parent: ComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            (textView.enclosingScrollView as? ComposerScrollView)?.invalidateIntrinsicContentSize()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isReplacingText, let onCaret = parent.onCaret,
                  let textView = notification.object as? NSTextView else { return }
            onCaret(textView.selectedRange().location)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // IME kompozisyonu: ↩ adayı onaylar, mesajı göndermez.
            guard !textView.hasMarkedText() else { return false }
            if let key = ComposerMenuKey(selector: selector), parent.onMenuKey?(key) == true { return true }
            switch selector {
            case #selector(NSResponder.moveUpAndModifySelection(_:)):
                return stepsWithShiftArrow(textView) && parent.onShiftArrow?(1) == true
            case #selector(NSResponder.moveDownAndModifySelection(_:)):
                return stepsWithShiftArrow(textView) && parent.onShiftArrow?(-1) == true
            case #selector(NSResponder.insertNewline(_:)):
                // ⇧↩ alt satır; düz ↩ gönderir (⌥↩ zaten `insertNewlineIgnoringFieldEditor`).
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onSubmit()
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                return parent.onEscape()
            default:
                return false
            }
        }

        /// Çok satırlı ya da seçili metinde ⇧↑ / ⇧↓ seçimindir.
        private func stepsWithShiftArrow(_ textView: NSTextView) -> Bool {
            textView.selectedRange().length == 0 && !textView.string.contains("\n")
        }
    }
}

/// Composer'ın üstünde açık bir menünün dinlediği tuşlar.
enum ComposerMenuKey {
    case up
    case down
    case tab
    case enter
    case escape

    @MainActor
    init?(selector: Selector) {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): self = .up
        case #selector(NSResponder.moveDown(_:)): self = .down
        case #selector(NSResponder.insertTab(_:)): self = .tab
        case #selector(NSResponder.cancelOperation(_:)): self = .escape
        case #selector(NSResponder.insertNewline(_:)):
            // ⇧↩ alt satırdır; menü yalnız düz ↩'i görür.
            guard NSApp.currentEvent?.modifierFlags.contains(.shift) != true else { return nil }
            self = .enter
        default: return nil
        }
    }
}

/// ⌘V ve sürükle-bırakta görseli (ve istenirse her dosyayı) metin yerine eke
/// çeviren metin görünümü.
final class ComposerNSTextView: NSTextView {
    var onImages: (([PasteboardImages.Item]) -> Void)?
    var onFiles: (([URL]) -> Void)?
    var onReturn: ((TerminalChatReturnKey) -> Bool)?
    /// Testte kullanıcının panosuna dokunulmasın diye değiştirilebilir.
    var pasteboard = NSPasteboard.general

    private static let returnKeyCodes: Set<UInt16> = [36, 76]

    /// Tab, açık bir modalın altındaki kutuya geçmesin: yazılan görünmeyen
    /// taslağa gider, ↩ onu ajana yollardı.
    override var canBecomeKeyView: Bool {
        super.canBecomeKeyView && !ModalKeyboardSink.isOpen(over: self)
    }

    /// `nil` = ↩ değil ya da IME kompozisyonu sürüyor (↩ adayı onaylar).
    private func returnKey(_ event: NSEvent) -> TerminalChatReturnKey? {
        guard onReturn != nil, Self.returnKeyCodes.contains(event.keyCode), !hasMarkedText() else { return nil }
        let flags = event.modifierFlags
        return TerminalChatReturnKey(
            isCommand: flags.contains(.command), isShift: flags.contains(.shift),
            isOption: flags.contains(.option), isRepeat: event.isARepeat
        )
    }

    override func keyDown(with event: NSEvent) {
        guard let key = returnKey(event), let onReturn else { return super.keyDown(with: event) }
        if !onReturn(key) { insertNewlineIgnoringFieldEditor(nil) }
    }

    /// ⌘'li tuşlar `keyDown`'a hiç gelmez; yalnız odaktaki alan alır.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.modifierFlags.contains(.command),
              let key = returnKey(event), let onReturn else { return super.performKeyEquivalent(with: event) }
        return onReturn(key)
    }

    private static let fileURLsOnly: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]

    /// Dosya taşıyan pano `onFiles`'a gider; `true` = tüketildi.
    private func takeFiles(from pasteboard: NSPasteboard) -> Bool {
        guard let onFiles else { return false }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: Self.fileURLsOnly) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onFiles(urls)
        return true
    }

    /// Panoda metin değil, bu kutunun eke çevireceği bir şey var.
    var hasPastableAttachment: Bool {
        let hasFiles = pasteboard.canReadObject(forClasses: [NSURL.self], options: Self.fileURLsOnly)
        return hasFiles && (onFiles != nil || onImages != nil) || onImages != nil && PasteboardImages.hasImageData(pasteboard)
    }

    /// ⌘V menüden geçer ve düz metin alanı yalnız görsel taşıyan panoda (ekran
    /// görüntüsü) Paste'i pasif sayar: `paste` hiç çağrılmıyordu.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard item.action == #selector(NSText.paste(_:)) else { return super.validateUserInterfaceItem(item) }
        return isEditable && (hasPastableAttachment || pasteboard.availableType(from: readablePasteboardTypes) != nil)
    }

    override func paste(_ sender: Any?) {
        if takeFiles(from: pasteboard) { return }
        if let onImages {
            let items = PasteboardImages.items(from: pasteboard)
            if !items.isEmpty {
                onImages(items)
                return
            }
        }
        super.paste(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if takeFiles(from: sender.draggingPasteboard) { return true }
        if let onImages {
            let items = PasteboardImages.items(from: sender.draggingPasteboard)
            if !items.isEmpty {
                onImages(items)
                return true
            }
        }
        return super.performDragOperation(sender)
    }
}

/// `NSTextView`'ı taşıyan kaydırma kabı. Yüksekliği içeriğe göre büyür, `maxLines`'tan
/// sonra kayar; SwiftUI `fixedSize(vertical:)` ile `intrinsicContentSize`'ı okur.
final class ComposerScrollView: LumiScrollView {
    let textView: ComposerNSTextView
    let maxLines: Int
    /// Pencereye ilk girişte odağı al (chat açılınca doğrudan yazılabilsin).
    var focusWhenShown = false
    private var lastHeight: CGFloat = 0
    private var minLines = 1
    private var maxHeight = CGFloat.infinity
    private var lineSpacing: CGFloat = 0

    init(maxLines: Int) {
        self.maxLines = maxLines
        // TextKit 1: `layoutManager` ölçümü TextKit 2'yi sessizce geri düşürürdü.
        textView = ComposerNSTextView(usingTextLayoutManager: false)
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        configureTextView()
        documentView = textView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func configureTextView() {
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textColor = Theme.NS.textPrimary
        textView.insertionPointColor = Theme.NS.textPrimary
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
    }

    func setLimits(minLines: Int, maxHeight: CGFloat) {
        guard minLines != self.minLines || maxHeight != self.maxHeight else { return }
        self.minLines = minLines
        self.maxHeight = maxHeight
        invalidateIntrinsicContentSize()
    }

    /// Paragraf stili metnin kendisindedir: metin dışarıdan değişince yeniden
    /// yazılır (`force`).
    func applyLineSpacing(_ spacing: CGFloat, force: Bool = false) {
        guard spacing != lineSpacing || (force && spacing > 0) else { return }
        lineSpacing = spacing
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing
        textView.defaultParagraphStyle = style
        textView.typingAttributes[.paragraphStyle] = style
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
        }
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: fittingTextHeight)
    }

    /// Metnin bu genişlikteki yüksekliği, 1…`maxLines` satıra kırpılmış.
    private var fittingTextHeight: CGFloat {
        let lineHeight = textView.layoutManager?.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: NSFont.systemFontSize))
            ?? NSFont.systemFontSize
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else {
            return lineHeight
        }
        layoutManager.ensureLayout(for: container)
        let used = ceil(layoutManager.usedRect(for: container).height)
        let tallest = min(height(ofLines: maxLines, lineHeight), max(maxHeight, lineHeight))
        return min(max(used, height(ofLines: minLines, lineHeight)), tallest)
    }

    private func height(ofLines count: Int, _ lineHeight: CGFloat) -> CGFloat {
        lineHeight * CGFloat(count) + lineSpacing * CGFloat(max(count - 1, 0))
    }

    override func layout() {
        super.layout()
        // Genişlik değişince satır kırılımı ve dolayısıyla yükseklik değişir.
        let height = fittingTextHeight
        if height != lastHeight {
            lastHeight = height
            invalidateIntrinsicContentSize()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusWhenShown, window != nil else { return }
        focusWhenShown = false
        focusSoon()
    }

    /// Bir tur sonra odaklan — aynı turda kart seçimi terminale odak isteyebilir.
    /// O arada durum değişmiş olabilir; oturmadan önce yeniden bakılır:
    /// - Üstünü bir modal kapladıysa (dosya görüntüleyici, Settings) klavye modalda
    ///   kalır, kapanınca buraya gelir: ↩ görünmeyen taslağı ajana yollamasın.
    /// - Kullanıcı istekten SONRA bir metne bastıysa (çift tıkın ikinci basışı)
    ///   istek bayattır, seçim düşmesin. İstekten önce duran seçim onu durdurmaz
    ///   (`Add to Chat`).
    func focusSoon() {
        let holder = window?.firstResponder
        DispatchQueue.main.async { [weak self, weak holder] in
            guard let self, let window = self.window,
                  !ModalKeyboardSink.defersKeyboard(of: self.textView) else { return }
            if let text = window.firstResponder as? NSTextView, !text.isEditable, text !== holder { return }
            window.makeFirstResponder(self.textView)
        }
    }
}
