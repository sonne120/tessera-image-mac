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
                Button("Revert to Original") { model.revert() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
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
                Button("Show Previous Tab") { model.selectPreviousTab() }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                    .disabled(model.tabs.count < 2 || model.isBusy)
                Button("Show Next Tab") { model.selectNextTab() }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                    .disabled(model.tabs.count < 2 || model.isBusy)
                Divider()
            }
            CommandMenu("Filter") {
                Button("Blur") { model.apply(model.blurFilter) }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Resize") { model.apply(model.resizeFilter) }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Grayscale") { model.apply(.grayscale) }
                    .keyboardShortcut("3", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Sharpen") { model.apply(model.sharpenFilter) }
                    .keyboardShortcut("4", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Composite: Blur \u{2192} Resize") { model.apply(.composite) }
                    .keyboardShortcut("5", modifiers: .command)
                    .disabled(!model.canApply)
                Divider()
                Button("Brightness / Contrast") { model.apply(model.brightnessContrastFilter) }
                    .keyboardShortcut("6", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Invert") { model.apply(.invert) }
                    .keyboardShortcut("7", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Sepia") { model.apply(.sepia) }
                    .keyboardShortcut("8", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Sobel Edges") { model.apply(.sobel) }
                    .keyboardShortcut("9", modifiers: .command)
                    .disabled(!model.canApply)
                Button("Color Tint") { model.apply(model.tintFilter) }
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
                Divider()
                Button("Cancel") { model.cancel() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.canCancel)
                Button("Benchmark\u{2026}") { model.showBenchmark = true }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!model.canApply)
                Divider()
                Toggle("Show Original", isOn: $model.showOriginal)
                    .keyboardShortcut("b", modifiers: .command)
                    .disabled(!model.hasImage)
                Toggle("Compare Before and After", isOn: $model.compare)
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(!model.canCompare)
                Toggle("Show Tile Grid", isOn: $model.showTiles)
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(!model.hasImage)
                Toggle("Show Workers at Work", isOn: $model.showWorkers)
                    .keyboardShortcut("g", modifiers: [.command, .option])
                Toggle("Show History", isOn: $model.showHistory)
                    .keyboardShortcut("y", modifiers: .command)
                Button("Replay Tiles") { model.replayCurrentStep() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.canReplay)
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
