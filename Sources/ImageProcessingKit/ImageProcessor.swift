import CImageProcessingObserver
import CImageProcessingSDK
import Foundation

public struct PlannedTile: Hashable, Sendable {
    public let index: Int
    public let rect: TileRect
    public let outputRect: TileRect
    public let worker: Int
}

public struct TilePlan: Sendable {
    public let grid: TileGrid
    public let tiles: [PlannedTile]
    public let workerCount: Int
    public let workersUsed: Int
}

public struct TileSummary: Hashable, Sendable {
    public let workerCount: Int
    public let workersUsed: Int
    public let finishedTiles: Int
    public let workNanoseconds: UInt64
    public let spanNanoseconds: UInt64
    public let workersBusy: Double
    public let elapsedNanoseconds: UInt64
}

public struct BenchmarkEntry: Hashable, Sendable {
    public enum Status: Sendable { case waiting, done, failed }

    public let grid: TileGrid?
    public let status: Status
    public let runs: Int
    public let bestMilliseconds: Double?
    public let workersBusy: Double?
    public let speedup: Double?
    public let relative: Double
    public let isFastest: Bool
}

public struct TileRun: Hashable, Sendable {
    public let index: Int
    public let rect: TileRect
    public let worker: Int?
    public let threadID: UInt64
    public let outputRect: TileRect
    public let startNanoseconds: UInt64
    public let endNanoseconds: UInt64
    public let durationNanoseconds: UInt64

    public var milliseconds: Double {
        Double(durationNanoseconds) / 1_000_000
    }
}

public struct TileEvent: Sendable {
    public enum Phase: Sendable { case started, finished }

    public let phase: Phase
    public let index: Int
    public let rect: TileRect
    public let outputRect: TileRect
    public let worker: Int?
    public let threadID: UInt64
    public let nanoseconds: UInt64
    public let pixels: PixelBuffer?
}

public final class ProcessingCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

public typealias TileObserver = @Sendable (TileEvent) -> Void

public struct ProcessingResult: Sendable {
    public let buffer: PixelBuffer
    public let filter: ImageFilter
    public let grid: TileGrid
    public let milliseconds: Double
    public let tiles: [TileRun]
    public let summary: TileSummary?
}

public enum ProcessingError: LocalizedError, Equatable {
    case imageTooSmall(minWidth: Int, minHeight: Int)
    case imageTooLarge
    case invalidRadius
    case invalidGrid
    case invalidSize
    case invalidParameter
    case outOfMemory
    case sdkFailure(code: Int)
    case emptyResult

    public var errorDescription: String? {
        switch self {
        case let .imageTooSmall(minWidth, minHeight):
            return "The image is too small for this filter. It needs at least \(minWidth) x \(minHeight) pixels."
        case .imageTooLarge:
            return "The image is too large for the SDK, which indexes pixels with 32-bit integers."
        case .invalidRadius:
            return "The blur radius must not be negative."
        case .invalidGrid:
            return "The tile grid needs between 1 and \(TileGrid.maxDimension) rows and columns."
        case .invalidSize:
            return "The target size must be at least 1 x 1 pixel and small enough for 32-bit pixel indexes."
        case .invalidParameter:
            return "A filter parameter is outside the range the SDK accepts."
        case .outOfMemory:
            return "Not enough memory to copy the image."
        case let .sdkFailure(code):
            return "ImageProcessingSDK returned error \(code)."
        case .emptyResult:
            return "ImageProcessingSDK returned an empty image."
        }
    }
}

public final class ImageProcessor: @unchecked Sendable {
    public static let shared = ImageProcessor()

    private let queue = DispatchQueue(label: "ImageProcessingKit.sdk", qos: .userInitiated)

    private init() {}

    public static var workerCount: Int { Int(ipobs_worker_count()) }

