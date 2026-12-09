import Foundation
import ImageProcessingKit

struct FilterRecipe: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    var filters: [ImageFilter]
    var isBuiltIn: Bool = false

    /// The steps in order, e.g. "Sepia → Color Tint → Vignette".
    var stepsSummary: String {
        filters.map(\.title).joined(separator: " \u{2192} ")
    }

    static let builtIn: [FilterRecipe] = [
        FilterRecipe(
            name: "Warm Vintage",
            filters: [
                .sepia,
                .tint(red: 255, green: 210, blue: 140, amount: 0.2),
                .brightnessContrast(brightness: 6, contrast: 1.12),
                .vignette(strength: 0.45, radius: 0.7),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "High-Contrast B&W",
            filters: [
                .grayscale,
                .brightnessContrast(brightness: 4, contrast: 1.45),
                .filmGrain(amount: 0.18, seed: 7),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "Soft Portrait",
            filters: [
                .bilateral(spatialSigma: 4.0, rangeSigma: 28.0),
                .vignette(strength: 0.3, radius: 0.8),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "Edge Blueprint",
            filters: [
                .sobelSeamless,
                .invert,
                .tint(red: 40, green: 110, blue: 220, amount: 0.55),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "Vivid Pop",
            filters: [
                .hueSaturation(hue: 0, saturation: 1.35),
                .levelsGamma(blackPoint: 8, whitePoint: 245, gamma: 1.1),
                .sharpenSeamless(amount: 1.2, radius: 2.0, threshold: 4),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "Dreamy Glow",
            filters: [
                .gaussianBlur(sigma: 2.5),
                .levelsGamma(blackPoint: 0, whitePoint: 235, gamma: 1.2),
                .hueSaturation(hue: 0, saturation: 1.15),
                .vignette(strength: 0.25, radius: 0.85),
            ],
            isBuiltIn: true
        ),
        FilterRecipe(
            name: "Cool Matte",
            filters: [
                .hueSaturation(hue: -8, saturation: 0.8),
                .brightnessContrast(brightness: 12, contrast: 0.88),
                .tint(red: 90, green: 140, blue: 255, amount: 0.12),
            ],
            isBuiltIn: true
        ),
    ]
}

/// Effects that can be chained in the FX Stack. Unlike colour layers they cannot be merged:
/// each one is its own pass over the image, in the order it was switched on.
enum FXStackLayer: String, CaseIterable, Identifiable {
    case blur = "Blur"
    case gaussianBlur = "Gaussian Blur"
    case bilateral = "Bilateral Filter"
    case sharpen = "Sharpen"
    case sobel = "Sobel Edges"
    case vignette = "Vignette"
    case filmGrain = "Film Grain"

    var id: String { rawValue }
}

enum ColorStackLayer: String, CaseIterable, Identifiable {
    case grayscale = "Grayscale"
    case sepia = "Sepia"
    case invert = "Invert"
    case brightnessContrast = "Brightness / Contrast"
    case hueSaturation = "Hue / Saturation"
    case tint = "Color Tint"
    case levels = "Levels / Gamma"

    var id: String { rawValue }
}
