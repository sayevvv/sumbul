import AppKit
import ObjectiveC
import SwiftUI

/// Subclass of NSGlassEffectView that safely locks `_subduedState = 2` (Never Subdued) when the selector exists,
/// overrides `_windowChangedKeyState`, and masks ONLY the bottom two corners (`.layerMinXMinYCorner`, `.layerMaxXMinYCorner`
/// in Quartz/Metal coordinates). Every private KVC write is guarded by `responds(to:)` so future macOS updates never crash.
public final class AlwaysActiveGlassEffectView: NSGlassEffectView {
    public var targetVariant: Int = 4
    public var darkTintAlpha: CGFloat = 0.48
    public var bottomCornersOnly: Bool = true

    /// Returns the Objective-C KVC setter selector (`set<Key>:`) for a given key.
    public static func setterSelector(forKey key: String) -> Selector? {
        guard let first = key.first else { return nil }
        let capitalized = String(first).uppercased() + key.dropFirst()
        return NSSelectorFromString("set\(capitalized):")
    }

    /// Writes `value` via KVC ONLY if `target` responds to the exact Objective-C setter selector,
    /// avoiding uncatchable `NSUndefinedKeyException` crashes if private AppKit SPIs change.
    @discardableResult
    public static func safeSetPrivateValue(_ value: Any, forKey key: String, on target: NSObject) -> Bool {
        guard let selector = setterSelector(forKey: key), target.responds(to: selector) else {
            return false
        }
        target.setValue(value, forKey: key)
        return true
    }

    /// True when the running macOS AppKit `NSGlassEffectView` exposes `set_subduedState:` for non-activating panels.
    public static var supportsPrivateActiveStateSPI: Bool {
        guard let selector = setterSelector(forKey: "_subduedState") else { return false }
        return NSGlassEffectView.instancesRespond(to: selector)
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

    /// Updates properties in a single pass and re-applies Metal/CASDF state only when something actually changed.
    public func configure(variant: Int, cornerRadius: CGFloat, darkTintAlpha: CGFloat, bottomCornersOnly: Bool) {
        let changed = self.targetVariant != variant
            || self.cornerRadius != cornerRadius
            || self.darkTintAlpha != darkTintAlpha
            || self.bottomCornersOnly != bottomCornersOnly
        guard changed else { return }
        self.targetVariant = variant
        self.cornerRadius = cornerRadius
        self.darkTintAlpha = darkTintAlpha
        self.bottomCornersOnly = bottomCornersOnly
        enforceActiveState()
    }

    public func enforceActiveState() {
        _ = Self.safeSetPrivateValue(2, forKey: "_subduedState", on: self)
        _ = Self.safeSetPrivateValue(targetVariant, forKey: "_variant", on: self)
        _ = Self.safeSetPrivateValue(0, forKey: "_scrimState", on: self)
        tintColor = NSColor(white: 0.04, alpha: darkTintAlpha)
        if let rootLayer = self.layer {
            Self.applyBottomOnlyMaskedCorners(to: rootLayer, bottomOnly: bottomCornersOnly)
        }
    }

    private static func applyBottomOnlyMaskedCorners(to layer: CALayer, bottomOnly: Bool) {
        if layer.cornerRadius > 0 {
            let expected: CACornerMask = bottomOnly
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            if layer.maskedCorners != expected {
                layer.maskedCorners = expected
            }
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
    public var usePrivateGlassSPI: Bool

    public init(
        variant: Int = 4,
        cornerRadius: CGFloat = 22,
        darkTintAlpha: CGFloat = 0.48,
        bottomCornersOnly: Bool = true,
        usePrivateGlassSPI: Bool = AlwaysActiveGlassEffectView.supportsPrivateActiveStateSPI
    ) {
        self.variant = variant
        self.cornerRadius = cornerRadius
        self.darkTintAlpha = darkTintAlpha
        self.bottomCornersOnly = bottomCornersOnly
        self.usePrivateGlassSPI = usePrivateGlassSPI
    }

    public func makeNSView(context: Context) -> NSView {
        if usePrivateGlassSPI {
            let view = AlwaysActiveGlassEffectView()
            view.style = .clear
            view.targetVariant = variant
            view.cornerRadius = cornerRadius
            view.darkTintAlpha = darkTintAlpha
            view.bottomCornersOnly = bottomCornersOnly
            view.enforceActiveState()
            return view
        }

        // Safe public-API fallback if macOS removes NSGlassEffectView private active-state SPIs
        let fallback = NSVisualEffectView()
        fallback.material = .hudWindow
        fallback.blendingMode = .behindWindow
        fallback.state = .active
        fallback.isEmphasized = true
        fallback.wantsLayer = true
        Self.configureFallbackLayer(fallback, cornerRadius: cornerRadius, bottomCornersOnly: bottomCornersOnly)
        return fallback
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let glassView = nsView as? AlwaysActiveGlassEffectView {
            glassView.configure(
                variant: variant,
                cornerRadius: cornerRadius,
                darkTintAlpha: darkTintAlpha,
                bottomCornersOnly: bottomCornersOnly
            )
        } else if let fallback = nsView as? NSVisualEffectView {
            if fallback.material != .hudWindow { fallback.material = .hudWindow }
            if fallback.state != .active { fallback.state = .active }
            Self.configureFallbackLayer(fallback, cornerRadius: cornerRadius, bottomCornersOnly: bottomCornersOnly)
        }
    }

    private static func configureFallbackLayer(
        _ view: NSVisualEffectView,
        cornerRadius: CGFloat,
        bottomCornersOnly: Bool
    ) {
        let expectedCorners: CACornerMask = bottomCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if let layer = view.layer {
            if layer.cornerRadius != cornerRadius { layer.cornerRadius = cornerRadius }
            if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
            if layer.maskedCorners != expectedCorners { layer.maskedCorners = expectedCorners }
            if !layer.masksToBounds { layer.masksToBounds = true }
        }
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
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.state != .active {
            nsView.state = .active
        }
        let expectedCorners: CACornerMask = bottomCornersOnly
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if let layer = nsView.layer {
            if layer.cornerRadius != cornerRadius { layer.cornerRadius = cornerRadius }
            if layer.cornerCurve != .continuous { layer.cornerCurve = .continuous }
            if layer.maskedCorners != expectedCorners { layer.maskedCorners = expectedCorners }
            if !layer.masksToBounds { layer.masksToBounds = true }
        }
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
                .background {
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
                }
        case .liquidRegular:
            content
                .background {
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
                }
        case .frosted:
            content
                .background {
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
                }
        case .smoked:
            content
                .background {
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
                }
        case .matteBlack:
            content
                .background {
                    ZStack {
                        shape.fill(Color(white: 0.05, opacity: 0.96))
                        shape
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                    }
                    .padding(.top, topBleed)
                }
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
