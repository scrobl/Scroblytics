import AppKit
import SwiftUI

/// The card for one calendar day: the date large, where it was spent and its weather, the totals, plays across the hours as bars, a strip
/// of the day's album covers, its top three artists, albums and tracks, its times and highlights. Each part after the totals can be
/// switched off in the popover (`ShareDayDetail.controls`); everything it draws is handed in.
struct ShareDayCardView: View {
    let card: ShareCard
    let day: ShareDayDetail
    let options: ShareOptions
    let identity: ShareIdentity
    let images: [String: NSImage]

    @Environment(\.sharePalette) private var palette

    private var profile: ShareProfile { card.profile ?? ShareProfile(kind: "", subtitle: "", heroImageURL: nil, stats: [], chips: [], trend: []) }
    private var size: CGSize { options.size.points }
    private var isWide: Bool { options.size == .wide }
    private var isSquare: Bool { options.size == .square }
    private let margin: CGFloat = 64

    private var showsHours: Bool { options.flag(ShareDayDetail.hoursFlag, true) && day.peakHour != nil }
    private var showsCovers: Bool { options.flag(ShareDayDetail.coversFlag, true) && !coverURLs.isEmpty }
    private var showsLists: Bool { options.flag(ShareDayDetail.listsFlag, true) && !day.lists.isEmpty }
    private var showsTimes: Bool { options.flag(ShareDayDetail.timesFlag, true) && !day.times.isEmpty }
    private var showsHighlights: Bool { options.flag(ShareDayDetail.highlightsFlag, true) && !highlightChips.isEmpty }

    /// The covers that have a loaded picture, as many as fit across.
    private var coverURLs: [String] {
        Array(day.covers.filter { images[$0] != nil }.prefix(day.coverLimit(options)))
    }

    /// With no lists, or short ones, the hours chart grows to fill the card.
    private var hoursFill: Bool { showsHours && (!showsLists || (day.lists.map(\.entries.count).max() ?? 0) < 3) }

    /// The day's highlights without the trip, which has its own line.
    private var highlightChips: [ShareChip] { profile.chips.filter { $0.symbol != CalendarDayContext.awaySymbol } }

    /// The totals without the weather tile: the weather has its own line under the date.
    private var stats: [ShareStat] { profile.stats }

    private var backgroundURL: String? { day.covers.first ?? profile.highlights.first { $0.imageURL != nil }?.imageURL }

    var body: some View {
        ZStack {
            ShareCardBackground(size: size, imageURL: backgroundURL, images: images)
            VStack(alignment: .leading, spacing: 0) {
                if isWide { wideBody } else { narrowBody }
                if ShareCardFooter.isShown(identity) {
                    ShareCardFooter(identity: identity).padding(.top, 18)
                }
            }
            .padding(margin)
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, palette.colorScheme)
    }

    // MARK: Layouts

    private var narrowBody: some View {
        VStack(alignment: .leading, spacing: isSquare ? 20 : 28) {
            header(titleSize: isSquare ? 76 : 88)
            ShareStatGrid(stats: stats, columns: min(4, max(stats.count, 1)), valueSize: isSquare ? 36 : 42)
            if showsHours { hoursPanel(barHeight: isSquare ? 74 : 120, fills: hoursFill) }
            if showsCovers { coverStrip }
            if showsLists { lists(thumbnail: isSquare ? 0 : 52) }
            if showsTimes { timesRow }
            if showsHighlights { ShareChipFlow(chips: highlightChips, maxRows: isSquare ? 1 : 2) }
            if !hoursFill { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var wideBody: some View {
        HStack(alignment: .top, spacing: 56) {
            VStack(alignment: .leading, spacing: 28) {
                header(titleSize: 96)
                ShareStatGrid(stats: stats, columns: 2, valueSize: 46)
                // With no highlights to follow, lined up with the bottom of the other side when that fills the card.
                if hoursFill && !showsHighlights { Spacer(minLength: 0) }
                if showsTimes { timesRow }
                if showsHighlights { ShareChipFlow(chips: highlightChips, maxRows: 3) }
                if !hoursFill || showsHighlights { Spacer(minLength: 0) }
            }
            .frame(width: 680, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 28) {
                if showsHours { hoursPanel(barHeight: 170, fills: hoursFill) }
                if showsCovers { coverStrip }
                if showsLists { lists(thumbnail: 52) }
                if !hoursFill { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Parts

    /// The weekday small and spaced, the date large, the person's own line, then the trip and the weather.
    private func header(titleSize: CGFloat) -> some View {
        let typed = options.customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = options.customSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(day.weekday.uppercased())
                    .font(.system(size: 26, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(palette.accent)
                Spacer(minLength: 0)
                if options.showDate {
                    Text(card.generatedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(palette.text(0.55))
                }
            }
            Text(typed.isEmpty ? day.date : typed)
                .font(.system(size: titleSize, weight: .heavy, design: .rounded))
                .foregroundStyle(palette.ink)
                .lineLimit(isWide ? 2 : 1)
                .minimumScaleFactor(0.5)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(palette.text(0.75))
                    .lineLimit(2)
            }
            let weather = options.showWeather ? profile.weather?.value : nil
            if day.trip != nil || weather != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 28) { surroundings(weather) }
                    VStack(alignment: .leading, spacing: 6) { surroundings(weather) }
                }
                .padding(.top, 6)
            }
        }
    }

    @ViewBuilder
    private func surroundings(_ weather: String?) -> some View {
        if let trip = day.trip { lineLabel(trip, symbol: CalendarDayContext.awaySymbol) }
        if let weather { lineLabel(weather, symbol: day.weatherSymbol ?? "cloud.sun") }
    }

    private func lineLabel(_ text: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(palette.accent)
            Text(text).font(.system(size: 26, weight: .medium)).foregroundStyle(palette.text(0.78)).lineLimit(1)
        }
        .fixedSize()
    }

    /// A small spaced-out label over a part of the card.
    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 19, weight: .bold))
            .tracking(2)
            .foregroundStyle(palette.text(0.55))
    }

