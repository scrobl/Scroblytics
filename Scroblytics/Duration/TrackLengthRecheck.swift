import Foundation
import Observation
import SwiftData

/// Looks up again the track lengths found online before lookups accepted a result only when it is the same song
/// (`DeezerAPIClient.isSameSong`): some of those belong to another song, which overstates Time listened. Started by the person from
/// Missing Data. A length the person entered is never touched, and one that can't be found this time is kept and listed. Where the Apple
/// Music library has the song, its length settles it without a lookup.
@MainActor
@Observable
final class TrackLengthRecheck {
    static let shared = TrackLengthRecheck()

    struct Song: Codable, Hashable, Sendable, Identifiable {
        let artist: String
        let track: String
        let album: String?
        let old: Int
        /// nil: nothing found this time, so the old length was kept.
        let new: Int?
        var id: String { artist + "\u{0}" + track }
    }

    /// What has been done so far, kept beside the database so a re-check stopped halfway goes on from there.
    struct Record: Codable, Sendable, Equatable {
        /// Lengths saved before this were found by the old rule, or may have been. Set when this version first looks.
        var since: Date
        var checked = 0
        var changed: [Song] = []
        var unconfirmed: [Song] = []
    }

    struct Candidate: Sendable, Equatable {
        /// Every key this song's length is saved under (spellings that differ in spacing have their own).
        let keys: [String]
        let artist: String
        let track: String
        let album: String?
        let seconds: Int
        /// The song's length in the Apple Music library (the copy on the album it is played under).
        var music: Int?
    }

    enum Verdict: Equatable { case same, changed(Int), unconfirmed }

    /// Copies of one song differ by a few seconds; a difference this small is the same song, and the length stays as it is.
    nonisolated static let tolerance = 10
    /// Songs looked up at a time, and the wait after each round: below Deezer's limit of 50 requests in 5 seconds, as nearly every song
    /// takes one request.
    nonisolated static let batchSize = 8
    /// After this many rounds in a row where every lookup failed, the service is down: stop, and leave the rest for later.
    nonisolated static let failedRoundLimit = 3
    private nonisolated static let saveEvery = 50

    private(set) var record: Record?
    /// Lengths still to look up again. nil until `load`.
    private(set) var remaining: Int?
    private(set) var isRunning = false
    /// Why the last run ended before it was done.
    private(set) var stopReason: String?
    /// Stopped by the connection rather than by the person, so it goes on when the connection is back.
    private(set) var isWaitingForConnection = false
    private var task: Task<Void, Never>?
    private let folder: URL
    private let pause: Duration

    init(folder: URL = ActivityLog.defaultDirectory(), pause: Duration = .milliseconds(450)) {
        self.folder = folder
        self.pause = pause
    }

    nonisolated static func fileURL(in folder: URL) -> URL { folder.appending(path: "TrackLengthRecheck.json") }

    /// A song has versions of different lengths, so an old length changes only on good grounds: the album's own recording says
    /// otherwise, or no copy of the song is as long as that.
    nonisolated static func verdict(old: Int, found: DeezerAPIClient.TrackLength?) -> Verdict {
        guard let found else { return .unconfirmed }
        let supporting = found.isOnAlbum ? [found.seconds] : [found.seconds] + found.copies
        return supporting.contains { abs($0 - old) <= tolerance } ? .same : .changed(found.seconds)
    }

