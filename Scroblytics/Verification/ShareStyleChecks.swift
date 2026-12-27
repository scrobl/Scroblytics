import AppKit
import Foundation
import SwiftUI

#if DEBUG
/// The theme and accent of the share cards, run with `SCROBLYTICS_SHARE_CHECK`: the colour arithmetic, what is stored, and every kind of
/// card drawn dark, light and with another accent. `SCROBLYTICS_SHARE_GALLERY=<folder>` writes every kind of card as a PNG so that they
/// can be looked at; `SCROBLYTICS_SHARE_GALLERY_STYLE` draws them in another style.
@MainActor
enum ShareStyleChecks {
    private typealias Sample = (name: String, card: ShareCard, options: ShareOptions, images: [String: NSImage])

    static func run(check: (String, Bool, String) -> Void) async {
        colourChecks(check)
        settingsChecks(check)
        fitChecks(check)
        await cardChecks(check)
    }

    // MARK: A short screen

    private static func fitChecks(_ check: (String, Bool, String) -> Void) {
        func fit(_ preview: CGFloat, _ options: CGFloat, _ room: CGFloat) -> [CGFloat] {
            let heights = SharePopoverFit.heights(preview: preview, options: options, room: room)
            return [heights.preview, heights.options]
        }
        check("with room to spare the Share window is as it was", fit(408, 350, 900) == [408, 350] && fit(510, 470, 980) == [510, 470], "")
        check("a little short, only the preview shrinks", fit(408, 350, 700) == [350, 350] && fit(510, 350, 700) == [350, 350], "\(fit(408, 350, 700))")
        check("shorter still, the preview stops at a size worth seeing and the options scroll", fit(510, 600, 700) == [280, 420], "\(fit(510, 600, 700))")
        check("a preview already small, a wide card’s, is not enlarged", fit(230, 600, 700) == [230, 470], "\(fit(230, 600, 700))")
        check("the options never shrink away", fit(408, 600, 300) == [280, 160], "\(fit(408, 600, 300))")
    }

    // MARK: Colours

    private static func colourChecks(_ check: (String, Bool, String) -> Void) {
        let black = ShareColor(0, 0, 0), white = ShareColor(1, 1, 1)
        check("black on white is the strongest contrast, a colour on itself none", abs(black.contrast(with: white) - 21) < 0.001 && abs(white.contrast(with: white) - 1) < 0.001, "")
        check("a colour is written as #RRGGBB and read back", ShareColor(hex: "#3388FF")?.hex == "#3388FF" && ShareColor(hex: "ffd152")?.hex == "#FFD152", "")
        check("anything else is not a colour", ["", "#12", "#GGGGGG", "red", "#1234567", "+12345"].allSatisfy { ShareColor(hex: $0) == nil }, "")

        let standard = SharePalette()
        check("with nothing chosen the card is dark with the standard gold", standard.style == ShareStyle() && !standard.isLight && standard.accentText == SharePalette.darkGold && standard.accentShape == SharePalette.darkGold, "")
        for theme in ShareTheme.allCases {
            let gold = SharePalette(ShareStyle(theme: theme))
            check("\(theme.label): the standard gold reads on the background", gold.accentText.contrast(with: gold.backdrop) >= 4.5 && gold.accentShape.contrast(with: gold.backdrop) >= 3, "\(gold.accentText.contrast(with: gold.backdrop)) \(gold.accentShape.contrast(with: gold.backdrop))")
            let extremes = ["#FFFFFF", "#000000", "#FFFF00", "#101060", "#FF0000", "#00FF00", "#808080"].compactMap { ShareColor(hex: $0) } + ShareStyle.presets.map(\.color)
            let failing = extremes.filter { colour in
                let palette = SharePalette(ShareStyle(theme: theme, accent: colour))
                return palette.accentText.contrast(with: palette.backdrop) < 4.499 || palette.accentShape.contrast(with: palette.backdrop) < 2.999
            }
            check("\(theme.label): any accent is made readable (white, black, yellow, navy, grey and the offered colours)", failing.isEmpty, failing.map(\.hex).joined(separator: " "))
        }
        let blue = ShareColor(0.36, 0.66, 1.0)
        check("a colour that already reads is used exactly", SharePalette(ShareStyle(accent: blue)).accentText == blue, "")
        let navy = SharePalette(ShareStyle(accent: ShareColor(hex: "#101060"))).accentText
        check("a dark blue is lightened and stays blue", navy.blue > navy.red + 0.1 && navy.blue > navy.green + 0.1, navy.hex)
        let paleYellow = SharePalette(ShareStyle(theme: .light, accent: ShareColor(hex: "#FFFF00"))).accentText
        check("a bright yellow is darkened on the light card and keeps its hue", paleYellow.red == paleYellow.green && paleYellow.blue == 0 && paleYellow.red < 0.7, paleYellow.hex)
    }

