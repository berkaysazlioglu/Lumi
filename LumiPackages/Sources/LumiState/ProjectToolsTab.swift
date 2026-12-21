public enum ProjectToolsTab: String, CaseIterable, Sendable {
    case explorer
    case agentHistory
    case sourceControl

    /// Source Control sekmesi yalnız Git reposunda görünür (karar 39; Plastic
    /// SCM desteği karar 201'de kalktı).
    public static func available(isGitRepo: Bool) -> [ProjectToolsTab] {
        isGitRepo ? allCases : [.explorer, .agentHistory]
    }
}
