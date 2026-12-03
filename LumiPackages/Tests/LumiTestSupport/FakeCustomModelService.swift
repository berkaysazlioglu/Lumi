import Foundation
import LumiKit

/// Bellekte yaşayan model kayıtları — gerçek `~/.claude`'a dokunmaz.
public actor FakeCustomModelService: CustomModelServicing {
    public static let directory = "/tmp/lumi-tests/.claude/lumi-models"

    public private(set) var models: [CustomModel]
    public private(set) var deletedPaths: [String] = []
    public var failure: Error?

    public init(models: [CustomModel] = []) {
        self.models = models
    }

    public func setFailure(_ value: Error?) { failure = value }

    public func list() async -> [CustomModel] {
        models.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func save(_ definition: CustomModelDefinition, replacing envFilePath: String?) async throws -> CustomModel {
        if let failure { throw failure }
        let path = envFilePath
            ?? "\(Self.directory)/\(CustomModelEnvironment.slug(for: definition.name)).\(CustomModelEnvironment.fileExtension)"
        let model = CustomModel(envFilePath: path, definition: definition)
        models.removeAll { $0.envFilePath == path }
        models.append(model)
        return model
    }

    public func delete(envFilePath: String) async throws {
        if let failure { throw failure }
        deletedPaths.append(envFilePath)
        models.removeAll { $0.envFilePath == envFilePath }
    }
}
