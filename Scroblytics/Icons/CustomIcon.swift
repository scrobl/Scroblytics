import Foundation
import SwiftData

/// An icon the person defines: shown beside every item that matches its rule. The rule is a Query's conditions, stored as a `QuerySpec`
/// (so it carries what it applies to, songs, albums or artists, and the schema version it was written with). User-authored, so part of
/// native backups. Which items match is worked out by `CustomIconEngine` and never stored here.
@Model
final class CustomIcon {
    @Attribute(.unique) var id: UUID
    var name: String
    /// An SF Symbol's name.
    var symbol: String
    /// "#RRGGBB".
    var colorHex: String
    var ruleData: Data
    var isEnabled: Bool
    /// Icons are drawn, and the first few chosen, in this order.
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(), name: String, symbol: String, colorHex: String, ruleData: Data, isEnabled: Bool = true, sortOrder: Int = 0,
        createdAt: Date = Date(), updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.ruleData = ruleData
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension QueryTarget {
    /// "song", "album" or "artist": what an icon says it marks.
    func iconNoun(_ count: Int = 1) -> String {
        let noun = switch self {
        case .artist: "artist"
        case .album: "album"
        case .track, .scrobble, .session: "song"
        }
        return count == 1 ? noun : noun + "s"
    }
}

/// A `CustomIcon` as a plain value, safe to hand between actors and to draw from.
struct CustomIconDefinition: Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var symbol: String
    var colorHex: String
    /// nil when the saved rule can't be read (written by a newer version): the icon is kept, and matches nothing.
    var rule: QuerySpec?
    var isEnabled: Bool
    var sortOrder: Int

    init(id: UUID = UUID(), name: String, symbol: String, colorHex: String, rule: QuerySpec?, isEnabled: Bool = true, sortOrder: Int = 0) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.rule = rule
        self.isEnabled = isEnabled
        self.sortOrder = sortOrder
    }

    init(_ icon: CustomIcon) {
        self.init(
            id: icon.id, name: icon.name, symbol: icon.symbol, colorHex: icon.colorHex, rule: try? QuerySpec.decode(icon.ruleData),
            isEnabled: icon.isEnabled, sortOrder: icon.sortOrder
        )
    }

    /// A rule is only its conditions and what it applies to: sorting, limits, columns and periods don't belong to an icon.
    static func rule(target: QueryTarget, groups: [[QueryCondition]]) -> QuerySpec {
        var spec = QuerySpec(target: target)
        spec.groups = groups.filter { !$0.isEmpty }
        return spec
    }
}

extension Notification.Name {
    /// An icon was added, changed, reordered, removed or restored.
    static let customIconsDidChange = Notification.Name("CustomIconsDidChange")
    /// The person's own tags on something changed on this Mac.
    static let personalTagsDidChange = Notification.Name("PersonalTagsDidChange")
    /// An album's tracklist was looked up, or which one it is compared with was changed.
    static let albumTracklistsDidChange = Notification.Name("AlbumTracklistsDidChange")
    /// A song was loved, unloved, flagged or unflagged on this Mac.
    static let markedTracksDidChange = Notification.Name("MarkedTracksDidChange")
}

/// The saved icons: every change goes through here, so every change is announced.
@MainActor
enum CustomIconLibrary {
    static func definitions(context: ModelContext) -> [CustomIconDefinition] {
        let descriptor = FetchDescriptor<CustomIcon>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])
        return ((try? context.fetch(descriptor)) ?? []).map(CustomIconDefinition.init)
    }

    /// Adds the icon at the end of the list, or updates the one with the same id where it is.
    static func save(_ definition: CustomIconDefinition, context: ModelContext) throws {
        guard let rule = definition.rule else { return }
        let data = try rule.encoded()
        let id = definition.id
        var descriptor = FetchDescriptor<CustomIcon>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let name = definition.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let icon = try context.fetch(descriptor).first {
            icon.name = name
            icon.symbol = definition.symbol
            icon.colorHex = definition.colorHex
            icon.ruleData = data
            icon.isEnabled = definition.isEnabled
            icon.updatedAt = Date()
        } else {
            let last = definitions(context: context).map(\.sortOrder).max() ?? -1
            context.insert(CustomIcon(
                id: definition.id, name: name, symbol: definition.symbol, colorHex: definition.colorHex, ruleData: data,
                isEnabled: definition.isEnabled, sortOrder: last + 1
            ))
        }
        try commit(context)
    }

    static func delete(id: UUID, context: ModelContext) throws {
        for icon in try context.fetch(FetchDescriptor<CustomIcon>(predicate: #Predicate { $0.id == id })) { context.delete(icon) }
        try commit(context)
    }

    /// Puts the icons in the order of `ids`; any not named keep their order after them.
    static func reorder(_ ids: [UUID], context: ModelContext) throws {
        let icons = try context.fetch(FetchDescriptor<CustomIcon>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]))
        let position = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = icons.enumerated().sorted { a, b in
            (position[a.element.id] ?? ids.count + a.offset) < (position[b.element.id] ?? ids.count + b.offset)
        }
        for (index, item) in ordered.enumerated() { item.element.sortOrder = index }
        try commit(context)
    }

    private static func commit(_ context: ModelContext) throws {
        try context.save()
        NotificationCenter.default.post(name: .customIconsDidChange, object: nil)
    }
}
