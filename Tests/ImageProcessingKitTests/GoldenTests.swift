import XCTest
@testable import ImageProcessingKit

final class GoldenTests: XCTestCase {
    static let width = 257
    static let height = 131

    static func makeSource() -> PixelBuffer {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt32 = 0x1234_5678
        for index in bytes.indices {
            state = state &* 1_664_525 &+ 1_013_904_223
            bytes[index] = UInt8(truncatingIfNeeded: state >> 24)
        }
        return PixelBuffer(width: width, height: height, data: Data(bytes))!
    }

    static func hash(_ buffer: PixelBuffer) -> String {
        var value: UInt64 = 1_469_598_103_934_665_603
        for byte in buffer.data {
            value ^= UInt64(byte)
            value = value &* 1_099_511_628_211
        }
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    private func run(_ filter: ImageFilter) throws -> PixelBuffer {
        try ImageProcessor.shared.applySynchronously(filter, to: Self.makeSource()).buffer
    }

    func testSourceImageMatchesReference() {
        XCTAssertEqual(Self.hash(Self.makeSource()), "172d6bf4421a81cc")
    }

    func testBlurWithQtRadius() throws {
        let out = try run(.blur(radius: 20))
        XCTAssertEqual(out.width, 257)
        XCTAssertEqual(out.height, 131)
        XCTAssertEqual(Self.hash(out), "c72e7dbece3441ac")
    }

    func testBlurWithOtherRadius() throws {
        XCTAssertEqual(Self.hash(try run(.blur(radius: 3))), "d5a4654cde344717")
    }

    func testResize() throws {
        let out = try run(.resize)
        XCTAssertEqual(out.width, 300)
        XCTAssertEqual(out.height, 300)
        XCTAssertEqual(Self.hash(out), "51c46df4d1e6bc5b")
    }

    func testGrayscale() throws {
        XCTAssertEqual(Self.hash(try run(.grayscale)), "63e5ccf0cd37abf5")
    }

    func testSharpenWithQtDefaults() throws {
        let out = try run(.sharpen(amount: 2.2, radius: 6.0, threshold: 12))
        XCTAssertEqual(out.width, 257)
        XCTAssertEqual(out.height, 131)
        XCTAssertEqual(Self.hash(out), "8b4eacee4d027c9c")
    }

    func testComposite() throws {
        let out = try run(.composite)
        XCTAssertEqual(out.width, 300)
        XCTAssertEqual(out.height, 300)
        XCTAssertEqual(Self.hash(out), "940d21d0e1dedff8")
    }

    func testInputBufferIsNotModified() throws {
        let source = Self.makeSource()
        _ = try ImageProcessor.shared.applySynchronously(.grayscale, to: source)
        XCTAssertEqual(Self.hash(source), "172d6bf4421a81cc")
    }

    func testRepeatedCallsGiveTheSameBytes() throws {
        XCTAssertEqual(try run(.blur(radius: 20)), try run(.blur(radius: 20)))
    }

    func testAsyncEntryPoint() async throws {
        let result = try await ImageProcessor.shared.apply(.blur(radius: 20), to: Self.makeSource())
        XCTAssertEqual(Self.hash(result.buffer), "c72e7dbece3441ac")
        XCTAssertEqual(result.grid, .standard)
    }

    func testResizeRejectsImagesSmallerThanTheGrid() {
        let tiny = PixelBuffer(width: 5, height: 3, data: Data(count: 5 * 3 * 4))!
        XCTAssertThrowsError(try ImageProcessor.shared.applySynchronously(.resize, to: tiny)) { error in
            XCTAssertEqual(error as? ProcessingError, ProcessingError.imageTooSmall(minWidth: 8, minHeight: 4))
        }
        XCTAssertThrowsError(try ImageProcessor.shared.applySynchronously(.composite, to: tiny))
    }

    func testBlurAcceptsImagesSmallerThanTheGrid() throws {
        let tiny = PixelBuffer(width: 5, height: 3, data: Data(repeating: 7, count: 5 * 3 * 4))!
        let out = try ImageProcessor.shared.applySynchronously(.blur(radius: 20), to: tiny).buffer
        XCTAssertEqual(out, tiny)
    }

    func testNegativeBlurRadiusIsRejected() {
        XCTAssertThrowsError(try ImageProcessor.shared.applySynchronously(.blur(radius: -1), to: Self.makeSource()))
    }
}

final class ObservedTests: XCTestCase {
    private func observed(_ filter: ImageFilter, grid: TileGrid? = nil) throws -> ProcessingResult {
        try ImageProcessor.shared.applyObservedSynchronously(filter, to: GoldenTests.makeSource(), grid: grid)
    }

