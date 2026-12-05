import Foundation
import SwiftData

/// What the listening-profile share card says about a period of someone's listening: who they play, what kind of music it is, where it
/// comes from, when they listen and what the seasons and the weather bring out. Every figure comes from the engine that already shows it
/// somewhere in the app; nothing is looked up online (only saved genres, release dates, origins, lengths and weather are read).
///
/// Overview's Metric toggle decides how the artists, albums, top song and countries are ranked: by plays, or by time listened. Genres,
/// decades, listening hours, seasons and weather count plays either way.
struct ListeningProfile: Sendable, Equatable {
    struct Item: Sendable, Equatable {
        var name: String
        var artist: String?
        var plays: Int
        var imageURL: String?
        /// Time listened, from the saved track lengths; only when the card ranks by time.
        var seconds: Int? = nil
    }

    /// One bar of the genre or decade chart.
    struct Bar: Sendable, Equatable {
        var label: String
        /// Length against the longest bar (0–1).
        var share: Double
        /// Of everything the chart counts, in whole percent.
        var percent: Int
    }

    struct Country: Sendable, Equatable {
        var code: String
        var name: String
        /// Of the plays whose artist's country is known.
        var percent: Int
    }

    /// The album picked for one season or one kind of weather.
    struct AlbumPick: Sendable, Equatable {
        var album: String
        var artist: String
        var imageURL: String?
        /// Its plays inside that season or weather.
        var plays: Int
        /// How much more often than usual it is played there (1.5 is half again); nil for the plain most-played pick.
        var lift: Double?
    }

    struct SeasonRow: Sendable, Equatable {
        var season: Season
        /// Of all plays in the period.
        var percent: Int
        /// The album that leans furthest toward the season; nil when none leans clearly enough, on enough days.
        var usual: AlbumPick?
        var most: AlbumPick?
    }

    struct WeatherRow: Sendable, Equatable {
        /// "Rain", "Cold"…
        var choice: String
        var usual: AlbumPick?
        var most: AlbumPick?
    }

    var periodLabel: String
    /// Ranked by time listened rather than plays: what was asked for, as long as at least one track length is known.
    var ranksByTime: Bool
    /// The first play of the whole history, whatever the period.
    var since: Date?
    /// "Mostly rock and pop, with the 1990s played most."; empty when neither genres nor release years are known.
    var sentence: String

    var scrobbles: Int
    var artists: Int
    var albums: Int
    var tracks: Int
    /// Artists first played in the period; nil for all time, where that is every artist.
    var newArtists: Int?
    var perDay: Double
    /// From the saved track lengths; nil when none is known.
    var timeListenedSeconds: Int?
    /// Time listened over the days of the period.
    var secondsPerDay: Int
    /// "Vs 30 days ago" and "+4%"; nil without a comparison. All time has none, and nor has a card ranked by time (the comparison is of
    /// scrobbles).
    var comparison: ShareStat?
    var currentStreak: Int

    var topArtists: [Item]
    /// The share of all plays held by the ten most played artists; nil with fewer than ten artists.
    var topTenPercent: Int?
    var topAlbums: [Item]
    var genres: [Bar]
    var decades: [Bar]
    var countries: [Country]
    var countryCount: Int
    /// Plays by hour of the day, midnight first; empty when there are none.
    var hours: [Int]
    var seasons: [SeasonRow]
    var weather: [WeatherRow]
    /// Whether the weather leanings allowed for the time of year.
    var weatherAllowsForSeason: Bool
    var topSong: Item?

    var busiestHour: Int? { hours.indices.max { (hours[$0], $1) < (hours[$1], $0) } }
}

enum ListeningProfileEngine {
    static let topCount = 5
    static let genreCount = 5
    static let countryRows = 3
    /// The order the weather tiles stand in on the card.
    static let weatherChoices = ["Rain", "Clear", "Cloudy", "Cold", "Hot", "Snow"]

    /// Everything besides the plays that a profile reads: saved data only.
    struct Library: Sendable {
        var durations = DurationEngine.Snapshot.empty
        var releaseDates = ReleaseDateEngine.Snapshot.empty
        var origins = QueryOriginSnapshot.empty
        var weather = WeatherSnapshot.empty
        /// `EntityTagsSnapshot.artistKey` → the artist's saved community tags.
        var artistTags: [String: [String]] = [:]
        var imageLookup: [String: String] = [:]
    }

