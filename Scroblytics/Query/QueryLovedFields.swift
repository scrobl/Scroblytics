import Foundation

/// The Last.fm "loved" flag, wrapping `LovedTracksEngine.lovedSet` — the same membership test the
/// Top Charts hearts use (`lovedKey(artist, track)` ∈ set), read from a snapshot of the synced
/// loved list. A track that isn't in the list is "not loved"; it is never "unknown".
extension QueryFieldRegistry {
    private static func lovedRatio(
        tracks: Set<String>, lovedKeys: Set<String>
    ) -> QueryCell {
        guard !tracks.isEmpty else { return .missing }
        let lovedCount = tracks.intersection(lovedKeys).count
        return .value(.number(Double(lovedCount) / Double(tracks.count)))
    }

    /// Loved songs ÷ songs on the album's tracklist, for every album of the run, over the whole library. An album with no real
    /// tracklist has no value: measuring against the songs played would call one loved play a wholly loved album. A listed song
    /// counts as loved under the tracklist's spelling or under one it was played with, so a love for a song never played counts.
    private static func albumLovedRatios(_ run: QueryRun) -> [QueryEntityID: QueryCell] {
        run.memoized("lovedRatio.albums") {
            let snapshot = run.snapshots.turnover
            let lovedKeys = run.snapshots.lovedKeys
            let byArtist = run.snapshots.turnoverGroups.groups(for: run.allTimeScrobbles, separating: snapshot.separateEditions, compilations: run.compilations.names)
            var byGroup: [String: QueryCell] = [:]
            return Dictionary(uniqueKeysWithValues: run.universe.entities.compactMap { entity -> (QueryEntityID, QueryCell)? in
                guard let group = byArtist[entity.artist].flatMap({ AlbumTurnoverEngine.findAlbumGroup($0, album: entity.name) })
                else { return nil }
                let key = AlbumTurnoverEngine.groupKey(for: group)
                if let known = byGroup[key] { return (entity.id, known) }
                let cell: QueryCell
                switch snapshot.tracklist(for: group) {
                case .pending: cell = .pending
                case .none: cell = .missing
                case .titles(let listed):
                    func song(_ title: String) -> String { TextNormalization.normalizeTrackTitleFolded(title) }
                    func isLoved(_ title: String) -> Bool { lovedKeys.contains(TextNormalization.lovedKey(artist: group.artist, track: title)) }
                    let songs = Set(listed.map(song).filter { !$0.isEmpty })
                    let lovedPlays = group.scrobbles.filter { lovedKeys.contains(TextNormalization.lovedKey(artist: $0.artistName, track: $0.trackName)) }
                    let loved = Set((listed.filter(isLoved) + lovedPlays.map(\.trackName)).map(song))
                    cell = songs.isEmpty ? .missing : .value(.number(Double(songs.intersection(loved).count) / Double(songs.count)))
                }
                byGroup[key] = cell
                return (entity.id, cell)
            })
        }
    }

    static let lovedFields: [QueryField] = [
        QueryField(
            id: "loved", name: "Loved", group: .flags, type: .boolean, targets: [.track],
            column: QueryColumnSpec(alignment: .center, style: .custom("lovedHeart"), width: 70),
            help: "Whether you’ve loved the track on Last.fm, as of the last sync (or your last love/unlove in the app)."
        ) { run, _, entities in
            let loved = run.snapshots.lovedKeys
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                (entity.id, .value(.bool(loved.contains(TextNormalization.lovedKey(artist: entity.artist, track: entity.name)))))
            })
        },
        QueryField(
            id: "artistLovedRatio", name: "Artist loved ratio", group: .sentiment, type: .numeric, targets: [.artist, .album, .track],
            column: .standard(for: .numeric, style: .percent, width: 110),
            help: "The share of this artist’s distinct tracks in your whole scrobble library that are currently loved on Last.fm."
        ) { run, _, entities in
            let tracksByArtist: [String: Set<String>] = run.memoized("lovedRatio.tracksByArtist") {
                var result: [String: Set<String>] = [:]
                for scrobble in run.allTimeScrobbles {
                    result[scrobble.artistName, default: []].insert(
                        TextNormalization.lovedKey(artist: scrobble.artistName, track: scrobble.trackName)
                    )
                }
                return result
            }
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                (entity.id, lovedRatio(tracks: tracksByArtist[entity.artist] ?? [], lovedKeys: run.snapshots.lovedKeys))
            })
        },
        QueryField(
            id: "albumLovedRatio", name: "Album loved ratio", group: .sentiment, type: .numeric, targets: [.album],
            column: .standard(for: .numeric, style: .percent, width: 110),
            help: "The share of all the album’s tracks that are currently loved on Last.fm, whether or not you’ve played them. Needs the album’s tracklist to be looked up first; no value when it has none.",
            isBackgroundResolved: true, resolver: .albumTracklists
        ) { run, _, entities in
            let ratios = albumLovedRatios(run)
            return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, ratios[$0.id] ?? .missing) })
        },
    ]

    static let flaggedFields: [QueryField] = [
        QueryField(
            id: "flagged", name: "Flagged", group: .flags, type: .boolean, targets: [.track],
            column: QueryColumnSpec(alignment: .center, style: .custom("flaggedFlag"), width: 70),
            help: "Whether the track has been added to your Flagged Tracks collection."
        ) { run, _, entities in
            let flagged = run.snapshots.flaggedKeys
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                (
                    entity.id,
                    .value(.bool(flagged.contains(
                        TextNormalization.lovedKey(artist: entity.artist, track: entity.name)
                    )))
                )
            })
        },
    ]
}
