import AppKit
import SwiftUI

/// The look of a share card: the dark design, or the same card on a light background.
enum ShareTheme: String, CaseIterable, Identifiable, Sendable {
    case dark, light

    var id: String { rawValue }
    var label: String { self == .dark ? "Dark" : "Light" }
}

/// An opaque sRGB colour that can be written down, compared and adjusted: the accent a person picks for their cards.
struct ShareColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) {
        func clamped(_ value: Double) -> Double { min(max(value, 0), 1) }
        self.red = clamped(red)
        self.green = clamped(green)
        self.blue = clamped(blue)
    }

    /// "#RRGGBB" (the "#" is optional); nil for anything else.
    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = Int(digits, radix: 16) else { return nil }
        self.init(Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// Whatever a colour picker or a SwiftUI colour holds, as sRGB; nil for a colour that has no such form (a pattern).
    init?(_ color: Color) {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(Double(converted.redComponent), Double(converted.greenComponent), Double(converted.blueComponent))
    }

    var hex: String { String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded())) }

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// Relative luminance, as accessibility contrast is measured.
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// 1 (the same) to 21 (black on white).
    func contrast(with other: ShareColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(with other: ShareColor, amount: Double) -> ShareColor {
        ShareColor(red + (other.red - red) * amount, green + (other.green - green) * amount, blue + (other.blue - blue) * amount)
    }

    /// This colour, darkened (on a light background) or lightened (on a dark one) only as far as it takes to stand out from `background` by
    /// `ratio`. A colour that already does is returned as it is.
    func readable(on background: ShareColor, ratio: Double) -> ShareColor {
        guard contrast(with: background) < ratio else { return self }
        if background.luminance > 0.18 { return toward(ShareColor(0, 0, 0), until: ratio, on: background) }
        // Lighter: first as bright as the colour goes, which keeps it the colour that was chosen, and only then towards white.
        let strongest = max(red, green, blue)
        let bright = strongest > 0 ? ShareColor(red / strongest, green / strongest, blue / strongest) : self
        return bright.contrast(with: background) >= ratio
            ? toward(bright, until: ratio, on: background)
            : bright.toward(ShareColor(1, 1, 1), until: ratio, on: background)
    }

    /// The first colour on the way to `end` that stands out by `ratio` (`end` itself has to).
    private func toward(_ end: ShareColor, until ratio: Double, on background: ShareColor) -> ShareColor {
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if mixed(with: end, amount: middle).contrast(with: background) < ratio { low = middle } else { high = middle }
        }
        return mixed(with: end, amount: high)
    }
}

/// What the person chose for the look of their cards. One choice for every kind of card (`ShareSettings.style`).
struct ShareStyle: Equatable, Sendable {
    var theme = ShareTheme.dark
    /// The colour picked for headings and highlights; nil keeps the standard gold.
    var accent: ShareColor? = nil

    /// The colours offered beside the colour picker (the standard gold comes before them).
    static let presets: [(name: String, color: ShareColor)] = [
        ("Orange", ShareColor(1.00, 0.58, 0.22)),
        ("Coral", ShareColor(1.00, 0.45, 0.42)),
        ("Pink", ShareColor(1.00, 0.45, 0.68)),
        ("Purple", ShareColor(0.70, 0.52, 1.00)),
        ("Blue", ShareColor(0.36, 0.66, 1.00)),
        ("Teal", ShareColor(0.22, 0.80, 0.76)),
        ("Green", ShareColor(0.42, 0.84, 0.46)),
    ]
}

/// Every colour a card draws with, worked out from the chosen style. Card views read it from the environment (`\.sharePalette`); with
/// nothing set it is the dark card with the gold accent.
struct SharePalette: Equatable, Sendable {
    let style: ShareStyle

    init(_ style: ShareStyle = ShareStyle()) { self.style = style }

    var isLight: Bool { style.theme == .light }
    var colorScheme: ColorScheme { isLight ? .light : .dark }

    // MARK: Fixed colours

    static let darkGold = ShareColor(1.0, 0.82, 0.32)
    /// The gold deep enough to read as text on the light card, and the slightly brighter one for bars and lines.
    static let lightGoldText = ShareColor(0.57, 0.38, 0.0)
    static let lightGoldFill = ShareColor(0.72, 0.49, 0.0)
    static let lightInk = ShareColor(0.09, 0.09, 0.12)
    /// The least favourable part of each card background, which accents are measured against.
    static let darkBackdrop = ShareColor(0.12, 0.11, 0.15)
    static let lightBackdrop = ShareColor(0.935, 0.93, 0.95)

    var backdrop: ShareColor { isLight ? Self.lightBackdrop : Self.darkBackdrop }

    // MARK: Accent

    /// The accent as text: headings, rank numbers, highlighted figures.
    var accentText: ShareColor {
        guard let chosen = style.accent else { return isLight ? Self.lightGoldText : Self.darkGold }
        return chosen.readable(on: backdrop, ratio: 4.5)
    }

    /// The accent as a shape: bars, lines, rings, tinted tiles.
    var accentShape: ShareColor {
        guard let chosen = style.accent else { return isLight ? Self.lightGoldFill : Self.darkGold }
        return chosen.readable(on: backdrop, ratio: 3)
    }

    var accent: Color { accentText.color }
    var accentFill: Color { accentShape.color }

    /// Text drawn on a shape filled with the accent.
    var onAccent: Color {
        let fill = accentShape
        return fill.contrast(with: ShareColor(0, 0, 0)) >= fill.contrast(with: ShareColor(1, 1, 1)) ? Color.black.opacity(0.8) : Color.white
    }

