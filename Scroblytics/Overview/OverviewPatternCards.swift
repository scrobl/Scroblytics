import SwiftUI

/// A song one of the pattern cards shows.
struct OverviewPatternSong: Identifiable, Hashable, Sendable {
    let artist: String
    let track: String
    var album: String?
    var imageURL: String?
    let stats: PlayPatternStats
    /// What the chip beside it says.
    let chip: String
    /// A second line under the artist, where the chip needs one to make sense.
    var note: String?
    var id: String { "\(artist)\u{241F}\(track)" }
}

/// What Overview's listening-pattern cards show: how many songs have each pattern, and a few songs of each. Always from the whole history
/// up to now, as on a song's page.
struct OverviewPatternCards: Sendable {
    var counts: [PlayPattern: Int] = [:]
    /// Songs without a pattern.
    var unlabelled = 0
    var picks: [PlayPattern: [OverviewPatternSong]] = [:]

    /// The order the patterns are listed in: what is happening now first.
    static let order: [PlayPattern] = [.obsession, .newFavorite, .rediscovered, .steady, .inRotation, .faded]
    static let songsShown = 3

    static func wanted(_ needs: OverviewNeeds) -> Bool { needs.card(.listeningPatterns) || !needs.patterns.isEmpty }

    /// `scrobbles` must be ascending and have canonical names. `lastShown` holds the songs each card showed the time before
    /// (`OverviewPatternSong.id`, by pattern).
    static func compute(
        needs: OverviewNeeds, scrobbles: [ScrobbleSnapshot], imageLookup: [String: String], lastShown: [String: [String]], now: Date
    ) -> OverviewPatternCards {
        var cards = OverviewPatternCards()
        var groups: [PlayPattern: [OverviewPatternSong]] = [:]
        for (id, stats) in PlayPatternEngine.stats(scrobbles: scrobbles, now: now) {
            guard let pattern = stats.pattern else { cards.unlabelled += 1; continue }
            cards.counts[pattern, default: 0] += 1
            if needs.patterns.contains(pattern) {
                groups[pattern, default: []].append(OverviewPatternSong(
                    artist: id.artist, track: id.name, stats: stats, chip: chip(stats, pattern: pattern, now: now), note: note(stats, pattern: pattern)
                ))
            }
        }
        var random = SystemRandomNumberGenerator()
        for (pattern, songs) in groups {
            cards.picks[pattern] = draw(from: pool(ranked(songs, pattern: pattern, now: now)), avoiding: Set(lastShown[pattern.rawValue] ?? []), using: &random)
        }
        cards.fillArtwork(scrobbles: scrobbles, lookup: imageLookup)
        return cards
    }

    // MARK: - Which songs

    /// How long since the last play, against how often the song is usually played: 3 = three times its usual wait.
    static func overdue(_ stats: PlayPatternStats, now: Date) -> Double {
        now.timeIntervalSince(stats.lastPlayed) / 86400 / max(1, stats.usualGapDays ?? 1)
    }

    /// Best first: the most played lately, the newest find, the latest comeback, the most overdue, or the biggest peak.
    static func ranked(_ songs: [OverviewPatternSong], pattern: PlayPattern, now: Date) -> [OverviewPatternSong] {
        func score(_ stats: PlayPatternStats) -> Double {
            switch pattern {
            case .obsession: Double(stats.playsLast90Days)
            case .newFavorite: stats.firstPlayed.timeIntervalSince1970
            case .rediscovered: stats.peak.start.timeIntervalSince1970
            case .steady, .inRotation: overdue(stats, now: now)
            case .faded: Double(stats.peak.count)
            }
        }
        return songs.map { (song: $0, score: score($0.stats)) }.sorted { ($0.score, $1.song.id) > ($1.score, $0.song.id) }.map(\.song)
    }

    /// The top of a ranked group, which the card draws from: half of it, but at least 30 songs and at most 150.
    static func pool(_ ranked: [OverviewPatternSong]) -> [OverviewPatternSong] { Array(ranked.prefix(max(30, min(150, ranked.count / 2)))) }

