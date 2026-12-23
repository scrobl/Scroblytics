import Foundation
import SwiftData
import os

extension Notification.Name {
    /// Posted (on the main actor) when a person's decision about an unmatched album track was made, undone or restored. Screens that count
    /// an album's plays against its tracklist reload on it.
    static let albumTrackDecisionsDidChange = Notification.Name("albumTrackDecisionsDidChange")
}

/// What a person decided about a song they played that isn't on its album's tracklist (Unmatched Tracks).
enum AlbumTrackVerdict: String, Codable, Sendable {
    /// It is the tracklist's song under another title: its plays count as that song's on this album.
    case sameSong
    /// It isn't one of the album's songs; the tool stops listing it. Nothing else changes.
    case notOnAlbum
}

/// One decision, for one title on one album. Made only by the person, never suggested or made by the app. Part of backups; nothing about
/// it leaves the Mac, and neither the plays nor the names shown change.
@Model
final class AlbumTrackDecision {
    /// `AlbumTrackDecisions.key(...)`.
    @Attribute(.unique) var key: String
    var artist: String
    var album: String
    /// The album is an edition counted on its own (`AlbumEditionMatch`), so the decision is for that exact name.
    var separateEdition: Bool
    var playedTitle: String
    /// The tracklist's title; only for `sameSong`.
    var tracklistTitle: String?
    /// `AlbumTrackVerdict` raw value.
    var verdict: String
    var decidedAt: Date

    init(key: String, artist: String, album: String, separateEdition: Bool, playedTitle: String, tracklistTitle: String?, verdict: AlbumTrackVerdict, decidedAt: Date) {
        self.key = key
        self.artist = artist
        self.album = album
        self.separateEdition = separateEdition
        self.playedTitle = playedTitle
        self.tracklistTitle = tracklistTitle
        self.verdict = verdict.rawValue
        self.decidedAt = decidedAt
    }
}

struct AlbumTrackDecisionSnapshot: Sendable, Equatable, Identifiable {
    var id: String { key }
    let key: String
    let artist: String
    let album: String
    let separateEdition: Bool
    let playedTitle: String
    let tracklistTitle: String?
    let verdict: AlbumTrackVerdict
    let decidedAt: Date

    init(artist: String, album: String, separateEdition: Bool, playedTitle: String, tracklistTitle: String?, verdict: AlbumTrackVerdict, decidedAt: Date = Date()) {
        key = AlbumTrackDecisions.key(albumKey: AlbumTrackDecisions.albumKey(artist: artist, album: album, separateEdition: separateEdition), title: playedTitle)
        self.artist = artist
        self.album = album
        self.separateEdition = separateEdition
        self.playedTitle = playedTitle
        self.tracklistTitle = verdict == .sameSong ? tracklistTitle : nil
        self.verdict = verdict
        self.decidedAt = decidedAt
    }

    init?(row: AlbumTrackDecision) {
        guard let verdict = AlbumTrackVerdict(rawValue: row.verdict) else { return nil }
        self.init(artist: row.artist, album: row.album, separateEdition: row.separateEdition, playedTitle: row.playedTitle,
                  tracklistTitle: row.tracklistTitle, verdict: verdict, decidedAt: row.decidedAt)
    }
}

/// Every decision, by album and then by the played title's normalized form.
struct AlbumTrackDecisionBook: Sendable {
    private(set) var byAlbum: [String: [String: AlbumTrackDecisionSnapshot]] = [:]
    var version = 0

    init(_ decisions: [AlbumTrackDecisionSnapshot] = []) {
        for decision in decisions {
            byAlbum[AlbumTrackDecisions.albumKey(artist: decision.artist, album: decision.album, separateEdition: decision.separateEdition), default: [:]][
                TextNormalization.normalizeTrackTitleFolded(decision.playedTitle)] = decision
        }
    }

    /// The decisions for an album group, whichever of its names they were made under.
    func decisions(for group: AlbumGroup) -> [String: AlbumTrackDecisionSnapshot] {
        guard !byAlbum.isEmpty else { return [:] }
        if group.editionKey != nil {
            return byAlbum[AlbumTrackDecisions.albumKey(artist: group.artist, album: group.displayName, separateEdition: true)] ?? [:]
        }
        var found: [String: AlbumTrackDecisionSnapshot] = [:]
        for name in Set(group.variants.map { AlbumTrackDecisions.albumKey(artist: group.artist, album: $0, separateEdition: false) }).sorted() {
            found.merge(byAlbum[name] ?? [:]) { $0.decidedAt >= $1.decidedAt ? $0 : $1 }
        }
        return found
    }

