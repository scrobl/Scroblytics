import Foundation
import SwiftData

/// The busiest stretch of a list of plays: the most plays in any span shorter than a given length, and when it was. Shared by Fading
/// Favorites and the listening patterns, so "peak plays" is one number everywhere.
struct PeakWindow: Hashable, Sendable {
    let count: Int
    /// The first and last play inside it, not the span's nominal edges.
    let start: Date
    let end: Date

    /// `times` must be ascending. The earliest stretch wins a tie. nil when there are no plays.
    static func find(in times: [Date], seconds: Double) -> PeakWindow? {
        guard let first = times.first else { return nil }
        var left = 0
        var best = PeakWindow(count: 0, start: first, end: first)
        for right in times.indices {
            while times[right].timeIntervalSince(times[left]) >= seconds { left += 1 }
            let count = right - left + 1
            if count > best.count { best = PeakWindow(count: count, start: times[left], end: times[right]) }
        }
        return best
    }
}

/// How a song's plays are spread over the time it has been known.
enum PlayPattern: String, CaseIterable, Sendable {
    case steady = "Steady"
    case faded = "Peaked and faded"
    case inRotation = "In rotation"
    case rediscovered = "Rediscovered"
    case newFavorite = "New favorite"
    case obsession = "Current obsession"

    var label: String { rawValue }

    /// What the label means, in one line (its tooltip).
    var summary: String {
        switch self {
        case .steady: "Many plays, spread over most of the time you’ve known it"
        case .faded: "Once played far above its usual level, and quiet in the last year"
        case .inRotation: "Fewer plays, but it keeps coming back"
        case .rediscovered: "Known for a year or more before you played it most"
        case .newFavorite: "First played in the last year, and past its height"
        case .obsession: "Played heavily right now"
        }
    }
}

/// The numbers a pattern is decided from, for one song's whole history up to a moment. `pattern` is nil when there is nothing clear to
/// say: too new, too few plays, or a shape none of the patterns describes.
struct PlayPatternStats: Hashable, Sendable {
    static let windowDays = 90.0
    /// A quarter of a year. Stretches are counted from the song's first play, not from January.
    static let stretchDays = 365.25 / 4
    private static let day = 86400.0

    /// A stretch counts as a peak from this many plays in 90 days.
    static let minimumPeak = 8
    /// From this many plays a song is "played a lot".
    static let manyPlays = 20
    /// Below this many plays a song has no pattern, unless it has a peak.
    static let fewestPlays = 5
    /// A peak stands out when the usual level is at most this fraction of it.
    static let usualLevelLimit = 0.18
    /// The last year is quiet when its average 90 days are at most this fraction of the peak.
    static let quietYearLimit = 0.15

    let plays: Int
    let peak: PeakWindow
    let firstPlayed: Date
    let lastPlayed: Date
    let playsLastYear: Int
    let playsLast90Days: Int
    let daysKnown: Double
    let daysSincePeak: Double
    /// How many of the three-month stretches since the first play have a play in them, and how many there are.
    let activeStretches: Int
    let stretches: Int

    /// `times` must be ascending; plays after `now` are ignored. nil when there are none.
    init?(times all: [Date], now: Date) {
        let times = all.last.map { $0 <= now } == true ? all : all.filter { $0 <= now }
        guard let first = times.first, let peak = PeakWindow.find(in: times, seconds: Self.windowDays * Self.day) else { return nil }
        plays = times.count
        self.peak = peak
        firstPlayed = first
        lastPlayed = times.last ?? first
        playsLastYear = times.count { $0 > now.addingTimeInterval(-365 * Self.day) }
        playsLast90Days = times.count { $0 > now.addingTimeInterval(-Self.windowDays * Self.day) }
        daysKnown = now.timeIntervalSince(first) / Self.day
        daysSincePeak = now.timeIntervalSince(peak.end) / Self.day
        stretches = Int(daysKnown / Self.stretchDays) + 1
        activeStretches = Set(times.map { Int($0.timeIntervalSince(first) / Self.day / Self.stretchDays) }).count
    }

    /// The busiest 90 days' share of every play (1 = all of them).
    var peakShare: Double { Double(peak.count) / Double(plays) }
    /// The average 90 days outside the busiest ones, as a fraction of them (0 = never played otherwise).
    var usualLevel: Double { Double(plays - peak.count) / max(1, (daysKnown - Self.windowDays) / Self.windowDays) / Double(peak.count) }
    /// The share of three-month stretches since the first play with a play in them (1 = every one).
    var steadiness: Double { Double(activeStretches) / Double(stretches) }

