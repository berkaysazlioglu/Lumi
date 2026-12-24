import Foundation
import LumiKit

/// `ClaudeSideQuestioning` test ikamesi (karar 211): sabit cevap ya da hata;
/// istekler kaydedilir.
public actor FakeClaudeSideQuestions: ClaudeSideQuestioning {
    public private(set) var requests: [ClaudeSideQuestionRequest] = []
    private var answer: Result<String, LumiError> = .success("answer")

    public init() {}

    public func setAnswer(_ answer: Result<String, LumiError>) { self.answer = answer }

    public func ask(_ request: ClaudeSideQuestionRequest) async throws -> String {
        requests.append(request)
        return try answer.get()
    }
}