    struct Request: Sendable {
        var periodLabel: String
        var isAllTime: Bool
        var range: DateRange
        var compareRange: DateRange? = nil
        /// What the comparison is against ("30 days ago"); nil when none is chosen.
        var compareLabel: String? = nil
        /// Overview's Metric toggle.
        var metric = TopChartsMetric.scrobbles
        var hemisphere = Hemisphere.north
        /// Whether weather leanings allow for the time of year, as Trends › Leaning into the weather is set.
        var adjustWeatherForSeason = true
        var now = Date()
    }

    /// `plays` is the whole history, oldest first, with artist spellings merged. Nil when nothing was played in the period.
    static func build(plays: [ScrobbleSnapshot], request: Request, library: Library, places: PlaceCoordinates = .bundled) -> ListeningProfile? {
        let range = request.range
        let inRange = plays.filter { $0.playedAt >= range.from && $0.playedAt <= range.to }
        guard !inRange.isEmpty else { return nil }

        // The totals are the Overview's own, so the card and the page cannot disagree.
        let totals = OverviewTotalsEngine.fetch(scrobbles: plays, range: range, compareRange: request.compareRange)

        let lengths = library.durations.secondsLookup
        let seconds = DurationEngine.timeListenedSeconds(scrobbles: inRange, lookup: lengths)
        // With no length known at all, ranking by time would be a list of zeros.
        let metric = seconds > 0 ? request.metric : .scrobbles
        let byTime = metric == .timeListened
        let days = max(1, range.to.timeIntervalSince(range.from) / 86400)

        var comparison: ShareStat?
        if !request.isAllTime, !byTime, let label = request.compareLabel, let previous = totals.compare?.scrobbles {
            if previous == 0 {
                if totals.scrobbles > 0 { comparison = ShareStat(label: "Vs \(label)", value: "New") }
            } else if let percent = OverviewTotalsEngine.percentChange(current: totals.scrobbles, previous: previous) {
                comparison = ShareStat(label: "Vs \(label)", value: (percent > 0 ? "+" : "") + "\(percent)%")
            }
        }

        // Top lists, ranked as Top Charts ranks them.
        func ranked(_ entity: TopChartsEntity, limit: Int) -> [TopChartEntry] {
            TopChartsEngine.fetchRankings(
                scrobbles: inRange, entity: entity, range: range, limit: limit, includePeak: false, metric: metric,
                durationLookup: byTime ? lengths : [:], imageLookup: library.imageLookup
            )
        }
        let artists = ranked(.artist, limit: 10)
        let albums = ranked(.album, limit: topCount)
        let songs = ranked(.track, limit: 1)
        let topTen = artists.count < 10 ? nil : percent(artists.reduce(0) { $0 + $1.metricValue(for: metric) }, of: byTime ? seconds : inRange.count)

        // Genres, weighted as the Overview's Top Tags weighs them.
        var playsByArtist: [String: Int] = [:]
        for play in inRange { playsByArtist[play.artistName, default: 0] += 1 }
        let tags = TopTagsEngine.weighted(playsByArtist: playsByArtist, tags: { library.artistTags[EntityTagsSnapshot.artistKey($0)] }, limit: genreCount)
        let heaviest = tags.first?.weight ?? 0
        let tagTotal = tags.reduce(0) { $0 + $1.weight }
        let genres = tags.map { ListeningProfile.Bar(label: $0.tag, share: Double($0.weight) / Double(max(1, heaviest)), percent: percent($0.weight, of: tagTotal)) }

        let decadeCounts = decadeCounts(inRange: inRange, all: plays, releaseDates: library.releaseDates, now: request.now)
        let dated = decadeCounts.reduce(0, +)
        let biggest = decadeCounts.max() ?? 0
        let decades: [ListeningProfile.Bar] = dated == 0 ? [] : decadeCounts.indices
            .filter { Double(decadeCounts[$0]) / Double(dated) >= 0.01 }
            .map { ListeningProfile.Bar(label: decadeShortLabel($0), share: Double(decadeCounts[$0]) / Double(biggest), percent: percent(decadeCounts[$0], of: dated)) }
        let leadingDecade = dated == 0 ? nil : decadeCounts.firstIndex(of: biggest)

        // Countries, placed and measured as Overview's origin map does it.
        let map = OriginMapEngine.compute(
            scrobbles: inRange, origins: library.origins, durations: byTime ? library.durations : .empty, range: range,
            metric: byTime ? .timeListened : .plays, places: places
        )
        let countries = map.countries.prefix(countryRows).map { ListeningProfile.Country(code: $0.code, name: $0.name, percent: percent($0.weight, of: map.mapped)) }

        var hours = [Int](repeating: 0, count: 24)
        for cell in HeatmapEngine.buildCells(scrobbles: inRange, from: range.from, to: range.to) { hours[cell.hour] += cell.count }

        // Seasons and weather share one pass over the calendar.
        let prepared = TrendsLeaningsEngine.prepare(scrobbles: inRange, range: range, target: .album)
        var monthPlays = [Int](repeating: 0, count: 13)
        for play in inRange { monthPlays[AppCalendars.listening.component(.month, from: play.playedAt)] += 1 }
        let seasons: [ListeningProfile.SeasonRow] = Season.allCases.compactMap { season in
            let months = Set(season.months(in: request.hemisphere))
            let count = months.reduce(0) { $0 + monthPlays[$1] }
            guard count > 0 else { return nil }
            // Not adjusted for the month: the month is the very thing being asked about.
            let judged = TrendsLeaningsEngine.judge(prepared, adjust: false) { _, play in months.contains(play.month) }
            guard judged.most != nil else { return nil }
            return ListeningProfile.SeasonRow(
                season: season, percent: percent(count, of: inRange.count),
                usual: pick(judged.result.toward.first, leaning: true, lookup: library.imageLookup),
                most: pick(judged.most, leaning: false, lookup: library.imageLookup)
            )
        }

        var weather: [ListeningProfile.WeatherRow] = []
        if !library.weather.isEmpty {
            let samples = prepared.plays.map { library.weather.sample(at: $0.playedAt) }
            weather = weatherChoices.compactMap { choice in
                let judged = TrendsLeaningsEngine.judge(prepared, adjust: request.adjustWeatherForSeason) { position, _ in
                    samples[position].flatMap { TrendsLeaningsEngine.isWeather($0, weather: library.weather, choice: choice) }
                }
                guard judged.most != nil else { return nil }
                return ListeningProfile.WeatherRow(
                    choice: choice, usual: pick(judged.result.toward.first, leaning: true, lookup: library.imageLookup),
                    most: pick(judged.most, leaning: false, lookup: library.imageLookup)
                )
            }
        }

        return ListeningProfile(
            periodLabel: request.periodLabel, ranksByTime: byTime, since: plays.first?.playedAt,
            sentence: sentence(genres: genres.map(\.label), decade: leadingDecade),
            scrobbles: totals.scrobbles, artists: totals.artists, albums: totals.albums, tracks: totals.tracks,
            newArtists: request.isAllTime ? nil : totals.newArtists, perDay: totals.perDay,
            timeListenedSeconds: seconds > 0 ? seconds : nil, secondsPerDay: Int((Double(seconds) / days).rounded()), comparison: comparison,
            currentStreak: ListeningStreakEngine.fetch(scrobbles: plays).currentStreak,
            topArtists: artists.prefix(topCount).map { ListeningProfile.Item(name: $0.name, artist: nil, plays: $0.playcount, imageURL: $0.imageURL, seconds: $0.timeListenedSeconds) },
            topTenPercent: topTen,
            topAlbums: albums.map { ListeningProfile.Item(name: $0.name, artist: $0.artist, plays: $0.playcount, imageURL: $0.imageURL, seconds: $0.timeListenedSeconds) },
            genres: genres, decades: decades,
            countries: Array(countries), countryCount: map.countries.count,
            hours: hours, seasons: seasons, weather: weather, weatherAllowsForSeason: request.adjustWeatherForSeason,
            topSong: songs.first.map { topSong($0, inRange: inRange, lookup: library.imageLookup) }
        )
    }

