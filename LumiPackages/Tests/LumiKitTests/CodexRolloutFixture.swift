import Foundation
@testable import LumiKit

/// Uydurma içerikli rollout satırları; gerçek dosyaların anahtar sırasıyla.
struct CodexRolloutFixture {
    static let thread = "01a2bbd7-ab84-7aa1-b221-3c6a68fcd33c"
    static let child = "01a2bbd7-ffff-7aa1-b221-3c6a68fcd33c"

    private(set) var lines: [String] = []
    private(set) var decoder: CodexRolloutDecoder
    private var ordinal = 0

    init(paginated: Bool = true, metadata: String = "") {
        decoder = CodexRolloutDecoder(cwd: "/work/app")
        let mode = paginated ? #","history_mode":"paginated""# : ""
        _ = add(type: "session_meta", payload: #"{"id":"\#(Self.thread)","cwd":"/work/app"\#(mode)\#(metadata)}"#)
    }

    /// Satırı yazar ve kaynağın yaptığı gibi (önce baş, istenirse gövde) çözer.
    mutating func add(type: String, payload: String) -> [TerminalTranscriptRecord] {
        let line = #"{"timestamp":"2026-12-24T13:02:\#(String(format: "%02d", ordinal % 60)).123Z","ordinal":\#(ordinal),"type":"\#(type)","payload":\#(payload)}"#
        defer { ordinal += 1 }
        lines.append(line)
        return feed(Data(line.utf8), index: ordinal)
    }

    mutating func feed(_ data: Data, index: Int) -> [TerminalTranscriptRecord] {
        let head = data.prefix(CodexRolloutLineHead.byteLimit)
        let interest = decoder.interest(in: CodexRolloutLineHead(head))
        guard interest != .skip else { return [] }
        return decoder.decode(CodexRolloutLine(
            head: Data(head), body: interest == .body ? data : nil,
            location: TranscriptLineLocation(
                transcriptPath: "/tmp/rollout.jsonl", sessionID: Self.thread, offset: UInt64(index * 1_000), length: data.count
            ),
            index: index
        ))
    }

    mutating func event(_ payload: String) -> [TerminalTranscriptRecord] { add(type: "event_msg", payload: payload) }
    mutating func response(_ payload: String) -> [TerminalTranscriptRecord] { add(type: "response_item", payload: payload) }

    mutating func item(_ item: String) -> [TerminalTranscriptRecord] {
        event(#"{"type":"item_completed","thread_id":"\#(Self.thread)","turn_id":"T1","item":\#(item),"started_at_ms":1798117356000,"completed_at_ms":1798117368000}"#)
    }

    mutating func start(trigger: String? = "user") -> [TerminalTranscriptRecord] {
        let attribution = trigger.map { #","turn_attribution":{"turn_trigger":"\#($0)"}"# } ?? ""
        return event(#"{"type":"task_started","turn_id":"T1"\#(attribution),"model_context_window":258400}"#)
    }

    mutating func exec(_ script: String, call: String = "call_1") -> [TerminalTranscriptRecord] {
        response(#"{"type":"custom_tool_call","id":"ctc_1","call_id":"\#(call)","name":"exec","status":"completed","input":\#(Self.quoted(script))}"#)
    }

    mutating func output(_ status: String, text: String = "", call: String = "call_1") -> [TerminalTranscriptRecord] {
        response(#"{"type":"custom_tool_call_output","id":"ctco_1","call_id":"\#(call)","output":[{"type":"input_text","text":\#(Self.quoted(status + "\nWall time 0.4 seconds\nOutput:\n"))},{"type":"input_text","text":\#(Self.quoted(text))}]}"#)
    }

    mutating func command(_ script: String, id: String = "exec-1", exitCode: Int = 0, parsed: String = "[]", output: String = "") -> [TerminalTranscriptRecord] {
        item(#"{"type":"CommandExecution","id":"\#(id)","command":["/bin/zsh","-lc",\#(Self.quoted(script))],"cwd":"file:///work/app","parsed_cmd":\#(parsed),"source":"unified_exec_startup","status":"\#(exitCode == 0 ? "completed" : "failed")","aggregated_output":\#(Self.quoted(output)),"exit_code":\#(exitCode),"duration":{"secs":1,"nanos":51200000}}"#)
    }

    mutating func tokens(_ total: Int, input: Int = 10) -> [TerminalTranscriptRecord] {
        event(#"{"type":"token_count","info":{"last_token_usage":{"input_tokens":\#(input),"total_tokens":\#(total)},"model_context_window":258400},"rate_limits":{"limit_id":"codex","primary":{"used_percent":100.0,"window_minutes":300,"resets_at":1798130000},"secondary":{"used_percent":40,"window_minutes":10080,"resets_at":1798500000}}}"#)
    }

    static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text], options: .withoutEscapingSlashes)) ?? Data("[\"\"]".utf8)
        return String(decoding: data.dropFirst().dropLast(), as: UTF8.self)
    }
}

extension [TerminalTranscriptRecord] {
    var parts: [TerminalTranscriptRecord.Part] { flatMap(\.parts) }

    /// Tek araç çağrısı taşıyan sonuç.
    var call: TerminalChatToolCall? {
        for case .toolUse(let call) in parts { return call }
        return nil
    }
}