    public static func plan(
        width: Int,
        height: Int,
        grid: TileGrid,
        outputWidth: Int? = nil,
        outputHeight: Int? = nil
    ) -> TilePlan? {
        guard grid.isValid, width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            return nil
        }
        var records = [ipobs_tile_t](repeating: ipobs_tile_t(), count: grid.tileCount)
        var summary = ipobs_summary_t()
        let count = records.withUnsafeMutableBufferPointer { buffer in
            ipobs_plan(
                Int32(width), Int32(height), Int32(grid.rows), Int32(grid.cols),
                Int32(clamping: outputWidth ?? 0), Int32(clamping: outputHeight ?? 0),
                buffer.baseAddress, Int32(buffer.count), &summary
            )
        }
        guard count >= 0 else { return nil }
        return TilePlan(
            grid: grid,
            tiles: records.prefix(Int(count)).map {
                PlannedTile(index: Int($0.tile), rect: $0.sourceRect, outputRect: $0.outputRect, worker: Int($0.worker))
            },
            workerCount: Int(summary.workers_total),
            workersUsed: Int(summary.workers_used)
        )
    }

    public func apply(
        _ filter: ImageFilter,
        to buffer: PixelBuffer,
        grid: TileGrid? = nil
    ) async throws -> ProcessingResult {
        try await perform { try ImageProcessor.run(filter, on: buffer, grid: grid, collector: nil) }
    }

    public func applySynchronously(
        _ filter: ImageFilter,
        to buffer: PixelBuffer,
        grid: TileGrid? = nil
    ) throws -> ProcessingResult {
        try queue.sync { try ImageProcessor.run(filter, on: buffer, grid: grid, collector: nil) }
    }

    public func applyObserved(
        _ filter: ImageFilter,
        to buffer: PixelBuffer,
        grid: TileGrid? = nil,
        capturePixels: Bool = false,
        cancellation: ProcessingCancellation? = nil,
        onEvent: TileObserver? = nil
    ) async throws -> ProcessingResult {
        let token = cancellation ?? ProcessingCancellation()
        let collector = TraceCollector(observer: onEvent, capturesPixels: capturePixels, cancellation: token)
        return try await withTaskCancellationHandler {
            try await perform { try ImageProcessor.run(filter, on: buffer, grid: grid, collector: collector) }
        } onCancel: {
            token.cancel()
        }
    }

    public func applyObservedSynchronously(
        _ filter: ImageFilter,
        to buffer: PixelBuffer,
        grid: TileGrid? = nil,
        capturePixels: Bool = false,
        cancellation: ProcessingCancellation? = nil,
        onEvent: TileObserver? = nil
    ) throws -> ProcessingResult {
        let collector = TraceCollector(observer: onEvent, capturesPixels: capturePixels, cancellation: cancellation)
        return try queue.sync { try ImageProcessor.run(filter, on: buffer, grid: grid, collector: collector) }
    }

    public func benchmark(
        _ filter: ImageFilter,
        on buffer: PixelBuffer,
        grids: [TileGrid],
        includeDirect: Bool = false,
        repeats: Int = 5,
        cancellation: ProcessingCancellation? = nil,
        onUpdate: (@Sendable ([BenchmarkEntry]) -> Void)? = nil
    ) async throws -> [BenchmarkEntry] {
        let token = cancellation ?? ProcessingCancellation()
        return try await withTaskCancellationHandler {
            try await perform {
                try ImageProcessor.runBenchmark(
                    filter, on: buffer, grids: grids, includeDirect: includeDirect,
                    repeats: repeats, cancellation: token, onUpdate: onUpdate
                )
            }
        } onCancel: {
            token.cancel()
        }
    }

    private func perform<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result(catching: work))
            }
        }
    }

    private static func runBenchmark(
        _ filter: ImageFilter,
        on buffer: PixelBuffer,
        grids: [TileGrid],
        includeDirect: Bool,
        repeats: Int,
        cancellation: ProcessingCancellation,
        onUpdate: (@Sendable ([BenchmarkEntry]) -> Void)?
    ) throws -> [BenchmarkEntry] {
        guard buffer.byteCount <= Int(Int32.max) else { throw ProcessingError.imageTooLarge }
        guard grids.allSatisfy(\.isValid), repeats > 0 else { throw ProcessingError.invalidGrid }

        var operation = ipobs_bench_op_t()
        switch filter {
        case let .blur(radius), let .blurDirect(radius):
            guard (0...Int(Int32.max / 2)).contains(radius) else { throw ProcessingError.invalidRadius }
            operation.operation = Int32(IPOBS_OP_BLUR)
            operation.radius = Int32(radius)
        case .resize, .resizeDirect, .resizeTiled:
            operation.operation = Int32(IPOBS_OP_RESIZE)
        case .grayscale:
            operation.operation = Int32(IPOBS_OP_GRAYSCALE)
        case let .sharpen(amount, radius, threshold):
            operation.operation = Int32(IPOBS_OP_SHARPEN)
            operation.amount = amount
            operation.sigma = radius
            operation.threshold = Int32(clamping: threshold)
        case .composite:
            operation.operation = Int32(IPOBS_OP_COMPOSITE)
        case let .brightnessContrast(brightness, contrast):
            guard ImageFilter.brightnessRange.contains(brightness), ImageFilter.contrastRange.contains(contrast)
            else { throw ProcessingError.invalidParameter }
            operation.operation = Int32(IPOBS_OP_BRIGHTNESS_CONTRAST)
            operation.brightness = Int32(brightness)
            operation.contrast = contrast
        case .invert:
            operation.operation = Int32(IPOBS_OP_INVERT)
        case .sepia:
            operation.operation = Int32(IPOBS_OP_SEPIA)
        case .sobel:
            operation.operation = Int32(IPOBS_OP_SOBEL)
        case let .tint(red, green, blue, amount):
            operation.operation = Int32(IPOBS_OP_TINT)
            operation.red = Int32(red)
            operation.green = Int32(green)
            operation.blue = Int32(blue)
            operation.tint_amount = amount
        case .transform, .crop:
            throw ProcessingError.invalidParameter
        }

        var rows = grids.map { grid -> ipobs_bench_row_t in
            var row = ipobs_bench_row_t()
            row.rows = Int32(grid.rows)
            row.cols = Int32(grid.cols)
            return row
        }
        if includeDirect { rows.append(ipobs_bench_row_t()) }

        let relay = BenchmarkRelay(cancellation: cancellation, onUpdate: onUpdate)
        let status: Int32 = buffer.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int32 in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            var image = SDK_Image_t(
                width: Int32(buffer.width),
                height: Int32(buffer.height),
                channels: Int32(PixelBuffer.channels),
                data: UnsafeMutablePointer(mutating: base)
            )
            return withExtendedLifetime(relay) {
                ipobs_benchmark(
                    &image, &operation, &rows, Int32(rows.count), Int32(repeats),
                    benchmarkCallback, Unmanaged.passUnretained(relay).toOpaque()
                )
            }
        }

        if status == Int32(IPOBS_CANCELLED) { throw CancellationError() }
        guard status == 0 else { throw ProcessingError.sdkFailure(code: Int(status)) }
        return rows.map(BenchmarkEntry.init)
    }

    private static func validate(_ filter: ImageFilter, _ buffer: PixelBuffer, _ grid: TileGrid) throws {
        guard buffer.byteCount <= Int(Int32.max) else { throw ProcessingError.imageTooLarge }

        guard grid.isValid else { throw ProcessingError.invalidGrid }

        switch filter {
        case let .blur(radius), let .blurDirect(radius):
            guard (0...Int(Int32.max / 2)).contains(radius) else { throw ProcessingError.invalidRadius }
        case let .resizeDirect(width, height):
            guard width > 0, height > 0,
                  width <= Int(Int32.max), height <= Int(Int32.max),
                  width * height <= Int(Int32.max) / PixelBuffer.channels
            else { throw ProcessingError.invalidSize }
        case let .resizeTiled(width, height):
            guard width >= grid.cols, height >= grid.rows,
                  width <= Int(Int32.max), height <= Int(Int32.max),
                  width * height <= Int(Int32.max) / PixelBuffer.channels
            else { throw ProcessingError.invalidSize }
        case let .brightnessContrast(brightness, contrast):
            guard ImageFilter.brightnessRange.contains(brightness), ImageFilter.contrastRange.contains(contrast)
            else { throw ProcessingError.invalidParameter }
        case let .tint(red, green, blue, amount):
            guard ImageFilter.tintChannelRange.contains(red),
                  ImageFilter.tintChannelRange.contains(green),
                  ImageFilter.tintChannelRange.contains(blue),
                  ImageFilter.tintAmountRange.contains(amount)
            else { throw ProcessingError.invalidParameter }
        case let .crop(rect):
            guard rect.x >= 0, rect.y >= 0, rect.width > 0, rect.height > 0,
                  rect.x <= buffer.width - rect.width, rect.y <= buffer.height - rect.height
            else { throw ProcessingError.invalidSize }
        case .resize, .grayscale, .sharpen, .composite, .invert, .sepia, .sobel, .transform:
            break
        }

        if filter.resizesTiles, buffer.width < grid.cols || buffer.height < grid.rows {
            throw ProcessingError.imageTooSmall(minWidth: grid.cols, minHeight: grid.rows)
        }
    }

    private static func run(
        _ filter: ImageFilter,
        on buffer: PixelBuffer,
        grid requestedGrid: TileGrid?,
        collector: TraceCollector?
    ) throws -> ProcessingResult {
        let grid = filter.isDirect ? TileGrid.wholeImage : (requestedGrid ?? filter.grid)
        try validate(filter, buffer, grid)
        if collector?.isCancelled == true { throw CancellationError() }

        var image = SDK_Image_t()
        ipsdk_init_image(&image)
        defer { ipsdk_free_image(&image) }

        var records = [ipobs_tile_t](repeating: ipobs_tile_t(), count: collector == nil ? 0 : grid.tileCount)
        var report = ipobs_report_t()

        let start = DispatchTime.now().uptimeNanoseconds
        let status: Int32
        if filter.isDirect {
            status = records.withUnsafeMutableBufferPointer { tiles in
                report.tiles = tiles.baseAddress
                report.capacity = Int32(tiles.count)
                return runDirect(filter, on: buffer, into: &image, collector: collector, report: &report)
            }
        } else {
            let byteCount = buffer.byteCount
            guard let storage = malloc(byteCount) else { throw ProcessingError.outOfMemory }
            let pixels = storage.bindMemory(to: UInt8.self, capacity: byteCount)
            buffer.data.copyBytes(to: pixels, count: byteCount)
            image.width = Int32(buffer.width)
            image.height = Int32(buffer.height)
            image.channels = Int32(PixelBuffer.channels)
            image.data = pixels

            if let collector {
                status = records.withUnsafeMutableBufferPointer { tiles in
                    report.tiles = tiles.baseAddress
                    report.capacity = Int32(tiles.count)
                    return runObserved(filter, on: &image, grid: grid, collector: collector, report: &report)
                }
            } else {
                status = runTiled(filter, on: &image, grid: grid)
            }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start

        if status == Int32(IPOBS_CANCELLED) { throw CancellationError() }
        guard status == 0 else { throw ProcessingError.sdkFailure(code: Int(status)) }
        guard let output = image.data,
              image.width > 0, image.height > 0,
              Int(image.channels) == PixelBuffer.channels
        else { throw ProcessingError.emptyResult }

        let outWidth = Int(image.width)
        let outHeight = Int(image.height)
        let outData = Data(bytes: output, count: outWidth * outHeight * PixelBuffer.channels)
        guard let result = PixelBuffer(width: outWidth, height: outHeight, data: outData) else {
            throw ProcessingError.emptyResult
        }

        return ProcessingResult(
            buffer: result,
            filter: filter,
            grid: grid,
            milliseconds: Double(collector == nil ? elapsed : report.summary.elapsed_ns) / 1_000_000,
            tiles: records.prefix(Int(report.count)).filter { $0.state == Int32(IPOBS_STATE_DONE) }.map(\.run),
            summary: collector == nil ? nil : TileSummary(report.summary)
        )
    }

    private static func runTiled(_ filter: ImageFilter, on image: inout SDK_Image_t, grid: TileGrid) -> Int32 {
        let rows = Int32(grid.rows)
        let cols = Int32(grid.cols)
        switch filter {
        case let .blur(radius):
            return ipsdk_process_blur(&image, Int32(radius), rows, cols)
        case .resize:
            return ipsdk_process_resize(&image, rows, cols)
        case let .resizeTiled(width, height):
            return ipsdk_process_resize_to(&image, Int32(width), Int32(height), rows, cols)
        case .grayscale:
            return ipsdk_process_grayscale(&image, rows, cols)
        case let .sharpen(amount, radius, threshold):
            return ipsdk_process_sharpen(&image, amount, radius, Int32(clamping: threshold), rows, cols)
        case .composite:
            return ipsdk_process_composite(&image, rows, cols)
        case let .brightnessContrast(brightness, contrast):
            return ipsdk_process_brightness_contrast(&image, Int32(brightness), contrast, rows, cols)
        case .invert:
            return ipsdk_process_invert(&image, rows, cols)
        case .sepia:
            return ipsdk_process_sepia(&image, rows, cols)
        case .sobel:
            return ipsdk_process_sobel(&image, rows, cols)
        case let .tint(red, green, blue, amount):
            return ipsdk_process_tint(&image, Int32(red), Int32(green), Int32(blue), amount, rows, cols)
        case .blurDirect, .resizeDirect, .transform, .crop:
            return -1
        }
    }

    private static func runObserved(
        _ filter: ImageFilter,
        on image: inout SDK_Image_t,
        grid: TileGrid,
        collector: TraceCollector,
        report: inout ipobs_report_t
    ) -> Int32 {
        let rows = Int32(grid.rows)
        let cols = Int32(grid.cols)
        let context = Unmanaged.passUnretained(collector).toOpaque()
        return withExtendedLifetime(collector) {
            switch filter {
            case let .blur(radius):
                return ipobs_process_blur(&image, Int32(radius), rows, cols, tileCallback, context, &report)
            case .resize:
                return ipobs_process_resize(&image, rows, cols, tileCallback, context, &report)
            case let .resizeTiled(width, height):
                return ipobs_process_resize_to(
                    &image, Int32(width), Int32(height), rows, cols, tileCallback, context, &report
                )
            case .grayscale:
                return ipobs_process_grayscale(&image, rows, cols, tileCallback, context, &report)
            case let .sharpen(amount, radius, threshold):
                return ipobs_process_sharpen(
                    &image, amount, radius, Int32(clamping: threshold), rows, cols, tileCallback, context, &report
                )
            case .composite:
                return ipobs_process_composite(&image, rows, cols, tileCallback, context, &report)
            case let .brightnessContrast(brightness, contrast):
                return ipobs_process_brightness_contrast(
                    &image, Int32(brightness), contrast, rows, cols, tileCallback, context, &report
                )
            case .invert:
                return ipobs_process_invert(&image, rows, cols, tileCallback, context, &report)
            case .sepia:
                return ipobs_process_sepia(&image, rows, cols, tileCallback, context, &report)
            case .sobel:
                return ipobs_process_sobel(&image, rows, cols, tileCallback, context, &report)
            case let .tint(red, green, blue, amount):
                return ipobs_process_tint(
                    &image, Int32(red), Int32(green), Int32(blue), amount, rows, cols, tileCallback, context, &report
                )
            case .blurDirect, .resizeDirect, .transform, .crop:
                return -1
            }
        }
    }

    private static func runDirect(
        _ filter: ImageFilter,
        on buffer: PixelBuffer,
        into destination: inout SDK_Image_t,
        collector: TraceCollector?,
        report: inout ipobs_report_t
    ) -> Int32 {
        let whole = TileRect(x: 0, y: 0, width: buffer.width, height: buffer.height)
        var threadID: UInt64 = 0
        pthread_threadid_np(nil, &threadID)

        collector?.record(
            TileEvent(
                phase: .started, index: 0, rect: whole, outputRect: TileRect(x: 0, y: 0, width: 0, height: 0),
                worker: nil, threadID: threadID, nanoseconds: 0, pixels: nil
            )
        )

        let observed = collector != nil
        let status: Int32 = buffer.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int32 in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            var source = SDK_Image_t(
                width: Int32(buffer.width),
                height: Int32(buffer.height),
                channels: Int32(PixelBuffer.channels),
                data: UnsafeMutablePointer(mutating: base)
            )
            switch filter {
            case let .blurDirect(radius):
                return observed
                    ? ipobs_blur_direct(&source, &destination, Int32(radius), &report)
                    : ipsdk_blur_direct(&source, &destination, Int32(radius))
            case let .resizeDirect(width, height):
                return observed
                    ? ipobs_resize_direct(&source, &destination, Int32(width), Int32(height), &report)
                    : ipsdk_resize_direct(&source, &destination, Int32(width), Int32(height))
            case let .crop(rect):
                let (x, y, w, h) = (Int32(rect.x), Int32(rect.y), Int32(rect.width), Int32(rect.height))
                return observed
                    ? ipobs_crop_direct(&source, &destination, x, y, w, h, &report)
                    : ipsdk_crop_direct(&source, &destination, x, y, w, h)
            case let .transform(transform):
                return observed
                    ? ipobs_transform_direct(&source, &destination, transform.rawValue, &report)
                    : ipsdk_transform_direct(&source, &destination, transform.rawValue)
            case .blur, .resize, .resizeTiled, .grayscale, .sharpen, .composite,
                 .brightnessContrast, .invert, .sepia, .sobel, .tint:
                return -1
            }
        }

        collector?.record(
            TileEvent(
                phase: .finished, index: 0, rect: whole,
                outputRect: TileRect(x: 0, y: 0, width: Int(destination.width), height: Int(destination.height)),
                worker: nil, threadID: threadID,
                nanoseconds: report.count > 0 ? report.tiles.pointee.end_ns : 0,
                pixels: nil
            )
        )
        return status
    }
}

