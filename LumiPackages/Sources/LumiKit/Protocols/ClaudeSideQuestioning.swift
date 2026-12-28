import Foundation

/// Chat'ten sorulan yan soru (karar 211, `/btw`): cevap oturumun
/// konuşmasından verilir ama konuşmaya yazılmaz.
public struct ClaudeSideQuestionRequest: Codable, Sendable, Equatable {
    public struct Exchange: Codable, Sendable, Equatable {
        public let question: String
        public let answer: String

        public init(question: String, answer: String) {
            self.question = question
            self.answer = answer
        }
    }

    public let sessionID: String
    /// Oturumun koştuğu dizin — Claude oturumu bu dizinin altında arar.
    public let workingDirectory: String
    /// Terminalin sabit olduğu hesap (karar 190); `nil` = System default.
    public let configDirectory: String?
    /// Oturumun modeli ve effort'u: aynı olmaları prompt önbelleğini korur.
    public let modelID: String?
    public let effort: ClaudeEffortLevel?
    /// Bu paneldeki önceki yan sorular, eskiden yeniye.
    public let previous: [Exchange]
    public let question: String

    public init(
        sessionID: String,
        workingDirectory: String,
        configDirectory: String? = nil,
        modelID: String? = nil,
        effort: ClaudeEffortLevel? = nil,
        previous: [Exchange] = [],
        question: String
    ) {
        self.sessionID = sessionID
        self.workingDirectory = workingDirectory
        self.configDirectory = configDirectory
        self.modelID = modelID
        self.effort = effort
        self.previous = previous
        self.question = question
    }
}

/// Yan soruyu cevaplayan sınır. **Fırlatan sözleşme:** kullanıcı sordu; hata
/// panelde görünür (`LumiError.cliNotFound` / `.sideQuestionFailed`).
public protocol ClaudeSideQuestioning: Sendable {
    func ask(_ request: ClaudeSideQuestionRequest) async throws -> String
}
