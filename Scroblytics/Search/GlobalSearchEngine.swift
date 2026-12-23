import Foundation
import SwiftData

enum SearchResultKind: CaseIterable, Sendable {
    case artist, album, track

    var label: String {
        switch self {
        case .artist: return "Artist"
        case .album: return "Album"
        case .track: return "Track"
        }
    }

    var pluralLabel: String {
        switch self {
        case .artist: return "Artists"
        case .album: return "Albums"
        case .track: return "Tracks"
        }
    }

    var entity: TopChartsEntity {
        switch self {
        case .artist: return .artist
        case .album: return .album
        case .track: return .track
        }
    }
}

struct SearchResult: Identifiable, Hashable, Sendable {
    let kind: SearchResultKind
    let title: String
    let subtitle: String?
    let playCount: Int
    let imageURL: String?
    let artist: ArtistIdentity?
    let album: AlbumIdentity?
    let track: TrackIdentity?

    var id: String { "\(kind)\u{0}\(title)\u{0}\(subtitle ?? "")" }

    static func == (lhs: SearchResult, rhs: SearchResult) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Builds the same all-time, play-count-ranked library search used by the
/// command palette. The expensive scrobble aggregation is pure and can
/// run in a detached task; the overlay keeps the resulting snapshot for the
/// lifetime of one presentation and only filters that snapshot while typing.
enum GlobalSearchEngine {
    struct Candidates: Sendable {
        let artists: [SearchResult]
        let albums: [SearchResult]
        let tracks: [SearchResult]
        /// Each title in its search forms, worked out once so typing compares plain strings: without accents (`searchKey`), for a query
        /// typed without them, and with them (`accentedKey`), for a query that has some.
        fileprivate let keys: [SearchResultKind: [String]]
        fileprivate let accentedKeys: [SearchResultKind: [String]]

        init(artists: [SearchResult], albums: [SearchResult], tracks: [SearchResult]) {
            self.artists = artists
            self.albums = albums
            self.tracks = tracks
            keys = [
                .artist: artists.map { GlobalSearchEngine.searchKey($0.title) },
                .album: albums.map { GlobalSearchEngine.searchKey($0.title) },
                .track: tracks.map { GlobalSearchEngine.searchKey($0.title) },
            ]
            accentedKeys = [
                .artist: artists.map { GlobalSearchEngine.accentedKey($0.title) },
                .album: albums.map { GlobalSearchEngine.accentedKey($0.title) },
                .track: tracks.map { GlobalSearchEngine.accentedKey($0.title) },
            ]
        }

        func values(_ kind: SearchResultKind) -> [SearchResult] {
            switch kind {
            case .artist: artists
            case .album: albums
            case .track: tracks
            }
        }
    }

    /// What a search found: the rows to show, and how many of each kind matched in all (more than are shown when a kind is cut short).
    struct Outcome: Sendable {
        var results: [SearchResult]
        var totals: [SearchResultKind: Int]
    }

    /// How many rows of each kind are shown: a few of each when searching every kind, many when searching one.
    nonisolated static let rowsPerKindMixed = 6
    nonisolated static let rowsForOneKind = 200

