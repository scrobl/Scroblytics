import Foundation

/// What a Share button turns into an image or text: plain values, built from what a screen already shows, so a card always equals
/// what the person sees and the builders can be checked without a window.
struct ShareCard: Sendable, Equatable {
    /// "Top Artists", "Wilco"…
    var title: String
    /// The period it covers: "Year to date".
    var period: String
    /// How it is measured: "Ranked by scrobbles".
    var measure: String
    var rows: [ShareRow]
    /// What the value column is called in text ("Plays", "Time").
    var valueLabel: String
    /// Whether the rows carry movement against an earlier period (so the movement switch means something).
    var hasMovement: Bool
    /// What the movement is measured against, to follow "Movement ": "since Oct 10, 2026" (against the chart as it stood then). Each
    /// screen words it for its own kind of comparison.
    var movementNote: String? = nil
    /// When the card was made, shown as its date.
    var generatedAt = Date()
    /// Stable per kind of card; the remembered options are stored under it.
    var kindID: String
    /// Whether the rows are a ranking, so each shows its number. A list of milestones or months is in time order, not ranked.
    var numbered = true
    /// A query result's columns (their titles): the image shows one of them, chosen in the preview, and the text copies carry all.
    var valueColumns: [String] = []
    /// Which of `valueColumns` the image shows until the person chooses another (the column the query sorts on).
    var defaultValueColumn = 0
    /// The same path as a tree (only a Rabbit Hole path has one); drawn when the person picks the tree layout.
    var tree: ShareTree? = nil
    /// A picture of a chart taken from the window (a Trends chart); the card is that picture with its title and period around it.
    var snapshot: ShareSnapshot? = nil
    /// The chart's headline numbers, printed above its picture.
    var chartSummary: ShareChartSummary? = nil
    /// A chart drawn for the card at its own size (instead of `snapshot`, a photograph of the window).
    var native: ShareNativeChart? = nil
    /// Track titles drawn a little smaller, so long ones fit (a path of songs).
    var compactTitles = false
    /// Whether an item with no picture of its own (the library's total) can show a trophy or the Last.fm logo, chosen in the preview.
    var iconChoice = false
    /// Set for a card about one artist, album or track (numbers, rank chips, trend) instead of a ranked list.
    var profile: ShareProfile? = nil
    /// The preview's switch for `profile.weather`, when it means something other than the weather an item is played in.
    var weatherToggleLabel: String? = nil
    /// Whether the card starts with today's date in its corner (until the person chooses): off for a card that is about another day.
    var showsDateByDefault = true
    /// A calendar day's card: what it draws beyond a recap (its hours, covers, top lists and times).
    var day: ShareDayDetail? = nil
}

/// A path drawn as a tree: each step is the track that was taken, with the other tracks that were on offer at that step hanging beside it.
struct ShareTree: Sendable, Equatable {
    struct Pick: Sendable, Equatable {
        var title: String
        var artist: String
        var imageURL: String?
    }

    struct Step: Sendable, Equatable {
        var chosen: Pick
        /// Offered at this step (or explored) and not taken; the first few.
        var others: [Pick]
    }

    var steps: [Step]
}

/// How a card that can be drawn two ways is laid out.
enum ShareLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case list, tree

    var id: String { rawValue }
    var label: String { self == .list ? "List" : "Tree" }
}

/// What a card about a single artist, album or track carries beyond its title: the page's own numbers, rank chips and trend line.
struct ShareProfile: Sendable, Equatable {
    /// "Artist", "Album" or "Track".
    var kind: String
    /// The artist (and album) under the title; empty on an artist page.
    var subtitle: String
    var heroImageURL: String?
    /// One big line under the title, for a card that is about a single figure ("1,000 plays" for a milestone).
    var headline: String? = nil
    /// When the headline is a milestone: its tier, for the colour.
    var headlineTier: Int? = nil
    /// The headline numbers and the page's facts, as tiles.
    var stats: [ShareStat]
    var chips: [ShareChip]
    /// The picks a recap card is about (a month's top artist, album and track). When there are any, the card is a recap: no single hero
    /// picture, the picks in its place.
    var highlights: [ShareHighlight] = []
    /// Plays per bucket over the period, oldest first; fewer than two points draws no line.
    var trend: [Int]
    /// The weather this is played in more than usual. Kept apart from `stats` because it is shown only when the person turns it on.
    var weather: ShareStat? = nil
}

