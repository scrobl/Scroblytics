import Foundation
import Observation
import SwiftData

/// One artist's plays, read off the main thread (turnover needs them all to group an album's variants).
@ModelActor
private actor AlbumScrobbleReader {
    func fetchArtistScrobbles(artist: String) throws -> [ScrobbleSnapshot] {
        let artistKey = TextNormalization.artistIdentityKey(artist)
        let descriptor = FetchDescriptor<Scrobble>(
            predicate: #Predicate<Scrobble> { $0.artistName.localizedStandardContains(artist) },
            sortBy: [SortDescriptor(\.playedAt)]
        )
        return try modelContext.fetch(descriptor).filter { TextNormalization.artistIdentityKey($0.artistName) == artistKey }.map(\.snapshot)
    }
}

/// Where the album's listen-through (turnover) lookup stands.
enum AlbumTurnoverState {
    /// No Last.fm account, or the album can't be matched to a tracklist at all: no turnover tiles.
    case unavailable
    case loading
    case ready(AlbumTurnoverEngine.AlbumTurnover)
}

/// Everything the Album page shows, and the loading of it, through the same engines the rest of the app uses.
@MainActor
@Observable
final class AlbumDetailModel {
    private(set) var identity = AlbumIdentity(artist: "", name: "")
    private var context: ModelContext?
    /// See `DetailLoadMemo`: the view skips its loads when it only reappears.
    @ObservationIgnored private(set) var loadMemo = DetailLoadMemo()

    func isLoaded(for id: String) -> Bool { loadMemo.isFresh(for: id) }
    func markLoaded(_ id: String) { loadMemo.record(id) }
    private var latestRangeID = ""
    /// The Last.fm client for the saved account, read from the Keychain once per page (and again only while there is none).
    private var client: LastfmAPIClient?

    var oldestScrobbleDate: Date?
    var stats: EntityStats?
    var errorMessage: String?
    var yearlyTopRanks: [TopChartsEngine.YearlyRank] = []
    /// What the saved read of the Apple Music library says about this album (earliest date added, common genre); nil until a read has been saved.
    var appleMusic: AppleMusicDetailsInfo?
    var communityTags: TagsLoadState = .loading
    var yourTags: TagsLoadState = .loading
    var timeListenedSeconds: Int?
    var isLoadingTimeListened = false
    var releaseDate: String?
    var isLoadingReleaseDate = false
    var turnoverState = AlbumTurnoverState.unavailable
    var currentGroup: AlbumGroup?
    /// Why confirming the album's match failed, when it did.
    var matchError: String?

    /// What weather this album is played in more than usual (Settings › Weather); no tile unless there is something to say.
    var weatherLean = EntityWeatherLean.Result.unavailable

    func loadWeatherLean(range: DateRange) async {
        guard let context else { return }
        let requested = identity
        let result = await EntityWeatherLeanLoader.album(container: context.container, artist: requested.artist, album: requested.name, range: range)
        guard !Task.isCancelled, identity.id == requested.id else { return }
        weatherLean = result
    }

    func loadAppleMusic() async {
        guard let context else { return }
        let requested = identity
        let info = await AppleMusicDetailsLookup.album(artist: requested.artist, album: requested.name, container: context.container)
        guard !Task.isCancelled, identity.id == requested.id else { return }
        appleMusic = info
    }

    func bind(identity: AlbumIdentity, context: ModelContext) {
        // The person's own spellings (capitalization and spacing), so the page shows and re-queries the same names as every list.
        self.identity = NameCorrections.current.corrected(identity)
        self.context = context
        weatherLean = .unavailable
        appleMusic = nil
        stats = nil
        errorMessage = nil
        yearlyTopRanks = []
        communityTags = .loading
        yourTags = .loading
        timeListenedSeconds = nil
        isLoadingTimeListened = false
        releaseDate = nil
        isLoadingReleaseDate = false
        currentGroup = nil
        matchError = nil
        client = clientProvider()
        // The tiles are there from the first frame when a lookup is on its way.
        turnoverState = client == nil ? .unavailable : .loading
    }

