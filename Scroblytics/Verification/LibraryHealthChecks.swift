import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_HEALTH_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): Library health's rules on made-up results, then the
/// whole report on a made-up library held in memory, with a stand-in for Music. Nothing real is read or written. Exits 0 on success.
/// `SCROBLYTICS_HEALTH_SNAPSHOT=<folder>` also draws the report and the Tools page card to PNG files.
///
/// `SCROBLYTICS_HEALTH_DUMP=1` (with a COPY of a store) runs the real checks on it, reading Music if it is open, and prints each count
/// beside one worked out separately. It saves results into that copy only.
enum LibraryHealthChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let environment = ProcessInfo.processInfo.environment
        if environment["SCROBLYTICS_HEALTH_DUMP"] != nil {
            dump(container: container)
            return
        }
        guard environment["SCROBLYTICS_HEALTH_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            rules(check)
            do { try await staleRecords(check) } catch { check("stale records are counted on a made-up library", false, "\(error)") }
            do {
                try await report(check, snapshots: environment["SCROBLYTICS_HEALTH_SNAPSHOT"])
            } catch {
                check("the report runs on a made-up library", false, "\(error)")
            }
            print(failures == 0 ? "LibraryHealthChecks: all passed" : "LibraryHealthChecks: \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    // MARK: - Stale records

    /// The stale records check on a made-up library: it counts exactly the entries the review sheet offers to move, leaves out the ones
    /// holding nothing and the ones with nowhere to go, and is clean once the review is applied.
    @MainActor private static func staleRecords(_ check: (String, Bool, String) -> Void) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let now = Date()
        let artist = Artist(normalizedName: TextNormalization.artistIdentityKey("Artist B"), name: "Artist B")
        context.insert(artist)
        func album(_ title: String) -> Album {
            let row = Album(identityKey: TextNormalization.albumIdentityKey(artist: "Artist B", album: title), title: title,
                            normalizedTitle: TextNormalization.normalizeAlbumName(title), artist: nil)
            context.insert(row)
            return row
        }
        func track(_ title: String) -> Track {
            let row = Track(identityKey: TextNormalization.lovedKey(artist: "Artist B", track: title), title: title,
                            normalizedTitle: TextNormalization.normalizeTrackTitle(title), artist: nil)
            context.insert(row)
            return row
        }
        // What is played now: the album and song under their corrected names.
        for index in 0..<3 {
            context.insert(Scrobble(artistName: "Artist B", albumName: "Big Album Again", trackName: "Song One (Remastered)", imageURL: nil,
                                    playedAt: now.addingTimeInterval(-Double(index) * 3_600), lastConfirmedAt: now))
        }
        let liveAlbum = album("Big Album Again")
        let liveTrack = track("Song One (Remastered)")
        // Replaced entries: two holding something you saved, one holding nothing, one with nothing like it played now.
        let oldAlbum = album("Big Album")
        oldAlbum.releaseDateOverride = "2001"
        let oldTrack = track("Song one")
        oldTrack.bpmOverride = 120
        let unused = track("Song gone")
        let orphan = track("Something else entirely")
        orphan.durationOverrideSeconds = 200
        try context.save()
        for row in [liveAlbum, oldAlbum] { row.artist = artist }
        for row in [liveTrack, oldTrack, unused, orphan] { row.artist = artist }
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()

        let runner = LibraryHealthRunner(container: container, music: nil, musicOpen: { false })
        let review = StaleRecordReviewModel()
        await review.refresh(container: container)
        let offered = Set(review.plan.items.map(\.staleTitle))
        check("the review offers the two replaced entries with saved details", offered == ["Big Album", "Song one"]
              && review.plan.leftAlone.count == 1 && review.plan.unusedLabels.count == 1, "\(offered) \(review.plan.leftAlone) \(review.plan.unusedLabels)")
        guard case .found(let findings) = await runner.run(.staleRecords) else {
            check("stale records: the check finds them", false, "")
            return
        }
        check("stale records: the check counts what Apply would change, the moves first", findings.items.count == 3 && !findings.urgent
              && Set(findings.items.prefix(2).map(\.title)) == ["Artist B — Big Album", "Artist B — Song one"]
              && findings.items.last?.title == "Artist B — Song gone (track)", "\(findings.items.map(\.title))")
        check("…saying how many of each", findings.subtitle == "2 replaced entries have saved details to move; 1 unused entry can be removed", findings.subtitle)
        check("…and mentions the entry with nowhere to go without counting it", findings.note?.contains("lists 1 entry with saved details") == true, findings.note ?? "")
        check("…saying what each holds and where it would go",
              findings.items.contains { $0.detail == "Album · release date · now likely “Big Album Again”" }
              && findings.items.contains { $0.detail == "Song · BPM · now likely “Song One (Remastered)”" }, "\(findings.items.map(\.detail))")
        check("its row is worth a look and opens the review", HealthCheck.staleRecords.tool == nil && !HealthCheck.staleRecords.needsMusic, "")

        check("forgetting is off unless asked for", !review.forgetLeftAlone, "")
        review.apply(container: container)
        let after = await runner.run(.staleRecords)
        check("once the review is applied the check is clean, though the entry left as is remains", after == .clean
              && orphan.modelContext != nil && orphan.durationOverrideSeconds == 200, "\(after)")
        var onlyLeft = StaleRecordPlan()
        onlyLeft.leftAlone = ["Artist B — Something else entirely (duration)"]
        check("entries with nowhere to go alone don't flag the check", LibraryHealthRunner.staleRecords(onlyLeft) == .clean, "")

        await review.refresh(container: container)
        check("the review still lists it", review.plan.leftAlone.count == 1 && review.plan.items.isEmpty, "\(review.plan.leftAlone)")
        review.forgetLeftAlone = true
        review.apply(container: container)
        let remaining = (try? context.fetch(FetchDescriptor<Track>()))?.map(\.title).sorted() ?? []
        check("asked to, the review forgets it and nothing else", remaining == ["Song One (Remastered)"] && liveTrack.bpmOverride == 120, "\(remaining)")
        await review.refresh(container: container)
        check("…and then has nothing more to list", review.plan.isEmpty && review.plan.leftAlone.isEmpty, "")
        check("…and the saved details moved to the entries played now", liveAlbum.releaseDateOverride == "2001" && liveTrack.bpmOverride == 120, "")
    }

    // MARK: - Rules

    private static func items(_ keys: [String]) -> [HealthItem] { keys.map { HealthItem(key: $0, title: $0, detail: "") } }

    @MainActor
    private static func rules(_ check: (String, Bool, String) -> Void) {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        func found(_ keys: [String], urgent: Bool = false) -> HealthOutcome {
            .of(HealthFindings(items: items(keys), subtitle: "s", urgent: urgent))
        }
        var state = HealthState()
        state.record(.duplicates, found(["a", "b"]), at: day, fullRun: true)
        check("a first check marks nothing as new", state[.duplicates]?.newCount == 0, "")
        check("and is listed as worth a look", HealthReport(state).worthALook == [.duplicates], "")
        state.record(.duplicates, found(["a", "b", "c"]), at: day, fullRun: true)
        check("the next full check marks what is new", state[.duplicates]?.newCount == 1, "\(state[.duplicates]?.newCount ?? -1)")
        check("and moves it to Changed since last check", HealthReport(state).changed == [.duplicates], "")
        state.record(.duplicates, found(["a", "c"]), at: day, fullRun: false)
        check("checking one finding again keeps what new is measured against", state[.duplicates]?.newCount == 1 && state[.duplicates]?.count == 2, "")
        state.record(.duplicates, found(["a", "c"]), at: day, fullRun: true)
        check("the full check after that sees nothing new", state[.duplicates]?.newCount == 0, "")

        state.record(.duplicates, .skipped, at: day, fullRun: true)
        check("a skipped check is listed as skipped", HealthReport(state).skipped == [.duplicates], "")
        state.record(.duplicates, found(["a", "c", "d"]), at: day, fullRun: true)
        check("after being skipped, new is measured against the last answer", state[.duplicates]?.newCount == 1, "\(state[.duplicates]?.newCount ?? -1)")
        state.record(.duplicates, .failed("x"), at: day, fullRun: true)
        check("a failed check is not listed as clean", HealthReport(state).failed == [.duplicates] && HealthReport(state).clean.isEmpty, "")

        state.record(.oddNames, .of(HealthFindings(items: [], subtitle: "")), at: day, fullRun: true)
        check("no items means clean", HealthReport(state).clean == [.oddNames], "")
        state.record(.oddNames, found(["n"]), at: day, fullRun: true)
        check("something in a check that was clean is new", state[.oddNames]?.newCount == 1, "")

        state.record(.backup, found(["stale"], urgent: true), at: day, fullRun: true)
        check("an urgent finding needs attention", HealthReport(state).attention == [.backup], "")

        state.putAside(.oddNames)
        check("Not Now hides a finding", HealthReport(state).setAside == [.oddNames] && !HealthReport(state).changed.contains(.oddNames), "")
        state.record(.oddNames, found(["n"]), at: day, fullRun: true)
        check("it stays hidden while nothing is new", state.isSetAside(.oddNames), "")
        state.record(.oddNames, found(["n", "m"]), at: day, fullRun: true)
        check("and comes back when something new appears", !state.isSetAside(.oddNames) && HealthReport(state).changed.contains(.oddNames), "")
        state.putAside(.oddNames)
        state.record(.oddNames, found(["m"]), at: day, fullRun: true)
        check("fewer items stay hidden", state.isSetAside(.oddNames), "")
        state.showSetAside()
        check("Show brings hidden findings back", HealthReport(state).setAside.isEmpty, "")

        let decoded = (try? JSONEncoder().encode(state)).flatMap { try? JSONDecoder().decode(HealthState.self, from: $0) }
        check("what is remembered survives saving", decoded == state, "")
        check("different keys remember differently", HealthState.hash("a") != HealthState.hash("b") && HealthState.hash("a") == HealthState.hash("a"), "")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
        var report = HealthReport(HealthState())
        report.attention = [.backup]
        report.changed = [.duplicates]
        report.worthALook = [.oddNames, .goals]
        let line = report.headline(checkedAt: noon.addingTimeInterval(-86_400), now: noon, calendar: calendar)
        check("the headline counts both groups and says when", line == "1 needs attention · 3 worth a look · checked yesterday", line)
        let clean = HealthReport(HealthState()).headline(checkedAt: noon, now: noon, calendar: calendar)
        check("and says so when nothing is wrong", clean == "Nothing needs your attention · checked today", clean)

        let ids = LibraryHealthRunner.runOrder
        check("every check is run once", Set(ids).count == HealthCheck.allCases.count && ids.count == HealthCheck.allCases.count, "")
        check("every finding has a tool or an action of its own",
              HealthCheck.allCases.allSatisfy { $0.tool != nil || [.sync, .backup, .historyRecheck, .originChanged, .staleRecords].contains($0) }, "")
        check("“among” names the amount", HealthState.among(500, "albums") == "Among your 500 most-played albums" && HealthState.among(0, "songs") == "Among all your songs", "")
        let old = Data(#"{"records":{},"setAside":{}}"#.utf8)
        check("results saved before the setting existed still load, at 500",
              (try? JSONDecoder().decode(HealthState.self, from: old)).map { $0.mostPlayedLimit == 500 } ?? false, "")

        // Artist origins: what is compared with what.
        var watch = OriginWatch()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func place(_ p: String) -> [String: (artist: String, place: String)] { ["a": ("Artist A", p), "b": ("Artist B", "City B")] }
        watch.update(current: place("City A"), notFound: [:], corrected: [], now: t0)
        check("the first look at origins reports nothing", watch.changes.isEmpty && watch.places.count == 2, "")
        watch.update(current: place("City C"), notFound: [:], corrected: [], now: t0)
        check("a place that changes is reported with both places", watch.changes["a"] == .init(artist: "Artist A", was: "City A", now: "City C", seenAt: t0), "\(watch.changes)")
        watch.update(current: place("City C"), notFound: [:], corrected: [], now: t0.addingTimeInterval(86_400))
        check("and stays reported at the next check", watch.changes["a"]?.seenAt == t0, "")
        watch.update(current: place("City D"), notFound: [:], corrected: [], now: t0)
        check("a second change keeps the first place", watch.changes["a"]?.was == "City A" && watch.changes["a"]?.now == "City D", "")
        watch.update(current: place("City A"), notFound: [:], corrected: [], now: t0)
        check("a place put back is no longer reported", watch.changes.isEmpty, "\(watch.changes)")
        watch.update(current: ["b": ("Artist B", "City B")], notFound: [:], corrected: [], now: t0)
        check("an artist waiting to be looked up again keeps its place", watch.changes.isEmpty && watch.places["a"] == "City A", "")
        watch.update(current: ["b": ("Artist B", "City B")], notFound: ["a": "Artist A"], corrected: [], now: t0)
        check("a place that is no longer found is reported", watch.changes["a"]?.now == "" && watch.changes["a"]?.was == "City A", "")
        watch.update(current: place("City E"), notFound: [:], corrected: ["a"], now: t0)
        check("the person's own correction is never reported", watch.changes.isEmpty && watch.places["a"] == nil, "\(watch)")
        watch.update(current: place("City F"), notFound: [:], corrected: [], now: t0)
        check("after a correction is removed, its place is a new start", watch.changes.isEmpty, "\(watch.changes)")
        watch.update(current: place("City G"), notFound: [:], corrected: [], now: t0)
        watch.update(current: place("City G"), notFound: [:], corrected: [], now: t0.addingTimeInterval(31 * 86_400))
        check("a change is reported for 30 days", watch.changes.isEmpty, "")
        watch.update(current: ["c": ("Artist C", "City X")], notFound: [:], corrected: [], now: t0)
        // Keyed by artist as the runner keys them.
        let aKey = TextNormalization.artistIdentityKey("Artist A")
        func shown(_ p: String) -> [String: (artist: String, place: String)] { [aKey: ("Artist A", p)] }
        var settled = OriginWatch()
        settled.update(current: shown("City A"), notFound: [:], corrected: [], now: t0)
        settled.update(current: shown("City C"), notFound: [:], corrected: [], now: t0)
        settled.accept([HealthExample(title: "Artist A", detail: "Was City A; now City B", artist: "Artist A")])
        check("Looks Right leaves a change it didn't show", settled.changes.count == 1, "")
        settled.accept([HealthExample(title: "Artist A", detail: "Was City A; now City C", artist: "Artist A")])
        settled.update(current: shown("City C"), notFound: [:], corrected: [], now: t0)
        check("a change marked Looks Right stays settled at the next check", settled.changes.isEmpty, "\(settled.changes)")
        settled.update(current: shown("City D"), notFound: [:], corrected: [], now: t0)
        check("and a later change is reported from the accepted place", settled.changes[aKey]?.was == "City C" && settled.changes[aKey]?.now == "City D", "\(settled.changes)")

        check("an artist newly watched isn't a change", watch.changes.isEmpty && watch.places["c"] == "City X", "")
        check("every tool a finding opens exists", HealthCheck.allCases.compactMap(\.tool).allSatisfy { kind in ToolDescriptor.all.contains { $0.id == kind } }, "")
    }

    // MARK: - The report on a made-up library

    @MainActor
    private static func report(_ check: (String, Bool, String) -> Void, snapshots: String?) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let now = Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        func play(_ track: String, album: String = "Album one", days: Double, seconds: Double = 0) {
            let at = ago(days).addingTimeInterval(seconds)
            context.insert(Scrobble(artistName: "Artist A", albumName: album, trackName: track, imageURL: nil, playedAt: at, lastConfirmedAt: now))
        }
        play("Song one", days: 40)
        play("Song one", days: 10)
        play("Song one", days: 10, seconds: 5)          // counted twice
        play("Song two", album: "MidDle words", days: 9) // an odd capital
        play("Song four", album: "", days: 8)            // no album
        play("Song five", days: 7)                       // not in the library
        context.insert(SyncState(username: "listener"))
        let state = try context.fetch(FetchDescriptor<SyncState>())[0]
        state.lastSyncedAt = now
        context.insert(LovedTrackEntry(cacheKey: TextNormalization.lovedKey(artist: "Artist A", track: "Song two"), artist: "Artist A", track: "Song two"))
        // Loved under a name no play uses (the song was renamed after it was loved).
        context.insert(LovedTrackEntry(cacheKey: TextNormalization.lovedKey(artist: "Artist A", track: "Old song one"), artist: "Artist A", track: "Old song one"))
        let broken = AutoPlaylist(name: "Playlist one", recipeKind: "none", recipeData: Data(), sourceSummary: "")
        broken.lastStatus = AutoPlaylistStatus.playlistMissing.rawValue
        let waiting = AutoPlaylist(name: "Playlist two", recipeKind: "none", recipeData: Data(), sourceSummary: "")
        waiting.lastStatus = AutoPlaylistStatus.musicNotRunning.rawValue
        context.insert(broken)
        context.insert(waiting)
        let empty = AutoPlaylist(name: "Playlist three", recipeKind: "none", recipeData: Data(), sourceSummary: "")
        empty.lastStatus = AutoPlaylistStatus.emptyResult.rawValue
        empty.isEnabled = false
        context.insert(empty)
        let artist = Artist(normalizedName: TextNormalization.artistIdentityKey("Artist A"), name: "Artist A")
        context.insert(artist)
        let title = TextNormalization.normalizeAlbumName("Album one")
        let album = Album(identityKey: TextNormalization.albumIdentityKey(artist: "Artist A", album: "Album one"), title: "Album one", normalizedTitle: title, artist: artist)
        album.releaseDateDetected = "1999"
        album.releaseDateResolvedAt = now
        context.insert(album)
        let undatedTitle = TextNormalization.normalizeAlbumName("MidDle words")
        let undated = Album(identityKey: TextNormalization.albumIdentityKey(artist: artist.normalizedName, album: "MidDle words"), title: "MidDle words", normalizedTitle: undatedTitle, artist: artist)
        undated.releaseDateResolvedAt = now          // looked up, and nothing found
        context.insert(undated)
        let origin = ArtistOriginEntry(normalizedName: TextNormalization.artistIdentityKey("Artist A"), status: ArtistOriginStatus.found.rawValue, resolvedAt: now)
        origin.cityName = "City A"
        origin.countryName = "Country A"
        context.insert(origin)
        // "Album one" is matched to a tracklist with neither of the two songs played on it: one is like a listed title, one is like none.
        album.matchResolutionMode = .manual
        album.manualTracklist = ["Song one more", "Winter Garden", "Harbour Lights"]
        // Song lengths: "Song one" was looked up and none was found; "Song two" has one; the others are still waiting.
        context.insert(TrackDurationCacheEntry(cacheKey: DurationEngine.cacheKey(artist: "Artist A", track: "Song one"), seconds: nil, cachedAt: now))
        context.insert(TrackDurationCacheEntry(cacheKey: DurationEngine.cacheKey(artist: "Artist A", track: "Song two"), seconds: 200, cachedAt: now))
        // Pictures: "Album one" was looked up and none was found; "MidDle words" is still waiting for its lookup.
        album.imageResolvedAt = now
        // Set once both are in the database, which is what keeps the link.
        album.artist = artist
        undated.artist = artist
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()

        func copy(_ name: String, album: String = "Album one", played: Date? = nil, id: Int) -> AppleMusicSnapshot.Track {
            var track = AppleMusicSnapshot.Track(name: name, artist: "Artist A", album: album)
            track.databaseID = id
            track.lastPlayedAt = played
            track.playCount = played == nil ? 0 : 1
            return track
        }
        let library = [
            copy("Song one", id: 1), copy("Song two", album: "MidDle words", id: 2), copy("Song three", played: ago(1), id: 3),
            copy("Song four", album: "", id: 4),
        ]
        let music = AppleMusicSnapshot(favorites: [], library: library, source: .favoritesPlaylist, readSeconds: 0)
        let years = [AppleMusicTrackYear(name: "Song one", artist: "Artist A", albumArtist: "Artist A", album: "Album one", year: 2005)]

        let suite = "scroblytics.health-check"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = BackupPreferences(defaults: defaults)
        preferences.lastBackupAt = ago(45)

        var pending: PendingRecheck?
        func runner(open: Bool = true, mostPlayed: Int = HealthState.defaultMostPlayed) -> LibraryHealthRunner {
            LibraryHealthRunner(container: container, music: music, years: years, musicOpen: { open }, preferences: preferences,
                                mostPlayed: mostPlayed, pendingRecheck: { pending })
        }

        let store = LibraryHealthStore()
        await store.runAll(container: container, runner: runner(open: false))
        let closed = store.report
        check("with Music closed its five checks are skipped", Set(closed.skipped) == Set(HealthCheck.allCases.filter(\.needsMusic)) && closed.skipped.count == 5,
              "\(closed.skipped)")
        check("and the others run", closed.failed.isEmpty && store.state.lastCheckedAt != nil, "\(closed.failed)")
        check("loves without plays need no Music", store.state[.staleLoves]?.status == .found, "\(String(describing: store.state[.staleLoves]?.status))")

        await store.runAll(container: container, runner: runner())
        let state1 = store.state
        func count(_ which: HealthCheck) -> Int? { store.state[which]?.status == .found ? store.state[which]?.count : store.state[which]?.status == .clean ? 0 : nil }
        func expect(_ which: HealthCheck, _ expected: Int) {
            check("\(which.shortName): \(expected)", count(which) == expected,
                  "got \(count(which).map(String.init) ?? "none") \(store.state[which]?.message ?? "") \(store.state[which]?.examples ?? [])")
        }
        expect(.sync, 0)
        expect(.backup, 1)
        expect(.playlists, 1)
        expect(.goals, 0)
        expect(.historyRecheck, 0)
        expect(.originChanged, 0)
        expect(.duplicates, 1)
        expect(.oddNames, 1)
        expect(.releaseDate, 1)
        expect(.mergedEditions, 0)
        expect(.unmatchedTracks, 2)
        check("every unmatched song is counted, with or without a similar title", Set(state1[.unmatchedTracks]?.examples.map(\.title) ?? []) == ["Song one — Artist A", "Song five — Artist A"],
              "\(state1[.unmatchedTracks]?.examples ?? [])")
        expect(.songLengths, 1)
        expect(.albumPictures, 1)
        check("the song with no length is the one looked up, not those still waiting", state1[.songLengths]?.examples.map(\.title) == ["Song one — Artist A"],
              "\(state1[.songLengths]?.examples ?? [])")
        check("the album with no picture is the one looked up, not the one still waiting", state1[.albumPictures]?.examples.map(\.title) == ["Album one — Artist A"],
              "\(state1[.albumPictures]?.examples ?? [])")
        expect(.unscrobbled, 1)
        // "Old song one" is an uncertain near match of "Song one" in Music, which the loved check doesn't count; the next check does.
        expect(.loved, 1)
        expect(.staleLoves, 1)
        check("the love with no plays is the one under the old name", state1[.staleLoves]?.examples.map(\.title) == ["Old song one — Artist A"],
              "\(state1[.staleLoves]?.examples ?? [])")
        expect(.releaseYear, 1)
        expect(.noAlbum, 1)
        // Song three was never scrobbled, so the gaps are among scrobbled songs only: "Song five" is the one missing from the library.
        expect(.libraryGaps, 1)
        check("what has a deadline or has stopped needs attention",
              Set(store.report.attention) == [.unscrobbled, .playlists, .backup], "\(store.report.attention)")
        check("the report names the song that isn't in the library", state1[.libraryGaps]?.examples.first?.title == "Song five — Artist A",
              "\(state1[.libraryGaps]?.examples ?? [])")
        check("the report names the playlist that stopped, not the one waiting for Music", state1[.playlists]?.examples.map(\.title) == ["Playlist one"], "")

        broken.isEnabled = false
        empty.isEnabled = true
        try context.save()
        await store.recheck(.playlists, container: container, runner: runner())
        check("a playlist that only came out empty is worth a look, not urgent",
              !store.report.attention.contains(.playlists) && store.state[.playlists]?.subtitle == "“Playlist three” had nothing to put in it",
              "\(store.state[.playlists]?.subtitle ?? "")")

        store.putAside(.duplicates)
        await store.runAll(container: container, runner: runner())
        check("a finding set aside stays aside on the next check", store.report.setAside == [.duplicates], "\(store.report.setAside)")
        play("Song five", days: 3)
        play("Song five", days: 3, seconds: 4)
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()
        await store.runAll(container: container, runner: runner())
        check("a second doubled play brings it back, marked new", store.report.changed.contains(.duplicates) && store.state[.duplicates]?.newCount == 1,
              "\(store.report) \(store.state[.duplicates]?.newCount ?? -1)")

        state.lastSyncedAt = ago(10)
        try context.save()
        await store.recheck(.sync, container: container, runner: runner())
        check("a sync ten days old is worth a look", store.report.changed.contains(.sync) || store.report.worthALook.contains(.sync), "\(store.report)")
        state.backfillNextPage = 2
        try context.save()
        await store.recheck(.sync, container: container, runner: runner())
        check("an unfinished import needs attention", store.report.attention.contains(.sync), "\(store.report)")
        await store.recheck(.loved, container: container, runner: runner(open: false))
        check("checking again with Music closed keeps the earlier answer", store.state[.loved]?.status == .found, "")

        pending = PendingRecheck(reason: .totalFell(by: 7), remoteTotal: 100, unexplained: -7, windowDays: 30)
        await store.recheck(.historyRecheck, container: container, runner: runner())
        check("a difference the last sync couldn't settle is worth a look", store.report.worthALook.contains(.historyRecheck) || store.report.changed.contains(.historyRecheck),
              "\(store.report)")
        check("counted in plays, with which side has more", store.state[.historyRecheck]?.count == 7
              && store.state[.historyRecheck]?.subtitle == "Last.fm reports 7 plays fewer than this Mac accounts for", store.state[.historyRecheck]?.subtitle ?? "")
        pending = nil
        await store.recheck(.historyRecheck, container: container, runner: runner())
        check("and is gone once it is settled", store.state[.historyRecheck]?.status == .clean, "")

        // The report follows the sync's notice as it appears and is answered, without being run again.
        let shared = LibraryHealthStore.shared
        shared.load(container: container)
        SyncRecheckStatus.shared.pending = PendingRecheck(reason: .totalFell(by: 3), remoteTotal: 100, unexplained: 3, windowDays: 16)
        check("the sync's notice appears in the report at once", shared.state[.historyRecheck]?.status == .found && shared.state[.historyRecheck]?.count == 3, "")
        SyncRecheckStatus.shared.pending = nil
        check("and leaves it once answered", shared.state[.historyRecheck]?.status == .clean, "")
        check("which is saved", { let s = LibraryHealthStore(); s.load(container: container); return s.state[.historyRecheck]?.status == .clean }(), "")

        // Every check is listed in exactly one group of the report, run or not.
        for state in [HealthState(), shared.state] {
            let r = HealthReport(state)
            var all: [HealthCheck] = r.attention + r.changed + r.worthALook
            all += r.clean + r.skipped + r.failed
            all += r.setAside + r.notChecked
            check("every check appears once in the report", all.count == HealthCheck.allCases.count && Set(all) == Set(HealthCheck.allCases), "\(all.count)")
        }
        check("every check has a name and says what it looks for", HealthCheck.allCases.allSatisfy { !$0.name.isEmpty && !$0.looksFor.isEmpty }, "")


        origin.cityName = "City B"
        try context.save()
        await store.runAll(container: container, runner: runner())
        check("an artist whose place changed after a new lookup is listed, linking to the artist",
              store.state[.originChanged]?.count == 1 && store.state[.originChanged]?.examples.first?.artist == "Artist A"
              && (store.state[.originChanged]?.examples.first?.detail.contains("City A") ?? false)
              && (store.state[.originChanged]?.examples.first?.detail.contains("City B") ?? false),
              "\(store.state[.originChanged].map { "\($0.status) \($0.examples)" } ?? "none")")
        store.acceptOriginChanges(container: container)
        check("Looks Right clears the origins row at once", store.state[.originChanged]?.status == .clean, "")
        await store.recheck(.originChanged, container: container)
        check("and it stays cleared when checked again", store.state[.originChanged]?.status == .clean, "")
        origin.cityName = "City D"
        try context.save()
        await store.recheck(.originChanged, container: container)
        check("until the place changes again", store.state[.originChanged]?.examples.first?.detail.contains("City D") == true, "")
        let edit = ArtistOriginEdit(normalizedName: origin.normalizedName, artist: "Artist A")
        edit.overrideCity = "City C"
        context.insert(edit)
        try context.save()
        await store.runAll(container: container, runner: runner())
        check("not once the person has corrected it", store.state[.originChanged]?.status == .clean, "")

        // How much of the most-played music is looked at: the most-played album has a date, the other doesn't.
        check("the release dates check looks at the top 500 by default", store.state.mostPlayedLimit == 500 && count(.releaseDate) == 1, "")
        await store.setMostPlayed(1, container: container, runner: runner(mostPlayed: 1))
        check("with only the top album it finds nothing", store.state.mostPlayedLimit == 1 && count(.releaseDate) == 0, "\(store.state[.releaseDate].map { "\($0.status)" } ?? "")")
        await store.setMostPlayed(0, container: container, runner: runner(mostPlayed: 0))
        check("with all of them it finds it again, not marked new", count(.releaseDate) == 1 && store.state[.releaseDate]?.newCount == 0
              && store.state[.releaseDate]?.subtitle == "Among all your albums", "\(store.state[.releaseDate].map { "\($0.subtitle) \($0.newCount)" } ?? "")")
        await store.runAll(container: container, runner: runner(mostPlayed: 0))
        check("and the next full check measures new from there", store.state[.releaseDate]?.newCount == 0 && store.state[.releaseDate]?.previousKeys != nil, "")
        check("the choice is kept", { let s = LibraryHealthStore(); s.load(container: container); return s.state.mostPlayedLimit == 0 }(), "")

        let again = LibraryHealthStore()
        again.load(container: container)
        check("the results are there the next time", again.state == store.state, "")

        LibraryHealthStore.prepare(.releaseDate, container: container)
        let missing = ToolFilterSettingsStore.load(MissingDataView.Options.self, toolId: MissingDataView.toolId, context: context, default: MissingDataView.defaultOptions)
        check("Missing Data opens on albums with no release date", missing.fieldID == "releaseDate" && missing.target == .album, "\(missing)")
        LibraryHealthStore.prepare(.albumMatch, container: container)
        let match = ToolFilterSettingsStore.load(MissingDataView.Options.self, toolId: MissingDataView.toolId, context: context, default: MissingDataView.defaultOptions)
        check("and on uncertain album matches", match.fieldID == "albumMatch" && MissingDataField.all.contains { $0.id == match.fieldID }, "\(match)")
        check("the other field names exist too", ["releaseDate", "mergedEditions", "duration", "images"].allSatisfy { id in MissingDataField.all.contains { $0.id == id } }, "")
        LibraryHealthStore.prepare(.songLengths, container: container)
        let lengths = ToolFilterSettingsStore.load(MissingDataView.Options.self, toolId: MissingDataView.toolId, context: context, default: MissingDataView.defaultOptions)
        check("song lengths open Missing Data on songs' durations", lengths.fieldID == "duration" && lengths.target == .track, "\(lengths)")
        LibraryHealthStore.prepare(.albumPictures, container: container)
        let pictures = ToolFilterSettingsStore.load(MissingDataView.Options.self, toolId: MissingDataView.toolId, context: context, default: MissingDataView.defaultOptions)
        check("album pictures open it on albums' images", pictures.fieldID == "images" && pictures.target == .album, "\(pictures)")

        if let snapshots { try await snapshot(store: store, container: container, folder: snapshots, runner: runner(mostPlayed: store.state.mostPlayedLimit)) }
    }

    // MARK: - Pictures

    @MainActor
    private static func snapshot(store: LibraryHealthStore, container: ModelContainer, folder: String, runner: LibraryHealthRunner) async throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // The views read the shared store, so it is filled from the made-up library.
        await LibraryHealthStore.shared.runAll(container: container, runner: runner)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            for width in [620.0, 1000.0] {
                let report = LibraryHealthReportView(modelContainer: container, onBack: {}, onOpenTool: { _ in })
                    .environment(LibraryGapBadgeStore())
                    .modelContainer(container)
                await write(report, size: CGSize(width: width, height: 2200), scheme: scheme, to: "\(folder)/report-\(name)-\(Int(width)).png")
            }
            let open = LibraryHealthReportView(modelContainer: container, onBack: {}, onOpenTool: { _ in }, initiallyExpanded: [.backup, .playlists, .duplicates])
                .environment(LibraryGapBadgeStore())
                .modelContainer(container)
            await write(open, size: CGSize(width: 620, height: 1000), scheme: scheme, to: "\(folder)/report-open-\(name).png")
            let header = LibraryHealthHeader(container: container, onOpen: { _ in }).padding(24)
            await write(header, size: CGSize(width: 800, height: 120), scheme: scheme, to: "\(folder)/header-\(name).png")
        }
        print("Snapshots written to \(folder)")
    }

    @MainActor
    private static func write(_ view: some View, size: CGSize, scheme: ColorScheme, to path: String) async {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: - On a copy of a real store

    @MainActor
    /// The heartbeat and the run loop share these on the main actor.
    private final class FreezeWatch {
        var worst = 0.0
        var current = HealthCheck.sync
        var worstCheck = HealthCheck.sync
    }

    private static func dump(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] != nil else {
            print("SCROBLYTICS_HEALTH_DUMP needs SCROBLYTICS_STORE_PATH on a copy of the store")
            exit(1)
        }
        Task { @MainActor in
            let store = LibraryHealthStore()
            let started = Date()
            var times: [String] = []
            // How long the window would have stopped responding: a 50 ms tick on the main actor, and how late it came.
            let watch = FreezeWatch()
            let heartbeat = Task { @MainActor in
                var last = Date()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    let late = Date().timeIntervalSince(last) - 0.05
                    if late > watch.worst { watch.worst = late; watch.worstCheck = watch.current }
                    last = Date()
                }
            }
            let limit = ProcessInfo.processInfo.environment["SCROBLYTICS_HEALTH_LIMIT"].flatMap(Int.init) ?? HealthState.defaultMostPlayed
            let runner = LibraryHealthRunner(container: container, mostPlayed: limit)
            for which in LibraryHealthRunner.runOrder {
                watch.current = which
                await Task.yield()
                let from = Date()
                let outcome = await runner.run(which)
                let seconds = Date().timeIntervalSince(from).formatted(.number.precision(.fractionLength(2)))
                switch outcome {
                case .found(let findings): times.append("\(which.rawValue): \(findings.count ?? findings.items.count) in \(seconds) s · \(findings.subtitle)" + (which == .originChanged ? " · " + findings.items.map(\.detail).joined(separator: " | ") : ""))
                case .clean: times.append("\(which.rawValue): nothing, in \(seconds) s")
                case .skipped: times.append("\(which.rawValue): skipped")
                case .failed(let message): times.append("\(which.rawValue): FAILED \(message)")
                }
            }
            heartbeat.cancel()
            times.forEach { print($0) }
            print("longest freeze \(watch.worst.formatted(.number.precision(.fractionLength(2)))) s, during \(watch.worstCheck.rawValue)")
            print("total \(Date().timeIntervalSince(started).formatted(.number.precision(.fractionLength(1)))) s")
            await store.runAll(container: container)
            print(store.report.headline(checkedAt: store.state.lastCheckedAt))
            exit(0)
        }
    }
}
#endif
