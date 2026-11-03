import AppKit
import SwiftUI

/// One rigged layer of the pixel Companion. Frames are expressed in the 244×225 design canvas.
private struct CompanionLayer {
    let name: String
    let frame: CGRect
    /// How strongly the layer follows the look vector, in design-canvas points (parallax depth)
    let depth: CGSize
}

/// Loads and caches the sliced sprite PNGs shipped in `Resources/Companion`
@MainActor
private enum CompanionSprites {
    private static var cache: [String: NSImage] = [:]

    static func image(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Companion"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache[name] = image
        return image
    }
}

/// Layered 2D rig of the pixel-art cat. Layers are stacked back-to-front and shift by different
/// amounts toward `look` so the head, eyes and pupils appear to turn toward the cursor.
public struct PixelCompanionView: View {
    /// Normalized look vector (-1...1, -1...1)
    var look: CGPoint

    @State private var isBlinking = false
    @State private var earTwitch = false
    @State private var blinkTimer: Timer?

    private static let canvas = CGSize(width: 244, height: 225)

    private static let back = CompanionLayer(name: "keffiyeh_back", frame: CGRect(x: 2.5, y: 6, width: 242, height: 213), depth: CGSize(width: -1.5, height: -0.8))
    private static let dome = CompanionLayer(name: "keffiyeh_front", frame: CGRect(x: 25.5, y: 4, width: 194, height: 123), depth: CGSize(width: 1.0, height: 0.6))
    private static let head = CompanionLayer(name: "head_base", frame: CGRect(x: 47, y: 94, width: 153, height: 98), depth: CGSize(width: 4.0, height: 3.0))
    private static let nose = CompanionLayer(name: "nose_mouth", frame: CGRect(x: 106.5, y: 145, width: 39, height: 33), depth: CGSize(width: 7.0, height: 5.0))
    private static let eyeL = CompanionLayer(name: "eye_l", frame: CGRect(x: 68.2, y: 114, width: 37, height: 30), depth: CGSize(width: 7.0, height: 5.0))
    private static let eyeR = CompanionLayer(name: "eye_r", frame: CGRect(x: 141.8, y: 114, width: 37, height: 30), depth: CGSize(width: 7.0, height: 5.0))
    private static let earL = CompanionLayer(name: "ear_l", frame: CGRect(x: 31, y: 20, width: 37, height: 38), depth: CGSize(width: 2.0, height: 1.2))
    private static let earR = CompanionLayer(name: "ear_r", frame: CGRect(x: 176, y: 20, width: 37, height: 38), depth: CGSize(width: 2.0, height: 1.2))
    private static let agal = CompanionLayer(name: "agal", frame: CGRect(x: 21, y: 37.5, width: 201, height: 48), depth: CGSize(width: 1.0, height: 0.6))

    public init(look: CGPoint) {
        self.look = look
    }

    public var body: some View {
        GeometryReader { proxy in
            let k = min(proxy.size.width / Self.canvas.width, proxy.size.height / Self.canvas.height)
            let size = CGSize(width: Self.canvas.width * k, height: Self.canvas.height * k)

            ZStack(alignment: .topLeading) {
                sprite(Self.back, k: k)
                sprite(Self.dome, k: k)
                sprite(Self.head, k: k)
                sprite(Self.nose, k: k)

                sprite(Self.eyeL, k: k, blinkScale: true)
                sprite(Self.eyeR, k: k, blinkScale: true)

                sprite(Self.earL, k: k, rotation: earTwitch ? -9 : 0, anchor: .bottomTrailing)
                sprite(Self.earR, k: k, rotation: earTwitch ? 9 : 0, anchor: .bottomLeading)
                sprite(Self.agal, k: k)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .rotationEffect(.degrees(Double(look.x) * 4.0), anchor: .bottom)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(Self.canvas.width / Self.canvas.height, contentMode: .fit)
        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.75), value: look)
        .onAppear { startPeriodicBlink() }
        .onDisappear {
            blinkTimer?.invalidate()
            blinkTimer = nil
        }
    }

    @ViewBuilder
    private func sprite(_ layer: CompanionLayer, k: CGFloat, blinkScale: Bool = false, rotation: Double = 0, anchor: UnitPoint = .center) -> some View {
        if let image = CompanionSprites.image(layer.name) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .frame(width: layer.frame.width * k, height: layer.frame.height * k)
                .scaleEffect(x: 1, y: blinkScale && isBlinking ? 0.12 : 1, anchor: .center)
                .rotationEffect(.degrees(rotation), anchor: anchor)
                .offset(
                    x: (layer.frame.minX + look.x * layer.depth.width) * k,
                    y: (layer.frame.minY + look.y * layer.depth.height) * k
                )
        }
    }

    private func startPeriodicBlink() {
        blinkTimer?.invalidate()
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 3.4, repeats: true) { _ in
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.07)) {
                    isBlinking = true
                }
                if Int.random(in: 0..<3) == 0 {
                    withAnimation(.easeOut(duration: 0.10)) { earTwitch = true }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
                    withAnimation(.easeInOut(duration: 0.09)) {
                        isBlinking = false
                    }
                    withAnimation(.easeIn(duration: 0.14)) { earTwitch = false }
                }
            }
        }
    }
}

/// Cat at a laptop. `frame` indexes the 4 typing poses (`type_0`…`type_3`); each key press steps to the next one.
public struct TypingCompanionView: View {
    var frame: Int

    public init(frame: Int) {
        self.frame = frame
    }

    public var body: some View {
        let index = ((frame % NotchViewModel.typeFrameCount) + NotchViewModel.typeFrameCount) % NotchViewModel.typeFrameCount
        if let image = CompanionSprites.image("type_\(index)") {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }
}

/// Full-body walking cat. `frame` indexes the 6-frame walk cycle (`walk_0`…`walk_5`); frame 0 is the standing pose.
public struct WalkingCompanionView: View {
    var frame: Int
    var isWalking: Bool
    var facingRight: Bool

    public init(frame: Int, isWalking: Bool, facingRight: Bool) {
        self.frame = frame
        self.isWalking = isWalking
        self.facingRight = facingRight
    }

    public var body: some View {
        let index = ((frame % NotchViewModel.walkFrameCount) + NotchViewModel.walkFrameCount) % NotchViewModel.walkFrameCount
        ZStack {
            if let image = CompanionSprites.image("walk_\(index)") {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(x: facingRight ? 1 : -1, y: 1)
                    // The registered frames keep the head still, so add a small step bounce
                    .offset(y: isWalking && index % 2 == 1 ? -1.5 : 0)
            }
        }
    }
}