    /// The average number of days from one play to the next; nil with a single play.
    var usualGapDays: Double? { plays > 1 ? lastPlayed.timeIntervalSince(firstPlayed) / Self.day / Double(plays - 1) : nil }

    var pattern: PlayPattern? {
        let hasPeak = peak.count >= Self.minimumPeak
        let standsOut = hasPeak && usualLevel <= Self.usualLevelLimit
        let isNew = daysKnown < 365
        if playsLast90Days >= Self.minimumPeak, playsLast90Days * 2 >= peak.count, isNew || standsOut { return .obsession }
        if isNew { return hasPeak ? .newFavorite : nil }
        if standsOut {
            if Double(playsLastYear) / 4 <= Self.quietYearLimit * Double(peak.count), daysSincePeak >= 180 { return .faded }
            if peak.start.timeIntervalSince(firstPlayed) / Self.day >= 365 { return .rediscovered }
        }
        guard plays >= Self.fewestPlays else { return nil }
        if plays >= Self.manyPlays { return steadiness >= 0.5 ? .steady : nil }
        // Whatever it did before, a song not heard for a year is not in rotation.
        guard playsLastYear > 0 else { return nil }
        // A song with few plays can't be in every stretch: it is measured against the most it could have reached.
        return Double(activeStretches) / Double(min(plays, stretches)) >= 0.6 ? .inRotation : nil
    }

    /// The numbers behind the label, in a sentence or two.
    func explanation(for pattern: PlayPattern, calendar: Calendar = AppCalendars.listening) -> String {
        let peakDates = Self.monthRange(peak.start, peak.end, calendar: calendar)
        let lastYear = playsLastYear == 0 ? "None in the last year." : "\(playsLastYear.formatted()) in the last year."
        let busiest = "\(peak.count.formatted()) of \(plays.formatted()) plays came in its busiest 90 days, \(peakDates)."
        switch pattern {
        case .faded: return "\(busiest) \(lastYear)"
        case .steady, .inRotation:
            return "\(plays.formatted()) plays, in \(activeStretches) of the \(stretches) three-month stretches since you first played it. \(lastYear)"
        case .rediscovered: return "First played in \(Self.month(firstPlayed, calendar: calendar)). \(busiest)"
        case .newFavorite: return "First played in \(Self.month(firstPlayed, calendar: calendar)). \(busiest)"
        case .obsession: return "\(playsLast90Days.formatted()) of \(plays.formatted()) plays came in the last 90 days."
        }
    }

    private static func month(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).year())
    }

    /// "Sep 2022", "Sep to Dec 2022" or "Dec 2022 to Feb 2023".
    static func monthRange(_ start: Date, _ end: Date, calendar: Calendar) -> String {
        if calendar.isDate(start, equalTo: end, toGranularity: .month) { return month(start, calendar: calendar) }
        let sameYear = calendar.isDate(start, equalTo: end, toGranularity: .year)
        let from = sameYear ? start.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated)) : month(start, calendar: calendar)
        return "\(from) to \(month(end, calendar: calendar))"
    }
}

enum PlayPatternEngine {
    /// Every song's numbers, from its plays up to `now`. `scrobbles` must be ascending and have canonical names.
    static func stats(scrobbles: [ScrobbleSnapshot], now: Date) -> [QueryEntityID: PlayPatternStats] {
        var times: [QueryEntityID: [Date]] = [:]
        for play in scrobbles where play.playedAt <= now {
            times[QueryEntityID(target: .track, artist: play.artistName, name: play.trackName), default: []].append(play.playedAt)
        }
        return times.compactMapValues { PlayPatternStats(times: $0, now: now) }
    }

    /// One song's numbers for its page, over the same plays the page counts (every spelling of its name). Always all of its history.
    static func load(container: ModelContainer, artist: String, track: String, now: Date = Date()) async -> PlayPatternStats? {
        await offMain {
            guard let all = try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) else { return nil }
            let key = TextNormalization.artistIdentityKey(artist)
            let times = all.filter { NameKeys.same($0.trackName, track) && TextNormalization.artistIdentityKey($0.artistName) == key }.map(\.playedAt)
            return PlayPatternStats(times: times, now: now)
        }
    }
}
