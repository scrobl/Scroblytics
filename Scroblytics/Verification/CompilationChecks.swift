import Combine
import Foundation
import os
import SwiftData

#if DEBUG
/// `SCROBLYTICS_COMPILATION_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): which albums count as compilations, on made-up
/// albums and plays (the Apple Music rule, the order of the person's choice, Apple Music and the plays, the choice's saving and backup).
/// `SCROBLYTICS_COMPILATION_DUMP=1` (store copy, `SCROBLYTICS_OFFLINE=1`): lists the compilations on that copy, using the saved Apple
/// Music read beside it, with plays and artists, and what changed against the plays-only rule. Read-only. Exits 0 on success.
enum CompilationChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if env["SCROBLYTICS_COMPILATION_DUMP"] != nil {
            Task { @MainActor in
                await dump(container: container)
                exit(0)
            }
            return
        }
        guard env["SCROBLYTICS_COMPILATION_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            rule(check)
            await decisions(check)
            do { try await saving(check) } catch { check("choices save and restore", false, "\(error)") }
            await turnover(check)
            do { try matchDecisions(check) } catch { check("a compilation's match decision saves", false, "\(error)") }
            variousArtists(check)
            queryRows(check)
            do { try pictures(check) } catch { check("compilation pictures", false, "\(error)") }
            do { try pageDates(check) } catch { check("compilation page dates", false, "\(error)") }
            tags(check)
            popularity(check)
            appleMusic(check)
            icons(check)
            playCounts(check)
            rankTies(check)
            profileCard(check)
            lovedStatus(check)
            indexCache(check)
            await similarSeeds(check)
            do { try await releaseYearAudit(check) } catch { check("the Release Year Audit lists a compilation once", false, "\(error)") }
            do { try await nameCorrection(check) } catch { check("a compilation's name correction renames every artist's plays", false, "\(error)") }
            do { try await pageEditions(check) } catch { check("a compilation page finds every edition spelling", false, "\(error)") }
            print(failures == 0 ? "CompilationChecks: all passed" : "CompilationChecks: \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static func rule(_ check: (String, Bool, String) -> Void) {
        typealias B = CompilationBook
        check("a Various Artists album artist is a compilation", B.isCompilation(albumArtist: "Various Artists", songArtists: ["Artist A", "Artist A"]), "")
        check("a soundtrack album artist is a compilation", B.isCompilation(albumArtist: "Original Soundtrack", songArtists: ["Artist A", "Artist B"]), "")
        let deluxe = Array(repeating: "Artist A", count: 23) + ["Artist B & Artist C", "Artist D", "Artist B & Artist C"]
        check("one artist's album with a few guest tracks is not", !B.isCompilation(albumArtist: "Artist A", songArtists: deluxe), "")
        check("a best-of by one artist is not", !B.isCompilation(albumArtist: "Artist A", songArtists: ["Artist A", "Artist A feat. Artist B", "Artist A"]), "")
        check("a contributor as album artist with none of the songs is", B.isCompilation(albumArtist: "Artist A", songArtists: ["Artist B", "Artist C feat. Artist D"]), "")
        check("the album's own name as album artist is", B.isCompilation(albumArtist: "Album One", songArtists: ["Artist A", "Artist B", "Artist C"]), "")
        check("a shared album-artist credit covers its members",
              !B.isCompilation(albumArtist: "Artist A, Artist B & Artist C", songArtists: ["Artist A", "Artist B", "Artist C", "Artist A, Artist B & Artist C"]), "")
        check("a single other artist is not enough", !B.isCompilation(albumArtist: "Artist A", songArtists: ["Artist B", "Artist B", "Artist B"]), "")
        check("no album artist uses the first song's artist", !B.isCompilation(albumArtist: "", songArtists: ["Artist A", "Artist A", "Artist B"]), "")
        check("exactly half own songs is not", !B.isCompilation(albumArtist: "Artist A", songArtists: ["Artist A", "Artist B", "Artist C", "Artist A"]), "")

        func row(_ artist: String, _ title: String, _ album: String, _ albumArtist: String) -> AppleMusicDetailRow {
            AppleMusicDetailRow(artist: artist, title: title, album: album, albumArtist: albumArtist, genre: "", bpm: 0, dateAdded: nil)
        }
        let index = B.musicIndex([
            row("Artist A", "Song 1", "Tribute One (Deluxe Edition)", "Various Artists"),
            row("Artist A", "Song 1", "Tribute One (Deluxe Edition)", "Various Artists"),
            row("Artist B", "Song 2", "Tribute One (Deluxe Edition)", "Various Artists"),
            row("Artist C", "Song 3", "Songs", "Artist C"),
            row("Artist D", "Song 4", "Songs", "Artist D"),
            row("Artist E", "Song 5", "", "Artist E"),
        ])
        let tribute = index[TextNormalization.normalizeAlbumName("Tribute One")]
        check("the index files edition names under the plain name", tribute?.count == 1, "\(index.keys.sorted())")
        check("a song held twice counts once and the album artist is an artist key",
              tribute?.first?.artistKeys == Set(["artist a", "artist b", "various artists"].map(TextNormalization.artistIdentityKey)), "\(String(describing: tribute))")
        check("two albums sharing a name stay apart and neither is a compilation", index[TextNormalization.normalizeAlbumName("Songs")]?.map(\.isCompilation) == [false, false], "")
        check("songs with no album are left out", index.count == 2, "\(index.count)")
    }

    private static func book(music: [String: [CompilationMusicAlbum]] = [:], choices: [String: CompilationChoiceVerdict] = [:]) -> CompilationBook {
        CompilationBook(music: music, choices: choices, version: 1)
    }

    @MainActor
    private static func decisions(_ check: (String, Bool, String) -> Void) async {
        func album(_ name: String, _ albumArtist: String, _ artists: [String], _ comp: Bool) -> CompilationMusicAlbum {
            CompilationMusicAlbum(album: name, albumArtist: albumArtist, artistKeys: Set((artists + [albumArtist]).map(TextNormalization.artistIdentityKey)), isCompilation: comp)
        }
        let norm = TextNormalization.normalizeAlbumName
        let music: [String: [CompilationMusicAlbum]] = [
            norm("Tribute One"): [album("Tribute One", "Various Artists", ["Artist A", "Artist B", "Artist C"], true)],
            norm("Songs"): [album("Songs", "Artist D", ["Artist D"], false), album("Songs", "Artist E", ["Artist E"], false)],
            norm("Covers"): [album("Covers", "Artist F", ["Artist F"], false)],
        ]
        let b = book(music: music)
        check("Apple Music decides when an artist matches", b.decision(normalizedAlbum: norm("Tribute One"), artists: ["Artist B"]) == true, "")
        check("no shared artist: Apple Music has no answer", b.decision(normalizedAlbum: norm("Tribute One"), artists: ["Artist Z"]) == nil, "")
        check("an album credited to Various Artists matches any library album of the name", b.decision(normalizedAlbum: norm("Tribute One"), artists: ["Various Artists"]) == true, "")
        check("an album not in the library has no answer", b.decision(normalizedAlbum: norm("Elsewhere"), artists: ["Artist A"]) == nil, "")
        let withChoice = book(music: music, choices: [norm("Tribute One"): .never, norm("Elsewhere"): .always])
        check("the person's Never beats Apple Music", withChoice.decision(normalizedAlbum: norm("Tribute One"), artists: ["Artist A"]) == false, "")
        check("the person's Always applies with no library album", withChoice.decision(normalizedAlbum: norm("Elsewhere"), artists: ["Artist A"]) == true, "")
        check("the automatic source names Apple Music", b.automaticSource(normalizedAlbum: norm("Songs"), artists: ["Artist D"]) == .appleMusic(false), "")
        check("the automatic source falls back to the plays", b.automaticSource(normalizedAlbum: norm("Elsewhere"), artists: ["Artist A"]) == .plays, "")

        typealias P = (artist: String, album: String, plays: Int)
        let plays: [P] = [
            ("Artist A", "Tribute One", 5),
            ("Artist D", "Songs", 9), ("Artist E", "Songs", 2),
            ("Artist G", "Mixtape", 3), ("Artist H", "Mixtape", 2), ("Artist I", "Mixtape", 1),
            ("Artist F", "Covers", 4), ("Artist F feat. Artist J", "Covers", 1), ("Artist K", "Covers", 1), ("Artist L", "Covers", 1),
            ("Artist M", "Duets", 4), ("Artist M & Artist N", "Duets", 2),
        ]
        let empty = TextNormalization.detectAlbumMerges(counted: plays, book: book())
        check("with nothing known the plays rule is unchanged",
              empty == [norm("Mixtape"): .compilation, norm("Covers"): .compilation, norm("Duets"): .primaryArtist(artist: "Artist M")], "\(empty)")
        let merged = TextNormalization.detectAlbumMerges(counted: plays, book: b)
        check("an Apple Music compilation merges even with one artist played", merged[norm("Tribute One")] == .compilation, "\(merged)")
        check("same-name albums Apple Music keeps apart stay apart", merged[norm("Songs")] == nil, "\(merged)")
        check("Apple Music's no stops a plays-only compilation", merged[norm("Covers")] == nil, "\(merged)")
        check("albums not in the library still use the plays", merged[norm("Mixtape")] == .compilation && merged[norm("Duets")] == .primaryArtist(artist: "Artist M"), "\(merged)")
        let chosen = TextNormalization.detectAlbumMerges(counted: plays, book: book(music: music, choices: [norm("Mixtape"): .never, norm("Duets"): .never, norm("Songs"): .always]))
        check("Never stops a compilation but keeps a guest merge", chosen[norm("Mixtape")] == nil && chosen[norm("Duets")] == .primaryArtist(artist: "Artist M"), "\(chosen)")
        check("Always merges an album Apple Music keeps apart", chosen[norm("Songs")] == .compilation, "\(chosen)")
        let fromPairs = TextNormalization.detectAlbumMerges([("Artist A", "Tribute One (Deluxe Edition)")], book: b)
        check("the plain list form uses the book and edition names", fromPairs[norm("Tribute One")] == .compilation, "\(fromPairs)")
    }

    @MainActor
    private static func saving(_ check: (String, Bool, String) -> Void) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let old = Compilations.useForTesting(CompilationBook())
        defer { Compilations.useForTesting(old) }
        var heard = 0
        let watch = NotificationCenter.historyOrNamesChanged.sink { note in if note.name == .compilationsDidChange { heard += 1 } }
        defer { watch.cancel() }

        try Compilations.setChoice(.always, album: "Album One (Deluxe Edition)", container: container)
        try Compilations.setChoice(.never, album: "Album Two", container: container)
        let key1 = Compilations.key(album: "Album One")
        check("a choice is saved under the plain album name", Compilations.current.choices[key1] == .always, "\(Compilations.current.choices)")
        check("screens are told, through the names-changed publisher", heard == 2, "\(heard)")
        try Compilations.setChoice(.never, album: "Album One", container: container)
        let rows = try ModelContext(container).fetch(FetchDescriptor<CompilationChoice>())
        check("changing a choice keeps one row", rows.count == 2 && Compilations.current.choices[key1] == .never, "\(rows.count)")
        try Compilations.setChoice(nil, album: "Album One", container: container)
        let remaining = try ModelContext(container).fetch(FetchDescriptor<CompilationChoice>()).count
        check("Automatic removes the row", Compilations.current.choices[key1] == nil && remaining == 1, "\(remaining)")

        let context = ModelContext(container)
        let records = [NativeBackupFormat.CompilationChoiceRecord(album: "Album Three", verdict: "always"),
                       NativeBackupFormat.CompilationChoiceRecord(album: "Album Three (Remastered)", verdict: "never"),
                       NativeBackupFormat.CompilationChoiceRecord(album: "Album Four", verdict: "bogus")]
        try NativeBackupEngine.restoreCompilationChoices(nil, context: context)
        let kept = try context.fetch(FetchDescriptor<CompilationChoice>()).count
        check("an archive without choices leaves them alone", kept == 1, "\(kept)")
        try NativeBackupEngine.restoreCompilationChoices(records, context: context)
        NativeBackupEngine.reloadCompilationChoices(context: context)
        let restored = Compilations.current.choices
        check("a restore replaces the choices, one per album, skipping unreadable ones",
              restored == [Compilations.key(album: "Album Three"): .always], "\(restored)")
    }

    /// Loved status on a compilation: Query's "Album loved ratio" and the album page's hearts count the same songs, each song is looked
    /// up under the artist who played it (never "Various Artists"), a tracks query shows each song's own heart, and the compilation row
    /// has no "Artist loved ratio" (it isn't one artist's). Made-up plays; checked by hand on a real library before it was made permanent.
    private static func lovedStatus(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        let asOf = Date(timeIntervalSince1970: 1_700_100_000)
        var plays: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ track: String, _ times: Int = 1) {
            for _ in 0..<times {
                plays.append(ScrobbleSnapshot(artistName: artist, albumName: "Mixtape", trackName: track, imageURL: nil, playedAt: asOf.addingTimeInterval(-Double(1_000 - plays.count) * 600)))
            }
        }
        play("Artist A", "Song 1", 3)                 // loved as played
        play("Artist B", "Song 2 (Remastered)", 2)    // loved under the spelling it was played as; the tracklist says "Song 2"
        play("Artist C", "Song 3")                    // not loved
        let tracklist = ["Song 1", "Song 2", "Song 3", "Song 4", "Song 5"]
        // "Song 4" is loved by an artist who never played it on this album: a tracklist has titles only, so nothing can match it.
        let lovedPairs = [("Artist A", "Song 1"), ("Artist B", "Song 2 (Remastered)"), ("Artist D", "Song 4")]
        let lovedKeys = Set(lovedPairs.map { TextNormalization.lovedKey(artist: $0.0, track: $0.1) })

        var turnover = AlbumTurnoverEngine.Snapshot()
        turnover.tracklists[AlbumTurnoverEngine.tracklistCacheKey(artist: va, album: "Mixtape")] = .found(AlbumTracklist(album: "Mixtape", artist: va, tracks: tracklist))
        var snaps = QuerySnapshots(turnoverGroups: TurnoverGroupCache())
        snaps.turnover = turnover
        snaps.lovedKeys = lovedKeys
        func evaluate(_ target: QueryTarget, _ field: String) -> [String: QueryCell] {
            var spec = QuerySpec(target: target)
            spec.columns = [QueryFieldRef(field)]
            guard let validated = try? spec.validate(against: .standard) else { return [:] }
            let result = QueryEngine.evaluate(validated, run: QueryRun(target: target, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps))
            var cells: [String: QueryCell] = [:]
            for row in result.rows { cells["\(row.entity.artist)|\(row.entity.name)"] = result.columns.first.flatMap { row.cells[$0.cacheKey] } ?? .missing }
            return cells
        }

        // Query's ratio for the compilation row.
        let ratio = evaluate(.album, "albumLovedRatio")["\(va)|Mixtape"]
        var queryLoved = -1
        if case .value(.number(let value))? = ratio { queryLoved = Int((value * Double(tracklist.count)).rounded()) }

        // The album page: its rows, each heart under the name the row opens as, with plays in the period and with none.
        let names = AlbumTrackRows.playedNames(from: plays, artist: va, album: "Mixtape")
        let listed = tracklist.map { AlbumTrackRows.ListedTrack(title: $0, heardThisCycle: nil) }
        let entries = TopChartsEngine.fetchRankings(scrobbles: plays, entity: .track, range: DateRange(from: .distantPast, to: asOf.addingTimeInterval(86_400)), limit: Int.max, includePeak: false)
        func pageHearts(_ entries: [TopChartEntry]) -> [String] {
            AlbumTrackRows.merge(tracklist: listed, entries: entries).filter { $0.kind == .listed }.compactMap { row in
                let who = AlbumTrackRows.identity(for: row, albumArtist: va, playedNames: names)
                return lovedKeys.contains(TextNormalization.lovedKey(artist: who.artist, track: who.name)) ? row.title : nil
            }
        }
        let quiet = pageHearts([]), busy = pageHearts(entries)
        check("loved on a compilation: the page shows each played song's heart under its own artist", quiet == ["Song 1", "Song 2"], "\(quiet)")
        check("…and the same with this period's plays on the rows", busy == quiet, "\(busy)")
        check("…never under Various Artists", !quiet.isEmpty && Set(names.values.map(\.artist)).isDisjoint(with: [va]), "\(names)")
        check("Query's Album loved ratio counts the same songs as the page's hearts", queryLoved == quiet.count, "ratio \(String(describing: ratio)), page \(quiet)")
        check("a song loved by an artist who never played it on the album counts on neither", !quiet.contains("Song 4") && queryLoved == 2, "")

        let tracks = evaluate(.track, "loved")
        let shown = tracks.filter { $0.value == .value(.bool(true)) }.keys.sorted()
        check("a tracks query shows each compilation song's own heart", shown == ["Artist A|Song 1", "Artist B|Song 2 (Remastered)"], "\(shown)")
        check("a compilation row has no Artist loved ratio", evaluate(.album, "artistLovedRatio")["\(va)|Mixtape"] == .missing, "")
    }

    /// Album turnover counts a compilation as one album under "Various Artists".
    @MainActor
    private static func turnover(_ check: (String, Bool, String) -> Void) async {
        let norm = TextNormalization.normalizeAlbumName
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var plays: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ album: String, _ track: String) {
            plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(Double(plays.count) * 3_600)))
        }
        // Two listen-throughs of a three-artist compilation, an album of one artist's own, and an Apple Music compilation played by one.
        for _ in 0..<2 { play("Artist G", "Mixtape", "Song G"); play("Artist H", "Mixtape", "Song H"); play("Artist I", "Mixtape (Deluxe Edition)", "Song I") }
        play("Artist A", "Album X", "Song 1"); play("Artist A", "Album X", "Song 2")
        play("Artist A", "Tribute One", "Song 3")
        // Two soundtracks whose names are close but which are different albums.
        for artist in ["Artist J", "Artist K", "Artist N"] { play(artist, "Film One (Music From The Motion Picture)", "Song J") }
        for artist in ["Artist L", "Artist M", "Artist O"] { play(artist, "Film Two (Music From The Motion Picture)", "Song L") }
        let music = [norm("Tribute One"): [CompilationMusicAlbum(album: "Tribute One", albumArtist: "Various Artists",
                                                                  artistKeys: Set(["artist a", "artist b", "various artists"]), isCompilation: true)]]
        let b = book(music: music)
        let va = TextNormalization.variousArtistsLabel

        let filed = AlbumTurnoverEngine.filedByArtist(plays, book: b)
        check("a compilation's plays are filed under Various Artists", filed[va]?.count == 13, "\(filed.mapValues(\.count))")
        check("an artist's own album stays with the artist, and contributors keep nothing of the compilation",
              filed["Artist A"]?.count == 2 && filed["Artist G"] == nil && filed["Artist H"] == nil, "\(filed.mapValues(\.count))")
        let groups = AlbumTurnoverEngine.filedGroups(plays, book: b)
        let mixtape = groups.first { norm($0.displayName) == norm("Mixtape") }
        check("the compilation is one group, edition names together, under Various Artists",
              mixtape?.artist == va && mixtape?.scrobbles.count == 6 && groups.count == 5, "\(groups.map { ($0.artist, $0.displayName, $0.scrobbles.count) })")
        check("compilations with close names stay two albums", groups.filter { $0.displayName.hasPrefix("Film") }.map(\.scrobbles.count) == [3, 3], "")
        let request = mixtape.flatMap { AlbumTurnoverEngine.tracklistRequest(group: $0, resolution: nil) }
        check("its tracklist is asked for under Various Artists", request?.artist == va && request?.album == "Mixtape", "\(String(describing: request))")
        let cycles = AlbumTurnoverEngine.computeCycles(scrobbles: mixtape?.scrobbles ?? [], canonicalTitles: ["Song G", "Song H", "Song I"])
        check("a listen-through counts every artist's track", cycles.cycleDurationsDays.count == 2 && cycles.inProgressHeard == 0, "\(cycles.cycleDurationsDays)")

        let never = book(music: music, choices: [norm("Mixtape"): .never])
        let split = AlbumTurnoverEngine.filedGroups(plays, book: never)
        check("Never files the plays under each artist again", !split.contains { $0.artist == va && norm($0.displayName) == norm("Mixtape") }
              && split.filter { norm($0.displayName) == norm("Mixtape") }.count == 3, "\(split.map { ($0.artist, $0.displayName) })")

        let old = Compilations.useForTesting(b)
        defer { Compilations.useForTesting(old) }
        let hidden = await AlbumTurnoverEngine.buildCandidates(scrobbles: plays, includeCompilations: false)
        let shown = await AlbumTurnoverEngine.buildCandidates(scrobbles: plays, includeCompilations: true)
        check("the turnover list leaves compilations out unless asked, and never lists a contributor's share",
              hidden.map(\.displayName) == ["Album X"] && Set(shown.map(\.artist)) == [va, "Artist A"] && shown.count == 2,
              "\(hidden.map(\.displayName)) \(shown.map { ($0.artist, $0.displayName) })")
        let all = await AlbumTurnoverEngine.buildAllGroups(scrobbles: plays)
        check("every group for the Overview count is filed the same way", all.count == 5 && all.filter { $0.artist == va }.count == 4, "\(all.map { ($0.artist, $0.displayName) })")

        let page = AlbumTurnoverEngine.compilationGroups(album: "Mixtape", in: plays)
        check("the album page builds the same group from the album's plays",
              AlbumTurnoverEngine.findAlbumGroup(page, album: "Mixtape")?.scrobbles.count == mixtape?.scrobbles.count, "\(page.map { ($0.displayName, $0.scrobbles.count) })")
        check("the page knows a contributor's album is a compilation",
              AlbumTurnoverEngine.isCompilation(album: "Mixtape (Deluxe Edition)", in: plays) && !AlbumTurnoverEngine.isCompilation(album: "Album X", in: plays), "")

        let names = AlbumTrackRows.playedNames(from: plays, artist: va, album: "Mixtape")
        check("the track table knows each compilation track's own artist",
              names[TextNormalization.normalizeTrackTitleFolded("Song H")]?.artist == "Artist H" && names.count == 3, "\(names)")
    }

    /// "Fix album match…" on a compilation saves on a row of its own, which backups keep under Various Artists.
    @MainActor
    private static func matchDecisions(_ check: (String, Bool, String) -> Void) throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let va = TextNormalization.variousArtistsLabel
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let plays = ["Artist G", "Artist H", "Artist I"].enumerated().map { index, artist in
            ScrobbleSnapshot(artistName: artist, albumName: "Mixtape", trackName: "Song \(index)", imageURL: nil, playedAt: start.addingTimeInterval(Double(index) * 60))
        }
        let group = AlbumTurnoverEngine.buildAlbumGroups(from: plays, filedUnder: va)[0]
        check("a compilation has no decision to begin with", AlbumTurnoverEngine.storedResolution(context: context, group: group) == nil, "")
        try AlbumMatchFixEngine.applyManual(context: context, group: group, tracks: ["Song 0", "Song 1", "Song 2", "Song 3"])
        let rows = try context.fetch(FetchDescriptor<Album>())
        let artistRows = try context.fetchCount(FetchDescriptor<Artist>())
        check("the decision makes one row for the compilation, with no artist row",
              rows.count == 1 && rows[0].isCompilationRow && artistRows == 0, "\(rows.map(\.identityKey))")
        if case .manual(let tracks)? = AlbumTurnoverEngine.storedResolution(context: context, group: group) {
            check("and it is read back for the compilation", tracks.count == 4, "\(tracks)")
        } else { check("and it is read back for the compilation", false, "") }
        check("the turnover snapshot reads it too", AlbumTurnoverEngine.loadSnapshot(context: context).resolution(for: group) != nil, "")
        try AlbumMatchFixEngine.applyObserved(context: context, group: group)
        let stillOne = try context.fetch(FetchDescriptor<Album>()).count
        check("a second decision reuses the row", stillOne == 1, "\(stillOne)")

        let archive = try NativeBackupEngine.makeArchive(context: context)
        check("a backup names Various Artists as its artist", archive.albums.map(\.artist) == [va], "\(archive.albums.map(\.artist))")
        let other = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let otherContext = ModelContext(other)
        try NativeBackupEngine.restore(archive, context: otherContext)
        let restored = try otherContext.fetch(FetchDescriptor<Album>())
        let restoredArtists = try otherContext.fetchCount(FetchDescriptor<Artist>())
        check("a restore brings it back as the compilation's row, still with no artist row",
              restored.count == 1 && restored[0].isCompilationRow && restoredArtists == 0
                && AlbumTurnoverEngine.storedResolution(context: otherContext, group: group) != nil, "\(restored.map(\.identityKey)) artists=\(restoredArtists)")
        try AlbumMatchFixEngine.resetToAutomatic(context: context, group: group)
        check("Reset to automatic clears it", AlbumTurnoverEngine.storedResolution(context: context, group: group) == nil, "")
    }

    /// The real-data view: every compilation on the store copy, from the saved Apple Music read beside it.
    @MainActor
    /// The Various Artists page's figures and the artist page's "Appears on" split, on made-up plays.
    private static func variousArtists(_ check: (String, Bool, String) -> Void) {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var plays: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ album: String, _ hoursIn: Double) {
            plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: "Song \(plays.count)", imageURL: nil, playedAt: start.addingTimeInterval(hoursIn * 3_600)))
        }
        for _ in 0..<3 { play("Artist A", "Mixtape (Deluxe)", 1) }
        play("Artist B", "Mixtape", 2)
        play("Artist B", "Mixtape", 2)
        play("Artist C", "Mixtape", 3)
        play("Artist A", "Album X", 4)
        play("Artist D", "Tribute One", 5)
        play("Artist E", "Tribute One", 500)  // outside the period below
        let range = DateRange(from: start, to: start.addingTimeInterval(100 * 3_600))
        let comps: Set<String> = ["mixtape", "tribute one"]
        let summary = VariousArtistsEngine.summary(plays: plays, range: range, compilations: comps)
        check("the page counts only compilation plays in the period", summary.plays == 7, "\(summary.plays)")
        check("contributors are ranked by plays, then name", summary.contributors.map(\.name) == ["Artist A", "Artist B", "Artist C", "Artist D"]
              && summary.contributors.map(\.plays) == [3, 2, 1, 1], "\(summary.contributors)")
        check("each compilation lists its own artists (edition names together)", summary.artistsByAlbum["mixtape"]?.map(\.plays) == [3, 2, 1]
              && summary.artistsByAlbum["tribute one"]?.map(\.name) == ["Artist D"], "\(summary.artistsByAlbum)")
        check("per-compilation artists add up to the page's plays", summary.artistsByAlbum.values.flatMap { $0 }.reduce(0) { $0 + $1.plays } == summary.plays, "")
        check("no compilations, no figures", VariousArtistsEngine.summary(plays: plays, range: range, compilations: []).plays == 0, "")

        func entry(_ rank: Int, _ name: String) -> TopChartEntry {
            TopChartEntry(rank: rank, name: name, artist: "Artist A", album: nil, playcount: 10 - rank, timeListenedSeconds: nil, imageURL: nil,
                          hasCompareRange: false, previousRank: nil, peakRank: rank, lastPlayedAt: start, loved: false, releaseDateResolution: .unknown)
        }
        let rows = [entry(1, "Album X"), entry(2, "Mixtape (Deluxe)"), entry(3, "Album Y"), entry(4, "Tribute One")]
        let split = VariousArtistsEngine.splitAppearsOn(rows, compilations: comps)
        check("an artist's compilations move to Appears on, in order", split.own.map(\.name) == ["Album X", "Album Y"]
              && split.appearsOn.map(\.name) == ["Mixtape (Deluxe)", "Tribute One"], "\(split.own.map(\.name)) \(split.appearsOn.map(\.name))")
        let ownRanks = VariousArtistsEngine.positions(split.own)
        check("each list is numbered from 1 without gaps", split.own.map { ownRanks[$0.id] ?? 0 } == [1, 2]
              && VariousArtistsEngine.positions(split.appearsOn).values.sorted() == [1, 2], "")
        check("with no compilations nothing moves", VariousArtistsEngine.splitAppearsOn(rows, compilations: []).own.count == 4, "")
    }

    /// Query's album rows: a compilation is one row under Various Artists, and the fields that need an artist ask its artists.
    private static func queryRows(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        let asOf = Date(timeIntervalSince1970: 1_700_100_000)
        var plays: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ album: String, _ track: String) {
            plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: asOf.addingTimeInterval(-Double(1_000 - plays.count) * 600)))
        }
        for _ in 0..<3 { play("Artist A", "Mixtape", "Song A") }
        for _ in 0..<2 { play("Artist B", "Mixtape", "Song B") }
        play("Artist C", "mixtape", "Song C")
        play("Artist A", "Album X", "Song X")
        play("Artist D", "Album Y", "Song Y")
        let index = QueryCompilationIndex.build(plays, book: CompilationBook())
        check("the index names the compilation and its artists, most played first", index.names == ["Mixtape", "mixtape"]
              && index.rowName["mixtape"] == "Mixtape" && index.artists["Mixtape"] == ["Artist A", "Artist B", "Artist C"], "\(index)")

        var releases = ReleaseDateEngine.Snapshot()
        let info = ReleaseDateEngine.Snapshot.AlbumInfo(artistKey: TextNormalization.artistIdentityKey("Artist B"), override: nil, detected: "2001", resolved: true)
        releases.albumsByIdentityKey[TextNormalization.albumIdentityKey(artist: "Artist B", album: "Mixtape")] = info
        releases.albumsByNormalizedTitle["mixtape", default: []].append(info)
        var snaps = QuerySnapshots()
        snaps.releaseDates = releases

        func evaluate(_ spec: QuerySpec) -> QueryResult? {
            guard let validated = try? spec.validate(against: .standard) else { return nil }
            let run = QueryRun(target: spec.target, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
            return QueryEngine.evaluate(validated, run: run)
        }
        // The index is cached by the plays and the book's version; these plays are made up, so the run builds its own.
        var albums = QuerySpec(target: .album)
        albums.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        let rows = evaluate(albums)?.rows.map { "\($0.entity.artist)|\($0.entity.name)" } ?? []
        check("a compilation is one album row under Various Artists, the rest stay their artist's", rows == ["\(va)|Mixtape", "Artist A|Album X", "Artist D|Album Y"], "\(rows)")

        let run = QueryRun(target: .album, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
        let mixtape = run.universe.entities.first { $0.name == "Mixtape" }
        check("its plays are every artist's, every spelling together", mixtape.flatMap { run.universe.aggregates[$0.id]?.plays } == 6
              && run.universe.entities.filter { $0.name.lowercased() == "mixtape" }.count == 1, "")
        if let mixtape, let year = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("releaseYear"), target: .album) {
            let cell = run.cells(for: year, entities: [mixtape])[mixtape.id]
            check("its release year comes from one of its artists' copies", cell == .value(.number(2001)), "\(String(describing: cell))")
        } else {
            check("its release year comes from one of its artists' copies", false, "no row or field")
        }
        check("fields that need an artist ask its artists, most played first", mixtape.map(run.lookupArtists) == ["Artist A", "Artist B", "Artist C"], "")
        releaseDatesFromVariousArtists(plays: plays, index: index, check)

        var byArtist = QuerySpec(target: .album)
        byArtist.groups = [[QueryCondition("artist", .textIs, [.text(va)])]]
        check("“Artist is Various Artists” finds it", evaluate(byArtist)?.rows.map(\.entity.name) == ["Mixtape"], "")
        byArtist.groups = [[QueryCondition("artist", .textIs, [.text("Artist A")])]]
        check("a contributor's name finds only the contributor's own albums", evaluate(byArtist)?.rows.map(\.entity.name) == ["Album X"], "")

        // A flag on a compilation's song is the song's own (its artist, its album spelling): Query sees it, and the Flagged Tracks tool
        // finds its plays whether the flag was set from Query (the play's spelling) or from the compilation's page (the row's name).
        var flagSnaps = snaps
        flagSnaps.flaggedKeys = [TextNormalization.lovedKey(artist: "Artist C", track: "Song C")]
        let flagRun = QueryRun(target: .track, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: flagSnaps)
        if let flagged = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("flagged"), target: .track),
           let songC = flagRun.universe.entities.first(where: { $0.name == "Song C" }),
           let songB = flagRun.universe.entities.first(where: { $0.name == "Song B" }) {
            let cells = flagRun.cells(for: flagged, entities: [songC, songB])
            check("a flagged compilation song is flagged in Query under its own artist", cells[songC.id] == .value(.bool(true)) && cells[songB.id] == .value(.bool(false)), "\(cells)")
            let fromQuery = flagRun.universe.aggregates[songC.id]?.album
            check("Query flags a compilation song under the album its plays are spelled with", fromQuery == "mixtape", "\(String(describing: fromQuery))")
            let rows = FlaggedTracksEngine.rows(flags: [
                FlaggedTrackSnapshot(artist: "Artist C", track: "Song C", album: fromQuery, flaggedAt: asOf),
                FlaggedTrackSnapshot(artist: "Artist C", track: "Song C", album: "Mixtape", flaggedAt: asOf),
            ], scrobbles: plays)
            check("the Flagged Tracks tool finds its plays, flagged from Query or from the page", rows.map(\.playCount) == [1, 1], "\(rows.map(\.playCount))")
        } else {
            check("the flagged field and the compilation songs exist", false, "")
        }

        // A compilation has no origin: never waiting, never looked up; an artist's own album takes its artist's.
        var originSnaps = snaps
        originSnaps.origins.lookupsOn = true
        originSnaps.origins.entries[TextNormalization.artistIdentityKey("Artist A")] = OriginEntrySnapshot(
            status: .found, mbid: nil, matchedName: "Artist A", kind: .group, place: OriginPlace(city: "City A", region: nil, country: "Country A", countryCode: nil), candidates: [], resolvedAt: asOf)
        let originRun = QueryRun(target: .album, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: originSnaps)
        if let country = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("originCountry"), target: .album),
           let review = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("originNeedsReview"), target: .album),
           let comp = originRun.universe.entities.first(where: { $0.name == "Mixtape" }),
           let own = originRun.universe.entities.first(where: { $0.name == "Album X" }) {
            let cells = originRun.cells(for: country, entities: [comp, own])
            check("a compilation has no artist origin, and isn't waiting for one", cells[comp.id] == .missing && originRun.cells(for: review, entities: [comp])[comp.id] == .missing, "\(String(describing: cells[comp.id]))")
            check("an artist's own album takes its artist's origin", cells[own.id] == .value(.text("Country A")), "\(String(describing: cells[own.id]))")
        } else {
            check("the origin fields and albums exist", false, "")
        }

        let trackRun = QueryRun(target: .track, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
        let songB = trackRun.universe.entities.first { $0.name == "Song B" }
        check("tracks keep their own artists", songB?.artist == "Artist B", "")
        if let songB, let albumPlays = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("albumPlays"), target: .track) {
            let cell = trackRun.cells(for: albumPlays, entities: [songB])[songB.id]
            check("a track's Album's plays counts the whole compilation", cell == .value(.number(6)), "\(String(describing: cell))")
        }
        let groups = TurnoverGroupCache().groups(for: plays, compilations: index.names)
        check("turnover fields find the compilation's group under Various Artists", groups[va]?.first?.scrobbles.count == 6 && groups["Artist B"] == nil, "\(groups.mapValues { $0.map(\.displayName) })")

        let search = GlobalSearchEngine.makeCandidates(scrobbles: plays, imageLookup: [:])
        let searchAlbums = search.albums.map { "\($0.subtitle ?? "")|\($0.title)|\($0.playCount)" }.sorted()
        check("search lists a compilation once under Various Artists", searchAlbums == ["Artist A|Album X|1", "Artist D|Album Y|1", "\(va)|Mixtape|6"], "\(searchAlbums)")
        check("search offers Various Artists as an artist", search.artists.contains { $0.title == va && $0.playCount == 6 }, "")

        let playRun = QueryRun(target: .scrobble, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
        let firstPlay = playRun.universe.entities.last { $0.artist == "Artist B" }
        check("a play's album is the compilation's row", firstPlay.flatMap { playRun.itemID(.album, ofPlay: $0.id) }?.artist == va, "")
    }

    /// A compilation's Apple Music details count its songs filed under Various Artists and those of each artist played on it, once each.
    private static func appleMusic(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        func song(_ artist: String, _ title: String, albumArtist: String, genre: String, day: Double) -> AppleMusicDetailRow {
            AppleMusicDetailRow(artist: artist, title: title, album: "Mixtape", albumArtist: albumArtist, genre: genre, bpm: 0, dateAdded: Date(timeIntervalSince1970: 1_600_000_000 + day * 86_400))
        }
        let rows = [
            song("Artist A", "Song 1", albumArtist: va, genre: "Folk", day: 3),
            song("Artist E", "Song 2", albumArtist: va, genre: "Folk", day: 4),
            song("Artist B", "Song 3", albumArtist: "Film Soundtrack", genre: "Rock", day: 1),
            song("Artist F", "Song 4", albumArtist: va, genre: "Folk", day: 5),
        ]
        let index = AppleMusicDetailsIndex(rows: rows, scrobbles: [])
        let found = index.compilationRows(row: "Mixtape", artists: ["Artist A", "Artist B"])
        check("a compilation's songs under Various Artists and its artists' are counted once each", found.count == 4, "\(found.map(\.title))")
        check("its date added is the earliest of them, its genre the commonest", AppleMusicDetailsIndex.earliestAdded(found) == rows[2].dateAdded && AppleMusicDetailsIndex.commonGenre(found) == "Folk", "")
        let filedElsewhere = index.compilationRows(row: "Mixtape", artists: ["Artist B"]).filter { $0.albumArtist != va }
        check("an artist's song filed under another album artist still counts", filedElsewhere.map(\.title) == ["Song 3"], "")
    }

    /// A compilation's diamond reads its artists' copies, most played first with a record, library tier only, as Query does.
    private static func popularity(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        func album(_ artist: String, _ name: String, _ listeners: Int) -> PopularityRecord {
            let lookup = PopularityLookup.album(artist: artist, name: name)
            return PopularityRecord(key: lookup.key, kind: .album, artistKey: lookup.artistKey, signals: PopularitySignals(lfmListeners: listeners))
        }
        // Artist A's copy of Mixtape is its least popular album but popular for Artist A's own; Artist B's is the library's most popular.
        var records = (1...8).map { album("Artist A", "Album \($0)", 10 + $0) } + [album("Artist A", "Mixtape", 5_000)]
        records += (1...8).map { album("Artist C", "Other \($0)", 100_000 + $0) }
        let plays = ["Artist A", "Artist A", "Artist B", "Artist D"].enumerated().map { i, who in
            ScrobbleSnapshot(artistName: who, albumName: "Mixtape", trackName: "Song \(i)", imageURL: nil, playedAt: Date(timeIntervalSince1970: 1_710_000_000 + Double(i) * 600))
        }
        let index = QueryCompilationIndex.index(for: plays)
        check("the plays make Mixtape a compilation", index.artists["Mixtape"] == ["Artist A", "Artist B", "Artist D"], "\(index.artists)")
        let vaKey = PopularityLookup.album(artist: va, name: "Mixtape").key
        let copies = ["Artist A", "Artist B"].map { PopularityLookup.album(artist: $0, name: "Mixtape").key }
        var snap = PopularitySnapshot(records: records).withCompilations(index)
        let copyA = snap.indicator(forKey: copies[0])
        check("the made-up copy is popular for its artist but not the library", copyA?.artistPopular == true && copyA?.libraryPopular == false, "\(String(describing: copyA))")
        check("a compilation's diamond is never orange for one artist", snap.indicator(forKey: vaKey) == PopularityIndicator(libraryPopular: false, artistPopular: false), "\(String(describing: snap.indicator(forKey: vaKey)))")
        check("…and its details have no artist tier", snap.detail(forKey: vaKey)?.hasArtistTier == false, "")
        check("the diamond and Query read the same copy", snap.compilationRecordKey(copies: copies) == copies[0], "")
        snap = PopularitySnapshot(records: records.filter { $0.key != copies[0] } + [album("Artist B", "Mixtape", 900_000)]).withCompilations(index)
        check("with the first copy not looked up, the next one counts, and a popular copy shows the teal diamond",
              snap.indicator(forKey: vaKey)?.libraryPopular == true && snap.compilationRecordKey(copies: copies) == copies[1], "\(String(describing: snap.indicator(forKey: vaKey)))")
        snap = PopularitySnapshot(records: records.filter { $0.key != copies[0] }).withCompilations(index)
        check("with no copy looked up the diamond waits", snap.indicator(forKey: vaKey) == nil, "")
    }

    /// A compilation's icons are its one row's, found whichever spelling a list shows and whichever artist it is listed under.
    private static func icons(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        var plays: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ album: String) {
            plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: "Song \(plays.count)", imageURL: nil,
                                          playedAt: Date(timeIntervalSince1970: 1_720_000_000 + Double(plays.count) * 600)))
        }
        for _ in 0..<3 { play("Artist A", "Mixtape") }
        for _ in 0..<2 { play("Artist B", "Mixtape (Deluxe)") }
        play("Artist D", "mixtape")
        for _ in 0..<2 { play("Artist A", "Album X") }
        play("Artist A", "Album Z")
        let albums = CustomIconDefinition(name: "Played twice", symbol: "star.fill", colorHex: "#8E5CF7",
                                          rule: CustomIconDefinition.rule(target: .album, groups: [[QueryCondition("plays", .greaterThanOrEqual, [.number(2)])]]))
        let marks = CustomIconEngine.compute([albums], history: plays, snapshots: QuerySnapshots()).marks
        func shown(_ artist: String, _ album: String) -> Bool { !marks.icons(for: .album, key: marks.albumKey(artist: artist, album: album), in: [albums]).isEmpty }
        check("Query marks the compilation's one row", marks.matches[albums.id]?.contains(CustomIconKey.album(artist: va, album: "Mixtape")) == true, "\(String(describing: marks.matches[albums.id]))")
        check("its icon shows under every spelling and every listing artist", shown(va, "Mixtape") && shown(va, "Mixtape (Deluxe)") && shown("Artist B", "Mixtape (Deluxe)")
              && shown("Artist D", "mixtape"), "\(String(describing: marks.compilationKeys))")
        check("an artist's own albums keep their own icons", shown("Artist A", "Album X") && !shown("Artist A", "Album Z") && !shown("Artist B", "Album X"), "")
        let noAlbumIcons = CustomIconEngine.compute([], history: plays, snapshots: QuerySnapshots()).marks
        check("with no album icon on, no compilation names are kept", noAlbumIcons.compilationKeys == nil, "")
        let saved = try? JSONDecoder().decode(CustomIconMarks.self, from: Data(#"{"matches":[]}"#.utf8))
        check("matches saved before compilations were looked up still read", saved != nil && saved?.compilationKeys == nil, "")
    }

    /// A compilation's tags are its own, else an artist's copy's (most played first), never an artist's genre; pending until known.
    private static func tags(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        func key(_ artist: String) -> String { EntityTagKey.make(kind: .album, artist: artist, name: "Mixtape") }
        var snap = EntityTagsSnapshot()
        snap.artistCommunity[EntityTagsSnapshot.artistKey("Artist A")] = ["genre a"]
        snap.artistCommunity[EntityTagsSnapshot.artistKey("Artist B")] = ["genre b"]
        let artists = ["Artist A", "Artist B"]
        func tags() -> [String]? { snap.compilationCommunityTags(row: "Mixtape", artists: artists) }
        check("a compilation not looked up yet is pending", tags() == nil, "\(String(describing: tags()))")
        snap.entityCommunity[key(va)] = []
        snap.entityCommunity[key("Artist A")] = []
        check("…and still pending while an artist's copy isn't looked up", tags() == nil, "\(String(describing: tags()))")
        snap.entityCommunity[key("Artist B")] = []
        check("with no album tags anywhere it has none, not an artist's genre", tags() == [], "\(String(describing: tags()))")
        snap.entityCommunity[key("Artist B")] = ["copy b"]
        check("an artist's copy's album tags count", tags() == ["copy b"], "\(String(describing: tags()))")
        snap.entityCommunity[key("Artist A")] = ["copy a"]
        check("the most played artist's copy comes first", tags() == ["copy a"], "\(String(describing: tags()))")
        snap.entityCommunity[key(va)] = ["soundtrack"]
        check("the compilation's own tags come before any copy's", tags() == ["soundtrack"], "\(String(describing: tags()))")

        // Your tags follow the same rule, and an artist-level tag of yours never becomes the compilation's.
        func mine() -> [String]? { snap.compilationPersonalTags(row: "Mixtape", artists: artists) }
        check("your tags on a compilation wait for your tags to be synced", mine() == nil, "")
        snap.personalSynced = true
        snap.personal[EntityTagKey.make(kind: .artist, artist: "Artist A", name: nil)] = ["female vocalists"]
        check("a tag you gave one of its artists is not the compilation's", mine() == [], "\(String(describing: mine()))")
        snap.personal[key("Artist B")] = ["road trip"]
        check("your album tag on an artist's copy counts", mine() == ["road trip"], "\(String(describing: mine()))")
        snap.personal[key(va)] = ["mixtapes"]
        check("your tag on the compilation itself comes first", mine() == ["mixtapes"], "\(String(describing: mine()))")
        let start = Date(timeIntervalSince1970: 1_732_000_000)
        let plays = ["Artist A", "Artist A", "Artist B", "Artist C"].enumerated().map { i, who in
            ScrobbleSnapshot(artistName: who, albumName: "Mixtape", trackName: "Song \(i)", imageURL: nil, playedAt: start.addingTimeInterval(Double(i) * 600))
        }
        snap.personal[key(va)] = nil
        snap.personal[key("Artist B")] = nil
        var snaps = QuerySnapshots()
        snaps.entityTags = snap
        let run = QueryRun(target: .album, asOf: start.addingTimeInterval(86_400), scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
        if let row = run.universe.entities.first(where: { $0.id.artist == va }), let field = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("myTags"), target: .album) {
            let cell = run.cells(for: field, entities: [row])[row.id]
            check("Query's My tags gives a compilation none of an artist's tags", cell.map { "\($0)" }?.contains("female") == false, "\(String(describing: cell))")
        } else {
            check("Query's My tags gives a compilation none of an artist's tags", false, "no row or field")
        }
    }

    /// A compilation's page shows the date Query does: the Various Artists row's and its artists' copies' (a person's date first).
    @MainActor
    private static func pageDates(_ check: (String, Bool, String) -> Void) throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let va = TextNormalization.variousArtistsLabel
        func album(_ title: String, by name: String?) -> Album {
            let who = name.map { n -> Artist in let a = Artist(normalizedName: TextNormalization.artistIdentityKey(n), name: n); context.insert(a); return a }
            let row = Album(identityKey: TextNormalization.albumIdentityKey(artist: name ?? va, album: title), title: title,
                            normalizedTitle: TextNormalization.normalizeAlbumName(title), artist: nil)
            context.insert(row)
            row.artist = who
            return row
        }
        let copyA = album("Mixtape", by: "Artist A"), copyB = album("Mixtape", by: "Artist B")
        copyA.releaseDateDetected = "2001-05-01"; copyA.releaseDateResolvedAt = Date()
        try context.save()
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let plays = ["Artist A", "Artist A", "Artist B", "Artist C"].enumerated().map { i, who in
            ScrobbleSnapshot(artistName: who, albumName: "Mixtape", trackName: "Song \(i)", imageURL: nil, playedAt: day.addingTimeInterval(Double(i) * 600))
        }
        let index = QueryCompilationIndex.index(for: plays)
        let members = (index.artists["Mixtape"] ?? []).map { (artist: $0, album: "Mixtape") }
        func query() -> String? { ReleaseDateEngine.loadSnapshot(context: context).compilationResolution(row: "Mixtape", members: members).date }
        func page() -> String? { ReleaseDateEngine.compilationPageDate(context: context, album: "Mixtape", compilations: index) }
        check("the plays make Mixtape a compilation", index.rowName["Mixtape"] == "Mixtape", "\(index.rowName)")
        check("with no Various Artists row, the page shows an artist's copy's date", page() == "2001-05-01" && page() == query(), "\(String(describing: page())) vs \(String(describing: query()))")
        let vaRow = album("Mixtape", by: nil)
        vaRow.releaseDateDetected = "2001-06-01"; vaRow.releaseDateResolvedAt = Date()
        copyB.releaseDateOverride = "2000"
        try context.save()
        check("a date the person set on an artist's copy comes before a looked-up one, as in Query", page() == "2000" && page() == query(), "\(String(describing: page())) vs \(String(describing: query()))")
        vaRow.releaseDateOverride = "1999"
        try context.save()
        check("a date set on the compilation's own page comes first", page() == "1999" && page() == query(), "\(String(describing: page()))")
    }

    /// A date set on a compilation's page is kept on its Various Artists row: the album row, its tracks and each play's album take it,
    /// before any date on an artist's own copy.
    /// A compilation's Various Artists entry has no artist, so the lookup never finds it a picture; it borrows one from its artists' copies.
    /// File names are made up and turned into URLs here, so no picture file is read or written.
    @MainActor
    private static func pictures(_ check: (String, Bool, String) -> Void) throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let va = TextNormalization.variousArtistsLabel
        func url(_ name: String?) -> URL? { name.map { URL(fileURLWithPath: "/pictures/\($0)") } }
        func artist(_ name: String) -> Artist {
            let row = Artist(normalizedName: TextNormalization.artistIdentityKey(name), name: name)
            context.insert(row)
            return row
        }
        func album(_ title: String, by who: Artist?) -> Album {
            let row = Album(identityKey: TextNormalization.albumIdentityKey(artist: who?.name ?? va, album: title), title: title,
                            normalizedTitle: TextNormalization.normalizeAlbumName(title), artist: nil)
            context.insert(row)
            row.artist = who
            return row
        }
        let a = artist("Artist A"), b = artist("Artist B")
        let compilationRow = album("Mixtape", by: nil)
        let copyA = album("Mixtape", by: a), copyB = album("Mixtape (Deluxe)", by: b), other = album("Solo Album", by: a)
        copyA.detectedImageFilename = "found-a.jpg"
        other.detectedImageFilename = "solo.jpg"
        try context.save()
        let vaKey = ImageResolutionEngine.lookupKey(for: ImageTarget(kind: .album, artist: va, album: "Mixtape", track: nil))
        func picture(_ start: [String: String] = [:], overrides: [AlbumImageOverride] = []) -> [String: String] {
            var lookup = start
            ImageResolutionEngine.addCompilationPictures(to: &lookup, albums: [compilationRow, copyA, copyB, other], overrides: overrides, custom: url, detected: url)
            return lookup
        }
        check("a compilation shows a picture found for one of its artists' copies", picture()[vaKey] == "file:///pictures/found-a.jpg", "\(picture())")
        copyB.customImageFilename = "chosen-b.png"
        check("…a picture chosen for another artist's copy (any edition of the name) comes first", picture()[vaKey] == "file:///pictures/chosen-b.png", "")
        let chosen = AlbumImageOverride(identityKey: "x", artist: "Artist A", album: "Mixtape", filename: "override-a.png")
        check("…and one chosen on that copy's page before that", picture(overrides: [chosen])[vaKey] == "file:///pictures/override-a.png", "")
        check("a picture of the compilation's own is kept", picture([vaKey: "own"], overrides: [chosen])[vaKey] == "own", "")
        let soloKey = ImageResolutionEngine.lookupKey(for: ImageTarget(kind: .album, artist: va, album: "Solo Album", track: nil))
        check("only the Various Artists name gets a borrowed picture; the artists' own keys are untouched",
              picture().keys.allSatisfy { $0.hasPrefix("album_\(va)") } && picture()[soloKey] != nil, "\(picture().keys.sorted())")
        // A chart row shows the compilation's own picture, not the copy of whichever artist was played first.
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let plays = ["Artist A", "Artist B", "Artist C", "Artist D"].enumerated().map { i, who in
            ScrobbleSnapshot(artistName: who, albumName: "Mixtape", trackName: "Song \(i)", imageURL: nil, playedAt: day.addingTimeInterval(Double(i) * 600))
        }
        let copyAKey = ImageResolutionEngine.lookupKey(for: ImageTarget(kind: .album, artist: "Artist A", album: "Mixtape", track: nil))
        let rows = TopChartsEngine.fetchRankings(
            scrobbles: plays, entity: .album, range: DateRange(from: day.addingTimeInterval(-60), to: day.addingTimeInterval(86_400)),
            includePeak: false, imageLookup: [vaKey: "va-picture", copyAKey: "artist-a-picture"]
        )
        check("a compilation's chart row shows the compilation's picture", rows.count == 1 && rows.first?.artist == va && rows.first?.imageURL == "va-picture",
              "\(rows.map { "\($0.artist ?? "") \($0.imageURL ?? "nil")" })")
        let resolved = ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: .album, artist: va, album: "Mixtape", track: nil), lookup: picture())
        check("the compilation's row shows it", resolved == "file:///pictures/chosen-b.png", "\(String(describing: resolved))")
        let vaOverride = AlbumImageOverride(identityKey: "y", artist: va, album: "Mixtape", filename: "va.png")
        let ownPicked = picture(overrides: [vaOverride])
        check("a picture chosen on the compilation's own page is never replaced by an artist's", ownPicked[vaKey] == "file:///pictures/chosen-b.png"
              && ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: .album, artist: va, album: "Mixtape", track: nil),
                                                       lookup: ownPicked.merging([ImageResolutionEngine.customAlbumLookupKey(artist: va, album: "Mixtape"): "va"]) { $1 }) == "va", "")

        // Anywhere a compilation shows under one of its artists (an artist's "Appears on", a card built from one artist's plays), the
        // picture is the compilation's own, filed by album name.
        let later = day.addingTimeInterval(86_400)
        let mixed = plays + [
            ScrobbleSnapshot(artistName: "Artist B", albumName: "mixtape (Deluxe)", trackName: "Song 9", imageURL: nil, playedAt: later),
            ScrobbleSnapshot(artistName: "Artist A", albumName: "Solo Album", trackName: "Song 8", imageURL: nil, playedAt: later.addingTimeInterval(60)),
        ]
        let index = QueryCompilationIndex.build(mixed)
        var shared = picture(overrides: [chosen])
        let soloAKey = ImageResolutionEngine.lookupKey(for: ImageTarget(kind: .album, artist: "Artist A", album: "Solo Album", track: nil))
        shared[soloAKey] = "solo-a"
        shared[copyAKey] = "artist-a-own"
        ImageResolutionEngine.addCompilationAliases(to: &shared, index: index)
        func shown(_ kind: ImageTargetKind, _ who: String, _ album: String, _ track: String? = nil) -> String? {
            ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: kind, artist: who, album: album, track: track), lookup: shared)
        }
        let page = shown(.album, va, "Mixtape")
        check("an artist's listing of a compilation shows the compilation's picture, not that artist's copy",
              page == "file:///pictures/override-a.png" && shown(.album, "Artist A", "Mixtape") == page && shown(.album, "Artist C", "Mixtape") == page,
              "\(String(describing: page)) \(String(describing: shown(.album, "Artist A", "Mixtape")))")
        check("…under every spelling and edition of its name", shown(.album, "Artist B", "mixtape (Deluxe)") == page && shown(.album, "Artist D", "MIXTAPE") == page, "")
        check("a song on a compilation with no picture of its own shows the compilation's", shown(.track, "Artist B", "Mixtape", "Song 1") == page, "")
        shared[ImageResolutionEngine.lookupKey(for: ImageTarget(kind: .track, artist: "Artist B", album: nil, track: "Song 1"))] = "song-own"
        check("…and a song's own picture still comes first", shown(.track, "Artist B", "Mixtape", "Song 1") == "song-own", "")
        check("an artist's own album is untouched", shown(.album, "Artist A", "Solo Album") == "solo-a", "\(String(describing: shown(.album, "Artist A", "Solo Album")))")
        var pagePicked = shared
        pagePicked[ImageResolutionEngine.customAlbumLookupKey(artist: va, album: "Mixtape")] = "picked-on-page"
        pagePicked = pagePicked.filter { !$0.key.hasPrefix("compilation") }
        ImageResolutionEngine.addCompilationAliases(to: &pagePicked, index: index)
        check("a picture chosen on the compilation's page reaches its artists' listings",
              ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: .album, artist: "Artist C", album: "Mixtape", track: nil), lookup: pagePicked) == "picked-on-page", "")
        var none = shared.filter { !$0.key.hasPrefix("compilation") }
        ImageResolutionEngine.addCompilationAliases(to: &none, index: .empty)
        check("with no compilations known, an artist's copy shows its own picture as before",
              ImageResolutionEngine.effectiveImageURL(for: ImageTarget(kind: .album, artist: "Artist A", album: "Mixtape", track: nil), lookup: none) == "artist-a-own", "")
    }

    /// Milestones, the Overview's album figures and the Timeline's top album count a compilation as one album under Various Artists,
    /// every artist's plays and every spelling together, as Top Charts and Query do.
    /// A compilation's page counts its plays under every edition spelling of its name, as its Top Charts row does; another artist's
    /// album still counts only its own name.
    @MainActor
    private static func pageEditions(_ check: (String, Bool, String) -> Void) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 1_731_000_000)
        var n = 0
        func add(_ artist: String, _ album: String) {
            context.insert(Scrobble(artistName: artist, albumName: album, trackName: "Song \(n)", imageURL: nil, playedAt: start.addingTimeInterval(Double(n) * 600), lastConfirmedAt: start))
            n += 1
        }
        for artist in ["Artist A", "Artist B", "Artist C", "Artist D"] { add(artist, "Mixtape"); add(artist, "Mixtape") }
        add("Artist B", "Mixtape (Deluxe Edition)"); add("Artist E", "mixtape (Deluxe Edition)")
        add("Artist A", "Solo"); add("Artist A", "Solo"); add("Artist A", "Solo (Deluxe Edition)")
        try context.save()
        let all = DateRange(from: .distantPast, to: Date())
        let va = TextNormalization.variousArtistsLabel
        let chart = try await TopChartsEngine.fetchRankings(container: container, durationContext: context, entity: .album, range: all, limit: 100, includePeak: false)
        let row = chart.first { $0.artist == va }
        let page = try EntityStatsEngine.fetchAlbumStats(context: context, artist: va, album: row?.name ?? "Mixtape", range: all)
        check("a compilation's page counts every edition spelling, as its chart row does", row?.playcount == 10 && page.plays == 10, "chart \(row?.playcount ?? -1) page \(page.plays)")
        let tracks = try await TopChartsEngine.fetchScopedRankings(context: context, entity: .track, artist: va, album: row?.name ?? "Mixtape", range: all, compareRange: nil, metric: .scrobbles)
        check("…and so does its track list", tracks.reduce(0) { $0 + $1.playcount } == 10, "\(tracks.reduce(0) { $0 + $1.playcount })")
        let plays = try context.fetch(FetchDescriptor<Scrobble>()).map(\.snapshot)
        let drilled = plays.filter { SparklineDrill.Subject.album(artist: va, album: "Mixtape").includes($0) }.count
        check("…and its sparkline's plays", drilled == 10, "\(drilled)")
        let solo = try EntityStatsEngine.fetchAlbumStats(context: context, artist: "Artist A", album: "Solo", range: all)
        check("an artist's own album still counts only its own name", solo.plays == 2, "\(solo.plays)")
    }

    /// With equal plays, Top Charts orders a compilation by "Various Artists", the artist its row shows (as Query's Play rank does),
    /// not by the artist of its first play.
    /// Correcting a compilation's name (from its page or the finder) files the correction under "Various Artists", which the book applies
    /// to every artist's plays of it, not under the most played artist, which would rename only that artist's plays.
    @MainActor
    private static func nameCorrection(_ check: (String, Bool, String) -> Void) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let va = TextNormalization.variousArtistsLabel
        let start = Date(timeIntervalSince1970: 1_735_000_000)
        var plays: [ScrobbleSnapshot] = []
        for (artist, count) in [("Artist A", 4), ("Artist B", 3), ("Artist C", 3)] {
            for _ in 0..<count { plays.append(ScrobbleSnapshot(artistName: artist, albumName: "MixTape", trackName: "Song \(plays.count)", imageURL: nil, playedAt: start.addingTimeInterval(Double(plays.count) * 600))) }
        }
        // The finder suggests one correction for the compilation, filed under Various Artists.
        let findings = NameCorrectionFinder.find(plays: plays, handled: []).filter { $0.kind == .album }
        check("the finder lists a compilation's odd spelling once, under Various Artists", findings.count == 1 && findings.first?.artist == va,
              "\(findings.map { "\($0.artist): \($0.original)" })")
        let decidedOnACopy = NameCorrectionFinder.find(plays: plays, handled: [NameKeys.album(artist: "Artist B", album: "MixTape")]).filter { $0.kind == .album }
        check("…and not again once one artist's copy of it has a decision", decidedOnACopy.isEmpty, "\(decidedOnACopy.map(\.artist))")
        // Saving it (as the page's sheet and the finder do) and applying the book.
        // The checks run on a scratch store with no corrections of its own, so the book is left empty afterwards.
        defer { NameCorrections.install([]) }
        try await NameCorrectionStore(modelContainer: container).set(kind: .album, artist: va, original: "MixTape", display: "Mixtape")
        let rows = try await NameCorrectionStore(modelContainer: container).all()
        check("…filed under Various Artists, with the key the finder uses", rows.count == 1 && rows.first?.key == findings.first?.key,
              "\(rows.map(\.key)) vs \(findings.map(\.key))")
        let book = NameCorrections.install(rows)
        let corrected = QueryIdentity.canonicalizingArtists(plays, book: book)
        check("every artist's plays of the compilation take the corrected name", corrected.allSatisfy { $0.albumName == "Mixtape" }, "\(Set(corrected.map { "\($0.artistName): \($0.albumName)" }).sorted())")
        let range = DateRange(from: start, to: start.addingTimeInterval(86_400))
        let row = TopChartsEngine.fetchRankings(scrobbles: corrected, entity: .album, range: range, includePeak: false).first
        check("…so its Top Charts row shows it", row?.artist == va && row?.name == "Mixtape" && row?.playcount == 10, "\(String(describing: row.map { ($0.artist, $0.name, $0.playcount) }))")
        check("…and its page finds the correction", book.album(artist: va, album: "MixTape") == "Mixtape" && book.corrected(AlbumIdentity(artist: va, name: "MixTape")).name == "Mixtape", "")
        // The page's sheet files it under Various Artists, not under the compilation's most played artist.
        for play in plays { container.mainContext.insert(Scrobble(artistName: play.artistName, albumName: play.albumName, trackName: play.trackName, imageURL: nil, playedAt: play.playedAt, lastConfirmedAt: start)) }
        try container.mainContext.save()
        await ScrobbleHistoryCache.shared.invalidate()
        let sheet = NameCorrectionModel(subject: NameCorrectionSubject(kind: .album, artist: va, name: "MixTape"))
        await sheet.load(container: container)
        check("the compilation page's Correct Name files it under Various Artists", sheet.rawArtist == va, sheet.rawArtist)
        let ownPage = NameCorrectionModel(subject: NameCorrectionSubject(kind: .album, artist: "Artist A", name: "MixTape"))
        await ownPage.load(container: container)
        check("…while an artist's own album page still files it under that artist", ownPage.rawArtist == "Artist A", ownPage.rawArtist)
        await ScrobbleHistoryCache.shared.invalidate()
    }

    /// A compilation (or "Various Artists") as a Similar Sounds seed asks Last.fm about its top artists, never about "Various Artists";
    /// its own songs aren't offered back; and Ask's "music like <compilation>" names the compilation, not one artist's copy.
    @MainActor
    private static func similarSeeds(_ check: (String, Bool, String) -> Void) async {
        final class Stub: SimilaritySourcing, @unchecked Sendable {
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            func fetchSimilarTracks(artist: String, track: String, limit: Int) async -> [SimilarTrack] { [] }
            func fetchSimilarArtists(artist: String, limit: Int) async -> [SimilarArtist] {
                asked.withLock { $0.append(artist) }
                switch artist {
                case "Artist A": return [SimilarArtist(name: "Band X", match: 0.8), SimilarArtist(name: "Artist B", match: 0.5)]
                case "Artist B": return [SimilarArtist(name: "Band X", match: 0.6), SimilarArtist(name: "Band Y", match: 0.7)]
                case "Artist C": return [SimilarArtist(name: "Band Z", match: 0.4)]
                default: return [SimilarArtist(name: "Band W", match: 0.9)]
                }
            }
            func fetchTopTracks(artist: String, limit: Int) async -> [String] { [] }
        }
        let start = Date(timeIntervalSince1970: 1_735_000_000)
        var plays: [ScrobbleSnapshot] = []
        func add(_ artist: String, _ album: String, _ track: String, _ count: Int) {
            for _ in 0..<count { plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(Double(plays.count) * 600))) }
        }
        add("Artist A", "Mixtape", "Song A", 5); add("Artist B", "Mixtape", "Song B", 4); add("Artist C", "Mixtape", "Song C", 3)
        add("Artist D", "Mixtape", "Song D", 1)
        add("Artist B", "Album B", "Other B", 2); add("Band X", "Album X", "Song X", 3); add("Band Y", "Album Y", "Song Y", 2)
        add("Band Z", "Album Z", "Song Z", 1); add("Band W", "Album W", "Song W", 1)
        let va = TextNormalization.variousArtistsLabel
        let index = QueryCompilationIndex.build(plays)
        check("the made-up compilation is one", index.rowName["Mixtape"] == "Mixtape", "")

        let stub = Stub()
        let seed = RecommendationSeed(kind: .album, artist: va, album: "Mixtape", track: nil)
        let result = try? await SimilarSoundsEngine.run(seeds: [seed], scrobbles: plays, client: stub)
        let asked = stub.asked.withLock { $0 }
        check("a compilation seed asks Last.fm about its three most played artists, not Various Artists", asked == ["Artist A", "Artist B", "Artist C"], "\(asked)")
        let found = Dictionary((result?.candidates ?? []).map { ($0.track, $0.matchScore) }, uniquingKeysWith: max)
        check("…and keeps each similar artist's best match", found["Song X"] == 80 && found["Song Y"] == 70 && found["Song Z"] == 40, "\(found)")
        check("…never offering the compilation's own songs back", found["Song A"] == nil && found["Song B"] == nil, "\(found)")
        check("…while its artists' other albums can be offered", found["Other B"] == 50, "\(found)")

        let vaStub = Stub()
        _ = try? await SimilarSoundsEngine.run(seeds: [.artist(va)], scrobbles: plays, client: vaStub)
        check("“Various Artists” as a seed asks about the artists most played on compilations", vaStub.asked.withLock { $0 } == ["Artist A", "Artist B", "Artist C"], "\(vaStub.asked.withLock { $0 })")
        let plain = Stub()
        _ = try? await SimilarSoundsEngine.run(seeds: [RecommendationSeed(kind: .album, artist: "Artist B", album: "Album B", track: nil)], scrobbles: plays, client: plain)
        check("an artist's own album still asks about that artist only", plain.asked.withLock { $0 } == ["Artist B"], "")

        let askSeed = AskSimilarResolver.resolve(AskSimilarIntent(seedText: "mixtape", kind: .album, artistHint: nil, limit: 30), scrobbles: plays)
        check("Ask's “music like Mixtape” seeds the compilation under Various Artists", askSeed == SimilarSeed(kind: .album, artist: va, album: "Mixtape", track: nil), "\(String(describing: askSeed))")
        let hinted = AskSimilarResolver.resolve(AskSimilarIntent(seedText: "Mixtape", kind: .album, artistHint: "Artist C", limit: 30), scrobbles: plays)
        check("…unless the request names one of its artists", hinted == SimilarSeed(kind: .album, artist: "Artist C", album: "Mixtape", track: nil), "\(String(describing: hinted))")
        let vaHint = AskSimilarResolver.resolve(AskSimilarIntent(seedText: "Mixtape", kind: .album, artistHint: va, limit: 30), scrobbles: plays)
        check("…and “Mixtape by Various Artists” finds the compilation", vaHint?.artist == va, "\(String(describing: vaHint))")
        let vaArtist = AskSimilarResolver.resolve(AskSimilarIntent(seedText: va, kind: .artist, artistHint: nil, limit: 30), scrobbles: plays)
        check("“music like Various Artists” is a Various Artists seed", vaArtist == SimilarSeed(kind: .artist, artist: va, album: nil, track: nil), "\(String(describing: vaArtist))")
    }

    /// The compilation index is reused only for the same plays: the plays as scrobbled and the same plays with a name corrected (same
    /// count, same first and last play) get their own; a rename in the middle of the history and a changed choice are noticed; a repeat
    /// is not rebuilt, nor are a few lists asked for in turn; and fingerprinting a large history stays quick.
    private static func indexCache(_ check: (String, Bool, String) -> Void) {
        let start = Date(timeIntervalSince1970: 1_735_000_000)
        func plays(_ albums: [(String, String)]) -> [ScrobbleSnapshot] {
            albums.enumerated().map { ScrobbleSnapshot(artistName: $0.element.0, albumName: $0.element.1, trackName: "Song \($0.offset)", imageURL: nil, playedAt: start.addingTimeInterval(Double($0.offset) * 600)) }
        }
        let base: [(String, String)] = [("Artist A", "Mixtape"), ("Artist B", "Mixtape"), ("Artist C", "MixTape"), ("Artist A", "Mixtape"),
                                        ("Artist B", "Mixtape"), ("Artist C", "MixTape"), ("Artist D", "Album D")]
        let raw = plays(base)
        let corrected = plays(base.map { ($0.0, $0.1 == "MixTape" ? "Mixtape" : $0.1) })
        let rawIndex = QueryCompilationIndex.index(for: raw)
        let correctedIndex = QueryCompilationIndex.index(for: corrected)
        check("(the made-up plays are a compilation)", rawIndex.rowName["MixTape"] != nil, "\(rawIndex.rowName)")
        check("the same plays with a name corrected get their own index", correctedIndex.rowName["MixTape"] == nil && correctedIndex.rowName["Mixtape"] == "Mixtape",
              "\(correctedIndex.rowName)")
        check("…and asking for the plays as scrobbled again still gives theirs", QueryCompilationIndex.index(for: raw).rowName["MixTape"] != nil, "")

        var renamed = base
        renamed[3] = ("Artist A", "MIXTAPE")
        let renamedIndex = QueryCompilationIndex.index(for: plays(renamed))
        check("an album renamed in the middle of the history is noticed", renamedIndex.names.contains("MIXTAPE"), "\(renamedIndex.names.sorted())")

        let earlier = Compilations.current.choices
        Compilations.install(choices: earlier.merging([Compilations.key(album: "Mixtape"): .never]) { $1 })
        check("a choice made on the album is noticed", QueryCompilationIndex.index(for: raw).names.isEmpty, "\(QueryCompilationIndex.index(for: raw).names)")
        Compilations.install(choices: earlier)
        check("…and undoing it too", QueryCompilationIndex.index(for: raw).rowName["MixTape"] != nil, "")

        #if DEBUG
        let lists = [raw, corrected, plays(renamed), Array(raw.prefix(5))]
        for list in lists { _ = QueryCompilationIndex.index(for: list) }
        let before = QueryCompilationIndex.builds.withLock { $0 }
        for _ in 0..<3 { for list in lists { _ = QueryCompilationIndex.index(for: list) } }
        let after = QueryCompilationIndex.builds.withLock { $0 }
        check("four lists asked for in turn are each built once and then reused", after == before, "\(after - before) rebuilds")
        #endif

        let names = (0..<4_000).map { "Album \($0)" }
        let large = (0..<400_000).map { ScrobbleSnapshot(artistName: "Artist \($0 % 3_000)", albumName: names[$0 % 4_000], trackName: "Song", imageURL: nil, playedAt: start.addingTimeInterval(Double($0))) }
        let clock = ContinuousClock()
        let took = clock.measure { _ = QueryCompilationIndex.cacheKey(for: large) }
        let ms = Double(took.components.attoseconds) / 1e15 + Double(took.components.seconds) * 1000
        print("      (fingerprinting 400,000 plays took \(String(format: "%.1f", ms)) ms)")
        check("fingerprinting 400,000 plays stays quick", ms < 250, String(format: "%.1f ms", ms))
    }

    /// The Release Year Audit lists a compilation once, under Various Artists, with its page's date and all its plays; Music's copy is found
    /// whether Music files it under Various Artists or one of its artists; a decision made on one artist's copy still counts; and taking
    /// Music's year (or saving a date on the page) puts it on the Various Artists row, made if there is none, which the page then shows.
    @MainActor
    private static func releaseYearAudit(_ check: (String, Bool, String) -> Void) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let va = TextNormalization.variousArtistsLabel
        let start = Date(timeIntervalSince1970: 1_735_000_000)
        var n = 0
        var artists: [String: Artist] = [:]
        func add(_ artistName: String, _ album: String, _ track: String, _ count: Int, date: String? = nil) {
            let artist = artists[artistName] ?? { let a = Artist(normalizedName: artistName.lowercased(), name: artistName); context.insert(a); artists[artistName] = a; return a }()
            let key = TextNormalization.albumIdentityKey(artist: artistName, album: album)
            if (try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.identityKey == key })))?.isEmpty ?? true {
                let row = Album(identityKey: key, title: album, normalizedTitle: TextNormalization.normalizeAlbumName(album), artist: artist)
                row.releaseDateDetected = date
                context.insert(row)
            }
            for _ in 0..<count {
                context.insert(Scrobble(artistName: artistName, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(Double(n) * 600), lastConfirmedAt: start))
                n += 1
            }
        }
        add("Artist A", "Mixtape", "Song A", 5, date: "2001-05-01")
        add("Artist B", "Mixtape", "Song B", 4, date: "2002")
        add("Artist C", "MixTape", "Song C", 3)
        add("Artist A", "Album A", "Own A", 2, date: "1999")
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()
        defer { Task { await ScrobbleHistoryCache.shared.invalidate() } }

        let loaded = await ReleaseYearAuditStoreReader(modelContainer: container).load()
        let mixtapes = loaded.albums.filter { TextNormalization.normalizeAlbumName($0.title) == "mixtape" }
        check("the audit lists the compilation once, under Various Artists", mixtapes.count == 1 && mixtapes.first?.artist == va, "\(mixtapes.map { "\($0.artist) — \($0.title)" })")
        check("…with all its artists' plays under every spelling", mixtapes.first?.plays == 12, "\(mixtapes.first?.plays ?? -1)")
        let index = QueryCompilationIndex.index(for: (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? [])
        let pageDate = ReleaseDateEngine.compilationPageDate(context: context, album: "Mixtape", compilations: index)
        check("…and the date its page shows", mixtapes.first?.date == pageDate && pageDate == "2001-05-01", "\(mixtapes.first?.date ?? "nil") vs \(pageDate ?? "nil")")
        check("an artist's own album is still listed under the artist", loaded.albums.contains { $0.artist == "Artist A" && $0.title == "Album A" }, "")

        func music(_ albumArtist: String, year: Int) -> [AppleMusicTrackYear] {
            [AppleMusicTrackYear(name: "Song A", artist: "Artist A", albumArtist: albumArtist, album: "Mixtape", year: year),
             AppleMusicTrackYear(name: "Song B", artist: "Artist B", albumArtist: albumArtist, album: "Mixtape", year: year)]
        }
        for albumArtist in [va, "", "Artist B"] {
            let report = ReleaseYearAudit.compare(music: music(albumArtist, year: 2003), albums: loaded.albums)
            check("Music's copy filed under “\(albumArtist.isEmpty ? "no album artist" : albumArtist)” is found as the compilation",
                  report.rows.count == 1 && report.rows.first?.scroblytics.artist == va && report.rows.first?.scroblytics.plays == 12,
                  "\(report.rows.map { "\($0.scroblytics.artist) — \($0.scroblytics.title)" })")
        }
        guard let row = ReleaseYearAudit.compare(music: music(va, year: 2003), albums: loaded.albums).rows.first else { return }
        let copyKey = ReleaseYearAudit.albumKey(artistKey: TextNormalization.artistIdentityKey("Artist B"), normalizedTitle: "mixtape")
        let earlier = ReleaseYearAudit.Decision(albumKey: copyKey, verdict: .keepMine, scroblyticsYear: 2001, musicYear: 2003, tracksSignature: ReleaseYearAudit.tracksSignature(row.trackDifferences))
        check("a “keep Scroblytics” made on one artist's copy still settles the compilation", ReleaseYearAudit.isDecided(row, decisions: [copyKey: earlier]), "")

        let vaKey = TextNormalization.albumIdentityKey(artist: va, album: "Mixtape")
        check("(no Various Artists row yet)", ((try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.identityKey == vaKey }))) ?? []).isEmpty, "")
        let result = try ReleaseYearAuditActions.useAppleYear([row], context: context)
        let made = (try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.identityKey == vaKey })))?.first
        check("taking Music's year puts it on a new Various Artists row", result.applied == 1 && made?.releaseDateOverride == "2003" && made?.artist == nil, "applied \(result.applied), \(made?.releaseDateOverride ?? "no row")")
        check("…which the compilation's page then shows", ReleaseDateEngine.compilationPageDate(context: context, album: "Mixtape", compilations: index) == "2003", "")
        check("…and the artists' copies keep their own dates", ReleaseDateEngine.albumRow(context: context, artist: "Artist A", album: "Mixtape")?.releaseDateOverride == nil, "")
        let again = await ReleaseYearAuditStoreReader(modelContainer: container).load()
        check("the audit then shows the compilation with Music's year", again.albums.first { $0.artist == va }?.date == "2003" && again.albums.first { $0.artist == va }?.origin == .manual, "")
        let editRow = ReleaseDateEngine.albumRowForEditing(context: context, artist: va, album: "Other Mix")
        check("a date saved on a compilation page with no row makes one", editRow?.artist == nil && editRow?.title == "Other Mix", "")
        check("…while an artist's album without a row is not made up", ReleaseDateEngine.albumRowForEditing(context: context, artist: "Artist Z", album: "Nothing") == nil, "")
        context.rollback()
    }

    /// The listening profile card lists a compilation as one album under "Various Artists", with all its artists' plays and its own picture.
    private static func profileCard(_ check: (String, Bool, String) -> Void) {
        let start = Date(timeIntervalSince1970: 1_734_000_000)
        var plays: [ScrobbleSnapshot] = []
        func add(_ artist: String, _ album: String, _ count: Int) {
            for _ in 0..<count {
                plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: "Song \(plays.count)", imageURL: nil, playedAt: start.addingTimeInterval(Double(plays.count) * 600)))
            }
        }
        add("Artist A", "Mixtape", 3); add("Artist B", "Mixtape", 3); add("Artist C", "Mixtape", 3)
        add("Band B", "Album B", 5)
        var library = ListeningProfileEngine.Library()
        library.imageLookup = [ImageResolutionEngine.compilationAliasKey(album: "Mixtape"): "https://example.invalid/mixtape.jpg"]
        let range = DateRange(from: start, to: start.addingTimeInterval(86_400))
        var request = ListeningProfileEngine.Request(periodLabel: "Test", isAllTime: false, range: range)
        request.now = range.to
        let top = ListeningProfileEngine.build(plays: plays, request: request, library: library)?.topAlbums.first
        check("the profile card's top album is a compilation under Various Artists with every artist's plays",
              top?.artist == TextNormalization.variousArtistsLabel && top?.name == "Mixtape" && top?.plays == 9, "\(String(describing: top))")
        check("…with the compilation's own picture", top?.imageURL == "https://example.invalid/mixtape.jpg", "\(top?.imageURL ?? "nil")")
    }

    private static func rankTies(_ check: (String, Bool, String) -> Void) {
        let start = Date(timeIntervalSince1970: 1_733_000_000)
        var n = 0
        func play(_ artist: String, _ album: String) -> ScrobbleSnapshot {
            n += 1
            return ScrobbleSnapshot(artistName: artist, albumName: album, trackName: "Song \(n)", imageURL: nil, playedAt: start.addingTimeInterval(Double(n) * 600))
        }
        // The compilation is played first, by "Artist A"; "Band B"'s album has as many plays. "Band B" sorts after "Artist A" but before
        // "Various Artists", so the two rules order them differently.
        let plays = [play("Artist A", "Mixtape"), play("Artist B", "Mixtape"), play("Artist C", "Mixtape"),
                     play("Band B", "Album B"), play("Band B", "Album B"), play("Band B", "Album B")]
        let range = DateRange(from: start, to: start.addingTimeInterval(86_400))
        let chart = TopChartsEngine.fetchRankings(scrobbles: plays, entity: .album, range: range, includePeak: false)
        let order = chart.map { $0.artist ?? "" }
        check("a compilation tied on plays ranks under Various Artists in Top Charts", order == ["Band B", TextNormalization.variousArtistsLabel], "\(order)")
        let run = QueryRun(target: .album, asOf: start.addingTimeInterval(86_400), scrobbles: plays, allTimeScrobbles: plays, snapshots: QuerySnapshots())
        if let field = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("playRank"), target: .album) {
            let cells = run.cells(for: field, entities: run.universe.entities)
            let queryOrder = run.universe.entities.compactMap { e -> (String, Double)? in
                if case .value(.number(let r))? = cells[e.id] { return (e.id.artist, r) }
                return nil
            }.sorted { $0.1 < $1.1 }.map(\.0)
            check("…in the same place as Query's Play rank", queryOrder == order, "\(queryOrder)")
        } else {
            check("…in the same place as Query's Play rank", false, "no field")
        }
    }

    private static func playCounts(_ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        let start = Date(timeIntervalSince1970: 1_730_000_000)
        var plays: [ScrobbleSnapshot] = []
        // 4 artists × 30 plays of one compilation (two spellings), then 50 plays of one artist's own album, all within one month.
        for i in 0..<120 {
            plays.append(ScrobbleSnapshot(artistName: "Artist \(["A", "B", "C", "D"][i % 4])", albumName: i % 8 == 0 ? "mixtape" : "Mixtape",
                                          trackName: "Song \(i % 12)", imageURL: nil, playedAt: start.addingTimeInterval(Double(i) * 1_800)))
        }
        for i in 0..<50 {
            plays.append(ScrobbleSnapshot(artistName: "Artist A", albumName: "Solo Album", trackName: "Solo \(i % 5)", imageURL: nil,
                                          playedAt: start.addingTimeInterval(Double(120 + i) * 1_800)))
        }
        let ms = MilestonesEngine.fetch(scrobbles: plays, referenceDate: start.addingTimeInterval(200 * 1_800))
        let reached = ms.albums.achieved.filter { $0.name == "Mixtape" && $0.artist == va }
        check("Milestones counts a compilation's plays by every artist toward one album (100 plays reached)",
              reached.map(\.milestone) == [100] && reached.first?.current == 120, "\(ms.albums.achieved.map { "\($0.artist ?? "") \($0.name) \($0.current)" })")
        let split = (ms.albums.achieved.map { ($0.artist ?? "", $0.name) } + ms.albums.upcoming.map { ($0.artist ?? "", $0.name) })
            .filter { !TextNormalization.isCompilationArtist($0.0) && TextNormalization.normalizeAlbumName($0.1) == "mixtape" }
        check("…and lists no artist's share of it on its own", split.isEmpty, "\(split)")
        let solo = ms.albums.upcoming.first { $0.name == "Solo Album" }
        check("an artist's own album still counts on its own", solo?.artist == "Artist A" && solo?.current == 50, "\(String(describing: solo))")
        let stats = MilestonesEngine.entityStats(scrobbles: plays, referenceDate: start.addingTimeInterval(200 * 1_800), compilations: QueryCompilationIndex.build(plays))
        check("Query's milestone fields find the compilation's row", stats.albums.contains { $0.artist == va && $0.name == "Mixtape" && $0.stats.count == 120 }, "")

        let range = DateRange(from: start.addingTimeInterval(-60), to: start.addingTimeInterval(200 * 1_800))
        let totals = OverviewTotalsEngine.fetch(scrobbles: plays, range: range, compareRange: range)
        check("the Overview counts a compilation as one album", totals.albums == 2 && totals.compare?.albums == 2, "\(totals.albums) \(String(describing: totals.compare?.albums))")
        check("…and its top album is the compilation, with every artist's plays", totals.topAlbum?.artist == va && totals.topAlbum?.name == "Mixtape" && totals.topAlbum?.playcount == 120,
              "\(String(describing: totals.topAlbum.map { "\($0.artist ?? "") \($0.name) \($0.playcount)" }))")

        let timeline = TimelineEngine.fetch(scrobbles: plays, metric: .scrobbles)
        let month = timeline.months.first?.top.album
        check("the Timeline's top album is the compilation, under Various Artists", month?.artist == va && month?.name == "Mixtape" && month?.playcount == 120,
              "\(String(describing: month.map { "\($0.artist ?? "") \($0.name) \($0.playcount)" }))")
        let weekTops = timeline.months.flatMap(\.weeks).compactMap(\.top.album)
        check("…and no week's top album is one artist's share of it",
              weekTops.allSatisfy { TextNormalization.isCompilationArtist($0.artist ?? "") || TextNormalization.normalizeAlbumName($0.name) != "mixtape" }, "\(weekTops.map { $0.artist ?? "" })")
    }

    private static func releaseDatesFromVariousArtists(plays: [ScrobbleSnapshot], index: QueryCompilationIndex, _ check: (String, Bool, String) -> Void) {
        let va = TextNormalization.variousArtistsLabel
        let asOf = plays.last?.playedAt ?? Date()
        func info(_ artist: String, override: String? = nil, detected: String? = nil, resolved: Bool = true) -> (String, ReleaseDateEngine.Snapshot.AlbumInfo) {
            let artistKey = TextNormalization.isCompilationArtist(artist) ? "" : TextNormalization.artistIdentityKey(artist)
            return (TextNormalization.albumIdentityKey(artist: artist, album: "Mixtape"), .init(artistKey: artistKey, override: override, detected: detected, resolved: resolved))
        }
        func snapshot(_ rows: [(String, ReleaseDateEngine.Snapshot.AlbumInfo)]) -> ReleaseDateEngine.Snapshot {
            var s = ReleaseDateEngine.Snapshot()
            for (key, row) in rows { s.albumsByIdentityKey[key] = row; s.albumsByNormalizedTitle["mixtape", default: []].append(row) }
            return s
        }
        func years(_ releases: ReleaseDateEngine.Snapshot) -> (album: QueryCell?, track: QueryCell?) {
            var snaps = QuerySnapshots()
            snaps.releaseDates = releases
            guard let albumYear = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("releaseYear"), target: .album),
                  let trackYear = try? QueryFieldRegistry.standard.resolve(QueryFieldRef("releaseYear"), target: .track) else { return (nil, nil) }
            let albums = QueryRun(target: .album, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
            let tracks = QueryRun(target: .track, asOf: asOf, scrobbles: plays, allTimeScrobbles: plays, snapshots: snaps)
            let row = albums.universe.entities.first { $0.artist == va && $0.name == "Mixtape" }
            let song = tracks.universe.entities.first { $0.name == "Song B" }
            return (row.flatMap { albums.cells(for: albumYear, entities: [$0])[$0.id] }, song.flatMap { tracks.cells(for: trackYear, entities: [$0])[$0.id] })
        }

        // The case found on real data: the person's date on the Various Artists row, the artists' own copies looked up with nothing found.
        let edited = snapshot([info(va, override: "1999", detected: "1999-05-31"), info("Artist A"), info("Artist B"), info("Artist C")])
        let found = years(edited)
        check("a date set on a compilation's page is its album row's date", found.album == .value(.number(1999)), "\(String(describing: found.album))")
        check("…and its tracks' date", found.track == .value(.number(1999)), "\(String(describing: found.track))")
        check("…and a play's album date", edited.albumResolution(artist: "Artist C", album: "mixtape", compilations: index) == .date("1999"), "")

        let both = snapshot([info(va, detected: "1999-05-31"), info("Artist B", override: "2002")])
        check("a person's date on an artist's copy comes before the compilation's looked-up date", both.compilationResolution(row: "Mixtape", members: [("Artist A", "Mixtape"), ("Artist B", "Mixtape")]) == .date("2002"), "")
        let looked = snapshot([info(va, detected: "1999-05-31"), info("Artist A"), info("Artist B"), info("Artist C")])
        check("the compilation's own lookup counts when no artist's copy has a date", years(looked).album == .value(.number(1999)), "")
        let noPage = snapshot([info("Artist A"), info("Artist B"), info("Artist C")])
        check("with no Various Artists row and nothing found, the date is unknown, not still being looked up",
              noPage.compilationResolution(row: "Mixtape", members: [("Artist A", "Mixtape"), ("Artist B", "Mixtape"), ("Artist C", "Mixtape")]) == .unknown, "")
        let waiting = snapshot([info(va, override: nil, detected: nil, resolved: false), info("Artist A"), info("Artist B", resolved: false)])
        check("while an artist's copy is still being looked up it is pending",
              waiting.compilationResolution(row: "Mixtape", members: [("Artist A", "Mixtape"), ("Artist B", "Mixtape")]) == .pending, "")
        check("an album that isn't a compilation keeps its artist's own date", edited.albumResolution(artist: "Artist A", album: "Album X", compilations: index) == .pending
              && snapshot([info(va, override: "1999")]).trackResolution(artist: "Artist A", track: "Song X", primaryAlbum: "Album X", compilations: index) == .pending, "")
    }

    @MainActor private static func dump(container: ModelContainer) async {
        await Compilations.refreshMusic()
        let book = Compilations.current
        print("COMPILATION_DUMP music albums=\(book.music.values.reduce(0) { $0 + $1.count }) compilations=\(book.music.values.flatMap { $0 }.filter(\.isCompilation).count) choices=\(book.choices.count)")
        guard let plays = try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) else { print("no plays"); return }
        var counted: [String: Int] = [:]
        for play in plays where !play.albumName.isEmpty { counted["\(play.artistName)\u{1F}\(play.albumName)", default: 0] += 1 }
        let triples = counted.map { key, n -> (artist: String, album: String, plays: Int) in
            let parts = key.split(separator: "\u{1F}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            return (parts[0], parts[1], n)
        }
        let now = TextNormalization.detectAlbumMerges(counted: triples, book: book)
        let before = TextNormalization.detectAlbumMerges(counted: triples, book: CompilationBook())
        var byNorm: [String: (plays: Int, artists: Set<String>)] = [:]
        for t in triples {
            let n = TextNormalization.normalizeAlbumName(t.album)
            byNorm[n, default: (0, [])].plays += t.plays
            byNorm[n, default: (0, [])].artists.insert(t.artist)
        }
        func list(_ merges: [String: TextNormalization.AlbumMergeDecision]) -> [String] { merges.filter { $0.value == .compilation }.map(\.key).sorted() }
        let nowList = list(now), beforeList = list(before)
        print("COMPILATIONS now=\(nowList.count) plays=\(nowList.reduce(0) { $0 + (byNorm[$1]?.plays ?? 0) }) before=\(beforeList.count) plays=\(beforeList.reduce(0) { $0 + (byNorm[$1]?.plays ?? 0) })")
        for n in nowList.sorted(by: { (byNorm[$0]?.plays ?? 0) > (byNorm[$1]?.plays ?? 0) }) {
            let tag = beforeList.contains(n) ? "" : " NEW"
            print("  COMP\t\(n)\t\(byNorm[n]?.plays ?? 0)\t\(byNorm[n]?.artists.count ?? 0)\(tag)")
        }
        for n in beforeList where !nowList.contains(n) { print("  DROPPED\t\(n)\t\(byNorm[n]?.plays ?? 0)") }
        print("TOTAL plays=\(plays.count) withAlbum=\(triples.reduce(0) { $0 + $1.plays })")

        // Album turnover: every play with an album lands in exactly one group, each compilation is one group under Various Artists,
        // no artist keeps a share of one, and the album page builds the same group from the album's plays alone.
        let va = TextNormalization.variousArtistsLabel
        let groups = AlbumTurnoverEngine.filedGroups(plays, book: book)
        let vaGroups = groups.filter { $0.artist == va }
        let leftovers = groups.filter { $0.artist != va && nowList.contains(TextNormalization.normalizeAlbumName($0.displayName)) }
        var pageMismatches = 0
        for group in vaGroups {
            let page = AlbumTurnoverEngine.compilationGroups(album: group.displayName, in: plays)
            if AlbumTurnoverEngine.findAlbumGroup(page, album: group.displayName)?.scrobbles.count != group.scrobbles.count {
                pageMismatches += 1
                print("  PAGE_MISMATCH\t\(group.displayName)\t\(group.scrobbles.count)")
            }
        }
        let unfiledPlays = AlbumTurnoverEngine.buildGroupsByArtist(scrobbles: plays).values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.scrobbles.count } }
        print("TURNOVER groups=\(groups.count) groupedPlays=\(groups.reduce(0) { $0 + $1.scrobbles.count }) unfiledGroupedPlays=\(unfiledPlays) vaGroups=\(vaGroups.count) vaPlays=\(vaGroups.reduce(0) { $0 + $1.scrobbles.count }) contributorLeftovers=\(leftovers.count) pageMismatches=\(pageMismatches)")
        for group in vaGroups.sorted(by: { $0.scrobbles.count > $1.scrobbles.count }) {
            print("  VA\t\(group.displayName)\t\(group.scrobbles.count)\t\(Set(group.scrobbles.map(\.artistName)).count)")
            let names = Set(group.variants.map(TextNormalization.normalizeAlbumName))
            if names.count > 1 { print("    NAMES\t\(names.sorted().joined(separator: " | "))") }
        }

        // The Various Artists page (all time) against Top Charts' rows, and every contributor's "Appears on" against the page.
        let allTime = DateRange(from: .distantPast, to: Date())
        let context = ModelContext(container)
        guard let ranked = try? await TopChartsEngine.fetchRankings(container: container, durationContext: context, entity: .album, range: allTime,
                                                                    limit: Int.max, includePeak: false),
              let display = try? await ScrobbleHistoryCache.shared.displaySnapshots(container: container),
              let library = try? await LibraryCompilations.shared.names(container: container) else { print("VAPAGE failed to load"); return }
        let vaRows = ranked.filter { TextNormalization.isCompilationArtist($0.artist ?? "") }
        let pageNames = Set(vaRows.map { TextNormalization.normalizeAlbumName($0.name) })
        let summary = VariousArtistsEngine.summary(plays: display, range: allTime, compilations: pageNames)
        var rowMismatches = 0
        for row in vaRows {
            let mine = summary.artistsByAlbum[TextNormalization.normalizeAlbumName(row.name)]?.reduce(0) { $0 + $1.plays } ?? 0
            if mine != row.playcount { rowMismatches += 1; print("  VAPAGE_ROW_MISMATCH\t\(row.name)\t\(row.playcount)\t\(mine)") }
        }
        print("VAPAGE rows=\(vaRows.count) chartPlays=\(vaRows.reduce(0) { $0 + $1.playcount }) pagePlays=\(summary.plays) artists=\(summary.contributors.count) rowMismatches=\(rowMismatches) libraryCompilations=\(library.count) sameAsPage=\(library == pageNames)")
        var appearsMismatches = 0, leftInOwn = 0, appearsRows = 0
        for contributor in summary.contributors {
            guard let rows = try? await TopChartsEngine.fetchScopedRankings(container: container, durationContext: context, entity: .album, artist: contributor.name,
                                                                           range: allTime, compareRange: nil, metric: .scrobbles) else { continue }
            let split = VariousArtistsEngine.splitAppearsOn(rows, compilations: library)
            appearsRows += split.appearsOn.count
            leftInOwn += split.own.filter { library.contains(TextNormalization.normalizeAlbumName($0.name)) }.count
            let shown = split.appearsOn.reduce(0) { $0 + $1.playcount }
            if shown != contributor.plays {
                appearsMismatches += 1
                print("  APPEARS_MISMATCH\t\(contributor.name)\t\(contributor.plays)\t\(shown)")
            }
        }
        // Query's album rows (all time, the plays Query reads) against the Top Charts rows above.
        if let canonical = try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) {
            let run = QueryRun(target: .album, asOf: Date(), scrobbles: canonical, allTimeScrobbles: canonical, snapshots: .empty)
            let aggregates = run.universe.aggregates
            var vaByNorm: [String: Int] = [:]
            var contributorRows = 0
            for (id, aggregate) in aggregates {
                let norm = TextNormalization.normalizeAlbumName(id.name)
                if TextNormalization.isCompilationArtist(id.artist) { vaByNorm[norm, default: 0] += aggregate.plays }
                else if library.contains(norm) { contributorRows += 1 }
            }
            var queryMismatches = 0
            for row in vaRows where vaByNorm[TextNormalization.normalizeAlbumName(row.name)] != row.playcount {
                queryMismatches += 1
                print("  QUERY_MISMATCH\t\(row.name)\t\(row.playcount)\t\(vaByNorm[TextNormalization.normalizeAlbumName(row.name)] ?? 0)")
            }
            let vaRowsByNorm = Dictionary(grouping: aggregates.keys.filter { TextNormalization.isCompilationArtist($0.artist) }) { TextNormalization.normalizeAlbumName($0.name) }
            let search = GlobalSearchEngine.makeCandidates(scrobbles: canonical, imageLookup: [:])
            let searchVA = search.albums.filter { TextNormalization.isCompilationArtist($0.subtitle ?? "") }
            let searchLeft = search.albums.filter { !TextNormalization.isCompilationArtist($0.subtitle ?? "") && library.contains(TextNormalization.normalizeAlbumName($0.title)) }.count
            print("SEARCH vaAlbums=\(searchVA.count) vaPlays=\(searchVA.reduce(0) { $0 + $1.playCount }) contributorAlbumsLeft=\(searchLeft) totalAlbumPlays=\(search.albums.reduce(0) { $0 + $1.playCount })")
            print("QUERY oneRowPerCompilation=\(vaRowsByNorm.values.allSatisfy { $0.count == 1 }) albumRows=\(aggregates.count) vaRows=\(aggregates.keys.filter { TextNormalization.isCompilationArtist($0.artist) }.count) vaAlbums=\(vaByNorm.count) vaPlays=\(vaByNorm.values.reduce(0, +)) totalPlays=\(aggregates.values.reduce(0) { $0 + $1.plays }) contributorRowsLeft=\(contributorRows) mismatches=\(queryMismatches)")
        }
        print("APPEARSON artists=\(summary.contributors.count) rows=\(appearsRows) mismatches=\(appearsMismatches) compilationsLeftInOwn=\(leftInOwn)")
    }
}
#endif
