import CoreGraphics
import ImageProcessingKit
import SwiftUI

struct TilePlayback {
    enum TileState {
        case queued
        case working
        case done(secondsAgo: Double)
    }

    struct Cell {
        var worker: Int?
        var start: UInt64?
        var end: UInt64?
        var image: CGImage?
    }

    struct Replay {
        let start: Date
        let origin: Double
        let rate: Double
        let slowdown: Double
    }

    let id = UUID()
    let title: String
    let tint: Color
    let rects: [TileRect]
    let workersUsed: Int
    let isDirect: Bool
    let before: CGImage
    var cells: [Cell]
    var liveStart = Date()
    var replay: Replay?
    var milliseconds: Double?

    func playhead(at date: Date) -> Double {
        if let replay {
            return replay.origin + max(0, date.timeIntervalSince(replay.start)) * replay.rate
        }
        return max(0, date.timeIntervalSince(liveStart)) * 1_000_000_000
    }

    func state(of cell: Cell, at playhead: Double) -> TileState {
        guard let start = cell.start, Double(start) <= playhead || replay == nil else { return .queued }
        guard let end = cell.end, Double(end) <= playhead || replay == nil else { return .working }
        let rate = replay?.rate ?? 1_000_000_000
        return .done(secondsAgo: max(0, playhead - Double(end)) / rate)
    }

    mutating func load(_ runs: [TileRun], result: CGImage) {
        for run in runs where cells.indices.contains(run.index) {
            let out = run.outputRect
            cells[run.index] = Cell(
                worker: run.worker,
                start: run.startNanoseconds,
                end: run.endNanoseconds,
                image: out.isEmpty ? nil : result.cropping(to: CGRect(x: out.x, y: out.y, width: out.width, height: out.height))
            )
        }
    }

    mutating func startReplay(duration: Double) {
        let first = Double(cells.compactMap(\.start).min() ?? 0)
        let last = Double(cells.compactMap(\.end).max() ?? 0)
        let length = max(last - first, 1)
        let rate = length / (duration * 0.92)
        replay = Replay(
            start: Date(),
            origin: first - rate * duration * 0.08,
            rate: rate,
            slowdown: 1_000_000_000 / rate
        )
    }
}