    /// A few songs at random, kept in their order. The first of the pool is three times as likely as the last, and the songs shown the time
    /// before sit out, unless too few others are left.
    static func draw(from pool: [OverviewPatternSong], avoiding last: Set<String>, using random: inout some RandomNumberGenerator) -> [OverviewPatternSong] {
        var left = pool.indices.map { (index: $0, weight: 3 - 2 * Double($0) / Double(max(1, pool.count - 1))) }
        let others = left.filter { !last.contains(pool[$0.index].id) }
        if others.count >= songsShown { left = others }
        var chosen: [Int] = []
        while chosen.count < songsShown, !left.isEmpty {
            var point = Double.random(in: 0..<left.reduce(0) { $0 + $1.weight }, using: &random)
            let at = left.firstIndex { point -= $0.weight; return point < 0 } ?? left.count - 1
            chosen.append(left.remove(at: at).index)
        }
        return chosen.sorted().map { pool[$0] }
    }

    private mutating func fillArtwork(scrobbles: [ScrobbleSnapshot], lookup: [String: String]) {
        guard !picks.isEmpty else { return }
        // Only the chosen songs' plays, so each song's lookup doesn't read the whole history.
        let wanted = Set(picks.values.joined().map(\.id))
        let plays = scrobbles.filter { wanted.contains("\($0.artistName)\u{241F}\($0.trackName)") }
        picks = picks.mapValues { songs in
            songs.map { song in
                var song = song
                (song.album, song.imageURL) = ImageResolutionEngine.resolvedTrackArtwork(artist: song.artist, track: song.track, scrobbles: plays, lookup: lookup)
                return song
            }
        }
    }

    // MARK: - Wording

    static func chip(_ stats: PlayPatternStats, pattern: PlayPattern, now: Date, calendar: Calendar = AppCalendars.listening) -> String {
        func style() -> Date.FormatStyle { Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone) }
        switch pattern {
        case .obsession: return "\(stats.playsLast90Days.formatted()) in 90 days"
        case .newFavorite: return "Since \(stats.firstPlayed.formatted(style().month(.abbreviated).year()))"
        case .rediscovered: return "Back in \(stats.peak.start.formatted(style().month(.abbreviated).year()))"
        case .steady, .inRotation: return ago(days: now.timeIntervalSince(stats.lastPlayed) / 86400)
        case .faded: return "\(stats.peak.count.formatted()) at peak, \(stats.peak.start.formatted(style().year()))"
        }
    }

    static func note(_ stats: PlayPatternStats, pattern: PlayPattern) -> String? {
        guard pattern == .steady || pattern == .inRotation, let gap = stats.usualGapDays else { return nil }
        return "Usually \(every(days: gap))"
    }

    static func ago(days: Double) -> String {
        switch days {
        case ..<1: "Today"
        case ..<14: "\(counted(Int(days), "day")) ago"
        case ..<60: "\(counted(Int(days / 7), "week")) ago"
        default: "\(counted(Int(days / 30.44), "month")) ago"
        }
    }

    static func every(days: Double) -> String {
        func say(_ value: Double, _ unit: String) -> String {
            let n = max(1, Int(value.rounded()))
            return n == 1 ? "every \(unit)" : "every \(n) \(unit)s"
        }
        return days < 10.5 ? say(days, "day") : days < 45 ? say(days / 7, "week") : say(days / 30.44, "month")
    }

    private static func counted(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }

    // MARK: - The full list

    /// What a card opens in Query: every song with the pattern (every song with any, for nil), in an order close to the card's.
    static func querySpec(_ pattern: PlayPattern?) -> QuerySpec {
        let window: [String: QueryValue] = ["windowDays": .number(90)]
        var spec = QuerySpec(target: .track)
        spec.groups = [[pattern.map { QueryCondition("playPattern", .textIs, [.text($0.label)]) } ?? QueryCondition("playPattern", .hasValue)]]
        let sort: (field: QueryFieldRef, direction: QuerySortDirection)
        switch pattern {
        case nil: sort = (QueryFieldRef("plays"), .descending)
        case .obsession: sort = (QueryFieldRef("fadingRecent", parameters: window), .descending)
        case .newFavorite: sort = (QueryFieldRef("firstPlayed"), .descending)
        case .rediscovered: sort = (QueryFieldRef("fadingPeakStart", parameters: window), .descending)
        case .steady, .inRotation: sort = (QueryFieldRef("lastPlayed"), .ascending)
        case .faded: sort = (QueryFieldRef("fadingPeak", parameters: window), .descending)
        }
        spec.sorts = [QuerySort(key: .field(sort.field), direction: sort.direction)]
        spec.columns = [QueryFieldRef("plays"), QueryFieldRef("playPattern")]
        if sort.field != QueryFieldRef("plays") { spec.columns.append(sort.field) }
        return spec
    }

    // MARK: - What was shown last

    private static let lastShownKey = "overview.patterns.lastShown"

    static func loadLastShown(defaults: UserDefaults = .standard) -> [String: [String]] {
        defaults.dictionary(forKey: lastShownKey) as? [String: [String]] ?? [:]
    }

    /// Remembers what each card shows, so it doesn't come up again next time, even after a restart. Patterns not shown keep theirs.
    static func saveLastShown(_ picks: [PlayPattern: [OverviewPatternSong]], defaults: UserDefaults = .standard) {
        guard !picks.isEmpty else { return }
        var saved = loadLastShown(defaults: defaults)
        for (pattern, songs) in picks { saved[pattern.rawValue] = songs.map(\.id) }
        defaults.set(saved, forKey: lastShownKey)
    }
}