    /// Played title (normalized) → the tracklist's title, for the titles the person said are the same song.
    func sameSongs(for group: AlbumGroup) -> [String: String] {
        decisions(for: group).compactMapValues { $0.verdict == .sameSong ? $0.tracklistTitle : nil }
    }
}

/// The decisions the whole app reads: loaded at launch and after every change or restore.
enum AlbumTrackDecisions {
    private static let state = OSAllocatedUnfairLock<AlbumTrackDecisionBook>(initialState: AlbumTrackDecisionBook())
    private static let separator = "\u{241F}"

    static var current: AlbumTrackDecisionBook { state.withLock { $0 } }

    static func albumKey(artist: String, album: String, separateEdition: Bool) -> String {
        if separateEdition { return "edition:" + TextNormalization.editionIdentityKey(artist: artist, album: album) }
        return TextNormalization.artistIdentityKey(artist) + separator + TextNormalization.normalizeAlbumName(album)
    }

    static func key(albumKey: String, title: String) -> String {
        albumKey + separator + TextNormalization.normalizeTrackTitleFolded(title)
    }

    static func all(context: ModelContext) -> [AlbumTrackDecisionSnapshot] {
        ((try? context.fetch(FetchDescriptor<AlbumTrackDecision>())) ?? []).compactMap(AlbumTrackDecisionSnapshot.init(row:))
    }

    static func install(_ decisions: [AlbumTrackDecisionSnapshot]) {
        state.withLock { book in
            let version = book.version + 1
            book = AlbumTrackDecisionBook(decisions)
            book.version = version
        }
    }

    /// At launch: a handful of rows, read at once so the first page shown already uses them.
    @MainActor
    static func load(container: ModelContainer) {
        install(all(context: ModelContext(container)))
    }

    @MainActor
    static func save(_ decision: AlbumTrackDecisionSnapshot, container: ModelContainer) throws {
        try change(container) { context in
            try remove(decision.key, context)
            context.insert(row(decision))
        }
    }

    /// Undoes a decision, so the song is listed again.
    @MainActor
    static func undo(_ key: String, container: ModelContainer) throws {
        try change(container) { try remove(key, $0) }
    }

    static func row(_ decision: AlbumTrackDecisionSnapshot) -> AlbumTrackDecision {
        AlbumTrackDecision(key: decision.key, artist: decision.artist, album: decision.album, separateEdition: decision.separateEdition,
                           playedTitle: decision.playedTitle, tracklistTitle: decision.tracklistTitle, verdict: decision.verdict, decidedAt: decision.decidedAt)
    }

    private static func remove(_ key: String, _ context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<AlbumTrackDecision>(predicate: #Predicate { $0.key == key })) { context.delete(row) }
        // A unique value has to be gone from the database before it can be used again.
        try context.save()
    }

    @MainActor
    private static func change(_ container: ModelContainer, _ work: (ModelContext) throws -> Void) throws {
        let context = ModelContext(container)
        try work(context)
        // The saved "last completed listen-through" dates were worked out with the old answer; the next Overview load redoes them.
        for entry in try context.fetch(FetchDescriptor<AlbumTurnoverCompletionCache>()) { context.delete(entry) }
        try context.save()
        reload(context: context)
    }

    @MainActor
    static func reload(context: ModelContext) {
        install(all(context: context))
        NotificationCenter.default.post(name: .albumTrackDecisionsDidChange, object: nil)
    }
}

extension AlbumGroup {
    /// The title a play counts as against a tracklist (`listed`, normalized): its own, unless that isn't on the list and the person said it
    /// is the same song as one that is. So a decision left over from an earlier tracklist can never spoil a title that now matches.
    func title(_ played: String, on listed: Set<String>) -> String {
        guard !sameSongs.isEmpty else { return played }
        let key = TextNormalization.normalizeTrackTitleFolded(played)
        guard !listed.contains(key), let other = sameSongs[key], listed.contains(TextNormalization.normalizeTrackTitleFolded(other)) else { return played }
        return other
    }

    /// `plays` with each title as it counts against `tracklist`.
    func counted(_ plays: [ScrobbleSnapshot], on tracklist: [String]) -> [ScrobbleSnapshot] {
        guard !sameSongs.isEmpty else { return plays }
        let listed = Set(tracklist.map(TextNormalization.normalizeTrackTitleFolded).filter { !$0.isEmpty })
        return plays.map { play in
            let title = title(play.trackName, on: listed)
            guard title != play.trackName else { return play }
            return ScrobbleSnapshot(artistName: play.artistName, albumName: play.albumName, trackName: title, imageURL: play.imageURL, playedAt: play.playedAt, twin: play.twin)
        }
    }
}