    // MARK: What is stored

    private static func settingsChecks(_ check: (String, Bool, String) -> Void) {
        let suite = "scroblytics.share.style.check"
        guard let defaults = UserDefaults(suiteName: suite) else { check("a scratch settings store", false, ""); return }
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        check("nothing stored: dark with the standard gold", ShareSettings.style(defaults: defaults) == ShareStyle(), "")
        defaults.set(ShareTheme.light.rawValue, forKey: ShareSettings.themeKey)
        defaults.set("#3388FF", forKey: ShareSettings.accentKey)
        let stored = ShareSettings.style(defaults: defaults)
        check("a chosen theme and accent are read back", stored.theme == .light && stored.accent?.hex == "#3388FF", "")
        defaults.set("sepia", forKey: ShareSettings.themeKey)
        defaults.set("teal", forKey: ShareSettings.accentKey)
        check("unreadable values fall back to the standard look", ShareSettings.style(defaults: defaults) == ShareStyle(), "")
        check("the standard gold taken from the colour picker is stored as 'standard'", ShareSettings.accentValue(SharePalette.darkGold) == "" && ShareSettings.accentValue(ShareColor(0, 0, 1)) == "#0000FF", "")
        var options = ShareOptions()
        options.style = ShareStyle(theme: .light, accent: ShareColor(0, 0, 1))
        let reread = (try? JSONEncoder().encode(options)).flatMap { try? JSONDecoder().decode(ShareOptions.self, from: $0) }
        check("the look is one choice for all cards: it is not saved with one kind's options", reread?.style == ShareStyle(), "")
    }

    // MARK: Every kind of card

