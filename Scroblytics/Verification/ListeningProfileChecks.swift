import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_PROFILECARD_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the listening-profile share card on made-up plays,
/// genres, release dates, origins and weather. Every figure is compared with a plain count or a hand-worked value, then the card's switches,
/// its text and its image. No network. Exits 0 on success.
///
/// `SCROBLYTICS_PROFILECARD_DUMP=<folder>` (with a store copy, offline): writes the card of that library as pictures, and its figures as
/// JSON, for comparing with a count made outside the app.
///
/// `SCROBLYTICS_PROFILECARD_POPOVER=<folder>` (in a test profile only, because opening the Share window saves its choices): pictures of the
/// Share window holding the card of the profile's library, light and dark.
enum ListeningProfileChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        let env = ProcessInfo.processInfo.environment
        if let folder = env["SCROBLYTICS_PROFILECARD_DUMP"] {
            Task { @MainActor in await dump(into: folder, container: container) }
            return
        }
        if let folder = env["SCROBLYTICS_PROFILECARD_POPOVER"] {
            Task { @MainActor in await popover(into: folder, container: container) }
            return
        }
        guard env["SCROBLYTICS_PROFILECARD_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            run(check)
            print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static var calendar: Calendar { AppCalendars.listening }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Made-up data

    private struct World {
        var plays: [ScrobbleSnapshot]
        var library: ListeningProfileEngine.Library
        var range: DateRange
        var before: DateRange
    }

    /// 2025: one album every day, one for each season (every other day of it, and a few days in another), one on rainy days (every fifth
    /// day), and six artists played a few times. 2024 holds the everyday album every other day, to compare with.
    private static func world() -> World {
        var plays: [ScrobbleSnapshot] = []
        func add(_ artist: String, _ album: String, _ track: String, _ when: Date) {
            plays.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: "file:///art/\(album.replacingOccurrences(of: " ", with: "-")).png", playedAt: when))
        }
        let start = date(2025, 1, 1)
        for offset in 0..<365 {
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            let month = parts.month!, number = parts.day!
            func at(_ hour: Int, _ minute: Int = 0) -> Date { date(2025, month, number, hour, minute) }
            add("Artist A", "Everyday Album", offset % 3 == 0 ? "Daily Song" : "Daily Song \(offset % 7)", at(12))
            if offset % 2 == 0 {
                let season = Season.of(month: month, in: .north)
                let (artist, album): (String, String) = switch season {
                case .winter: ("Artist B", "Winter Album")
                case .spring: ("Artist C", "Spring Album")
                case .summer: ("Artist D", "Summer Album")
                case .autumn: ("Artist E", "Autumn Album")
                }
                add(artist, album, "\(album) Song", at(13))
            }
            if offset % 5 == 0 {
                add("Artist F", "Rain Album", "Rain Song", at(15))
                add("Artist F", "Rain Album", "Other Rain Song", at(15, 5))
            }
            if month == 6, number <= 5 { add("Artist B", "Winter Album", "Winter Album Song", at(21)) }
        }
        for (index, name) in ["G", "H", "I", "J", "K", "L"].enumerated() {
            for n in 0..<3 { add("Artist \(name)", "Small Album \(name)", "Small Song", date(2025, 4, 1 + index, 21, n)) }
        }
        for offset in stride(from: 0, to: 366, by: 2) {
            add("Artist A", "Everyday Album", "Daily Song", calendar.date(byAdding: .day, value: offset, to: date(2024, 1, 1, 12))!)
        }
        plays.sort { $0.playedAt < $1.playedAt }

        // Rain on every fifth day of 2025, clear otherwise; mild in summer and cold in winter; never snow.
        let first = WeatherSeries.hour(of: start), end = WeatherSeries.hour(of: date(2026, 1, 1))
        var series = WeatherSeries(startHour: first, count: end - first)
        for hour in first..<end {
            let offset = calendar.dateComponents([.day], from: start, to: WeatherSeries.date(ofHour: hour)).day ?? 0
            let temperature = 12 - 12 * cos(2 * .pi * Double(offset) / 365)
            series.set(hour: hour, WeatherSample(temperature: temperature, precipitation: nil, rain: nil, snowfall: nil, code: offset % 5 == 0 ? 61 : 0))
        }

        var library = ListeningProfileEngine.Library()
        library.weather = WeatherSnapshot(series: series, placeName: "Home City", percentiles: (20, 80))
        for (artist, tags) in [("Artist A", ["rock", "indie"]), ("Artist B", ["rock"]), ("Artist F", ["ambient"])] {
            library.artistTags[EntityTagsSnapshot.artistKey(artist)] = tags
        }
        for (artist, album, released) in [("Artist A", "Everyday Album", "1994-05-01"), ("Artist F", "Rain Album", "2011")] {
            let info = ReleaseDateEngine.Snapshot.AlbumInfo(artistKey: TextNormalization.artistIdentityKey(artist), override: nil, detected: released, resolved: true)
            library.releaseDates.albumsByIdentityKey[TextNormalization.albumIdentityKey(artist: artist, album: album)] = info
        }
        for (artist, code, country) in [("Artist A", "US", "United States"), ("Artist B", "US", "United States"), ("Artist F", "FR", "France")] {
            library.origins.entries[TextNormalization.artistIdentityKey(artist)] = OriginEntrySnapshot(
                status: .found, mbid: "m", matchedName: nil, kind: .group,
                place: OriginPlace(city: nil, region: nil, country: country, countryCode: code), candidates: [], resolvedAt: start
            )
        }
        library.durations.cachedSeconds[DurationEngine.cacheKey(artist: "Artist F", track: "Rain Song")] = 600

        return World(
            plays: plays, library: library,
            range: DateRange(from: start, to: date(2026, 1, 1).addingTimeInterval(-1)),
            before: DateRange(from: date(2024, 1, 1), to: start.addingTimeInterval(-1))
        )
    }

    /// The card of the made-up year, with its pictures, for the gallery of every share card.
    @MainActor
    static func galleryCard() -> (ShareCard, [String: NSImage])? {
        let world = world()
        var request = ListeningProfileEngine.Request(periodLabel: "2025", isAllTime: false, range: world.range)
        request.compareRange = world.before
        request.compareLabel = "2024"
        guard let profile = ListeningProfileEngine.build(plays: world.plays, request: request, library: world.library) else { return nil }
        let card = ShareCards.listeningProfile(profile, now: date(2026, 1, 1))
        return (card, sampleImages(card))
    }

    // MARK: - Checks

    @MainActor
    private static func run(_ report: (String, Bool, String) -> Void) {
        func check(_ label: String, _ ok: Bool) { report(label, ok, "") }
        func checkDetail(_ label: String, _ ok: Bool, _ detail: String) { report(label, ok, detail) }

        let world = world()
        var request = ListeningProfileEngine.Request(periodLabel: "2025", isAllTime: false, range: world.range)
        request.compareRange = world.before
        request.compareLabel = "2024"
        guard let profile = ListeningProfileEngine.build(plays: world.plays, request: request, library: world.library) else {
            check("a profile is built for a period with plays", false); return
        }
        let inRange = world.plays.filter { $0.playedAt >= world.range.from && $0.playedAt <= world.range.to }
        let earlier = world.plays.filter { $0.playedAt >= world.before.from && $0.playedAt <= world.before.to }

        // Totals.
        let artists = Set(inRange.map(\.artistName)).count
        let albums = Set(inRange.map { $0.artistName + "|" + $0.albumName }).count
        let tracks = Set(inRange.map { $0.artistName + "|" + $0.trackName }).count
        checkDetail("scrobbles, artists, albums and tracks are the plain counts (\(inRange.count), \(artists), \(albums), \(tracks))",
                    profile.scrobbles == inRange.count && profile.artists == artists && profile.albums == albums && profile.tracks == tracks,
                    "\(profile.scrobbles) \(profile.artists) \(profile.albums) \(profile.tracks)")
        checkDetail("per day is the plays over the 365 days", abs(profile.perDay - Double(inRange.count) / 365) < 0.05, "\(profile.perDay)")
        let newArtists = Set(inRange.map(\.artistName)).subtracting(earlier.map(\.artistName)).count
        checkDetail("new artists are those never played before the period (\(newArtists))", profile.newArtists == newArtists, String(describing: profile.newArtists))
        let change = Int((Double(inRange.count - earlier.count) / Double(earlier.count) * 100).rounded())
        checkDetail("the comparison is the change in scrobbles (+\(change)%) and names what it is against", profile.comparison == ShareStat(label: "Vs 2024", value: "+\(change)%"), "\(String(describing: profile.comparison))")
        checkDetail("time listened is the known lengths times their plays (73 plays of one 10-minute song)", profile.timeListenedSeconds == 600 * inRange.filter { $0.trackName == "Rain Song" }.count, "\(String(describing: profile.timeListenedSeconds))")
        check("scrobbling since is the first play of the whole history", profile.since == world.plays.first?.playedAt)
        check("nothing was played in the last month, so there is no current streak", profile.currentStreak == 0)

        // Top lists.
        let byArtist = Dictionary(grouping: inRange, by: \.artistName).mapValues(\.count)
        let ranked = byArtist.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        checkDetail("the five top artists, with their plays", profile.topArtists.map(\.name) == ranked.prefix(5).map(\.key) && profile.topArtists.map(\.plays) == ranked.prefix(5).map(\.value), "\(profile.topArtists.map { "\($0.name) \($0.plays)" })")
        let topTen = Int((Double(ranked.prefix(10).map(\.value).reduce(0, +)) / Double(inRange.count) * 100).rounded())
        checkDetail("the ten top artists' share (\(topTen)%)", profile.topTenPercent == topTen, "\(String(describing: profile.topTenPercent))")
        let byAlbum = Dictionary(grouping: inRange) { $0.albumName }.mapValues(\.count)
        check("the five top albums, most played first", profile.topAlbums.map(\.name) == Array(byAlbum.sorted { $0.value > $1.value }.prefix(5).map(\.key)) || profile.topAlbums.map(\.plays) == Array(byAlbum.values.sorted(by: >).prefix(5)))
        let byTrack = Dictionary(grouping: inRange) { $0.artistName + "|" + $0.trackName }.mapValues(\.count)
        checkDetail("the most played song, with its plays and the cover of its album", profile.topSong?.plays == byTrack.values.max() && profile.topSong.map { byTrack[($0.artist ?? "") + "|" + $0.name] == byTrack.values.max() } == true && profile.topSong?.imageURL?.hasPrefix("file:///art/") == true, "\(String(describing: profile.topSong))")

        // Genres, decades, countries, hours.
        let rock = byArtist["Artist A", default: 0] + byArtist["Artist B", default: 0], indie = byArtist["Artist A", default: 0], ambient = byArtist["Artist F", default: 0]
        let weights = rock + indie + ambient
        let expected = [rock, indie, ambient].map { Int((Double($0) / Double(weights) * 100).rounded()) }
        checkDetail("genres weigh each tag by its artists' plays: rock, indie, ambient", profile.genres.map(\.label) == ["rock", "indie", "ambient"] && profile.genres.map(\.percent) == expected && profile.genres[0].share == 1, "\(profile.genres)")
        let old = inRange.filter { $0.albumName == "Everyday Album" }.count, new = inRange.filter { $0.albumName == "Rain Album" }.count
        checkDetail("decades count the plays with a known release year: the 1990s and the 2010s", profile.decades.map(\.label) == ["90s", "10s"] && profile.decades.map(\.percent) == [old, new].map { Int((Double($0) / Double(old + new) * 100).rounded()) }, "\(profile.decades)")
        checkDetail("the summary line names the two leading genres and the leading decade", profile.sentence == "Mostly rock and indie, with the 1990s played most.", profile.sentence)
        let american = rock, french = ambient
        checkDetail("countries are shares of the plays whose artist's country is known", profile.countryCount == 2 && profile.countries.map(\.code) == ["US", "FR"] && profile.countries.map(\.percent) == [american, french].map { Int((Double($0) / Double(american + french) * 100).rounded()) }, "\(profile.countries)")
        let hours = (0..<24).map { hour in inRange.filter { calendar.component(.hour, from: $0.playedAt) == hour }.count }
        checkDetail("plays by hour are the plain counts, and noon is the busiest", profile.hours == hours && profile.busiestHour == 12, "\(profile.hours)")

        // Seasons, against a plain count.
        let albumPlays = Dictionary(grouping: inRange) { $0.albumName }
        for season in Season.allCases {
            let months = Set(season.months(in: .north))
            let inSeason = inRange.filter { months.contains(calendar.component(.month, from: $0.playedAt)) }
            let share = Double(inSeason.count) / Double(inRange.count)
            var best: (album: String, lift: Double, plays: Int, hits: Int)?
            var most: (album: String, hits: Int, plays: Int)?
            for (album, all) in albumPlays {
                let hits = all.filter { months.contains(calendar.component(.month, from: $0.playedAt)) }
                if !hits.isEmpty, most == nil || (hits.count, all.count) > (most!.hits, most!.plays) { most = (album, hits.count, all.count) }
                let days = Set(hits.map { calendar.startOfDay(for: $0.playedAt) }).count
                let lift = Double(hits.count) / (Double(all.count) * share)
                guard all.count >= 40, hits.count >= 8, days >= 4, lift >= 1.15 else { continue }
                if best == nil || lift > best!.lift { best = (album, lift, all.count, hits.count) }
            }
            let row = profile.seasons.first { $0.season == season }
            checkDetail("\(season.label): its share of the plays", row?.percent == Int((share * 100).rounded()), "\(String(describing: row?.percent))")
            checkDetail("\(season.label): the album played furthest above usual is \(best?.album ?? "none")", row?.usual?.album == best?.album && row?.usual?.plays == best?.hits && abs((row?.usual?.lift ?? 0) - (best?.lift ?? 0)) < 1e-9, "\(String(describing: row?.usual))")
            checkDetail("\(season.label): the most played is the everyday album", most?.album == "Everyday Album" && row?.most?.album == most?.album && row?.most?.plays == most?.hits && row?.most?.lift == nil, "\(String(describing: row?.most))")
        }
        check("the four seasons each lean to their own album", profile.seasons.compactMap { $0.usual?.album } == ["Winter Album", "Spring Album", "Summer Album", "Autumn Album"])

        // Weather, against Trends' own engine and a plain count.
        for row in profile.weather {
            let trends = TrendsLeaningsEngine.compute(scrobbles: world.plays, weather: world.library.weather, range: world.range, target: .album, choice: row.choice, adjust: true)
            checkDetail("\(row.choice): the same album as Trends › Leaning into the Weather", row.usual?.album == trends.toward.first?.name && row.usual?.lift == trends.toward.first?.lift && row.usual?.plays == trends.toward.first?.inWeather, "\(String(describing: row.usual)) / \(String(describing: trends.toward.first?.name))")
        }
        let rainy = profile.weather.first { $0.choice == "Rain" }
        let rainHits = inRange.filter { play in (calendar.dateComponents([.day], from: world.range.from, to: play.playedAt).day ?? 1) % 5 == 0 && play.albumName == "Rain Album" }.count
        checkDetail("rain leans to the rain album, with its plays in the rain", rainy?.usual?.album == "Rain Album" && rainy?.usual?.plays == rainHits && rainHits == new, "\(String(describing: rainy?.usual)) \(rainHits)")
        check("a weather that never happened is left off", !profile.weather.contains { $0.choice == "Snow" })
        checkDetail("weather rows stand in the card's order", profile.weather.map(\.choice) == ListeningProfileEngine.weatherChoices.filter { choice in profile.weather.contains { $0.choice == choice } }, "\(profile.weather.map(\.choice))")

        // The same history with nothing saved about it.
        let bare = ListeningProfileEngine.build(plays: world.plays, request: ListeningProfileEngine.Request(periodLabel: "All time", isAllTime: true, range: DateRange(from: world.plays[0].playedAt, to: world.range.to), compareRange: world.before, compareLabel: "2024"), library: ListeningProfileEngine.Library())
        check("with nothing saved there are no genres, decades, countries, weather or time, and no summary line", bare.map { $0.genres.isEmpty && $0.decades.isEmpty && $0.countries.isEmpty && $0.countryCount == 0 && $0.weather.isEmpty && $0.timeListenedSeconds == nil && $0.sentence.isEmpty } == true)
        check("All time has no comparison and no count of new artists", bare != nil && bare?.comparison == nil && bare?.newArtists == nil)
        check("a period with no plays has no profile", ListeningProfileEngine.build(plays: world.plays, request: ListeningProfileEngine.Request(periodLabel: "x", isAllTime: false, range: DateRange(from: date(2000, 1, 1), to: date(2000, 2, 1))), library: world.library) == nil)
        let two = [ScrobbleSnapshot(artistName: "Artist A", albumName: "", trackName: "Song", imageURL: nil, playedAt: Date().addingTimeInterval(-86_400)), ScrobbleSnapshot(artistName: "Artist A", albumName: "", trackName: "Song", imageURL: nil, playedAt: Date())]
        let recent = ListeningProfileEngine.build(plays: two, request: ListeningProfileEngine.Request(periodLabel: "Now", isAllTime: false, range: DateRange(from: Date().addingTimeInterval(-7 * 86_400), to: Date().addingTimeInterval(60))), library: ListeningProfileEngine.Library())
        check("plays yesterday and today make a two-day streak; fewer than ten artists give no top-ten line; no album, no albums or seasons", recent.map { $0.currentStreak == 2 && $0.topTenPercent == nil && $0.topAlbums.isEmpty && $0.seasons.isEmpty } == true)
        check("decade labels run ≤60s, 70s … 20s", (0..<TrendsDecadeRiver.decades.count).map(ListeningProfileEngine.decadeShortLabel) == ["≤60s", "70s", "80s", "90s", "00s", "10s", "20s"])
        check("the summary line copes with whatever is known", ListeningProfileEngine.sentence(genres: [], decade: 0) == "Music from before 1970 played most." && ListeningProfileEngine.sentence(genres: ["pop"], decade: nil) == "Mostly pop." && ListeningProfileEngine.sentence(genres: [], decade: nil).isEmpty)

        discoveryChecks(world, profile, allTime: bare, checkDetail)
        cardChecks(profile, bare: bare, check)
        timeChecks(world, byPlays: profile, check)
    }

    /// First listens and new artists against a plain pass over the plays.
    @MainActor
    private static func discoveryChecks(_ world: World, _ profile: ListeningProfile, allTime: ListeningProfile?, _ check: (String, Bool, String) -> Void) {
        guard let found = profile.discovery else { check("a profile with plays has a discovery section", false, ""); return }
        var firstTrack: [String: Date] = [:], firstArtist: [String: Date] = [:]
        for play in world.plays {
            let track = play.artistName + "|" + play.trackName
            firstTrack[track] = min(firstTrack[track] ?? play.playedAt, play.playedAt)
            firstArtist[play.artistName] = min(firstArtist[play.artistName] ?? play.playedAt, play.playedAt)
        }
        let inRange = world.plays.filter { $0.playedAt >= world.range.from && $0.playedAt <= world.range.to }
        let new = firstTrack.values.filter { $0 >= world.range.from && $0 <= world.range.to }.count
        check("first listens are the tracks first ever played in the period (\(new)); the rest are repeats", found.new == new && found.repeats == inRange.count - new, "\(found.new) \(found.repeats)")
        let barred = found.slices.reduce(0) { $0 + $1.total }
        check("the bars add up to the same, a bar a week over a year", barred == inRange.count && found.sliceSpan == "week" && found.slices.count >= 52 && found.slices.count <= 54, "\(found.slices.count) \(found.sliceSpan)")
        let newNames = Set(inRange.map(\.artistName)).filter { (firstArtist[$0] ?? .distantPast) >= world.range.from }
        var counts: [String: Int] = [:]
        for play in inRange where newNames.contains(play.artistName) { counts[play.artistName, default: 0] += 1 }
        let ordered = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5)
        let names: [String] = found.finds.map(\.artist.name)
        let plays: [Int] = found.finds.map(\.artist.plays)
        check("the new artists are the ones the totals count (\(newNames.count)), and the five played most are listed", found.newArtists == newNames.count && profile.newArtists == newNames.count && names == ordered.map(\.key) && plays == ordered.map(\.value), "\(names) \(plays)")
        let dates = found.finds.allSatisfy { $0.firstHeard == firstArtist[$0.artist.name] }
        check("each with the day it was first played", dates, "")
        let began = world.plays[0].playedAt
        var best: (index: Int, share: Double)?
        for (index, slice) in found.slices.enumerated() {
            guard slice.total >= 20, slice.new > 0, slice.start >= began.addingTimeInterval(365 * 86400) else { continue }
            let share = Double(slice.new) / Double(slice.total)
            if best == nil || share > best!.share { best = (index, share) }
        }
        check("the most new music is the bar with the highest share of first listens", found.peak.map { Double(found.slices[$0].new) / Double(found.slices[$0].total) } == best?.share, "\(String(describing: found.peak))")
        let everything = allTime?.discovery
        check("All time counts every track once as new and lists no new artists", everything?.new == firstTrack.count && everything?.finds.isEmpty == true && everything?.newArtists == 0, "\(String(describing: everything?.new))")

        // Twelve years of one play a day: months are put together so that the bars still fit.
        let long: [ScrobbleSnapshot] = (0..<4380).map { day in
            ScrobbleSnapshot(artistName: "Artist A", albumName: "", trackName: "Song \(day / 30)", imageURL: nil, playedAt: date(2013, 1, 1).addingTimeInterval(Double(day) * 86400 + 43_200))
        }
        let request = ListeningProfileEngine.Request(periodLabel: "All time", isAllTime: true, range: DateRange(from: .distantPast, to: date(2030, 1, 1)), now: date(2025, 1, 1))
        let years = ListeningProfileEngine.build(plays: long, request: request, library: ListeningProfileEngine.Library())?.discovery
        check("a long history is drawn in at most 60 bars, starting where it starts and ending today", years.map { $0.slices.count <= 60 && $0.slices.count > 30 && $0.sliceSpan.hasSuffix(" months") && $0.slices[0].total > 0 && $0.slices.reduce(0) { $0 + $1.total } == 4380 && $0.spansYears } == true, "\(years?.slices.count ?? -1) \(years?.sliceSpan ?? "")")
        let card = ShareCards.listeningProfile(profile, now: date(2026, 1, 1))
        let lines = card.native?.lines(for: card.defaultOptions) ?? []
        check("the text says the share of first listens and names the new artists", lines.contains { $0.hasPrefix("Discoverer: ") && $0.contains("first listen") } && (names.isEmpty || lines.contains { $0.contains("heard for the first time") && $0.contains(names[0]) }), "")
        check("a share too small to round to 1% says so", ListeningProfileCard.shareText(0.001) == "<1%" && ListeningProfileCard.shareText(0) == "0%" && ListeningProfileCard.shareText(0.234) == "23%", "")
    }

    /// The same world ranked by time listened. Every track but the autumn one has a length, and the long ones belong to artists who are
    /// not played most, so the two rankings differ.
    @MainActor
    private static func timeChecks(_ world: World, byPlays: ListeningProfile, _ check: (String, Bool) -> Void) {
        var library = world.library
        var lengths: [String: Int] = [:]
        for play in world.plays where play.trackName != "Autumn Album Song" {
            let seconds = switch play.trackName {
            case "Rain Song": 600
            case "Other Rain Song": 500
            case "Small Song": 3_000
            case let name where name.hasPrefix("Daily Song"): 60
            default: 200
            }
            lengths[DurationEngine.cacheKey(artist: play.artistName, track: play.trackName)] = seconds
        }
        library.durations = DurationEngine.Snapshot()
        library.durations.cachedSeconds = lengths
        var request = ListeningProfileEngine.Request(periodLabel: "2025", isAllTime: false, range: world.range, metric: .timeListened)
        request.compareRange = world.before
        request.compareLabel = "2024"
        guard let profile = ListeningProfileEngine.build(plays: world.plays, request: request, library: library) else {
            check("a profile is built by time listened", false); return
        }
        let inRange = world.plays.filter { $0.playedAt >= world.range.from && $0.playedAt <= world.range.to }
        func seconds(_ play: ScrobbleSnapshot) -> Int { lengths[DurationEngine.cacheKey(artist: play.artistName, track: play.trackName)] ?? 0 }
        func summed(_ key: (ScrobbleSnapshot) -> String) -> [(name: String, seconds: Int, plays: Int)] {
            Dictionary(grouping: inRange, by: key).map { (name: $0.key, seconds: $0.value.reduce(0) { $0 + seconds($1) }, plays: $0.value.count) }
                .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        }
        // A song is an artist's: several artists here have a song of the same name.
        let artists = summed(\.artistName), albums = summed(\.albumName), songs = summed { $0.artistName + "|" + $0.trackName }
        let total = inRange.reduce(0) { $0 + seconds($1) }

        check("asked to rank by time, the card does", profile.ranksByTime && !byPlays.ranksByTime)
        check("time listened is the plain sum of lengths, and per day that over the 365 days (\(total))", profile.timeListenedSeconds == total && abs(profile.secondsPerDay - total / 365) <= 1)
        check("the five top artists by time, each with its time and plays: \(artists.prefix(5).map(\.name).joined(separator: ", "))",
              profile.topArtists.map(\.name) == artists.prefix(5).map(\.name) && profile.topArtists.map(\.seconds) == artists.prefix(5).map { Optional($0.seconds) } && profile.topArtists.map(\.plays) == artists.prefix(5).map(\.plays))
        check("which is not the order by plays", profile.topArtists.map(\.name) != byPlays.topArtists.map(\.name))
        check("the five top albums by time", profile.topAlbums.map(\.seconds) == albums.prefix(5).map { Optional($0.seconds) } && profile.topAlbums.first?.name == albums.first?.name)
        check("the top song by time, with its time and plays", profile.topSong.map { ($0.artist ?? "") + "|" + $0.name } == songs.first?.name && profile.topSong?.seconds == songs.first?.seconds && profile.topSong?.plays == songs.first?.plays && profile.topSong?.name != byPlays.topSong?.name)
        let overview = OverviewTotalsEngine.fetch(scrobbles: world.plays, range: world.range, compareRange: nil, metric: .timeListened, durationLookup: lengths)
        check("the same winners as Overview's Top Picks by time", overview.topArtist?.name == profile.topArtists.first?.name && overview.topAlbum?.name == profile.topAlbums.first?.name && overview.topTrack?.name == profile.topSong?.name)
        let topTen = Int((Double(artists.prefix(10).reduce(0) { $0 + $1.seconds }) / Double(total) * 100).rounded())
        check("the ten top artists' share of the listening time (\(topTen)%)", profile.topTenPercent == topTen)
        let byArtist = Dictionary(uniqueKeysWithValues: artists.map { ($0.name, $0.seconds) })
        let american = byArtist["Artist A", default: 0] + byArtist["Artist B", default: 0], french = byArtist["Artist F", default: 0]
        check("countries are measured in time too, so their order turns round", profile.countries.map(\.code) == ["FR", "US"] && profile.countries.map(\.percent) == [french, american].map { Int((Double($0) / Double(american + french) * 100).rounded()) })
        check("genres, decades, hours, seasons and weather still count plays", profile.genres == byPlays.genres && profile.decades == byPlays.decades && profile.hours == byPlays.hours && profile.seasons == byPlays.seasons && profile.weather == byPlays.weather && profile.sentence == byPlays.sentence)
        check("no comparison of scrobbles beside a time", profile.comparison == nil && byPlays.comparison != nil)

        let card = ShareCards.listeningProfile(profile, now: date(2026, 1, 1))
        var options = card.defaultOptions
        for extra in ListeningProfileCard.Extra.allCases { options.flags[extra.id] = true }
        let tiles = ListeningProfileCard.tiles(profile, options)
        check("the totals lead with time listened, per day is a time, and neither time nor the comparison is added again",
              tiles.map(\.label) == ["Time listened", "Artists", "Albums", "Per day", "New artists", "Tracks"] && tiles.first?.value == ListeningProfileCard.timeListened(total) && tiles.first { $0.label == "Per day" }?.value == ListeningProfileCard.timeListened(profile.secondsPerDay))
        let controls = card.native?.controls ?? []
        check("the window offers neither of those, and calls the song the top song", !controls.contains { $0.id == "compare" || $0.id == "more.time" } && controls.first { $0.id == ListeningProfileCard.Section.song.id }?.label == "Top song")
        let lines = card.native?.lines(for: card.defaultOptions) ?? []
        let song = "Top song: Rain Song — Artist F (\(ListeningProfileCard.timeListened(songs[0].seconds)))"
        check("the text gives times", lines.contains(song) && lines.contains { $0.hasPrefix("Top artists: 1. \(artists[0].name) (\(ListeningProfileCard.timeListened(artists[0].seconds)))") } && lines.contains { $0.hasSuffix("% of my listening time.") })
        check("the footnote says what is ranked by time", card.native?.footnote?.contains("ranked by time listened") == true)
        let images = sampleImages(card)
        let drawn = ShareRenderer.png(card: card, options: card.defaultOptions, identity: .anonymous, images: images, scale: 1)
        let other = ShareRenderer.png(card: ShareCards.listeningProfile(byPlays, now: date(2026, 1, 1)), options: card.defaultOptions, identity: .anonymous, images: images, scale: 1)
        check("and the picture is a different one", drawn != nil && drawn != other)

        var unknown = world.library
        unknown.durations = DurationEngine.Snapshot()
        let fallback = ListeningProfileEngine.build(plays: world.plays, request: request, library: unknown)
        check("with no track length known at all, it is ranked by plays", fallback.map { !$0.ranksByTime && $0.topArtists.map(\.name) == byPlays.topArtists.map(\.name) && $0.topArtists.allSatisfy { $0.seconds == nil } && $0.comparison == byPlays.comparison } == true)
    }

    @MainActor
    private static func cardChecks(_ profile: ListeningProfile, bare: ListeningProfile?, _ check: (String, Bool) -> Void) {
        let card = ShareCards.listeningProfile(profile, now: date(2026, 1, 1))
        let options = card.defaultOptions
        let toggles = card.native?.controls.filter { if case .toggle = $0.kind { true } else { false } }.map(\.id) ?? []
        check("every section has its switch, in the card's order", Array(toggles.prefix(ListeningProfileCard.Section.allCases.count)) == ListeningProfileCard.Section.allCases.map(\.id))
        check("the extra totals are offered and start off (no streak to offer)", Array(toggles.dropFirst(ListeningProfileCard.Section.allCases.count)) == ["more.time", "compare", "more.newArtists", "more.tracks"] && ListeningProfileCard.tiles(profile, options).map(\.label) == ["Scrobbles", "Artists", "Albums", "Per day"])
        check("the subtitle says since when, though no comparison is switched on", card.displaySubtitle(for: options).hasPrefix("Scrobbling since "))
        let bareIDs = bare.map { ListeningProfileCard.controls($0).map(\.id) } ?? []
        check("sections with nothing to show are not offered", !bareIDs.isEmpty && ![ListeningProfileCard.Section.genres, .decades, .countries, .weather].map(\.id).contains(where: bareIDs.contains) && !bareIDs.contains(ListeningProfileCard.weatherChoiceID) && !bareIDs.contains("compare") && !bareIDs.contains("more.time") && !bareIDs.contains("more.newArtists"))
        check("time listened drops the seconds only once it runs to days", ListeningProfileCard.timeListened(3_725) == DurationEngine.formatTimeListened(3_725) && ListeningProfileCard.timeListened(90_061) == "1d 1h 1m")

        func text(_ options: ShareOptions) -> [String] { card.native?.lines(for: options) ?? [] }
        func line(_ prefix: String, _ options: ShareOptions) -> String? { text(options).first { $0.hasPrefix(prefix) } }
        let all = text(options)
        check("the text says every section", ["Scrobbles: ", "Top artists: 1. ", "My top 10 artists", "Top albums: 1. ", "Genres: rock, indie, ambient", "Decades: 90s ", "From 2 countries: ", "Busiest hour: ", "Winter: Winter Album — Artist B", "Rain: Rain Album — Artist F", "Most played song: "].allSatisfy { prefix in all.contains { $0.hasPrefix(prefix) } })
        check("a season says how far above usual", line("Summer: ", options)?.hasSuffix("× usual)") == true)
        var most = options
        most.picks[ListeningProfileCard.seasonsChoiceID] = ListeningProfileCard.mostChoice
        check("switched to Most played, the seasons give plays and the weather stays", line("Summer: ", most)?.contains("Everyday Album") == true && line("Summer: ", most)?.hasSuffix("plays)") == true && line("Rain: ", most) == line("Rain: ", options))
        var weatherMost = options
        weatherMost.picks[ListeningProfileCard.weatherChoiceID] = ListeningProfileCard.mostChoice
        check("and the weather has its own choice", line("Rain: ", weatherMost) != line("Rain: ", options) && line("Summer: ", weatherMost) == line("Summer: ", options))
        for section in ListeningProfileCard.Section.allCases {
            var off = options
            off.flags[section.id] = false
            check("\(section.label) switched off leaves the card and its text", !ListeningProfileCard.shows(section, profile, off) && text(off).count < all.count)
        }
        var more = options
        for extra in ListeningProfileCard.Extra.allCases { more.flags[extra.id] = true }
        check("the extra totals switch on, each with its figure", ListeningProfileCard.tiles(profile, more).map(\.label) == ["Scrobbles", "Artists", "Albums", "Per day", "Time listened", "Vs 2024", "New artists", "Tracks"] && line("Scrobbles: ", more)?.contains("Vs 2024: +") == true)
        var artistsOff = options
        artistsOff.flags[ListeningProfileCard.Section.artists.id] = false
        check("only the pictures that are drawn are asked about", ListeningProfileCard.drawnImageURLs(profile, artistsOff).count == ListeningProfileCard.drawnImageURLs(profile, options).count - profile.topArtists.count)
        check("every picture any choice could draw is loaded first", Set(ListeningProfileCard.drawnImageURLs(profile, most).compactMap { $0 }).isSubset(of: Set((card.native?.imageURLs ?? []).compactMap { $0 })))
        check("the footnote explains × usual and the time of year", card.native?.footnote?.contains("40+ plays") == true && card.native?.footnote?.contains("same time of year") == true)

        // The picture.
        let images = sampleImages(card)
        func render(_ options: ShareOptions, _ identity: ShareIdentity = .anonymous) -> NSBitmapImageRep? {
            ShareRenderer.png(card: card, options: options, identity: identity, images: images).flatMap { NSBitmapImageRep(data: $0) }
        }
        let full = render(options)
        check("the card is 1080 wide at 2x, taller than it is wide with every section (\(full?.pixelsWide ?? 0) × \(full?.pixelsHigh ?? 0))", full?.pixelsWide == 2160 && (full?.pixelsHigh ?? 0) > 4000 && (full?.pixelsHigh ?? 0) < 8000)
        check("it is not blank", full.map { ShareChecks.luminanceSpread($0) > 0.05 } == true)
        var short = options
        short.flags[ListeningProfileCard.Section.seasons.id] = false
        short.flags[ListeningProfileCard.Section.weather.id] = false
        let shorter = render(short)
        check("without seasons and weather it is shorter (\(shorter?.pixelsHigh ?? 0))", shorter?.pixelsWide == 2160 && (shorter?.pixelsHigh ?? .max) < (full?.pixelsHigh ?? 0) - 800)
        var empty = options
        for section in ListeningProfileCard.Section.allCases { empty.flags[section.id] = false }
        check("with everything off it is still a square card", render(empty).map { $0.pixelsWide == 2160 && $0.pixelsHigh == 2160 } == true)
        // A card sized from its sections must be filled from the first row of pixels to the last.
        func clearRows(_ bitmap: NSBitmapImageRep?) -> Int {
            guard let bitmap else { return -1 }
            return [0, 1, bitmap.pixelsHigh - 2, bitmap.pixelsHigh - 1].filter { (bitmap.colorAt(x: bitmap.pixelsWide / 2, y: $0)?.alphaComponent ?? 0) < 0.99 }.count
        }
        var edges = ["every section \(clearRows(full))", "no seasons or weather \(clearRows(shorter))"]
        var filled = clearRows(full) == 0 && clearRows(shorter) == 0
        for section in ListeningProfileCard.Section.allCases {
            var alone = empty
            alone.flags[section.id] = true
            let count = clearRows(render(alone))
            edges.append("\(section.label) alone \(count)")
            filled = filled && count == 0
        }
        check("the background reaches the top and bottom edges whichever sections are on" + (filled ? "" : "  [empty rows: \(edges.joined(separator: ", "))]"), filled)
        let png = { (o: ShareOptions, i: ShareIdentity) in ShareRenderer.png(card: card, options: o, identity: i, images: images, scale: 1) }
        check("the name and the footer show only when switched on", png(options, .anonymous) != png(options, ShareIdentity(name: "someone", showsFooter: false)) && png(options, .anonymous) != png(options, ShareIdentity(name: nil, showsFooter: true)))
        check("the seasons' choice changes the picture", png(options, .anonymous) != png(most, .anonymous))
        var uncaptioned = options
        uncaptioned.flags["caption"] = false
        var cornered = options
        cornered.flags[ListeningProfileCard.cornerLogoID] = true
        check("the corner logo is off unless switched on, follows the chosen mark, and is the red circle where that is None",
              ListeningProfileCard.cornerLogo(options, .anonymous) == nil
                  && LastfmLogoStyle.allCases.allSatisfy { ListeningProfileCard.cornerLogo(cornered, ShareIdentity(logo: $0)) == ($0 == .none ? .circle : $0) })
        check("switched on, the logo is drawn, each mark its own way",
              png(cornered, .anonymous) != png(options, .anonymous) && png(cornered, ShareIdentity(logo: .circle)) != png(cornered, ShareIdentity(logo: .wordmark)))
        check("and the card keeps its height", render(cornered)?.pixelsHigh == full?.pixelsHigh)
        let layouts = (1...6).map { ListeningProfileCard.weatherLayout($0, width: 960, gap: 18) }
        check("the weather covers sit in one row, or two rows of three when all six have an album",
              layouts.map { $0.rows.map(\.count) } == [[1], [2], [3], [4], [5], [3, 3]])
        let fills = [4, 5].allSatisfy { count -> Bool in
            let drawn: CGFloat = layouts[count - 1].side * CGFloat(count) + CGFloat(18 * (count - 1))
            return abs(drawn - 960) < 0.01
        }
        let keeps = [1, 2, 3, 6].allSatisfy { count -> Bool in layouts[count - 1].side == layouts[3].side }
        check("four and five fill the card; one to three and six keep the size of a row of four", fills && keeps)
        let tileRows = (0...9).map { ListeningProfileCard.tileRows($0).map(\.count) }
        check("the figure tiles fill even rows of up to four, however many are switched on",
              tileRows == [[], [1], [2], [3], [4], [3, 2], [3, 3], [4, 3], [4, 4], [3, 3, 3]])
        let tileOrder = (1...9).allSatisfy { count -> Bool in ListeningProfileCard.tileRows(count).flatMap { Array($0) } == Array(0..<count) }
        check("every tile is placed once, in order", tileOrder)
        check("the summary line can be left off or retyped", png(options, .anonymous) != png(uncaptioned, .anonymous) && { var typed = options; typed.customCaption = "My own words"; return png(typed, .anonymous) != png(options, .anonymous) }())
    }

    /// A flat picture of its own colour for every address on the card.
    @MainActor
    private static func sampleImages(_ card: ShareCard) -> [String: NSImage] {
        let urls = Array(Set((card.native?.imageURLs ?? []).compactMap { $0 })).sorted()
        return Dictionary(uniqueKeysWithValues: urls.enumerated().map { index, url in
            let image = NSImage(size: NSSize(width: 200, height: 200))
            image.lockFocus()
            NSColor(hue: CGFloat(index) / CGFloat(max(1, urls.count)), saturation: 0.7, brightness: 0.85, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 200, height: 200).fill()
            NSColor.white.withAlphaComponent(0.7).setFill()
            NSBezierPath(ovalIn: NSRect(x: 50, y: 50, width: 100, height: 100)).fill()
            image.unlockFocus()
            return (url, image)
        })
    }

    // MARK: - The Share window

    @MainActor
    private static func popover(into folder: String, container: ModelContainer) async {
        guard TestProfile.name != nil else { print("FAIL  run this in a test profile: opening the Share window saves its choices"); exit(1) }
        let base = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let history = (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? []
        let now = Date()
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now)!
        let request = ListeningProfileEngine.Request(periodLabel: "Last 365 days", isAllTime: false, range: DateRange(from: yearAgo, to: now), now: now)
        guard !history.isEmpty, let profile = try? await ListeningProfileLoader.profile(container: container, request: request) else {
            print("FAIL  the profile’s database has no plays in the last year"); exit(1)
        }
        let card = ShareCards.listeningProfile(profile, now: now)
        for dark in [true, false] {
            let view = SharePopoverPreview.view(card: card)
                .modelContainer(container)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 752, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            for _ in 0..<40 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
            let fitting = host.fittingSize
            window.setContentSize(fitting)
            for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: base.appending(path: "popover-\(dark ? "dark" : "light").png"))
            }
            print("\(dark ? "dark" : "light"): the window asks for \(Int(fitting.width)) × \(Int(fitting.height))")
        }
        print("DONE")
        exit(0)
    }

    // MARK: - A real library

    @MainActor
    private static func dump(into folder: String, container: ModelContainer) async {
        let base = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let history = (try? await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)) ?? []
        guard let first = history.first?.playedAt else { print("FAIL  the copy has no plays"); exit(1) }
        let now = Date()
        let yearAgo = calendar.date(byAdding: .year, value: -1, to: now)!
        let hemisphere = SeasonSettings.hemisphere
        let adjust = UserDefaults.standard.object(forKey: "trends.weather.adjust") as? Bool ?? true
        let periods: [(String, ListeningProfileEngine.Request)] = [
            ("all", ListeningProfileEngine.Request(periodLabel: "All time", isAllTime: true, range: DateRange(from: first, to: now), hemisphere: hemisphere, adjustWeatherForSeason: adjust, now: now)),
            ("year", ListeningProfileEngine.Request(periodLabel: "Last 365 days", isAllTime: false, range: DateRange(from: yearAgo, to: now), compareRange: OverviewTotalsEngine.endingDaysAgo(DateRange(from: yearAgo, to: now), days: 30), compareLabel: "30 days ago", hemisphere: hemisphere, adjustWeatherForSeason: adjust, now: now)),
        ]
        // The same two periods ranked by time listened, as Overview's Metric toggle would ask.
        let timed = periods.map { name, request in
            var request = request
            request.metric = .timeListened
            return ("\(name)-time", request)
        }
        for (name, request) in periods + timed {
            let started = Date()
            guard let profile = try? await ListeningProfileLoader.profile(container: container, request: request) else { print("FAIL  \(name): no profile"); exit(1) }
            print("\(name): worked out in \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
            let card = ShareCards.listeningProfile(profile, now: now)
            let images = await ShareArtwork.load((card.native?.imageURLs ?? []))
            func pick(_ p: ListeningProfile.AlbumPick?) -> Any { p.map { ["album": $0.album, "artist": $0.artist, "plays": $0.plays, "lift": $0.lift ?? 0] as [String: Any] } ?? NSNull() }
            func item(_ i: ListeningProfile.Item) -> [String: Any] { ["name": i.name, "artist": i.artist ?? "", "plays": i.plays, "seconds": i.seconds ?? -1, "hasImage": i.imageURL.map { images[$0] != nil } ?? false] }
            let figures: [String: Any] = [
                "from": request.range.from.timeIntervalSince1970, "to": request.range.to.timeIntervalSince1970,
                "scrobbles": profile.scrobbles, "artists": profile.artists, "albums": profile.albums, "tracks": profile.tracks,
                "newArtists": profile.newArtists ?? -1, "perDay": profile.perDay, "time": profile.timeListenedSeconds ?? 0, "streak": profile.currentStreak,
                "ranksByTime": profile.ranksByTime, "secondsPerDay": profile.secondsPerDay,
                "comparison": profile.comparison.map { "\($0.label): \($0.value)" } ?? "",
                "topArtists": profile.topArtists.map(item), "topTen": profile.topTenPercent ?? 0, "topAlbums": profile.topAlbums.map(item),
                "topSong": profile.topSong.map(item) ?? [:], "sentence": profile.sentence,
                "genres": profile.genres.map { [$0.label, $0.percent] as [Any] }, "decades": profile.decades.map { [$0.label, $0.percent] as [Any] },
                "countryCount": profile.countryCount, "countries": profile.countries.map { [$0.code, $0.percent] as [Any] },
                "hours": profile.hours, "hemisphere": "\(hemisphere)", "adjust": adjust,
                "discovery": profile.discovery.map { d in
                    ["new": d.new, "repeats": d.repeats, "bars": d.slices.count, "span": d.sliceSpan, "newArtists": d.newArtists,
                     "peak": ListeningProfileCard.peakLine(d) ?? "", "finds": d.finds.map { [$0.artist.name, $0.artist.plays, Int($0.firstHeard.timeIntervalSince1970)] as [Any] }] as [String: Any]
                } ?? [:],
                "seasons": profile.seasons.map { ["season": $0.season.label, "percent": $0.percent, "usual": pick($0.usual), "most": pick($0.most)] as [String: Any] },
                "weather": profile.weather.map { ["choice": $0.choice, "usual": pick($0.usual), "most": pick($0.most)] as [String: Any] },
            ]
            if let data = try? JSONSerialization.data(withJSONObject: figures, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: base.appending(path: "figures-\(name).json")) }
            var variants: [(String, ShareOptions, ShareIdentity)] = [("usual", card.defaultOptions, .anonymous)]
            var most = card.defaultOptions
            most.picks[ListeningProfileCard.seasonsChoiceID] = ListeningProfileCard.mostChoice
            most.picks[ListeningProfileCard.weatherChoiceID] = ListeningProfileCard.mostChoice
            for extra in ListeningProfileCard.Extra.allCases { most.flags[extra.id] = true }
            most.flags["footnote"] = true
            variants.append(("most-extras", most, ShareIdentity(name: "someone", showsFooter: true)))
            var short = card.defaultOptions
            short.flags[ListeningProfileCard.Section.seasons.id] = false
            short.flags[ListeningProfileCard.Section.weather.id] = false
            variants.append(("short", short, .anonymous))
            for (variant, options, identity) in variants {
                let start = Date()
                guard let png = ShareRenderer.png(card: card, options: options, identity: identity, images: images) else { print("FAIL  \(name) \(variant): no picture"); exit(1) }
                try? png.write(to: base.appending(path: "profile-\(name)-\(variant).png"))
                let bitmap = NSBitmapImageRep(data: png)
                print("\(name) \(variant): \(bitmap?.pixelsWide ?? 0) × \(bitmap?.pixelsHigh ?? 0), \(png.count / 1024) KB, drawn in \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
            }
            let drawn = card.drawnPictureURLs(for: card.defaultOptions)
            print("\(name): \(drawn.filter { $0.map { images[$0] != nil } ?? false }.count) of \(drawn.count) pictures saved on this Mac")
            try? ShareText.plain(card, options: card.defaultOptions).write(to: base.appending(path: "text-\(name).txt"), atomically: true, encoding: .utf8)
        }
        print("DONE")
        exit(0)
    }
}
#endif
