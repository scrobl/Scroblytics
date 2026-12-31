import Foundation
import Observation
import SwiftData
import SwiftUI

/// What a click on a point of an artist, album or track page's trend line hands to Query: the plays that make up that point (a day, week
/// or month of the page's period), one row each, newest first. Which plays belong to the page is decided the way the page counts them
/// (`EntityStatsEngine`), so Query lists as many plays as the point shows.
enum SparklineDrill {
    /// The page the trend line is on.
    enum Subject: Equatable, Sendable {
        case artist(String)
        case album(artist: String, album: String)
        /// `album` is set while the track page shows only one album's plays.
        case track(artist: String, track: String, album: String?)

        var name: String {
            switch self {
            case .artist(let artist): artist
            case .album(_, let album): album
            case .track(_, let track, _): track
            }
        }

        /// Whether a play counts on this page: the same two tests `EntityStatsEngine` applies, its loose database search and then the
        /// exact comparison.
        func includes(_ play: ScrobbleSnapshot) -> Bool {
            func isArtist(_ artist: String) -> Bool {
                play.artistName.localizedStandardContains(artist) && TextNormalization.artistIdentityKey(play.artistName) == TextNormalization.artistIdentityKey(artist)
            }
            func isAlbum(_ album: String, by artist: String) -> Bool {
                let (first, second) = NameKeys.albumSearchWords(album, artist: artist)
                return play.albumName.localizedStandardContains(first) && play.albumName.localizedStandardContains(second)
                    && NameKeys.albumMatches(play.albumName, album, artist: artist)
            }
            switch self {
            case .artist(let artist):
                return isArtist(artist)
            case .album(let artist, let album):
                return isAlbum(album, by: artist) && TextNormalization.trackMatchesArtistContext(trackArtist: play.artistName, context: artist)
            case .track(let artist, let track, let album):
                guard isArtist(artist), NameKeys.looselyContains(play.trackName, track), NameKeys.same(play.trackName, track) else { return false }
                guard let album else { return true }
                return NameKeys.same(play.albumName, album)
            }
        }
    }

    struct Drill: Equatable, Sendable {
        let spec: QuerySpec
        /// The name of the page the click was made on.
        let page: String
        /// How the click is named in the breadcrumb tooltip ("Scrobbles · Artist A · March 2026").
        let detail: String
    }

    /// The stretch of time a point stands for: its day, week or month, cut to the page's period (the first and last points can be partial).
    static func window(bucketStart start: Date, range: DateRange) -> DateRange {
        let next = TrendEngine.nextBucket(start, granularity: TrendEngine.autoGranularity(range))
        return DateRange(from: max(start, range.from), to: min(next.addingTimeInterval(-1), range.to))
    }

    /// How a point is named, in its tooltip and in Query: "Mar 4, 2026", "Week of Mar 2, 2026" or "March 2026".
    static func label(bucketStart start: Date, range: DateRange) -> String {
        TrendsDrill.label(start: start, granularity: TrendEngine.autoGranularity(range))
    }

    /// The query for one point. `plays` is the history as Query reads it (one spelling per artist, name corrections applied).
    static func drill(_ subject: Subject, bucketStart start: Date, range: DateRange, plays: [ScrobbleSnapshot]) -> Drill {
        let window = window(bucketStart: start, range: range)
        let counted = plays.filter { $0.playedAt >= window.from && $0.playedAt <= window.to && subject.includes($0) }
        var spec = TrendsDrill.spec(from: window.from, to: window.to, target: .scrobble)
        spec.groups = groups(subject, counted)
        spec.limit = max(QuerySpec.scrobbleLimit, counted.count)
        if case .album = subject {} else { spec.columns.append(QueryFieldRef("playAlbum")) }
        return Drill(spec: spec, page: subject.name, detail: "Scrobbles · \(subject.name) · \(label(bucketStart: start, range: range))")
    }