    /// Plays in each hour of the day as bars from midnight to 11 PM, the busiest one in full colour and named, in Overview's day and
    /// night colours. The bars are `barHeight` tall, or at least that and as tall as the card has room for.
    private func hoursPanel(barHeight: CGFloat, fills: Bool) -> some View {
        let most = max(day.hourly.max() ?? 1, 1)
        let peak = day.peakHour
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("Through the day")
                Spacer(minLength: 0)
                if let peak {
                    Text("Busiest hour  \(ShareDayDetail.hourLabel(peak)) · \(day.hourly[peak].formatted()) \(day.hourUnit)")
                        .font(.system(size: 21, weight: .semibold).monospacedDigit())
                        .foregroundStyle(palette.text(0.7))
                }
            }
            GeometryReader { geo in
                HStack(alignment: .bottom, spacing: isWide ? 8 : 6) {
                    ForEach(0..<24, id: \.self) { hour in
                        let value = day.hourly.indices.contains(hour) ? day.hourly[hour] : 0
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(value == 0 ? palette.fill(0.10) : HeatColorScale.hourColor(hour).opacity(hour == peak ? 1 : 0.55))
                            .frame(height: value == 0 ? 3 : max(6, geo.size.height * CGFloat(value) / CGFloat(most)))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
            .frame(minHeight: barHeight, maxHeight: fills ? .infinity : barHeight)
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(ShareDayDetail.hourLabel(hour))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(palette.text(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(22)
        .background(palette.fill(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// The day's album covers side by side, most played first, in one row or two (`ShareDayDetail.coverGrid`), sized from the card's
    /// width so they are square.
    private var coverStrip: some View {
        let urls = coverURLs
        let grid = day.coverGrid(options, available: urls.count)
        let spacing: CGFloat = isSquare ? 10 : 14
        let width = isWide ? size.width - margin * 2 - 680 - 56 : size.width - margin * 2
        let side = (width - spacing * CGFloat(grid.columns - 1)) / CGFloat(grid.columns)
        return VStack(alignment: .leading, spacing: spacing) {
            ForEach(0..<grid.rows, id: \.self) { row in
                HStack(spacing: spacing) {
                    ForEach(Array(urls.dropFirst(row * grid.columns).prefix(grid.columns).enumerated()), id: \.offset) { _, url in
                        if let image = images[url] {
                            Image(nsImage: image).resizable().scaledToFill()
                                .frame(width: side, height: side)
                                .clipShape(RoundedRectangle(cornerRadius: side * 0.1, style: .continuous))
                                .shadow(color: palette.shadow(0.35), radius: 8, y: 4)
                        }
                    }
                }
            }
        }
    }

    /// Top artists, albums and tracks, side by side.
    private func lists(thumbnail: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 28) {
            ForEach(Array(day.lists.enumerated()), id: \.offset) { _, list in
                VStack(alignment: .leading, spacing: 12) {
                    sectionLabel(list.title)
                    ForEach(Array(list.entries.enumerated()), id: \.offset) { index, entry in
                        listRow(index + 1, entry, thumbnail: thumbnail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func listRow(_ rank: Int, _ entry: ShareDayDetail.Entry, thumbnail: CGFloat) -> some View {
        HStack(spacing: 12) {
            if thumbnail > 0 {
                Group {
                    if let url = entry.imageURL, let image = images[url] {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            palette.fill(0.10)
                            Text("\(rank)").font(.system(size: thumbnail * 0.4, weight: .bold, design: .rounded)).foregroundStyle(palette.text(0.4))
                        }
                    }
                }
                .frame(width: thumbnail, height: thumbnail)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text("\(rank)")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.accent)
                    .frame(width: 22, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text([entry.subtitle, options.showValues ? entry.value : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(palette.text(0.6))
                    .lineLimit(1)
            }
        }
    }

    /// First play, last play and the longest session, as small labelled figures in a row.
    private var timesRow: some View {
        HStack(alignment: .top, spacing: 36) {
            ForEach(Array(day.times.enumerated()), id: \.offset) { _, time in
                VStack(alignment: .leading, spacing: 4) {
                    sectionLabel(time.label)
                    Text(time.value)
                        .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
