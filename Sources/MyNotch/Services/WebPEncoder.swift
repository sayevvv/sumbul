import CoreGraphics
import Foundation
import ImageIO

/// Pure-Swift lossless WebP (VP8L, RFC 9649) encoder with optional automatic `cwebp` acceleration
/// when Homebrew `webp` is installed on the host Mac.
public enum WebPEncoder {
    public enum EncoderError: LocalizedError {
        case imageTooLarge(width: Int, height: Int)
        case bitmapCreationFailed
        case writeFailed

        public var errorDescription: String? {
            switch self {
            case .imageTooLarge(let w, let h):
                return "Image dimensions \(w)×\(h) exceed WebP limit (16384×16384)."
            case .bitmapCreationFailed:
                return "Could not extract RGBA pixels for WebP encoding."
            case .writeFailed:
                return "Failed to write WebP output file."
            }
        }
    }

    /// Encodes `image` to a `.webp` file at `destinationURL`.
    /// Uses `cwebp` if installed for compact lossy compression; otherwise falls back to the built-in
    /// zero-dependency pure-Swift VP8L lossless WebP encoder.
    public static func write(
        image: CGImage,
        to destinationURL: URL,
        quality: Double = 0.88,
        preferNativeLossless: Bool = false
    ) throws {
        if !preferNativeLossless, let cwebpPath = findCwebpExecutable() {
            if try encodeViaCwebp(
                executable: cwebpPath,
                image: image,
                to: destinationURL,
                quality: quality
            ) {
                return
            }
        }

        let webpData = try encodeLosslessVP8L(image: image)
        do {
            try webpData.write(to: destinationURL, options: .atomic)
        } catch {
            throw EncoderError.writeFailed
        }
    }