    private func plain(_ filter: ImageFilter, grid: TileGrid? = nil) throws -> PixelBuffer {
        try ImageProcessor.shared.applySynchronously(filter, to: GoldenTests.makeSource(), grid: grid).buffer
    }

    func testObservedOutputMatchesTheGoldenHashes() throws {
        let expected: [(ImageFilter, String)] = [
            (.blur(radius: 20), "c72e7dbece3441ac"),
            (.blur(radius: 3), "d5a4654cde344717"),
            (.resize, "51c46df4d1e6bc5b"),
            (.grayscale, "63e5ccf0cd37abf5"),
            (.sharpen(amount: 2.2, radius: 6.0, threshold: 12), "8b4eacee4d027c9c"),
            (.composite, "940d21d0e1dedff8"),
        ]
        for (filter, hash) in expected {
            XCTAssertEqual(GoldenTests.hash(try observed(filter).buffer), hash, filter.title)
        }
    }

    func testObservedOutputMatchesTheCAPIOnOtherGrids() throws {
        let filters: [ImageFilter] = [
            .blur(radius: 7), .resize, .grayscale, .composite,
            .sharpen(amount: 1.5, radius: 3.0, threshold: 4),
        ]
        for grid in [TileGrid(rows: 1, cols: 1), TileGrid(rows: 2, cols: 3), TileGrid(rows: 16, cols: 16)] {
            for filter in filters {
                XCTAssertEqual(try observed(filter, grid: grid).buffer, try plain(filter, grid: grid),
                               "\(filter.title) \(grid.rows)x\(grid.cols)")
            }
        }
    }

    func testGridChangesTheResult() throws {
        XCTAssertNotEqual(try plain(.blur(radius: 20), grid: TileGrid(rows: 2, cols: 2)), try plain(.blur(radius: 20)))
    }

    func testTraceDescribesEveryTile() throws {
        let result = try observed(.blur(radius: 20))
        let grid = TileGrid.standard
        XCTAssertEqual(result.grid, grid)
        XCTAssertEqual(result.tiles.map(\.index), Array(0..<32))

        let workers = ImageProcessor.workerCount
        XCTAssertGreaterThan(workers, 0)

        let plan = try XCTUnwrap(ImageProcessor.plan(width: GoldenTests.width, height: GoldenTests.height, grid: grid))
        XCTAssertEqual(plan.tiles.map(\.index), Array(0..<32))
        XCTAssertEqual(plan.workerCount, workers)
        XCTAssertEqual(plan.workersUsed, min(32, workers))

        var threadOfWorker: [Int: UInt64] = [:]
        for run in result.tiles {
            XCTAssertEqual(run.rect, plan.tiles[run.index].rect)
            XCTAssertEqual(run.outputRect, plan.tiles[run.index].outputRect)
            XCTAssertEqual(run.worker, plan.tiles[run.index].worker)
            XCTAssertEqual(run.worker, run.index % workers)
            XCTAssertLessThanOrEqual(run.startNanoseconds, run.endNanoseconds)
            XCTAssertEqual(run.durationNanoseconds, run.endNanoseconds - run.startNanoseconds)
            if let worker = run.worker {
                XCTAssertEqual(threadOfWorker[worker, default: run.threadID], run.threadID)
                threadOfWorker[worker] = run.threadID
            }
        }
        XCTAssertEqual(Set(threadOfWorker.values).count, threadOfWorker.count)

        XCTAssertEqual(result.tiles.reduce(0) { $0 + $1.rect.width * $1.rect.height }, GoldenTests.width * GoldenTests.height)

        let summary = try XCTUnwrap(result.summary)
        XCTAssertEqual(summary.finishedTiles, 32)
        XCTAssertEqual(summary.workerCount, workers)
        XCTAssertEqual(summary.workersUsed, Set(result.tiles.compactMap(\.worker)).count)
        XCTAssertEqual(summary.workNanoseconds, result.tiles.reduce(0) { $0 + $1.durationNanoseconds })
        let first = try XCTUnwrap(result.tiles.map(\.startNanoseconds).min())
        let last = try XCTUnwrap(result.tiles.map(\.endNanoseconds).max())
        XCTAssertEqual(summary.spanNanoseconds, last - first)
        XCTAssertEqual(summary.workersBusy, Double(summary.workNanoseconds) / Double(last - first), accuracy: 1e-9)
    }

