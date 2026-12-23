import Foundation

/// Unmatched Tracks: the songs a person played on an album that aren't on the album's matched tracklist, each beside the tracklist title it
/// is most like. It only points at differences: nothing is matched, corrected or left out because it looks harmless. Reads the same groups
/// and saved tracklists as Album Turnovers, never the network.
enum UnmatchedTracks {
    /// How a played title differs from the tracklist title it is most like.
    enum Cause: String, Codable, CaseIterable, Sendable {
        case spelling, numbering, extraWords, nothingSimilar

        var label: String {
            switch self {
            case .spelling: "Spelling"
            case .numbering: "Numbering"
            case .extraWords: "Extra words"
            case .nothingSimilar: "No similar title"
            }
        }

        var explanation: String {
            switch self {
            case .spelling: "The two titles are a few letters apart."
            case .numbering: "The same number, written another way, such as “No. 3” and “#3”."
            case .extraWords: "One title has words the other doesn’t."
            case .nothingSimilar: "Nothing on the tracklist looks like it: often a bonus track, another edition, or an album matched to the wrong tracklist."
            }
        }
    }

    struct Track: Identifiable, Sendable {
        let id: String
        /// The most played spelling, and who it is credited to.
        let title: String
        let artist: String
        /// The album name most of its plays carry.
        let album: String
        let plays: Int
        let lastPlayed: Date
        let cause: Cause
        /// The tracklist title most like it.
        let similar: String?
        /// What Apple Music calls it; nil when the library doesn't have it or hasn't been read (`Result.musicRead`).
        let musicTitle: String?
    }

    struct Album: Identifiable, Sendable {
        var id: String { AlbumTurnoverEngine.groupKey(for: group) }
        let group: AlbumGroup
        let imageURL: String?
        let tracks: [Track]
        /// The words several of its songs lack or add in just the same way, which points at the tracklist, not at the songs.
        let sharedWords: String?

        var artist: String { group.artist }
        var name: String { group.displayName }
        var mostPlayed: Int { tracks.map(\.plays).max() ?? 0 }
        /// The album name most of the unmatched plays carry: the edition to open Fix Album Match on.
        var openedFrom: String {
            var counts: [String: Int] = [:]
            for track in tracks { counts[track.album, default: 0] += track.plays }
            return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? name
        }
    }

    struct Result: Sendable {
        var albums: [Album] = []
        /// Albums compared with a real tracklist.
        var judged = 0
        /// Albums whose tracklist hasn't been looked up yet.
        var waiting = 0
        /// Albums with no tracklist on Last.fm or an uncertain match, which can't be judged.
        var withoutTracklist = 0
        var musicRead = false

        var trackCount: Int { albums.reduce(0) { $0 + $1.tracks.count } }
    }

    static func find(groups: [AlbumGroup], turnover: AlbumTurnoverEngine.Snapshot, decisions: AlbumTrackDecisionBook, music: [AppleMusicDetailRow]?) -> Result {
        var result = Result()
        result.musicRead = music != nil
        let library = music.map(MusicTitles.init)
        var folded: [String: String] = [:]
        func fold(_ title: String) -> String {
            if let known = folded[title] { return known }
            let made = TextNormalization.normalizeTrackTitleFolded(title)
            folded[title] = made
            return made
        }
        for group in groups {
            let list: [String]
            switch turnover.tracklist(for: group) {
            case .pending: result.waiting += 1; continue
            case .none:
                // Counting only the songs played was the person's own choice for this album, so there is nothing to look up.
                if case .observed? = turnover.resolution(for: group) {} else { result.withoutTracklist += 1 }
                continue
            case .titles(let titles): list = titles
            }
            result.judged += 1
            let listed = Set(list.map(fold).filter { !$0.isEmpty })
            var off: [String: [ScrobbleSnapshot]] = [:]
            var heard = Set<String>()
            for play in group.scrobbles {
                let key = fold(play.trackName)
                guard !key.isEmpty else { continue }
                if listed.contains(key) { heard.insert(key) } else { off[key, default: []].append(play) }
            }
            guard !off.isEmpty else { continue }
            let decided = decisions.decisions(for: group)
            let tracks = off.compactMap { key, plays -> Track? in
                if let decision = decided[key] {
                    switch decision.verdict {
                    case .notOnAlbum: return nil
                    // Only while the tracklist still has that song; otherwise the title is unmatched again.
                    case .sameSong: if let other = decision.tracklistTitle, listed.contains(fold(other)) { return nil }
                    }
                }
                let title = mostPlayed(plays.map(\.trackName)), artist = mostPlayed(plays.map(\.artistName)), album = mostPlayed(plays.map(\.albumName))
                let near = nearest(to: title, in: list, played: heard, fold: fold)
                return Track(id: AlbumTurnoverEngine.groupKey(for: group) + "\u{1F}" + key, title: title, artist: artist, album: album, plays: plays.count,
                             lastPlayed: plays.map(\.playedAt).max() ?? .distantPast, cause: near?.cause ?? .nothingSimilar, similar: near?.title,
                             musicTitle: library?.title(artist: artist, album: album, played: title, listed: near?.title))
            }
            guard !tracks.isEmpty else { continue }
            result.albums.append(Album(
                group: group, imageURL: TextNormalization.firstNonPlaceholderImage(group.scrobbles.map(\.imageURL)),
                tracks: tracks.sorted { ($1.plays, $0.title) < ($0.plays, $1.title) }, sharedWords: sharedWords(tracks)
            ))
        }
        result.albums.sort { ($1.mostPlayed, $0.artist, $0.name) < ($0.mostPlayed, $1.artist, $1.name) }
        return result
    }