private extension ipobs_tile_t {
    var sourceRect: TileRect {
        TileRect(x: Int(x), y: Int(y), width: Int(width), height: Int(height))
    }

    var outputRect: TileRect {
        TileRect(x: Int(out_x), y: Int(out_y), width: Int(out_width), height: Int(out_height))
    }

    var run: TileRun {
        TileRun(
            index: Int(tile),
            rect: sourceRect,
            worker: worker >= 0 ? Int(worker) : nil,
            threadID: thread_id,
            outputRect: outputRect,
            startNanoseconds: start_ns,
            endNanoseconds: end_ns,
            durationNanoseconds: duration_ns
        )
    }
}

private extension BenchmarkEntry {
    init(_ native: ipobs_bench_row_t) {
        let timed = native.runs > 0
        self.init(
            grid: native.rows == 0 && native.cols == 0 ? nil : TileGrid(rows: Int(native.rows), cols: Int(native.cols)),
            status: native.status == Int32(IPOBS_BENCH_DONE) ? .done
                : (native.status == Int32(IPOBS_BENCH_FAILED) ? .failed : .waiting),
            runs: Int(native.runs),
            bestMilliseconds: timed ? Double(native.best_ns) / 1_000_000 : nil,
            workersBusy: timed ? native.workers_busy : nil,
            speedup: native.speedup > 0 ? native.speedup : nil,
            relative: native.relative,
            isFastest: native.is_fastest != 0
        )
    }
}

