import AppKit
import Combine
import Foundation

/// High-frequency pointer and walk-cycle state for Sumbul's pixel Companion.
/// Kept separate from `NotchViewModel` so pointer movement only redraws the
/// tiny Companion views and never invalidates `NotchRootView` or `SettingsIslandView`.
@MainActor
public final class CompanionMotionState: ObservableObject {
    public static let shared = CompanionMotionState()

    /// Number of frames in the Companion's walk cycle
    public static let walkFrameCount = 6

    @Published public var mouseLocation: CGPoint = NSEvent.mouseLocation
    /// Normalized direction vector (-1...1, -1...1) of recent cursor motion
    @Published public var cursorLookDirection: CGPoint = .zero
    /// Current walk-cycle frame, advanced by cursor distance while the Companion follows the cursor
    @Published public var walkFrame: Int = 0
    @Published public var isWalking: Bool = false
    /// The walk sprites face right; the view mirrors them when the cursor moves left
    @Published public var facingRight: Bool = true

    private init() {}

    public func resetMotion() {
        if isWalking { isWalking = false }
        if walkFrame != 0 { walkFrame = 0 }
    }
}
