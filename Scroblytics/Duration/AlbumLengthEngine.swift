import Foundation

/// How long an album is: the lengths of every track on its real tracklist added up, whether or not each has been played. The tracklist is
/// the one Album Turnover uses, and each length follows `DurationEngine`'s one precedence rule. A total with a track left out would look
/// like a shorter album, so there is a total only when every track has a length.
enum AlbumLengthEngine {
    struct Lengths: Sendable, Equatable {
        /// The lengths that are known, added up.
        var seconds = 0
        var tracks = 0
        /// Tracks (as listed) with no length to be found.
        var unknown: [String] = []
        /// Tracks whose length hasn't been looked up yet.
        var pending: [DurationEngine.PendingTrack] = []
    }

    enum Answer: Sendable, Equatable {
        case total(Int)
        /// Every track has been looked up, and these have no length.
        case incomplete([String])
        /// No real tracklist.
        case noTracklist
        case pendingTracklist
        case pendingLengths([DurationEngine.PendingTrack])
    }

    static func answer(for group: AlbumGroup, turnover: AlbumTurnoverEngine.Snapshot, durations: DurationEngine.Snapshot, fold: FullListenEngine.TitleFolder = .init()) -> Answer {
        switch turnover.tracklist(for: FullListenEngine.onePlayPerTitle(group)) {
        case .pending: return .pendingTracklist
        case .none: return .noTracklist
        case .titles(let listed):
            let found = lengths(of: group, tracklist: listed, durations: durations, fold: fold)
            if found.tracks == 0 { return .noTracklist }
            // One track with no length already means no total, so nothing is looked up for the rest.
            if !found.unknown.isEmpty { return .incomplete(found.unknown) }
            return found.pending.isEmpty ? .total(found.seconds) : .pendingLengths(found.pending)
        }
    }

    static func lengths(of group: AlbumGroup, tracklist: [String], durations: DurationEngine.Snapshot, fold: FullListenEngine.TitleFolder = .init()) -> Lengths {
        let listed = tracklist.map { (title: $0, key: fold($0)) }.filter { !$0.key.isEmpty }
        let titles = Set(listed.map(\.key))
        // The names each listed track was played under, most played first: lengths are saved under those.
        struct Name: Hashable { let artist: String; let track: String }
        var plays: [Name: Int] = [:]
        for play in group.scrobbles { plays[Name(artist: play.artistName, track: play.trackName), default: 0] += 1 }
        var names: [String: [Name]] = [:]
        for (name, _) in plays.sorted(by: { ($1.value, $0.key.track, $0.key.artist) < ($0.value, $1.key.track, $1.key.artist) }) {
            names[fold(group.title(name.track, on: titles)), default: []].append(name)
        }

        func resolution(_ name: Name) -> DurationEngine.Resolution {
            durations.resolution(forKey: DurationEngine.cacheKey(artist: name.artist, track: name.track))
        }
        var result = Lengths()
        for (title, key) in listed {
            result.tracks += 1
            var candidates = names[key] ?? []
            let played = !candidates.isEmpty
            // On a compilation the artist of a track that was never played isn't known.
            if !TextNormalization.isCompilationArtist(group.artist) { candidates.append(Name(artist: group.artist, track: title)) }
            var waiting: Name?
            var seconds: Int?
            for (index, name) in candidates.enumerated() {
                switch resolution(name) {
                case .seconds(let found): seconds = found
                // The listed title is only a second chance for a played track: it isn't worth a lookup of its own.
                case .pending: if waiting == nil, !played || index < (names[key]?.count ?? 0) { waiting = name }
                case .noMatch: break
                }
                if seconds != nil { break }
            }
            if let seconds { result.seconds += seconds }
            else if let waiting { result.pending.append(.init(artist: waiting.artist, track: waiting.track, album: group.displayName)) }
            else { result.unknown.append(title) }
        }
        return result
    }

    /// The albums behind Query's rows, each once however many of its editions are rows.
    static func groups(for entities: Set<QueryEntityID>, in byArtist: [String: [AlbumGroup]]) -> [AlbumGroup] {
        var seen: Set<String> = []
        return entities.compactMap { entity in
            byArtist[entity.artist].flatMap { AlbumTurnoverEngine.findAlbumGroup($0, album: entity.name) }
        }.filter { seen.insert(AlbumTurnoverEngine.groupKey(for: $0)).inserted }
    }

    /// The tracks these albums' totals wait for, in the form the length lookup takes. They stand for songs to look up, not for plays.
    static func tracksToLookUp(in groups: [AlbumGroup], turnover: AlbumTurnoverEngine.Snapshot, durations: DurationEngine.Snapshot) -> [ScrobbleSnapshot] {
        let fold = FullListenEngine.TitleFolder()
        return groups.flatMap { group -> [ScrobbleSnapshot] in
            guard case .pendingLengths(let waiting) = answer(for: group, turnover: turnover, durations: durations, fold: fold) else { return [] }
            return waiting.map { ScrobbleSnapshot(artistName: $0.artist, albumName: $0.album ?? "", trackName: $0.track, imageURL: nil, playedAt: .distantPast) }
        }
    }
}