    /// Builds the Last.fm client. A seam so a check can run without touching the Keychain.
    var clientProvider: () -> LastfmAPIClient? = {
        guard let credentials = LastfmCredentialsStore.load() else { return nil }
        return LastfmAPIClient(apiKey: credentials.apiKey, username: credentials.username)
    }

    func makeClient() -> LastfmAPIClient? { clientProvider() }

    private func resolvedClient() -> LastfmAPIClient? {
        if client == nil { client = clientProvider() }
        return client
    }

    // MARK: - Loading

    func loadOldestScrobbleDate() {
        guard let context else { return }
        var descriptor = FetchDescriptor<Scrobble>(sortBy: [SortDescriptor(\.playedAt)])
        descriptor.fetchLimit = 1
        oldestScrobbleDate = (try? context.fetch(descriptor))?.first?.playedAt
    }

    func loadStats(range: DateRange, rangeID: String) async {
        guard let context else { return }
        let requested = identity
        latestRangeID = rangeID
        do {
            let loaded = try await EntityStatsEngine.fetchAlbumStats(container: context.container, artist: requested.artist, album: requested.name, range: range)
            guard !Task.isCancelled, identity.id == requested.id, latestRangeID == rangeID else { return }
            stats = loaded
        } catch {
            guard !Task.isCancelled, identity.id == requested.id else { return }
            errorMessage = "Failed to load stats: \(error)"
        }
    }

    /// Deezer needs no credentials, so this never skips.
    func loadTimeListened(range: DateRange) async {
        guard let context, !isLoadingTimeListened else { return }
        let requested = identity
        isLoadingTimeListened = true
        let seconds = await EntityStatsEngine.fetchAlbumTimeListened(
            context: context, client: DeezerAPIClient(), artist: requested.artist, album: requested.name, range: range
        )
        guard !Task.isCancelled, identity.id == requested.id else { return }
        timeListenedSeconds = seconds
        isLoadingTimeListened = false
    }

    func loadYearlyTopRanks() async {
        guard let context else { return }
        let requested = identity
        let ranks = (try? await TopChartsEngine.fetchYearlyTopRanks(container: context.container, entity: .album, name: requested.name, artist: requested.artist)) ?? []
        guard !Task.isCancelled, identity.id == requested.id else { return }
        yearlyTopRanks = ranks
    }

    func loadTags() async {
        guard let context else { return }
        let requested = identity
        guard let client = resolvedClient() else {
            guard identity.id == requested.id else { return }
            communityTags = .loaded(EntityTagsResult(tags: [], inherited: false))
            yourTags = .loaded(EntityTagsResult(tags: [], inherited: false))
            return
        }
        let community = await EntityTagsEngine.fetchCommunityTags(client: client, context: context, entity: .album, artist: requested.artist, album: requested.name)
        let personal = await EntityTagsEngine.fetchUserTags(client: client, context: context, entity: .album, artist: requested.artist, album: requested.name)
        guard !Task.isCancelled, identity.id == requested.id else { return }
        communityTags = .loaded(community)
        yourTags = .loaded(personal)
    }

    func tagsWereUpdated(_ tags: [String]) {
        yourTags = .loaded(EntityTagsResult(tags: tags, inherited: false))
    }

    /// Awaits resolution through the release-date engine's shared rate-limited queue.
    func loadReleaseDate() async {
        guard let context, !isLoadingReleaseDate else { return }
        let requested = identity
        isLoadingReleaseDate = true
        if TextNormalization.isCompilationArtist(requested.artist) {
            // A compilation's date also comes from its artists' copies, as in Query and the lists.
            let history = (try? await ScrobbleHistoryCache.shared.displaySnapshots(container: context.container)) ?? []
            let compilations = await Task.detached(priority: .userInitiated) { QueryCompilationIndex.index(for: history) }.value
            guard !Task.isCancelled, identity.id == requested.id else { return }
            if let date = ReleaseDateEngine.compilationPageDate(context: context, album: requested.name, compilations: compilations) {
                releaseDate = date
                isLoadingReleaseDate = false
                return
            }
        }
        let date = await ReleaseDateEngine.resolveAlbumDateAwaiting(
            context: context, musicBrainz: MusicBrainzAPIClient(), deezer: DeezerAPIClient(), artist: requested.artist, album: requested.name
        )
        guard !Task.isCancelled, identity.id == requested.id else { return }
        releaseDate = date
        isLoadingReleaseDate = false
    }

