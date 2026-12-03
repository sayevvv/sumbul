import CoreGraphics
import Foundation
import ImageIO

/// Pure-Swift OOXML `.docx` exporter that wraps one or more images into a standards-compliant
/// Word document (`word/document.xml`, relationships, content types, and embedded media).
public enum DocxImageExporter {
    public enum ExportError: LocalizedError {
        case emptyImages
        case imageEncodingFailed
        case zipFailed(Int32)

        public var errorDescription: String? {
            switch self {
            case .emptyImages:
                return "No images provided to embed in DOCX."
            case .imageEncodingFailed:
                return "Failed to encode embedded image for DOCX."
            case .zipFailed(let status):
                return "Failed to package DOCX archive (zip exit \(status))."
            }
        }
    }

    /// Writes `images` cleanly scaled to fit printable page margins into a `.docx` file at `destinationURL`.
    public static func write(images: [CGImage], title: String = "Image", to destinationURL: URL) throws {
        guard !images.isEmpty else { throw ExportError.emptyImages }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("sumbul-docx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let relsDir = stagingDir.appendingPathComponent("_rels", isDirectory: true)
        let wordDir = stagingDir.appendingPathComponent("word", isDirectory: true)
        let wordRelsDir = wordDir.appendingPathComponent("_rels", isDirectory: true)
        let mediaDir = wordDir.appendingPathComponent("media", isDirectory: true)

        try fm.createDirectory(at: relsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: wordRelsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        // Printable area on US Letter with 1-inch margins: 6.5 in × 9.0 in (1 in = 914400 EMU)
        let maxWidthEMU: Double = 6.5 * 914_400.0
        let maxHeightEMU: Double = 9.0 * 914_400.0
        let emuPerPixel: Double = 9_525.0 // 96 DPI baseline

        var relEntries: [String] = []
        var paragraphs: [String] = []

        for (index, cgImage) in images.enumerated() {
            let ordinal = index + 1
            let mediaFilename = "image\(ordinal).png"
            let mediaURL = mediaDir.appendingPathComponent(mediaFilename)

            guard let dest = CGImageDestinationCreateWithURL(mediaURL as CFURL, "public.png" as CFString, 1, nil) else {
                throw ExportError.imageEncodingFailed
            }
            CGImageDestinationAddImage(dest, cgImage, nil)
            guard CGImageDestinationFinalize(dest) else {
                throw ExportError.imageEncodingFailed
            }

            let rawW = max(1.0, Double(cgImage.width)) * emuPerPixel
            let rawH = max(1.0, Double(cgImage.height)) * emuPerPixel
            let scale = min(1.0, min(maxWidthEMU / rawW, maxHeightEMU / rawH))
            let cx = Int64((rawW * scale).rounded())
            let cy = Int64((rawH * scale).rounded())

            let rId = "rId\(ordinal)"
            let escapedTitle = xmlEscape("\(title) \(ordinal)")

            relEntries.append(
                """
                  <Relationship Id="\(rId)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/\(mediaFilename)"/>
                """
            )

            paragraphs.append(
                """
                    <w:p>
                      <w:pPr><w:jc w:val="center"/></w:pPr>
                      <w:r>
                        <w:drawing>
                          <wp:inline distT="0" distB="0" distL="0" distR="0">
                            <wp:extent cx="\(cx)" cy="\(cy)"/>
                            <wp:effectExtent l="0" t="0" r="0" b="0"/>
                            <wp:docPr id="\(ordinal)" name="\(escapedTitle)"/>
                            <wp:cNvGraphicFramePr>
                              <a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/>
                            </wp:cNvGraphicFramePr>
                            <a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
                              <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">
                                <pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">
                                  <pic:nvPicPr>
                                    <pic:cNvPr id="\(ordinal)" name="\(mediaFilename)"/>
                                    <pic:cNvPicPr/>
                                  </pic:nvPicPr>
                                  <pic:blipFill>
                                    <a:blip r:embed="\(rId)"/>
                                    <a:stretch><a:fillRect/></a:stretch>
                                  </pic:blipFill>
                                  <pic:spPr>
                                    <a:xfrm>
                                      <a:off x="0" y="0"/>
                                      <a:ext cx="\(cx)" cy="\(cy)"/>
                                    </a:xfrm>
                                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
                                  </pic:spPr>
                                </pic:pic>
                              </a:graphicData>
                            </a:graphic>
                          </wp:inline>
                        </w:drawing>
                      </w:r>
                    </w:p>
                """
            )
        }

        let contentTypesXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Default Extension="png" ContentType="image/png"/>
          <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """

        let rootRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
          <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """

        let wordRelsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        \(relEntries.joined(separator: "\n"))
        </Relationships>
        """

        let documentXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"
                    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"
                    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">
          <w:body>
        \(paragraphs.joined(separator: "\n"))
            <w:sectPr>
              <w:pgSz w:w="12240" w:h="15840"/>
              <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/>
            </w:sectPr>
          </w:body>
        </w:document>
        """

        try contentTypesXML.write(to: stagingDir.appendingPathComponent("[Content_Types].xml"), atomically: true, encoding: .utf8)
        try rootRelsXML.write(to: relsDir.appendingPathComponent(".rels"), atomically: true, encoding: .utf8)
        try wordRelsXML.write(to: wordRelsDir.appendingPathComponent("document.xml.rels"), atomically: true, encoding: .utf8)
        try documentXML.write(to: wordDir.appendingPathComponent("document.xml"), atomically: true, encoding: .utf8)

        let tempZip = fm.temporaryDirectory.appendingPathComponent("sumbul-docx-\(UUID().uuidString).docx")
        defer { try? fm.removeItem(at: tempZip) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = stagingDir
        process.arguments = ["-r", "-X", "-q", tempZip.path, "."]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw ExportError.zipFailed(process.terminationStatus)
        }

        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempZip, to: destinationURL)
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