    private static func mostPlayed(_ names: [String]) -> String {
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""
    }

    // MARK: How alike two titles are

    /// The tracklist title most like `title`. A song not played yet wins a tie, then the earlier one on the list.
    static func nearest(to title: String, in list: [String], played: Set<String> = [], fold: (String) -> String = TextNormalization.normalizeTrackTitleFolded) -> (title: String, cause: Cause)? {
        var best: (title: String, cause: Cause, score: Double, unplayed: Bool)?
        for candidate in list {
            guard let match = compare(title, candidate) else { continue }
            let unplayed = !played.contains(fold(candidate))
            if let current = best, (current.score, current.unplayed ? 1 : 0) >= (match.score, unplayed ? 1 : 0) { continue }
            best = (candidate, match.cause, match.score, unplayed)
        }
        return best.map { ($0.title, $0.cause) }
    }

    private static let markers: Set<String> = ["#", "no", "nr", "num", "number", "pt", "pts", "part", "parts", "vol", "volume"]
    private static let numerals: [String: String] = [
        "i": "1", "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10",
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10",
    ]

    static func words(_ title: String) -> [String] {
        title.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "['’‘`]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "#", with: " # ")
            .split { !$0.isLetter && !$0.isNumber && $0 != "#" }.map(String.init)
    }

    /// The words with numbers written one way: "No. 3", "#3" and "Pt. III" all give "3".
    static func numbered(_ words: [String]) -> [String] {
        var out: [String] = []
        for (index, word) in words.enumerated() {
            if markers.contains(word), index + 1 < words.count, isNumber(words[index + 1]) || numerals[words[index + 1]] != nil { continue }
            let afterMarker = index > 0 && markers.contains(words[index - 1])
            // Two or more letters of a Roman numeral ("II") are read as one anywhere; a lone letter or a word only after "Part" and the like.
            if let number = numerals[word], afterMarker || (word.count > 1 && word.allSatisfy { "ivx".contains($0) }) { out.append(number) } else { out.append(word) }
        }
        return out
    }

    private static func isNumber(_ word: String) -> Bool { !word.isEmpty && word.allSatisfy(\.isNumber) }

    /// nil when the two don't look like one song. "Song" and "Song II" don't: a different number is a different song.
    static func compare(_ a: String, _ b: String) -> (cause: Cause, score: Double)? {
        let plainA = words(a), plainB = words(b)
        guard !plainA.isEmpty, !plainB.isEmpty else { return nil }
        if plainA.joined() == plainB.joined() { return (.spelling, 1) }
        let wa = numbered(plainA), wb = numbered(plainB)
        if wa.joined() == wb.joined() { return (.numbering, 0.99) }

        var best: (cause: Cause, score: Double)?
        if wa.filter(isNumber) == wb.filter(isNumber) {
            let ca = Array(wa.joined()), cb = Array(wb.joined())
            let longest = max(ca.count, cb.count)
            if longest >= 6 {
                let distance = editDistance(ca, cb)
                if distance <= max(1, longest / 5) { best = (.spelling, 1 - Double(distance) / Double(longest)) }
            }
        }
        let (short, long) = wa.count <= wb.count ? (wa, wb) : (wb, wa)
        if let extra = extraWords(short, in: long) {
            let share = Double(short.joined().count) / Double(max(1, long.joined().count))
            // A title of two or more words found whole in the other says more than a few matching letters; one word says less.
            let score = short.count > 1 ? 0.85 + 0.1 * share : 0.5 + 0.4 * share
            // Whole added words describe the difference better than the letters they are made of.
            if best == nil || !extra.isEmpty { best = (.extraWords, max(score, best?.score ?? 0)) }
        }
        return best
    }