    func releaseDateOverride() -> String? {
        guard let context else { return nil }
        return ReleaseDateEngine.albumRow(context: context, artist: identity.artist, album: identity.name)?.releaseDateOverride
    }

    /// Lazy, and last: it needs a Last.fm call on a tracklist-cache miss, and is skipped without an account. It resolves this one
    /// album from a group built just for it, not from a scan of the whole library.
    func loadTurnover() async {
        guard let context else { return }
        let requested = identity
        guard let client = resolvedClient() else {
            turnoverState = .unavailable
            return
        }
        turnoverState = .loading
        do {
            let artist = requested.artist
            let album = requested.name
            let container = context.container
            let separate = AlbumTurnoverEngine.separateEditionKeys(context: context)
            let groups: [AlbumGroup]
            if TextNormalization.isCompilationArtist(artist) {
                // A compilation's plays are credited to its artists: its group is made from every artist's plays of it.
                groups = try await offMain {
                    let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
                    return AlbumTurnoverEngine.compilationGroups(album: album, in: plays, separateEditions: separate)
                }
            } else {
                let scrobbles = try await offMain { try await AlbumScrobbleReader(modelContainer: container).fetchArtistScrobbles(artist: artist) }
                groups = AlbumTurnoverEngine.buildAlbumGroups(from: scrobbles, separateEditions: separate)
            }
            guard !Task.isCancelled, identity.id == requested.id else { return }
            guard let group = AlbumTurnoverEngine.findAlbumGroup(groups, album: requested.name) else {
                turnoverState = .unavailable
                return
            }
            let resolution = AlbumTurnoverEngine.storedResolution(context: context, group: group)
            let turnover = try await AlbumTurnoverEngine.resolveAlbumTurnover(context: context, group: group, resolution: resolution, client: client)
            let loaded = try await offMain {
                let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
                return turnover.withFullListens(of: group, history: FullListenEngine.History(plays))
            }
            guard !Task.isCancelled, identity.id == requested.id else { return }
            currentGroup = group
            turnoverState = .ready(loaded)
        } catch {
            // Turnover is an extra, not core page content: a failure just leaves the tiles out.
            guard identity.id == requested.id else { return }
            turnoverState = .unavailable
        }
    }

    /// The artist an album page is shown under: "Various Artists" when the album is a compilation (the same decision Top Charts makes),
    /// whichever of its artists it was opened from, so a compilation always has one page; nil to keep the artist it was opened with.
    static func compilationArtist(for identity: AlbumIdentity, container: ModelContainer) async -> String? {
        guard !TextNormalization.isCompilationArtist(identity.artist), !identity.name.isEmpty else { return nil }
        let album = identity.name
        let isCompilation = (try? await offMain {
            let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
            return AlbumTurnoverEngine.isCompilation(album: album, in: plays)
        }) ?? false
        return isCompilation ? TextNormalization.variousArtistsLabel : nil
    }

    /// Saves the tracklist in use as the person's own decision, as "Fix album match…" does, then reads it again.
    func confirmMatch() async {
        guard let context, let group = currentGroup, case .ready(let turnover) = turnoverState, let match = turnover.unconfirmed else { return }
        do {
            try AlbumMatchFixEngine.applyCanonical(context: context, group: group, canonicalArtist: match.artist, canonicalAlbum: match.album)
            matchError = nil
            await loadTurnover()
        } catch {
            matchError = error.localizedDescription
        }
    }

    // MARK: - Facts

