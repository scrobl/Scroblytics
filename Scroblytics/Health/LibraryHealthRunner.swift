import Foundation
import SwiftData

/// Runs the checks. Each one asks the same engine its tool uses, with the same saved choices and dismissals, so the report's numbers are
/// the tool's numbers. Nothing here writes to Music or Last.fm or asks the network for anything. The one thing it saves outside its own
/// results is Library Gaps' check, which is the same check that tool's button runs.
@MainActor
final class LibraryHealthRunner {
    static let syncOverdueDays = 7

    private let container: ModelContainer
    private let now: Date
    /// For checks: stands in for the Music library (nil = read the real one, and only while Music is open).
    private let musicOverride: AppleMusicSnapshot?
    private let yearsOverride: [AppleMusicTrackYear]?
    private let musicOpen: () -> Bool
    private let preferences: BackupPreferences
    /// Missing dates, album matches, library gaps and changed origins are counted for the music played most (0 = all of it), so the
    /// numbers stay useful.
    private let mostPlayed: Int
    private let pendingRecheck: () -> PendingRecheck?
    private var musicRead: Task<AppleMusicSnapshot, Error>?
    private var missingDataInputs: (scrobbles: [ScrobbleSnapshot], snapshots: QuerySnapshots)?

    private var context: ModelContext { container.mainContext }

    init(
        container: ModelContainer, now: Date = Date(), music: AppleMusicSnapshot? = nil, years: [AppleMusicTrackYear]? = nil,
        musicOpen: @escaping () -> Bool = { AppleMusicFavoritesReader.isMusicRunning }, preferences: BackupPreferences = BackupPreferences(),
        mostPlayed: Int = HealthState.defaultMostPlayed, pendingRecheck: @escaping () -> PendingRecheck? = { SyncRecheckStatus.shared.pending }
    ) {
        self.container = container
        self.now = now
        musicOverride = music
        yearsOverride = years
        self.musicOpen = musicOpen
        self.preferences = preferences
        self.mostPlayed = mostPlayed
        self.pendingRecheck = pendingRecheck
    }

    private var limit: Int { mostPlayed > 0 ? mostPlayed : .max }

    /// The order the checks run in: the quick ones first, so the page fills in while the slower ones read.
    static let runOrder: [HealthCheck] = [
        .sync, .historyRecheck, .backup, .playlists, .goals, .staleLoves, .oddNames, .staleRecords, .originChanged, .duplicates, .releaseDate, .albumMatch,
        .mergedEditions, .unmatchedTracks, .songLengths, .albumPictures, .unscrobbled, .loved, .releaseYear, .noAlbum, .libraryGaps,
    ]

