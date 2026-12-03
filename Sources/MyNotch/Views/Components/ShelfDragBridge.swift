import AppKit
import SwiftUI

/// Native AppKit `NSDraggingSource` view that starts a genuine macOS `NSDraggingSession`
/// with `NSURL` file references directly out of Sumbul's non-activating Notch panel.
/// Works seamlessly with Finder, Desktop, Mail, Slack, Discord, Chrome, Safari, VS Code, and all macOS apps.
@MainActor
public final class ShelfNativeDragNSView: NSView, NSDraggingSource {
    public var urlsProvider: () -> [URL] = { [] }
    public var previewImageProvider: () -> NSImage? = { nil }
    public var onClick: ((NSEvent.ModifierFlags) -> Void)?
    public var onDoubleClick: (() -> Void)?
    public var onDragBegan: () -> Void = {}
    public var onDragEnded: (NSDragOperation) -> Void = { _ in }

    private var mouseDownEvent: NSEvent?
    private var mouseDownPoint: NSPoint = .zero
    private var didStartDrag = false
    private let dragThreshold: CGFloat = 4.0

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let originEvent = mouseDownEvent else { return }
        let current = convert(event.locationInWindow, from: nil)
        let dist = hypot(current.x - mouseDownPoint.x, current.y - mouseDownPoint.y)
        guard dist >= dragThreshold else { return }

        let urls = urlsProvider().filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }

        didStartDrag = true
        mouseDownEvent = nil

        let previewImage = previewImageProvider()
        var draggingItems: [NSDraggingItem] = []
        draggingItems.reserveCapacity(urls.count)

        let iconSize: CGFloat = 48
        let baseOrigin = NSPoint(
            x: current.x - iconSize / 2.0,
            y: current.y - iconSize / 2.0
        )

        for (index, url) in urls.enumerated() {
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let img: NSImage
            if index == 0, let custom = previewImage {
                img = custom
            } else {
                img = NSWorkspace.shared.icon(forFile: url.path)
            }
            let stagger = CGFloat(min(index, 4)) * 5.0
            let frame = NSRect(
                x: baseOrigin.x + stagger,
                y: baseOrigin.y - stagger,
                width: iconSize,
                height: iconSize
            )
            item.setDraggingFrame(frame, contents: img)
            draggingItems.append(item)
        }

        onDragBegan()
        let session = beginDraggingSession(with: draggingItems, event: originEvent, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = urls.count > 1 ? .pile : .default
    }

    public override func mouseUp(with event: NSEvent) {
        let wasDrag = didStartDrag
        mouseDownEvent = nil
        didStartDrag = false
        guard !wasDrag else { return }

        if event.clickCount >= 2 {
            onDoubleClick?()
        } else {
            onClick?(event.modifierFlags.intersection(.deviceIndependentFlagsMask))
        }
    }

    // MARK: - NSDraggingSource

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move, .link]
        case .withinApplication:
            return [.copy, .generic]
        @unknown default:
            return .copy
        }
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        didStartDrag = false
        onDragEnded(operation)
    }
}

/// SwiftUI wrapper around `ShelfNativeDragNSView` to attach rock-solid file drag-out & click selection to any Shelf tile or handle.
public struct ShelfDragSourceOverlay: NSViewRepresentable {
    public let urlsProvider: () -> [URL]
    public let previewImageProvider: () -> NSImage?
    public let onClick: ((NSEvent.ModifierFlags) -> Void)?
    public let onDoubleClick: (() -> Void)?
    public let onDragBegan: () -> Void
    public let onDragEnded: (NSDragOperation) -> Void

    public init(
        urlsProvider: @escaping () -> [URL],
        previewImageProvider: @escaping () -> NSImage? = { nil },
        onClick: ((NSEvent.ModifierFlags) -> Void)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        onDragBegan: @escaping () -> Void = {},
        onDragEnded: @escaping (NSDragOperation) -> Void = { _ in }
    ) {
        self.urlsProvider = urlsProvider
        self.previewImageProvider = previewImageProvider
        self.onClick = onClick
        self.onDoubleClick = onDoubleClick
        self.onDragBegan = onDragBegan
        self.onDragEnded = onDragEnded
    }

    public func makeNSView(context: Context) -> ShelfNativeDragNSView {
        let view = ShelfNativeDragNSView(frame: .zero)
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: ShelfNativeDragNSView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: ShelfNativeDragNSView) {
        view.urlsProvider = urlsProvider
        view.previewImageProvider = previewImageProvider
        view.onClick = onClick
        view.onDoubleClick = onDoubleClick
        view.onDragBegan = onDragBegan
        view.onDragEnded = onDragEnded
    }
}
