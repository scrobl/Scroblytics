import Foundation
import Combine
import SwiftData
import os

extension Notification.Name {
    /// Posted (on the main actor) when which albums count as compilations may have changed: the person changed a choice, a backup was
    /// restored, or a new read of the Apple Music library changed the answer for some album. Screens that rank albums reload on it.
    static let compilationsDidChange = Notification.Name("compilationsDidChange")
}

/// The person's own answer for one album name. Absent means automatic.
enum CompilationChoiceVerdict: String, Codable, Sendable, CaseIterable {
    /// Always one album under "Various Artists", whatever Apple Music or the plays say.
    case always
    /// Never a compilation: filed under each artist (an album by one artist with guests still counts together under that artist).
    case never
}

/// The person's choice for one album name (`TextNormalization.normalizeAlbumName`, so every edition name of the album shares it). Part of
/// backups; nothing about it leaves the Mac.
@Model
final class CompilationChoice {
    @Attribute(.unique) var key: String
    /// The album name as it was shown when the choice was made, for the backup and for reading the list.
    var album: String
    /// `CompilationChoiceVerdict` raw value.
    var verdict: String
    var createdAt: Date
    var updatedAt: Date

    init(key: String, album: String, verdict: CompilationChoiceVerdict, at date: Date = Date()) {
        self.key = key
        self.album = album
        self.verdict = verdict.rawValue
        self.createdAt = date
        self.updatedAt = date
    }
}

extension Album {
    /// True for the row a compilation's own decisions live on ("Fix album match…" made under "Various Artists"). It has no artist row
    /// and no play is credited to it, so the stale-row tidy-up leaves it alone and backups name "Various Artists" as its artist.
    var isCompilationRow: Bool {
        artist == nil && identityKey == TextNormalization.albumIdentityKey(artist: TextNormalization.variousArtistsLabel, album: title)
    }
}

/// One album as the Apple Music library holds it: the name, the album artist, the artists of its songs, and whether it reads as a compilation.
struct CompilationMusicAlbum: Sendable, Equatable {
    let album: String
    let albumArtist: String
    /// `TextNormalization.artistIdentityKey` of every song's artist and of the album artist, for matching against the artists in the plays.
    let artistKeys: Set<String>
    let isCompilation: Bool
}

/// Decides which album names are compilations, in this order:
/// 1. **The person's choice** for the name (`CompilationChoice`).
/// 2. **Apple Music's album artist**, for an album the saved library read has (matched by album name and at least one shared artist):
///    a compilation when the album artist is "Various Artists" or a soundtrack-style name, or when the album artist accounts for fewer
///    than half of the album's songs and at least two other, unrelated artists are on it (`isCompilation(albumArtist:songArtists:)`).
///    Music's own Compilation flag is not used: Music sets it on one artist's best-of albums too.
/// 3. Otherwise nil, and the plays decide (`TextNormalization.detectAlbumMerges`).
struct CompilationBook: Sendable {
    var music: [String: [CompilationMusicAlbum]] = [:]
    var choices: [String: CompilationChoiceVerdict] = [:]
    var version = 0

    /// What the person's choice or Apple Music says about a name, given the artists it was played under; nil when neither knows.
    func decision(normalizedAlbum norm: String, artists: some Sequence<String>) -> Bool? {
        if let choice = choices[norm] { return choice == .always }
        return musicDecision(normalizedAlbum: norm, artists: artists)
    }

    /// Apple Music's answer alone: true when any library album of that name sharing an artist with the plays is a compilation, false when
    /// such albums exist and none is, nil when the library has none.
    func musicDecision(normalizedAlbum norm: String, artists: some Sequence<String>) -> Bool? {
        guard let candidates = music[norm], !candidates.isEmpty else { return nil }
        var keys = Set<String>()
        var anyVariousArtists = false
        for artist in artists {
            if TextNormalization.isCompilationArtist(artist) { anyVariousArtists = true }
            keys.insert(TextNormalization.artistIdentityKey(artist))
        }
        let matching = anyVariousArtists ? candidates : candidates.filter { !$0.artistKeys.isDisjoint(with: keys) }
        guard !matching.isEmpty else { return nil }
        return matching.contains(where: \.isCompilation)
    }

