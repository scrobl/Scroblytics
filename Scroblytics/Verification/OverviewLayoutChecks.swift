import Foundation

#if DEBUG
/// `SCROBLYTICS_OVERVIEWLAYOUT_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the arrangement Overview can be given (order,
/// switches, what a saved one becomes in a later version, what has to be computed, saving and restoring it) and the cards added with it
/// (Release Anniversaries, New in Your Library). Made-up data; preferences are written only to a throwaway suite. Exits 0 on success.
enum OverviewLayoutChecks {
    private typealias Item = OverviewLayout.Item
    // Out here, not inside the check task: declared there, the compiler wrongly warns that the failure line "will never be executed".
    private static func ids(_ items: [Item]) -> [String] { items.map(\.id) }

    @MainActor
    static func runHeadlessIfRequested() {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_OVERVIEWLAYOUT_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            // MARK: The standard page
            let standard = OverviewLayout.standard
            check("the standard page is the sections as Overview has always had them, all on",
                  standard.shownSections == [.almostThere, .totals, .topPicks, .rhythm, .cards, .goals, .recent], "\(standard.shownSections)")
            check("the standard cards are the nine Overview has always had, in their order",
                  standard.shownCards == [.onThisDay, .milestones, .albumTurnovers, .recentMostOften, .climbing, .fadingFavorites, .similarSounds, .longTail, .topTags], "\(standard.shownCards)")
            check("the newer cards are offered, switched off, after them",
                  ids(standard.cards.filter { !$0.shown }) == ["whereFrom", "passport", "releaseAnniversaries", "newInLibrary", "listeningPatterns", "patternObsession", "patternNewFavorite", "patternRediscovered", "patternSteady", "patternInRotation", "patternFaded"] && standard.cards.count == 20)
            check("every section and card has a name and a line saying what it is",
                  OverviewSectionID.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty } && OverviewCardID.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
            check("the standard page is already in order", standard.normalized() == standard)

            // MARK: A saved arrangement in another version
            let base = [Item(id: "a", shown: true), Item(id: "b", shown: true), Item(id: "c", shown: true), Item(id: "d", shown: false)]
            let reordered = [Item(id: "c", shown: false), Item(id: "a", shown: true), Item(id: "b", shown: true), Item(id: "d", shown: true)]
            check("a saved order and its switches are kept as they are", OverviewLayout.merged(reordered, standard: base) == reordered)
            check("nothing saved gives the standard", OverviewLayout.merged([], standard: base) == base)
            check("a name this version doesn't know, and a repeated one, are dropped",
                  ids(OverviewLayout.merged([Item(id: "z", shown: true), Item(id: "b", shown: false), Item(id: "b", shown: true), Item(id: "a", shown: true)], standard: base)) == ["b", "c", "d", "a"])
            let added = OverviewLayout.merged([Item(id: "c", shown: true), Item(id: "a", shown: false)], standard: base)
            check("a part the saved arrangement didn't know is slotted in after the one before it by default, with its default switch",
                  ids(added) == ["c", "d", "a", "b"] && added.first { $0.id == "d" }?.shown == false && added.first { $0.id == "a" }?.shown == false, "\(added)")
            check("a new first part goes to the start", ids(OverviewLayout.merged([Item(id: "b", shown: true)], standard: base)) == ["a", "b", "c", "d"])

            // MARK: What shows, and what has to be worked out
            func layout(sectionsOff: [OverviewSectionID] = [], cardsOn: [OverviewCardID]? = nil) -> OverviewLayout {
                var layout = OverviewLayout.standard
                for index in layout.sections.indices where sectionsOff.contains(where: { $0.rawValue == layout.sections[index].id }) { layout.sections[index].shown = false }
                if let cardsOn { for index in layout.cards.indices { layout.cards[index].shown = cardsOn.contains { $0.rawValue == layout.cards[index].id } } }
                return layout
            }
            check("with the grid switched off no card shows, whatever its own switch says", layout(sectionsOff: [.cards]).shownCards.isEmpty)
            check("a page with everything off says so", layout(sectionsOff: OverviewSectionID.allCases).showsNothing && layout(sectionsOff: OverviewSectionID.allCases.filter { $0 != .cards }, cardsOn: []).showsNothing)
            check("one card alone, or one section alone, is not nothing",
                  !layout(sectionsOff: OverviewSectionID.allCases.filter { $0 != .cards }, cardsOn: [.passport]).showsNothing
                  && !layout(sectionsOff: OverviewSectionID.allCases.filter { $0 != .recent }).showsNothing)
            check("what is switched off is not needed", !layout(sectionsOff: [.recent], cardsOn: [.longTail]).needs.section(.recent) && !layout(cardsOn: [.longTail]).needs.card(.topTags))
            check("milestones are worked out for their card or for Almost there, and not otherwise",
                  layout(cardsOn: [.milestones]).needs.milestones && layout(cardsOn: []).needs.milestones
                  && layout(sectionsOff: [.almostThere], cardsOn: [.milestones]).needs.milestones && !layout(sectionsOff: [.almostThere], cardsOn: []).needs.milestones)
            check("switching something off needs no new work", standard.needs.covers(layout(sectionsOff: [.recent], cardsOn: [.longTail]).needs))
            check("switching a card or a section on does", !standard.needs.covers(layout(cardsOn: [.passport]).needs) && !layout(sectionsOff: [.recent]).needs.covers(standard.needs))
            var moved = standard
            moved.cards.reverse()
            check("moving things needs no new work", standard.needs.covers(moved.needs) && moved.needs.covers(standard.needs))
            check("the library cards are worked out only when one of them shows",
                  !OverviewLibraryCards.wanted(standard.needs) && OverviewLibraryCards.wanted(layout(cardsOn: [.newInLibrary]).needs)
                  && OverviewLibraryCards.wanted(layout(cardsOn: [.whereFrom]).needs) && !OverviewLibraryCards.wanted(layout(sectionsOff: [.cards], cardsOn: [.passport]).needs))

            // MARK: Saving and restoring
            let suiteName = "overview-layout-check-\(UUID().uuidString)"
            if let defaults = UserDefaults(suiteName: suiteName) {
                check("with nothing saved the page is the standard one, and a backup keeps nothing", OverviewLayoutStore.load(defaults: defaults) == standard && OverviewLayoutStore.saved(defaults: defaults) == nil)
                var chosen = layout(sectionsOff: [.goals], cardsOn: [.passport, .onThisDay])
                chosen.sections.swapAt(0, 1)
                OverviewLayoutStore.save(chosen, defaults: defaults)
                check("a chosen arrangement is saved and read back", OverviewLayoutStore.load(defaults: defaults) == chosen && OverviewLayoutStore.saved(defaults: defaults) == chosen)
                NativeBackupEngine.restoreOverviewLayout(nil, defaults: defaults)
                check("restoring a backup without an arrangement leaves the current one alone", OverviewLayoutStore.load(defaults: defaults) == chosen)
                OverviewLayoutStore.save(standard, defaults: defaults)
                check("going back to the standard page keeps nothing", defaults.data(forKey: OverviewLayoutStore.key) == nil)
                let restored = (try? JSONEncoder().encode(chosen)).flatMap { try? JSONDecoder().decode(OverviewLayout.self, from: $0) }
                NativeBackupEngine.restoreOverviewLayout(restored, defaults: defaults)
                check("an arrangement survives a backup's encoding and is put back", OverviewLayoutStore.load(defaults: defaults) == chosen)
                defaults.set(Data("not a layout".utf8), forKey: OverviewLayoutStore.key)
                check("a saved arrangement that can't be read gives the standard page", OverviewLayoutStore.load(defaults: defaults) == standard)
                defaults.removePersistentDomain(forName: suiteName)
            } else {
                check("a throwaway preference suite", false)
            }

            // MARK: Release anniversaries
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            calendar.firstWeekday = 2
            func date(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast }
            func plays(_ album: String, _ count: Int, artist: String = "Artist A") -> [ScrobbleSnapshot] {
                (0..<count).map { n in ScrobbleSnapshot(artistName: artist, albumName: album, trackName: "Song \(n)", imageURL: nil, playedAt: date(2020, 1, 1).addingTimeInterval(Double(n))) }
            }
            func releases(_ dates: [(String, String)]) -> ReleaseDateEngine.Snapshot {
                var snapshot = ReleaseDateEngine.Snapshot()
                for (album, released) in dates {
                    snapshot.albumsByIdentityKey[TextNormalization.albumIdentityKey(artist: "Artist A", album: album)] =
                        ReleaseDateEngine.Snapshot.AlbumInfo(artistKey: TextNormalization.artistIdentityKey("Artist A"), override: nil, detected: released, resolved: true)
                }
                return snapshot
            }
            let history = plays("Monday", 5) + plays("Today", 4) + plays("Sunday", 3) + plays("Next Week", 9) + plays("Last Week", 9) + plays("Month Only", 9)
                + plays("Year Only", 9) + plays("This Year", 9) + plays("Barely", 2) + plays("Two Spellings", 6) + plays("Two Spellings (Deluxe Edition)", 1) + plays("Unknown", 9)
            let known = releases([
                ("Monday", "1996-03-02"), ("Today", "2006-03-04"), ("Sunday", "2016-03-08"), ("Next Week", "2000-03-09"), ("Last Week", "2000-03-01"),
                ("Month Only", "2010-03"), ("Year Only", "2011"), ("This Year", "2026-03-03"), ("Barely", "1999-03-05"), ("Two Spellings", "2001-03-06"),
            ])
            // Wednesday 4 March 2026; the week runs Monday the 2nd to Sunday the 8th.
            let found = ReleaseAnniversaryEngine.compute(scrobbles: history, releaseDates: known, now: date(2026, 3, 4), calendar: calendar)
            check("albums that came out this week of an earlier year, most played first",
                  found.map(\.album) == ["Two Spellings", "Monday", "Today", "Sunday"], "\(found.map(\.album))")
            check("each with its years and the day of this week it falls on",
                  found.map(\.years) == [25, 30, 20, 10] && found.map { calendar.component(.day, from: $0.day) } == [6, 2, 4, 8], "\(found.map { ($0.years, calendar.component(.day, from: $0.day)) })")
            check("only the one released today is marked today", found.filter(\.isToday).map(\.album) == ["Today"])
            check("editions of an album count together under the spelling played most", found.first?.plays == 7)
            let newYear = ReleaseAnniversaryEngine.compute(
                scrobbles: plays("December", 3) + plays("January", 4) + plays("First", 5),
                releaseDates: releases([("December", "2000-12-30"), ("January", "2000-01-02"), ("First", "2000-01-01")]), now: date(2025, 12, 31), calendar: calendar
            )
            check("a week across New Year counts the years by the day it falls on, and 1 January (often a year alone) is left out",
                  newYear.map(\.album) == ["January", "December"] && newYear.map(\.years) == [26, 25], "\(newYear.map { ($0.album, $0.years) })")
            let leap = releases([("Leap", "2024-02-29")])
            let shortYear = ReleaseAnniversaryEngine.compute(scrobbles: plays("Leap", 3), releaseDates: leap, now: date(2027, 2, 24), calendar: calendar)
            check("outside leap years an album of 29 February falls on the 28th", shortYear.map(\.years) == [3] && shortYear.map { calendar.component(.day, from: $0.day) } == [28])
            let leapYear = ReleaseAnniversaryEngine.compute(scrobbles: plays("Leap", 3), releaseDates: leap, now: date(2028, 2, 29), calendar: calendar)
            check("and in a leap year on the 29th itself, once", leapYear.map(\.years) == [4] && leapYear.map { calendar.component(.day, from: $0.day) } == [29] && leapYear.first?.isToday == true)

            // MARK: New in your library
            func songs(_ album: String, _ added: [Date?], artist: String = "Artist A", albumArtist: String = "", artists: [String]? = nil) -> [AppleMusicDetailRow] {
                added.enumerated().map { n, when in
                    AppleMusicDetailRow(artist: artists?[n] ?? artist, title: "\(album) \(n)", album: album, albumArtist: albumArtist, genre: "", bpm: 0, dateAdded: when)
                }
            }
            let june = date(2026, 6, 1), later = date(2026, 6, 20)
            let library = songs("Unplayed", [june, later, later]) + songs("Played", [june, june, june]) + songs("Twice", [later, later, later])
                + songs("Old", [date(2026, 1, 1), date(2026, 1, 1), date(2026, 1, 1)]) + songs("Single", [later]) + songs("Grown", [date(2025, 1, 1), later, later])
                + songs("Mixed", [june, june, june], albumArtist: "Various Artists", artists: ["Artist X", "Artist Y", "Artist Z"])
                + songs("Named (Deluxe Edition)", [june, june, june]) + songs("Undated", [nil, nil, nil]) + songs("", [later, later, later])
            func playsSince(_ album: String, _ count: Int, _ when: Date) -> [ScrobbleSnapshot] {
                (0..<count).map { n in ScrobbleSnapshot(artistName: "Artist A", albumName: album, trackName: "Song \(n)", imageURL: nil, playedAt: when.addingTimeInterval(Double(n))) }
            }
            let listened = plays("Played", 3) + plays("Twice", 2) + plays("Mixed", 3, artist: "Artist Y") + playsSince("Named", 3, date(2026, 6, 10)) + plays("Unplayed", 8, artist: "Artist Other")
            let fresh = NewInLibraryEngine.compute(rows: library, scrobbles: listened, now: date(2026, 6, 30), calendar: calendar)
            check("albums added in the last 90 days and played twice at most, newest first", fresh.map(\.album) == ["Twice", "Unplayed"], "\(fresh.map(\.album))")
            check("each with its song count, its plays and the day its first song arrived",
                  fresh.map(\.plays) == [2, 0] && fresh.map(\.songs) == [3, 3] && fresh.map(\.added) == [later, june], "\(fresh.map { ($0.plays, $0.songs) })")
            check("an album added long ago that gained songs, a single, an undated one and songs with no album stay out",
                  !fresh.contains { ["Grown", "Single", "Undated", "", "Old"].contains($0.album) })
            check("plays under any of an album's artists count, and so do plays spelled another way since the only edition was added",
                  !fresh.contains { $0.album == "Mixed" || $0.album.hasPrefix("Named") })
            func editions(_ rows: [AppleMusicDetailRow], _ heard: [ScrobbleSnapshot], plays: Int = 2) -> [NewLibraryAlbum] {
                NewInLibraryEngine.compute(rows: rows, scrobbles: heard, now: date(2026, 6, 30), calendar: calendar, maximumPlays: plays)
            }
            let long = date(2018, 6, 9)
            let both = songs("Record", [long, long, long]) + songs("Record (25th Anniversary Edition)", [june, june, june])
            let oldFavourite = plays("Record", 40)
            let newEdition = editions(both, oldFavourite)
            check("a newly added edition is new, never played, however much the older one has been played",
                  newEdition.map(\.album) == ["Record (25th Anniversary Edition)"] && newEdition.map(\.plays) == [0] && newEdition.first?.played == nil, "\(newEdition.map { ($0.album, $0.plays) })")
            let heardNew = editions(both, oldFavourite + playsSince("Record (25th Anniversary Edition)", 2, date(2026, 6, 15)) + playsSince("Record", 5, date(2026, 6, 15)))
            check("only plays scrobbled as that edition count for it, however recent the others",
                  heardNew.map(\.plays) == [2] && heardNew.first?.played == NewLibraryAlbum.ScrobbledAlbum(artist: "Artist A", album: "Record (25th Anniversary Edition)"), "\(heardNew.map(\.plays))")
            check("another spelling of neither edition counts for neither", editions(both, oldFavourite + playsSince("Record (Remastered)", 9, date(2026, 6, 15))).map(\.plays) == [0])
            let only = songs("Record (25th Anniversary Edition)", [june, june, june])
            check("with only the new edition in the library, plays of the name from before it was added don't count", editions(only, oldFavourite).map(\.plays) == [0])
            check("plays spelled another way since it was added do, the same day included",
                  editions(only, oldFavourite + playsSince("Record", 2, date(2026, 6, 1).addingTimeInterval(-3_600))).map(\.plays) == [2])
            check("an empty library gives nothing", NewInLibraryEngine.compute(rows: [], scrobbles: listened, now: date(2026, 6, 30), calendar: calendar).isEmpty)

            // MARK: Turnover in New in Your Library
            func heard(_ album: String, _ titles: [String], artist: String = "Artist A", from start: Date = date(2026, 6, 2)) -> [ScrobbleSnapshot] {
                titles.enumerated().map { n, title in ScrobbleSnapshot(artistName: artist, albumName: album, trackName: title, imageURL: nil, playedAt: start.addingTimeInterval(Double(n) * 60)) }
            }
            let ten = (1...10).map { "Track \($0)" }
            func tracklist(_ snapshot: inout AlbumTurnoverEngine.Snapshot, _ album: String, _ tracks: [String]?, artist: String = "Artist A") {
                snapshot.tracklists[AlbumTurnoverEngine.tracklistCacheKey(artist: artist, album: album)] =
                    tracks.map { .found(AlbumTracklist(album: album, artist: artist, tracks: $0)) } ?? .noMatch
            }
            var lists = AlbumTurnoverEngine.Snapshot()
            tracklist(&lists, "Partly", ten)
            tracklist(&lists, "Through", ["Track 1", "Track 2", "Track 3"])
            tracklist(&lists, "Unlisted", nil)
            tracklist(&lists, "Other Songs", ten)
            tracklist(&lists, "One Song", ["Track 1", "Track 1 (Instrumental)"])
            let shelf = ["Partly", "Through", "Unlisted", "Other Songs", "Not Asked", "One Song", "Untouched"].flatMap { songs($0, [june, june, june]) }
                + songs("Collected", [june, june, june], albumArtist: "Various Artists", artists: ["Artist X", "Artist Y", "Artist Z"])
            let listens = heard("Partly", ["Track 1", "Track 2", "Track 1"]) + heard("Through", ["Track 1", "Track 2", "Track 3", "Track 2"], from: date(2026, 6, 3))
                + heard("Unlisted", ["Track 1", "Track 2"]) + heard("Other Songs", ["Elsewhere", "Nowhere", "Anywhere", "Somewhere"])
                + heard("Not Asked", ["Track 1"]) + heard("One Song", ["Track 1"]) + heard("Collected", ["Track 1"], artist: "Artist X")
            func worked(_ rows: [AppleMusicDetailRow], _ plays: [ScrobbleSnapshot], _ lists: AlbumTurnoverEngine.Snapshot) -> (albums: [NewLibraryAlbum], by: [String: NewAlbumListening]) {
                let history = plays.sorted { $0.playedAt < $1.playedAt }
                let found = NewInLibraryEngine.computeWithPlays(rows: rows, scrobbles: history, now: date(2026, 6, 30), calendar: calendar, maximumPlays: Int.max)
                return (found.map(\.album), Dictionary(uniqueKeysWithValues: NewInLibraryEngine.listening(found, history: history, turnover: lists).compactMap { id, value in
                    found.first { $0.album.id == id }.map { ($0.album.album, value) }
                }))
            }
            let shelved = worked(shelf, listens, lists)
            check("a partly heard album counts its different tracks against the whole tracklist, even after a play or two",
                  shelved.by["Partly"] == .cycles(completed: 0, rateDays: nil, heard: 2, total: 10), "\(String(describing: shelved.by["Partly"]))")
            check("one heard right through has a full cycle, its rate, and a new cycle under way",
                  shelved.by["Through"] == .cycles(completed: 1, rateDays: 120.0 / 86_400, heard: 1, total: 3), "\(String(describing: shelved.by["Through"]))")
            check("with no tracklist on Last.fm, a doubtful one, or none looked up yet, it says so and counts nothing",
                  shelved.by["Unlisted"] == .noTracklist && shelved.by["Other Songs"] == .uncertainMatch && shelved.by["Not Asked"] == .notLookedUp, "\(shelved.by)")
            check("a one-song release, a various-artists album and an album never played have no turnover",
                  shelved.by["One Song"] == nil && shelved.by["Collected"] == nil && shelved.by["Untouched"] == nil && shelved.albums.contains { $0.album == "Collected" && $0.plays == 1 })
            var chosen = lists
            chosen.resolutions[TextNormalization.albumIdentityKey(artist: "Artist A", album: "Unlisted")] = .observed
            check("choosing the tracks played counts against those", worked(shelf, listens, chosen).by["Unlisted"] == .cycles(completed: 1, rateDays: 60.0 / 86_400, heard: 0, total: 2),
                  "\(String(describing: worked(shelf, listens, chosen).by["Unlisted"]))")
            let editionRows = songs("Record", [long, long, long]) + songs("Record (25th Anniversary Edition)", [june, june, june])
            var editionLists = AlbumTurnoverEngine.Snapshot()
            tracklist(&editionLists, "Record", ["Track 1", "Track 2", "Track 3"])
            let editionPlays = heard("Record", ["Track 1", "Track 2", "Track 3"], from: date(2019, 1, 1)) + heard("Record (25th Anniversary Edition)", ["Track 1"])
            let edition = worked(editionRows, editionPlays, editionLists)
            check("another edition’s plays don’t fill in a newly added one",
                  edition.by["Record (25th Anniversary Edition)"] == .cycles(completed: 0, rateDays: nil, heard: 1, total: 3), "\(edition.by)")
            let counts = NewLibraryListeningSummary(shelved.albums, listening: Dictionary(uniqueKeysWithValues: shelved.albums.compactMap { album in shelved.by[album.album].map { (album.id, $0) } }))
            check("the line above the list counts those heard through, partly and not at all", counts.completed == 1 && counts.partly == 1 && counts.unplayed == 1, "\(counts)")
            check("and the rows read plainly",
                  NewAlbumListening.cycles(completed: 0, rateDays: nil, heard: 2, total: 10).text == "2 of 10 tracks heard · no full cycle yet"
                  && NewAlbumListening.cycles(completed: 2, rateDays: 20, heard: 1, total: 3).text == "2 full cycles · once every 3 weeks · 1 of 3 this cycle")

            // MARK: What the two tools add
            check("a released date travels with each anniversary", found.first?.released == "2001-03-06")
            check("sorted by most played (as it arrives), by years (oldest first) and by day of the week",
                  ReleaseAnniversaryEngine.sorted(found, by: .plays).map(\.album) == ["Two Spellings", "Monday", "Today", "Sunday"]
                  && ReleaseAnniversaryEngine.sorted(found, by: .years).map(\.album) == ["Monday", "Two Spellings", "Today", "Sunday"]
                  && ReleaseAnniversaryEngine.sorted(found, by: .day).map(\.album) == ["Monday", "Today", "Two Spellings", "Sunday"])
            check("a lower minimum lets a barely played album in",
                  ReleaseAnniversaryEngine.compute(scrobbles: history, releaseDates: known, now: date(2026, 3, 4), calendar: calendar, minimumPlays: 1).map(\.album).contains("Barely"))
            let nextWeek = ReleaseAnniversaryEngine.compute(scrobbles: history, releaseDates: known, now: date(2026, 3, 11), calendar: calendar, today: date(2026, 3, 4))
            check("another week lists its own albums, and none is today’s", nextWeek.map(\.album) == ["Next Week"] && !nextWeek.contains(where: \.isToday), "\(nextWeek.map(\.album))")
            // March 2026: everything above dated in March of an earlier year, whichever week it fell in.
            let march = ReleaseAnniversaryEngine.compute(scrobbles: history, releaseDates: known, now: date(2026, 3, 4), calendar: calendar, span: .month)
            check("a month lists every album that came out in it, the weeks around this one included",
                  march.map(\.album) == ["Last Week", "Next Week", "Two Spellings", "Monday", "Today", "Sunday"], "\(march.map(\.album))")
            check("each on its day of that month, with only today’s marked",
                  march.map { calendar.component(.day, from: $0.day) } == [1, 9, 6, 2, 4, 8] && march.filter(\.isToday).map(\.album) == ["Today"])
            let february = ReleaseAnniversaryEngine.compute(scrobbles: plays("Leap", 3), releaseDates: leap, now: date(2027, 2, 1), calendar: calendar, span: .month)
            check("29 February is in February outside leap years too", february.map { calendar.component(.day, from: $0.day) } == [28])
            let pool = (0..<20).map { n in ReleaseAnniversary(artist: "Artist A", album: "Album \(n)", years: 1, day: date(2026, 3, 2), isToday: false, plays: 100 - n) }
            var drawn: Set<String> = []
            var orderKept = true, alwaysThree = true
            for _ in 0..<200 {
                let sample = ReleaseAnniversaryEngine.sample(pool)
                alwaysThree = alwaysThree && sample.count == 3 && Set(sample.map(\.album)).count == 3
                orderKept = orderKept && sample.map(\.plays) == sample.map(\.plays).sorted(by: >)
                drawn.formUnion(sample.map(\.album))
            }
            check("the card draws three different albums, still most played first", alwaysThree && orderKept)
            check("and over many draws all of this week’s turn up, not only the top three", drawn.count == pool.count, "\(drawn.count)")
            check("three or fewer are all shown", ReleaseAnniversaryEngine.sample(Array(pool.prefix(2))) == Array(pool.prefix(2)) && ReleaseAnniversaryEngine.sample([]).isEmpty)
            let older = try? JSONDecoder().decode(ReleaseAnniversariesView.Options.self, from: Data(#"{"minimumPlays":10,"sort":"years"}"#.utf8))
            check("choices saved before the month option keep their other settings and show the week", older == ReleaseAnniversariesView.Options(span: .week, minimumPlays: 10, sort: .years))
            let saved = ReleaseAnniversariesView.Options(span: .month, minimumPlays: 5, sort: .day)
            check("the month choice is saved and read back", (try? JSONDecoder().decode(ReleaseAnniversariesView.Options.self, from: JSONEncoder().encode(saved))) == saved)
            // Various-artists albums.
            func released(_ entries: [(String, String, String)]) -> ReleaseDateEngine.Snapshot {
                var snapshot = ReleaseDateEngine.Snapshot()
                for (artist, album, when) in entries {
                    snapshot.albumsByIdentityKey[TextNormalization.albumIdentityKey(artist: artist, album: album)] =
                        ReleaseDateEngine.Snapshot.AlbumInfo(artistKey: TextNormalization.artistIdentityKey(artist), override: nil, detected: when, resolved: true)
                }
                return snapshot
            }
            let soundtrack = plays("Soundtrack Songs", 1, artist: "Artist B") + plays("Soundtrack Songs", 2, artist: "Artist C") + plays("Soundtrack Songs", 1, artist: "Artist D")
                + plays("Soundtrack Songs", 5, artist: "Artist E")
            let hits = plays("Greatest Hits", 4, artist: "Artist F") + plays("Greatest Hits", 4, artist: "Artist G") + plays("Greatest Hits", 4, artist: "Artist H")
            let split = plays("Split Album", 4, artist: "Artist I") + plays("Split Album", 4, artist: "Artist J")
            let dated = released([
                ("Artist B", "Soundtrack Songs", "2025-03-02"), ("Artist C", "Soundtrack Songs", "2025-03-03"), ("Artist D", "Soundtrack Songs", "2025-03-03"),
                ("Artist E", "Soundtrack Songs", "1999-03-05"),
                ("Artist F", "Greatest Hits", "1990-03-02"), ("Artist G", "Greatest Hits", "2001-03-03"), ("Artist H", "Greatest Hits", "2010-03-04"),
                ("Artist I", "Split Album", "2000-03-05"), ("Artist J", "Split Album", "2000-03-05"),
            ])
            let various = ReleaseAnniversaryEngine.compute(scrobbles: soundtrack, releaseDates: dated, now: date(2026, 3, 4), calendar: calendar)
            let together = various.first { $0.artist == TextNormalization.variousArtistsLabel }
            check("a various-artists album is one entry with its artists’ plays added up, even when none of them has enough alone",
                  various.filter { $0.artist == TextNormalization.variousArtistsLabel }.count == 1 && together?.plays == 4, "\(various.map { ($0.artist, $0.plays) })")
            check("under the date most of its plays carry, with its picture from the artist played most",
                  together?.released == "2025-03-03" && together?.years == 1 && together?.pictureCredit == "Artist C", "\(String(describing: together))")
            check("an artist whose date is years away is not part of it",
                  various.contains { $0.artist == "Artist E" && $0.plays == 5 && $0.pictureCredit == nil } && various.count == 2)
            let sameName = ReleaseAnniversaryEngine.compute(scrobbles: hits, releaseDates: dated, now: date(2026, 3, 4), calendar: calendar)
            check("different albums that share a name stay apart", sameName.map(\.artist).sorted() == ["Artist F", "Artist G", "Artist H"], "\(sameName.map(\.artist))")
            let two = ReleaseAnniversaryEngine.compute(scrobbles: split, releaseDates: dated, now: date(2026, 3, 4), calendar: calendar)
            check("two artists with one album name and the very same date are one entry too", two.map(\.artist) == [TextNormalization.variousArtistsLabel] && two.map(\.plays) == [8], "\(two.map(\.artist))")
            let apart = ReleaseAnniversaryEngine.compute(
                scrobbles: split, releaseDates: released([("Artist I", "Split Album", "2000-03-05"), ("Artist J", "Split Album", "2000-03-06")]), now: date(2026, 3, 4), calendar: calendar
            )
            check("but two whose dates differ at all stay apart", apart.map(\.artist).sorted() == ["Artist I", "Artist J"])
            let credits = ReleaseAnniversaryEngine.compute(
                scrobbles: plays("Joint", 5, artist: "Artist K") + plays("Joint", 2, artist: "Artist K & Artist L"),
                releaseDates: released([("Artist K", "Joint", "2000-03-05"), ("Artist K & Artist L", "Joint", "2000-03-05")]), now: date(2026, 3, 4), calendar: calendar
            )
            check("featured credits on one album are filed under the main artist, not as Various Artists", credits.map(\.artist) == ["Artist K"] && credits.map(\.plays) == [7], "\(credits.map(\.artist))")
            check("a combined entry short of the minimum stays out",
                  !ReleaseAnniversaryEngine.compute(scrobbles: soundtrack, releaseDates: dated, now: date(2026, 3, 4), calendar: calendar, minimumPlays: 5).contains { $0.artist == TextNormalization.variousArtistsLabel })
            let rawPlays = soundtrack.map { (artist: $0.artistName, album: $0.albumName) }
            var counted: [String: (artist: String, album: String, plays: Int)] = [:]
            for play in rawPlays { counted[play.artist + play.album, default: (play.artist, play.album, 0)].plays += 1 }
            check("counting plays added up decides the same as counting them one by one",
                  TextNormalization.detectAlbumMerges(rawPlays) == TextNormalization.detectAlbumMerges(counted: Array(counted.values)))
            let any = NewInLibraryEngine.compute(rows: library, scrobbles: listened, now: date(2026, 6, 30), calendar: calendar, maximumPlays: NewInLibraryView.anyPlays)
            check("any number of plays lists every album added in the stretch",
                  Set(any.map(\.album)) == ["Twice", "Unplayed", "Played", "Mixed", "Named (Deluxe Edition)"] && NewInLibraryView.maximumPlaysChoices.contains(NewInLibraryView.anyPlays))
            let kept = NewInLibraryView.Options(days: 30, maximumPlays: NewInLibraryView.anyPlays, sort: .artist)
            check("and that choice is saved and read back", (try? JSONDecoder().decode(NewInLibraryView.Options.self, from: JSONEncoder().encode(kept))) == kept)
            func newer(days: Int = 90, plays: Int = 2) -> [NewLibraryAlbum] {
                NewInLibraryEngine.compute(rows: library, scrobbles: listened, now: date(2026, 6, 30), calendar: calendar, days: days, maximumPlays: plays)
            }
            check("never played means no plays at all", newer(plays: 0).map(\.album) == ["Unplayed"])
            check("allowing more plays and a longer stretch lets more albums in",
                  Set(newer(plays: 5).map(\.album)) == ["Twice", "Unplayed", "Played", "Mixed", "Named (Deluxe Edition)"] && newer(days: 365).map(\.album).contains("Old")
                  && newer(days: 12).map(\.album) == ["Twice"], "\(newer(plays: 5).map(\.album)) \(newer(days: 365).map(\.album)) \(newer(days: 12).map(\.album))")
            let named = newer(plays: 5).first { $0.album.hasPrefix("Named") }
            let mixed = newer(plays: 5).first { $0.album == "Mixed" }
            check("a played album carries the names it is scrobbled under, to open its page; a never played one carries none",
                  named?.played == NewLibraryAlbum.ScrobbledAlbum(artist: "Artist A", album: "Named")
                  && mixed?.played == NewLibraryAlbum.ScrobbledAlbum(artist: "Artist Y", album: "Mixed")
                  && newer(plays: 0).first?.played == nil, "\(String(describing: named?.played)) \(String(describing: mixed?.played))")
            check("sorted newest first (as it arrives), by artist, and least played first",
                  NewInLibraryEngine.sorted(fresh, by: .newest).map(\.album) == ["Twice", "Unplayed"] && NewInLibraryEngine.sorted(fresh, by: .artist).map(\.album) == ["Twice", "Unplayed"]
                  && NewInLibraryEngine.sorted(fresh, by: .plays).map(\.album) == ["Unplayed", "Twice"])
            check("both tools are on the Tools page under Discover, and start where their cards do",
                  [ToolDescriptor.Kind.releaseAnniversaries, .newInLibrary].allSatisfy { kind in ToolDescriptor.all.first { $0.id == kind }?.category == "Discover" }
                  && ReleaseAnniversariesView.Options().minimumPlays == ReleaseAnniversaryEngine.minimumPlays
                  && NewInLibraryView.Options().days == NewInLibraryEngine.days && NewInLibraryView.Options().maximumPlays == NewInLibraryEngine.maximumPlays
                  && ReleaseAnniversariesView.minimumPlaysChoices.contains(ReleaseAnniversaryEngine.minimumPlays)
                  && NewInLibraryView.dayChoices.contains(NewInLibraryEngine.days) && NewInLibraryView.maximumPlaysChoices.contains(NewInLibraryEngine.maximumPlays))

            // MARK: Card wording
            check("shares read as whole percentages, with a small part never shown as nothing",
                  OverviewShare.text(1, of: 3) == "33%" && OverviewShare.text(1, of: 1000) == "<1%" && OverviewShare.text(0, of: 10) == "0%" && OverviewShare.text(5, of: 0) == "0%" && OverviewShare.text(10, of: 10) == "100%")
            func map(total: Int, _ missing: [OriginMapResult.NotOnMap: Int]) -> OriginMapResult {
                OriginMapResult(metric: .plays, places: [], countries: [], total: total, mapped: 0, notOnMap: missing, pendingLength: 0)
            }
            check("Where Your Music Is From says why it has nothing: no plays, looking up switched off, or nothing known yet",
                  WhereFromCard.emptyMessage(nil).contains("No plays") && WhereFromCard.emptyMessage(map(total: 0, [:])).contains("No plays")
                  && WhereFromCard.emptyMessage(map(total: 5, [.lookupsOff: 5])).contains("switched off") && WhereFromCard.emptyMessage(map(total: 5, [.notLookedUp: 5])).contains("yet"))

            print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
#endif
