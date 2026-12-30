import Foundation
import SwiftData

#if DEBUG
/// `SCROBLYTICS_ALBUMLENGTH_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): album totals over made-up plays, tracklists and
/// lengths, the Query field, and what Resolve would look up. Sends nothing.
///
/// `SCROBLYTICS_ALBUMLENGTH_REAL=1` (with a store copy and `SCROBLYTICS_OFFLINE=1`): how many albums have a total, and what the others lack.
enum AlbumLengthChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if env["SCROBLYTICS_ALBUMLENGTH_REAL"] != nil { runReal(container: container); return }
        guard env["SCROBLYTICS_ALBUMLENGTH_CHECK"] != nil else { return }
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail())]")")
            if !ok { failures += 1 }
        }
        let base = Date(timeIntervalSince1970: 1_600_000_000)
        func play(_ title: String, _ day: Double, artist: String = "Artist A", album: String = "Album One") -> ScrobbleSnapshot {
            ScrobbleSnapshot(artistName: artist, albumName: album, trackName: title, imageURL: nil, playedAt: base.addingTimeInterval(day * 86_400))
        }
        var turnover = AlbumTurnoverEngine.Snapshot()
        func give(_ album: String, _ tracks: [String], artist: String = "Artist A") {
            turnover.resolutions[TextNormalization.albumIdentityKey(artist: artist, album: album)] = .manual(tracks: tracks)
        }
        var lengths = DurationEngine.Snapshot()
        func length(_ title: String, _ seconds: Int?, artist: String = "Artist A") {
            let key = DurationEngine.cacheKey(artist: artist, track: title)
            if let seconds { lengths.cachedSeconds[key] = seconds; lengths.cachedMisses.remove(key) } else { lengths.cachedMisses.insert(key) }
        }
        func answer(_ plays: [ScrobbleSnapshot]) -> AlbumLengthEngine.Answer {
            AlbumLengthEngine.answer(for: AlbumTurnoverEngine.filedGroups(plays)[0], turnover: turnover, durations: lengths)
        }
        give("Album One", ["One", "Two", "Three"])
        length("One", 100); length("Two", 200)
        let two = [play("One", 0), play("Two", 1), play("Two", 2)]
        check("a track never played, not looked up yet: waiting for that one only",
              answer(two) == .pendingLengths([.init(artist: "Artist A", track: "Three", album: "Album One")]), "\(answer(two))")
        length("Three", 300)
        check("every track once, played or not, however often", answer(two) == .total(600), "\(answer(two))")
        check("a bonus track that isn’t on the tracklist adds nothing", answer(two + [play("Bonus", 3)]) == .total(600))
        lengths.overrides[DurationEngine.cacheKey(artist: "Artist A", track: "One")] = 150
        check("a length you entered wins", answer(two) == .total(650))
        lengths.overrides = [:]
        give("Album Two", ["One", "Two", "Four"]); length("Four", nil)
        check("a track with no length to be found: no total, and it says which", answer([play("One", 0, album: "Album Two")]) == .incomplete(["Four"]))
        give("Album Three", ["Intro", "One", "Intro"]); length("Intro", 30)
        check("a title listed twice counts twice", answer([play("One", 0, album: "Album Three")]) == .total(160))
        give("Album Four", ["Song"]); length("Song - Remastered", 240)
        check("a track played under another edition’s title uses that length", answer([play("Song - Remastered", 0, album: "Album Four")]) == .total(240), "\(answer([play("Song - Remastered", 0, album: "Album Four")]))")
        length("Song - Remastered", nil); lengths.cachedSeconds[DurationEngine.cacheKey(artist: "Artist A", track: "Song - Remastered")] = nil
        length("Song", 250)
        check("and the listed title’s where that one has none", answer([play("Song - Remastered", 0, album: "Album Four")]) == .total(250))
        check("no tracklist looked up: waiting, not missing", answer([play("One", 0, album: "Unknown")]) == .pendingTracklist)
        turnover.resolutions[TextNormalization.albumIdentityKey(artist: "Artist A", album: "Played Only")] = .observed
        check("played tracks aren’t taken for a tracklist", answer([play("One", 0, album: "Played Only")]) == .noTracklist)

        // A compilation: each track's length is its own artist's; a track never played has no known artist.
        let various = TextNormalization.variousArtistsLabel
        give("Mix", ["Alpha", "Beta"], artist: various)
        length("Alpha", 60, artist: "Artist B"); length("Beta", 70, artist: "Artist C")
        let mix = [play("Alpha", 0, artist: "Artist B", album: "Mix"), play("Beta", 1, artist: "Artist C", album: "Mix")]
        func mixGroup(_ plays: [ScrobbleSnapshot]) -> AlbumGroup { AlbumTurnoverEngine.buildAlbumGroups(from: plays, filedUnder: various)[0] }
        check("a compilation adds up its own artists’ lengths", AlbumLengthEngine.answer(for: mixGroup(mix), turnover: turnover, durations: lengths) == .total(130))
        check("a compilation with a track never played has no total", AlbumLengthEngine.answer(for: mixGroup([mix[0]]), turnover: turnover, durations: lengths) == .incomplete(["Beta"]))

        // Query.
        let history = two + [play("One", 10, album: "Album Two"), play("One", 11, album: "Album One (Deluxe Edition)"), play("One", 12, album: "Unknown")]
        var snapshots = QuerySnapshots(); snapshots.turnover = turnover; snapshots.durations = lengths
        func rows(_ spec: QuerySpec, plays: [ScrobbleSnapshot]? = nil) -> (result: QueryResult, column: QueryFieldRef)? {
            guard let validated = try? spec.validate(against: .standard) else { return nil }
            return (QueryEngine.evaluate(validated, run: QueryRun(target: .album, asOf: base.addingTimeInterval(400 * 86_400), scrobbles: plays ?? history, allTimeScrobbles: history, snapshots: snapshots)), QueryFieldRef("albumDuration"))
        }
        var spec = QuerySpec(target: .album); spec.columns = [QueryFieldRef("albumDuration")]
        let result = rows(spec)!.result
        func cell(_ name: String, _ result: QueryResult) -> QueryCell? { result.rows.first { $0.entity.name == name }?.cells.first?.value }
        check("Query: the total, on every edition’s row", cell("Album One", result) == .value(.number(600)) && cell("Album One (Deluxe Edition)", result) == .value(.number(600)), "\(result.rows.map { ($0.entity.name, $0.cells) })")
        check("Query: no value and still waiting are told apart", cell("Album Two", result) == .missing && cell("Unknown", result) == .pending)
        check("Query: the period makes no difference", cell("Album One", rows(spec, plays: [two[0]])!.result) == .value(.number(600)))
        check("Query: only the waiting album is offered to Resolve", result.pendingEntities[.albumLengths]?.map(\.name) == ["Unknown"], "\(result.pendingEntities)")
        var longer = spec; longer.groups = [[QueryCondition(QueryFieldRef("albumDuration"), .greaterThan, [.number(599)])]]
        var longest = spec; longest.groups = [[QueryCondition(QueryFieldRef("albumDuration"), .greaterThan, [.number(600)])]]
        check("Query: a condition compares it", rows(longer)?.result.rows.count == 2 && rows(longest)?.result.rows.count == 0)
        let field = try! QueryFieldRegistry.standard.field("albumDuration")
        check("Query: albums only, typed in minutes, shown as a length", field.targets == [.album] && field.inputUnit?.perUnit == 60
            && QueryCellText.string(.value(.number(3_725)), column: try! spec.validate(against: .standard).columns[0]) == "1:02:05")

        // What Resolve looks up.
        lengths.cachedSeconds[DurationEngine.cacheKey(artist: "Artist A", track: "Three")] = nil
        let wanted = Set(["Album One", "Album One (Deluxe Edition)", "Album Two"].map { QueryEntityID(target: .album, artist: "Artist A", name: $0) })
        let groups = AlbumLengthEngine.groups(for: wanted, in: TurnoverGroupCache().groups(for: history))
        let asked = AlbumLengthEngine.tracksToLookUp(in: groups, turnover: turnover, durations: lengths)
        check("Resolve asks once for the one length missing, and nothing for an album that can’t have a total",
              groups.count == 2 && asked.map(\.trackName) == ["Three"] && asked.first?.artistName == "Artist A", "\(asked)")

        // The group cache keeps a period's groups and the whole history's apart.
        let cache = TurnoverGroupCache()
        func count(_ plays: [ScrobbleSnapshot]) -> Int { cache.groups(for: plays).values.flatMap { $0 }.reduce(0) { $0 + $1.scrobbles.count } }
        check("groups for a period, the whole history and another period don’t mix",
              count(two) == 3 && count(history) == 6 && count(two) == 3 && count([two[0]]) == 1 && count(history) == 6 && count(two) == 3)
        print(failures == 0 ? "ALBUMLENGTH all passed" : "ALBUMLENGTH \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    @MainActor
    private static func runReal(container: ModelContainer) {
        Task { @MainActor in
            let plays = try! await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            let turnover = AlbumTurnoverEngine.loadSnapshot(context: container.mainContext)
            let durations = DurationEngine.loadSnapshot(context: container.mainContext)
            await offMain {
                let fold = FullListenEngine.TitleFolder()
                var kinds: [String: Int] = [:], unknownCounts: [Int: Int] = [:]
                var pendingTracks = Set<String>(), unknownPlayed = 0, unknownUnplayed = 0
                for group in AlbumTurnoverEngine.filedGroups(plays, separateEditions: turnover.separateEditions) {
                    let size = Set(group.scrobbles.map(\.trackName)).count >= 4 ? "4+ played" : "few played"
                    let va = TextNormalization.isCompilationArtist(group.artist) ? " VA" : ""
                    let kind: String
                    switch AlbumLengthEngine.answer(for: group, turnover: turnover, durations: durations, fold: fold) {
                    case .total: kind = "total"
                    case .incomplete(let missing):
                        kind = "incomplete"; unknownCounts[missing.count, default: 0] += 1
                        let heard = Set(group.scrobbles.map { fold($0.trackName) })
                        for title in missing { if heard.contains(fold(title)) { unknownPlayed += 1 } else { unknownUnplayed += 1 } }
                    case .noTracklist: kind = "no tracklist"
                    case .pendingTracklist: kind = "tracklist waiting"
                    case .pendingLengths(let waiting):
                        kind = "lengths waiting"
                        for t in waiting { pendingTracks.insert(DurationEngine.cacheKey(artist: t.artist, track: t.track)) }
                    }
                    kinds["\(size)\(va): \(kind)", default: 0] += 1
                }
                for (kind, n) in kinds.sorted(by: { $0.key < $1.key }) { print("ALBUMLENGTH \(kind) \(n)") }
                print("ALBUMLENGTH tracks to look up \(pendingTracks.count); unknown played \(unknownPlayed) unplayed \(unknownUnplayed); albums by unknown tracks \(unknownCounts.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" })")
                // Query, against a plain sum: the listed titles looked up exactly as written, for the albums where that finds every one.
                var snapshots = QuerySnapshots(); snapshots.turnover = turnover; snapshots.durations = durations
                var spec = QuerySpec(target: .album); spec.columns = [QueryFieldRef("albumDuration")]; spec.limit = nil
                let validated = try! spec.validate(against: .standard)
                var rows: [QueryRow] = []
                let took = ContinuousClock().measure { rows = QueryEngine.evaluate(validated, run: QueryRun(target: .album, asOf: Date(), scrobbles: plays, allTimeScrobbles: plays, snapshots: snapshots)).rows }
                let lookup = durations.secondsLookup
                var plain: [String: Int] = [:]
                for group in AlbumTurnoverEngine.filedGroups(plays, separateEditions: turnover.separateEditions) where !TextNormalization.isCompilationArtist(group.artist) {
                    guard case .titles(let titles) = turnover.tracklist(for: group) else { continue }
                    let found = titles.compactMap { lookup[DurationEngine.cacheKey(artist: group.artist, track: $0)] }
                    if found.count == titles.count { for variant in group.variants { plain["\(group.artist)\u{0}\(variant)"] = found.reduce(0, +) } }
                }
                var totals = 0, compared = 0, far = 0, exact = 0
                var listed: [(Int, String)] = []
                for row in rows {
                    guard case .value(.number(let n))? = row.cells.first?.value else { continue }
                    totals += 1
                    listed.append((Int(n), "\(row.entity.artist) | \(row.entity.name)"))
                    guard let sum = plain["\(row.entity.artist)\u{0}\(row.entity.name)"] else { continue }
                    compared += 1
                    if sum == Int(n) { exact += 1 } else if abs(sum - Int(n)) > 60 { far += 1; print("ALBUMLENGTH differs \(row.entity.artist) | \(row.entity.name) \(Int(n)) plain \(sum)") }
                }
                print("ALBUMLENGTH query rows=\(rows.count) totals=\(totals) compared=\(compared) exact=\(exact) over a minute apart=\(far) in \(took)")
                listed.sort { $0.0 > $1.0 }
                for (n, name) in Array(listed.prefix(8)) + Array(listed.suffix(5)) + stride(from: 8, to: max(9, listed.count - 5), by: max(1, listed.count / 14)).map({ listed[min($0, listed.count - 1)] }) {
                    print("ALBUMLENGTH sample \(n / 60):\(String(format: "%02d", n % 60)) \(name)")
                }
                // Tracks that stretch a total: over 20 minutes long, or making up more than half of an album of six or more.
                for group in AlbumTurnoverEngine.filedGroups(plays, separateEditions: turnover.separateEditions) {
                    guard case .titles(let titles) = turnover.tracklist(for: group), titles.count >= 6 else { continue }
                    let each = titles.map { ($0, lookup[DurationEngine.cacheKey(artist: group.artist, track: $0)] ?? 0) }
                    let sum = each.reduce(0) { $0 + $1.1 }
                    for (title, n) in each where n > 1_200 || (sum > 0 && each.allSatisfy { $0.1 > 0 } && n * 2 > sum) {
                        let key = DurationEngine.cacheKey(artist: group.artist, track: title)
                        print("ALBUMLENGTH long \(n / 60) min \(durations.overrides[key] != nil ? "entered" : durations.cachedSeconds[key] != nil ? "online" : "music"), Music says \(durations.music[key].map { "\($0)s" } ?? "nothing") | \(group.artist) | \(group.displayName) | \(title)")
                    }
                }
                print("ALBUMLENGTH saved lengths found \(durations.cachedSeconds.count) no match \(durations.cachedMisses.count)")
            }
            exit(0)
        }
    }
}
#endif
