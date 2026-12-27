import Foundation

/// How a song's plays are spread over time (`PlayPatternStats`): the label its page shows, and the numbers behind it. Always from every
/// play up to the query's "now", however the query's period is set, so Query and the page agree.
extension QueryFieldRegistry {
    private static func patternStats(_ run: QueryRun) -> [QueryEntityID: PlayPatternStats] {
        run.memoized("playPattern.stats") { PlayPatternEngine.stats(scrobbles: run.allTimeScrobbles, now: run.asOf) }
    }

    private static func patternField(
        id: String, name: String, type: QueryValueType, column: QueryColumnSpec, help: String,
        value: @escaping @Sendable (PlayPatternStats) -> QueryValue?
    ) -> QueryField {
        var field = QueryField(id: id, name: name, group: .engagement, type: type, targets: [.track], column: column,
                               help: help + " Always from your whole history, not the query’s period.") { run, _, entities in
            let stats = patternStats(run)
            return Dictionary(uniqueKeysWithValues: entities.map { ($0.id, stats[$0.id].flatMap(value).map { .value($0) } ?? .missing) })
        }
        field.askable = false
        field.askableByLargeModels = true
        return field
    }

    static let patternFields: [QueryField] = {
        var pattern = patternField(
            id: "playPattern", name: "Listening pattern", type: .text, column: .standard(for: .text, width: 150),
            help: "How the song’s plays are spread over time: Steady, Peaked and faded, In rotation, Rediscovered, New favorite or Current obsession. No value when it is too new, has too few plays or has no clear pattern."
        ) { $0.pattern.map { .text($0.label) } }
        pattern.choices = PlayPattern.allCases.map(\.label)
        return [
            pattern,
            patternField(
                id: "steadiness", name: "Steadiness", type: .numeric, column: .standard(for: .numeric, style: .percent),
                help: "The share of three-month stretches since the song’s first play that have at least one play. 100% = played in every one."
            ) { .number($0.steadiness) },
            patternField(
                id: "peakShare", name: "Busiest 90 days’ share", type: .numeric, column: .standard(for: .numeric, style: .percent, width: 130),
                help: "The share of the song’s plays that came in its busiest 90 days. 100% = all of them."
            ) { .number($0.peakShare) },
            patternField(
                id: "usualLevel", name: "Usual level", type: .numeric, column: .standard(for: .numeric, style: .percent, width: 100),
                help: "The average 90 days outside the song’s busiest 90, as a share of them. Low = one big peak; high = played evenly."
            ) { .number($0.usualLevel) },
        ]
    }()
}
