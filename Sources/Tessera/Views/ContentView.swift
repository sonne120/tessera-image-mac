import ImageProcessingKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if !model.tabs.isEmpty {
                    DocumentTabBar()
                }
                CanvasView()
                if model.showTimeline {
                    WorkerTimelineView()
                }
                if model.showHistory {
                    HistoryPanel()
                }
                StatusBar()
            }
            InspectorView()
                .frame(width: 308)
        }
        .frame(minWidth: 960, minHeight: 620)
        .background(Theme.canvasBottom)
        .navigationTitle(model.fileName ?? Theme.appName)
        .navigationSubtitle(subtitle)
        .toolbarBackground(Theme.bar, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.openPanel()
                } label: {
                    Label("Open", systemImage: "folder")
                }
                .help("Open an image (\u{2318}O)")
                .disabled(model.isBusy)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .help("Undo (\u{2318}Z)")
                .disabled(!model.canUndo)

                Button {
                    model.redo()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                }
                .help("Redo (\u{21E7}\u{2318}Z)")
                .disabled(!model.canRedo)

                Toggle(isOn: $model.showOriginal) {
                    Label("Original", systemImage: "square.split.2x1")
                }
                .help("Show the original image (\u{2318}B)")
                .disabled(!model.hasImage)

                Toggle(isOn: $model.compare) {
                    Label("Compare", systemImage: "rectangle.lefthalf.inset.filled")
                }
                .help("Before/after curtain: drag the divider across the image (\u{21E7}\u{2318}B)")
                .disabled(!model.canCompare)

                Menu {
                    Toggle("Show Tile Grid", isOn: $model.showTiles)
                        .disabled(!model.hasImage)
                    Toggle("Animate Workers", isOn: $model.showWorkers)
                    Toggle("Worker Timeline", isOn: $model.showTimeline)
                        .disabled(!model.hasImage)
                    Toggle("History Strip", isOn: $model.showHistory)
                    Divider()
                    Button("Replay Tiles") { model.replayCurrentStep() }
                        .disabled(!model.canReplay)
                } label: {
                    Label("View", systemImage: "eye")
                }
                .help("Canvas overlays, worker timeline, history, and replay")

                ControlGroup {
                    Button {
                        model.zoomOut()
                    } label: {
                        Label("Zoom Out", systemImage: "minus.magnifyingglass")
                    }
                    .help("Zoom out (\u{2318}\u{2212})")
                    Button {
                        model.zoomToFit()
                    } label: {
                        Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Fit the image to the window (\u{2318}0)")
                    Button {
                        model.zoomIn()
                    } label: {
                        Label("Zoom In", systemImage: "plus.magnifyingglass")
                    }
                    .help("Zoom in (\u{2318}+). Pinch works too.")
                }
                .disabled(!model.hasImage)

                Button {
                    model.showBenchmark = true
                } label: {
                    Label("Benchmark", systemImage: "speedometer")
                }
                .help("Time a filter over a range of tile grids (\u{21E7}\u{2318}K)")
                .disabled(!model.canApply)

                Button {
                    model.export()
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .help("Export the result (\u{2318}S)")
                .disabled(!model.canApply)
            }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { isPresented in
                    if !isPresented { model.errorMessage = nil }
                }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(isPresented: $model.showBenchmark) {
            BenchmarkView()
                .environmentObject(model)
        }
        .preferredColorScheme(.dark)
    }

    private var subtitle: String {
        guard let step = model.currentStep else { return "ImageProcessingSDK" }
        if model.steps.count > 1 {
            return "\(step.sizeText) px \u{00B7} step \(model.cursor) of \(model.steps.count - 1)"
        }
        return "\(step.sizeText) px"
    }
}

struct StatusBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            if let step = model.currentStep {
                Label("\(step.sizeText) px", systemImage: "aspectratio")
                Text("RGBA \u{00B7} 8 bit")
                    .foregroundStyle(.tertiary)
                Label(model.zoomText, systemImage: "magnifyingglass")
            } else {
                Text("No image")
            }

            Spacer(minLength: 12)

            if model.hasImage {
                QuickImageActions()
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: 12)
            }

            if let step = model.currentStep, let timing = step.timingText, let work = step.workText {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Theme.resize)
                        .frame(width: 6, height: 6)
                    Text("\(step.title) \u{00B7} \(work) \u{00B7} \(timing)")
                }
            } else {
                Text("ImageProcessingSDK \u{00B7} \(ImageProcessor.workerCount) workers")
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .background(Theme.bar)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
        }
    }
}

/// Rotate, flip and crop as one-click icons in the status bar. The full controls stay in the Image tab;
/// these sit below the canvas so the image itself keeps its size and nothing is drawn over it.
struct QuickImageActions: View {
    @EnvironmentObject private var model: AppModel

    private static let transforms: [ImageTransform] = [.rotateLeft, .rotateRight, .flipHorizontal, .flipVertical]

    private var hasSelection: Bool { !model.cropCoversImage }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Self.transforms, id: \.self) { transform in
                Button {
                    model.apply(.transform(transform))
                } label: {
                    Image(systemName: transform.symbol)
                        .font(.system(size: 12))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .help(transform.title)
                .disabled(!model.canApply)
            }

            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 1, height: 14)

            Button {
                if hasSelection {
                    model.applyCrop()
                } else {
                    model.toggleCropMode()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: hasSelection ? "checkmark" : "crop")
                        .font(.system(size: 11, weight: hasSelection ? .semibold : .regular))
                    Text("Crop")
                }
                .foregroundStyle(hasSelection || model.cropMode ? Theme.crop : .secondary)
                .contentShape(Rectangle())
            }
            .help(
                hasSelection
                    ? "Crop to the selection (\u{2318}\u{21A9})"
                    : (model.cropMode ? "Crop selection is on: drag on the image (\u{2318}K)" : "Select a crop area (\u{2318}K)")
            )
            .disabled(hasSelection ? !model.canCrop : model.isBusy)
        }
        .buttonStyle(.plain)
    }
}
