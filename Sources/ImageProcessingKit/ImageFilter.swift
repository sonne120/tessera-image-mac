import Foundation

public struct TileRect: Hashable, Sendable {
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

public enum ImageTransform: Int32, Hashable, Sendable, CaseIterable {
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

public enum ImageFilter: Hashable, Sendable {
    case blur(radius: Int)
    case resize
    case grayscale
    case sharpen(amount: Double, radius: Double, threshold: Int)
    case composite
    case blurDirect(radius: Int)
    case resizeDirect(width: Int, height: Int)
    case resizeTiled(width: Int, height: Int)
    case brightnessContrast(brightness: Int, contrast: Double)
    case invert
    case sepia
    case sobel
    case tint(red: Int, green: Int, blue: Int, amount: Double)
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
        case .blur: return "Blur"
        case .resize: return "Resize"
        case .grayscale: return "Grayscale"
        case .sharpen: return "Sharpen"
        case .composite: return "Composite"
        case .blurDirect: return "Blur (direct)"
        case .resizeDirect: return "Resize (direct)"
        case .resizeTiled: return "Resize"
        case .brightnessContrast: return "Brightness / Contrast"
        case .invert: return "Invert"
        case .sepia: return "Sepia"
        case .sobel: return "Sobel"
        case .tint: return "Color Tint"
        case let .transform(transform): return transform.title
        case .crop: return "Crop"
        }
    }

    public var isDirect: Bool {
        switch self {
        case .blurDirect, .resizeDirect, .transform, .crop: return true
        case .blur, .resize, .resizeTiled, .grayscale, .sharpen, .composite,
             .brightnessContrast, .invert, .sepia, .sobel, .tint: return false
        }
    }

    public var grid: TileGrid {
        switch self {
        case .sharpen, .sobel, .tint, .blurDirect, .resizeDirect, .transform, .crop: return .wholeImage
        case .blur, .resize, .resizeTiled, .grayscale, .composite, .brightnessContrast, .invert, .sepia: return .standard
        }
    }

    var resizesTiles: Bool {
        switch self {
        case .resize, .resizeTiled, .composite: return true
        case .blur, .grayscale, .sharpen, .blurDirect, .resizeDirect,
             .brightnessContrast, .invert, .sepia, .sobel, .tint, .transform, .crop: return false
        }
    }
}
