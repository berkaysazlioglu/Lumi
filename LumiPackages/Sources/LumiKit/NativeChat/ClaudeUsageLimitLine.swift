import Foundation

/// Claude Code'un kendi kullanım limiti satırı (karar 214):
/// `You've hit your 5-hour limit · resets 3:10pm (Europe/Istanbul)`,
/// `… weekly limit · resets Nov 20, 3pm (…)`, eski sürümlerde
/// `Claude AI usage limit reached|<epoch>`. Yalnız CLI'ın hata kaydına
/// uygulanır — sohbet metnine asla.
enum ClaudeUsageLimitLine {
    /// Satırdaki limit adı → cümledeki adı (Orca'nın pencere adları).
    private static let names: [String: String] = [
        "session": "session", "5-hour": "session", "weekly": "weekly",
        "opus": "weekly model", "sonnet": "weekly model", "fable": "weekly model",
        "monthly spend": "extra usage", "spend": "extra usage",
    ]
    private static let hit = try? NSRegularExpression(
        pattern: #"You(?:'|’)ve hit your ((?:[\w-]+ )*)limit\b"#, options: .caseInsensitive
    )
    private static let legacy = try? NSRegularExpression(
        pattern: #"usage limit reached\|(\d{9,11})"#, options: .caseInsensitive
    )
    private static let reset = try? NSRegularExpression(
        pattern: #"\bresets (?:([A-Z][a-z]{2}) (\d{1,2})(?:, (\d{4}))?(?:,| at) )?(\d{1,2})(?::(\d{2}))? ?(am|pm)\b(?: \(([^)]+)\))?"#,
        options: .caseInsensitive
    )
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let noonHour = 12

    /// `now`: hatanın yazıldığı an — "3pm" ondan sonraki ilk 15:00'tir.
    static func parse(_ text: String, now: Date?) -> TerminalChatUsageLimit? {
        if let epoch = groups(legacy, in: text)?[1].flatMap(TimeInterval.init) {
            return TerminalChatUsageLimit(resetsAt: Date(timeIntervalSince1970: epoch))
        }
        guard let match = groups(hit, in: text) else { return nil }
        let name = (match[1] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return TerminalChatUsageLimit(name: names[name], resetsAt: now.flatMap { resetDate(in: text, after: $0) })
    }

    private static func resetDate(in text: String, after now: Date) -> Date? {
        guard let match = groups(reset, in: text),
              let hour12 = match[4].flatMap(Int.init), (1...noonHour).contains(hour12) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        if let zone = match[7] {
            guard let timeZone = TimeZone(identifier: zone) else { return nil }
            calendar.timeZone = timeZone
        }
        var clock = DateComponents()
        clock.hour = hour12 % noonHour + (match[6]?.lowercased() == "pm" ? noonHour : 0)
        clock.minute = match[5].flatMap(Int.init) ?? 0
        clock.second = 0
        if let month = match[1].flatMap({ months.firstIndex(of: $0.lowercased()) }) {
            clock.month = month + 1
            clock.day = match[2].flatMap(Int.init)
            clock.year = match[3].flatMap(Int.init)
        }
        return calendar.nextDate(after: now, matching: clock, matchingPolicy: .nextTime)
    }

    private static func groups(_ pattern: NSRegularExpression?, in text: String) -> [String?]? {
        guard let match = pattern?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
}
