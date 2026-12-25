import Foundation

/// Library health: one report over the checks the tools already make. This file holds what a check is, what is remembered about its last
/// result, and the rules for what the report shows. It reads nothing and draws nothing, so every rule can be checked on made-up data.
/// The checks themselves are in `LibraryHealthRunner`.

/// One thing the report checks, in the order the report lists them within a group.
enum HealthCheck: String, CaseIterable, Codable, Identifiable, Sendable {
    case unscrobbled, playlists, backup, sync, historyRecheck, duplicates, loved, staleLoves, releaseDate, releaseYear, albumMatch, mergedEditions, unmatchedTracks,
         songLengths, albumPictures,
         oddNames, staleRecords, originChanged, noAlbum, libraryGaps, goals

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unscrobbled: "Plays not scrobbled"
        case .playlists: "Playlists that didn’t update"
        case .backup: "Backup needs attention"
        case .sync: "History is behind Last.fm"
        case .historyRecheck: "Play totals differ from Last.fm"
        case .duplicates: "Plays that look counted twice"
        case .loved: "Loved and Favorite disagree"
        case .staleLoves: "Loves with no plays under that name"
        case .releaseDate: "Albums with no release date"
        case .releaseYear: "Release year differs from Apple Music"
        case .albumMatch: "Uncertain album matches"
        case .mergedEditions: "Editions that may be merged by mistake"
        case .unmatchedTracks: "Songs not on their album’s tracklist"
        case .songLengths: "Songs with no length"
        case .albumPictures: "Albums with no picture"
        case .oddNames: "Oddly spelled names"
        case .staleRecords: "Saved details left on replaced entries"
        case .originChanged: "Artist origins that changed"
        case .noAlbum: "Songs with no album"
        case .libraryGaps: "Played songs not in your library"
        case .goals: "Goals off course"
        }
    }

    /// The short name in the closing line, "Also checked, nothing found: …".
    var shortName: String {
        switch self {
        case .unscrobbled: "unscrobbled plays"
        case .playlists: "playlists"
        case .backup: "backup"
        case .sync: "sync"
        case .historyRecheck: "play totals"
        case .duplicates: "plays counted twice"
        case .loved: "loved and favorite"
        case .staleLoves: "loves without plays"
        case .releaseDate: "release dates"
        case .releaseYear: "release years"
        case .albumMatch: "album matches"
        case .mergedEditions: "album editions"
        case .unmatchedTracks: "unmatched tracks"
        case .songLengths: "song lengths"
        case .albumPictures: "album pictures"
        case .oddNames: "name spellings"
        case .staleRecords: "stale records"
        case .originChanged: "artist origins"
        case .noAlbum: "songs without albums"
        case .libraryGaps: "library gaps"
        case .goals: "goals"
        }
    }

    /// The check's name where it found nothing (the title above is phrased as the problem).
    var name: String {
        switch self {
        case .unscrobbled: "Unscrobbled plays"
        case .playlists: "Playlists"
        case .backup: "Backup"
        case .sync: "Sync"
        case .historyRecheck: "Play totals"
        case .duplicates: "Plays counted twice"
        case .loved: "Loved and Favorite"
        case .staleLoves: "Loves without plays"
        case .releaseDate: "Release dates"
        case .releaseYear: "Release years"
        case .albumMatch: "Album matches"
        case .mergedEditions: "Album editions"
        case .unmatchedTracks: "Unmatched tracks"
        case .songLengths: "Song lengths"
        case .albumPictures: "Album pictures"
        case .oddNames: "Name spellings"
        case .staleRecords: "Stale records"
        case .originChanged: "Artist origins"
        case .noAlbum: "Songs without albums"
        case .libraryGaps: "Library gaps"
        case .goals: "Goals"
        }
    }

    /// What the check looks for, in a few words, shown under its name when it found nothing.
    var looksFor: String {
        switch self {
        case .unscrobbled: "Plays in Apple Music that never reached Last.fm"
        case .playlists: "Auto-updating playlists whose last refresh didn’t work"
        case .backup: "An overdue backup, or an automatic backup that failed"
        case .sync: "An unfinished import, or no sync for 7 days"
        case .historyRecheck: "A difference from Last.fm’s play total the last sync couldn’t settle"
        case .duplicates: "The same play scrobbled more than once"
        case .loved: "Songs loved on Last.fm but not a favorite in Music, or the other way round"
        case .staleLoves: "Songs loved on Last.fm under a name none of your scrobbles uses"
        case .releaseDate: "Most-played albums with no release date"
        case .releaseYear: "Albums whose year differs from Apple Music’s"
        case .albumMatch: "Most-played albums whose Last.fm match is uncertain"
        case .mergedEditions: "Editions with tracks of their own counted with the standard album"
        case .unmatchedTracks: "Songs you played on an album that its tracklist doesn’t have"
        case .songLengths: "Most-played songs whose length couldn’t be found, so they add no time listened"
        case .albumPictures: "Most-played albums whose picture couldn’t be found"
        case .oddNames: "Names that look oddly capitalized or spaced"
        case .staleRecords: "Things you saved on an album or song that no play uses any more"
        case .originChanged: "Most-played artists whose place changed after a new lookup"
        case .noAlbum: "Songs with no album in Music or in your scrobbles"
        case .libraryGaps: "Most-played songs that aren’t in your library"
        case .goals: "Goals that won’t finish by their deadline"
        }
    }

    /// Whether the check has to read the Music library, which it can only do while Music is open.
    var needsMusic: Bool {
        switch self {
        case .unscrobbled, .loved, .releaseYear, .noAlbum, .libraryGaps: true
        case .playlists, .backup, .sync, .historyRecheck, .duplicates, .staleLoves, .releaseDate, .albumMatch, .mergedEditions, .unmatchedTracks, .songLengths,
             .albumPictures, .oddNames, .staleRecords, .originChanged, .goals: false
        }
    }

    /// Where the fixing happens when it can't be done in Scroblytics.
    var fixElsewhere: HealthFixPlace? {
        switch self {
        case .duplicates, .staleLoves: .lastfm
        case .noAlbum, .libraryGaps: .music
        default: nil
        }
    }
}

