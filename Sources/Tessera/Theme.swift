import ImageProcessingKit
import SwiftUI

enum Theme {
    static let appName = "tessera-image-mac"

    static let accent = Color(red: 0.45, green: 0.58, blue: 1.00)

    static let canvasTop = Color(red: 0.110, green: 0.115, blue: 0.135)
    static let canvasBottom = Color(red: 0.060, green: 0.063, blue: 0.075)
    static let panel = Color(red: 0.098, green: 0.102, blue: 0.120)
    static let bar = Color(red: 0.082, green: 0.086, blue: 0.102)

    static let card = Color.white.opacity(0.045)
    static let cardHover = Color.white.opacity(0.075)
    static let stroke = Color.white.opacity(0.085)
    static let hairline = Color.white.opacity(0.07)

    static let blur = Color(red: 0.38, green: 0.62, blue: 1.00)
    static let resize = Color(red: 0.27, green: 0.82, blue: 0.74)
    static let grayscale = Color(red: 0.72, green: 0.74, blue: 0.80)
    static let sharpen = Color(red: 1.00, green: 0.66, blue: 0.30)
    static let composite = Color(red: 0.74, green: 0.52, blue: 1.00)
    static let tone = Color(red: 1.00, green: 0.84, blue: 0.36)
    static let invert = Color(red: 0.96, green: 0.48, blue: 0.62)
    static let sepia = Color(red: 0.80, green: 0.62, blue: 0.42)
    static let sobel = Color(red: 0.52, green: 0.88, blue: 0.52)
    static let transform = Color(red: 0.44, green: 0.80, blue: 0.98)
    static let crop = Color(red: 1.00, green: 0.58, blue: 0.42)

    static func worker(_ index: Int?) -> Color {
        guard let index else { return accent }
        let hue = (0.58 + Double(index) * 0.618_033_988_75).truncatingRemainder(dividingBy: 1)
        return Color(hue: hue, saturation: 0.62, brightness: 1.0)
    }
}

extension ImageFilter {
    var symbol: String {
        switch self {
        case .blur, .blurSeamless, .blurDirect: return "drop.fill"
        case .resize, .resizeDirect, .resizeTiled: return "arrow.down.right.and.arrow.up.left"
        case .grayscale: return "circle.lefthalf.filled"
        case .sharpen, .sharpenSeamless: return "sparkles"
        case .brightnessContrast: return "sun.max.fill"
        case .invert: return "circle.righthalf.filled"
        case .sepia: return "camera.filters"
        case .sobel, .sobelSeamless: return "square.dashed"
        case .tint: return "paintbrush.fill"
        case .hueSaturation: return "paintpalette.fill"
        case .gaussianBlur: return "aqi.medium"
        case .bilateral: return "wand.and.stars"
        case .levelsGamma: return "chart.bar.fill"
        case .vignette: return "circle.dashed"
        case .filmGrain: return "sparkles.rectangle.stack"
        case .colorMatrix: return "slider.horizontal.3"
        case .colorMatrixBlur: return "drop.halffull"
        case .colorMatrixGamma: return "slider.horizontal.3"
        case let .transform(transform): return transform.symbol
        case .crop: return "crop"
        }
    }

    var tint: Color {
        switch self {
        case .blur, .blurSeamless, .blurDirect: return Theme.blur
        case .resize, .resizeDirect, .resizeTiled: return Theme.resize
        case .grayscale: return Theme.grayscale
        case .sharpen, .sharpenSeamless: return Theme.sharpen
        case .brightnessContrast: return Theme.tone
        case .invert: return Theme.invert
        case .sepia: return Theme.sepia
        case .sobel, .sobelSeamless: return Theme.sobel
        case .tint, .colorMatrix, .colorMatrixBlur, .colorMatrixGamma: return Theme.accent
        case .hueSaturation: return Theme.composite
        case .gaussianBlur: return Theme.blur
        case .bilateral: return Theme.sharpen
        case .levelsGamma: return Theme.tone
        case .vignette: return Theme.sepia
        case .filmGrain: return Theme.grayscale
        case .transform: return Theme.transform
        case .crop: return Theme.crop
        }
    }
}

extension ImageTransform {
    var symbol: String {
        switch self {
        case .rotateRight: return "rotate.right"
        case .rotate180: return "arrow.triangle.2.circlepath"
        case .rotateLeft: return "rotate.left"
        case .flipHorizontal: return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .flipVertical: return "arrow.up.and.down.righttriangle.up.righttriangle.down"
        }
    }

    static let displayOrder: [ImageTransform] = [.rotateLeft, .rotateRight, .rotate180, .flipHorizontal, .flipVertical]
}
