import SwiftUI
import SwiftData

/// How Timeline shows the history: month by month as a list, or one month at a time as a calendar. Remembered between visits.
enum TimelinePresentation: String, CaseIterable, Identifiable {
    case list, calendar
    var id: String { rawValue }
    var label: String { self == .list ? "List" : "Calendar" }
    static let storageKey = "timeline.presentation"
}

/// What a day of the calendar shows. Remembered between visits; an unknown saved value falls back to `standard`.
enum CalendarDayStyle: String, CaseIterable, Identifiable {
    case smallCover, fullCover, heatMap, hours
    var id: String { rawValue }
    static let storageKey = "timeline.calendar.dayStyle"
    static let standard = CalendarDayStyle.smallCover

    var label: String {
        switch self {
        case .smallCover: "Small Cover"
        case .fullCover: "Full Cover"
        case .heatMap: "Heat Map"
        case .hours: "Shape of the Day"
        }
    }

    /// Each hour's height (0…1) against the day's own busiest hour, so a quiet day's shape is as readable as a busy one's; the count
    /// beside it says how much. An hour with plays is never flatter than a visible sliver.
    static func hourHeights(_ hourly: [Int]) -> [Double] {
        guard let peak = hourly.max(), peak > 0 else { return hourly.map { _ in 0 } }
        return hourly.map { $0 <= 0 ? 0 : max(0.08, Double($0) / Double(peak)) }
    }

    /// Whether white text reads on `tint` laid at `opacity` over the window's background (contrast 4.5 or better); black is used when it
    /// doesn't, so the count stays legible with any accent colour. Components are sRGB, 0…1.
    static func usesWhiteText(red: Double, green: Double, blue: Double, opacity: Double, dark: Bool) -> Bool {
        let base = dark ? 0.12 : 1.0
        func linear(_ c: Double) -> Double {
            let v = c * opacity + base * (1 - opacity)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return 1.05 / (luminance + 0.05) >= 4.5
    }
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

    /// The shortest useful length, for a tile that shares its width with a cover: "45m", "4.9h", "11h".
    static func shortestDuration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes)m" }
        let tenths = Int((Double(minutes) / 6).rounded())
        return tenths >= 100 || tenths % 10 == 0 ? "\(Int((Double(minutes) / 60).rounded()))h" : "\(tenths / 10).\(tenths % 10)h"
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
            let durations = metric == .timeListened
                ? await DurationEngine.resolveDurationLookup(context: context, client: DeezerAPIClient(), scrobbles: plays)
                : [:]
            guard requestID == id else { return }
            durationLookup = durations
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
    /// The metric chosen at the top of the page.
    let chosenMetric: TopChartsMetric
    let width: CGFloat
    /// Opens a day's plays in Query (nil hides the button).
    var openQuery: ((QuerySpec, String) -> Void)? = nil
    /// Fixes the day style instead of reading the saved one (layout snapshots).
    var styleOverride: CalendarDayStyle? = nil
    /// Shows this day's hover card without a pointer (layout snapshots).
    var hoverOverride: Date? = nil
    /// The day whose hover card is showing.
    @State private var hoveredDay: Date?
    /// The day under the pointer, whether or not its card is showing yet. Leaving one day can be reported after entering the next.
    @State private var pointerDay: Date?
    @State private var hoverTask: Task<Void, Never>?
    @State private var pointer = CalendarPointer()
    @AppStorage(CalendarDayStyle.storageKey) private var savedStyle = CalendarDayStyle.standard
    @FocusState private var gridFocused: Bool

    /// The metric the numbers on screen were worked out for: until the chosen one is ready, the old numbers keep their own unit.
    private var metric: TopChartsMetric { model.month?.metric ?? chosenMetric }

