import AppKit
import SwiftUI

/// Subclass of NSGlassEffectView that locks `_subduedState = 2` (Never Subdued), overrides `_windowChangedKeyState`,
/// and masks ONLY the bottom two corners (`.layerMinXMinYCorner`, `.layerMaxXMinYCorner` in Quartz/Metal coordinates).
public final class AlwaysActiveGlassEffectView: NSGlassEffectView {
    public var targetVariant: Int = 4 {
        didSet { enforceActiveState() }
    }

    public var darkTintAlpha: CGFloat = 0.48 {
        didSet { enforceActiveState() }
    }

    public var bottomCornersOnly: Bool = true {
        didSet { enforceActiveState() }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        enforceActiveState()
    }

    public override func layout() {
        super.layout()
        enforceActiveState()
    }

    @objc public func _windowChangedKeyState() {
        enforceActiveState()
    }

    public func enforceActiveState() {
        setValue(2, forKey: "_subduedState")
        setValue(targetVariant, forKey: "_variant")
        setValue(0, forKey: "_scrimState")
        tintColor = NSColor(white: 0.04, alpha: darkTintAlpha)
        if let rootLayer = self.layer {
            Self.applyBottomOnlyMaskedCorners(to: rootLayer, bottomOnly: bottomCornersOnly)
        }
    }

    private static func applyBottomOnlyMaskedCorners(to layer: CALayer, bottomOnly: Bool) {
        if layer.cornerRadius > 0 {
            // In Quartz / Metal CASDFElementLayer shader coordinates, MinY is the bottom edge and MaxY is the top edge
            layer.maskedCorners = bottomOnly
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        for sub in layer.sublayers ?? [] {
            applyBottomOnlyMaskedCorners(to: sub, bottomOnly: bottomOnly)
        }
    }
}

public struct AlwaysActiveLiquidGlassRepresentable: NSViewRepresentable {
    public var variant: Int
    public var cornerRadius: CGFloat
    public var darkTintAlpha: CGFloat
    public var bottomCornersOnly: Bool

    public init(
        variant: Int = 4,
        cornerRadius: CGFloat = 22,
        darkTintAlpha: CGFloat = 0.48,
        bottomCornersOnly: Bool = true
    ) {
        self.variant = variant
        self.cornerRadius = cornerRadius
        self.darkTintAlpha = darkTintAlpha
        self.bottomCornersOnly = bottomCornersOnly
    }

    public func makeNSView(context: Context) -> AlwaysActiveGlassEffectView {
        let view = AlwaysActiveGlassEffectView()
        view.style = .clear
        view.cornerRadius = cornerRadius
        view.targetVariant = variant
        view.darkTintAlpha = darkTintAlpha
        view.bottomCornersOnly = bottomCornersOnly
        view.enforceActiveState()
        return view
    }

    public func updateNSView(_ nsView: AlwaysActiveGlassEffectView, context: Context) {
        nsView.cornerRadius = cornerRadius
        nsView.targetVariant = variant
        nsView.darkTintAlpha = darkTintAlpha
        nsView.bottomCornersOnly = bottomCornersOnly
        nsView.enforceActiveState()
    }
}

/// Native AppKit NSVisualEffectView with configurable rounded corners
public struct CleanVisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var cornerRadius: CGFloat
    public var bottomCornersOnly: Bool

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        cornerRadius: CGFloat = 22,
        bottomCornersOnly: Bool = true
    ) {
        self.material = material
        self.cornerRadius = cornerRadius
        self.bottomCornersOnly = bottomCornersOnly
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.maskedCorners = bottomCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        view.layer?.masksToBounds = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.state = .active
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.cornerCurve = .continuous
        nsView.layer?.maskedCorners = bottomCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        nsView.layer?.masksToBounds = true
    }
}

/// Modifier that applies the user-selected surface style
public struct NotchSurfaceModifier: ViewModifier {
    public let style: NotchMaterialStyle
    public let cornerRadius: CGFloat
    public let bottomCornersOnly: Bool

