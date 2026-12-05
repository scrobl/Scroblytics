import AppKit
import SwiftUI

/// The listening-profile card: which sections and figures it has, what the person can switch, its text form and (below) its drawing.
/// It is 1080 points wide and as tall as the sections that are switched on.
enum ListeningProfileCard {
    static let kindID = "overview.profile"
    static let width: CGFloat = 1080
    static let minimumHeight: CGFloat = 1080

    /// How the seasons and the weather pick their album.
    static let usualChoice = "Played more than usual"
    static let mostChoice = "Most played"
    static let seasonsChoiceID = "seasonsShow"
    static let weatherChoiceID = "weatherShow"

    /// The parts of the card, in the order they stand; each is on until switched off.
    enum Section: String, CaseIterable {
        case totals, artists, albums, genres, decades, countries, hours, discovery, seasons, weather, song

        var id: String { "show.\(rawValue)" }
        var label: String {
            switch self {
            case .totals: "Totals"
            case .artists: "Top artists"
            case .albums: "Top albums"
            case .genres: "Genres"
            case .decades: "Decades"
            case .countries: "Countries"
            case .hours: "When I listen"
            case .discovery: "Discovery"
            case .seasons: "Seasons"
            case .weather: "Weather"
            case .song: "Most played song"
            }
        }
    }

    /// Figures that can be added to the totals; each is off until switched on.
    enum Extra: String, CaseIterable {
        case time, comparison, newArtists, tracks, streak

        /// The comparison uses the same switch as every other card that can compare.
        var id: String { self == .comparison ? "compare" : "more.\(rawValue)" }
    }

    /// Whether the profile has anything for this section, whatever the choices.
    static func has(_ section: Section, _ profile: ListeningProfile) -> Bool {
        switch section {
        case .totals: true
        case .artists: !profile.topArtists.isEmpty
        case .albums: !profile.topAlbums.isEmpty
        case .genres: !profile.genres.isEmpty
        case .decades: !profile.decades.isEmpty
        case .countries: !profile.countries.isEmpty
        case .hours: profile.hours.contains { $0 > 0 }
        case .discovery: profile.discovery != nil
        case .seasons: !profile.seasons.isEmpty
        case .weather: !profile.weather.isEmpty
        case .song: profile.topSong != nil
        }
    }

    /// Whether the section is on the card with these options: switched on, and with something to show for the chosen way of picking.
    static func shows(_ section: Section, _ profile: ListeningProfile, _ options: ShareOptions) -> Bool {
        guard has(section, profile), options.flag(section.id, true) else { return false }
        switch section {
        case .seasons: return !seasonPicks(profile, options).isEmpty
        case .weather: return !weatherPicks(profile, options).isEmpty
        default: return true
        }
    }

    private static func leaning(_ id: String, _ options: ShareOptions) -> Bool { options.pick(id, usualChoice) != mostChoice }

    /// The seasons that have an album for the chosen way of picking.
    static func seasonPicks(_ profile: ListeningProfile, _ options: ShareOptions) -> [(row: ListeningProfile.SeasonRow, pick: ListeningProfile.AlbumPick)] {
        profile.seasons.compactMap { row in (leaning(seasonsChoiceID, options) ? row.usual : row.most).map { (row, $0) } }
    }

    static func weatherPicks(_ profile: ListeningProfile, _ options: ShareOptions) -> [(row: ListeningProfile.WeatherRow, pick: ListeningProfile.AlbumPick)] {
        profile.weather.compactMap { row in (leaning(weatherChoiceID, options) ? row.usual : row.most).map { (row, $0) } }
    }

    /// "4.4× usual", or "212 plays" for the plain most-played pick.
    static func value(_ pick: ListeningProfile.AlbumPick) -> String {
        if let lift = pick.lift { return "\(lift.formatted(.number.precision(.fractionLength(1))))× usual" }
        return plays(pick.plays)
    }

    static func plays(_ count: Int) -> String { "\(count.formatted()) \(count == 1 ? "play" : "plays")" }

    /// The figure beside an artist or song: its time listened on a card ranked by time, otherwise its plays.
    static func figure(_ item: ListeningProfile.Item) -> String { item.seconds.map(timeListened) ?? item.plays.formatted() }

    static func songFigure(_ song: ListeningProfile.Item) -> String { song.seconds.map(timeListened) ?? plays(song.plays) }

    static func songTitle(_ profile: ListeningProfile) -> String { profile.ranksByTime ? "Top song" : "Most played song" }