private final class BenchmarkRelay: @unchecked Sendable {
    let cancellation: ProcessingCancellation
    let onUpdate: (@Sendable ([BenchmarkEntry]) -> Void)?

    init(cancellation: ProcessingCancellation, onUpdate: (@Sendable ([BenchmarkEntry]) -> Void)?) {
        self.cancellation = cancellation
        self.onUpdate = onUpdate
    }
}

private let benchmarkCallback: ipobs_bench_callback_t = { rows, count, _, context in
    guard let rows, let context else { return 0 }
    let relay = Unmanaged<BenchmarkRelay>.fromOpaque(context).takeUnretainedValue()
    relay.onUpdate?(UnsafeBufferPointer(start: rows, count: Int(count)).map(BenchmarkEntry.init))
    return relay.cancellation.isCancelled ? 1 : 0
}

private extension TileSummary {
    init(_ native: ipobs_summary_t) {
        self.init(
            workerCount: Int(native.workers_total),
            workersUsed: Int(native.workers_used),
            finishedTiles: Int(native.finished),
            workNanoseconds: native.work_ns,
            spanNanoseconds: native.last_end_ns - native.first_start_ns,
            workersBusy: native.workers_busy,
            elapsedNanoseconds: native.elapsed_ns
        )
    }
}

private let tileCallback: ipobs_callback_t = { event, context in
    guard let event, let context else { return 0 }
    let collector = Unmanaged<TraceCollector>.fromOpaque(context).takeUnretainedValue()
    let raw = event.pointee
    let finished = raw.phase == Int32(IPOBS_TILE_FINISHED)

    var pixels: PixelBuffer?
    if finished, collector.capturesPixels, let bytes = raw.pixels, Int(raw.channels) == PixelBuffer.channels {
        let count = Int(raw.out_width) * Int(raw.out_height) * PixelBuffer.channels
        pixels = PixelBuffer(width: Int(raw.out_width), height: Int(raw.out_height), data: Data(bytes: bytes, count: count))
    }

    let keepGoing = collector.record(
        TileEvent(
            phase: finished ? .finished : .started,
            index: Int(raw.tile),
            rect: TileRect(x: Int(raw.x), y: Int(raw.y), width: Int(raw.width), height: Int(raw.height)),
            outputRect: TileRect(
                x: Int(raw.out_x), y: Int(raw.out_y), width: Int(raw.out_width), height: Int(raw.out_height)
            ),
            worker: Int(raw.worker),
            threadID: raw.thread_id,
            nanoseconds: raw.nanoseconds,
            pixels: pixels
        )
    )
    return keepGoing ? 0 : 1
}

private final class TraceCollector: @unchecked Sendable {
    let capturesPixels: Bool
    private let observer: TileObserver?
    private let cancellation: ProcessingCancellation?

    init(observer: TileObserver?, capturesPixels: Bool = false, cancellation: ProcessingCancellation? = nil) {
        self.observer = observer
        self.capturesPixels = capturesPixels
        self.cancellation = cancellation
    }

    var isCancelled: Bool { cancellation?.isCancelled ?? false }

    @discardableResult
    func record(_ event: TileEvent) -> Bool {
        if event.phase == .started, isCancelled { return false }
        observer?(event)
        return true
    }
}
