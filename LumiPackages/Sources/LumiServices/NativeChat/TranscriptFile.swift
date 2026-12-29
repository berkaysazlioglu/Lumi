import Foundation

/// İzlenen transkriptin yeri.
///
/// Claude dosyayı KENDİ çalışma dizininin klasörüne yazar; Lumi ise terminalin
/// klasörünü bilir. İkisi ayrışabilir: terminalde `cd` edilip elle başlatılan claude.
/// Beklenen yerde dosya yoksa oturum kimliğiyle öteki proje klasörlerine bakılır —
/// kimlik UUID'dir, iki oturumda aynı olmaz.
struct TranscriptFile: Sendable {
    let expected: URL
    /// `expected` yokken dosyanın gerçek yeri. Diski okur: main'de çağrılmaz.
    let search: @Sendable () -> URL?

    /// Yeri kesin bilinen dosya.
    init(_ expected: URL) {
        self.expected = expected
        search = { nil }
    }

    /// - Parameter suffix: oturum klasörünün içindeki dosya (alt ajan); `nil` → oturumun kendisi.
    init(claudeSession sessionID: String, cwd: String, home: URL, suffix: String? = nil) {
        let session = TranscriptChatSource.transcriptURL(home: home, sessionID: sessionID, repoPath: cwd)
        let projects = session.deletingLastPathComponent().deletingLastPathComponent()
        expected = Self.file(suffix, of: session)
        search = {
            let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
            return folders.lazy
                .map { Self.file(suffix, of: $0.appendingPathComponent(session.lastPathComponent)) }
                .first(where: Self.exists)
        }
    }

    /// Dosyanın şu anki yeri; hiçbir yerde yoksa beklenen yol.
    func located() -> URL {
        Self.exists(expected) ? expected : search() ?? expected
    }

    static func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private static func file(_ suffix: String?, of session: URL) -> URL {
        suffix.map { session.deletingPathExtension().appendingPathComponent($0) } ?? session
    }
}