    /// The colour of the main series of a drawn chart, which otherwise uses the app's accent.
    var chartAccent: Color { style.accent == nil ? Color.accentColor : accentFill }

    // MARK: Text, fills and background

    /// The strongest text colour.
    var ink: Color { isLight ? Self.lightInk.color : .white }

    /// Quieter text, `opacity` as it is on the dark card (dark text on light needs a little more).
    func text(_ opacity: Double) -> Color {
        isLight ? Self.lightInk.color.opacity(min(1, opacity + 0.1)) : Color.white.opacity(opacity)
    }

    /// A faint panel, rule or placeholder, `opacity` as it is on the dark card.
    func fill(_ opacity: Double) -> Color {
        isLight ? Self.lightInk.color.opacity(opacity * 0.75) : Color.white.opacity(opacity)
    }

    func shadow(_ opacity: Double) -> Color { Color.black.opacity(isLight ? opacity * 0.4 : opacity) }

    /// The top and bottom of the card background.
    var gradient: [Color] {
        isLight
            ? [Color(red: 0.985, green: 0.98, blue: 0.97), Self.lightBackdrop.color]
            : [Color(red: 0.05, green: 0.05, blue: 0.07), Color(red: 0.10, green: 0.09, blue: 0.13)]
    }

    /// What is laid over a blurred picture so that text stays readable on it.
    func scrim(_ opacity: Double) -> Color { (isLight ? Color.white : Color.black).opacity(opacity) }

    /// The inside of a numbered step on a path card.
    var node: Color { isLight ? .white : Color(white: 0.16) }

    /// The text of a yearly-rank chip, on its purple tint.
    var rankText: Color { isLight ? Color(red: 0.40, green: 0.22, blue: 0.78) : Color(red: 0.78, green: 0.62, blue: 1.0) }

    // MARK: Colours that mean something

    /// A colour that carries meaning (up, down, a tier, a status), deepened on the light card where it would be too pale to read.
    func readable(_ color: Color, ratio: Double = 3.5) -> Color {
        guard isLight, let value = ShareColor(color) else { return color }
        return value.readable(on: backdrop, ratio: ratio).color
    }

    /// A milestone tier's colour: the app's tier colours, and the card's accent for the prestige tiers (which the app marks with its accent).
    func milestoneColor(_ tier: Int) -> Color {
        MilestoneFormatting.isPrestigeMilestone(tier) ? accent : readable(MilestoneFormatting.milestoneColor(tier), ratio: 4)
    }

    /// The gold of an achieved goal, which means "done" whatever accent is chosen: as text, and as a bar or line.
    var achievedGold: Color { isLight ? Self.lightGoldText.color : GoalCardStatus.gold }
    var achievedGoldFill: Color { isLight ? Self.lightGoldFill.color : GoalCardStatus.gold }
}

private struct SharePaletteKey: EnvironmentKey {
    static let defaultValue = SharePalette()
}

extension EnvironmentValues {
    /// The colours of the share card being drawn.
    var sharePalette: SharePalette {
        get { self[SharePaletteKey.self] }
        set { self[SharePaletteKey.self] = newValue }
    }
}

/// The theme and accent choosers, the same in the Share window and in Settings. One choice for every card.
struct ShareStyleControls: View {
    /// Off for a card whose colours all mean something (a goal's status), where an accent would change nothing.
    var showsAccent = true

    @AppStorage(ShareSettings.themeKey) private var themeRaw = ShareTheme.dark.rawValue
    @AppStorage(ShareSettings.accentKey) private var accentHex = ""

    private var chosen: ShareColor? { ShareColor(hex: accentHex) }

    var body: some View {
        HStack {
            Text("Theme")
            Picker("Theme", selection: $themeRaw) {
                ForEach(ShareTheme.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
        }
        if showsAccent {
            HStack(spacing: 7) {
                Text("Accent").padding(.trailing, 1)
                swatch("Standard gold", SharePalette.darkGold, isOn: chosen == nil) { accentHex = "" }
                ForEach(ShareStyle.presets, id: \.name) { preset in
                    swatch(preset.name, preset.color, isOn: accentHex == preset.color.hex) { accentHex = preset.color.hex }
                }
                ColorPicker("Any other accent colour", selection: Binding(
                    get: { (chosen ?? SharePalette.darkGold).color },
                    set: { if let color = ShareColor($0) { accentHex = ShareSettings.accentValue(color) } }
                ), supportsOpacity: false)
                .labelsHidden()
                .help("Choose any other colour")
                Spacer(minLength: 0)
            }
        }
    }

    private func swatch(_ name: String, _ color: ShareColor, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            Circle()
                .fill(color.color)
                .frame(width: 16, height: 16)
                .overlay { Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5) }
                .padding(2.5)
                .overlay { if isOn { Circle().stroke(Color.primary.opacity(0.8), lineWidth: 1.5) } }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) accent")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// For a popover with a colour picker in it. A popover closes at a click in any other window, and the system's colour panel is one, so
    /// the popover would vanish at the first try of a colour. While the panel is open it stays; once the panel is closed it behaves as usual.
    func staysOpenForColorPanel() -> some View { modifier(StaysOpenForColorPanel()) }
}

private struct StaysOpenForColorPanel: ViewModifier {
    @State private var isPicking = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(isPicking)
            .onReceive(NSColorPanel.shared.publisher(for: \.isVisible)) { isPicking = $0 }
    }
}