    /// Where the automatic answer comes from, for the menu's wording.
    enum Source: Equatable, Sendable { case appleMusic(Bool), plays }

    func automaticSource(normalizedAlbum norm: String, artists: [String]) -> Source {
        if let answer = musicDecision(normalizedAlbum: norm, artists: artists) { return .appleMusic(answer) }
        return .plays
    }

    // MARK: The Apple Music rule

    /// True when `credit` is `albumArtist`, or a credit line naming it, or one of the names in a shared album-artist credit.
    static func isCovered(_ credit: String, by albumArtist: String) -> Bool {
        TextNormalization.artistIdentityKey(credit) == TextNormalization.artistIdentityKey(albumArtist)
            || TextNormalization.isCollabCreditOf(credit, base: albumArtist)
            || TextNormalization.isCollabCreditOf(albumArtist, base: credit)
            || TextNormalization.isCollabCreditOf(albumArtist, base: primaryCredit(credit))
    }

    /// The first name of a credit line ("Artist A & Artist B" → "Artist A"), lowercased.
    static func primaryCredit(_ credit: String) -> String {
        (TextNormalization.splitCollabCredits(credit).first ?? credit).lowercased()
    }

    /// The rule for one library album. `songArtists` holds one entry per song.
    static func isCompilation(albumArtist: String, songArtists: [String]) -> Bool {
        if TextNormalization.isCompilationArtist(albumArtist) { return true }
        guard !songArtists.isEmpty else { return false }
        let albumArtistName = albumArtist.trimmingCharacters(in: .whitespaces).isEmpty ? (songArtists.first ?? "") : albumArtist
        var own = 0
        var others = Set<String>()
        for credit in songArtists {
            if isCovered(credit, by: albumArtistName) { own += 1 } else { others.insert(primaryCredit(credit)) }
        }
        return own * 2 < songArtists.count && others.count >= 2
    }

    /// The library's albums, grouped by name and album artist, indexed by normalized name. A song present twice (a file and a streaming
    /// copy) counts once.
    static func musicIndex(_ rows: [AppleMusicDetailRow]) -> [String: [CompilationMusicAlbum]] {
        struct Group { var album: String; var albumArtist: String; var songs: [String: String] = [:] }
        var groups: [String: Group] = [:]
        for row in rows {
            let album = row.album.trimmingCharacters(in: .whitespaces)
            guard !album.isEmpty else { continue }
            let albumArtist = row.albumArtist.trimmingCharacters(in: .whitespaces).isEmpty ? row.artist : row.albumArtist
            let key = "\(album.lowercased())\u{1F}\(TextNormalization.artistIdentityKey(albumArtist))"
            var group = groups[key] ?? Group(album: album, albumArtist: albumArtist)
            group.songs["\(TextNormalization.artistIdentityKey(row.artist))\u{1F}\(row.title.lowercased())"] = row.artist
            groups[key] = group
        }
        var index: [String: [CompilationMusicAlbum]] = [:]
        for group in groups.values {
            let norm = TextNormalization.normalizeAlbumName(group.album)
            guard !norm.isEmpty else { continue }
            let artists = Array(group.songs.values)
            var keys = Set(artists.map(TextNormalization.artistIdentityKey))
            keys.insert(TextNormalization.artistIdentityKey(group.albumArtist))
            index[norm, default: []].append(CompilationMusicAlbum(album: group.album, albumArtist: group.albumArtist, artistKeys: keys,
                                                                  isCompilation: isCompilation(albumArtist: group.albumArtist, songArtists: artists)))
        }
        for key in index.keys { index[key]?.sort { ($0.albumArtist, $0.album) < ($1.albumArtist, $1.album) } }
        return index
    }
}