    /// The page's own facts: when it came out, and the album's listen-through: how many tracks, how often it turns over, how many
    /// full cycles, how far through the current one.
    func facts(onEditReleaseDate: @escaping () -> Void, onFixAlbumMatch: @escaping () -> Void) -> [DetailFact] {
        let release: DetailFact.Value = isLoadingReleaseDate && releaseDate == nil ? .loading
            : (releaseDate.map { .text(ReleaseDateEngine.formatDate($0, abbreviated: true)) } ?? .unknown)
        let released = DetailFact(
            id: "released", label: "Released", value: release, corrected: releaseDate != nil && releaseDateOverride() != nil,
            systemImage: "calendar", onEdit: onEditReleaseDate
        )
        return [released] + Self.turnoverFacts(turnoverState, sharedWithEditions: countsWithOtherEditions, onFixAlbumMatch: onFixAlbumMatch)
    }

    /// True when this album's turnover is counted together with other edition names of it (so its numbers cover them all).
    /// "Fix album match…" can then count this edition on its own.
    var countsWithOtherEditions: Bool {
        guard let group = currentGroup, group.editionKey == nil else { return false }
        return Set(group.variants.map { TextNormalization.editionIdentityKey(artist: group.artist, album: $0) }).count > 1
    }

    static func turnoverFacts(_ state: AlbumTurnoverState, sharedWithEditions: Bool = false, onFixAlbumMatch: @escaping () -> Void) -> [DetailFact] {
        switch state {
        case .unavailable:
            return []
        case .loading:
            return [
                DetailFact(id: "tracks", label: "Tracks", value: .loading, systemImage: "music.note.list"),
                DetailFact(id: "turnover", label: "Turnover", value: .loading, mayHaveDetail: true, systemImage: "repeat"),
                DetailFact(id: "cycles", label: "Full cycles", value: .loading, systemImage: "checkmark.circle"),
                DetailFact(id: "cycle", label: "This cycle", value: .loading, mayHaveDetail: true, systemImage: "circle.dashed"),
            ]
        case .ready(let turnover):
            // Not every album has a listen-through (a compilation, or one with no usable tracklist): then there is nothing to show.
            guard turnover.applicable else { return [] }
            var facts: [DetailFact] = []
            if turnover.basis == .canonical {
                facts.append(DetailFact(id: "tracks", label: "Tracks", value: .text(turnover.trackCount.formatted()), systemImage: "music.note.list"))
            }
            // The turnover rate is the number that depends on the album match, so this tile carries the way to fix it, always. An
            // uncertain or missing match also outlines the tile and swaps the pencil for a warning.
            let matchNote: String? = turnover.ambiguous ? "Uncertain match" : (turnover.noCanonicalMatch ? "No match found" : nil)
            var rate = DetailFact(
                id: "turnover", label: "Turnover", value: .text(AlbumTurnoverEngine.formatTurnoverRate(turnover.rateDays)),
                detail: matchNote ?? (sharedWithEditions ? "Counted with all editions" : nil), mayHaveDetail: true, systemImage: "repeat"
            )
            rate.onEdit = onFixAlbumMatch
            rate.editHelp = sharedWithEditions ? "Fix album match… or count this edition on its own" : "Fix album match…"
            if matchNote != nil {
                rate.attention = true
                rate.editImage = "exclamationmark.triangle.fill"
            }
            facts.append(rate)
            facts.append(DetailFact(id: "cycles", label: "Full cycles", value: .text(turnover.cyclesCompleted.formatted()), systemImage: "checkmark.circle"))
            let fresh = turnover.inProgressHeard == 0 && turnover.cyclesCompleted > 0
            facts.append(DetailFact(
                id: "cycle", label: "This cycle", value: .text("\(turnover.inProgressHeard) of \(turnover.inProgressTotal)"),
                detail: fresh ? "New cycle just starting" : nil, mayHaveDetail: true, systemImage: "circle.dashed"
            ))
            if let full = turnover.fullListens {
                facts.append(DetailFact(
                    id: "fulllistens", label: "Full listens", value: .text(full.count.formatted()),
                    detail: full.last.map { "Last \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Start to finish",
                    mayHaveDetail: true, systemImage: "opticaldisc"
                ))
            }
            return facts
        }
    }
}
