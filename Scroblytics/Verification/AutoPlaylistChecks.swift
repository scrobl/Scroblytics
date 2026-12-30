import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// A stand-in for Music that keeps its library and playlists in memory and records every call it gets, so the rules of
/// `AutoPlaylistEngine` can be tested without touching a real library. It behaves like Music's scripting: tracks can be removed
/// from a playlist and added to its end, never moved, and removing a track from a playlist never touches the library.
private final class FakeMusic: PlaylistBackend, @unchecked Sendable {
    struct Song { let id: String; let name: String; let artist: String; let album: String }
    struct Playlist { var name: String; var tracks: [String]; var smart = false }
    struct State {
        var running = true
        var library: [Song] = []
        var playlists: [String: Playlist] = [:]
        var calls: [String] = []
        var denyAccess = false
        /// Track IDs a playlist silently refuses to take (a stand-in for Music misbehaving).
        var refuses: Set<String> = []
        /// The nth append call (1-based) throws a cancellation, as if the task had been stopped.
        var cancelOnAppend: Int?
        var appendCalls = 0
        var nextPlaylist = 1
        /// Music shows playlists in a sort order of its own (by Year, say), whatever order the songs were added in; here, by ID.
        var sortsPlaylists = false
    }

    private let lock = NSLock()
    private var state = State()
    /// Runs just before a tail is removed, to change the playlist behind the engine's back.
    var beforeRemove: (@Sendable () -> Void)?

    func with<T>(_ body: (inout State) throws -> T) rethrows -> T { try lock.withLock { try body(&state) } }
    var calls: [String] { with { $0.calls } }
    func count(_ prefix: String) -> Int { calls.filter { $0.hasPrefix(prefix) }.count }
    func clearCalls() { with { $0.calls = [] } }
    func tracks(of id: String) -> [String] { with { $0.playlists[id]?.tracks ?? [] } }

    var isMusicRunning: Bool { with { $0.running } }

    private func log(_ text: String) throws {
        let denied = with { state -> Bool in state.calls.append(text); return state.denyAccess }
        if denied { throw AutoPlaylistError.notAuthorized }
    }

    func libraryTrackIDs() async throws -> Set<String> {
        try log("library")
        return with { Set($0.library.map(\.id)) }
    }

    func libraryTracks() async throws -> [LibraryTrack] {
        try log("tracks")
        return with { $0.library.map { LibraryTrack(id: $0.id, name: $0.name, artist: $0.artist, album: $0.album) } }
    }

    func readPlaylist(id: String) async throws -> PlaylistReadResult {
        try log("read")
        return with { state in
            guard let playlist = state.playlists[id] else { return .missing }
            return playlist.smart ? .notEditable : .tracks(playlist.tracks)
        }
    }

    func createPlaylist(named name: String) async throws -> String {
        try log("create \(name)")
        return with { state in
            let id = "P\(state.nextPlaylist)"
            state.nextPlaylist += 1
            state.playlists[id] = Playlist(name: name, tracks: [])
            return id
        }
    }

    func removeTail(id: String, from index: Int, expectedCount: Int) async throws {
        try log("remove \(index) of \(expectedCount)")
        beforeRemove?()
        let outcome = with { state -> Bool in
            guard var playlist = state.playlists[id], playlist.tracks.count == expectedCount else { return false }
            playlist.tracks = Array(playlist.tracks.prefix(index))
            state.playlists[id] = playlist
            return true
        }
        if !outcome { throw AutoPlaylistError.changedDuringRefresh }
    }

    func removeIndexes(id: String, indexes: [Int], expectedCount: Int) async throws {
        try log("removeAt \(indexes.count)")
        beforeRemove?()
        let outcome = with { state -> Bool in
            guard var playlist = state.playlists[id], playlist.tracks.count == expectedCount, indexes.allSatisfy({ $0 >= 0 && $0 < expectedCount }) else { return false }
            let gone = Set(indexes)
            playlist.tracks = playlist.tracks.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
            state.playlists[id] = playlist
            return true
        }
        if !outcome { throw AutoPlaylistError.changedDuringRefresh }
    }

    func append(id: String, trackIDs: [String]) async throws {
        try log("append \(trackIDs.count)")
        let cancel = with { state -> Bool in state.appendCalls += 1; return state.cancelOnAppend == state.appendCalls }
        if cancel { throw CancellationError() }
        try with { state in
            guard var playlist = state.playlists[id] else { throw AutoPlaylistError.message("no playlist") }
            let known = Set(state.library.map(\.id))
            for trackID in trackIDs {
                guard known.contains(trackID) else { throw AutoPlaylistError.message("no track") }
                if state.refuses.contains(trackID) { continue }
                playlist.tracks.append(trackID)
            }
            if state.sortsPlaylists { playlist.tracks.sort() }
            state.playlists[id] = playlist
        }
    }
}