    private var style: CalendarDayStyle { styleOverride ?? savedStyle }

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
                    // Above the panel, which a hover card on the last weeks can reach over.
                    grid(displayed).zIndex(1)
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
            Menu {
                Picker("Day style", selection: $savedStyle) {
                    ForEach(CalendarDayStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text("Style: \(style.label)")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose what each day shows")
            Spacer(minLength: 8)
            if metric != chosenMetric, model.errorMessage == nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(chosenMetric == .timeListened ? "Calculating time listened…" : "Counting plays…")
                        .font(AppTypography.metadata)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if let month = model.month, month.monthStart == displayed {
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
                            style: style, date: date, day: byDay[date], away: model.awayDays[date], metric: metric, yearMax: model.month?.yearMaxValue ?? 0,
                            width: cellWidth, height: cellHeight,
                            isToday: date == today, isSelected: model.selectedDay == date,
                            isOutsideHistory: date > today || (first.map { date < $0 } ?? true),
                            onHover: { hover(date, $0) }
                        ) {
                            dismissHover()
                            model.select(date)
                            gridFocused = true
                        }
                        .anchorPreference(key: CalendarTileBounds.self, value: .bounds) { [date: $0] }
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
            dismissHover()
            model.select(target)
            return .handled
        }
        .overlayPreferenceValue(CalendarTileBounds.self) { bounds in
            GeometryReader { geo in
                if hoverOverride == nil { CalendarPointerProbe(pointer: pointer, tiles: bounds.mapValues { geo[$0] }) }
                if let date = hoverOverride ?? hoveredDay, let anchor = bounds[date] {
                    CalendarHoverCardPlacement(tile: geo[anchor]) {
                        CalendarHoverCard(date: date, day: byDay[date], away: model.awayDays[date], metric: metric, yearMax: model.month?.yearMaxValue ?? 0)
                    }
                    .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
        }
        .onChange(of: displayed) { dismissHover() }
        // Leaving can go unreported when the pointer moves fast, so an open card checks for itself that the pointer is still there.
        .task(id: hoveredDay != nil) {
            while hoveredDay != nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                if !Task.isCancelled, !pointer.isOverTiles { hoveredDay = nil }
            }
        }
        .onDisappear { dismissHover() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days of \(displayed.formatted(.dateTime.month(.wide).year()))")
    }

    /// The card waits for the pointer to rest on a day; once one is showing, moving to another day swaps it at once.
    private func hover(_ date: Date, _ inside: Bool) {
        if inside {
            pointerDay = date
            hoverTask?.cancel()
            if hoveredDay != nil { hoveredDay = date; return }
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(450))
                // The pointer may have left without a report.
                guard !Task.isCancelled, pointer.isOver(date) else { return }
                withAnimation(.easeOut(duration: 0.12)) { hoveredDay = date }
            }
        } else if pointerDay == date {
            pointerDay = nil
            // A short grace, so crossing the gap between two days doesn't close the card.
            hoverTask?.cancel()
            hoverTask = Task {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                hoveredDay = nil
            }
        }
    }

    private func dismissHover() {
        hoverTask?.cancel()
        hoveredDay = nil
    }

    // MARK: Legend

    private var legendText: String {
        let time = metric == .timeListened
        switch style {
        case .smallCover: return "The day's most played album, and \(time ? "the time listened" : "all plays") that day"
        case .fullCover: return "Brighter cover, longer bar: more \(time ? "time listened" : "plays"), against the year's busiest day"
        case .heatMap: return "Stronger colour: more \(time ? "time listened" : "plays"), against the year's busiest day"
        case .hours: return "\(time ? "Time listened" : "Plays") in each hour, midnight to midnight, against that day's own busiest hour. Orange is 6 AM to 6 PM, blue is night"
        }
    }

    @ViewBuilder
    private var legendSwatch: some View {
        switch style {
        case .smallCover:
            EmptyView()
        case .fullCover:
            HStack(spacing: 3) {
                ForEach([0.15, 0.4, 0.7, 1.0], id: \.self) { fraction in
                    VStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.25 + 0.6 * fraction)).frame(width: 18, height: 14)
                        Capsule().fill(Color.accentColor).frame(width: 18 * fraction, height: 2).frame(width: 18, alignment: .leading).padding(.top, 2)
                    }
                }
            }
        case .heatMap:
            HStack(spacing: 3) {
                ForEach([2, 15, 45, 100], id: \.self) { value in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity(CalendarGridLayout.shade(value: value, yearMax: 100)))
                        .frame(width: 18, height: 14)
                }
            }
        case .hours:
            CalendarHourBars(hourly: [2, 1, 0, 0, 0, 0, 1, 3, 5, 4, 2, 0, 3, 5, 6, 3, 2, 0, 2, 4, 6, 5, 3, 1]).frame(width: 72, height: 14)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                legendSwatch
                Text(legendText).font(AppTypography.metadata).foregroundStyle(.secondary)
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

/// A day's listening by the hour, midnight first, in Overview's day and night colours; hours without plays leave a faint baseline tick.
struct CalendarHourBars: View {
    let hourly: [Int]

