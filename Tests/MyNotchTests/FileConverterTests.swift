import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import SwiftUI
import Testing
@testable import MyNotch

@Suite("Notch Offline File Converter")
struct FileConverterTests {

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-converter-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTestCGImage(width: Int = 120, height: Int = 80, transparentCorner: Bool = false) throws -> CGImage {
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
        // Warm saffron-to-teal gradient so multiple color values exercise Huffman coding thoroughly
        let colors = [
            CGColor(red: 0.96, green: 0.72, blue: 0.24, alpha: 1),
            CGColor(red: 0.04, green: 0.44, blue: 0.40, alpha: 1)
        ] as CFArray
        let grad = try #require(CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]))
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: width, y: height), options: [])
        ctx.setFillColor(red: 1, green: 0.95, blue: 0.84, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))

        if transparentCorner {
            ctx.clear(CGRect(x: 0, y: 0, width: width / 4, height: height / 4))
        }
        return try #require(ctx.makeImage())
    }

    private func writeTestPNG(to url: URL, width: Int = 120, height: Int = 80, transparentCorner: Bool = false) throws {
        let img = try makeTestCGImage(width: width, height: height, transparentCorner: transparentCorner)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    private func writeSamplePDF(to url: URL, pages: Int = 2) throws {
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let consumer = try #require(CGDataConsumer(url: url as CFURL))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for i in 1...pages {
            ctx.beginPage(mediaBox: &box)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(box)
            ctx.setFillColor(red: 0.95, green: 0.50, blue: 0.15, alpha: 1)
            ctx.fill(CGRect(x: 30, y: 30 * i, width: 120, height: 60))
            let attr = NSAttributedString(
                string: "Sumbul Offline PDF Page \(i)",
                attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black]
            )
            let line = CTLineCreateWithAttributedString(attr)
            ctx.textPosition = CGPoint(x: 30, y: 320)
            CTLineDraw(line, ctx)
            ctx.endPage()
        }
        ctx.closePDF()
    }

    // MARK: - 1. Contextual Target Resolution Tests

    @Test("PNG resolves 8 offline conversion targets")
    func pngSlicesMatchReference() {
        let pngURL = URL(fileURLWithPath: "/tmp/banner-art.png")
        let slices = FileConverterEngine.slices(for: [pngURL], mode: .convert)
        #expect(slices.map(\.title) == ["JPG", "WEBP", "HEIC", "TIFF", "AVIF", "BMP", "PDF", "DOCX"])
    }

    @Test("JPG excludes JPG and swaps in PNG")
    func jpgSlicesSwapInPNG() {
        let jpgURL = URL(fileURLWithPath: "/tmp/photo.jpg")
        let slices = FileConverterEngine.slices(for: [jpgURL], mode: .convert)
        let titles = slices.map(\.title)
        #expect(!titles.contains("JPG"))
        #expect(titles.contains("PNG"))
        #expect(titles.count == 8)
    }

    @Test("Tools mode populates contextual image tools")
    func toolsSlices() {
        let imgURL = URL(fileURLWithPath: "/tmp/shot.png")
        let tools = FileConverterEngine.slices(for: [imgURL], mode: .tools)
        #expect(tools.map(\.title).contains("COMPRESS"))
        #expect(tools.map(\.title).contains("50% SIZE"))
        #expect(tools.map(\.title).contains("STRIP EXIF"))
    }

    // MARK: - 2. Pure-Swift VP8L Lossless WebP Roundtrip

    @Test("Pure-Swift VP8L lossless WebP encoder decodes cleanly via native ImageIO (opaque & alpha)")
    func webpVP8LRoundtrip() throws {
        for withAlpha in [false, true] {
            let original = try makeTestCGImage(width: 64, height: 48, transparentCorner: withAlpha)
            let data = try WebPEncoder.encodeLosslessVP8L(image: original)

            #expect(data.count > 24)
            #expect(String(data: data[0..<4], encoding: .ascii) == "RIFF")
            #expect(String(data: data[8..<12], encoding: .ascii) == "WEBP")
            #expect(String(data: data[12..<16], encoding: .ascii) == "VP8L")

            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(decoded.width == 64)
            #expect(decoded.height == 48)
        }
    }

    // MARK: - 3. End-to-End Image Conversions (All 8 Targets)

    @Test("PNG converts cleanly to all 8 targets: JPG, WEBP, HEIC, TIFF, AVIF, BMP, PDF, DOCX")
    func convertPNGToAllEightTargets() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcPNG = dir.appendingPathComponent("banner art.png")
        try writeTestPNG(to: srcPNG, width: 120, height: 80, transparentCorner: true)

        let slices = FileConverterEngine.slices(for: [srcPNG], mode: .convert)
        #expect(slices.count == 8)

        for slice in slices {
            let result = await FileConverterEngine.execute(
                urls: [srcPNG],
                slice: slice,
                mode: .convert,
                options: ConversionOptions(destination: .sameFolder, imageQuality: 0.85)
            )
            #expect(result.isSuccess, "Conversion to \(slice.title) failed: \(result.errorMessage ?? "unknown")")
            let outURL = try #require(result.outputURLs.first)
            #expect(FileManager.default.fileExists(atPath: outURL.path))
            #expect(FileByteFormatter.fileSize(at: outURL) > 0)

            switch slice.title {
            case "PDF":
                let pdf = try #require(PDFDocument(url: outURL))
                #expect(pdf.pageCount == 1)
            case "DOCX":
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                proc.arguments = ["-l", outURL.path]
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice
                try proc.run()
                let listing = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                proc.waitUntilExit()
                #expect(proc.terminationStatus == 0)
                #expect(listing.contains("word/document.xml"))
                #expect(listing.contains("word/media/image1.png"))
            default:
                let src = try #require(CGImageSourceCreateWithURL(outURL as CFURL, nil))
                let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
                #expect(decoded.width == 120)
                #expect(decoded.height == 80)
            }
        }
    }

    // MARK: - 4. Image Tools & Collision-Safe Naming

    @Test("Image tools transform dimensions accurately and collision-safe naming never overwrites")
    func imageToolsAndSafeNaming() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcPNG = dir.appendingPathComponent("photo.png")
        try writeTestPNG(to: srcPNG, width: 120, height: 80)

        let resizeRes = await FileConverterEngine.execute(
            urls: [srcPNG],
            slice: WheelSliceItem(id: "t-50", title: "50% SIZE", action: .imageResizeHalf),
            mode: .tools
        )
        #expect(resizeRes.isSuccess)
        let resizedImg = try FileConverterEngine.loadOrientedCGImage(from: try #require(resizeRes.outputURLs.first))
        #expect(resizedImg.width == 60)
        #expect(resizedImg.height == 40)

        let cropRes = await FileConverterEngine.execute(
            urls: [srcPNG],
            slice: WheelSliceItem(id: "t-sq", title: "SQUARE", action: .imageSquareCrop),
            mode: .tools
        )
        #expect(cropRes.isSuccess)
        let croppedImg = try FileConverterEngine.loadOrientedCGImage(from: try #require(cropRes.outputURLs.first))
        #expect(croppedImg.width == 80)
        #expect(croppedImg.height == 80)

        let rotRes = await FileConverterEngine.execute(
            urls: [srcPNG],
            slice: WheelSliceItem(id: "t-rot", title: "ROTATE 90°", action: .imageRotate90),
            mode: .tools
        )
        #expect(rotRes.isSuccess)
        let rotatedImg = try FileConverterEngine.loadOrientedCGImage(from: try #require(rotRes.outputURLs.first))
        #expect(rotatedImg.width == 80)
        #expect(rotatedImg.height == 120)

        let jpgSlice = WheelSliceItem(id: "img-jpg", title: "JPG", action: .convertImage(.jpg))
        let firstJPG = await FileConverterEngine.execute(urls: [srcPNG], slice: jpgSlice, mode: .convert)
        let secondJPG = await FileConverterEngine.execute(urls: [srcPNG], slice: jpgSlice, mode: .convert)
        #expect(firstJPG.outputURLs.first?.lastPathComponent == "photo.jpg")
        #expect(secondJPG.outputURLs.first?.lastPathComponent == "photo 2.jpg")
    }

    // MARK: - 5. PDF, Documents, Structured Data & Archives

    @Test("PDF conversions (TXT, Split, Merge), Markdown, CSV↔JSON, and ZIP roundtrip work offline")
    func pdfDocumentDataAndArchiveConversions() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let pdf1 = dir.appendingPathComponent("report.pdf")
        try writeSamplePDF(to: pdf1, pages: 2)

        let txtRes = await FileConverterEngine.execute(
            urls: [pdf1],
            slice: WheelSliceItem(id: "pdf-txt", title: "TXT", action: .convertPDF(.txt)),
            mode: .convert
        )
        #expect(txtRes.isSuccess)
        let extractedText = try String(contentsOf: try #require(txtRes.outputURLs.first), encoding: .utf8)
        #expect(extractedText.contains("Sumbul Offline PDF Page 1"))

        let splitRes = await FileConverterEngine.execute(
            urls: [pdf1],
            slice: WheelSliceItem(id: "pdf-split", title: "SPLIT", action: .pdfSplitPages),
            mode: .tools
        )
        #expect(splitRes.isSuccess)
        let splitFolder = try #require(splitRes.outputURLs.first)
        let splitFiles = try FileManager.default.contentsOfDirectory(at: splitFolder, includingPropertiesForKeys: nil)
        #expect(splitFiles.count == 2)

        let mergeRes = await FileConverterEngine.execute(
            urls: splitFiles.sorted { $0.lastPathComponent < $1.lastPathComponent },
            slice: WheelSliceItem(id: "pdf-merge", title: "MERGE PDF", action: .pdfMerge),
            mode: .tools
        )
        #expect(mergeRes.isSuccess)
        let mergedURL = try #require(mergeRes.outputURLs.first)
        let mergedDoc = try #require(PDFDocument(url: mergedURL))
        #expect(mergedDoc.pageCount == 2)

        let mdURL = dir.appendingPathComponent("notes.md")
        try "# Sumbul\n\nDrag a **file** to convert:\n\n- Fast\n- Offline\n".write(to: mdURL, atomically: true, encoding: .utf8)

        let mdHTML = await FileConverterEngine.execute(
            urls: [mdURL],
            slice: WheelSliceItem(id: "doc-html", title: "HTML", action: .convertDocument(.html)),
            mode: .convert
        )
        #expect(mdHTML.isSuccess)
        let htmlString = try String(contentsOf: try #require(mdHTML.outputURLs.first), encoding: .utf8)
        #expect(htmlString.contains("<h1>Sumbul</h1>"))
        #expect(htmlString.contains("<strong>file</strong>"))

        let mdPDF = await FileConverterEngine.execute(
            urls: [mdURL],
            slice: WheelSliceItem(id: "doc-pdf", title: "PDF", action: .convertDocument(.pdf)),
            mode: .convert
        )
        #expect(mdPDF.isSuccess)
        #expect((PDFDocument(url: try #require(mdPDF.outputURLs.first))?.pageCount ?? 0) >= 1)

        let csvURL = dir.appendingPathComponent("items.csv")
        try "name,kind\nSumbul,Notch\nShelf,Tray\n".write(to: csvURL, atomically: true, encoding: .utf8)
        let csvToJSON = await FileConverterEngine.execute(
            urls: [csvURL],
            slice: WheelSliceItem(id: "data-json", title: "JSON", action: .convertStructuredData(.json)),
            mode: .convert
        )
        #expect(csvToJSON.isSuccess)
        let jsonURL = try #require(csvToJSON.outputURLs.first)
        let parsed = try JSONSerialization.jsonObject(with: try Data(contentsOf: jsonURL)) as? [[String: String]]
        #expect(parsed?.count == 2)
        #expect(parsed?.first?["name"] == "Sumbul")

        let zipRes = await FileConverterEngine.execute(
            urls: [mdURL],
            slice: WheelSliceItem(id: "arc-zip", title: "ZIP", action: .createArchive(.zip)),
            mode: .convert
        )
        #expect(zipRes.isSuccess)
        let zipURL = try #require(zipRes.outputURLs.first)
        let extractRes = await FileConverterEngine.execute(
            urls: [zipURL],
            slice: WheelSliceItem(id: "arc-extract", title: "EXTRACT", action: .extractArchive),
            mode: .convert
        )
        #expect(extractRes.isSuccess)
        let extractedDir = try #require(extractRes.outputURLs.first)
        #expect(FileManager.default.fileExists(atPath: extractedDir.appendingPathComponent("notes.md").path))
    }

    // MARK: - 6. Inline In-Notch Convert Session + Park to Shelf

    @MainActor
    @Test("In-Notch Convert session converts offline and parks output directly onto File Shelf")
    func inlineNotchConvertFlow() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcPNG = dir.appendingPathComponent("mockup.png")
        try writeTestPNG(to: srcPNG, width: 100, height: 80)

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)

        service.beginInlineConvert(urls: [srcPNG])
        #expect(service.isConvertPanelActive)
        #expect(service.convertSlices.count == 8)

        let webpSlice = try #require(service.convertSlices.first { $0.title == "WEBP" })
        let result = await service.performInlineConvert(
            slice: webpSlice,
            options: ConversionOptions(destination: .sameFolder, imageQuality: 0.85)
        )
        let unwrapped = try #require(result)
        #expect(unwrapped.isSuccess)
        #expect(service.latestConvertResult?.id == unwrapped.id)
        let outputURL = try #require(unwrapped.outputURLs.first)
        #expect(outputURL.pathExtension == "webp")

        // One-click "+ Shelf" parks the converted file and exits the Convert panel cleanly
        service.parkConvertedOutputsOnShelf()
        #expect(!service.isConvertPanelActive)
        #expect(service.items.count == 1)
        #expect(service.items.first?.fileName == outputURL.lastPathComponent)
    }

    // MARK: - 7. Persisted Settings Tests

    @MainActor
    @Test("FileConverterSettings persists preferences cleanly across instances")
    func settingsPersistence() throws {
        let suiteName = "com.limraymond.sumbul.converter.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = FileConverterSettings(defaults: defaults)
        #expect(settings.outputDestination == .sameFolder)
        #expect(settings.hapticsAndSoundEnabled == true)

        settings.outputDestination = .desktop
        settings.imageQuality = 0.76
        settings.revealInFinderAfterConvert = true
        settings.hapticsAndSoundEnabled = false

        let reloaded = FileConverterSettings(defaults: defaults)
        #expect(reloaded.outputDestination == .desktop)
        #expect(abs(reloaded.imageQuality - 0.76) < 0.001)
        #expect(reloaded.revealInFinderAfterConvert == true)
        #expect(reloaded.hapticsAndSoundEnabled == false)
    }

    // MARK: - 8. Visual Snapshot Rendering (@2x)

    @MainActor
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

    @MainActor
    @Test("Native In-Notch Ember Glass Convert Panel renders cleanly across Convert, Tools, and Result states")
    func renderNotchConvertPanelSnapshots() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcPNG = dir.appendingPathComponent("hero-banner.png")
        try writeTestPNG(to: srcPNG, width: 140, height: 140)
        let sampleCG = try makeTestCGImage(width: 80, height: 80)
        let sampleThumb = NSImage(cgImage: sampleCG, size: NSSize(width: 80, height: 80))

        let store = FileShelfStore(fileURL: dir.appendingPathComponent("shelf.json"))
        let service = FileShelfService(store: store)

        let device = DeviceNotchManager.shared
        let tabSize = CGSize(width: device.expandedSize.width - 28, height: device.expandedSize.height - 76)
        let bg = Color(red: 0.10, green: 0.10, blue: 0.11)

        // 1. Convert Mode (4x2 Ember Glass format grid)
        service.beginInlineConvert(urls: [srcPNG])
        service.convertPreviewThumbnail = sampleThumb
        service.convertMode = .convert
        let gridImg = try renderSnapshot(
            NotchConvertPanelView(shelf: service).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "notch-convert-grid"
        )
        #expect(gridImg.size.width > 0)

        // 2. Tools Mode (4x2 Ember Glass tools grid)
        service.convertMode = .tools
        let toolsImg = try renderSnapshot(
            NotchConvertPanelView(shelf: service).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "notch-convert-tools"
        )
        #expect(toolsImg.size.width > 0)

        // 3. Inline Result Card
        service.convertMode = .convert
        service.latestConvertResult = ConversionJobResult(
            sourceURLs: [srcPNG],
            outputURLs: [dir.appendingPathComponent("hero-banner.webp")],
            sliceTitle: "WEBP",
            mode: .convert,
            totalInputBytes: 2_250_000,
            totalOutputBytes: 618_000,
            durationSeconds: 0.24,
            summaryMessage: "Saved hero-banner.webp"
        )
        let resultImg = try renderSnapshot(
            NotchConvertPanelView(shelf: service).padding(8).background(bg),
            size: CGSize(width: tabSize.width + 16, height: tabSize.height + 16),
            name: "notch-convert-result"
        )
        #expect(resultImg.size.width > 0)
    }
}
