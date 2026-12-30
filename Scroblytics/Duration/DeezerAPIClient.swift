import Foundation

/// Deezer's public search API — no auth required. The sole source this app
/// resolves track duration from: Last.fm (no duration field on scrobbles),
/// MusicBrainz, and Apple Music are never consulted automatically for
/// duration. The five lookup tiers are five query-string strategies against
/// this one API, not five services.
enum DeezerAPIError: Error {
    case http(Int)
    case api(message: String)
    case network(Error)
    case invalidResponse
}

actor DeezerAPIClient {
    private let session: URLSession
    private let decoder = JSONDecoder()

    init(session: URLSession = .shared) {
        self.session = session
    }

    private struct TrackResult: Decodable {
        let id: Int?
        let duration: Int?
        let rank: Int?
        let title: String?
        let artist: AlbumArtist?
        let album: TrackResultAlbum?
    }

    private struct TrackDetailResponse: Decodable {
        let bpm: Double?
        let error: DeezerErrorPayload?
    }

    private struct TrackResultAlbum: Decodable {
        let id: Int?
        let title: String?
    }

    private struct AlbumDetailResponse: Decodable {
        let releaseDate: String?
        let error: DeezerErrorPayload?
        enum CodingKeys: String, CodingKey {
            case releaseDate = "release_date"
            case error
        }
    }

    private struct TrackSearchResponse: Decodable {
        let data: [TrackResult]?
        let error: DeezerErrorPayload?
    }

    private struct AlbumResult: Decodable {
        let id: Int?
        let coverMedium: String?
        let coverBig: String?
        let coverXL: String?
        let artist: AlbumArtist?

        enum CodingKeys: String, CodingKey {
            case id, artist
            case coverMedium = "cover_medium"
            case coverBig = "cover_big"
            case coverXL = "cover_xl"
        }
    }

    private struct AlbumArtist: Decodable {
        let name: String?
    }

    private struct AlbumSearchResponse: Decodable {
        let data: [AlbumResult]?
        let error: DeezerErrorPayload?
    }

    private struct ArtistResult: Decodable {
        let name: String?
        let nbFan: Int?
        let pictureMedium: String?
        let pictureBig: String?
        let pictureXL: String?

        enum CodingKeys: String, CodingKey {
            case name
            case nbFan = "nb_fan"
            case pictureMedium = "picture_medium"
            case pictureBig = "picture_big"
            case pictureXL = "picture_xl"
        }
    }

    private struct AlbumFansResponse: Decodable {
        let fans: Int?
        let error: DeezerErrorPayload?
    }

    private struct ArtistSearchResponse: Decodable {
        let data: [ArtistResult]?
        let error: DeezerErrorPayload?
    }

    private struct AlbumTrack: Decodable {
        let title: String?
        let duration: Int?
    }

    private struct AlbumTracklistResponse: Decodable {
        let data: [AlbumTrack]?
        let error: DeezerErrorPayload?
    }

    private struct DeezerErrorPayload: Decodable {
        let message: String?
        let type: String?
    }

    /// Fetches a track's duration — five-tier retry order, with a
    /// transient-vs-genuine-miss contract:
    /// a genuine "Deezer has no such track" returns `nil`; a network/HTTP/
    /// rate-limit failure at ANY tier throws immediately rather than falling
    /// through to the next tier (a transient failure must never be cached as
    /// a false miss — caching one poisoned the cache with ~77% false negatives
    /// during bulk warm-up).
    ///
    /// 1. Exact quoted `artist:"X" track:"Y"` — Deezer's own field-scoped query.
    /// 2. Unquoted `"artist track"` fallback — the quoted form returns zero
    ///    results for some real, well-known tracks with long titles.
    /// 3. Bare-title retry with `(...)`/`[...]` annotations stripped — Deezer's
    ///    parser chokes on parenthesized/bracketed feature/version tags.
    /// 4. Apostrophe-spaced retry — Deezer's parser also chokes on apostrophes
    ///    ("What Might've Been" vs. Deezer's "What Might Have Been").
    /// 5. Album-tracklist fallback, when an album name is supplied — some
    ///    tracks simply aren't indexed by track search at all even though the
    ///    album's own tracklist carries them with a real duration.
    func fetchTrackDuration(artist: String, track: String, album: String?) async throws -> Int? {
        try await fetchTrackLength(artist: artist, track: track, album: album)?.seconds
    }

    /// A song's length, and what speaks for it: one song exists as an album version, a single edit and live recordings.
    struct TrackLength: Sendable, Equatable {
        let seconds: Int
        /// It is the recording on the album asked about.
        let isOnAlbum: Bool
        /// The lengths of every copy of the song the search returned.
        let copies: [Int]
    }

    /// `fetchTrackDuration`'s lookup, saying which recording the length is of. Each search takes only results that are this song
    /// (`isSameSong`): a broad search otherwise returns the artist's best-known song.
    func fetchTrackLength(artist: String, track: String, album: String?) async throws -> TrackLength? {
        var queries = ["artist:\"\(artist)\" track:\"\(track)\"", "\(artist) \(track)"]
        let bareTitle = stripParentheticalAnnotations(track)
        if !bareTitle.isEmpty, bareTitle != track { queries.append("\(artist) \(bareTitle)") }
        let spacedTitle = spaceOutApostrophes(track)
        if !spacedTitle.isEmpty, spacedTitle != track, spacedTitle != bareTitle { queries.append("\(artist) \(spacedTitle)") }
        var copies: [SongCopy] = []
        for (index, query) in queries.enumerated() {
            // The exact search often has only a single edit, and the album's own copy turns up in the broad one, so that is asked too. The
            // other forms are only for a song neither found.
            if index >= 2, !copies.isEmpty { break }
            let found = try await searchSameSongs(query: query, artist: artist, track: track, limit: 25)
            copies += found.compactMap { copy in
                copy.duration.flatMap { $0 > 0 ? SongCopy(title: copy.title ?? "", album: copy.album?.title ?? "", seconds: $0) : nil }
            }
            if let best = Self.bestCopy(copies, track: track, album: album), best.isOnAlbum || album?.isEmpty != false { return best }
        }
        if let best = Self.bestCopy(copies, track: track, album: album) { return best }
        if let album, !album.isEmpty, let seconds = try await durationFromAlbumTracklist(artist: artist, album: album, track: track) {
            return TrackLength(seconds: seconds, isOnAlbum: true, copies: [seconds])
        }
        return nil
    }

    struct SongCopy: Sendable {
        let title: String
        let album: String
        let seconds: Int
    }

    /// The recording most likely to be the one played: the copy on its album, then one with exactly its title (so not "(Live)" unless
    /// that is what was played), then Deezer's first.
    nonisolated static func bestCopy(_ copies: [SongCopy], track: String, album: String?) -> TrackLength? {
        func tidy(_ title: String) -> String { NameKeys.foldedKey(title.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()) }
        let wanted = album.map(TextNormalization.normalizeAlbumName) ?? ""
        func isOnAlbum(_ copy: SongCopy) -> Bool { !wanted.isEmpty && TextNormalization.normalizeAlbumName(copy.album) == wanted }
        let onAlbum = copies.filter(isOnAlbum)
        let pool = onAlbum.isEmpty ? copies : onAlbum
        guard let best = pool.first(where: { tidy($0.title) == tidy(track) }) ?? pool.first else { return nil }
        return TrackLength(seconds: best.seconds, isOnAlbum: !onAlbum.isEmpty, copies: copies.map(\.seconds))
    }

    /// Fetches a track's tempo. Search results carry no `bpm`, so this finds the track (exact, then unquoted, then
    /// with `(...)`/`[...]` tags stripped) and reads its full record. A result that isn't this song (another artist, or the
    /// artist's best-known song returned for a title Deezer doesn't have) is skipped — a wrong tempo is worse than none. Deezer reports 0 when it never detected one, which is a genuine miss (`nil`);
    /// a network or API failure throws so it is never cached as one.
    func fetchTrackBPM(artist: String, track: String) async throws -> Double? {
        let bareTitle = stripParentheticalAnnotations(track)
        var queries = ["artist:\"\(artist)\" track:\"\(track)\"", "\(artist) \(track)"]
        if !bareTitle.isEmpty, bareTitle != track { queries.append("\(artist) \(bareTitle)") }
        for query in queries {
            // Deezer often has no tempo (0) on one copy of a song and has it on another (a remaster, another release),
            // so up to three copies of this song are read before it counts as a miss.
            let matches = try await searchSameSongs(query: query, artist: artist, track: track).compactMap(\.id).prefix(3)
            guard !matches.isEmpty else { continue }
            for id in matches {
                let response: TrackDetailResponse = try await request(url: URL(string: "https://api.deezer.com/track/\(id)")!)
                if let error = response.error { throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown") }
                if let bpm = response.bpm, bpm > 0 { return bpm }
            }
            return nil
        }
        return nil
    }

    func fetchArtistImageURL(artist: String) async throws -> URL? {
        var components = URLComponents(string: "https://api.deezer.com/search/artist")!
        components.queryItems = [.init(name: "q", value: artist), .init(name: "limit", value: "5")]
        let response: ArtistSearchResponse = try await request(url: components.url!)
        if let error = response.error { throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown") }
        let normalizedArtist = normalizeForDeezerMatch(artist)
        guard let results = response.data, let match = results.first(where: {
            normalizeForDeezerMatch($0.name ?? "") == normalizedArtist
        }) else { return nil }
        return (match.pictureXL ?? match.pictureBig ?? match.pictureMedium).flatMap(URL.init(string:))
    }

    func fetchAlbumImageURL(artist: String, album: String) async throws -> URL? {
        var components = URLComponents(string: "https://api.deezer.com/search/album")!
        components.queryItems = [
            .init(name: "q", value: "artist:\"\(artist)\" album:\"\(album)\""),
            .init(name: "limit", value: "20"),
        ]
        let response: AlbumSearchResponse = try await request(url: components.url!)
        if let error = response.error { throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown") }
        let normalizedArtist = normalizeForDeezerMatch(artist)
        guard let results = response.data, let match = results.first(where: {
            normalizeForDeezerMatch($0.artist?.name ?? "") == normalizedArtist
        }) else { return nil }
        return (match.coverXL ?? match.coverBig ?? match.coverMedium).flatMap(URL.init(string:))
    }

    /// Fallback album release date, used only when MusicBrainz has no match
    /// at all (see `ReleaseDateEngine`) — Deezer's per-edition `release_date`
    /// can reflect the wrong pressing/reissue, so it's never the primary
    /// source. `nil` is a genuine "Deezer has no such album" miss.
    func fetchAlbumReleaseDate(artist: String, album: String) async throws -> String? {
        guard let albumId = try await searchAlbumId(artist: artist, album: album) else { return nil }
        return try await fetchAlbumReleaseDate(albumId: albumId)
    }

    /// Direct per-track release date via the track's own album — used only
    /// for the rare track with no locally-observed album at all (see
    /// `ReleaseDateEngine`); every other track's date comes from its primary
    /// album instead, resolved through MusicBrainz first.
    func fetchTrackReleaseDate(artist: String, track: String) async throws -> String? {
        guard let result = try await searchTrack(query: "artist:\"\(artist)\" track:\"\(track)\""),
              let albumId = result.album?.id else { return nil }
        return try await fetchAlbumReleaseDate(albumId: albumId)
    }

    private func fetchAlbumReleaseDate(albumId: Int) async throws -> String? {
        let url = URL(string: "https://api.deezer.com/album/\(albumId)")!
        let response: AlbumDetailResponse = try await request(url: url)
        if let error = response.error {
            throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown")
        }
        return response.releaseDate
    }

    // MARK: - Popularity signals

    /// Deezer fan count for an artist — one input to the popularity indicator
    /// (`PopularityStore`). `nil` is a genuine miss; network/HTTP/quota
    /// failures THROW so the warmer retries rather than caching a false "no
    /// data" (same contract as the fetchers above). Prefers a result whose name
    /// matches the artist (a common name can rank a different artist first),
    /// falling back to the top result.
    func fetchArtistFans(artist: String) async throws -> Int? {
        var components = URLComponents(string: "https://api.deezer.com/search/artist")!
        components.queryItems = [.init(name: "q", value: artist), .init(name: "limit", value: "5")]
        let response: ArtistSearchResponse = try await request(url: components.url!)
        if let error = response.error { throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown") }
        guard let results = response.data, !results.isEmpty else { return nil }
        let target = normalizeForDeezerMatch(artist)
        let match = results.first { normalizeForDeezerMatch($0.name ?? "") == target } ?? results[0]
        return match.nbFan
    }

    /// Deezer fan count for an album, via the same artist-preferring album
    /// search as release dates, then a second request for the matched album
    /// (search results omit `fans`).
    func fetchAlbumFans(artist: String, album: String) async throws -> Int? {
        guard let albumId = try await searchAlbumId(artist: artist, album: album) else { return nil }
        let url = URL(string: "https://api.deezer.com/album/\(albumId)")!
        let response: AlbumFansResponse = try await request(url: url)
        if let error = response.error { throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown") }
        return response.fans
    }

    /// Deezer's track `rank` — an internal, unscaled popularity score, only
    /// meaningful for relative comparison.
    func fetchTrackRank(artist: String, track: String) async throws -> Int? {
        try await searchTrack(query: "artist:\"\(artist)\" track:\"\(track)\"")?.rank
    }

    // MARK: - Tier implementations

    private func searchTrack(query: String) async throws -> TrackResult? {
        var components = URLComponents(string: "https://api.deezer.com/search/track")!
        components.queryItems = [.init(name: "q", value: query), .init(name: "limit", value: "1")]
        let response: TrackSearchResponse = try await request(url: components.url!)
        if let error = response.error {
            throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown")
        }
        return response.data?.first
    }

    /// Every one of the top results that is the song asked for (`isSameSong`), in Deezer's order. Looks past the first result, which a
    /// broad search often fills with a different song by the same artist.
    private func searchSameSongs(query: String, artist: String, track: String, limit: Int = 5) async throws -> [TrackResult] {
        var components = URLComponents(string: "https://api.deezer.com/search/track")!
        components.queryItems = [.init(name: "q", value: query), .init(name: "limit", value: String(limit))]
        let response: TrackSearchResponse = try await request(url: components.url!)
        if let error = response.error {
            throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown")
        }
        return (response.data ?? []).filter { Self.isSameSong(resultArtist: $0.artist?.name ?? "", resultTitle: $0.title ?? "", artist: artist, track: track) }
    }

    nonisolated private static func isSameArtist(resultArtist: String, artist: String) -> Bool {
        let andFolded = { (name: String) in name.replacingOccurrences(of: #"\s+(&|and)\s+"#, with: " and ", options: [.regularExpression, .caseInsensitive]) }
        return TextNormalization.trackMatchesArtistContext(trackArtist: resultArtist, context: artist)
            || TextNormalization.trackMatchesArtistContext(trackArtist: andFolded(resultArtist), context: andFolded(artist))
    }

    /// Whether a Deezer result is the song asked for: the same artist (a credit naming them counts, and any artist for a Various
    /// Artists play; "&" and "and" are the same), and the same title once edition and recording notes, "feat." credits, brackets,
    /// apostrophes and a spelled-out contraction are set aside ("Song - 2011 Remaster", "Song (Live)" and "Song" are one title;
    /// "Might've", "Mightve" and "Might Have" too).
    nonisolated static func isSameSong(resultArtist: String, resultTitle: String, artist: String, track: String) -> Bool {
        guard !resultTitle.isEmpty, isSameArtist(resultArtist: resultArtist, artist: artist) else { return false }
        func keys(_ title: String) -> Set<String> {
            let expanded = expandingContractions(title)
            let bare = { (t: String) in
                t.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]\s*"#, with: " ", options: .regularExpression)
            }
            let folded = [title, expanded, bare(title), bare(expanded)].map(TextNormalization.normalizeTrackTitleFolded)
            let noApostrophes = folded.map { $0.replacingOccurrences(of: "['\u{2019}]", with: "", options: .regularExpression) }
            return Set((folded + noApostrophes).filter { !$0.isEmpty })
        }
        return !keys(resultTitle).isDisjoint(with: keys(track))
    }

    /// "Might've" → "Might have", "Don't" → "Do not": Deezer sometimes spells a title's contractions out.
    nonisolated private static func expandingContractions(_ title: String) -> String {
        var result = title.replacingOccurrences(of: "\u{2019}", with: "'")
        for (short, long) in [("n't", " not"), ("'ve", " have"), ("'ll", " will"), ("'re", " are"), ("'m", " am"), ("'d", " would")] {
            result = result.replacingOccurrences(of: short, with: long, options: .caseInsensitive)
        }
        return result
    }

    private func searchAlbumId(artist: String, album: String) async throws -> Int? {
        var components = URLComponents(string: "https://api.deezer.com/search/album")!
        components.queryItems = [
            .init(name: "q", value: "artist:\"\(artist)\" album:\"\(album)\""),
            .init(name: "limit", value: "20"),
        ]
        let response: AlbumSearchResponse = try await request(url: components.url!)
        if let error = response.error {
            throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown")
        }
        guard let results = response.data, !results.isEmpty else { return nil }
        // Deezer's album search doesn't rank by exact artist match — a common
        // artist name can surface a different artist's album first; prefer a
        // result whose artist name matches, then one that credits them, then a
        // compilation. Another artist's album is never taken for this one.
        let targetArtist = normalizeForDeezerMatch(artist)
        let byArtist = results.first { normalizeForDeezerMatch($0.artist?.name ?? "") == targetArtist }
            ?? results.first { Self.isSameArtist(resultArtist: $0.artist?.name ?? "", artist: artist) }
            ?? results.first { TextNormalization.isCompilationArtist($0.artist?.name ?? "") }
        return byArtist?.id
    }

    private func fetchAlbumTracklist(albumId: Int) async throws -> [AlbumTrack] {
        let url = URL(string: "https://api.deezer.com/album/\(albumId)/tracks")!
        let response: AlbumTracklistResponse = try await request(url: url)
        if let error = response.error {
            throw DeezerAPIError.api(message: error.message ?? error.type ?? "unknown")
        }
        return response.data ?? []
    }

    private func durationFromAlbumTracklist(artist: String, album: String, track: String) async throws -> Int? {
        guard let albumId = try await searchAlbumId(artist: artist, album: album) else { return nil }
        let tracks = try await fetchAlbumTracklist(albumId: albumId)
        let target = normalizeForDeezerMatch(track)
        guard !target.isEmpty else { return nil }
        for t in tracks {
            if let title = t.title, normalizeForDeezerMatch(title) == target, let duration = t.duration, duration > 0 {
                return duration
            }
        }
        return nil
    }

    // MARK: - Title normalization (`normalizeTitleForMatch`)

    private func stripParentheticalAnnotations(_ s: String) -> String {
        var result = s
        result = result.replacingOccurrences(of: #"\s*\([^)]*\)\s*"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s*\[[^\]]*\]\s*"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }

    private func spaceOutApostrophes(_ s: String) -> String {
        var result = s
        result = result.replacingOccurrences(of: "['\u{2019}\u{2018}]", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Lowercase, strip parenthesized/bracketed annotations, drop apostrophes
    /// entirely (not space them — this is for equality matching, not search
    /// querying), collapse whitespace. Deliberately a lighter, Deezer-specific
    /// normalization, NOT `TextNormalization.normalizeTrackTitle` — that
    /// function also strips "- Remastered"/version tails this matching step
    /// doesn't.
    private func normalizeForDeezerMatch(_ s: String) -> String {
        var result = s.lowercased()
        result = result.replacingOccurrences(of: #"\s*\([^)]*\)\s*"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s*\[[^\]]*\]\s*"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "['\u{2019}\u{2018}]", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Transport

    private func request<T: Decodable>(url: URL) async throws -> T {
        try ConnectivityGate.check(host: url.host)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
            ConnectivityHub.reportSuccess()
        } catch {
            ConnectivityHub.report(error, host: url.host, source: "Deezer")
            throw DeezerAPIError.network(error)
        }
        guard let http = response as? HTTPURLResponse else { throw DeezerAPIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw DeezerAPIError.http(http.statusCode) }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw DeezerAPIError.invalidResponse
        }
    }
}
