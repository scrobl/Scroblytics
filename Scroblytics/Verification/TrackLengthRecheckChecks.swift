import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_LENGTHRECHECK_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the re-check of older track lengths over
/// made-up songs and canned answers. Sends nothing.
///
/// `SCROBLYTICS_LENGTHRECHECK_LIVE=<n>` (with a store COPY, `SCROBLYTICS_OFFLINE=1` and `SCROBLYTICS_KEYCHAIN_SIMULATE=none`): re-checks
/// the copy's n longest lengths and n more spread over the rest against the real Deezer, and says what changed. The app's own work stays off.
///
/// `SCROBLYTICS_LENGTHRECHECK_SNAPSHOT=<folder>`: draws the card and the results with made-up songs.
enum TrackLengthRecheckChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if let n = env["SCROBLYTICS_LENGTHRECHECK_LIVE"].flatMap(Int.init) { live(n, container: container); return }
        if let folder = env["SCROBLYTICS_LENGTHRECHECK_SNAPSHOT"] { snapshot(to: URL(fileURLWithPath: folder), container: container); return }
        guard env["SCROBLYTICS_LENGTHRECHECK_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
                print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail())]")")
                if !ok { failures += 1 }
            }
            // For this run only, whatever this Mac's own setting is.
            func musicWins(_ on: Bool) { UserDefaults.standard.setVolatileDomain([AppleMusicDetailsStore.lengthWinsKey: on], forName: UserDefaults.argumentDomain) }
            musicWins(false)
            let context = container.mainContext
            let folder = ActivityLog.defaultDirectory().appending(path: "recheck", directoryHint: .isDirectory)
            let old = Date(timeIntervalSinceNow: -90 * 86_400)
            func key(_ track: String) -> String { DurationEngine.cacheKey(artist: "Artist A", track: track) }
            func save(_ track: String, _ seconds: Int?, at date: Date = old) { context.insert(TrackDurationCacheEntry(cacheKey: key(track), seconds: seconds, cachedAt: date)) }
            func saved(_ track: String) -> TrackDurationCacheEntry? {
                let wanted = key(track)
                return (try? context.fetch(FetchDescriptor<TrackDurationCacheEntry>(predicate: #Predicate { $0.cacheKey == wanted })))?.first
            }
            // Wrong Mix: a mix's length; Close: a copy 4 s apart; Gone: not found; Entered: the person's own; Miss: nothing found before;
            // Down: Deezer fails; Unplayed: not in the history.
            let titles = ["Wrong Mix", "Close", "Gone", "Entered", "Miss", "Down"]
            for (i, title) in titles.enumerated() {
                context.insert(Scrobble(artistName: "Artist A", albumName: "Album One", trackName: title, imageURL: nil, playedAt: old.addingTimeInterval(Double(i) * 300), lastConfirmedAt: old))
            }
            save("Wrong Mix", 3_700); save("Close", 200); save("Gone", 500); save("Entered", 900); save("Miss", nil); save("Down", 100); save("Unplayed", 800)
            let entered = Track(identityKey: TextNormalization.lovedKey(artist: "Artist A", track: "Entered"), title: "Entered", normalizedTitle: "entered", artist: nil)
            entered.durationOverrideSeconds = 210
            context.insert(entered)
            try! context.save()

            typealias Stub = FirstRunChecks.StubTransport
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [Stub.self]
            let client = DeezerAPIClient(session: URLSession(configuration: configuration))
            nonisolated(unsafe) var isDown = true
            Stub.responder = { request in
                let url = request.url!.absoluteString.removingPercentEncoding ?? ""
                if url.contains("Wrong Mix") { return (200, #"{"data":[{"id":1,"title":"Wrong Mix","duration":240,"artist":{"name":"Artist A"},"album":{"id":1}}]}"#) }
                if url.contains("Close") { return (200, #"{"data":[{"id":1,"title":"Close","duration":204,"artist":{"name":"Artist A"},"album":{"id":1}}]}"#) }
                if url.contains("Down") { return isDown ? (500, "{}") : (200, #"{"data":[{"id":1,"title":"Down","duration":180,"artist":{"name":"Artist A"},"album":{"id":1}}]}"#) }
                // Another artist's album with a song of the same name: not this song.
                if url.contains("/search/album") { return (200, #"{"data":[{"id":9,"artist":{"name":"Artist Z"}}]}"#) }
                if url.contains("/album/9/tracks") { return (200, #"{"data":[{"title":"Gone","duration":777}]}"#) }
                return (200, #"{"data":[]}"#)
            }
            let wasOffline = ConnectivityGate.isOffline

            let first = TrackLengthRecheck(folder: folder, pause: .milliseconds(1))
            await first.load(container: container)
            check("counts the played songs with an older length found online, not entered ones, misses or unplayed songs", first.remaining == 4, "\(String(describing: first.remaining))")
            check("looking counts, it changes nothing", saved("Wrong Mix")?.seconds == 3_700 && first.record?.checked == 0)

            ConnectivityGate.set(offline: true)
            first.start(container: container, client: client); await first.finished()
            check("offline: waits, and nothing is recorded as not found",
                  first.isWaitingForConnection && !first.isRunning && first.remaining == 4 && first.record?.unconfirmed.isEmpty == true && saved("Gone")?.cachedAt == old)

            ConnectivityGate.set(offline: false)
            first.start(container: container, client: client); await first.finished()
            check("a wrong length is corrected", saved("Wrong Mix")?.seconds == 240 && first.record?.changed.map(\.track) == ["Wrong Mix"], "\(String(describing: first.record))")
            check("a copy a few seconds apart leaves the length as it was", saved("Close")?.seconds == 200 && (saved("Close")?.cachedAt ?? old) > old)
            check("a song not found keeps its length and is listed; another artist’s album isn’t used", saved("Gone")?.seconds == 500 && first.record?.unconfirmed.map(\.track) == ["Gone"], "\(String(describing: saved("Gone")?.seconds))")
            check("a failed lookup isn’t “not found”: it is left for later, and said", first.remaining == 1 && saved("Down")?.cachedAt == old && first.stopReason?.contains("1 couldn’t") == true, "\(String(describing: first.remaining)) \(first.stopReason ?? "")")
            check("the entered length, the earlier miss and the unplayed song are untouched",
                  entered.durationOverrideSeconds == 210 && saved("Entered")?.seconds == 900 && saved("Miss").map { $0.seconds == nil } == true && saved("Unplayed")?.cachedAt == old)

            isDown = false
            let second = TrackLengthRecheck(folder: folder, pause: .milliseconds(1))
            await second.load(container: container)
            check("after a restart only what is left is counted, and the results are still there", second.remaining == 1 && second.record?.checked == 3 && second.record?.changed.count == 1)
            let before = Stub.requests
            second.start(container: container, client: client); await second.finished()
            check("continuing asks only for that song (both searches)", Stub.requests - before == 2 && saved("Down")?.seconds == 180 && second.remaining == 0 && second.stopReason == nil, "\(Stub.requests - before)")

            save("New", 100, at: Date())
            context.insert(Scrobble(artistName: "Artist A", albumName: "Album One", trackName: "New", imageURL: nil, playedAt: Date(), lastConfirmedAt: Date()))
            try! context.save()
            let plays = try! context.fetch(FetchDescriptor<Scrobble>()).map(\.snapshot)
            check("a length found since isn’t an older one", TrackLengthRecheck.candidates(plays: plays, since: second.record!.since, context: context).isEmpty)
            let order = TrackLengthRecheck.candidates(plays: plays, since: .distantFuture, context: context).map(\.seconds)
            check("longest first", order == order.sorted(by: >) && order.count == 5, "\(order)")
            func verdict(_ old: Int, _ found: Int, onAlbum: Bool = false, copies: [Int] = []) -> TrackLengthRecheck.Verdict {
                TrackLengthRecheck.verdict(old: old, found: .init(seconds: found, isOnAlbum: onAlbum, copies: copies))
            }
            check("ten seconds apart is the same song, eleven isn’t", verdict(100, 110) == .same && verdict(100, 89) == .changed(89))
            check("without the album’s copy, a length some copy has is left alone", verdict(500, 240, copies: [240, 495]) == .same && verdict(500, 240, copies: [240, 300]) == .changed(240))
            check("the album’s copy settles it, whatever the others say", verdict(500, 240, onAlbum: true, copies: [240, 500]) == .changed(240))
            func best(_ track: String, _ album: String?, _ copies: [(String, String, Int)]) -> DeezerAPIClient.TrackLength? {
                DeezerAPIClient.bestCopy(copies.map { .init(title: $0.0, album: $0.1, seconds: $0.2) }, track: track, album: album)
            }
            let copies = [("Song (Live)", "On Stage", 600), ("Song", "Hits (Radio Edits)", 180), ("Song", "Album One (Deluxe Edition)", 300), ("Song (Demo)", "Album One (Deluxe Edition)", 90)]
            check("the copy on the played album wins, whatever its edition", best("Song", "Album One", copies)?.seconds == 300 && best("Song", "Album One", copies)?.isOnAlbum == true, "\(String(describing: best("Song", "Album One", copies)))")
            check("another album: the exact title before a live version, and not called the album’s", best("Song", "Album Nine", copies)?.seconds == 180 && best("Song", "Album Nine", copies)?.isOnAlbum == false)
            check("a live version played gets the live length", best("Song (Live)", nil, copies)?.seconds == 600)

            // The exact search has only the edit; the album's copy is in the broad one.
            Stub.responder = { request in
                let url = request.url!.absoluteString.removingPercentEncoding ?? ""
                let edit = #"{"id":1,"title":"Long One (Edit)","duration":243,"artist":{"name":"Artist A"},"album":{"id":1,"title":"Long One (Edit)"}}"#
                let whole = #"{"id":2,"title":"Long One","duration":525,"artist":{"name":"Artist A"},"album":{"id":2,"title":"Album One"}}"#
                return (200, "{\"data\":[" + (url.contains("artist:") ? edit : edit + "," + whole) + "]}")
            }
            let long = try? await client.fetchTrackLength(artist: "Artist A", track: "Long One", album: "Album One")
            check("the album’s copy is looked for in the broad search when the exact one has only an edit", long?.seconds == 525 && long?.isOnAlbum == true, "\(String(describing: long))")

            // Apple Music: settles a song without a lookup, and where the person lets its lengths win there is nothing to re-check.
            func library(_ rows: [(String, Int)]) {
                try? AppleMusicDetailsStorage.save(AppleMusicDetailsFile(readAt: Date(), rows: rows.map {
                    AppleMusicDetailRow(artist: "Artist A", title: $0.0, album: "Album One", albumArtist: "Artist A", genre: "", bpm: 0, dateAdded: nil, seconds: $0.1)
                }))
            }
            library([("Wrong Mix", 250), ("Close", 330)])
            let since = Date.distantFuture
            let withMusic = TrackLengthRecheck.candidates(plays: plays, since: since, context: context)
            check("a song in the Apple Music library carries its length", withMusic.first { $0.track == "Close" }?.music == 330 && withMusic.count == 5)
            let own = TrackLengthRecheck(folder: folder.appending(path: "music"), pause: .milliseconds(1))
            let asked = Stub.requests
            own.start(container: container, client: client, limit: 0); await own.finished()
            let fresh = ModelContext(container)
            let stored = Dictionary(uniqueKeysWithValues: ((try? fresh.fetch(FetchDescriptor<TrackDurationCacheEntry>())) ?? []).map { ($0.cacheKey, $0.seconds) })
            check("its length corrects a wrong one and leaves a close one, asking nothing online",
                  stored[key("Close")] == 330 && stored[key("Wrong Mix")] == 240 && own.record?.changed.map(\.track) == ["Close"] && own.record?.checked == 2 && Stub.requests == asked, "\(stored) \(String(describing: own.record))")
            musicWins(true)
            check("where Apple Music’s lengths win, those songs aren’t re-checked", TrackLengthRecheck.candidates(plays: plays, since: since, context: context).allSatisfy { $0.music == nil })
            musicWins(false)
            AppleMusicDetailsStorage.delete()

            Stub.responder = { _ in (500, "{}") }
            let down = TrackLengthRecheck(folder: folder.appending(path: "down"), pause: .milliseconds(1))
            // Every round fails: with fewer songs than three rounds it ends by itself, and nothing is marked as checked.
            down.start(container: container, client: client, limit: 2); await down.finished()
            check("Deezer down: nothing is changed or marked as checked", down.record?.checked == 0 && down.record?.unconfirmed.isEmpty == true && down.stopReason != nil)

            Stub.responder = { _ in nil }
            ConnectivityGate.set(offline: wasOffline)
            let total = failures
            print("LENGTHRECHECK \(total) failed")
            exit(total == 0 ? 0 : 1)
        }
    }

    @MainActor
    private static func live(_ n: Int, container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] != nil else { print("LENGTHRECHECK needs a store copy"); exit(1) }
        Task { @MainActor in
            let context = container.mainContext
            let plays = try! await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            let all = TrackLengthRecheck.candidates(plays: plays, since: Date(), context: context)
            // Keep n longest and n spread over the rest; the others are marked as done, on this copy only.
            let rest = Array(all.dropFirst(n))
            let sample = Set(all.prefix(n).flatMap(\.keys) + stride(from: 0, to: rest.count, by: max(1, rest.count / max(1, n))).flatMap { rest[$0].keys })
            for entry in try! context.fetch(FetchDescriptor<TrackDurationCacheEntry>()) where !sample.contains(entry.cacheKey) { entry.cachedAt = .distantFuture }
            try! context.save()
            ConnectivityGate.set(offline: false)
            let recheck = TrackLengthRecheck(folder: ActivityLog.defaultDirectory().appending(path: "live"))
            let clock = ContinuousClock()
            let took = await clock.measure { recheck.start(container: container); await recheck.finished() }
            let record = recheck.record!
            print("LENGTHRECHECK older=\(all.count) asked=\(sample.count) checked=\(record.checked) changed=\(record.changed.count) unconfirmed=\(record.unconfirmed.count) left=\(recheck.remaining ?? -1) \(recheck.stopReason ?? "") in \(took)")
            for s in TrackLengthRecheckResults.ordered(record.changed) { print("LENGTHRECHECK changed \(DurationEngine.formatDuration(s.old)) -> \(DurationEngine.formatDuration(s.new!)) | \(s.artist) | \(s.track)") }
            for s in TrackLengthRecheckResults.ordered(record.unconfirmed) { print("LENGTHRECHECK unconfirmed \(DurationEngine.formatDuration(s.old)) | \(s.artist) | \(s.track)") }
            exit(0)
        }
    }

    @MainActor
    private static func snapshot(to folder: URL, container: ModelContainer) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task { @MainActor in
            let songs = (1...9).map { TrackLengthRecheck.Song(artist: "Artist \($0)", track: "Song \($0) with a Fairly Long Title", album: nil, old: 3_753 - $0 * 380, new: 200 + $0 * 7) }
            let record = TrackLengthRecheck.Record(since: Date(), checked: 5_120, changed: songs, unconfirmed: songs.map { .init(artist: $0.artist, track: $0.track, album: nil, old: $0.old, new: nil) })
            @MainActor func draw(_ name: String, _ width: CGFloat, _ height: CGFloat, _ scheme: ColorScheme, _ view: some View) async {
                let host = NSHostingView(rootView: view.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme).modelContainer(container))
                let window = NSWindow(contentRect: .init(x: -9_000, y: -9_000, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(600))
                let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
            }
            for scheme in [ColorScheme.dark, .light] {
                let tag = scheme == .dark ? "dark" : "light"
                await draw("results-\(tag)", 620, 560, scheme, TrackLengthRecheckResults(record: record, container: container))
                await draw("card-\(tag)", 900, 330, scheme, VStack(spacing: 12) {
                    ForEach(0..<4) { state in TrackLengthRecheckCard(recheck: .preview(state, record: record), container: container) }
                }.padding(12))
            }
            await draw("card-narrow", 560, 420, .dark, VStack(spacing: 12) {
                ForEach(0..<4) { state in TrackLengthRecheckCard(recheck: .preview(state, record: record), container: container) }
            }.padding(12))
            exit(0)
        }
    }
}
#endif
