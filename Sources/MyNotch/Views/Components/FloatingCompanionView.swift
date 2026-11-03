import AppKit
import SwiftUI

/// Pixel Companion that follows the user's cursor across macOS: it walks while the cursor moves and types at a laptop while keys are pressed
public struct FloatingCursorCompanionView: View {
    @ObservedObject var vm = NotchViewModel.shared

    public init() {}

    public var body: some View {
        ZStack(alignment: .topLeading) {
            if vm.companionIsTyping {
                TypingCompanionView(frame: vm.companionTypeFrame)
                    .frame(width: 120, height: 86)
            } else {
                WalkingCompanionView(
                    frame: vm.companionWalkFrame,
                    isWalking: vm.companionIsWalking,
                    facingRight: vm.companionFacingRight
                )
                .frame(width: 84, height: 72)
            }
        }
        .frame(width: 120, height: 86, alignment: .topLeading)
        .shadow(color: Color.black.opacity(0.35), radius: 4, x: 0, y: 2)
    }
}
