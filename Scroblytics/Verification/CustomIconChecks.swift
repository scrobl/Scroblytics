import AppKit
import Foundation
import SwiftData
import SwiftUI

#if DEBUG
/// `SCROBLYTICS_CUSTOMICONS_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): which items each custom icon marks, on made-up
/// plays and data; the saved icons, their order and their backup; the background store (nothing computed without icons, bursts coalesced,
/// saved matches shown at once). On a copy of a library it also proves that loading only what a rule needs gives every Query field the
/// same values as loading everything, and that each icon marks exactly the rows Query lists for the same rule. Exits 0 on success.
enum CustomIconChecks {
    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_CUSTOMICONS_CHECK"] != nil else { return }
        Task { @MainActor in
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            matching(check)
            albumLovedRatio(check)
            symbols(check)
            rows(check)
            narrowRows(check)
            do {
                try await playlists(check)
                try library(check)
                try await store(check)
                try await editorCount(check)
                try await tooltips(check)
                try await realLibrary(container, check)
            } catch {
                check("no errors", false, "\(error)")
            }
            print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
            exit(failures == 0 ? 0 : 1)
        }
    }

    private typealias Check = (String, Bool, String) -> Void

    private static func tagRule(_ tag: String, field: String = "myTags") -> QueryCondition {
        QueryCondition(field, .tagsIsAny, [.tags(normalizing: [tag])])
    }

    private static func icon(
        _ name: String, _ groups: [[QueryCondition]], target: QueryTarget = .track, enabled: Bool = true, order: Int = 0
    ) -> CustomIconDefinition {
        CustomIconDefinition(
            name: name, symbol: "star.fill", colorHex: "#8E5CF7", rule: CustomIconDefinition.rule(target: target, groups: groups),
            isEnabled: enabled, sortOrder: order
        )
    }

    // MARK: - Matching

    @MainActor
    private static func matching(_ check: Check) {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var clock = 0.0
        var history: [ScrobbleSnapshot] = []
        func play(_ artist: String, _ album: String, _ track: String, times: Int) {
            for _ in 0..<times {
                clock += 600
                history.append(ScrobbleSnapshot(artistName: artist, albumName: album, trackName: track, imageURL: nil, playedAt: start.addingTimeInterval(clock)))
            }
        }
        play("Artist A", "Album One", "Song One", times: 3)
        play("Artist A", "Album One", "Song Two", times: 1)
        play("Artist B", "Concert Album", "Song Three", times: 2)
        play("Artist C", "Album Three", "Song Four", times: 1)

        var snapshots = QuerySnapshots()
        snapshots.entityTags.personalSynced = true
        snapshots.entityTags.personal[EntityTagKey.make(kind: .track, artist: "Artist A", name: "Song One")] = ["explicit"]
        snapshots.entityTags.personal[EntityTagKey.make(kind: .album, artist: "Artist B", name: "Concert Album")] = ["live"]
        snapshots.entityTags.personal[EntityTagKey.make(kind: .artist, artist: "Artist C", name: nil)] = ["instrumental"]
        snapshots.lovedKeys = [TextNormalization.lovedKey(artist: "Artist A", track: "Song Two")]
        snapshots.flaggedKeys = [TextNormalization.lovedKey(artist: "Artist B", track: "Song Three")]

        func song(_ artist: String, _ title: String) -> String { CustomIconKey.track(artist: artist, title: title) }
        let one = song("Artist A", "Song One"), two = song("Artist A", "Song Two"), three = song("Artist B", "Song Three"), four = song("Artist C", "Song Four")
        let atLeastTwo = QueryCondition("plays", .greaterThanOrEqual, [.number(2)])
        let loved = QueryCondition("loved", .isTrue)
        let cases: [(String, CustomIconDefinition, Set<String>)] = [
            ("a tag on the song", icon("1", [[tagRule("explicit")]]), [one]),
            ("a tag on its album", icon("2", [[tagRule("live")]]), [three]),
            ("a tag on its artist", icon("3", [[tagRule("instrumental")]]), [four]),
            ("loved", icon("4", [[loved]]), [two]),
            ("flagged", icon("5", [[QueryCondition("flagged", .isTrue)]]), [three]),
            ("a number of plays", icon("6", [[atLeastTwo]]), [one, three]),
            ("every condition of a group", icon("7", [[atLeastTwo, tagRule("explicit")]]), [one]),
            ("any group", icon("8", [[loved], [tagRule("instrumental")]]), [two, four]),
            ("no conditions marks nothing", icon("9", []), []),
        ]
        let albums = icon("albums", [[atLeastTwo]], target: .album)
        let artists = icon("artists", [[atLeastTwo]], target: .artist)
        let broken = icon("broken", [[QueryCondition("noSuchField", .isTrue)]])
        let unreadable = CustomIconDefinition(name: "newer", symbol: "star", colorHex: "#000000", rule: nil)
        let off = icon("off", [[loved]], enabled: false)
        let result = CustomIconEngine.compute(cases.map(\.1) + [albums, artists, broken, unreadable, off], history: history, snapshots: snapshots)
        for (label, definition, expected) in cases {
            check(label, result.marks.matches[definition.id] == expected, "\(String(describing: result.marks.matches[definition.id]))")
        }
        check("an album icon marks albums", result.marks.matches[albums.id] == [
            CustomIconKey.album(artist: "Artist A", album: "Album One"), CustomIconKey.album(artist: "Artist B", album: "Concert Album"),
        ], "")
        check("an artist icon marks artists", result.marks.matches[artists.id] == [CustomIconKey.artist("Artist A"), CustomIconKey.artist("Artist B")], "")
        check("an album’s row shows only album icons, whatever the capitals", result.marks.icons(for: .album, key: CustomIconKey.make(.album, artist: "ARTIST A", name: "album one"), in: [albums, artists, cases[0].1]).map(\.name) == ["albums"], "")
        check("an artist’s row shows only artist icons", result.marks.icons(for: .artist, key: CustomIconKey.make(.artist, artist: "artist b", name: "artist b"), in: [albums, artists, cases[0].1]).map(\.name) == ["artists"], "")
        let byAlbum = icon("album tag", [[tagRule("live")]], target: .album), byArtist = icon("artist tag", [[tagRule("instrumental")]], target: .album)
        let albumTagOnArtists = icon("album tag, artists", [[tagRule("live")]], target: .artist), artistTag = icon("artist tag, artists", [[tagRule("instrumental")]], target: .artist)
        let tagged = CustomIconEngine.compute([byAlbum, byArtist, albumTagOnArtists, artistTag], history: history, snapshots: snapshots).marks.matches
        check("a tag on an album marks the album", tagged[byAlbum.id] == [CustomIconKey.album(artist: "Artist B", album: "Concert Album")], "")
        check("and not its artist", tagged[albumTagOnArtists.id] == [], "")
        check("a tag on an artist marks the artist and their albums", tagged[artistTag.id] == [CustomIconKey.artist("Artist C")] && tagged[byArtist.id] == [CustomIconKey.album(artist: "Artist C", album: "Album Three")], "")

        // Changing what an icon applies to.
        var trip = QueryCondition("inPlaylist", .isTrue)
        trip.field.parameters[QueryFieldRegistry.playlistParameterID] = .text("Road Trip")
        let written = [[loved, atLeastTwo], [trip]]
        let forAlbums = CustomIconEngine.conditions(written, for: .album)
        check("conditions an album doesn’t have are left out and counted", forAlbums.groups == [[atLeastTwo]] && forAlbums.leftOut == 2, "\(forAlbums.leftOut)")
        check("and for songs nothing is", CustomIconEngine.conditions(written, for: .track).groups == written && CustomIconEngine.conditions(written, for: .track).leftOut == 0, "")
        check("tags and plays carry over to artists", CustomIconEngine.conditions([[tagRule("live"), atLeastTwo]], for: .artist).leftOut == 0, "")
        check("a various-artists album has no Tags item", ItemTagsSubject(kind: .album, artist: TextNormalization.variousArtistsLabel, album: "Album One", track: nil) == nil
              && ItemTagsSubject(kind: .album, artist: "Artist A", album: "Album One", track: nil)?.name == "Album One"
              && ItemTagsSubject(kind: .artist, artist: "Artist A", album: nil, track: nil)?.name == "Artist A", "")
        check("a rule that can't run is reported, not guessed", result.broken == [broken.id, unreadable.id], "\(result.broken.count)")
        check("an icon that is off is not run", result.marks.matches[off.id] == nil, "")
        check("a key ignores case and surrounding spaces", CustomIconKey.track(artist: "  artist a ", title: "SONG ONE ") == one, "")

        // Which icons a row shows, in list order.
        let first = cases[0].1, sixth = cases[5].1
        check("a row's icons come in list order", result.marks.icons(for: .track, key: one, in: [sixth, first, albums, off]).map(\.name) == ["6", "1"], "")
        var turnedOff = first
        turnedOff.isEnabled = false
        check("an icon that is off is not shown", result.marks.icons(for: .track, key: one, in: [turnedOff, sixth]).map(\.name) == ["6"], "")

        check("a tag rule loads only tags", CustomIconInputs.needed(for: [cases[0].1]) == .tags, "")
        check("a plays rule loads nothing extra", CustomIconInputs.needed(for: [sixth]) == [], "")
        check("several rules load what they use between them", CustomIconInputs.needed(for: [cases[0].1, cases[3].1, cases[4].1]) == [.tags, .loved, .flags], "")
        check("a field nobody listed loads everything", CustomIconInputs.needed(for: [broken]) == .all, "")
        check("an icon that is off loads nothing", CustomIconInputs.needed(for: [off]) == [], "")
        let sorted = CustomIconDefinition.rule(target: .track, groups: [[], [loved]])
        check("a rule keeps only its conditions", sorted.groups == [[loved]] && sorted.sorts.isEmpty && sorted.limit == nil, "")
    }

    /// "Album loved ratio" counts every song on the album, not just the ones played.
    @MainActor
    private static func albumLovedRatio(_ check: Check) {
        let songs = (1...7).map { "Song \($0)" }
        let albums = ["One Loved Play", "Mostly Loved", "No Tracklist", "Not Looked Up"]
        let history = albums.enumerated().map { index, album in
            ScrobbleSnapshot(
                artistName: "Artist A", albumName: album, trackName: index == 1 ? "Song 1 (Remastered)" : "Song 1", imageURL: nil,
                playedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 600)
            )
        }
        var turnover = AlbumTurnoverEngine.Snapshot()
        func key(_ album: String) -> String { AlbumTurnoverEngine.tracklistCacheKey(artist: "Artist A", album: album) }
        for album in albums.prefix(2) {
            let titles = album == "Mostly Loved" ? songs.map { $0 + " B" } : songs
            turnover.tracklists[key(album)] = .found(AlbumTracklist(album: album, artist: "Artist A", tracks: titles))
        }
        // "Mostly Loved" lists "Song 1 B" … "Song 7 B"; the one play is a spelling of the first of those.
        turnover.tracklists[key("Mostly Loved")] = .found(AlbumTracklist(album: "Mostly Loved", artist: "Artist A", tracks: ["Song 1"] + songs.dropFirst().map { $0 + " B" }))
        turnover.tracklists[key("No Tracklist")] = .noMatch
        // Loved: the played song as it was played, and five songs of "Mostly Loved" that never were.
        let lovedTitles = ["Song 1", "Song 1 (Remastered)"] + (2...6).map { "Song \($0) B" }
        var snapshots = QuerySnapshots(turnoverGroups: TurnoverGroupCache())
        snapshots.turnover = turnover
        snapshots.lovedKeys = Set(lovedTitles.map { TextNormalization.lovedKey(artist: "Artist A", track: $0) })

        var spec = QuerySpec(target: .album)
        spec.columns = [QueryFieldRef("albumLovedRatio")]
        var values: [String: String] = [:]
        if let validated = try? spec.validate(against: .standard) {
            let run = QueryRun(target: .album, asOf: Date(), scrobbles: history, allTimeScrobbles: history, snapshots: snapshots)
            let result = QueryEngine.evaluate(validated, run: run)
            for row in result.rows {
                switch result.columns.first.flatMap({ row.cells[$0.cacheKey] }) {
                case .value(.number(let ratio))?: values[row.id.name] = String(format: "%.3f", ratio)
                case .pending?: values[row.id.name] = "pending"
                default: values[row.id.name] = "none"
                }
            }
        }
        check("one loved play of a seven-song album is one seventh loved", values["One Loved Play"] == "0.143", "\(values)")
        check("loved songs never played count", values["Mostly Loved"] == "0.857", "\(values)")
        check("an album without a tracklist has no ratio", values["No Tracklist"] == "none", "\(values)")
        check("one not looked up yet is pending", values["Not Looked Up"] == "pending", "\(values)")

        let favorites = icon("favorite albums", [[
            QueryCondition("albumLovedRatio", .greaterThan, [.number(0.8)]), QueryCondition("turnoverTracks", .greaterThan, [.number(5)]),
        ]], target: .album)
        let marked = CustomIconEngine.compute([favorites], history: history, snapshots: snapshots).marks.matches[favorites.id]
        check("so a favourite-albums icon marks only the album that is mostly loved", marked == [CustomIconKey.album(artist: "Artist A", album: "Mostly Loved")], "\(String(describing: marked))")
        check("the ratio loads the loved songs and the tracklists", CustomIconInputs.needed(forField: "albumLovedRatio") == [.loved, .turnover], "")
    }

    // MARK: - Symbols and rows

    @MainActor
    private static func symbols(_ check: Check) {
        let refused = CustomIconSymbols.offered.filter { CustomIconSymbols.problem(with: $0, exists: CustomIconImage.exists) != nil }
        check("every offered symbol exists and is allowed", refused.isEmpty && Set(CustomIconSymbols.offered).count == CustomIconSymbols.offered.count, refused.joined(separator: ", "))
        check("every offered colour reads", CustomIconSymbols.colors.allSatisfy { ShareColor(hex: $0)?.hex == $0 }, "")
        func problem(_ name: String) -> String? { CustomIconSymbols.problem(with: name, exists: CustomIconImage.exists) }
        check("the app’s own marks can be chosen, with a note", ["heart", "heart.fill", "flag.fill", "diamond.fill"].allSatisfy { problem($0) == nil && CustomIconSymbols.appUse(of: $0) != nil } && CustomIconSymbols.appUse(of: "star.fill") == nil, "")
        check("Apple’s product symbols can be chosen", problem("iphone") == nil && problem("icloud.fill") == nil, "")
        check("a name that isn’t a symbol is refused", problem("not.a.symbol.name") != nil, "")
        check("another real symbol is accepted", problem("bird.fill") == nil, problem("bird.fill") ?? "")

        let catalog = SymbolCatalog.system
        check("this Mac’s symbol list reads", !catalog.isEmpty, "")
        func first(_ text: String, _ count: Int = 6) -> [String] { Array(catalog.search(text).prefix(count)) }
        check("an exact word of a name finds it", first("run").contains("figure.run"), "\(first("run"))")
        check("an everyday word finds its symbols", first("workout").first == "dumbbell.fill" && first("christmas").first == "gift.fill", "\(first("workout")) \(first("christmas"))")
        check("a word half typed finds them too", first("christm").first == "gift.fill", "\(first("christm"))")
        check("Apple’s own search words count", catalog.search("party", limit: 500).contains("fireworks"), "")
        check("a word is matched from its start", !catalog.search("rain", limit: 500).contains("brain"), "")
        check("every word has to be answered", catalog.search("figure run").allSatisfy { $0.contains("figure") } && catalog.search("run zzzzqq").isEmpty, "")
        check("the app’s own marks can be found", first("heart").contains("heart.fill") && first("flag").contains("flag.fill") && first("diamond").contains("diamond.fill"), "\(first("heart"))")
        check("a restricted symbol carries Apple’s note", catalog.note(for: "iphone")?.contains("iPhone") == true && catalog.note(for: "star.fill") == nil, catalog.note(for: "iphone") ?? "none")
        check("no preset symbol is restricted", CustomIconSymbols.offered.allSatisfy { catalog.note(for: $0) == nil }, "")
        let missing = Set(SymbolCatalog.everyday.values.joined()).filter { !CustomIconImage.exists($0) }
        check("every everyday symbol exists", missing.isEmpty, missing.sorted().joined(separator: ", "))
        check("a name suggests symbols", catalog.suggestions(for: "Running").first == "figure.run" && catalog.suggestions(for: "").isEmpty, "\(catalog.suggestions(for: "Running"))")
        let none = SymbolCatalog.load(from: URL(fileURLWithPath: "/nonexistent"))
        check("without the symbol list the search is empty, not broken", none.isEmpty && none.search("run").isEmpty && none.note(for: "iphone") == nil, "")
    }

    /// Any file that draws a heart or a flag of its own must also draw the person's icons, or be listed here with why not.
    private static func rows(_ check: Check) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let excused: [String: String] = [
            "DetailPages/DetailHeaderCard.swift": "the love button; the header's marks come from TrackFlaggedIndicator",
            "Query/QueryTable.swift": "the Loved and Flagged columns; the name cell draws the marks",
            "Tools/LovedStatusAuditView.swift": "compares loved status between two services",
        ]
        var drawing: [String] = []
        var missing: [String] = []
        let files = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") } ?? []
        for file in files where !file.hasPrefix("Verification/") && !file.hasPrefix("Help/") && !file.hasPrefix("Sharing/") {
            guard let source = try? String(contentsOf: root.appending(path: file), encoding: .utf8),
                  source.contains("Image(systemName: \"heart.fill\"") || source.contains("Image(systemName: \"flag.fill\"")
                    || source.contains("Image(systemName: loved ? \"heart.fill\"") else { continue }
            drawing.append(file)
            if !source.contains("CustomTrackIcons(") && excused[file] == nil { missing.append(file) }
        }
        check("no list draws a heart or flag without the icons", missing.isEmpty && drawing.count >= 2, "\(missing.joined(separator: ", ")) of \(drawing.count)")

        // The same for albums and artists: a file that offers an album’s or artist’s right-click menu lists them.
        let songsOnly: [String: String] = [
            "Tools/GoalsView.swift": "lists songs; the artist’s picture stands in where a song has none",
            "DetailPages/AlbumTrackTable.swift": "an album’s songs",
        ]
        var listing: [String] = []
        var unmarked: [String] = []
        for file in files where !file.hasPrefix("Verification/") {
            guard let source = try? String(contentsOf: root.appending(path: file), encoding: .utf8), source.contains(".entityContextMenu("),
                  source.contains("ImageTarget(kind: .album") || source.contains("ImageTarget(kind: .artist") || source.contains("PopularityMarker(entity") else { continue }
            listing.append(file)
            if !source.contains("CustomItemIcons(") && songsOnly[file] == nil { unmarked.append(file) }
        }
        check("no list of albums or artists is without their icons", unmarked.isEmpty && listing.count >= 8, "\(unmarked.joined(separator: ", ")) of \(listing.count)")
    }

    /// Every icon in a wide row; in a narrow one they go from the right, before the name is shortened. Each has its own colour, so a
    /// picture of the row says which are drawn.
    @MainActor
    private static func narrowRows(_ check: Check) {
        let colors = ["#FF0000", "#00FF00", "#0000FF", "#FF00FF", "#00FFFF", "#FFFF00"]
        let icons = colors.enumerated().map { index, color in
            CustomIconDefinition(name: "Icon \(index + 1)", symbol: "square.fill", colorHex: color, rule: CustomIconDefinition.rule(target: .track, groups: []))
        }
        let title = Text("Song Title of Some Length").font(.system(size: 13)).lineLimit(1)
        func row(width: CGFloat) -> some View {
            HStack(spacing: 4) {
                title
                CustomIconStrip(icons: icons, font: .system(size: 13)).layoutPriority(CustomTrackIcons.layoutPriority)
            }
            .frame(width: width, alignment: .leading)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        }
        func picture(_ view: some View) -> NSBitmapImageRep? {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return renderer.cgImage.map(NSBitmapImageRep.init(cgImage:))
        }
        /// Which of the six colours the picture has, as their numbers from 1.
        func drawn(_ width: CGFloat) -> [Int] {
            guard let image = picture(row(width: width)) else { return [-1] }
            var found: Set<Int> = []
            for x in 0..<image.pixelsWide {
                for y in 0..<image.pixelsHigh {
                    guard let pixel = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let on = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { $0 > 0.75 ? 1 : $0 < 0.35 ? 0 : -1 }
                    if let index = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 0, 1], [0, 1, 1], [1, 1, 0]].firstIndex(of: on) { found.insert(index + 1) }
                }
            }
            return found.sorted()
        }
        let name = picture(title.fixedSize()).map { CGFloat($0.pixelsWide) / 2 } ?? 0
        check("a wide row draws every icon", drawn(name + 200) == [1, 2, 3, 4, 5, 6], "\(drawn(name + 200))")
        let steps = stride(from: name + 140, through: name - 40, by: -4).map { drawn($0) }
        check("narrowing a row cuts icons from the right, never from the middle or the left", steps.allSatisfy { $0 == Array(1..<($0.count + 1)) }, "\(steps.map(\.count))")
        check("fewer icons as it narrows, one at a time down to none", steps.map(\.count) == steps.map(\.count).sorted(by: >) && Set(steps.map(\.count)) == Set(0...6), "\(steps.map(\.count))")
        // A name that is whole keeps its width: with room for it and some icons, the icons are what gave way.
        check("icons give way before the name does", drawn(name + 4) == [] && drawn(name + 70).count >= 2 && drawn(name + 70).count < 6, "\(drawn(name + 4)) \(drawn(name + 70))")
    }

    /// The editor's count is the engine's.
    @MainActor
    private static func editorCount(_ check: Check) async throws {
        let container = try memoryContainer()
        let context = container.mainContext
        for (index, name) in ["Song One", "Song One", "Song Two", "Song Three", "Song Three", "Song Three"].enumerated() {
            let played = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 600)
            context.insert(Scrobble(artistName: "Artist A", albumName: "Album One", trackName: name, imageURL: nil, playedAt: played, lastConfirmedAt: played))
        }
        try context.save()
        let rule = CustomIconDefinition.rule(target: .track, groups: [[QueryCondition("plays", .greaterThanOrEqual, [.number(2)])]])
        let preview = try await CustomIconEngine.preview(rule, container: container, popularity: .empty)
        check("the editor counts what the rule marks", preview.count == 2, "\(preview.count)")
        check("and names the most played first", preview.examples == ["Song Three (Artist A)", "Song One (Artist A)"], preview.examples.joined(separator: ", "))
        check("with nothing left to look up", preview.pending == nil, preview.pending ?? "")
        for (target, example) in [(QueryTarget.album, "Album One (Artist A)"), (.artist, "Artist A")] {
            let rule = CustomIconDefinition.rule(target: target, groups: [[QueryCondition("plays", .greaterThanOrEqual, [.number(2)])]])
            let preview = try await CustomIconEngine.preview(rule, container: container, popularity: .empty)
            check("and for \(target.iconNoun(2))", preview.count == 1 && preview.examples == [example], "\(preview.count) \(preview.examples)")
        }
    }

    // MARK: - Apple Music playlists

    private final class FakeMusic: @unchecked Sendable {
        private let lock = NSLock()
        private var running = true
        private var held: [AppleMusicPlaylistInfo] = []
        private var tracks: [String: [AppleMusicTrack]] = [:]

        func set(running: Bool) { lock.withLock { self.running = running } }
        func set(_ playlists: [(String, String, Bool, [(String, String)])]) {
            lock.withLock {
                held = playlists.map { AppleMusicPlaylistInfo(id: $0.0, name: $0.1, isSmart: $0.2) }
                tracks = Dictionary(uniqueKeysWithValues: playlists.map { item in
                    (item.0, item.3.map { AppleMusicTrack(name: $0.1, artist: $0.0, album: "Album One", duration: 200) })
                })
            }
        }

        var reading: ApplePlaylistReading {
            ApplePlaylistReading(
                isRunning: { self.lock.withLock { self.running } },
                list: { self.lock.withLock { self.held } },
                songs: { id in self.lock.withLock { self.tracks[id] ?? [] } }
            )
        }
    }

    @MainActor
    private static func playlists(_ check: Check) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "playlists-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "playlists.json")
        let music = FakeMusic()
        music.set([
            ("1", "Road Trip", false, [("Artist A", "Song One"), ("artist b", "SONG THREE")]),
            ("2", "Favourites", true, [("Artist A", "Song Two")]),
            ("3", "road trip", false, [("Artist C", "Song Four")]),
        ])
        music.set(running: false)
        let store = ApplePlaylistStore(reading: music.reading, url: url)
        await store.read(["Road Trip"])
        check("with Music closed nothing is read, and it says why", store.file.names.isEmpty && store.problem != nil && store.status(of: "Road Trip") == .unread, "")
        music.set(running: true)
        await store.read(["road trip "])
        check("a read keeps the names and the songs asked for", store.file.names.count == 3 && store.file.members.keys.sorted() == ["road trip"] && store.problem == nil, "")
        check("two playlists of one name count as one", store.file.members["road trip"]?.count == 3, "")
        check("a name that isn’t in Music is missing", store.status(of: "Gym") == .missing && store.status(of: "ROAD TRIP") == .read && store.status(of: "Favourites") == .unread, "")
        let saved = ApplePlaylistStore(reading: music.reading, url: url).file
        check("the read is saved", saved.names == store.file.names && saved.members == store.file.members && saved.readAt != nil, "")

        let history = ["Song One", "Song Two", "Song Three", "Song Four"].enumerated().map { index, name in
            ScrobbleSnapshot(
                artistName: ["Artist A", "Artist A", "Artist B", "Artist C"][index], albumName: "Album One", trackName: name,
                imageURL: nil, playedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 600)
            )
        }
        func condition(_ playlist: String, is op: QueryOperator = .isTrue) -> QueryCondition {
            var condition = QueryCondition("inPlaylist", op)
            condition.field.parameters["playlist"] = .text(playlist)
            return condition
        }
        var snapshots = QuerySnapshots()
        snapshots.playlists = ApplePlaylistsSnapshot(file: store.file)
        let inIt = icon("in", [[condition("Road Trip")]])
        let outOfIt = icon("out", [[condition("Road Trip", is: .isFalse)]])
        let unread = icon("unread", [[condition("Favourites")]])
        let unreadOut = icon("unread out", [[condition("Favourites", is: .isFalse)]])
        let result = CustomIconEngine.compute([inIt, outOfIt, unread, unreadOut], history: history, snapshots: snapshots)
        func song(_ artist: String, _ title: String) -> String { CustomIconKey.track(artist: artist, title: title) }
        check("a rule marks the playlist’s songs, ignoring capitals", result.marks.matches[inIt.id] == [song("Artist A", "Song One"), song("Artist B", "Song Three"), song("Artist C", "Song Four")], "\(result.marks.count(inIt.id))")
        check("“is no” marks the rest", result.marks.matches[outOfIt.id] == [song("Artist A", "Song Two")], "\(result.marks.count(outOfIt.id))")
        check("a playlist not yet read marks nothing either way", result.marks.matches[unread.id] == [] && result.marks.matches[unreadOut.id] == [], "")
        check("a playlist rule loads only playlists", CustomIconInputs.needed(for: [inIt]) == .playlists, "")
        check("a playlist rule is valid in Query and says which", (try? CustomIconEngine.registry.resolve(condition("Road Trip").field, target: .track).title) == "In Apple Music playlist · Road Trip", "")

        music.set([("1", "Road Trip", false, [("Artist A", "Song Two")])])
        await store.read()
        check("reading again follows the playlist", store.file.members["road trip"]?.map(\.title) == ["Song Two"], "")
        music.set([])
        await store.read()
        check("a deleted playlist is dropped, not kept empty", store.file.members.isEmpty, "")
    }

    // MARK: - Saved icons and backup

    // MARK: - Tooltips

    /// What SwiftUI would show as a tooltip at every point of `view`, found by asking the tooltip manager SwiftUI keeps for the window
    /// (a private class, so a made-up tooltip is looked for first: `nil` means this macOS no longer answers and the result says nothing).
    @MainActor
    private static func tooltips<Content: View>(of view: Content, width: CGFloat, height: CGFloat) async -> Set<String> {
        Set(await tooltipAreas(of: view, width: width, height: height).map(\.text))
    }

    /// Each tooltip SwiftUI would show in `view`, with the area (view coordinates, top left origin) the pointer stays in before it
    /// asks again: a tooltip whose area is the whole view is not shown again when the pointer moves between things inside it.
    @MainActor
    static func tooltipAreas<Content: View>(of view: Content, width: CGFloat, height: CGFloat, step: Double = 3) async -> [(text: String, area: NSRect)] {
        let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .topLeading))
        // SwiftUI sets its tooltips up only once the window is on screen: here it is, but fully transparent and deaf to the mouse.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.acceptsMouseMovedEvents = true
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(120)); host.layoutSubtreeIfNeeded() }
        func move(_ point: NSPoint) {
            if let event = NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ) { window.sendEvent(event) }
        }
        for y in stride(from: 4.0, to: Double(height), by: 24) { for x in stride(from: 4.0, to: Double(width), by: 24) { move(NSPoint(x: x, y: y)) } }
        try? await Task.sleep(for: .milliseconds(150))
        let selector = NSSelectorFromString("dynamicToolTipStringAtPoint:trackingRect:")
        typealias Lookup = @convention(c) (AnyObject, Selector, NSPoint, UnsafeMutablePointer<NSRect>) -> AnyObject?
        var found: [String: NSRect] = [:]
        for area in host.trackingAreas {
            guard let owner = area.owner as? NSObject, owner.responds(to: selector),
                  let implementation = class_getMethodImplementation(type(of: owner), selector) else { continue }
            let lookup = unsafeBitCast(implementation, to: Lookup.self)
            for y in stride(from: 1.0, to: Double(height), by: step) {
                for x in stride(from: 1.0, to: Double(width), by: step) {
                    var rect = NSRect.zero
                    if let text = lookup(owner, selector, NSPoint(x: x, y: y), &rect) { found["\(text)"] = rect }
                }
            }
        }
        return found.map { (text: $0.key, area: $0.value) }
    }

    /// Pointing at an icon names it, wherever icons are drawn.
    @MainActor
    private static func tooltips(_ check: Check) async throws {
        check("the tooltip probe finds a tooltip it knows is there", await tooltips(of: Text("Hover").help("PROBE-TIP").padding(), width: 200, height: 80).contains("PROBE-TIP"), "")

        let container = try memoryContainer()
        let folder = FileManager.default.temporaryDirectory.appending(path: "customicons-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var songs: Set<String> = [
            CustomIconKey.track(artist: "Artist A", title: "Track Title"),
            CustomIconKey.track(artist: "Artist A", title: "A Song Title Long Enough To Make The Header Wrap Onto A Second Line Here"),
        ]
        for number in 1...12 { songs.insert(CustomIconKey.track(artist: "Artist A", title: "Song \(number)")) }
        let marked = songs
        let compute: CustomIconStore.Compute = { definitions in
            var result = CustomIconEngine.Result()
            for definition in definitions where definition.isEnabled {
                switch definition.rule?.target {
                case .album: result.marks.matches[definition.id] = [CustomIconKey.album(artist: "Artist A", album: "Album Name")]
                case .artist: result.marks.matches[definition.id] = [CustomIconKey.artist("Artist A")]
                default: result.marks.matches[definition.id] = marked
                }
            }
            return result
        }
        try CustomIconLibrary.save(icon("Tip One", [[QueryCondition("loved", .isTrue)]], order: 0), context: container.mainContext)
        try CustomIconLibrary.save(icon("Tip Two", [[QueryCondition("loved", .isTrue)]], order: 1), context: container.mainContext)
        try CustomIconLibrary.save(icon("Tip Album", [[QueryCondition("loved", .isTrue)]], target: .album, order: 2), context: container.mainContext)
        try CustomIconLibrary.save(icon("Tip Artist", [[QueryCondition("loved", .isTrue)]], target: .artist, order: 3), context: container.mainContext)
        let store = CustomIconStore(timing: CustomIconStore.Timing(prompt: .milliseconds(60), atLaunch: .milliseconds(60), backgroundInterval: 1))
        store.start(container: container, compute: compute, cacheURL: folder.appending(path: "CustomIcons.json"))
        try? await Task.sleep(for: .milliseconds(500))
        let expected: Set<String> = ["Tip One", "Tip Two"]

        func inApp<Content: View>(_ content: Content) -> some View {
            content
                .modelContainer(container)
                .environment(PopularityStore())
                .environment(LovedTracksStore())
                .environment(FlaggedTracksStore())
                .environment(LibraryGapBadgeStore())
                .environment(store)
                .environment(\.colorScheme, .light)
        }
        let icons = store.icons(for: .track, artist: "Artist A", name: "Track Title")
        check("the made-up icons are there", icons.map(\.name) == ["Tip One", "Tip Two"], "\(icons.map(\.name))")
        let strip = await tooltips(of: inApp(CustomIconStrip(icons: icons, font: .system(size: 13)).padding(20)), width: 300, height: 80)
        check("an icon strip on its own names each icon", expected.isSubset(of: strip), "\(strip.sorted())")
        let header = await tooltips(of: inApp(DetailSnapshots.trackCard(stats: DetailSnapshots.sampleStats(), facts: []).padding(16)), width: 900, height: 520)
        check("a song page's header names each icon", expected.isSubset(of: header), "\(header.sorted())")
        for width in [900.0, 560.0, 420.0] {
            let track = await tooltips(of: inApp(DetailSnapshots.trackCard(stats: DetailSnapshots.sampleStats(), facts: [], name: "A Song Title Long Enough To Make The Header Wrap Onto A Second Line Here").padding(16)), width: width, height: 560)
            check("a song page's header with a long title names each icon at \(Int(width)) wide", expected.isSubset(of: track), "\(track.sorted())")
            let album = await tooltips(of: inApp(DetailSnapshots.albumCard(stats: DetailSnapshots.sampleStats(), turnover: .ready(DetailSnapshots.sampleTurnover(total: 11, tracks: [.init(title: "Song 1", heardThisCycle: true)]))).padding(16)), width: width, height: 560)
            check("an album page's header names its icon at \(Int(width)) wide", album.contains("Tip Album"), "\(album.sorted())")
            let artist = await tooltips(of: inApp(DetailSnapshots.artistCard(stats: DetailSnapshots.sampleStats()).padding(16)), width: width, height: 560)
            check("an artist page's header names its icon at \(Int(width)) wide", artist.contains("Tip Artist"), "\(artist.sorted())")
        }
        let table = await tooltips(of: inApp(DetailSnapshots.table().padding(16)), width: 900, height: 560)
        check("an album's song table names each icon", expected.isSubset(of: table), "\(table.sorted())")
    }

    @MainActor
    private static func memoryContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(AppSchema.modelTypes), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @MainActor
    private static func library(_ check: Check) throws {
        let container = try memoryContainer()
        let context = container.mainContext
        var first = icon(" First ", [[tagRule("live")]])
        let second = icon("Second", [[QueryCondition("loved", .isTrue)]])
        try CustomIconLibrary.save(first, context: context)
        try CustomIconLibrary.save(second, context: context)
        var saved = CustomIconLibrary.definitions(context: context)
        check("icons are saved in the order added, names trimmed", saved.map(\.name) == ["First", "Second"] && saved.map(\.sortOrder) == [0, 1], "\(saved.map(\.name))")
        check("a rule reads back as it was written", saved.first?.rule == first.rule, "")
        first.name = "Renamed"
        try CustomIconLibrary.save(first, context: context)
        saved = CustomIconLibrary.definitions(context: context)
        check("saving again updates in place", saved.map(\.name) == ["Renamed", "Second"], "\(saved.map(\.name))")
        try CustomIconLibrary.reorder([second.id], context: context)
        check("reordering moves the named icons first", CustomIconLibrary.definitions(context: context).map(\.name) == ["Second", "Renamed"], "")

        let records = try NativeBackupEngine.customIconRecords(context: context)
        let decoded = try JSONDecoder().decode([NativeBackupFormat.CustomIconRecord].self, from: JSONEncoder().encode(records))
        let other = try memoryContainer()
        try NativeBackupEngine.restoreCustomIcons(decoded + decoded, context: other.mainContext)
        check("a backup brings the icons back, once each", CustomIconLibrary.definitions(context: other.mainContext) == CustomIconLibrary.definitions(context: context), "")
        try NativeBackupEngine.restoreCustomIcons(nil, context: other.mainContext)
        check("an older backup leaves the icons alone", CustomIconLibrary.definitions(context: other.mainContext).count == 2, "")

        try CustomIconLibrary.delete(id: second.id, context: context)
        check("deleting removes one icon", CustomIconLibrary.definitions(context: context).map(\.name) == ["Renamed"], "")
    }

    // MARK: - The background store

    private actor Calls {
        private(set) var count = 0
        private(set) var last: [CustomIconDefinition] = []
        func record(_ definitions: [CustomIconDefinition]) { count += 1; last = definitions }
    }

    @MainActor
    private static func store(_ check: Check) async throws {
        let container = try memoryContainer()
        let context = container.mainContext
        let folder = FileManager.default.temporaryDirectory.appending(path: "customicons-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = folder.appending(path: "CustomIcons.json")
        let calls = Calls()
        let key = CustomIconKey.track(artist: "Artist A", title: "Song One")
        let compute: CustomIconStore.Compute = { definitions in
            await calls.record(definitions)
            var result = CustomIconEngine.Result()
            for definition in definitions where definition.isEnabled { result.marks.matches[definition.id] = [key] }
            return result
        }
        let timing = CustomIconStore.Timing(prompt: .milliseconds(60), atLaunch: .milliseconds(60), backgroundInterval: 1)
        func settle() async { try? await Task.sleep(for: .milliseconds(400)) }

        let store = CustomIconStore(timing: timing)
        store.start(container: container, compute: compute, cacheURL: cache)
        await settle()
        var count = await calls.count
        check("with no icons nothing is computed", count == 0 && store.icons(for: .track, artist: "Artist A", name: "Song One").isEmpty, "\(count)")

        var one = icon("One", [[tagRule("live")]])
        let two = icon("Two", [[QueryCondition("loved", .isTrue)]])
        try CustomIconLibrary.save(one, context: context)
        try CustomIconLibrary.save(two, context: context)
        await settle()
        count = await calls.count
        check("adding icons computes once for the burst", count == 1, "\(count)")
        check("a row then shows them", store.icons(for: .track, artist: "artist a", name: "Song One").map(\.name) == ["One", "Two"], "")

        for _ in 0..<20 { store.invalidate() }
        await settle()
        count = await calls.count
        check("many changes at once are one pass", count == 2, "\(count)")

        try CustomIconLibrary.reorder([two.id, one.id], context: context)
        one.name = "Uno"
        try CustomIconLibrary.save(one, context: context)
        await settle()
        count = await calls.count
        check("reordering and renaming recompute nothing", count == 2 && store.icons(for: .track, artist: "Artist A", name: "Song One").map(\.name) == ["Two", "Uno"], "\(count)")

        NotificationCenter.default.post(name: DurationEngine.progressNotification, object: nil)
        await settle()
        count = await calls.count
        check("background lookups no rule uses are ignored", count == 2, "\(count)")
        // The two rules read tags and loved songs, so news of anything else changes nothing.
        for name: Notification.Name in [.applePlaylistsDidChange, .appleMusicDetailsDidUpdate, .libraryGapsDidChange] {
            NotificationCenter.default.post(name: name, object: nil)
        }
        await settle()
        count = await calls.count
        check("so is news about data no rule reads", count == 2, "\(count)")
        for _ in 0..<5 { NotificationCenter.default.post(name: EntityTagsEngine.progressNotification, object: nil) }
        await settle()
        count = await calls.count
        check("a tag sweep's reports are one pass", count == 3, "\(count)")
        NotificationCenter.default.post(name: EntityTagsEngine.progressNotification, object: nil)
        await settle()
        count = await calls.count
        check("and the next waits its turn", count == 3, "\(count)")
        try? await Task.sleep(for: .milliseconds(900))
        count = await calls.count
        check("then runs", count == 4, "\(count)")

        let reopened = CustomIconStore(timing: CustomIconStore.Timing(prompt: .seconds(60), atLaunch: .seconds(60), backgroundInterval: 60))
        reopened.start(container: container, compute: compute, cacheURL: cache)
        check("saved matches show before anything is computed", reopened.icons(for: .track, artist: "Artist A", name: "Song One").map(\.name) == ["Two", "Uno"], "")

        one.rule = CustomIconDefinition.rule(target: .track, groups: [[tagRule("other")]])
        try CustomIconLibrary.save(one, context: context)
        try? await Task.sleep(for: .milliseconds(10))
        check("an edited rule's old matches go at once", store.icons(for: .track, artist: "Artist A", name: "Song One").map(\.name) == ["Two"], "")
        await settle()
        check("and the new ones arrive", store.icons(for: .track, artist: "Artist A", name: "Song One").map(\.name) == ["Two", "Uno"], "")
        try? await Task.sleep(for: .milliseconds(1100))
        let before = await calls.count
        NotificationCenter.default.post(name: .lovedTracksSyncDidFinish, object: nil)
        try? await Task.sleep(for: .milliseconds(1100))
        count = await calls.count
        check("news a rule does read recomputes", count == before + 1, "\(before) then \(count)")
        try CustomIconLibrary.delete(id: two.id, context: context)
        await settle()
        check("a deleted icon is gone", store.icons(for: .track, artist: "Artist A", name: "Song One").map(\.name) == ["Uno"] && store.marks.matches.count == 1, "")
    }

    // MARK: - On a copy of a library

    @MainActor
    private static func realLibrary(_ container: ModelContainer, _ check: Check) async throws {
        guard (try container.mainContext.fetchCount(FetchDescriptor<Scrobble>())) > 0 else { return }
        let history = try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
        let loaded = await QuerySnapshotReader.loadAll(container: container)
        let everything = await QuerySnapshotReader.load(.all, container: container)
        check("loading all parts loads what loadAll does", everything.lovedKeys == loaded.lovedKeys && everything.flaggedKeys == loaded.flaggedKeys, "")

        var narrowed: [Int: QuerySnapshots] = [:]
        let asOf = Date()
        for target in [QueryTarget.track, .album, .artist] {
            let full = QueryRun(target: target, asOf: asOf, scrobbles: history, allTimeScrobbles: history, snapshots: everything)
            var runs: [Int: QueryRun] = [:]
            var different: [String] = []
            var compared = 0
            for field in QueryFieldRegistry.standard.fields(for: target) {
                let inputs = CustomIconInputs.needed(forField: field.id)
                guard inputs != .all, let resolved = try? QueryFieldRegistry.standard.resolve(QueryFieldRef(field.id), target: target) else { continue }
                if narrowed[inputs.rawValue] == nil { narrowed[inputs.rawValue] = await QuerySnapshotReader.load(inputs, container: container) }
                let run = runs[inputs.rawValue] ?? QueryRun(target: target, asOf: asOf, scrobbles: history, allTimeScrobbles: history, snapshots: narrowed[inputs.rawValue]!)
                runs[inputs.rawValue] = run
                compared += 1
                if run.cells(for: resolved, entities: run.evaluationEntities) != full.cells(for: resolved, entities: full.evaluationEntities) {
                    different.append(field.id)
                }
            }
            check("\(target.rawValue)s: \(compared) fields read the same with only their own data loaded", different.isEmpty && compared > 20, different.joined(separator: ", "))
        }

        // Whatever the person's own most used tags are, so none is named here.
        let uses = Dictionary(everything.entityTags.personal.values.flatMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +)
        let tags = uses.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map(\.key)
        let rules: [CustomIconDefinition] = tags.enumerated().map { icon("tag \($0.offset + 1)", [[tagRule($0.element)]]) } + [
            icon("loved", [[QueryCondition("loved", .isTrue)]]), icon("often", [[QueryCondition("plays", .greaterThanOrEqual, [.number(20)])]]),
        ]
        let started = ContinuousClock.now
        let result = try await CustomIconEngine.evaluate(rules, container: container, popularity: .empty)
        print("      \(rules.count) rules over \(history.count) plays took \(ContinuousClock.now - started)")
        for rule in rules {
            let validated = try rule.rule!.validate(against: .standard)
            let rows = try await QueryHeadlessRunner.run(validated, container: container, popularity: nil, history: history).result.rows
            let expected = Set(rows.map { CustomIconKey.track(artist: $0.entity.id.artist, title: $0.entity.id.name) })
            check("“\(rule.name)” marks the songs Query lists (\(expected.count))", result.marks.matches[rule.id] == expected && !expected.isEmpty, "\(result.marks.count(rule.id))")
        }

        for target in [QueryTarget.album, .artist] {
            var others = rules.compactMap { rule -> CustomIconDefinition? in
                let carried = CustomIconEngine.conditions(rule.rule?.groups ?? [], for: target)
                return carried.groups.isEmpty ? nil : icon(rule.name, carried.groups, target: target)
            }
            // The tag they most often put on this kind of item itself, so the tag comparison has something to compare.
            let kind = target == .album ? "album" : "artist"
            let own = Dictionary(everything.entityTags.personal.filter { $0.key.hasPrefix(kind + "\u{241F}") }.values.flatMap { $0 }.map { ($0, 1) }, uniquingKeysWith: +)
            if let tag = own.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key { others.append(icon("own tag", [[tagRule(tag)]], target: target)) }
            let marked = try await CustomIconEngine.evaluate(others, container: container, popularity: .empty)
            for rule in others {
                let validated = try rule.rule!.validate(against: .standard)
                let rows = try await QueryHeadlessRunner.run(validated, container: container, popularity: nil, history: history).result.rows
                let expected = Set(rows.map { CustomIconKey.make(target, artist: $0.entity.id.artist, name: $0.entity.id.name) })
                check("“\(rule.name)” marks the \(target.iconNoun(2)) Query lists (\(expected.count))",
                      marked.marks.matches[rule.id] == expected && (!["often", "own tag"].contains(rule.name) || !expected.isEmpty), "\(marked.marks.count(rule.id))")
            }
        }
    }
}
#endif
