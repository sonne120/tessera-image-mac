import Foundation

public struct WorkerTimeline: Sendable, Equatable {
    public struct Segment: Identifiable, Sendable, Equatable {
        public let id: Int
        public let tileIndex: Int
        public let workerId: Int
        public let startOffsetNanoseconds: UInt64
        public let durationNanoseconds: UInt64
        public let startFraction: Double
        public let widthFraction: Double

        public var milliseconds: Double {
            Double(durationNanoseconds) / 1_000_000
        }

        public var startMilliseconds: Double {
            Double(startOffsetNanoseconds) / 1_000_000
        }
    }

    public struct Lane: Identifiable, Sendable, Equatable {
        public let workerId: Int
        public let segments: [Segment]
        public let busyNanoseconds: UInt64
        public let utilization: Double

        public var id: Int { workerId }

        public var busyMilliseconds: Double {
            Double(busyNanoseconds) / 1_000_000
        }
    }

    public let originNanoseconds: UInt64
    public let spanNanoseconds: UInt64
    public let lanes: [Lane]
    public let totalTiles: Int
    public let workersBusy: Double

    public var spanMilliseconds: Double {
        Double(spanNanoseconds) / 1_000_000
    }

    public init?(runs: [TileRun], summary: TileSummary? = nil) {
        guard !runs.isEmpty else { return nil }

        let origin = runs.map(\.startNanoseconds).min() ?? 0
        let end = runs.map(\.endNanoseconds).max() ?? origin
        let span = max(end > origin ? end - origin : 1, 1)
        let spanDouble = Double(span)

        var grouped: [Int: [TileRun]] = [:]
        for run in runs {
            let worker = run.worker ?? 0
            grouped[worker, default: []].append(run)
        }

        var totalWorkNs: UInt64 = 0
        let builtLanes: [Lane] = grouped.keys.sorted().map { workerId in
            let workerRuns = (grouped[workerId] ?? []).sorted {
                if $0.startNanoseconds != $1.startNanoseconds {
                    return $0.startNanoseconds < $1.startNanoseconds
                }
                return $0.index < $1.index
            }

            var laneBusyNs: UInt64 = 0
            let segments: [Segment] = workerRuns.map { run in
                let startOffset = run.startNanoseconds >= origin ? run.startNanoseconds - origin : 0
                let rawEndOffset = run.endNanoseconds >= origin ? run.endNanoseconds - origin : startOffset
                let duration = run.durationNanoseconds > 0
                    ? run.durationNanoseconds
                    : (rawEndOffset >= startOffset ? rawEndOffset - startOffset : 0)
                laneBusyNs += duration

                return Segment(
                    id: run.index,
                    tileIndex: run.index,
                    workerId: workerId,
                    startOffsetNanoseconds: startOffset,
                    durationNanoseconds: duration,
                    startFraction: min(max(Double(startOffset) / spanDouble, 0), 1),
                    widthFraction: min(max(Double(duration) / spanDouble, 0), 1)
                )
            }

            totalWorkNs += laneBusyNs
            let utilization = min(max(Double(laneBusyNs) / spanDouble, 0), 1)
            return Lane(
                workerId: workerId,
                segments: segments,
                busyNanoseconds: laneBusyNs,
                utilization: utilization
            )
        }

        self.originNanoseconds = origin
        self.spanNanoseconds = span
        self.lanes = builtLanes
        self.totalTiles = runs.count
        self.workersBusy = summary?.workersBusy ?? (Double(totalWorkNs) / spanDouble)
    }
}