    func testPlanFollowsTheSDKSplit() throws {
        let plan = try XCTUnwrap(ImageProcessor.plan(width: 257, height: 131, grid: .standard))
        XCTAssertEqual(plan.tiles[0].rect, TileRect(x: 0, y: 0, width: 32, height: 32))
        XCTAssertEqual(plan.tiles[7].rect, TileRect(x: 224, y: 0, width: 33, height: 32))
        XCTAssertEqual(plan.tiles[31].rect, TileRect(x: 224, y: 96, width: 33, height: 35))
        XCTAssertEqual(plan.tiles[9].outputRect, plan.tiles[9].rect)

        let resized = try XCTUnwrap(
            ImageProcessor.plan(width: 257, height: 131, grid: .standard, outputWidth: 300, outputHeight: 300)
        )
        XCTAssertEqual(resized.tiles[0].outputRect, TileRect(x: 0, y: 0, width: 37, height: 75))
        XCTAssertEqual(resized.tiles[31].outputRect, TileRect(x: 259, y: 225, width: 41, height: 75))
        XCTAssertEqual(resized.tiles[31].rect, plan.tiles[31].rect)

        XCTAssertNil(ImageProcessor.plan(width: 257, height: 131, grid: TileGrid(rows: 0, cols: 8)))
        XCTAssertNil(ImageProcessor.plan(width: 0, height: 131, grid: .standard))
    }

