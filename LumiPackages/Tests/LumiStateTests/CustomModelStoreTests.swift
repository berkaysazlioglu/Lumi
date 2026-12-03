import Foundation
import LumiKit
@testable import LumiState
import LumiTestSupport
import XCTest

/// Karar 177: Settings ▸ Agent ▸ Models'ın durumu — şablonla ekleme,
/// düzenleme, ad çakışması, DeepSeek kaydının seçimi.
@MainActor
final class CustomModelStoreTests: XCTestCase {
    private var service: FakeCustomModelService!
    private var toasts: ToastStore!
    private var store: CustomModelStore!

    override func setUp() async throws {
        service = FakeCustomModelService()
        toasts = ToastStore(autoDismissAfter: 60)
        store = CustomModelStore(service: service, ollama: FakeOllamaService(), toasts: toasts)
    }

    func testAddingFromThePresetSavesAndClosesTheEditor() async {
        store.beginAdding(.ollama)
        XCTAssertEqual(store.editor?.draft.baseURL, "http://localhost:11434")
        XCTAssertFalse(store.canSave, "model boşken kaydedilemez")

        store.editor?.draft.model = "qwen3.6:35b"
        await store.saveEditor()

        XCTAssertNil(store.editor)
        XCTAssertEqual(store.models.map(\.name), ["Ollama"])
        XCTAssertEqual(toasts.toasts.map(\.kind), [.success])
    }

    func testNameClashIsRefusedBeforeSaving() async {
        await add(name: "Qwen")
        store.beginAdding(.ollama)
        store.editor?.draft.name = "qwen"
        store.editor?.draft.model = "other"

        XCTAssertEqual(store.editorProblem, "Another model already uses this name")
        await store.saveEditor()
        XCTAssertEqual(store.models.count, 1)
    }

    func testEditingKeepsTheFileAndAllowsItsOwnName() async throws {
        await add(name: "Qwen")
        let model = try XCTUnwrap(store.models.first)

        store.beginEditing(model)
        XCTAssertNil(store.editorProblem, "kendi adı çakışma sayılmaz")
        store.editor?.draft.model = "qwen3.6:27b"
        await store.saveEditor()

        XCTAssertEqual(store.models.map(\.envFilePath), [model.envFilePath])
        XCTAssertEqual(store.models.first?.definition.model, "qwen3.6:27b")
    }

    func testDeepSeekNeedsAKeyToFeedTheBalance() async {
        store.beginAdding(.deepSeek)
        await store.saveEditor()
        XCTAssertNil(store.deepSeek, "anahtarsız DeepSeek kaydı bakiye okuyamaz")

        store.beginEditing(store.models[0])
        store.editor?.draft.apiKey = "sk-1"
        await store.saveEditor()
        XCTAssertEqual(store.deepSeek?.apiKey, "sk-1")
    }

    func testDeleteRemovesTheRecordAndClosesItsEditor() async throws {
        await add(name: "Qwen")
        let model = try XCTUnwrap(store.models.first)
        store.beginEditing(model)

        await store.delete(model)

        XCTAssertTrue(store.models.isEmpty)
        XCTAssertNil(store.editor)
        let deleted = await service.deletedPaths
        XCTAssertEqual(deleted, [model.envFilePath])
    }

    func testFailedSaveKeepsTheDraft() async {
        await service.setFailure(LumiError.configIOFailed(file: "/x", detail: "disk full"))
        store.beginAdding(.ollama)
        store.editor?.draft.model = "qwen3.6:35b"

        await store.saveEditor()

        XCTAssertEqual(store.editor?.draft.model, "qwen3.6:35b")
        XCTAssertTrue(store.models.isEmpty)
        XCTAssertEqual(toasts.toasts.map(\.kind), [.error])
    }

    private func add(name: String) async {
        store.beginAdding(.ollama)
        store.editor?.draft.name = name
        store.editor?.draft.model = "qwen3.6:35b"
        await store.saveEditor()
    }
}
