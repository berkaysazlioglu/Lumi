import Foundation

/// Claude's `[Image #N]` marks in a user message whose images are shown beside it
/// (decision 222). Counterpart of the Mac's `TerminalChatImagePlaceholders`.
public enum ChatImagePlaceholders {
    private static let mark = #"\[Image #[0-9]+\]"#

    public static func removingAll(_ text: String) -> String {
        text.replacingOccurrences(of: mark, with: " ", options: .regularExpression)
    }

    /// Drops the marks at both ends; one inside a sentence keeps its place.
    public static func trimmingEnds(_ text: String) -> String {
        text.replacingOccurrences(of: #"^(\s*"# + mark + #")+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "(" + mark + #"\s*)+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
