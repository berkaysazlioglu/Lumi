import Foundation

/// Claude'un cevabındaki link nereye gider (karar 211). `[dosya](src/a.swift:42)`
/// gibi yollar oturumun dizinine göredir; `URL` onları şemasız ya da — `a.md:12`
/// — yanlış şemalı gösterir.
public enum TerminalChatLinkTarget: Equatable, Sendable {
    case external(URL)
    /// Mutlak, sadeleştirilmiş dosya yolu.
    case file(String)
    case invalid

    public static func resolve(_ url: URL, workingDirectory: String, home: String = NSHomeDirectory()) -> TerminalChatLinkTarget {
        let raw = url.absoluteString
        if let scheme = url.scheme?.lowercased() {
            if scheme == "file" { return .file(standardized(url.path)) }
            // `README.md:12` — "şema" bir dosya adı, gerisi satır numarasıdır.
            let rest = raw.dropFirst(scheme.count + 1)
            guard scheme.contains("."), rest.first?.isNumber == true else { return .external(url) }
        }
        let withoutAnchor = raw.prefix { $0 != "#" }
        var path = String(withoutAnchor).removingPercentEncoding ?? String(withoutAnchor)
        // `:42` ve `:42:7` konum bildirir.
        path = path.replacingOccurrences(of: #"(:\d+){1,2}$"#, with: "", options: .regularExpression)
        guard !path.isEmpty else { return .invalid }
        if path.hasPrefix("~/") { path = home + path.dropFirst(1) }
        if !path.hasPrefix("/") { path = workingDirectory + "/" + path }
        return .file(standardized(path))
    }

    /// Sembolik linkler çözülmez: `/private/tmp` ile `/tmp` ayrı yazılabilir.
    private static func standardized(_ path: String) -> String {
        var components: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { _ = components.popLast() } else { components.append(part) }
        }
        return "/" + components.joined(separator: "/")
    }
}
