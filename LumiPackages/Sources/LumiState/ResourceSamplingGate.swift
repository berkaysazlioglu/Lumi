import Foundation

/// Resource Manager örneklemesinin kapısı (karar 43 eki) — saf.
///
/// `ps` eskiden uygulama boştayken, arka plandayken ve alt bar görünmezken de
/// her 5 sn koşuyordu. Örnek ancak birinin görebileceği bir değeri tazeler:
/// uygulama önde, pencere ekranda ve alt bar (Resource Manager segmenti)
/// görünürken. Popover açıkken sıklaşır.
public struct ResourceSamplingGate: Equatable, Sendable {
    public enum Cadence: Equatable, Sendable {
        /// Örnekleme durur; son snapshot ekranda kalır.
        case paused
        /// Alt bar görünür: seyrek örnek.
        case idle
        /// Popover açık: sık örnek.
        case frequent
    }

    public var isAppActive: Bool
    public var isWindowVisible: Bool
    /// Resource Manager segmenti ekranda mı (focus mode'da alt bar kalkar).
    public var isStatusBarVisible: Bool
    public var isPopoverOpen: Bool

    public init(
        isAppActive: Bool = true,
        isWindowVisible: Bool = true,
        isStatusBarVisible: Bool = false,
        isPopoverOpen: Bool = false
    ) {
        self.isAppActive = isAppActive
        self.isWindowVisible = isWindowVisible
        self.isStatusBarVisible = isStatusBarVisible
        self.isPopoverOpen = isPopoverOpen
    }

    /// Arka plan ya da görünmeyen pencere her şeyi durdurur (popover açık
    /// kalsa bile — kimse bakmıyor); popover açıksa sık, alt bar görünürse
    /// seyrek, değilse durur.
    public var cadence: Cadence {
        guard isAppActive, isWindowVisible else { return .paused }
        if isPopoverOpen { return .frequent }
        return isStatusBarVisible ? .idle : .paused
    }
}
