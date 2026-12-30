import Foundation

/// Registry fields that WRAP `DurationEngine`. Precedence (override > cached
/// Deezer value > Apple Music library length > confirmed miss > unresolved) is `DurationEngine.Snapshot.resolution`
/// — the same function `resolveDurationLookup` uses — and Time Listened is the
/// engine's own `timeListenedSeconds` sum, called once per entity.
extension QueryFieldRegistry {
    private static let minutes = QueryInputUnit(label: "min", perUnit: 60)
    private static let hours = QueryInputUnit(label: "hr", perUnit: 3600)

    /// Each album row's length. Every play counts here, whatever the query's period: an album is as long as it is.
    private static func albumLengths(_ run: QueryRun) -> [QueryEntityID: AlbumLengthEngine.Answer] {
        run.memoized("albumDuration") {
            let turnover = run.snapshots.turnover
            let byArtist = run.snapshots.turnoverGroups.groups(for: run.allTimeScrobbles, separating: turnover.separateEditions, compilations: run.compilations.names)
            let fold = FullListenEngine.TitleFolder()
            var known: [String: AlbumLengthEngine.Answer] = [:]
            var answers: [QueryEntityID: AlbumLengthEngine.Answer] = [:]
            for entity in run.universe.entities {
                guard let group = byArtist[entity.artist].flatMap({ AlbumTurnoverEngine.findAlbumGroup($0, album: entity.name) }) else { continue }
                let key = AlbumTurnoverEngine.groupKey(for: group)
                let answer = known[key] ?? AlbumLengthEngine.answer(for: group, turnover: turnover, durations: run.snapshots.durations, fold: fold)
                known[key] = answer
                answers[entity.id] = answer
            }
            return answers
        }
    }

    private static let albumDuration: QueryField = {
        var field = QueryField(
            id: "albumDuration", name: "Album duration", group: .duration, type: .numeric, targets: [.album],
            column: .standard(for: .numeric, style: .runtime, width: 120),
            help: "The lengths of all the tracks on the album’s tracklist added up, including tracks you’ve never played. The query’s period makes no difference. No value if the album has no real tracklist or a length can’t be found for one of its tracks, so a total is never short. Albums still waiting for a tracklist or a length show “…”; Resolve looks them up.",
            isBackgroundResolved: true, inputUnit: minutes, resolver: .albumLengths
        ) { run, _, entities in
            let answers = albumLengths(run)
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                switch answers[entity.id] {
                case .total(let seconds)?: (entity.id, .value(.number(Double(seconds))))
                case .pendingTracklist?, .pendingLengths?: (entity.id, .pending)
                case .incomplete?, .noTracklist?, nil: (entity.id, .missing)
                }
            })
        }
        // The small on-device model has no room for it; the larger ones are told about it.
        field.askable = false
        field.askableByLargeModels = true
        return field
    }()

    static let durationFields: [QueryField] = [
        QueryField(
            id: "duration", name: "Duration", group: .duration, type: .numeric, targets: [.track],
            column: .standard(for: .numeric, style: .runtime),
            help: "The track’s runtime. A runtime you entered wins over the one found online. “Missing” means no runtime could be found; a value still being looked up matches neither.",
            isBackgroundResolved: true, inputUnit: minutes, resolver: .duration
        ) { run, _, entities in
            let snapshot = run.snapshots.durations
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                switch snapshot.resolution(forKey: DurationEngine.cacheKey(artist: entity.artist, track: entity.name)) {
                case .seconds(let seconds): return (entity.id, .value(.number(Double(seconds))))
                case .noMatch: return (entity.id, .missing)
                case .pending: return (entity.id, .pending)
                }
            })
        },
        albumDuration,
        QueryField(
            id: "timeListened", name: "Time listened", group: .duration, type: .numeric, targets: [.artist, .album, .track],
            column: .standard(for: .numeric, style: .listeningTime, width: 130),
            help: "Plays × runtime, summed over the query’s period — or this column’s own date scope. Pending while any of its tracks’ runtimes is still being looked up, so a partial total is never compared.",
            isBackgroundResolved: true, inputUnit: hours, resolver: .duration,
            scopedCompute: { run, _, scope, entities in
                let snapshot = run.snapshots.durations
                let lookup = snapshot.secondsLookup
                let byEntity = run.scopedScrobblesByEntity(scope)
                return Dictionary(uniqueKeysWithValues: entities.map { entity in
                    let scrobbles = byEntity[entity.id] ?? []
                    let unresolved = scrobbles.contains { s in
                        !s.trackName.isEmpty && snapshot.resolution(forKey: DurationEngine.cacheKey(artist: s.artistName, track: s.trackName)) == .pending
                    }
                    if unresolved { return (entity.id, .pending) }
                    return (entity.id, .value(.number(Double(DurationEngine.timeListenedSeconds(scrobbles: scrobbles, lookup: lookup)))))
                })
            }
        ),
    ]
}
