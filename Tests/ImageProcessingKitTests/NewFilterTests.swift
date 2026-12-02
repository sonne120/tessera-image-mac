import XCTest
@testable import ImageProcessingKit

final class NewFilterTests: XCTestCase {
    private let source = GoldenTests.makeSource()

    private func run(_ filter: ImageFilter, on buffer: PixelBuffer? = nil, grid: TileGrid? = nil) throws -> PixelBuffer {
        try ImageProcessor.shared.applySynchronously(filter, to: buffer ?? source, grid: grid).buffer
    }

    private func flat(_ pixel: [UInt8], width: Int = 40, height: Int = 24) -> PixelBuffer {
        PixelBuffer(width: width, height: height, data: Data((0..<width * height).flatMap { _ in pixel }))!
    }

    private func pixel(_ buffer: PixelBuffer, _ x: Int, _ y: Int) -> [UInt8] {
        let offset = (y * buffer.width + x) * 4
        return Array(buffer.data[buffer.data.startIndex + offset..<buffer.data.startIndex + offset + 4])
    }

    func testInvertNegatesColourAndKeepsAlpha() throws {
        XCTAssertEqual(pixel(try run(.invert, on: flat([10, 200, 255, 77])), 3, 3), [245, 55, 0, 77])
        XCTAssertEqual(try run(.invert, on: try run(.invert)), source, "inverting twice gives the image back")
    }

    func testNeutralBrightnessContrastChangesNothing() throws {
        XCTAssertEqual(try run(.brightnessContrast(brightness: 0, contrast: 1)), source)
    }

    func testBrightnessAndContrastFollowTheFormula() throws {
        let input = flat([100, 128, 250, 9])
        XCTAssertEqual(pixel(try run(.brightnessContrast(brightness: 30, contrast: 1), on: input), 0, 0), [130, 158, 255, 9])
        XCTAssertEqual(pixel(try run(.brightnessContrast(brightness: -120, contrast: 1), on: input), 0, 0), [0, 8, 130, 9])
        XCTAssertEqual(pixel(try run(.brightnessContrast(brightness: 0, contrast: 2), on: input), 0, 0), [72, 128, 255, 9])
        XCTAssertEqual(pixel(try run(.brightnessContrast(brightness: 0, contrast: 0), on: input), 0, 0), [128, 128, 128, 9])
    }

    func testSepiaUsesTheClassicMatrix() throws {
        XCTAssertEqual(pixel(try run(.sepia, on: flat([100, 150, 50, 200])), 5, 5), [164, 146, 114, 200])
        XCTAssertEqual(pixel(try run(.sepia, on: flat([255, 255, 255, 255])), 0, 0), [255, 255, 239, 255])
        XCTAssertEqual(pixel(try run(.sepia, on: flat([0, 0, 0, 1])), 0, 0), [0, 0, 0, 1])
    }

    func testPerPixelFiltersDoNotDependOnTheGrid() throws {
        let filters: [ImageFilter] = [.invert, .sepia, .brightnessContrast(brightness: 25, contrast: 1.4)]
        for filter in filters {
            let whole = try run(filter, grid: .wholeImage)
            XCTAssertEqual(try run(filter), whole, filter.title)
            XCTAssertEqual(try run(filter, grid: TileGrid(rows: 16, cols: 16)), whole, filter.title)
        }
    }

    func testSobelIsBlackOnAFlatImage() throws {
        let out = try run(.sobel, on: flat([90, 140, 30, 255]))
        for (x, y) in [(0, 0), (20, 12), (39, 23)] {
            XCTAssertEqual(pixel(out, x, y), [0, 0, 0, 255])
        }
    }