    var body: some View {
        let heights = CalendarDayStyle.hourHeights(hourly)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 1) {
                ForEach(Array(heights.enumerated()), id: \.offset) { hour, height in
                    Rectangle()
                        .fill(height > 0 ? HeatColorScale.hourColor(hour) : Color.primary.opacity(0.15))
                        .frame(height: height > 0 ? max(2, geo.size.height * height) : 1)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// One day of the grid, drawn in the chosen style. Every style has the day number, the highlight icons and the day's count.
/// Full Cover: the cover of the day's most played album fills the tile, brighter and more colourful the busier the day, with a bar along
/// the bottom against the year's busiest. Small Cover: that cover as a thumbnail on a plain tile. Heat Map: the tile shaded by the count.
/// Shape of the Day: the count over a bar for each hour.
struct CalendarDayCell: View {
    let style: CalendarDayStyle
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
    /// The pointer entered (true) or left the day.
    var onHover: (Bool) -> Void = { _ in }
    let onSelect: () -> Void

    @State private var isHovered = false
    @Environment(\.self) private var environment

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
        guard metric == .timeListened else { return day.value.formatted() }
        return style == .smallCover ? CalendarGridLayout.shortestDuration(day.value) : CalendarGridLayout.compactDuration(day.value)
    }

    /// What the number counts, written under it when there is room.
    private var unitText: String {
        guard let day else { return "" }
        if metric == .timeListened { return fitsThatDay ? "listened that day" : "listened" }
        if fitsThatDay { return day.plays == 1 ? "play that day" : "plays that day" }
        return day.plays == 1 ? "play" : "plays"
    }

    private var album: TimelineTopItem? { day?.topAlbums.first }
    private var hasArt: Bool { album?.imageURL != nil }
    private var isLarge: Bool { width >= 110 && height >= 96 }
    /// Room for "plays that day" beside a three-digit count.
    private var fitsThatDay: Bool { width >= 130 }
    private var isTiny: Bool { width < 64 }
    private var maxIcons: Int { width >= 110 ? 3 : (width >= 76 ? 2 : 1) }
    private var corner: CGFloat { isTiny ? 6 : 10 }

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .topLeading) {
                switch style {
                case .fullCover: fullCoverTile
                case .smallCover: smallCoverTile
                case .heatMap: heatMapTile
                case .hours: hoursTile
                }
            }
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            // Opaque, so the shadow of a selected or hovered day can't show through a translucent tile and change its shade.
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(day == nil ? 0.06 : 0.0), lineWidth: isSelected ? 2.5 : 1)
            }
            // One shape for the shadow, so the outline doesn't cast its own onto the tile.
            .compositingGroup()
            .shadow(color: .black.opacity(isSelected || isHovered ? 0.35 : 0), radius: isSelected ? 8 : 5, y: 2)
            .scaleEffect(isHovered && day != nil && !isSelected ? 1.03 : 1)
            .opacity(isOutsideHistory ? 0.4 : 1)
            .contentShape(RoundedRectangle(cornerRadius: corner))
        }
        .buttonStyle(.plain)
        .disabled(isOutsideHistory && day == nil)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
            onHover(hovering)
        }
        .zIndex(isHovered || isSelected ? 1 : 0)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Styles

    private var topRow: some View {
        HStack(alignment: .top, spacing: 2) {
            dayNumber
            Spacer(minLength: 0)
            highlightIcons
        }
    }

    @ViewBuilder
    private var fullCoverTile: some View {
        backdrop
        if overCover { scrim }
        VStack(alignment: .leading, spacing: 0) {
            topRow
            if isLarge, let album, day != nil { coverName(album).padding(.top, 4) }
            Spacer(minLength: 0)
            if day != nil { caption }
        }
        .padding(inset)
        if day != nil { meter }
    }

    @ViewBuilder
    private var smallCoverTile: some View {
        plainTile
        VStack(alignment: .leading, spacing: 0) {
            topRow
            Spacer(minLength: 0)
            if day != nil {
                HStack(alignment: .bottom, spacing: isTiny ? 3 : 6) {
                    if width >= 48 { thumbnail }
                    Spacer(minLength: 0)
                    count(size: isTiny ? 11 : (isLarge ? 20 : 15), alignment: .trailing)
                }
            }
        }
        .padding(inset)
    }

    @ViewBuilder
    private var heatMapTile: some View {
        if day == nil { plainTile } else { shadedTile }
        VStack(alignment: .leading, spacing: 0) {
            topRow
            Spacer(minLength: 0)
            if day != nil { count(size: isTiny ? 14 : (isLarge ? 28 : 21), alignment: .leading) }
        }
        .padding(inset)
    }

    @ViewBuilder
    private var hoursTile: some View {
        plainTile
        VStack(alignment: .leading, spacing: isTiny ? 1 : 3) {
            // One height with or without icons, so every day's count and bars line up.
            topRow.frame(height: isTiny ? 15 : 24, alignment: .top)
            if let day {
                count(size: isTiny ? 11 : (isLarge ? 17 : 13), alignment: .leading, inline: true)
                CalendarHourBars(hourly: day.hourly).frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(inset)
    }

    private var inset: CGFloat { isTiny ? 4 : 7 }

    /// The quiet background of the styles without a cover behind the text; fainter on a day without plays.
    private var plainTile: some View {
        Rectangle().fill(Color.primary.opacity(day != nil ? 0.075 : (isOutsideHistory ? 0.02 : 0.035)))
    }

    private var thumbnail: some View {
        let side = isTiny ? 18 : min(width * 0.44, height * 0.52)
        return ArtworkImage(urlString: album?.imageURL, contentMode: .fill) {
            ZStack {
                Rectangle().fill(Color.primary.opacity(0.08))
                Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.tertiary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: isTiny ? 3 : 6, style: .continuous))
    }

    /// The day's plays or time listened, with what it counts under it (or beside it, `inline`) when there is room.
    @ViewBuilder
    private func count(size: CGFloat, alignment: HorizontalAlignment, inline: Bool = false) -> some View {
        let layout = inline ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 3)) : AnyLayout(VStackLayout(alignment: alignment, spacing: 0))
        layout {
            Text(valueText ?? "")
                .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if !isTiny {
                Text(metric == .timeListened ? "listened" : (day?.plays == 1 ? "play" : "plays"))
                    .font(.system(size: isLarge ? 11 : 10, weight: .medium))
                    .foregroundStyle(style == .heatMap ? ink.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    // MARK: Parts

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

    /// The day's text sits on a picture.
    private var overCover: Bool { style == .fullCover && day != nil && hasArt }

    /// Text over a cover is white; on a shaded heat-map tile it is whichever of white and black reads; elsewhere it follows the appearance.
    private var ink: Color {
        if overCover { return .white }
        guard style == .heatMap, let day else { return .primary }
        let tint = Color.accentColor.resolve(in: environment)
        let white = CalendarDayStyle.usesWhiteText(
            red: Double(tint.red), green: Double(tint.green), blue: Double(tint.blue),
            opacity: CalendarGridLayout.shade(value: day.value, yearMax: yearMax), dark: environment.colorScheme == .dark)
        return white ? .white : .black
    }

    /// The date, in a pill with the tile's text colour reversed so it can't be read as part of the count: accent-coloured for today, and
    /// a plain faint number on a day without plays.
    private var dayNumber: some View {
        let filled = isToday || day != nil
        return Text(date.formatted(.dateTime.day()))
            .font(.system(size: isTiny ? 10 : (isLarge ? 13 : 11.5), weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(isToday ? Color.white : (day == nil ? Color.secondary : pillText))
            .padding(.horizontal, filled ? (isTiny ? 4 : 7) : 0)
            .padding(.vertical, filled ? (isTiny ? 0.5 : 1.5) : 0)
            .background(isToday ? Color.accentColor : (filled ? ink : Color.clear), in: Capsule())
    }

    /// The reverse of `ink`.
    private var pillText: Color {
        if overCover { return .black }
        if style == .heatMap { return ink == .white ? .black : .white }
        return Color(nsColor: .windowBackgroundColor)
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
            .foregroundStyle(overCover ? Color.white : (style == .heatMap && day != nil ? ink : Color.secondary))
            .padding(.horizontal, isTiny ? 0 : 5)
            .padding(.vertical, isTiny ? 0 : 3)
            .background {
                if !isTiny { Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, overCover ? .dark : .light).opacity(overCover ? 1 : 0) }
            }
        }
    }

    private var amountText: String {
        guard let day else { return "No plays" }
        return metric == .timeListened ? DurationEngine.formatTimeListened(day.value) : "\(day.plays.formatted()) \(day.plays == 1 ? "play" : "plays")"
    }

    private var accessibilityText: String {
        var text = "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(amountText)"
        if let away { text += ", away in \(away)" }
        if let album = day?.repeatedAlbums.first { text += ", top album \(album.name)" }
        if let h = day?.highlights, !h.isEmpty { text += ", \(h.count) \(h.count == 1 ? "highlight" : "highlights")" }
        return text
    }
}
