import Foundation
import SwiftData

/// Combined Albums: the album names that are counted together as one album, for turnover and the album's tracklist. Reads the same groups
/// those screens count by, so what it lists is what they do. Never uses the network.
enum CombinedAlbums {
    /// Why the names of a group were put together.
    enum Reason: String, Codable, CaseIterable, Sendable {
        case similar, editions

        var label: String { self == .similar ? "Similar names" : "Editions" }

        var explanation: String {
            switch self {
            case .similar: "Joined only because the names look alike. They may be a misspelling of one album, or two different albums."
            case .editions: "The names are the same once edition words such as “(Deluxe Edition)”, capitals and punctuation are left out."
            }
        }
    }

    struct Name: Identifiable, Sendable, Equatable {
        /// `TextNormalization.editionIdentityKey`: spellings that differ only in capitals or spacing are one name.
        let id: String
        let title: String
        let plays: Int
        let songs: Int
        /// The person has already said this name belongs with the others.
        let reviewed: Bool
    }

    struct Album: Identifiable, Sendable {
        let id: String
        let artist: String
        let reason: Reason
        /// Most played first; always two or more.
        var names: [Name]
        let imageURL: String?

        var plays: Int { names.reduce(0) { $0 + $1.plays } }
        /// Every name beside the most played one has been looked at. A name that joins later hasn't, so the album is listed again.
        var isKept: Bool { names.dropFirst().allSatisfy(\.reviewed) }
    }

    static func find(groups: [AlbumGroup], reviewed: Set<String>) -> [Album] {
        groups.compactMap { group -> Album? in
            guard group.editionKey == nil, group.variants.count > 1 else { return nil }
            let byName = Dictionary(grouping: group.scrobbles) { TextNormalization.editionIdentityKey(artist: group.artist, album: $0.albumName) }
            guard byName.count > 1 else { return nil }
            let names = byName.map { key, plays -> Name in
                var spellings: [String: Int] = [:]
                for play in plays { spellings[play.albumName, default: 0] += 1 }
                let title = spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? group.displayName
                return Name(id: key, title: title, plays: plays.count, songs: Set(plays.map { TextNormalization.normalizeTrackTitle($0.trackName) }).count,
                            reviewed: reviewed.contains(key))
            }
            .sorted { ($1.plays, $0.title) < ($0.plays, $1.title) }
            let lead = TextNormalization.normalizeAlbumName(names[0].title)
            let editions = names.dropFirst().allSatisfy { TextNormalization.albumNamesDifferOnlyByEdition(TextNormalization.normalizeAlbumName($0.title), lead) }
            return Album(id: AlbumTurnoverEngine.groupKey(for: group), artist: group.artist, reason: editions ? .editions : .similar, names: names,
                         imageURL: TextNormalization.firstNonPlaceholderImage(group.scrobbles.reversed().map(\.imageURL)))
        }
    }

    static func load(container: ModelContainer) async throws -> [Album] {
        let history = try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
        return try await Task.detached(priority: .userInitiated) {
            var separate = Set<String>(), reviewed = Set<String>()
            for edition in try ModelContext(container).fetch(FetchDescriptor<AlbumEditionMatch>()) {
                if edition.countsSeparately { separate.insert(edition.editionKey) } else { reviewed.insert(edition.editionKey) }
            }
            return find(groups: AlbumTurnoverEngine.filedGroups(history, separateEditions: separate), reviewed: reviewed)
        }.value
    }
}