    /// Encodes `image` directly to RFC 9649 Lossless WebP (`RIFF ... WEBP VP8L`) data in pure Swift.
    public static func encodeLosslessVP8L(image: CGImage) throws -> Data {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, width <= 16384, height <= 16384 else {
            throw EncoderError.imageTooLarge(width: width, height: height)
        }

        // Extract unpremultiplied RGBA8 pixels
        let pixelCount = width * height
        var rgba = [UInt8](repeating: 0, count: pixelCount * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        let ok = rgba.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { throw EncoderError.bitmapCreationFailed }

        // Unpremultiply RGB where 0 < alpha < 255 and gather channel histograms
        var hasTransparency = false
        var gFreq = [Int](repeating: 0, count: 280)
        var rFreq = [Int](repeating: 0, count: 256)
        var bFreq = [Int](repeating: 0, count: 256)
        var aFreq = [Int](repeating: 0, count: 256)

        var idx = 0
        for _ in 0..<pixelCount {
            let a = rgba[idx + 3]
            if a == 0 {
                rgba[idx] = 0
                rgba[idx + 1] = 0
                rgba[idx + 2] = 0
                hasTransparency = true
            } else if a < 255 {
                let af = Int(a)
                rgba[idx] = UInt8(min(255, (Int(rgba[idx]) * 255 + (af / 2)) / af))
                rgba[idx + 1] = UInt8(min(255, (Int(rgba[idx + 1]) * 255 + (af / 2)) / af))
                rgba[idx + 2] = UInt8(min(255, (Int(rgba[idx + 2]) * 255 + (af / 2)) / af))
                hasTransparency = true
            }
            rFreq[Int(rgba[idx])] += 1
            gFreq[Int(rgba[idx + 1])] += 1
            bFreq[Int(rgba[idx + 2])] += 1
            aFreq[Int(rgba[idx + 3])] += 1
            idx += 4
        }

        // Build 5 canonical prefix codes: Green(280), Red(256), Blue(256), Alpha(256), Distance(40)
        let greenCode = PrefixCode.build(frequencies: gFreq, alphabetSize: 280)
        let redCode = PrefixCode.build(frequencies: rFreq, alphabetSize: 256)
        let blueCode = PrefixCode.build(frequencies: bFreq, alphabetSize: 256)
        let alphaCode = PrefixCode.build(frequencies: aFreq, alphabetSize: 256)
        let distCode = PrefixCode.singleSymbol(0, alphabetSize: 40)

        var writer = LSBVBitWriter(capacity: max(64, pixelCount * 3))

        // VP8L header
        writer.write(0x2F, bits: 8)
        writer.write(UInt64(width - 1), bits: 14)
        writer.write(UInt64(height - 1), bits: 14)
        writer.write(hasTransparency ? 1 : 0, bits: 1)
        writer.write(0, bits: 3) // version = 0

        // Image data header: no transform, no color cache, no meta Huffman
        writer.write(0, bits: 1) // transform_present
        writer.write(0, bits: 1) // color_cache_used
        writer.write(0, bits: 1) // use_meta_huffman

        // Write the 5 prefix code definitions
        greenCode.writeDefinition(to: &writer)
        redCode.writeDefinition(to: &writer)
        blueCode.writeDefinition(to: &writer)
        alphaCode.writeDefinition(to: &writer)
        distCode.writeDefinition(to: &writer)

        // Write pixel payload in VP8L order: Green, Red, Blue, Alpha
        idx = 0
        for _ in 0..<pixelCount {
            let r = Int(rgba[idx])
            let g = Int(rgba[idx + 1])
            let b = Int(rgba[idx + 2])
            let a = Int(rgba[idx + 3])
            greenCode.writeSymbol(g, to: &writer)
            redCode.writeSymbol(r, to: &writer)
            blueCode.writeSymbol(b, to: &writer)
            alphaCode.writeSymbol(a, to: &writer)
            idx += 4
        }

        let vp8lPayload = writer.finish()
        let paddedPayloadLength = vp8lPayload.count + (vp8lPayload.count & 1)
        let riffPayloadSize = UInt32(4 + 8 + paddedPayloadLength)

        var container = Data(capacity: 12 + 8 + paddedPayloadLength)
        container.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        var riffSizeLE = riffPayloadSize.littleEndian
        withUnsafeBytes(of: &riffSizeLE) { container.append(contentsOf: $0) }
        container.append(contentsOf: [0x57, 0x45, 0x42, 0x50]) // "WEBP"
        container.append(contentsOf: [0x56, 0x50, 0x38, 0x4C]) // "VP8L"
        var chunkSizeLE = UInt32(vp8lPayload.count).littleEndian
        withUnsafeBytes(of: &chunkSizeLE) { container.append(contentsOf: $0) }
        container.append(vp8lPayload)
        if (vp8lPayload.count & 1) == 1 {
            container.append(0)
        }
        return container
    }

    // MARK: - Optional cwebp Acceleration

    private static func findCwebpExecutable() -> String? {
        let candidates = [
            "/opt/homebrew/bin/cwebp",
            "/usr/local/bin/cwebp",
            "/usr/bin/cwebp"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func encodeViaCwebp(
        executable: String,
        image: CGImage,
        to destinationURL: URL,
        quality: Double
    ) throws -> Bool {
        let tempPNG = FileManager.default.temporaryDirectory
            .appendingPathComponent("sumbul-webp-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tempPNG) }

        guard let dest = CGImageDestinationCreateWithURL(tempPNG as CFURL, "public.png" as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return false }

        let q = Int((max(0.2, min(1.0, quality)) * 100.0).rounded())
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-quiet", "-q", "\(q)", tempPNG.path, "-o", destinationURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0 && FileManager.default.fileExists(atPath: destinationURL.path)
    }
}

// MARK: - LSB Bit Writer

private struct LSBVBitWriter {
    private var bytes: [UInt8]
    private var buffer: UInt64 = 0
    private var bitCount: Int = 0

    init(capacity: Int) {
        self.bytes = []
        self.bytes.reserveCapacity(capacity)
    }

    mutating func write(_ value: UInt64, bits: Int) {
        guard bits > 0 else { return }
        let mask: UInt64 = bits == 64 ? ~0 : ((1 << UInt64(bits)) - 1)
        buffer |= (value & mask) << UInt64(bitCount)
        bitCount += bits
        while bitCount >= 8 {
            bytes.append(UInt8(truncatingIfNeeded: buffer))
            buffer >>= 8
            bitCount -= 8
        }
    }

    mutating func finish() -> Data {
        if bitCount > 0 {
            bytes.append(UInt8(truncatingIfNeeded: buffer))
            buffer = 0
            bitCount = 0
        }
        return Data(bytes)
    }
}

// MARK: - Canonical Prefix Code (VP8L RFC 9649)

private struct PrefixCode {
    static let codeLengthCodeOrder: [Int] = [
        17, 18, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16
    ]

    let alphabetSize: Int
    let isSimple: Bool
    let simpleSymbols: [Int]
    let lengths: [Int]
    /// Bit-reversed canonical code per symbol, ready to emit LSB-first.
    let reversedCodes: [UInt32]

    static func singleSymbol(_ symbol: Int, alphabetSize: Int) -> PrefixCode {
        let lengths = [Int](repeating: 0, count: alphabetSize)
        let codes = [UInt32](repeating: 0, count: alphabetSize)
        return PrefixCode(
            alphabetSize: alphabetSize,
            isSimple: true,
            simpleSymbols: [symbol],
            lengths: lengths,
            reversedCodes: codes
        )
    }

    static func build(frequencies: [Int], alphabetSize: Int) -> PrefixCode {
        var present: [Int] = []
        for sym in 0..<min(frequencies.count, alphabetSize) where frequencies[sym] > 0 {
            present.append(sym)
        }

        if present.isEmpty {
            return singleSymbol(0, alphabetSize: alphabetSize)
        }
        if present.count == 1 {
            return singleSymbol(present[0], alphabetSize: alphabetSize)
        }
        if present.count == 2 {
            // Simple 2-symbol code requires both symbols <= 255
            if present[0] < 256 && present[1] < 256 {
                var lengths = [Int](repeating: 0, count: alphabetSize)
                var codes = [UInt32](repeating: 0, count: alphabetSize)
                lengths[present[0]] = 1
                lengths[present[1]] = 1
                codes[present[0]] = 0
                codes[present[1]] = 1
                return PrefixCode(
                    alphabetSize: alphabetSize,
                    isSimple: true,
                    simpleSymbols: present,
                    lengths: lengths,
                    reversedCodes: codes
                )
            }
        }

        let lengths = computeLengthLimitedHuffman(
            frequencies: frequencies,
            alphabetSize: alphabetSize,
            maxLength: 15
        )
        let reversed = canonicalReversedCodes(lengths: lengths)
        return PrefixCode(
            alphabetSize: alphabetSize,
            isSimple: false,
            simpleSymbols: [],
            lengths: lengths,
            reversedCodes: reversed
        )
    }

    func writeSymbol(_ symbol: Int, to writer: inout LSBVBitWriter) {
        let len = lengths[symbol]
        if len > 0 {
            writer.write(UInt64(reversedCodes[symbol]), bits: len)
        }
    }

    func writeDefinition(to writer: inout LSBVBitWriter) {
        if isSimple {
            writer.write(1, bits: 1) // use_simple_code = 1
            if simpleSymbols.count == 1 {
                let s0 = simpleSymbols[0]
                writer.write(0, bits: 1) // num_symbols - 1 = 0
                if s0 < 2 {
                    writer.write(0, bits: 1) // is_first_8bits = 0
                    writer.write(UInt64(s0), bits: 1)
                } else {
                    writer.write(1, bits: 1) // is_first_8bits = 1
                    writer.write(UInt64(s0), bits: 8)
                }
            } else {
                let s0 = simpleSymbols[0]
                let s1 = simpleSymbols[1]
                writer.write(1, bits: 1) // num_symbols - 1 = 1
                if s0 < 2 {
                    writer.write(0, bits: 1)
                    writer.write(UInt64(s0), bits: 1)
                } else {
                    writer.write(1, bits: 1)
                    writer.write(UInt64(s0), bits: 8)
                }
                writer.write(UInt64(s1), bits: 8)
            }
            return
        }

        // Normal prefix code definition
        writer.write(0, bits: 1) // use_simple_code = 0

        // Trim trailing zeros to keep header compact (always at least 2 symbols if using max_symbol)
        let trimmedCount: Int
        if let lastNonZero = lengths.lastIndex(where: { $0 > 0 }) {
            trimmedCount = min(alphabetSize, max(2, lastNonZero + 1))
        } else {
            trimmedCount = min(alphabetSize, 2)
        }

        // Encode the symbol code lengths as a stream of code-length tokens (0..18)
        let tokens = rleEncodeCodeLengths(Array(lengths[0..<trimmedCount]))

        // Build canonical Huffman code for the 19 code-length symbols (max bit-length 7)
        var clFreq = [Int](repeating: 0, count: 19)
        for token in tokens {
            clFreq[token.symbol] += 1
        }
        let nonZeroCL = clFreq.indices.filter { clFreq[$0] > 0 }
        var clLengths: [Int]
        var clReversed: [UInt32]
        if nonZeroCL.count == 1 {
            // Single distinct code-length token: give it length 1; per RFC 9649 decoder consumes 0 bits for single-entry tree
            clLengths = [Int](repeating: 0, count: 19)
            clLengths[nonZeroCL[0]] = 1
            clReversed = [UInt32](repeating: 0, count: 19)
            // Ensure length = 0 when emitting tokens below for single-entry CL tree
        } else {
            clLengths = Self.computeLengthLimitedHuffman(frequencies: clFreq, alphabetSize: 19, maxLength: 7)
            clReversed = Self.canonicalReversedCodes(lengths: clLengths)
        }

        // Find how many code-length-code-lengths to transmit in kCodeLengthCodeOrder (minimum 4)
        var numCLCodes = 4
        for i in stride(from: 18, through: 4, by: -1) {
            if clLengths[Self.codeLengthCodeOrder[i]] > 0 {
                numCLCodes = i + 1
                break
            }
        }
        writer.write(UInt64(numCLCodes - 4), bits: 4)
        for i in 0..<numCLCodes {
            writer.write(UInt64(clLengths[Self.codeLengthCodeOrder[i]]), bits: 3)
        }

        // Transmit use_max_symbol if we trimmed trailing zeros
        if trimmedCount < alphabetSize {
            writer.write(1, bits: 1) // use_max_symbol = 1
            let maxSymVal = trimmedCount - 2
            var nbits = 2
            while (1 << nbits) <= maxSymVal && nbits < 16 {
                nbits += 2
            }
            writer.write(UInt64((nbits - 2) / 2), bits: 3)
            writer.write(UInt64(maxSymVal), bits: nbits)
        } else {
            writer.write(0, bits: 1)
        }

        // Write encoded code-length tokens
        let singleCLTree = nonZeroCL.count == 1
        for token in tokens {
            if !singleCLTree {
                let bits = clLengths[token.symbol]
                writer.write(UInt64(clReversed[token.symbol]), bits: bits)
            }
            if token.extraBits > 0 {
                writer.write(UInt64(token.extraValue), bits: token.extraBits)
            }
        }
    }

    // MARK: - RLE for Code Lengths

    private struct CLToken {
        let symbol: Int
        let extraBits: Int
        let extraValue: Int
    }

    private func rleEncodeCodeLengths(_ lens: [Int]) -> [CLToken] {
        var tokens: [CLToken] = []
        var i = 0
        var prevNonZero = 8

        while i < lens.count {
            let val = lens[i]
            var run = 1
            while i + run < lens.count && lens[i + run] == val {
                run += 1
            }

            if val == 0 {
                var remaining = run
                while remaining > 0 {
                    if remaining >= 11 {
                        let chunk = min(138, remaining)
                        tokens.append(CLToken(symbol: 18, extraBits: 7, extraValue: chunk - 11))
                        remaining -= chunk
                    } else if remaining >= 3 {
                        let chunk = min(10, remaining)
                        tokens.append(CLToken(symbol: 17, extraBits: 3, extraValue: chunk - 3))
                        remaining -= chunk
                    } else {
                        tokens.append(CLToken(symbol: 0, extraBits: 0, extraValue: 0))
                        remaining -= 1
                    }
                }
            } else {
                // Emit first value directly unless it matches prevNonZero AND run >= 3
                var remaining = run
                if val != prevNonZero || remaining < 3 {
                    tokens.append(CLToken(symbol: val, extraBits: 0, extraValue: 0))
                    prevNonZero = val
                    remaining -= 1
                }
                while remaining > 0 {
                    if remaining >= 3 {
                        let chunk = min(6, remaining)
                        tokens.append(CLToken(symbol: 16, extraBits: 2, extraValue: chunk - 3))
                        remaining -= chunk
                    } else {
                        tokens.append(CLToken(symbol: val, extraBits: 0, extraValue: 0))
                        remaining -= 1
                    }
                }
            }
            i += run
        }
        return tokens
    }

    // MARK: - Length-Limited Canonical Huffman Builder

    private final class HuffNode {
        let weight: Int
        let symbol: Int
        let left: HuffNode?
        let right: HuffNode?

        init(weight: Int, symbol: Int, left: HuffNode? = nil, right: HuffNode? = nil) {
            self.weight = weight
            self.symbol = symbol
            self.left = left
            self.right = right
        }
    }

    static func computeLengthLimitedHuffman(frequencies: [Int], alphabetSize: Int, maxLength: Int) -> [Int] {
        var active: [(symbol: Int, freq: Int)] = []
        for s in 0..<min(frequencies.count, alphabetSize) where frequencies[s] > 0 {
            active.append((s, frequencies[s]))
        }
        guard active.count >= 2 else {
            var res = [Int](repeating: 0, count: alphabetSize)
            if let only = active.first { res[only.symbol] = 1 }
            return res
        }

        // Standard Huffman tree; if depth exceeds maxLength, scale/boost tiny frequencies and retry
        var scale = 1
        while true {
            var nodes: [HuffNode] = active.map { item in
                let adjusted = max(1, (item.freq + scale - 1) / scale)
                return HuffNode(weight: adjusted, symbol: item.symbol)
            }
            while nodes.count > 1 {
                nodes.sort {
                    if $0.weight != $1.weight { return $0.weight < $1.weight }
                    return $0.symbol < $1.symbol
                }
                let a = nodes.removeFirst()
                let b = nodes.removeFirst()
                nodes.append(HuffNode(weight: a.weight + b.weight, symbol: min(a.symbol, b.symbol), left: a, right: b))
            }

            var lengths = [Int](repeating: 0, count: alphabetSize)
            var maxDepth = 0
            func walk(_ node: HuffNode, depth: Int) {
                if let l = node.left, let r = node.right {
                    walk(l, depth: depth + 1)
                    walk(r, depth: depth + 1)
                } else {
                    lengths[node.symbol] = max(1, depth)
                    if depth > maxDepth { maxDepth = depth }
                }
            }
            if let root = nodes.first {
                walk(root, depth: 0)
            }
            if maxDepth <= maxLength {
                return lengths
            }
            // Flattening frequencies monotonically lowers max tree depth until all weights equalize (<= ceil(log2(256)) = 8 <= maxLength)
            if scale >= 1_000_000_000 {
                // Guaranteed flat fallback: equal weights yield balanced tree of depth <= 8 (or <= 5 for 19 CL symbols)
                var eqNodes = active.map { HuffNode(weight: 1, symbol: $0.symbol) }
                while eqNodes.count > 1 {
                    let a = eqNodes.removeFirst()
                    let b = eqNodes.removeFirst()
                    eqNodes.append(HuffNode(weight: a.weight + b.weight, symbol: min(a.symbol, b.symbol), left: a, right: b))
                }
                var flat = [Int](repeating: 0, count: alphabetSize)
                func walkFlat(_ node: HuffNode, depth: Int) {
                    if let l = node.left, let r = node.right {
                        walkFlat(l, depth: depth + 1)
                        walkFlat(r, depth: depth + 1)
                    } else {
                        flat[node.symbol] = max(1, depth)
                    }
                }
                if let root = eqNodes.first { walkFlat(root, depth: 0) }
                return flat
            }
            scale *= 2
        }
    }

    static func canonicalReversedCodes(lengths: [Int]) -> [UInt32] {
        let maxLen = lengths.max() ?? 0
        guard maxLen > 0 else { return [UInt32](repeating: 0, count: lengths.count) }

        var blCount = [Int](repeating: 0, count: maxLen + 1)
        for l in lengths where l > 0 {
            blCount[l] += 1
        }

        var nextCode = [UInt32](repeating: 0, count: maxLen + 1)
        var code: UInt32 = 0
        for bits in 1...maxLen {
            code = (code + UInt32(blCount[bits - 1])) << 1
            nextCode[bits] = code
        }

        var reversed = [UInt32](repeating: 0, count: lengths.count)
        for sym in 0..<lengths.count {
            let len = lengths[sym]
            if len > 0 {
                let canonical = nextCode[len]
                nextCode[len] += 1
                reversed[sym] = reverseBits(canonical, count: len)
            }
        }
        return reversed
    }

    private static func reverseBits(_ value: UInt32, count: Int) -> UInt32 {
        var v = value
        var r: UInt32 = 0
        for _ in 0..<count {
            r = (r << 1) | (v & 1)
            v >>= 1
        }
        return r
    }
}
