import CoreGraphics
import Foundation
import ImageProcessingKit

struct HistoryStep: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    let buffer: PixelBuffer
    let image: CGImage
    let milliseconds: Double?
    var grid: TileGrid? = nil
    var tiles: [TileRun] = []
    var summary: TileSummary? = nil
    var isDirect = false
    var before: CGImage? = nil

    var canReplay: Bool { before != nil && grid != nil && !tiles.isEmpty }

    var workText: String? {
        guard let grid else { return nil }
        if isDirect { return "calling thread" }
        let workers = summary?.workersUsed ?? 0
        let tileText = "\(grid.tileCount) \(grid.tileCount == 1 ? "tile" : "tiles")"
        return "\(tileText) \u{00B7} \(workers) \(workers == 1 ? "worker" : "workers")"
    }

    var sizeText: String { "\(buffer.width) \u{00D7} \(buffer.height)" }

    var timingText: String? {
        guard let milliseconds else { return nil }
        return String(format: "%.1f ms", milliseconds)
    }
}

struct DocumentTab: Identifiable {
    let id = UUID()
    var url: URL?
    var fileName: String
    var steps: [HistoryStep]
    var cursor = 0
    var colorSpace: CGColorSpace
    var zoom: CGFloat?
    var showOriginal = false
    var compare = false
    var comparePosition: CGFloat = 0.5

    var currentStep: HistoryStep? {
        steps.indices.contains(cursor) ? steps[cursor] : nil
    }

    var displayedImage: CGImage? {
        showOriginal ? steps.first?.image : currentStep?.image
    }

    var canUndo: Bool { cursor > 0 }
    var canRedo: Bool { cursor < steps.count - 1 }
    var canCompare: Bool { !steps.isEmpty && cursor > 0 }

    var compareImage: CGImage? {
        guard compare, canCompare, !showOriginal else { return nil }
        return steps.first?.image
    }

    var suggestedExportName: String {
        let base = (fileName as NSString).deletingPathExtension
        return "\(base.isEmpty ? "image" : base)-processed.png"
    }

    mutating func push(_ step: HistoryStep, maxSteps: Int) {
        if cursor + 1 < steps.count {
            steps.removeSubrange((cursor + 1)..<steps.count)
        }
        steps.append(step)
        if steps.count > maxSteps {
            steps.remove(at: 1)
        }
        cursor = steps.count - 1
    }

    mutating func undo() {
        guard canUndo else { return }
        cursor -= 1
    }

    mutating func redo() {
        guard canRedo else { return }
        cursor += 1
    }

    mutating func jump(to index: Int) {
        guard steps.indices.contains(index) else { return }
        showOriginal = false
        cursor = index
    }
}