    func testSobelFindsAVerticalEdge() throws {
        let width = 40, height = 24
        var bytes = [UInt8]()
        for _ in 0..<height {
            for x in 0..<width {
                let value: UInt8 = x < width / 2 ? 0 : 255
                bytes += [value, value, value, 255]
            }
        }
        let out = try run(.sobel, on: PixelBuffer(width: width, height: height, data: Data(bytes))!)
        XCTAssertEqual(pixel(out, 5, 10), [0, 0, 0, 255])
        XCTAssertEqual(pixel(out, 19, 10), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 20, 10), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 30, 10), [0, 0, 0, 255])
    }

    func testSobelRunsAsOneTileByDefaultAndTilesChangeTheBorders() throws {
        XCTAssertEqual(ImageFilter.sobel.grid, .wholeImage)
        XCTAssertEqual(try run(.sobel), try run(.sobel, grid: .wholeImage))
        XCTAssertNotEqual(try run(.sobel, grid: .standard), try run(.sobel, grid: .wholeImage))
    }

    func testQuarterTurnsSwapTheSidesAndMovePixels() throws {
        let right = try run(.transform(.rotateRight))
        XCTAssertEqual(right.width, source.height)
        XCTAssertEqual(right.height, source.width)
        XCTAssertEqual(pixel(right, right.width - 1, 0), pixel(source, 0, 0))
        XCTAssertEqual(pixel(right, 0, 0), pixel(source, 0, source.height - 1))

        let left = try run(.transform(.rotateLeft))
        XCTAssertEqual(pixel(left, 0, left.height - 1), pixel(source, 0, 0))
        XCTAssertEqual(pixel(left, 0, 0), pixel(source, source.width - 1, 0))
    }

    func testFlipsMirrorTheImage() throws {
        let horizontal = try run(.transform(.flipHorizontal))
        XCTAssertEqual(pixel(horizontal, 0, 7), pixel(source, source.width - 1, 7))
        let vertical = try run(.transform(.flipVertical))
        XCTAssertEqual(pixel(vertical, 9, 0), pixel(source, 9, source.height - 1))
    }

    func testTransformsComposeAsExpected() throws {
        func apply(_ transforms: [ImageTransform]) throws -> PixelBuffer {
            try transforms.reduce(source) { try run(.transform($1), on: $0) }
        }
        XCTAssertEqual(try apply([.rotateRight, .rotateRight, .rotateRight, .rotateRight]), source)
        XCTAssertEqual(try apply([.rotateRight, .rotateLeft]), source)
        XCTAssertEqual(try apply([.rotateRight, .rotateRight]), try apply([.rotate180]))
        XCTAssertEqual(try apply([.flipHorizontal, .flipVertical]), try apply([.rotate180]))
        XCTAssertEqual(try apply([.flipHorizontal, .flipHorizontal]), source)
        XCTAssertEqual(try apply([.flipVertical, .flipVertical]), source)
        XCTAssertEqual(try apply([.rotateRight, .rotateRight, .rotateRight]), try apply([.rotateLeft]))
    }

    func testTiledResizeToAGivenSize() throws {
        let fixed = try run(.resize)
        XCTAssertEqual(try run(.resizeTiled(width: 300, height: 300)), fixed)

        let grid = TileGrid(rows: 2, cols: 3)
        let out = try run(.resizeTiled(width: 3 * 40, height: 2 * 40), grid: grid)
        XCTAssertEqual(out.width, 120)
        XCTAssertEqual(out.height, 80)

        let observed = try ImageProcessor.shared.applyObservedSynchronously(
            .resizeTiled(width: 120, height: 80), to: source, grid: grid
        )
        XCTAssertEqual(observed.buffer, out)
        XCTAssertEqual(observed.tiles.count, 6)
        XCTAssertTrue(observed.tiles.allSatisfy { $0.outputRect.width == 40 && $0.outputRect.height == 40 })

        XCTAssertThrowsError(try run(.resizeTiled(width: 2, height: 80), grid: grid)) { error in
            XCTAssertEqual(error as? ProcessingError, .invalidSize)
        }
    }

    func testCropCutsOutTheRectangle() throws {
        let rect = TileRect(x: 30, y: 11, width: 100, height: 57)
        let out = try run(.crop(rect))
        XCTAssertEqual(out.width, 100)
        XCTAssertEqual(out.height, 57)
        XCTAssertEqual(pixel(out, 0, 0), pixel(source, 30, 11))
        XCTAssertEqual(pixel(out, 99, 56), pixel(source, 129, 67))
        XCTAssertEqual(pixel(out, 42, 20), pixel(source, 72, 31))

        let whole = TileRect(x: 0, y: 0, width: source.width, height: source.height)
        XCTAssertEqual(try run(.crop(whole)), source)

        let observed = try ImageProcessor.shared.applyObservedSynchronously(.crop(rect), to: source)
        XCTAssertEqual(observed.buffer, out)
    }

    func testCropOutsideTheImageIsRefused() {
        let rects = [
            TileRect(x: -1, y: 0, width: 10, height: 10),
            TileRect(x: 0, y: 0, width: 0, height: 10),
            TileRect(x: source.width - 5, y: 0, width: 6, height: 10),
            TileRect(x: 0, y: source.height - 5, width: 10, height: 6),
        ]
        for rect in rects {
            XCTAssertThrowsError(try run(.crop(rect))) { error in
                XCTAssertEqual(error as? ProcessingError, .invalidSize)
            }
        }
    }

    func testObservedCallsMatchThePlainOnes() throws {
        let filters: [ImageFilter] = [
            .invert, .sepia, .sobel, .brightnessContrast(brightness: -40, contrast: 0.7),
            .transform(.rotateRight), .transform(.flipVertical),
        ]
        for filter in filters {
            let observed = try ImageProcessor.shared.applyObservedSynchronously(filter, to: source)
            XCTAssertEqual(observed.buffer, try run(filter), filter.title)
            XCTAssertEqual(observed.tiles.count, filter.grid.tileCount, filter.title)
        }
    }

    func testOutOfRangeParametersAreRefused() {
        for filter in [ImageFilter.brightnessContrast(brightness: 300, contrast: 1),
                       .brightnessContrast(brightness: 0, contrast: -1)] {
            XCTAssertThrowsError(try run(filter)) { error in
                XCTAssertEqual(error as? ProcessingError, .invalidParameter)
            }
        }
    }

    func testTheNewTiledFiltersCanBeBenchmarked() async throws {
        let grids = [TileGrid(rows: 1, cols: 1), TileGrid(rows: 2, cols: 2)]
        for filter in [ImageFilter.invert, .sepia, .sobel, .brightnessContrast(brightness: 10, contrast: 1.2)] {
            let rows = try await ImageProcessor.shared.benchmark(filter, on: source, grids: grids, repeats: 1)
            XCTAssertEqual(rows.map(\.status), [.done, .done], filter.title)
        }
    }
}