enum HealthFixPlace: String, Sendable {
    case lastfm, music

    var tag: String {
        switch self {
        case .lastfm: "Fixed on Last.fm"
        case .music: "Fixed in Music"
        }
    }
}

/// One thing a check found. `key` says which thing it is, so a later check can tell a new one from one seen before.
struct HealthItem: Sendable, Equatable {
    let key: String
    let title: String
    let detail: String
    /// The artist whose page the example opens, when it is about one artist.
    var artist: String? = nil
}

struct HealthExample: Codable, Sendable, Equatable {
    let title: String
    let detail: String
    var artist: String? = nil
}

/// What a check found when there is something to say.
struct HealthFindings: Sendable, Equatable {
    var items: [HealthItem]
    /// The line under the check's title.
    var subtitle: String
    /// A further explanation shown when the row is opened.
    var note: String? = nil
    /// Something that loses data, stops working or has a deadline: listed under Needs attention.
    var urgent = false
    /// The number shown on the row when it isn't the number of items.
    var count: Int? = nil
}

enum HealthOutcome: Sendable, Equatable {
    case found(HealthFindings)
    case clean
    /// Not run, because Music isn't open.
    case skipped
    case failed(String)

    /// A check that found no items is a clean one.
    static func of(_ findings: HealthFindings) -> HealthOutcome { findings.items.isEmpty ? .clean : .found(findings) }
}

/// What is remembered about one check.
struct HealthRecord: Codable, Sendable, Equatable {
    enum Status: String, Codable, Sendable { case found, clean, skipped, failed }

    var status: Status
    var count = 0
    var subtitle = ""
    var note: String? = nil
    var urgent = false
    var examples: [HealthExample] = []
    var message: String? = nil
    var checkedAt: Date
    /// The things found the last time the check could run (short hashes); nil = it never has.
    var keys: [String]? = nil
    /// The same for the full check before that: what "new" is measured against. nil = there is nothing to compare with yet.
    var previousKeys: [String]? = nil

    var newCount: Int {
        guard status == .found, let keys, let previousKeys else { return 0 }
        let seen = Set(previousKeys)
        return keys.reduce(0) { $0 + (seen.contains($1) ? 0 : 1) }
    }
}

/// Everything kept between visits. Stored by check name, so a check added or removed later doesn't disturb the rest.
struct HealthState: Codable, Sendable, Equatable {
    static let exampleLimit = 5