/// `SCROBLYTICS_AUTOPLAYLIST_CHECK=1`: the rules for keeping an Apple Music playlist up to date, against a stand-in Music with
/// made-up songs. Exits 0 on success.
///
/// Two read-only/dry-run hooks run the real Music code against a real library and are not part of release.sh:
/// `SCROBLYTICS_AUTOPLAYLIST_LIVE_READ=<playlist persistent ID>` (reads the playlist, which may be empty, then checks that finding each of its tracks in
/// the library gives back the same tracks, and that the plan for it is "nothing to change") and
/// `SCROBLYTICS_AUTOPLAYLIST_LIVE_WRITE=<playlist persistent ID>`, which makes and deletes a scratch playlist and is only run
/// with the owner's say-so.
enum AutoPlaylistChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let environment = ProcessInfo.processInfo.environment
        if environment["SCROBLYTICS_AUTOPLAYLIST_SOURCE_DUMP"] != nil {
            HeadlessTask.run("autoplaylist-source-dump") { try await sourceDump(container: container) }
            return
        }
        if let source = environment["SCROBLYTICS_AUTOPLAYLIST_LIVE_READ"] {
            HeadlessTask.run("autoplaylist-live-read") { try await liveRead(source: source) }
            return
        }
        if let source = environment["SCROBLYTICS_AUTOPLAYLIST_LIVE_WRITE"] {
            HeadlessTask.run("autoplaylist-live-write") { try await liveWrite(source: source) }
            return
        }
        guard environment["SCROBLYTICS_AUTOPLAYLIST_CHECK"] != nil else { return }
        HeadlessTask.run("autoplaylist-check") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            diffChecks(check)
            await engineChecks(check)
            wordingAndCacheChecks(check)
            try modelAndBackupChecks(check)
            try await recipeChecks(check)
            try await schedulerChecks(check)
            try await toolChecks(check)
            HeadlessTask.finish(failures)
        }
    }

    // MARK: - The plan

    @MainActor
    private static func diffChecks(_ report: (String, Bool, String) -> Void) {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        let same = PlaylistDiff.plan(current: ["a", "b", "c"], target: ["a", "b", "c"])
        check("a playlist that already matches needs no change", same.isNoOp && same.keep == 3)
        let appended = PlaylistDiff.plan(current: ["a", "b"], target: ["a", "b", "c", "d"])
        check("new tracks at the end are only added", appended == .init(keep: 2, removeCount: 0, append: ["c", "d"]))
        let shrunk = PlaylistDiff.plan(current: ["a", "b", "c", "d"], target: ["a", "b"])
        check("a shorter list only removes the tail", shrunk == .init(keep: 2, removeCount: 2, append: []))
        let swapped = PlaylistDiff.plan(current: ["a", "b", "c", "d"], target: ["a", "c", "b", "d"])
        check("a changed rank keeps the matching top and rewrites from the first difference", swapped == .init(keep: 1, removeCount: 3, append: ["c", "b", "d"]))
        let newFirst = PlaylistDiff.plan(current: ["a", "b", "c"], target: ["z", "a", "b", "c"])
        check("a new number one rewrites the whole playlist", newFirst == .init(keep: 0, removeCount: 3, append: ["z", "a", "b", "c"]))
        check("an empty playlist is filled", PlaylistDiff.plan(current: [], target: ["a"]) == .init(keep: 0, removeCount: 0, append: ["a"]))
        check("an emptied list removes everything", PlaylistDiff.plan(current: ["a", "b"], target: []) == .init(keep: 0, removeCount: 2, append: []))
        let repeats = PlaylistDiff.droppingRepeats(["a", "b", "a", "c", "b"])
        check("a song is kept once, at its first place", repeats.ids == ["a", "b", "c"] && repeats.dropped == 2)

        let dropped = PlaylistDiff.bestPlan(current: ["a", "b", "c", "d", "e", "f"], target: ["a", "c", "e", "f"])
        check("tracks that dropped out of the middle are removed one by one, the rest stay where they are", dropped.removeIndexes == [1, 3] && dropped.append.isEmpty && PlaylistDiff.apply(dropped, to: ["a", "b", "c", "d", "e", "f"]) == ["a", "c", "e", "f"], "\(dropped)")
        let droppedAndNew = PlaylistDiff.bestPlan(current: ["a", "b", "c", "d", "e", "f"], target: ["a", "c", "e", "f", "g"])
        check("…and new tracks are added at the end in the same pass", droppedAndNew.removeIndexes == [1, 3] && droppedAndNew.append == ["g"])
        check("a tail removal is still one change, so it wins over removing one by one", PlaylistDiff.bestPlan(current: ["a", "b", "c", "d"], target: ["a", "b"]) == .init(keep: 2, removeCount: 2, append: []))
        check("a changed order still uses the tail plan", PlaylistDiff.bestPlan(current: ["a", "b", "c", "d"], target: ["a", "c", "b", "d"]).removeIndexes == nil)
        // Random lists over a small alphabet, so repeats and long shared tops both happen. The check is made independently of the
        // plan's own loop: carrying the plan out gives the target, the kept top really is shared, and no longer top would be.
        struct Lcg { var state: UInt64; mutating func next(_ bound: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % UInt64(bound)) } }
        var rng = Lcg(state: 20260101)
        var bad = 0
        var badBest = 0
        for _ in 0..<3_000 {
            let current = (0..<rng.next(9)).map { _ in String(rng.next(4)) }
            let target = (0..<rng.next(9)).map { _ in String(rng.next(4)) }
            let plan = PlaylistDiff.plan(current: current, target: target)
            let sharedTop = zip(current, target).prefix(while: { $0.0 == $0.1 }).count
            if PlaylistDiff.apply(plan, to: current) != target || plan.keep != sharedTop || plan.keep + plan.removeCount != current.count { bad += 1 }
            let best = PlaylistDiff.bestPlan(current: current, target: target)
            let bestCost = best.removalCount + best.append.count
            let tailCost = (plan.removeCount > 0 ? 1 : 0) + plan.append.count
            if PlaylistDiff.apply(best, to: current) != target || (best.removeIndexes == nil ? bestCost > plan.removeCount + plan.append.count : bestCost >= tailCost) { badBest += 1 }
        }
        check("3,000 random lists: carrying out the plan gives exactly the target, keeping the longest shared top", bad == 0, "\(bad) wrong")
        check("3,000 random lists: the best plan also gives exactly the target, and removing one by one is only used when it needs fewer changes", badBest == 0, "\(badBest) wrong")
    }

    // MARK: - The refresh, against the stand-in Music

    private static func song(_ n: Int) -> FakeMusic.Song {
        FakeMusic.Song(id: "S\(String(format: "%04d", n))", name: "Song \(n)", artist: n.isMultiple(of: 2) ? "Artist A" : "Artist B", album: "Album \(n % 7)")
    }
    private static func wanted(_ numbers: [Int]) -> [AppleMusicPlaylistTrack] {
        numbers.map { AppleMusicPlaylistTrack(artist: $0.isMultiple(of: 2) ? "Artist A" : "Artist B", track: "Song \($0)", album: "Album \($0 % 7)") }
    }
    private static func ids(_ numbers: [Int]) -> [String] { numbers.map { song($0).id } }

    @MainActor
    private static func engineChecks(_ report: (String, Bool, String) -> Void) async {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        func makeMusic(songs: Int = 300) -> FakeMusic {
            let music = FakeMusic()
            music.with { $0.library = (1...songs).map(song) }
            return music
        }

        // Not open, empty list
        do {
            let music = makeMusic()
            music.with { $0.running = false }
            let outcome = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted([1, 2])), backend: music)
            check("Music not open: nothing is attempted", outcome.status == .musicNotRunning && music.calls.isEmpty, "\(outcome.status) \(music.calls)")
            music.with { $0.running = true }
            let empty = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: []), backend: music)
            check("an empty list makes no playlist", empty.status == .emptyResult && music.calls.isEmpty)
        }

        // A playlist Music shows in an order of its own: the right songs are enough, and nothing is rewritten again and again
        AutoPlaylistEngine.readBackDelay = .zero
        do {
            let music = makeMusic()
            music.with { $0.sortsPlaylists = true }
            let top = [5, 3, 9, 1]
            var request = AutoPlaylistRequest(name: "Sorted", playlistID: nil, tracks: wanted(top))
            var outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            let playlistID = outcome.playlistID ?? ""
            check("a playlist Music returns in its own order is not reported as failed when it holds the wanted songs", outcome.status == .created && music.tracks(of: playlistID) == ids(top).sorted(), "\(outcome.status) \(outcome.detail)")
            check("…and it is remembered, and the wording says why the order may differ", outcome.cache.shownInOwnOrder && outcome.detail.contains("sort order of its own"), outcome.detail)
            request.playlistID = playlistID
            request.cache = outcome.cache
            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("the same list again is up to date: no song is removed or added again", outcome.status == .upToDate && music.count("append") == 0 && music.count("remove") == 0, "\(outcome.status) \(music.calls)")
            request.tracks = wanted([5, 3, 7, 1])
            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("a changed song is still swapped, and the playlist then holds exactly the new songs", outcome.status == .updated && Set(music.tracks(of: playlistID)) == Set(ids([5, 3, 7, 1])) && music.tracks(of: playlistID).count == 4, "\(outcome.detail) \(music.tracks(of: playlistID))")
            request.cache = outcome.cache
            music.with { $0.refuses = [song(2).id] }
            request.tracks = wanted([5, 3, 7, 2])
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("a song Music refuses to take is still a real failure, even in a sorted playlist", outcome.status == .failed, "\(outcome.status) \(outcome.detail)")
            let kept = AutoPlaylistMatchCache.decode(outcome.cache.encoded())
            check("the remembered order survives saving, and older saved data (without it) reads as false", kept.shownInOwnOrder == outcome.cache.shownInOwnOrder
                && !AutoPlaylistMatchCache.decode(Data(#"{"ids":{"a":"b"}}"#.utf8)).shownInOwnOrder && AutoPlaylistMatchCache.decode(Data(#"{"ids":{"a":"b"}}"#.utf8)).ids == ["a": "b"])
            // A playlist that does keep its order clears the flag.
            let plain = makeMusic()
            var plainRequest = AutoPlaylistRequest(name: "Plain", playlistID: nil, tracks: wanted([5, 3, 9]))
            plainRequest.cache.shownInOwnOrder = true
            var plainOutcome = await AutoPlaylistEngine.refresh(plainRequest, backend: plain)
            check("a playlist Music keeps in the order added has the flag cleared again", plainOutcome.status == .created && !plainOutcome.cache.shownInOwnOrder && plain.tracks(of: plainOutcome.playlistID ?? "") == ids([5, 3, 9]))
            plainRequest.playlistID = plainOutcome.playlistID
            plainRequest.tracks = wanted([3, 5, 9])
            plainRequest.cache = plainOutcome.cache
            plainOutcome = await AutoPlaylistEngine.refresh(plainRequest, backend: plain)
            check("…so a changed rank is still carried out in order", plainOutcome.status == .updated && plain.tracks(of: plainOutcome.playlistID ?? "") == ids([3, 5, 9]))
            plainRequest.cache.shownInOwnOrder = true
            plainOutcome = await AutoPlaylistEngine.refresh(plainRequest, backend: plain)
            check("a playlist that turns out to be in exactly the wanted order drops a flag remembered earlier, and says nothing about sorting", plainOutcome.status == .upToDate && !plainOutcome.cache.shownInOwnOrder && !plainOutcome.detail.contains("sort order"), plainOutcome.detail)
        }

        // First fill, then the same list again, then changes
        do {
            let music = makeMusic()
            let top = Array(1...120)
            var request = AutoPlaylistRequest(name: "Top", playlistID: nil, tracks: wanted(top))
            var outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            let playlistID = outcome.playlistID ?? ""
            check("first refresh makes the playlist in rank order", outcome.status == .created && music.tracks(of: playlistID) == ids(top) && outcome.trackCount == 120 && outcome.added == 120, "\(outcome.status) \(outcome.detail)")
            check("a long list is added in pieces of \(AutoPlaylistEngine.appendChunk)", music.count("append") == 3, music.calls.joined(separator: ", "))
            request.playlistID = playlistID
            request.cache = outcome.cache
            check("the match cache holds each track, and the library was read once", outcome.cache.ids.count == 120 && music.count("tracks") == 1)

            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("the same list again changes nothing and adds no song twice", outcome.status == .upToDate && music.count("append") == 0 && music.count("remove") == 0 && music.tracks(of: playlistID) == ids(top))
            check("…and does not read the library's tracks again (the cache is used, only checked against the library's IDs)", music.count("tracks") == 0 && music.count("library") == 1, music.calls.joined(separator: ", "))

            // Two tracks swap places at ranks 10 and 11
            var swapped = top
            swapped.swapAt(9, 10)
            request.tracks = wanted(swapped)
            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("a swapped rank keeps the first 9 and rewrites the rest in order", outcome.status == .updated && music.tracks(of: playlistID) == ids(swapped) && outcome.removed == 111 && outcome.added == 111, "\(outcome.removed)/\(outcome.added)")
            check("…without a repeated song", Set(music.tracks(of: playlistID)).count == music.tracks(of: playlistID).count)
            check("…and the library is untouched", music.with { $0.library.count } == 300)

            // A new number one
            let newFirst = [200] + top.dropLast()
            request.tracks = wanted(newFirst)
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("a new number one rewrites the same playlist", outcome.status == .updated && music.tracks(of: playlistID) == ids(newFirst) && outcome.playlistID == playlistID)
            check("…and it stays the one playlist", music.with { $0.playlists.count } == 1)

            // The list gets shorter
            request.tracks = wanted(Array(newFirst.prefix(40)))
            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("a shorter list only removes the tail", outcome.status == .updated && music.count("append") == 0 && music.tracks(of: playlistID) == ids(Array(newFirst.prefix(40))) && outcome.removed == 80 && outcome.added == 0)

            // A long list that only loses tracks from the middle (tracks heard) is not rewritten
            request.tracks = wanted(Array(1...30))
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            request.cache = outcome.cache
            let afterFirst = music.tracks(of: playlistID)
            var remaining = Array(1...30)
            remaining.removeAll { [4, 5, 17].contains($0) }
            request.tracks = wanted(remaining)
            music.clearCalls()
            outcome = await AutoPlaylistEngine.refresh(request, backend: music)
            check("tracks that left the middle of a list are removed one by one, with nothing added again", outcome.status == .updated && music.count("removeAt 3") == 1 && music.count("append") == 0 && music.count("remove ") == 0 && music.tracks(of: playlistID) == ids(remaining) && outcome.removed == 3 && outcome.added == 0, "\(music.calls) \(afterFirst.count)")

            // A dry run
            request.tracks = wanted(Array(1...30))
            music.clearCalls()
            let before = music.tracks(of: playlistID)
            func dryRun(_ base: AutoPlaylistRequest) async -> AutoPlaylistOutcome {
                var copy = base
                copy.dryRun = true
                return await AutoPlaylistEngine.refresh(copy, backend: music)
            }
            let dry = await dryRun(request)
            check("a dry run reports the change and makes none", dry.status == .updated && dry.added > 0 && music.tracks(of: playlistID) == before && music.count("append") == 0 && music.count("remove") == 0 && music.count("create") == 0)
            let dryNew = await dryRun(AutoPlaylistRequest(name: "Not made", playlistID: nil, tracks: wanted([1, 2])))
            check("a dry run does not make the playlist", dryNew.status == .created && music.count("create") == 0 && music.with { $0.playlists.count } == 1)
        }

        // Tracks the library doesn't have, and repeats
        do {
            let music = makeMusic(songs: 50)
            let tracks = wanted([1, 2, 900, 3, 901, 4, 2])
            let outcome = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: tracks), backend: music)
            let playlistID = outcome.playlistID ?? ""
            check("tracks not in the library are skipped and the rest keep their order", music.tracks(of: playlistID) == ids([1, 2, 3, 4]), "\(music.tracks(of: playlistID))")
            check("…they are counted and named", outcome.missing == 2 && outcome.missingSample == ["Artist A – Song 900", "Artist B – Song 901"], "\(outcome.missingSample)")
            check("a song listed twice is added once", outcome.droppedRepeats == 1 && outcome.trackCount == 4)
            check("the wording mentions both", outcome.detail.contains("2 not in your library") && outcome.detail.contains("1 repeated song left out"), outcome.detail)
            check("a missing track is not cached (and a repeated one is cached once)", outcome.cache.ids.count == 4, "\(outcome.cache.ids.count)")

            // It turns up in the library later
            music.with { $0.library.append(song(900)) }
            let again = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: tracks, cache: outcome.cache), backend: music)
            check("a track added to the library later is found on the next refresh", music.tracks(of: playlistID) == ids([1, 2, 900, 3, 4]) && again.missing == 1, "\(music.tracks(of: playlistID))")

            // Removed from the library: the cached ID is not trusted
            music.with { $0.library.removeAll { $0.id == song(3).id } }
            music.clearCalls()
            let gone = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: tracks, cache: again.cache), backend: music)
            check("a track that left the library is searched for again, not trusted from the cache", music.count("tracks") == 1 && gone.missing == 2, music.calls.joined(separator: ", "))
        }

        // Nothing found at all leaves the playlist alone
        do {
            let music = makeMusic(songs: 10)
            let first = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted([1, 2, 3])), backend: music)
            let playlistID = first.playlistID ?? ""
            let none = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([700, 701]), cache: first.cache), backend: music)
            check("a list with nothing in the library does not empty the playlist", none.status == .emptyResult && music.tracks(of: playlistID) == ids([1, 2, 3]))
        }

        // Its only song is replaced, and the update is stopped once the old one is out: the empty playlist is filled next time
        do {
            let music = makeMusic(songs: 10)
            let first = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted([1])), backend: music)
            let playlistID = first.playlistID ?? ""
            music.with { $0.cancelOnAppend = $0.appendCalls + 1 }
            let stopped = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([2]), cache: first.cache), backend: music)
            let left = music.tracks(of: playlistID)
            music.with { $0.cancelOnAppend = nil }
            let next = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([2]), cache: stopped.cache), backend: music)
            check("a playlist left empty by a stopped update is filled by the next one", stopped.status == .failed && left.isEmpty && next.status == .updated && music.tracks(of: playlistID) == ids([2]), "\(stopped.status) \(left) \(next.status)")
        }

        // The playlist is gone, or can't be changed
        do {
            let music = makeMusic()
            let gone = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: "NOPE", tracks: wanted([1, 2])), backend: music)
            check("a deleted playlist is reported, not remade", gone.status == .playlistMissing && music.count("create") == 0 && music.count("append") == 0)
            music.with { $0.playlists["SMART"] = .init(name: "Smart", tracks: ids([5]), smart: true) }
            let smart = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: "SMART", tracks: wanted([1, 2])), backend: music)
            check("a smart playlist is never changed", smart.status == .notEditable && music.tracks(of: "SMART") == ids([5]) && music.count("remove") == 0 && music.count("append") == 0)
        }

        // Things that go wrong
        do {
            let music = makeMusic()
            music.with { $0.denyAccess = true }
            let denied = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted([1])), backend: music)
            check("a refusal to control Music is reported as such", denied.status == .notAuthorized && denied.detail.contains("Automation"))

            music.with { $0.denyAccess = false }
            let first = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted([1, 2, 3, 4])), backend: music)
            let playlistID = first.playlistID ?? ""
            // The person edits the playlist in Music while a refresh is under way
            music.beforeRemove = { music.with { $0.playlists[playlistID]?.tracks.append(song(99).id) } }
            let changed = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([1, 2, 9, 8]), cache: first.cache), backend: music)
            check("a playlist edited during the refresh is not guessed at", changed.status == .failed && changed.message.contains("changed in Music"), changed.detail)
            music.beforeRemove = nil
            let healed = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([1, 2, 9, 8]), cache: changed.cache), backend: music)
            check("…and the next refresh puts it right", healed.status == .updated && music.tracks(of: playlistID) == ids([1, 2, 9, 8]))

            // Music silently refuses a track
            music.with { $0.refuses = [song(7).id] }
            let short = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([1, 2, 7, 8]), cache: healed.cache), backend: music)
            check("if Music ends up with something else, that is reported", short.status == .failed && short.message.contains("didn't match"), short.detail)
            music.with { $0.refuses = [] }
            let fixed = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: wanted([1, 2, 7, 8]), cache: short.cache), backend: music)
            check("…and the next refresh puts it right", fixed.status == .updated && music.tracks(of: playlistID) == ids([1, 2, 7, 8]))
        }

        // Stopping part way through a long list
        do {
            let music = makeMusic()
            music.with { $0.cancelOnAppend = 2 }
            let tracks = wanted(Array(1...120))
            let stopped = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: tracks), backend: music)
            let playlistID = stopped.playlistID ?? ""
            check("stopping part way is reported and keeps what was added so far", stopped.status == .failed && stopped.message.contains("Stopped") && music.tracks(of: playlistID) == ids(Array(1...50)), "\(music.tracks(of: playlistID).count)")
            let finished = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: playlistID, tracks: tracks, cache: stopped.cache), backend: music)
            check("…and the next refresh adds only the rest", finished.status == .updated && finished.added == 70 && music.tracks(of: playlistID) == ids(Array(1...120)), "\(finished.added)")
        }

        // Several hundred tracks
        do {
            let music = makeMusic(songs: 1_200)
            let big = Array(1...1_000)
            let outcome = await AutoPlaylistEngine.refresh(.init(name: "T", playlistID: nil, tracks: wanted(big)), backend: music)
            check("a thousand-track list is made in order, in \(1_000 / AutoPlaylistEngine.appendChunk) pieces", music.tracks(of: outcome.playlistID ?? "") == ids(big) && music.count("append") == 20)
        }
    }

    // MARK: - Wording, cache

    @MainActor
    private static func wordingAndCacheChecks(_ report: (String, Bool, String) -> Void) {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        typealias W = AutoPlaylistWording
        check("up to date wording", W.detail(status: .upToDate, trackCount: 100, added: 0, removed: 0, missing: 0) == "Up to date, 100 tracks.")
        check("made wording, singular", W.detail(status: .created, trackCount: 1, added: 1, removed: 0, missing: 0) == "Made with 1 track.")
        check("updated wording", W.detail(status: .updated, trackCount: 100, added: 3, removed: 1, missing: 0) == "Updated: added 3 tracks, removed 1 track, now 100 tracks.")
        check("problem statuses are marked", AutoPlaylistStatus.musicNotRunning.isProblem && AutoPlaylistStatus.emptyResult.isProblem && !AutoPlaylistStatus.upToDate.isProblem && !AutoPlaylistStatus.updated.isProblem)
        check("failed wording carries the reason", W.detail(status: .failed, trackCount: 0, added: 0, removed: 0, missing: 0, message: "no").contains("failed: no"))
        let a = AppleMusicPlaylistTrack(artist: "  Artist A ", track: "Song  1", album: "Album")
        let b = AppleMusicPlaylistTrack(artist: "artist a", track: "song 1", album: "ALBUM")
        check("a track's cache key ignores case and spacing", AutoPlaylistMatchCache.key(for: a) == AutoPlaylistMatchCache.key(for: b))
        check("…but not the album", AutoPlaylistMatchCache.key(for: a) != AutoPlaylistMatchCache.key(for: .init(artist: "Artist A", track: "Song 1", album: "Other")))
        var cache = AutoPlaylistMatchCache()
        cache.ids["k"] = "ID1"
        check("the cache survives encoding", AutoPlaylistMatchCache.decode(cache.encoded()) == cache)
        check("garbage in the cache column is an empty cache", AutoPlaylistMatchCache.decode(Data("nope".utf8)).ids.isEmpty && AutoPlaylistMatchCache.decode(nil).ids.isEmpty)
        let library = [
            LibraryTrack(id: "1", name: "Song One", artist: "Artist A", album: "Album X"),
            LibraryTrack(id: "2", name: "Song One", artist: "Artist A", album: "Album Y"),
            LibraryTrack(id: "3", name: "Täg 東京 🎵", artist: "Artist B", album: ""),
        ]
        let index = LibraryMatcher.index(library)
        func find(_ artist: String, _ track: String, _ album: String) -> String? { LibraryMatcher.find(.init(artist: artist, track: track, album: album), in: index) }
        check("matching: the song on the wanted album", find("Artist A", "Song One", "Album Y") == "2")
        check("matching: the first one when the album is not given or not found", find("Artist A", "Song One", "") == "1" && find("Artist A", "Song One", "Album Z") == "1")
        check("matching: case and the spaces at the ends are ignored", find("ARTIST a ", "  song one", "album y") == "2")
        check("matching: another artist or a longer title is not the same song", find("Artist B", "Song One", "") == nil && find("Artist A", "Song One (Live)", "") == nil)
        check("matching: other alphabets and emoji", find("Artist B", "Täg 東京 🎵", "") == "3")
        check("Music's lists of IDs are read", AppleMusicPlaylistBackend.parseList("A1,B2, C3\n") == ["A1", "B2", "C3"] && AppleMusicPlaylistBackend.parseList("  ").isEmpty)
    }

    // MARK: - Saved playlists and backups

    @MainActor
    private static func modelAndBackupChecks(_ report: (String, Bool, String) -> Void) throws {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        let container = try ModelContainer(for: AutoPlaylist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let recipe = Data("{\"kind\":\"test\"}".utf8)
        let list = AutoPlaylist(name: "Top 100 of 2026", recipeKind: "test", recipeData: recipe, sourceSummary: "Top tracks · 2026 · 100")
        context.insert(list)
        check("a new playlist has never been refreshed", list.status == .neverRun && list.lastRefreshAt == nil && list.isEnabled)

        let day = Date(timeIntervalSince1970: 1_800_000_000)
        var outcome = AutoPlaylistOutcome(status: .updated, playlistID: "PID1", trackCount: 98, added: 5, removed: 5, missing: 2, missingSample: ["Artist A – Song 9", "Artist B – Song 8"])
        outcome.cache.ids["k"] = "ID9"
        list.record(outcome, at: day)
        check("a refresh is recorded", list.status == .updated && list.playlistPersistentID == "PID1" && list.lastTrackCount == 98 && list.lastMissingCount == 2 && list.lastChangedAt == day && list.lastRefreshAt == day, list.lastDetail)
        check("…with the missing tracks named, one per line", list.lastMissingSample == "Artist A – Song 9\nArtist B – Song 8")
        check("…and the match cache kept", AutoPlaylistMatchCache.decode(list.matchCacheData).ids == ["k": "ID9"])

        let later = day.addingTimeInterval(3_600)
        list.record(AutoPlaylistOutcome(status: .musicNotRunning, playlistID: "PID1", cache: .init()), at: later)
        check("a refresh that couldn't start keeps the earlier cache and counts", AutoPlaylistMatchCache.decode(list.matchCacheData).ids == ["k": "ID9"] && list.lastTrackCount == 98 && list.lastChangedAt == day && list.lastRefreshAt == later)
        list.record(AutoPlaylistOutcome(status: .upToDate, playlistID: "PID1", trackCount: 98, cache: .init()), at: later)
        check("an up-to-date refresh does not move the changed date", list.lastChangedAt == day)

        // Backup
        let records = try NativeBackupEngine.autoPlaylistRecords(context: context)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let round = try decoder.decode([NativeBackupFormat.AutoPlaylistRecord].self, from: encoder.encode(records))
        let id = list.id
        context.delete(list)
        try context.save()
        try NativeBackupEngine.restoreAutoPlaylists(round, context: context)
        let restored = try context.fetch(FetchDescriptor<AutoPlaylist>())
        check("a backup round trip brings the playlist back", restored.count == 1 && restored[0].id == id && restored[0].name == "Top 100 of 2026" && restored[0].recipeData == recipe && restored[0].sourceSummary == "Top tracks · 2026 · 100" && restored[0].playlistPersistentID == "PID1" && restored[0].isEnabled)
        check("…refreshed from scratch (status and cache are not backed up)", restored[0].status == .neverRun && restored[0].matchCacheData == nil)
        try NativeBackupEngine.restoreAutoPlaylists(nil, context: context)
        check("an older archive without playlists leaves the current ones alone", try context.fetch(FetchDescriptor<AutoPlaylist>()).count == 1)
        try NativeBackupEngine.restoreAutoPlaylists([round[0], round[0]], context: context)
        check("a repeated playlist in an archive is restored once", try context.fetch(FetchDescriptor<AutoPlaylist>()).count == 1)
        check("the backup summary counts them", NativeBackupEngine.Summary(albums: 0, tracks: 0, customImages: 0, flaggedTracks: 0, savedQueries: 0, autoPlaylists: 2).description.contains("2 automatic playlists"))
    }


    // MARK: - Recipes, the scheduler, making a playlist

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func bump() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    private static func recipeList(_ n: Int) -> AutoPlaylistRecipe {
        .topCharts(TopChartsPlaylistRecipe(entity: .track, rangeID: "year-2026", metric: .scrobbles, rowLimit: n))
    }

    private final class SeenStates: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ value: String) { lock.withLock { items.append(value) } }
        var values: [String] { lock.withLock { items } }
    }

    @MainActor
    private static func recipeChecks(_ report: (String, Bool, String) -> Void) async throws {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        let chart = AutoPlaylistRecipe.topCharts(TopChartsPlaylistRecipe(entity: .album, rangeID: "last30", metric: .timeListened, rowLimit: 25))
        let chartBack = AutoPlaylistRecipe(kind: chart.kind, data: try chart.encodedData())
        check("a Top Charts recipe survives saving", chartBack == chart && chart.kind == "topCharts")
        var spec = QuerySpec(target: .track)
        spec.period = QueryPeriod(from: Date(timeIntervalSince1970: 1_700_000_000), to: Date(timeIntervalSince1970: 1_730_000_000))
        spec.limit = 100
        spec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        let query = AutoPlaylistRecipe.query(spec)
        check("a Query recipe survives saving", AutoPlaylistRecipe(kind: query.kind, data: try query.encodedData()) == query && query.kind == "query")
        let recent = AutoPlaylistRecipe.mostRecentMostOften(MostRecentMostOftenPlaylistRecipe(windowDays: 90, minPlays: 5, sort: .velocity, rowLimit: 50))
        check("a Most Recent, Most Often recipe survives saving", AutoPlaylistRecipe(kind: recent.kind, data: try recent.encodedData()) == recent && recent.kind == "mostRecentMostOften")
        check("…and describes itself", MostRecentMostOftenPlaylistRecipe(windowDays: 90, minPlays: 5, sort: .velocity, rowLimit: 50).summary == "Most Recent, Most Often · discovered in the last 90 days · 5+ plays · by speed · 50 rows" && MostRecentMostOftenPlaylistRecipe(windowDays: 30, minPlays: 1, sort: .plays, rowLimit: 0).summary.hasSuffix("by plays · all rows"))
        let toppers = AutoPlaylistRecipe.chartToppers(ChartToppersPlaylistRecipe(entity: .track, period: .year, metric: .scrobbles, yearRange: 0))
        check("a Chart Toppers recipe survives saving", AutoPlaylistRecipe(kind: toppers.kind, data: try toppers.encodedData()) == toppers && toppers.kind == "chartToppers")
        check("…and describes itself", toppers.summary == "Chart Toppers · #1 tracks by year · by plays · all years" && ChartToppersPlaylistRecipe(entity: .artist, period: .decade, metric: .timeListened, yearRange: 10).summary == "Chart Toppers · #1 artists by decade · by time listened · last 10 years")
        func entry(_ artist: String, _ track: String, rank: Int = 1) -> ChartTopperEntry {
            ChartTopperEntry(id: "\(artist)\(track)\(rank)", rank: rank, name: track, artist: artist, album: nil, metricValue: 10, imageURL: nil, loved: false, flagged: false, exportTrack: .init(artist: artist, track: track, album: ""))
        }
        func period(_ label: String, _ entries: [ChartTopperEntry]) -> ChartTopperPeriod { ChartTopperPeriod(id: label, label: label, start: Date(), entries: entries) }
        let toppersTracks = ChartToppersReader.playlistTracks(periods: [
            period("1999", [entry("Artist A", "Song 1"), entry("Artist B", "Song 2", rank: 2)]), period("2000", [entry("Artist B", "Song 2")]),
            period("2001", [entry("artist a", "SONG 1")]), period("2002", []), period("2003", [entry("Artist C", "Song 3")]),
        ])
        check("Chart Toppers: each period's number one, a track once however many periods it won, empty periods skipped", toppersTracks.map(\.track) == ["Song 1", "Song 2", "Song 3"], "\(toppersTracks.map(\.track))")
        let flaggedRecipe = FlaggedTracksPlaylistRecipe(sort: .mostPlayed, rowLimit: 25, lovedOnly: true, searchText: "live")
        let flagged = AutoPlaylistRecipe.flaggedTracks(flaggedRecipe)
        check("a Flagged Tracks recipe survives saving", AutoPlaylistRecipe(kind: flagged.kind, data: try flagged.encodedData()) == flagged && flagged.kind == "flaggedTracks")
        check("…and describes itself", flaggedRecipe.summary == "Flagged Tracks · most played · loved only · matching “live” · 25 rows" && FlaggedTracksPlaylistRecipe(sort: .recentlyFlagged, rowLimit: 0, lovedOnly: false, searchText: "").summary == "Flagged Tracks · recently flagged · all rows")
        func flaggedRow(_ artist: String, _ track: String, album: String?, plays: Int, flagged day: Int, last: Int?) -> FlaggedTrackRow {
            FlaggedTrackRow(id: "\(artist)\(track)", artist: artist, track: track, album: album, flaggedAt: Date(timeIntervalSince1970: Double(day) * 86_400), playCount: plays, lastPlayed: last.map { Date(timeIntervalSince1970: Double($0) * 86_400) }, imageURL: nil)
        }
        let flaggedRows = [
            flaggedRow("Artist A", "Song 1", album: "Album X", plays: 5, flagged: 1, last: 10), flaggedRow("Artist B", "Song 2 (Live)", album: nil, plays: 9, flagged: 3, last: 4),
            flaggedRow("Artist C", "Song 3", album: "Live Album", plays: 2, flagged: 2, last: nil), flaggedRow("Artist D", "Song 4", album: "Album Y", plays: 7, flagged: 4, last: 8),
        ]
        let lovedPairs: Set<String> = ["Artist A|Song 1", "Artist B|Song 2 (Live)"]
        func visible(_ search: String, loved: Bool, _ sort: FlaggedTracksSort, limit: Int) -> [String] {
            FlaggedTracksEngine.visible(flaggedRows, searchText: search, lovedOnly: loved, sort: sort, rowLimit: limit, isLoved: { lovedPairs.contains("\($0)|\($1)") }).map(\.track)
        }
        check("flagged: by default newest flag first", visible("", loved: false, .recentlyFlagged, limit: 0) == ["Song 4", "Song 2 (Live)", "Song 3", "Song 1"])
        check("flagged: most played first", visible("", loved: false, .mostPlayed, limit: 0) == ["Song 2 (Live)", "Song 4", "Song 1", "Song 3"])
        check("flagged: the search reads the title and the album", visible("live", loved: false, .recentlyFlagged, limit: 0) == ["Song 2 (Live)", "Song 3"])
        check("flagged: loved only", visible("", loved: true, .artist, limit: 0) == ["Song 1", "Song 2 (Live)"])
        check("flagged: the row limit applies after sorting", visible("", loved: false, .mostPlayed, limit: 2) == ["Song 2 (Live)", "Song 4"])
        let flaggedTracks = FlaggedTracksEngine.playlistTracks(Array(flaggedRows.prefix(2)))
        check("flagged: the playlist has each row's album, empty when there is none", flaggedTracks.map(\.album) == ["Album X", ""] && flaggedTracks.map(\.artist) == ["Artist A", "Artist B"])
        let goalID = UUID()
        let goalRecipe = GoalPlaylistRecipe(goalID: goalID, filter: .neverPlayed, sort: .oldestLoved, search: "live")
        let goalList = AutoPlaylistRecipe.goalRemaining(goalRecipe)
        check("a Goal recipe survives saving (it keeps the goal's ID, not a copy)", AutoPlaylistRecipe(kind: goalList.kind, data: try goalList.encodedData()) == goalList && goalList.kind == "goalRemaining")
        check("…and describes itself", goalRecipe.summary(goalTitle: "Hear them all") == "Goal “Hear them all” · still to hear · never played · matching “live” · oldest loved" && GoalPlaylistRecipe(goalID: goalID, filter: .all, sort: .recentlyLoved, search: "").summary(goalTitle: "G") == "Goal “G” · still to hear · recently loved")
        let loveA = GoalLove(key: "a", artist: "Artist A", track: "Song 1", lovedAt: nil), loveB = GoalLove(key: "b", artist: "Artist B", track: "Song 2", lovedAt: nil)
        let goalTracks = GoalRemainingList.playlistTracks([loveB, loveA], history: ["a": GoalTrackHistory(plays: 3, lastPlayed: nil, album: "Album X", imageURL: nil)])
        check("a goal's playlist keeps the list's order and each track's album, empty when never played", goalTracks.map(\.track) == ["Song 2", "Song 1"] && goalTracks.map(\.album) == ["", "Album X"], "\(goalTracks)")
        let entityRecipe = EntityTracksPlaylistRecipe(artist: "Artist A", album: nil, rangeID: "year-2025", metric: .scrobbles, sort: .recentlyPlayed, ascending: true)
        let entityList = AutoPlaylistRecipe.entityTracks(entityRecipe)
        check("an artist's tracks recipe survives saving", AutoPlaylistRecipe(kind: entityList.kind, data: try entityList.encodedData()) == entityList && entityList.kind == "entityTracks")
        check("…and describes itself, with the period's name", entityList.summary == "Artist A · tracks played in 2025 · recently played, reversed" && AutoPlaylistRecipe.entityTracks(EntityTracksPlaylistRecipe(artist: "Artist A", album: "Album X", rangeID: "last30", metric: .scrobbles, sort: .mostPlayed, ascending: nil)).summary == "Artist A – Album X · tracks played in Last 30 days · most played", entityList.summary)
        check("period names come from the preset IDs", DateRangePresets.label(forID: "year-1999") == "1999" && DateRangePresets.label(forID: "ytd") == "Year to date" && DateRangePresets.label(forID: "nope") == nil)
        let missingRecipe = MissingDataPlaylistRecipe(fieldID: "duration", fieldLabel: "Duration", sort: .plays, rowLimit: 100)
        let missingList = AutoPlaylistRecipe.missingData(missingRecipe)
        check("a Missing Data recipe survives saving", AutoPlaylistRecipe(kind: missingList.kind, data: try missingList.encodedData()) == missingList && missingList.kind == "missingData")
        check("…and describes itself", missingRecipe.summary == "Missing Data · tracks missing duration · play count · 100 rows", missingRecipe.summary)
        func missingRow(_ artist: String, _ name: String, plays: Int, album: String?) -> MissingDataRow {
            MissingDataRow(id: QueryEntityID(target: .track, artist: artist, name: name), target: .track, artist: artist, name: name, bucket: .missing, imageURL: nil, album: album, plays: plays, lastPlayed: nil)
        }
        let missingRows = [missingRow("Artist A", "Song B", plays: 2, album: "Album X"), missingRow("Artist B", "Song A", plays: 9, album: nil), missingRow("Artist C", "Song C", plays: 5, album: nil)]
        let missingVisible = MissingDataEngine.visible(missingRows, sort: .plays, rowLimit: 2)
        check("missing data: the row limit applies after sorting", missingVisible.map(\.name) == ["Song A", "Song C"], "\(missingVisible.map(\.name))")
        check("missing data: the playlist has each row's album, empty when there is none", MissingDataEngine.playlistTracks(Array(missingRows.prefix(2))).map(\.album) == ["Album X", ""])
        check("an unknown kind or damaged data is not a recipe", AutoPlaylistRecipe(kind: "other", data: Data()) == nil && AutoPlaylistRecipe(kind: "topCharts", data: Data("x".utf8)) == nil && AutoPlaylistRecipe(kind: "query", data: Data("x".utf8)) == nil)
        let list = AutoPlaylist(name: "L", recipeKind: chart.kind, recipeData: try chart.encodedData(), sourceSummary: "s")
        check("a saved playlist gives its recipe back", AutoPlaylistRecipe(playlist: list) == chart)
        // View Query: only a playlist that follows a query has one to show, and it is exactly the saved spec.
        do {
            var followed = QuerySpec(target: .track)
            followed.limit = 25
            let queryRecipe = AutoPlaylistRecipe.query(followed)
            let queryList = AutoPlaylist(name: "Q", recipeKind: queryRecipe.kind, recipeData: try queryRecipe.encodedData(), sourceSummary: "Query")
            check("View Query: a query playlist shows the query it follows", AutoPlaylistRowText.querySpec(queryList) == followed)
            check("View Query: a chart playlist has no query to show", AutoPlaylistRowText.querySpec(list) == nil)
            let damaged = AutoPlaylist(name: "D", recipeKind: queryRecipe.kind, recipeData: Data("x".utf8), sourceSummary: "Query")
            check("View Query: a query playlist whose recipe can't be read offers none", AutoPlaylistRowText.querySpec(damaged) == nil)
        }

        // Query rows become tracks in the order the query lists them; a row with no artist is left out
        func row(_ artist: String, _ name: String) -> QueryRow { QueryRow(entity: QueryEntity(id: QueryEntityID(target: .track, artist: artist, name: name)), cells: [:]) }
        let rows = [row("Artist A", "Song 2"), row("Artist B", "Song 1"), row("", "No Artist")]
        let result = QueryResult(
            rows: rows, columns: [], matchedCount: 3, universeCount: 3, pending: [], pendingEntities: [:],
            entityInfo: [rows[0].id: .init(imageURL: nil, album: "Album X")]
        )
        let tracks = AutoPlaylistSources.queryTracks(result)
        check("a track Query's rows are the playlist, in order, with their albums", tracks.map(\.track) == ["Song 2", "Song 1"] && tracks.map(\.album) == ["Album X", ""], "\(tracks)")

        // An album or artist query runs end to end: the tracks played from each row, one row after another, most played first within it
        let plays: [(String, String, String, Int)] = [
            ("Artist A", "Album One", "Song 1", 3), ("Artist A", "Album One", "Song 2", 1), ("Artist B", "Album Two", "Song 3", 2),
            ("Artist C", "Album Three", "Song 4", 1), ("Artist A", "Album Four", "Song 5", 1),
        ]
        let container = try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        var second = 1_700_000_000.0
        for (artist, album, song, count) in plays {
            for _ in 0..<count {
                container.mainContext.insert(Scrobble(artistName: artist, albumName: album, trackName: song, imageURL: nil, playedAt: Date(timeIntervalSince1970: second), lastConfirmedAt: Date(timeIntervalSince1970: second)))
                second += 600
            }
        }
        try container.mainContext.save()
        await ScrobbleHistoryCache.shared.invalidate()
        var albumSpec = QuerySpec(target: .album)
        albumSpec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        albumSpec.limit = 2
        let albumTracks = try await AutoPlaylistSources.tracks(for: .query(albumSpec), container: container, popularity: nil)
        check("an album query makes the tracks played from each album, in the album order and most played first", albumTracks.map(\.track) == ["Song 1", "Song 2", "Song 3"] && albumTracks.map(\.album) == ["Album One", "Album One", "Album Two"], "\(albumTracks)")
        var artistSpec = QuerySpec(target: .artist)
        artistSpec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        artistSpec.limit = 2
        let artistTracks = try await AutoPlaylistSources.tracks(for: .query(artistSpec), container: container, popularity: nil)
        check("an artist query makes the tracks played from each artist, in the artist order", artistTracks.map(\.track) == ["Song 1", "Song 2", "Song 5", "Song 3"], "\(artistTracks.map(\.track))")
        do {
            _ = try await AutoPlaylistSources.tracks(for: .query(QuerySpec(target: .session)), container: container, popularity: nil)
            check("a query of sessions is refused", false)
        } catch { check("a query of sessions is refused", error.localizedDescription == "The query doesn't list tracks, albums or artists.", error.localizedDescription) }
        await ScrobbleHistoryCache.shared.invalidate()
    }

    @MainActor
    private static func schedulerChecks(_ report: (String, Bool, String) -> Void) async throws {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        func makeContainer() throws -> ModelContainer { try ModelContainer(for: AutoPlaylist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)) }
        func makeMusic() -> FakeMusic {
            let music = FakeMusic()
            music.with { $0.library = (1...300).map(song) }
            return music
        }
        func insert(_ container: ModelContainer, name: String, recipe: AutoPlaylistRecipe?, enabled: Bool = true, offset: TimeInterval = 0) throws -> AutoPlaylist {
            let list = AutoPlaylist(
                name: name, recipeKind: recipe?.kind ?? "gone", recipeData: try recipe?.encodedData() ?? Data("?".utf8), sourceSummary: name,
                isEnabled: enabled, createdAt: Date(timeIntervalSince1970: 1_800_000_000 + offset)
            )
            container.mainContext.insert(list)
            return list
        }

        // Several playlists with different fates
        do {
            let container = try makeContainer()
            let music = makeMusic()
            let a = try insert(container, name: "A", recipe: recipeList(10), offset: 0)
            let b = try insert(container, name: "B", recipe: recipeList(5), enabled: false, offset: 1)
            let c = try insert(container, name: "C", recipe: nil, offset: 2)
            let d = try insert(container, name: "D", recipe: recipeList(7), offset: 3)
            let calls = Counter()
            let provider: AutoPlaylistScheduler.TrackProvider = { recipe in
                calls.bump()
                guard case .topCharts(let chart) = recipe else { return [] }
                if chart.rowLimit == 7 { throw AutoPlaylistSources.SourceError.rangeGone }
                return wanted(Array(1...chart.rowLimit))
            }
            let scheduler = AutoPlaylistScheduler()
            await scheduler.refreshAll(container: container, reason: "check", backend: music, trackProvider: provider)
            check("a playlist is made and remembered on its first refresh", a.status == .created && !a.playlistPersistentID.isEmpty && music.tracks(of: a.playlistPersistentID) == ids(Array(1...10)), a.lastDetail)
            check("a playlist that is switched off is left alone", b.status == .neverRun && b.lastRefreshAt == nil)
            check("a recipe that can't be read is reported", c.status == .failed && c.lastDetail.contains("can't be read"), c.lastDetail)
            check("a list that can't run is reported with the reason, and the others still ran", d.status == .failed && d.lastDetail.contains("no longer available") && a.status == .created, d.lastDetail)
            check("only the playlists switched on ran", calls.count == 2, "\(calls.count)")
            check("no other playlist was made in Music", music.with { $0.playlists.count } == 1)

            await scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: provider)
            check("the next round finds nothing to change", a.status == .upToDate && music.tracks(of: a.playlistPersistentID) == ids(Array(1...10)))
            check("…and the cache saved the library read", music.count("tracks") == 1, "\(music.count("tracks"))")

            // The list changes: a new number one
            let shifted: AutoPlaylistScheduler.TrackProvider = { recipe in
                guard case .topCharts(let chart) = recipe, chart.rowLimit == 10 else { throw AutoPlaylistSources.SourceError.rangeGone }
                return wanted([200] + Array(1...9))
            }
            await scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: shifted)
            check("a changed list is carried into the same playlist", a.status == .updated && music.tracks(of: a.playlistPersistentID) == ids([200] + Array(1...9)) && music.with { $0.playlists.count } == 1)
            check("…and its record says when it changed", a.lastChangedAt != nil && a.lastTrackCount == 10)

            // Music not open: nothing is computed
            music.with { $0.running = false }
            let before = calls.count
            await scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: provider)
            check("with Music closed the lists are not even run", calls.count == before && a.status == .musicNotRunning && a.lastTrackCount == 10)
            music.with { $0.running = true }

            // The playlist is deleted in Music
            music.with { $0.playlists.removeAll() }
            await scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: provider)
            check("a playlist deleted in Music is reported, not remade", a.status == .playlistMissing && music.with { $0.playlists.count } == 0, a.lastDetail)

            // Refresh Now works on a switched-off playlist too
            await scheduler.refresh(b, container: container, backend: music, trackProvider: provider)
            check("Refresh Now runs a playlist even when it is switched off", b.status == .created && music.with { $0.playlists.count } == 1)

            let tally = AutoPlaylistScheduler.Tally(updated: 1, upToDate: 2, attention: 1)
            check("a round is described without names", tally.summary == "1 updated, 2 already up to date, 1 need attention" && AutoPlaylistScheduler.Tally().summary == "nothing to do")
        }

        // Which playlists a round touches: only those whose list could have changed
        do {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            // Noon UTC, so an hour or a minute earlier is the same day in any time zone the check might run in.
            let today = Date(timeIntervalSince1970: 1_800_014_400)
            let sameDay = today.addingTimeInterval(-3_600)
            let yesterday = today.addingTimeInterval(-86_400)
            func list(_ status: AutoPlaylistStatus, refreshed: Date?) -> AutoPlaylist {
                let item = AutoPlaylist(name: "L", recipeKind: "topCharts", recipeData: Data(), sourceSummary: "s")
                item.lastStatus = status.rawValue
                item.lastRefreshAt = refreshed
                return item
            }
            func needs(_ item: AutoPlaylist, plays: Bool = false, loved: Bool = false) -> Bool {
                AutoPlaylistScheduler.needsRefresh(item, scrobblesChanged: plays, lovedChanged: loved, now: today, calendar: calendar)
            }
            let settled = list(.upToDate, refreshed: sameDay)
            check("a playlist refreshed today whose last refresh went through is left alone when nothing changed", !needs(settled))
            check("…but not when the plays changed", needs(settled, plays: true))
            check("…or the loved tracks changed", needs(settled, loved: true))
            check("a playlist last refreshed yesterday is refreshed (a window moves on with the date)", needs(list(.upToDate, refreshed: yesterday)))
            check("a playlist that has never been refreshed is", needs(list(.neverRun, refreshed: nil)))
            check("a playlist whose last refresh had a problem is retried", needs(list(.musicNotRunning, refreshed: sameDay)) && needs(list(.failed, refreshed: sameDay)) && needs(list(.playlistMissing, refreshed: sameDay)))
            check("one that changed things last time is left alone too, if nothing changed since", !needs(list(.updated, refreshed: sameDay)) && !needs(list(.created, refreshed: sameDay)))

            // And through a round
            let container = try makeContainer()
            let music = makeMusic()
            let item = try insert(container, name: "A", recipe: recipeList(5))
            item.lastStatus = AutoPlaylistStatus.upToDate.rawValue
            item.lastRefreshAt = today.addingTimeInterval(-60)
            item.playlistPersistentID = "PID"
            let calls = Counter()
            let provider: AutoPlaylistScheduler.TrackProvider = { _ in calls.bump(); return wanted([1, 2, 3, 4, 5]) }
            let scheduler = AutoPlaylistScheduler()
            let work = BackgroundWorkStore()
            scheduler.work = work
            await scheduler.refreshAll(container: container, reason: "check", now: today, backend: music, trackProvider: provider)
            check("a sync that changed nothing costs nothing: the list isn't run, Music isn't asked, nothing shows", calls.count == 0 && music.calls.isEmpty && !work.isVisible, "\(calls.count) \(music.calls)")
            scheduler.noteChanges(scrobbles: true)
            music.with { $0.playlists["PID"] = .init(name: "A", tracks: ids([1, 2, 3, 4, 5]), smart: false) }
            await scheduler.refreshAll(container: container, reason: "check", now: today, backend: music, trackProvider: provider)
            check("a sync that added plays runs it", calls.count == 1 && item.status == .upToDate)
            await scheduler.refreshAll(container: container, reason: "check", now: today, backend: music, trackProvider: provider)
            check("the note of a change is used once: the next sync with nothing new does nothing", calls.count == 1)
            scheduler.noteChanges(loved: false)
            await scheduler.refreshAll(container: container, reason: "check", now: today, backend: music, trackProvider: provider)
            check("a loved check that found nothing is not a change", calls.count == 1)
            scheduler.noteChanges(loved: true)
            await scheduler.refreshAll(container: container, reason: "check", now: today, backend: music, trackProvider: provider)
            check("a loved check that found something is", calls.count == 2)
            await scheduler.refreshAll(container: container, reason: "check", everything: true, now: today, backend: music, trackProvider: provider)
            check("Refresh All Now runs everything regardless", calls.count == 3)
        }

        // Stored values a list can be made from change (popularity, tags, lengths, flags…)
        do {
            func needsWithLookups(_ item: AutoPlaylist) -> Bool {
                AutoPlaylistScheduler.needsRefresh(item, scrobblesChanged: false, lovedChanged: false, lookupsChanged: true, now: Date(timeIntervalSince1970: 1_800_014_400))
            }
            let settled = AutoPlaylist(name: "L", recipeKind: "topCharts", recipeData: Data(), sourceSummary: "s")
            settled.lastStatus = AutoPlaylistStatus.upToDate.rawValue
            settled.lastRefreshAt = Date(timeIntervalSince1970: 1_800_014_400 - 60)
            check("a change in stored lookups makes a settled playlist due", needsWithLookups(settled))

            // Which saves count: a flag or a length yes, the playlists' own records no
            let container = try ModelContainer(for: AutoPlaylist.self, FlaggedTrack.self, TrackDurationCacheEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let context = ModelContext(container)
            final class Saves: @unchecked Sendable { var notes: [Notification] = []; let lock = NSLock() }
            let saves = Saves()
            let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { note in saves.lock.withLock { saves.notes.append(note) } }
            context.insert(AutoPlaylist(name: "Mine", recipeKind: "topCharts", recipeData: Data(), sourceSummary: "s"))
            try context.save()
            context.insert(FlaggedTrack(artist: "Artist A", track: "Song 1", album: nil, flaggedAt: Date()))
            try context.save()
            NotificationCenter.default.removeObserver(token)
            let notes = saves.lock.withLock { saves.notes }
            check("saving a playlist record is not a change in what lists are made of, saving a flag is", notes.count == 2 && !AutoPlaylistScheduler.isRelevantSave(notes[0]) && AutoPlaylistScheduler.isRelevantSave(notes[1]), "\(notes.count)")

            // The names of the changed kinds of record, as the automatic playlists read them
            if notes.count == 2 {
                check("a save says which kinds of record it inserted", notes[0].savedEntityNames == ["AutoPlaylist"] && notes[1].savedEntityNames == ["FlaggedTrack"], "\(notes.map(\.savedEntityNames))")
                check("a save is matched against a set of kinds", notes[1].savedAnyEntity(in: ["Track", "FlaggedTrack"]) && !notes[1].savedAnyEntity(in: ["Scrobble", "Album"]) && !notes[0].savedAnyEntity(in: []))
                check("the lists are not found under a ModelContext.NotificationKey (why the names are read as strings)", notes[1].userInfo?[ModelContext.NotificationKey.insertedIdentifiers] == nil && notes[1].userInfo?["inserted"] != nil)
            }
            let flagged = try context.fetch(FetchDescriptor<FlaggedTrack>())
            let updateToken = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { note in saves.lock.withLock { saves.notes.append(note) } }
            flagged.first?.track = "Song 2"
            try context.save()
            context.delete(flagged[0])
            try context.save()
            context.insert(TrackDurationCacheEntry(cacheKey: "artist a|song 1", seconds: 200, cachedAt: Date()))
            try context.save()
            NotificationCenter.default.removeObserver(updateToken)
            let laterNotes = saves.lock.withLock { Array(saves.notes.dropFirst(notes.count)) }
            check("a save says which kinds of record it updated and which it deleted", laterNotes.count == 3 && laterNotes[0].savedEntityNames == ["FlaggedTrack"] && laterNotes[1].savedEntityNames == ["FlaggedTrack"], "\(laterNotes.map(\.savedEntityNames))")
            // What a ranking by time listened saves while it loads must not look like a change in the ranking
            check("saving a track length names only the length, which no screen reloads for", laterNotes.count == 3 && laterNotes[2].savedEntityNames == ["TrackDurationCacheEntry"] && !laterNotes[2].savedAnyEntity(in: ["Scrobble", "Artist", "Album", "Track"]), "\(laterNotes.map(\.savedEntityNames))")
            check("a notification that is not a save names nothing", Notification(name: .NSSystemClockDidChange).savedEntityNames.isEmpty)

            // A save made on a background thread (the sync's own) reaches the app on the main thread, once, and only when it is relevant
            final class Received: @unchecked Sendable {
                private let lock = NSLock()
                private var items: [Bool] = []
                func add(_ onMain: Bool) { lock.withLock { items.append(onMain) } }
                var values: [Bool] { lock.withLock { items } }
            }
            let received = Received()
            let subscription = AutoPlaylistScheduler.relevantSavePublisher().sink { received.add(Thread.isMainThread) }
            let backgroundContainer = try ModelContainer(for: AutoPlaylist.self, FlaggedTrack.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            try await Task.detached {
                let backgroundContext = ModelContext(backgroundContainer)
                backgroundContext.insert(AutoPlaylist(name: "Mine", recipeKind: "topCharts", recipeData: Data(), sourceSummary: "s"))
                try backgroundContext.save()
                backgroundContext.insert(FlaggedTrack(artist: "Artist A", track: "Song 1", album: nil, flaggedAt: Date()))
                try backgroundContext.save()
            }.value
            try await Task.sleep(for: .milliseconds(300))
            subscription.cancel()
            check("a save made on a background thread is passed on once, on the main thread, and only when it is relevant", received.values == [true], "\(received.values)")

            // A burst of saves makes one round after a quiet moment, not one each, and not while a sync is running
            let appContainer = try makeContainer()
            let music = makeMusic()
            let item = try insert(appContainer, name: "A", recipe: recipeList(4))
            item.lastStatus = AutoPlaylistStatus.upToDate.rawValue
            item.lastRefreshAt = Date()
            item.playlistPersistentID = "PID"
            music.with { $0.playlists["PID"] = .init(name: "A", tracks: ids([1, 2, 3, 4]), smart: false) }
            let calls = Counter()
            let provider: AutoPlaylistScheduler.TrackProvider = { _ in calls.bump(); return wanted([1, 2, 3, 4]) }
            let scheduler = AutoPlaylistScheduler()
            scheduler.lookupQuietPeriod = .milliseconds(150)
            for _ in 0..<5 {
                scheduler.lookupsDidChange(container: appContainer, backend: music, trackProvider: provider)
                try await Task.sleep(for: .milliseconds(30))
            }
            check("nothing runs while the saves keep coming", calls.count == 0)
            try await Task.sleep(for: .milliseconds(500))
            check("a burst of saves makes one round once it goes quiet", calls.count == 1, "\(calls.count)")
            scheduler.syncIsRunning = true
            scheduler.lookupsDidChange(container: appContainer, backend: music, trackProvider: provider)
            try await Task.sleep(for: .milliseconds(450))
            check("while a sync is running the round waits for the sync's own", calls.count == 1, "\(calls.count)")
            scheduler.syncIsRunning = false
            let none = try makeContainer()
            let noneCalls = Counter()
            scheduler.lookupsDidChange(container: none, backend: music, trackProvider: { _ in noneCalls.bump(); return [] })
            try await Task.sleep(for: .milliseconds(450))
            check("with no automatic playlists a save schedules nothing", noneCalls.count == 0)
        }

        // The status line under the toolbar: how many playlists are left, then nothing
        do {
            let container = try makeContainer()
            let music = makeMusic()
            _ = try insert(container, name: "A", recipe: recipeList(3), offset: 0)
            _ = try insert(container, name: "B", recipe: recipeList(4), offset: 1)
            let work = BackgroundWorkStore()
            let scheduler = AutoPlaylistScheduler()
            scheduler.work = work
            let seen = SeenStates()
            let provider: AutoPlaylistScheduler.TrackProvider = { recipe in
                seen.add(work.active[.playlists].map { "\($0.remaining) of \($0.total)" } ?? "none")
                guard case .topCharts(let chart) = recipe else { return [] }
                return wanted(Array(1...chart.rowLimit))
            }
            await scheduler.refreshAll(container: container, reason: "check", backend: music, trackProvider: provider)
            check("the status line counts the playlists down while a round runs", seen.values == ["2 of 2", "1 of 2"], "\(seen.values)")
            check("…and clears when it ends", work.active[.playlists] == nil && !work.isVisible)

            music.with { $0.running = false }
            let closed = SeenStates()
            await scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: { _ in closed.add("ran"); return [] })
            check("with Music closed there is nothing to show", closed.values.isEmpty && !work.isVisible)
            music.with { $0.running = true }

            let list = try container.mainContext.fetch(FetchDescriptor<AutoPlaylist>(sortBy: [SortDescriptor(\.createdAt)]))[0]
            let single = SeenStates()
            await scheduler.refresh(list, container: container, backend: music, trackProvider: { _ in single.add(work.active[.playlists].map { "\($0.remaining) of \($0.total)" } ?? "none"); return wanted([1, 2, 3]) })
            check("Refresh Now shows its one playlist and clears", single.values == ["1 of 1"] && !work.isVisible, "\(single.values)")
        }

        // Two syncs finishing together: the second round waits for the first and runs once after it
        do {
            let container = try makeContainer()
            let music = makeMusic()
            let list = try insert(container, name: "A", recipe: recipeList(6))
            let calls = Counter()
            let provider: AutoPlaylistScheduler.TrackProvider = { _ in
                calls.bump()
                try await Task.sleep(for: .milliseconds(40))
                return wanted(Array(1...6))
            }
            let scheduler = AutoPlaylistScheduler()
            async let first: Void = scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: provider)
            async let second: Void = scheduler.refreshAll(container: container, reason: "check", everything: true, backend: music, trackProvider: provider)
            _ = await (first, second)
            check("overlapping rounds never overlap: two rounds, one after the other", calls.count == 2 && !scheduler.isRefreshing && list.status == .upToDate, "\(calls.count) \(list.status)")
        }

        // No playlists, nothing happens
        do {
            let container = try makeContainer()
            let music = makeMusic()
            let calls = Counter()
            await AutoPlaylistScheduler().refreshAll(container: container, reason: "check", backend: music, trackProvider: { _ in calls.bump(); return [] })
            check("with no automatic playlists a sync costs nothing", calls.count == 0 && music.calls.isEmpty)
        }

        // Making a playlist from a dialog
        do {
            let container = try makeContainer()
            let music = makeMusic()
            let context = container.mainContext
            let made = try await AutoPlaylistCreator.create(name: "Top 5", recipe: recipeList(5), summary: "Top tracks · 2026", tracks: wanted([3, 1, 2, 5, 4]), takeOverID: nil, context: context, backend: music)
            let saved = try context.fetch(FetchDescriptor<AutoPlaylist>())
            check("a new playlist is made in rank order and saved as automatic", made.outcome.status == .created && saved.count == 1 && music.tracks(of: saved[0].playlistPersistentID) == ids([3, 1, 2, 5, 4]) && saved[0].sourceSummary == "Top tracks · 2026" && AutoPlaylistRecipe(playlist: saved[0]) == recipeList(5))

            // Taking over a playlist that is already there replaces what is in it
            music.with { $0.playlists["OLD"] = .init(name: "Mine", tracks: ids([100, 101, 3]), smart: false) }
            let taken = try await AutoPlaylistCreator.create(name: "Mine", recipe: recipeList(3), summary: "s", tracks: wanted([3, 7, 8]), takeOverID: "OLD", context: context, backend: music)
            check("taking over a playlist replaces its contents and keeps it as the same playlist", taken.outcome.status == .updated && music.tracks(of: "OLD") == ids([3, 7, 8]) && taken.list?.playlistPersistentID == "OLD" && music.with { $0.playlists.count } == 2)

            // Failures save nothing
            let before = try context.fetch(FetchDescriptor<AutoPlaylist>()).count
            music.with { $0.denyAccess = true }
            let denied = try await AutoPlaylistCreator.create(name: "X", recipe: recipeList(1), summary: "s", tracks: wanted([1]), takeOverID: nil, context: context, backend: music)
            music.with { $0.denyAccess = false }
            let empty = try await AutoPlaylistCreator.create(name: "Y", recipe: recipeList(1), summary: "s", tracks: wanted([900, 901]), takeOverID: nil, context: context, backend: music)
            let gone = try await AutoPlaylistCreator.create(name: "Z", recipe: recipeList(1), summary: "s", tracks: wanted([1]), takeOverID: "NOPE", context: context, backend: music)
            let after = try context.fetch(FetchDescriptor<AutoPlaylist>()).count
            check("a failed attempt saves no playlist", denied.list == nil && empty.list == nil && gone.list == nil && after == before)
            check("…and says why", denied.outcome.status == .notAuthorized && empty.outcome.status == .emptyResult && gone.outcome.status == .playlistMissing)
            check("the dialog gets every track that wasn't found", empty.outcome.missingAll == ["Artist A – Song 900", "Artist B – Song 901"], "\(empty.outcome.missingAll)")
        }
    }

    // MARK: - The tool

    @MainActor
    private static func toolChecks(_ report: (String, Bool, String) -> Void) async throws {
        func check(_ label: String, _ ok: Bool, _ detail: String = "") { report(label, ok, detail) }
        let descriptor = ToolDescriptor.all.first { $0.id == .autoPlaylists }
        check("the tool is on the landing page, under Create", descriptor?.category == "Create" && descriptor?.name == "Auto-Updating Playlists")
        check("its summary describes it", descriptor.map { $0.summary.localizedCaseInsensitiveContains("playlists") } == true)
        check("a Top Charts recipe describes itself", TopChartsPlaylistRecipe(entity: .track, rangeID: "year-2026", metric: .scrobbles, rowLimit: 100).summary(periodLabel: "2026") == "Top tracks · 2026 · by plays · 100 rows")
        check("…and one ranked by time listened says so", TopChartsPlaylistRecipe(entity: .album, rangeID: "last30", metric: .timeListened, rowLimit: 25).summary(periodLabel: "Last 30 days") == "Top albums · Last 30 days · by time listened · 25 rows")

        // Saved queries an automatic playlist can be made from: tracks, albums or artists, readable, by name
        func saved(_ name: String, target: QueryTarget) throws -> SavedConditionSet {
            var spec = QuerySpec(target: target)
            spec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
            return SavedConditionSet(name: name, specJSON: try spec.encoded())
        }
        let sets = [try saved("Zebra tracks", target: .track), try saved("Albums", target: .album), try saved("apple tracks", target: .track), try saved("Sessions", target: .session), try saved("Plays", target: .scrobble), SavedConditionSet(name: "Broken", specJSON: Data("x".utf8))]
        check("only saved queries of tracks, albums and artists that can run are offered, by name", AutoPlaylistStore.eligibleQueries(sets).map(\.set.name) == ["Albums", "apple tracks", "Zebra tracks"], "\(AutoPlaylistStore.eligibleQueries(sets).map(\.set.name))")

        // Stopping and making again
        let container = try ModelContainer(for: AutoPlaylist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let music = FakeMusic()
        music.with { $0.library = (1...30).map(song) }
        let recipe = recipeList(5)
        let made = try await AutoPlaylistCreator.create(name: "Kept", recipe: recipe, summary: "s", tracks: wanted([1, 2, 3, 4, 5]), takeOverID: nil, context: context, backend: music)
        guard let list = made.list else { check("a playlist can be made for the tool checks", false, made.outcome.detail); return }
        let firstID = list.playlistPersistentID
        music.with { $0.playlists.removeAll() }
        let scheduler = AutoPlaylistScheduler()
        let provider: AutoPlaylistScheduler.TrackProvider = { _ in wanted([1, 2, 3, 4, 5]) }
        await scheduler.refresh(list, container: container, backend: music, trackProvider: provider)
        check("a deleted playlist shows as missing", list.status == .playlistMissing && music.with { $0.playlists.count } == 0)
        AutoPlaylistStore.makeAgain(list)
        check("Make It Again forgets the old playlist", list.playlistPersistentID.isEmpty && list.status == .neverRun)
        await scheduler.refresh(list, container: container, backend: music, trackProvider: provider)
        check("…and the next refresh makes it again under the same name", list.status == .created && !list.playlistPersistentID.isEmpty && list.playlistPersistentID != firstID && music.with { $0.playlists[list.playlistPersistentID]?.name } == "Kept" && music.tracks(of: list.playlistPersistentID) == ids([1, 2, 3, 4, 5]))
        let keptTracks = music.tracks(of: list.playlistPersistentID)
        try AutoPlaylistStore.stopUpdating(list, context: context)
        check("Stop Updating forgets the list and leaves the playlist in Music as it is", try context.fetch(FetchDescriptor<AutoPlaylist>()).isEmpty && music.with { $0.playlists.count } == 1 && music.tracks(of: music.with { Array($0.playlists.keys) }[0]) == keptTracks)

        // The icon and colour of each source
        let styles = AutoPlaylistSourceStyle.allKinds.map { AutoPlaylistSourceStyle.of(kind: $0) }
        check("every kind of list has its own icon, colour and name", Set(styles.map(\.symbol)).count == styles.count && Set(styles.map { "\($0.color)" }).count == styles.count && Set(styles.map(\.name)).count == styles.count, "\(styles.map(\.name))")
        let statusColors: [Color] = [.green, .orange, .red]
        check("none of them is a status colour (green, orange, red)", styles.allSatisfy { style in !statusColors.contains(style.color) })
        check("an unknown kind gets a plain playlist icon", AutoPlaylistSourceStyle.of(kind: "future").symbol == "music.note.list" && AutoPlaylistSourceStyle.of(kind: "future").name == "Playlist")
        check("the tools' icons are the ones on the Tools page", AutoPlaylistSourceStyle.of(kind: "goalRemaining").symbol == ToolDescriptor.all.first { $0.id == .goals }?.systemImage && AutoPlaylistSourceStyle.of(kind: "query").symbol == ToolDescriptor.query.systemImage)

        // The words on a row
        let row = AutoPlaylist(name: "R", recipeKind: "topCharts", recipeData: Data(), sourceSummary: "s")
        check("a new row says it has not been refreshed", AutoPlaylistRowText.status(row) == "Not refreshed yet." && AutoPlaylistRowText.times(row) == nil)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        row.record(AutoPlaylistOutcome(status: .updated, playlistID: "P", trackCount: 10, added: 2, removed: 2), at: now.addingTimeInterval(-3_600))
        let times = AutoPlaylistRowText.times(row, now: now) ?? ""
        check("a refreshed row says when, and when it last changed", times.hasPrefix("Last refreshed ") && times.contains("changed"), times)
        row.isEnabled = false
        check("a switched-off row says so", AutoPlaylistRowText.status(row).hasPrefix("Switched off"))
    }

    // MARK: - Real data, no Music

    /// On a copy of a real store (Offline mode on): runs a Top Charts recipe and a Query recipe for the last full year and checks the
    /// tracks against an independent count of that year's plays. Nothing is sent to Music.
    @MainActor
    private static func sourceDump(container: ModelContainer) async throws {
        var failures = 0
        func check(_ label: String, _ ok: Bool, _ detail: String = "") {
            print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
            if !ok { failures += 1 }
        }
        let calendar = AppCalendars.listening
        let year = calendar.component(.year, from: Date()) - 1
        let range = DateRange(
            from: calendar.date(from: DateComponents(year: year, month: 1, day: 1))!,
            to: calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))!.addingTimeInterval(-1)
        )
        let plays = try await ScrobbleHistoryCache.shared.snapshots(container: container).filter { $0.playedAt >= range.from && $0.playedAt <= range.to }
        print("year \(year): \(plays.count) plays")
        guard !plays.isEmpty else { print("no plays in that year"); HeadlessTask.finish(1) }
        func songKey(_ artist: String, _ title: String) -> String { "\(TextNormalization.artistIdentityKey(artist))\u{0}\(TextNormalization.normalizeTrackTitle(title))" }
        var counts: [String: Int] = [:]
        for play in plays { counts[songKey(play.artistName, play.trackName), default: 0] += 1 }
        let ranked = counts.values.sorted(by: >)

        func verify(_ label: String, _ tracks: [AppleMusicPlaylistTrack], limit: Int) {
            let listed = tracks.map { counts[songKey($0.artist, $0.track)] ?? 0 }
            let nonIncreasing = zip(listed, listed.dropFirst()).allSatisfy { $0 >= $1 }
            let expectedCount = min(limit, ranked.count)
            let boundary = listed.last ?? 0
            // nothing outside the list may have more plays than the last track inside it
            let listedKeys = Set(tracks.map { songKey($0.artist, $0.track) })
            let outsiders = counts.filter { !listedKeys.contains($0.key) && $0.value > boundary }.count
            check("\(label): \(tracks.count) tracks in non-increasing play order (independent recount)", nonIncreasing && listed.allSatisfy { $0 > 0 }, "listed counts start \(listed.prefix(8))")
            check("\(label): the right number of tracks", tracks.count == expectedCount, "\(tracks.count) vs \(expectedCount)")
            check("\(label): no track left out that was played more than the last one listed", outsiders == 0, "\(outsiders) outsiders above \(boundary) plays")
            check("\(label): no song twice", listedKeys.count == tracks.count)
        }

        let began = Date()
        let chartTracks = try await AutoPlaylistSources.tracks(
            for: .topCharts(TopChartsPlaylistRecipe(entity: .track, rangeID: "year-\(year)", metric: .scrobbles, rowLimit: 100)), container: container, popularity: nil
        )
        print(String(format: "  Top Charts recipe: %.2f s", Date().timeIntervalSince(began)))
        verify("Top Charts, top 100 tracks of \(year)", chartTracks, limit: 100)

        var spec = TrendsDrill.spec(from: range.from, to: range.to, target: .track)
        spec.limit = 100
        let queryBegan = Date()
        let queryTracks = try await AutoPlaylistSources.tracks(for: .query(spec), container: container, popularity: nil)
        print(String(format: "  Query recipe: %.2f s", Date().timeIntervalSince(queryBegan)))
        verify("Query, top 100 tracks of \(year)", queryTracks, limit: 100)

        let sameSongs = Set(chartTracks.map { songKey($0.artist, $0.track) }).symmetricDifference(Set(queryTracks.map { songKey($0.artist, $0.track) })).count
        print("  songs in one list but not the other (ties at the cut-off can differ): \(sameSongs)")

        // Most Recent, Most Often: the tracks first played in the last 90 days with at least 5 plays, by speed
        let now = Date()
        let mrmo = MostRecentMostOftenPlaylistRecipe(windowDays: 90, minPlays: 5, sort: .velocity, rowLimit: 50)
        let mrmoTracks = try await AutoPlaylistSources.tracks(for: .mostRecentMostOften(mrmo), container: container, popularity: nil)
        let all = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
        var firstPlay: [String: Date] = [:], total: [String: Int] = [:], albumCounts: [String: [String: Int]] = [:]
        for play in all {
            let key = "\(play.artistName)\u{0}\(play.trackName)"
            if firstPlay[key].map({ play.playedAt < $0 }) ?? true { firstPlay[key] = play.playedAt }
            total[key, default: 0] += 1
            albumCounts[key, default: [:]][play.albumName, default: 0] += 1
        }
        let eligibleCount = firstPlay.keys.filter { key in
            guard let first = firstPlay[key], let plays = total[key] else { return false }
            return plays >= mrmo.minPlays && now.timeIntervalSince(first) <= Double(mrmo.windowDays) * 86_400
        }.count
        let allEligible = mrmoTracks.allSatisfy { track in
            let key = "\(track.artist)\u{0}\(track.track)"
            guard let first = firstPlay[key], let plays = total[key] else { return false }
            return plays >= mrmo.minPlays && now.timeIntervalSince(first) <= Double(mrmo.windowDays) * 86_400
        }
        let albumsRight = mrmoTracks.allSatisfy { track in
            let counts = albumCounts["\(track.artist)\u{0}\(track.track)"] ?? [:]
            return (counts[track.album] ?? 0) == (counts.values.max() ?? 0)
        }
        print("  Most Recent, Most Often: \(mrmoTracks.count) tracks (\(eligibleCount) tracks qualify in all)")
        check("Most Recent, Most Often: every track qualifies by an independent count (first played in the window, enough plays)", allEligible)
        check("Most Recent, Most Often: the right number of tracks", mrmoTracks.count == min(mrmo.rowLimit, eligibleCount), "\(mrmoTracks.count) vs \(min(mrmo.rowLimit, eligibleCount))")
        check("Most Recent, Most Often: each track carries its most-played album", albumsRight)

        // Chart Toppers: each year's number one track; its plays must equal an independent count of the track's plays
        let toppersRecipe = ChartToppersPlaylistRecipe(entity: .track, period: .year, metric: .scrobbles, yearRange: 0)
        let periods = try await ChartToppersReader(modelContainer: container).load(entity: .track, metric: .scrobbles, period: .year, yearRange: 0)
        let allPlays = try await ScrobbleHistoryCache.shared.snapshots(container: container)
        var allTime: [String: Int] = [:]
        for play in allPlays { allTime[songKey(play.artistName, play.trackName), default: 0] += 1 }
        let winners = periods.compactMap { $0.entries.first }
        let countsMatch = winners.filter { allTime[songKey($0.artist, $0.name)] == $0.metricValue }.count
        let sortedWithin = periods.allSatisfy { p in zip(p.entries, p.entries.dropFirst()).allSatisfy { $0.metricValue >= $1.metricValue } }
        let toppersList = try await AutoPlaylistSources.tracks(for: .chartToppers(toppersRecipe), container: container, popularity: nil)
        print("  Chart Toppers: \(periods.count) years, \(winners.count) with a number one, \(countsMatch) whose plays equal the independent count, \(toppersList.count) tracks")
        check("Chart Toppers: each year's list is in non-increasing order", sortedWithin)
        check("Chart Toppers: the number ones' plays equal an independent count (all but a few merged spellings)", winners.isEmpty || Double(countsMatch) / Double(winners.count) >= 0.9, "\(countsMatch) of \(winners.count)")
        check("Chart Toppers: the playlist is the winners, each song once", toppersList.count == Set(toppersList.map { songKey($0.artist, $0.track) }).count && toppersList.count <= winners.count)

        // Flagged Tracks, newest flag first, against the flagged table itself
        let flaggedAll = try container.mainContext.fetch(FetchDescriptor<FlaggedTrack>())
        let flaggedTracks = try await AutoPlaylistSources.tracks(for: .flaggedTracks(FlaggedTracksPlaylistRecipe(sort: .recentlyFlagged, rowLimit: 0, lovedOnly: false, searchText: "")), container: container, popularity: nil)
        let flaggedExpected = flaggedAll.sorted { $0.flaggedAt > $1.flaggedAt }
        print("  Flagged Tracks: \(flaggedAll.count) flagged, \(flaggedTracks.count) in the playlist")
        check("Flagged Tracks: every flagged track, newest flag first", flaggedTracks.count == flaggedAll.count && zip(flaggedTracks, flaggedExpected).allSatisfy { $0.artist == $1.artist && $0.track == $1.track })
        let flaggedLoved = try await AutoPlaylistSources.tracks(for: .flaggedTracks(FlaggedTracksPlaylistRecipe(sort: .recentlyFlagged, rowLimit: 0, lovedOnly: true, searchText: "")), container: container, popularity: nil)
        let lovedSet = LovedTracksEngine.lovedSet(context: container.mainContext)
        check("Flagged Tracks: loved only keeps exactly the loved ones", flaggedLoved.count == flaggedAll.filter { lovedSet.contains(TextNormalization.lovedKey(artist: $0.artist, track: $0.track)) }.count)

        // A goal's still-to-hear list: a goal started 90 days ago is saved in this COPY of the store's tool settings, and the playlist's tracks
        // are compared with an independent recount (loved tracks minus those played since the start)
        do {
            let calendar = AppCalendars.listening
            let start = calendar.date(byAdding: .day, value: -90, to: calendar.startOfDay(for: now))!
            let goal = ListeningGoal(title: "Dump", start: start, deadline: calendar.date(byAdding: .day, value: 60, to: now)!)
            var saved = GoalsState()
            saved.goals = [goal]
            ToolFilterSettingsStore.save(saved, toolId: GoalsState.toolId, context: container.mainContext)
            let began = Date()
            let goalTracks = try await AutoPlaylistSources.tracks(for: .goalRemaining(GoalPlaylistRecipe(goalID: goal.id, filter: .all, sort: .recentlyLoved, search: "")), container: container, popularity: nil)
            print(String(format: "  Goal recipe: %.2f s", Date().timeIntervalSince(began)))
            let lovedKeys = Set(try container.mainContext.fetch(FetchDescriptor<LovedTrackEntry>()).map(\.cacheKey))
            var heard = Set<String>()
            for play in all where play.playedAt >= start {
                let key = TextNormalization.lovedKey(artist: play.artistName, track: play.trackName)
                if lovedKeys.contains(key) { heard.insert(key) }
            }
            let expected = lovedKeys.subtracting(heard)
            let got = Set(goalTracks.map { TextNormalization.lovedKey(artist: $0.artist, track: $0.track) })
            print("  Goal: \(goalTracks.count) tracks still to hear (independent recount \(expected.count))")
            check("Goal: the playlist is exactly the loved tracks not played since the start", got == expected && goalTracks.count == expected.count, "\(got.count) vs \(expected.count)")
            let neverPlayed = try await AutoPlaylistSources.tracks(for: .goalRemaining(GoalPlaylistRecipe(goalID: goal.id, filter: .neverPlayed, sort: .artist, search: "")), container: container, popularity: nil)
            var everPlayed = Set<String>()
            for play in all { everPlayed.insert(TextNormalization.lovedKey(artist: play.artistName, track: play.trackName)) }
            check("Goal: 'Never played' keeps only tracks with no play at all, by artist", neverPlayed.allSatisfy { !everPlayed.contains(TextNormalization.lovedKey(artist: $0.artist, track: $0.track)) } && zip(neverPlayed, neverPlayed.dropFirst()).allSatisfy { $0.artist.localizedStandardCompare($1.artist) != .orderedDescending })
            var gone = false
            do { _ = try await AutoPlaylistSources.tracks(for: .goalRemaining(GoalPlaylistRecipe(goalID: UUID(), filter: .all, sort: .recentlyLoved, search: "")), container: container, popularity: nil) } catch { gone = (error as? GoalPlaylistSource.SourceError) != nil }
            check("Goal: a goal that was deleted is reported, not guessed at", gone)
        }

        // An artist's tracks for the year: the artist of the top track, most played order, against an independent count
        if let topTrack = chartTracks.first {
            let artistName = topTrack.artist
            let listed = try await AutoPlaylistSources.tracks(for: .entityTracks(EntityTracksPlaylistRecipe(artist: artistName, album: nil, rangeID: "year-\(year)", metric: .scrobbles, sort: .mostPlayed, ascending: nil)), container: container, popularity: nil)
            let artistKey = TextNormalization.artistIdentityKey(artistName)
            var theirs: [String: Int] = [:]
            for play in plays where TextNormalization.artistIdentityKey(play.artistName) == artistKey { theirs[songKey(play.artistName, play.trackName), default: 0] += 1 }
            let listedCounts = listed.map { theirs[songKey($0.artist, $0.track)] ?? 0 }
            print("  Artist tracks: \(listed.count) tracks listed, independent count \(theirs.count)")
            check("Artist tracks: every track the artist played that year, most played first", listed.count == theirs.count && zip(listedCounts, listedCounts.dropFirst()).allSatisfy { $0 >= $1 } && listedCounts.allSatisfy { $0 > 0 }, "\(listed.count) vs \(theirs.count)")
            let alphabetical = try await AutoPlaylistSources.tracks(for: .entityTracks(EntityTracksPlaylistRecipe(artist: artistName, album: nil, rangeID: "year-\(year)", metric: .scrobbles, sort: .alphabetical, ascending: false)), container: container, popularity: nil)
            check("Artist tracks: A–Z reversed is Z–A, the same tracks", alphabetical.count == listed.count && zip(alphabetical, alphabetical.dropFirst()).allSatisfy { $0.track.localizedStandardCompare($1.track) != .orderedAscending })
        }

        // Missing Data: tracks with no length, against the stored lengths themselves
        do {
            let lengths = DurationEngine.loadSnapshot(context: container.mainContext).secondsLookup
            let missingDuration = try await AutoPlaylistSources.tracks(for: .missingData(MissingDataPlaylistRecipe(fieldID: "duration", fieldLabel: "Duration", sort: .plays, rowLimit: 0)), container: container, popularity: nil)
            let withLength = missingDuration.filter { (lengths[DurationEngine.cacheKey(artist: $0.artist, track: $0.track)] ?? 0) > 0 }.count
            let limited = try await AutoPlaylistSources.tracks(for: .missingData(MissingDataPlaylistRecipe(fieldID: "duration", fieldLabel: "Duration", sort: .plays, rowLimit: 25)), container: container, popularity: nil)
            print("  Missing Data: \(missingDuration.count) tracks without a length, \(withLength) of them with a stored length")
            check("Missing Data: no listed track has a stored length", withLength == 0, "\(withLength)")
            check("Missing Data: the row limit takes the first of the same order", limited.count == min(25, missingDuration.count) && zip(limited, missingDuration).allSatisfy { $0.artist == $1.artist && $0.track == $1.track })
        }

        // The same chart for artists: the playlist holds the tracks of the top artists
        let artistTracks = try await AutoPlaylistSources.tracks(
            for: .topCharts(TopChartsPlaylistRecipe(entity: .artist, rangeID: "year-\(year)", metric: .scrobbles, rowLimit: 10)), container: container, popularity: nil
        )
        check("Top Charts, top 10 artists: tracks of the artists, up to the builder's limits", !artistTracks.isEmpty && artistTracks.count <= 500, "\(artistTracks.count)")
        HeadlessTask.finish(failures)
    }

    // MARK: - Real Music

    /// Reads one playlist and checks the real backend against it: every track of the playlist, searched for in the library by
    /// name, artist and album, must come back as the playlist's own track, and the plan must be "nothing to change". Changes nothing.
    @MainActor
    private static func liveRead(source: String) async throws {
        let backend = AppleMusicPlaylistBackend()
        guard backend.isMusicRunning else { print("Music isn't open"); exit(1) }
        // An empty playlist has nothing to match; what matters is that it reads as empty, so that a refresh fills it.
        let held = try await backend.readPlaylist(id: source)
        if case .tracks(let ids) = held, ids.isEmpty { print("playlist read: empty"); HeadlessTask.finish(0) }
        let rows = try await readPlaylistRows(source)
        print("playlist read: \(rows.count) tracks")
        let began = Date()
        let resolved = try await AutoPlaylistEngine.resolve(rows.map(\.track), cache: .init(), backend: backend)
        print(String(format: "  found each in the library: %.1f s", Date().timeIntervalSince(began)))
        var sameTrack = 0, otherTrack = 0, notFound = 0
        for (index, row) in rows.enumerated() {
            if let found = resolved.ids[index] { if found == row.id { sameTrack += 1 } else { otherTrack += 1 } } else { notFound += 1 }
        }
        print("  same library track as the playlist holds: \(sameTrack) · a different library track with the same name/artist/album: \(otherTrack) · not found: \(notFound)")
        let request = AutoPlaylistRequest(name: "unused", playlistID: source, tracks: rows.map(\.track), cache: resolved.cache, dryRun: true)
        let started = Date()
        let outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        print(String(format: "  dry-run refresh with a warm cache: %.1f s → %@ (%@)", Date().timeIntervalSince(started), outcome.status.rawValue, outcome.detail))
        // With the playlist's own IDs as the match cache, the answer must be "nothing to change": the diff and the playlist read agree.
        var exact = AutoPlaylistMatchCache()
        for row in rows { exact.ids[AutoPlaylistMatchCache.key(for: row.track)] = row.id }
        let own = await AutoPlaylistEngine.refresh(.init(name: "unused", playlistID: source, tracks: rows.map(\.track), cache: exact, dryRun: true), backend: backend)
        let repeats = rows.count - Set(rows.map(\.id)).count
        let ok = own.status == .upToDate || (repeats > 0 && own.removed + own.added > 0)
        print("  with the playlist's own tracks as the matches: \(own.status.rawValue)\(repeats > 0 ? " (the playlist holds \(repeats) repeated tracks, which a refresh would remove)" : "")")
        HeadlessTask.finish(ok ? 0 : 1)
    }

    private struct Row { let id: String; let track: AppleMusicPlaylistTrack }

    private static func readPlaylistRows(_ playlistID: String) async throws -> [Row] {
        let columnSeparator = "\u{1D}", itemSeparator = "\u{1E}"
        let reply = try await AppleMusicMatcher.runAppleScript("""
        on run argv
          tell application "Music"
            set pl to first user playlist whose persistent ID is (item 1 of argv)
            set ns to name of every track of pl
            set ars to artist of every track of pl
            set als to album of every track of pl
            set ids to persistent ID of every track of pl
            set AppleScript's text item delimiters to "\(itemSeparator)"
            set a to ns as string
            set b to ars as string
            set c to als as string
            set d to ids as string
            return a & "\(columnSeparator)" & b & "\(columnSeparator)" & c & "\(columnSeparator)" & d
          end tell
        end run
        """, arguments: [playlistID])
        let columns = reply.trimmingCharacters(in: .newlines).components(separatedBy: columnSeparator)
        guard columns.count == 4 else { throw AutoPlaylistError.message("unexpected answer") }
        func items(_ text: String) -> [String] { text.isEmpty ? [] : text.components(separatedBy: itemSeparator) }
        let names = items(columns[0]), artists = items(columns[1]), albums = items(columns[2]), ids = items(columns[3])
        guard names.count == artists.count, names.count == albums.count, names.count == ids.count else { throw AutoPlaylistError.message("columns differ") }
        return names.indices.map { Row(id: ids[$0], track: .init(artist: artists[$0], track: names[$0], album: albums[$0])) }
    }

    /// Makes a scratch playlist from the first tracks of another, runs the real sequence of refreshes on it and deletes it again.
    /// Only run with the owner's permission: it writes to Music (to one playlist it makes itself).
    @MainActor
    private static func liveWrite(source: String) async throws {
        let backend = AppleMusicPlaylistBackend()
        guard backend.isMusicRunning else { print("Music isn't open"); exit(1) }
        var failures = 0
        func check(_ label: String, _ ok: Bool, _ detail: String = "") {
            print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
            if !ok { failures += 1 }
        }
        let rows = try await readPlaylistRows(source)
        var seen = Set<String>()
        let pool = rows.filter { seen.insert($0.id).inserted }.prefix(12).map { $0 }
        guard pool.count >= 12 else { print("the source playlist needs 12 different tracks"); exit(1) }
        func tracks(_ indexes: [Int]) -> [AppleMusicPlaylistTrack] { indexes.map { pool[$0].track } }
        func expected(_ indexes: [Int]) -> [String] { indexes.map { pool[$0].id } }
        let name = "Scroblytics test"
        var request = AutoPlaylistRequest(name: name, playlistID: nil, tracks: tracks(Array(0..<8)))
        var outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        guard let playlistID = outcome.playlistID else { print("could not make the playlist: \(outcome.detail)"); exit(1) }
        func held() async -> [String] { if case .tracks(let ids)? = try? await backend.readPlaylist(id: playlistID) { return ids }; return [] }
        var heldNow = await held()
        check("the playlist is made in order", outcome.status == .created && heldNow == expected(Array(0..<8)), outcome.detail)
        request.playlistID = playlistID; request.cache = outcome.cache

        outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        heldNow = await held()
        check("the same list again changes nothing", outcome.status == .upToDate && heldNow == expected(Array(0..<8)), outcome.detail)
        request.cache = outcome.cache

        request.tracks = tracks([0, 1, 3, 2, 4, 5, 6, 7]); request.cache = outcome.cache
        outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        heldNow = await held()
        check("a swapped rank is put in order", outcome.status == .updated && outcome.removed == 6 && heldNow == expected([0, 1, 3, 2, 4, 5, 6, 7]), outcome.detail)
        request.cache = outcome.cache

        request.tracks = tracks([11, 0, 1, 3, 2, 4])
        outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        heldNow = await held()
        check("a new number one and a shorter list", outcome.status == .updated && heldNow == expected([11, 0, 1, 3, 2, 4]), outcome.detail)

        // Tracks that dropped out of the middle are removed one by one, and the others keep their places
        request.cache = outcome.cache
        request.tracks = tracks([11, 0, 3, 2, 4, 5, 6])
        outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        heldNow = await held()
        check("tracks that left the middle are removed one by one, in place", outcome.status == .updated && outcome.removed == 1 && outcome.added == 2 && heldNow == expected([11, 0, 3, 2, 4, 5, 6]), outcome.detail)
        request.cache = outcome.cache
        request.tracks = tracks([11, 3, 2, 5, 6])
        outcome = await AutoPlaylistEngine.refresh(request, backend: backend)
        heldNow = await held()
        check("…and with nothing to add, only removals are made", outcome.status == .updated && outcome.removed == 2 && outcome.added == 0 && heldNow == expected([11, 3, 2, 5, 6]), outcome.detail)

        // Music's own library is untouched by all of that
        let stillThere = try await backend.libraryTrackIDs()
        check("every track used is still in the library", pool.allSatisfy { stillThere.contains($0.id) })

        // Clean up: delete only the playlist just made, and only if it is the scratch one
        let cleanup = try await AppleMusicMatcher.runAppleScript("""
        on run argv
          tell application "Music"
            set pl to first user playlist whose persistent ID is (item 1 of argv)
            if name of pl is not (item 2 of argv) then return "WRONG NAME"
            delete pl
            return "DELETED"
          end tell
        end run
        """, arguments: [playlistID, name])
        check("the scratch playlist is deleted", cleanup.trimmingCharacters(in: .whitespacesAndNewlines) == "DELETED", cleanup)
        let left = await backend.readPlaylistIfPresent(id: playlistID)
        check("…and is gone from Music", !left)
        HeadlessTask.finish(failures)
    }
}

private extension AppleMusicPlaylistBackend {
    func readPlaylistIfPresent(id: String) async -> Bool {
        if case .missing? = try? await readPlaylist(id: id) { return false }
        return true
    }
}
#endif
