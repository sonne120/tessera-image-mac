import XCTest
import CImageProcessingSDK
@testable import ImageProcessingKit

final class SDKProgressTests: XCTestCase {
    private final class Log {
        private let lock = NSLock()
        private var startedTiles: [Int32] = []
        private var finishedTiles: [Int32] = []
        private var badPixels = 0
        var cancelAfterFirstFinish: OpaquePointer?

        func record(_ event: ipsdk_tile_event_t) {
            lock.lock()
            defer { lock.unlock() }
            if event.phase == Int32(IPSDK_TILE_STARTED) {
                startedTiles.append(event.tile)
            } else {
                finishedTiles.append(event.tile)
                if event.pixels == nil || event.out_width <= 0 || event.out_height <= 0 || event.channels != 4 {
                    badPixels += 1
                }
                if let cancelAfterFirstFinish { ipsdk_cancel_request(cancelAfterFirstFinish) }
            }
        }

        var started: [Int32] { lock.lock(); defer { lock.unlock() }; return startedTiles }
        var finished: [Int32] { lock.lock(); defer { lock.unlock() }; return finishedTiles }
        var finishedWithoutPixels: Int { lock.lock(); defer { lock.unlock() }; return badPixels }
    }

    private static let onTile: ipsdk_tile_callback_t = { event, context in
        guard let event, let context else { return }
        Unmanaged<Log>.fromOpaque(context).takeUnretainedValue().record(event.pointee)
    }

    private func run(log: Log?, cancel: OpaquePointer?,
                     _ call: (UnsafeMutablePointer<SDK_Image_t>, UnsafePointer<ipsdk_progress_t>) -> Int32)
        -> (status: Int32, width: Int, height: Int, data: Data) {
        let source = GoldenTests.makeSource()
        var image = SDK_Image_t()
        image.width = Int32(source.width)
        image.height = Int32(source.height)
        image.channels = 4
        image.data = malloc(source.byteCount)!.assumingMemoryBound(to: UInt8.self)
        source.data.copyBytes(to: image.data, count: source.byteCount)
        defer { ipsdk_free_image(&image) }

        var progress = ipsdk_progress_t()
        if let log {
            progress.on_tile = Self.onTile
            progress.context = Unmanaged.passUnretained(log).toOpaque()
        }
        progress.cancel = cancel

        let status = call(&image, &progress)
        let count = Int(image.width) * Int(image.height) * Int(image.channels)
        return (status, Int(image.width), Int(image.height), Data(bytes: image.data, count: count))
    }

    func testEveryTileIsReportedAndTheBytesMatchThePlainCall() throws {
        let log = Log()
        let result = run(log: log, cancel: nil) { image, progress in
            ipsdk_process_blur_ex(image, 20, 4, 8, progress)
        }
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(log.started.sorted(), Array(0..<32))
        XCTAssertEqual(log.finished.sorted(), Array(0..<32))
        XCTAssertEqual(log.finishedWithoutPixels, 0)

        let plain = try ImageProcessor.shared.applySynchronously(.blur(radius: 20), to: GoldenTests.makeSource()).buffer
        XCTAssertEqual(result.data, plain.data)
    }

    func testResizedTilesReportTheirOutputSize() {
        let log = Log()
        let result = run(log: log, cancel: nil) { image, progress in
            ipsdk_process_composite_ex(image, 2, 2, progress)
        }
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.width, 300)
        XCTAssertEqual(result.height, 300)
        XCTAssertEqual(log.finished.count, 4)
    }

    func testAFlagSetBeforeTheCallSkipsEveryTile() {
        let cancel = ipsdk_cancel_create()
        defer { ipsdk_cancel_destroy(cancel) }
        ipsdk_cancel_request(cancel)
        XCTAssertEqual(ipsdk_cancel_requested(cancel), 1)

        let log = Log()
        let result = run(log: log, cancel: cancel) { image, progress in
            ipsdk_process_sharpen_ex(image, 2.2, 6.0, 12, 4, 8, progress)
        }
        XCTAssertEqual(result.status, Int32(IPSDK_CANCELLED))
        XCTAssertTrue(log.started.isEmpty)
        XCTAssertTrue(log.finished.isEmpty)
        XCTAssertEqual(result.data, GoldenTests.makeSource().data, "a cancelled call leaves the image untouched")
    }

    func testCancellingFromTheCallbackStopsTheCall() {
        let cancel = ipsdk_cancel_create()
        defer { ipsdk_cancel_destroy(cancel) }

        let log = Log()
        log.cancelAfterFirstFinish = cancel
        let result = run(log: log, cancel: cancel) { image, progress in
            ipsdk_process_blur_ex(image, 20, 16, 16, progress)
        }
        XCTAssertEqual(result.status, Int32(IPSDK_CANCELLED))
        XCTAssertGreaterThanOrEqual(log.finished.count, 1)
        XCTAssertLessThan(log.finished.count, 256)
        XCTAssertEqual(result.data, GoldenTests.makeSource().data)

        let after = run(log: nil, cancel: nil) { image, progress in
            ipsdk_process_grayscale_ex(image, 4, 8, progress)
        }
        XCTAssertEqual(after.status, 0)
    }

    func testPlainCallsStillWorkWithoutProgress() {
        let result = run(log: nil, cancel: nil) { image, _ in ipsdk_process_grayscale_ex(image, 4, 8, nil) }
        XCTAssertEqual(result.status, 0)
        XCTAssertGreaterThan(ipsdk_worker_count(), 0)
    }
}
