import Foundation

/// Full listens: each time an album was played from start to finish in one go. The one rule every screen uses (the calendar's
/// "start to finish", Album Turnovers, the album page, Query and the Top Charts ranking), so they always agree:
///
/// - every track of the album's real tracklist was played (a title listed twice, twice), in any order, repeats allowed;
/// - no pause between the album's own plays was longer than `defaultGap`;
/// - nothing that isn't on the album was played in between. A bonus track or another edition's track of the same album is part of it.
///
/// Playing the album twice in a row is two full listens. Albums without a real tracklist have none: "every track you have played"
/// would call a few songs a whole album.
enum FullListenEngine {
    /// An album counts only with at least this many differently named tracks: a single with a B-side isn't an album played through.
    static let minimumTracks = 4
    static let defaultGap = TimeInterval(QuerySpec.defaultSessionGapMinutes * 60)

    struct Listen: Hashable, Sendable {
        /// The first of the album's tracks in it, and the one that completed it.
        let start: Date
        let end: Date
    }

    struct AlbumListens: Sendable {
        let artist: String
        let album: String
        let tracks: Int
        /// Oldest first.
        let listens: [Listen]
        var imageURL: String?

        var count: Int { listens.count }
        var last: Date? { listens.last?.end }
    }

    enum Answer: Sendable {
        case value(AlbumListens)
        /// No real tracklist, or too few tracks on it.
        case notApplicable
        /// The tracklist hasn't been looked up yet.
        case pending
    }

    /// When every play of the history happened, to tell whether something else was played between two plays of an album.
    struct History: Sendable {
        private let times: [TimeInterval]

        /// `plays` must be the whole history (or all of it that could fall between the album's plays), ascending.
        init(_ plays: [ScrobbleSnapshot]) { times = plays.map { $0.playedAt.timeIntervalSinceReferenceDate } }

        /// Whether any play falls strictly between the two times. Asked about two neighbouring plays of one album, such a play can only
        /// be of something else.
        func hasPlay(between start: Date, and end: Date) -> Bool {
            let from = start.timeIntervalSinceReferenceDate, to = end.timeIntervalSinceReferenceDate
            var low = 0, high = times.count
            while low < high {
                let mid = (low + high) / 2
                if times[mid] > from { high = mid } else { low = mid + 1 }
            }
            return low < times.count && times[low] < to
        }
    }

    /// Tidies each title once (a large library repeats the same titles hundreds of thousands of times). For use on one task.
    final class TitleFolder {
        private var known: [String: String] = [:]
        func callAsFunction(_ title: String) -> String {
            if let hit = known[title] { return hit }
            let made = TextNormalization.normalizeTrackTitleFolded(title)
            known[title] = made
            return made
        }
    }

    /// The full listens of one album, given its real tracklist. nil when the list is too short to count.
    static func listens(of group: AlbumGroup, tracklist: [String], history: History, gap: TimeInterval = defaultGap, fold: TitleFolder = TitleFolder()) -> AlbumListens? {
        var required: [String: Int] = [:]
        for title in tracklist {
            let folded = fold(title)
            if !folded.isEmpty { required[folded, default: 0] += 1 }
        }
        let total = required.values.reduce(0, +)
        guard required.count >= minimumTracks else { return nil }
        let titles = Set(required.keys)

        var found: [Listen] = []
        var heard: [String: Int] = [:]
        var satisfied = 0
        var start: Date?
        var last: Date?
        for play in group.scrobbles {
            if let last, play.playedAt.timeIntervalSince(last) > gap || (satisfied > 0 && history.hasPlay(between: last, and: play.playedAt)) {
                heard = [:]; satisfied = 0; start = nil
            }
            last = play.playedAt
            let title = fold(group.title(play.trackName, on: titles))
            guard let needed = required[title] else { continue }
            if start == nil { start = play.playedAt }
            let count = heard[title, default: 0]
            heard[title] = count + 1
            if count < needed { satisfied += 1 }
            if satisfied == total {
                found.append(Listen(start: start!, end: play.playedAt))
                heard = [:]; satisfied = 0; start = nil
            }
        }
        return AlbumListens(artist: group.artist, album: group.displayName, tracks: total, listens: found)
    }

    static func answer(for group: AlbumGroup, turnover: AlbumTurnoverEngine.Snapshot, history: History, gap: TimeInterval = defaultGap, fold: TitleFolder = TitleFolder()) -> Answer {
        switch turnover.tracklist(for: onePlayPerTitle(group)) {
        case .pending: .pending
        case .none: .notApplicable
        case .titles(let listed): listens(of: group, tracklist: listed, history: history, gap: gap, fold: fold).map { .value($0) } ?? .notApplicable
        }
    }

    /// The match only asks which titles were played, so one play of each gives the same answer with far less work.
    private static func onePlayPerTitle(_ group: AlbumGroup) -> AlbumGroup {
        var seen: Set<String> = []
        return AlbumGroup(
            artist: group.artist, displayName: group.displayName, normalizedName: group.normalizedName, variants: group.variants,
            scrobbles: group.scrobbles.filter { seen.insert($0.trackName).inserted }, editionKey: group.editionKey, sameSongs: group.sameSongs
        )
    }

    struct Library: Sendable {
        /// Every album with at least one full listen.
        var albums: [AlbumListens] = []
        /// Albums with enough tracks played whose tracklist hasn't been looked up yet, so they can't be judged.
        var pending = 0
    }

    /// Every album's full listens over a whole history (`plays` ascending), grouped as Album Turnovers groups them.
    static func library(plays: [ScrobbleSnapshot], turnover: AlbumTurnoverEngine.Snapshot, gap: TimeInterval = defaultGap) -> Library {
        var library = Library()
        let history = History(plays)
        let fold = TitleFolder()
        for group in AlbumTurnoverEngine.filedGroups(plays, separateEditions: turnover.separateEditions) {
            // Fewer different titles than this can't be a whole album, whatever its tracklist says.
            guard Set(Set(group.scrobbles.map(\.trackName)).map { fold($0) }).count >= minimumTracks else { continue }
            switch answer(for: group, turnover: turnover, history: history, gap: gap, fold: fold) {
            case .pending: library.pending += 1
            case .notApplicable: break
            case .value(var album) where album.count > 0:
                album.imageURL = TextNormalization.firstNonPlaceholderImage(group.scrobbles.map(\.imageURL))
                library.albums.append(album)
            case .value: break
            }
        }
        return library
    }
}