    /// The choices for how much of the most-played music some checks look at; 0 is all of it.
    static let mostPlayedChoices = [100, 250, 500, 1000, 0]
    static let defaultMostPlayed = 500

    var lastCheckedAt: Date? = nil
    var records: [String: HealthRecord] = [:]
    /// Findings set aside with "Not now": the things they held at the time.
    var setAside: [String: [String]] = [:]
    /// How many of the most-played albums, songs and artists the checks that say so look at (0 = all); nil until it is changed.
    var mostPlayed: Int? = nil

    var mostPlayedLimit: Int { mostPlayed ?? Self.defaultMostPlayed }

    /// The checks that only look at the most-played music.
    static let limitedChecks: [HealthCheck] = [.releaseDate, .albumMatch, .songLengths, .albumPictures, .libraryGaps, .originChanged]

    /// Forgets what a check found, so its next answer has nothing to be compared with and marks nothing as new (after the amount of
    /// music it looks at was changed, its findings differ for that reason alone).
    mutating func forgetFindings(_ check: HealthCheck) {
        records[check.rawValue]?.keys = nil
        records[check.rawValue]?.previousKeys = nil
        setAside[check.rawValue] = nil
    }

    subscript(check: HealthCheck) -> HealthRecord? { records[check.rawValue] }

    /// Saves what a check returned. `fullRun` is a whole report being run again, which moves what "new" is measured against; a single
    /// check run again (after visiting its tool) does not, so items stay marked new until the next full run.
    mutating func record(_ check: HealthCheck, _ outcome: HealthOutcome, at date: Date, fullRun: Bool) {
        let old = records[check.rawValue]
        let baseline = fullRun ? (old?.keys ?? old?.previousKeys) : old?.previousKeys
        var new: HealthRecord
        switch outcome {
        case .found(let findings):
            new = HealthRecord(status: .found, checkedAt: date)
            new.count = findings.count ?? findings.items.count
            new.subtitle = findings.subtitle
            new.note = findings.note
            new.urgent = findings.urgent
            new.examples = findings.items.prefix(Self.exampleLimit).map { HealthExample(title: $0.title, detail: $0.detail, artist: $0.artist) }
            new.keys = findings.items.map { Self.hash($0.key) }
            new.previousKeys = baseline
        case .clean:
            new = HealthRecord(status: .clean, checkedAt: date)
            new.keys = []
            new.previousKeys = baseline
        case .skipped, .failed:
            // What was found last time is kept for comparison; it is not shown, since it may no longer be true.
            new = HealthRecord(status: outcome == .skipped ? .skipped : .failed, checkedAt: date)
            new.keys = old?.keys
            new.previousKeys = old?.previousKeys
            if case .failed(let message) = outcome { new.message = message }
        }
        records[check.rawValue] = new
    }

    /// A finding stays set aside while everything in it was there when "Not now" was pressed.
    func isSetAside(_ check: HealthCheck) -> Bool {
        guard let record = records[check.rawValue], record.status == .found, let keys = record.keys, let hidden = setAside[check.rawValue]
        else { return false }
        return Set(keys).isSubset(of: Set(hidden))
    }

    mutating func putAside(_ check: HealthCheck) {
        setAside[check.rawValue] = records[check.rawValue]?.keys ?? []
    }

    mutating func showSetAside() { setAside = [:] }

    /// "Among your 500 most-played albums", or "Among all your albums".
    static func among(_ limit: Int, _ things: String) -> String {
        limit > 0 ? "Among your \(limit.formatted()) most-played \(things)" : "Among all your \(things)"
    }

    /// A short, stable stand-in for a key, so what is remembered stays small (FNV-1a).
    static func hash(_ key: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01b3
        }
        return String(value, radix: 16)
    }
}

/// The report as it is shown: which group each check falls in.
struct HealthReport: Sendable, Equatable {
    var attention: [HealthCheck] = []
    var changed: [HealthCheck] = []
    var worthALook: [HealthCheck] = []
    var clean: [HealthCheck] = []
    var skipped: [HealthCheck] = []
    var failed: [HealthCheck] = []
    var setAside: [HealthCheck] = []
    /// Checks with no result yet (added in a later version, or never run).
    var notChecked: [HealthCheck] = []

