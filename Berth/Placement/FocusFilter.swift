import AppIntents

struct DockEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Dock"
    static var defaultQuery = DockQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct DockQuery: EntityQuery {
    @MainActor private var all: [DockEntity] {
        DockController.shared?.state.docks.map { DockEntity(id: $0.id, name: $0.name) } ?? []
    }
    func entities(for identifiers: [UUID]) async throws -> [DockEntity] { await all.filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [DockEntity] { await all }
}

struct DockFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Show or Hide Docks"
    static var description: IntentDescription? = "Choose which docks appear while this Focus is on."
    @Parameter(title: "Show") var shown: [DockEntity]?
    @Parameter(title: "Hide") var hidden: [DockEntity]?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Show \(shown?.count ?? 0), hide \(hidden?.count ?? 0) docks") }

    /// macOS also calls this with empty values when the Focus ends.
    func perform() async throws -> some IntentResult {
        let show = Set(shown?.map(\.id) ?? [])
        let hide = Set(hidden?.map(\.id) ?? [])
        await MainActor.run { DockController.shared?.applyFocus(show: show, hide: hide) }
        return .result()
    }
}