    static func extraStat(_ extra: Extra, _ profile: ListeningProfile) -> ShareStat? {
        switch extra {
        // A card ranked by time already leads with it.
        case .time: profile.ranksByTime ? nil : profile.timeListenedSeconds.map { ShareStat(label: "Time listened", value: timeListened($0)) }
        case .comparison: profile.comparison
        case .newArtists: profile.newArtists.map { ShareStat(label: "New artists", value: $0.formatted()) }
        case .tracks: ShareStat(label: "Tracks", value: profile.tracks.formatted())
        case .streak: profile.currentStreak > 0 ? ShareStat(label: "Current streak", value: profile.currentStreak == 1 ? "1 day" : "\(profile.currentStreak.formatted()) days") : nil
        }
    }

    /// Time listened as the Overview writes it, without the seconds once it runs to days.
    static func timeListened(_ seconds: Int) -> String {
        let written = DurationEngine.formatTimeListened(seconds)
        guard seconds >= 86_400, let last = written.lastIndex(of: " ") else { return written }
        return String(written[..<last])
    }

    /// The figures in the tiles: the four basic ones (the Totals section), then whatever was added.
    static func tiles(_ profile: ListeningProfile, _ options: ShareOptions) -> [ShareStat] {
        var tiles: [ShareStat] = []
        if shows(.totals, profile, options) {
            tiles = [
                profile.ranksByTime
                    ? ShareStat(label: "Time listened", value: timeListened(profile.timeListenedSeconds ?? 0))
                    : ShareStat(label: "Scrobbles", value: profile.scrobbles.formatted()),
                ShareStat(label: "Artists", value: profile.artists.formatted()),
                ShareStat(label: "Albums", value: profile.albums.formatted()),
                ShareStat(label: "Per day", value: profile.ranksByTime ? timeListened(profile.secondsPerDay) : String(format: "%.1f", profile.perDay)),
            ]
        }
        return tiles + Extra.allCases.compactMap { options.flag($0.id, false) ? extraStat($0, profile) : nil }
    }

    /// Which figure tiles share a row: as few rows of up to four as will hold them, as even as possible with the fuller rows first. Each row
    /// is stretched across the card, so both edges line up whatever is switched on.
    static func tileRows(_ count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let rows = (count + 3) / 4
        var start = 0
        return (0..<rows).map { row in
            let size = count / rows + (row < count % rows ? 1 : 0)
            defer { start += size }
            return start..<(start + size)
        }
    }

    static func weatherSymbol(_ choice: String) -> String {
        switch choice {
        case "Rain": "cloud.rain.fill"
        case "Clear": "sun.max.fill"
        case "Cloudy": "cloud.fill"
        case "Cold": "thermometer.snowflake"
        case "Hot": "thermometer.sun.fill"
        default: "cloud.snow.fill"
        }
    }

    /// How the weather covers are set out, so that the section is symmetrical however many weathers have an album: four or five in one row
    /// across the card; fewer at the size of a row of four, centred; six as two centred rows of three at that size.
    static func weatherLayout(_ count: Int, width: CGFloat, gap: CGFloat) -> (rows: [Range<Int>], side: CGFloat) {
        let perRow = count > 5 ? 3 : max(1, count)
        let columns: CGFloat = count == 5 ? 5 : 4
        let rows = stride(from: 0, to: count, by: perRow).map { $0..<min($0 + perRow, count) }
        return (rows, (width - gap * (columns - 1)) / columns)
    }

    /// "23%", or "<1%" for a little that would round to nothing.
    static func shareText(_ share: Double) -> String {
        share > 0 && share < 0.005 ? "<1%" : "\(Int((share * 100).rounded()))%"
    }

    static func discoveryLine(_ discovery: ListeningProfile.Discovery) -> String {
        "\(shareText(discovery.newShare)) of plays were a first listen (\(discovery.new.formatted()) of \((discovery.new + discovery.repeats).formatted()))"
    }

    /// "Most new music: week of Mar 3 (41%)".
    static func peakLine(_ discovery: ListeningProfile.Discovery) -> String? {
        guard let index = discovery.peak, discovery.slices.indices.contains(index) else { return nil }
        let slice = discovery.slices[index]
        let day = discovery.spansYears ? slice.start.formatted(.dateTime.month(.abbreviated).day().year()) : slice.start.formatted(.dateTime.month(.abbreviated).day())
        let when = switch discovery.sliceSpan {
        case "day": day
        case "week": "week of \(day)"
        case "month": slice.start.formatted(.dateTime.month(.wide).year())
        default: "\(discovery.sliceSpan) from \(day)"
        }
        return "Most new music: \(when) (\(shareText(Double(slice.new) / Double(max(1, slice.total)))) first listens)"
    }

    static func newArtistsLine(_ count: Int) -> String {
        count == 1 ? "1 artist heard for the first time" : "\(count.formatted()) artists heard for the first time"
    }

