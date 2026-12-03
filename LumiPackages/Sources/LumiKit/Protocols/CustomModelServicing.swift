import Foundation

/// Model kayıtlarını (env dosyaları) okuyan/yazan servis yüzü (karar 177).
public protocol CustomModelServicing: Sendable {
    /// `~/.claude/lumi-models/*.env` + varsa karar 54'ün `deepseek.env`'i,
    /// ada göre sıralı. Okunamayan/eksik dosyalar atlanır (hata değil).
    func list() async -> [CustomModel]
    /// Yeni kayıt (`replacing == nil`) ya da mevcut dosyanın üzerine yazım.
    /// Geçersiz tanım diske ULAŞMAZ.
    func save(_ definition: CustomModelDefinition, replacing envFilePath: String?) async throws -> CustomModel
    /// Dosyayı siler; yoksa sessizce başarılıdır. Lumi'nin yönetmediği bir
    /// yol reddedilir.
    func delete(envFilePath: String) async throws
}
