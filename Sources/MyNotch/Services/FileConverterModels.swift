import AppKit
import Combine
import Foundation

// MARK: - Converter Modes & Output Preferences

public enum WheelMode: String, CaseIterable, Identifiable, Sendable {
    case convert = "Convert"
    case tools = "Tools"
    case actions = "Actions"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .convert: return "arrow.triangle.2.circlepath"
        case .tools: return "wand.and.stars"
        case .actions: return "bolt.fill"
        }
    }
}

public enum ConverterOutputDestination: String, CaseIterable, Identifiable, Sendable {
    case sameFolder = "Same Folder"
    case desktop = "Desktop"
    case downloads = "Downloads"

    public var id: String { rawValue }

    public func resolveDirectory(for sourceURL: URL) -> URL {
        switch self {
        case .sameFolder:
            return sourceURL.deletingLastPathComponent()
        case .desktop:
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? sourceURL.deletingLastPathComponent()
        case .downloads:
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? sourceURL.deletingLastPathComponent()
        }
    }
}

// MARK: - File Categorization & Target Formats

public enum SourceFileCategory: String, Sendable, Equatable {
    case image
    case pdf
    case document
    case structuredData
    case audio
    case video
    case archive
    case folder
    case other
}

public enum ImageOutputFormat: String, CaseIterable, Sendable, Equatable {
    case jpg
    case png
    case webp
    case heic
    case tiff
    case avif
    case bmp
    case gif
    case ico
    case pdf
    case docx

    public var label: String {
        switch self {
        case .jpg: return "JPG"
        case .png: return "PNG"
        case .webp: return "WEBP"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        case .avif: return "AVIF"
        case .bmp: return "BMP"
        case .gif: return "GIF"
        case .ico: return "ICO"
        case .pdf: return "PDF"
        case .docx: return "DOCX"
        }
    }

    public var fileExtension: String {
        rawValue
    }

    public var utiIdentifier: String? {
        switch self {
        case .jpg: return "public.jpeg"
        case .png: return "public.png"
        case .webp: return "org.webmproject.webp"
        case .heic: return "public.heic"
        case .tiff: return "public.tiff"
        case .avif: return "public.avif"
        case .bmp: return "com.microsoft.bmp"
        case .gif: return "com.compuserve.gif"
        case .ico: return "com.microsoft.ico"
        case .pdf: return "com.adobe.pdf"
        case .docx: return nil
        }
    }

    public var supportsTransparency: Bool {
        switch self {
        case .jpg, .bmp:
            return false
        default:
            return true
        }
    }
}

public enum PDFOutputFormat: String, CaseIterable, Sendable, Equatable {
    case png
    case jpg
    case heic
    case webp
    case tiff
    case txt
    case rtf
    case html

    public var label: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

public enum DocumentOutputFormat: String, CaseIterable, Sendable, Equatable {
    case pdf
    case docx
    case rtf
    case html
    case txt
    case odt
    case doc

    public var label: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

public enum StructuredDataFormat: String, CaseIterable, Sendable, Equatable {
    case json
    case csv
    case plist
    case html
    case txt
    case pdf

    public var label: String { rawValue.uppercased() }
    public var fileExtension: String { rawValue }
}

public enum AudioOutputFormat: String, CaseIterable, Sendable, Equatable {
    case m4a
    case wav
    case flac
    case aiff
    case alac
    case aac
    case caf
    case mp3

    public var label: String { rawValue.uppercased() }

    public var fileExtension: String {
        switch self {
        case .alac: return "m4a"
        default: return rawValue
        }
    }
}

public enum VideoOutputFormat: String, CaseIterable, Sendable, Equatable {
    case mp4
    case mov
    case m4v
    case hevc
    case gif
    case m4a
    case wav
    case png

    public var label: String { rawValue.uppercased() }

    public var fileExtension: String {
        switch self {
        case .hevc: return "mp4"
        default: return rawValue
        }
    }
}

public enum ArchiveOutputFormat: String, CaseIterable, Sendable, Equatable {
    case zip
    case tarGz
    case tar

    public var label: String {
        switch self {
        case .zip: return "ZIP"
        case .tarGz: return "TAR.GZ"
        case .tar: return "TAR"
        }
    }

    public var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .tarGz: return "tar.gz"
        case .tar: return "tar"
        }
    }
}

public enum FileConversionAction: Sendable, Equatable, Hashable {
    // Format conversions
    case convertImage(ImageOutputFormat)
    case convertPDF(PDFOutputFormat)
    case convertDocument(DocumentOutputFormat)
    case convertStructuredData(StructuredDataFormat)
    case convertAudio(AudioOutputFormat)
    case convertVideo(VideoOutputFormat)
    case extractArchive
    case createArchive(ArchiveOutputFormat)
    case encodeBase64File
    case checksumSHA256

    // File tools
    case imageCompress
    case imageResizeHalf
    case imageSquareCrop
    case imageStripMetadata
    case imageRotate90
    case imageGrayscale
    case imageIconICNS
    case pdfSplitPages
    case pdfMerge
    case pdfCompress
    case videoResize720p
    case videoResize1080p
    case videoMuteAudio
    case duplicateFile

    // Quick system actions
    case airDrop
    case copyPath
    case copyFile
    case openInTerminal
    case quickLook
    case revealInFinder
    case copyBase64
}

// MARK: - Radial Wheel Slice & Job Models

public struct WheelSliceItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let symbolName: String?
    public let action: FileConversionAction

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        action: FileConversionAction
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.action = action
    }
}

public struct ConversionOptions: Sendable {
    public let destination: ConverterOutputDestination
    public let imageQuality: Double

