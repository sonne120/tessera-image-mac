import AppKit
import ImageProcessingKit
import SwiftUI

@main
struct TesseraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window(Theme.appName, id: "main") {
            ContentView()
                .environmentObject(model)
        }
        .defaultSize(width: 1180, height: 760)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open\u{2026}") { model.openPanel() }
                    .keyboardShortcut("o", modifiers: .command)
                    .disabled(model.isBusy)
                Menu("Open Recent") {
                    ForEach(model.recentFiles, id: \.self) { url in
                        Button(url.lastPathComponent) { model.open(url) }
                    }
                    Divider()
                    Button("Clear Menu") { model.clearRecentFiles() }
                }
                .disabled(model.recentFiles.isEmpty || model.isBusy)
                Button("Close Tab") {
                    if model.hasImage {
                        model.closeActiveTab()
                    } else {
                        NSApp.keyWindow?.performClose(nil)
                    }
                }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(model.isBusy)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Export\u{2026}") { model.export() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Batch Process Folder\u{2026}") { model.batchProcessFolder() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(model.isBusy || model.currentHistoryFilters.isEmpty)
                Divider()
                Button("Revert to Original") { model.revert() }
                    .disabled(!model.canUndo)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo)
                Button("Redo") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { model.zoomIn() }
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(!model.hasImage)
                Button("Zoom Out") { model.zoomOut() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!model.hasImage)
                Button("Zoom to Fit") { model.zoomToFit() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!model.hasImage)
                Button("Actual Size") { model.zoomToActualSize() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                    .disabled(!model.hasImage)
                Divider()
                Toggle("Show Original", isOn: $model.showOriginal)
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!model.hasImage)
                Toggle("Compare Before and After", isOn: $model.compare)
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(!model.canCompare)
                Divider()
                Toggle("Show Tile Grid", isOn: $model.showTiles)
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(!model.hasImage)
                Toggle("Animate Workers", isOn: $model.showWorkers)
                    .keyboardShortcut("g", modifiers: [.command, .option])
                Toggle("Worker Timeline", isOn: $model.showTimeline)
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(!model.hasImage)
                Toggle("History Strip", isOn: $model.showHistory)
                    .keyboardShortcut("y", modifiers: .command)
                Divider()
            }
            CommandMenu("Image") {
                Button("Resize") { model.apply(model.resizeFilter) }
                    .disabled(!model.canApply)
                Divider()
                ForEach(ImageTransform.displayOrder, id: \.self) { transform in
                    Button(transform.title) { model.apply(.transform(transform)) }
                        .disabled(!model.canApply)
                }
                Divider()
                Button(model.cropMode ? "Stop Selecting Crop" : "Select Crop Area") { model.toggleCropMode() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(!model.hasImage)
                Button("Crop to Selection") { model.applyCrop() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.canCrop)
            }
            CommandMenu("Color") {
                Button("Apply Color Stack") { model.applyColorStack() }
                    .disabled(!model.canApply || model.colorStack.isEmpty)
                Button("Auto-Levels") { model.applyAutoLevels() }
                    .disabled(!model.canApply)
                Divider()
                Button("Brightness / Contrast") { model.apply(model.brightnessContrastFilter) }
                    .disabled(!model.canApply)
                Button("Hue / Saturation") { model.apply(model.hueSaturationFilter) }
                    .disabled(!model.canApply)
                Button("Levels / Gamma") { model.apply(model.levelsGammaFilter) }
                    .disabled(!model.canApply)
                Button("Color Tint") { model.apply(model.tintFilter) }
                    .disabled(!model.canApply)
                Divider()
                Button("Grayscale") { model.apply(.grayscale) }
                    .disabled(!model.canApply)
                Button("Invert") { model.apply(.invert) }
                    .disabled(!model.canApply)
                Button("Sepia") { model.apply(.sepia) }
                    .disabled(!model.canApply)
            }
            // Titles carry the inspector's current values, so the menu says what it is about to apply.
            CommandMenu("Filter") {
                Button("Blur (\(Int(model.blurRadius.rounded())) px)") { model.apply(model.blurFilter) }
                    .keyboardShortcut("1", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button("Gaussian Blur (\(String(format: "%.1f", model.gaussianSigma)))") { model.apply(model.gaussianFilter) }
                    .keyboardShortcut("2", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button(
                    "Bilateral Filter (\(String(format: "%.1f", model.bilateralSpatialSigma)) / \(Int(model.bilateralRangeSigma.rounded())))"
                ) { model.apply(model.bilateralFilter) }
                    .keyboardShortcut("3", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button("Sharpen (\(String(format: "%.1f", model.sharpenAmount)))") { model.apply(model.sharpenFilter) }
                    .keyboardShortcut("4", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button("Sobel Edges") { model.apply(model.sobelFilter) }
                    .keyboardShortcut("5", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button("Vignette (\(String(format: "%.2f", model.vignetteStrength)))") { model.apply(model.vignetteFilter) }
                    .keyboardShortcut("6", modifiers: [.command, .option])
                    .disabled(!model.canApply)
                Button("Film Grain (\(String(format: "%.2f", model.filmGrainAmount)))") { model.apply(model.filmGrainFilter) }
                    .keyboardShortcut("7", modifiers: [.command, .option])
                    .disabled(!model.canApply)
            }
            CommandMenu("Presets") {
                ForEach(model.builtInRecipes) { recipe in
                    Button(recipe.name) { model.applyRecipe(recipe) }
                        .disabled(!model.canApply)
                }
                if !model.customRecipes.isEmpty {
                    Divider()
                    ForEach(model.customRecipes) { recipe in
                        Button(recipe.name) { model.applyRecipe(recipe) }
                            .disabled(!model.canApply)
                    }
                }
                Divider()
                Button("Apply FX Stack") { model.applyFXStack() }
                    .disabled(!model.canApply || model.fxStack.isEmpty)
                Button("Save Current as Preset") { model.saveCurrentAsRecipe() }
                    .disabled(model.isBusy || model.currentHistoryFilters.isEmpty)
                Menu("Batch with Preset") {
                    ForEach(model.recipes) { recipe in
                        Button("\(recipe.name)\u{2026}") { model.batchProcessFolder(using: recipe) }
                    }
                }
                .disabled(model.isBusy)
            }
            CommandMenu("Engine") {
                Toggle("Use SIMD / NEON", isOn: $model.useSIMD)
                Divider()
                Button("Benchmark\u{2026}") { model.showBenchmark = true }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!model.canApply)
                Button("Replay Tiles") { model.replayCurrentStep() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canReplay)
                Divider()
                Button("Cancel Processing") { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.canCancel)
            }
            CommandGroup(before: .windowList) {
                Button("Show Previous Tab") { model.selectPreviousTab() }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                    .disabled(model.tabs.count < 2 || model.isBusy)
                Button("Show Next Tab") { model.selectNextTab() }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                    .disabled(model.tabs.count < 2 || model.isBusy)
                Divider()
                if !model.tabs.isEmpty {
                    ForEach(Array(model.tabs.prefix(9).enumerated()), id: \.element.id) { index, tab in
                        Toggle(
                            tab.fileName,
                            isOn: Binding(
                                get: { model.activeTabID == tab.id },
                                set: { _ in model.selectTab(at: index) }
                            )
                        )
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                        .disabled(model.isBusy)
                    }
                    Divider()
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
