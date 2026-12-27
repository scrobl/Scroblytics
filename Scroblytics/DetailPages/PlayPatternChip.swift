import SwiftUI

/// A tiny drawing of a listening pattern's shape. Drawn rather than a system symbol, so no symbol gets a second meaning.
struct PlayPatternGlyph: Shape {
    let pattern: PlayPattern

    /// Points in a 0…1 square, y downwards, one list per separate line.
    private var lines: [[(x: CGFloat, y: CGFloat)]] {
        switch pattern {
        case .steady: [[(0, 0.35), (0.22, 0.25), (0.45, 0.42), (0.72, 0.25), (1, 0.35)]]
        case .faded: [[(0, 1), (0.22, 0), (0.45, 0.7), (0.7, 1), (1, 1)]]
        case .inRotation: [0.04, 0.35, 0.65, 0.96].map { [($0, 0.45), ($0, 1)] }
        case .rediscovered: [[(0, 0.9), (0.27, 1), (0.52, 1), (0.72, 0.05), (1, 0.2)]]
        case .newFavorite: [[(0.35, 1), (0.58, 0), (0.77, 0.5), (1, 0.6)]]
        case .obsession: [[(0, 1), (0.36, 0.9), (0.68, 0.6), (1, 0)]]
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for line in lines {
            path.addLines(line.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        }
        return path
    }
}

/// The shape as it is drawn beside a pattern's name.
struct PlayPatternMark: View {
    let pattern: PlayPattern

    var body: some View {
        PlayPatternGlyph(pattern: pattern)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: 20, height: 8)
            .accessibilityHidden(true)
    }
}

/// A listening pattern as a small label: its shape and its name.
struct PlayPatternChip: View {
    let pattern: PlayPattern

    var body: some View {
        HStack(spacing: 6) {
            PlayPatternMark(pattern: pattern)
            Text(pattern.label).font(AppTypography.badge)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary, in: Capsule())
        .help("\(pattern.summary). Judged from every play, whatever period the page shows.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Listening pattern: \(pattern.label)")
    }
}