    /// The lengths to look up again, longest first, since a wrong song is most often a long mix. Left out are songs whose length online
    /// isn't used anyway (the person entered one, or chose Apple Music's and it has one), and songs no longer in the history.
    nonisolated static func candidates(plays: [ScrobbleSnapshot], since: Date, context: ModelContext) -> [Candidate] {
        let songs = DurationEngine.distinctTargets(plays)
        let lengths = DurationEngine.loadSnapshot(context: context)
        let entries = (try? context.fetch(FetchDescriptor<TrackDurationCacheEntry>(predicate: #Predicate { $0.cachedAt < since && $0.seconds != nil }))) ?? []
        return Dictionary(grouping: entries) { NameKeys.foldedKey($0.cacheKey) }.compactMap { key, entries -> Candidate? in
            guard let song = songs[key], lengths.overrides[key] == nil, !(lengths.musicWins && lengths.music[key] != nil), let seconds = entries.compactMap(\.seconds).max() else { return nil }
            return Candidate(keys: entries.map(\.cacheKey).sorted(), artist: song.artist, track: song.track, album: song.album, seconds: seconds, music: lengths.music[key])
        }.sorted { ($1.seconds, $0.artist, $0.track) < ($0.seconds, $1.artist, $1.track) }
    }

    private func loadCandidates(_ container: ModelContainer) async -> [Candidate] {
        let record = record ?? readRecord()
        self.record = record
        let since = record.since
        let found = try? await offMain {
            let plays = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
            return Self.candidates(plays: plays, since: since, context: ModelContext(container))
        }
        return found ?? []
    }

    /// Counts what is left. Looks nothing up.
    func load(container: ModelContainer) async {
        guard !isRunning else { return }
        let count = await loadCandidates(container).count
        if !isRunning { remaining = count }
    }

    func start(container: ModelContainer, client: DeezerAPIClient = DeezerAPIClient(), limit: Int? = nil) {
        guard !isRunning else { return }
        isRunning = true
        stopReason = nil
        isWaitingForConnection = false
        task = Task {
            await run(container: container, client: client, limit: limit)
            isRunning = false
            task = nil
        }
    }

    /// Waits for the run under way (for the checks).
    func finished() async { await task?.value }

    func stop() { task?.cancel() }

    /// Goes on after the connection came back, if that is what stopped it.
    func resumeIfWaiting(container: ModelContainer) {
        if isWaitingForConnection { start(container: container) }
    }

    private func run(container: ModelContainer, client: DeezerAPIClient, limit: Int?) async {
        let all = await loadCandidates(container)
        remaining = all.count
        await settleFromMusic(all.filter { $0.music != nil }, container: container)
        let toAsk = all.filter { $0.music == nil }
        let songs = limit.map { Array(toAsk.prefix($0)) } ?? toAsk
        let context = container.mainContext
        var unsaved = 0, changedSinceNotice = 0, failedRounds = 0, failed = 0

        func save() {
            guard unsaved > 0 else { return }
            guard (try? context.save()) != nil else { return }
            unsaved = 0
            writeRecord()
        }

        var next = 0
        while next < songs.count, !Task.isCancelled {
            if ConnectivityGate.isOffline { isWaitingForConnection = true; break }
            let batch = Array(songs[next ..< min(next + Self.batchSize, songs.count)])
            let results = await withTaskGroup(of: (Int, DurationEngine.FetchResult).self) { group in
                for (index, song) in batch.enumerated() {
                    group.addTask {
                        (index, await DurationEngine.fetchWithRetry(key: song.keys[0], target: .init(artist: song.artist, track: song.track, album: song.album), client: client))
                    }
                }
                var values: [(Int, DurationEngine.FetchResult)] = []
                for await value in group { values.append(value) }
                return values.sorted { $0.0 < $1.0 }
            }
            // Offline mode came on, or the person pressed Stop, while these were being asked: the unanswered ones stay for next time.
            let paused = results.contains { $0.1.paused }
            for (index, result) in results where result.succeeded {
                apply(result.length, to: batch[index], context: context)
                unsaved += 1
                if case .changed = Self.verdict(old: batch[index].seconds, found: result.length) { changedSinceNotice += 1 }
            }
            if paused { isWaitingForConnection = true; break }
            if Task.isCancelled { break }
            failed += results.filter { !$0.1.succeeded }.count
            failedRounds = results.contains { $0.1.succeeded } ? 0 : failedRounds + 1
            if failedRounds >= Self.failedRoundLimit {
                stopReason = "Deezer isn’t answering. What has been re-checked is kept; try the rest later."
                break
            }
            next += batch.count
            if unsaved >= Self.saveEvery {
                save()
                // Every screen that shows lengths looks again on this, so not after each round.
                if changedSinceNotice >= 25 { changedSinceNotice = 0; DurationEngine.announceChange() }
            }
            try? await Task.sleep(for: pause)
        }
        save()
        if isWaitingForConnection { stopReason = "Paused while there is no connection." }
        else if stopReason == nil, failed > 0, !Task.isCancelled { stopReason = "\(failed.formatted()) couldn’t be looked up this time." }
        DurationEngine.announceChange()
    }

    /// The person's own library has these songs, so its length is the answer and nothing is asked online. There can be thousands: written
    /// in one go, off the main thread.
    private func settleFromMusic(_ songs: [Candidate], container: ModelContainer) async {
        guard !songs.isEmpty else { return }
        let changed = try? await offMain { () throws -> [Song] in
            let context = ModelContext(container)
            var entries: [String: TrackDurationCacheEntry] = [:]
            for entry in try context.fetch(FetchDescriptor<TrackDurationCacheEntry>()) { entries[entry.cacheKey] = entry }
            var changed: [Song] = []
            let now = Date()
            for song in songs {
                guard let music = song.music else { continue }
                let differs = abs(music - song.seconds) > Self.tolerance
                for key in song.keys {
                    if differs { entries[key]?.seconds = music }
                    entries[key]?.cachedAt = now
                }
                if differs { changed.append(Song(artist: song.artist, track: song.track, album: song.album, old: song.seconds, new: music)) }
            }
            try context.save()
            return changed
        }
        guard let changed else { return }
        record?.checked += songs.count
        record?.changed += changed
        remaining = remaining.map { max(0, $0 - songs.count) }
        writeRecord()
        if !changed.isEmpty { DurationEngine.announceChange() }
    }

    private func apply(_ found: DeezerAPIClient.TrackLength?, to song: Candidate, context: ModelContext) {
        let verdict = Self.verdict(old: song.seconds, found: found)
        let keys = song.keys
        for entry in (try? context.fetch(FetchDescriptor<TrackDurationCacheEntry>(predicate: #Predicate { keys.contains($0.cacheKey) }))) ?? [] {
            if case .changed(let seconds) = verdict { entry.seconds = seconds }
            // Looked up again now, by today's rule: not a candidate any more.
            entry.cachedAt = Date()
        }
        record?.checked += 1
        remaining = remaining.map { max(0, $0 - 1) }
        switch verdict {
        case .same: break
        case .changed(let seconds): record?.changed.append(Song(artist: song.artist, track: song.track, album: song.album, old: song.seconds, new: seconds))
        case .unconfirmed: record?.unconfirmed.append(Song(artist: song.artist, track: song.track, album: song.album, old: song.seconds, new: nil))
        }
    }

    // MARK: - The record

    private func readRecord() -> Record {
        if let data = try? Data(contentsOf: Self.fileURL(in: folder)), let saved = try? JSONDecoder().decode(Record.self, from: data) { return saved }
        let made = Record(since: Date())
        write(made)
        return made
    }

    private func writeRecord() { if let record { write(record) } }

    private func write(_ record: Record) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(record).write(to: Self.fileURL(in: folder), options: .atomic)
    }

    #if DEBUG
    /// Not started, running, stopped partway and done, for drawing the card.
    static func preview(_ state: Int, record: Record) -> TrackLengthRecheck {
        let made = TrackLengthRecheck(folder: FileManager.default.temporaryDirectory)
        made.record = state == 0 ? Record(since: Date()) : record
        made.remaining = [10_700, 5_580, 5_580, 0][state]
        made.isRunning = state == 1
        made.stopReason = state == 2 ? "Paused while there is no connection." : nil
        return made
    }
    #endif
}
