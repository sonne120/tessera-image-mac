import Foundation

public struct TileRect: Hashable, Sendable, Codable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isEmpty: Bool { width <= 0 || height <= 0 }
}

public struct TileGrid: Hashable, Sendable {
    public let rows: Int
    public let cols: Int

    public init(rows: Int, cols: Int) {
        self.rows = rows
        self.cols = cols
    }

    public var tileCount: Int { rows * cols }

    public static let maxDimension = 64

    public var isValid: Bool {
        (1...TileGrid.maxDimension).contains(rows) && (1...TileGrid.maxDimension).contains(cols)
    }

    public static let standard = TileGrid(rows: 4, cols: 8)

    public static let wholeImage = TileGrid(rows: 1, cols: 1)
}

public enum ImageTransform: Int32, Hashable, Sendable, CaseIterable, Codable {
    case rotateRight = 0
    case rotate180 = 1
    case rotateLeft = 2
    case flipHorizontal = 3
    case flipVertical = 4

    public var title: String {
        switch self {
        case .rotateRight: return "Rotate Right"
        case .rotate180: return "Rotate 180\u{00B0}"
        case .rotateLeft: return "Rotate Left"
        case .flipHorizontal: return "Flip Horizontal"
        case .flipVertical: return "Flip Vertical"
        }
    }
}

public enum ImageFilter: Hashable, Sendable, Codable {
    case blur(radius: Int)
    case blurSeamless(radius: Int)
    case resize
    case grayscale
    case sharpen(amount: Double, radius: Double, threshold: Int)
    case sharpenSeamless(amount: Double, radius: Double, threshold: Int)
    case blurDirect(radius: Int)
    case resizeDirect(width: Int, height: Int)
    case resizeTiled(width: Int, height: Int)
    case brightnessContrast(brightness: Int, contrast: Double)
    case invert
    case sepia
    case sobel
    case sobelSeamless
    case tint(red: Int, green: Int, blue: Int, amount: Double)
    case hueSaturation(hue: Double, saturation: Double)
    case gaussianBlur(sigma: Double)
    case bilateral(spatialSigma: Double, rangeSigma: Double)
    case levelsGamma(blackPoint: Int, whitePoint: Int, gamma: Double)
    case vignette(strength: Double, radius: Double)
    case filmGrain(amount: Double, seed: UInt32)
    case colorMatrix([Double])
    case colorMatrixBlur([Double], radius: Int)
    /// Colour matrix, then gamma, then an optional seamless blur (`blurRadius` 0 = none), in one tiled pass.
    case colorMatrixGamma([Double], gamma: Double, blurRadius: Int)
    case transform(ImageTransform)
    case crop(TileRect)

    public static let brightnessRange = -255...255
    public static let contrastRange = 0.0...4.0
    public static let tintChannelRange = 0...255
    public static let tintAmountRange = 0.0...1.0
    public static let defaultTintAmount = 0.35

    public static let defaultBlurRadius = 20
    public static let defaultSharpenAmount = 2.2
    public static let defaultSharpenRadius = 6.0
    public static let defaultSharpenThreshold = 12

    public static let resizeTarget = 300

    public var title: String {
        switch self {
        case .blur, .blurSeamless: return "Blur"
        case .resize: return "Resize"
        case .grayscale: return "Grayscale"
        case .sharpen, .sharpenSeamless: return "Sharpen"
        case .blurDirect: return "Blur (direct)"
        case .resizeDirect: return "Resize (direct)"
        case .resizeTiled: return "Resize"
        case .brightnessContrast: return "Brightness / Contrast"
        case .invert: return "Invert"
        case .sepia: return "Sepia"
        case .sobel, .sobelSeamless: return "Sobel"
        case .tint: return "Color Tint"
        case .hueSaturation: return "Hue / Saturation"
        case .gaussianBlur: return "Gaussian Blur"
        case .bilateral: return "Bilateral Filter"
        case .levelsGamma: return "Levels / Gamma"
        case .vignette: return "Vignette"
        case .filmGrain: return "Film Grain"
        case .colorMatrix: return "Color Stack"
        case .colorMatrixBlur: return "Color Stack + Blur"
        case let .colorMatrixGamma(_, _, blurRadius):
            return blurRadius > 0 ? "Color Stack + Gamma + Blur" : "Color Stack + Gamma"
        case let .transform(transform): return transform.title
        case .crop: return "Crop"
        }
    }

    public var isDirect: Bool {
        switch self {
        case .blurDirect, .resizeDirect, .transform, .crop: return true
        case .blur, .blurSeamless, .resize, .resizeTiled, .grayscale, .sharpen, .sharpenSeamless,
             .brightnessContrast, .invert, .sepia, .sobel, .sobelSeamless, .tint,
             .hueSaturation, .gaussianBlur, .bilateral, .levelsGamma, .vignette, .filmGrain,
             .colorMatrix, .colorMatrixBlur, .colorMatrixGamma: return false
        }
    }

    public var grid: TileGrid {
        switch self {
        case .blurDirect, .resizeDirect, .transform, .crop: return .wholeImage
        case .blur, .blurSeamless, .sharpen, .sharpenSeamless, .sobel, .sobelSeamless, .tint,
             .resize, .resizeTiled, .grayscale, .brightnessContrast, .invert, .sepia,
             .hueSaturation, .gaussianBlur, .bilateral, .levelsGamma, .vignette, .filmGrain,
             .colorMatrix, .colorMatrixBlur, .colorMatrixGamma: return .standard
        }
    }

    var resizesTiles: Bool {
        switch self {
        case .resize, .resizeTiled: return true
        case .blur, .blurSeamless, .grayscale, .sharpen, .sharpenSeamless, .blurDirect, .resizeDirect,
             .brightnessContrast, .invert, .sepia, .sobel, .sobelSeamless, .tint,
             .hueSaturation, .gaussianBlur, .bilateral, .levelsGamma, .vignette, .filmGrain,
             .colorMatrix, .colorMatrixBlur, .colorMatrixGamma, .transform, .crop: return false
        }
    }
}