    /// A title as search compares it: capitalization, accents and character width ignored ("besame" finds "Bésame").
    nonisolated static func searchKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The same with accents kept, for a query typed with accents: "é" finds "Déjà Vu" but not every plain "e".
    nonisolated static func accentedKey(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    private struct Group: Sendable {
        var artist: String
        var name: String
        var playCount = 0
        var albumCounts: [String: Int] = [:]
        var imageByAlbum: [String: String] = [:]
    }

    nonisolated static func makeCandidates(
        scrobbles: [ScrobbleSnapshot],
        imageLookup: [String: String]
    ) -> Candidates {
        var artistGroups: [String: Group] = [:]
        var albumGroups: [String: Group] = [:]
        var trackGroups: [String: Group] = [:]
        // A compilation is one album under "Various Artists", as in Top Charts and Query.
        let compilations = QueryCompilationIndex.index(for: scrobbles)
        let va = TextNormalization.variousArtistsLabel

        for scrobble in scrobbles {
            let artistKey = normalized(scrobble.artistName)
            var artist = artistGroups[artistKey] ?? Group(artist: scrobble.artistName, name: scrobble.artistName)
            artist.playCount += 1
            artistGroups[artistKey] = artist

            if !scrobble.albumName.isEmpty {
                let row = compilations.albumRow(artist: scrobble.artistName, album: scrobble.albumName)
                let albumKey = normalized(row.artist) + "\u{0}" + normalized(row.name)
                var album = albumGroups[albumKey] ?? Group(artist: row.artist, name: row.name)
                album.playCount += 1
                if let imageURL = scrobble.imageURL, album.imageByAlbum[row.name] == nil || scrobble.albumName == row.name {
                    album.imageByAlbum[row.name] = imageURL
                }
                albumGroups[albumKey] = album
                if row.artist == va {
                    var various = artistGroups[normalized(va)] ?? Group(artist: va, name: va)
                    various.playCount += 1
                    artistGroups[normalized(va)] = various
                }
            }

            let trackKey = artistKey + "\u{0}" + normalized(scrobble.trackName)
            var track = trackGroups[trackKey] ?? Group(artist: scrobble.artistName, name: scrobble.trackName)
            track.playCount += 1
            track.albumCounts[scrobble.albumName, default: 0] += 1
            if let imageURL = scrobble.imageURL { track.imageByAlbum[scrobble.albumName] = imageURL }
            trackGroups[trackKey] = track
        }

        let artists = artistGroups.values.map { group in
            let target = ImageTarget(kind: .artist, artist: group.artist, album: nil, track: nil)
            return SearchResult(
                kind: .artist, title: group.name, subtitle: nil,
                playCount: group.playCount,
                imageURL: ImageResolutionEngine.effectiveImageURL(for: target, lookup: imageLookup),
                artist: ArtistIdentity(name: group.name), album: nil, track: nil
            )
        }

        let albums = albumGroups.values.map { group in
            let target = ImageTarget(kind: .album, artist: group.artist, album: group.name, track: nil)
            return SearchResult(
                kind: .album, title: group.name, subtitle: group.artist,
                playCount: group.playCount,
                imageURL: ImageResolutionEngine.effectiveImageURL(
                    for: target, lookup: imageLookup, fallbackURL: group.imageByAlbum[group.name]
                ),
                artist: nil, album: AlbumIdentity(artist: group.artist, name: group.name), track: nil
            )
        }

        let tracks = trackGroups.values.map { group in
            let primaryAlbum = group.albumCounts.max { $0.value < $1.value }?.key
            let album = primaryAlbum.flatMap { $0.isEmpty ? nil : $0 }
            let target = ImageTarget(kind: .track, artist: group.artist, album: album, track: group.name)
            return SearchResult(
                kind: .track, title: group.name,
                subtitle: album.map { "\(group.artist) — \($0)" } ?? group.artist,
                playCount: group.playCount,
                imageURL: ImageResolutionEngine.effectiveImageURL(
                    for: target, lookup: imageLookup,
                    fallbackURL: primaryAlbum.flatMap { group.imageByAlbum[$0] }
                ),
                artist: nil, album: nil,
                track: TrackIdentity(artist: group.artist, name: group.name, album: album, imageURL: nil)
            )
        }

        return Candidates(artists: artists, albums: albums, tracks: tracks)
    }

    /// Returns up to `limitPerKind` matches in each section. Exact
    /// case-insensitive matches come first, then higher all-time play counts.
    nonisolated static func filter(
        candidates: Candidates,
        query: String,
        limitPerKind: Int = rowsPerKindMixed
    ) -> [SearchResult] {
        search(candidates: candidates, query: query, kinds: nil, limitPerKind: limitPerKind).results
    }

    /// Searches the given kinds (nil = all three), artists then albums then tracks. Within a kind, exact matches come first (capitalization
    /// and accents ignored), then higher all-time plays, then the title. `totals` counts every match, also those past the limit.
    nonisolated static func search(
        candidates: Candidates,
        query: String,
        kinds: Set<SearchResultKind>?,
        limitPerKind: Int
    ) -> Outcome {
        // Accents count only when the query has some: typed without them, it finds titles with or without.
        let plainNeedle = searchKey(query)
        let accentedNeedle = accentedKey(query)
        let usesAccents = plainNeedle != accentedNeedle
        let needle = usesAccents ? accentedNeedle : plainNeedle
        guard !needle.isEmpty else { return Outcome(results: [], totals: [:]) }
        var outcome = Outcome(results: [], totals: [:])
        for kind in SearchResultKind.allCases where kinds?.contains(kind) ?? true {
            let values = candidates.values(kind)
            let keys = (usesAccents ? candidates.accentedKeys[kind] : candidates.keys[kind]) ?? []
            var found: [(result: SearchResult, exact: Bool)] = []
            for (index, key) in keys.enumerated() where key.contains(needle) {
                found.append((values[index], key == needle))
            }
            outcome.totals[kind] = found.count
            found.sort { lhs, rhs in
                if lhs.exact != rhs.exact { return lhs.exact }
                if lhs.result.playCount != rhs.result.playCount { return lhs.result.playCount > rhs.result.playCount }
                return lhs.result.title.localizedStandardCompare(rhs.result.title) == .orderedAscending
            }
            outcome.results += found.prefix(limitPerKind).map(\.result)
        }
        return outcome
    }

    private nonisolated static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The search list, kept between searches: built once from the canonical history and the artwork index, and built again only when
/// either has changed (new plays, a renamed song, a name correction, a picture). Search shows the kept copy at once and swaps in a fresh one if needed.
actor GlobalSearchIndex {
    static let shared = GlobalSearchIndex()

    private struct Key: Equatable {
        /// A digest of every play's names and picture. Counts and dates aren't enough: a song renamed on Last.fm and synced again keeps
        /// the same number of plays at the same times.
        var plays: Int
        var nameBook: Int
        var images: Int
    }

    private var key: Key?
    private var candidates: GlobalSearchEngine.Candidates?
    private var building: Task<GlobalSearchEngine.Candidates, Never>?

    /// The last list made, without waiting (nil before the first).
    var latest: GlobalSearchEngine.Candidates? { candidates }

    /// The list for the history as it is now. Concurrent callers share one build.
    func current(container: ModelContainer) async -> GlobalSearchEngine.Candidates {
        if let building { return await building.value }
        let task = Task.detached(priority: .userInitiated) { () -> (Key, [ScrobbleSnapshot], [String: String]) in
            let plays = (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? []
            let lookup = (try? ImageResolutionEngine.imageLookup(context: ModelContext(container))) ?? [:]
            let key = Key(
                plays: Self.digest(plays), nameBook: NameCorrections.current.version, images: lookup.hashValue
            )
            return (key, plays, lookup)
        }
        let builder = Task<GlobalSearchEngine.Candidates, Never> {
            let (newKey, plays, lookup) = await task.value
            if let candidates = self.candidates, self.key == newKey { return candidates }
            let made = await Task.detached(priority: .userInitiated) {
                GlobalSearchEngine.makeCandidates(scrobbles: plays, imageLookup: lookup)
            }.value
            self.store(made, key: newKey)
            return made
        }
        building = builder
        let result = await builder.value
        building = nil
        return result
    }

    private nonisolated static func digest(_ plays: [ScrobbleSnapshot]) -> Int {
        var hasher = Hasher()
        hasher.combine(plays.count)
        for play in plays {
            hasher.combine(play.artistName)
            hasher.combine(play.albumName)
            hasher.combine(play.trackName)
            hasher.combine(play.imageURL)
        }
        return hasher.finalize()
    }

    private func store(_ made: GlobalSearchEngine.Candidates, key newKey: Key) {
        candidates = made
        key = newKey
    }

    /// Builds the list in the background a little after launch, so the first search opens quickly.
    nonisolated static func prewarm(container: ModelContainer, after delay: Duration = .seconds(20)) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            _ = await shared.current(container: container)
        }
    }
}
