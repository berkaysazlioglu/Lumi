import Foundation

/// Görev listesinin güncellemeleri (karar 214): araç satırında "ne değişti",
/// composer'ın üstünde son hâli.
extension TerminalChatTimelineBuilder {
    struct PlanMark: Sendable {
        var list: TerminalChatTaskList
        /// Bu güncellemeden önceki liste; `nil` = ilk liste.
        let previous: TerminalChatTaskList?
        var row: Int
        /// Güncelleme anındaki tur sayısı.
        let turnCount: Int
        let callID: String
        /// Tek tek değişikliklerden oluşur: ardışık olanlar aynı adımda birikir.
        let isAccumulating: Bool
    }

    private static let failedPlanName = "Tasks"

    mutating func append(_ list: TerminalChatTaskList, callID: String, record: TerminalTranscriptRecord) {
        commitLiveThought(at: record.timestamp)
        if planSteps[callID] != nil, let index = plans.lastIndex(where: { $0.callID == callID }) {
            plans[index].list = list
            redrawPlan(at: index)
            return
        }
        appendPlan(list, callID: callID, isAccumulating: false, record: record)
    }

    private mutating func appendPlan(
        _ list: TerminalChatTaskList, callID: String, isAccumulating: Bool, record: TerminalTranscriptRecord
    ) {
        let previous = plans.last.flatMap { $0.list.items.isEmpty ? nil : $0.list }
        let step = TerminalChatPlanUpdate(id: callID, list: list, changes: previous.map(list.changes(since:)))
        let location = appendStep(.plan(step), record: record)
        planSteps[callID] = location
        plans.append(PlanMark(
            list: list, previous: previous, row: location.row, turnCount: turns.count,
            callID: callID, isAccumulating: isAccumulating
        ))
    }

    private mutating func redrawPlan(at index: Int) {
        let plan = plans[index]
        guard let location = planSteps[plan.callID] else { return }
        rows[location.row].steps[location.step] = .plan(TerminalChatPlanUpdate(
            id: plan.callID, list: plan.list, changes: plan.previous.map(plan.list.changes(since:))
        ))
        touchTurn(ofRow: location.row)
    }

    /// Plan çağrısının sonucu. `false`: bu bir plan çağrısı değil.
    mutating func finishPlan(_ result: TerminalChatToolResult, record: TerminalTranscriptRecord) -> Bool {
        if let pending = pendingEdits.removeValue(forKey: result.toolUseID) {
            finish(pending.edit, call: pending.call, result: result, record: record)
            return true
        }
        guard let location = planSteps[result.toolUseID] else { return false }
        guard result.isError || result.isInterrupted else { return true }
        // Reddedilen liste hiç olmamış sayılır.
        plans.removeAll { $0.callID == result.toolUseID }
        planSteps[result.toolUseID] = nil
        calls[result.toolUseID] = location
        rows[location.row].steps[location.step] = .call(TerminalChatToolCall(
            id: result.toolUseID, name: Self.failedPlanName, label: "", isError: result.isError, output: result.output,
            category: .plan, isFinished: true, isInterrupted: result.isInterrupted
        ))
        touchTurn(ofRow: location.row)
        return true
    }

    private mutating func finish(
        _ edit: TerminalChatTaskEdit, call: TerminalChatToolCall, result: TerminalChatToolResult,
        record: TerminalTranscriptRecord
    ) {
        let current = plans.last?.list ?? TerminalChatTaskList(items: [])
        guard !result.isError, !result.isInterrupted,
              let list = current.applying(edit, createdID: result.createdTaskID) else {
            append(call, record: record)
            attach(result, record: record)
            return
        }
        if let last = plans.indices.last, plans[last].isAccumulating, isLastStep(plans[last].callID) {
            plans[last].list = list
            redrawPlan(at: last)
            return
        }
        appendPlan(list, callID: call.id, isAccumulating: true, record: record)
    }

    private func isLastStep(_ callID: String) -> Bool {
        guard let location = planSteps[callID], location.row == openRun else { return false }
        return location.step == rows[location.row].steps.count - 1
    }

    /// Composer'ın üstündeki liste: boşalınca, ya da her şey bitmişken yeni bir
    /// tur başlayınca kalkar. Süren tura gönderilen mesaj yeni tur değildir.
    var dockedTaskList: TerminalChatTaskList? {
        guard let last = plans.last, !last.list.items.isEmpty else { return nil }
        let hasLaterTurn = turns.count > last.turnCount || pendingTurn != nil
        return last.list.isSettled && hasLaterTurn ? nil : last.list
    }
}