struct ShareHighlight: Sendable, Equatable {
    /// "Top Artist", "Top Album", "Top Track".
    var role: String
    var title: String
    var subtitle: String?
    /// "123 plays" or "3d 4h 12m".
    var value: String
    var imageURL: String?
}

struct ShareStat: Sendable, Equatable {
    var label: String
    var value: String
}

struct ShareChip: Sendable, Equatable {
    enum Kind: Sendable, Equatable { case rank, milestone }
    var kind: Kind
    var text: String
    /// A milestone chip: its tier (100, 250, 1000…), which picks the colour as the app draws it, and what follows the number.
    var tier: Int? = nil
    var detail: String? = nil
    /// The SF Symbol drawn before the text of a chip that is not a milestone (a calendar highlight); a medal when nil (a yearly rank).
    var symbol: String? = nil
}

struct ShareRow: Sendable, Equatable {
    var rank: Int
    var title: String
    /// The artist, for an album or track.
    var subtitle: String?
    /// "1,204" or "3d 4h 12m".
    var value: String
    var change: ShareChange
    var imageURL: String?
    /// A milestone row: the value is drawn as a coloured pill for the tier, with the date beside it.
    var milestone: ShareMilestone? = nil
    /// Every value column of a query result, in the order of the card's `valueColumns`; `value` is the one shown on the image by default.
    var values: [String] = []
    /// Why this row is here, for a path ("Last.fm: similar to …"): shown after the artist when the person wants it.
    var note: String? = nil
}

struct ShareMilestone: Sendable, Equatable {
    /// 100, 250, 1000… (picks the pill's colour).
    var tier: Int
    /// When it was reached, as shown.
    var date: String
}

enum ShareChange: Sendable, Equatable {
    /// No comparison period exists.
    case none
    case same
    case up(Int)
    case down(Int)
    case new
}

enum ShareSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case square, portrait, wide

    var id: String { rawValue }
    var label: String {
        switch self {
        case .square: "Square"
        case .portrait: "Portrait"
        case .wide: "Wide"
        }
    }
    /// The card's design size in points; the PNG is this at the render scale (2x by default).
    var points: CGSize {
        switch self {
        case .square: CGSize(width: 1080, height: 1080)
        case .portrait: CGSize(width: 1080, height: 1350)
        case .wide: CGSize(width: 1920, height: 1080)
        }
    }
    /// Columns of rows on the card: a wide card splits its list in two.
    var columns: Int { self == .wide ? 2 : 1 }
    /// The most rows of a list that stay readable: a square card has less height than a portrait one, and a wide one splits its list in two.
    var maxRows: Int { self == .square ? 15 : 20 }
    /// How many stat tiles a profile card has room for.
    var statLimit: Int {
        switch self {
        case .square: 6
        case .portrait: 9
        case .wide: 8
        }
    }
}

/// The picture for an item that has none of its own (the library's total): a trophy or the Last.fm logo.
enum ShareIcon: String, Codable, CaseIterable, Identifiable, Sendable {
    case trophy, lastfm

    var id: String { rawValue }
    var label: String { self == .trophy ? "Trophy" : "Last.fm" }
}