    static func firstHeard(_ date: Date, spansYears: Bool) -> String {
        "first heard \(spansYears ? date.formatted(.dateTime.month(.abbreviated).year()) : date.formatted(.dateTime.month(.abbreviated).day()))"
    }

    static func countriesTitle(_ count: Int) -> String { count == 1 ? "From 1 country" : "From \(count.formatted()) countries" }

    static func topTenLine(_ percent: Int, byTime: Bool) -> String {
        "My top 10 artists are \(percent)% of \(byTime ? "my listening time" : "everything I play")."
    }

    /// The switch for a Last.fm mark in the card's upper right corner; off unless turned on.
    static let cornerLogoID = "logo.corner"

    /// The mark drawn in the corner, if any: the one chosen in Settings › General › Sharing, or the red circle where that choice is "None",
    /// since the corner was asked for.
    static func cornerLogo(_ options: ShareOptions, _ identity: ShareIdentity) -> LastfmLogoStyle? {
        guard options.flag(cornerLogoID, false) else { return nil }
        return identity.logo == .none ? .circle : identity.logo
    }

    static func since(_ date: Date) -> String { "Scrobbling since \(date.formatted(.dateTime.month(.abbreviated).year()))" }

    static func footnote(_ profile: ListeningProfile) -> String? {
        var notes: [String] = []
        if profile.ranksByTime { notes.append("Artists, albums, the top song, countries and new finds are ranked by time listened, from the track lengths known; the rest counts plays.") }
        if profile.discovery != nil { notes.append("A first listen is the first time a track was ever played.") }
        if !profile.seasons.isEmpty || !profile.weather.isEmpty {
            notes.append("“× usual”: the album played furthest above its usual share in that season or weather (\(TrendsLeaningsEngine.minimumPlays)+ plays, \(TrendsLeaningsEngine.minimumInWeather)+ of them there, on \(TrendsLeaningsEngine.minimumDays)+ days).")
            if !profile.weather.isEmpty, profile.weatherAllowsForSeason { notes.append("Weather is compared with the same time of year.") }
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    static func controls(_ profile: ListeningProfile) -> [ShareNativeControl] {
        var controls = [ShareNativeControl(id: "heading.sections", label: "Sections", kind: .heading)]
        controls += Section.allCases.filter { has($0, profile) }.map { ShareNativeControl(id: $0.id, label: $0 == .song ? songTitle(profile) : $0.label, kind: .toggle(defaultValue: true)) }
        let choices = [usualChoice, mostChoice]
        if has(.seasons, profile) { controls.append(ShareNativeControl(id: seasonsChoiceID, label: "Seasons show", kind: .choice(choices, defaultValue: usualChoice))) }
        if has(.weather, profile) { controls.append(ShareNativeControl(id: weatherChoiceID, label: "Weather shows", kind: .choice(choices, defaultValue: usualChoice))) }
        controls.append(ShareNativeControl(id: "heading.more", label: "More totals", kind: .heading))
        for extra in Extra.allCases {
            guard let stat = extraStat(extra, profile) else { continue }
            let label = extra == .comparison ? "Change in scrobbles (\(stat.label.replacingOccurrences(of: "Vs ", with: "vs ")))" : stat.label
            controls.append(ShareNativeControl(id: extra.id, label: label, kind: .toggle(defaultValue: false)))
        }
        return controls
    }

    /// Copy as Text and Markdown: what the image shows, a line for each thing.
    static func lines(_ profile: ListeningProfile, _ options: ShareOptions) -> [String] {
        func on(_ section: Section) -> Bool { shows(section, profile, options) }
        func by(_ item: ListeningProfile.Item) -> String { item.artist.map { "\(item.name) — \($0)" } ?? item.name }
        var lines: [String] = []
        let figures = tiles(profile, options)
        if !figures.isEmpty { lines.append(figures.map { "\($0.label): \($0.value)" }.joined(separator: ", ")) }
        if on(.artists) {
            lines.append("Top artists: " + profile.topArtists.enumerated().map { "\($0.offset + 1). \($0.element.name) (\(figure($0.element)))" }.joined(separator: ", "))
            if let percent = profile.topTenPercent { lines.append(topTenLine(percent, byTime: profile.ranksByTime)) }
        }
        if on(.albums) { lines.append("Top albums: " + profile.topAlbums.enumerated().map { "\($0.offset + 1). \(by($0.element))" }.joined(separator: ", ")) }
        if on(.genres) { lines.append("Genres: " + profile.genres.map(\.label).joined(separator: ", ")) }
        if on(.decades) { lines.append("Decades: " + profile.decades.map { "\($0.label) \($0.percent)%" }.joined(separator: ", ")) }
        if on(.countries) { lines.append("\(countriesTitle(profile.countryCount)): " + profile.countries.map { "\($0.name) \($0.percent)%" }.joined(separator: ", ")) }
        if on(.hours), let hour = profile.busiestHour { lines.append("Busiest hour: \(QueryPlayFilter.hourLabel(hour))") }
        if on(.discovery), let discovery = profile.discovery {
            lines.append("Discoverer: " + discoveryLine(discovery))
            if let peak = peakLine(discovery) { lines.append(peak) }
            if !discovery.finds.isEmpty {
                lines.append("\(newArtistsLine(discovery.newArtists)), most played: " + discovery.finds.map { "\($0.artist.name) (\(figure($0.artist)))" }.joined(separator: ", "))
            }
        }
        if on(.seasons) {
            lines += seasonPicks(profile, options).map { "\($0.row.season.label): \($0.pick.album) — \($0.pick.artist) (\(value($0.pick)))" }
        }
        if on(.weather) {
            lines += weatherPicks(profile, options).map { "\($0.row.choice): \($0.pick.album) — \($0.pick.artist) (\(value($0.pick)))" }
        }
        if on(.song), let song = profile.topSong { lines.append("\(songTitle(profile)): \(by(song)) (\(songFigure(song)))") }
        return lines
    }

    /// The pictures drawn with these options.
    static func drawnImageURLs(_ profile: ListeningProfile, _ options: ShareOptions) -> [String?] {
        var urls: [String?] = []
        if shows(.artists, profile, options) { urls += profile.topArtists.map(\.imageURL) }
        if shows(.albums, profile, options) { urls += profile.topAlbums.map(\.imageURL) }
        if shows(.discovery, profile, options) { urls += profile.discovery?.finds.map(\.artist.imageURL) ?? [] }
        if shows(.seasons, profile, options) { urls += seasonPicks(profile, options).map(\.pick.imageURL) }
        if shows(.weather, profile, options) { urls += weatherPicks(profile, options).map(\.pick.imageURL) }
        if shows(.song, profile, options) { urls.append(profile.topSong?.imageURL) }
        return urls
    }

    /// Every picture any choice could draw, loaded before the card is shown.
    static func allImageURLs(_ profile: ListeningProfile) -> [String?] {
        var urls: [String?] = profile.topArtists.map(\.imageURL) + profile.topAlbums.map(\.imageURL) + [profile.topSong?.imageURL]
        urls += profile.discovery?.finds.map(\.artist.imageURL) ?? []
        urls += profile.seasons.flatMap { [$0.usual?.imageURL, $0.most?.imageURL] }
        urls += profile.weather.flatMap { [$0.usual?.imageURL, $0.most?.imageURL] }
        return urls
    }
}

extension ShareCards {
    static func listeningProfile(_ profile: ListeningProfile, now: Date = Date()) -> ShareCard {
        let native = ShareNativeChart(
            id: ListeningProfileCard.kindID, caption: profile.sentence, footnote: ListeningProfileCard.footnote(profile), preferredSize: .portrait,
            controls: ListeningProfileCard.controls(profile),
            imageURLs: ListeningProfileCard.allImageURLs(profile),
            contentWidth: ListeningProfileCard.width, captionName: "Summary line", keepsSubtitle: true,
            linesForOptions: { ListeningProfileCard.lines(profile, $0) },
            drawnImageURLs: { ListeningProfileCard.drawnImageURLs(profile, $0) },
            fullCard: { card, options, identity, images in
                AnyView(ListeningProfileCardView(profile: profile, card: card, options: options, identity: identity, images: images))
            },
            make: { _, _, _ in AnyView(EmptyView()) }
        )
        return ShareCard(
            title: "My music", period: profile.periodLabel, measure: profile.since.map(ListeningProfileCard.since) ?? "",
            rows: [], valueLabel: "Plays", hasMovement: false, generatedAt: now, kindID: ListeningProfileCard.kindID, native: native
        )
    }
}

// MARK: - Drawing

struct ListeningProfileCardView: View {
    let profile: ListeningProfile
    let card: ShareCard
    let options: ShareOptions
    let identity: ShareIdentity
    let images: [String: NSImage]

    private let margin: CGFloat = 60
    private var inner: CGFloat { ListeningProfileCard.width - margin * 2 }
    private let columnGap: CGFloat = 40
    private var column: CGFloat { (inner - columnGap) / 2 }
    @Environment(\.sharePalette) private var palette
    private var gold: Color { palette.accent }
    private var dim: Color { palette.text(0.60) }
    private var tile: Color { palette.fill(0.08) }

    private func shows(_ section: ListeningProfileCard.Section) -> Bool { ListeningProfileCard.shows(section, profile, options) }

    private var name: String? { identity.name.flatMap { $0.isEmpty ? nil : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            header
            let figures = ListeningProfileCard.tiles(profile, options)
            if !figures.isEmpty { tiles(figures) }
            if shows(.artists) { topArtists }
            if shows(.albums) { topAlbums }
            pair(shows(.genres), { genres($0) }, shows(.decades), { decades($0) })
            pair(shows(.countries), { _ in countries }, shows(.hours), { hours($0) })
            if shows(.discovery), let found = profile.discovery { discovery(found) }
            if shows(.seasons) { seasons }
            if shows(.weather) { weather }
            if shows(.song), let song = profile.topSong { topSong(song) }
            if options.showsFootnote, let footnote = card.native?.footnote {
                Text(footnote).font(.system(size: 20)).foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
            }
            if identity.showsFooter {
                Text("Made with Scroblytics").font(.system(size: 22, weight: .medium)).foregroundStyle(dim).frame(maxWidth: .infinity)
            }
        }
        .frame(width: inner, alignment: .topLeading)
        // Always measured at its own height: offered a height, the stack would shrink some text and leave a bare strip above and below.
        .fixedSize(horizontal: false, vertical: true)
        .padding(margin)
        .frame(width: ListeningProfileCard.width)
        .frame(minHeight: ListeningProfileCard.minimumHeight, alignment: .top)
        // A little past the edges: the sections rarely add up to a whole number of points, and the last row of pixels must be covered too.
        .background { backdrop.padding(.vertical, -2) }
        .environment(\.colorScheme, palette.colorScheme)
    }

    /// The cover of the most played album, far out of focus behind everything.
    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: palette.gradient, startPoint: .top, endPoint: .bottom)
            if let url = profile.topAlbums.first?.imageURL, let image = images[url] {
                Color.clear
                    .overlay {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .padding(-240)
                            .blur(radius: 130)
                            .saturation(1.6)
                    }
                    .clipped()
                    // A white cover would otherwise turn the whole card grey.
                    .colorMultiply(Color(white: palette.isLight ? 1 : 0.55))
                    .opacity(palette.isLight ? 0.30 : 0.40)
            }
            palette.scrim(palette.isLight ? 0.35 : 0.32)
        }
    }

    // MARK: Header

    private var cornerLogo: LastfmLogoStyle? { ListeningProfileCard.cornerLogo(options, identity) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("LISTENING PROFILE · \(profile.periodLabel.uppercased())")
                            .font(.system(size: 24, weight: .bold)).tracking(4).foregroundStyle(gold).lineLimit(1).minimumScaleFactor(0.6)
                        Spacer(minLength: 16)
                        if options.showDate, cornerLogo == nil { date }
                    }
                    nameRow.padding(.top, 20)
                }
                // With a mark in the corner, the date moves under it.
                if let style = cornerLogo {
                    VStack(alignment: .trailing, spacing: 16) {
                        LastfmMark(size: style == .wordmark ? 56 : 88, style: style)
                        if options.showDate { date }
                    }
                    .fixedSize()
                }
            }
            if options.showsCaption, let sentence = card.native?.displayCaption(for: options), !sentence.isEmpty {
                Text(sentence)
                    .font(.system(size: 33, weight: .semibold, design: .rounded)).foregroundStyle(palette.ink)
                    .lineLimit(3).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 22)
            }
        }
    }

    private var date: some View {
        Text(card.generatedAt.formatted(date: .abbreviated, time: .omitted)).font(.system(size: 24, weight: .medium)).foregroundStyle(dim)
    }

    private var nameRow: some View {
        HStack(spacing: 24) {
            if name != nil { portrait }
            VStack(alignment: .leading, spacing: 2) {
                let typed = options.customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                Text(typed.isEmpty ? name ?? card.title : typed)
                    .font(.system(size: 66, weight: .heavy, design: .rounded)).foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.5)
                let subtitle = card.displaySubtitle(for: options)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 27, weight: .medium)).foregroundStyle(dim).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
        }
    }

    /// The profile picture when it is included, otherwise the Last.fm mark, or the name's first letter when the mark is switched off or is
    /// already in the corner.
    @ViewBuilder
    private var portrait: some View {
        if let avatar = identity.avatar {
            ShareAvatarView(data: avatar, size: 100)
        } else if identity.logo != .none, cornerLogo == nil {
            LastfmMark(size: 100, style: .circle)
        } else {
            Text(String((name ?? "").prefix(1)).uppercased())
                .font(.system(size: 46, weight: .heavy, design: .rounded)).foregroundStyle(palette.ink)
                .frame(width: 100, height: 100).background(tile, in: Circle())
        }
    }

    // MARK: Pieces

    private func heading(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 21, weight: .bold)).tracking(3.2).foregroundStyle(gold).lineLimit(1)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading(title)
            content()
        }
    }

    /// Two half-width sections side by side; one alone takes the whole width.
    @ViewBuilder
    private func pair(_ showsFirst: Bool, _ first: (CGFloat) -> some View, _ showsSecond: Bool, _ second: (CGFloat) -> some View) -> some View {
        if showsFirst && showsSecond {
            HStack(alignment: .top, spacing: columnGap) {
                first(column).frame(width: column, alignment: .topLeading)
                second(column).frame(width: column, alignment: .topLeading)
            }
        } else if showsFirst {
            first(inner)
        } else if showsSecond {
            second(inner)
        }
    }

    private func artwork(_ url: String?, width: CGFloat, round: Bool = false, symbol: String = "music.note") -> some View {
        Group {
            if let url, let image = images[url] {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    palette.fill(0.10)
                    Image(systemName: symbol).font(.system(size: width * 0.34)).foregroundStyle(palette.text(0.35))
                }
            }
        }
        .frame(width: width, height: width)
        .clipShape(RoundedRectangle(cornerRadius: round ? width / 2 : width * 0.08, style: .continuous))
        .shadow(color: palette.shadow(0.35), radius: 10, y: 5)
    }

    private func tiles(_ figures: [ShareStat]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(ListeningProfileCard.tileRows(figures.count), id: \.lowerBound) { row in
                let side = (inner - 14 * CGFloat(row.count - 1)) / CGFloat(row.count)
                HStack(spacing: 14) {
                    ForEach(Array(figures[row].enumerated()), id: \.offset) { _, stat in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(stat.label.uppercased()).font(.system(size: 17, weight: .semibold)).tracking(1.4).foregroundStyle(dim).lineLimit(1).minimumScaleFactor(0.6)
                            Text(stat.value).font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.5)
                                // One height for every tile, even when a long figure has to be drawn smaller.
                                .frame(height: 48, alignment: .leading)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 15)
                        .frame(width: side, alignment: .leading)
                        .background(tile, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }
        }
    }

    private var topArtists: some View {
        section("Top artists") {
            VStack(spacing: 12) {
                ForEach(Array(profile.topArtists.enumerated()), id: \.offset) { index, artist in
                    HStack(spacing: 20) {
                        Text("\(index + 1)").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(gold).frame(width: 34)
                        artwork(artist.imageURL, width: 66, round: true, symbol: "person.fill")
                        Text(artist.name).font(.system(size: 31, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(ListeningProfileCard.figure(artist)).font(.system(size: 27, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(dim)
                    }
                }
                if let percent = profile.topTenPercent {
                    Text(ListeningProfileCard.topTenLine(percent, byTime: profile.ranksByTime)).font(.system(size: 22)).foregroundStyle(dim).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var topAlbums: some View {
        let gap: CGFloat = 16
        let side = (inner - gap * CGFloat(ListeningProfileEngine.topCount - 1)) / CGFloat(ListeningProfileEngine.topCount)
        return section("Top albums") {
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(profile.topAlbums.enumerated()), id: \.offset) { _, album in
                    VStack(alignment: .leading, spacing: 3) {
                        artwork(album.imageURL, width: side).padding(.bottom, 6)
                        Text(album.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                        Text(album.artist ?? "").font(.system(size: 19)).foregroundStyle(dim).lineLimit(1)
                    }
                    .frame(width: side, alignment: .leading)
                }
            }
        }
    }

    private func genres(_ width: CGFloat) -> some View {
        let label: CGFloat = 200
        let longest = width - label - 16
        return section("Genres") {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(profile.genres.enumerated()), id: \.offset) { _, genre in
                    HStack(spacing: 16) {
                        Text(genre.label.capitalized).font(.system(size: 24, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(width: label, alignment: .leading)
                        ZStack(alignment: .leading) {
                            Capsule().fill(tile)
                            Capsule().fill(palette.accentFill).frame(width: max(14, longest * genre.share))
                        }
                        .frame(width: longest, height: 14)
                    }
                }
            }
        }
    }

    private func decades(_ width: CGFloat) -> some View {
        section("Decades") {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(profile.decades.enumerated()), id: \.offset) { _, decade in
                    VStack(spacing: 8) {
                        UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6).fill(palette.accentFill).frame(height: max(4, 138 * decade.share))
                        Text(decade.label).font(.system(size: 18, weight: .medium)).foregroundStyle(dim).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(width: width, height: 170, alignment: .bottom)
        }
    }

    private var countries: some View {
        section(ListeningProfileCard.countriesTitle(profile.countryCount)) {
            VStack(spacing: 14) {
                ForEach(profile.countries, id: \.code) { country in
                    HStack(spacing: 16) {
                        Text(CountryNames.flag(forCode: country.code)).font(.system(size: 28))
                        Text(country.name).font(.system(size: 27, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 8)
                        Text("\(country.percent)%").font(.system(size: 26, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(dim)
                    }
                }
            }
        }
    }

    private func hours(_ width: CGFloat) -> some View {
        let tallest = max(1, profile.hours.max() ?? 1)
        return section("When I listen") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(profile.hours.enumerated()), id: \.offset) { _, count in
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(palette.accentFill)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, 112 * Double(count) / Double(tallest)))
                    }
                }
                .frame(width: width, height: 112, alignment: .bottom)
                if let hour = profile.busiestHour {
                    Text("Midnight to midnight · busiest at \(QueryPlayFilter.hourLabel(hour))").font(.system(size: 21)).foregroundStyle(dim).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
    }

    // MARK: Discovery

    private func discovery(_ found: ListeningProfile.Discovery) -> some View {
        let ring: CGFloat = 196
        let spacing: CGFloat = 36
        return section("Discoverer") {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: spacing) {
                    discoveryRing(found.newShare, side: ring)
                    waveform(found, width: inner - ring - spacing, height: ring)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("First listens above the line, repeats below, each to its own scale · one bar per \(found.sliceSpan)").font(.system(size: 21)).foregroundStyle(dim)
                    if let peak = ListeningProfileCard.peakLine(found) {
                        Text(peak).font(.system(size: 23, weight: .semibold)).foregroundStyle(palette.ink)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                if !found.finds.isEmpty { newFinds(found).padding(.top, 8) }
            }
        }
    }

    private func discoveryRing(_ share: Double, side: CGFloat) -> some View {
        let line: CGFloat = 22
        return ZStack {
            Circle().stroke(palette.fill(0.10), lineWidth: line)
            Circle().trim(from: 0, to: max(0.004, min(1, share)))
                .stroke(palette.accentFill, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(ListeningProfileCard.shareText(share)).font(.system(size: 50, weight: .heavy, design: .rounded).monospacedDigit()).foregroundStyle(palette.ink)
                Text("NEW TO ME").font(.system(size: 15, weight: .bold)).tracking(2).foregroundStyle(dim)
            }
        }
        .padding(line / 2)
        .frame(width: side, height: side)
    }

    /// A sound wave of the period: each bar's first listens rise from the line and its repeats hang below it. Each half has its own scale,
    /// because first listens are usually a small part of the plays and would barely show on the repeats' scale; the ring gives the share.
    private func waveform(_ found: ListeningProfile.Discovery, width: CGFloat, height: CGFloat) -> some View {
        let tallestNew = found.slices.map(\.new).max() ?? 0
        let tallestRepeat = found.slices.map(\.repeats).max() ?? 0
        let split: CGFloat = 4
        let half = (height - split) / 2
        let count = CGFloat(max(1, found.slices.count))
        let gap: CGFloat = count > 40 ? 3 : 5
        let bar = min(40, (width - gap * (count - 1)) / count)
        let radius = min(5, bar / 2)
        return HStack(alignment: .top, spacing: gap) {
            ForEach(Array(found.slices.enumerated()), id: \.offset) { index, slice in
                VStack(spacing: split) {
                    UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
                        .fill(index == found.peak ? AnyShapeStyle(palette.ink) : AnyShapeStyle(palette.accentFill))
                        .frame(height: slice.new > 0 ? max(3, half * CGFloat(slice.new) / CGFloat(max(1, tallestNew))) : 0)
                        .frame(height: half, alignment: .bottom)
                    UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius)
                        .fill(palette.text(0.24))
                        .frame(height: slice.repeats > 0 ? max(3, half * CGFloat(slice.repeats) / CGFloat(max(1, tallestRepeat))) : 0)
                        .frame(height: half, alignment: .top)
                }
                .frame(width: bar)
                .background {
                    // The bar with the most new music stands in a faint column of its own.
                    if index == found.peak { RoundedRectangle(cornerRadius: radius + 2).fill(palette.fill(0.14)).padding(.horizontal, -2).padding(.vertical, -6) }
                }
            }
        }
        .frame(width: width, height: height)
    }

    private func newFinds(_ found: ListeningProfile.Discovery) -> some View {
        let gap: CGFloat = 16
        let side = (inner - gap * CGFloat(ListeningProfileEngine.topCount - 1)) / CGFloat(ListeningProfileEngine.topCount)
        return VStack(alignment: .leading, spacing: 18) {
            Text("\(ListeningProfileCard.newArtistsLine(found.newArtists))\(found.newArtists > found.finds.count ? ". The ones that stuck:" : ":")")
                .font(.system(size: 24, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1).minimumScaleFactor(0.7)
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(found.finds.enumerated()), id: \.offset) { _, find in
                    VStack(spacing: 3) {
                        artwork(find.artist.imageURL, width: 140, round: true, symbol: "music.mic")
                            .overlay(Circle().strokeBorder(palette.accentFill, lineWidth: 3))
                            .padding(.bottom, 8)
                        Text(find.artist.name).font(.system(size: 21, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                        Text(find.artist.seconds.map(ListeningProfileCard.timeListened) ?? ListeningProfileCard.plays(find.artist.plays))
                            .font(.system(size: 20, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(dim).lineLimit(1)
                        Text(ListeningProfileCard.firstHeard(find.firstHeard, spansYears: found.spansYears)).font(.system(size: 18)).foregroundStyle(dim).lineLimit(1)
                    }
                    .frame(width: side)
                }
            }
            .frame(width: inner)
        }
    }

    private var seasons: some View {
        let gap: CGFloat = 18
        let side = (inner - gap * 3) / 4
        return section("For every season") {
            HStack(alignment: .top, spacing: gap) {
                ForEach(ListeningProfileCard.seasonPicks(profile, options), id: \.row.season) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.row.season.label).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(palette.ink)
                        Text("\(entry.row.percent)% of plays").font(.system(size: 19)).foregroundStyle(dim).padding(.bottom, 8)
                        artwork(entry.pick.imageURL, width: side).padding(.bottom, 6)
                        Text(entry.pick.album).font(.system(size: 22, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
                        Text(entry.pick.artist).font(.system(size: 20)).foregroundStyle(dim).lineLimit(1)
                        Text(ListeningProfileCard.value(entry.pick)).font(.system(size: 20, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(dim)
                    }
                    .frame(width: side, alignment: .leading)
                }
            }
        }
    }

    private var weather: some View {
        let picks = ListeningProfileCard.weatherPicks(profile, options)
        let gap: CGFloat = 18
        let layout = ListeningProfileCard.weatherLayout(picks.count, width: inner, gap: gap)
        return section("Come rain or shine") {
            VStack(spacing: 24) {
                ForEach(layout.rows, id: \.lowerBound) { row in
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(picks[row], id: \.row.choice) { entry in
                            weatherColumn(entry.row.choice, entry.pick, width: layout.side)
                        }
                    }
                }
            }
            .frame(width: inner)
        }
    }

    private func weatherColumn(_ choice: String, _ pick: ListeningProfile.AlbumPick, width: CGFloat) -> some View {
        // Five across leaves narrower columns, with the smaller text of the top albums; otherwise the text of the seasons.
        let wide = width > 200
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: ListeningProfileCard.weatherSymbol(choice)).font(.system(size: 20)).foregroundStyle(gold)
                Text(choice).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(palette.ink).lineLimit(1)
            }
            // The symbols differ in height; the covers stay level.
            .frame(height: 34).padding(.bottom, 8)
            artwork(pick.imageURL, width: width).padding(.bottom, 6)
            Text(pick.album).font(.system(size: wide ? 22 : 20, weight: .semibold)).foregroundStyle(palette.ink).lineLimit(1)
            Text(pick.artist).font(.system(size: wide ? 20 : 19)).foregroundStyle(dim).lineLimit(1)
            Text(ListeningProfileCard.value(pick)).font(.system(size: wide ? 20 : 19, weight: .medium, design: .rounded).monospacedDigit()).foregroundStyle(dim)
        }
        .frame(width: width, alignment: .leading)
    }

    private func topSong(_ song: ListeningProfile.Item) -> some View {
        HStack(spacing: 24) {
            artwork(song.imageURL, width: 132)
            VStack(alignment: .leading, spacing: 5) {
                heading(ListeningProfileCard.songTitle(profile))
                Text(song.name).font(.system(size: 33, weight: .bold, design: .rounded)).foregroundStyle(palette.ink).lineLimit(2).minimumScaleFactor(0.7)
                if let artist = song.artist { Text(artist).font(.system(size: 25)).foregroundStyle(dim).lineLimit(1) }
            }
            Spacer(minLength: 12)
            Text(ListeningProfileCard.songFigure(song)).font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(palette.ink).fixedSize()
        }
        .padding(20)
        .background(tile, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