    init(_ state: HealthState) {
        for check in HealthCheck.allCases {
            guard let record = state[check] else { notChecked.append(check); continue }
            switch record.status {
            case .clean: clean.append(check)
            case .skipped: skipped.append(check)
            case .failed: failed.append(check)
            case .found:
                if state.isSetAside(check) { setAside.append(check) }
                else if record.urgent { attention.append(check) }
                else if record.newCount > 0 { changed.append(check) }
                else { worthALook.append(check) }
            }
        }
    }

    /// The one line the Tools page shows.
    func headline(checkedAt: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        var parts: [String] = []
        let others = changed.count + worthALook.count
        if attention.isEmpty { parts.append("Nothing needs your attention") }
        else { parts.append(attention.count == 1 ? "1 needs attention" : "\(attention.count) need attention") }
        if others > 0 { parts.append("\(others) worth a look") }
        if !skipped.isEmpty { parts.append("Music checks skipped") }
        if let checkedAt { parts.append("checked \(Self.day(checkedAt, now: now, calendar: calendar))") }
        return parts.joined(separator: " · ")
    }

    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// What artist origins looked like at the last check, and the changes seen since, so a place that changes after a new lookup is noticed.
/// Kept apart from the report's results because it holds a place for every artist it watches.
struct OriginWatch: Codable, Sendable, Equatable {
    struct Change: Codable, Sendable, Equatable {
        var artist: String
        /// The place before; empty when it had one and the lookup now finds none is the other way round: `now` is empty.
        var was: String
        var now: String
        var seenAt: Date

        var detail: String { now.isEmpty ? "Was \(was); now not found" : "Was \(was); now \(now)" }
    }

    static let toolId = "libraryHealthOrigins"
    /// A change stays listed this long after it was seen, unless it is put back or corrected sooner.
    static let keepDays = 30

    /// The place each watched artist had at the last check (by artist key). Only artists with a place are kept.
    var places: [String: String] = [:]
    /// Changes still being reported (by artist key).
    var changes: [String: Change] = [:]
    /// Nothing is reported until the artists have been looked at once.
    var hasBaseline = false

    /// Compares what each watched artist shows now with what it showed last time. `current` has every watched artist whose place is
    /// known (artist key → artist and place text); `notFound` holds watched artists that were looked up and have none; an artist still
    /// waiting to be looked up is in neither and keeps its old place. The person's own corrections are never reported.
    mutating func update(current: [String: (artist: String, place: String)], notFound: [String: String], corrected: Set<String>, now: Date) {
        if hasBaseline {
            for (key, value) in current where !corrected.contains(key) {
                if let was = places[key], was != value.place {
                    changes[key] = Change(artist: value.artist, was: changes[key]?.was ?? was, now: value.place, seenAt: now)
                }
            }
            for (key, artist) in notFound where !corrected.contains(key) {
                if let was = places[key] { changes[key] = Change(artist: artist, was: changes[key]?.was ?? was, now: "", seenAt: now) }
            }
        }
        // A change that was put back, corrected by the person, or seen long enough ago is no longer reported.
        for (key, change) in changes {
            let back = current[key]?.place == change.was
            let old = now.timeIntervalSince(change.seenAt) > Double(Self.keepDays) * 86_400
            if back || corrected.contains(key) || old { changes[key] = nil }
        }
        var next: [String: String] = [:]
        // A corrected artist isn't watched: if the correction is removed later, its place then is a new start.
        for (key, value) in current where !corrected.contains(key) { next[key] = value.place }
        // Waiting artists keep the place they had, so a lookup in progress isn't taken for a change.
        for (key, place) in places where current[key] == nil && notFound[key] == nil && !corrected.contains(key) { next[key] = place }
        places = next
        hasBaseline = true
    }

    /// "Looks Right": stops reporting the changes that were on screen. The new place is already the one later checks compare with, so only
    /// another change lists the artist again. A change that isn't the one shown (it moved on since) stays.
    mutating func accept(_ shown: [HealthExample]) {
        for example in shown {
            guard let artist = example.artist else { continue }
            let key = TextNormalization.artistIdentityKey(artist)
            if changes[key]?.detail == example.detail { changes[key] = nil }
        }
    }
}
