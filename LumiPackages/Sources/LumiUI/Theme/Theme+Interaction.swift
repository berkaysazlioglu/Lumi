import CoreGraphics

/// Etkileşim durumlarının ortak değerleri (hover / basılı / pasif).
///
/// Bileşenler pasif opaklığı kendi literalleriyle taşıyordu (0.4, 0.45, 0.5):
/// aynı ekranda iki pasif kontrol farklı soluk görünüyordu. Durumun görünümü
/// bileşene aittir ve tek değerden okunur.
public extension Theme {
    enum Interaction {
        /// Pasif (`.disabled`) kontrolün opaklığı.
        public static let disabledOpacity = 0.4
        /// Basılı tutulan etiketin opaklığı (native `.plain` davranışına yakın).
        public static let pressedOpacity = 0.7
    }
}
