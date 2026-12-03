import AppKit
import Combine
import SwiftUI

public final class FloatingNotePanel: NSPanel {
    public var noteID: UUID?
    public override var canBecomeKey: Bool { true }
}

/// Owns the sticky-note windows. The windows mirror `NotesService.notes`: any note with `floating != nil` has a panel.
@MainActor
public final class FloatingNotesController: NSObject, NSWindowDelegate {
    public static let shared = FloatingNotesController()

    private var panels: [UUID: FloatingNotePanel] = [:]
    private var frameSyncItems: [UUID: DispatchWorkItem] = [:]
    private var cancellables = Set<AnyCancellable>()
    private var isBound = false
    private var isModuleEnabled = true
    private var tearOffNoteID: UUID?

    private let defaultSize = CGSize(width: 240, height: 180)
    private let minSize = CGSize(width: 180, height: 140)
    private let tearOffMargin: CGFloat = 12

    private override init() {
        super.init()
    }

    // MARK: - Lifecycle

    /// Binds observers unconditionally so enabling Notes later in Settings immediately supports sticky notes,
    /// and restores any previously floating notes when Notes is enabled.
    public func start() {
        bindIfNeeded()
        isModuleEnabled = DeviceNotchManager.shared.isTabEnabled(.notes)
        guard isModuleEnabled else { return }
        NotesService.shared.ensureLoaded()
        reconcile(with: NotesService.shared.notes)
    }

    /// Opens a window for every note that was floating when the app last ran
    public func restoreAll() {
        start()
    }

    /// Writes every window's current frame to the service; used right before quitting
    public func syncFramesNow() {
        for id in Array(panels.keys) {
            syncFrame(id)
        }
    }

