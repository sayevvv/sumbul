import AppKit
import CoreText
import SwiftUI

/// Signature look of the notch ("Ember Glass"): solid colors taken from the pixel Companion
/// (keffiyeh red, ginger fur, cream tile of the app icon) and a pixel typeface for headline information.
public enum NotchTheme {
    public enum Palette {
        /// #FFF1D6, the cream of the app icon
        public static let cream = Color(red: 1.000, green: 0.945, blue: 0.839)
        /// #1B1210, text on light cards
        public static let ink = Color(red: 0.106, green: 0.071, blue: 0.063)
        /// #C8202F, keffiyeh red
        public static let keffiyehRed = Color(red: 0.784, green: 0.125, blue: 0.184)
        /// #F6B73C
        public static let saffron = Color(red: 0.965, green: 0.718, blue: 0.235)
        /// #0A6F66
        public static let oasisTeal = Color(red: 0.039, green: 0.435, blue: 0.400)
        /// #F58220, the light that rises from the bottom edge of the glass
        public static let ember = Color(red: 0.961, green: 0.510, blue: 0.125)

        // Drawn straight on the glass, where a little transparency is what lets the text sit in it
        /// Inactive icons and secondary text on the glass
        public static let creamDim = cream.opacity(0.72)
        /// Hairline between plain list rows on the glass
        public static let divider = cream.opacity(0.18)
    }
}

/// Hairline that separates plain rows (text on the glass, no card)
public struct NotchHairline: View {
    public init() {}

    public var body: some View {
        Rectangle()
            .fill(NotchTheme.Palette.divider)
            .frame(height: 0.5)
    }
}

/// Everything a card and its contents need to stay in one family of colors. All values are solid:
/// a card never lets the glass tint its color, and secondary text is a mixed color, not a transparent one.
public struct NotchCardStyle {
    public let fill: Color
    /// Hard 2pt shade along the bottom edge that lifts the card like a pixel-art button
    public let edge: Color
    public let foreground: Color
    public let foregroundMuted: Color
    /// Color of pixel labels ("TIMER", "NOTE")
    public let label: Color
    /// Solid chip or button sitting on `fill`, and the glyph drawn on it
    public let chip: Color
    public let onChip: Color
    /// How opaque the card is over the glass. Always a little below 1 so the glass shows faintly through;
    /// light colors keep more of it because they dull fastest on the dark glass.
    public var opacity: Double = 0.90

    /// `fill` as it is painted behind a card or a chip on the glass
    public var surface: Color { fill.opacity(opacity) }

    public static let cream = NotchCardStyle(
        fill: NotchTheme.Palette.cream,
        edge: Color(red: 0.890, green: 0.788, blue: 0.604),
        foreground: NotchTheme.Palette.ink,
        foregroundMuted: Color(red: 0.420, green: 0.329, blue: 0.275),
        label: NotchTheme.Palette.keffiyehRed,
        chip: NotchTheme.Palette.keffiyehRed,
        onChip: NotchTheme.Palette.cream,
        opacity: 0.94
    )

    public static let red = NotchCardStyle(
        fill: NotchTheme.Palette.keffiyehRed,
        edge: Color(red: 0.561, green: 0.078, blue: 0.125),
        foreground: NotchTheme.Palette.cream,
        foregroundMuted: Color(red: 1.000, green: 0.894, blue: 0.824),
        label: NotchTheme.Palette.cream,
        chip: NotchTheme.Palette.cream,
        onChip: NotchTheme.Palette.keffiyehRed,
        opacity: 0.86
    )

    public static let saffron = NotchCardStyle(
        fill: NotchTheme.Palette.saffron,
        edge: Color(red: 0.788, green: 0.545, blue: 0.078),
        foreground: NotchTheme.Palette.ink,
        foregroundMuted: Color(red: 0.353, green: 0.243, blue: 0.071),
        label: NotchTheme.Palette.ink,
        chip: NotchTheme.Palette.cream,
        onChip: NotchTheme.Palette.ink
    )

    public static let teal = NotchCardStyle(
        fill: NotchTheme.Palette.oasisTeal,
        edge: Color(red: 0.024, green: 0.290, blue: 0.267),
        foreground: NotchTheme.Palette.cream,
        foregroundMuted: Color(red: 0.812, green: 0.929, blue: 0.890),
        label: NotchTheme.Palette.cream,
        chip: NotchTheme.Palette.cream,
        onChip: NotchTheme.Palette.oasisTeal,
        opacity: 0.86
    )

    /// Dark neutral gray for the pills, inputs and inactive controls that sit directly on the glass.
    /// It is deliberately not brown: against the glass a warm dark tone looks like dirt.
    /// On the glass an active control turns cream and a primary action saffron.
    public static let graphite = NotchCardStyle(
        fill: Color(red: 0.165, green: 0.165, blue: 0.176),
        edge: Color(red: 0.086, green: 0.086, blue: 0.094),
        foreground: NotchTheme.Palette.cream,
        foregroundMuted: Color(red: 0.745, green: 0.733, blue: 0.710),
        label: NotchTheme.Palette.saffron,
        chip: NotchTheme.Palette.cream,
        onChip: NotchTheme.Palette.ink
    )
}

/// Clock text in the pixel face, one fixed-width cell per digit so it does not jitter while it ticks
public struct NotchPixelClock: View, Equatable {
    public let text: String
    public let size: CGFloat

    public init(text: String, size: CGFloat) {
        self.text = text
        self.size = size
    }

    public var body: some View {
        let cell = NotchFont.digitWidth(size)
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .font(NotchFont.pixel(size, weight: 700))
                    .frame(width: character.isNumber ? cell : cell * 0.45)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// Pixel typeface (Pixelify Sans, SIL OFL) for headline information: numbers, titles and labels.
/// Reading text such as artist, event and note body stays in the system font.
public enum NotchFont {
    private static let familyName = "Pixelify Sans"
    /// OpenType variation axis tag 'wght'
    private static let weightAxis = 0x77676874

    /// Registers the bundled font file once, on first use
    private static let isRegistered: Bool = {
        guard let url = Bundle.module.url(forResource: "PixelifySans", withExtension: "ttf", subdirectory: "Fonts") else {
            return false
        }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    private static func pixelNSFont(_ size: CGFloat, weight: CGFloat) -> NSFont? {
        guard isRegistered else { return nil }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: familyName,
            .variation: [weightAxis: weight]
        ])
        return NSFont(descriptor: descriptor, size: size)
    }

    /// `weight` is the font's own 400...700 axis: 700 for display numbers, 600 for labels and titles
    public static func pixel(_ size: CGFloat, weight: CGFloat = 700) -> Font {
        guard let font = pixelNSFont(size, weight: weight) else {
            return .system(size: size, weight: .bold, design: .monospaced)
        }
        return Font(font as CTFont)
    }

    /// Width of one digit cell. The font's digits are proportional ("1" is narrower), so a ticking
    /// clock lays its digits out in cells of this width to keep its edges from jittering.
    public static func digitWidth(_ size: CGFloat, weight: CGFloat = 700) -> CGFloat {
        guard let font = pixelNSFont(size, weight: weight) else { return size * 0.6 }
        return NSAttributedString(string: "0", attributes: [.font: font]).size().width
    }
}
