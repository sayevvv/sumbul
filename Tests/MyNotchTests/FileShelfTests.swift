import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import MyNotch

@MainActor
@Suite("File Shelf / Notch Tray", .serialized)
struct FileShelfTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-shelf-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTestPNG(at url: URL) throws {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 80,
            height: 80,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.96, green: 0.72, blue: 0.24, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        ctx.setFillColor(red: 0.04, green: 0.44, blue: 0.40, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 16, y: 16, width: 48, height: 48))
        let img = try #require(ctx.makeImage())
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("Adding, deduplicating, pinning, clearing, and non-destructive removal work cleanly")
    func shelfMutationsAndNonDestructiveGuarantee() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)

        let fileA = dir.appendingPathComponent("alpha.txt")
        let fileB = dir.appendingPathComponent("beta.txt")
        let fileC = dir.appendingPathComponent("gamma.txt")
        try "hello A".write(to: fileA, atomically: true, encoding: .utf8)
        try "hello B".write(to: fileB, atomically: true, encoding: .utf8)
        try "hello C".write(to: fileC, atomically: true, encoding: .utf8)

        let added = service.add(urls: [fileA, fileB, fileC])
        #expect(added == 3)
        #expect(service.items.count == 3)
        #expect(service.items.first?.fileName == "alpha.txt")

        // Deduplication: re-adding fileC bumps it to front instead of duplicating
        #expect(service.add(urls: [fileC]) == 1)
        #expect(service.items.count == 3)
        #expect(service.items.first?.fileName == "gamma.txt")

        // Pin fileA, then clear unpinned -> only fileA survives in shelf, and ALL disk files stay untouched!
        let itemA = try #require(service.items.first { $0.fileName == "alpha.txt" })
        service.togglePin(id: itemA.id)
        #expect(service.items.first?.id == itemA.id)
        #expect(service.items.first?.isPinned == true)

        service.clearUnpinned()
        #expect(service.items.count == 1)
        #expect(service.items.first?.fileName == "alpha.txt")

        // Non-destructive guarantee: removing from shelf NEVER deletes real files on disk
        service.remove(id: itemA.id)
        #expect(service.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fileA.path))
        #expect(FileManager.default.fileExists(atPath: fileB.path))
        #expect(FileManager.default.fileExists(atPath: fileC.path))
    }

    @Test("Shelf stays strictly one-by-one by default and activates multi-selection only in explicit Select mode")
    func explicitSelectModeAndBatchDrag() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)

        let files = try (1...4).map { idx -> URL in
            let url = dir.appendingPathComponent("file-\(idx).txt")
            try "content \(idx)".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        #expect(service.add(urls: files) == 4)
        let ordered = service.items
        #expect(ordered.count == 4)

        // Default one-by-one mode: isSelectionMode == false, clicking tiles does NOT select
        #expect(!service.isSelectionMode)
        #expect(!service.hasSelection)
        #expect(service.effectiveActionURLs.count == 4)

        service.handleTileClick(id: ordered[0].id, shiftHeld: false)
        #expect(service.selectedIDs.isEmpty)
        #expect(service.dragURLs(startingFrom: ordered[0]) == [ordered[0].url])

        // Enter explicit Select mode via Select button -> now clicks & Shift-range select work
        service.enterSelectionMode()
        #expect(service.isSelectionMode)
        #expect(service.selectedIDs.isEmpty)
        #expect(service.effectiveActionURLs.isEmpty)

        service.handleTileClick(id: ordered[0].id, shiftHeld: false)
        #expect(service.selectedIDs == [ordered[0].id])

        service.handleTileClick(id: ordered[2].id, shiftHeld: true)
        #expect(service.selectedIDs == Set([ordered[0].id, ordered[1].id, ordered[2].id]))
        #expect(service.effectiveActionURLs.count == 3)

        // Dragging a SELECTED item drags all 3 selected items together
        let batchDrag = service.dragURLs(startingFrom: ordered[1])
        #expect(batchDrag.count == 3)

        // Dragging an UNSELECTED item drags only that 1 item
        let singleDrag = service.dragURLs(startingFrom: ordered[3])
        #expect(singleDrag == [ordered[3].url])

        // Toggle item 1 off -> 2 remain selected
        service.handleTileClick(id: ordered[1].id, shiftHeld: false)
        #expect(service.selectedIDs == Set([ordered[0].id, ordered[2].id]))

        // Batch remove selected removes only those 2 references and keeps files on disk
        service.removeSelected()
        #expect(service.items.count == 2)
        #expect(!service.hasSelection)
        for url in files {
            #expect(FileManager.default.fileExists(atPath: url.path))
        }

        // Select All / Toggle All inside Select mode, then Done exits & clears
        service.toggleSelectAll()
        #expect(service.isAllSelected)
        #expect(service.selectedIDs.count == 2)

        service.exitSelectionMode()
        #expect(!service.isSelectionMode)
        #expect(!service.hasSelection)
        #expect(service.selectedIDs.isEmpty)
    }

    @Test("Moved/renamed files resolve via bookmark and deleted files are pruned cleanly")
    func bookmarkResolutionAndStalePruning() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)

        let movable = dir.appendingPathComponent("original.txt")
        let removable = dir.appendingPathComponent("ephemeral.txt")
        try "keep me".write(to: movable, atomically: true, encoding: .utf8)
        try "delete me".write(to: removable, atomically: true, encoding: .utf8)

        #expect(service.add(urls: [movable, removable]) == 2)

        // Rename movable and delete removable on disk
        let renamed = dir.appendingPathComponent("moved-name.txt")
        try FileManager.default.moveItem(at: movable, to: renamed)
        try FileManager.default.removeItem(at: removable)

        let pruned = service.reconcileExistingFiles()
        #expect(pruned == 1)
        #expect(service.items.count == 1)
        #expect(service.items.first?.fileName == "moved-name.txt")
        #expect(service.items.first?.path == renamed.standardizedFileURL.path)
    }

    @Test("Atomic JSON persistence reloads cleanly and quarantines corrupt files")
    func persistenceAndCorruptQuarantine() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let shelfJSON = dir.appendingPathComponent("shelf.json")
        let sample = dir.appendingPathComponent("doc.txt")
        try "persisted".write(to: sample, atomically: true, encoding: .utf8)

        let store1 = FileShelfStore(fileURL: shelfJSON)
        let service1 = FileShelfService(store: store1)
        #expect(service1.add(urls: [sample]) == 1)
        service1.flush()

        let store2 = FileShelfStore(fileURL: shelfJSON)
        let service2 = FileShelfService(store: store2)
        service2.ensureLoaded()
        #expect(service2.items.count == 1)
        #expect(service2.items.first?.fileName == "doc.txt")

        try "{not valid json".write(to: shelfJSON, atomically: true, encoding: .utf8)
        let store3 = FileShelfStore(fileURL: shelfJSON)
        #expect(store3.load().isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.contains { $0.hasPrefix("shelf.corrupt-") })
    }

    @Test("Thumbnails load asynchronously when Shelf tab is active and evict when tab closes")
    func lifecycleThumbnailEviction() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let imgURL = dir.appendingPathComponent("preview.png")
        try makeTestPNG(at: imgURL)

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)
        service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)
        #expect(service.add(urls: [imgURL]) == 1)

        for _ in 0..<40 where service.thumbnails.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(service.thumbnails.count == 1)

        service.applyLifecycleState(isModuleEnabled: true, isTabActive: false)
        #expect(service.thumbnails.isEmpty)
    }

    // MARK: - Visual Snapshot Rendering (@2x)

    private func renderSnapshot<V: View>(_ view: V, size: CGSize, name: String) throws -> NSImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        if let dir = ProcessInfo.processInfo.environment["SUMBUL_RENDER_DIR"],
           let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        return image
    }

    @Test("Hybrid drag geometry opens Drop Overlay early (~210pt below top edge) with hysteresis and ignores clicks")
    func hybridDragApproachStateMachine() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let expandedSize = CGSize(width: 444, height: 230)
        let dragStart = CGPoint(x: 756, y: 300)

        // 1. Sub-threshold jitter (<24pt) in lower screen -> .none (ordinary clicks never flash notch)
        let tinyMove = CGPoint(x: 764, y: 310)
        #expect(NotchDragApproachGeometry.evaluateStage(
            mouseLoc: tinyMove,
            dragStartLoc: dragStart,
            screenFrame: screen,
            expandedSize: expandedSize,
            currentlyExpandedForDrop: false
        ) == .none)

        // 2. Real drag (>=24pt) in lower/middle screen -> .hintPeek (Stage 1 subtle chin)
        let midScreenDrag = CGPoint(x: 756, y: 420)
        #expect(NotchDragApproachGeometry.evaluateStage(
            mouseLoc: midScreenDrag,
            dragStartLoc: dragStart,
            screenFrame: screen,
            expandedSize: expandedSize,
            currentlyExpandedForDrop: false
        ) == .hintPeek)

        // 3. Approaching top ~185pt below top edge (still well below macOS Mission Control trigger!) -> .expandedDropOverlay
        let earlyApproach = CGPoint(x: 756, y: screen.maxY - 185)
        #expect(NotchDragApproachGeometry.evaluateStage(
            mouseLoc: earlyApproach,
            dragStartLoc: dragStart,
            screenFrame: screen,
            expandedSize: expandedSize,
            currentlyExpandedForDrop: false
        ) == .expandedDropOverlay)

        // 4. Hysteresis while already expanded: slight dip to 255pt below top edge stays expanded (zero flicker)
        let slightDip = CGPoint(x: 756, y: screen.maxY - 255)
        #expect(NotchDragApproachGeometry.evaluateStage(
            mouseLoc: slightDip,
            dragStartLoc: dragStart,
            screenFrame: screen,
            expandedSize: expandedSize,
            currentlyExpandedForDrop: true
        ) == .expandedDropOverlay)

        // 5. Dragging far back down (340pt below top edge) steps cleanly back to .hintPeek
        let backDown = CGPoint(x: 756, y: screen.maxY - 340)
        #expect(NotchDragApproachGeometry.evaluateStage(
            mouseLoc: backDown,
            dragStartLoc: dragStart,
            screenFrame: screen,
            expandedSize: expandedSize,
            currentlyExpandedForDrop: true
        ) == .hintPeek)
    }

    @Test("ShelfTabView renders cleanly across empty, default one-by-one, Select mode, and 3-zone drop overlay states")
    func renderShelfSnapshots() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let shelf = FileShelfService.shared
        let prevItems = shelf.items
        defer {
            shelf.dismissInlineConvert()
            shelf.endExternalDropPreview()
            shelf.exitSelectionMode()
            shelf.clearAll()
            if !prevItems.isEmpty {
                shelf.add(urls: prevItems.map(\.url))
            }
        }

        let device = DeviceNotchManager.shared
        let tabSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
        let bg = Color(red: 0.10, green: 0.10, blue: 0.11)

        // 1. Empty state
        shelf.dismissInlineConvert()
        shelf.clearAll()
        shelf.endExternalDropPreview()
        let emptyImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-empty"
        )
        #expect(emptyImg.size.width > 0)

        // 2. Default One-by-One state (4 files: clean header with "Select" button, no tile checkboxes)
        let pngURL = dir.appendingPathComponent("hero-banner.png")
        let pdfURL = dir.appendingPathComponent("Q4-Design-Deck.pdf")
        let zipURL = dir.appendingPathComponent("release-assets.zip")
        let folderURL = dir.appendingPathComponent("Client Assets", isDirectory: true)
        try makeTestPNG(at: pngURL)
        try Data(repeating: 0x25, count: 148_000).write(to: pdfURL)
        try Data(repeating: 0x50, count: 820_000).write(to: zipURL)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        shelf.add(urls: [pngURL, pdfURL, zipURL, folderURL])
        if let firstID = shelf.items.first?.id {
            shelf.togglePin(id: firstID)
        }
        let defaultImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-default"
        )
        #expect(defaultImg.size.width > 0)

        // 3. Explicit Select Mode active (2 of 4 selected)
        shelf.enterSelectionMode()
        if shelf.items.count >= 3 {
            shelf.handleTileClick(id: shelf.items[0].id, shiftHeld: false)
            shelf.handleTileClick(id: shelf.items[2].id, shiftHeld: false)
        }
        let selectModeImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-select-mode"
        )
        #expect(selectModeImg.size.width > 0)
        shelf.exitSelectionMode()

        // 4. 3-Zone Live Drop Overlay (hovering DROP TO SHELF)
        shelf.isReceivingExternalDrop = true
        shelf.activeDropTarget = .shelf
        let dropShelfImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-drop-3zone-shelf"
        )
        #expect(dropShelfImg.size.width > 0)

        // 5. 3-Zone Live Drop Overlay (hovering CONVERT top-right)
        shelf.activeDropTarget = .convert
        let dropConvertImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-drop-3zone-convert"
        )
        #expect(dropConvertImg.size.width > 0)

        // 6. 3-Zone Live Drop Overlay (hovering AIRDROP bottom-right)
        shelf.activeDropTarget = .airDrop
        let dropAirDropImg = try renderSnapshot(
            ShelfTabView(enableNativeDragOverlays: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "shelf-drop-3zone-airdrop"
        )
        #expect(dropAirDropImg.size.width > 0)

        // 7. Stage-1 Hybrid Drag-Hint Peek chin beneath physical notch
        try await SharedNotchTestLock.withLock {
            let vm = NotchViewModel.shared
            let prevMode = device.displayMode
            let prevPinned = vm.isPinned
            defer {
                vm.isPinned = prevPinned
                vm.collapseIfUnpinned()
                device.displayMode = prevMode
            }
            vm.isPinned = false
            device.displayMode = .forceNotch
            vm.collapseIfUnpinned()
            vm.peekForExternalDrag(itemCount: 3)
            let hintImg = try renderSnapshot(
                ZStack(alignment: .top) {
                    Color(red: 0.16, green: 0.18, blue: 0.22)
                    NotchRootView()
                },
                size: CGSize(width: 340, height: 84),
                name: "notch-drag-hint-peek"
            )
            #expect(hintImg.size.width > 0)
        }
    }
}
