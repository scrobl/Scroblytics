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
        case .record: "trophy.fill"
        case .milestone: "flag.fill"
        case .streak: "flame.fill"
        case .wholeAlbum: "opticaldisc.fill"
        case .longSession: "hourglass"
        case .newCountry: "globe"
        case .firstArtist: "sparkles"
        case .firstAlbum: "plus.circle.fill"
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
            lovedSet = LovedTracksEngine.lovedSet(context: context)
            imageLookup = try ImageResolutionEngine.imageLookup(context: context)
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
    }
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
    private static let spacing: CGFloat = 4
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
        return CalendarDayPanel(date: selected, day: day, metric: metric, openQuery: openQuery)
    }
    private var cellHeight: CGFloat { min(124, max(58, cellWidth * 0.8)) }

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
                            date: date, day: byDay[date], metric: metric, yearMax: model.month?.yearMaxValue ?? 0,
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
            HStack(spacing: 4) {
                Text("Less").font(AppTypography.metadata).foregroundStyle(.secondary)
                ForEach([0.1, 0.3, 0.55, 0.8, 1.0], id: \.self) { fraction in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity(CalendarGridLayout.shade(value: Int(fraction * 1000), yearMax: 1000)))
                        .frame(width: 14, height: 14)
                }
                Text(metric == .timeListened ? "More time, against the year's busiest day" : "More plays, against the year's busiest day")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(CalendarHighlightKind.allCases, id: \.self) { kind in
                    Label(kind.label, systemImage: kind.symbol)
                        .font(AppTypography.metadata)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One day of the grid.
struct CalendarDayCell: View {
    let date: Date
    let day: CalendarDay?
    let metric: TopChartsMetric
    let yearMax: Int
    let width: CGFloat
    let height: CGFloat
    let isToday: Bool
    let isSelected: Bool
    let isOutsideHistory: Bool
    let onSelect: () -> Void

    private var kinds: [CalendarHighlightKind] {
        var seen: [CalendarHighlightKind] = []
        for h in day?.highlights ?? [] where !seen.contains(h.kind) { seen.append(h.kind) }
        return seen
    }

    private var valueText: String? {
        guard let day else { return nil }
        return metric == .timeListened ? CalendarGridLayout.compactDuration(day.value) : day.value.formatted()
    }

    private var showsArtwork: Bool { width >= 96 && height >= 76 }
    private var showsArtist: Bool { width >= 120 }
    private var maxIcons: Int { width >= 110 ? 3 : (width >= 70 ? 2 : 1) }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 2) {
                    Text(date.formatted(.dateTime.day()))
                        .font(AppTypography.metadata.weight(isToday ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(isToday ? Color.white : (isOutsideHistory ? Color.secondary : Color.primary))
                        .padding(.horizontal, isToday ? 5 : 0)
                        .background(isToday ? Color.accentColor : Color.clear, in: Capsule())
                    Spacer(minLength: 0)
                    highlightIcons
                }
                Spacer(minLength: 0)
                if let day {
                    HStack(alignment: .bottom, spacing: 4) {
                        if showsArtwork, let album = day.topAlbums.first {
                            EntityThumbnail(url: album.imageURL, entity: .album)
                                .frame(width: min(34, height - 40), height: min(34, height - 40))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            if showsArtist, let artist = day.topArtists.first {
                                Text(artist.name).font(AppTypography.denseBadge).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if let valueText {
                                Text(valueText).font(AppTypography.metadata.weight(.semibold).monospacedDigit()).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .topLeading)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            }
            .opacity(isOutsideHistory ? 0.45 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(isOutsideHistory && day == nil)
        .help(tooltip)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        guard let day else { return Color.primary.opacity(isOutsideHistory ? 0.02 : 0.04) }
        return Color.accentColor.opacity(CalendarGridLayout.shade(value: day.value, yearMax: yearMax))
    }

    @ViewBuilder
    private var highlightIcons: some View {
        let shown = kinds.prefix(maxIcons)
        if !shown.isEmpty {
            HStack(spacing: 2) {
                ForEach(Array(shown), id: \.self) { kind in
                    Image(systemName: kind.symbol).font(.system(size: width >= 110 ? 11 : 9)).foregroundStyle(.secondary)
                }
                if kinds.count > shown.count {
                    Text("+\(kinds.count - shown.count)").font(.system(size: width >= 110 ? 11 : 9).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var amountText: String {
        guard let day else { return "No plays" }
        return metric == .timeListened ? DurationEngine.formatTimeListened(day.value) : "\(day.plays.formatted()) \(day.plays == 1 ? "play" : "plays")"
    }

    private var tooltip: String {
        var lines = ["\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())): \(amountText)"]
        if let artist = day?.topArtists.first { lines.append("Top artist: \(artist.name)") }
        if let album = day?.topAlbums.first { lines.append("Top album: \(album.name)") }
        for h in (day?.highlights ?? []).prefix(4) { lines.append(h.title) }
        if let extra = day.map({ $0.highlights.count - 4 }), extra > 0 { lines.append("and \(extra) more") }
        return lines.joined(separator: "\n")
    }

    private var accessibilityText: String {
        var text = "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(amountText)"
        if let h = day?.highlights, !h.isEmpty { text += ", \(h.count) \(h.count == 1 ? "highlight" : "highlights")" }
        return text
    }
}