    /// The words `long` has beyond `short`, when `short` is all in it: side by side, or in order with few words between. nil otherwise.
    static func extraWords(_ short: [String], in long: [String]) -> [String]? {
        guard short.count < long.count, !short.isEmpty else { return nil }
        var extra: [String]?
        var before: [String] = []
        for start in 0...(long.count - short.count) where Array(long[start..<(start + short.count)]) == short {
            before = Array(long[..<start])
            extra = before + Array(long[(start + short.count)...])
            break
        }
        let sideBySide = extra != nil
        if extra == nil, short.count >= 3 {
            var rest: [String] = []
            var next = 0
            for word in long { if next < short.count, word == short[next] { next += 1 } else { rest.append(word) } }
            if next == short.count, rest.count <= max(1, short.count / 2) { extra = rest }
        }
        guard let extra, !extra.allSatisfy({ isNumber($0) || markers.contains($0) }) else { return nil }
        // One word is in too many titles to mean anything, unless the other title starts with it (“The” aside).
        if short.count == 1 { guard sideBySide, short[0].count >= 5, before.allSatisfy({ ["the", "a", "an"].contains($0) }) else { return nil } }
        return extra
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count { current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            previous = current
        }
        return previous[b.count]
    }

    /// The extra words shared by at least two of an album's songs.
    private static func sharedWords(_ tracks: [Track]) -> String? {
        var seen: [String: Int] = [:]
        for track in tracks where track.cause == .extraWords {
            guard let similar = track.similar else { continue }
            let a = numbered(words(track.title)), b = numbered(words(similar))
            guard let extra = a.count <= b.count ? extraWords(a, in: b) : extraWords(b, in: a) else { continue }
            let words = extra.joined(separator: " ")
            guard !["the", "a", "an"].contains(words) else { continue }
            // Words the tracklist adds and words it lacks are different patterns.
            seen[(a.count <= b.count ? "+" : "-") + words, default: 0] += 1
        }
        return seen.filter { $0.value >= 2 }.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { String($0.key.dropFirst()) }
    }

    /// `text` in pieces, each marked when `other` doesn't have it (capitals aside), for highlighting what differs.
    static func pieces(of text: String, comparedWith other: String) -> [(text: String, differs: Bool)] {
        let mine = Array(text), theirs = Array(other)
        var added = Set<Int>()
        for change in mine.difference(from: theirs, by: { $0.lowercased() == $1.lowercased() }) {
            if case .insert(let offset, _, _) = change { added.insert(offset) }
        }
        var out: [(text: String, differs: Bool)] = []
        for (index, character) in mine.enumerated() {
            let differs = added.contains(index)
            if let last = out.last, last.differs == differs { out[out.count - 1].text.append(character) } else { out.append((String(character), differs)) }
        }
        return out
    }

    /// The saved read of the Music library, to say what Music calls a song.
    struct MusicTitles {
        private struct Song { let title: String; let folded: String; let album: String }
        private var byArtist: [String: [Song]] = [:]

        init(_ rows: [AppleMusicDetailRow]) {
            for row in rows {
                byArtist[TextNormalization.artistIdentityKey(row.artist), default: []].append(Song(
                    title: row.title, folded: TextNormalization.normalizeTrackTitleFolded(row.title), album: TextNormalization.normalizeAlbumName(row.album)))
            }
        }

        /// On the same album first, then anywhere by the artist: the played title or the tracklist's, spelled just so, then loosely.
        func title(artist: String, album: String, played: String, listed: String?) -> String? {
            guard let songs = byArtist[TextNormalization.artistIdentityKey(artist)] else { return nil }
            let wanted = [played, listed].compactMap { $0 }
            let norm = TextNormalization.normalizeAlbumName(album)
            for pool in [songs.filter { $0.album == norm }, songs] {
                for name in wanted { if let hit = pool.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame }) { return hit.title } }
                for name in wanted {
                    let key = TextNormalization.normalizeTrackTitleFolded(name)
                    if let hit = pool.first(where: { $0.folded == key }) { return hit.title }
                }
            }
            return nil
        }
    }
}