    /// The top song with the cover of the album it is mostly played on (a picture set for the song itself comes first).
    private static func topSong(_ entry: TopChartEntry, inRange: [ScrobbleSnapshot], lookup: [String: String]) -> ListeningProfile.Item {
        let artist = entry.artist ?? ""
        let own = inRange.filter { $0.trackName == entry.name && $0.artistName == artist }
        let album = ReleaseDateEngine.primaryAlbum(scrobbles: own) ?? entry.album
        let carried = TextNormalization.firstNonPlaceholderImage(own.filter { $0.albumName == album }.map(\.imageURL))
            ?? TextNormalization.firstNonPlaceholderImage(own.map(\.imageURL))
        let image = ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: .track, artist: artist, album: album, track: entry.name), lookup: lookup, fallbackURL: carried)
        return ListeningProfile.Item(name: entry.name, artist: entry.artist, plays: entry.playcount, imageURL: image ?? entry.imageURL, seconds: entry.timeListenedSeconds)
    }

    private static func pick(_ item: TrendsLeaningItem?, leaning: Bool, lookup: [String: String]) -> ListeningProfile.AlbumPick? {
        item.map {
            ListeningProfile.AlbumPick(
                album: $0.name, artist: $0.artist, imageURL: TrendsLeaningsEngine.imageURL(for: $0, lookup: lookup),
                plays: $0.inWeather, lift: leaning ? $0.lift : nil
            )
        }
    }

    /// Plays in the period per release decade (`TrendsDecadeRiver.decades`), release years as Query gives them. Plays with no saved date
    /// are left out.
    private static func decadeCounts(inRange: [ScrobbleSnapshot], all: [ScrobbleSnapshot], releaseDates: ReleaseDateEngine.Snapshot, now: Date) -> [Int] {
        var counts = [Int](repeating: 0, count: TrendsDecadeRiver.decades.count)
        var spec = QuerySpec(target: .track)
        spec.columns = [QueryFieldRef("releaseYear"), QueryFieldRef("plays")]
        spec.asOf = now
        guard let validated = try? spec.validate(against: .standard) else { return counts }
        var snapshots = QuerySnapshots()
        snapshots.releaseDates = releaseDates
        let result = QueryEngine.evaluate(validated, run: QueryRun(target: .track, asOf: now, scrobbles: inRange, allTimeScrobbles: all, snapshots: snapshots))
        guard let yearKey = result.columns.first(where: { $0.field.id == "releaseYear" })?.cacheKey,
              let playsKey = result.columns.first(where: { $0.field.id == "plays" })?.cacheKey else { return counts }
        for row in result.rows {
            guard case .value(.number(let year))? = row.cells[yearKey], case .value(.number(let plays))? = row.cells[playsKey] else { continue }
            counts[TrendsDecadeRiver.decadeIndex(forYear: Int(year))] += Int(plays)
        }
        return counts
    }

    /// Under a decade's column: "≤60s", "70s" … "20s".
    static func decadeShortLabel(_ index: Int) -> String {
        index == 0 ? "≤60s" : String(format: "%02ds", (60 + index * 10) % 100)
    }

    /// The line under the person's name: the two leading genres and the leading release decade, as far as they are known.
    static func sentence(genres: [String], decade: Int?) -> String {
        let leading = genres.prefix(2).joined(separator: " and ")
        let era: String? = decade.map { $0 == 0 ? "music from before 1970" : "the \(1960 + $0 * 10)s" }
        switch (leading.isEmpty, era) {
        case (false, let era?): return "Mostly \(leading), with \(era) played most."
        case (false, nil): return "Mostly \(leading)."
        case (true, let era?): return era.prefix(1).uppercased() + era.dropFirst() + " played most."
        case (true, nil): return ""
        }
    }

    /// Whole percent, rounded; 0 of nothing.
    static func percent(_ part: Int, of whole: Int) -> Int {
        whole > 0 ? Int((Double(part) / Double(whole) * 100).rounded()) : 0
    }
}

