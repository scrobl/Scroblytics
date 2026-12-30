import Foundation

/// Registry fields that WRAP Album Turnover. The match decision (canonical vs observed
/// tracklist, ambiguity) and the cycle math are `AlbumTurnoverEngine.matchResult` /
/// `assemble` — the same functions the Overview card and the tool call — fed from a
/// read-only cache snapshot. A field never triggers a Last.fm lookup itself.
///
/// Turnover is measured over the query's scrobbles, so a period scopes the cycle count too.
/// Albums are the engine's groups: every name variant of one album (an edition, a
/// remaster) shows the SAME numbers.
extension QueryFieldRegistry {
    private static func turnoverLookups(_ run: QueryRun, scope: QueryScope?) -> [QueryEntityID: AlbumTurnoverEngine.Snapshot.Lookup?] {
        run.memoized("turnover.lookups.\(scope?.cacheKey ?? "-")") {
            let snapshot = run.snapshots.turnover
            let byArtist = run.snapshots.turnoverGroups.groups(for: run.engineView(scope).scrobbles, separating: snapshot.separateEditions, compilations: run.compilations.names)
            return Dictionary(uniqueKeysWithValues: run.universe.entities.map { entity in
                let group = byArtist[entity.artist].flatMap { AlbumTurnoverEngine.findAlbumGroup($0, album: entity.name) }
                return (entity.id, group.map { snapshot.lookup(for: $0) })
            })
        }
    }

    private static func fullListenAnswers(_ run: QueryRun, scope: QueryScope?) -> [QueryEntityID: FullListenEngine.Answer] {
        run.memoized("turnover.fullListens.\(scope?.cacheKey ?? "-")") {
            let snapshot = run.snapshots.turnover
            let byArtist = run.snapshots.turnoverGroups.groups(for: run.engineView(scope).scrobbles, separating: snapshot.separateEditions, compilations: run.compilations.names)
            // Something else played in between counts even when the query leaves that play out, so this looks at every play.
            let history = FullListenEngine.History(run.allTimeScrobbles)
            let fold = FullListenEngine.TitleFolder()
            var known: [String: FullListenEngine.Answer] = [:]
            var answers: [QueryEntityID: FullListenEngine.Answer] = [:]
            for entity in run.universe.entities {
                guard let group = byArtist[entity.artist].flatMap({ AlbumTurnoverEngine.findAlbumGroup($0, album: entity.name) }) else { continue }
                let key = AlbumTurnoverEngine.groupKey(for: group)
                let answer = known[key] ?? FullListenEngine.answer(for: group, turnover: snapshot, history: history, fold: fold)
                known[key] = answer
                answers[entity.id] = answer
            }
            return answers
        }
    }

    private static func fullListenField(
        id: String, name: String, type: QueryValueType = .numeric, help: String,
        column: QueryColumnSpec? = nil, value: @escaping @Sendable (FullListenEngine.AlbumListens) -> QueryValue?
    ) -> QueryField {
        QueryField(
            id: id, name: name, group: .engagement, type: type, targets: [.album], column: column,
            help: help + " A full listen is every track on the album’s tracklist in one sitting, in any order, with no pause over \(QuerySpec.defaultSessionGapMinutes) minutes and nothing else played in between. No value for albums with no real tracklist or fewer than \(FullListenEngine.minimumTracks) tracks; albums whose tracklist hasn’t been looked up yet are still resolving. Under a date scope it counts only listens inside it.",
            isBackgroundResolved: true, resolver: .albumTracklists,
            scopedCompute: { run, _, scope, entities in
            let answers = fullListenAnswers(run, scope: scope)
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                switch answers[entity.id] {
                case .pending?: return (entity.id, .pending)
                case .value(let album)?: return (entity.id, value(album).map { .value($0) } ?? .missing)
                case .notApplicable?, nil: return (entity.id, .missing)
                }
            })
        })
    }

    private static func turnoverField(
        id: String, name: String, type: QueryValueType = .numeric, help: String,
        column: QueryColumnSpec? = nil, value: @escaping @Sendable (AlbumTurnoverEngine.AlbumTurnover) -> QueryValue?
    ) -> QueryField {
        QueryField(
            id: id, name: name, group: .engagement, type: type, targets: [.album], column: column,
            help: help + " Needs the album’s tracklist to be looked up first; albums without one yet are still resolving. Under a date scope it counts only the plays up to the scope’s end.",
            isBackgroundResolved: true, resolver: .albumTracklists,
            scopedCompute: { run, _, scope, entities in
            let lookups = turnoverLookups(run, scope: scope)
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                switch lookups[entity.id] ?? nil {
                case .pending?: return (entity.id, .pending)
                case .value(let turnover)?: return (entity.id, value(turnover).map { .value($0) } ?? .missing)
                // Not a full-album pattern (or no album group at all): nothing to measure.
                case .notApplicable?, nil: return (entity.id, .missing)
                }
            })
        })
    }

    static let turnoverFields: [QueryField] = [
        turnoverField(id: "turnoverCycles", name: "Turnover cycles completed",
                      help: "How many times you’ve listened through the whole album (every track at least once since the last time).",
                      column: .standard(for: .numeric, style: .integer, width: 130)) { .number(Double($0.cyclesCompleted)) },
        turnoverField(id: "turnoverRate", name: "Days per turnover cycle",
                      help: "The median number of days a full listen-through took. No value if you haven’t completed one.",
                      column: .standard(for: .numeric, style: .decimal(1), width: 130)) { $0.rateDays.map { .number($0) } },
        turnoverField(id: "turnoverLast", name: "Last completed a cycle", type: .date,
                      help: "The day you last finished a full listen-through. No value if you never have.") { $0.lastTurnoverDate.map { .date($0) } },
        turnoverField(id: "turnoverHeard", name: "Tracks heard this cycle",
                      help: "How many of its tracks you’ve heard since the last completed cycle.",
                      column: .standard(for: .numeric, style: .integer, width: 120)) { .number(Double($0.inProgressHeard)) },
        turnoverField(id: "turnoverToGo", name: "Tracks to go this cycle",
                      help: "Tracks still unheard before this cycle completes — the “N tracks to go” on the Overview card.",
                      column: .standard(for: .numeric, style: .integer, width: 120)) { .number(Double($0.inProgressTotal - $0.inProgressHeard)) },
        turnoverField(id: "turnoverTracks", name: "Tracks on the album",
                      help: "The tracklist size turnover is measured against: the album’s real tracklist when it was matched, otherwise the tracks you’ve actually played.",
                      column: .standard(for: .numeric, style: .integer, width: 120)) { .number(Double($0.trackCount)) },
        fullListenField(id: "fullListens", name: "Full listens",
                        help: "How many times you’ve played the album from start to finish in one go.",
                        column: .standard(for: .numeric, style: .integer, width: 110)) { .number(Double($0.count)) },
        fullListenField(id: "fullListenLast", name: "Last full listen", type: .date,
                        help: "The day you last played the album from start to finish in one go. No value if you never have.") { $0.last.map { .date($0) } },
    ]
}
