import Foundation

public struct PixelBuffer: Equatable, Sendable {
    public static let channels = 4

    public let width: Int
    public let height: Int
    public let data: Data

    public init?(width: Int, height: Int, data: Data) {
        guard width > 0, height > 0, data.count == width * height * PixelBuffer.channels else {
            return nil
        }
        self.width = width
        self.height = height
        self.data = data
    }

    public var byteCount: Int { data.count }
}

public enum ImageOrientation: Int, Sendable {
    case up = 1
    case upMirrored = 2
    case down = 3
    case downMirrored = 4
    case leftMirrored = 5
    case right = 6
    case rightMirrored = 7
    case left = 8

    var swapsAxes: Bool { rawValue >= 5 }
}

extension PixelBuffer {
    public func uprighted(from orientation: ImageOrientation) -> PixelBuffer {
        if orientation == .up { return self }

        let srcW = width
        let srcH = height
        let dstW = orientation.swapsAxes ? srcH : srcW
        let dstH = orientation.swapsAxes ? srcW : srcH
        var output = Data(count: dstW * dstH * 4)

        data.withUnsafeBytes { (srcRaw: UnsafeRawBufferPointer) in
            output.withUnsafeMutableBytes { (dstRaw: UnsafeMutableRawBufferPointer) in
                for y in 0..<dstH {
                    for x in 0..<dstW {
                        let sx: Int
                        let sy: Int
                        switch orientation {
                        case .up:            sx = x;            sy = y
                        case .upMirrored:    sx = srcW - 1 - x; sy = y
                        case .down:          sx = srcW - 1 - x; sy = srcH - 1 - y
                        case .downMirrored:  sx = x;            sy = srcH - 1 - y
                        case .leftMirrored:  sx = y;            sy = x
                        case .right:         sx = y;            sy = srcH - 1 - x
                        case .rightMirrored: sx = srcW - 1 - y; sy = srcH - 1 - x
                        case .left:          sx = srcW - 1 - y; sy = x
                        }
                        let pixel = srcRaw.loadUnaligned(fromByteOffset: (sy * srcW + sx) * 4, as: UInt32.self)
                        dstRaw.storeBytes(of: pixel, toByteOffset: (y * dstW + x) * 4, as: UInt32.self)
                    }
                }
            }
        }

        return PixelBuffer(width: dstW, height: dstH, data: output)!
    }
}
