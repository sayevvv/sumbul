import AppKit
import SwiftUI

/// Large decorative pixel-art glyphs for the Home cards, drawn from a bitmap so they stay crisp at any cell size
public enum NotchPixelGlyph {
    case timer
    case note
    case calendar
    case agent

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
        case .agent:
            return [
                "......#......",
                "......#......",
                ".....###.....",
                ".....###.....",
                "....#####....",
                "#############",
                ".###########.",
                "....#####....",
                ".....###.....",
                ".....###.....",
                "......#......",
                "......#......",
                "......#......"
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

/// Crisp pixel-art cat template icon for the top-right macOS menu bar (`NSStatusItem`).
/// Uses an exact 11×10 pixel cat silhouette (flat-top ears, wide cheeks, 1×2 vertical eyes,
/// tiny centered nose) rendered at exact `3×3` Retina physical pixels per cell (`33×30` px
/// symmetrically centered in a `37×36` px @2x bitmap = `18.5×18` pt) with `isTemplate = true`
/// so macOS automatically adapts to Light Mode, Dark Mode, and wallpaper tinting.
public enum MenuBarPixelCatIcon {
    /// 11×10 pixel-art cat face silhouette (`#` = filled, `.` = transparent cutout).
    public static let grid: [String] = [
        ".##.....##.",
        ".###...###.",
        ".#########.",
        ".#########.",
        "###########",
        "###########",
        "###.###.###",
        "###.###.###",
        ".####.####.",
        "..#######.."
    ]

    public static let canvasSize = NSSize(width: 18.5, height: 18)

    public static func makeTemplateImage() -> NSImage {
        let image = NSImage(size: canvasSize)
        if let rep2x = renderRetinaBitmap(cellPixels: 3, scale: 2) {
            image.addRepresentation(rep2x)
        }
        image.isTemplate = true
        image.accessibilityDescription = "Sumbul"
        return image
    }

    private static func renderRetinaBitmap(cellPixels: Int, scale: Int) -> NSBitmapImageRep? {
        let widthPx = Int(round(canvasSize.width * CGFloat(scale)))
        let heightPx = Int(round(canvasSize.height * CGFloat(scale)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        // Render directly into a 1:1 physical-pixel CGContext so AppKit never double-scales the CTM.
        guard let cg = CGContext(
            data: nil,
            width: widthPx,
            height: heightPx,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        cg.setShouldAntialias(false)
        cg.interpolationQuality = .none
        cg.clear(CGRect(x: 0, y: 0, width: widthPx, height: heightPx))

        let gridWidth = grid.first?.count ?? 0
        let gridHeight = grid.count
        let artWidthPx = gridWidth * cellPixels
        let artHeightPx = gridHeight * cellPixels
        let offsetX = (widthPx - artWidthPx) / 2
        let offsetY = (heightPx - artHeightPx) / 2

        cg.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for (rowIdx, row) in grid.enumerated() {
            // CGContext origin is bottom-left, so row 0 (ears) maps to the top edge of the art rect
            let yPx = heightPx - offsetY - (rowIdx + 1) * cellPixels
            for (colIdx, ch) in row.enumerated() where ch == "#" {
                let rect = CGRect(
                    x: offsetX + colIdx * cellPixels,
                    y: yPx,
                    width: cellPixels,
                    height: cellPixels
                )
                cg.fill(rect)
            }
        }

        guard let cgImage = cg.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = canvasSize
        return rep
    }
}
