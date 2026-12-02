import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import ImageProcessingKit
import UniformTypeIdentifiers

struct DecodedImage: @unchecked Sendable {
    let buffer: PixelBuffer
    let colorSpace: CGColorSpace
}

enum ImageCodecError: LocalizedError {
    case unreadable(String)
    case conversionFailed
    case cannotCreateImage
    case cannotWrite(String)

    var errorDescription: String? {
        switch self {
        case let .unreadable(name): return "\u{201C}\(name)\u{201D} could not be opened as an image."
        case .conversionFailed: return "The image could not be converted to 8-bit RGBA."
        case .cannotCreateImage: return "The processed pixels could not be turned into an image."
        case let .cannotWrite(name): return "\u{201C}\(name)\u{201D} could not be written."
        }
    }
}

enum ImageCodec {
    private static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)

    private static var sRGB: CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    static func decode(_ url: URL) throws -> DecodedImage {
        let name = url.lastPathComponent
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImageCodecError.unreadable(name) }

        var candidates: [CGColorSpace] = []
        if let embedded = cgImage.colorSpace, embedded.model == .rgb {
            candidates.append(embedded)
        }
        candidates.append(sRGB)

        var decoded: (buffer: PixelBuffer, colorSpace: CGColorSpace)?
        for candidate in candidates {
            if let buffer = straightRGBA(from: cgImage, colorSpace: candidate) {
                decoded = (buffer, candidate)
                break
            }
        }
        guard let decoded = decoded else { throw ImageCodecError.conversionFailed }

        var orientation = ImageOrientation.up
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let raw = properties[kCGImagePropertyOrientation] as? NSNumber,
           let stored = ImageOrientation(rawValue: raw.intValue) {
            orientation = stored
        }

        return DecodedImage(buffer: decoded.buffer.uprighted(from: orientation), colorSpace: decoded.colorSpace)
    }

    private static func straightRGBA(from cgImage: CGImage, colorSpace: CGColorSpace) -> PixelBuffer? {
        var format = vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: bitmapInfo,
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )
        var converted = vImage_Buffer()
        let status = vImageBuffer_InitWithCGImage(&converted, &format, nil, cgImage, vImage_Flags(kvImageNoFlags))
        guard let base = converted.data else { return nil }
        defer { free(base) }
        guard status == kvImageNoError else { return nil }

        let width = Int(converted.width)
        let height = Int(converted.height)
        let rowLength = width * 4
        let rowStride = converted.rowBytes
        var packed = Data(count: rowLength * height)
        packed.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            guard let destinationBase = destination.baseAddress else { return }
            for row in 0..<height {
                memcpy(destinationBase + row * rowLength, base + row * rowStride, rowLength)
            }
        }
        return PixelBuffer(width: width, height: height, data: packed)
    }

    static func makeImage(from buffer: PixelBuffer, colorSpace: CGColorSpace) -> CGImage? {
        guard let provider = CGDataProvider(data: buffer.data as CFData) else { return nil }
        return CGImage(
            width: buffer.width,
            height: buffer.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: buffer.width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    static func write(_ image: CGImage, to url: URL) throws {
        var type = UTType.png
        if let requested = UTType(filenameExtension: url.pathExtension),
           requested == .jpeg || requested == .tiff {
            type = requested
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw ImageCodecError.cannotWrite(url.lastPathComponent)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageCodecError.cannotWrite(url.lastPathComponent)
        }
    }
}
