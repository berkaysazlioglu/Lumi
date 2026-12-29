import Foundation

/// Images of the chats (decision 222). The Mac sends one only when its row is on
/// screen; a received image stays under Caches, so scrolling back or reopening the
/// chat costs no traffic. The files are the Mac's already shrunk copies (≤ 700 KB).
@MainActor
public final class ChatImageStore {
    /// Replies are up to 1 MB each: more at once would hold back the chat itself.
    static let maxConcurrentLoads = 2

    private struct Key: Hashable { let session: String; let image: String }

    /// nil → nothing is persisted (tests, demo mode).
    private let directory: URL?
    /// The phone's own copies of images being sent; shown until the transcript has them.
    private var local: [Key: Data] = [:]
    private var loads: [Key: Task<Data?, Never>] = [:]
    private var activeLoads = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(directory: URL?) {
        self.directory = directory
    }

    public static func standard() -> ChatImageStore {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ChatImageStore(directory: caches.appendingPathComponent("chat-images", isDirectory: true))
    }

    /// The image from the phone, else from `fetch`; rows asking for the same image share one fetch.
    func data(session: String, image: String, fetch: @escaping @MainActor () async -> Data?) async -> Data? {
        let key = Key(session: session, image: image)
        if let data = local[key] { return data }
        if let load = loads[key] { return await load.value }
        let file = fileURL(key)
        let load = Task { () -> Data? in
            if let cached = await Self.read(file) { return cached }
            await self.acquireSlot()
            defer { self.releaseSlot() }
            guard let data = await fetch() else { return nil }
            await Self.write(data, to: file)
            return data
        }
        loads[key] = load
        let data = await load.value
        loads[key] = nil
        return data
    }

    func addLocal(_ data: Data, session: String, image: String) {
        local[Key(session: session, image: image)] = data
    }

    func dropLocal(session: String, keeping images: Set<String>) {
        local = local.filter { $0.key.session != session || images.contains($0.key.image) }
    }

    func remove(_ session: String) {
        dropLocal(session: session, keeping: [])
        guard let directory, let name = Self.safeName(session) else { return }
        Self.delete([directory.appendingPathComponent(name)])
    }

    /// Drops the images of sessions the Mac no longer lists.
    func prune(keeping sessions: Set<String>) {
        guard let directory else { return }
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        Self.delete(folders.filter { !sessions.contains($0.lastPathComponent) })
    }

    func clear() {
        local = [:]
        guard let directory else { return }
        Self.delete([directory])
    }

    // MARK: Slots

    private func acquireSlot() async {
        guard activeLoads >= Self.maxConcurrentLoads else { activeLoads += 1; return }
        // The releasing load hands its slot over, so `activeLoads` stays as it is.
        await withCheckedContinuation { waiters.append($0) }
    }

    private func releaseSlot() {
        guard !waiters.isEmpty else { activeLoads -= 1; return }
        waiters.removeFirst().resume()
    }

    // MARK: Files

    private func fileURL(_ key: Key) -> URL? {
        guard let directory, let session = Self.safeName(key.session), let image = Self.safeName(key.image) else { return nil }
        return directory.appendingPathComponent(session, isDirectory: true).appendingPathComponent(image)
    }

    /// Ids are UUIDs, plus `#` and `.` in image ids; anything else is not written.
    private static func safeName(_ id: String) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_#."))
        guard !id.isEmpty, id.count <= 128, !id.hasPrefix("."), id.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return id.replacingOccurrences(of: "#", with: "_").replacingOccurrences(of: ".", with: "_")
    }

    private nonisolated static func read(_ file: URL?) async -> Data? {
        guard let file else { return nil }
        return try? Data(contentsOf: file)
    }

    private nonisolated static func write(_ data: Data, to file: URL?) async {
        guard let file else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            DiagLog.shared.log("cache", "chat image write failed: \(error.localizedDescription)")
        }
    }

    private nonisolated static func delete(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in urls { try? FileManager.default.removeItem(at: url) }
        }
    }
}