    public init(
        destination: ConverterOutputDestination = .sameFolder,
        imageQuality: Double = 0.88
    ) {
        self.destination = destination
        self.imageQuality = max(0.2, min(1.0, imageQuality))
    }
}

public struct ConversionJobResult: Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let sourceURLs: [URL]
    public let outputURLs: [URL]
    public let sliceTitle: String
    public let mode: WheelMode
    public let totalInputBytes: Int64
    public let totalOutputBytes: Int64
    public let durationSeconds: TimeInterval
    public let summaryMessage: String
    public let errorMessage: String?

    public var isSuccess: Bool { errorMessage == nil }

    public var primarySourceName: String {
        if sourceURLs.count > 1 {
            return "\(sourceURLs.count) files"
        }
        return sourceURLs.first?.lastPathComponent ?? "File"
    }

    public var primaryOutputName: String? {
        if outputURLs.count > 1 {
            return "\(outputURLs.count) items"
        }
        return outputURLs.first?.lastPathComponent
    }

    /// Percentage size change when output files were produced (negative means smaller).
    public var sizeDeltaPercent: Int? {
        guard isSuccess, !outputURLs.isEmpty, totalInputBytes > 0, totalOutputBytes > 0 else {
            return nil
        }
        let delta = (Double(totalOutputBytes - totalInputBytes) / Double(totalInputBytes)) * 100.0
        return Int(delta.rounded())
    }

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        sourceURLs: [URL],
        outputURLs: [URL],
        sliceTitle: String,
        mode: WheelMode,
        totalInputBytes: Int64,
        totalOutputBytes: Int64,
        durationSeconds: TimeInterval,
        summaryMessage: String,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.sourceURLs = sourceURLs
        self.outputURLs = outputURLs
        self.sliceTitle = sliceTitle
        self.mode = mode
        self.totalInputBytes = totalInputBytes
        self.totalOutputBytes = totalOutputBytes
        self.durationSeconds = durationSeconds
        self.summaryMessage = summaryMessage
        self.errorMessage = errorMessage
    }
}

// MARK: - Byte Formatting Helper

public enum FileByteFormatter {
    public static func string(fromByteCount bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    public static func fileSize(at url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .totalFileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory == true {
            var total: Int64 = 0
            if let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) {
                var count = 0
                for case let item as URL in enumerator {
                    if let sz = try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        total += Int64(sz)
                    }
                    count += 1
                    if count >= 400 { break } // Keep drag-time size calculation instantaneous
                }
            }
            return total
        }
        return Int64(values.fileSize ?? values.totalFileSize ?? 0)
    }

    public static func totalSize(of urls: [URL]) -> Int64 {
        urls.reduce(0) { $0 + fileSize(at: $1) }
    }
}

// MARK: - Persisted Settings Store

@MainActor
public final class FileConverterSettings: ObservableObject {
    public static let shared = FileConverterSettings()

    private let defaults: UserDefaults
    private var isInitializing = true

    private enum Key {
        static let outputDestination = "MyNotch.FileConverter.outputDestination"
        static let imageQuality = "MyNotch.FileConverter.imageQuality"
        static let revealInFinderAfterConvert = "MyNotch.FileConverter.revealInFinder"
        static let hapticsAndSoundEnabled = "MyNotch.FileConverter.hapticsAndSound"
    }

    @Published public var outputDestination: ConverterOutputDestination = .sameFolder {
        didSet {
            guard !isInitializing else { return }
            defaults.set(outputDestination.rawValue, forKey: Key.outputDestination)
        }
    }

    /// Quality from 0.50 to 1.00 (displayed as 50%–100%).
    @Published public var imageQuality: Double = 0.88 {
        didSet {
            guard !isInitializing else { return }
            defaults.set(imageQuality, forKey: Key.imageQuality)
        }
    }

    @Published public var revealInFinderAfterConvert: Bool = false {
        didSet {
            guard !isInitializing else { return }
            defaults.set(revealInFinderAfterConvert, forKey: Key.revealInFinderAfterConvert)
        }
    }

    @Published public var hapticsAndSoundEnabled: Bool = true {
        didSet {
            guard !isInitializing else { return }
            defaults.set(hapticsAndSoundEnabled, forKey: Key.hapticsAndSoundEnabled)
        }
    }

    @Published public private(set) var recentJobs: [ConversionJobResult] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let rawDest = defaults.string(forKey: Key.outputDestination),
           let dest = ConverterOutputDestination(rawValue: rawDest) {
            self.outputDestination = dest
        }
        let savedQuality = defaults.double(forKey: Key.imageQuality)
        if savedQuality >= 0.5 && savedQuality <= 1.0 {
            self.imageQuality = savedQuality
        }
        if defaults.object(forKey: Key.revealInFinderAfterConvert) != nil {
            self.revealInFinderAfterConvert = defaults.bool(forKey: Key.revealInFinderAfterConvert)
        }
        if defaults.object(forKey: Key.hapticsAndSoundEnabled) != nil {
            self.hapticsAndSoundEnabled = defaults.bool(forKey: Key.hapticsAndSoundEnabled)
        }
        isInitializing = false
    }

    public var currentOptions: ConversionOptions {
        ConversionOptions(destination: outputDestination, imageQuality: imageQuality)
    }

    public func recordJob(_ result: ConversionJobResult) {
        recentJobs.insert(result, at: 0)
        if recentJobs.count > 12 {
            recentJobs.removeLast(recentJobs.count - 12)
        }
    }

    public func clearHistory() {
        recentJobs.removeAll()
    }
}
