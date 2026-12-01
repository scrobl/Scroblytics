import Foundation

#if DEBUG
/// `SCROBLYTICS_OVERVIEWLAYOUT_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): the arrangement Overview can be given (order,
/// switches, what a saved one becomes in a later version, what has to be computed, saving and restoring it) and the cards added with it
/// (Release Anniversaries, New in Your Library). Made-up data; preferences are written only to a throwaway suite. Exits 0 on success.
enum OverviewLayoutChecks {
    @MainActor
    static func runHeadlessIfRequested() {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_OVERVIEWLAYOUT_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            typealias Item = OverviewLayout.Item
            func ids(_ items: [Item]) -> [String] { items.map(\.id) }

            // MARK: The standard page
            let standard = OverviewLayout.standard
            check("the standard page is the sections as Overview has always had them, all on",
                  standard.shownSections == [.almostThere, .totals, .topPicks, .rhythm, .cards, .goals, .recent], "\(standard.shownSections)")
            check("the standard cards are the nine Overview has always had, in their order",
                  standard.shownCards == [.onThisDay, .milestones, .albumTurnovers, .recentMostOften, .climbing, .fadingFavorites, .similarSounds, .longTail, .topTags], "\(standard.shownCards)")
            check("the four new cards are offered, switched off, after them",
                  ids(standard.cards.filter { !$0.shown }) == ["whereFrom", "passport", "releaseAnniversaries", "newInLibrary"] && standard.cards.count == 13)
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
            let listened = plays("Played", 3) + plays("Twice", 2) + plays("Mixed", 3, artist: "Artist Y") + plays("Named", 3) + plays("Unplayed", 8, artist: "Artist Other")
            let fresh = NewInLibraryEngine.compute(rows: library, scrobbles: listened, now: date(2026, 6, 30), calendar: calendar)
            check("albums added in the last 90 days and played twice at most, newest first", fresh.map(\.album) == ["Twice", "Unplayed"], "\(fresh.map(\.album))")
            check("each with its song count, its plays and the day its first song arrived",
                  fresh.map(\.plays) == [2, 0] && fresh.map(\.songs) == [3, 3] && fresh.map(\.added) == [later, june], "\(fresh.map { ($0.plays, $0.songs) })")
            check("an album added long ago that gained songs, a single, an undated one and songs with no album stay out",
                  !fresh.contains { ["Grown", "Single", "Undated", "", "Old"].contains($0.album) })
            check("plays under any of an album's artists count, and so do plays of the plain edition", !fresh.contains { $0.album == "Mixed" || $0.album.hasPrefix("Named") })
            check("an empty library gives nothing", NewInLibraryEngine.compute(rows: [], scrobbles: listened, now: date(2026, 6, 30), calendar: calendar).isEmpty)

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