/// What the person chose on the popover. Remembered per kind of card (`ShareSettings`).
struct ShareOptions: Codable, Equatable, Sendable {
    var size = ShareSize.square
    var rowCount = 10
    var showValues = true
    var showMovement = true
    var showDate = true
    var icon = ShareIcon.trophy
    /// Whether a row's note (why a track was chosen) is shown after its artist, on the image and in the text.
    var showNotes = true
    /// Whether a page card (artist, album or track) includes the weather it is played in. Off unless chosen.
    var showWeather = false
    /// A chart card: let the card take the chart's own proportions (as large as the chart allows, with no empty band above or below it)
    /// instead of fitting the chart into a fixed size. Ignored by every other card.
    var fitToChart = false
    /// List or tree, for a card that has both.
    var layout = ShareLayout.list
    /// A title the person typed to replace the card's own (a list card); empty keeps the card's. Not remembered: it belongs to one share.
    var customTitle = ""
    /// A line under the title typed to replace the card's own subtitle (the period, the artist, what it is compared with). Not remembered either.
    var customSubtitle = ""
    /// What a natively drawn chart card includes, excludes or chooses (`ShareNativeControl`), by control id; a control the person hasn't
    /// touched takes its own default. Remembered per kind of card.
    var flags: [String: Bool] = [:]
    var numbers: [String: Int] = [:]
    var picks: [String: String] = [:]
    /// A chart card's sentence about what it shows ("Rain is your music weather: +23%"), typed to replace the written one. Not remembered either.
    var customCaption = ""
    /// Which value column of a query card the image shows. Not remembered: the columns differ from one query to the next.
    var valueColumn: Int? = nil
    /// The theme and accent the card is drawn in. One choice for all cards, filled in when drawing (`ShareSettings.style`), so it is not
    /// remembered here.
    var style = ShareStyle()

    private enum CodingKeys: String, CodingKey { case size, rowCount, showValues, showMovement, showDate, icon, showNotes, showWeather, fitToChart, layout, flags, numbers, picks }

    init(size: ShareSize = .square, rowCount: Int = 10, showValues: Bool = true, showMovement: Bool = true, showDate: Bool = true, icon: ShareIcon = .trophy) {
        self.size = size
        self.rowCount = rowCount
        self.showValues = showValues
        self.showMovement = showMovement
        self.showDate = showDate
        self.icon = icon
    }

    /// Options remembered by earlier versions lack newer keys; each missing one takes its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = try c.decodeIfPresent(ShareSize.self, forKey: .size) ?? .square
        rowCount = try c.decodeIfPresent(Int.self, forKey: .rowCount) ?? 10
        showValues = try c.decodeIfPresent(Bool.self, forKey: .showValues) ?? true
        showMovement = try c.decodeIfPresent(Bool.self, forKey: .showMovement) ?? true
        showDate = try c.decodeIfPresent(Bool.self, forKey: .showDate) ?? true
        icon = try c.decodeIfPresent(ShareIcon.self, forKey: .icon) ?? .trophy
        showNotes = try c.decodeIfPresent(Bool.self, forKey: .showNotes) ?? true
        showWeather = try c.decodeIfPresent(Bool.self, forKey: .showWeather) ?? false
        // Chart choices remembered before this existed take the fitted card; no other kind of card reads it.
        fitToChart = try c.decodeIfPresent(Bool.self, forKey: .fitToChart) ?? true
        layout = try c.decodeIfPresent(ShareLayout.self, forKey: .layout) ?? .list
        flags = (try? c.decodeIfPresent([String: Bool].self, forKey: .flags)) ?? [:]
        numbers = (try? c.decodeIfPresent([String: Int].self, forKey: .numbers)) ?? [:]
        picks = (try? c.decodeIfPresent([String: String].self, forKey: .picks)) ?? [:]
    }

    static let rowCounts = [5, 10, 15, 20]
}

/// The two optional lines about the person, both off unless turned on.
struct ShareIdentity: Equatable, Sendable {
    /// Their Last.fm name when they chose to show it.
    var name: String?
    var showsFooter = false
    /// The mark in front of the name.
    var logo = LastfmLogoStyle.circle
    /// Their Last.fm profile picture, shown in front of the name; only ever set together with `name`.
    var avatar: Data?

    static let anonymous = ShareIdentity(name: nil, showsFooter: false)
}

extension ShareCard {
    /// Whether the chosen accent colour shows anywhere on this card. A goal card's colours say where the goal stands.
    var usesAccent: Bool { kindID != GoalShareCards.kindID }

    /// The rows a card shows for these options: the first `rowCount`, never more than exist.
    func visibleRows(for options: ShareOptions) -> [ShareRow] {
        Array(rows.prefix(max(1, min(options.rowCount, options.size.maxRows))))
    }

