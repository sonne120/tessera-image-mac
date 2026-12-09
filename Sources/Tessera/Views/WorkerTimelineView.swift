import ImageProcessingKit
import SwiftUI

struct WorkerTimelineView: View {
    @EnvironmentObject private var model: AppModel
    @State private var hoveredSegment: WorkerTimeline.Segment?

    private var timeline: WorkerTimeline? {
        guard !model.showOriginal, let step = model.currentStep else { return nil }
        return WorkerTimeline(runs: step.tiles, summary: step.summary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            if let timeline {
                timelineBody(timeline)
            } else {
                Text("Apply a filter to inspect per-worker tile execution.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.bar)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
        }
        .onChange(of: model.cursor) { _, _ in
            hoveredSegment = nil
        }
        .onChange(of: model.activeTabID) { _, _ in
            hoveredSegment = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("WORKER TIMELINE")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(.secondary)

            if let timeline, let step = model.currentStep {
                Text("\(step.title) \u{00B7} \(timeline.totalTiles) \(timeline.totalTiles == 1 ? "tile" : "tiles") \u{00B7} span \(TileOverlay.duration(timeline.spanMilliseconds)) \u{00B7} \(String(format: "%.1f", timeline.workersBusy)) busy")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            if let seg = hoveredSegment {
                Text("Tile #\(seg.tileIndex) \u{00B7} W\(seg.workerId) \u{00B7} +\(TileOverlay.duration(seg.startMilliseconds)) \u{00B7} \(TileOverlay.duration(seg.milliseconds))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Theme.worker(seg.workerId))
                    .lineLimit(1)
            }

            Button {
                model.showTimeline = false
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide the worker timeline (\u{2325}\u{2318}T)")
            .accessibilityLabel("Hide Worker Timeline")
        }
    }

    private func timelineBody(_ timeline: WorkerTimeline) -> some View {
        VStack(spacing: 4) {
            axisHeader(spanMs: timeline.spanMilliseconds)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(timeline.lanes) { lane in
                        WorkerLaneRow(
                            lane: lane,
                            isDirect: model.currentStep?.isDirect ?? false,
                            hoveredSegment: $hoveredSegment
                        )
                    }
                }
            }
            .frame(maxHeight: 150)
        }
    }

    private func axisHeader(spanMs: Double) -> some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 44, height: 12)
            HStack {
                Text("0 ms")
                Spacer()
                Text(TileOverlay.duration(spanMs * 0.5))
                Spacer()
                Text(TileOverlay.duration(spanMs))
            }
            .font(.system(size: 9.5).monospacedDigit())
            .foregroundStyle(.tertiary)
            Color.clear.frame(width: 40, height: 12)
        }
    }
}

private struct WorkerLaneRow: View {
    let lane: WorkerTimeline.Lane
    let isDirect: Bool
    @Binding var hoveredSegment: WorkerTimeline.Segment?

    var body: some View {
        let color = Theme.worker(isDirect ? nil : lane.workerId)
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(isDirect ? "Main" : "W\(lane.workerId)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 44, alignment: .leading)

            GeometryReader { proxy in
                let trackWidth = max(proxy.size.width, 1)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.card)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Theme.stroke, lineWidth: 0.5)
                        )

                    ForEach(lane.segments) { seg in
                        let x = CGFloat(seg.startFraction) * trackWidth
                        let w = max(2, CGFloat(seg.widthFraction) * trackWidth)
                        let isHovered = hoveredSegment?.id == seg.id

                        ZStack {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(color.opacity(isHovered ? 0.95 : 0.72))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .strokeBorder(Color.white.opacity(isHovered ? 0.85 : 0.15), lineWidth: isHovered ? 1 : 0.5)
                                )
                            if w >= 22 {
                                Text("\(seg.tileIndex)")
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.black.opacity(0.8))
                                    .lineLimit(1)
                            }
                        }
                        .frame(width: w, height: 14)
                        .offset(x: x)
                        .onHover { hovering in
                            if hovering {
                                hoveredSegment = seg
                            } else if hoveredSegment?.id == seg.id {
                                hoveredSegment = nil
                            }
                        }
                    }
                }
            }
            .frame(height: 16)

            Text("\(Int((lane.utilization * 100).rounded()))%")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 40, alignment: .trailing)
        }
    }
}
