import SwiftUI
import SwiftData

/// How Timeline shows the history: month by month as a list, or one month at a time as a calendar. Remembered between visits.
enum TimelinePresentation: String, CaseIterable, Identifiable {
    case list, calendar
    var id: String { rawValue }
    var label: String { self == .list ? "List" : "Calendar" }
    static let storageKey = "timeline.presentation"
}

/// The days a month's grid shows, and moving around them. Pure, so the checks can test it.
enum CalendarGridLayout {
    /// The month's days in week rows: blanks (nil) before the 1st so it sits under its weekday (the week starts on the calendar's
    /// `firstWeekday`), then every day of the month.
    static func cells(month: Date, calendar: Calendar) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let first = interval.start
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: lead)
        var day = first
        while day < interval.end {
            cells.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return cells
    }

    /// The weekday initials in the order the grid's columns use.
    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        return (0..<7).map { symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }

    static func monthStart(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// `day` moved by `days` (the arrow keys: 1 sideways, 7 up and down), kept to local midnight.
    static func move(_ day: Date, by days: Int, calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: day) ?? day)
    }

    /// The months the calendar can show: from the month of the first play to the current month.
    static func clamp(_ month: Date, first: Date?, calendar: Calendar, now: Date = Date()) -> Date {
        let last = monthStart(now, calendar: calendar)
        let earliest = first.map { monthStart($0, calendar: calendar) } ?? last
        return min(max(monthStart(month, calendar: calendar), earliest), last)
    }

    /// A short length of time for a small cell: "45m", "3h 12m".
    static func compactDuration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// How strongly a day is shaded: nothing for no plays, then from faint to strong against the year's busiest day (square root, so
    /// ordinary days aren't all washed out by one huge one).
    static func shade(value: Int, yearMax: Int) -> Double {
        guard value > 0, yearMax > 0 else { return 0 }
        return 0.1 + 0.65 * (min(1, Double(value) / Double(yearMax))).squareRoot()
    }
}

extension CalendarHighlightKind {
    var symbol: String {
        switch self {
        // The trophy means Milestones everywhere in the app and the flag means flagged tracks, so a record day wears the crown.
        case .record: "crown.fill"
        case .milestone: "trophy.fill"
        case .streak: "flame.fill"
        case .wholeAlbum: "opticaldisc.fill"
        case .longSession: "headphones"
        case .newCountry: "globe"
        // Sparkles mean Ask; "first play" is the artist or album symbol with a plus badge.
        case .firstArtist: "person.badge.plus"
        case .firstAlbum: "rectangle.stack.badge.plus"
        }
    }
}

/// What the calendar shows, kept while Timeline switches between List and Calendar. The whole-history index is rebuilt only when the
/// plays, name corrections, origins or saved tracklists change; a month is cut from it in milliseconds.
@MainActor @Observable
final class TimelineCalendarModel {
    private(set) var index: CalendarIndex?
    private(set) var month: CalendarMonthResult?
    /// Local start of the month on screen.
    var displayedMonth: Date?
    /// Local start of the selected day.
    var selectedDay: Date?
    private(set) var isBuilding = false
    private(set) var errorMessage: String?

    private struct IndexKey: Equatable {
        let count: Int, first: Date?, last: Date?, names: Int, origins: Int, turnover: Int
    }
    private var indexKey: IndexKey?
    private var metric: TopChartsMetric = .scrobbles
    private var lovedSet: Set<String> = []
    private var imageLookup: [String: String] = [:]
    private var durationLookup: [String: Int] = [:]
    /// The weather and the trips (Weather & Trips), for a day's weather and the days spent away.
    private(set) var weather = WeatherSnapshot.empty
    /// The days of the month on screen spent on a trip, with where.
    private(set) var awayDays: [Date: String] = [:]
    private var requestID = UUID()
    private var monthRequestID = UUID()

    var hasPlays: Bool { !(index?.days.isEmpty ?? true) }