    /// The stat tiles a profile card shows at this size.
    func visibleStats(for options: ShareOptions) -> [ShareStat] {
        let limit = options.size.statLimit
        // Weather, when chosen, takes the last place, so a card that is already full gives up its last ordinary tile for it.
        if options.showWeather, let weather = profile?.weather { return Array((profile?.stats ?? []).prefix(limit - 1)) + [weather] }
        return Array((profile?.stats ?? []).prefix(limit))
    }

    /// Whether the card has weather to offer, so the popover shows its switch.
    var hasWeather: Bool { profile?.weather != nil }

    /// The pictures a card with these options draws, for the renderer to load first: a list's visible rows (the first one is also the
    /// background), a profile's one hero picture.
    func pictureURLs(for options: ShareOptions) -> [String?] {
        if let native { return native.imageURLs }
        if snapshot != nil { return [] }
        if let day, let profile {
            var urls: [String?] = profile.highlights.map(\.imageURL)
            if options.flag(ShareDayDetail.coversFlag, true) { urls += day.covers.prefix(day.coverLimit(options)).map { $0 } }
            if options.flag(ShareDayDetail.listsFlag, true) { urls += day.lists.flatMap { $0.entries.map(\.imageURL) } }
            return urls
        }
        if let profile { return [profile.heroImageURL] + profile.highlights.map(\.imageURL) }
        if options.layout == .tree, let tree {
            return tree.steps.prefix(max(1, options.rowCount)).flatMap { [$0.chosen.imageURL] + $0.others.map(\.imageURL) }
        }
        return visibleRows(for: options).map(\.imageURL)
    }

    /// The value column the image shows with these options, within the card's columns.
    func valueColumnIndex(for options: ShareOptions) -> Int {
        guard !valueColumns.isEmpty else { return 0 }
        return min(max(options.valueColumn ?? defaultValueColumn, 0), valueColumns.count - 1)
    }

    /// What a row's value reads as on the image: the chosen column's value for a query card, the row's own value otherwise.
    func valueText(_ row: ShareRow, options: ShareOptions) -> String {
        guard !valueColumns.isEmpty else { return row.value }
        let index = valueColumnIndex(for: options)
        return row.values.indices.contains(index) ? row.values[index] : "—"
    }

    /// What the value is called with these options ("Plays", or the chosen column's title).
    func valueName(for options: ShareOptions) -> String {
        valueColumns.isEmpty ? valueLabel : valueColumns[valueColumnIndex(for: options)]
    }

    /// The title the card shows with these options: the person's own when they typed one.
    func displayTitle(for options: ShareOptions) -> String {
        let typed = options.customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? title : typed
    }

    /// The line under the title: the person's own when they typed one, else the card's (a profile card's artist line, or a list's measure).
    func displaySubtitle(for options: ShareOptions) -> String {
        let typed = options.customSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        // A drawn chart's own subtitle is what it is compared with, so it goes when the comparison is left out.
        if let native, !native.keepsSubtitle, !options.includesComparison { return "" }
        return profile?.subtitle ?? measure
    }

    /// Whether this card is drawn as a tree with these options.
    func drawsTree(for options: ShareOptions) -> Bool { options.layout == .tree && tree != nil }

    /// What the preview starts from before the person has chosen anything for this kind of card: a chart is wider than tall, so wide.
    var defaultOptions: ShareOptions {
        var options = ShareOptions()
        options.showDate = showsDateByDefault
        if snapshot != nil { options.size = .wide; options.fitToChart = true }
        if let native {
            options.size = native.preferredSize
            for (id, value) in native.defaultFlags { options.flags[id] = value }
        }
        return options
    }

    /// Whether the card is shaped by its chart picture (the height follows the picture) rather than by a chosen size.
    func fitsChart(for options: ShareOptions) -> Bool { snapshot != nil && options.fitToChart }

    /// The width of a card that takes whatever height its content needs; nil for a card of a chosen size.
    func contentWidth(for options: ShareOptions) -> CGFloat? {
        fitsChart(for: options) ? fittedWidth : native?.contentWidth
    }

    /// The pictures actually on the card with these options (`pictureURLs` may include ones another choice would draw).
    func drawnPictureURLs(for options: ShareOptions) -> [String?] {
        native?.pictures(for: options) ?? pictureURLs(for: options)
    }

