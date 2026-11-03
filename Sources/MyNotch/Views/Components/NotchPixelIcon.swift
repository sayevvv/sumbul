import SwiftUI

/// Large decorative pixel-art glyphs for the Home cards, drawn from a bitmap so they stay crisp at any cell size
public enum NotchPixelGlyph {
    case timer
    case note
    case calendar

    /// One string per row; `#` is a filled cell
    fileprivate var rows: [String] {
        switch self {
        case .timer:
            return [
                "....#####....",
                "......#......",
                "...#######...",
                "..##.....##..",
                ".##...#...##.",
                ".#....#....#.",
                "##....#....##",
                "##....###..##",
                "##.........##",
                ".#.........#.",
                ".##.......##.",
                "..##.....##..",
                "...#######..."
            ]
        case .calendar:
            return [
                "..#.......#..",
                "#############",
                "#############",
                "#...........#",
                "#.##.##.##..#",
                "#.##.##.##..#",
                "#...........#",
                "#.##.##.##..#",
                "#.##.##.##..#",
                "#...........#",
                "#.##.##.....#",
                "#.##.##.....#",
                "#############"
            ]
        case .note:
            return [
                "#########..",
                "#.......##.",
                "#.......#.#",
                "#.......###",
                "#.........#",
                "#.#######.#",
                "#.........#",
                "#.#######.#",
                "#.........#",
                "#.#####...#",
                "#.........#",
                "###########"
            ]
        }
    }
}

public struct NotchPixelIcon: View {
    let glyph: NotchPixelGlyph
    let cell: CGFloat

    public init(_ glyph: NotchPixelGlyph, cell: CGFloat = 6) {
        self.glyph = glyph
        self.cell = cell
    }

    public var body: some View {
        let rows = glyph.rows
        let columns = rows.map(\.count).max() ?? 0

        Canvas { context, _ in
            for (y, row) in rows.enumerated() {
                for (x, character) in row.enumerated() where character == "#" {
                    context.fill(
                        Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)),
                        with: .foreground
                    )
                }
            }
        }
        .frame(width: CGFloat(columns) * cell, height: CGFloat(rows.count) * cell)
        .accessibilityHidden(true)
    }
}
