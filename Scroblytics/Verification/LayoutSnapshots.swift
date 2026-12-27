import AppKit
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_LAYOUT_SNAPSHOT=<folder>` (with `SCROBLYTICS_STORE_PATH` on a scratch path): renders a screen's controls offscreen at
/// several window widths into PNG files, so a responsive layout can be looked at without driving the app. Nothing is shown on
/// screen and nothing is read from or written to the real data.
/// The selected tab of the Overview header harness (`LayoutSnapshots.snapshotOverviewHeader`).
@MainActor @Observable private final class OverviewHeaderHarnessState { var tab = 0 }

enum LayoutSnapshots {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_CALENDAR"] {
            snapshotCalendar(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_SEARCH"] {
            snapshotSearch(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_CUSTOMICONS"] {
            snapshotCustomIcons(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_COMBINED"] {
            snapshotCombinedAlbums(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_UNMATCHED"] {
            snapshotUnmatchedTracks(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_NAMECORRECTIONSTOOL"] {
            snapshotNameCorrectionsTool(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_NAMECORRECTION"] {
            snapshotNameCorrection(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_TIMELINEHEADER"] {
            snapshotTimelineHeader(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_OVERVIEWHEADER"] {
            snapshotOverviewHeader(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_KEYMODE"] {
            snapshotKeyMode(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_ASKENGINE"] {
            snapshotAskEngine(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_RELEASEYEAR"] {
            snapshotReleaseYearRows(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_DATEOPS"] {
            snapshotDateOperators(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_PLAYLIST"] {
            snapshotPlaylistDialog(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_MUSICDETAILS"] {
            snapshotMusicDetails(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_TOOLCONTROLS"] {
            snapshotToolControls(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_OVERVIEWCARDS"] {
            snapshotOverviewCards(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_MENUBADGE"] {
            snapshotMenuBadge(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_DUPLICATES"] {
            snapshotDuplicateScrobbles(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_SCROBBLERWATCH"] {
            snapshotScrobblerWatch(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_BACKUP"] {
            snapshotBackup(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_UPDATES"] {
            snapshotUpdates(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_GOALS"] {
            snapshotGoals(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_NEWMUSIC"] {
            snapshotNewMusicTable(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_RABBITHOLE"] {
            snapshotRabbitHole(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_DIAGNOSTICS"] {
            snapshotDiagnostics(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_ALMOST"] {
            snapshotAlmostThere(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_EDITION"] {
            snapshotEditionSheet(into: folder, container: container)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_KEYCHAIN"] {
            snapshotKeychain(into: folder)
            return
        }
        if let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT_PRIVACY"] {
            snapshotPrivacy(into: folder)
            return
        }
        guard let folder = ProcessInfo.processInfo.environment["SCROBLYTICS_LAYOUT_SNAPSHOT"] else { return }
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for width in [1600, 1300, 1150, 1000, 860, 700, 520] as [CGFloat] {
                let view = NavigationStack {
                    LovedStatusAuditView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools))
                }
                .environment(LovedTracksStore())
                .modelContainer(container)
                .environment(\.colorScheme, .dark)
                // Real AppKit controls (segmented pickers, scroll views) only draw inside a window, so the view is hosted in an
                // off-screen one and its contents are copied out.
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 300))
                for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: folder).appending(path: "audit-\(Int(width)).png"))
                    }
                }
            }
            // Rows with the new controls: an uncertain pair (same / different), a favorite that isn't in the library (remove), and
            // one that is both uncertain and a leftover, at narrower widths too.
            @MainActor func rowsView() -> some View {
                let ghost = AppleFavoriteNotInLibrary(origin: .leftover, databaseID: 1, name: "Sunhouse", artist: "Artist A")
                let catalogue = AppleFavoriteNotInLibrary(origin: .catalogue, databaseID: 2, name: "Streamed Song With A Rather Long Title", artist: "Artist B & Artist C")
                return VStack(alignment: .leading, spacing: 1) {
                    AuditRow(
                        row: LovedAuditRow(id: "1", artist: "Artist A", track: "Sunhouse", album: nil, lastfm: .loved, appleMusic: .loved,
                                           uncertainty: LovedAuditUncertainty(side: .appleMusic, artist: "Artist A", track: "Sun House"), lastfmHasScrobbles: false),
                        onDecide: { _ in }, onRemoveFromFavorites: nil, onOpen: {})
                    AuditRow(
                        row: LovedAuditRow(id: "2", artist: "Artist B & Artist C", track: "Streamed Song With A Rather Long Title", album: nil, lastfm: .notPresent, appleMusic: .loved,
                                           uncertainty: nil, appleNotInLibrary: catalogue),
                        onDecide: { _ in }, onRemoveFromFavorites: {}, onOpen: {})
                    AuditRow(
                        row: LovedAuditRow(id: "3", artist: "Artist A", track: "Sunhouse", album: nil, lastfm: .notPresent, appleMusic: .loved,
                                           uncertainty: LovedAuditUncertainty(side: .lastfm, artist: "Artist A", track: "Sun House (Live)"), appleNotInLibrary: ghost),
                        onDecide: { _ in }, onRemoveFromFavorites: {}, onOpen: {})
                }
                .padding(.horizontal, 10)
                .background(Color(white: 0.16))
            }
            for width in [1300, 900, 640, 440] as [CGFloat] {
                let host = NSHostingView(rootView: rowsView().environment(\.colorScheme, .dark).frame(width: width))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 800))
                for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: folder).appending(path: "rows-\(Int(width)).png"))
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_UPDATES=<folder>`: the "update available" strip at several widths and the Settings › Updates section.
    @MainActor
    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_RELEASEYEAR=<folder>`: the Release Year Audit's rows (a year apart, a reissue date, your own date,
    /// a compilation, a long name) at three widths, light and dark.
    private static func snapshotReleaseYearRows(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func album(_ artist: String, _ title: String, _ date: String, _ origin: AlbumDateOrigin, detected: String? = nil) -> AuditAlbum {
                AuditAlbum(title: title, artist: artist, artistKey: artist.lowercased(), normalizedTitle: title.lowercased(), date: date, origin: origin, detected: detected ?? (origin == .manual ? nil : date), plays: 40 + title.count * 123)
            }
            func row(_ a: AuditAlbum, music: Int, tracks: Int, span: (Int, Int)? = nil, category: ReleaseYearAudit.Category, differences: [ReleaseYearAudit.TrackDifference] = []) -> ReleaseYearAudit.AlbumRow {
                ReleaseYearAudit.AlbumRow(
                    musicArtist: a.artist, musicAlbum: a.title, trackCount: tracks, scroblytics: a, musicYear: music,
                    musicEarliest: span?.0 ?? music, musicLatest: span?.1 ?? music, musicDistinctYears: span == nil ? 1 : 4,
                    category: category, matchedBy: .albumArtist, trackDifferences: differences
                )
            }
            func difference(_ name: String, music: Int, shown: Int, own: Bool = false) -> ReleaseYearAudit.TrackDifference {
                ReleaseYearAudit.TrackDifference(name: name, artist: "Artist D", musicYear: music, scroblyticsYear: shown, ownDate: own)
            }
            let hits = [difference("Opening Song", music: 1965, shown: 1972), difference("A Track With A Rather Long Title That Needs Room", music: 1966, shown: 1972), difference("Closing Time", music: 1970, shown: 1972), difference("Chosen By Hand", music: 1968, shown: 1999, own: true)]
            let rows = [
                row(album("Artist A", "Back In Black Sabbath Sessions", "2007-04-30", .musicBrainz), music: 2006, tracks: 12, category: .offByOne,
                    differences: (1...12).map { difference("Track \($0)", music: 2006, shown: 2007) }),
                row(album("Artist B", "A Reissue Whose Date Was Detected As The Reissue Not The Original Album", "2021-01-01", .detectedUnrecorded), music: 1971, tracks: 10, category: .differs),
                row(album("Artist C", "Chosen By Hand", "1986", .manual, detected: "1987-03-02"), music: 1987, tracks: 9, category: .offByOne),
                row(album("Artist D", "Greatest Hits", "1972", .musicBrainzInferred), music: 1965, tracks: 18, span: (1965, 1970), category: .differs, differences: hits),
                row(album("Artist F", "Rarities Collected", "1999", .musicBrainz), music: 1999, tracks: 15, span: (1993, 2007), category: .same, differences: [difference("Early One", music: 1993, shown: 1999), difference("Late One", music: 2007, shown: 1999)]),
                row(album("Artist G", "Phases", "2017-11-10", .detectedUnrecorded), music: 2017, tracks: 12, span: (2013, 2017), category: .same, differences: [difference("An Earlier Song", music: 2013, shown: 2017)]),
                row(album("Artist E", "Deezer Said So", "2010-06-01", .deezer), music: 2009, tracks: 11, category: .offByOne),
            ]
            for scheme in ["dark", "light"] {
                for width: CGFloat in [1400, 1200, 700, 440] {
                    let list = VStack(alignment: .leading, spacing: 1) {
                        if width >= ReleaseYearAuditRowView.wideMinimumWidth { ReleaseYearAuditHeaderView() }
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in ReleaseYearAuditRowView(row: row, isWide: width >= ReleaseYearAuditRowView.wideMinimumWidth, initiallyOpen: row.musicVaries && !row.trackDifferences.isEmpty) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    let host = NSHostingView(rootView: list.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "releaseyear-\(Int(width))-\(scheme).png"))
                    }
                }
            }
            print("RELEASEYEAR snapshots written to \(folder)")
            exit(0)
        }
    }

    @MainActor
    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_DATEOPS=<folder>`: Query's condition rows for the date operators (in the last, not in the last, day of
    /// week) at a narrow and a wide width, light and dark.
    private static func snapshotDateOperators(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let conditions: [QueryCondition] = [
                QueryCondition("releaseDate", .inLast, [.number(365), .text("days")]),
                QueryCondition("releaseDate", .notInLast, [.number(6), .text("months")]),
                QueryCondition("releaseDate", .weekdayIs, [.text("Friday")]),
                QueryCondition("releaseDate", .weekdayIsNot, [.text("Saturday"), .text("Sunday")]),
                QueryCondition("releaseDate", .notOn, [.date(Date())]),
                QueryCondition("lastPlayed", .inLast, [.number(1), .text("weeks")]),
            ]
            for scheme in ["dark", "light"] {
                for width: CGFloat in [340, 560] {
                    let rows = VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(conditions.enumerated()), id: \.offset) { _, condition in
                            QueryConditionRow(condition: .constant(condition), registry: .standard, target: .track, onRemove: {})
                        }
                    }.padding(16)
                    let host = NSHostingView(rootView: rows.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "dateops-\(Int(width))-\(scheme).png"))
                    }
                }
            }
            print("DATEOPS snapshots written to \(folder)")
            exit(0)
        }
    }

    @MainActor
    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_PLAYLIST=<folder>`: the playlist dialog with and without the keep-updated switch, and the result sheet for an
    /// automatic playlist with some tracks not found, light and dark.
    /// Search with made-up plays: every kind with "Show all" links, one kind, a type-limited picker, and a narrow window.
    /// Timeline's calendar at three widths, light and dark. On an empty scratch store it first adds made-up plays (two months, busier on
    /// weekends, one album played whole); on a store copy it shows the real library. `SCROBLYTICS_SNAPSHOT_CALENDAR_MONTH=YYYY-MM` picks
    /// the month (default: the latest with plays).
    private static func snapshotCalendar(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let context = ModelContext(container)
            let calendar = AppCalendars.listening
            if ((try? context.fetchCount(FetchDescriptor<Scrobble>())) ?? 0) == 0 {
                let start = calendar.date(byAdding: .month, value: -1, to: CalendarGridLayout.monthStart(Date(), calendar: calendar))!
                var day = start
                var n = 0
                while day < calendar.startOfDay(for: Date()) {
                    let weekend = calendar.isDateInWeekend(day)
                    for i in 0..<(n % 5 == 3 ? 0 : (weekend ? 30 : 6 + n % 9)) {
                        let artist = ["Artist A", "Artist B", "Artist C with a Long Name"][(n + i / 8) % 3]
                        context.insert(Scrobble(artistName: artist, albumName: "Album \(artist.suffix(1))", trackName: "Song \(i % 10)", imageURL: nil,
                                                playedAt: calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day)!.addingTimeInterval(Double(i) * 200), lastConfirmedAt: start))
                    }
                    n += 1
                    day = calendar.date(byAdding: .day, value: 1, to: day)!
                }
                try? context.save()
                await ScrobbleHistoryCache.shared.invalidate()
            }
            let model = TimelineCalendarModel()
            if let wanted = ProcessInfo.processInfo.environment["SCROBLYTICS_SNAPSHOT_CALENDAR_MONTH"], wanted.count == 7,
               let year = Int(wanted.prefix(4)), let month = Int(wanted.suffix(2)) {
                model.displayedMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1))
            }
            // Every day style; `SCROBLYTICS_SNAPSHOT_CALENDAR_TIME=1` shows time listened instead of plays.
            let metric: TopChartsMetric = ProcessInfo.processInfo.environment["SCROBLYTICS_SNAPSHOT_CALENDAR_TIME"] != nil ? .timeListened : .scrobbles
            await model.reload(container: container, context: context, metric: metric)
            if let marked = model.month?.days.max(by: { ($0.highlights.count, $0.plays) < ($1.highlights.count, $1.plays) }) { model.selectedDay = marked.dayStart }
            // A chosen day (YYYY-MM-DD) in the month shown, for one with weather or a trip.
            if let wanted = ProcessInfo.processInfo.environment["SCROBLYTICS_SNAPSHOT_CALENDAR_DAY"] {
                let parts = wanted.split(separator: "-").compactMap { Int($0) }
                if parts.count == 3, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) { model.selectedDay = day }
            }
            // The last one shows the hover card, at the right edge, the left edge and the middle of the grid.
            for (style, card) in CalendarDayStyle.allCases.map({ ($0, false) }) + [(CalendarDayStyle.smallCover, true)] {
                for scheme in ["dark", "light"] {
                    for width in [1400, 900, 520] as [CGFloat] {
                        let height: CGFloat = width < 600 ? 1500 : (width < 1000 ? 1350 : 1900)
                        let view = NavigationStack {
                            ScrollView { TimelineCalendarSection(model: model, chosenMetric: metric, width: width - 48, openQuery: { _, _ in }, styleOverride: style,
                                                                       hoverOverride: card ? (width == 900 ? model.selectedDay : model.month?.days.first { calendar.component(.weekday, from: $0.dayStart) == (width == 1400 ? 7 : 4) }?.dayStart) : nil).padding(24) }
                        }
                            .environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(LibraryGapBadgeStore())
                            .environment(PopularityStore()).environment(CustomIconStore()).environment(ArtistMapRouter())
                            .frame(width: width, height: height)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                            .modelContainer(container)
                        let host = NSHostingView(rootView: view)
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                        window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                        window.contentView = host
                        for _ in 0..<15 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "calendar-\(style.rawValue)\(card ? "-card" : "")-\(Int(width))-\(scheme).png"))
                        }
                    }
                }
            }
            // Timeline's header toggles side by side, to check they sit at one height with room around their labels.
            for scheme in ["dark", "light"] {
                let view = HStack {
                    TimelinePresentationToggle(selection: .constant(.calendar)).fixedSize()
                    ChartMetricToggle(metric: .constant(.scrobbles), roomy: true).frame(maxWidth: 380)
                }
                    .padding(20).frame(width: 700)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 700, height: 80)
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "calendar-toggles-\(scheme).png"))
                }
            }
            // The selected day's Share card, with the weather turned on, in two sizes.
            if let selected = model.selectedDay, let day = model.month?.days.first(where: { $0.dayStart == selected }) {
                let card = ShareCards.calendarDay(day, context: model.selectedContext, unit: model.weather.unit, metric: .scrobbles)
                for size in [ShareSize.square, .portrait, .wide] {
                    var options = card.defaultOptions
                    options.size = size
                    options.showWeather = true
                    let images = await ShareArtwork.load(ShareRenderer.imageURLs(card: card, options: options))
                    try? ShareRenderer.png(card: card, options: options, identity: ShareIdentity(name: nil, showsFooter: false), images: images, scale: 0.5)?
                        .write(to: URL(fileURLWithPath: folder).appending(path: "calendar-share-\(size.rawValue).png"))
                }
            }
            print("CALENDAR snapshots written")
            exit(0)
        }
    }

    private static func snapshotSearch(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let context = ModelContext(container)
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            var n = 0
            func play(_ artist: String, _ album: String, _ track: String, _ times: Int) {
                for _ in 0..<times {
                    n += 1
                    context.insert(Scrobble(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(Double(n) * 600), lastConfirmedAt: start))
                }
            }
            for i in 1...24 { play(i % 3 == 0 ? "Artist B" : "Artist A", "Album \(i % 4 + 1)", "Night Song \(i)", 25 - i) }
            play("Night Artist", "Night Album", "Morning", 4)
            play("Artist C", "Nights Out", "Day", 2)
            try? context.save()
            await ScrobbleHistoryCache.shared.invalidate()
            @MainActor func render(_ view: some View, width: CGFloat, height: CGFloat, scheme: String, name: String) async {
                let host = NSHostingView(rootView: view
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(LibraryGapBadgeStore())
                    .environment(PopularityStore()).environment(CustomIconStore()).environment(ArtistMapRouter())
                    .modelContainer(container)
                    .frame(width: width, height: height).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                window.contentView = host
                for _ in 0..<12 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme).png"))
                }
            }
            for scheme in ["dark", "light"] {
                await render(GlobalSearchOverlay(isPresented: .constant(true), onSelect: { _ in }, debugStart: ("night", nil)), width: 760, height: 720, scheme: scheme, name: "all")
                await render(GlobalSearchOverlay(isPresented: .constant(true), onSelect: { _ in }, debugStart: ("night", .track)), width: 760, height: 720, scheme: scheme, name: "tracks")
                await render(GlobalSearchOverlay(isPresented: .constant(true), onSelect: { _ in }, debugStart: ("", nil)), width: 760, height: 300, scheme: scheme, name: "empty")
                await render(GlobalSearchOverlay(isPresented: .constant(true), onSelect: { _ in }, allowedKinds: [.track], debugStart: ("night", nil)), width: 760, height: 720, scheme: scheme, name: "tracks-only-picker")
                await render(GlobalSearchOverlay(isPresented: .constant(true), onSelect: { _ in }, debugStart: ("night", nil)), width: 420, height: 600, scheme: scheme, name: "narrow")
            }
            print("SEARCH snapshots written")
            exit(0)
        }
    }

    private static func snapshotPlaylistDialog(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme).png"))
                }
            }
            let missing = ["Artist A – Song 9", "Artist B – A song with a much longer title that has to be cut off somewhere"]
            for scheme in ["dark", "light"] {
                await render(AppleMusicPlaylistNameSheet(playlistName: .constant("Top Tracks (2026)"), keepUpdated: .constant(false), canKeepUpdated: true, isWorking: false, onCancel: {}, onExport: {}), width: 440, scheme: scheme, name: "name-off")
                await render(AppleMusicPlaylistNameSheet(playlistName: .constant("Top Tracks (2026)"), keepUpdated: .constant(true), canKeepUpdated: true, isWorking: false, onCancel: {}, onExport: {}), width: 440, scheme: scheme, name: "name-on")
                await render(AppleMusicPlaylistNameSheet(playlistName: .constant("Flagged Tracks"), keepUpdated: .constant(false), canKeepUpdated: false, isWorking: false, onCancel: {}, onExport: {}), width: 440, scheme: scheme, name: "name-plain")
                await render(AppleMusicPlaylistResultSheet(playlistName: "Top Tracks (2026)", result: .init(added: 98, notFound: missing), isAutomatic: true, onCopyMissing: {}, onDismiss: {}), width: 620, scheme: scheme, name: "result-automatic")
                let status = BackgroundWorkStore()
                status.report(.playlists, remaining: 2, total: 3)
                await render(BackgroundWorkStrip(store: status), width: 700, scheme: scheme, name: "status-playlists")
                status.report(.artwork, remaining: 40, total: 100)
                await render(BackgroundWorkStrip(store: status), width: 700, scheme: scheme, name: "status-mixed")
                // The tool's rows in the states a person meets
                func row(_ name: String, _ summary: String, _ outcome: AutoPlaylistOutcome?, enabled: Bool = true, kind: String = "topCharts") -> AutoPlaylist {
                    let list = AutoPlaylist(name: name, playlistPersistentID: "PID", recipeKind: kind, recipeData: Data(), sourceSummary: summary, isEnabled: enabled)
                    if let outcome { list.record(outcome, at: Date().addingTimeInterval(-5_400)) }
                    return list
                }
                let updated = AutoPlaylistOutcome(status: .updated, playlistID: "PID", trackCount: 98, added: 4, removed: 4, missing: 2, missingSample: missing, droppedRepeats: 0)
                let rows: [(String, AutoPlaylist)] = [
                    ("updated", row("Top Tracks · 2026", "Top tracks · 2026 · by plays · 100 rows", updated)),
                    ("music-closed", row("Query Results (Oct 31, 2026)", "Query · Loved tracks · played in the last 90 days, a very long description that has to wrap onto a second line somewhere", AutoPlaylistOutcome(status: .musicNotRunning, playlistID: "PID"))),
                    ("missing", row("Last 30 Days", "Top tracks · Last 30 days · by time listened · 50 rows", AutoPlaylistOutcome(status: .playlistMissing, playlistID: "PID"))),
                    ("off", row("Old favourites", "Saved query · Old favourites", AutoPlaylistOutcome(status: .upToDate, playlistID: "PID", trackCount: 40), enabled: false)),
                    ("query-missing", row("Loved, not lately", "Query · Loved tracks · not played in the last year", AutoPlaylistOutcome(status: .playlistMissing, playlistID: "PID"), kind: "query")),
                ]
                // Rows that follow a query also offer View Query.
                let followsQuery: Set<String> = ["music-closed", "off", "query-missing"]
                // One row for each kind of source
                let kindRows = VStack(spacing: 10) {
                    ForEach(Array(AutoPlaylistSourceStyle.allKinds.enumerated()), id: \.offset) { index, kind in
                        AutoPlaylistRow(
                            list: row("Playlist \(index + 1)", "Summary of what this playlist is made from, \(kind)", index == 3 ? AutoPlaylistOutcome(status: .playlistMissing, playlistID: "PID") : updated, kind: kind),
                            isRefreshing: false, onRefresh: {}, onShow: {}, onMakeAgain: {}, onStop: {}, onToggle: {}
                        )
                    }
                }.padding(16)
                await render(kindRows, width: 700, scheme: scheme, name: "rows-kinds")
                for (key, list) in rows {
                    for width in [700, 460] as [CGFloat] {
                        await render(AutoPlaylistRow(list: list, isRefreshing: false, onRefresh: {}, onShow: {}, onMakeAgain: {}, onStop: {}, onToggle: {}, onViewQuery: followsQuery.contains(key) ? {} : nil).padding(16), width: width, scheme: scheme, name: "row-\(key)-\(Int(width))")
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_BACKUP=<folder>`: the backup reminder strip (the three things it can say) at three widths, and the
    /// Settings › Backup section with automatic backup off and on (with an error), light and dark. Made-up dates, no real preferences.
    private static func snapshotBackup(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            func suite() -> UserDefaults {
                let name = "scroblytics.snapshot.backup.\(UUID().uuidString)"
                let defaults = UserDefaults(suiteName: name)!
                defaults.removePersistentDomain(forName: name)
                return defaults
            }
            let off = BackupScheduler(defaults: suite())
            let onDefaults = suite()
            onDefaults.set(true, forKey: BackupPreferences.Key.automaticOn)
            onDefaults.set("/Volumes/External Drive/Scroblytics Backups", forKey: BackupPreferences.Key.automaticFolder)
            onDefaults.set("the backup folder can’t be found. Choose it again in Settings.", forKey: BackupPreferences.Key.automaticError)
            onDefaults.set(Date().addingTimeInterval(-9 * 86_400), forKey: BackupPreferences.Key.lastAt)
            onDefaults.set("automatic", forKey: BackupPreferences.Key.lastKind)
            let on = BackupScheduler(defaults: onDefaults)
            let container = try? ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            for scheme in ["dark", "light"] {
                for width in [900, 560, 380] as [CGFloat] {
                    for (key, reminder) in [("never", BackupReminder.neverBackedUp), ("stale", .stale(days: 41)), ("failed", .automaticFailed(reason: "the backup folder can’t be found. Choose it again in Settings."))] {
                        await render(BackupReminderLine(reminder: reminder, onBackUp: {}, onLater: {}, onTurnOff: {}), width: width, scheme: scheme, name: "strip-\(key)")
                    }
                }
                if let container {
                    await render(Form { BackupSettingsSection(scheduler: off) }.formStyle(.grouped).modelContainer(container), width: 560, scheme: scheme, name: "settings-off")
                    await render(Form { BackupSettingsSection(scheduler: on) }.formStyle(.grouped).modelContainer(container), width: 560, scheme: scheme, name: "settings-on")
                }
            }
            exit(0)
        }
    }

    private static func snapshotUpdates(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let release = ReleaseInfo(version: AppVersion("0.9.1")!, tag: "v0.9.1", pageURL: URL(string: "https://github.com/scrobl/Scroblytics/releases/tag/v0.9.1")!, isPrerelease: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            for scheme in ["dark", "light"] {
                for width in [900, 560, 380] as [CGFloat] {
                    await render(UpdateStripLine(current: AppVersion("0.9.0")!, release: release, onView: {}, onSkip: {}, onDismiss: {}), width: width, scheme: scheme, name: "strip")
                }
                await render(Form { UpdateSettingsSection() }.formStyle(.grouped), width: 560, scheme: scheme, name: "settings")
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_MUSICDETAILS=<folder>`: the Added to Music and Genre tiles beside the page's other tiles (in the three states they can
    /// be in), the Settings › Sync "Apple Music library details" section off and on, and the sheet of songs that couldn't be matched, light and dark.
    @MainActor
    private static func snapshotMusicDetails(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            let base: [DetailFact] = [
                DetailFact(id: "released", label: "Released", value: .text("Mar 14, 1994"), systemImage: "calendar"),
                DetailFact(id: "length", label: "Length", value: .text("3:42"), systemImage: "clock"),
                DetailFact(id: "tempo", label: "Tempo", value: .text("118 BPM"), detail: "4/4 · Cm", mayHaveDetail: true, systemImage: "metronome", help: "From Apple Music"),
            ]
            let inLibrary = AppleMusicDetailsInfo(added: Date(timeIntervalSince1970: 1_700_000_000), genre: "Alternative", inLibrary: true, matchedTitle: nil)
            let viaSpelling = AppleMusicDetailsInfo(added: Date(timeIntervalSince1970: 1_600_000_000), genre: "Indie Rock", inLibrary: true, matchedTitle: "Song")
            let notThere = AppleMusicDetailsInfo(added: nil, genre: nil, inLibrary: false, matchedTitle: nil)
            let suite = UserDefaults(suiteName: "apple-music-details-snapshot")!
            suite.removePersistentDomain(forName: "apple-music-details-snapshot")
            let off = AppleMusicDetailsStore(defaults: suite)
            try? AppleMusicDetailsStorage.save(AppleMusicDetailsFile(readAt: Date().addingTimeInterval(-600), rows: [
                AppleMusicDetailRow(artist: "A", title: "S", album: "Al", albumArtist: "", genre: "Rock", bpm: 100, dateAdded: Date()),
            ]))
            suite.set(true, forKey: AppleMusicDetailsStore.enabledKey)
            let on = AppleMusicDetailsStore(defaults: suite)
            let songs = [
                AppleMusicDetailsIndex.Unmatched(artist: "Artist A", track: "Song (feat. Z)", plays: 42, candidates: ["Artist A — Song (feat. X)", "Artist A — Song (feat. Y)"]),
                AppleMusicDetailsIndex.Unmatched(artist: "Artist B", track: "Other Song (Remastered)", plays: 7, candidates: ["Artist B — Other Song", "Artist B — Other Song (Live)", "Artist B — Other Song (Demo)"]),
            ]
            for scheme in ["dark", "light"] {
                for width in [900, 520, 380] as [CGFloat] {
                    await render(VStack(alignment: .leading, spacing: 12) {
                        DetailFactGrid(facts: base + AppleMusicDetailsLookup.facts(inLibrary, entity: "song"), reservesDetailLine: true)
                        DetailFactGrid(facts: base + AppleMusicDetailsLookup.facts(viaSpelling, entity: "song"), reservesDetailLine: true)
                        DetailFactGrid(facts: base + AppleMusicDetailsLookup.facts(notThere, entity: "song"), reservesDetailLine: true)
                    }.padding(16), width: width, scheme: scheme, name: "tiles")
                }
                await render(Form { AppleMusicDetailsSettingsSection(store: off) }.formStyle(.grouped), width: 560, scheme: scheme, name: "settings-off")
                await render(Form { AppleMusicDetailsSettingsSection(store: on) }.formStyle(.grouped), width: 560, scheme: scheme, name: "settings-on")
                await render(AppleMusicUnmatchedSheet(songs: songs), width: 560, scheme: scheme, name: "unmatched")
            }
            AppleMusicDetailsStorage.delete()
            suite.removePersistentDomain(forName: "apple-music-details-snapshot")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_TOOLCONTROLS=<folder>`: a tool's header controls (the Unscrobbled Plays set: a segmented switch, three
    /// pickers, two checkboxes and the buttons) in `PageSettingsHeader` at several widths, to see them use the width and wrap as it shrinks.
    @MainActor
    private static func snapshotToolControls(into folder: String) {
        struct Sample: View {
            @State private var group = 0
            @State private var show = 0
            @State private var played = 4
            @State private var sort = 0
            @State private var variants = false
            @State private var warn = true
            @State private var search = ""
            var body: some View {
                PageSettingsHeader("Unscrobbled Plays") {
                    ToolControlsFlow {
                        // The Loved Audit / Release Year Audit filter: a wide segmented switch while it fits, a menu when it doesn't.
                        ViewThatFits(in: .horizontal) {
                            Picker("Filter", selection: $show) { ForEach(["All", "1–2 years", "3+ years", "Your own dates", "Mixed years"].indices, id: \.self) { Text(["All", "1–2 years", "3+ years", "Your own dates", "Mixed years"][$0]).tag($0) } }
                                .pickerStyle(.segmented).labelsHidden().fixedSize()
                            Picker("Filter", selection: $show) { ForEach(["All", "1–2 years", "3+ years", "Your own dates", "Mixed years"].indices, id: \.self) { Text(["All", "1–2 years", "3+ years", "Your own dates", "Mixed years"][$0]).tag($0) } }
                                .pickerStyle(.menu)
                        }
                        Picker("Group", selection: $group) { Text("Not scrobbled").tag(0); Text("Time differs").tag(1) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        Picker("Show", selection: $show) { Text("All").tag(0); Text("Never scrobbled").tag(1); Text("Played after its last scrobble").tag(2) }.fixedSize()
                        Picker("Played", selection: $played) { Text("Any time").tag(0); Text("Last 14 days").tag(4) }.fixedSize()
                        Picker("Sort", selection: $sort) { Text("Last played in Music").tag(0); Text("Largest gap").tag(1) }.fixedSize()
                        Toggle("Match spelling variants", isOn: $variants).toggleStyle(.checkbox)
                        Toggle("Warn me if scrobbling stops", isOn: $warn).toggleStyle(.checkbox)
                        TextField("Filter flagged tracks…", text: $search).textFieldStyle(.roundedBorder).frame(minWidth: 190)
                        Text("Climbing metrics update in steps — comparing to 30 days ago, so a long sentence like this one has to wrap in a narrow window.")
                            .font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button {} label: { Label("Scrobble 12…", systemImage: "arrow.up.circle") }
                            Button {} label: { Label("Read Music again", systemImage: "arrow.clockwise") }
                        }
                        .toolControlsTrailing()
                    }
                }
                .padding(16)
            }
        }
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for scheme in ["dark", "light"] {
                for width in [1000, 760, 520, 380] as [CGFloat] {
                    let host = NSHostingView(rootView: Sample().frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: 200))
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "controls-\(scheme)-\(Int(width)).png"))
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_SCROBBLERWATCH=<folder>`: the scrobbling warning strip at several widths (five songs, some still
    /// scrobblable; one song; none scrobblable) and the Settings › Sync "Scrobbling check" section off and on, light and dark. The
    /// section uses a private preferences suite, so the real settings are not touched.
    @MainActor
    private static func snapshotScrobblerWatch(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            let suite = UserDefaults(suiteName: "scrobbler-watch-snapshot")!
            suite.removePersistentDomain(forName: "scrobbler-watch-snapshot")
            let off = ScrobblerWatchStore(defaults: suite)
            let on = ScrobblerWatchStore(defaults: suite)
            on.setEnabled(true)
            let since = Date().addingTimeInterval(-2 * 86_400)
            for scheme in ["dark", "light"] {
                for width in [900, 560, 380] as [CGFloat] {
                    await render(ScrobblerWatchStripContent(count: 5, since: since, scrobblable: 5, onReview: {}, onDismiss: {}, onTurnOff: {}), width: width, scheme: scheme, name: "strip-all")
                    await render(ScrobblerWatchStripContent(count: 5, since: since, scrobblable: 2, onReview: {}, onDismiss: {}, onTurnOff: {}), width: width, scheme: scheme, name: "strip-some")
                    await render(ScrobblerWatchStripContent(count: 1, since: since, scrobblable: 0, onReview: {}, onDismiss: {}, onTurnOff: {}), width: width, scheme: scheme, name: "strip-none")
                }
                await render(Form { ScrobblerWatchSettingsSection(store: off) }.formStyle(.grouped), width: 560, scheme: scheme, name: "settings-off")
                await render(Form { ScrobblerWatchSettingsSection(store: on) }.formStyle(.grouped), width: 560, scheme: scheme, name: "settings-on")
            }
            suite.removePersistentDomain(forName: "scrobbler-watch-snapshot")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_OVERVIEWCARDS=<folder>`: Overview's four library cards, filled with made-up data and empty, in a three-column
    /// row and in one column; the header with its Customize and Share buttons at several widths; and the Customize sheet. Light and dark.
    @MainActor
    private static func snapshotOverviewCards(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, height: CGFloat? = nil, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let root = view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(PopularityStore())
                    .environment(LibraryGapBadgeStore()).environment(TagStore()).environment(TagWriteRunner()).environment(PendingSyncEventsStore())
                    .modelContainer(container)
                let host = NSHostingView(rootView: root)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height ?? 300), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: height ?? 300))
                for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: height ?? max(host.fittingSize.height, 24)))
                for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            let countries = [("US", "United States", 640, 120), ("GB", "United Kingdom", 210, 41), ("CA", "Canada", 80, 9), ("DO", "Dominican Republic With A Very Long Name", 12, 1), ("IS", "Iceland", 3, 1), ("JP", "Japan", 1, 1)]
                .map { OriginMapResult.CountryTotal(code: $0.0, name: $0.1, weight: $0.2, artists: $0.3) }
            let map = OriginMapResult(metric: .plays, places: [], countries: countries, total: 1200, mapped: 946, notOnMap: [.notLookedUp: 254], pendingLength: 0)
            let stamps = [("US", "United States"), ("GB", "United Kingdom"), ("IS", "Iceland"), ("JP", "Japan")].enumerated().map { index, country in
                CountryPassportResult.Stamp(code: country.0, name: country.1, firstHeard: Date(timeIntervalSince1970: 1_500_000_000 + Double(index) * 20_000_000),
                                            firstArtist: index == 3 ? "An Artist With A Very Long Name That Goes On Past The Card" : "Artist \(index + 1)", artists: 3, plays: 40)
            }
            let passport = CountryPassportResult(stamps: stamps, steps: [], unknownArtists: 4, knownArtists: 40)
            let anniversaries = (0..<5).map { n in
                ReleaseAnniversary(artist: "Artist A", album: n == 1 ? "A Very Long Album Title That Goes On And On Past The End Of The Card" : "Album \(n + 1)", years: n == 2 ? 1 : 10 + n,
                                   day: Date(), isToday: n == 0, plays: 40 - n)
            }
            let fresh = (0..<5).map { n in
                NewLibraryAlbum(artist: "Artist B", album: "New Album \(n + 1)", added: Date().addingTimeInterval(Double(-n) * 86_400 * 3), songs: 10, plays: [0, 1, 2, 0, 0][n])
            }
            // The listening-pattern cards: long names, a second line, a group with one song and an empty one.
            let patternNow = Date()
            func patternSong(_ n: Int, _ pattern: PlayPattern, _ days: [Double], long: Bool = false) -> OverviewPatternSong? {
                PlayPatternStats(times: days.sorted(by: >).map { patternNow.addingTimeInterval(-$0 * 86_400) }, now: patternNow).map {
                    OverviewPatternSong(artist: long ? "An Artist With A Very Long Name & Another Artist" : "Artist A", track: long ? "A Track Title That Goes On Past The Card (Live Version)" : "Track \(n)",
                                        stats: $0, chip: OverviewPatternCards.chip($0, pattern: pattern, now: patternNow), note: OverviewPatternCards.note($0, pattern: pattern))
                }
            }
            var patternCards = OverviewPatternCards(counts: [.obsession: 12, .newFavorite: 90, .rediscovered: 0, .steady: 1_234, .inRotation: 12_345, .faded: 400], unlabelled: 23_456)
            for pattern in PlayPattern.allCases where pattern != .rediscovered {
                let even = (0..<20).map { 1500 - Double($0) * 70 }
                patternCards.picks[pattern] = (0..<(pattern == .obsession ? 1 : 3)).compactMap { patternSong($0, pattern, even, long: $0 == 1) }
            }
            for scheme in ["dark", "light"] {
                for width in [CGFloat(1100), 380] {
                    let patternGrid = LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: width >= 900 ? 3 : 1), alignment: .leading, spacing: 16) {
                        ListeningPatternsCard(cards: patternCards, onOpen: { _ in })
                        ForEach(OverviewPatternCards.order, id: \.self) { PatternSongsCard(pattern: $0, songs: patternCards.picks[$0] ?? [], onOpen: {}) }
                        ListeningPatternsCard(cards: OverviewPatternCards(), onOpen: { _ in })
                    }
                    .padding(16)
                    await render(NavigationStack { ScrollView { patternGrid } }, width: width, height: width >= 900 ? 860 : 2100, scheme: scheme, name: "patterns")
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: width >= 900 ? 3 : 1)
                    let filled = LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        WhereFromCard(result: map, onOpen: {}, onSelectCountry: { _ in })
                        PassportCard(result: passport, onOpen: {}, onSelectCountry: { _ in })
                        ReleaseAnniversariesCard(entries: Array(anniversaries.prefix(3)), total: anniversaries.count, onOpen: {})
                        NewInLibraryCard(entries: fresh, readAt: Date(), onOpen: {})
                    }
                    .padding(16)
                    // Inside a navigation stack, as on the page: outside one, a row that opens a page is drawn dimmed.
                    let height: CGFloat = width >= 900 ? 560 : 1100
                    await render(NavigationStack { ScrollView { filled } }, width: width, height: height, scheme: scheme, name: "cards")
                    let empty = LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                        WhereFromCard(result: nil, onOpen: {}, onSelectCountry: { _ in })
                        PassportCard(result: nil, onOpen: {}, onSelectCountry: { _ in })
                        ReleaseAnniversariesCard(entries: [], total: 0, onOpen: {})
                        NewInLibraryCard(entries: [], readAt: nil, onOpen: {})
                    }
                    .padding(16)
                    await render(empty, width: width, scheme: scheme, name: "cards-empty")
                }
                let options = DateRangePresets.build(oldestScrobbleDate: Date(timeIntervalSince1970: 1_500_000_000))
                let settings = ChartDateSettings()
                let range = (options.first { $0.id == settings.selectedRangeId } ?? options[0]).range()
                for width in [CGFloat(1200), 760, 560] {
                    let header = OverviewHeader(settings: settings, rangeOptions: options, currentRange: range)
                        .overlay(alignment: .topTrailing) { OverviewHeaderButtons(customize: {}, card: { nil }, canShare: true) }
                        .padding(16)
                    await render(header, width: width, scheme: scheme, name: "header")
                }
                await render(OverviewCustomizeView(layout: .constant(.standard)), width: 470, height: 560, scheme: scheme, name: "customize")
                var off = OverviewLayout.standard
                off.sections[off.sections.firstIndex { $0.id == OverviewSectionID.cards.rawValue } ?? 0].shown = false
                await render(OverviewCustomizeView(layout: .constant(off)), width: 470, height: 560, scheme: scheme, name: "customize-cards-off")
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_MENUBADGE=<folder>`: Top Charts tiles with and without the "…" badge that opens the right-click menu
    /// (the badge is drawn as it is while the pointer is over the tile), light and dark. A tile's badge sits in its top-right corner,
    /// clear of the rank badge in the top-left.
    @MainActor
    private static func snapshotMenuBadge(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            func entry(_ rank: Int, _ name: String) -> TopChartEntry {
                TopChartEntry(rank: rank, name: name, artist: "Artist A", album: "Album Name", playcount: 400 - rank * 30, timeListenedSeconds: nil, imageURL: nil,
                              hasCompareRange: false, previousRank: nil, peakRank: rank, lastPlayedAt: Date(), loved: false, releaseDateResolution: .unknown)
            }
            for scheme in ["dark", "light"] {
                let tiles = HStack(alignment: .top, spacing: 16) {
                    ForEach([(1, true), (2, false), (3, false)], id: \.0) { rank, shown in
                        TopChartGridCell(entity: .track, entry: entry(rank, "Track Title \(rank)"), metric: .scrobbles)
                            .frame(width: 150)
                            .entityContextMenu(
                                target: ImageTarget(kind: .track, artist: "Artist A", album: "Album Name", track: "Track Title \(rank)"),
                                affordance: .corner(alwaysVisible: shown)
                            )
                    }
                }
                .padding(16)
                .environment(LovedTracksStore())
                .environment(FlaggedTracksStore())
                .environment(PopularityStore())
                .environment(LibraryGapBadgeStore())
                .environment(TagStore())
                .environment(TagWriteRunner())
                .environment(PendingSyncEventsStore())
                .modelContainer(container)
                await render(tiles, width: 560, scheme: scheme, name: "tiles")
                // Overview's top picks: the artwork is on the left of a wide tile, and the badge is still in the tile's top-right corner.
                let picks = VStack(spacing: 1) {
                    ForEach(["Short", "A Very Long Track Title That Goes On And On Past The End Of The Tile"], id: \.self) { title in
                        TopPickTile(role: "Top track", entity: .track, entry: OverviewTopEntry(name: title, artist: "Artist A", album: "Album Name", playcount: 412, imageURL: nil, loved: true, timeListenedSeconds: nil),
                                    trend: (0..<30).map { TrendBucket(start: Date().addingTimeInterval(Double($0 - 30) * 86400), count: [2, 1, 4, 3, 6][$0 % 5]) }, metric: .scrobbles)
                            .entityContextMenu(target: ImageTarget(kind: .track, artist: "Artist A", album: "Album Name", track: title), affordance: .corner(alwaysVisible: true))
                    }
                }
                .padding(16)
                .environment(LovedTracksStore())
                .environment(FlaggedTracksStore())
                .environment(PopularityStore())
                .environment(LibraryGapBadgeStore())
                .environment(TagStore())
                .environment(TagWriteRunner())
                .environment(PendingSyncEventsStore())
                .modelContainer(container)
                await render(picks, width: 460, scheme: scheme, name: "toppicks")
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_DUPLICATES=<folder>`: rows of Duplicate Scrobbles for made-up runs (a song with two runs, a long run, a possible
    /// run with no known length, very long names), light and dark at a few widths.
    @MainActor
    private static func snapshotDuplicateScrobbles(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            let start = Date(timeIntervalSince1970: 1_760_000_000)
            func cluster(_ track: String, _ artist: String, offsets: [Double], length: Int?, confidence: DuplicateScrobblesEngine.Confidence, total: Int = 5) -> DuplicateScrobblesEngine.Cluster {
                DuplicateScrobblesEngine.Cluster(key: track, artist: artist, track: track, album: "Album X", titles: [track], imageURL: nil,
                                                 times: offsets.map { start.addingTimeInterval($0) }, lengthSeconds: length, confidence: confidence, totalScrobbles: total)
            }
            let clusters = [
                cluster("Song One", "Artist A", offsets: [0, 4], length: 225, confidence: .certain, total: 12),
                cluster("Song One", "Artist A", offsets: [900_000, 900_150], length: 225, confidence: .possible, total: 12),
                cluster("A Very Long Song Title That Goes On And On For Quite Some Time (Remastered 2011)", "Artist With A Very Long Name & Another Artist Entirely", offsets: [0, 3, 6, 9, 12, 15, 18, 21, 24], length: 303, confidence: .certain),
                cluster("Song Three", "Artist B", offsets: [0, 38], length: nil, confidence: .possible),
                cluster("Song Four", "Artist C", offsets: [0, 150], length: 200, confidence: .possible),
            ]
            // Music's totals for the four songs: counts that agree, fewer plays than scrobbles, more plays, and not in the library.
            let musicBySong: [String: DuplicateScrobblesEngine.MusicTotals] = [
                "Song One": .init(plays: 12, copies: 1),
                "A Very Long Song Title That Goes On And On For Quite Some Time (Remastered 2011)": .init(plays: 3, copies: 2),
                "Song Three": .init(plays: 9, copies: 1),
            ]
            for scheme in ["dark", "light"] {
                for width in [900, 620, 420] as [CGFloat] {
                    let list = VStack(alignment: .leading, spacing: 1) {
                        ForEach(DuplicateScrobblesEngine.groups(clusters)) { DuplicateScrobbleRow(group: $0, imageURL: nil, fallbackGapSeconds: 60, canOpenLastfm: true, musicRead: true, music: musicBySong[$0.key], isIgnored: false, onToggleIgnored: {}, onOpen: {}, onLastfm: {}, onQuery: {}) }
                    }
                    .padding(.horizontal, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(16)
                    .environment(LovedTracksStore())
                    .environment(FlaggedTracksStore())
                    .environment(PopularityStore())
                    .environment(LibraryGapBadgeStore())
                    .environment(TagStore())
                    .environment(TagWriteRunner())
                    .environment(PendingSyncEventsStore())
                    .modelContainer(container)
                    await render(list, width: width, scheme: scheme, name: "rows")
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_GOALS=<folder>`: the Goals page for a made-up goal (about half done, some loves added along the way),
    /// light and dark at a few widths, and a goal that is already complete.
    @MainActor
    private static func snapshotGoals(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!
            func at(_ day: Int) -> Date { calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))! }
            var generator = SeededRandom(seed: 99)
            // 220 loved tracks: each has its own appetite, so a few are played often and many hardly ever.
            var loves: [GoalLove] = []
            var appetite: [Double] = []
            for i in 0..<220 {
                let artist = "Artist \(i % 40)", track = "Loved Song Number \(i)"
                loves.append(GoalLove(key: TextNormalization.lovedKey(artist: artist, track: track), artist: artist, track: track, lovedAt: i % 6 == 0 ? at(-Int.random(in: 1..<250, using: &generator)) : nil))
                appetite.append(pow(Double.random(in: 0..<1, using: &generator), 3) * 0.12)
            }
            var plays: [ScrobbleSnapshot] = []
            for day in stride(from: -300, through: -1, by: 1) {
                for (i, love) in loves.enumerated() where Double.random(in: 0..<1, using: &generator) < appetite[i] {
                    plays.append(ScrobbleSnapshot(artistName: love.artist, albumName: "", trackName: love.track, imageURL: nil, playedAt: at(day).addingTimeInterval(36_000)))
                }
                for _ in 0..<24 {
                    plays.append(ScrobbleSnapshot(artistName: "Elsewhere", albumName: "", trackName: "Other \(Int.random(in: 0..<500, using: &generator))", imageURL: nil, playedAt: at(day).addingTimeInterval(40_000)))
                }
            }
            plays.sort { $0.playedAt < $1.playedAt }
            var goal = ListeningGoal(title: "Hear all my loved tracks", start: at(-300), deadline: at(63), lookbackDays: 90)
            goal.dedicatedShare = 0.15
            goal.setAside = [loves[3], loves[9]].map { GoalSetAside(key: $0.key, artist: $0.artist, track: $0.track) }
            let done = ListeningGoal(title: "Already done", start: at(-300), deadline: at(63), lookbackDays: 90)
            let busy = GoalCompute.run(goal: goal, loves: loves, plays: plays, now: now, calendar: calendar)
            // The finished goal: every loved track played once.
            let finishedPlays = (plays + loves.map { ScrobbleSnapshot(artistName: $0.artist, albumName: "", trackName: $0.track, imageURL: nil, playedAt: at(-2)) }).sorted { $0.playedAt < $1.playedAt }
            let finished = GoalCompute.run(goal: done, loves: loves, plays: finishedPlays, now: now, calendar: calendar)
            // A goal for next year: it hasn't started, so nothing is heard and the expected loves before it begins are counted.
            let later = ListeningGoal(title: "Next year", start: at(63), deadline: at(63 + 364), lookbackDays: 90)
            let upcoming = GoalCompute.run(goal: later, loves: loves, plays: plays, now: now, calendar: calendar)
            print("goals snapshot: remaining \(busy.analysis.remainingNow) of \(busy.analysis.membersNow), needed \(String(describing: busy.neededPerDay))")
            // Two of the tracks still to hear are flagged, to see the flag beside their titles.
            let flaggedTracks = FlaggedTracksStore()
            let flagContext = ModelContext(container)
            for love in busy.analysis.remaining.prefix(2) { flagContext.insert(FlaggedTrack(artist: love.artist, track: love.track, album: nil, flaggedAt: now)) }
            try? flagContext.save()
            await flaggedTracks.load(container: container, force: true)
            for (name, preview) in [("busy", (goal, busy)), ("done", (done, finished)), ("future", (later, upcoming))] {
                for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                    for width in [1200, 700] as [CGFloat] {
                        let view = NavigationStack {
                            GoalsView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools), preview: preview)
                        }
                        .environment(LovedTracksStore())
                        .environment(flaggedTracks)
                        .modelContainer(container)
                        .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                        let host = NSHostingView(rootView: view.frame(width: width, height: 1700))
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1700), styleMask: [.titled], backing: .buffered, defer: false)
                        window.appearance = NSAppearance(named: appearance)
                        window.contentView = host
                        window.setContentSize(NSSize(width: width, height: 1700))
                        for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "goals-\(name)-\(scheme)-\(Int(width)).png"))
                        }
                    }
                }
            }
            // The cards a goal's Share button makes (the detail page's, with forecasts, and the landing page's, without).
            for (name, g, r) in [("busy", goal, busy), ("done", done, finished), ("future", later, upcoming)] as [(String, ListeningGoal, GoalResult)] {
                guard let card = GoalShareCards.card(goal: g, analysis: r.analysis, result: r, calendar: calendar, now: now) else { continue }
                for size in [ShareSize.wide, .square] {
                    var o = card.defaultOptions; o.size = size
                    if name == "busy" { o.flags["bands"] = true }
                    if let png = ShareRenderer.png(card: card, options: o, identity: .anonymous, images: [:], scale: 1) {
                        try? png.write(to: URL(fileURLWithPath: folder).appending(path: "goals-share-\(name)-\(size.rawValue).png"))
                    }
                }
            }
            // The landing page with every goal: in progress, finished and not started yet, at a few widths.
            let behind = ListeningGoal(title: "Hear the lot by spring", start: at(-120), deadline: at(30), lookbackDays: 90)
            let missed = ListeningGoal(title: "Last quarter's goal", start: at(-200), deadline: at(-5), lookbackDays: 90)
            let landingGoals = [goal, done, later, behind, missed]
            let landingAnalyses = landingGoals.map { g in
                var a = GoalCompute.analysis(goal: g, loves: loves, plays: g.id == done.id ? finishedPlays : plays, now: now, calendar: calendar)
                a.outlook = GoalOutlook.make(goal: g, analysis: a, now: now, calendar: calendar)
                return (g, a)
            }
            for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                for width in [1200, 700, 420] as [CGFloat] {
                    let view = NavigationStack {
                        GoalsView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools), landingPreview: landingAnalyses.map { (goal: $0.0, analysis: $0.1) })
                    }
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).modelContainer(container)
                    .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                    let host = NSHostingView(rootView: view.frame(width: width, height: 1100))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1100), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: 1100))
                    for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "goals-landing-\(scheme)-\(Int(width)).png"))
                    }
                }
            }
            // The Overview's row of goals: one, two and three of them, at widths where it stays one row and where it wraps.
            for count in [1, 2, 3] {
                for width in [1200, 760, 520] as [CGFloat] {
                    let chosen = Array(landingAnalyses.prefix(count)).map { (goal: $0.0, analysis: $0.1) }
                    let view = OverviewGoalsSection(openGoal: { _ in }, preview: chosen)
                        .padding(16)
                        .environment(LovedTracksStore()).environment(FlaggedTracksStore()).modelContainer(container)
                        .environment(\.colorScheme, .dark)
                    let height: CGFloat = width < 600 ? 330 * CGFloat(count) + 60 : (width < 900 && count == 3 ? 700 : 380)
                    let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .topLeading).background(Color(white: 0.1)))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: .darkAqua)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: height))
                    for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "goals-overview-\(count)-\(Int(width)).png"))
                    }
                }
            }
            // The chart's zoom (the choice is a stored preference, put back afterwards) and the goal editor.
            let savedRange = UserDefaults.standard.object(forKey: "goals.chart.range")
            for range in [GoalChartRange.back90, .back7, .ahead] {
                UserDefaults.standard.set(range.rawValue, forKey: "goals.chart.range")
                let view = NavigationStack { GoalsView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools), preview: (goal, busy)) }
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).modelContainer(container)
                    .environment(\.colorScheme, .light)
                let host = NSHostingView(rootView: view.frame(width: 1200, height: 900))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: 1200, height: 900))
                for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "goals-zoom-\(range.rawValue).png"))
                }
            }
            if let savedRange { UserDefaults.standard.set(savedRange, forKey: "goals.chart.range") } else { UserDefaults.standard.removeObject(forKey: "goals.chart.range") }
            do {
                let editor = GoalEditor(request: .new, calendar: calendar, onSave: { _ in }).environment(\.colorScheme, .light)
                let host = NSHostingView(rootView: editor)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 380), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: 520, height: 380))
                for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "goals-editor.png"))
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_NEWMUSIC=<folder>`: the Similar Sounds table with new tracks among the library's, light and dark.
    private static func snapshotNewMusicTable(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let t0 = Date(timeIntervalSince1970: 1_700_000_000)
            let library = [("Dreaming of a Rather Long Track Title Here", "Artist A", 90), ("Second Song", "Artist B", 70), ("Third", "Artist C", 50)]
            let candidates = library.map { RecommendedCandidate(track: $0.0, artist: $0.1, album: "Album", totalPlaycount: 5, lastPlayed: t0, matchScore: $0.2, sources: ["Seed Song — Artist Z"], topSource: "Seed Song — Artist Z", imageURL: nil) }
            let scrobbles = library.map { ScrobbleSnapshot(artistName: $0.1, albumName: "Album", trackName: $0.0, imageURL: nil, playedAt: t0) }
            let fresh = [
                NewMusicCandidate(artist: "A Band You Have Never Played", track: "Fresh Idea", matchScore: 80, sources: ["Seed Song — Artist Z"], topSource: "Seed Song — Artist Z"),
                NewMusicCandidate(artist: "Another", track: "A New Track With A Very Long Title That Must Truncate Cleanly", matchScore: 40, sources: ["Seed Song — Artist Z"], topSource: "Seed Song — Artist Z"),
            ]
            let pool = SimilarSoundsTool.pool(candidates: candidates, seedResults: [], newMusic: fresh, searchedNewMusic: true)
            guard let result = try? SimilarSoundsTool.evaluate(pool: pool, groups: [], columns: SimilarSoundsTool.defaultColumns, scrobbles: scrobbles, snapshots: QuerySnapshots(), now: t0.addingTimeInterval(86400)) else { exit(1) }
            let rows = SimilarSoundsBlend.blend(
                library: QueryDisplayRow.make(from: result, imageLookup: [:]), result: result, newMusic: fresh, scores: pool.snapshot,
                hasConditions: false, arrangement: SimilarSoundsArrangement(), imageLookup: [:]
            ).rows
            for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let view = QueryResultsTable(rows: rows, columns: result.columns, identityTitle: "Track", onMoveColumn: { _, _ in }, onOpen: { _ in })
                    .environment(LovedTracksStore())
                    .environment(FlaggedTracksStore())
                    .environment(PopularityStore())
                    .environment(TagStore())
                    .environment(LibraryGapBadgeStore())
                    .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                let host = NSHostingView(rootView: view.frame(width: 1100, height: 330))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 330), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: 1100, height: 330))
                for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "newmusic-table-\(scheme).png"))
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_RABBITHOLE=<folder>`: the Rabbit Hole page with a made-up path, its suggestions and their reasons,
    /// the new controls and the "why these three" list, at a few widths (scratch store only).
    @MainActor
    private static func snapshotRabbitHole(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func track(_ name: String, _ artist: String, score: Int = 0, reasons: [RabbitHoleReason]? = nil) -> RabbitHoleTrack {
                RabbitHoleTrack(artist: artist, track: name, album: "Album", imageURL: nil, playCount: 12, lastPlayed: nil, matchScore: score, source: "Last.fm similar", reasons: reasons)
            }
            let rootID = UUID(), childID = UUID()
            let suggestions = [
                track("Apocalypse", "Cigarettes After Sex", score: 61, reasons: [RabbitHoleReason(kind: .playedNext, text: "You often play it right after Seed Song (4 times)"), RabbitHoleReason(kind: .sharedTags, text: "Shares tags: dream pop, slowcore"), RabbitHoleReason(kind: .loved, text: "One of your loved tracks")]),
                track("Alison", "Slowdive", score: 70, reasons: [RabbitHoleReason(kind: .similar, text: "Last.fm: similar to Second Song"), RabbitHoleReason(kind: .forgotten, text: "A favourite you haven't played for 2 years")]),
                {
                    var fresh = track("Nothing Sweet", "The Sundays", score: 55, reasons: [RabbitHoleReason(kind: .similar, text: "Last.fm: similar to Second Song"), RabbitHoleReason(kind: .newToYou, text: "New to you: you haven't played it")])
                    fresh.isNew = true
                    return fresh
                }(),
            ]
            var options = RabbitHoleView.Options()
            options.showStyle = true
            options.tree = RabbitHoleTree(
                rootID: rootID,
                nodes: [
                    rootID: RabbitHoleNode(id: rootID, track: track("Seed Song", "Artist A"), parentID: nil, candidates: nil, childIDs: [childID]),
                    childID: RabbitHoleNode(id: childID, track: track("Second Song", "Artist B", score: 80), parentID: rootID, candidates: suggestions, childIDs: []),
                ],
                currentID: childID
            )
            ToolFilterSettingsStore.save(options, toolId: "rabbitHole", context: container.mainContext)
            for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                for width in [1100, 760] as [CGFloat] {
                    let view = NavigationStack {
                        RabbitHoleView(modelContainer: container, navigation: DetailNavigationCoordinator(origin: .tools))
                    }
                    .environment(LovedTracksStore())
                    .environment(FlaggedTracksStore())
                    .environment(PopularityStore())
                    .environment(TagStore())
                    .environment(LibraryGapBadgeStore())
                    .modelContainer(container)
                    .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                    let host = NSHostingView(rootView: view.frame(width: width, height: 1250))
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 1250), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: 1250))
                    for _ in 0..<10 { try? await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "rabbithole-\(scheme)-\(Int(width)).png"))
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_DIAGNOSTICS=<folder>`: the "quit unexpectedly" strip at several widths, the Settings › Support section
    /// and the Report a Problem window.
    @MainActor
    private static func snapshotDiagnostics(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, height: CGFloat? = nil, scheme: String, name: String) async {
                let appearance = scheme == "dark" ? NSAppearance.Name.darkAqua : .aqua
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height ?? 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: height ?? 200))
                for _ in 0..<(height == nil ? 4 : 10) { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if height == nil { window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24))) }
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            ActivityLog.shared.record(.sync, "Sync started (the first import)")
            ActivityLog.shared.record(.network, "Last.fm rate limit (error 29): waiting 30 s (wait 1)")
            for scheme in ["dark", "light"] {
                for width in [900, 560, 380] as [CGFloat] {
                    await render(CrashNoticeLine(onReport: {}, onDismiss: {}), width: width, scheme: scheme, name: "strip")
                }
                await render(Form { SupportSettingsSection() }.formStyle(.grouped), width: 560, scheme: scheme, name: "support")
                await render(ReportProblemView(modelContainer: container), width: 580, height: 680, scheme: scheme, name: "window")
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_PRIVACY=<folder>`: the Settings › General privacy section at the Settings window's width and wider.
    @MainActor
    private static func snapshotPrivacy(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                for width in [560, 760] as [CGFloat] {
                    let view = Form { PrivacySettingsSection() }.formStyle(.grouped)
                        .frame(width: width).environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 220), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: appearance)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: 220))
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "privacy-\(scheme)-\(Int(width)).png"))
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_ASKENGINE=<folder>`: the Ask engine indicator for the on-device model and a cloud engine, at
    /// the popover's width and narrower, in dark and light.
    @MainActor
    private static func snapshotAskEngine(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            var cloud = AskSettings()
            cloud.selected = .anthropic
            var local = AskSettings()
            local.selected = .ollama
            local.set(AskProviderConfig(model: "model-x:14b", baseURL: "http://localhost:11434"), for: .ollama)
            for (name, settings) in [("ondevice", AskSettings()), ("cloud", cloud), ("ollama", local)] {
                for (scheme, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                    for width in [540, 420, 320] as [CGFloat] {
                        let view = AskEngineIndicatorLine(settings: settings)
                            .padding(16).frame(width: width)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .environment(\.colorScheme, scheme == "dark" ? .dark : .light)
                        let host = NSHostingView(rootView: view)
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
                        window.appearance = NSAppearance(named: appearance)
                        window.contentView = host
                        window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
                        for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                        window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
                        host.layoutSubtreeIfNeeded()
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                        }
                    }
                }
            }
            exit(0)
        }
    }

    /// The can't-read-your-account screen and the strip, for three kinds of problem, light and dark, at a few widths.
    @MainActor
    private static func snapshotKeychain(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let problems: [(String, OSStatus)] = [("locked", errSecInteractionNotAllowed), ("denied", errSecAuthFailed), ("other", -99999)]
            for (name, status) in problems {
                for width in [1100, 700, 440] as [CGFloat] {
                    for dark in [true, false] {
                        let scheme: ColorScheme = dark ? .dark : .light
                        let screen = CredentialsUnreadableView(status: status, onTryAgain: {}, onSetUpAgain: {}, onContinue: {})
                            .frame(width: width, height: 460)
                        let strip = CredentialsProblemBar(status: status, onTryAgain: {}).frame(width: width)
                        for (kind, view) in [("screen", AnyView(screen)), ("strip", AnyView(strip))] {
                            let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
                            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
                            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                            window.contentView = host
                            window.setContentSize(NSSize(width: width, height: kind == "screen" ? 460 : max(40, host.fittingSize.height)))
                            for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                            if kind == "strip" { window.setContentSize(NSSize(width: width, height: max(36, host.fittingSize.height))); host.layoutSubtreeIfNeeded() }
                            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                                host.cacheDisplay(in: host.bounds, to: rep)
                                if let png = rep.representation(using: .png, properties: [:]) {
                                    try? png.write(to: URL(fileURLWithPath: folder).appending(path: "\(kind)-\(name)-\(Int(width))-\(dark ? "dark" : "light").png"))
                                }
                            }
                        }
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_CUSTOMICONS=<folder>`: the Custom Icons tool (empty and with icons), the editor and the marks on a row,
    /// light and dark. Everything is invented, counts included; the icons live in a database held in memory.
    @MainActor
    private static func snapshotCustomIcons(into folder: String) {
        Task { @MainActor in
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                @MainActor func memory() throws -> ModelContainer {
                    try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                }
                @MainActor func render<V: View>(_ view: V, size: NSSize, scheme: String, name: String) async {
                    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                    window.contentView = host
                    window.setContentSize(size)
                    for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(size.width)).png"))
                    }
                }
                func tag(_ name: String) -> QueryCondition { QueryCondition("myTags", .tagsIsAny, [.tags(normalizing: [name])]) }
                func icon(_ name: String, _ symbol: String, _ color: String, _ groups: [[QueryCondition]], enabled: Bool = true, target: QueryTarget = .track) -> CustomIconDefinition {
                    CustomIconDefinition(name: name, symbol: symbol, colorHex: color, rule: CustomIconDefinition.rule(target: target, groups: groups), isEnabled: enabled)
                }
                let loved = QueryCondition("loved", .isTrue)
                let samples = [
                    icon("Live", "mic.fill", "#8E5CF7", [[tag("live")]]),
                    icon("Explicit", "e.square.fill", "#C92A2A", [[tag("explicit")]]),
                    icon("Piano", "pianokeys", "#0F9AA8", [[tag("piano")]]),
                    icon("Old favourites with a name long enough to need cutting off", "crown.fill", "#B8860B", [[loved, QueryCondition("plays", .greaterThanOrEqual, [.number(20)])], [tag("classic")]]),
                    icon("Workout", "dumbbell.fill", "#2E9E49", [[tag("workout")]], enabled: false),
                ]
                var onTrip = QueryCondition("inPlaylist", .isTrue)
                onTrip.field.parameters[QueryFieldRegistry.playlistParameterID] = .text("Road Trip")
                let playlistSample = icon("Road trip", "car.fill", "#2F6FDB", [[onTrip]])
                let itemSamples = [
                    icon("On vinyl", "opticaldisc.fill", "#2F6FDB", [[tag("vinyl")]], target: .album),
                    icon("Seen live", "ticket.fill", "#E8730C", [[tag("seen live")]], target: .artist),
                ]
                let invented = [12, 34, 5, 1, 0, 0]
                let key = CustomIconKey.track(artist: "Artist A", title: "Song One")
                // A name long enough to need a second line on its page, and a short one, each with icons.
                let headerTitles = ["A Rather Long Song Title for the Header (ft. Artist B)", "Song One"]
                let headerKeys = headerTitles.map { CustomIconKey.track(artist: "Artist A", title: $0) }
                let container = try memory()
                for sample in samples + [playlistSample] + itemSamples { try CustomIconLibrary.save(sample, context: container.mainContext) }
                let store = CustomIconStore(timing: CustomIconStore.Timing(prompt: .milliseconds(10), atLaunch: .milliseconds(10), backgroundInterval: 1))
                store.start(container: container, compute: { definitions in
                    var result = CustomIconEngine.Result()
                    for (index, definition) in definitions.enumerated() where definition.isEnabled {
                        let marked = switch definition.rule?.target {
                        case .album: CustomIconKey.album(artist: "Artist A", album: "Album One")
                        case .artist: CustomIconKey.artist("Artist A")
                        default: key
                        }
                        let count = invented[index % invented.count]
                        result.marks.matches[definition.id] = Set((0..<count).map { $0 == 0 ? marked : "\($0)" }
                            + (count > 0 && definition.rule?.target == .track ? headerKeys : []))
                    }
                    return result
                }, cacheURL: nil)
                try await Task.sleep(for: .milliseconds(300))

                let emptyContainer = try memory()
                let emptyStore = CustomIconStore()
                emptyStore.start(container: emptyContainer, cacheURL: nil)
                let loveStore = LovedTracksStore()
                let flagStore = FlaggedTracksStore()
                for scheme in ["light", "dark"] {
                    for width in [900, 560] as [CGFloat] {
                        await render(
                            CustomIconsView(modelContainer: container, openQuery: { _, _, _ in }).environment(store).modelContainer(container),
                            size: NSSize(width: width, height: 720), scheme: scheme, name: "tool"
                        )
                    }
                    await render(
                        CustomIconsView(modelContainer: emptyContainer, openQuery: { _, _, _ in }).environment(emptyStore).modelContainer(emptyContainer),
                        size: NSSize(width: 700, height: 460), scheme: scheme, name: "tool-empty"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: icon("Live", "mic.fill", "#8E5CF7", [[tag("live")]]), isNew: false).modelContainer(container),
                        size: NSSize(width: 700, height: 760), scheme: scheme, name: "editor"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: playlistSample, isNew: false).modelContainer(container),
                        size: NSSize(width: 700, height: 820), scheme: scheme, name: "editor-playlist"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: icon("", "star.fill", "#E8730C", []), isNew: true).modelContainer(container),
                        size: NSSize(width: 620, height: 640), scheme: scheme, name: "editor-new"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: itemSamples[0], isNew: false).modelContainer(container),
                        size: NSSize(width: 700, height: 760), scheme: scheme, name: "editor-album"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: icon("Running", "heart.fill", "#2F6FDB", [[tag("live")]]), isNew: false, symbolSearch: "heart").modelContainer(container),
                        size: NSSize(width: 700, height: 760), scheme: scheme, name: "editor-search"
                    )
                    await render(
                        CustomIconEditor(modelContainer: container, definition: icon("Running", "iphone", "#2F6FDB", [[tag("live")]]), isNew: false).modelContainer(container),
                        size: NSSize(width: 700, height: 760), scheme: scheme, name: "editor-suggested"
                    )
                    await render(
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 4) {
                                Text("Album One").font(AppTypography.contentTitle)
                                CustomItemIcons(album: "Album One", artist: "Artist A", font: AppTypography.metadata)
                            }
                            HStack(spacing: 4) {
                                Text("Artist A").font(AppTypography.contentTitle)
                                CustomItemIcons(artist: "Artist A", font: AppTypography.metadata)
                            }
                        }
                        .environment(store).padding(16),
                        size: NSSize(width: 320, height: 90), scheme: scheme, name: "item-rows"
                    )
                    // A song's page: the icons beside a short name, and on a line of their own under a long one.
                    for (index, title) in headerTitles.enumerated() {
                        for width in [1100, 760, 520] as [CGFloat] {
                            await render(
                                DetailSnapshots.trackCard(stats: DetailSnapshots.sampleStats(), facts: [], name: title).padding(16)
                                    .modelContainer(container).environment(store).environment(loveStore).environment(flagStore)
                                    .environment(LibraryGapBadgeStore()).environment(PopularityStore()),
                                size: NSSize(width: width, height: width < 700 ? 640 : 420), scheme: scheme, name: index == 0 ? "header-long" : "header-short"
                            )
                        }
                    }
                    // Wide, then too narrow for all of the icons, then narrower than the name.
                    for width in [320, 150, 90] as [CGFloat] {
                        await render(
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(["Song One", "Song Without Icons"], id: \.self) { title in
                                    HStack(spacing: 4) {
                                        Text(title).font(AppTypography.contentTitle).lineLimit(1)
                                        TrackLovedIndicator(artist: "Artist A", track: title, initialValue: false, font: AppTypography.metadata)
                                    }
                                }
                            }
                            .environment(store).environment(loveStore).environment(flagStore).environment(LibraryGapBadgeStore()).padding(16),
                            size: NSSize(width: width, height: 90), scheme: scheme, name: "row"
                        )
                    }
                }
                exit(0)
            } catch {
                print("FAIL \(error)")
                exit(1)
            }
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_COMBINED=<folder>`: Combined Albums' cards, light and dark, at three widths. Made-up names.
    @MainActor
    private static func snapshotCombinedAlbums(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func name(_ title: String, _ plays: Int, _ songs: Int, reviewed: Bool = false) -> CombinedAlbums.Name { .init(id: title, title: title, plays: plays, songs: songs, reviewed: reviewed) }
            let albums = [
                CombinedAlbums.Album(id: "1", artist: "Artist A", reason: .similar, names: [name("Lantern Songs: A Singles Series - Vol. 2: The Long Winter by the Harbour", 14, 1), name("Lantern Songs: A Singles Series - Vol. 3: Summer", 6, 1)], imageURL: nil),
                CombinedAlbums.Album(id: "2", artist: "An Artist With a Very Long Name & The Orchestra of the Old Harbour Town", reason: .editions, names: [name("Harbour Lights", 11_204, 20), name("Harbour Lights (Deluxe Edition)", 35, 12), name("Harbour Lights [Remastered]", 1, 1)], imageURL: nil),
                CombinedAlbums.Album(id: "3", artist: "Artist C", reason: .editions, names: [name("Open Water", 9, 4, reviewed: true), name("Open Water (Expanded Edition)", 3, 2, reviewed: true)], imageURL: nil),
            ]
            for dark in [true, false] {
                for width in [900, 620, 420] as [CGFloat] {
                    let view = VStack(alignment: .leading, spacing: 12) {
                        ForEach(albums) { CombinedAlbumCard(album: $0, onOpen: { _ in }, onOpenArtist: {}, onSeparate: { _ in }, onKeep: {}) }
                    }
                    .padding(16).frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "combined-\(dark ? "dark" : "light")-\(Int(width)).png"))
                    }
                }
            }
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_UNMATCHED=<folder>`: Unmatched Tracks' album cards and decisions, light and dark, at three widths. Made-up names.
    @MainActor
    private static func snapshotUnmatchedTracks(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            func track(_ title: String, _ plays: Int, _ cause: UnmatchedTracks.Cause, _ similar: String?, _ music: String?) -> UnmatchedTracks.Track {
                UnmatchedTracks.Track(id: title, title: title, artist: "Artist A", album: "Album One", plays: plays, lastPlayed: Date(), cause: cause, similar: similar, musicTitle: music)
            }
            func album(_ name: String, _ tracks: [UnmatchedTracks.Track], words: String? = nil) -> UnmatchedTracks.Album {
                UnmatchedTracks.Album(group: AlbumGroup(artist: "Artist A", displayName: name, normalizedName: name.lowercased(), variants: [name], scrobbles: []), imageURL: nil, tracks: tracks, sharedWords: words)
            }
            let albums = [
                album("Album One", [track("Harbuor Lights", 13, .spelling, "Harbour Lights", "Harbour Lights"), track("Study for Strings, No. 3", 1, .numbering, "Study for Strings #3", nil), track("Hidden Extra", 7, .nothingSimilar, nil, "Hidden Extra")]),
                album("A Very Long Album Title That Goes On for Quite Some Time (Twentieth Anniversary Edition)", [track("A Very Long Track Title That Goes On and On for Quite Some Time (Live at the Old Barn)", 1204, .extraWords, "A Very Long Track Title That Goes On and On for Quite Some Time", "A Very Long Track Title That Goes On and On")], words: "live at the old barn"),
            ]
            let decisions = [
                AlbumTrackDecisionSnapshot(artist: "Artist A", album: "Album One", separateEdition: false, playedTitle: "Harbuor Lights", tracklistTitle: "Harbour Lights", verdict: .sameSong),
                AlbumTrackDecisionSnapshot(artist: "Artist A", album: "Album One", separateEdition: false, playedTitle: "Hidden Extra", tracklistTitle: nil, verdict: .notOnAlbum),
            ]
            for dark in [true, false] {
                for width in [900, 620, 420] as [CGFloat] {
                    let view = VStack(alignment: .leading, spacing: 12) {
                        ForEach(albums) { album in
                            UnmatchedAlbumCard(album: album, musicRead: true, note: album.sharedWords == nil ? "2 fixed, 3 still not on the tracklist." : nil, isChecking: false, canCheck: true, hasAccount: true,
                                               onFixMatch: {}, onCheck: {}, onOpenAlbum: {}, onOpenTrack: { _ in }, onLastfm: { _ in }, onDecide: { _, _ in })
                        }
                        VStack(spacing: 0) { ForEach(decisions) { UnmatchedDecisionRow(decision: $0, onUndo: {}); Divider() } }
                    }
                    .padding(16).frame(width: width).overlay(alignment: .top) { ListUpdatingNote().padding(.top, 8) }
                    .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                    window.setContentSize(NSSize(width: width, height: host.fittingSize.height))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "unmatched-\(dark ? "dark" : "light")-\(Int(width)).png"))
                    }
                }
            }
            print("[LayoutSnapshots] unmatched tracks snapshots written to \(folder)")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_NAMECORRECTIONSTOOL=<folder>`: the rows of the Name Corrections tool (one of each reason, a long name, and the
    /// corrected and looks-right lists), light and dark, at three widths. Made-up names only.
    @MainActor
    private static func snapshotNameCorrectionsTool(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render<V: View>(_ view: V, width: CGFloat, scheme: String, name: String) async {
                let host = NSHostingView(rootView: view.frame(width: width).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme == "dark" ? .dark : .light))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: scheme == "dark" ? .darkAqua : .aqua)
                window.contentView = host
                window.setContentSize(NSSize(width: width, height: 200))
                for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                window.setContentSize(NSSize(width: width, height: max(host.fittingSize.height, 24)))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(scheme)-\(Int(width)).png"))
                }
            }
            typealias Finding = NameCorrectionFinder.Finding
            typealias Spelling = NameCorrectionFinder.Spelling
            let findings = [
                Finding(kind: .track, artist: "Artist A", spellings: [Spelling(name: "Song two", plays: 31), Spelling(name: "Song TWO", plays: 4)], suggestion: "Song two", reason: .variants, key: "a"),
                Finding(kind: .album, artist: "Artist A", spellings: [Spelling(name: "MidNight Garden", plays: 192)], suggestion: "Midnight Garden", reason: .oddCapitals, key: "b"),
                Finding(kind: .track, artist: "Artist With A Very Long Name & Another Artist Entirely", spellings: [Spelling(name: "A VERY LONG TRACK TITLE THAT GOES ON AND ON FOR QUITE SOME TIME (LIVE AT THE OLD BARN)", plays: 12)], suggestion: "A Very Long Track Title That Goes on and on for Quite Some Time (Live at the Old Barn)", reason: .allCaps, key: "c"),
                Finding(kind: .artist, artist: "Band X", spellings: [Spelling(name: "Band X", plays: 300), Spelling(name: "BAND X", plays: 2)], suggestion: "Band X", reason: .variants, key: "d"),
                Finding(kind: .album, artist: "Artist B", spellings: [Spelling(name: "Padded  Title ", plays: 1)], suggestion: "Padded Title", reason: .spacing, key: "e"),
            ]
            let corrected = NameCorrectionSnapshot(key: "f", kind: .album, artistKey: "artist a", nameKey: "albumone", artist: "Artist A", original: "AlbumOne", display: "Albumone", status: .corrected)
            let right = NameCorrectionSnapshot(key: "g", kind: .track, artistKey: "artist a", nameKey: "x", artist: "Artist A", original: "DeVotchKa Tune", display: nil, status: .looksRight)
            for scheme in ["dark", "light"] {
                for width in [900, 620, 420] as [CGFloat] {
                    let review = LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(findings) { NameCorrectionFindingRow(finding: $0, isBusy: false, onApply: {}, onEdit: {}, onLooksRight: {}, onOpen: {}); Divider() }
                    }
                    .padding(.horizontal, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(16)
                    await render(review, width: width, scheme: scheme, name: "review")
                    let decided = VStack(alignment: .leading, spacing: 0) {
                        NameCorrectionDecisionRow(row: corrected, isBusy: false, onEdit: {}, onReset: {}); Divider()
                        NameCorrectionDecisionRow(row: right, isBusy: false, onEdit: {}, onReset: {})
                    }
                    .padding(.horizontal, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(16)
                    await render(decided, width: width, scheme: scheme, name: "decided")
                }
            }
            print("[LayoutSnapshots] name corrections tool snapshots written to \(folder)")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_NAMECORRECTION=<folder>`: the Correct Name sheet for an album with one spelling, for an artist-credited
    /// track with two spellings and an existing correction, and with a refused change, light and dark. Made-up names only.
    @MainActor
    private static func snapshotNameCorrection(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func render(_ name: String, _ model: NameCorrectionModel) async {
                for dark in [true, false] {
                    let view = NameCorrectionSheet(model: model).background(Color(nsColor: .windowBackgroundColor)).modelContainer(container).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                    let size = host.fittingSize
                    host.frame = NSRect(x: 0, y: 0, width: 480, height: max(size.height, 200))
                    host.layoutSubtreeIfNeeded()
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(dark ? "dark" : "light").png"))
                    }
                }
            }
            await render("album-one-spelling", .sample(
                subject: NameCorrectionSubject(kind: .album, artist: "Artist A", name: "AlbumOne"), text: "Albumone",
                spellings: [("AlbumOne", 192)], hasCorrection: false))
            await render("track-two-spellings-corrected", .sample(
                subject: NameCorrectionSubject(kind: .track, artist: "Artist A", name: "Song Two"), text: "Song Two",
                spellings: [("Song TWO", 31), ("Song two", 4)], hasCorrection: true))
            await render("album-refused", .sample(
                subject: NameCorrectionSubject(kind: .album, artist: "Artist A", name: "AlbumOne"), text: "Album One",
                spellings: [("AlbumOne", 192)], hasCorrection: false))
            print("[LayoutSnapshots] name correction sheet snapshots written to \(folder)")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_TIMELINEHEADER=<folder>`: the real Timeline page (its header with the Metric toggle) at a few widths, dark.
    @MainActor
    private static func snapshotTimelineHeader(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for width in [1300, 800, 520, 380] as [CGFloat] {
                let view = TimelineView(modelContainer: container, settings: ChartDateSettings(), isActive: true, navigation: DetailNavigationCoordinator(origin: .timeline))
                    .frame(width: width, height: 420)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .modelContainer(container)
                    .environment(LovedTracksStore()).environment(FlaggedTracksStore()).environment(PopularityStore()).environment(LibraryGapBadgeStore())
                    .environment(\.colorScheme, .dark)
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "timeline-\(Int(width)).png"))
                }
            }
            print("[LayoutSnapshots] timeline header snapshots written to \(folder)")
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_OVERVIEWHEADER=<folder>`: the Overview's real header (the Period, Compare and Metric controls) hosted in the same
    /// structure as the page, driven through window resizes and a tab hide/show, writing a PNG for each step and measuring the native Metric
    /// control against its intrinsic width. Exits non-zero if the control is ever narrower than it needs to be (its labels would be cut to "S…").
    @MainActor
    private static func snapshotOverviewHeader(into folder: String) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            @MainActor func segmented(in view: NSView) -> [NSSegmentedControl] {
                var found: [NSSegmentedControl] = []
                if let control = view as? NSSegmentedControl { found.append(control) }
                for child in view.subviews { found += segmented(in: child) }
                return found
            }
            var failures = 0
            @MainActor func report(_ label: String, in host: NSView, png: URL) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: png)
                }
                // The Metric toggle is the app's own button bar. A native segmented control in the header is what could be left with a stale,
                // too-small size (labels cut to "S…"), so finding one here is a failure.
                let controls = segmented(in: host)
                if controls.isEmpty {
                    print("PASS  \(label): no native segmented control in the header (host \(Int(host.bounds.width)) pt)")
                } else {
                    failures += controls.count
                    print("FAIL  \(label): \(controls.count) native segmented control(s) in the header, \(Int(controls[0].frame.width)) pt wide, intrinsic \(Int(controls[0].intrinsicContentSize.width))")
                }
            }
            let options = DateRangePresets.build(oldestScrobbleDate: Date(timeIntervalSince1970: 1_500_000_000))
            let settings = ChartDateSettings()
            settings.metric = .scrobbles
            let range = (options.first { $0.id == settings.selectedRangeId } ?? options[0]).range()
            // The page's own structure: a GeometryReader around a ScrollView holding a LazyVStack (or a plain VStack, for comparison).
            struct Page: View {
                let settings: ChartDateSettings
                let options: [DateRangeOption]
                let range: DateRange
                let lazy: Bool
                var body: some View {
                    GeometryReader { geometry in
                        ScrollView {
                            if lazy {
                                LazyVStack(alignment: .leading, spacing: 16) { content }
                            } else {
                                VStack(alignment: .leading, spacing: 16) { content }
                            }
                        }
                        .frame(width: geometry.size.width)
                    }
                }
                @ViewBuilder private var content: some View {
                    OverviewHeader(settings: settings, rangeOptions: options, currentRange: range)
                        .overlay(alignment: .topTrailing) { Button("Share") {}.padding(.top, 6) }
                    ForEach(0..<6, id: \.self) { index in Text("Card \(index)").frame(maxWidth: .infinity, minHeight: 120).background(.quaternary) }
                }
            }
            struct Tabs: View {
                @Bindable var state: OverviewHeaderHarnessState
                let page: Page
                var body: some View {
                    TabView(selection: $state.tab) {
                        NavigationStack { page }.tabItem { Text("Overview") }.tag(0)
                        Text("Other tab").tabItem { Text("Other") }.tag(1)
                    }
                }
            }
            for lazy in [true, false] {
                let kind = lazy ? "lazy" : "plain"
                let page = Page(settings: settings, options: options, range: range, lazy: lazy)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                let state = OverviewHeaderHarnessState()
                let host = NSHostingView(rootView: Tabs(state: state, page: page))
                window.contentView = host
                @MainActor func settle() async { for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() } }
                var step = 0
                @MainActor func shot(_ label: String) async {
                    await settle()
                    step += 1
                    report("\(kind) \(label)", in: host, png: URL(fileURLWithPath: folder).appending(path: "\(kind)-\(String(format: "%02d", step))-\(label.replacingOccurrences(of: " ", with: "-")).png"))
                }
                // Start narrow, as the first tab is built before the window has settled, then grow, shrink and grow again.
                for width in [160, 420, 900, 520, 1100, 380, 900, 1800, 1700, 1650, 1600, 1575, 1550, 1525, 1500, 1450, 1512, 1800, 1560, 1540, 1520, 1800, 1300, 1800] as [CGFloat] {
                    window.setContentSize(NSSize(width: width, height: 700))
                    await shot("width \(Int(width))")
                }
                // Hide the Overview (switch tab), resize while hidden, show it again.
                state.tab = 1
                window.setContentSize(NSSize(width: 560, height: 700))
                await shot("hidden at 560")
                window.setContentSize(NSSize(width: 1000, height: 700))
                state.tab = 0
                await shot("shown at 1000")
                // The metric changes (what the toggle does).
                settings.metric = .timeListened
                await shot("metric time listened")
                settings.metric = .scrobbles
                window.setContentSize(NSSize(width: 700, height: 700))
                await shot("metric scrobbles 700")
                // Around the width where the header switches between one row and two, change what the Period and Compare controls say.
                var sweepSteps = 0
                for width in [930, 950, 970, 990, 1010, 1030, 1100, 1250] as [CGFloat] {
                    window.setContentSize(NSSize(width: width, height: 700))
                    for option in options.prefix(8) {
                        for mode in ChartCompareMode.allCases {
                            settings.selectedRangeId = option.id
                            settings.compareMode = mode
                            settings.metric = sweepSteps % 2 == 0 ? .scrobbles : .timeListened
                            sweepSteps += 1
                            for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded() }
                            for _ in segmented(in: host) {
                                failures += 1
                                print("FAIL  \(kind) sweep width \(Int(width)) \(option.id) \(mode.rawValue): a native segmented control is back")
                            }
                        }
                    }
                    // Leave the page and come back at this width.
                    state.tab = 1
                    try? await Task.sleep(for: .milliseconds(100))
                    state.tab = 0
                    for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(60)); host.layoutSubtreeIfNeeded() }
                    for _ in segmented(in: host) {
                        failures += 1
                        print("FAIL  \(kind) sweep width \(Int(width)) after tab switch: a native segmented control is back")
                    }
                }
                print("      \(kind): swept \(sweepSteps) settings at 8 widths")
            }
            print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_KEYMODE=<folder>`: the welcome screen with and without a built-in key, the Settings › Sync account section
    /// for an account on the built-in key and on an own key, and the one-time offer strip, light and dark, at a few widths. The Keychain
    /// is replaced by stubs, so nothing real is read.
    @MainActor
    private static func snapshotKeyMode(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let pair = LastfmBuiltInKey.Pair(key: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", secret: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb")
            let own = LastfmCredentials(username: "listener", apiKey: "cccccccccccccccccccccccccccccccc", apiSecret: nil, sessionKey: nil)
            func install(_ credentials: LastfmCredentials?) {
                let data = credentials.flatMap { try? LastfmCredentialsStore.encodedForStorage($0) }
                LastfmCredentialsStore.useRawReaderForTesting { (data == nil ? errSecItemNotFound : errSecSuccess, data) }
            }
            @MainActor func render(_ name: String, _ make: () -> AnyView, widths: [CGFloat], height: CGFloat) async {
                for width in widths {
                    for dark in [true, false] {
                        let host = NSHostingView(rootView: make().frame(width: width, height: height).environment(\.colorScheme, dark ? .dark : .light))
                        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
                        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        window.contentView = host
                        for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                            host.cacheDisplay(in: host.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appending(path: "\(name)-\(Int(width))-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
            }
            // Welcome: a built-in key (username only), and a build without one (asks for the key).
            LastfmBuiltInKey.useForTesting(.pair(pair)); install(nil)
            await render("welcome-builtin", { AnyView(WelcomeView(onSkip: {})) }, widths: [900, 520], height: 760)
            LastfmBuiltInKey.useForTesting(.unavailable)
            await render("welcome-nokey", { AnyView(WelcomeView(onSkip: {})) }, widths: [900], height: 860)
            // Settings › Sync: an account on the built-in key, and one on an own key (with the offer).
            LastfmBuiltInKey.useForTesting(.pair(pair))
            install(.builtIn(username: "listener"))
            await render("settings-builtin", { AnyView(SyncSetupView()) }, widths: [620], height: 720)
            install(own)
            await render("settings-ownkey", { AnyView(SyncSetupView()) }, widths: [620], height: 800)
            // The one-time offer strip.
            let history = HistoryStatus(container: container)
            await render("offer-strip", { AnyView(BuiltInKeyOfferStrip().environment(history)) }, widths: [1100, 700, 440], height: 70)
            LastfmBuiltInKey.useForTesting(.none)
            exit(0)
        }
    }

    /// `SCROBLYTICS_LAYOUT_SNAPSHOT_EDITION=<folder>`: the Fix album match sheet with its "Count this edition on its own" choice, for an
    /// album with two edition names and for an edition already counted on its own, in light and dark.
    @MainActor
    private static func snapshotEditionSheet(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let base = Date(timeIntervalSince1970: 1_700_000_000)
            let standard = "Album Name", deluxe = "Album Name (25th Anniversary Edition)"
            let plays = (0..<6).map { i in ScrobbleSnapshot(artistName: "Artist A", albumName: i < 3 ? standard : deluxe, trackName: "Track \(i)", imageURL: nil, playedAt: base.addingTimeInterval(Double(i) * 60)) }
            let merged = AlbumTurnoverEngine.buildAlbumGroups(from: plays)[0]
            let separate = AlbumTurnoverEngine.buildAlbumGroups(from: plays, separateEditions: [TextNormalization.editionIdentityKey(artist: "Artist A", album: deluxe)]).first { $0.editionKey != nil }!
            for width in [900, 560, 420] as [CGFloat] {
                for dark in [true, false] {
                    let view = MissingDataRowPreview.view(name: deluxe, detail: "17 played tracks aren’t on the album’s tracklist · counted with 1 other edition name", pending: width == 420)
                        .frame(width: width).environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    window.setContentSize(NSSize(width: width, height: 90))
                    for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: folder).appending(path: "row-\(Int(width))-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
            }
            // An album with a tracklist already saved, which the sheet offers for editing.
            let savedPlays = plays.prefix(3).map { ScrobbleSnapshot(artistName: $0.artistName, albumName: "Saved Album", trackName: $0.trackName, imageURL: nil, playedAt: $0.playedAt) }
            let saved = AlbumTurnoverEngine.buildAlbumGroups(from: savedPlays)[0]
            let savedRow = Album(identityKey: TextNormalization.albumIdentityKey(artist: "Artist A", album: "Saved Album"), title: "Saved Album", normalizedTitle: TextNormalization.normalizeAlbumName("Saved Album"), artist: nil)
            container.mainContext.insert(savedRow)
            try? AlbumMatchFixEngine.applyManual(context: container.mainContext, group: saved, tracks: ["Track 0", "Track 1", "Track 2", "Track 3"])
            for (name, group, opened) in [("merged", merged, deluxe), ("separate", separate, deluxe), ("plain", AlbumTurnoverEngine.buildAlbumGroups(from: Array(plays.prefix(3)))[0], standard), ("saved", saved, "Saved Album")] {
                for dark in [true, false] {
                    let view = AlbumMatchFixView(group: group, openedFrom: opened, modelContext: container.mainContext, client: nil, onResolved: {})
                        .environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingView(rootView: view)
                    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.contentView = host
                    window.setContentSize(NSSize(width: 560, height: 640))
                    for _ in 0..<8 { try? await Task.sleep(for: .milliseconds(150)); host.layoutSubtreeIfNeeded() }
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: folder).appending(path: "sheet-\(name)-\(dark ? "dark" : "light").png"))
                        }
                    }
                }
            }
            exit(0)
        }
    }

    /// Overview's "Almost there" cards: eight candidates, drawn at three window widths in light and dark (at most two rows each).
    @MainActor
    private static func snapshotAlmostThere(into folder: String, container: ModelContainer) {
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let items: [MilestoneUpcoming] = [
                MilestoneUpcoming(entity: .artist, artist: nil, name: "Artist A", album: nil, imageURL: nil, current: 249, next: 250, remaining: 1, etaDays: 2),
                MilestoneUpcoming(entity: .album, artist: "Artist B & Artist C", name: "A Rather Long Album Title", album: nil, imageURL: nil, current: 99, next: 100, remaining: 1, etaDays: 3),
                MilestoneUpcoming(entity: .track, artist: "Artist D", name: "Track One", album: "Album", imageURL: nil, current: 499, next: 500, remaining: 1, etaDays: 4),
                MilestoneUpcoming(entity: .track, artist: "Artist E", name: "Track Two", album: "Album", imageURL: nil, current: 99, next: 100, remaining: 1, etaDays: 6),
                MilestoneUpcoming(entity: .album, artist: "Artist F", name: "Album Two", album: nil, imageURL: nil, current: 999, next: 1000, remaining: 1, etaDays: 9),
                MilestoneUpcoming(entity: .track, artist: "Artist G", name: "Track Three", album: "Album", imageURL: nil, current: 249, next: 250, remaining: 1, etaDays: 12),
                MilestoneUpcoming(entity: .track, artist: "Artist H", name: "Track Four", album: "Album", imageURL: nil, current: 99, next: 100, remaining: 1, etaDays: 20),
                MilestoneUpcoming(entity: .artist, artist: nil, name: "Artist I", album: nil, imageURL: nil, current: 99, next: 100, remaining: 1, etaDays: nil),
            ]
            let almost = MilestonesEngine.almostThere(from: items)
            for width in [1100, 800, 500] as [CGFloat] {
                for dark in [true, false] {
                    let section = NavigationStack {
                        AlmostMilestonesSection(milestones: almost, columnCount: AlmostMilestonesSection.columnCount(forWidth: width))
                            .padding(16)
                    }
                    await DetailSnapshots.render(
                        section, width: width, dark: dark, container: container,
                        to: URL(fileURLWithPath: folder).appending(path: "almost-\(Int(width))-\(dark ? "dark" : "light").png")
                    )
                }
            }
            exit(0)
        }
    }
}
#endif
