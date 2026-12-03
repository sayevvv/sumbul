import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Pure-native, 100% offline macOS conversion, transformation, and quick-action engine.
public enum FileConverterEngine {
    public enum ConverterError: LocalizedError {
        case emptyInput
        case unsupportedFile(String)
        case imageReadFailed(String)
        case imageWriteFailed(String)
        case pdfReadFailed(String)
        case processFailed(tool: String, exitCode: Int32, detail: String)
        case exportFailed(String)
        case dataTransformFailed(String)
        case actionUnavailable(String)

        public var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "No files were provided."
            case .unsupportedFile(let detail):
                return "Unsupported file: \(detail)"
            case .imageReadFailed(let name):
                return "Could not decode image “\(name)”."
            case .imageWriteFailed(let fmt):
                return "Could not encode image as \(fmt)."
            case .pdfReadFailed(let name):
                return "Could not open PDF “\(name)”."
            case .processFailed(let tool, let code, let detail):
                return detail.isEmpty ? "\(tool) failed (exit \(code))." : "\(tool): \(detail)"
            case .exportFailed(let detail):
                return detail
            case .dataTransformFailed(let detail):
                return detail
            case .actionUnavailable(let detail):
                return detail
            }
        }
    }

    // MARK: - Extension Tables

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "avif",
        "tiff", "tif", "bmp", "gif", "ico", "icns", "psd", "jp2", "tga"
    ]

    private static let documentExtensions: Set<String> = [
        "docx", "doc", "rtf", "rtfd", "odt", "html", "htm",
        "txt", "md", "markdown", "webarchive", "log"
    ]

    private static let structuredDataExtensions: Set<String> = [
        "json", "csv", "tsv", "plist"
    ]

    private static let audioExtensions: Set<String> = [
        "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf", "ogg", "opus", "alac", "m4r"
    ]

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "mts", "m2ts", "3gp"
    ]

    private static let archiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "xz", "tbz2"
    ]

    // MARK: - Classification & Radial Slice Resolution

    public static func categorize(url: URL) -> SourceFileCategory {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            if url.pathExtension.lowercased() == "rtfd" {
                return .document
            }
            return .folder
        }
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if structuredDataExtensions.contains(ext) { return .structuredData }
        if documentExtensions.contains(ext) { return .document }
        if audioExtensions.contains(ext) { return .audio }
        if videoExtensions.contains(ext) { return .video }
        if archiveExtensions.contains(ext) { return .archive }
        return .other
    }

    public static func primaryCategory(for urls: [URL]) -> SourceFileCategory {
        guard let first = urls.first else { return .other }
        let firstCat = categorize(url: first)
        if urls.count == 1 { return firstCat }
        let allSame = urls.allSatisfy { categorize(url: $0) == firstCat }
        return allSame ? firstCat : .other
    }

    /// Returns the ordered radial slices (clockwise from 12 o'clock) for the dragged file(s) and wheel mode.
    public static func slices(for urls: [URL], mode: WheelMode) -> [WheelSliceItem] {
        switch mode {
        case .convert:
            return convertSlices(for: urls)
        case .tools:
            return toolSlices(for: urls)
        case .actions:
            return actionSlices(for: urls)
        }
    }

    private static func convertSlices(for urls: [URL]) -> [WheelSliceItem] {
        let category = primaryCategory(for: urls)
        let sourceExt = normalizedSourceExtension(for: urls)

        switch category {
        case .image:
            // Default 8-target layout for PNG: JPG, WEBP, HEIC, TIFF, AVIF, BMP, PDF, DOCX
            var preferred: [ImageOutputFormat] = [.jpg, .webp, .heic, .tiff, .avif, .bmp, .pdf, .docx]
            if let sourceExt {
                let isSourcePNG = sourceExt == "png"
                if !isSourcePNG {
                    // Replace the source format slot with PNG so users can always convert back to PNG
                    if let idx = preferred.firstIndex(where: { matchesExtension($0, sourceExt) }) {
                        preferred[idx] = .png
                    } else {
                        preferred[0] = .png
                    }
                }
            }
            return preferred.map { fmt in
                WheelSliceItem(
                    id: "img-\(fmt.rawValue)",
                    title: fmt.label,
                    action: .convertImage(fmt)
                )
            }

        case .pdf:
            let targets: [PDFOutputFormat] = [.png, .jpg, .heic, .webp, .tiff, .txt, .rtf, .html]
            return targets.map { fmt in
                WheelSliceItem(
                    id: "pdf-\(fmt.rawValue)",
                    title: fmt.label,
                    action: .convertPDF(fmt)
                )
            }

        case .document:
            let allDocs: [DocumentOutputFormat] = [.pdf, .docx, .rtf, .html, .txt, .odt, .doc]
            var items: [WheelSliceItem] = allDocs
                .filter { $0.fileExtension != sourceExt && !(sourceExt == "htm" && $0 == .html) }
                .prefix(7)
                .map { fmt in
                    WheelSliceItem(
                        id: "doc-\(fmt.rawValue)",
                        title: fmt.label,
                        action: .convertDocument(fmt)
                    )
                }
            items.append(WheelSliceItem(id: "doc-zip", title: "ZIP", action: .createArchive(.zip)))
            return items

        case .structuredData:
            let allData: [StructuredDataFormat] = [.json, .csv, .plist, .html, .txt, .pdf]
            var items: [WheelSliceItem] = allData
                .filter { $0.fileExtension != sourceExt }
                .map { fmt in
                    WheelSliceItem(
                        id: "data-\(fmt.rawValue)",
                        title: fmt.label,
                        action: .convertStructuredData(fmt)
                    )
                }
            items.append(WheelSliceItem(id: "data-zip", title: "ZIP", action: .createArchive(.zip)))
            return Array(items.prefix(8))

        case .audio:
            var formats: [AudioOutputFormat] = [.m4a, .wav, .flac, .aiff, .alac, .aac, .caf]
            if findExecutable("ffmpeg") != nil {
                formats.insert(.mp3, at: 0)
            }
            var items: [WheelSliceItem] = formats
                .filter { $0.fileExtension != sourceExt && !($0 == .alac && sourceExt == "alac") }
                .prefix(7)
                .map { fmt in
                    WheelSliceItem(
                        id: "aud-\(fmt.rawValue)",
                        title: fmt.label,
                        action: .convertAudio(fmt)
                    )
                }
            if items.count < 8 {
                items.append(WheelSliceItem(id: "aud-zip", title: "ZIP", action: .createArchive(.zip)))
            }
            return items

        case .video:
            let formats: [VideoOutputFormat] = [.mp4, .mov, .hevc, .gif, .m4a, .wav, .png, .m4v]
            let filtered = formats.filter { $0.rawValue != sourceExt }
            return Array(filtered.prefix(8)).map { fmt in
                WheelSliceItem(
                    id: "vid-\(fmt.rawValue)",
                    title: fmt.label,
                    action: .convertVideo(fmt)
                )
            }

        case .archive:
            return [
                WheelSliceItem(id: "arc-extract", title: "EXTRACT", symbolName: "archivebox.fill", action: .extractArchive),
                WheelSliceItem(id: "arc-zip", title: "ZIP", action: .createArchive(.zip)),
                WheelSliceItem(id: "arc-tgz", title: "TAR.GZ", action: .createArchive(.tarGz)),
                WheelSliceItem(id: "arc-tar", title: "TAR", action: .createArchive(.tar)),
                WheelSliceItem(id: "arc-sha", title: "SHA256", action: .checksumSHA256),
                WheelSliceItem(id: "arc-b64", title: "BASE64", action: .encodeBase64File)
            ]

        case .folder, .other:
            return [
                WheelSliceItem(id: "oth-zip", title: "ZIP", action: .createArchive(.zip)),
                WheelSliceItem(id: "oth-tgz", title: "TAR.GZ", action: .createArchive(.tarGz)),
                WheelSliceItem(id: "oth-tar", title: "TAR", action: .createArchive(.tar)),
                WheelSliceItem(id: "oth-sha", title: "SHA256", action: .checksumSHA256),
                WheelSliceItem(id: "oth-b64", title: "BASE64", action: .encodeBase64File),
                WheelSliceItem(id: "oth-dup", title: "DUPLICATE", action: .duplicateFile)
            ]
        }
    }

    private static func toolSlices(for urls: [URL]) -> [WheelSliceItem] {
        let category = primaryCategory(for: urls)
        switch category {
        case .image:
            return [
                WheelSliceItem(id: "tool-compress", title: "COMPRESS", symbolName: "arrow.down.right.and.arrow.up.left", action: .imageCompress),
                WheelSliceItem(id: "tool-50", title: "50% SIZE", symbolName: "aspectratio", action: .imageResizeHalf),
                WheelSliceItem(id: "tool-square", title: "SQUARE", symbolName: "crop", action: .imageSquareCrop),
                WheelSliceItem(id: "tool-exif", title: "STRIP EXIF", symbolName: "eye.slash", action: .imageStripMetadata),
                WheelSliceItem(id: "tool-rot", title: "ROTATE 90°", symbolName: "rotate.right", action: .imageRotate90),
                WheelSliceItem(id: "tool-bw", title: "B&W", symbolName: "circle.lefthalf.filled", action: .imageGrayscale),
                WheelSliceItem(id: "tool-icns", title: "ICON", symbolName: "app.dashed", action: .imageIconICNS),
                WheelSliceItem(id: "tool-zip", title: "ZIP", symbolName: "doc.zipper", action: .createArchive(.zip))
            ]

        case .pdf:
            var items: [WheelSliceItem] = [
                WheelSliceItem(id: "tool-pdf-split", title: "SPLIT", symbolName: "square.split.2x1", action: .pdfSplitPages),
                WheelSliceItem(id: "tool-pdf-compress", title: "COMPRESS", symbolName: "arrow.down.right.and.arrow.up.left", action: .pdfCompress),
                WheelSliceItem(id: "tool-pdf-txt", title: "EXTRACT TXT", symbolName: "doc.plaintext", action: .convertPDF(.txt)),
                WheelSliceItem(id: "tool-pdf-png", title: "TO PNG", symbolName: "photo.stack", action: .convertPDF(.png)),
                WheelSliceItem(id: "tool-pdf-zip", title: "ZIP", symbolName: "doc.zipper", action: .createArchive(.zip)),
                WheelSliceItem(id: "tool-pdf-sha", title: "SHA256", symbolName: "number", action: .checksumSHA256)
            ]
            if urls.count > 1 {
                items.insert(
                    WheelSliceItem(id: "tool-pdf-merge", title: "MERGE PDF", symbolName: "doc.on.doc.fill", action: .pdfMerge),
                    at: 0
                )
            }
            return Array(items.prefix(8))

        case .video:
            return [
                WheelSliceItem(id: "tool-v720", title: "720P", symbolName: "tv", action: .videoResize720p),
                WheelSliceItem(id: "tool-v1080", title: "1080P", symbolName: "display", action: .videoResize1080p),
                WheelSliceItem(id: "tool-vhevc", title: "HEVC", symbolName: "sparkles.tv", action: .convertVideo(.hevc)),
                WheelSliceItem(id: "tool-vmute", title: "MUTE", symbolName: "speaker.slash", action: .videoMuteAudio),
                WheelSliceItem(id: "tool-vaudio", title: "AUDIO", symbolName: "waveform", action: .convertVideo(.m4a)),
                WheelSliceItem(id: "tool-vgif", title: "TO GIF", symbolName: "photo.on.rectangle", action: .convertVideo(.gif)),
                WheelSliceItem(id: "tool-vposter", title: "POSTER", symbolName: "camera", action: .convertVideo(.png)),
                WheelSliceItem(id: "tool-vzip", title: "ZIP", symbolName: "doc.zipper", action: .createArchive(.zip))
            ]

        default:
            return [
                WheelSliceItem(id: "tool-zip", title: "ZIP", symbolName: "doc.zipper", action: .createArchive(.zip)),
                WheelSliceItem(id: "tool-tgz", title: "TAR.GZ", symbolName: "archivebox", action: .createArchive(.tarGz)),
                WheelSliceItem(id: "tool-dup", title: "DUPLICATE", symbolName: "plus.square.on.square", action: .duplicateFile),
                WheelSliceItem(id: "tool-sha", title: "SHA256", symbolName: "number", action: .checksumSHA256),
                WheelSliceItem(id: "tool-b64", title: "BASE64", symbolName: "text.alignleft", action: .encodeBase64File),
                WheelSliceItem(id: "tool-reveal", title: "REVEAL", symbolName: "folder", action: .revealInFinder)
            ]
        }
    }

    private static func actionSlices(for urls: [URL]) -> [WheelSliceItem] {
        [
            WheelSliceItem(id: "act-airdrop", title: "AIRDROP", symbolName: "airplayaudio", action: .airDrop),
            WheelSliceItem(id: "act-copypath", title: "COPY PATH", symbolName: "link", action: .copyPath),
            WheelSliceItem(id: "act-copyfile", title: "COPY FILE", symbolName: "doc.on.clipboard", action: .copyFile),
            WheelSliceItem(id: "act-terminal", title: "TERMINAL", symbolName: "terminal", action: .openInTerminal),
            WheelSliceItem(id: "act-zip", title: "ZIP", symbolName: "doc.zipper", action: .createArchive(.zip)),
            WheelSliceItem(id: "act-ql", title: "PREVIEW", symbolName: "eye", action: .quickLook),
            WheelSliceItem(id: "act-reveal", title: "REVEAL", symbolName: "folder", action: .revealInFinder),
            WheelSliceItem(id: "act-b64", title: "BASE64", symbolName: "curlybraces", action: .copyBase64)
        ]
    }

    private static func normalizedSourceExtension(for urls: [URL]) -> String? {
        let exts = Set(urls.map { $0.pathExtension.lowercased() })
        guard exts.count == 1, let only = exts.first, !only.isEmpty else { return nil }
        switch only {
        case "jpeg": return "jpg"
        case "tif": return "tiff"
        case "heif": return "heic"
        case "aif": return "aiff"
        case "markdown": return "md"
        default: return only
        }
    }

    private static func matchesExtension(_ format: ImageOutputFormat, _ normalizedExt: String) -> Bool {
        format.fileExtension == normalizedExt
    }

    // MARK: - Collision-Safe Output Naming

    public static func uniqueOutputURL(
        for sourceURL: URL,
        newExtension: String?,
        suffix: String? = nil,
        destination: ConverterOutputDestination
    ) -> URL {
        let dir = destination.resolveDirectory(for: sourceURL)
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = newExtension ?? sourceURL.pathExtension
        let stem = suffix.map { "\(baseName)\($0)" } ?? baseName

        let fm = FileManager.default
        func makeURL(counter: Int?) -> URL {
            let indexedStem = counter.map { "\(stem) \($0)" } ?? stem
            if ext.isEmpty {
                return dir.appendingPathComponent(indexedStem)
            }
            return dir.appendingPathComponent("\(indexedStem).\(ext)")
        }

        let firstCandidate = makeURL(counter: nil)
        if !fm.fileExists(atPath: firstCandidate.path) {
            return firstCandidate
        }

        var n = 2
        while n < 10_000 {
            let candidate = makeURL(counter: n)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
        return makeURL(counter: Int(Date().timeIntervalSince1970))
    }

    public static func uniqueDirectoryURL(
        in directory: URL,
        baseName: String
    ) -> URL {
        let fm = FileManager.default
        let first = directory.appendingPathComponent(baseName, isDirectory: true)
        if !fm.fileExists(atPath: first.path) {
            return first
        }
        var n = 2
        while n < 10_000 {
            let candidate = directory.appendingPathComponent("\(baseName) \(n)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            n += 1
        }
        return directory.appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(6))", isDirectory: true)
    }

    // MARK: - Main Execution Entry Point

    public static func execute(
        urls: [URL],
        slice: WheelSliceItem,
        mode: WheelMode,
        options: ConversionOptions = ConversionOptions()
    ) async -> ConversionJobResult {
        let start = ProcessInfo.processInfo.systemUptime
        guard !urls.isEmpty else {
            return ConversionJobResult(
                sourceURLs: [],
                outputURLs: [],
                sliceTitle: slice.title,
                mode: mode,
                totalInputBytes: 0,
                totalOutputBytes: 0,
                durationSeconds: 0,
                summaryMessage: "No files to process",
                errorMessage: ConverterError.emptyInput.localizedDescription
            )
        }

        let inputBytes = FileByteFormatter.totalSize(of: urls)

        // Handle UI / clipboard / system actions on MainActor
        if isSystemUIAction(slice.action) {
            do {
                let message = try await performSystemAction(slice.action, urls: urls)
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                return ConversionJobResult(
                    sourceURLs: urls,
                    outputURLs: [],
                    sliceTitle: slice.title,
                    mode: mode,
                    totalInputBytes: inputBytes,
                    totalOutputBytes: 0,
                    durationSeconds: elapsed,
                    summaryMessage: message
                )
            } catch {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                return ConversionJobResult(
                    sourceURLs: urls,
                    outputURLs: [],
                    sliceTitle: slice.title,
                    mode: mode,
                    totalInputBytes: inputBytes,
                    totalOutputBytes: 0,
                    durationSeconds: elapsed,
                    summaryMessage: "\(slice.title) failed",
                    errorMessage: error.localizedDescription
                )
            }
        }

        // Heavy file I/O and encoding run off MainActor
        do {
            let outputs = try await performFileOperation(
                action: slice.action,
                urls: urls,
                options: options
            )
            let outputBytes = FileByteFormatter.totalSize(of: outputs)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let summary: String
            if outputs.count == 1, let only = outputs.first {
                summary = "Saved \(only.lastPathComponent)"
            } else {
                summary = "Saved \(outputs.count) items → \(slice.title)"
            }
            return ConversionJobResult(
                sourceURLs: urls,
                outputURLs: outputs,
                sliceTitle: slice.title,
                mode: mode,
                totalInputBytes: inputBytes,
                totalOutputBytes: outputBytes,
                durationSeconds: elapsed,
                summaryMessage: summary
            )
        } catch {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            return ConversionJobResult(
                sourceURLs: urls,
                outputURLs: [],
                sliceTitle: slice.title,
                mode: mode,
                totalInputBytes: inputBytes,
                totalOutputBytes: 0,
                durationSeconds: elapsed,
                summaryMessage: "\(slice.title) failed",
                errorMessage: error.localizedDescription
            )
        }
    }

    private static func isSystemUIAction(_ action: FileConversionAction) -> Bool {
        switch action {
        case .airDrop, .copyPath, .copyFile, .openInTerminal, .quickLook, .revealInFinder, .copyBase64:
            return true
        default:
            return false
        }
    }

    @MainActor
    private static func performSystemAction(_ action: FileConversionAction, urls: [URL]) throws -> String {
        switch action {
        case .airDrop:
            guard let service = NSSharingService(named: .sendViaAirDrop) else {
                throw ConverterError.actionUnavailable("AirDrop is unavailable on this Mac.")
            }
            service.perform(withItems: urls)
            return urls.count == 1 ? "Opened AirDrop for \(urls[0].lastPathComponent)" : "Opened AirDrop for \(urls.count) items"

        case .copyPath:
            let paths = urls.map(\.path).joined(separator: "\n")
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(paths, forType: .string)
            return urls.count == 1 ? "Copied file path" : "Copied \(urls.count) file paths"

        case .copyFile:
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects(urls as [NSURL])
            return urls.count == 1 ? "Copied file to clipboard" : "Copied \(urls.count) files to clipboard"

        case .openInTerminal:
            guard let first = urls.first else { throw ConverterError.emptyInput }
            var isDir: ObjCBool = false
            let targetDir: URL
            if FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
                targetDir = first
            } else {
                targetDir = first.deletingLastPathComponent()
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            proc.arguments = ["-a", "Terminal", targetDir.path]
            try proc.run()
            return "Opened Terminal in \(targetDir.lastPathComponent)"

        case .quickLook:
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
            proc.arguments = ["-p"] + urls.map(\.path)
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            return "Opened Quick Look"

        case .revealInFinder:
            NSWorkspace.shared.activateFileViewerSelecting(urls)
            return "Revealed in Finder"

        case .copyBase64:
            guard let first = urls.first else { throw ConverterError.emptyInput }
            let size = FileByteFormatter.fileSize(at: first)
            guard size <= 10 * 1024 * 1024 else {
                throw ConverterError.actionUnavailable("File exceeds 10 MB clipboard Base64 limit.")
            }
            let data = try Data(contentsOf: first)
            let uti = UTType(filenameExtension: first.pathExtension)
            let mime = uti?.preferredMIMEType ?? "application/octet-stream"
            let payload = "data:\(mime);base64,\(data.base64EncodedString())"
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(payload, forType: .string)
            return "Copied Base64 data URI"

        default:
            throw ConverterError.actionUnavailable("Action not supported.")
        }
    }

    // MARK: - File Operations Router

    private static func performFileOperation(
        action: FileConversionAction,
        urls: [URL],
        options: ConversionOptions
    ) async throws -> [URL] {
        // Multi-file aggregate operations
        switch action {
        case .createArchive(let format) where urls.count > 1:
            let archiveURL = try await Task.detached(priority: .userInitiated) {
                try createArchive(urls: urls, format: format, destination: options.destination)
            }.value
            return [archiveURL]

        case .pdfMerge:
            let mergedURL = try await Task.detached(priority: .userInitiated) {
                try mergePDFs(urls: urls, destination: options.destination)
            }.value
            return [mergedURL]

        default:
            break
        }

        // Per-file operations (video uses async AVFoundation; others run in detached worker tasks)
        var results: [URL] = []
        for url in urls {
            let produced = try await processSingleFile(url: url, action: action, options: options)
            results.append(contentsOf: produced)
        }
        return results
    }

    private static func processSingleFile(
        url: URL,
        action: FileConversionAction,
        options: ConversionOptions
    ) async throws -> [URL] {
        switch action {
        // Video async operations
        case .convertVideo(let fmt):
            return [try await convertVideo(url: url, to: fmt, options: options)]
        case .videoResize720p:
            return [try await exportVideoPreset(url: url, preset: AVAssetExportPreset1280x720, suffix: "-720p", fileType: .mp4, ext: "mp4", options: options)]
        case .videoResize1080p:
            return [try await exportVideoPreset(url: url, preset: AVAssetExportPreset1920x1080, suffix: "-1080p", fileType: .mp4, ext: "mp4", options: options)]
        case .videoMuteAudio:
            return [try await muteVideo(url: url, options: options)]

        default:
            return try await Task.detached(priority: .userInitiated) {
                try performSynchronousFileOperation(url: url, action: action, options: options)
            }.value
        }
    }

    private static func performSynchronousFileOperation(
        url: URL,
        action: FileConversionAction,
        options: ConversionOptions
    ) throws -> [URL] {
        switch action {
        case .convertImage(let fmt):
            return [try convertImage(url: url, to: fmt, options: options)]

        case .imageCompress:
            return [try compressImage(url: url, options: options)]
        case .imageResizeHalf:
            return [try transformImage(url: url, suffix: "-50pct", options: options) { cgImage in
                resizeImage(cgImage, scale: 0.5)
            }]
        case .imageSquareCrop:
            return [try transformImage(url: url, suffix: "-square", options: options) { cgImage in
                squareCropImage(cgImage)
            }]
        case .imageStripMetadata:
            return [try stripImageMetadata(url: url, options: options)]
        case .imageRotate90:
            return [try transformImage(url: url, suffix: "-rotated", options: options) { cgImage in
                rotateImage90CW(cgImage)
            }]
        case .imageGrayscale:
            return [try transformImage(url: url, suffix: "-bw", options: options) { cgImage in
                grayscaleImage(cgImage)
            }]
        case .imageIconICNS:
            return [try exportImageIcon(url: url, options: options)]

        case .convertPDF(let fmt):
            return try convertPDF(url: url, to: fmt, options: options)
        case .pdfSplitPages:
            return [try splitPDF(url: url, destination: options.destination)]
        case .pdfCompress:
            return [try compressPDF(url: url, destination: options.destination)]

        case .convertDocument(let fmt):
            return [try convertDocument(url: url, to: fmt, destination: options.destination)]

        case .convertStructuredData(let fmt):
            return [try convertStructuredData(url: url, to: fmt, destination: options.destination)]

        case .convertAudio(let fmt):
            return [try convertAudio(url: url, to: fmt, destination: options.destination)]

        case .extractArchive:
            return [try extractArchive(url: url, destination: options.destination)]
        case .createArchive(let fmt):
            return [try createArchive(urls: [url], format: fmt, destination: options.destination)]

        case .encodeBase64File:
            return [try writeBase64File(url: url, destination: options.destination)]
        case .checksumSHA256:
            return [try writeSHA256File(url: url, destination: options.destination)]
        case .duplicateFile:
            return [try duplicateFile(url: url, destination: options.destination)]

        default:
            throw ConverterError.unsupportedFile(url.lastPathComponent)
        }
    }

    // MARK: - Image Loading & Encoding

    public static func loadOrientedCGImage(from url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ConverterError.imageReadFailed(url.lastPathComponent)
        }
        guard let rawImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConverterError.imageReadFailed(url.lastPathComponent)
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientationRaw = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1
        guard orientationRaw != 1 else {
            return rawImage
        }

        let ci = CIImage(cgImage: rawImage).oriented(forExifOrientation: Int32(orientationRaw))
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        if let oriented = ciContext.createCGImage(ci, from: ci.extent) {
            return oriented
        }
        return rawImage
    }

    private static func convertImage(
        url: URL,
        to format: ImageOutputFormat,
        options: ConversionOptions
    ) throws -> URL {
        let image = try loadOrientedCGImage(from: url)
        let outputURL = uniqueOutputURL(
            for: url,
            newExtension: format.fileExtension,
            destination: options.destination
        )
        try writeCGImage(image, to: outputURL, format: format, quality: options.imageQuality, title: url.deletingPathExtension().lastPathComponent)
        return outputURL
    }

    private static func writeCGImage(
        _ image: CGImage,
        to outputURL: URL,
        format: ImageOutputFormat,
        quality: Double,
        title: String = "Image"
    ) throws {
        switch format {
        case .webp:
            try WebPEncoder.write(image: image, to: outputURL, quality: quality)
            return

        case .docx:
            try DocxImageExporter.write(images: [image], title: title, to: outputURL)
            return

        case .pdf:
            try writeImagesAsPDF(images: [image], to: outputURL)
            return

        case .ico:
            // ICO works best at <= 256×256
            let prepared = image.width > 256 || image.height > 256
                ? fitImage(image, maxDimension: 256)
                : image
            try writeViaImageIO(prepared, to: outputURL, uti: "com.microsoft.ico", quality: quality, flattenAlpha: false)
            return

        default:
            guard let uti = format.utiIdentifier else {
                throw ConverterError.imageWriteFailed(format.label)
            }
            try writeViaImageIO(
                image,
                to: outputURL,
                uti: uti,
                quality: quality,
                flattenAlpha: !format.supportsTransparency
            )
        }
    }

    private static func writeViaImageIO(
        _ image: CGImage,
        to outputURL: URL,
        uti: String,
        quality: Double,
        flattenAlpha: Bool
    ) throws {
        let finalImage = flattenAlpha ? flattenOntoWhite(image) : image
        guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, uti as CFString, 1, nil) else {
            throw ConverterError.imageWriteFailed(uti)
        }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.2, min(1.0, quality))
        ]
        CGImageDestinationAddImage(dest, finalImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ConverterError.imageWriteFailed(uti)
        }
    }

    private static func flattenOntoWhite(_ image: CGImage) -> CGImage {
        let alpha = image.alphaInfo
        if alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast {
            return image
        }
        let w = image.width
        let h = image.height
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return image
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    private static func writeImagesAsPDF(images: [CGImage], to outputURL: URL) throws {
        guard let consumer = CGDataConsumer(url: outputURL as CFURL) else {
            throw ConverterError.imageWriteFailed("PDF")
        }
        var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else {
            throw ConverterError.imageWriteFailed("PDF")
        }
        for img in images {
            // Render cleanly at 72 pt/in (or capped proportionally if massive) so Preview displays crisp native aspect ratio
            let w = CGFloat(img.width)
            let h = CGFloat(img.height)
            let scale = min(1.0, 1440.0 / max(1.0, max(w, h)))
            var pageBox = CGRect(x: 0, y: 0, width: max(1, w * scale), height: max(1, h * scale))
            pdfCtx.beginPage(mediaBox: &pageBox)
            pdfCtx.draw(img, in: pageBox)
            pdfCtx.endPage()
        }
        pdfCtx.closePDF()
    }

    // MARK: - Image Tools

    private static func sourceImageFormat(for url: URL) -> ImageOutputFormat {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return .jpg
        case "webp": return .webp
        case "heic", "heif": return .heic
        case "tiff", "tif": return .tiff
        case "avif": return .avif
        case "bmp": return .bmp
        case "gif": return .gif
        default: return .png
        }
    }

    private static func compressImage(url: URL, options: ConversionOptions) throws -> URL {
        let img = try loadOrientedCGImage(from: url)
        let ext = url.pathExtension.lowercased()
        // For PNG / lossless formats, save a compressed JPEG (or HEIC if alpha isn't needed) unless transparent
        let hasAlpha = img.alphaInfo != .none && img.alphaInfo != .noneSkipFirst && img.alphaInfo != .noneSkipLast
        let targetFormat: ImageOutputFormat
        let quality: Double
        if ext == "png" && !hasAlpha {
            targetFormat = .jpg
            quality = 0.72
        } else if ext == "png" {
            targetFormat = .heic
            quality = 0.72
        } else {
            targetFormat = sourceImageFormat(for: url)
            quality = 0.68
        }
        let outputURL = uniqueOutputURL(
            for: url,
            newExtension: targetFormat.fileExtension,
            suffix: "-compressed",
            destination: options.destination
        )
        try writeCGImage(img, to: outputURL, format: targetFormat, quality: quality)
        return outputURL
    }

    private static func stripImageMetadata(url: URL, options: ConversionOptions) throws -> URL {
        // Re-encoding fresh CGImage without copying source properties removes EXIF/GPS/camera metadata cleanly
        let img = try loadOrientedCGImage(from: url)
        let fmt = sourceImageFormat(for: url)
        let outputURL = uniqueOutputURL(
            for: url,
            newExtension: fmt.fileExtension,
            suffix: "-clean",
            destination: options.destination
        )
        try writeCGImage(img, to: outputURL, format: fmt, quality: options.imageQuality)
        return outputURL
    }

    private static func transformImage(
        url: URL,
        suffix: String,
        options: ConversionOptions,
        transform: (CGImage) throws -> CGImage
    ) throws -> URL {
        let img = try loadOrientedCGImage(from: url)
        let transformed = try transform(img)
        let fmt = sourceImageFormat(for: url)
        let outputURL = uniqueOutputURL(
            for: url,
            newExtension: fmt.fileExtension,
            suffix: suffix,
            destination: options.destination
        )
        try writeCGImage(transformed, to: outputURL, format: fmt, quality: options.imageQuality)
        return outputURL
    }

    private static func resizeImage(_ image: CGImage, scale: CGFloat) -> CGImage {
        let newW = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let newH = max(1, Int((CGFloat(image.height) * scale).rounded()))
        return redrawImage(image, width: newW, height: newH)
    }

    private static func fitImage(_ image: CGImage, maxDimension: Int) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxDimension else { return image }
        let scale = CGFloat(maxDimension) / CGFloat(longest)
        return resizeImage(image, scale: scale)
    }

    private static func redrawImage(_ image: CGImage, width: Int, height: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? image
    }

    private static func squareCropImage(_ image: CGImage) -> CGImage {
        let side = min(image.width, image.height)
        let x = (image.width - side) / 2
        let y = (image.height - side) / 2
        return image.cropping(to: CGRect(x: x, y: y, width: side, height: side)) ?? image
    }

    private static func rotateImage90CW(_ image: CGImage) -> CGImage {
        let newW = image.height
        let newH = image.width
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.translateBy(x: CGFloat(newW) / 2.0, y: CGFloat(newH) / 2.0)
        ctx.rotate(by: -.pi / 2.0)
        ctx.translateBy(x: -CGFloat(image.width) / 2.0, y: -CGFloat(image.height) / 2.0)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    private static func grayscaleImage(_ image: CGImage) -> CGImage {
        let ci = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPhotoEffectMono") else { return image }
        filter.setValue(ci, forKey: kCIInputImageKey)
        guard let out = filter.outputImage else { return image }
        let ctx = CIContext(options: nil)
        return ctx.createCGImage(out, from: ci.extent) ?? image
    }

    private static func exportImageIcon(url: URL, options: ConversionOptions) throws -> URL {
        let img = try loadOrientedCGImage(from: url)
        let square = squareCropImage(img)
        let icon512 = redrawImage(square, width: 512, height: 512)
        let outputURL = uniqueOutputURL(
            for: url,
            newExtension: "icns",
            destination: options.destination
        )
        try writeViaImageIO(icon512, to: outputURL, uti: "com.apple.icns", quality: 1.0, flattenAlpha: false)
        return outputURL
    }

    // MARK: - PDF Conversions & Tools

    private static func renderPDFPage(_ page: PDFPage, scale: CGFloat = 2.0) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let width = max(1, Int((bounds.width * scale).rounded()))
        let height = max(1, Int((bounds.height * scale).rounded()))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private static func convertPDF(
        url: URL,
        to format: PDFOutputFormat,
        options: ConversionOptions
    ) throws -> [URL] {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw ConverterError.pdfReadFailed(url.lastPathComponent)
        }

        switch format {
        case .txt:
            let text = doc.string ?? ""
            let out = uniqueOutputURL(for: url, newExtension: "txt", destination: options.destination)
            try text.write(to: out, atomically: true, encoding: .utf8)
            return [out]

        case .rtf:
            let combined = NSMutableAttributedString()
            for idx in 0..<doc.pageCount {
                if let pageAttr = doc.page(at: idx)?.attributedString {
                    combined.append(pageAttr)
                    if idx + 1 < doc.pageCount {
                        combined.append(NSAttributedString(string: "\n\n"))
                    }
                }
            }
            let rtfData = try combined.data(
                from: NSRange(location: 0, length: combined.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
            )
            let out = uniqueOutputURL(for: url, newExtension: "rtf", destination: options.destination)
            try rtfData.write(to: out, options: .atomic)
            return [out]

        case .html:
            let rawText = doc.string ?? ""
            let title = htmlEscape(url.deletingPathExtension().lastPathComponent)
            let body = rawText
                .components(separatedBy: "\n\n")
                .map { "<p>\(htmlEscape($0).replacingOccurrences(of: "\n", with: "<br/>"))</p>" }
                .joined(separator: "\n")
            let html = """
            <!DOCTYPE html>
            <html lang="en">
            <head><meta charset="utf-8"><title>\(title)</title>
            <style>body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:740px;margin:40px auto;padding:0 20px;line-height:1.6;color:#1d1d1f;}</style>
            </head>
            <body>\(body)</body>
            </html>
            """
            let out = uniqueOutputURL(for: url, newExtension: "html", destination: options.destination)
            try html.write(to: out, atomically: true, encoding: .utf8)
            return [out]

        case .tiff:
            let out = uniqueOutputURL(for: url, newExtension: "tiff", destination: options.destination)
            guard let dest = CGImageDestinationCreateWithURL(out as CFURL, "public.tiff" as CFString, doc.pageCount, nil) else {
                throw ConverterError.imageWriteFailed("TIFF")
            }
            for idx in 0..<doc.pageCount {
                if let page = doc.page(at: idx), let img = renderPDFPage(page) {
                    CGImageDestinationAddImage(dest, img, nil)
                }
            }
            guard CGImageDestinationFinalize(dest) else {
                throw ConverterError.imageWriteFailed("TIFF")
            }
            return [out]

        case .png, .jpg, .heic, .webp:
            let imageFormat: ImageOutputFormat = {
                switch format {
                case .png: return .png
                case .jpg: return .jpg
                case .heic: return .heic
                case .webp: return .webp
                default: return .png
                }
            }()

            if doc.pageCount == 1, let page = doc.page(at: 0), let img = renderPDFPage(page) {
                let out = uniqueOutputURL(for: url, newExtension: imageFormat.fileExtension, destination: options.destination)
                try writeCGImage(img, to: out, format: imageFormat, quality: options.imageQuality)
                return [out]
            }

            let baseDir = options.destination.resolveDirectory(for: url)
            let stem = url.deletingPathExtension().lastPathComponent
            let folder = uniqueDirectoryURL(in: baseDir, baseName: "\(stem) (\(imageFormat.label))")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            for idx in 0..<doc.pageCount {
                if let page = doc.page(at: idx), let img = renderPDFPage(page) {
                    let pageName = String(format: "%@-page-%02d.%@", stem, idx + 1, imageFormat.fileExtension)
                    let pageURL = folder.appendingPathComponent(pageName)
                    try writeCGImage(img, to: pageURL, format: imageFormat, quality: options.imageQuality)
                }
            }
            return [folder]
        }
    }

    private static func splitPDF(url: URL, destination: ConverterOutputDestination) throws -> URL {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw ConverterError.pdfReadFailed(url.lastPathComponent)
        }
        let baseDir = destination.resolveDirectory(for: url)
        let stem = url.deletingPathExtension().lastPathComponent
        let folder = uniqueDirectoryURL(in: baseDir, baseName: "\(stem) (Split)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for idx in 0..<doc.pageCount {
            if let page = doc.page(at: idx) {
                let single = PDFDocument()
                single.insert(page, at: 0)
                let out = folder.appendingPathComponent(String(format: "%@-page-%02d.pdf", stem, idx + 1))
                single.write(to: out)
            }
        }
        return folder
    }

    private static func mergePDFs(urls: [URL], destination: ConverterOutputDestination) throws -> URL {
        guard let first = urls.first else { throw ConverterError.emptyInput }
        let merged = PDFDocument()
        var pageIndex = 0
        for url in urls {
            if let doc = PDFDocument(url: url) {
                for i in 0..<doc.pageCount {
                    if let page = doc.page(at: i) {
                        merged.insert(page, at: pageIndex)
                        pageIndex += 1
                    }
                }
            } else if let img = try? loadOrientedCGImage(from: url) {
                let nsImg = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                if let page = PDFPage(image: nsImg) {
                    merged.insert(page, at: pageIndex)
                    pageIndex += 1
                }
            }
        }
        guard pageIndex > 0 else {
            throw ConverterError.pdfReadFailed("No readable PDF pages found.")
        }
        let out = uniqueOutputURL(for: first, newExtension: "pdf", suffix: "-merged", destination: destination)
        guard merged.write(to: out) else {
            throw ConverterError.exportFailed("Failed to write merged PDF.")
        }
        return out
    }

    private static func compressPDF(url: URL, destination: ConverterOutputDestination) throws -> URL {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            throw ConverterError.pdfReadFailed(url.lastPathComponent)
        }
        let out = uniqueOutputURL(for: url, newExtension: "pdf", suffix: "-compressed", destination: destination)
        guard let consumer = CGDataConsumer(url: out as CFURL) else {
            throw ConverterError.exportFailed("Could not create compressed PDF output.")
        }
        var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdfCtx = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else {
            throw ConverterError.exportFailed("Could not create PDF context.")
        }

        for idx in 0..<doc.pageCount {
            guard let page = doc.page(at: idx),
                  let rendered = renderPDFPage(page, scale: 1.5) else { continue }
            // Re-encode page image via compact JPEG before embedding
            let jpegData = NSMutableData()
            if let imgDest = CGImageDestinationCreateWithData(jpegData, "public.jpeg" as CFString, 1, nil) {
                CGImageDestinationAddImage(imgDest, flattenOntoWhite(rendered), [kCGImageDestinationLossyCompressionQuality: 0.65] as CFDictionary)
                CGImageDestinationFinalize(imgDest)
            }
            let drawImg: CGImage
            if let src = CGImageSourceCreateWithData(jpegData, nil),
               let compressed = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                drawImg = compressed
            } else {
                drawImg = rendered
            }
            var pageBox = page.bounds(for: .mediaBox)
            if pageBox.width <= 0 || pageBox.height <= 0 {
                pageBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            }
            pdfCtx.beginPage(mediaBox: &pageBox)
            pdfCtx.draw(drawImg, in: pageBox)
            pdfCtx.endPage()
        }
        pdfCtx.closePDF()
        return out
    }

    // MARK: - Document Conversions (`textutil` + Markdown + Paginated CoreText PDF)

    private static func convertDocument(
        url: URL,
        to format: DocumentOutputFormat,
        destination: ConverterOutputDestination
    ) throws -> URL {
        let ext = url.pathExtension.lowercased()
        let out = uniqueOutputURL(for: url, newExtension: format.fileExtension, destination: destination)

        if format == .pdf {
            try exportDocumentToPDF(url: url, to: out)
            return out
        }

        // Markdown → HTML intermediate so DOCX / RTF / HTML / ODT preserve headings & formatting
        if ext == "md" || ext == "markdown" {
            let markdown = try String(contentsOf: url, encoding: .utf8)
            let html = markdownToHTML(markdown, title: url.deletingPathExtension().lastPathComponent)
            if format == .html {
                try html.write(to: out, atomically: true, encoding: .utf8)
                return out
            }
            let tempHTML = FileManager.default.temporaryDirectory
                .appendingPathComponent("sumbul-md-\(UUID().uuidString).html")
            defer { try? FileManager.default.removeItem(at: tempHTML) }
            try html.write(to: tempHTML, atomically: true, encoding: .utf8)
            try runTextUtil(input: tempHTML, format: format.fileExtension, output: out)
            return out
        }

        try runTextUtil(input: url, format: format.fileExtension, output: out)
        return out
    }

    private static func runTextUtil(input: URL, format: String, output: URL) throws {
        try runProcess(
            executable: "/usr/bin/textutil",
            arguments: ["-convert", format, "-output", output.path, input.path],
            toolName: "textutil"
        )
    }

    private static func exportDocumentToPDF(url: URL, to outputURL: URL) throws {
        let ext = url.pathExtension.lowercased()
        let attributed: NSAttributedString

        if ext == "md" || ext == "markdown" {
            let md = try String(contentsOf: url, encoding: .utf8)
            let html = markdownToHTML(md, title: url.deletingPathExtension().lastPathComponent)
            if let data = html.data(using: .utf8),
               let parsed = try? NSAttributedString(
                   data: data,
                   options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                   documentAttributes: nil
               ) {
                attributed = parsed
            } else {
                attributed = defaultPlainAttributedString(md)
            }
        } else if ext == "txt" || ext == "log" || ext == "json" || ext == "csv" || ext == "tsv" || ext == "plist" {
            let text = try String(contentsOf: url, encoding: .utf8)
            attributed = defaultPlainAttributedString(text, monospace: ext == "json" || ext == "plist")
        } else if let parsed = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            attributed = parsed
        } else {
            // Fallback via textutil → txt
            let tempTxt = FileManager.default.temporaryDirectory.appendingPathComponent("sumbul-pdf-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: tempTxt) }
            try runTextUtil(input: url, format: "txt", output: tempTxt)
            let text = (try? String(contentsOf: tempTxt, encoding: .utf8)) ?? ""
            attributed = defaultPlainAttributedString(text)
        }

        try renderAttributedStringToPDF(attributed, to: outputURL)
    }

    private static func defaultPlainAttributedString(_ text: String, monospace: Bool = false) -> NSAttributedString {
        let font: NSFont = monospace
            ? NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.black,
                .paragraphStyle: style
            ]
        )
    }

    private static func renderAttributedStringToPDF(_ attributed: NSAttributedString, to outputURL: URL) throws {
        var pageRect = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
        let margin: CGFloat = 54
        let printableRect = pageRect.insetBy(dx: margin, dy: margin)

        guard let consumer = CGDataConsumer(url: outputURL as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &pageRect, nil) else {
            throw ConverterError.exportFailed("Could not create PDF output.")
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let totalLength = attributed.length
        var currentLocation = 0
        var pageSafety = 0

        repeat {
            ctx.beginPage(mediaBox: &pageRect)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(pageRect)

            let framePath = CGPath(rect: printableRect, transform: nil)
            let range = CFRange(location: currentLocation, length: 0)
            let frame = CTFramesetterCreateFrame(framesetter, range, framePath, nil)
            CTFrameDraw(frame, ctx)

            let visible = CTFrameGetVisibleStringRange(frame)
            ctx.endPage()

            if visible.length <= 0 {
                break
            }
            currentLocation += visible.length
            pageSafety += 1
        } while currentLocation < totalLength && pageSafety < 500

        ctx.closePDF()
    }

    // MARK: - Structured Data Conversions (JSON ↔ CSV ↔ PLIST ↔ HTML/TXT/PDF)

    private static func convertStructuredData(
        url: URL,
        to format: StructuredDataFormat,
        destination: ConverterOutputDestination
    ) throws -> URL {
        let ext = url.pathExtension.lowercased()
        let out = uniqueOutputURL(for: url, newExtension: format.fileExtension, destination: destination)

        if format == .pdf {
            try exportDocumentToPDF(url: url, to: out)
            return out
        }
        if format == .txt {
            let text = try String(contentsOf: url, encoding: .utf8)
            try text.write(to: out, atomically: true, encoding: .utf8)
            return out
        }

        // Decode source into either JSON object or tabular rows
        switch (ext, format) {
        case ("csv", .json), ("tsv", .json):
            let raw = try String(contentsOf: url, encoding: .utf8)
            let delimiter: Character = ext == "tsv" ? "\t" : ","
            let rows = parseDelimited(raw, delimiter: delimiter)
            let objects = rowsToDictionaryArray(rows)
            let data = try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: out, options: .atomic)
            return out

        case ("json", .csv):
            let data = try Data(contentsOf: url)
            let obj = try JSONSerialization.jsonObject(with: data)
            let csv = try jsonObjectToCSV(obj)
            try csv.write(to: out, atomically: true, encoding: .utf8)
            return out

        case ("json", .plist):
            let data = try Data(contentsOf: url)
            let obj = try JSONSerialization.jsonObject(with: data)
            let sanitized = sanitizeForPlist(obj)
            let plistData = try PropertyListSerialization.data(fromPropertyList: sanitized, format: .xml, options: 0)
            try plistData.write(to: out, options: .atomic)
            return out

        case ("plist", .json):
            let data = try Data(contentsOf: url)
            let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
            let jsonSafe = sanitizeForJSON(obj)
            let jsonData = try JSONSerialization.data(withJSONObject: jsonSafe, options: [.prettyPrinted, .sortedKeys])
            try jsonData.write(to: out, options: .atomic)
            return out

        case ("csv", .plist), ("tsv", .plist):
            let raw = try String(contentsOf: url, encoding: .utf8)
            let delimiter: Character = ext == "tsv" ? "\t" : ","
            let objects = rowsToDictionaryArray(parseDelimited(raw, delimiter: delimiter))
            let plistData = try PropertyListSerialization.data(fromPropertyList: objects, format: .xml, options: 0)
            try plistData.write(to: out, options: .atomic)
            return out

        case ("plist", .csv):
            let data = try Data(contentsOf: url)
            let obj = try PropertyListSerialization.propertyList(from: data, format: nil)
            let csv = try jsonObjectToCSV(sanitizeForJSON(obj))
            try csv.write(to: out, atomically: true, encoding: .utf8)
            return out

        case (_, .html):
            let raw = try String(contentsOf: url, encoding: .utf8)
            let html: String
            if ext == "csv" || ext == "tsv" {
                let rows = parseDelimited(raw, delimiter: ext == "tsv" ? "\t" : ",")
                html = tableToHTML(rows: rows, title: url.deletingPathExtension().lastPathComponent)
            } else {
                html = """
                <!DOCTYPE html>
                <html><head><meta charset="utf-8"><title>\(htmlEscape(url.lastPathComponent))</title>
                <style>body{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;padding:28px;background:#111;color:#f5f5f7;}pre{white-space:pre-wrap;}</style>
                </head><body><pre>\(htmlEscape(raw))</pre></body></html>
                """
            }
            try html.write(to: out, atomically: true, encoding: .utf8)
            return out

        default:
            let data = try Data(contentsOf: url)
            try data.write(to: out, options: .atomic)
            return out
        }
    }

    // MARK: - Audio Conversions (`afconvert` + optional `ffmpeg`)

    private static func convertAudio(
        url: URL,
        to format: AudioOutputFormat,
        destination: ConverterOutputDestination
    ) throws -> URL {
        let out = uniqueOutputURL(
            for: url,
            newExtension: format.fileExtension,
            suffix: format == .alac ? "-alac" : nil,
            destination: destination
        )

        if format == .mp3 {
            guard let ffmpeg = findExecutable("ffmpeg") else {
                throw ConverterError.actionUnavailable("MP3 encoding requires ffmpeg (install via Homebrew), or choose M4A/WAV/FLAC.")
            }
            try runProcess(
                executable: ffmpeg,
                arguments: ["-y", "-i", url.path, "-codec:a", "libmp3lame", "-b:a", "192k", out.path],
                toolName: "ffmpeg"
            )
            return out
        }

        let args: [String]
        switch format {
        case .m4a:
            args = ["-f", "m4af", "-d", "aac", "-b", "256000", url.path, out.path]
        case .wav:
            args = ["-f", "WAVE", "-d", "LEI16", url.path, out.path]
        case .flac:
            args = ["-f", "flac", "-d", "flac", url.path, out.path]
        case .aiff:
            args = ["-f", "AIFF", "-d", "BEI16", url.path, out.path]
        case .alac:
            args = ["-f", "m4af", "-d", "alac", url.path, out.path]
        case .aac:
            args = ["-f", "adts", "-d", "aac", "-b", "192000", url.path, out.path]
        case .caf:
            args = ["-f", "caff", "-d", "LEI16", url.path, out.path]
        case .mp3:
            args = []
        }

        try runProcess(executable: "/usr/bin/afconvert", arguments: args, toolName: "afconvert")
        return out
    }

    // MARK: - Video Conversions & Tools (`AVFoundation`)

    private static func convertVideo(
        url: URL,
        to format: VideoOutputFormat,
        options: ConversionOptions
    ) async throws -> URL {
        switch format {
        case .mp4:
            return try await exportVideoPreset(
                url: url,
                preset: AVAssetExportPresetHighestQuality,
                suffix: nil,
                fileType: .mp4,
                ext: "mp4",
                options: options
            )
        case .mov:
            return try await exportVideoPreset(
                url: url,
                preset: AVAssetExportPresetHighestQuality,
                suffix: nil,
                fileType: .mov,
                ext: "mov",
                options: options
            )
        case .m4v:
            return try await exportVideoPreset(
                url: url,
                preset: AVAssetExportPresetHighestQuality,
                suffix: nil,
                fileType: .m4v,
                ext: "m4v",
                options: options
            )
        case .hevc:
            return try await exportVideoPreset(
                url: url,
                preset: AVAssetExportPresetHEVCHighestQuality,
                suffix: "-hevc",
                fileType: .mp4,
                ext: "mp4",
                options: options
            )
        case .m4a:
            return try await exportVideoPreset(
                url: url,
                preset: AVAssetExportPresetAppleM4A,
                suffix: nil,
                fileType: .m4a,
                ext: "m4a",
                options: options
            )
        case .wav:
            let tempM4A = FileManager.default.temporaryDirectory
                .appendingPathComponent("sumbul-vid-aud-\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: tempM4A) }
            try await runAVExport(
                asset: AVURLAsset(url: url),
                preset: AVAssetExportPresetAppleM4A,
                fileType: .m4a,
                to: tempM4A
            )
            let out = uniqueOutputURL(for: url, newExtension: "wav", destination: options.destination)
            try await Task.detached(priority: .userInitiated) {
                try runProcess(executable: "/usr/bin/afconvert", arguments: ["-f", "WAVE", "-d", "LEI16", tempM4A.path, out.path], toolName: "afconvert")
            }.value
            return out

        case .png:
            return try await extractVideoPosterPNG(url: url, options: options)

        case .gif:
            return try await exportVideoToGIF(url: url, options: options)
        }
    }

    private static func exportVideoPreset(
        url: URL,
        preset: String,
        suffix: String?,
        fileType: AVFileType,
        ext: String,
        options: ConversionOptions
    ) async throws -> URL {
        let out = uniqueOutputURL(for: url, newExtension: ext, suffix: suffix, destination: options.destination)
        let asset = AVURLAsset(url: url)
        try await runAVExport(asset: asset, preset: preset, fileType: fileType, to: out)
        return out
    }

    private static func muteVideo(url: URL, options: ConversionOptions) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let sourceVideo = videoTracks.first else {
            throw ConverterError.exportFailed("No video track found in \(url.lastPathComponent).")
        }
        let duration = try await asset.load(.duration)

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ConverterError.exportFailed("Could not create muted video composition.")
        }
        try compTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceVideo, at: .zero)
        compTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)

        let out = uniqueOutputURL(for: url, newExtension: "mp4", suffix: "-muted", destination: options.destination)
        try await runAVExport(asset: composition, preset: AVAssetExportPresetHighestQuality, fileType: .mp4, to: out)
        return out
    }

    private static func runAVExport(
        asset: AVAsset,
        preset: String,
        fileType: AVFileType,
        to outputURL: URL
    ) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw ConverterError.exportFailed("Export preset \(preset) is unavailable for this media.")
        }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: outputURL, as: fileType)
    }

    private static func extractVideoPosterPNG(url: URL, options: ConversionOptions) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = max(0, min(CMTimeGetSeconds(duration) * 0.1, 1.5))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: seconds.isFinite ? seconds : 0, preferredTimescale: 600)
        let (cgImage, _) = try await generator.image(at: time)

        let out = uniqueOutputURL(for: url, newExtension: "png", destination: options.destination)
        try writeViaImageIO(cgImage, to: out, uti: "public.png", quality: 1.0, flattenAlpha: false)
        return out
    }

    private static func exportVideoToGIF(url: URL, options: ConversionOptions) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let totalSeconds = max(0.2, min(CMTimeGetSeconds(duration), 10.0))
        let fps: Double = 10.0
        let frameCount = max(2, min(80, Int((totalSeconds * fps).rounded())))
        let frameDelay = totalSeconds / Double(frameCount)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)

        var frames: [CGImage] = []
        frames.reserveCapacity(frameCount)
        for i in 0..<frameCount {
            let t = CMTime(seconds: Double(i) * frameDelay, preferredTimescale: 600)
            if let (img, _) = try? await generator.image(at: t) {
                frames.append(img)
            }
        }
        guard !frames.isEmpty else {
            throw ConverterError.exportFailed("Could not extract frames from video.")
        }

        let out = uniqueOutputURL(for: url, newExtension: "gif", destination: options.destination)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, "com.compuserve.gif" as CFString, frames.count, nil) else {
            throw ConverterError.imageWriteFailed("GIF")
        }
        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frameDelay]
        ]
        for frame in frames {
            CGImageDestinationAddImage(dest, frame, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            throw ConverterError.imageWriteFailed("GIF")
        }
        return out
    }

    // MARK: - Archives & Generic File Operations

    private static func createArchive(
        urls: [URL],
        format: ArchiveOutputFormat,
        destination: ConverterOutputDestination
    ) throws -> URL {
        guard let first = urls.first else { throw ConverterError.emptyInput }
        let out: URL
        if urls.count == 1 {
            out = uniqueOutputURL(for: first, newExtension: format.fileExtension, destination: destination)
        } else {
            let dir = destination.resolveDirectory(for: first)
            let anchor = dir.appendingPathComponent("Archive.\(format.fileExtension)")
            out = uniqueOutputURL(for: anchor, newExtension: format.fileExtension, destination: destination)
        }

        switch format {
        case .zip:
            if urls.count == 1 {
                var isDir: ObjCBool = false
                let isDirectory = FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir) && isDir.boolValue
                if isDirectory {
                    try runProcess(
                        executable: "/usr/bin/ditto",
                        arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, out.path],
                        toolName: "ditto"
                    )
                } else {
                    try runProcess(
                        executable: "/usr/bin/zip",
                        arguments: ["-j", "-X", "-q", out.path, first.path],
                        toolName: "zip"
                    )
                }
            } else {
                // Stage symlinks/copies in a clean folder or zip with -j / relative parent
                let staging = FileManager.default.temporaryDirectory.appendingPathComponent("sumbul-zip-\(UUID().uuidString)", isDirectory: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                for item in urls {
                    let target = staging.appendingPathComponent(item.lastPathComponent)
                    try FileManager.default.copyItem(at: item, to: target)
                }
                try runProcess(
                    executable: "/usr/bin/ditto",
                    arguments: ["-c", "-k", "--sequesterRsrc", staging.path, out.path],
                    toolName: "ditto"
                )
            }
            return out

        case .tarGz, .tar:
            let flag = format == .tarGz ? "-czf" : "-cf"
            let uniqueParents = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
            if uniqueParents.count == 1, let parentDir = uniqueParents.first {
                let args = Self.safeTarArchiveArguments(
                    flag: flag,
                    outputPath: out.path,
                    workingDirectoryPath: parentDir.path,
                    itemNames: urls.map(\.lastPathComponent)
                )
                try runProcess(executable: "/usr/bin/tar", arguments: args, toolName: "tar")
            } else {
                // Stage items from different folders into a single temporary directory so `--`
                // can terminate option parsing once before all relative `./<name>` operands.
                let staging = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sumbul-tar-\(UUID().uuidString)", isDirectory: true)
                defer { try? FileManager.default.removeItem(at: staging) }
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

                var stagedNames: [String] = []
                var usedNames: Set<String> = []
                for item in urls {
                    let uniqueName = Self.uniqueStagedName(for: item.lastPathComponent, usedNames: &usedNames)
                    let target = staging.appendingPathComponent(uniqueName)
                    try FileManager.default.copyItem(at: item, to: target)
                    stagedNames.append(uniqueName)
                }

                let args = Self.safeTarArchiveArguments(
                    flag: flag,
                    outputPath: out.path,
                    workingDirectoryPath: staging.path,
                    itemNames: stagedNames
                )
                try runProcess(executable: "/usr/bin/tar", arguments: args, toolName: "tar")
            }
            return out
        }
    }

    /// Builds option-injection-safe `tar` arguments by placing `--` after `-C <dir>` and
    /// prefixing every entry name with `./` so leading dashes cannot be parsed as flags.
    static func safeTarArchiveArguments(
        flag: String,
        outputPath: String,
        workingDirectoryPath: String,
        itemNames: [String]
    ) -> [String] {
        var args = [flag, outputPath, "-C", workingDirectoryPath, "--"]
        for name in itemNames {
            let trimmed = name.hasPrefix("./") ? name : "./\(name)"
            args.append(trimmed)
        }
        return args
    }

    private static func uniqueStagedName(for rawName: String, usedNames: inout Set<String>) -> String {
        let baseName = rawName.isEmpty ? "item" : rawName
        if usedNames.insert(baseName).inserted {
            return baseName
        }
        let url = URL(fileURLWithPath: baseName)
        let ext = url.pathExtension
        let stem = ext.isEmpty ? baseName : url.deletingPathExtension().lastPathComponent
        var idx = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(idx)" : "\(stem) \(idx).\(ext)"
            if usedNames.insert(candidate).inserted {
                return candidate
            }
            idx += 1
        }
    }

    private static func extractArchive(url: URL, destination: ConverterOutputDestination) throws -> URL {
        let baseDir = destination.resolveDirectory(for: url)
        var stem = url.deletingPathExtension().lastPathComponent
        if stem.lowercased().hasSuffix(".tar") {
            stem = String(stem.dropLast(4))
        }
        let targetDir = uniqueDirectoryURL(in: baseDir, baseName: stem.isEmpty ? "Extracted" : stem)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            try runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", url.path, targetDir.path],
                toolName: "ditto"
            )
        } else {
            try runProcess(
                executable: "/usr/bin/tar",
                arguments: ["-xf", url.path, "-C", targetDir.path],
                toolName: "tar"
            )
        }
        return targetDir
    }

    private static func writeBase64File(url: URL, destination: ConverterOutputDestination) throws -> URL {
        let data = try Data(contentsOf: url)
        let encoded = data.base64EncodedString()
        let out = uniqueOutputURL(for: url, newExtension: "b64.txt", destination: destination)
        try encoded.write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    private static func writeSHA256File(url: URL, destination: ConverterOutputDestination) throws -> URL {
        let data = try Data(contentsOf: url)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let content = "\(digest)  \(url.lastPathComponent)\n"
        let out = uniqueOutputURL(for: url, newExtension: "sha256.txt", destination: destination)
        try content.write(to: out, atomically: true, encoding: .utf8)
        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(digest, forType: .string)
        }
        return out
    }

    private static func duplicateFile(url: URL, destination: ConverterOutputDestination) throws -> URL {
        let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
        let out = uniqueOutputURL(for: url, newExtension: ext, suffix: " copy", destination: destination)
        try FileManager.default.copyItem(at: url, to: out)
        return out
    }

    // MARK: - Helpers (Process, Markdown, CSV/JSON)

    private static func findExecutable(_ name: String) -> String? {
        let paths = ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)"]
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func runProcess(executable: String, arguments: [String], toolName: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe

        try process.run()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ConverterError.processFailed(tool: toolName, exitCode: process.terminationStatus, detail: errText)
        }
    }

    private static func htmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Lightweight pure-Swift Markdown → HTML renderer for crisp Markdown conversion.
    private static func markdownToHTML(_ markdown: String, title: String) -> String {
        let lines = markdown.components(separatedBy: .newlines)
        var bodyLines: [String] = []
        var inCodeBlock = false
        var inList = false

        func closeListIfNeeded() {
            if inList {
                bodyLines.append("</ul>")
                inList = false
            }
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                closeListIfNeeded()
                if inCodeBlock {
                    bodyLines.append("</code></pre>")
                    inCodeBlock = false
                } else {
                    bodyLines.append("<pre><code>")
                    inCodeBlock = true
                }
                continue
            }
            if inCodeBlock {
                bodyLines.append(htmlEscape(rawLine))
                continue
            }
            if trimmed.isEmpty {
                closeListIfNeeded()
                continue
            }
            if trimmed.hasPrefix("### ") {
                closeListIfNeeded()
                bodyLines.append("<h3>\(inlineMarkdown(String(trimmed.dropFirst(4))))</h3>")
            } else if trimmed.hasPrefix("## ") {
                closeListIfNeeded()
                bodyLines.append("<h2>\(inlineMarkdown(String(trimmed.dropFirst(3))))</h2>")
            } else if trimmed.hasPrefix("# ") {
                closeListIfNeeded()
                bodyLines.append("<h1>\(inlineMarkdown(String(trimmed.dropFirst(2))))</h1>")
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                if !inList {
                    bodyLines.append("<ul>")
                    inList = true
                }
                bodyLines.append("<li>\(inlineMarkdown(String(trimmed.dropFirst(2))))</li>")
            } else {
                closeListIfNeeded()
                bodyLines.append("<p>\(inlineMarkdown(trimmed))</p>")
            }
        }
        closeListIfNeeded()
        if inCodeBlock { bodyLines.append("</code></pre>") }

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head><meta charset="utf-8"><title>\(htmlEscape(title))</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:740px;margin:36px auto;padding:0 20px;line-height:1.6;color:#1d1d1f;}
        pre{background:#f5f5f7;padding:12px 14px;border-radius:8px;overflow:auto;}
        code{font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:0.92em;}
        </style>
        </head>
        <body>
        \(bodyLines.joined(separator: "\n"))
        </body>
        </html>
        """
    }

    private static func inlineMarkdown(_ text: String) -> String {
        var s = htmlEscape(text)
        // Inline code
        s = s.replacingOccurrences(of: "`([^`]+)`", with: "<code>$1</code>", options: .regularExpression)
        // Bold
        s = s.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "<strong>$1</strong>", options: .regularExpression)
        // Italic
        s = s.replacingOccurrences(of: "\\*([^*]+)\\*", with: "<em>$1</em>", options: .regularExpression)
        return s
    }

    private static func parseDelimited(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == delimiter {
                    row.append(field)
                    field = ""
                } else if c == "\r" || c == "\n" {
                    if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                    row.append(field)
                    if !(row.count == 1 && row[0].isEmpty) {
                        rows.append(row)
                    }
                    row = []
                    field = ""
                } else {
                    field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func rowsToDictionaryArray(_ rows: [[String]]) -> [[String: String]] {
        guard let header = rows.first, !header.isEmpty else { return [] }
        return rows.dropFirst().map { row in
            var dict: [String: String] = [:]
            for (idx, key) in header.enumerated() {
                dict[key] = idx < row.count ? row[idx] : ""
            }
            return dict
        }
    }

    private static func jsonObjectToCSV(_ object: Any) throws -> String {
        let dicts: [[String: Any]]
        if let arr = object as? [[String: Any]] {
            dicts = arr
        } else if let single = object as? [String: Any] {
            dicts = [single]
        } else {
            throw ConverterError.dataTransformFailed("JSON must be an object or an array of objects to export as CSV.")
        }

        var keyOrder: [String] = []
        var seen = Set<String>()
        for dict in dicts {
            for k in dict.keys.sorted() where !seen.contains(k) {
                seen.insert(k)
                keyOrder.append(k)
            }
        }

        func escapeCell(_ raw: String) -> String {
            if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
                return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
            }
            return raw
        }

        var lines: [String] = [keyOrder.map(escapeCell).joined(separator: ",")]
        for dict in dicts {
            let line = keyOrder.map { key -> String in
                guard let val = dict[key], !(val is NSNull) else { return "" }
                return escapeCell("\(val)")
            }.joined(separator: ",")
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func sanitizeForPlist(_ value: Any) -> Any {
        if value is NSNull { return "" }
        if let dict = value as? [String: Any] {
            return dict.mapValues { sanitizeForPlist($0) }
        }
        if let arr = value as? [Any] {
            return arr.map { sanitizeForPlist($0) }
        }
        return value
    }

    private static func sanitizeForJSON(_ value: Any) -> Any {
        if let date = value as? Date {
            return ISO8601DateFormatter().string(from: date)
        }
        if let data = value as? Data {
            return data.base64EncodedString()
        }
        if let dict = value as? [String: Any] {
            return dict.mapValues { sanitizeForJSON($0) }
        }
        if let arr = value as? [Any] {
            return arr.map { sanitizeForJSON($0) }
        }
        return value
    }

    private static func tableToHTML(rows: [[String]], title: String) -> String {
        guard let header = rows.first else {
            return "<!DOCTYPE html><html><body><p>Empty table</p></body></html>"
        }
        let headCells = header.map { "<th>\(htmlEscape($0))</th>" }.joined()
        let bodyRows = rows.dropFirst().map { row in
            "<tr>" + row.map { "<td>\(htmlEscape($0))</td>" }.joined() + "</tr>"
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(htmlEscape(title))</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;padding:28px;}
        table{border-collapse:collapse;width:100%;font-size:13px;}
        th,td{border:1px solid #d2d2d7;padding:8px 10px;text-align:left;}
        th{background:#f5f5f7;font-weight:600;}
        tr:nth-child(even){background:#fafafa;}
        </style></head>
        <body><table><thead><tr>\(headCells)</tr></thead><tbody>\(bodyRows)</tbody></table></body></html>
        """
    }
}