    /// The conditions that pick out the page's plays: one alternative for each way they are credited in this stretch (usually just one).
    /// Query compares whole names, so an album's play credited to "Artist A feat. Artist B" needs that credit named too.
    static func groups(_ subject: Subject, _ counted: [ScrobbleSnapshot]) -> [[QueryCondition]] {
        var seen = Set<[String]>()
        var groups: [[QueryCondition]] = []
        func add(_ conditions: [(field: String, value: String)]) {
            guard seen.insert(conditions.map { QueryMatcher.fold($0.value) }).inserted else { return }
            groups.append(conditions.map { QueryCondition($0.field, .textIs, [.text($0.value)]) })
        }
        func addPlay(artist: String, album: String, track: String) {
            switch subject {
            case .artist:
                add([("artist", artist)])
            case .album(let context, _):
                // A compilation's page counts every artist on it.
                add(TextNormalization.isCompilationArtist(context) ? [("playAlbum", album)] : [("artist", artist), ("playAlbum", album)])
            case .track(_, _, let scoped):
                add([("artist", artist), ("name", track)] + (scoped == nil ? [] : [("playAlbum", album)]))
            }
        }
        for play in counted { addPlay(artist: play.artistName, album: play.albumName, track: play.trackName) }
        if groups.isEmpty {
            switch subject {
            case .artist(let artist): addPlay(artist: artist, album: "", track: "")
            case .album(let artist, let album): addPlay(artist: artist, album: album, track: "")
            case .track(let artist, let track, let album): addPlay(artist: artist, album: album ?? "", track: track)
            }
        }
        return groups
    }

    /// Reads the history and builds the query off the main thread. nil if the history can't be read.
    static func load(_ subject: Subject, bucketStart start: Date, range: DateRange, container: ModelContainer) async -> Drill? {
        guard let plays = try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) else { return nil }
        return await offMain(priority: .userInitiated) { drill(subject, bucketStart: start, range: range, plays: plays) }
    }
}

/// Carries a click on a detail page's trend line to the window, which knows where Query opens. Each window has its own.
@MainActor
@Observable
final class PlaysQueryRouter {
    struct Request: Equatable {
        let id = UUID()
        let drill: SparklineDrill.Drill
    }

    /// The latest request. It stays here once taken, so everything watching for a new one sees it arrive.
    private(set) var request: Request?
    @ObservationIgnored private var takenID: UUID?

    func show(_ drill: SparklineDrill.Drill) { request = Request(drill: drill) }

    /// The query asked for, once: nil when there is nothing new.
    func take() -> SparklineDrill.Drill? {
        guard let request, request.id != takenID else { return nil }
        takenID = request.id
        return request.drill
    }
}

/// A Query page that arrives with its query already made, as a page of its own on the Tools stack.
struct HandedQuery: Hashable, Sendable {
    let id = UUID()
    let content: Content
    /// Set when the page was opened on top of another page of the same stack: the name its way back carries.
    var backTitle: String?

    enum Content: Sendable {
        case spec(QuerySpec)
        /// A saved set (`SavedConditionSet.id`), read when the page opens.
        case saved(UUID)
    }

    init(spec: QuerySpec, backTitle: String? = nil) {
        content = .spec(spec)
        self.backTitle = backTitle
    }

    init(savedSetID: UUID) { content = .saved(savedSetID) }

    static func == (a: HandedQuery, b: HandedQuery) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    /// Where a Query page that arrives with its query is shown. A new query gets a new page: without the identity, one that takes the place
    /// of an earlier one on the stack (another trend line clicked from a different tab) would keep the earlier page, with its query and
    /// results.
    func handedQueryDestination<Page: View>(@ViewBuilder page: @escaping (HandedQuery) -> Page) -> some View {
        navigationDestination(for: HandedQuery.self) { handed in
            page(handed)
                .id(handed.id)
                .navigationBarBackButtonHidden(true)
        }
    }
}