/// The book the whole app reads: choices loaded at launch, the Apple Music side loaded from the saved library read in the background
/// and again whenever a new read is saved.
enum Compilations {
    private static let state = OSAllocatedUnfairLock<CompilationBook>(initialState: CompilationBook())
    private static let observing = OSAllocatedUnfairLock(initialState: false)

    static var current: CompilationBook { state.withLock { $0 } }

    /// The key a choice is stored under.
    static func key(album: String) -> String { TextNormalization.normalizeAlbumName(album) }

    @discardableResult
    static func install(choices: [String: CompilationChoiceVerdict]) -> CompilationBook {
        state.withLock { book in
            book.choices = choices
            book.version += 1
            return book
        }
    }

    /// Replaces the Apple Music side. Returns true when any album's answer changed.
    @discardableResult
    static func install(music: [String: [CompilationMusicAlbum]]) -> Bool {
        state.withLock { book in
            guard book.music != music else { return false }
            book.music = music
            book.version += 1
            return true
        }
    }

    /// Reads the choices (a handful of rows) synchronously, so the first ranking shown already uses them, then loads the Apple Music
    /// side off the main thread and keeps it current.
    @MainActor
    static func load(container: ModelContainer) {
        install(choices: choices(context: ModelContext(container)))
        startObserving()
        Task.detached(priority: .utility) { await refreshMusic() }
    }

    static func choices(context: ModelContext) -> [String: CompilationChoiceVerdict] {
        let rows = (try? context.fetch(FetchDescriptor<CompilationChoice>())) ?? []
        var out: [String: CompilationChoiceVerdict] = [:]
        for row in rows { if let verdict = CompilationChoiceVerdict(rawValue: row.verdict) { out[row.key] = verdict } }
        return out
    }

    /// Rebuilds the Apple Music side from the saved read (none saved: empty, so the plays decide) and tells the screens if anything changed.
    static func refreshMusic() async {
        let rows = AppleMusicDetailsStorage.load()?.rows ?? []
        if install(music: CompilationBook.musicIndex(rows)) {
            await MainActor.run { NotificationCenter.default.post(name: .compilationsDidChange, object: nil) }
        }
    }

    @MainActor
    private static func startObserving() {
        guard observing.withLock({ started in defer { started = true }; return !started }) else { return }
        NotificationCenter.default.addObserver(forName: .appleMusicDetailsDidUpdate, object: nil, queue: .main) { _ in
            Task.detached(priority: .utility) { await refreshMusic() }
        }
    }

    /// Saves the person's choice for an album name (nil = back to automatic), rebuilds the book and tells the screens.
    @MainActor
    static func setChoice(_ verdict: CompilationChoiceVerdict?, album: String, container: ModelContainer) throws {
        let context = ModelContext(container)
        let key = key(album: album)
        guard !key.isEmpty else { return }
        var descriptor = FetchDescriptor<CompilationChoice>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        switch (verdict, existing) {
        case (nil, nil): return
        case (nil, let row?): context.delete(row)
        case (let verdict?, let row?):
            row.verdict = verdict.rawValue
            row.album = album
            row.updatedAt = Date()
        case (let verdict?, nil): context.insert(CompilationChoice(key: key, album: album, verdict: verdict))
        }
        // The saved "last completed listen-through" dates were worked out with the old grouping; the next Overview load redoes them.
        for entry in try context.fetch(FetchDescriptor<AlbumTurnoverCompletionCache>()) { context.delete(entry) }
        try context.save()
        install(choices: choices(context: context))
        NotificationCenter.default.post(name: .compilationsDidChange, object: nil)
    }

    #if DEBUG
    /// Checks only: puts a made-up book in place and returns the old one so it can be put back.
    @discardableResult
    static func useForTesting(_ book: CompilationBook) -> CompilationBook {
        state.withLock { current in
            let old = current
            current = book
            return old
        }
    }
    #endif
}
