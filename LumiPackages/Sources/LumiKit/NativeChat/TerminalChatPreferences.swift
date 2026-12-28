import Foundation

/// Chat görünümünün ayarları (karar 214; Orca Settings ▸ Chat UI paritesi).
public struct TerminalChatPreferences: Sendable, Equatable {
    public enum Width: String, Sendable, CaseIterable {
        case comfortable
        case wide
        case full
    }

    /// Mesajı gönderen tuş; diğerleri yeni satır açar.
    public enum SendShortcut: String, Sendable, CaseIterable {
        case enter
        case commandEnter
        case shiftEnter
    }

    /// Yeni Codex terminali chat görünümüyle açılır (Claude'unki
    /// `AppConfig.claudeChatViewByDefault` — karar 195).
    public var opensCodexByDefault = false
    public var textSize = 13
    public var codeSize = 12
    public var lineHeight = 1.5
    public var width = Width.comfortable
    public var sendShortcut = SendShortcut.enter
    /// Ajan çalışırken gönderilen mesaj kuyruk kartı olur ve tur bitince gider;
    /// ⌘↩ o mesaj için tersini yapar.
    public var queuesFollowUps = true
    public var scrollsToLatestOnSend = true
    public var marksNewMessages = true
    /// Biten turun altında değişen dosyalar kartı.
    public var showsTurnFileChanges = true

    public static let textSizeRange = 12...28
    public static let codeSizeRange = 10...24
    public static let lineHeightRange = 1.2...2.2
    /// Settings'in adımı; diskteki değer de buna oturur.
    public static let lineHeightStep = 0.1
    /// `1.2, 1.3 … 2.2`
    public static let lineHeightSteps: [Double] = stride(
        from: lineHeightRange.lowerBound, through: lineHeightRange.upperBound + lineHeightStep / 2, by: lineHeightStep
    ).map(normalizedLineHeight)

    public init() {}

    /// Aralık dışı ölçüler en yakın geçerli değere çekilir (disk, Lumi araçları).
    public func normalized() -> TerminalChatPreferences {
        var result = self
        result.textSize = Self.clamp(textSize, to: Self.textSizeRange)
        result.codeSize = Self.clamp(codeSize, to: Self.codeSizeRange)
        result.lineHeight = Self.normalizedLineHeight(lineHeight)
        return result
    }

    public static func normalizedLineHeight(_ value: Double) -> Double {
        guard value.isFinite else { return TerminalChatPreferences().lineHeight }
        let clamped = min(max(value, lineHeightRange.lowerBound), lineHeightRange.upperBound)
        // Onda bire: 0.1 katları ikilikte tam değildir, dosyaya 1.6000000000000001 yazılırdı.
        return (clamped / lineHeightStep).rounded() / (1 / lineHeightStep).rounded()
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
