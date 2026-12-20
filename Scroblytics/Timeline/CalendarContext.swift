import Foundation

/// The weather on a day of the calendar: where it was taken, what it mostly was while you listened, and the day's low and high.
struct CalendarDayWeather: Sendable, Equatable {
    /// "Oslo"; nil when the place has no name.
    let place: String?
    /// The commonest kind of weather in the hours you played music (all the day's hours on a day without plays or without that).
    let condition: WeatherCondition?
    /// Celsius, the lowest and highest of the day's hours.
    let low: Double
    let high: Double

    /// "Rain · 4–11 °C in Oslo".
    func text(unit: TemperatureUnit) -> String {
        let low = unit.fromCelsius(self.low).rounded(), high = unit.fromCelsius(self.high).rounded()
        let range = low == high ? unit.text(shown: low) : "\(Int(low))–\(unit.text(shown: high))"
        let parts = [condition?.rawValue, range].compactMap { $0 }.joined(separator: " · ")
        return place.map { "\(parts) in \($0)" } ?? parts
    }
}

/// A day spent away: on a trip recorded under Weather & Trips.
struct CalendarTripDay: Sendable, Equatable {
    let place: String
    /// 1 on the day the trip began.
    let dayNumber: Int
    /// How many days it lasted; nil for a trip with no end yet.
    let length: Int?

    /// "Day 3 of 7 away" / "First day away" / "Day 3 away".
    var detail: String {
        if let length, length == 1 { return "A day away" }
        if dayNumber == 1 { return length.map { "First day of \($0) away" } ?? "First day away" }
        if let length, dayNumber == length { return "Last day of \(length) away" }
        return length.map { "Day \(dayNumber) of \($0) away" } ?? "Day \(dayNumber) away"
    }
}

/// The same date in an earlier year that had plays.
struct CalendarPastYear: Sendable, Equatable {
    let date: Date
    let yearsAgo: Int
    let plays: Int
    let topArtist: String?
    /// Artists and albums first played that day (the day's first-play highlights).
    let firsts: [CalendarHighlight]

    /// "1 year ago" / "3 years ago".
    var label: String { yearsAgo == 1 ? "1 year ago" : "\(yearsAgo) years ago" }
}

/// What surrounds one day: its weather, whether you were away, and the same date in earlier years. Worked out when a day is selected.
struct CalendarDayContext: Sendable, Equatable {
    var weather: CalendarDayWeather?
    var trip: CalendarTripDay?
    var pastYears: [CalendarPastYear] = []

    static let empty = CalendarDayContext()
    /// The icon of a day spent away, in the cells, the legend and the panel.
    static let awaySymbol = "airplane"
}

extension CalendarEngine {
    /// How many earlier years "On this day" lists at most (newest first).
    static let pastYearLimit = 10

    static func context(for day: Date, index: CalendarIndex, weather: WeatherSnapshot, calendar: Calendar = AppCalendars.listening) -> CalendarDayContext {
        let start = calendar.startOfDay(for: day)
        let range = index.dayRanges[start]
        return CalendarDayContext(
            weather: dayWeather(start: start, playTimes: range.map { index.plays[$0].map(\.playedAt) } ?? [], weather: weather, calendar: calendar),
            trip: tripDay(start: start, trips: weather.trips.map(\.trip), calendar: calendar),
            pastYears: pastYears(of: start, index: index, calendar: calendar)
        )
    }

    /// The day's weather where you were: each local hour of the day (23 or 25 on the days the clocks change).
    static func dayWeather(start: Date, playTimes: [Date], weather: WeatherSnapshot, calendar: Calendar) -> CalendarDayWeather? {
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        var temperatures: [Double] = []
        var allConditions: [WeatherCondition: Int] = [:]
        var hour = start
        while hour < end {
            if let sample = weather.sample(at: hour) {
                if let t = sample.temperature { temperatures.append(t) }
                if let c = sample.condition { allConditions[c, default: 0] += 1 }
            }
            hour = hour.addingTimeInterval(3600)
        }
        guard let low = temperatures.min(), let high = temperatures.max() else { return nil }
        var playedConditions: [WeatherCondition: Int] = [:]
        for time in playTimes { if let c = weather.sample(at: time)?.condition { playedConditions[c, default: 0] += 1 } }
        let counts = playedConditions.isEmpty ? allConditions : playedConditions
        // The commonest; a tie goes to the more notable weather (later in the list: storm over rain over cloud).
        let order = WeatherCondition.allCases
        let condition = counts.max { a, b in
            a.value != b.value ? a.value < b.value : order.firstIndex(of: a.key)! < order.firstIndex(of: b.key)!
        }?.key
        let middle = playTimes.first ?? start.addingTimeInterval(12 * 3600)
        return CalendarDayWeather(place: weather.locationName(at: middle), condition: condition, low: low, high: high)
    }

