import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_LIBGAPS_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): Library Gaps' Accept on a made-up library held in
/// memory, with stand-ins for Music. Nothing real is read or written. Exits 0 on success.
/// `SCROBLYTICS_LIBGAPS_SNAPSHOT=<folder>` also draws the tool (the open gaps, the Accept All confirmation's row, and Accepted) to PNG files.
enum LibraryGapsChecks {
    @MainActor
    static func runHeadlessIfRequested() {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_LIBGAPS_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            do {
                try await accept(check, snapshots: ProcessInfo.processInfo.environment["SCROBLYTICS_LIBGAPS_SNAPSHOT"])
            } catch {
                check("Accept runs on a made-up library", false, "\(error)")
            }
            print(failures == 0 ? "LibraryGapsChecks: all passed" : "LibraryGapsChecks: \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    @MainActor
    private static func accept(_ check: (String, Bool, String) -> Void, snapshots: String?) async throws {
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let now = Date()
        func play(_ track: String, _ times: Int) {
            for i in 0..<times {
                context.insert(Scrobble(artistName: "Artist A", albumName: "Album one", trackName: track, imageURL: nil,
                                        playedAt: now.addingTimeInterval(-Double(i + 1) * 3_600 - Double(track.count)), lastConfirmedAt: now))
            }
        }
        play("Song one", 5)        // in the library
        play("Song two", 4)        // never in the library
        play("Song three", 3)      // in the library at first, then removed
        play("Song four", 2)       // greyed out in Music
        play("Night Fall", 1)      // Music has "Nightfall": a near match
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()

        func track(_ name: String, status: String? = nil) -> AppleMusicSnapshot.Track {
            var track = AppleMusicSnapshot.Track(name: name, artist: "Artist A", album: "Album one")
            if let status { track.cloudStatus = status }
            return track
        }
        func music(_ tracks: [AppleMusicSnapshot.Track]) -> AppleMusicSnapshot {
            AppleMusicSnapshot(favorites: [], library: tracks, source: .favoritesPlaylist, readSeconds: 0)
        }
        let first = music([track("Song one"), track("Song three"), track("Song four", status: LibraryPresenceRecord.unavailableCloudStatus), track("Nightfall")])
        let later = music([track("Song one"), track("Song four", status: LibraryPresenceRecord.unavailableCloudStatus), track("Nightfall")])

        let store = LibraryPresenceStore(modelContainer: container)
        func key(_ name: String) -> String { LibraryGapsEngine.key(artist: "Artist A", track: name) }
        func status(_ name: String) async throws -> LibraryGapStatus? { try await store.records()[key(name)]?.status }
        func badges() async -> Set<String> {
            let badge = LibraryGapBadgeStore()
            await badge.load(container: container, force: true)
            return badge.keys
        }

        _ = try await LibraryGapsRunner.run(container: container, library: first)
        _ = try await LibraryGapsRunner.run(container: container, library: later)
        let statuses = [try await status("Song one"), try await status("Song two"), try await status("Song three"), try await status("Song four"), try await status("Night Fall")]
        check("the made-up library has one track of each kind", statuses == [.present, .neverInLibrary, .removed, .unavailable, .uncertain], "\(statuses)")
        check("before accepting, the three gaps carry the mark", await badges() == [key("Song two"), key("Song three"), key("Song four")], "")

        // Library health counts the open gaps among the most-played songs.
        func healthCount() async throws -> Int {
            let runner = LibraryHealthRunner(container: container, mostPlayed: 0)
            switch try await runner.savedLibraryGaps() {
            case .found(let findings): return findings.items.count
            case .clean: return 0
            default: return -1
            }
        }
        check("Library health counts three gaps", try await healthCount() == 3, "\(try await healthCount())")

        // Accept one of each kind.
        check("accepting a removed track", try await store.setAccepted(true, artist: "Artist A", track: "Song three"), "")
        check("accepting it twice does nothing", try await !store.setAccepted(true, artist: "Artist A", track: "Song three"), "")
        check("a track in the library can't be accepted", try await !store.setAccepted(true, artist: "Artist A", track: "Song one"), "")
        check("a track with no saved status can't be accepted", try await !store.setAccepted(true, artist: "Artist A", track: "Song nine"), "")
        check("accepting a greyed-out track", try await store.setAccepted(true, artist: "Artist A", track: "Song four"), "")
        check("accepting an Uncertain track", try await store.setAccepted(true, artist: "Artist A", track: "Night Fall"), "")
        check("an accepted Uncertain track becomes Never in library", try await status("Night Fall") == .neverInLibrary, "\(String(describing: try await status("Night Fall")))")
        check("accepted tracks lose the mark; the open gap keeps it", await badges() == [key("Song two")], "\(await badges().count)")
        check("Library health counts only the open gap", try await healthCount() == 1, "\(try await healthCount())")

        // The list's filters.
        let accepted = try await store.acceptedKeys()
        func rows() async throws -> [LibraryGapRow] {
            try await store.records().values.filter(\.status.isGap).map { LibraryGapRow(record: $0, plays: 1, lastPlayed: nil, isAccepted: accepted.contains($0.matchKey)) }
        }
        let all = try await rows()
        let shown = { (filter: LibraryGapsView.Filter) in Set(all.filter { filter.matches($0) }.map(\.record.track)) }
        check("All lists only the open gap", shown(.all) == ["Song two"], "\(shown(.all))")
        check("Accepted lists the three accepted", shown(.accepted) == ["Song three", "Song four", "Night Fall"], "\(shown(.accepted))")
        check("Removed leaves the accepted removed track out", shown(.removed).isEmpty, "\(shown(.removed))")

        // A check keeps them accepted, and doesn't bring the near match back.
        _ = try await LibraryGapsRunner.run(container: container, library: later)
        check("a check keeps every acceptance", try await store.acceptedKeys() == accepted, "")
        check("and the accepted near match stays set aside", try await status("Night Fall") == .neverInLibrary, "")

        // Undo.
        check("undoing the Uncertain one", try await store.setAccepted(false, artist: "Artist A", track: "Night Fall"), "")
        check("it is Uncertain again", try await status("Night Fall") == .uncertain, "\(String(describing: try await status("Night Fall")))")
        check("undoing what isn't accepted does nothing", try await !store.setAccepted(false, artist: "Artist A", track: "Song two"), "")

        // Accept All, one save.
        let batch = try await store.accept([("Artist A", "Song two"), ("Artist A", "Night Fall"), ("Artist A", "Song three"), ("Artist A", "Song one")])
        check("Accept All accepts the two open gaps and skips the rest", batch == 2, "\(batch)")
        check("nothing is left with the mark", await badges().isEmpty, "")
        check("Library health is clean", try await healthCount() == 0, "")
        let full = await LibraryHealthRunner(container: container, music: later, musicOpen: { true }, mostPlayed: 0).run(.libraryGaps)
        check("the health check that reads Music agrees", full == .clean, "\(full)")

        // A track that comes back ends its acceptance; when it goes missing again it is raised again.
        _ = try await LibraryGapsRunner.run(container: container, library: music(later.library + [track("Song three")]))
        check("a track back in the library is no longer accepted", try await !store.acceptedKeys().contains(key("Song three")), "")
        _ = try await LibraryGapsRunner.run(container: container, library: later)
        let marked = await badges()
        check("gone again, it is a Removed gap with the mark", try await status("Song three") == .removed && marked.contains(key("Song three")), "")
        check("a greyed-out track that stays greyed out stays accepted", try await store.acceptedKeys().contains(key("Song four")), "")

        // A track whose scrobbles are gone takes its acceptance with it.
        for scrobble in try context.fetch(FetchDescriptor<Scrobble>()) where scrobble.trackName == "Song two" { context.delete(scrobble) }
        try context.save()
        await ScrobbleHistoryCache.shared.invalidate()
        _ = try await LibraryGapsRunner.run(container: container, library: later)
        check("an acceptance for a track no longer scrobbled is removed", try await !store.acceptedKeys().contains(key("Song two")), "")

        // Backups keep acceptances, Uncertain ones with their near match.
        let document = try NativeBackupEngine.makeDocument(context: context)
        let (archive, _) = try NativeBackupEngine.inspect(document: document)
        let archived = archive.dismissedLibraryGaps ?? []
        check("a backup holds every acceptance", Set(archived.map { LibraryGapsEngine.key(artist: $0.artist, track: $0.track) }) == (try await store.acceptedKeys()), "\(archived.count)")
        check("with the near match of an accepted Uncertain track", archived.first { $0.track == "Night Fall" }?.nearMatch != nil, "")
        try NativeBackupEngine.restoreDismissedLibraryGaps([], context: context)
        check("restoring a backup with none clears them", try await store.acceptedKeys().isEmpty, "")
        try NativeBackupEngine.restoreDismissedLibraryGaps(archived, context: context)
        check("restoring brings them back", try await store.acceptedKeys().count == archived.count, "")

        if let snapshots {
            // One open gap of each kind beside the accepted ones.
            try await store.setAccepted(false, artist: "Artist A", track: "Night Fall")
            play("Song two", 4)
            play("A much longer song title that goes on and on so the row has to shorten it", 2)
            try context.save()
            await ScrobbleHistoryCache.shared.invalidate()
            _ = try await LibraryGapsRunner.run(container: container, library: later)
            try FileManager.default.createDirectory(atPath: snapshots, withIntermediateDirectories: true)
            for filter in [LibraryGapsView.Filter.all, .accepted] {
                var options = LibraryGapsView.Options()
                options.filter = filter
                ToolFilterSettingsStore.save(options, toolId: LibraryGapsView.toolId, context: context)
                try context.save()
                for scheme in ["light", "dark"] {
                    for width in [1100, 720] as [CGFloat] {
                        let badges = LibraryGapBadgeStore()
                        await badges.load(container: container, force: true)
                        let view = NavigationStack {
                            LibraryGapsView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools))
                        }
                        .modelContainer(container)
                        .environment(badges).environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(PopularityStore())
                        .frame(width: width, height: 620)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                        let host = NSHostingView(rootView: view)
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
                        window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                        window.contentView = host
                        for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshots).appending(path: "gaps-\(filter.rawValue)-\(scheme)-\(Int(width)).png"))
                        }
                        window.contentView = nil
                    }
                }
            }
        }
    }
}
#endif
