import AppKit
import SwiftUI

/// Pixel Companion that follows the user's cursor across macOS and walks while the cursor moves
public struct FloatingCursorCompanionView: View {
    @ObservedObject var motion = CompanionMotionState.shared

    public init() {}

    public var body: some View {
        WalkingCompanionView(
            frame: motion.walkFrame,
            isWalking: motion.isWalking,
            facingRight: motion.facingRight
        )
        .frame(width: 84, height: 72)
        .padding(6)
        .frame(width: 96, height: 84, alignment: .center)
        .shadow(color: Color.black.opacity(0.35), radius: 4, x: 0, y: 2)
    }
}