    private static func cardChecks(_ check: (String, Bool, String) -> Void) async {
        var samples: [Sample] = []
        func add(_ name: String, _ card: ShareCard, _ images: [String: NSImage] = [:], _ change: (inout ShareOptions) -> Void = { _ in }) {
            var options = card.defaultOptions
            change(&options)
            samples.append((name, card, options, images))
        }
        let list = ShareCards.topChart(entries: ShareChecks.sampleEntries(), entity: .album, metric: .scrobbles, periodLabel: "Year to date")
        add("list", list)
        add("page", ShareChecks.sampleProfileCard(imageURL: nil))
        var month = ShareChecks.sampleProfileCard(imageURL: nil)
        month.profile?.highlights = [ShareHighlight(role: "Top Artist", title: "Artist A", subtitle: nil, value: "41 plays", imageURL: nil)]
        add("month", month)
        var path = list
        path.tree = ShareTree(steps: (1...4).map { i in ShareTree.Step(chosen: ShareTree.Pick(title: "Song \(i)", artist: "Artist A", imageURL: nil), others: [ShareTree.Pick(title: "Offer \(i)", artist: "Artist B", imageURL: nil)]) })
        add("path", path) { $0.layout = .tree }
        add("window picture", windowCard())
        for (slug, card, images) in await DetailSnapshots.nativeShareCards() { add("chart \(slug)", card, images) { $0.flags["compare"] = true; $0.flags["footnote"] = true } }
        if let (card, images) = ListeningProfileChecks.galleryCard() { add("listening profile", card, images) }
        if let card = SideBySideChecks.sampleShareCard() { add("comparison", card) }
        for (name, card) in goalCards() { add(name, card) { $0.flags["forecasts"] = false } }
        check("there is a sample of every kind of card", samples.count >= 21 && samples.contains { $0.name == "comparison" }, "\(samples.count)")

        var notLight: [String] = [], notDark: [String] = [], sameAccent: [String] = [], changedGoal: [String] = []
        for sample in samples {
            func drawn(_ style: ShareStyle) -> NSBitmapImageRep? {
                var options = sample.options
                options.style = style
                return ShareRenderer.png(card: sample.card, options: options, identity: ShareIdentity(name: "someone", showsFooter: true), images: sample.images, scale: 0.4).flatMap { NSBitmapImageRep(data: $0) }
            }
            let dark = drawn(ShareStyle()), light = drawn(ShareStyle(theme: .light)), accented = drawn(ShareStyle(accent: ShareColor(0.36, 0.66, 1.0)))
            guard let dark, let light, let accented else { check("\(sample.name) draws in every style", false, ""); continue }
            // The window picture keeps its own colours; only its frame follows the theme.
            let picture = sample.card.snapshot != nil
            if cornerBrightness(light) < 0.85 || (!picture && meanBrightness(light) < meanBrightness(dark) + 0.25) { notLight.append("\(sample.name) \(meanBrightness(light))") }
            if cornerBrightness(dark) > 0.35 { notDark.append("\(sample.name) \(cornerBrightness(dark))") }
            let changed = visiblyDiffers(dark, accented)
            if sample.card.usesAccent { if !changed { sameAccent.append(sample.name) } } else if changed { changedGoal.append(sample.name) }
        }
        check("every kind of card has a light form", notLight.isEmpty, notLight.joined(separator: ", "))
        check("…and a dark one", notDark.isEmpty, notDark.joined(separator: ", "))
        check("the accent shows on every kind of card that offers it", sameAccent.isEmpty, sameAccent.joined(separator: ", "))
        check("a goal card, which does not offer it, keeps its status colours", changedGoal.isEmpty && samples.contains { !$0.card.usesAccent }, changedGoal.joined(separator: ", "))
    }

