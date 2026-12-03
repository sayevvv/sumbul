import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import MyNotch

@MainActor
@Suite("Rich Clipboard (Images & Screenshots)", .serialized)
struct RichClipboardTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-clips-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePNGData(width: Int, height: Int, accentRed: CGFloat = 0.96, accentGreen: CGFloat = 0.72) throws -> Data {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let colors = [
            CGColor(red: accentRed, green: accentGreen, blue: 0.24, alpha: 1),
            CGColor(red: 0.04, green: 0.44, blue: 0.40, alpha: 1)
        ] as CFArray
        let grad = try #require(CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]))
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
        ctx.setFillColor(red: 1.0, green: 0.95, blue: 0.84, alpha: 0.9)
        ctx.fill(CGRect(x: width / 6, y: height / 4, width: width * 2 / 3, height: height / 2))
        let cg = try #require(ctx.makeImage())

        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }

    private func makeTIFFData(width: Int, height: Int) throws -> Data {
        let png = try makePNGData(width: width, height: height, accentRed: 0.78, accentGreen: 0.13)
        let img = try #require(NSImage(data: png))
        return try #require(img.tiffRepresentation)
    }

    // MARK: - 1. Image Capture, TIFF Normalization, SHA-256 Dedup & Disk Cleanup

    @Test("Records PNG & TIFF clipboard images on disk, deduplicates by SHA-256, and cleans files on delete")
    func imageRecordingDedupAndDiskCleanup() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "com.limraymond.sumbul.clips.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = ClipboardService(defaults: defaults, imagesDirectory: dir, startMonitor: false)
        service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)

        // 1. Reject tiny 2x2 tracking pixels
        let tinyPNG = try makePNGData(width: 2, height: 2)
        #expect(service.recordImageData(tinyPNG) == nil)
        #expect(service.items.isEmpty)

        // 2. Record valid PNG screenshot
        let shotPNG = try makePNGData(width: 320, height: 200)
        let entry1 = try #require(service.recordImageData(shotPNG))
        #expect(entry1.isImage)
        #expect(entry1.imageWidth == 320)
        #expect(entry1.imageHeight == 200)
        #expect(entry1.dimensionsText == "320×200")
        let savedURL1 = try #require(service.imageURL(for: entry1))
        #expect(FileManager.default.fileExists(atPath: savedURL1.path))
        #expect(service.thumbnail(for: entry1) != nil)

        // 3. Duplicate exact PNG bytes -> bumps existing entry instead of creating second file
        let dup = try #require(service.recordImageData(shotPNG))
        #expect(dup.id == entry1.id)
        #expect(service.items.count == 1)

        // 4. Record TIFF data -> converts to canonical PNG on disk
        let tiffData = try makeTIFFData(width: 160, height: 120)
        let entry2 = try #require(service.recordImageData(tiffData, suggestedName: "Mockup Banner.tiff"))
        #expect(entry2.isImage)
        #expect(entry2.text == "Mockup Banner.tiff")
        #expect(entry2.imageWidth == 160)
        #expect(entry2.imageHeight == 120)
        let savedURL2 = try #require(service.imageURL(for: entry2))
        #expect(savedURL2.pathExtension == "png")
        #expect(FileManager.default.fileExists(atPath: savedURL2.path))

        // 5. Pin entry1, clear unpinned -> entry2 deleted from disk, entry1 preserved
        service.togglePin(entry1)
        service.clearUnpinned()
        #expect(service.items.count == 1)
        #expect(service.items.first?.id == entry1.id)
        #expect(FileManager.default.fileExists(atPath: savedURL1.path))
        #expect(!FileManager.default.fileExists(atPath: savedURL2.path))

        // 6. Delete entry1 -> removes its PNG file from disk too
        service.deleteItem(entry1)
        #expect(service.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: savedURL1.path))
    }

    // MARK: - 2. Backwards Compatibility, Filters & Search

    @Test("Decodes legacy text-only clipboard JSON and supports All / Images / Text filters and search")
    func legacyDecodeFiltersAndSearch() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "com.limraymond.sumbul.clips.legacy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Write legacy v1 JSON without any optional image fields
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "text": "https://github.com/limraymond/sumbul",
            "timestamp": 700000000,
            "isPinned": false,
            "kind": "url"
          }
        ]
        """
        defaults.set(Data(legacyJSON.utf8), forKey: "MyNotch.clipboardHistory.v1")

        let service = ClipboardService(defaults: defaults, imagesDirectory: dir, startMonitor: false)
        service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)
        #expect(service.items.count == 1)
        #expect(service.items.first?.isImage == false)
        #expect(service.items.first?.kind == "url")

        let png = try makePNGData(width: 400, height: 240)
        _ = try #require(service.recordImageData(png))
        _ = service.recordText("func hello() { print(1) }")

        #expect(service.items.count == 3)
        #expect(service.imageCount == 1)

        service.activeFilter = .images
        #expect(service.filteredItems.count == 1)
        #expect(service.filteredItems.first?.isImage == true)

        service.activeFilter = .text
        #expect(service.filteredItems.count == 2)
        #expect(service.filteredItems.allSatisfy { !$0.isImage })

        service.activeFilter = .all
        service.searchQuery = "400"
        #expect(service.filteredItems.count == 1)
        #expect(service.filteredItems.first?.isImage == true)

        // Lifecycle eviction unloads items & thumbnails when tab closes, and restores on reopen
        service.applyLifecycleState(isModuleEnabled: true, isTabActive: false)
        #expect(service.items.isEmpty)
        #expect(service.thumbnails.isEmpty)

        service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)
        #expect(service.items.count == 3)
    }

    // MARK: - 3. Direct Convert & Park to Shelf Integration

    @Test("Clicking Convert on a rich image clip opens Notch Convert Panel and converts offline")
    func richClipConvertAndShelfIntegration() async throws {
        try await SharedNotchTestLock.withLock {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }

            let suiteName = "com.limraymond.sumbul.clips.convert.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let shelf = FileShelfService.shared
            let vm = NotchViewModel.shared
            let prevTab = vm.selectedTab
            let prevShelfItems = shelf.items
            defer {
                shelf.dismissInlineConvert()
                shelf.clearAll()
                if !prevShelfItems.isEmpty {
                    shelf.add(urls: prevShelfItems.map(\.url))
                }
                vm.selectedTab = prevTab
            }

            let service = ClipboardService(defaults: defaults, imagesDirectory: dir, startMonitor: false)
            service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)

            let png = try makePNGData(width: 120, height: 80)
            let entry = try #require(service.recordImageData(png, suggestedName: "Hero Shot.png"))

            // 1. Direct Convert hands off to Notch Convert Panel on .shelf tab
            service.convertImageEntry(entry)
            #expect(vm.selectedTab == .shelf)
            #expect(shelf.isConvertPanelActive)
            #expect(shelf.convertSlices.map(\.title).contains("WEBP"))

            let webpSlice = try #require(shelf.convertSlices.first { $0.title == "WEBP" })
            let outDir = dir.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            // Use explicit temp-folder ConversionOptions so we don't pollute the user's real Desktop during tests
            let result = await shelf.performInlineConvert(
                slice: webpSlice,
                options: ConversionOptions(destination: .sameFolder, imageQuality: 0.85)
            )
            let unwrapped = try #require(result)
            #expect(unwrapped.isSuccess)
            let outURL = try #require(unwrapped.outputURLs.first)
            #expect(outURL.pathExtension == "webp")
            #expect(FileManager.default.fileExists(atPath: outURL.path))
            try? FileManager.default.removeItem(at: outURL)

            // 2. Direct Park to Shelf adds the clipboard image to File Shelf
            shelf.dismissInlineConvert()
            shelf.clearAll()
            #expect(service.parkImageEntryOnShelf(entry) == true)
            #expect(shelf.items.count == 1)
        }
    }

    // MARK: - 4. Visual Snapshot Rendering (@2x)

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

    @Test("ClipboardTabView renders rich image previews, Convert button, filter pills, and text rows cleanly")
    func renderRichClipboardSnapshots() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let suiteName = "com.limraymond.sumbul.clips.render.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = ClipboardService(defaults: defaults, imagesDirectory: dir, startMonitor: false)
        service.applyLifecycleState(isModuleEnabled: true, isTabActive: true)

        let shot1 = try makePNGData(width: 1440, height: 900, accentRed: 0.96, accentGreen: 0.72)
        let shot2 = try makePNGData(width: 800, height: 600, accentRed: 0.78, accentGreen: 0.13)
        _ = service.recordText("https://developer.apple.com/documentation/swiftui")
        _ = service.recordText("func convertImage(_ url: URL) async throws { ... }")
        let img1 = try #require(service.recordImageData(shot1))
        let img2 = try #require(service.recordImageData(shot2, suggestedName: "Design-Card.png"))
        service.togglePin(img1)

        let device = DeviceNotchManager.shared
        let tabSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
        let bg = Color(red: 0.10, green: 0.10, blue: 0.11)

        // 1. Mixed Rich Clipboard (All: pinned screenshot + copied PNG + code + URL)
        service.activeFilter = .all
        let mixedImg = try renderSnapshot(
            ClipboardTabView(clipboard: service, useScrollContainer: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "clips-rich-mixed"
        )
        #expect(mixedImg.size.width > 0)

        // 2. Images-only filter
        service.activeFilter = .images
        let imagesOnlyImg = try renderSnapshot(
            ClipboardTabView(clipboard: service, useScrollContainer: false).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "clips-rich-images"
        )
        #expect(imagesOnlyImg.size.width > 0)
        _ = img2
    }
}
