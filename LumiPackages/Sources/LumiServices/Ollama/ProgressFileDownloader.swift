import Foundation

/// İlerleme bildiren dosya indirmesi (karar 184'ün Ollama.app paketi için).
protocol FileDownloading: Sendable {
    /// `url`'i `destination`'a indirir (varsa üstüne yazar). `progress` inen ve
    /// toplam baytı verir (toplam bilinmiyorsa 0). Görev iptali indirmeyi keser
    /// ve `CancellationError` fırlatır.
    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws
}

/// `URLSessionDownloadTask` + görev başına delegate: `session.download(for:)`
/// ilerleme vermediği için. Dosya geçici konumdan delegate'in kendi içinde
/// taşınır (URLSession onu callback dönünce siler).
struct URLSessionFileDownloader: FileDownloading {
    /// İstek başına boşta kalma sınırı — toplam süre değil.
    static let idleTimeout: TimeInterval = 60

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try Task.checkCancellation()
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.idleTimeout
        let task = session.downloadTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.begin(task, continuation: continuation)
            }
        } onCancel: {
            task.cancel()
        }
    }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let progress: @Sendable (Int64, Int64) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    /// `didFinishDownloadingTo`'da (HTTP durumu / taşıma) oluşan hata.
    private var finishError: Error?

    init(destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func begin(_ task: URLSessionDownloadTask, continuation: CheckedContinuation<Void, Error>) {
        lock.withLock { self.continuation = continuation }
        task.resume()
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        progress(totalBytesWritten, max(0, totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let error: Error?
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            error = URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        } else {
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
                error = nil
            } catch let moveError {
                error = moveError
            }
        }
        lock.withLock { finishError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, finishError) = lock.withLock {
            defer { self.continuation = nil }
            return (self.continuation, self.finishError)
        }
        if let error = error ?? finishError {
            let isCancelled = (error as? URLError)?.code == .cancelled
            continuation?.resume(throwing: isCancelled ? CancellationError() : error)
        } else {
            continuation?.resume()
        }
    }
}
