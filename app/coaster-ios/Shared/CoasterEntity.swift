import AppIntents
import Foundation

nonisolated struct CoasterEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Coaster"
    static let defaultQuery = CoasterQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}
nonisolated struct CoasterQuery: EntityQuery {
    func entities(for ids: [UUID]) async throws -> [CoasterEntity] { all.filter { ids.contains($0.id) } }
    func suggestedEntities() async throws -> [CoasterEntity] { all }
    private var all: [CoasterEntity] { SharedStore.coasters.map { CoasterEntity(id: $0.id, name: $0.name) } }
}
