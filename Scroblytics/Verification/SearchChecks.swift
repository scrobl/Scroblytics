import Foundation
import SwiftData

#if DEBUG
/// `SCROBLYTICS_SEARCH_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): Search over made-up plays, with the answers worked
/// out by hand: matching (capitalization, and accents only when typed), ordering, how many rows each kind shows, the totals behind
/// "Show all", searching one kind, agreement with a plain loop over every title, and the kept list (also after a song is renamed). Sends nothing.
enum SearchChecks {
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_SEARCH_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
                print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail())]")")
                if !ok { failures += 1 }
            }

            // Made-up plays: "Song N" by Artist A, N + 1 plays each, so a higher number is played more.
            var plays: [ScrobbleSnapshot] = []
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            func play(_ artist: String, _ album: String, _ track: String, _ times: Int = 1) {
                for _ in 0..<times {
                    plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(Double(plays.count) * 600)))
                }
            }
            for n in 1...30 { play("Artist A", "Album One", "Song \(n)", n + 1) }
            play("Artist B", "Album Two", "Bésame", 2)
            play("Artist B", "Album Two", "Besame", 5)
            play("Artist C", "Song", "Song", 1)
            play("Artist Song", "Album Three", "Other", 3)
            let candidates = GlobalSearchEngine.makeCandidates(scrobbles: plays, imageLookup: [:])
            func titles(_ outcome: GlobalSearchEngine.Outcome, _ kind: SearchResultKind) -> [String] {
                outcome.results.filter { $0.kind == kind }.map(\.title)
            }

            // Every kind together: a few rows each, with the full counts behind them.
            let mixed = GlobalSearchEngine.search(candidates: candidates, query: "song", kinds: nil, limitPerKind: GlobalSearchEngine.rowsPerKindMixed)
            check("all kinds: each kind shows at most six rows", SearchResultKind.allCases.allSatisfy { titles(mixed, $0).count <= 6 }, "\(mixed.results.count)")
            check("all kinds: the totals count every match (31 tracks, 1 album, 1 artist)",
                  mixed.totals == [.track: 31, .album: 1, .artist: 1], "\(mixed.totals)")
            check("all kinds: an exact title comes first, then the most played", titles(mixed, .track) == ["Song", "Song 30", "Song 29", "Song 28", "Song 27", "Song 26"], "\(titles(mixed, .track))")
            check("all kinds: artists, then albums, then tracks",
                  mixed.results.map(\.kind) == mixed.results.map(\.kind).sorted { SearchResultKind.allCases.firstIndex(of: $0)! < SearchResultKind.allCases.firstIndex(of: $1)! })
            check("the old entry point gives the same rows", GlobalSearchEngine.filter(candidates: candidates, query: "song").map(\.id) == mixed.results.map(\.id))

            // One kind: only that kind, and many more rows.
            let tracks = GlobalSearchEngine.search(candidates: candidates, query: "song", kinds: [.track], limitPerKind: GlobalSearchEngine.rowsForOneKind)
            check("one kind: only tracks, every match shown", tracks.results.allSatisfy { $0.kind == .track } && tracks.results.count == 31 && tracks.totals == [.track: 31], "\(tracks.results.count) \(tracks.totals)")
            let capped = GlobalSearchEngine.search(candidates: candidates, query: "song", kinds: [.track], limitPerKind: 10)
            check("one kind: a limit cuts the rows but not the total", capped.results.count == 10 && capped.totals[.track] == 31, "\(capped.results.count) \(capped.totals)")
            check("one kind: albums only", GlobalSearchEngine.search(candidates: candidates, query: "album", kinds: [.album], limitPerKind: 200).results.map(\.title).sorted() == ["Album One", "Album Three", "Album Two"])

            // Matching.
            func trackTitles(_ query: String) -> [String] {
                GlobalSearchEngine.search(candidates: candidates, query: query, kinds: [.track], limitPerKind: 200).results.map(\.title)
            }
            check("capitalization and spaces around the query don't matter", trackTitles("  SONG 3 ") == trackTitles("song 3") && trackTitles("song 3") == ["Song 3", "Song 30"], "\(trackTitles("song 3"))")
            check("typed without accents, both spellings are found, most played first", trackTitles("besame") == ["Besame", "Bésame"], "\(trackTitles("besame"))")
            check("typed with an accent, only the accented spelling is found", trackTitles("bésame") == ["Bésame"], "\(trackTitles("bésame"))")
            check("a blank query finds nothing", GlobalSearchEngine.search(candidates: candidates, query: "   ", kinds: nil, limitPerKind: 6).results.isEmpty)
            check("no match finds nothing, with zero totals", GlobalSearchEngine.search(candidates: candidates, query: "zzz", kinds: nil, limitPerKind: 6).totals.values.allSatisfy { $0 == 0 })

            // Agreement with a plain loop over every title, for many queries.
            func plainLoop(_ query: String, _ kind: SearchResultKind) -> Set<String> {
                let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
                let hasAccents = needle.folding(options: .diacriticInsensitive, locale: nil) != needle
                return Set(candidates.values(kind).filter { title in
                    let key = title.title.lowercased()
                    return (hasAccents ? key : key.folding(options: .diacriticInsensitive, locale: nil)).contains(hasAccents ? needle : needle.folding(options: .diacriticInsensitive, locale: nil))
                }.map(\.id))
            }
            var agree = true
            for query in ["s", "o", "song 1", "1", "2", "album", "artist", "é", "e", "bes", "other", "one", "three"] {
                for kind in SearchResultKind.allCases {
                    let found = Set(GlobalSearchEngine.search(candidates: candidates, query: query, kinds: [kind], limitPerKind: 10_000).results.map(\.id))
                    if found != plainLoop(query, kind) { agree = false; print("      differs for \(query) \(kind)") }
                }
            }
            check("matches equal a plain loop over every title", agree)

            // The kept list: built from the store, and the same list returned while nothing has changed.
            let first = await GlobalSearchIndex.shared.current(container: container)
            let kept = await GlobalSearchIndex.shared.latest
            let again = await GlobalSearchIndex.shared.current(container: container)
            check("the kept list is available without waiting once made", kept != nil && kept?.tracks.count == first.tracks.count)
            check("the kept list is reused while nothing changed", again.tracks.map(\.id) == first.tracks.map(\.id) && again.artists.map(\.id) == first.artists.map(\.id))

            // A song renamed on Last.fm and synced again: the same number of plays at the same times, under a new title.
            let context = ModelContext(container)
            for n in 0..<3 {
                context.insert(Scrobble(artistName: "Artist R", albumName: "Album R", trackName: n == 1 ? "Old Title" : "Song R\(n)", imageURL: nil,
                                        playedAt: start.addingTimeInterval(Double(n) * 600), lastConfirmedAt: start))
            }
            try? context.save()
            await ScrobbleHistoryCache.shared.invalidate()
            let before = await GlobalSearchIndex.shared.current(container: container).tracks.map(\.title)
            for row in (try? context.fetch(FetchDescriptor<Scrobble>())) ?? [] where row.trackName == "Old Title" { row.trackName = "New Title" }
            try? context.save()
            await ScrobbleHistoryCache.shared.invalidate()
            let after = await GlobalSearchIndex.shared.current(container: container).tracks.map(\.title)
            check("a renamed song shows its new title, and not the old one",
                  before.contains("Old Title") && after.contains("New Title") && !after.contains("Old Title") && before.count == after.count, "\(before) \(after)")

            print(failures == 0 ? "SearchChecks: all passed" : "SearchChecks: \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