    private static func brightness(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> Double {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
        return 0.299 * Double(color.redComponent) + 0.587 * Double(color.greenComponent) + 0.114 * Double(color.blueComponent)
    }

    private static func meanBrightness(_ bitmap: NSBitmapImageRep) -> Double {
        let step = max(1, bitmap.pixelsWide / 100)
        var sum = 0.0, count = 0.0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: step) { sum += brightness(bitmap, x, y); count += 1 }
        }
        return sum / max(count, 1)
    }

    /// Whether more than a handful of pixels changed by more than rendering the same card twice does (a blur comes out a level apart).
    private static func visiblyDiffers(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Bool {
        var count = 0
        for y in 0..<min(a.pixelsHigh, b.pixelsHigh) {
            for x in 0..<min(a.pixelsWide, b.pixelsWide) where abs(brightness(a, x, y) - brightness(b, x, y)) > 6.0 / 255 {
                count += 1
                if count > 20 { return true }
            }
        }
        return false
    }

    /// The background shows in the margin at the bottom left of every card.
    private static func cornerBrightness(_ bitmap: NSBitmapImageRep) -> Double { brightness(bitmap, 3, bitmap.pixelsHigh - 4) }

    // MARK: Made-up cards

    private static func goalCards() -> [(name: String, card: ShareCard)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 29, hour: 12))!
        func at(_ day: Int) -> Date { calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))! }
        let loves = (0..<60).map { i in GoalLove(key: TextNormalization.lovedKey(artist: "Artist \(i % 12)", track: "Loved Song \(i)"), artist: "Artist \(i % 12)", track: "Loved Song \(i)", lovedAt: nil) }
        let plays: [ScrobbleSnapshot] = loves.enumerated().compactMap { i, love in
            i % 4 == 3 ? nil : ScrobbleSnapshot(artistName: love.artist, albumName: "", trackName: love.track, imageURL: nil, playedAt: at(-240 + (i * 37) % 236))
        }.sorted { $0.playedAt < $1.playedAt }
        let goal = ListeningGoal(title: "Hear all my loved tracks", start: at(-240), deadline: at(60), lookbackDays: 90)
        let all = (plays + loves.map { ScrobbleSnapshot(artistName: $0.artist, albumName: "", trackName: $0.track, imageURL: nil, playedAt: at(-2)) }).sorted { $0.playedAt < $1.playedAt }
        return [("goal-busy", plays), ("goal-done", all)].compactMap { name, history in
            let result = GoalCompute.run(goal: goal, loves: loves, plays: history, now: now, calendar: calendar)
            return GoalShareCards.card(goal: goal, analysis: result.analysis, result: result, calendar: calendar, now: now).map { (name, $0) }
        }
    }

    /// A card around a picture of a window (made-up bars).
    private static func windowCard() -> ShareCard {
        let picture = NSImage(size: NSSize(width: 900, height: 420), flipped: false) { rect in
            NSColor(white: 0.14, alpha: 1).setFill(); rect.fill()
            NSColor(srgbRed: 0, green: 0.76, blue: 0.82, alpha: 1).setFill()
            for i in 0..<12 { NSRect(x: 30 + i * 70, y: 30, width: 46, height: 60 + (i * 53) % 320).fill() }
            return true
        }
        let summary = ShareChartSummary(headline: "12,345 scrobbles", change: "+8% vs the year before", isUp: true, detail: "A made-up chart", legend: [.init(label: "This year", color: .green), .init(label: "The year before", color: .purple, isLine: true)])
        return ShareCard(title: "Where your music is from", period: "Last 12 months", measure: "", rows: [], valueLabel: "", hasMovement: false, kindID: "trends.window", snapshot: ShareSnapshot(image: picture), chartSummary: summary)
    }

    // MARK: Gallery

    static func writeGallery(into folder: String) async {
        ShareChecks.writeSnapshots(into: folder)
        let who = ShareIdentity(name: "someone", showsFooter: true)
        func write(_ name: String, _ card: ShareCard, _ options: ShareOptions, _ images: [String: NSImage]) {
            if let png = ShareRenderer.png(card: card, options: options, identity: who, images: images, scale: 1) {
                try? png.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
            } else {
                print("no picture for \(name)")
            }
        }
        for (slug, card, images) in await DetailSnapshots.nativeShareCards() {
            var options = card.defaultOptions
            options.flags["compare"] = true
            options.flags["footnote"] = true
            write("chart-\(slug)", card, options, images)
            options.size = options.size == .square ? .portrait : .square
            write("chart-\(slug)-\(options.size.rawValue)", card, options, images)
        }
        for (name, card) in goalCards() {
            for size in [ShareSize.wide, .square] {
                var options = card.defaultOptions
                options.size = size
                options.flags["bands"] = true
                options.flags["caption"] = true
                options.flags["footnote"] = true
                write("\(name)-\(size.rawValue)", card, options, [:])
                // The forecasts are simulated afresh each run; without them the picture is the same every time.
                options.flags["forecasts"] = false
                write("\(name)-\(size.rawValue)-plain", card, options, [:])
            }
        }
        if let (card, images) = ListeningProfileChecks.galleryCard() {
            var options = card.defaultOptions
            write("profile-listening", card, options, images)
            options.flags["footnote"] = true
            for extra in ListeningProfileCard.Extra.allCases { options.flags[extra.id] = true }
            write("profile-listening-all", card, options, images)
        }
        let window = windowCard()
        write("window-picture", window, window.defaultOptions, [:])
    }
}
#endif