    func reload(container: ModelContainer, context: ModelContext, metric: TopChartsMetric) async {
        let id = UUID()
        requestID = id
        do {
            let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
            let origins = await QueryOriginSnapshot.load(container: container)
            let turnover = await offMain { AlbumTurnoverEngine.loadSnapshot(context: ModelContext(container)) }
            guard requestID == id else { return }
            let key = IndexKey(
                count: plays.count, first: plays.first?.playedAt, last: plays.last?.playedAt, names: NameCorrections.current.version,
                origins: origins.entries.count + origins.edits.count, turnover: turnover.tracklists.count + turnover.resolutions.count + turnover.editionResolutions.count
            )
            if key != indexKey || index == nil {
                isBuilding = index == nil
                let built = await Task.detached(priority: .utility) { CalendarEngine.buildIndex(scrobbles: plays, origins: origins, turnover: turnover) }.value
                guard requestID == id else { return }
                index = built
                indexKey = key
                isBuilding = false
            }
            weather = await offMain { WeatherSnapshot.load() }
            // Read in a background context: the picture lookup alone takes a noticeable moment on a large library.
            let (loved, images) = try await offMain(priority: .userInitiated) { [container] in
                let background = ModelContext(container)
                return (LovedTracksEngine.lovedSet(context: background), try ImageResolutionEngine.imageLookup(context: background))
            }
            guard requestID == id else { return }
            lovedSet = loved
            imageLookup = images
            durationLookup = metric == .timeListened
                ? await DurationEngine.resolveDurationLookup(context: context, client: DeezerAPIClient(), scrobbles: plays)
                : [:]
            guard requestID == id else { return }
            self.metric = metric
            errorMessage = nil
            if displayedMonth == nil {
                displayedMonth = CalendarGridLayout.monthStart(index?.lastDay ?? Date(), calendar: AppCalendars.listening)
            }
            await refreshMonth()
        } catch {
            guard requestID == id else { return }
            isBuilding = false
            errorMessage = "\(error)"
        }
    }

    /// Shows the month containing `date` (kept within the months that have history).
    func show(month date: Date) {
        let calendar = AppCalendars.listening
        let target = CalendarGridLayout.clamp(date, first: index?.firstDay, calendar: calendar)
        guard target != displayedMonth || month?.monthStart != target else { return }
        displayedMonth = target
        Task { await refreshMonth() }
    }

    func step(months: Int) {
        guard let current = displayedMonth, let target = AppCalendars.listening.date(byAdding: .month, value: months, to: current) else { return }
        show(month: target)
    }

    func select(_ day: Date) {
        selectedDay = day
        let calendar = AppCalendars.listening
        if CalendarGridLayout.monthStart(day, calendar: calendar) != displayedMonth { show(month: day) }
    }

    private func refreshMonth() async {
        guard let index, let displayedMonth else { return }
        let id = UUID()
        monthRequestID = id
        let (metric, loved, images, durations) = (metric, lovedSet, imageLookup, durationLookup)
        let computed = await Task.detached(priority: .userInitiated) {
            CalendarEngine.month(displayedMonth, index: index, metric: metric, durationLookup: durations, lovedSet: loved, imageLookup: images)
        }.value
        guard monthRequestID == id else { return }
        month = computed
        awayDays = CalendarEngine.awayDays(in: displayedMonth, trips: weather.trips.map(\.trip))
    }

    /// The selected day's weather, trip and earlier years.
    var selectedContext: CalendarDayContext {
        guard let index, let selectedDay else { return .empty }
        return CalendarEngine.context(for: selectedDay, index: index, weather: weather)
    }

    var hasTrips: Bool { !weather.trips.isEmpty }
}

/// The calendar view of Timeline: one month as a grid of days, shaded by how much you listened, with each day's top album, top artist
/// and the icons of its highlights.
struct TimelineCalendarSection: View {
    @Bindable var model: TimelineCalendarModel
    let metric: TopChartsMetric
    let width: CGFloat
    /// Opens a day's plays in Query (nil hides the button).
    var openQuery: ((QuerySpec, String) -> Void)? = nil
    @FocusState private var gridFocused: Bool