    func run(_ check: HealthCheck) async -> HealthOutcome {
        if check.needsMusic, !musicOpen() { return .skipped }
        do {
            switch check {
            case .sync: return try sync()
            case .historyRecheck: return historyRecheck()
            case .originChanged: return try await originChanged()
            case .backup: return backup()
            case .playlists: return try playlists()
            case .goals: return try await goals()
            case .staleLoves: return try await staleLoves()
            case .oddNames: return try await oddNames()
            case .staleRecords: return await staleRecords()
            case .duplicates: return try await duplicates()
            case .releaseDate: return try await releaseDate()
            case .albumMatch: return try await albumMatch()
            case .mergedEditions: return try await mergedEditions()
            case .unmatchedTracks: return try await unmatchedTracks()
            case .songLengths: return try await songLengths()
            case .albumPictures: return try await albumPictures()
            case .unscrobbled: return try await unscrobbled()
            case .loved: return try await loved()
            case .releaseYear: return try await releaseYear()
            case .noAlbum: return try await noAlbum()
            case .libraryGaps: return try await libraryGaps()
            }
        } catch AppleMusicFavoritesReader.ReadError.musicNotRunning {
            return .skipped
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Shared reads

    /// Music's library, read once for all the checks that need it.
    private func music() async throws -> AppleMusicSnapshot {
        if let musicOverride { return musicOverride }
        if musicRead == nil {
            musicRead = Task { try await AppleMusicFavoritesReader.read(includeCloudStatus: true, includeAlbumArtist: true, includePlayed: true) }
        }
        return try await musicRead!.value
    }

    private func plays() async throws -> [ScrobbleSnapshot] {
        let container = container
        return try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
    }

    private func rawPlays() async throws -> [ScrobbleSnapshot] {
        let container = container
        return try await offMain { try await ScrobbleHistoryCache.shared.snapshots(container: container) }
    }

    private func syncState() throws -> SyncState? {
        var descriptor = FetchDescriptor<SyncState>()
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func number(_ count: Int) -> String { count.formatted() }
    private static func plural(_ count: Int, _ one: String, _ many: String) -> String { "\(count.formatted()) \(count == 1 ? one : many)" }
    private static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().year()) }

    /// The stale records the review sheet shows (Library › Review Stale Records…), worked out the same way.
    private func staleRecords() async -> HealthOutcome {
        let review = StaleRecordReviewModel()
        await review.refresh(container: container)
        if let message = review.errorMessage { return .failed(message) }
        return Self.staleRecords(review.plan)
    }

    /// The finding for a stale records plan: what Apply in the review sheet would change, so the row is clean when there is nothing to
    /// do. Replaced entries whose saved details can move come first, then entries that hold nothing (removed when the sheet is applied).
    /// Saved details with no likely replacement are only mentioned: nothing shows them, they are kept in case the music is played again
    /// under that name, and forgetting them is the person's choice in the sheet.
    static func staleRecords(_ plan: StaleRecordPlan) -> HealthOutcome {
        var items = plan.items.map { item -> HealthItem in
            let kind = item.kind == .album ? "Album" : "Song"
            var detail = "\(kind) · \(item.holds.joined(separator: ", "))"
            if let next = item.candidates.first { detail += " · now likely “\(next.title)”" }
            return HealthItem(key: "move|\(item.kind)|\(item.staleKey)", title: "\(item.staleArtist) — \(item.staleTitle)", detail: detail)
        }
        items += plan.unusedLabels.map {
            HealthItem(key: "unused|\($0)", title: $0, detail: "Holds nothing; removed when the review is applied")
        }
        var parts: [String] = []
        if !plan.items.isEmpty { parts.append(plural(plan.items.count, "replaced entry has saved details to move", "replaced entries have saved details to move")) }
        if !plan.unusedLabels.isEmpty { parts.append(plural(plan.unusedLabels.count, "unused entry can be removed", "unused entries can be removed")) }
        var note = "Entries are replaced when a name changes, usually after a correction on Last.fm. Review Stale Records moves saved details "
            + "to the entry that replaced each one and removes the unused ones."
        if !plan.leftAlone.isEmpty {
            note += " The review also lists \(plural(plan.leftAlone.count, "entry", "entries")) with saved details and nothing like it played now; "
                + "they aren’t counted here, and the review can forget them if you like."
        }
        return .of(HealthFindings(items: items, subtitle: parts.joined(separator: "; "), note: note))
    }

    // MARK: Setup and data safety

    private func sync() throws -> HealthOutcome {
        guard let state = try syncState(), !AutoPlaylistScheduler.shared.syncIsRunning else { return .clean }
        if state.backfillNextPage != nil {
            return .found(HealthFindings(
                items: [HealthItem(key: "unfinished", title: "An import or full resync stopped part way", detail: "Sync picks it up where it stopped.")],
                subtitle: "An import or full resync hasn’t finished, so the history is incomplete", urgent: true
            ))
        }
        guard let last = state.lastSyncedAt else { return .clean }
        let days = Int(now.timeIntervalSince(last) / 86_400)
        guard days >= Self.syncOverdueDays else { return .clean }
        return .found(HealthFindings(
            items: [HealthItem(key: "overdue", title: "Last synced \(Self.day(last))", detail: "Plays since then aren’t here yet.")],
            subtitle: "The last sync was \(Self.plural(days, "day", "days")) ago"
        ))
    }

    private func historyRecheck() -> HealthOutcome { Self.playTotals(pendingRecheck()) }

    /// The play totals finding for the difference the last sync left open (nil: none). Reads nothing, so the report can follow the
    /// sync's notice as it appears and is answered.
    static func playTotals(_ pending: PendingRecheck?) -> HealthOutcome {
        guard let pending else { return .clean }
        let n = abs(pending.unexplained)
        let side = pending.unexplained < 0 ? "fewer" : "more"
        return .found(HealthFindings(
            items: [HealthItem(key: "\(pending.remoteTotal)|\(pending.unexplained)", title: SyncRecheckPlan.explanation(pending), detail: "")],
            subtitle: "Last.fm reports \(plural(n, "play", "plays")) \(side) than this Mac accounts for",
            note: SyncRecheckPlan.choices(remoteTotal: pending.remoteTotal), count: n
        ))
    }

    private func originChanged() async throws -> HealthOutcome {
        let plays = try await plays()
        let snapshot = await QueryOriginSnapshot.load(container: container)
        let limit = limit
        let top = await Task.detached(priority: .utility) { () -> [String] in
            var counts: [String: Int] = [:]
            for play in plays where !play.artistName.isEmpty { counts[play.artistName, default: 0] += 1 }
            return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map(\.key)
        }.value
        var current: [String: (artist: String, place: String)] = [:]
        var notFound: [String: String] = [:]
        var corrected = Set<String>()
        for artist in top {
            let key = TextNormalization.artistIdentityKey(artist)
            let shown = snapshot.display(artist: artist)
            if shown.corrected { corrected.insert(key); continue }
            switch shown.state {
            case .known where !shown.text.isEmpty: current[key] = (artist, shown.text)
            case .known, .unknown: notFound[key] = artist
            case .pending: break
            }
        }
        var watch = ToolFilterSettingsStore.load(OriginWatch.self, toolId: OriginWatch.toolId, context: context, default: OriginWatch())
        watch.update(current: current, notFound: notFound, corrected: corrected, now: now)
        ToolFilterSettingsStore.save(watch, toolId: OriginWatch.toolId, context: context)
        try context.save()
        return Self.originChanges(watch, mostPlayed: mostPlayed)
    }

    /// The finding for the changes still being reported. Looks nothing up, so the report can follow Looks Right at once.
    static func originChanges(_ watch: OriginWatch, mostPlayed: Int) -> HealthOutcome {
        let changes = watch.changes.sorted { $0.value.seenAt != $1.value.seenAt ? $0.value.seenAt > $1.value.seenAt : $0.key < $1.key }
        return .of(HealthFindings(
            items: changes.map { key, change in
                HealthItem(
                    key: "\(key)|\(change.was)|\(change.now)", title: change.artist,
                    detail: change.detail,
                    artist: change.artist
                )
            },
            subtitle: "After a new lookup, \(HealthState.among(mostPlayed, "artists").lowercased())",
            note: "Nothing to do if the new place is right. If it’s wrong, click the artist to correct it."
        ))
    }

    private func backup() -> HealthOutcome {
        let covered = [preferences.lastBackupAt, preferences.upToDateAt].compactMap { $0 }.max()
        let due = covered.map { now.timeIntervalSince($0) >= BackupReminderPolicy.staleAfter } ?? true
        let trouble = preferences.automaticOn && preferences.automaticError != nil
        // Looking for something worth saving reads the whole of it, so it is only done when a reminder could be due at all.
        guard due || trouble else { return .clean }
        let reminder = BackupReminderPolicy.reminder(for: .init(
            now: now, lastBackupAt: covered, dataFirstSeenAt: preferences.dataFirstSeenAt,
            hasWorthSaving: NativeBackupEngine.hasContentWorthSaving(context: context), remindersOn: preferences.remindersOn,
            snoozedUntil: preferences.snoozedUntil, automaticOn: preferences.automaticOn, automaticError: preferences.automaticError
        ))
        guard let reminder else { return .clean }
        let key = switch reminder {
        case .neverBackedUp: "never"
        case .stale: "stale"
        case .automaticFailed: "failed"
        }
        return .found(HealthFindings(
            items: [HealthItem(key: key, title: reminder.text, detail: "A backup holds what you created in Scroblytics: edits, saved queries, pictures and so on.")],
            subtitle: reminder.text, urgent: true
        ))
    }

    private func playlists() throws -> HealthOutcome {
        // Music being closed is why a refresh waits, not a fault in the playlist.
        let broken = try context.fetch(FetchDescriptor<AutoPlaylist>(sortBy: [SortDescriptor(\.name)]))
            .filter { $0.isEnabled && $0.status.isProblem && $0.status != .neverRun && $0.status != .musicNotRunning }
        // A list that came out empty leaves the playlist as it was: worth knowing, but nothing is broken.
        let faulty = broken.contains { $0.status != .emptyResult }
        let what = faulty ? "didn’t update at \(broken.count == 1 ? "its" : "their") last refresh" : "had nothing to put in \(broken.count == 1 ? "it" : "them")"
        return .of(HealthFindings(
            items: broken.map { HealthItem(key: "\($0.id.uuidString)|\($0.lastStatus)", title: $0.name, detail: $0.lastDetail) },
            subtitle: broken.count == 1 ? "“\(broken[0].name)” \(what)" : "\(Self.number(broken.count)) playlists \(what)",
            urgent: faulty
        ))
    }

    private func goals() async throws -> HealthOutcome {
        let goals = ToolFilterSettingsStore.load(GoalsState.self, toolId: GoalsView.toolId, context: context, default: GoalsState()).goals
        guard !goals.isEmpty else { return .clean }
        let analyses = try await GoalSummaryLoader.load(goals: goals, context: context, container: container, calendar: AppCalendars.listening)
        let short = goals.compactMap { goal -> HealthItem? in
            guard let outlook = analyses[goal.id]?.outlook, outlook.fallsShort else { return nil }
            return HealthItem(key: goal.id.uuidString, title: goal.title,
                              detail: "At your recent pace, about \(Self.plural(outlook.shortfall, "track", "tracks")) would be left on the deadline")
        }
        return .of(HealthFindings(items: short, subtitle: "At your recent pace, \(short.count == 1 ? "a goal" : "these goals") won’t finish by the deadline"))
    }

    // MARK: History and names

    private func oddNames() async throws -> HealthOutcome {
        let raw = try await rawPlays()
        let handled = Set(try await NameCorrectionStore(modelContainer: container).all().map(\.key))
        // Like the tool's "Likely problems": a name in ALL CAPS is mostly how it was meant to be written, so it isn't counted.
        let findings = await Task.detached(priority: .utility) {
            NameCorrectionFinder.find(plays: raw, handled: handled).filter { NameCorrectionsView.Why.likely.includes($0.reason) }
        }.value
        return .of(HealthFindings(
            items: findings.map { HealthItem(key: $0.key, title: $0.original, detail: "Suggested: \($0.suggestion) · \(Self.plural($0.plays, "play", "plays"))") },
            subtitle: "Capital letters or spacing that look wrong, not counting ALL CAPS",
            note: "Correcting a name changes only how Scroblytics shows it."
        ))
    }

    private func duplicates() async throws -> HealthOutcome {
        let plays = try await plays()
        let options = ToolFilterSettingsStore.load(
            DuplicateScrobblesView.Options.self, toolId: DuplicateScrobblesView.toolId, context: context, default: DuplicateScrobblesView.Options()
        )
        let ignored = ToolFilterSettingsStore.load(
            DuplicateScrobblesEngine.IgnoredRuns.self, toolId: DuplicateScrobblesEngine.ignoredToolId, context: context, default: .init()
        )
        let lengths = DurationEngine.loadSnapshot(context: context).secondsLookup
        let search = DuplicateScrobblesEngine.Options(fallbackGapSeconds: options.fallbackGapSeconds)
        let runs = await Task.detached(priority: .utility) {
            DuplicateScrobblesEngine.visible(
                DuplicateScrobblesEngine.find(scrobbles: plays, lengths: lengths, options: search).clusters, ignoredRuns: ignored, ignored: false
            )
        }.value
        let songs = Set(runs.map(\.key)).count
        return .of(HealthFindings(
            items: runs.map {
                HealthItem(key: $0.ignoreKey, title: "\($0.track) — \($0.artist)", detail: "\(DuplicateScrobblesEngine.summary($0)) · \(Self.day($0.last))")
            },
            subtitle: "\(Self.plural(runs.count, "run", "runs")) to look at, in \(Self.plural(songs, "song", "songs"))",
            note: "Last.fm doesn’t let apps delete plays. Delete the extras on Last.fm, then resync; a run you decide is fine can be ignored in the tool."
        ))
    }

    // MARK: Albums

    private func missingData(_ fieldID: String, target: QueryTarget) async -> [MissingDataRow] {
        if missingDataInputs == nil {
            guard let scrobbles = try? await plays() else { return [] }
            let loaded = await QuerySnapshotReader.loadAll(container: container)
            missingDataInputs = (scrobbles, QuerySnapshots(
                durations: loaded.durations, bpm: loaded.bpm, releaseDates: loaded.releaseDates, turnover: loaded.turnover,
                origins: loaded.origins, images: loaded.images, turnoverGroups: TurnoverGroupCache()
            ))
        }
        guard let inputs = missingDataInputs, let field = MissingDataField.all.first(where: { $0.id == fieldID }) else { return [] }
        return await Task.detached(priority: .utility) {
            MissingDataEngine.compute(field: field, target: target, scrobbles: inputs.scrobbles, snapshots: inputs.snapshots)?.rows ?? []
        }.value
    }

    /// The albums played most, by the same identity Missing Data's rows have.
    static func mostPlayedAlbums(_ plays: [ScrobbleSnapshot], limit: Int) -> Set<QueryEntityID> {
        var counts: [QueryEntityID: Int] = [:]
        let compilations = QueryCompilationIndex.index(for: plays)
        for play in plays where !play.albumName.isEmpty {
            let row = compilations.albumRow(artist: play.artistName, album: play.albumName)
            counts[QueryEntityID(target: .album, artist: row.artist, name: row.name), default: 0] += 1
        }
        let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.artist, $0.key.name) < ($1.key.artist, $1.key.name) }
        return Set(top.prefix(limit).map(\.key))
    }

    private static func items(_ rows: [MissingDataRow]) -> [HealthItem] {
        MissingDataEngine.sorted(rows, by: .plays).map {
            HealthItem(key: "\($0.artist)\u{1F}\($0.name)", title: "\($0.name) — \($0.artist)",
                       detail: [plural($0.plays, "play", "plays"), $0.detail].compactMap { $0 }.joined(separator: " · "))
        }
    }

    private func releaseDate() async throws -> HealthOutcome {
        let rows = await missingData("releaseDate", target: .album)
        let top = Self.mostPlayedAlbums(try await plays(), limit: limit)
        let found = rows.filter { $0.bucket == .missing && top.contains($0.id) }
        return .of(HealthFindings(
            items: Self.items(found),
            subtitle: HealthState.among(mostPlayed, "albums"),
            note: "Albums still waiting to be looked up aren’t counted."
        ))
    }

    private func albumMatch() async throws -> HealthOutcome {
        let rows = await missingData("albumMatch", target: .album)
        let top = Self.mostPlayedAlbums(try await plays(), limit: limit)
        let found = rows.filter { $0.bucket == .missing && top.contains($0.id) }
        return .of(HealthFindings(
            items: Self.items(found),
            subtitle: "Which Last.fm album they are isn’t certain, \(HealthState.among(mostPlayed, "albums").lowercased())",
            note: "Only albums already looked up can be judged."
        ))
    }

    private func mergedEditions() async throws -> HealthOutcome {
        let found = await missingData("mergedEditions", target: .album).filter { $0.bucket == .missing }
        return .of(HealthFindings(
            items: Self.items(found),
            subtitle: "An edition with tracks of its own is being counted with the standard album",
            note: "Only albums whose tracklist has been looked up can be judged."
        ))
    }

    /// Every song the Unmatched Tracks tool lists, whatever the likely cause.
    private func unmatchedTracks() async throws -> HealthOutcome {
        let found = try await UnmatchedTracks.load(container: container, plays: try await plays())
        let rows = found.albums.flatMap { album in album.tracks.map { (album, $0) } }.sorted { $0.1.plays > $1.1.plays }
        return .of(HealthFindings(
            items: rows.map { album, track in
                HealthItem(key: "unmatched\u{1F}\(track.id)", title: "\(track.title) — \(track.artist)",
                           detail: "\(album.name) · " + (track.similar.map { "the tracklist has “\($0)”" } ?? "nothing similar on the tracklist"))
            },
            subtitle: "\(Self.plural(rows.count, "song", "songs")) on \(Self.plural(found.albums.count, "album", "albums"))",
            note: "Only albums whose tracklist has been looked up can be judged."
        ))
    }

    /// The songs played most, by the same identity Missing Data's rows have.
    static func mostPlayedTracks(_ plays: [ScrobbleSnapshot], limit: Int) -> Set<QueryEntityID> {
        var counts: [QueryEntityID: Int] = [:]
        for play in plays where !play.trackName.isEmpty {
            counts[QueryEntityID(target: .track, artist: play.artistName, name: play.trackName), default: 0] += 1
        }
        let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.artist, $0.key.name) < ($1.key.artist, $1.key.name) }
        return Set(top.prefix(limit).map(\.key))
    }

    /// Missing Data's Duration field: songs looked up with no length found (those still waiting aren't counted).
    private func songLengths() async throws -> HealthOutcome {
        let rows = await missingData("duration", target: .track)
        let top = Self.mostPlayedTracks(try await plays(), limit: limit)
        let found = rows.filter { $0.bucket == .missing && top.contains($0.id) }
        return .of(HealthFindings(
            items: Self.items(found),
            subtitle: "Their plays add no time to Time listened, \(HealthState.among(mostPlayed, "songs").lowercased())",
            note: "Songs still waiting to be looked up aren’t counted. You can set a length on the song’s page, or from Missing Data."
        ))
    }

    /// Missing Data's Images field, for albums whose picture lookup has already run and found nothing (the background lookup is still
    /// working on the others). A compilation counts once every artist's copy of it has been looked up.
    private func albumPictures() async throws -> HealthOutcome {
        let plays = try await plays()
        let rows = await missingData("images", target: .album)
        let top = Self.mostPlayedAlbums(plays, limit: limit)
        let compilations = QueryCompilationIndex.index(for: plays)
        let found = rows.filter { $0.bucket == .missing && top.contains($0.id) && pictureLookedUp(artist: $0.artist, album: $0.name, compilations: compilations) }
        return .of(HealthFindings(
            items: Self.items(found),
            subtitle: "No picture was found for them, \(HealthState.among(mostPlayed, "albums").lowercased())",
            note: "Albums whose picture is still being looked up aren’t counted. You can choose a picture from the album’s page."
        ))
    }

    private func pictureLookedUp(artist: String, album: String, compilations: QueryCompilationIndex) -> Bool {
        let artists = TextNormalization.isCompilationArtist(artist) ? (compilations.artists[album] ?? []) : [artist]
        guard !artists.isEmpty else { return false }
        return artists.allSatisfy { ReleaseDateEngine.albumRow(context: context, artist: $0, album: album)?.imageResolvedAt != nil }
    }

    // MARK: Checks that read Music

    private func unscrobbled() async throws -> HealthOutcome {
        let library = try await music()
        let inputs = try await UnscrobbledPlaysEngine.Inputs(
            music: library, raw: rawPlays(), canonical: plays(), syncedThrough: syncState()?.lastSyncedAt
        )
        let variants = ToolFilterSettingsStore.load(
            UnscrobbledPlaysView.Options.self, toolId: UnscrobbledPlaysView.toolId, context: context, default: UnscrobbledPlaysView.Options()
        ).matchVariants
        let submitted = UnscrobbledPlaysLedger.load()
        let now = now
        let waiting = await Task.detached(priority: .userInitiated) {
            UnscrobbledPlaysScrobbling.eligible(
                UnscrobbledPlaysEngine.evaluate(inputs, matchVariants: variants, submitted: submitted, now: now).notScrobbled, now: now
            )
        }.value
        guard let oldest = waiting.first else { return .clean }
        let left = Int((oldest.playedAt.addingTimeInterval(UnscrobbledPlaysScrobbling.maxAge).timeIntervalSince(now)) / 86_400)
        let deadline = left < 1 ? "less than a day left" : "\(Self.plural(left, "day", "days")) left"
        return .found(HealthFindings(
            items: waiting.map {
                HealthItem(key: $0.id, title: "\($0.track) — \($0.artist)", detail: "Played \($0.playedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
            },
            subtitle: "Last.fm accepts them for about \(UnscrobbledPlaysScrobbling.windowDays) days; the oldest has \(deadline)",
            note: "Only plays that can still be sent are counted.", urgent: true
        ))
    }

    /// Loves Last.fm keeps under a name no scrobble uses: a song renamed or edited after it was loved keeps its love under the old name,
    /// so its plays count for nothing that follows loves (Goals, the Loved filters). Needs no Music: the loved list and the scrobbles.
    private func staleLoves() async throws -> HealthOutcome {
        let loves = try context.fetch(FetchDescriptor<LovedTrackEntry>()).map { LovedStatusAuditEngine.Entry(artist: $0.artist, track: $0.track) }
        guard !loves.isEmpty else { return .clean }
        let raw = try await rawPlays()
        let (stale, twice) = await Task.detached(priority: .userInitiated) {
            let history = raw.map { LovedStatusAuditEngine.Entry(artist: $0.artistName, track: $0.trackName) }
            return (LovedStatusAuditEngine.lovedWithoutScrobbles(lovedOnLastfm: loves, history: history),
                    LovedStatusAuditEngine.lovedTwice(lovedOnLastfm: loves, history: history))
        }.value
        let staleItems = stale.map {
            HealthItem(key: "stalelove\u{1F}\($0.artist)\u{1F}\($0.track)", title: "\($0.track) — \($0.artist)",
                       detail: "Loved on Last.fm; no scrobble uses this name", artist: $0.artist)
        }
        let twiceItems = twice.map {
            HealthItem(key: "lovedtwice\u{1F}\($0.extra.artist)\u{1F}\($0.extra.track)", title: "\($0.extra.track) — \($0.extra.artist)",
                       detail: "Also loved as “\($0.kept.track)”, which has \(Self.plural($0.keptPlays, "play", "plays")); this spelling has \($0.extraPlays == 0 ? "none" : Self.plural($0.extraPlays, "play", "plays"))",
                       artist: $0.extra.artist)
        }
        var parts: [String] = []
        if !stale.isEmpty { parts.append("\(Self.plural(stale.count, "love", "loves")) under a name none of your scrobbles uses") }
        if !twice.isEmpty { parts.append("\(Self.plural(twice.count, "song", "songs")) loved twice under different spellings") }
        return .of(HealthFindings(
            items: staleItems + twiceItems,
            subtitle: parts.joined(separator: ", "),
            note: "Last.fm keeps a love as the artist and title it had when you loved it. Renaming the song in Music or editing its scrobbles leaves the love under the old name, so plays under the new name don’t count toward it (in Goals, for example). Unlove the old name on Last.fm and love the one you play. A song loved twice under spellings that differ only by “&” and “and” or similar punctuation counts as two songs in Goals; unlove the spelling you don’t play. The Loved Status Audit treats those spellings as one song, so it lists only the first kind."
        ))
    }

    private func loved() async throws -> HealthOutcome {
        let library = try await music()
        let lovedTracks = try context.fetch(FetchDescriptor<LovedTrackEntry>())
            .map { LovedStatusAuditEngine.Entry(artist: $0.artist, track: $0.track) }
        let raw = try await rawPlays()
        let decisions = try context.fetch(FetchDescriptor<LovedAuditDecision>()).map {
            LovedStatusAuditEngine.Decision(lastfm: .init(artist: $0.lastfmArtist, track: $0.lastfmTrack),
                                            apple: .init(artist: $0.appleArtist, track: $0.appleTrack), sameTrack: $0.sameTrack)
        }
        let rows = await Task.detached(priority: .userInitiated) {
            var seen = Set<String>()
            var history: [LovedStatusAuditEngine.Entry] = []
            for play in raw where seen.insert("\(play.artistName)\u{0}\(play.trackName)").inserted {
                history.append(.init(artist: play.artistName, track: play.trackName))
            }
            return LovedStatusAuditEngine.audit(lovedOnLastfm: lovedTracks, history: history, apple: library, decisions: decisions).rows
        }.value
        let onlyLastfm = rows.filter { $0.uncertainty == nil && $0.lastfm == .loved && $0.appleMusic != .loved }
        let onlyApple = rows.filter { $0.uncertainty == nil && $0.appleMusic == .loved && $0.lastfm != .loved }
        return .of(HealthFindings(
            items: onlyLastfm.map { HealthItem(key: "lastfm\u{1F}\($0.artist)\u{1F}\($0.track)", title: "\($0.track) — \($0.artist)", detail: "Loved on Last.fm, not a favorite in Apple Music") }
                + onlyApple.map { HealthItem(key: "apple\u{1F}\($0.artist)\u{1F}\($0.track)", title: "\($0.track) — \($0.artist)", detail: "A favorite in Apple Music, not loved on Last.fm") },
            subtitle: "\(Self.number(onlyLastfm.count)) loved on Last.fm only, \(Self.number(onlyApple.count)) favorite in Apple Music only",
            note: "Pairs whose spelling is uncertain aren’t counted; the tool asks about those."
        ))
    }

    private func releaseYear() async throws -> HealthOutcome {
        let tracks: [AppleMusicTrackYear]
        if let yearsOverride { tracks = yearsOverride } else { tracks = try await AppleMusicYearReader.read() }
        let loaded = await ReleaseYearAuditStoreReader(modelContainer: container).load()
        let decisions = ReleaseYearAudit.decisionMap(try context.fetch(FetchDescriptor<ReleaseYearDecision>(sortBy: [SortDescriptor(\.decidedAt, order: .reverse)])))
        let rows = await Task.detached(priority: .userInitiated) {
            let report = ReleaseYearAudit.compare(
                music: tracks, albums: loaded.albums, trackOverrides: loaded.trackOverrides, trackOverrideIndex: loaded.trackOverrideIndex,
                knownTracks: loaded.known, trackOverrideAlbums: loaded.trackOverrideAlbums
            )
            return ReleaseYearAudit.sorted(ReleaseYearAudit.listed(report.rows, filter: .all, decisions: decisions), by: .plays)
        }.value
        return .of(HealthFindings(
            items: rows.map { row in
                let ours = row.scroblytics.year.map(String.init) ?? "no year"
                let theirs = row.musicYear.map(String.init) ?? "no year"
                return HealthItem(key: "\(row.albumKey)|\(ours)|\(theirs)", title: "\(row.scroblytics.title) — \(row.scroblytics.artist)",
                                  detail: "\(ours) here, \(theirs) in Apple Music")
            },
            subtitle: "Albums whose year here and in Apple Music differ"
        ))
    }

    private func noAlbum() async throws -> HealthOutcome {
        let library = try await music()
        let history = try await plays()
        let container = container
        let turnover = await offMain { AlbumTurnoverEngine.loadSnapshot(context: ModelContext(container)) }
        let rows = await Task.detached(priority: .userInitiated) {
            SongsWithoutAlbumsEngine.compute(scrobbles: history, music: library, turnover: turnover).noAlbum
                .sorted { $0.totalPlays != $1.totalPlays ? $0.totalPlays > $1.totalPlays : $0.id < $1.id }
        }.value
        return .of(HealthFindings(
            items: rows.map {
                HealthItem(key: $0.id, title: "\($0.track) — \($0.artist)",
                           detail: $0.emptyInMusic ? "The album field is empty in Music" : "\(Self.plural($0.albumlessPlays, "play", "plays")) scrobbled without an album")
            },
            subtitle: "Empty Album field in Music, or plays scrobbled without an album",
            note: "Setting the album in Music helps plays from then on; plays already on Last.fm keep what they were sent with."
        ))
    }

    private func libraryGaps() async throws -> HealthOutcome {
        // The same check as the tool's Check button, so both show one answer. It reads Music itself unless a stand-in is given.
        let library = try await music()
        _ = try await LibraryGapsRunner.run(container: container, library: library)
        return try await savedLibraryGaps()
    }

    /// The library gaps finding from the saved Library Gaps result, without reading Music: used after the person accepts gaps in
    /// the tool, so the row drops them at once.
    func savedLibraryGaps() async throws -> HealthOutcome {
        let store = LibraryPresenceStore(modelContainer: container)
        let records = try await store.records()
        // Ones the person has already said are fine to be missing aren't news.
        let accepted = try await store.acceptedKeys()
        let usage = try await LibraryGapsRunner.scrobbledUsage(container: container)
        let top = usage.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.matchKey < $1.matchKey }.prefix(limit)
        let items = top.compactMap { track -> HealthItem? in
            guard let record = records[track.matchKey], !accepted.contains(track.matchKey) else { return nil }
            let what: String
            switch record.status {
            case .removed: what = "Removed from your library"
            case .neverInLibrary: what = "Not in your library"
            case .unavailable: what = "No longer available in Music"
            case .present, .uncertain: return nil
            }
            return HealthItem(key: track.matchKey, title: "\(track.track) — \(track.artist)", detail: "\(what) · \(Self.plural(track.plays, "play", "plays"))")
        }
        return .of(HealthFindings(
            items: items,
            subtitle: HealthState.among(mostPlayed, "songs"),
            note: "Songs that may only be spelled differently in Music aren’t counted."
        ))
    }
}