// MARK: - Reading

@ModelActor
private actor ListeningProfileReader {
    func library() -> ListeningProfileEngine.Library {
        var tags: [String: [String]] = [:]
        for artist in (try? modelContext.fetch(FetchDescriptor<Artist>())) ?? [] {
            if let saved = artist.communityTags { tags[artist.normalizedName] = saved }
        }
        return ListeningProfileEngine.Library(
            durations: DurationEngine.loadSnapshot(context: modelContext),
            releaseDates: ReleaseDateEngine.loadSnapshot(context: modelContext),
            origins: QueryOriginSnapshot.load(context: modelContext),
            weather: WeatherSnapshot.load(),
            artistTags: tags,
            imageLookup: (try? ImageResolutionEngine.imageLookup(context: modelContext)) ?? [:]
        )
    }
}

enum ListeningProfileLoader {
    /// Reads the history and the saved data and works the profile out, all off the main thread. Nil when nothing was played in the period.
    static func profile(container: ModelContainer, request: ListeningProfileEngine.Request) async throws -> ListeningProfile? {
        let (plays, library) = try await offMain {
            let plays = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            return (plays, await ListeningProfileReader(modelContainer: container).library())
        }
        return await Task.detached(priority: .userInitiated) {
            ListeningProfileEngine.build(plays: plays, request: request, library: library)
        }.value
    }
}