    func testEventsArriveBeforeTheCallReturns() throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var started = 0
            var finished = 0
        }
        let counter = Counter()
        _ = try ImageProcessor.shared.applyObservedSynchronously(.grayscale, to: GoldenTests.makeSource()) { event in
            counter.lock.lock()
            if event.phase == .started { counter.started += 1 } else { counter.finished += 1 }
            counter.lock.unlock()
        }
        XCTAssertEqual(counter.started, 32)
        XCTAssertEqual(counter.finished, 32)
    }

    private func assemble(_ filter: ImageFilter, grid: TileGrid) throws -> (assembled: PixelBuffer, result: PixelBuffer) {
        final class Canvas: @unchecked Sendable {
            let lock = NSLock()
            var tiles: [(TileRect, PixelBuffer)] = []
        }
        let canvas = Canvas()
        let result = try ImageProcessor.shared.applyObservedSynchronously(
            filter, to: GoldenTests.makeSource(), grid: grid, capturePixels: true
        ) { event in
            guard let pixels = event.pixels else { return }
            canvas.lock.lock()
            canvas.tiles.append((event.outputRect, pixels))
            canvas.lock.unlock()
        }

        let out = result.buffer
        var bytes = [UInt8](repeating: 0, count: out.byteCount)
        for (rect, pixels) in canvas.tiles {
            XCTAssertEqual(pixels.width, rect.width)
            XCTAssertEqual(pixels.height, rect.height)
            for row in 0..<rect.height {
                let from = pixels.data.startIndex + row * rect.width * 4
                let to = ((rect.y + row) * out.width + rect.x) * 4
                bytes.replaceSubrange(to..<(to + rect.width * 4), with: pixels.data[from..<(from + rect.width * 4)])
            }
        }
        return (PixelBuffer(width: out.width, height: out.height, data: Data(bytes))!, out)
    }

    func testTilePixelsAddUpToTheResult() throws {
        let filters: [ImageFilter] = [
            .blur(radius: 20), .grayscale, .resize, .composite,
            .sharpen(amount: 2.2, radius: 6.0, threshold: 12),
        ]
        for grid in [TileGrid.standard, TileGrid(rows: 3, cols: 5)] {
            for filter in filters {
                let (assembled, result) = try assemble(filter, grid: grid)
                XCTAssertEqual(assembled, result, "\(filter.title) \(grid.rows)x\(grid.cols)")
            }
        }
    }

    func testOutputRectsFollowTheGridOnTheOutputImage() throws {
        let grid = TileGrid(rows: 3, cols: 5)
        let result = try observed(.resize, grid: grid)
        let plan = try XCTUnwrap(
            ImageProcessor.plan(
                width: GoldenTests.width, height: GoldenTests.height, grid: grid, outputWidth: 300, outputHeight: 300
            )
        )
        for run in result.tiles {
            XCTAssertEqual(run.outputRect, plan.tiles[run.index].outputRect)
        }
        for run in try observed(.grayscale, grid: grid).tiles {
            XCTAssertEqual(run.outputRect, run.rect)
        }
    }

    func testCancelledBeforeTheStartRunsNoTile() {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var events = 0
        }
        let counter = Counter()
        let cancellation = ProcessingCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(
            try ImageProcessor.shared.applyObservedSynchronously(
                .composite, to: GoldenTests.makeSource(), cancellation: cancellation
            ) { _ in
                counter.lock.lock()
                counter.events += 1
                counter.lock.unlock()
            }
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(counter.events, 0)
    }

    func testCancellingSkipsTheRemainingTiles() throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var finished = 0
        }
        let grid = TileGrid(rows: 16, cols: 16)
        for filter in [ImageFilter.blur(radius: 20), .composite, .resize] {
            let counter = Counter()
            let cancellation = ProcessingCancellation()
            XCTAssertThrowsError(
                try ImageProcessor.shared.applyObservedSynchronously(
                    filter, to: GoldenTests.makeSource(), grid: grid, cancellation: cancellation
                ) { event in
                    cancellation.cancel()
                    if event.phase == .finished {
                        counter.lock.lock()
                        counter.finished += 1
                        counter.lock.unlock()
                    }
                }
            ) { error in
                XCTAssertTrue(error is CancellationError, filter.title)
            }
            XCTAssertLessThanOrEqual(counter.finished, ImageProcessor.workerCount, filter.title)
        }

        XCTAssertEqual(GoldenTests.hash(try observed(.blur(radius: 20)).buffer), "c72e7dbece3441ac")
    }

    func testTaskCancellationStopsTheCall() async throws {
        let task = Task {
            try await ImageProcessor.shared.applyObserved(.blur(radius: 20), to: GoldenTests.makeSource())
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testPlainCallsCarryNoTrace() throws {
        XCTAssertTrue(try ImageProcessor.shared.applySynchronously(.grayscale, to: GoldenTests.makeSource()).tiles.isEmpty)
    }
}

final class DirectTests: XCTestCase {
    private func run(_ filter: ImageFilter, grid: TileGrid? = nil) throws -> PixelBuffer {
        try ImageProcessor.shared.applySynchronously(filter, to: GoldenTests.makeSource(), grid: grid).buffer
    }

    func testDirectBlurEqualsTiledBlurWithOneTile() throws {
        XCTAssertEqual(try run(.blurDirect(radius: 20)), try run(.blur(radius: 20), grid: .wholeImage))
        XCTAssertNotEqual(try run(.blurDirect(radius: 20)), try run(.blur(radius: 20)))
    }

    func testDirectResizeEqualsTiledResizeWithOneTile() throws {
        XCTAssertEqual(try run(.resizeDirect(width: 300, height: 300)), try run(.resize, grid: .wholeImage))
    }

    func testDirectResizeToAnySize() throws {
        let out = try run(.resizeDirect(width: 123, height: 45))
        XCTAssertEqual(out.width, 123)
        XCTAssertEqual(out.height, 45)

        let same = try run(.resizeDirect(width: GoldenTests.width, height: GoldenTests.height))
        XCTAssertEqual(same, GoldenTests.makeSource())
    }

    func testDirectCallsIgnoreTheGridAndReportOneTile() throws {
        let result = try ImageProcessor.shared.applyObservedSynchronously(
            .blurDirect(radius: 5), to: GoldenTests.makeSource(), grid: TileGrid(rows: 3, cols: 3)
        )
        XCTAssertEqual(result.grid, .wholeImage)
        XCTAssertEqual(result.tiles.count, 1)
        XCTAssertNil(result.tiles[0].worker)
        XCTAssertEqual(result.tiles[0].rect, TileRect(x: 0, y: 0, width: GoldenTests.width, height: GoldenTests.height))
        XCTAssertEqual(result.tiles[0].outputRect, result.tiles[0].rect)
        XCTAssertEqual(result.summary?.workersUsed, 0)
        XCTAssertEqual(result.summary?.finishedTiles, 1)
        XCTAssertEqual(result.buffer, try run(.blurDirect(radius: 5)))
    }

    func testInvalidArgumentsAreRejected() {
        let source = GoldenTests.makeSource()
        let processor = ImageProcessor.shared
        XCTAssertThrowsError(try processor.applySynchronously(.resizeDirect(width: 0, height: 10), to: source)) { error in
            XCTAssertEqual(error as? ProcessingError, .invalidSize)
        }
        XCTAssertThrowsError(try processor.applySynchronously(.resizeDirect(width: 40_000, height: 40_000), to: source))
        XCTAssertThrowsError(try processor.applySynchronously(.blurDirect(radius: -1), to: source))
        for grid in [TileGrid(rows: 0, cols: 8), TileGrid(rows: 4, cols: 65)] {
            XCTAssertThrowsError(try processor.applySynchronously(.grayscale, to: source, grid: grid)) { error in
                XCTAssertEqual(error as? ProcessingError, .invalidGrid)
            }
            XCTAssertThrowsError(try processor.applyObservedSynchronously(.grayscale, to: source, grid: grid))
        }
    }
}

final class BenchmarkTests: XCTestCase {
    private let grids = [TileGrid(rows: 1, cols: 1), TileGrid(rows: 2, cols: 2), TileGrid(rows: 4, cols: 8)]

    func testBenchmarkFillsEveryRow() async throws {
        final class Updates: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
        }
        let updates = Updates()
        let source = GoldenTests.makeSource()
        let rows = try await ImageProcessor.shared.benchmark(
            .blur(radius: 20), on: source, grids: grids, includeDirect: true, repeats: 3
        ) { _ in
            updates.lock.lock()
            updates.count += 1
            updates.lock.unlock()
        }

        XCTAssertEqual(rows.map(\.grid), [grids[0], grids[1], grids[2], nil])
        XCTAssertEqual(updates.count, 4 * 3)
        for row in rows {
            XCTAssertEqual(row.status, .done)
            XCTAssertEqual(row.runs, 3)
            XCTAssertGreaterThan(try XCTUnwrap(row.bestMilliseconds), 0)
        }

        let best = try rows.map { try XCTUnwrap($0.bestMilliseconds) }
        let slowest = try XCTUnwrap(best.max())
        for (row, time) in zip(rows, best) {
            XCTAssertEqual(try XCTUnwrap(row.speedup), best[0] / time, accuracy: 1e-6)
            XCTAssertEqual(row.relative, time / slowest, accuracy: 1e-6)
        }
        XCTAssertEqual(rows[0].speedup, 1)
        XCTAssertEqual(rows[3].workersBusy, 1)

        let fastest = rows.enumerated().filter { $0.element.isFastest }.map(\.offset)
        XCTAssertEqual(fastest.count, 1)
        XCTAssertEqual(best[fastest[0]], best.prefix(3).min())

        XCTAssertEqual(GoldenTests.hash(source), "172d6bf4421a81cc")
    }

    func testRowsTheSDKCannotRunAreMarked() async throws {
        let rows = try await ImageProcessor.shared.benchmark(
            .grayscale, on: GoldenTests.makeSource(), grids: [grids[0]], includeDirect: true, repeats: 1
        )
        XCTAssertEqual(rows.map(\.status), [.done, .failed])
        XCTAssertNil(rows[1].bestMilliseconds)

        let tiny = PixelBuffer(width: 5, height: 3, data: Data(count: 5 * 3 * 4))!
        let resized = try await ImageProcessor.shared.benchmark(.resize, on: tiny, grids: grids, repeats: 1)
        XCTAssertEqual(resized.map(\.status), [.done, .done, .failed])
    }

    func testBenchmarkCanBeCancelled() async throws {
        let cancellation = ProcessingCancellation()
        do {
            _ = try await ImageProcessor.shared.benchmark(
                .grayscale, on: GoldenTests.makeSource(), grids: grids, repeats: 50, cancellation: cancellation
            ) { _ in cancellation.cancel() }
            XCTFail("expected a cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let after = try ImageProcessor.shared.applyObservedSynchronously(.blur(radius: 20), to: GoldenTests.makeSource())
        XCTAssertEqual(GoldenTests.hash(after.buffer), "c72e7dbece3441ac")
    }
}

final class PixelBufferTests: XCTestCase {
    private func numbered() -> PixelBuffer {
        var bytes = [UInt8]()
        for index in 0..<6 { bytes += [UInt8(index), 0, 0, 255] }
        return PixelBuffer(width: 3, height: 2, data: Data(bytes))!
    }

    private func reds(_ buffer: PixelBuffer) -> [UInt8] {
        stride(from: 0, to: buffer.data.count, by: 4).map { buffer.data[buffer.data.startIndex + $0] }
    }

    func testRejectsWrongByteCount() {
        XCTAssertNil(PixelBuffer(width: 2, height: 2, data: Data(count: 15)))
        XCTAssertNil(PixelBuffer(width: 0, height: 2, data: Data()))
    }

    func testUprightedCoversAllEightOrientations() {
        let source = numbered()
        let expected: [(ImageOrientation, Int, Int, [UInt8])] = [
            (.up, 3, 2, [0, 1, 2, 3, 4, 5]),
            (.upMirrored, 3, 2, [2, 1, 0, 5, 4, 3]),
            (.down, 3, 2, [5, 4, 3, 2, 1, 0]),
            (.downMirrored, 3, 2, [3, 4, 5, 0, 1, 2]),
            (.leftMirrored, 2, 3, [0, 3, 1, 4, 2, 5]),
            (.right, 2, 3, [3, 0, 4, 1, 5, 2]),
            (.rightMirrored, 2, 3, [5, 2, 4, 1, 3, 0]),
            (.left, 2, 3, [2, 5, 1, 4, 0, 3]),
        ]
        for (orientation, width, height, values) in expected {
            let out = source.uprighted(from: orientation)
            XCTAssertEqual(out.width, width, "\(orientation)")
            XCTAssertEqual(out.height, height, "\(orientation)")
            XCTAssertEqual(reds(out), values, "\(orientation)")
        }
    }
}
