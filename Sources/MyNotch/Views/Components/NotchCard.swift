import SwiftUI

/// The sliver of the card's shape that peeks out below the card itself. It is cut out of the lowered
/// shape, so a translucent fill never shows the shade through its own body.
struct NotchCardEdge: Shape {
    let cornerRadius: CGFloat
    let depth: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        let lowered = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .path(in: rect.offsetBy(dx: 0, dy: depth))
        return lowered.subtracting(body)
    }
}

/// Slightly translucent card: a fill with a hard shade along the bottom edge. `edgeDepth` is 2pt on
/// large cards, thinner on rows and chips, and 0 on flat inputs.
public struct NotchCardModifier: ViewModifier {
    public let style: NotchCardStyle
    public let cornerRadius: CGFloat
    public let edgeDepth: CGFloat

    public func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    if edgeDepth > 0 {
                        NotchCardEdge(cornerRadius: cornerRadius, depth: edgeDepth)
                            .fill(style.edge.opacity(style.opacity))
                    }
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(style.surface)
                }
            }
    }
}

extension View {
    public func notchCard(_ style: NotchCardStyle, cornerRadius: CGFloat = 12, edge: CGFloat = 2) -> some View {
        modifier(NotchCardModifier(style: style, cornerRadius: cornerRadius, edgeDepth: edge))
    }
}
