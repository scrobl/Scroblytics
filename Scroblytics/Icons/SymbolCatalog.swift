import Foundation

/// The SF Symbols this Mac has, for finding one by a word rather than its exact name.
///
/// Read from the system's own symbol bundle, which Apple doesn't document. A macOS that moved or changed it would leave the catalog
/// empty, and the picker would still offer its own symbols and any exact name.
struct SymbolCatalog: Sendable {
    private struct Entry: Sendable {
        let name: String
        /// The words of the name itself: "figure", "run".
        let parts: [String]
        /// Apple's search words for it, where it has any.
        let words: [String]
        let order: Int
    }

    private var entries: [Entry] = []
    private var notes: [String: String] = [:]
    /// Older names of symbols that were renamed, to the current one.
    private var aliases: [String: String] = [:]

    var isEmpty: Bool { entries.isEmpty }

    static let systemFolder = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")

    /// Read once, the first time it is asked for. Not for the main thread.
    static let system = SymbolCatalog.load()

    static func load(from folder: URL = systemFolder) -> SymbolCatalog {
        func list(_ name: String) -> Any? {
            guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil)
        }
        var catalog = SymbolCatalog()
        guard let order = list("symbol_order.plist") as? [String] else { return catalog }
        let words = list("symbol_search.plist") as? [String: [String]] ?? [:]
        catalog.notes = list("symbol_restrictions.strings") as? [String: String] ?? [:]
        catalog.aliases = list("name_aliases.strings") as? [String: String] ?? [:]

