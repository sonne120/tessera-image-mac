import AppKit
import ImageProcessingKit
import SwiftUI
import UniformTypeIdentifiers

struct BenchmarkView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if model.benchmarkRows.isEmpty {
                Text("Runs the operation \(BenchmarkRow.repeats) times on each grid and keeps the best time. The image is not changed.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
            } else {
                results
            }

            footer
        }
        .padding(20)
        .frame(width: 600)
        .background(Theme.panel)
        .onDisappear { model.stopBenchmark() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Benchmark")
                    .font(.system(size: 15, weight: .semibold))
                if let step = model.currentStep {
                    Text("\(step.sizeText) px \u{00B7} \(ImageProcessor.workerCount) workers")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("NEON", isOn: $model.useSIMD)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.tone)
                .disabled(model.benchmarkRunning)
                .help("Compare SIMD / NEON vs scalar performance")
            Picker("Operation", selection: $model.benchmarkOperation) {
                ForEach(BenchmarkOperation.allCases) { operation in
                    Text(operation.rawValue).tag(operation)
                }
            }
            .labelsHidden()
            .frame(width: 190)
            .disabled(model.benchmarkRunning)

            if model.benchmarkRunning {
                Button("Stop") { model.stopBenchmark() }
            } else {
                Button("Run") { model.runBenchmark() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(!model.hasImage || model.isBusy)
            }
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Grid").frame(width: 62, alignment: .leading)
                Text("Tiles").frame(width: 74, alignment: .leading)
                Text("Best of \(BenchmarkRow.repeats)").frame(maxWidth: .infinity, alignment: .leading)
                Text("Speedup").frame(width: 58, alignment: .trailing)
                Text("Busy").frame(width: 44, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            ForEach(model.benchmarkRows) { row in
                BenchmarkRowView(row: row, isFastest: row.entry.isFastest && !model.benchmarkRunning)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Speedup is against one tile (1 \u{00D7} 1). Busy is the tiles\u{2019} summed processing time divided by the time from the first tile starting to the last one finishing: the average number of workers that had a tile in hand.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let grid = model.fastestBenchmarkGrid, !model.benchmarkRunning {
                    Button("Use \(grid.rows) \u{00D7} \(grid.cols)") {
                        model.adoptFastestGrid()
                    }
                    .help("Set the tile grid in the inspector to the quickest one")
                    .disabled(grid == model.grid)
                }
                if !model.benchmarkRows.isEmpty && !model.benchmarkRunning {
                    Button("Copy Markdown") {
                        copyMarkdown()
                    }
                    .help("Copy the benchmark table in Markdown format")
                    Button("Export CSV\u{2026}") {
                        exportCSV()
                    }
                    .help("Save the benchmark results as a CSV file")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func markdownReport() -> String {
        var lines = [
            "| Grid | Tiles | Time, ms | Speedup vs 1 \u{00D7} 1 | Workers busy (avg) |",
            "|------|------:|---------:|-----------------:|-------------------:|",
        ]
        for row in model.benchmarkRows {
            let time = row.entry.bestMilliseconds.map { String(format: "%.2f", $0) } ?? "\u{2014}"
            let speedup = row.entry.speedup.map { String(format: "%.1f\u{00D7}", $0) } ?? "\u{2014}"
            let busy = row.entry.workersBusy.map { String(format: "%.1f", $0) } ?? "\u{2014}"
            lines.append("| \(row.label) | \(row.tilesText) | \(time) | \(speedup) | \(busy) |")
        }
        return lines.joined(separator: "\n")
    }

    private func csvReport() -> String {
        var lines = ["grid,tiles,best_ms,speedup,workers_busy,is_fastest"]
        for row in model.benchmarkRows {
            let time = row.entry.bestMilliseconds.map { String(format: "%.3f", $0) } ?? ""
            let speedup = row.entry.speedup.map { String(format: "%.2f", $0) } ?? ""
            let busy = row.entry.workersBusy.map { String(format: "%.2f", $0) } ?? ""
            lines.append("\"\(row.label)\",\"\(row.tilesText)\",\(time),\(speedup),\(busy),\(row.entry.isFastest)")
        }
        return lines.joined(separator: "\n")
    }

    private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdownReport(), forType: .string)
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "tessera-benchmark.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? csvReport().write(to: url, atomically: true, encoding: .utf8)
    }
}

struct BenchmarkRowView: View {
    let row: BenchmarkRow
    let isFastest: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(row.label)
                .fontWeight(isFastest ? .semibold : .regular)
                .frame(width: 62, alignment: .leading)
            Text(row.tilesText)
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .leading)

            if let milliseconds = row.entry.bestMilliseconds {
                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(isFastest ? Theme.resize : Theme.accent.opacity(0.75))
                            .frame(width: max(2, proxy.size.width * row.entry.relative))
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 10)
                    Text(TileOverlay.duration(milliseconds))
                        .frame(width: 62, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)

                Text(row.entry.speedup.map { String(format: "%.1f\u{00D7}", $0) } ?? "\u{2013}")
                    .foregroundStyle(isFastest ? Theme.resize : Color.primary)
                    .frame(width: 58, alignment: .trailing)
                Text(row.entry.workersBusy.map { String(format: "%.1f", $0) } ?? "\u{2013}")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            } else {
                Text(row.entry.status == .failed ? "not available for this image" : "waiting\u{2026}")
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isFastest ? Theme.resize.opacity(0.12) : Color.clear)
        )
    }
}
