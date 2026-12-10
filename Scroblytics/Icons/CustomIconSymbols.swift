import Foundation

/// The symbols and colours offered for an icon, and which typed symbol names are accepted.
enum CustomIconSymbols {
    /// Shapes that read well small. All exist on macOS 15.
    static let offered = [
        "star.fill", "bolt.fill", "flame.fill", "sparkles", "crown.fill", "trophy.fill", "checkmark.seal.fill", "hand.thumbsup.fill",
        "bookmark.fill", "pin.fill", "tag.fill", "exclamationmark.triangle.fill", "eye.fill", "lock.fill", "gift.fill",
        "mic.fill", "e.square.fill", "music.note", "music.note.list", "pianokeys", "guitars.fill", "headphones", "waveform",
        "speaker.wave.2.fill", "opticaldisc.fill", "theatermasks.fill", "film.fill", "tv.fill", "person.2.fill",
        "leaf.fill", "moon.fill", "sun.max.fill", "snowflake", "drop.fill", "globe", "airplane", "car.fill", "figure.run",
        "dumbbell.fill", "bed.double.fill", "cup.and.saucer.fill", "house.fill", "calendar", "clock.fill",
    ]

    static let colors = ["#8E5CF7", "#E8730C", "#0F9AA8", "#2E9E49", "#D6336C", "#2F6FDB", "#B8860B", "#C92A2A", "#6B7280"]

    /// What to know before choosing a symbol the app draws as a mark of its own, or nil for any other. It can still be chosen.
    /// (Apple limits what some symbols may be used for; that note is `SymbolCatalog.note(for:)`.)
    static func appUse(of symbol: String) -> String? {
        let use: String
        switch symbol {
        case "heart", "heart.fill": use = "the heart for songs you love"
        case "flag", "flag.fill": use = "the flag for songs you have flagged"
        case "diamond", "diamond.fill": use = "the diamond for popularity"
        default: return nil
        }
        return "Scroblytics already uses \(use). Pick a colour that sets yours apart."
    }

    /// Why a typed name can't be used, or nil when it can.
    static func problem(with name: String, exists: (String) -> Bool) -> String? {
        exists(name) ? nil : "This Mac has no symbol with that name."
    }
}
