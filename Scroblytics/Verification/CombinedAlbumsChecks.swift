#if DEBUG
import Foundation
import SwiftData

/// `SCROBLYTICS_COMBINED_CHECK=1`: which album names Combined Albums lists, and that each choice does what it says and can be put back.
/// Made-up names, on an empty scratch database.
enum CombinedAlbumsChecks {
    /// `SCROBLYTICS_COMBINED_REAL=1` (with `SCROBLYTICS_STORE_PATH` on a COPY of a real library and `SCROBLYTICS_OFFLINE=1`): prints what the
    /// tool lists, tab separated, to compare with an independent count. The output holds the library's own names: never save it in the project.
    @MainActor
    static func runRealIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_COMBINED_REAL"] != nil else { return }
        HeadlessTask.run("combined-real") {
            let started = Date()
            let found = try await CombinedAlbums.load(container: container)
            for album in found {
                for name in album.names { print(["ROW", album.artist, album.isKept ? "kept" : "combined", album.reason.rawValue, name.title, String(name.plays), String(name.songs)].joined(separator: "\t")) }
            }
            print("TOTAL albums \(found.count) kept \(found.count { $0.isKept }) seconds \(String(format: "%.1f", Date().timeIntervalSince(started)))")
            exit(0)
        }
    }

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_COMBINED_CHECK"] != nil else { return }
        HeadlessTask.run("combined") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            let start = Date(timeIntervalSince1970: 1_600_000_000)
            var clock = 0.0
            func plays(_ album: String, _ songs: [String], artist: String = "Artist A") -> [ScrobbleSnapshot] {
                songs.map { clock += 300; return ScrobbleSnapshot(artistName: artist, albumName: album, trackName: $0, imageURL: nil, playedAt: start.addingTimeInterval(clock)) }
            }
            let history = plays("Harbour Lights", ["One", "Two", "One"]) + plays("Harbour Lights (Deluxe Edition)", ["One", "Extra"]) + plays("harbour lights", ["Three"])
                + plays("Lantern Songs, Vol. 1: Winter", ["One"], artist: "Artist B") + plays("Lantern Songs, Vol. 2: Winter", ["Two", "Three"], artist: "Artist B")
                + plays("The Rivers & The Hills", ["One"], artist: "Artist C") + plays("The Hills & The Rivers", ["Two"], artist: "Artist C")
                + plays("Open Water", ["One"], artist: "Artist D") + plays("OPEN WATER", ["Two"], artist: "Artist D")
                + plays("Harbour Lights (Deluxe Edition)", ["One"], artist: "Artist E")
            func find(_ separate: Set<String> = [], _ reviewed: Set<String> = [], more: [ScrobbleSnapshot] = []) -> [String: CombinedAlbums.Album] {
                Dictionary(uniqueKeysWithValues: CombinedAlbums.find(groups: AlbumTurnoverEngine.filedGroups(history + more, separateEditions: separate), reviewed: reviewed).map { ($0.artist, $0) })
            }
            let first = find()
            check("only albums with two or more names are listed; capitals alone, swapped words and one name are not", Set(first.keys) == ["Artist A", "Artist B"], "\(first.keys)")
            let a = first["Artist A"], b = first["Artist B"]
            check("each name has its own plays and songs, most played first, and spellings that differ in capitals are one name",
                  a?.names.map(\.title) == ["Harbour Lights", "Harbour Lights (Deluxe Edition)"] && a?.names.map(\.plays) == [4, 2] && a?.names.map(\.songs) == [3, 2] && a?.plays == 6, "\(a?.names ?? [])")
            check("names that match once edition words are left out are editions; names that only look alike are marked", a?.reason == .editions && b?.reason == .similar)
            check("the album count agrees with the group turnover is counted by", a?.id == AlbumTurnoverEngine.filedGroups(history).first { $0.artist == "Artist A" }.map { AlbumTurnoverEngine.groupKey(for: $0) })

            let deluxe = TextNormalization.editionIdentityKey(artist: "Artist A", album: "Harbour Lights (Deluxe Edition)")
            check("a name counted on its own leaves the list", find([deluxe])["Artist A"] == nil)
            check("an album whose other names were reviewed is kept merged", find([], [deluxe])["Artist A"]?.isKept == true && a?.isKept == false)
            check("a name that joins a kept album later puts it back for review", find([], [deluxe], more: plays("Harbour Lights (Anniversary Edition)", ["One"]))["Artist A"]?.isKept == false)

            typealias Options = CombinedAlbumsView.Options
            @MainActor func artists(_ options: Options) -> [String] { CombinedAlbumsView.shown(Array(first.values), options: options).map(\.artist) }
            check("similar names come first, and the sorts and filters do as they say",
                  artists(Options()) == ["Artist B", "Artist A"] && artists(Options(sort: .mostPlayed)) == ["Artist A", "Artist B"] && artists(Options(sort: .artist)) == ["Artist A", "Artist B"]
                  && artists(Options(reason: .editions)) == ["Artist A"] && artists(Options(listing: .kept)).isEmpty)

            // The choices, saved and put back.
            let context = ModelContext(container)
            func saved() -> [String: Bool] {
                Dictionary(uniqueKeysWithValues: ((try? ModelContext(container).fetch(FetchDescriptor<AlbumEditionMatch>())) ?? []).map { ($0.title, $0.countsSeparately) })
            }
            let names = ["Harbour Lights": false, "Harbour Lights (Deluxe Edition)": false]
            try AlbumMatchFixEngine.setReviewed(context: context, artist: "Artist A", albums: names.mapValues { _ in true })
            check("Keep Merged marks every name and separates none", saved() == names, "\(saved())")
            check("…which the Merged Editions finder also respects", AlbumTurnoverEngine.loadSnapshot(context: ModelContext(container)).reviewedEditions.contains(deluxe))
            try AlbumMatchFixEngine.separateEdition(context: context, artist: "Artist A", album: "Harbour Lights (Deluxe Edition)")
            check("Count Separately is the choice Fix Album Match makes", saved()["Harbour Lights (Deluxe Edition)"] == true && AlbumTurnoverEngine.loadSnapshot(context: ModelContext(container)).separateEditions == [deluxe])
            try AlbumMatchFixEngine.setReviewed(context: context, artist: "Artist A", albums: ["Harbour Lights (Deluxe Edition)": true])
            check("undoing it puts a reviewed name back as reviewed", saved() == names)
            try AlbumMatchFixEngine.setReviewed(context: context, artist: "Artist A", albums: names)
            check("Review Again leaves nothing behind", saved().isEmpty)
            HeadlessTask.finish(failures)
        }
    }
}
#endif
