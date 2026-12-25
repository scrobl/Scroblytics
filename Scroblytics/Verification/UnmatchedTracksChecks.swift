#if DEBUG
import Foundation
import SwiftData

/// `SCROBLYTICS_UNMATCHED_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): Unmatched Tracks on made-up plays: what is listed and
/// why, that decisions act only where they should, and that a backup carries them.
enum UnmatchedTracksChecks {
    /// `SCROBLYTICS_UNMATCHED_REAL=1` (with `SCROBLYTICS_STORE_PATH` on a COPY of a real library and `SCROBLYTICS_OFFLINE=1`): prints what the
    /// tool lists, tab separated, to compare with an independent count. The output holds the library's own names: never save it in the project.
    @MainActor
    static func runRealIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_UNMATCHED_REAL"] != nil else { return }
        HeadlessTask.run("unmatched-real") {
            let started = Date()
            let found = try await UnmatchedTracks.load(container: container)
            for album in found.albums {
                for track in album.tracks {
                    print(["ROW", album.artist, album.name, track.title, String(track.plays), track.cause.rawValue, track.similar ?? "", track.musicTitle ?? "", album.sharedWords ?? ""].joined(separator: "\t"))
                }
            }
            print("TOTAL songs \(found.trackCount) albums \(found.albums.count) judged \(found.judged) waiting \(found.waiting) without \(found.withoutTracklist) music \(found.musicRead) seconds \(String(format: "%.1f", Date().timeIntervalSince(started)))")
            exit(0)
        }
    }

    /// `SCROBLYTICS_UNMATCHED_DECIDE="Artist|Album|Played title|Tracklist title"` (on a COPY of a real library): saves that "same song" decision
    /// in the copy and quits, so a later turnover dump shows what it changes.
    @MainActor
    static func runDecideIfRequested(container: ModelContainer) {
        guard let spec = ProcessInfo.processInfo.environment["SCROBLYTICS_UNMATCHED_DECIDE"], ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] != nil else { return }
        let parts = spec.components(separatedBy: "|")
        HeadlessTask.run("unmatched-decide") {
            guard parts.count == 4 else { print("needs four parts"); exit(1) }
            try AlbumTrackDecisions.save(AlbumTrackDecisionSnapshot(artist: parts[0], album: parts[1], separateEdition: false, playedTitle: parts[2],
                                                                    tracklistTitle: parts[3], verdict: .sameSong), container: container)
            print("decided")
            exit(0)
        }
    }

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_UNMATCHED_CHECK"] != nil else { return }
        HeadlessTask.run("unmatched") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            typealias Cause = UnmatchedTracks.Cause

            // What two titles have to do with each other.
            func cause(_ a: String, _ b: String) -> Cause? { UnmatchedTracks.compare(a, b)?.cause }
            for (a, b, expected) in [
                ("Harbuor Lights", "Harbour Lights", Cause.spelling), ("Sleeplessnes", "Sleeplessness", .spelling), ("Dont Wait", "Don’t Wait", .spelling),
                ("Study for Strings, No. 3", "Study for Strings #3", .numbering), ("Riverbed, Pt. I", "Riverbed Part 1", .numbering), ("Riverbed Part Two", "Riverbed, Pt. II", .numbering),
                ("Harbour Lights (B-side)", "Harbour Lights", .extraWords), ("The Lantern", "Lantern", .extraWords), ("Lanterns", "Lanterns - Radio Session 1990", .extraWords),
                ("No One Tells You Why", "No One Ever Tells You Why", .extraWords),
            ] as [(String, String, Cause)] {
                check("“\(a)” and “\(b)”: \(expected.rawValue)", cause(a, b) == expected && cause(b, a) == expected, "\(String(describing: cause(a, b))) \(String(describing: cause(b, a)))")
            }
            for (a, b) in [("Riverbed Part 1", "Riverbed Part 2"), ("Lighthouse", "Lighthouse II"), ("Riverbed", "Riverbed, Pt. 2"), ("Song", "Song for Winter"), ("Winter (Lanterns mix)", "Lanterns"), ("Rain", "Pain"), ("Harbour Lights", "Winter Garden")] {
                check("“\(a)” and “\(b)” are not taken for one song", cause(a, b) == nil && cause(b, a) == nil, "\(String(describing: cause(a, b)))")
            }
            let pieces = UnmatchedTracks.pieces(of: "Harbuor", comparedWith: "harbour")
            check("the marked pieces join up to the title", pieces.map(\.text).joined() == "Harbuor" && pieces.contains { $0.differs } && !pieces[0].differs)

            // What the tool lists.
            let start = Date(timeIntervalSince1970: 1_600_000_000)
            var clock = 0.0
            func plays(_ track: String, _ count: Int, album: String = "Album One", artist: String = "Artist A") -> [ScrobbleSnapshot] {
                (0..<count).map { _ in clock += 300; return ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(clock)) }
            }
            let list = ["Harbour Lights", "Study #3", "Lanterns", "Winter Garden", "Quiet Hours", "Open Water"]
            var turnover = AlbumTurnoverEngine.Snapshot()
            func give(_ album: String, _ tracks: [String]?, artist: String = "Artist A") {
                turnover.tracklists[AlbumTurnoverEngine.tracklistCacheKey(artist: artist, album: album)] = tracks.map { .found(AlbumTracklist(album: album, artist: artist, tracks: $0)) } ?? .noMatch
            }
            give("Album One", list)
            give("Album Three", nil, artist: "Artist B")
            let history = plays("Harbuor Lights", 5) + plays("Study, No. 3", 2) + plays("Lanterns", 3) + plays("Winter Garden", 1) + plays("Quiet Hours (2011 Remaster)", 4)
                + plays("Open Water", 1) + plays("Hidden Extra", 7)
                + plays("Song one", 2, album: "Second Record") + plays("Song two", 2, album: "Album Three", artist: "Artist B")
            func find(_ book: AlbumTrackDecisionBook = AlbumTrackDecisionBook(), music: [AppleMusicDetailRow]? = nil, plays: [ScrobbleSnapshot]? = nil) -> UnmatchedTracks.Result {
                UnmatchedTracks.find(groups: AlbumTurnoverEngine.filedGroups((plays ?? history).sorted { $0.playedAt < $1.playedAt }), turnover: turnover, decisions: book, music: music)
            }
            let plain = find()
            check("three songs are off the list, most played first, one with nothing similar included",
                  plain.albums.flatMap(\.tracks).map(\.title) == ["Hidden Extra", "Harbuor Lights", "Study, No. 3"], "\(plain.albums.flatMap(\.tracks).map(\.title))")
            check("each has its cause and likely title", plain.albums.flatMap(\.tracks).map(\.cause) == [.nothingSimilar, .spelling, .numbering]
                  && plain.albums.flatMap(\.tracks).map(\.similar) == [nil, "Harbour Lights", "Study #3"])
            check("plays are counted", plain.albums.flatMap(\.tracks).map(\.plays) == [7, 5, 2])
            check("an album not looked up and one with no tracklist are counted as not judged", plain.judged == 1 && plain.waiting == 1 && plain.withoutTracklist == 1,
                  "\(plain.judged) \(plain.waiting) \(plain.withoutTracklist)")
            check("no Music read: nothing is claimed about Music", !plain.musicRead && plain.albums[0].tracks.allSatisfy { $0.musicTitle == nil })
            func row(_ title: String) -> AppleMusicDetailRow { AppleMusicDetailRow(artist: "Artist A", title: title, album: "Album One", albumArtist: "Artist A", genre: "", bpm: 0, dateAdded: nil) }
            let withMusic = find(music: [row("Harbour Lights"), row("Hidden Extra")]).albums[0].tracks
            check("Music’s own title is shown, or that it isn’t there", withMusic.map(\.musicTitle) == ["Hidden Extra", "Harbour Lights", nil], "\(withMusic.map(\.musicTitle))")

            // The same extra words on several songs.
            give("Fourth Record", ["Alpha Street - Radio Session", "Beta Street - Radio Session", "Gamma Street - Radio Session", "Delta Street"])
            turnover.resolutions[TextNormalization.albumIdentityKey(artist: "Artist A", album: "Fourth Record")] = .canonical(canonicalArtist: "Artist A", canonicalAlbum: "Fourth Record")
            let shared = find(plays: plays("Alpha Street", 1, album: "Fourth Record") + plays("Beta Street", 1, album: "Fourth Record") + plays("Delta Street", 1, album: "Fourth Record"))
            check("the same words missing from two songs point at the tracklist", shared.albums.first?.sharedWords == "radio session", "\(shared.albums.first?.sharedWords ?? "none")")
            check("one song alone doesn’t", plain.albums[0].sharedWords == nil)

            check("a title found whole in another beats one with similar letters", shared.albums.first?.tracks.first { $0.title == "Beta Street" }?.similar == "Beta Street - Radio Session")

            // Decisions.
            func decision(_ title: String, _ other: String?, _ verdict: AlbumTrackVerdict, album: String = "Album One") -> AlbumTrackDecisionSnapshot {
                AlbumTrackDecisionSnapshot(artist: "Artist A", album: album, separateEdition: false, playedTitle: title, tracklistTitle: other, verdict: verdict)
            }
            let same = decision("Harbuor Lights", "Harbour Lights", .sameSong), not = decision("Hidden Extra", nil, .notOnAlbum)
            check("decided songs leave the list", find(AlbumTrackDecisionBook([same, not])).albums.flatMap(\.tracks).map(\.title) == ["Study, No. 3"])
            check("a decision made under an edition name covers the album", find(AlbumTrackDecisionBook([decision("Hidden Extra", nil, .notOnAlbum, album: "Album One (Deluxe Edition)")])).trackCount == 2)
            check("a decision on another album doesn’t", find(AlbumTrackDecisionBook([decision("Hidden Extra", nil, .notOnAlbum, album: "Second Record")])).trackCount == 3)
            check("“same song” as something no longer on the tracklist is listed again", find(AlbumTrackDecisionBook([decision("Harbuor Lights", "Gone From The List", .sameSong)])).trackCount == 3)

            // What "same song" does to a listen-through.
            let before = AlbumTrackDecisions.all(context: ModelContext(container))
            defer { AlbumTrackDecisions.install(before) }
            func turned(_ book: [AlbumTrackDecisionSnapshot]) -> AlbumTurnoverEngine.AlbumTurnover? {
                AlbumTrackDecisions.install(book)
                let group = AlbumTurnoverEngine.filedGroups(history.sorted { $0.playedAt < $1.playedAt }).first { $0.displayName == "Album One" }!
                if case .value(let value) = turnover.lookup(for: group) { return value }
                return nil
            }
            let studySame = decision("Study, No. 3", "Study #3", .sameSong)
            let without = turned([]), withBoth = turned([same, studySame])
            check("without decisions the album is never heard in full", without?.cyclesCompleted == 0 && without?.inProgressHeard == 4, "\(String(describing: without?.cyclesCompleted)) \(String(describing: without?.inProgressHeard))")
            check("with both songs settled it was heard once", withBoth?.cyclesCompleted == 1, "\(String(describing: withBoth?.cyclesCompleted))")
            check("“not on this album” changes no count", turned([not])?.inProgressHeard == without?.inProgressHeard)
            check("a leftover decision can’t spoil a title that is on the list", turned([decision("Lanterns", "Winter Garden", .sameSong)])?.inProgressHeard == without?.inProgressHeard)

            // The album page.
            func entry(_ name: String, _ rank: Int) -> TopChartEntry {
                TopChartEntry(rank: rank, name: name, artist: "Artist A", album: "Album One", playcount: 10 - rank, timeListenedSeconds: nil, imageURL: nil,
                              hasCompareRange: false, previousRank: nil, peakRank: rank, lastPlayedAt: start, loved: false, releaseDateResolution: .unknown)
            }
            let listed = list.map { AlbumTrackRows.ListedTrack(title: $0, heardThisCycle: nil) }
            let entries = [entry("Harbuor Lights", 1), entry("Lanterns", 2)]
            let merged = AlbumTrackRows.merge(tracklist: listed, entries: entries, sameSongs: AlbumTrackDecisionBook([same]).byAlbum.values.first!.compactMapValues(\.tracklistTitle))
            check("the album page puts the plays on the tracklist’s row", merged.count == list.count && merged[0].entry?.name == "Harbuor Lights", "\(merged.map(\.title))")
            check("and lists them apart without the decision", AlbumTrackRows.merge(tracklist: listed, entries: entries).count == list.count + 1)

            // Saving, undoing and backups.
            try AlbumTrackDecisions.save(same, container: container)
            try AlbumTrackDecisions.save(not, container: container)
            try AlbumTrackDecisions.save(decision("harbuor lights", nil, .notOnAlbum), container: container)
            var saved = AlbumTrackDecisions.all(context: ModelContext(container))
            check("deciding again replaces the decision", saved.count == 2 && saved.first { $0.key == same.key }?.verdict == .notOnAlbum, "\(saved.map(\.playedTitle))")
            check("the book in use follows", AlbumTrackDecisions.current.byAlbum.values.first?.count == 2)
            try AlbumTrackDecisions.save(same, container: container)
            let context = ModelContext(container)
            let archive = try NativeBackupEngine.inspect(document: try NativeBackupEngine.makeDocument(context: context)).0
            check("a backup carries both", archive.albumTrackDecisions?.count == 2)
            try AlbumTrackDecisions.undo(not.key, container: container)
            saved = AlbumTrackDecisions.all(context: ModelContext(container))
            check("undo removes just that one", saved.map(\.key) == [same.key])
            let restoring = ModelContext(container)
            try NativeBackupEngine.restoreAlbumTrackDecisions(nil, context: restoring)
            check("an older backup leaves the decisions alone", AlbumTrackDecisions.all(context: restoring).count == 1)
            try NativeBackupEngine.restoreAlbumTrackDecisions(archive.albumTrackDecisions, context: restoring)
            let back = AlbumTrackDecisions.all(context: restoring)
            check("a restore brings them back as they were", Set(back.map(\.key)) == [same.key, not.key] && back.first { $0.key == same.key }?.tracklistTitle == "Harbour Lights")

            check("few songs are checked one by one, many by album", UnmatchedTracksView.targets(plain.albums[0]).allSatisfy { $0.track != nil } && UnmatchedTracksView.targets(plain.albums[0]).count == 3)
            check("the outcome of a check is said plainly", UnmatchedTracksView.outcome(before: 3, after: 1, changed: true, complete: true) == "2 fixed, 1 still not on the tracklist."
                  && UnmatchedTracksView.outcome(before: 3, after: 3, changed: false, complete: true) == "Nothing has changed on Last.fm.")
            check("the page says it is loading until its first read is done, and never that there is nothing to review",
                  UnmatchedTracksView.phase(hasLoaded: false, isLoading: true) == .loading && UnmatchedTracksView.phase(hasLoaded: false, isLoading: false) == .failed
                  && UnmatchedTracksView.phase(hasLoaded: true, isLoading: true) == .ready && UnmatchedTracksView.phase(hasLoaded: true, isLoading: false) == .ready)
            check("a later read says the list is updating, and the first one doesn't", UnmatchedTracksView.isUpdating(hasLoaded: true, isLoading: true)
                  && !UnmatchedTracksView.isUpdating(hasLoaded: false, isLoading: true) && !UnmatchedTracksView.isUpdating(hasLoaded: true, isLoading: false))
            HeadlessTask.finish(failures)
        }
    }
}
#endif
