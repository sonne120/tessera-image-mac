import XCTest
import CImageProcessingSDK
@testable import ImageProcessingKit

final class ColorMatrixTests: XCTestCase {
    private let source = GoldenTests.makeSource()

    private func apply(_ matrix: [Double], to buffer: PixelBuffer, rows: Int32 = 4, cols: Int32 = 8) -> PixelBuffer {
        var image = SDK_Image_t()
        image.width = Int32(buffer.width)
        image.height = Int32(buffer.height)
        image.channels = 4
        image.data = malloc(buffer.byteCount)!.assumingMemoryBound(to: UInt8.self)
        buffer.data.copyBytes(to: image.data, count: buffer.byteCount)
        defer { ipsdk_free_image(&image) }

        XCTAssertEqual(ipsdk_process_color_matrix(&image, matrix, rows, cols), 0)
        let count = Int(image.width) * Int(image.height) * 4
        return PixelBuffer(width: Int(image.width), height: Int(image.height), data: Data(bytes: image.data, count: count))!
    }

    private func matrix(_ fill: (UnsafeMutablePointer<Double>) -> Void) -> [Double] {
        var values = [Double](repeating: 0, count: 12)
        values.withUnsafeMutableBufferPointer { fill($0.baseAddress!) }
        return values
    }

    private func multiply(_ second: [Double], _ first: [Double]) -> [Double] {
        var result = [Double](repeating: 0, count: 12)
        ipsdk_color_matrix_multiply(second, first, &result)
        return result
    }

    private func maxDifference(_ a: PixelBuffer, _ b: PixelBuffer) -> Int {
        zip(a.data, b.data).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    func testIdentityLeavesTheImage() {
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_identity($0) }, to: source), source)
    }

    func testMatrixRowsPickChannels() {
        let swapRedAndBlue: [Double] = [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 0]
        let out = apply(swapRedAndBlue, to: source)
        let bytes = [UInt8](source.data)
        let result = [UInt8](out.data)
        for pixel in stride(from: 0, to: bytes.count, by: 4 * 97) {
            XCTAssertEqual(result[pixel], bytes[pixel + 2])
            XCTAssertEqual(result[pixel + 1], bytes[pixel + 1])
            XCTAssertEqual(result[pixel + 2], bytes[pixel])
            XCTAssertEqual(result[pixel + 3], bytes[pixel + 3])
        }
    }

    func testNamedFiltersAreTheirMatrices() throws {
        let processor = ImageProcessor.shared
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_invert($0) }, to: source),
                       try processor.applySynchronously(.invert, to: source).buffer)
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_grayscale($0) }, to: source),
                       try processor.applySynchronously(.grayscale, to: source).buffer)
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_sepia($0) }, to: source),
                       try processor.applySynchronously(.sepia, to: source).buffer)
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_brightness_contrast($0, 25, 1.4) }, to: source),
                       try processor.applySynchronously(.brightnessContrast(brightness: 25, contrast: 1.4), to: source).buffer)
        XCTAssertEqual(apply(matrix { ipsdk_color_matrix_tint($0, 64, 160, 255, 0.35) }, to: source),
                       try processor.applySynchronously(.tint(red: 64, green: 160, blue: 255, amount: 0.35), to: source).buffer)
    }

    func testEveryTileGetsTheSameMatrix() {
        let sepia = matrix { ipsdk_color_matrix_sepia($0) }
        let whole = apply(sepia, to: source, rows: 1, cols: 1)
        XCTAssertEqual(apply(sepia, to: source, rows: 4, cols: 8), whole)
        XCTAssertEqual(apply(sepia, to: source, rows: 16, cols: 16), whole)
    }

    func testMultipliedMatricesDoTwoFiltersInOnePass() {
        let invert = matrix { ipsdk_color_matrix_invert($0) }
        let soften = matrix { ipsdk_color_matrix_brightness_contrast($0, 0, 0.5) }

        XCTAssertEqual(apply(multiply(invert, invert), to: source), source)

        let onePass = apply(multiply(invert, soften), to: source)
        let twoPasses = apply(invert, to: apply(soften, to: source))
        XCTAssertLessThanOrEqual(maxDifference(onePass, twoPasses), 1)
        XCTAssertNotEqual(onePass, source)

        let tint = matrix { ipsdk_color_matrix_tint($0, 96, 158, 255, 0.35) }
        let grayscale = matrix { ipsdk_color_matrix_grayscale($0) }
        let tintedGray = apply(multiply(tint, grayscale), to: source)
        let twoStepTint = apply(tint, to: apply(grayscale, to: source))
        XCTAssertLessThanOrEqual(maxDifference(tintedGray, twoStepTint), 1)
    }

    func testSIMDAndScalarPathsProduceIdenticalResults() {
        let prev = ImageProcessor.isSIMDEnabled
        defer { ImageProcessor.isSIMDEnabled = prev }

        let sepia = matrix { ipsdk_color_matrix_sepia($0) }
        let tint = matrix { ipsdk_color_matrix_tint($0, 64, 160, 255, 0.35) }

        ImageProcessor.isSIMDEnabled = true
        let simdMul = multiply(tint, sepia)
        let simdOut = apply(simdMul, to: source)

        ImageProcessor.isSIMDEnabled = false
        let scalarMul = multiply(tint, sepia)
        let scalarOut = apply(scalarMul, to: source)

        for (a, b) in zip(simdMul, scalarMul) {
            XCTAssertEqual(a, b, accuracy: 1e-12)
        }
        XCTAssertEqual(simdOut, scalarOut)
    }
}