    /// The width of a fitted chart card in points: the picture at its own size plus the margins, within what reads well. (A wider chart
    /// gets a wider card, so it is never shrunk to fit; a narrow one is enlarged a little.)
    var fittedWidth: CGFloat {
        let picture = snapshot?.image.size.width ?? 0
        return min(1920, max(900, picture + 128))
    }

    /// Whether any row says why it is there.
    var hasNotes: Bool { rows.contains { $0.note?.isEmpty == false } }

    /// The line under a row's name: the artist, then (when notes are on) why it is there.
    func detailLine(_ row: ShareRow, options: ShareOptions) -> String? {
        let parts = [row.subtitle, options.showNotes ? row.note : nil].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " — ")
    }

    /// Whether the Rows and values options mean anything for this card.
    var isList: Bool { profile == nil && snapshot == nil && native == nil }
}

/// What a calendar day's Share card draws beyond the totals: plays across the hours, the day's album covers, its top three artists, albums
/// and tracks, and its times. Each part has a switch in the popover (`controls`).
struct ShareDayDetail: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        var title: String
        var subtitle: String?
        var value: String
        var imageURL: String?
    }
    struct List: Sendable, Equatable {
        var title: String
        var entries: [Entry]
    }

    /// 24 values, midnight first.
    var hourly: [Int]
    /// "plays" or "min", for the busiest hour's label.
    var hourUnit: String
    var covers: [String]
    var lists: [List]
    /// First and last play, longest session.
    var times: [ShareStat]
    /// The weekday, for the small line above the date.
    var weekday: String
    /// The date without its weekday, the card's title unless the person typed one.
    var date: String
    /// "In Seattle · day 2 of 5", when the day was spent away.
    var trip: String?
    /// The weather's symbol, beside its line.
    var weatherSymbol: String?

    static let hoursFlag = "day.hours"
    static let coversFlag = "day.covers"
    static let listsFlag = "day.lists"
    static let timesFlag = "day.times"
    static let highlightsFlag = "day.highlights"

    static let controls: [ShareNativeControl] = [
        ShareNativeControl(id: "day.heading", label: "Show", kind: .heading),
        ShareNativeControl(id: hoursFlag, label: "Plays by hour", kind: .toggle(defaultValue: true)),
        ShareNativeControl(id: coversFlag, label: "Album covers", kind: .toggle(defaultValue: true)),
        ShareNativeControl(id: listsFlag, label: "Top 3 lists", kind: .toggle(defaultValue: true)),
        ShareNativeControl(id: timesFlag, label: "First and last play", kind: .toggle(defaultValue: true)),
        ShareNativeControl(id: highlightsFlag, label: "Highlights", kind: .toggle(defaultValue: true)),
    ]

    /// Whether the card leaves out the top 3 lists (switched off, or everything was played once), which leaves room for more covers.
    func hasNoLists(_ options: ShareOptions) -> Bool { lists.isEmpty || !options.flag(Self.listsFlag, true) }

    /// The covers in each row and how many rows: one strip across the card, or two rows of larger covers when there are no lists and
    /// enough covers to fill both.
    func coverGrid(_ options: ShareOptions, available: Int) -> (columns: Int, rows: Int) {
        let strip = options.size == .portrait ? 6 : 8
        guard hasNoLists(options) else { return (strip, 1) }
        let columns = options.size == .square ? 6 : 4
        if available >= columns * 2 { return (columns, 2) }
        return (max(columns, min(available, strip)), 1)
    }

    /// The most covers the card can draw.
    func coverLimit(_ options: ShareOptions) -> Int {
        let grid = coverGrid(options, available: covers.count)
        return grid.columns * grid.rows
    }

    /// The busiest hour (the earliest of equals), nil for a day with nothing in any hour.
    var peakHour: Int? {
        guard let most = hourly.max(), most > 0 else { return nil }
        return hourly.firstIndex(of: most)
    }

    static func hourLabel(_ hour: Int) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "\(h) \(hour < 12 ? "AM" : "PM")"
    }
}
