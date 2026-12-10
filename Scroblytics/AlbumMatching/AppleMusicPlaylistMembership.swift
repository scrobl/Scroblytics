import Foundation
import Observation

extension Notification.Name {
    /// The saved read of Apple Music playlists changed.
    static let applePlaylistsDidChange = Notification.Name("ApplePlaylistsDidChange")
}

/// The saved read of the Apple Music playlists that some rule or query has named, so they can be asked about while Music is closed.
/// Read-only: nothing here changes anything in Music.
struct ApplePlaylistsFile: Codable, Equatable, Sendable {
    struct Listed: Codable, Equatable, Sendable {
        var name: String
        var isSmart: Bool
    }

    struct Song: Codable, Equatable, Sendable {
        var artist: String
        var title: String
        var album: String
    }

    var version = 1
    /// Every ordinary playlist Music had when last asked.
    var names: [Listed] = []
    /// The songs of the playlists that have been asked for, by `ApplePlaylistsStorage.key`.
    var members: [String: [Song]] = [:]
    var readAt: Date?
}

enum ApplePlaylistsStorage {
    /// How a rule names a playlist: by its name, ignoring capitals and surrounding spaces. Two playlists with one name count as one.
    nonisolated static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Beside the database, in the folder of the other saved Music reads.
    nonisolated static func defaultURL() -> URL {
        AppleMusicDetailsStorage.defaultURL().deletingLastPathComponent().appending(path: "playlists.json", directoryHint: .notDirectory)
    }

    nonisolated static func load(from url: URL = defaultURL()) -> ApplePlaylistsFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let file = try? decoder.decode(ApplePlaylistsFile.self, from: data), file.version == 1 else { return nil }
        return file
    }

    nonisolated static func save(_ file: ApplePlaylistsFile, to url: URL = defaultURL()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}

/// The saved read as a Query run carries it.
struct ApplePlaylistsSnapshot: Sendable {
    var file: ApplePlaylistsFile?

    nonisolated static let empty = ApplePlaylistsSnapshot()

    nonisolated static func load() -> ApplePlaylistsSnapshot {
        ApplePlaylistsSnapshot(file: ApplePlaylistsStorage.load())
    }

    /// The saved songs of the playlist; nil when it hasn't been read (or Music has none of that name).
    nonisolated func songs(of name: String) -> [ApplePlaylistsFile.Song]? {
        file?.members[ApplePlaylistsStorage.key(name)]
    }

    /// Which songs of the history are among them, matched with the same cautious rule as the other Apple Music details.
    nonisolated static func index(_ songs: [ApplePlaylistsFile.Song], history: AppleMusicDetailsIndex.History) -> AppleMusicDetailsIndex {
        let rows = songs.map {
            AppleMusicDetailRow(artist: $0.artist, title: $0.title, album: $0.album, albumArtist: "", genre: "", bpm: 0, dateAdded: nil)
        }
        return AppleMusicDetailsIndex(rows: rows, history: history)
    }
}

/// How the playlists are read from Music. Checks supply their own.
struct ApplePlaylistReading: Sendable {
    var isRunning: @Sendable () -> Bool
    var list: @Sendable () async throws -> [AppleMusicPlaylistInfo]
    var songs: @Sendable (_ id: String) async throws -> [AppleMusicTrack]

    nonisolated static let music = ApplePlaylistReading(
        isRunning: { AppleMusicFavoritesReader.isMusicRunning },
        list: { try await AppleMusicPlaylistReader.listPlaylists() },
        songs: { try await AppleMusicPlaylistReader.readPlaylist(id: $0) }
    )
}

/// Keeps the saved read: reads a playlist when it is first named, and again after a sync while Music is open. Never opens Music.
@MainActor @Observable
final class ApplePlaylistStore {
    enum Status: Equatable, Sendable {
        case read
        /// Music has no playlist of that name.
        case missing
        case unread
    }

    static let shared = ApplePlaylistStore()

    private(set) var file = ApplePlaylistsFile()
    private(set) var isReading = false
    /// Why the last read couldn't happen, in plain words; nil after a good one.
    private(set) var problem: String?

    @ObservationIgnored private let reading: ApplePlaylistReading
    @ObservationIgnored private let url: URL
    @ObservationIgnored private var wanted: Set<String> = []
    @ObservationIgnored private var observing = false

    init(reading: ApplePlaylistReading = .music, url: URL = ApplePlaylistsStorage.defaultURL()) {
        self.reading = reading
        self.url = url
        file = ApplePlaylistsStorage.load(from: url) ?? ApplePlaylistsFile()
    }

    /// Starts listening for the end of a sync. Called once by the app window.
    func start(center: NotificationCenter = .default) {
        guard !observing else { return }
        observing = true
        _ = center.addObserver(forName: .scrobbleSyncDidFinish, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Only what has been asked for before, and only if Music is already open: a sync never prompts for access.
                if let self, !self.file.members.isEmpty, self.reading.isRunning() { await self.read([]) }
            }
        }
    }

    func status(of name: String) -> Status {
        let key = ApplePlaylistsStorage.key(name)
        if file.members[key] != nil { return .read }
        if !file.names.isEmpty, !file.names.contains(where: { ApplePlaylistsStorage.key($0.name) == key }) { return .missing }
        return .unread
    }

    /// Reads the list of playlist names, the songs of the `names` given, and again those already saved.
    func read(_ names: [String] = []) async {
        wanted.formUnion(names.map(ApplePlaylistsStorage.key).filter { !$0.isEmpty })
        guard !isReading else { return }
        guard reading.isRunning() else {
            problem = AppleMusicFavoritesReader.ReadError.musicNotRunning.errorDescription
            return
        }
        isReading = true
        defer { isReading = false }
        do {
            // Asked for again while reading: go round once more.
            repeat {
                let asked = wanted.union(file.members.keys)
                wanted = []
                let list = try await reading.list()
                var next = ApplePlaylistsFile()
                next.names = list.map { ApplePlaylistsFile.Listed(name: $0.name, isSmart: $0.isSmart) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                for key in asked {
                    let matching = list.filter { ApplePlaylistsStorage.key($0.name) == key }
                    guard !matching.isEmpty else { continue }
                    var songs: [ApplePlaylistsFile.Song] = []
                    for playlist in matching {
                        songs += try await reading.songs(playlist.id).map { ApplePlaylistsFile.Song(artist: $0.artist, title: $0.name, album: $0.album) }
                    }
                    next.members[key] = songs
                }
                next.readAt = Date()
                let changed = next.names != file.names || next.members != file.members
                // Every playlist at once is several megabytes: not something to write while the window waits.
                let (saved, destination) = (next, url)
                try await offMain { try ApplePlaylistsStorage.save(saved, to: destination) }
                file = next
                if changed { NotificationCenter.default.post(name: .applePlaylistsDidChange, object: nil) }
            } while !wanted.isEmpty
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}