/// How many songs have each listening pattern; a row opens them.
struct ListeningPatternsCard: View {
    let cards: OverviewPatternCards
    /// Opens the songs with a pattern, or with any for nil.
    let onOpen: (PlayPattern?) -> Void

    var body: some View {
        OverviewCardContainer(title: "Listening Patterns", systemImage: nil, note: "All time", onOpen: { onOpen(nil) }) {
            if cards.counts.isEmpty {
                OverviewEmptyText("No song has a clear pattern yet. They show up as your history grows.")
            } else {
                let most = cards.counts.values.max() ?? 1
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(OverviewPatternCards.order, id: \.self) { pattern in
                        row(pattern, count: cards.counts[pattern] ?? 0, most: most)
                    }
                    Text("\(cards.unlabelled.formatted()) more \(cards.unlabelled == 1 ? "song has" : "songs have") no clear pattern")
                        .font(AppTypography.metadata).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ pattern: PlayPattern, count: Int, most: Int) -> some View {
        Button { onOpen(pattern) } label: {
            VStack(spacing: 3) {
                HStack(spacing: 8) {
                    PlayPatternMark(pattern: pattern)
                    Text(pattern.label).font(AppTypography.metadata)
                    Spacer(minLength: 4)
                    Text(count.formatted()).font(AppTypography.metadata.monospacedDigit().weight(.semibold))
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        if count > 0 { Capsule().fill(Color.accentColor).frame(width: max(3, proxy.size.width * Double(count) / Double(most))) }
                    }
                }
                .frame(height: 4)
                .padding(.leading, 28)
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .drillDownHighlight()
        .help("\(pattern.summary). Open these songs in Query.")
    }
}

/// A few songs with one listening pattern, drawn again each time Overview is worked out.
struct PatternSongsCard: View {
    let pattern: PlayPattern
    let songs: [OverviewPatternSong]
    let onOpen: () -> Void

    private var caption: String {
        switch pattern {
        case .obsession: "Played heavily right now"
        case .newFavorite: "Found in the last year, past the first rush"
        case .rediscovered: "Old songs you came back to"
        case .steady: "Regulars you haven’t heard in a while"
        case .inRotation: "They keep coming back, and are due"
        case .faded: "Once huge, now quiet"
        }
    }

    var body: some View {
        OverviewCardContainer(title: pattern.label, systemImage: nil, glyph: pattern, note: "All time", onOpen: onOpen) {
            if songs.isEmpty {
                OverviewEmptyText("No song has this pattern right now.")
            } else {
                Text(caption).font(AppTypography.metadata).foregroundStyle(.secondary).padding(.top, -6)
                VStack(spacing: 8) {
                    ForEach(songs) { song in row(song) }
                }
            }
        }
    }

    private func row(_ song: OverviewPatternSong) -> some View {
        NavigationLink(value: TrackIdentity(artist: song.artist, name: song.track, album: song.album, imageURL: song.imageURL)) {
            HStack(spacing: 10) {
                OverviewThumbnail(url: song.imageURL).frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(song.track).font(AppTypography.contentTitle).lineLimit(1)
                        TrackFlaggedIndicator(artist: song.artist, track: song.track, font: AppTypography.metadata)
                    }
                    Text(song.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                    if let note = song.note { Text(note).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                OverviewValueChip(text: song.chip).fixedSize()
            }
            .drillDownLabel()
        }
        .drillDownHighlight()
        .entityContextMenu(
            target: ImageTarget(kind: .track, artist: song.artist, album: song.album, track: song.track),
            currentImageURL: song.imageURL
        )
    }
}