    /// The trip a day was spent on: the one in effect at its noon. Trips are kept as whole days (midnight to midnight where they were
    /// entered), so noon still finds the right days after the Mac moves to another time zone, a few hours either way.
    static func trip(on start: Date, trips: [WeatherTrip], calendar: Calendar) -> WeatherTrip? {
        guard !trips.isEmpty, let noon = calendar.date(byAdding: .hour, value: 12, to: start) else { return nil }
        return WeatherTrip.effective(at: noon, in: trips)
    }

    /// The trip the day was spent on, with which day of it this was.
    static func tripDay(start: Date, trips: [WeatherTrip], calendar: Calendar) -> CalendarTripDay? {
        guard !trips.isEmpty else { return nil }
        guard let trip = trip(on: start, trips: trips, calendar: calendar) else { return nil }
        // The first and last whole days, read the same way (midday), so a trip entered in another time zone counts the same days.
        let tripStart = calendar.startOfDay(for: trip.from.addingTimeInterval(12 * 3600))
        let dayNumber = (calendar.dateComponents([.day], from: tripStart, to: start).day ?? 0) + 1
        let length = trip.until.map { until -> Int in
            let last = calendar.startOfDay(for: until.addingTimeInterval(-12 * 3600))
            return (calendar.dateComponents([.day], from: tripStart, to: last).day ?? 0) + 1
        }
        return CalendarTripDay(place: trip.shortName, dayNumber: max(1, dayNumber), length: length.map { max(1, $0) })
    }

    /// The days of `month` spent away, with where.
    static func awayDays(in month: Date, trips: [WeatherTrip], calendar: Calendar = AppCalendars.listening) -> [Date: String] {
        guard !trips.isEmpty, let days = calendar.range(of: .day, in: .month, for: month) else { return [:] }
        let first = CalendarGridLayout.monthStart(month, calendar: calendar)
        var out: [Date: String] = [:]
        for offset in 0..<days.count {
            guard let day = calendar.date(byAdding: .day, value: offset, to: first),
                  let trip = trip(on: day, trips: trips, calendar: calendar) else { continue }
            out[day] = trip.shortName
        }
        return out
    }

    /// The same month and day in each earlier year with plays, newest first. February 29 has one only in leap years.
    static func pastYears(of start: Date, index: CalendarIndex, calendar: Calendar) -> [CalendarPastYear] {
        let parts = calendar.dateComponents([.year, .month, .day], from: start)
        guard let year = parts.year, let first = index.firstDay else { return [] }
        let firstYear = calendar.component(.year, from: first)
        var out: [CalendarPastYear] = []
        var y = year - 1
        while y >= firstYear, out.count < pastYearLimit {
            defer { y -= 1 }
            guard let date = calendar.date(from: DateComponents(year: y, month: parts.month, day: parts.day)),
                  calendar.component(.day, from: date) == parts.day, let range = index.dayRanges[date] else { continue }
            var counts: [String: Int] = [:]
            var firstAt: [String: Int] = [:]
            for i in range {
                let artist = index.plays[i].artistName
                counts[artist, default: 0] += 1
                if firstAt[artist] == nil { firstAt[artist] = i }
            }
            let top = counts.max { a, b in
                a.value != b.value ? a.value < b.value : firstAt[a.key]! > firstAt[b.key]!
            }?.key
            let firsts = (index.highlights[date] ?? []).filter { $0.kind == .firstArtist || $0.kind == .firstAlbum }
            out.append(CalendarPastYear(date: date, yearsAgo: year - y, plays: range.count, topArtist: top, firsts: firsts))
        }
        return out
    }
}
