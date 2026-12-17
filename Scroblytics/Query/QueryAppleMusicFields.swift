import Foundation

/// Fields that read what Apple Music knows about a song, album or artist (`AppleMusicDetailsIndex`): when it was added to the library and
/// its genre. They answer from the saved read of the library, so they work while Music is closed, and are empty until the library has been
/// read (Settings › Sync › Apple Music library details). Tempo is not a separate field: Music's tempo tag is one more source for the
/// existing BPM, Tempo range and Tempo source fields.
extension QueryFieldRegistry {
    /// The matching index for this run, built once (and kept between runs for as long as neither the saved read nor the history changes).
    private static func musicIndex(_ run: QueryRun) -> AppleMusicDetailsIndex? {
        guard let file = run.snapshots.appleMusic.file else { return nil }
        return run.memoized("appleMusicIndex") { AppleMusicDetailsIndexCache.index(for: file, scrobbles: run.allTimeScrobbles) }
    }

    private static func musicRows(_ index: AppleMusicDetailsIndex, _ entity: QueryEntity, _ run: QueryRun) -> [AppleMusicDetailRow] {
        switch entity.target {
        case .track: index.rows(artist: entity.artist, track: entity.name)
        case .album where TextNormalization.isCompilationArtist(entity.artist): index.compilationRows(row: entity.name, artists: run.lookupArtists(entity))
        case .album: index.rows(artist: entity.artist, album: entity.name)
        case .artist: index.rows(artist: entity.name)
        case .scrobble, .session: []
        }
    }

    /// Which playlist the "In Apple Music playlist" field asks about.
    static let playlistParameterID = "playlist"

    private static let inPlaylist: QueryField = {
        var field = QueryField(
            id: "inPlaylist", name: "In Apple Music playlist", group: .appleMusic, type: .boolean, targets: [.track],
            parameters: [QueryFieldParameter(
                id: playlistParameterID, label: "Playlist", options: [], defaultValue: .text(""), showsDefaultInTitle: false,
                help: "The playlist to look in, by name. Smart playlists work too.", acceptsAnyText: true
            )],
            help: "Whether the song is in the Apple Music playlist you choose. Scroblytics reads that playlist when you first choose it, and again after a sync while Music is open, so it answers while Music is closed; it never opens Music and never changes anything there. Songs are matched the same cautious way as other Apple Music details. Until the playlist has been read, or if Music has none of that name, there is no value."
        ) { run, parameters, entities in
            guard case .text(let name)? = parameters[playlistParameterID], !name.isEmpty,
                  let songs = run.snapshots.playlists.songs(of: name)
            else { return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, QueryCell.missing) }) }
            // One reading of the history for however many playlists the run asks about.
            let history = run.memoized("playlistHistory") { AppleMusicDetailsIndex.History(run.allTimeScrobbles) }
            let index = run.memoized("playlist.\(ApplePlaylistsStorage.key(name))") { ApplePlaylistsSnapshot.index(songs, history: history) }
            return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, QueryCell.value(.bool(!index.rows(artist: $0.artist, track: $0.name).isEmpty))) })
        }
        // A playlist's name is the person's own; Ask has no list of them to choose from.
        field.askable = false
        return field
    }()

    static let appleMusicFields: [QueryField] = [
        inPlaylist,
        QueryField(
            id: "musicDateAdded", name: "Date added to Apple Music", group: .appleMusic, type: .date, targets: [.track, .album, .artist],
            column: .standard(for: .date),
            help: "When the song was added to your Apple Music library (the copy on the album you play it under, if the library holds it more than once); for an album or artist, the earliest of its songs. Last.fm only knows when a song was scrobbled, so this is the way to ask about when you got something. Songs that aren't in your library, and everything until the library has been read in Settings, have no value."
        ) { run, _, entities in
            guard let index = musicIndex(run) else { return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, QueryCell.missing) }) }
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                guard let added = AppleMusicDetailsIndex.earliestAdded(musicRows(index, entity, run)) else { return (entity.id, QueryCell.missing) }
                return (entity.id, QueryCell.value(.date(added)))
            })
        },
        QueryField(
            id: "musicGenre", name: "Apple Music genre", group: .appleMusic, type: .text, targets: [.track, .album, .artist],
            column: .standard(for: .text, width: 150),
            help: "The genre Apple Music holds for the song (the copy on the album you play it under, if the library holds it more than once); for an album or artist, the genre most of its songs carry. Songs that aren't in your library, and everything until the library has been read in Settings, have no value."
        ) { run, _, entities in
            guard let index = musicIndex(run) else { return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, QueryCell.missing) }) }
            return Dictionary(uniqueKeysWithValues: entities.map { entity in
                guard let genre = AppleMusicDetailsIndex.commonGenre(musicRows(index, entity, run)) else { return (entity.id, QueryCell.missing) }
                return (entity.id, QueryCell.value(.text(genre)))
            })
        },
    ]
}
