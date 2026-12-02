import ImageProcessingKit

enum BenchmarkOperation: String, CaseIterable, Identifiable {
    case blur = "Blur"
    case resize = "Resize"
    case grayscale = "Grayscale"
    case sharpen = "Sharpen"
    case composite = "Composite"
    case brightnessContrast = "Brightness / Contrast"
    case invert = "Invert"
    case sepia = "Sepia"
    case sobel = "Sobel"
    case tint = "Color Tint"

    var id: String { rawValue }

    var hasDirectCall: Bool { self == .blur || self == .resize }
}

struct BenchmarkRow: Identifiable {
    static let repeats = 5
    static let grids = [
        TileGrid(rows: 1, cols: 1), TileGrid(rows: 1, cols: 2), TileGrid(rows: 2, cols: 2),
        TileGrid(rows: 2, cols: 4), TileGrid(rows: 4, cols: 4), TileGrid(rows: 4, cols: 8),
        TileGrid(rows: 8, cols: 8), TileGrid(rows: 8, cols: 16), TileGrid(rows: 16, cols: 16),
    ]

    let id: Int
    let entry: BenchmarkEntry

    var label: String {
        guard let grid = entry.grid else { return "Direct" }
        return "\(grid.rows) \u{00D7} \(grid.cols)"
    }

    var tilesText: String {
        guard let grid = entry.grid else { return "one thread" }
        return "\(grid.tileCount) \(grid.tileCount == 1 ? "tile" : "tiles")"
    }
}