    private func bindIfNeeded() {
        guard !isBound else { return }
        isBound = true

        // Receives the new value in willSet, so reconcile must work from the argument and never write back synchronously
        NotesService.shared.$notes
            .sink { [weak self] notes in
                self?.reconcile(with: notes)
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$enabledTabIDs
            .dropFirst()
            .sink { [weak self] ids in
                guard let self = self else { return }
                self.isModuleEnabled = ids.contains(NotchTab.notes.rawValue)
                if self.isModuleEnabled {
                    NotesService.shared.ensureLoaded()
                }
                self.reconcile(with: NotesService.shared.notes)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.revalidateFrames()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { _ in
                NotesStore.shared.flush()
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$hideFromScreenRecording
            .dropFirst()
            .sink { [weak self] _ in
                self?.applyPrivacyPoliciesToAllPanels()
            }
            .store(in: &cancellables)

        DeviceNotchManager.shared.$hideInFullscreen
            .dropFirst()
            .sink { [weak self] _ in
                self?.applyPrivacyPoliciesToAllPanels()
            }
            .store(in: &cancellables)
    }

    private func applyPrivacyPoliciesToAllPanels() {
        let sharing = DeviceNotchManager.shared.windowSharingType
        for (id, panel) in panels {
            panel.sharingType = sharing
            if let note = NotesService.shared.notes.first(where: { $0.id == id }),
               let state = note.floating {
                applyLevel(to: panel, alwaysOnTop: state.isAlwaysOnTop)
            }
        }
    }

    private func reconcile(with notes: [NoteItem]) {
        var desired: [UUID: NoteItem] = [:]
        if isModuleEnabled {
            for note in notes where note.floating != nil {
                desired[note.id] = note
            }
        }

        for id in Array(panels.keys) where desired[id] == nil {
            closePanel(id)
        }
        for (id, note) in desired {
            if let panel = panels[id], let state = note.floating {
                applyLevel(to: panel, alwaysOnTop: state.isAlwaysOnTop)
            } else {
                openPanel(for: note)
            }
        }
    }

    // MARK: - Panels

    private func openPanel(for note: NoteItem) {
        guard let state = note.floating else { return }
        let frame = validatedFrame(state.frame)

        let panel = FloatingNotePanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.noteID = note.id
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.minSize = minSize
        panel.delegate = self
        panel.sharingType = DeviceNotchManager.shared.windowSharingType
        applyLevel(to: panel, alwaysOnTop: state.isAlwaysOnTop)

        let host = NSHostingView(rootView: FloatingNoteView(noteID: note.id))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        panels[note.id] = panel
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()

        if frame != state.frame {
            scheduleFrameSync(note.id)
        }
    }

    private func closePanel(_ id: UUID) {
        frameSyncItems[id]?.cancel()
        frameSyncItems[id] = nil
        guard let panel = panels.removeValue(forKey: id) else { return }
        panel.delegate = nil
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        NotesStore.shared.flush()
    }

    private func applyLevel(to panel: NSPanel, alwaysOnTop: Bool) {
        if alwaysOnTop {
            panel.level = .floating
            panel.collectionBehavior = DeviceNotchManager.shared.hideInFullscreen
                ? [.canJoinAllSpaces]
                : [.canJoinAllSpaces, .fullScreenAuxiliary]
        } else {
            panel.level = .normal
            panel.collectionBehavior = [.managed]
        }
    }

    /// A saved frame can point at a monitor that is gone; pull it onto a visible screen
    private func validatedFrame(_ rect: CGRect) -> CGRect {
        var frame = rect
        frame.size.width = max(frame.width, minSize.width)
        frame.size.height = max(frame.height, minSize.height)

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return frame }

        let header = CGRect(x: frame.minX, y: frame.maxY - 30, width: frame.width, height: 30)
        let reachable = screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(header)
            return !overlap.isNull && overlap.width >= 40 && overlap.height >= 20
        }
        if reachable { return frame }

        let home = (NSScreen.main ?? screens[0]).visibleFrame
        frame.origin = CGPoint(x: home.midX - frame.width / 2.0, y: home.midY - frame.height / 2.0)
        return frame
    }

    private func revalidateFrames() {
        for (id, panel) in panels {
            let valid = validatedFrame(panel.frame)
            if valid != panel.frame {
                panel.setFrame(valid, display: true)
                scheduleFrameSync(id)
            }
        }
    }

    // MARK: - Frame persistence

    public func windowDidMove(_ notification: Notification) {
        guard let panel = notification.object as? FloatingNotePanel,
              let id = panel.noteID,
              id != tearOffNoteID else { return }
        scheduleFrameSync(id)
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel = notification.object as? FloatingNotePanel,
              let id = panel.noteID else { return }
        syncFrame(id)
    }

    private func scheduleFrameSync(_ id: UUID) {
        frameSyncItems[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.syncFrame(id)
            }
        }
        frameSyncItems[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func syncFrame(_ id: UUID) {
        frameSyncItems[id]?.cancel()
        frameSyncItems[id] = nil
        guard let panel = panels[id] else { return }
        NotesService.shared.updateFloatingFrame(id: id, panel.frame)
    }

    // MARK: - Actions

    public func bringToFront(noteID: UUID) {
        guard let panel = panels[noteID] else { return }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    /// Pop-out button: detach the note next to the notch without dragging
    public func popOut(noteID: UUID) {
        guard isModuleEnabled, let note = NotesService.shared.note(id: noteID) else { return }
        if note.floating != nil {
            bringToFront(noteID: noteID)
            return
        }

        let screen = DeviceNotchManager.shared.targetScreen() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 80, y: 80, width: 800, height: 600)
        let notchFrame = NotchWindowController.shared.notchContentFrame
        let stagger = CGFloat(NotesService.shared.notes.filter { $0.floating != nil }.count % 6) * 22

        var x = (notchFrame?.maxX ?? visible.midX) + 16 + stagger
        x = min(x, visible.maxX - defaultSize.width - 12)
        let y = visible.maxY - defaultSize.height - 12 - stagger
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: defaultSize)

        NotesService.shared.detach(id: noteID, frame: frame)
        NotesStore.shared.flush()
        bringToFront(noteID: noteID)
    }

    // MARK: - Tear-off (drag a sidebar row out of the notch)

    /// Called for every movement of a sidebar row drag
    public func rowDragChanged(noteID: UUID) {
        let vm = NotchViewModel.shared
        let mouse = NSEvent.mouseLocation

        // Keep the notch open from the first movement; its content must stay mounted for the gesture to survive
        if !vm.isTearingOffNote {
            vm.isTearingOffNote = true
        }

        if tearOffNoteID == noteID {
            updateTearOff(to: mouse)
            return
        }

        guard tearOffNoteID == nil,
              isModuleEnabled,
              let note = NotesService.shared.note(id: noteID),
              note.floating == nil,
              let notchFrame = NotchWindowController.shared.notchContentFrame else { return }

        if !notchFrame.insetBy(dx: -tearOffMargin, dy: -tearOffMargin).contains(mouse) {
            beginTearOff(noteID: noteID, at: mouse)
        }
    }

    public func rowDragEnded() {
        if tearOffNoteID != nil {
            endTearOff()
        }
        NotchViewModel.shared.isTearingOffNote = false
        NotchWindowController.shared.notchDragEnded()
    }

    private func beginTearOff(noteID: UUID, at mouse: CGPoint) {
        tearOffNoteID = noteID
        let frame = CGRect(origin: tearOffOrigin(for: mouse, size: defaultSize), size: defaultSize)
        NotesService.shared.detach(id: noteID, frame: frame)
        // Let the drag keep going to the sidebar row that started it
        panels[noteID]?.ignoresMouseEvents = true
    }

    private func updateTearOff(to mouse: CGPoint) {
        guard let id = tearOffNoteID, let panel = panels[id] else { return }
        panel.setFrameOrigin(tearOffOrigin(for: mouse, size: panel.frame.size))
    }

    private func endTearOff() {
        guard let id = tearOffNoteID else { return }
        tearOffNoteID = nil
        guard let panel = panels[id] else { return }
        panel.ignoresMouseEvents = false

        let valid = validatedFrame(panel.frame)
        if valid != panel.frame {
            panel.setFrame(valid, display: true)
        }
        NotesService.shared.updateFloatingFrame(id: id, panel.frame)
        NotesStore.shared.flush()
    }

    /// Window origin that keeps the cursor on the header strip of the window
    private func tearOffOrigin(for mouse: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: mouse.x - size.width / 2.0, y: mouse.y + 14 - size.height)
    }
}
