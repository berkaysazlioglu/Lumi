import Foundation

/// Tasks araçları (karar 155): task kaynaklarını bağlama/kaldırma, task'leri
/// okuma, güncelleme, oluşturma ve bir task'i ajana verme. Kurallar Tasks
/// ekranınınkilerdir (karar 137): kaynak neyi beyan ettiyse o yapılabilir.
public enum LumiTaskTools {
    public static let listTaskSources = "list_task_sources"
    public static let addTaskSource = "add_task_source"
    public static let removeTaskSource = "remove_task_source"
    public static let listTasks = "list_tasks"
    public static let getTask = "get_task_details"
    public static let updateTask = "update_task"
    public static let createTask = "create_task"
    public static let startTaskAgent = "start_task_agent"

    public static let defaultListLimit = 50
    public static let maxListLimit = 200

    private static let sourceArgument = #""source":{"type":"string","description":"Source name or id from list_task_sources. Optional when only one source is connected."}"#
    private static let taskArgument = #""task_id":{"type":"string","description":"Task id from list_tasks."}"#
    /// Durumlar kaynağın kataloğudur (karar 156); todo / in_progress / in_review / done her kaynakta o türün ilk durumuna çözülür.
    private static let statusArgument = #"{"type":"string","description":"A status id from list_task_sources. todo, in_progress, in_review and done also work: they pick the source's first status of that kind."}"#
    private static let peopleArgument = #"{"type":"array","items":{"type":"string"},"description":"Names or ids from the source's users, or \"me\"."}"#
    private static let priorityEnum = #"{"type":"string","enum":["none","low","medium","high","urgent"]}"#

    public static let specs: [OrchestratorToolSpec] = [
        OrchestratorToolSpec(
            name: listTaskSources,
            description: """
            List the task sources connected in Lumi ▸ Tasks: id, name, address, connection state, task \
            count, its statuses (id, name, kind) and what each source allows (create, assign, the fields \
            it accepts).
            """,
            inputSchema: LumiTools.emptySchema
        ),
        OrchestratorToolSpec(
            name: addTaskSource,
            description: """
            Connect a task source: the user's own server speaking the Lumi Tasks Protocol. Lumi verifies \
            it first (this creates and deletes one temporary task on the server) and saves the token in \
            the Keychain. If verification fails the report says what the server must fix. Only when the \
            user gave you the address and token.
            """,
            inputSchema: #"{"type":"object","properties":{"url":{"type":"string","description":"Server address."},"token":{"type":"string","description":"API token for that server."},"name":{"type":"string","description":"Display name. Defaults to the server's own name."}},"required":["url","token"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: removeTaskSource,
            description: """
            Disconnect a task source from Lumi and forget its token. Tasks on the server are untouched. \
            Only when the user asked for it.
            """,
            inputSchema: #"{"type":"object","properties":{"source":{"type":"string","description":"Source name or id from list_task_sources."}},"required":["source"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: listTasks,
            description: """
            List tasks, freshly fetched from the sources: id, title, status, priority, assignees, project, \
            labels and whether an agent is working on it. Filter by source, status, a text query (title, \
            id, label, project) or assignee ("me", a name or id, or "unassigned"); a task matches when any \
            of its assignees does.
            """,
            inputSchema: #"{"type":"object","properties":{"# + sourceArgument + #","status":"# + statusArgument + #","query":{"type":"string"},"assignee":{"type":"string"},"limit":{"type":"integer","minimum":1,"maximum":200,"description":"Default 50."}},"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: getTask,
            description: "Read one task in full: description, fields, link, images and the agent working on it.",
            inputSchema: #"{"type":"object","properties":{"# + sourceArgument + "," + taskArgument + #"},"required":["task_id"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: updateTask,
            description: """
            Change a task: status, title, priority or its assignees. People are names or ids from the \
            source's users, or "me". `assignees` replaces the whole list ([] unassigns everyone); \
            `add_assignees` / `remove_assignees` change it in place. Sources without multiple assignees \
            (list_task_sources) keep one person: the first of the resulting list. Only fields the source \
            accepts can change. Moving a task to done is the user's call — do it only when they asked.
            """,
            inputSchema: #"{"type":"object","properties":{"# + sourceArgument + "," + taskArgument + #","status":"# + statusArgument + #","title":{"type":"string"},"priority":"# + priorityEnum + #","assignees":"# + peopleArgument + #","add_assignees":"# + peopleArgument + #","remove_assignees":"# + peopleArgument + #"},"required":["task_id"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: createTask,
            description: "Create a task in a source that allows it, optionally assigned to people (names, ids or \"me\"). Returns the new task id.",
            inputSchema: #"{"type":"object","properties":{"# + sourceArgument + #","title":{"type":"string"},"body":{"type":"string"},"status":"# + statusArgument + #","priority":"# + priorityEnum + #","assignees":"# + peopleArgument + #"},"required":["title"],"additionalProperties":false}"#
        ),
        OrchestratorToolSpec(
            name: startTaskAgent,
            description: """
            Hand a task to a new Claude agent, as Lumi's Start button does: the task moves to In \
            Progress and a Claude terminal opens with the task as its prompt — in a new workspace named \
            after the task (git projects), or in `checkout_path` if given. Without `project_path` Lumi \
            matches the task's project to a Lumi project. The agent submits its own work for review.
            """,
            inputSchema: #"{"type":"object","properties":{"# + sourceArgument + "," + taskArgument + #","project_path":{"type":"string","description":"Project path from list_projects."},"checkout_path":{"type":"string","description":"Existing checkout to work in instead of a new workspace."},"model":{"type":"string","enum":["fable","opus","sonnet","haiku"]}},"required":["task_id"],"additionalProperties":false}"#
        ),
    ]
}
