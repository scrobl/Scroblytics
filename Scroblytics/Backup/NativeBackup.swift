import CryptoKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let scroblyticsBackup = UTType(exportedAs: "com.scroblytics.native-backup", conformingTo: .json)

    /// What a backup file can be recognised as when choosing one to restore. The type is declared in Info.plist, but
    /// macOS only reads that once it has registered the app, so until then a `.scroblyticsbackup` file has a generated
    /// type that matches neither entry above. The file-extension type is the fallback that keeps it selectable.
    static var scroblyticsBackupChoices: [UTType] {
        [.scroblyticsBackup, .json] + [UTType(filenameExtension: "scroblyticsbackup")].compactMap { $0 }
    }
}

struct NativeBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { UTType.scroblyticsBackupChoices }

    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ListeningHistoryCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@ModelActor
actor ListeningHistoryCSVExporter {
    func makeDocument() throws -> ListeningHistoryCSVDocument {
        let descriptor = FetchDescriptor<Scrobble>(sortBy: [SortDescriptor(\.playedAt)])
        let scrobbles = try modelContext.fetch(descriptor)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var csv = "\u{FEFF}artist,album,track,played_at_utc,unix_timestamp,image_url\r\n"
        csv.reserveCapacity(max(1_024, scrobbles.count * 120))
        for scrobble in scrobbles {
            let fields = [
                scrobble.artistName,
                scrobble.albumName,
                scrobble.trackName,
                formatter.string(from: scrobble.playedAt),
                String(Int(scrobble.playedAt.timeIntervalSince1970)),
                scrobble.imageURL ?? ""
            ]
            csv += fields.map(Self.escape).joined(separator: ",") + "\r\n"
        }
        return ListeningHistoryCSVDocument(data: Data(csv.utf8))
    }

    private static func escape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

/// Every model stored in the database, in one place: the app builds its schema from this list, and `BackupCoverageChecks` requires
/// each of them to be classified as either in the backup or rebuildable, so a new one cannot be left out of a backup unnoticed.
enum AppSchema {
    static let modelTypes: [any PersistentModel.Type] = [
        Scrobble.self, Artist.self, Album.self, Track.self, SyncState.self,
        FlaggedTrack.self, SavedQuery.self, LinerNote.self, ToolFilterSetting.self, AppSettings.self,
        AlbumTracklistCacheEntry.self, ReverbPoolCache.self, AlbumTurnoverCompletionCache.self, TrackDurationCacheEntry.self, TrackBPMCacheEntry.self,
        SimilarityLookupCacheEntry.self, LovedTrackEntry.self, EntityCommunityTagCacheEntry.self, UserEntityTagCacheEntry.self, PersonalTagSyncState.self,
        TrackReleaseDateCacheEntry.self, PopularityCacheEntry.self, SavedConditionSet.self, AlbumImageOverride.self, LibraryPresenceEntry.self,
        LibraryPresenceCheck.self, LibraryGapDismissal.self, LovedAuditDecision.self, ReleaseYearDecision.self, AlbumEditionMatch.self,
        TagPlaylistRule.self, AutoPlaylist.self, ArtistOriginEntry.self, ArtistOriginEdit.self, OriginAreaCacheEntry.self, NameCorrection.self,
        CustomIcon.self, CompilationChoice.self, AlbumTrackDecision.self,
    ]
}

enum NativeBackupFormat {
    static let currentVersion = 1

    struct Archive: Codable {
        let format: String
        let formatVersion: Int
        var createdAt: Date
        let appVersion: String
        let username: String?
        var albums: [AlbumRecord]
        var tracks: [TrackRecord]
        var artistImages: [ArtistImageRecord]
        var albumImages: [AlbumImageRecord]
        var flaggedTracks: [FlaggedTrackRecord]
        var savedConditionSets: [SavedConditionSetRecord]
        var legacySavedQueries: [SavedQueryRecord]
        var linerNotes: [LinerNoteRecord]
        var toolFilters: [ToolFilterRecord]
        /// Tracks confirmed in Library Gaps (stored under their original "dismissed" name). Optional so archives written before it existed still decode — and
        /// restoring one of those leaves the current confirmations alone.
        var dismissedLibraryGaps: [DismissedLibraryGapRecord]?
        /// Loved Status Audit decisions ("same track" / "different tracks"). Optional for the same reason as above.
        var lovedAuditDecisions: [LovedAuditDecisionRecord]?
        /// Release Year Audit decisions. Optional for the same reason as above.
        var releaseYearDecisions: [ReleaseYearDecisionRecord]?
        /// Tag Management playlist rules. Optional for the same reason as above.
        var tagRules: [TagRuleRecord]?
        /// Editions counted on their own, with their match decisions. Optional for the same reason as above.
        var albumEditionMatches: [AlbumEditionMatchRecord]?
        /// Your own corrections to where artists are from (and the MusicBrainz artists you picked). Not the looked-up places, which can be fetched again.
        /// Optional for the same reason as above.
        var artistOrigins: [ArtistOriginRecord]?
        /// Your own capitalization and spacing corrections to artist, album and track names (and the "looks right" marks). Optional for the same reason as above.
        var nameCorrections: [NameCorrectionRecord]?
        var albumTrackDecisions: [AlbumTrackDecisionRecord]?
        /// The icons you defined (not which songs match them, which is worked out again). Optional for the same reason as above.
        var customIcons: [CustomIconRecord]?
        /// Your choices about which albums are compilations (Always / Never; automatic albums have no record). Optional for the same reason as above.
        var compilationChoices: [CompilationChoiceRecord]?
        /// The Apple Music playlists kept up to date (what each is made from, not its tracks). Optional for the same reason as above.
        var autoPlaylists: [AutoPlaylistRecord]?
        /// The weather home place and the trips (where you were, for the weather). Optional for the same reason as above: restoring an
        /// archive without it leaves the current ones alone. Not the downloaded weather, which can be fetched again.
        var weatherLocations: WeatherLocationBook?
        /// What Overview shows and in what order, when you changed it. Optional for the same reason as above: restoring an archive without it
        /// leaves the current arrangement alone.
        var overviewLayout: OverviewLayout?
        var theme: String
        var images: [String: Data]
    }

    struct AlbumRecord: Codable {
        let artist: String
        let title: String
        let releaseDateOverride: String?
        let customImageFilename: String?
        let matchMode: String?
        let canonicalArtist: String?
        let canonicalAlbum: String?
        let manualTracklist: [String]?
    }

    struct TrackRecord: Codable {
        let artist: String
        let title: String
        let durationOverrideSeconds: Int?
        let bpmOverride: Double?
        let releaseDateOverride: String?
        let customImageFilename: String?
        /// The album the release date was set for (absent = any album, as in older archives).
        var releaseDateOverrideAlbum: String? = nil
    }

    struct ArtistImageRecord: Codable { let artist: String; let filename: String }
    struct AlbumImageRecord: Codable { let artist: String; let album: String; let filename: String }
    struct FlaggedTrackRecord: Codable { let artist: String; let track: String; let album: String?; let flaggedAt: Date }
    struct SavedConditionSetRecord: Codable { let id: UUID; let name: String; let specJSON: Data; let createdAt: Date; let updatedAt: Date }
    struct SavedQueryRecord: Codable { let id: String; let name: String; let queryJSON: Data; let createdAt: Date; let columns: [String]? }
    struct LinerNoteRecord: Codable {
        let id: String; let periodType: String; let from: Date; let to: Date; let label: String
        let optionsJSON: Data; let text: String; let generatedText: String; let generatedAt: Date; let updatedAt: Date
    }
    struct TagRuleRecord: Codable {
        let id: UUID; let playlistPersistentID: String; let playlistName: String; let tags: [String]
        let mirrorRemovals: Bool; let createdAt: Date; let lastAppliedAt: Date?
    }
    struct DismissedLibraryGapRecord: Codable { let artist: String; let track: String; let dismissedAt: Date; var nearMatch: String? = nil }
    struct LovedAuditDecisionRecord: Codable {
        let lastfmArtist: String; let lastfmTrack: String; let appleArtist: String; let appleTrack: String
        let sameTrack: Bool; let decidedAt: Date
    }
    struct AlbumTrackDecisionRecord: Codable {
        let artist: String; let album: String; let separateEdition: Bool; let playedTitle: String; let tracklistTitle: String?
        let verdict: String; let decidedAt: Date
    }
    struct ReleaseYearDecisionRecord: Codable {
        let albumKey: String; let artist: String; let album: String; let verdict: String
        let scroblyticsYear: Int; let musicYear: Int; let previousOverride: String?; let decidedAt: Date
        /// Optional, and last, so archives from before tracks were compared decode unchanged.
        var tracksSignature: String? = nil; var albumChanged: Bool? = nil; var trackChangesJSON: Data? = nil
    }
    struct AutoPlaylistRecord: Codable {
        let id: UUID; let name: String; let playlistPersistentID: String
        let recipeKind: String; let recipeData: Data; let sourceSummary: String
        let isEnabled: Bool; let createdAt: Date
    }
    struct CustomIconRecord: Codable {
        let id: UUID; let name: String; let symbol: String; let colorHex: String; let ruleData: Data
        let isEnabled: Bool; let sortOrder: Int; let createdAt: Date; let updatedAt: Date
    }
    struct AlbumEditionMatchRecord: Codable {
        let artist: String; let title: String
        let matchMode: String?; let canonicalArtist: String?; let canonicalAlbum: String?; let manualTracklist: [String]?
        /// False = reviewed and kept merged. Absent in archives written before it existed, which means true.
        var countsSeparately: Bool? = nil
    }
    struct CompilationChoiceRecord: Codable {
        let album: String
        let verdict: String
    }
    struct NameCorrectionRecord: Codable {
        let kind: String
        let artist: String
        let original: String
        let display: String?
        let status: String
    }
    struct ArtistOriginRecord: Codable {
        let artist: String
        let city: String?; let region: String?; let country: String?; let countryCode: String?
        let chosenMBID: String?
        let confirmed: Bool
    }
    struct ToolFilterRecord: Codable { let toolId: String; let optionsJSON: Data; let advancedGroupsJSON: Data }
}

enum NativeBackupError: LocalizedError {
    case wrongFormat
    case unsupportedVersion(Int)
    case verificationFailed

    var errorDescription: String? {
        switch self {
        case .wrongFormat:
            return "This is not a Scroblytics backup."
        case .unsupportedVersion(let version):
            return "This backup uses format version \(version), which this version of Scroblytics cannot restore."
        case .verificationFailed:
            return "The backup was written but did not read back the same, so it was not kept."
        }
    }
}

@MainActor
enum NativeBackupEngine {
    struct Summary {
        let albums: Int
        let tracks: Int
        let customImages: Int
        let flaggedTracks: Int
        let savedQueries: Int
        var dismissedLibraryGaps = 0
        var lovedAuditDecisions = 0
        var releaseYearDecisions = 0
        var tagRules = 0
        var albumEditionMatches = 0
        var weatherTrips = 0
        var autoPlaylists = 0
        var artistOrigins = 0
        var nameCorrections = 0
        var customIcons = 0
        var compilationChoices = 0
        var albumTrackDecisions = 0

        /// Everything counted, so "is there anything to save" is one comparison.
        var total: Int {
            albums + tracks + customImages + flaggedTracks + savedQueries + dismissedLibraryGaps + lovedAuditDecisions + releaseYearDecisions
                + tagRules + albumEditionMatches + weatherTrips + autoPlaylists + artistOrigins + nameCorrections
                + customIcons + compilationChoices + albumTrackDecisions
        }

        var description: String {
            var text = "\(albums) album edits · \(tracks) track edits · \(customImages) images · \(flaggedTracks) flagged tracks · \(savedQueries) saved queries"
            if dismissedLibraryGaps > 0 { text += " · \(dismissedLibraryGaps) accepted library gaps" }
            if lovedAuditDecisions > 0 { text += " · \(lovedAuditDecisions) loved-audit decisions" }
            if releaseYearDecisions > 0 { text += " · \(releaseYearDecisions) release-year decisions" }
            if tagRules > 0 { text += " · \(tagRules) tag rules" }
            if albumEditionMatches > 0 { text += " · \(albumEditionMatches) editions counted separately" }
            if weatherTrips > 0 { text += " · \(weatherTrips) weather trips" }
            if autoPlaylists > 0 { text += " · \(autoPlaylists) automatic playlists" }
            if artistOrigins > 0 { text += " · \(artistOrigins) artist origin edits" }
            if nameCorrections > 0 { text += " · \(nameCorrections) name corrections" }
            if customIcons > 0 { text += " · \(customIcons) custom icons" }
            if compilationChoices > 0 { text += " · \(compilationChoices) compilation choices" }
            if albumTrackDecisions > 0 { text += " · \(albumTrackDecisions) unmatched-track decisions" }
            return text
        }
    }

    static func makeDocument(context: ModelContext) throws -> NativeBackupDocument {
        NativeBackupDocument(data: try encode(try makeArchive(context: context)))
    }

    /// A backup ready to write.
    struct EncodedBackup: Sendable {
        let data: Data
        let summary: Summary
        /// False when nothing you created exists yet (an empty file would only be noise).
        let savesAnything: Bool
    }

    /// A backup's bytes, checked: the records are encoded, decoded again and every count must match, so a file that can't be restored
    /// is never counted as a backup. (The pictures are plain bytes inside the file; the caller compares the written file with these
    /// bytes exactly.) Needs no database, so the automatic backup runs it off the main actor.
    nonisolated static func encodeVerified(_ archive: NativeBackupFormat.Archive) throws -> EncodedBackup {
        let data = try encode(archive)
        var records = archive
        records.images = [:]
        let reread = try decode(try encode(records))
        guard summary(for: reread).description == summary(for: records).description, reread.linerNotes.count == archive.linerNotes.count else {
            throw NativeBackupError.verificationFailed
        }
        return EncodedBackup(data: data, summary: summary(for: archive), savesAnything: hasContent(archive))
    }

    static func makeVerifiedBackup(context: ModelContext) throws -> EncodedBackup {
        try encodeVerified(try makeArchive(context: context))
    }

    /// Whether anything you created exists, without keeping the backup: what decides if a backup reminder is worth showing.
    static func hasContentWorthSaving(context: ModelContext) -> Bool {
        guard let archive = try? makeArchive(context: context) else { return false }
        return hasContent(archive)
    }

    nonisolated static func hasContent(_ archive: NativeBackupFormat.Archive) -> Bool {
        summary(for: archive).total > 0 || !archive.linerNotes.isEmpty
    }

    /// A fingerprint of everything a backup would hold apart from when it was made, so "nothing has changed since the last backup" is
    /// one comparison. The pictures are hashed too: replacing one changes it.
    nonisolated static func fingerprint(of archive: NativeBackupFormat.Archive) throws -> String {
        var records = archive
        records.createdAt = .distantPast
        records.images = [:]
        var hasher = SHA256()
        hasher.update(data: try encode(records))
        for name in archive.images.keys.sorted() {
            hasher.update(data: Data(name.utf8))
            if let bytes = archive.images[name] { hasher.update(data: bytes) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func encode(_ archive: NativeBackupFormat.Archive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(archive)
    }

    static func inspect(document: NativeBackupDocument) throws -> (NativeBackupFormat.Archive, Summary) {
        let archive = try decode(document.data)
        return (archive, summary(for: archive))
    }

    static func restore(_ archive: NativeBackupFormat.Archive, context: ModelContext) throws {
        try validate(archive)
        try clearRestorableData(context: context)

        for record in archive.albums {
            // A compilation's own row has no artist row (see `Album.isCompilationRow`).
            let artist = TextNormalization.isCompilationArtist(record.artist) ? nil : try findOrCreateArtist(named: record.artist, context: context)
            let key = TextNormalization.albumIdentityKey(artist: record.artist, album: record.title)
            var descriptor = FetchDescriptor<Album>(predicate: #Predicate { $0.identityKey == key })
            descriptor.fetchLimit = 1
            let album = try context.fetch(descriptor).first ?? Album(
                identityKey: key,
                title: record.title,
                normalizedTitle: TextNormalization.normalizeAlbumName(record.title),
                artist: artist
            )
            if album.modelContext == nil { context.insert(album) }
            album.releaseDateOverride = record.releaseDateOverride
            album.customImageFilename = record.customImageFilename
            album.matchResolutionMode = record.matchMode.flatMap(AlbumMatchMode.init(rawValue:))
            album.canonicalArtist = record.canonicalArtist
            album.canonicalAlbum = record.canonicalAlbum
            album.manualTracklist = record.manualTracklist
        }

        for record in archive.tracks {
            let artist = try findOrCreateArtist(named: record.artist, context: context)
            let key = TextNormalization.lovedKey(artist: record.artist, track: record.title)
            var descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.identityKey == key })
            descriptor.fetchLimit = 1
            let track = try context.fetch(descriptor).first ?? Track(
                identityKey: key,
                title: record.title,
                normalizedTitle: record.title.trimmingCharacters(in: .whitespaces).lowercased(),
                artist: artist
            )
            if track.modelContext == nil { context.insert(track) }
            track.durationOverrideSeconds = record.durationOverrideSeconds
            track.bpmOverride = record.bpmOverride
            track.releaseDateOverride = record.releaseDateOverride
            track.releaseDateOverrideAlbum = record.releaseDateOverride == nil ? nil : record.releaseDateOverrideAlbum
            track.customImageFilename = record.customImageFilename
        }

        for record in archive.artistImages {
            let artist = try findOrCreateArtist(named: record.artist, context: context)
            artist.customImageFilename = record.filename
        }
        restoreAlbumImageOverrides(archive.albumImages, context: context)
        for record in archive.flaggedTracks {
            context.insert(FlaggedTrack(artist: record.artist, track: record.track, album: record.album, flaggedAt: record.flaggedAt))
        }
        for record in archive.savedConditionSets {
            context.insert(SavedConditionSet(id: record.id, name: record.name, specJSON: record.specJSON, createdAt: record.createdAt, updatedAt: record.updatedAt))
        }
        for record in archive.legacySavedQueries {
            context.insert(SavedQuery(remoteId: record.id, name: record.name, queryJSON: record.queryJSON, createdAt: record.createdAt, columns: record.columns))
        }
        for record in archive.linerNotes {
            context.insert(LinerNote(remoteId: record.id, periodType: record.periodType, from: record.from, to: record.to, label: record.label, optionsJSON: record.optionsJSON, text: record.text, generatedText: record.generatedText, generatedAt: record.generatedAt, updatedAt: record.updatedAt))
        }
        for record in archive.toolFilters {
            context.insert(ToolFilterSetting(toolId: record.toolId, optionsJSON: record.optionsJSON, advancedGroupsJSON: record.advancedGroupsJSON))
        }
        try restoreDismissedLibraryGaps(archive.dismissedLibraryGaps, context: context, save: false)
        try restoreLovedAuditDecisions(archive.lovedAuditDecisions, context: context, save: false)
        try restoreReleaseYearDecisions(archive.releaseYearDecisions, context: context, save: false)
        try restoreTagRules(archive.tagRules, context: context, save: false)
        try restoreAlbumEditionMatches(archive.albumEditionMatches, context: context, save: false)
        try restoreAutoPlaylists(archive.autoPlaylists, context: context, save: false)
        try restoreArtistOrigins(archive.artistOrigins, context: context, save: false)
        try restoreNameCorrections(archive.nameCorrections, context: context, save: false)
        try restoreCustomIcons(archive.customIcons, context: context, save: false)
        try restoreCompilationChoices(archive.compilationChoices, context: context, save: false)
        try restoreAlbumTrackDecisions(archive.albumTrackDecisions, context: context, save: false)
        restoreWeatherLocations(archive.weatherLocations)
        restoreOverviewLayout(archive.overviewLayout)

        UserDefaults.standard.set(archive.theme, forKey: AppearancePreference.storageKey)
        let appSettings = try context.fetch(FetchDescriptor<AppSettings>()).first
        if let appSettings { appSettings.theme = archive.theme } else { context.insert(AppSettings(theme: archive.theme)) }
        try restoreImages(archive.images)
        try context.save()
        reloadNameCorrections(context: context)
        reloadCompilationChoices(context: context)
        AlbumTrackDecisions.reload(context: context)
        NotificationCenter.default.post(name: .customIconsDidChange, object: nil)
        NotificationCenter.default.post(name: .markedTracksDidChange, object: nil)
    }

    /// Replaces the custom icons with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreCustomIcons(_ records: [NativeBackupFormat.CustomIconRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<CustomIcon>()) { context.delete(item) }
        var seen = Set<UUID>()
        for record in records {
            guard seen.insert(record.id).inserted else { continue }
            context.insert(CustomIcon(
                id: record.id, name: record.name, symbol: record.symbol, colorHex: record.colorHex, ruleData: record.ruleData,
                isEnabled: record.isEnabled, sortOrder: record.sortOrder, createdAt: record.createdAt, updatedAt: record.updatedAt
            ))
        }
        if save { try context.save() }
    }

    static func customIconRecords(context: ModelContext) throws -> [NativeBackupFormat.CustomIconRecord] {
        try context.fetch(FetchDescriptor<CustomIcon>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])).map {
            NativeBackupFormat.CustomIconRecord(
                id: $0.id, name: $0.name, symbol: $0.symbol, colorHex: $0.colorHex, ruleData: $0.ruleData, isEnabled: $0.isEnabled,
                sortOrder: $0.sortOrder, createdAt: $0.createdAt, updatedAt: $0.updatedAt
            )
        }
    }

    /// Puts back the weather home place and trips. `nil` (an archive from before they were backed up) leaves the current ones alone. The
    /// weather for them is downloaded again, if weather is on.
    static func restoreWeatherLocations(_ book: WeatherLocationBook?, tripsFile: URL = WeatherTripStore.defaultFile(), defaults: UserDefaults = .standard) {
        guard let book else { return }
        if let home = book.home { WeatherSettings.setPlace(home, defaults: defaults) }
        WeatherTripStore.save(book.trips, file: tripsFile)
        WeatherStatus.removeCaches(ofTripsNotIn: book.trips)
        NotificationCenter.default.post(name: .weatherDidUpdate, object: nil)
    }

    /// Puts back the Overview arrangement. `nil` (never changed, or an archive from before it was backed up) leaves the current one alone.
    static func restoreOverviewLayout(_ layout: OverviewLayout?, defaults: UserDefaults = .standard) {
        guard let layout else { return }
        OverviewLayoutStore.save(layout, defaults: defaults)
        NotificationCenter.default.post(name: .overviewLayoutDidChange, object: nil)
    }

    /// Replaces the Library Gaps confirmations with the archive's. `nil` — an archive from before they were backed
    /// up — leaves the current ones alone rather than wiping them.
    /// Puts album picture overrides back. The key is the one the app itself files and finds a picture under (`ImageStore`,
    /// `ImageResolutionEngine`): the exact album name, so editions keep their own pictures. The group key (`albumIdentityKey`) strips
    /// edition wording, so a picture restored under it was never found again and two editions of one album collapsed into one row.
    static func restoreAlbumImageOverrides(_ records: [NativeBackupFormat.AlbumImageRecord], context: ModelContext) {
        for record in records {
            let key = TextNormalization.albumArtworkIdentityKey(artist: record.artist, album: record.album)
            context.insert(AlbumImageOverride(identityKey: key, artist: record.artist, album: record.album, filename: record.filename))
        }
    }

    static func restoreDismissedLibraryGaps(_ records: [NativeBackupFormat.DismissedLibraryGapRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<LibraryGapDismissal>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            let key = LibraryGapsEngine.key(artist: record.artist, track: record.track)
            guard seen.insert(key).inserted else { continue }
            context.insert(LibraryGapDismissal(matchKey: key, artist: record.artist, track: record.track, dismissedAt: record.dismissedAt, nearMatch: record.nearMatch))
        }
        if save { try context.save() }
    }

    /// Replaces the Loved Status Audit decisions with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreLovedAuditDecisions(_ records: [NativeBackupFormat.LovedAuditDecisionRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<LovedAuditDecision>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            let key = LovedStatusAuditEngine.pairKey(
                lastfm: .init(artist: record.lastfmArtist, track: record.lastfmTrack), apple: .init(artist: record.appleArtist, track: record.appleTrack)
            )
            guard seen.insert(key).inserted else { continue }
            context.insert(LovedAuditDecision(
                pairKey: key, lastfmArtist: record.lastfmArtist, lastfmTrack: record.lastfmTrack,
                appleArtist: record.appleArtist, appleTrack: record.appleTrack, sameTrack: record.sameTrack, decidedAt: record.decidedAt
            ))
        }
        if save { try context.save() }
    }

    /// Replaces the Release Year Audit decisions with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreReleaseYearDecisions(_ records: [NativeBackupFormat.ReleaseYearDecisionRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<ReleaseYearDecision>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            guard seen.insert(record.albumKey).inserted else { continue }
            context.insert(ReleaseYearDecision(
                albumKey: record.albumKey, artist: record.artist, album: record.album, verdict: record.verdict,
                scroblyticsYear: record.scroblyticsYear, musicYear: record.musicYear, previousOverride: record.previousOverride, decidedAt: record.decidedAt,
                tracksSignature: record.tracksSignature, albumChanged: record.albumChanged, trackChangesJSON: record.trackChangesJSON
            ))
        }
        if save { try context.save() }
    }

    /// Replaces the automatic playlists with the archive's; `nil` (an older archive) leaves the current ones alone. A restored playlist
    /// keeps its Music ID (which still works on the same Mac), and is refreshed from scratch on the next sync.
    static func restoreAutoPlaylists(_ records: [NativeBackupFormat.AutoPlaylistRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<AutoPlaylist>()) { context.delete(item) }
        var seen = Set<UUID>()
        for record in records {
            guard seen.insert(record.id).inserted else { continue }
            context.insert(AutoPlaylist(
                id: record.id, name: record.name, playlistPersistentID: record.playlistPersistentID, recipeKind: record.recipeKind,
                recipeData: record.recipeData, sourceSummary: record.sourceSummary, isEnabled: record.isEnabled, createdAt: record.createdAt
            ))
        }
        if save { try context.save() }
    }

    static func autoPlaylistRecords(context: ModelContext) throws -> [NativeBackupFormat.AutoPlaylistRecord] {
        try context.fetch(FetchDescriptor<AutoPlaylist>(sortBy: [SortDescriptor(\.createdAt)])).map {
            NativeBackupFormat.AutoPlaylistRecord(
                id: $0.id, name: $0.name, playlistPersistentID: $0.playlistPersistentID, recipeKind: $0.recipeKind,
                recipeData: $0.recipeData, sourceSummary: $0.sourceSummary, isEnabled: $0.isEnabled, createdAt: $0.createdAt
            )
        }
    }

    /// Replaces the editions counted on their own with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreAlbumEditionMatches(_ records: [NativeBackupFormat.AlbumEditionMatchRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<AlbumEditionMatch>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            let key = TextNormalization.editionIdentityKey(artist: record.artist, album: record.title)
            guard seen.insert(key).inserted else { continue }
            let edition = AlbumEditionMatch(editionKey: key, artist: record.artist, title: record.title)
            edition.matchResolutionMode = record.matchMode.flatMap(AlbumMatchMode.init(rawValue:))
            edition.canonicalArtist = record.canonicalArtist
            edition.canonicalAlbum = record.canonicalAlbum
            edition.manualTracklist = record.manualTracklist
            edition.countsSeparately = record.countsSeparately ?? true
            context.insert(edition)
        }
        if save { try context.save() }
    }

    /// Replaces the name corrections with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreNameCorrections(_ records: [NativeBackupFormat.NameCorrectionRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<NameCorrection>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            guard let kind = NameCorrectionKind(rawValue: record.kind), let status = NameCorrectionStatus(rawValue: record.status) else { continue }
            let key: String
            let name = kind == .artist ? record.artist : record.original
            switch kind {
            case .artist: key = NameKeys.artist(record.artist)
            case .album: key = NameKeys.album(artist: record.artist, album: record.original)
            case .track: key = NameKeys.track(artist: record.artist, title: record.original)
            }
            guard seen.insert(key).inserted else { continue }
            context.insert(NameCorrection(
                key: key, kind: kind, artistKey: NameKeys.fold(record.artist), nameKey: NameKeys.fold(name), artist: record.artist,
                original: record.original, display: record.display, status: status
            ))
        }
        if save { try context.save() }
    }

    /// Replaces the compilation choices with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreCompilationChoices(_ records: [NativeBackupFormat.CompilationChoiceRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<CompilationChoice>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            let key = Compilations.key(album: record.album)
            guard !key.isEmpty, let verdict = CompilationChoiceVerdict(rawValue: record.verdict), seen.insert(key).inserted else { continue }
            context.insert(CompilationChoice(key: key, album: record.album, verdict: verdict))
        }
        if save { try context.save() }
    }

    /// Replaces the Unmatched Tracks decisions with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreAlbumTrackDecisions(_ records: [NativeBackupFormat.AlbumTrackDecisionRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<AlbumTrackDecision>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            guard let verdict = AlbumTrackVerdict(rawValue: record.verdict) else { continue }
            let decision = AlbumTrackDecisionSnapshot(artist: record.artist, album: record.album, separateEdition: record.separateEdition, playedTitle: record.playedTitle,
                                                      tracklistTitle: record.tracklistTitle, verdict: verdict, decidedAt: record.decidedAt)
            guard seen.insert(decision.key).inserted else { continue }
            context.insert(AlbumTrackDecisions.row(decision))
        }
        if save { try context.save() }
    }

    /// Rebuilds the in-memory compilation choices from the database and tells the screens, after a restore.
    static func reloadCompilationChoices(context: ModelContext) {
        Compilations.install(choices: Compilations.choices(context: context))
        NotificationCenter.default.post(name: .compilationsDidChange, object: nil)
    }

    /// Rebuilds the in-memory corrections from the database and tells the screens, after a restore.
    static func reloadNameCorrections(context: ModelContext) {
        let rows = (try? context.fetch(FetchDescriptor<NameCorrection>())) ?? []
        NameCorrections.install(rows.compactMap(NameCorrectionSnapshot.init(row:)))
        NotificationCenter.default.post(name: .nameCorrectionsDidChange, object: nil)
    }

    /// Replaces the origin corrections with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreArtistOrigins(_ records: [NativeBackupFormat.ArtistOriginRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<ArtistOriginEdit>()) { context.delete(item) }
        var seen = Set<String>()
        for record in records {
            let key = TextNormalization.artistIdentityKey(record.artist)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let edit = ArtistOriginEdit(normalizedName: key, artist: record.artist)
            edit.overrideCity = record.city
            edit.overrideRegion = record.region
            edit.overrideCountry = record.country
            edit.overrideCountryCode = record.countryCode
            edit.chosenMBID = record.chosenMBID
            edit.confirmed = record.confirmed
            context.insert(edit)
        }
        if save { try context.save() }
    }

    /// Replaces the Tag Management rules with the archive's; `nil` (an older archive) leaves the current ones alone.
    static func restoreTagRules(_ records: [NativeBackupFormat.TagRuleRecord]?, context: ModelContext, save: Bool = true) throws {
        guard let records else { return }
        for item in try context.fetch(FetchDescriptor<TagPlaylistRule>()) { context.delete(item) }
        for record in records {
            context.insert(TagPlaylistRule(
                id: record.id, playlistPersistentID: record.playlistPersistentID, playlistName: record.playlistName, tags: record.tags,
                mirrorRemovals: record.mirrorRemovals, createdAt: record.createdAt, lastAppliedAt: record.lastAppliedAt
            ))
        }
        if save { try context.save() }
    }

    static func makeArchive(context: ModelContext) throws -> NativeBackupFormat.Archive {
        let albums = try context.fetch(FetchDescriptor<Album>()).compactMap { album -> NativeBackupFormat.AlbumRecord? in
            guard album.releaseDateOverride != nil || album.customImageFilename != nil || album.matchResolutionMode != nil else { return nil }
            let artistName = album.artist?.name ?? (album.isCompilationRow ? TextNormalization.variousArtistsLabel : "")
            return .init(artist: artistName, title: album.title, releaseDateOverride: album.releaseDateOverride, customImageFilename: album.customImageFilename, matchMode: album.matchResolutionMode?.rawValue, canonicalArtist: album.canonicalArtist, canonicalAlbum: album.canonicalAlbum, manualTracklist: album.manualTracklist)
        }
        let tracks = try context.fetch(FetchDescriptor<Track>()).compactMap { track -> NativeBackupFormat.TrackRecord? in
            guard track.durationOverrideSeconds != nil || track.bpmOverride != nil || track.releaseDateOverride != nil || track.customImageFilename != nil else { return nil }
            return .init(artist: track.artist?.name ?? "", title: track.title, durationOverrideSeconds: track.durationOverrideSeconds, bpmOverride: track.bpmOverride, releaseDateOverride: track.releaseDateOverride, customImageFilename: track.customImageFilename, releaseDateOverrideAlbum: track.releaseDateOverrideAlbum)
        }
        let artists = try context.fetch(FetchDescriptor<Artist>())
        let artistImages = artists.compactMap { artist in artist.customImageFilename.map { NativeBackupFormat.ArtistImageRecord(artist: artist.name, filename: $0) } }
        let albumImages = try context.fetch(FetchDescriptor<AlbumImageOverride>()).map { NativeBackupFormat.AlbumImageRecord(artist: $0.artist, album: $0.album, filename: $0.filename) }
        let flagged = try context.fetch(FetchDescriptor<FlaggedTrack>()).map { NativeBackupFormat.FlaggedTrackRecord(artist: $0.artist, track: $0.track, album: $0.album, flaggedAt: $0.flaggedAt) }
        let conditions = try context.fetch(FetchDescriptor<SavedConditionSet>()).map { NativeBackupFormat.SavedConditionSetRecord(id: $0.id, name: $0.name, specJSON: $0.specJSON, createdAt: $0.createdAt, updatedAt: $0.updatedAt) }
        let savedQueries = try context.fetch(FetchDescriptor<SavedQuery>()).map { NativeBackupFormat.SavedQueryRecord(id: $0.remoteId, name: $0.name, queryJSON: $0.queryJSON, createdAt: $0.createdAt, columns: $0.columns) }
        let linerNotes = try context.fetch(FetchDescriptor<LinerNote>()).map { NativeBackupFormat.LinerNoteRecord(id: $0.remoteId, periodType: $0.periodType, from: $0.from, to: $0.to, label: $0.label, optionsJSON: $0.optionsJSON, text: $0.text, generatedText: $0.generatedText, generatedAt: $0.generatedAt, updatedAt: $0.updatedAt) }
        let filters = try context.fetch(FetchDescriptor<ToolFilterSetting>()).map { NativeBackupFormat.ToolFilterRecord(toolId: $0.toolId, optionsJSON: $0.optionsJSON, advancedGroupsJSON: $0.advancedGroupsJSON) }
        let filenames = Set(albums.compactMap(\.customImageFilename) + tracks.compactMap(\.customImageFilename) + artistImages.map(\.filename) + albumImages.map(\.filename))
        let images = readImages(named: filenames)
        let dismissed = try context.fetch(FetchDescriptor<LibraryGapDismissal>()).map { NativeBackupFormat.DismissedLibraryGapRecord(artist: $0.artist, track: $0.track, dismissedAt: $0.dismissedAt, nearMatch: $0.nearMatch) }
        let auditDecisions = try context.fetch(FetchDescriptor<LovedAuditDecision>()).map {
            NativeBackupFormat.LovedAuditDecisionRecord(lastfmArtist: $0.lastfmArtist, lastfmTrack: $0.lastfmTrack, appleArtist: $0.appleArtist, appleTrack: $0.appleTrack, sameTrack: $0.sameTrack, decidedAt: $0.decidedAt)
        }
        let yearDecisions = try context.fetch(FetchDescriptor<ReleaseYearDecision>()).map {
            NativeBackupFormat.ReleaseYearDecisionRecord(albumKey: $0.albumKey, artist: $0.artist, album: $0.album, verdict: $0.verdict, scroblyticsYear: $0.scroblyticsYear, musicYear: $0.musicYear, previousOverride: $0.previousOverride, decidedAt: $0.decidedAt, tracksSignature: $0.tracksSignature, albumChanged: $0.albumChanged, trackChangesJSON: $0.trackChangesJSON)
        }
        let tagRules = try context.fetch(FetchDescriptor<TagPlaylistRule>()).map {
            NativeBackupFormat.TagRuleRecord(id: $0.id, playlistPersistentID: $0.playlistPersistentID, playlistName: $0.playlistName, tags: $0.tags, mirrorRemovals: $0.mirrorRemovals, createdAt: $0.createdAt, lastAppliedAt: $0.lastAppliedAt)
        }
        let editionMatches = try context.fetch(FetchDescriptor<AlbumEditionMatch>()).map {
            NativeBackupFormat.AlbumEditionMatchRecord(artist: $0.artist, title: $0.title, matchMode: $0.matchResolutionMode?.rawValue, canonicalArtist: $0.canonicalArtist, canonicalAlbum: $0.canonicalAlbum, manualTracklist: $0.manualTracklist, countsSeparately: $0.countsSeparately)
        }
        let autoPlaylists = try autoPlaylistRecords(context: context)
        let nameCorrections = try context.fetch(FetchDescriptor<NameCorrection>()).map {
            NativeBackupFormat.NameCorrectionRecord(kind: $0.kind, artist: $0.artist, original: $0.original, display: $0.display, status: $0.status)
        }
        let compilationChoices = try context.fetch(FetchDescriptor<CompilationChoice>()).sorted { $0.key < $1.key }.map {
            NativeBackupFormat.CompilationChoiceRecord(album: $0.album, verdict: $0.verdict)
        }
        let trackDecisions = AlbumTrackDecisions.all(context: context).sorted { $0.key < $1.key }.map {
            NativeBackupFormat.AlbumTrackDecisionRecord(artist: $0.artist, album: $0.album, separateEdition: $0.separateEdition, playedTitle: $0.playedTitle, tracklistTitle: $0.tracklistTitle, verdict: $0.verdict.rawValue, decidedAt: $0.decidedAt)
        }
        let originEdits = try context.fetch(FetchDescriptor<ArtistOriginEdit>()).map {
            NativeBackupFormat.ArtistOriginRecord(artist: $0.artist, city: $0.overrideCity, region: $0.overrideRegion, country: $0.overrideCountry, countryCode: $0.overrideCountryCode, chosenMBID: $0.chosenMBID, confirmed: $0.confirmed)
        }
        let trips = WeatherTripStore.load()
        let weatherBook: WeatherLocationBook? = WeatherSettings.place() == nil && trips.isEmpty ? nil : WeatherLocationBook(home: WeatherSettings.place(), trips: trips)
        let username = try context.fetch(FetchDescriptor<SyncState>()).first?.username
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let theme = UserDefaults.standard.string(forKey: AppearancePreference.storageKey) ?? AppearancePreference.dark.rawValue
        return .init(format: "Scroblytics Native Backup", formatVersion: NativeBackupFormat.currentVersion, createdAt: Date(), appVersion: appVersion, username: username, albums: albums, tracks: tracks, artistImages: artistImages, albumImages: albumImages, flaggedTracks: flagged, savedConditionSets: conditions, legacySavedQueries: savedQueries, linerNotes: linerNotes, toolFilters: filters, dismissedLibraryGaps: dismissed, lovedAuditDecisions: auditDecisions, releaseYearDecisions: yearDecisions, tagRules: tagRules, albumEditionMatches: editionMatches, artistOrigins: originEdits, nameCorrections: nameCorrections, albumTrackDecisions: trackDecisions, customIcons: try customIconRecords(context: context), compilationChoices: compilationChoices, autoPlaylists: autoPlaylists, weatherLocations: weatherBook, overviewLayout: OverviewLayoutStore.saved(), theme: theme, images: images)
    }

    nonisolated private static func decode(_ data: Data) throws -> NativeBackupFormat.Archive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(NativeBackupFormat.Archive.self, from: data)
        try validate(archive)
        return archive
    }

    nonisolated private static func validate(_ archive: NativeBackupFormat.Archive) throws {
        guard archive.format == "Scroblytics Native Backup" else { throw NativeBackupError.wrongFormat }
        guard archive.formatVersion == NativeBackupFormat.currentVersion else { throw NativeBackupError.unsupportedVersion(archive.formatVersion) }
    }

    nonisolated private static func summary(for archive: NativeBackupFormat.Archive) -> Summary {
        Summary(albums: archive.albums.count, tracks: archive.tracks.count, customImages: archive.images.count, flaggedTracks: archive.flaggedTracks.count, savedQueries: archive.savedConditionSets.count, dismissedLibraryGaps: archive.dismissedLibraryGaps?.count ?? 0, lovedAuditDecisions: archive.lovedAuditDecisions?.count ?? 0, releaseYearDecisions: archive.releaseYearDecisions?.count ?? 0, tagRules: archive.tagRules?.count ?? 0, albumEditionMatches: archive.albumEditionMatches?.filter { $0.countsSeparately != false }.count ?? 0, weatherTrips: archive.weatherLocations?.trips.count ?? 0, autoPlaylists: archive.autoPlaylists?.count ?? 0, artistOrigins: archive.artistOrigins?.count ?? 0, nameCorrections: archive.nameCorrections?.count ?? 0, customIcons: archive.customIcons?.count ?? 0, compilationChoices: archive.compilationChoices?.count ?? 0, albumTrackDecisions: archive.albumTrackDecisions?.count ?? 0)
    }

    private static func findOrCreateArtist(named name: String, context: ModelContext) throws -> Artist {
        let normalized = TextNormalization.artistIdentityKey(name)
        var descriptor = FetchDescriptor<Artist>(predicate: #Predicate { $0.normalizedName == normalized })
        descriptor.fetchLimit = 1
        if let artist = try context.fetch(descriptor).first { return artist }
        let artist = Artist(normalizedName: normalized, name: name)
        context.insert(artist)
        return artist
    }

    private static func clearRestorableData(context: ModelContext) throws {
        for album in try context.fetch(FetchDescriptor<Album>()) {
            album.releaseDateOverride = nil; album.customImageFilename = nil; album.matchResolutionMode = nil
            album.canonicalArtist = nil; album.canonicalAlbum = nil; album.manualTracklist = nil
        }
        for track in try context.fetch(FetchDescriptor<Track>()) {
            track.durationOverrideSeconds = nil; track.bpmOverride = nil; track.releaseDateOverride = nil; track.releaseDateOverrideAlbum = nil; track.customImageFilename = nil
        }
        for artist in try context.fetch(FetchDescriptor<Artist>()) { artist.customImageFilename = nil }
        for item in try context.fetch(FetchDescriptor<AlbumImageOverride>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<FlaggedTrack>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<SavedConditionSet>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<SavedQuery>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<LinerNote>()) { context.delete(item) }
        for item in try context.fetch(FetchDescriptor<ToolFilterSetting>()) { context.delete(item) }
    }

    private static func readImages(named filenames: Set<String>) -> [String: Data] {
        let directory = ImageStore.customImagesDirectory()
        return filenames.reduce(into: [:]) { result, filename in
            result[filename] = try? Data(contentsOf: directory.appendingPathComponent(filename))
        }
    }

    private static func restoreImages(_ images: [String: Data]) throws {
        let directory = ImageStore.customImagesDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (filename, data) in images {
            let safeName = URL(fileURLWithPath: filename).lastPathComponent
            try data.write(to: directory.appendingPathComponent(safeName), options: .atomic)
        }
    }
}
