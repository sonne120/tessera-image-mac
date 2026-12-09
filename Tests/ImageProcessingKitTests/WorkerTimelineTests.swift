import XCTest
@testable import ImageProcessingKit

final class WorkerTimelineTests: XCTestCase {
    func testEmptyRunsReturnsNil() {
        XCTAssertNil(WorkerTimeline(runs: []))
    }

    func testBuildsSortedLanesAndNormalizedFractions() {
        let rect = TileRect(x: 0, y: 0, width: 10, height: 10)
        let runs = [
            TileRun(
                index: 2,
                rect: rect,
                worker: 1,
                threadID: 102,
                outputRect: rect,
                startNanoseconds: 1_500_000,
                endNanoseconds: 2_500_000,
                durationNanoseconds: 1_000_000
            ),
            TileRun(
                index: 0,
                rect: rect,
                worker: 0,
                threadID: 101,
                outputRect: rect,
                startNanoseconds: 1_000_000,
                endNanoseconds: 2_000_000,
                durationNanoseconds: 1_000_000
            ),
            TileRun(
                index: 1,
                rect: rect,
                worker: 0,
                threadID: 101,
                outputRect: rect,
                startNanoseconds: 2_000_000,
                endNanoseconds: 3_000_000,
                durationNanoseconds: 1_000_000
            ),
        ]

        let timeline = WorkerTimeline(runs: runs)
        XCTAssertNotNil(timeline)
        XCTAssertEqual(timeline?.originNanoseconds, 1_000_000)
        XCTAssertEqual(timeline?.spanNanoseconds, 2_000_000)
        XCTAssertEqual(timeline?.spanMilliseconds ?? 0, 2.0, accuracy: 0.0001)
        XCTAssertEqual(timeline?.lanes.map(\.workerId), [0, 1])
        XCTAssertEqual(timeline?.totalTiles, 3)
        XCTAssertEqual(timeline?.workersBusy ?? 0, 1.5, accuracy: 0.0001)

        let lane0 = timeline?.lanes[0]
        XCTAssertEqual(lane0?.segments.map(\.tileIndex), [0, 1])
        XCTAssertEqual(lane0?.utilization ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lane0?.segments[0].startFraction ?? -1, 0.0, accuracy: 0.0001)
        XCTAssertEqual(lane0?.segments[0].widthFraction ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(lane0?.segments[1].startFraction ?? -1, 0.5, accuracy: 0.0001)

        let lane1 = timeline?.lanes[1]
        XCTAssertEqual(lane1?.segments.map(\.tileIndex), [2])
        XCTAssertEqual(lane1?.utilization ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(lane1?.segments[0].startFraction ?? -1, 0.25, accuracy: 0.0001)
        XCTAssertEqual(lane1?.segments[0].widthFraction ?? -1, 0.5, accuracy: 0.0001)
    }
}
