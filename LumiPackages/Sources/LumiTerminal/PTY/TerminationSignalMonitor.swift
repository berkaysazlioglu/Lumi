import Darwin
import Foundation

/// SIGTERM'i düzgün kapanışa çevirir (karar 222): `install-on-quit.sh --now`
/// Lumi'yi onay dialogu olmadan kapatır, ayarlar yine diske iner.
///
/// Kapanış `deadline` içinde bitmezse (kilitli main thread, açık modal panel,
/// yönetici şifresi bekleyen adım) süreç kendine ikinci SIGTERM'i gönderir;
/// `PTYChildRegistry` terminal çocuklarını süpürüp süreci öldürür. Süre bu
/// yüzden main'de değil kendi kuyruğunda sayılır.
public final class TerminationSignalMonitor {
    public static let defaultDeadline: DispatchTimeInterval = .seconds(10)

    private let source: DispatchSourceSignal

    public init(
        deadline: DispatchTimeInterval = TerminationSignalMonitor.defaultDeadline,
        onTerminate: @escaping @MainActor @Sendable () -> Void
    ) {
        let queue = DispatchQueue(label: "com.lumi.termination-signal")
        source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
        source.setEventHandler {
            queue.asyncAfter(deadline: .now() + deadline) { kill(getpid(), SIGTERM) }
            DispatchQueue.main.async { MainActor.assumeIsolated { onTerminate() } }
        }
        source.activate()
        // Kaynak dinlemeye başladıktan SONRA: arada gelen sinyal kaybolmasın.
        PTYChildRegistry.shared.deferNextTermination()
    }

    deinit { source.cancel() }
}