    private var calendar: Calendar { AppCalendars.listening }
    private static let spacing: CGFloat = 6
    private static let panelWidth: CGFloat = 310
    /// Wide enough for the day panel beside the grid; narrower, it goes below.
    private var panelBeside: Bool { width >= 980 }
    private var gridWidth: CGFloat { panelBeside ? width - Self.panelWidth - 16 : width }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let errorMessage = model.errorMessage, model.index == nil {
                ContentUnavailableView("Failed to load the calendar", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else if model.index == nil || model.isBuilding {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing the calendar…").font(AppTypography.metadata).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else if !model.hasPlays {
                HistoryEmptyState {
                    ContentUnavailableView("No listening history yet", systemImage: "calendar",
                                           description: Text("Sync your Last.fm history to see what you played each day."))
                }
            } else if let displayed = model.displayedMonth {
                monthHeader(displayed)
                if panelBeside {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            grid(displayed)
                            legend
                        }
                        .frame(width: gridWidth)
                        dayPanel.frame(width: Self.panelWidth)
                    }
                } else {
                    grid(displayed)
                    dayPanel
                    legend
                }
            }
        }
    }

    // MARK: Header

    private var firstMonth: Date? { model.index?.firstDay.map { CalendarGridLayout.monthStart($0, calendar: calendar) } }
    private var lastMonth: Date { CalendarGridLayout.monthStart(Date(), calendar: calendar) }

    private func monthHeader(_ displayed: Date) -> some View {
        let years = Array(Set((model.index?.days ?? []).map { calendar.component(.year, from: $0) })).sorted(by: >)
        return HStack(spacing: 8) {
            Button { model.step(months: -1) } label: { Image(systemName: "chevron.left") }
                .disabled(firstMonth.map { displayed <= $0 } ?? true)
                .help("Previous month")
            Menu {
                ForEach(years, id: \.self) { year in
                    Button(String(year)) {
                        var parts = calendar.dateComponents([.month], from: displayed)
                        parts.year = year
                        parts.day = 1
                        if let target = calendar.date(from: parts) { model.show(month: target) }
                    }
                }
            } label: {
                Text(displayed.formatted(.dateTime.month(.wide).year()))
                    .font(AppTypography.sectionTitle)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Jump to the same month in another year")
            Button { model.step(months: 1) } label: { Image(systemName: "chevron.right") }
                .disabled(displayed >= lastMonth)
                .help("Next month")
            Button("Today") {
                let today = calendar.startOfDay(for: Date())
                model.select(today)
                gridFocused = true
            }
            .disabled(displayed == lastMonth && model.selectedDay == calendar.startOfDay(for: Date()))
            Spacer(minLength: 8)
            if let month = model.month, month.monthStart == displayed {
                Text(monthSummary(month))
                    .font(AppTypography.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.borderless)
    }

    private func monthSummary(_ month: CalendarMonthResult) -> String {
        let total = month.days.reduce(0) { $0 + $1.value }
        let amount = metric == .timeListened ? DurationEngine.formatTimeListened(total) : "\(total.formatted()) \(total == 1 ? "play" : "plays")"
        return "\(amount) · \(month.days.count) \(month.days.count == 1 ? "day" : "days") with plays"
    }

    // MARK: Grid

    private var cellWidth: CGFloat { max(36, (gridWidth - Self.spacing * 6) / 7) }

    private var dayPanel: some View {
        let selected = model.selectedDay
        let day = selected.flatMap { s in model.month?.days.first { $0.dayStart == s } }
        return CalendarDayPanel(
            date: selected, day: day, context: model.selectedContext, unit: model.weather.unit, metric: metric, openQuery: openQuery,
            selectDay: { model.select($0) }
        )
    }
    private var cellHeight: CGFloat { min(150, max(60, cellWidth * 0.92)) }

    private func grid(_ displayed: Date) -> some View {
        let cells = CalendarGridLayout.cells(month: displayed, calendar: calendar)
        let byDay = Dictionary(uniqueKeysWithValues: (model.month?.monthStart == displayed ? model.month?.days ?? [] : []).map { ($0.dayStart, $0) })
        let columns = Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: 7)
        let today = calendar.startOfDay(for: Date())
        let first = model.index?.firstDay
        return VStack(spacing: Self.spacing) {
            LazyVGrid(columns: columns, spacing: Self.spacing) {
                ForEach(Array(CalendarGridLayout.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(AppTypography.metadata).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: Self.spacing) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        CalendarDayCell(
                            date: date, day: byDay[date], away: model.awayDays[date], metric: metric, yearMax: model.month?.yearMaxValue ?? 0,
                            width: cellWidth, height: cellHeight,
                            isToday: date == today, isSelected: model.selectedDay == date,
                            isOutsideHistory: date > today || (first.map { date < $0 } ?? true)
                        ) {
                            model.select(date)
                            gridFocused = true
                        }
                    } else {
                        Color.clear.frame(height: cellHeight)
                    }
                }
            }
        }
        .focusable()
        .focused($gridFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let offset: Int
            switch press.key {
            case .leftArrow: offset = -1
            case .rightArrow: offset = 1
            case .upArrow: offset = -7
            default: offset = 7
            }
            let from = model.selectedDay ?? (displayed == lastMonth ? today : displayed)
            let target = CalendarGridLayout.move(from, by: offset, calendar: calendar)
            guard target <= today, first.map({ target >= calendar.startOfDay(for: $0) }) ?? false else { return .handled }
            model.select(target)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days of \(displayed.formatted(.dateTime.month(.wide).year()))")
    }

    // MARK: Legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach([0.15, 0.4, 0.7, 1.0], id: \.self) { fraction in
                        VStack(spacing: 0) {
                            RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.25 + 0.6 * fraction)).frame(width: 18, height: 14)
                            Capsule().fill(Color.accentColor).frame(width: 18 * fraction, height: 2).frame(width: 18, alignment: .leading).padding(.top, 2)
                        }
                    }
                }
                Text(metric == .timeListened
                     ? "Brighter cover, longer bar: more time listened, against the year's busiest day"
                     : "Brighter cover, longer bar: more plays, against the year's busiest day")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(CalendarHighlightKind.allCases, id: \.self) { kind in
                    Label(kind.label, systemImage: kind.symbol)
                        .font(AppTypography.metadata)
                        .foregroundStyle(.secondary)
                }
                if model.hasTrips {
                    Label("Away on a trip", systemImage: CalendarDayContext.awaySymbol)
                        .font(AppTypography.metadata)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One day of the grid: the cover of the day's most played album fills the tile, brighter and more colourful the busier the day; a bar
/// along the bottom shows the day against the year's busiest; the count and what it counts sit over the cover.
struct CalendarDayCell: View {
    let date: Date
    let day: CalendarDay?
    /// Where the day was spent, when it was on a trip.
    var away: String? = nil
    let metric: TopChartsMetric
    let yearMax: Int
    let width: CGFloat
    let height: CGFloat
    let isToday: Bool
    let isSelected: Bool
    let isOutsideHistory: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    /// The icons of the day's highlights, each kind once, after the trip's when the day was spent away.
    private var symbols: [String] {
        var seen: [CalendarHighlightKind] = []
        for h in day?.highlights ?? [] where !seen.contains(h.kind) { seen.append(h.kind) }
        return (away == nil ? [] : [CalendarDayContext.awaySymbol]) + seen.map(\.symbol)
    }

    /// 0…1: the day against the year's busiest, on a square-root scale so quiet days still register.
    private var intensity: Double {
        guard let day, yearMax > 0 else { return 0 }
        return min(1, Double(day.value) / Double(yearMax)).squareRoot()
    }

    private var valueText: String? {
        guard let day else { return nil }
        return metric == .timeListened ? CalendarGridLayout.compactDuration(day.value) : day.value.formatted()
    }

    /// What the number counts, written under it when there is room.
    private var unitText: String {
        guard let day else { return "" }
        if metric == .timeListened { return isLarge ? "listened that day" : "listened" }
        if isLarge { return day.plays == 1 ? "play that day" : "plays that day" }
        return day.plays == 1 ? "play" : "plays"
    }

    private var album: TimelineTopItem? { day?.topAlbums.first }
    private var hasArt: Bool { album?.imageURL != nil }
    private var isLarge: Bool { width >= 110 && height >= 96 }
    private var isTiny: Bool { width < 64 }
    private var maxIcons: Int { width >= 110 ? 3 : (width >= 76 ? 2 : 1) }
    private var corner: CGFloat { isTiny ? 6 : 10 }

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .topLeading) {
                backdrop
                if day != nil && hasArt { scrim }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 2) {
                        dayNumber
                        Spacer(minLength: 0)
                        highlightIcons
                    }
                    if isLarge, let album, day != nil { coverName(album).padding(.top, 2) }
                    Spacer(minLength: 0)
                    if day != nil { caption }
                }
                .padding(isTiny ? 4 : 7)
                if day != nil { meter }
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(day == nil ? 0.06 : 0.0), lineWidth: isSelected ? 2.5 : 1)
            }
            .shadow(color: .black.opacity(isSelected || isHovered ? 0.35 : 0), radius: isSelected ? 8 : 5, y: 2)
            .scaleEffect(isHovered && day != nil && !isSelected ? 1.03 : 1)
            .opacity(isOutsideHistory ? 0.4 : 1)
            .contentShape(RoundedRectangle(cornerRadius: corner))
        }
        .buttonStyle(.plain)
        .disabled(isOutsideHistory && day == nil)
        .onHover { hovering in withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering } }
        .zIndex(isHovered || isSelected ? 1 : 0)
        .help(tooltip)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The cover, or a shaded tile on a day without one; a faint tile on a day without plays.
    @ViewBuilder
    private var backdrop: some View {
        if day == nil {
            Rectangle().fill(Color.primary.opacity(isOutsideHistory ? 0.02 : 0.035))
        } else if hasArt, let url = album?.imageURL {
            GeometryReader { geo in
                ArtworkImage(urlString: url, contentMode: .fill) { shadedTile }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .saturation(0.25 + 0.75 * intensity)
                    .brightness(-0.28 * (1 - intensity))
            }
        } else {
            shadedTile
        }
    }

    private var shadedTile: some View {
        Rectangle().fill(Color.accentColor.opacity(CalendarGridLayout.shade(value: day?.value ?? 0, yearMax: yearMax)))
    }

    /// Darkens the top and the bottom of a cover, so the day number and the caption read on any picture.
    private var scrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.6), location: 0),
                .init(color: .black.opacity(0.3), location: 0.24),
                .init(color: .black.opacity(0.0), location: 0.4),
                .init(color: .black.opacity(0.45), location: 0.58),
                .init(color: .black.opacity(0.82), location: 0.8),
                .init(color: .black.opacity(0.9), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    /// Text over a cover is white; elsewhere it follows the appearance.
    private var ink: Color { day != nil && hasArt ? .white : .primary }

    private var dayNumber: some View {
        Text(date.formatted(.dateTime.day()))
            .font(.system(size: isTiny ? 11 : (isLarge ? 15 : 13), weight: isToday ? .heavy : .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(isToday ? Color.white : (day == nil ? Color.secondary : ink))
            .padding(.horizontal, isToday ? 6 : 0)
            .padding(.vertical, isToday ? 1 : 0)
            .background(isToday ? Color.accentColor : Color.clear, in: Capsule())
            .shadow(color: .black.opacity(day != nil && hasArt ? 0.5 : 0), radius: 2)
    }

    /// The name of the album on the cover, under the day number, so it reads as the cover's caption rather than the count's.
    private func coverName(_ album: TimelineTopItem) -> some View {
        Text(album.name)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(ink.opacity(0.85))
            .lineLimit(1)
            .shadow(color: .black.opacity(hasArt ? 0.6 : 0), radius: 1.5, y: 0.5)
            .shadow(color: .black.opacity(hasArt ? 0.4 : 0), radius: 4)
    }

    /// The day's number of plays (or time listened) and what it counts: the whole day, not the album on the cover.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let valueText {
                    Text(valueText)
                        .font(.system(size: isTiny ? 13 : (isLarge ? 22 : 17), weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if !isTiny {
                    Text(unitText)
                        .font(.system(size: isLarge ? 11 : 10, weight: .medium))
                        .foregroundStyle(ink.opacity(0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .layoutPriority(-1)
                }
            }
        }
        .shadow(color: .black.opacity(hasArt ? 0.6 : 0), radius: 1.5, y: 0.5)
        .shadow(color: .black.opacity(hasArt ? 0.4 : 0), radius: 4)
        .padding(.bottom, 3)
    }

    /// A bar along the bottom edge: the day against the year's busiest day.
    private var meter: some View {
        GeometryReader { geo in
            VStack {
                Spacer(minLength: 0)
                ZStack(alignment: .leading) {
                    Rectangle().fill((hasArt ? Color.white : Color.primary).opacity(0.18))
                    Rectangle().fill(Color.accentColor).frame(width: max(3, geo.size.width * intensity))
                }
                .frame(height: isTiny ? 2 : 3)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var highlightIcons: some View {
        let all = symbols
        let shown = all.prefix(maxIcons)
        if !shown.isEmpty {
            HStack(spacing: 3) {
                ForEach(Array(shown), id: \.self) { symbol in
                    Image(systemName: symbol).font(.system(size: isLarge ? 10 : 8.5, weight: .semibold))
                }
                if all.count > shown.count {
                    Text("+\(all.count - shown.count)").font(.system(size: isLarge ? 10 : 8.5, weight: .semibold).monospacedDigit())
                }
            }
            .foregroundStyle(day != nil && hasArt ? Color.white : Color.secondary)
            .padding(.horizontal, isTiny ? 0 : 5)
            .padding(.vertical, isTiny ? 0 : 3)
            .background {
                if !isTiny { Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, day != nil && hasArt ? .dark : .light).opacity(day != nil && hasArt ? 1 : 0) }
            }
        }
    }

    private var amountText: String {
        guard let day else { return "No plays" }
        return metric == .timeListened ? DurationEngine.formatTimeListened(day.value) : "\(day.plays.formatted()) \(day.plays == 1 ? "play" : "plays")"
    }

    private var tooltip: String {
        var lines = ["\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())): \(amountText)"]
        if let away { lines.append("Away: \(away)") }
        if day != nil, yearMax > 0, let value = day?.value {
            lines.append("\(Int((Double(value) / Double(yearMax) * 100).rounded()))% of the year's busiest day")
        }
        if let album = day?.topAlbums.first { lines.append("Top album: \(album.name)\(album.artist.map { " by \($0)" } ?? "")") }
        if let artist = day?.topArtists.first { lines.append("Top artist: \(artist.name)") }
        for h in (day?.highlights ?? []).prefix(4) { lines.append(h.title) }
        if let extra = day.map({ $0.highlights.count - 4 }), extra > 0 { lines.append("and \(extra) more") }
        return lines.joined(separator: "\n")
    }

    private var accessibilityText: String {
        var text = "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(amountText)"
        if let away { text += ", away in \(away)" }
        if let h = day?.highlights, !h.isEmpty { text += ", \(h.count) \(h.count == 1 ? "highlight" : "highlights")" }
        return text
    }
}
