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
        XCTAssertEqual(ImageFilter.sobel.grid, .standard)
        XCTAssertEqual(try run(.sobel), try run(.sobel, grid: .wholeImage))
        XCTAssertEqual(try run(.sobelSeamless, grid: .standard), try run(.sobel, grid: .wholeImage))
    }

    func testColorMatrixBlurMatchesSequentialMatrixThenBlur() throws {
        let matrix = ImageProcessor.colorMatrix(for: .sepia)!
        let fused = try run(.colorMatrixBlur(matrix, radius: 5), grid: .standard)
        let seq = try run(.blur(radius: 5), on: try run(.sepia, grid: .standard), grid: .standard)
        XCTAssertEqual(fused, seq)
    }

    func testColorMatrixGammaMatchesSequentialMatrixThenGamma() throws {
        let matrix = ImageProcessor.colorMatrix(for: .sepia)!
        let fused = try run(.colorMatrixGamma(matrix, gamma: 1.4, blurRadius: 0), grid: .standard)
        let seq = try run(
            .levelsGamma(blackPoint: 0, whitePoint: 255, gamma: 1.4), on: try run(.sepia, grid: .standard), grid: .standard
        )
        XCTAssertEqual(fused, seq)

        let fusedBlur = try run(.colorMatrixGamma(matrix, gamma: 1.4, blurRadius: 5), grid: .standard)
        XCTAssertEqual(fusedBlur, try run(.blur(radius: 5), on: seq, grid: .standard))
    }

    func testLevelsMatrixMatchesLevelsWithoutGamma() throws {
        let matrix = ImageProcessor.levelsMatrix(blackPoint: 20, whitePoint: 230)
        let viaMatrix = try run(.colorMatrix(matrix))
        let viaLevels = try run(.levelsGamma(blackPoint: 20, whitePoint: 230, gamma: 1.0))
        XCTAssertEqual(viaMatrix.data.count, viaLevels.data.count)
        // Same line, different arithmetic (fixed-point matrix vs a rounded table): allow one level.
        let worst = zip(viaMatrix.data, viaLevels.data).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(worst, 1)
        XCTAssertEqual(pixel(try run(.colorMatrix(matrix), on: flat([20, 62, 230, 9])), 0, 0), [0, 51, 255, 9])
    }

    func testSeamlessTiledBlurMatchesDirectBlurByteForByte() throws {
        let direct = try run(.blurDirect(radius: 12))
        let seamless = try run(.blurSeamless(radius: 12), grid: TileGrid(rows: 4, cols: 8))
        XCTAssertEqual(seamless, direct)
    }

    func testLarge64x64GridCompletesWithoutStall() throws {
        let out = try run(.invert, grid: TileGrid(rows: 64, cols: 64))
        XCTAssertEqual(out, try run(.invert, grid: .wholeImage))
    }

    func testDirectBlurCanBeCancelledBeforeCompletion() throws {
        let token = ProcessingCancellation()
        token.cancel()
        XCTAssertThrowsError(
            try ImageProcessor.shared.applyObservedSynchronously(.blurDirect(radius: 20), to: source, cancellation: token)
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testHistogramCountsAllPixelsAndAutoLevelsBounds() throws {
        let img = flat([10, 100, 200, 255], width: 20, height: 10)
        let hist = try ImageProcessor.computeHistogram(of: img, grid: TileGrid(rows: 2, cols: 4))
        XCTAssertEqual(hist.pixelCount, 200)
        XCTAssertEqual(hist.red[10], 200)
        XCTAssertEqual(hist.green[100], 200)
        XCTAssertEqual(hist.blue[200], 200)

        let bounds = hist.autoLevelsBounds()
        XCTAssertEqual(bounds.blackPoint, 0)
        XCTAssertEqual(bounds.whitePoint, 255)
    }

    func testNewOperationsProduceSameResultAcrossGrids() throws {
        let ops: [ImageFilter] = [
            .hueSaturation(hue: 45, saturation: 1.5),
            .gaussianBlur(sigma: 2.0),
            .bilateral(spatialSigma: 2.0, rangeSigma: 25.0),
            .levelsGamma(blackPoint: 10, whitePoint: 240, gamma: 1.3),
            .vignette(strength: 0.6, radius: 0.7),
            .filmGrain(amount: 0.25, seed: 42),
        ]
        for op in ops {
            let whole = try run(op, grid: .wholeImage)
            let tiled = try run(op, grid: TileGrid(rows: 3, cols: 5))
            XCTAssertEqual(tiled, whole, "\(op.title) should match across tile grids")
        }
    }

    func testImageFilterCodableRoundTrip() throws {
        let filters: [ImageFilter] = [
            .blurSeamless(radius: 12),
            .sepia,
            .tint(red: 10, green: 20, blue: 30, amount: 0.5),
            .hueSaturation(hue: -30, saturation: 1.4),
            .levelsGamma(blackPoint: 5, whitePoint: 250, gamma: 1.2),
            .vignette(strength: 0.4, radius: 0.8),
            .filmGrain(amount: 0.2, seed: 9),
            .transform(.rotateRight),
            .crop(TileRect(x: 1, y: 2, width: 10, height: 12)),
        ]
        let data = try JSONEncoder().encode(filters)
        let decoded = try JSONDecoder().decode([ImageFilter].self, from: data)
        XCTAssertEqual(decoded, filters)
    }

    func testFuseColorFiltersCombinesConsecutiveColorPasses() throws {
        let input: [ImageFilter] = [
            .sepia,
            .tint(red: 255, green: 210, blue: 140, amount: 0.2),
            .brightnessContrast(brightness: 6, contrast: 1.12),
            .vignette(strength: 0.45, radius: 0.7),
            .grayscale,
        ]
        let fused = ImageProcessor.fuseColorFilters(input)
        XCTAssertEqual(fused.count, 3)
        if case .colorMatrix = fused[0] {} else { XCTFail("Expected fused colorMatrix first") }
        XCTAssertEqual(fused[1], .vignette(strength: 0.45, radius: 0.7))
        XCTAssertEqual(fused[2], .grayscale)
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
