import Foundation

/// PTY çıktısından OSC 7501 satır projeksiyonlarına giden tek kanal
/// (tarayıcı + kayıtlar + projeksiyon). io queue'ya confine (karar 189).
final class ProgramStatusChannel {
    private let scanner = ProgramStatusScanner()
    private var projector = ProgramStatusProjector()

    /// Ham PTY parçası → bu parçada değişen projeksiyonlar (byte sırasıyla).
    func feed(_ data: Data) -> [ProgramStatusProjection] {
        let events = scanner.feed(data)
        guard !events.isEmpty else { return [] }
        return projector.process(events)
    }

    /// PTY çıkışı: yarım dizi ve kayıtlar bir sonraki oturuma taşınmaz.
    func reset() {
        scanner.reset()
        projector = ProgramStatusProjector()
    }
}
