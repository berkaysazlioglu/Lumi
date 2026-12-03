import Foundation

/// Yerel Ollama sunucusunun yüzü (karar 178): durum, indirme, silme, RAM'den
/// boşaltma ve sunucuyu başlatma. Lumi Ollama'yı kendiliğinden BAŞLATMAZ ve
/// açılışta sorgulamaz; her çağrı bir kullanıcı eyleminden ya da görünür
/// Models bölümünden gelir.
public protocol OllamaServicing: Sendable {
    func status() async -> OllamaStatus
    /// Sunucu kapalıyken `[]`.
    func installedModels() async -> [OllamaInstalledModel]
    /// RAM'deki modeller; sunucu kapalıyken `[]`.
    func loadedModels() async -> [OllamaLoadedModel]
    /// İndirme akışı; iptal (`Task.cancel`) indirmeyi durdurur, Ollama yarım
    /// kalan katmanları bir sonraki indirmede sürdürür.
    func pull(_ model: String) -> AsyncThrowingStream<OllamaPullProgress, Error>
    func delete(_ model: String) async throws
    /// Modeli RAM'den hemen çıkarır (`keep_alive: 0`).
    func unload(_ model: String) async throws
    /// Ollama.app'i açar ve sunucu cevap verene kadar (sınırlı) bekler.
    func start() async throws
}
