import SwiftData
import SwiftUI

/// One saved query, as Library › Saved Queries lists it.
struct SavedQueryEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
}

/// The Library menu's Saved Queries submenu: every saved set, in the order of Query's own Sets menu.
struct SavedQueryMenu: View {
    let commands: WindowCommandState?

    var body: some View {
        let entries = commands?.savedQueries ?? []
        Menu("Saved Queries") {
            if entries.isEmpty {
                Button("No Saved Queries") {}.disabled(true)
            } else {
                ForEach(entries) { entry in
                    Button(entry.name) { commands?.openSavedQuery(entry.id) }
                }
            }
        }
        .disabled(commands == nil)
    }
}

/// Keeps the window's list of saved queries for the menu bar, which can't read the database itself.
struct SavedQueryMenuFeed: ViewModifier {
    let commands: WindowCommandState
    @Query(sort: \SavedConditionSet.name) private var savedSets: [SavedConditionSet]

    private var entries: [SavedQueryEntry] { savedSets.map { SavedQueryEntry(id: $0.id, name: $0.name) } }

    func body(content: Content) -> some View {
        content.onChange(of: entries, initial: true) { _, entries in commands.setSavedQueries(entries) }
    }
}

extension DetailNavigationCoordinator {
    /// Opens a saved query as the only page of the Tools stack. `source` is the tab it was asked for from, nil on the Tools tab itself,
    /// where a way back to another tab that is already there is kept: choosing one saved query after another still leads back to it.
    func openSavedQuery(_ id: UUID, from source: DetailPredecessor?) {
        let query = HandedQuery(savedSetID: id)
        if let back = source ?? predecessor {
            open(query, from: back)
        } else {
            goHome()
            path.append(query)
        }
    }
}

extension QueryBuilderModel {
    /// Loads the saved set a page was opened for. Save then updates that set, as when it is opened from the Sets menu.
    func loadSavedSet(_ id: UUID, context: ModelContext) {
        let found = try? context.fetch(FetchDescriptor<SavedConditionSet>(predicate: #Predicate { $0.id == id })).first
        if let found { load(found) }
    }
}
