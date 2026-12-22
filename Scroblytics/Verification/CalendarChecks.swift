import Foundation
import SwiftData

#if DEBUG
/// `SCROBLYTICS_CALENDAR_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the calendar's days and highlights over made-up plays,
/// against answers worked out a different way: day bounds (midnight and the days the clocks change), each day's totals against a plain
/// count, months against Timeline's totals, top items against Timeline's own ranking, time listened, the shading scale, and every
/// highlight rule. Sends nothing.
///
/// `SCROBLYTICS_CALENDAR_REAL=1` (with a store copy and `SCROBLYTICS_OFFLINE=1`): the same agreement over a real library, with timings.
enum CalendarChecks {
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if env["SCROBLYTICS_CALENDAR_REAL"] != nil { runReal(container: container); return }
        guard env["SCROBLYTICS_CALENDAR_CHECK"] != nil else { return }
        Task.detached {
            var failures = 0
            func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
                print("\(ok ? "PASS" : "FAIL")  \(name)\(ok ? "" : "  [\(detail())]")")
                if !ok { failures += 1 }
            }
            let cal = AppCalendars.listening
            func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, calendar: Calendar = AppCalendars.listening) -> Date {
                calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
            }
            func snap(_ artist: String, _ album: String, _ track: String, _ date: Date) -> ScrobbleSnapshot {
                ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: date)
            }

            // Day bounds: a minute either side of midnight, and the days the clocks change (23 and 25 hours long).
            var newYork = Calendar(identifier: .gregorian)
            newYork.timeZone = TimeZone(identifier: "America/New_York")!
            let boundary = [
                snap("Artist A", "Album One", "Song 1", at(2025, 3, 8, 23, 59, calendar: newYork)),
                snap("Artist A", "Album One", "Song 2", at(2025, 3, 9, 0, 1, calendar: newYork)),
                snap("Artist A", "Album One", "Song 3", at(2025, 3, 9, 23, 30, calendar: newYork)),
                snap("Artist A", "Album One", "Song 4", at(2025, 11, 2, 0, 30, calendar: newYork)),
                snap("Artist A", "Album One", "Song 5", at(2025, 11, 2, 23, 30, calendar: newYork)),
                snap("Artist A", "Album One", "Song 6", at(2025, 11, 3, 0, 0, calendar: newYork)),
            ]
            let bounds = CalendarEngine.buildIndex(scrobbles: boundary, calendar: newYork)
            check("a minute either side of midnight are two days", bounds.dayRanges[newYork.startOfDay(for: boundary[0].playedAt)]?.count == 1)
            check("the day the clocks go forward keeps both its plays", bounds.dayRanges[newYork.startOfDay(for: boundary[1].playedAt)]?.count == 2)
            check("the day the clocks go back keeps both its plays, and midnight starts the next day",
                  bounds.dayRanges[newYork.startOfDay(for: boundary[3].playedAt)]?.count == 2 && bounds.dayRanges[newYork.startOfDay(for: boundary[5].playedAt)]?.count == 1)
            check("four days in all", bounds.days.count == 4 && bounds.days == bounds.days.sorted(), "\(bounds.days.count)")
            let march = CalendarEngine.month(at(2025, 3, 20, calendar: newYork), index: bounds, metric: .scrobbles, calendar: newYork)
            check("a month lists only its own days", march.days.count == 2 && march.days.map(\.plays) == [1, 2], "\(march.days.map(\.plays))")

            // A made-up library: three years, a handful of artists, played most days in sittings.
            var seed: UInt64 = 7
            func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
            var plays: [ScrobbleSnapshot] = []
            var day = at(2023, 1, 1, 0)
            while day < at(2025, 12, 31, 0) {
                if next(5) > 0 {
                    for _ in 0..<(next(3) + 1) {
                        var time = cal.date(bySettingHour: 7 + next(16), minute: next(60), second: 0, of: day)!
                        let artist = next(8)
                        for t in 0..<(next(6) + 1) {
                            let album = artist == 7 ? "" : "Album \(artist)-\(next(3))"
                            plays.append(snap("Artist \(artist)", album, "Track \(artist)-\(next(10))", time))
                            time = time.addingTimeInterval(Double(150 + next(200)) + Double(t))
                        }
                    }
                }
                day = cal.date(byAdding: .day, value: 1, to: day)!
            }
            plays.sort { $0.playedAt < $1.playedAt }
            let index = CalendarEngine.buildIndex(scrobbles: plays)

            // Every day's totals against a plain count.
            var plain: [Date: [ScrobbleSnapshot]] = [:]
            for p in plays { plain[cal.startOfDay(for: p.playedAt), default: []].append(p) }
            check("the same days as a plain count", Set(index.days) == Set(plain.keys) && index.days.count == plain.count, "\(index.days.count) vs \(plain.count)")
            var dayMismatches = 0, monthMismatches = 0, topMismatches = 0, hourMismatches = 0
            let timeline = TimelineEngine.fetch(scrobbles: plays, metric: .scrobbles)
            for month in timeline.months {
                let result = CalendarEngine.month(month.monthStart, index: index, metric: .scrobbles)
                if result.days.reduce(0, { $0 + $1.plays }) != month.totals.plays { monthMismatches += 1 }
                for d in result.days {
                    let own = plain[d.dayStart] ?? []
                    let albums = Set(own.filter { !$0.albumName.isEmpty }.map { "\($0.artistName)|\($0.albumName)" }).count
                    if d.plays != own.count || d.value != own.count || d.artists != Set(own.map(\.artistName)).count || d.albums != albums
                        || d.tracks != Set(own.map { "\($0.artistName)|\($0.trackName)" }).count
                        || d.firstPlay != own.first?.playedAt || d.lastPlay != own.last?.playedAt { dayMismatches += 1 }
                    // Plays by hour, counted again plainly, and every hour of the day accounted for.
                    var hours = Array(repeating: 0, count: 24)
                    for play in own { hours[AppCalendars.listening.component(.hour, from: play.playedAt)] += 1 }
                    if d.hourly != hours { hourMismatches += 1 }
                    // Timeline's own ranking over just this day's plays must pick the same top artist, album and track.
                    let alone = TimelineEngine.fetch(scrobbles: own, metric: .scrobbles).months.first?.top
                    if alone?.artist?.name != d.topArtists.first?.name || alone?.album?.name != d.topAlbums.first?.name
                        || alone?.track?.name != d.topTracks.first?.name || alone?.track?.artist != d.topTracks.first?.artist { topMismatches += 1 }
                    if d.topArtists.count > CalendarEngine.topCount || zip(d.topArtists, d.topArtists.dropFirst()).contains(where: { $0.playcount < $1.playcount }) { topMismatches += 1 }
                }
            }
            check("plays by hour equal a plain count of each day's plays by hour", hourMismatches == 0, "\(hourMismatches) days differ")
            check("every day's plays, artists, albums, tracks and first and last play equal a plain count", dayMismatches == 0, "\(dayMismatches) days")
            check("every month's days add up to Timeline's month total", monthMismatches == 0 && !timeline.months.isEmpty, "\(monthMismatches) months")
            check("each day's top artist, album and track are the ones Timeline's ranking picks", topMismatches == 0, "\(topMismatches) days")

            // Ties: equal plays go to the one played first that day, as Timeline breaks them.
            let tie = [snap("Artist B", "Album B", "Song B", at(2024, 5, 1, 9)), snap("Artist C", "Album C", "Song C", at(2024, 5, 1, 10)),
                       snap("Artist C", "Album C", "Song C", at(2024, 5, 1, 11)), snap("Artist B", "Album B", "Song B", at(2024, 5, 1, 12))]
            let tieDay = CalendarEngine.month(at(2024, 5, 1), index: CalendarEngine.buildIndex(scrobbles: tie), metric: .scrobbles).days.first
            check("a tie goes to the artist played first that day", tieDay?.topArtists.map(\.name) == ["Artist B", "Artist C"], "\(tieDay?.topArtists.map(\.name) ?? [])")

            // The panel lists only artists and albums with more than one play that day.
            let mixed = [snap("Artist A", "Album A", "Song 1", at(2024, 5, 2, 8)), snap("Artist B", "Album B", "Song 2", at(2024, 5, 2, 9)),
                         snap("Artist C", "Album C", "Song 3", at(2024, 5, 2, 10)), snap("Artist D", "Album D", "Song 4", at(2024, 5, 2, 11)),
                         snap("Artist D", "Album E", "Song 5", at(2024, 5, 2, 12))]
            let mixedIndex = CalendarEngine.buildIndex(scrobbles: mixed)
            let mixedDay = CalendarEngine.month(at(2024, 5, 2), index: mixedIndex, metric: .scrobbles).days.first
            check("the panel lists only artists and albums played more than once; none when all had one play",
                  mixedDay?.repeatedArtists.map(\.name) == ["Artist D"] && mixedDay?.repeatedAlbums.isEmpty == true && mixedDay?.topAlbums.count == 3)
            // By time, one long play each puts three others ahead of the only artist played twice, who must still be listed.
            var longPlays: [String: Int] = [:]
            for (i, p) in mixed.enumerated() { longPlays[TextNormalization.lovedKey(artist: p.artistName, track: p.trackName)] = i < 3 ? 1_000 : 60 }
            let mixedTime = CalendarEngine.month(at(2024, 5, 2), index: mixedIndex, metric: .timeListened, durationLookup: longPlays).days.first
            check("by time listened, an artist played twice is listed even when outside the day's top three",
                  mixedTime?.repeatedArtists.map(\.name) == ["Artist D"] && mixedTime?.topArtists.contains { $0.name == "Artist D" } == false)

            let once = CalendarEngine.month(at(2024, 5, 2), index: CalendarEngine.buildIndex(scrobbles: Array(mixed.prefix(4))), metric: .timeListened, durationLookup: longPlays).days.first
            let (onceCard, mixedCard) = await MainActor.run {
                (once.map { ShareCards.calendarDay($0, context: .empty, unit: .celsius, metric: .timeListened) },
                 mixedDay.map { ShareCards.calendarDay($0, context: .empty, unit: .celsius, metric: .scrobbles) })
            }
            check("everything played once: no top artist, album or track anywhere, by plays or by time",
                  once?.repeatedArtists.isEmpty == true && once?.repeatedAlbums.isEmpty == true && once?.repeatedTracks.isEmpty == true
                    && onceCard?.day?.lists.isEmpty == true && onceCard?.profile?.highlights.isEmpty == true)
            check("share: the lists hold only what was played more than once",
                  mixedCard?.day?.lists.map(\.title) == ["Top artists"] && mixedCard?.day?.lists.first?.entries.map(\.title) == ["Artist D"])
            if let bare = onceCard?.day, let listed = mixedCard?.day {
                func grid(_ day: ShareDayDetail, _ size: ShareSize, _ covers: Int, lists: Bool = true) -> [Int] {
                    var options = ShareOptions()
                    options.size = size
                    if !lists { options.flags[ShareDayDetail.listsFlag] = false }
                    let g = day.coverGrid(options, available: covers)
                    return [g.columns, g.rows]
                }
                check("share: without lists the covers take two rows when there are enough, otherwise one",
                      grid(bare, .portrait, 12) == [4, 2] && grid(bare, .square, 12) == [6, 2] && grid(bare, .wide, 7) == [7, 1] && grid(bare, .wide, 2) == [4, 1]
                        && grid(listed, .portrait, 12) == [6, 1] && grid(listed, .portrait, 12, lists: false) == [4, 2])
            } else { check("share: the cards for the cover rows exist", false) }
            check("tracks: one played twice is listed without the ones played once", tieDay?.repeatedTracks.map(\.name) == ["Song B", "Song C"]
                  && CalendarEngine.month(at(2024, 5, 1), index: CalendarEngine.buildIndex(scrobbles: Array(tie.prefix(3))), metric: .scrobbles).days.first?.repeatedTracks.map(\.name) == ["Song C"])

            // Time listened: a day's value is the sum of its tracks' lengths, and the shading scale is the biggest day of the year.
            var lengths: [String: Int] = [:]
            for p in plays { lengths[TextNormalization.lovedKey(artist: p.artistName, track: p.trackName)] = 120 + (p.trackName.hashValue & 0xff) }
            let june = CalendarEngine.month(at(2024, 6, 15), index: index, metric: .timeListened, durationLookup: lengths)
            let juneOK = june.days.allSatisfy { d in d.value == (plain[d.dayStart] ?? []).reduce(0) { $0 + (lengths[TextNormalization.lovedKey(artist: $1.artistName, track: $1.trackName)] ?? 0) } }
            let yearMax = plain.filter { cal.component(.year, from: $0.key) == 2024 }.values.map { $0.reduce(0) { $0 + (lengths[TextNormalization.lovedKey(artist: $1.artistName, track: $1.trackName)] ?? 0) } }.max() ?? -1
            check("time listened sums the tracks' lengths", juneOK && june.days.first?.topTracks.first?.timeListenedSeconds != nil)
            check("the shading scale is the biggest day of the month's year", june.yearMaxValue == yearMax, "\(june.yearMaxValue) vs \(yearMax)")
            let juneScrobbles = CalendarEngine.month(at(2024, 6, 15), index: index, metric: .scrobbles)
            check("with scrobbles the scale is the most plays in a day that year",
                  juneScrobbles.yearMaxValue == plain.filter { cal.component(.year, from: $0.key) == 2024 }.values.map(\.count).max())

            // Highlights.
            func highlights(_ kind: CalendarHighlightKind, in idx: CalendarIndex) -> [(day: Date, h: CalendarHighlight)] {
                idx.highlights.flatMap { d, list in list.filter { $0.kind == kind }.map { (d, $0) } }.sorted { $0.day < $1.day }
            }
            // Records: busiest ever, and of each year; the earlier of two equal days wins.
            let busiest = plain.max { a, b in a.value.count != b.value.count ? a.value.count < b.value.count : a.key > b.key }!
            let records = highlights(.record, in: index)
            check("the busiest day ever is marked once, on the right day", records.filter { $0.h.title == "Your busiest day ever" }.map(\.day) == [busiest.key])
            let yearsMarked = records.filter { $0.h.title.hasPrefix("Busiest day of") }
            let busiestYear = cal.component(.year, from: busiest.key)
            check("each other year's busiest day is marked (the year of the busiest ever needs no second mark)",
                  Set(yearsMarked.map { cal.component(.year, from: $0.day) }) == Set([2023, 2024, 2025]).subtracting([busiestYear]), "\(yearsMarked.map(\.h.title))")
            let recordsOK = yearsMarked.allSatisfy { mark in
                let year = cal.component(.year, from: mark.day)
                let best = plain.filter { cal.component(.year, from: $0.key) == year }.max { a, b in a.value.count != b.value.count ? a.value.count < b.value.count : a.key > b.key }!
                return best.key == mark.day
            }
            check("each year's mark is on that year's busiest day", recordsOK)
            let sameCount = [snap("Artist A", "A", "1", at(2024, 1, 1)), snap("Artist A", "A", "2", at(2024, 1, 1, 13)),
                             snap("Artist A", "A", "3", at(2024, 1, 2)), snap("Artist A", "A", "4", at(2024, 1, 2, 13))]
            check("of two equally busy days the earlier is the record", highlights(.record, in: CalendarEngine.buildIndex(scrobbles: sameCount)).map(\.day) == [at(2024, 1, 1, 0)])

            // Milestones: the same ones Timeline marks, each on its day.
            let milestones = highlights(.milestone, in: index)
            let expected = TimelineEngine.allMilestones(scrobbles: plays)
            check("every milestone Timeline counts is on the calendar, on the day it happened",
                  milestones.count == expected.count && Set(expected.map { cal.startOfDay(for: $0.achievedAt) }) == Set(milestones.map(\.day)), "\(milestones.count) vs \(expected.count)")
            check("the library's 1,000th play is a milestone on its day",
                  milestones.contains { $0.h.title == "1,000 scrobbles" && $0.day == cal.startOfDay(for: plays[999].playedAt) })

            // First plays: an artist (or album) played often enough gets one, on the day of its first play; a rare one doesn't.
            var firstPlays = plays
            firstPlays.append(contentsOf: (0..<10).map { snap("Artist Often", "Album Often", "Song \($0)", at(2025, 12, 1, 8 + $0)) })
            firstPlays.append(contentsOf: (0..<9).map { snap("Artist Rare", "Album Rare", "Song \($0)", at(2025, 12, 2, 8 + $0)) })
            firstPlays.sort { $0.playedAt < $1.playedAt }
            let firstIndex = CalendarEngine.buildIndex(scrobbles: firstPlays)
            let firstArtists = highlights(.firstArtist, in: firstIndex)
            check("an artist played 10 times is marked on its first day", firstArtists.contains { $0.h.artist == "Artist Often" && $0.day == at(2025, 12, 1, 0) && $0.h.detail == "Played 10 times since" })
            check("an artist played 9 times is not", !firstArtists.contains { $0.h.artist == "Artist Rare" })
            check("every artist of the made-up library is marked once", Set(firstArtists.compactMap(\.h.artist)).count == firstArtists.count && firstArtists.count == 9, "\(firstArtists.count)")
            let firstAlbums = highlights(.firstAlbum, in: firstIndex)
            check("an album played 10 times is marked, a play with no album never is",
                  firstAlbums.contains { $0.h.name == "Album Often" } && !firstAlbums.contains { $0.h.name == "Album Rare" || ($0.h.name ?? "").isEmpty })

            // Countries: the first artist from each, from the passport.
            var origins = QueryOriginSnapshot(lookupsOn: true)
            origins.entries["artist 1"] = OriginEntrySnapshot(status: .found, mbid: "m", matchedName: nil, kind: .group,
                                                             place: OriginPlace(city: "City A", region: nil, country: "Japan", countryCode: "JP"), candidates: [], resolvedAt: Date())
            origins.entries["artist 2"] = OriginEntrySnapshot(status: .found, mbid: "m", matchedName: nil, kind: .group,
                                                             place: OriginPlace(city: "City B", region: nil, country: "Japan", countryCode: "JP"), candidates: [], resolvedAt: Date())
            let withOrigins = CalendarEngine.buildIndex(scrobbles: plays, origins: origins)
            let countries = highlights(.newCountry, in: withOrigins)
            let firstJapan = plays.first { $0.artistName == "Artist 1" || $0.artistName == "Artist 2" }!
            check("a country is marked once, on the first play of any artist from it",
                  countries.count == 1 && countries.first?.day == cal.startOfDay(for: firstJapan.playedAt) && countries.first?.h.artist == firstJapan.artistName,
                  "\(countries.map(\.h.title))")
            check("with no origins known, no country is marked", highlights(.newCountry, in: index).isEmpty)

            // Whole albums: every track of the saved tracklist within one sitting.
            let listed = ["One", "Two", "Three", "Four"]
            var turnover = AlbumTurnoverEngine.Snapshot()
            turnover.resolutions[TextNormalization.albumIdentityKey(artist: "Artist W", album: "Album W")] = .manual(tracks: listed)
            var albumPlays: [ScrobbleSnapshot] = []
            func sitting(_ titles: [String], _ start: Date, step: TimeInterval = 240) {
                for (i, title) in titles.enumerated() { albumPlays.append(snap("Artist W", "Album W", title, start.addingTimeInterval(Double(i) * step))) }
            }
            sitting(["One", "Two", "Three", "Four"], at(2024, 2, 1, 20))                       // whole, in order
            sitting(["Four", "Two", "Two", "One", "Three"], at(2024, 2, 2, 20))               // whole, shuffled with a repeat
            sitting(["One", "Two", "Three"], at(2024, 2, 3, 20))                               // one track short
            sitting(["One", "Two"], at(2024, 2, 4, 20)); sitting(["Three", "Four"], at(2024, 2, 4, 23))  // a three-hour break
            albumPlays.sort { $0.playedAt < $1.playedAt }
            let wholes = highlights(.wholeAlbum, in: CalendarEngine.buildIndex(scrobbles: albumPlays, turnover: turnover))
            check("an album played whole in one sitting is marked, in order or not, and not when a track is missing or the sitting breaks",
                  wholes.map(\.day) == [at(2024, 2, 1, 0), at(2024, 2, 2, 0)], "\(wholes.map(\.day))")
            check("it is marked at the play that completed it", wholes.first?.h.at == at(2024, 2, 1, 20).addingTimeInterval(720) && wholes.first?.h.detail.contains("all 4 tracks") == true)
            check("with no tracklists saved, no album is marked", highlights(.wholeAlbum, in: CalendarEngine.buildIndex(scrobbles: albumPlays)).isEmpty)

            // Sessions: the longest unbroken run in a day, and the longest of each year.
            let sessionDay = [snap("A", "B", "1", at(2024, 3, 1, 9)), snap("A", "B", "2", at(2024, 3, 1, 9, 20)), snap("A", "B", "3", at(2024, 3, 1, 9, 45)),
                              snap("A", "B", "4", at(2024, 3, 1, 14)), snap("A", "B", "5", at(2024, 3, 1, 14, 10))]
            let session = CalendarEngine.longestSession(sessionDay, gap: 30 * 60)
            check("a pause over the gap starts a new session; the longest wins", session?.plays == 3 && session?.seconds == 45 * 60, "\(String(describing: session))")
            check("a longer gap joins them", CalendarEngine.longestSession(sessionDay, gap: 5 * 3600)?.plays == 5)
            let sessionMarks = highlights(.longSession, in: index)
            check("one longest session is marked for each year", Set(sessionMarks.map { cal.component(.year, from: $0.day) }) == [2023, 2024, 2025], "\(sessionMarks.count)")
            let sessionsOK = sessionMarks.allSatisfy { mark in
                let year = cal.component(.year, from: mark.day)
                let longest = plain.filter { cal.component(.year, from: $0.key) == year }.values.compactMap { CalendarEngine.longestSession($0, gap: 30 * 60)?.seconds }.max()
                return CalendarEngine.longestSession(plain[mark.day] ?? [], gap: 30 * 60)?.seconds == longest
            }
            check("each is on the day with that year's longest session", sessionsOK)

            // Streaks: 3 days, then 8 (a record, marked on its 4th day), then another 8 (not longer), then 10 (marked on its 9th day).
            var streakPlays: [ScrobbleSnapshot] = []
            var streakDay = at(2024, 1, 1)
            for (length, pause) in [(3, 2), (8, 3), (8, 1), (10, 1), (5, 0)] {
                for _ in 0..<length { streakPlays.append(snap("A", "B", "C", streakDay)); streakDay = cal.date(byAdding: .day, value: 1, to: streakDay)! }
                streakDay = cal.date(byAdding: .day, value: pause, to: streakDay)!
            }
            let streaks = highlights(.streak, in: CalendarEngine.buildIndex(scrobbles: streakPlays))
            let streakStart2 = cal.date(byAdding: .day, value: 5, to: at(2024, 1, 1, 0))!
            let streakStart4 = cal.date(byAdding: .day, value: 5 + 8 + 3 + 8 + 1, to: at(2024, 1, 1, 0))!
            check("two streaks set a record, each marked on the day it passed the old one",
                  streaks.map(\.day) == [cal.date(byAdding: .day, value: 3, to: streakStart2)!, cal.date(byAdding: .day, value: 8, to: streakStart4)!], "\(streaks.map(\.day))")
            check("the words name the old record and the new length",
                  streaks.map(\.h.detail) == ["Passed your old record of 3 days; this streak went on to 8 days.", "Passed your old record of 8 days; this streak went on to 10 days."],
                  "\(streaks.map(\.h.detail))")

            // A day lists its highlights in a fixed order.
            let ordered = index.highlights.values.allSatisfy { list in zip(list, list.dropFirst()).allSatisfy { $0.kind <= $1.kind } }
            check("each day's highlights are in kind order", ordered)
            check("no plays: an empty calendar", CalendarEngine.buildIndex(scrobbles: []).days.isEmpty
                  && CalendarEngine.month(Date(), index: .empty, metric: .scrobbles).days.isEmpty)
            // The grid: where the 1st sits, the week start, leap years, and moving with the arrow keys.
            var sundays = Calendar(identifier: .gregorian); sundays.timeZone = cal.timeZone; sundays.firstWeekday = 1
            var mondays = sundays; mondays.firstWeekday = 2
            let june2025 = sundays.date(from: DateComponents(year: 2025, month: 6, day: 15))!     // June 1, 2025 is a Sunday
            check("weeks from Sunday: June 2025 starts in the first column", CalendarGridLayout.cells(month: june2025, calendar: sundays).first! != nil)
            check("weeks from Monday: June 2025 has six blanks before the 1st",
                  CalendarGridLayout.cells(month: june2025, calendar: mondays).prefix(while: { $0 == nil }).count == 6)
            check("every day of the month once, in order", CalendarGridLayout.cells(month: june2025, calendar: mondays).compactMap { $0 }.count == 30)
            check("February in a leap year has 29 days", CalendarGridLayout.cells(month: sundays.date(from: DateComponents(year: 2024, month: 2, day: 3))!, calendar: sundays).compactMap { $0 }.count == 29)
            check("a month can need six weeks (Monday weeks, June 2025)", (CalendarGridLayout.cells(month: june2025, calendar: mondays).count + 6) / 7 == 6)
            check("weekday headings follow the week start", CalendarGridLayout.weekdaySymbols(calendar: mondays).first == mondays.shortWeekdaySymbols[1]
                  && CalendarGridLayout.weekdaySymbols(calendar: sundays).first == sundays.shortWeekdaySymbols[0] && CalendarGridLayout.weekdaySymbols(calendar: mondays).count == 7)
            let lastOfMonth = sundays.date(from: DateComponents(year: 2025, month: 6, day: 30))!
            check("the arrow keys cross into the next month and a week back",
                  CalendarGridLayout.move(lastOfMonth, by: 1, calendar: sundays) == sundays.date(from: DateComponents(year: 2025, month: 7, day: 1))!
                    && CalendarGridLayout.move(lastOfMonth, by: -7, calendar: sundays) == sundays.date(from: DateComponents(year: 2025, month: 6, day: 23))!)
            check("moving across the day the clocks change stays at midnight",
                  { var ny = newYork; ny.firstWeekday = 1; let d = CalendarGridLayout.move(at(2025, 3, 8, 0, calendar: ny), by: 1, calendar: ny); return ny.component(.hour, from: d) == 0 && ny.component(.day, from: d) == 9 }())
            let firstPlay = at(2023, 5, 10)
            check("months stay between the first play's month and this month",
                  CalendarGridLayout.clamp(at(2020, 1, 1), first: firstPlay, calendar: cal) == at(2023, 5, 1, 0)
                    && CalendarGridLayout.clamp(at(2099, 1, 1), first: firstPlay, calendar: cal) == CalendarGridLayout.monthStart(Date(), calendar: cal))
            check("shading: none without plays, rising with plays, strongest on the busiest day",
                  CalendarGridLayout.shade(value: 0, yearMax: 100) == 0 && CalendarGridLayout.shade(value: 10, yearMax: 100) < CalendarGridLayout.shade(value: 50, yearMax: 100)
                    && CalendarGridLayout.shade(value: 100, yearMax: 100) == CalendarGridLayout.shade(value: 200, yearMax: 100))
            let card = CGSize(width: 256, height: 300), wideGrid = CGSize(width: 1000, height: 700), narrowGrid = CGSize(width: 470, height: 360)
            func place(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ area: CGSize) -> CGPoint {
                CalendarHoverCardPlacement.origin(card: card, tile: CGRect(x: x, y: y, width: side, height: side), in: area)
            }
            check("hover card: right of a day, left at the right edge, and kept above the grid's bottom",
                  place(0, 0, 130, wideGrid) == CGPoint(x: 138, y: 0) && place(870, 0, 130, wideGrid) == CGPoint(x: 606, y: 0)
                    && place(0, 570, 130, wideGrid) == CGPoint(x: 138, y: 400))
            check("hover card: in a narrow grid it goes below or above, never over its own day",
                  place(204, 0, 62, narrowGrid) == CGPoint(x: 107, y: 70) && place(204, 310, 50, narrowGrid) == CGPoint(x: 101, y: 2)
                    && place(204, 150, 62, narrowGrid).y == 220)
            check("shortest lengths beside a small cover", [2_700, 17_580, 39_720, 7_200, 35_940].map(CalendarGridLayout.shortestDuration) == ["45m", "4.9h", "11h", "2h", "10h"])
            let heights = CalendarDayStyle.hourHeights([0, 1, 50, 100])
            check("hour bars: against the day's own busiest hour, none for a silent hour, a sliver for a quiet one", heights == [0, 0.08, 0.5, 1])
            check("hours: orange from 6 AM to 6 PM, blue otherwise, as on Overview",
                  (0..<24).allSatisfy { HeatColorScale.hourColor($0) == ((6..<18).contains($0) ? .orange : .blue) })
            check("hour bars: a day without plays has none", CalendarDayStyle.hourHeights([0, 0]) == [0, 0] && CalendarDayStyle.hourHeights([]).isEmpty)
            check("an unknown saved day style falls back", CalendarDayStyle(rawValue: "gone") == nil && CalendarDayStyle.standard == .smallCover)
            check("heat map text: white on a strong blue in dark mode, black on a faint one in light mode, black on a strong yellow",
                  CalendarDayStyle.usesWhiteText(red: 0.04, green: 0.52, blue: 1, opacity: 0.75, dark: true)
                    && !CalendarDayStyle.usesWhiteText(red: 0, green: 0.48, blue: 1, opacity: 0.2, dark: false)
                    && !CalendarDayStyle.usesWhiteText(red: 1, green: 0.8, blue: 0, opacity: 0.75, dark: true))
            check("short lengths for small cells", CalendarGridLayout.compactDuration(2_700) == "45m" && CalendarGridLayout.compactDuration(11_520) == "3h 12m" && CalendarGridLayout.compactDuration(7_200) == "2h")
            // Open in Query: the day's query finds exactly that day's plays, also on the days the clocks change.
            var queryMismatches = 0
            func queryPlays(_ day: Date, over all: [ScrobbleSnapshot]) -> Int? {
                guard let drill = CalendarEngine.queryDrill(for: day), let validated = try? drill.spec.validate(against: .standard) else { return nil }
                let run = QueryRun(target: drill.spec.target, asOf: Date(), scrobbles: drill.spec.countedPlays(all), allTimeScrobbles: all, snapshots: QuerySnapshots())
                return QueryEngine.evaluate(validated, run: run).matchedCount
            }
            for d in index.days.prefix(60) where queryPlays(d, over: plays) != index.dayRanges[d]?.count { queryMismatches += 1 }
            check("Open in Query lists exactly the day's plays (60 days)", queryMismatches == 0, "\(queryMismatches)")
            if cal.timeZone.identifier == "America/New_York" || cal.timeZone.nextDaylightSavingTimeTransition != nil {
                let shift = plays.first { cal.dateComponents([.month, .day], from: $0.playedAt) == DateComponents(month: 3, day: 10) }
                if let shift {
                    let d = cal.startOfDay(for: shift.playedAt)
                    check("Open in Query is right on a day the clocks change", queryPlays(d, over: plays) == index.dayRanges[d]?.count)
                }
            }
            check("Open in Query names the day", CalendarEngine.queryDrill(for: at(2024, 7, 8, 0))?.detail.contains("Jul 8, 2024") == true,
                  CalendarEngine.queryDrill(for: at(2024, 7, 8, 0))?.detail ?? "nil")
            let sessionWords = CalendarEngine.sessionText(CalendarSession(start: at(2024, 7, 8, 9, 34), end: at(2024, 7, 8, 15, 0), plays: 80))
            check("the session line gives times, length and plays", sessionWords.hasSuffix("5 h 26 min, 80 plays"), sessionWords)
            // A day's weather: low and high of its hours; the commonest weather while you played (all its hours without plays).
            let wxDay = at(2024, 6, 10, 0)
            var series = WeatherSeries(startHour: WeatherSeries.hour(of: wxDay) - 24, count: 24 * 3)
            for h in 0..<24 {
                let time = wxDay.addingTimeInterval(Double(h) * 3600)
                series.set(hour: WeatherSeries.hour(of: time), WeatherSample(temperature: Double(h), precipitation: nil, rain: nil, snowfall: nil, code: h < 6 ? 61 : 0))
            }
            series.set(hour: WeatherSeries.hour(of: wxDay) - 1, WeatherSample(temperature: -20, precipitation: nil, rain: nil, snowfall: nil, code: 71))
            let wx = WeatherSnapshot(series: series, placeName: "City A, Country A", percentiles: (20, 80))
            let rainyPlays = [wxDay.addingTimeInterval(2 * 3600), wxDay.addingTimeInterval(3 * 3600 + 60)]
            let wxPlayed = CalendarEngine.dayWeather(start: wxDay, playTimes: rainyPlays, weather: wx, calendar: cal)
            check("weather: the day's own low and high, not the hour before midnight", wxPlayed?.low == 0 && wxPlayed?.high == 23, "\(String(describing: wxPlayed))")
            check("weather: what it mostly was while you played", wxPlayed?.condition == .rain)
            check("weather: on a day without plays, what it mostly was all day", CalendarEngine.dayWeather(start: wxDay, playTimes: [], weather: wx, calendar: cal)?.condition == .clear)
            check("weather: a tie goes to the more notable weather",
                  CalendarEngine.dayWeather(start: wxDay, playTimes: [wxDay.addingTimeInterval(2 * 3600), wxDay.addingTimeInterval(10 * 3600)], weather: wx, calendar: cal)?.condition == .rain)
            check("weather: in words, with the place", wxPlayed?.text(unit: .celsius) == "Rain · 0–23 °C in City A", wxPlayed?.text(unit: .celsius) ?? "nil")
            check("weather: none downloaded for the day, none shown", CalendarEngine.dayWeather(start: at(2024, 6, 20, 0), playTimes: [], weather: wx, calendar: cal) == nil
                  && CalendarEngine.dayWeather(start: wxDay, playTimes: [], weather: .empty, calendar: cal) == nil)

            // Trips: which day of a trip, how long, and which days of the month were away.
            let place = WeatherPlace(typedName: "City B")
            // Trips are whole days: midnight of the first day to midnight after the last, where they were entered.
            let trip = WeatherTrip(place: place, from: at(2024, 7, 1, 0), until: at(2024, 7, 6, 0))
            func tripOn(_ d: Int, _ t: WeatherTrip = trip) -> CalendarTripDay? { CalendarEngine.tripDay(start: at(2024, 7, d, 0), trips: [t], calendar: cal) }
            check("trip: day 3 of 5", tripOn(3) == CalendarTripDay(place: "City B", dayNumber: 3, length: 5), "\(String(describing: tripOn(3)))")
            check("trip: first and last day in words", tripOn(1)?.detail == "First day of 5 away" && tripOn(5)?.detail == "Last day of 5 away")
            check("trip: the day after it ended is home", tripOn(6) == nil && tripOn(30) == nil)
            // Entered in a time zone 3 hours behind (midnight there is 3 a.m. here) or 3 hours ahead (9 p.m. the evening before here).
            let behind = WeatherTrip(place: place, from: at(2024, 7, 1, 3), until: at(2024, 7, 6, 3))
            let ahead = WeatherTrip(place: place, from: at(2024, 6, 30, 21), until: at(2024, 7, 5, 21))
            check("trip: entered in another time zone, the same five days",
                  [behind, ahead].allSatisfy { t in tripOn(1, t)?.dayNumber == 1 && tripOn(5, t)?.length == 5 && tripOn(6, t) == nil
                      && CalendarEngine.tripDay(start: at(2024, 6, 30, 0), trips: [t], calendar: cal) == nil })
            check("trip: one with no end yet", tripOn(9, WeatherTrip(place: place, from: at(2024, 7, 1, 0), until: nil))?.detail == "Day 9 away")
            let away = CalendarEngine.awayDays(in: at(2024, 7, 1, 0), trips: [trip], calendar: cal)
            check("trip: the month's away days", Set(away.keys) == Set((1...5).map { at(2024, 7, $0, 0) }) && away.values.allSatisfy { $0 == "City B" }, "\(away.count)")
            check("trip: no trips, no away days", CalendarEngine.awayDays(in: at(2024, 7, 1, 0), trips: [], calendar: cal).isEmpty)

            // On this day: the same date in earlier years with plays, newest first; February 29 only in leap years.
            let pastPlays = [
                snap("Artist A", "Album One", "Song 1", at(2020, 2, 29, 10)),
                snap("Artist A", "Album One", "Song 1", at(2021, 7, 8, 10)),
                snap("Artist B", "Album Two", "Song 2", at(2022, 7, 8, 9)),
                snap("Artist C", "Album Three", "Song 3", at(2022, 7, 8, 10)),
                snap("Artist C", "Album Three", "Song 4", at(2022, 7, 8, 11)),
                snap("Artist B", "Album Two", "Song 5", at(2022, 7, 8, 12)),
                snap("Artist A", "Album One", "Song 1", at(2023, 3, 1, 10)),
                snap("Artist A", "Album One", "Song 1", at(2024, 7, 8, 10)),
            ]
            let pastIndex = CalendarEngine.buildIndex(scrobbles: pastPlays)
            let july = CalendarEngine.pastYears(of: at(2024, 7, 8, 0), index: pastIndex, calendar: cal)
            check("on this day: earlier years with plays, newest first", july.map(\.yearsAgo) == [2, 3] && july.map(\.plays) == [4, 1], "\(july.map(\.yearsAgo))")
            check("on this day: a tie for top artist goes to the one played first", july.first?.topArtist == "Artist B", july.first?.topArtist ?? "nil")
            check("on this day: February 29 only in leap years",
                  CalendarEngine.pastYears(of: at(2024, 2, 29, 0), index: pastIndex, calendar: cal).map(\.date) == [at(2020, 2, 29, 0)]
                    && CalendarEngine.pastYears(of: at(2025, 3, 1, 0), index: pastIndex, calendar: cal).map(\.date) == [at(2023, 3, 1, 0)])
            check("on this day: the first year has none", CalendarEngine.pastYears(of: at(2020, 2, 29, 0), index: pastIndex, calendar: cal).isEmpty)

            // The day's Share card.
            if let shareDay = CalendarEngine.month(at(2022, 7, 1), index: pastIndex, metric: .scrobbles).days.first(where: { $0.dayStart == at(2022, 7, 8, 0) }) {
                let ctx = CalendarDayContext(weather: wxPlayed, trip: tripOn(3), pastYears: [])
                let (card, noContext) = await MainActor.run {
                    (ShareCards.calendarDay(shareDay, context: ctx, unit: .celsius, metric: .scrobbles),
                     ShareCards.calendarDay(shareDay, context: .empty, unit: .celsius, metric: .scrobbles))
                }
                check("share: the day's date and totals", card.title.contains("July 8, 2022") && card.profile?.stats.first?.value == "4", card.title)
                check("share: top artist and album, and no top track when every track was played once",
                      card.profile?.highlights.map(\.role) == ["Top Artist", "Top Album"], "\(card.profile?.highlights.map(\.role) ?? [])")
                check("share: the trip first among the chips, each highlight with its own icon",
                      card.profile?.chips.first?.symbol == CalendarDayContext.awaySymbol
                        && Array(card.profile?.chips.dropFirst().map(\.symbol) ?? []) == shareDay.highlights.prefix(8).map { Optional($0.kind.symbol) })
                check("share: the weather only when chosen", card.hasWeather && card.profile?.weather?.value == "Rain · 0–23 °C in City A"
                      && !card.visibleStats(for: ShareOptions()).contains { $0.label == "Weather" })
                check("share: today's date is off until chosen (the card is about another day)", !card.defaultOptions.showDate && ShareOptions().showDate)
                check("share: without weather or a trip, neither appears", !noContext.hasWeather && noContext.profile?.chips.first?.symbol != CalendarDayContext.awaySymbol)
            } else {
                check("share: the day exists", false)
            }

            // The hover card asks where the pointer really is.
            let (tileA, tileB) = (at(2025, 5, 1, 0), at(2025, 5, 2, 0))
            let tiles = [tileA: CGRect(x: 0, y: 0, width: 100, height: 90), tileB: CGRect(x: 106, y: 0, width: 100, height: 90)]
            let spots: [(CGPoint?, Bool, Bool, Bool)] = [
                (CGPoint(x: 50, y: 40), true, false, true), (CGPoint(x: 150, y: 40), false, true, true), (CGPoint(x: 103, y: 40), false, false, true),
                (CGPoint(x: 50, y: 140), false, false, false), (CGPoint(x: 400, y: 40), false, false, false), (nil, false, false, false),
            ]
            let pointerRight = await MainActor.run {
                spots.allSatisfy { spot, a, b, any in
                    CalendarPointer.isOver(tileA, at: spot, tiles: tiles) == a && CalendarPointer.isOver(tileB, at: spot, tiles: tiles) == b
                        && CalendarPointer.isOverTiles(at: spot, tiles: tiles) == any
                }
            }
            check("hover: a card opens only for the day under the pointer, stays across the gap, and closes elsewhere", pointerRight)
            // Until the other metric is ready, the numbers on screen keep the unit they were worked out in.
            let unitIndex = CalendarEngine.buildIndex(scrobbles: boundary, calendar: newYork)
            let unitMonths = [TopChartsMetric.scrobbles, .timeListened].map { CalendarEngine.month(at(2025, 3, 20, calendar: newYork), index: unitIndex, metric: $0, calendar: newYork).metric }
            check("a month says which metric its numbers are", unitMonths == [.scrobbles, .timeListened])
            check("words: lengths of time", CalendarEngine.durationText(59) == "0 min" && CalendarEngine.durationText(3_600) == "1 h" && CalendarEngine.durationText(5_520) == "1 h 32 min")

            print(failures == 0 ? "CalendarChecks: all passed" : "CalendarChecks: \(failures) failed")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// Over a real library copy: each month's days add up to Timeline's month, each day equals a plain count, and how long it takes.
    private static func runReal(container: ModelContainer) {
        Task { @MainActor in
            let plays = (try? await ScrobbleHistoryCache.shared.displaySnapshots(container: container)) ?? []
            let context = ModelContext(container)
            let origins = QueryOriginSnapshot.load(context: context)
            let turnover = AlbumTurnoverEngine.loadSnapshot(context: context)
            let mainClock = ContinuousClock()
            var lovedSet: Set<String> = []
            var imageLookup: [String: String] = [:]
            var weather = WeatherSnapshot.empty
            let lovedTime = mainClock.measure { lovedSet = LovedTracksEngine.lovedSet(context: context) }
            let imageTime = mainClock.measure { imageLookup = (try? ImageResolutionEngine.imageLookup(context: context)) ?? [:] }
            let weatherTime = mainClock.measure { weather = WeatherSnapshot.load() }
            print("CALENDAR mainThread loved=\(lovedTime) images=\(imageTime) (\(imageLookup.count)) weatherLoad=\(weatherTime)")
            await Task.detached {
                let clock = ContinuousClock()
                var index = CalendarIndex.empty
                let build = clock.measure { index = CalendarEngine.buildIndex(scrobbles: plays, origins: origins, turnover: turnover) }
                let timeline = TimelineEngine.fetch(scrobbles: plays, metric: .scrobbles)
                var monthTimes: [Duration] = []
                var monthMismatch = 0, dayMismatch = 0
                let cal = AppCalendars.listening
                var plain: [Date: Int] = [:]
                for p in plays { plain[cal.startOfDay(for: p.playedAt), default: 0] += 1 }
                for month in timeline.months {
                    var result: CalendarMonthResult?
                    monthTimes.append(clock.measure { result = CalendarEngine.month(month.monthStart, index: index, metric: .scrobbles, lovedSet: lovedSet, imageLookup: imageLookup) })
                    if result?.days.reduce(0, { $0 + $1.plays }) != month.totals.plays { monthMismatch += 1 }
                    for d in result?.days ?? [] where plain[d.dayStart] != d.plays { dayMismatch += 1 }
                }
                var kinds: [CalendarHighlightKind: Int] = [:]
                for list in index.highlights.values { for h in list { kinds[h.kind, default: 0] += 1 } }
                // A selected day's context (weather, trip, earlier years) for every day with plays.
                var contextTimes: [Duration] = []
                for day in index.days {
                    contextTimes.append(clock.measure { _ = CalendarEngine.context(for: day, index: index, weather: weather) })
                }
                let contexts = contextTimes.sorted()
                if !contexts.isEmpty { print("CALENDAR context days=\(contexts.count) median=\(contexts[contexts.count / 2]) max=\(contexts.last!) homeWeather=\(weather.series != nil) trips=\(weather.trips.count)") }
                let sorted = monthTimes.sorted()
                print("CALENDAR plays=\(plays.count) days=\(index.days.count) months=\(timeline.months.count)")
                print("CALENDAR build=\(build) monthMedian=\(sorted[sorted.count / 2]) monthMax=\(sorted.last!)")
                print("CALENDAR monthMismatches=\(monthMismatch) dayMismatches=\(dayMismatch)")
                print("CALENDAR highlights " + CalendarHighlightKind.allCases.map { "\($0.label)=\(kinds[$0] ?? 0)" }.joined(separator: ", "))
                print("CALENDAR daysWithHighlights=\(index.highlights.count)")
                // Whole albums the plain way (every play, every title tidied each time), against the faster one the index uses.
                var plainSittings: [CalendarEngine.WholeAlbumSitting] = []
                let plainTime = clock.measure {
                    let groups = AlbumTurnoverEngine.filedByArtist(index.plays).flatMap { artist, artistPlays in
                        AlbumTurnoverEngine.buildAlbumGroups(from: artistPlays, separateEditions: turnover.separateEditions,
                                                             filedUnder: TextNormalization.isCompilationArtist(artist) ? artist : nil)
                    }
                    for group in groups {
                        guard case .titles(let listed) = turnover.tracklist(for: group) else { continue }
                        let required = Set(listed.map(TextNormalization.normalizeTrackTitleFolded).filter { !$0.isEmpty })
                        guard required.count >= CalendarEngine.wholeAlbumMinimumTracks else { continue }
                        var seen: Set<String> = [], last: Date?, done = false
                        for play in group.scrobbles {
                            if let last, play.playedAt.timeIntervalSince(last) > index.sessionGap { seen = []; done = false }
                            last = play.playedAt
                            guard !done else { continue }
                            let title = TextNormalization.normalizeTrackTitleFolded(play.trackName)
                            guard required.contains(title) else { continue }
                            seen.insert(title)
                            if seen.count == required.count {
                                plainSittings.append(.init(at: play.playedAt, artist: group.artist, album: group.displayName, tracks: required.count))
                                done = true
                            }
                        }
                    }
                }
                var fast: [CalendarEngine.WholeAlbumSitting] = []
                let fastTime = clock.measure { fast = CalendarEngine.wholeAlbumSittings(plays: index.plays, turnover: turnover, gap: index.sessionGap) }
                let same = Set(plainSittings) == Set(fast) && plainSittings.count == fast.count
                print("CALENDAR wholeAlbums plain=\(plainSittings.count) in \(plainTime) fast=\(fast.count) in \(fastTime) same=\(same)")
                if !same { exit(1) }
                // A few albums played whole, for checking by hand against the database (run time only, nothing kept).
                let wholes = index.highlights.values.flatMap { $0 }.filter { $0.kind == .wholeAlbum }.sorted { $0.at < $1.at }
                for h in stride(from: 0, to: wholes.count, by: max(1, wholes.count / 3)).prefix(3).map({ wholes[$0] }) {
                    print("CALENDAR sample whole|\(h.artist ?? "")|\(h.name ?? "")|\(Int(h.at.timeIntervalSince1970))|\(h.detail)")
                }
                exit(monthMismatch == 0 && dayMismatch == 0 ? 0 : 1)
            }.value
        }
    }
}
#endif