        let all = Set(order)
        catalog.entries = order.enumerated().compactMap { index, name in
            var parts = name.split(separator: ".").map(String.init)
            // The same symbol drawn for another script or reading direction would only crowd the results.
            if let script = parts.lastIndex(where: scripts.contains) {
                var base = parts
                base.remove(at: script)
                if all.contains(base.joined(separator: ".")) { return nil }
            }
            parts = parts.map { $0.lowercased() }
            return Entry(name: name, parts: parts, words: (words[name] ?? []).flatMap(Self.words), order: index)
        }
        return catalog
    }

    /// Apple's own words on what a symbol may be used for, when it limits that.
    func note(for symbol: String) -> String? {
        notes[symbol] ?? aliases[symbol].flatMap { notes[$0] }
    }

    /// The symbols that answer every word of the text, the best first: everyday words, then the name, then Apple's search words.
    func search(_ text: String, limit: Int = 120) -> [String] {
        let tokens = Self.words(text)
        guard !tokens.isEmpty else { return [] }
        let everyday = tokens.map(Self.everydaySymbols)
        var found: [(score: Int, entry: Entry)] = []
        for entry in entries {
            var total = 0
            var answersAll = true
            for (token, usual) in zip(tokens, everyday) {
                let score = Self.score(entry, token: token, everyday: usual[entry.name])
                if score == 0 {
                    answersAll = false
                    break
                }
                total += score
            }
            if answersAll { found.append((total, entry)) }
        }
        found.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.entry.parts.count != b.entry.parts.count { return a.entry.parts.count < b.entry.parts.count }
            return a.entry.order < b.entry.order
        }
        return found.prefix(limit).map(\.entry.name)
    }

    /// A few symbols that suit an icon of this name: the best answer to each of its words in turn.
    func suggestions(for name: String, limit: Int = 10) -> [String] {
        let answers = Self.words(name).filter { $0.count >= 3 && !Self.filler.contains($0) }.map { word in
            // Only a real match: an everyday word, or a word of the symbol's own name.
            let usual = Self.everydaySymbols(word)
            return search(word, limit: limit).filter { symbol in
                usual[symbol] != nil || symbol.split(separator: ".").contains { $0.hasPrefix(word) }
            }
        }
        var result: [String] = []
        for rank in 0..<limit {
            for answer in answers where rank < answer.count && !result.contains(answer[rank]) {
                result.append(answer[rank])
            }
        }
        return Array(result.prefix(limit))
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func score(_ entry: Entry, token: String, everyday: Int?) -> Int {
        if let everyday { return 1_000 - everyday }
        // One letter matches too much to be used as the start of a word.
        let starts = token.count >= 2
        if entry.parts.contains(token) { return 40 }
        if starts, entry.parts.contains(where: { $0.hasPrefix(token) }) { return 30 }
        if entry.words.contains(token) { return 20 }
        if starts, entry.words.contains(where: { $0.hasPrefix(token) }) { return 10 }
        return 0
    }

    /// The symbols listed for an everyday word, or for one the typing is on its way to, with their place in the list.
    private static func everydaySymbols(_ token: String) -> [String: Int] {
        let keys = everyday[token] != nil ? [token] : token.count >= 3 ? everyday.keys.filter { $0.hasPrefix(token) }.sorted() : []
        var places: [String: Int] = [:]
        for (place, symbol) in keys.flatMap({ everyday[$0] ?? [] }).enumerated() where places[symbol] == nil {
            places[symbol] = place
        }
        return places
    }

    private static let filler: Set<String> = ["and", "for", "the", "not", "with", "from"]

    private static let scripts: Set<String> = [
        "ar", "bn", "el", "gu", "he", "hi", "ja", "km", "kn", "ko", "ml", "mni", "mr", "my", "or", "pa", "ru", "sat", "si", "ta", "te",
        "th", "zh", "rtl",
    ]

    /// Words people think of that Apple's own search words mostly miss.
    static let everyday: [String: [String]] = {
        let groups: [([String], [String])] = [
            (["workout", "exercise", "gym", "training"], ["dumbbell.fill", "figure.run", "figure.strengthtraining.traditional", "figure.highintensity.intervaltraining"]),
            (["run", "running", "jog", "jogging"], ["figure.run", "figure.run.circle.fill", "shoeprints.fill"]),
            (["walk", "walking"], ["figure.walk", "shoeprints.fill"]),
            (["bike", "cycling"], ["bicycle", "figure.outdoor.cycle"]),
            (["swim", "swimming", "pool"], ["figure.pool.swim"]),
            (["yoga", "meditation", "meditate"], ["figure.yoga", "figure.mind.and.body"]),
            (["chill", "relax", "calm", "mellow", "rest"], ["leaf.fill", "moon.fill", "cup.and.saucer.fill", "beach.umbrella.fill"]),
            (["sleep", "bedtime", "lullaby"], ["moon.zzz.fill", "bed.double.fill", "zzz", "moon.stars.fill"]),
            (["morning", "wake"], ["sunrise.fill", "sun.max.fill", "cup.and.saucer.fill"]),
            (["night", "evening", "late"], ["moon.stars.fill", "sunset.fill", "moon.fill"]),
            (["summer", "beach", "vacation", "holiday"], ["sun.max.fill", "beach.umbrella.fill", "airplane", "suitcase.fill"]),
            (["winter", "cold"], ["snowflake", "thermometer.snowflake"]),
            (["autumn", "fall"], ["leaf.fill", "wind"]),
            (["spring", "garden"], ["leaf.fill", "tree.fill", "ladybug.fill"]),
            (["christmas", "xmas", "festive"], ["gift.fill", "tree.fill", "snowflake"]),
            (["halloween", "spooky"], ["moon.stars.fill", "theatermasks.fill"]),
            (["birthday", "celebrate", "celebration"], ["birthday.cake.fill", "party.popper.fill", "balloon.fill", "gift.fill"]),
            (["party", "dance", "dancing"], ["party.popper.fill", "figure.dance", "balloon.2.fill", "sparkles"]),
            (["wedding"], ["party.popper.fill", "gift.fill"]),
            (["kids", "children", "family"], ["figure.and.child.holdinghands", "figure.2.and.child.holdinghands", "teddybear.fill"]),
            (["drive", "driving", "road", "commute"], ["car.fill", "road.lanes", "car.side.fill"]),
            (["travel", "trip"], ["airplane", "suitcase.fill", "map.fill", "globe"]),
            (["study", "focus", "reading"], ["brain.head.profile", "book.fill", "graduationcap.fill"]),
            (["work", "office"], ["briefcase.fill", "desktopcomputer"]),
            (["cooking", "dinner", "kitchen"], ["fork.knife", "frying.pan.fill", "wineglass.fill"]),
            (["coffee"], ["cup.and.saucer.fill", "mug.fill"]),
            (["shower", "bath"], ["shower.fill", "bathtub.fill"]),
            (["rain", "rainy"], ["cloud.rain.fill", "umbrella.fill", "cloud.drizzle.fill"]),
            (["happy", "fun", "smile"], ["face.smiling", "face.smiling.inverse", "sun.max.fill"]),
            (["sad", "melancholy", "blue"], ["cloud.rain.fill", "cloud.drizzle.fill", "drop.fill"]),
            (["angry", "intense", "heavy", "loud"], ["flame.fill", "bolt.fill", "speaker.wave.3.fill"]),
            (["quiet", "soft"], ["speaker.wave.1.fill", "leaf.fill"]),
            (["live", "concert", "gig"], ["music.mic", "mic.fill", "ticket.fill", "person.3.fill"]),
            (["vocal", "vocals", "singing", "karaoke"], ["music.mic", "mic.fill"]),
            (["instrumental"], ["pianokeys", "guitars.fill", "mic.slash.fill"]),
            (["acoustic", "rock"], ["guitars.fill"]),
            (["classical", "jazz", "piano"], ["pianokeys", "music.quarternote.3"]),
            (["vinyl", "record"], ["opticaldisc.fill", "record.circle"]),
            (["explicit"], ["e.square.fill", "exclamationmark.triangle.fill"]),
            (["clean"], ["checkmark.seal.fill", "sparkles"]),
            (["remix", "cover"], ["shuffle", "arrow.triangle.2.circlepath"]),
            (["new"], ["sparkles", "star.circle.fill"]),
            (["old", "oldies", "classic", "retro", "throwback"], ["clock.arrow.circlepath", "hourglass", "opticaldisc.fill"]),
            (["favorite", "favourite", "favorites", "favourites", "best", "top"], ["star.fill", "crown.fill", "trophy.fill", "hand.thumbsup.fill"]),
        ]
        var map: [String: [String]] = [:]
        for (words, symbols) in groups {
            for word in words { map[word] = symbols }
        }
        return map
    }()
}