    public func body(content: Content) -> some View {
        let topR: CGFloat = bottomCornersOnly ? 0 : cornerRadius
        // When bottomCornersOnly is true, extend the glass background 50pt above the top edge of the screen
        // so both the top corners and the top SDF refraction bevel sit completely above the physical display edge.
        let topBleed: CGFloat = bottomCornersOnly ? -50 : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topR,
            bottomLeadingRadius: cornerRadius,
            bottomTrailingRadius: cornerRadius,
            topTrailingRadius: topR,
            style: .continuous
        )

        switch style {
        case .liquidClear:
            content
                .background(
                    ZStack {
                        AlwaysActiveLiquidGlassRepresentable(
                            variant: 4,
                            cornerRadius: cornerRadius,
                            darkTintAlpha: 0.48,
                            bottomCornersOnly: bottomCornersOnly
                        )
                        shape.fill(Color.black.opacity(0.24))
                        // Ember light rising from the bottom edge; the gradient also spans the top bleed,
                        // so its stops are measured from the bottom of the visible notch
                        shape.fill(
                            LinearGradient(
                                stops: [
                                    .init(color: NotchTheme.Palette.ember.opacity(0.42), location: 0.0),
                                    .init(color: NotchTheme.Palette.ember.opacity(0.22), location: 0.10),
                                    .init(color: NotchTheme.Palette.ember.opacity(0.07), location: 0.24),
                                    .init(color: NotchTheme.Palette.ember.opacity(0.0), location: 0.40)
                                ],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        shape
                            .strokeBorder(Color.black.opacity(0.32), lineWidth: 1.0)
                        shape
                            .inset(by: 0.5)
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(bottomCornersOnly ? 0.08 : 0.28), location: 0.0),
                                        .init(color: Color.white.opacity(0.22), location: 0.45),
                                        .init(color: NotchTheme.Palette.ember.opacity(0.70), location: 1.0)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.7
                            )
                    }
                    .padding(.top, topBleed)
                )
        case .liquidRegular:
            content
                .background(
                    ZStack {
                        AlwaysActiveLiquidGlassRepresentable(
                            variant: 5,
                            cornerRadius: cornerRadius,
                            darkTintAlpha: 0.58,
                            bottomCornersOnly: bottomCornersOnly
                        )
                        shape.fill(Color.black.opacity(0.34))
                        shape
                            .strokeBorder(Color.black.opacity(0.36), lineWidth: 1.0)
                        shape
                            .inset(by: 0.5)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(bottomCornersOnly ? 0.06 : 0.24),
                                        Color.white.opacity(0.24),
                                        Color.white.opacity(0.12)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.7
                            )
                    }
                    .padding(.top, topBleed)
                )
        case .frosted:
            content
                .background(
                    ZStack {
                        CleanVisualEffectBlur(
                            material: .hudWindow,
                            cornerRadius: cornerRadius,
                            bottomCornersOnly: bottomCornersOnly
                        )
                        shape.fill(Color.black.opacity(0.22))
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(bottomCornersOnly ? 0.08 : 0.24),
                                        Color.white.opacity(0.24),
                                        Color.white.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.65
                            )
                    }
                    .padding(.top, topBleed)
                )
        case .smoked:
            content
                .background(
                    ZStack {
                        CleanVisualEffectBlur(
                            material: .underWindowBackground,
                            cornerRadius: cornerRadius,
                            bottomCornersOnly: bottomCornersOnly
                        )
                        shape.fill(Color.black.opacity(0.52))
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(bottomCornersOnly ? 0.06 : 0.20),
                                        Color.white.opacity(0.20),
                                        Color.white.opacity(0.08)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.6
                            )
                    }
                    .padding(.top, topBleed)
                )
        case .matteBlack:
            content
                .background(
                    ZStack {
                        shape.fill(Color(white: 0.05, opacity: 0.96))
                        shape
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                    }
                    .padding(.top, topBleed)
                )
        }
    }
}

extension View {
    public func notchSurface(
        style: NotchMaterialStyle,
        cornerRadius: CGFloat,
        bottomCornersOnly: Bool = true
    ) -> some View {
        modifier(
            NotchSurfaceModifier(
                style: style,
                cornerRadius: cornerRadius,
                bottomCornersOnly: bottomCornersOnly
            )
        )
    }
}
