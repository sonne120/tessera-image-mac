import AppKit
import ImageProcessingKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    static let maxSteps = 24
    static let gridRange = 1.0...16.0
    static let resizeRange = 1...8192
    static let zoomRange: ClosedRange<CGFloat> = 0.05...32
    private static let shortestVisibleCall = 600.0

    @Published private(set) var tabs: [DocumentTab] = []
    @Published private(set) var activeTabID: UUID?
    @Published private(set) var activity: String?
    @Published var errorMessage: String?
    @Published var showTiles = false
    @Published var showWorkers = true
    @Published var showHistory = true
    @Published private(set) var playback: TilePlayback?

    var fitScale: CGFloat = 1

    @Published var showBenchmark = false
    @Published var benchmarkOperation = BenchmarkOperation.blur
    @Published private(set) var benchmarkRows: [BenchmarkRow] = []
    @Published private(set) var benchmarkRunning = false

    @Published var gridRows = Double(TileGrid.standard.rows)
    @Published var gridCols = Double(TileGrid.standard.cols)
    @Published var sharpenPerTile = false

    @Published var blurDirect = false
    @Published var resizeDirect = false
    @Published var resizeWidth = ImageFilter.resizeTarget
    @Published var resizeHeight = ImageFilter.resizeTarget
    @Published var resizeTileSide = 100.0

    @Published var blurRadius = Double(ImageFilter.defaultBlurRadius)
    @Published var sharpenAmount = ImageFilter.defaultSharpenAmount
    @Published var sharpenRadius = ImageFilter.defaultSharpenRadius
    @Published var sharpenThreshold = Double(ImageFilter.defaultSharpenThreshold)
    static let defaultTintColor = Color(red: 0.38, green: 0.62, blue: 1.00)

    @Published var brightness = 0.0
    @Published var contrast = 1.0
    @Published var sobelPerTile = false
    @Published var tintColor = AppModel.defaultTintColor
    @Published var tintAmount = ImageFilter.defaultTintAmount
    @Published var tintPerTile = false
    @Published var cropMode = true
    @Published var cropX = 0
    @Published var cropY = 0
    @Published var cropWidth = 0
    @Published var cropHeight = 0

    private var replayPause: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var benchmarkTask: Task<Void, Never>?

    private var activeIndex: Int? {
        guard let activeTabID else { return nil }
        return tabs.firstIndex { $0.id == activeTabID }
    }

    var activeTab: DocumentTab? {
        activeIndex.map { tabs[$0] }
    }

    private func mutateActiveTab(_ body: (inout DocumentTab) -> Void) {
        guard let idx = activeIndex else { return }
        body(&tabs[idx])
    }

    var steps: [HistoryStep] { activeTab?.steps ?? [] }
    var cursor: Int { activeTab?.cursor ?? 0 }
    var fileName: String? { activeTab?.fileName }

    var showOriginal: Bool {
        get { activeTab?.showOriginal ?? false }
        set { mutateActiveTab { $0.showOriginal = newValue } }
    }

    var zoom: CGFloat? {
        get { activeTab?.zoom }
        set { mutateActiveTab { $0.zoom = newValue } }
    }

    var compare: Bool {
        get { activeTab?.compare ?? false }
        set { mutateActiveTab { $0.compare = newValue } }
    }

    var comparePosition: CGFloat {
        get { activeTab?.comparePosition ?? 0.5 }
        set { mutateActiveTab { $0.comparePosition = newValue } }
    }

    private var colorSpace: CGColorSpace {
        activeTab?.colorSpace ?? CGColorSpaceCreateDeviceRGB()
    }

    var currentStep: HistoryStep? { activeTab?.currentStep }
    var hasImage: Bool { !steps.isEmpty }
    var isBusy: Bool { activity != nil || benchmarkRunning }
    var canApply: Bool { hasImage && !isBusy }
    var canUndo: Bool { (activeTab?.canUndo ?? false) && !isBusy }
    var canRedo: Bool { (activeTab?.canRedo ?? false) && !isBusy }
    var displayedImage: CGImage? { activeTab?.displayedImage }
    var canCompare: Bool { activeTab?.canCompare ?? false }
    var compareImage: CGImage? { activeTab?.compareImage }

    var grid: TileGrid {
        TileGrid(rows: Int(gridRows.rounded()), cols: Int(gridCols.rounded()))
    }

    var gridIsStandard: Bool { grid == .standard }

    func resetGrid() {
        gridRows = Double(TileGrid.standard.rows)
        gridCols = Double(TileGrid.standard.cols)
    }

    var previewPlan: TilePlan? {
        guard let buffer = currentStep?.buffer else { return nil }
        return ImageProcessor.plan(width: buffer.width, height: buffer.height, grid: grid)
    }

    var gridText: String {
        "\(grid.rows) \u{00D7} \(grid.cols) tiles"
    }

    func grid(for filter: ImageFilter) -> TileGrid {
        switch filter {
        case .sharpen: return sharpenPerTile ? grid : .wholeImage
        case .sobel: return sobelPerTile ? grid : .wholeImage
        case .tint: return tintPerTile ? grid : .wholeImage
        case .blurDirect, .resizeDirect, .transform, .crop: return .wholeImage
        case .blur, .resize, .resizeTiled, .grayscale, .composite, .brightnessContrast, .invert, .sepia: return grid
        }
    }

    var cropRect: TileRect? {
        guard let buffer = currentStep?.buffer else { return nil }
        guard cropWidth > 0, cropHeight > 0 else {
            return TileRect(x: 0, y: 0, width: buffer.width, height: buffer.height)
        }
        let x = min(max(cropX, 0), buffer.width - 1)
        let y = min(max(cropY, 0), buffer.height - 1)
        let width = min(max(cropWidth, 1), buffer.width - x)
        let height = min(max(cropHeight, 1), buffer.height - y)
        return TileRect(x: x, y: y, width: width, height: height)
    }

    var cropCoversImage: Bool {
        guard let buffer = currentStep?.buffer, let rect = cropRect else { return true }
        return rect.width == buffer.width && rect.height == buffer.height
    }

    var canCrop: Bool { canApply && !cropCoversImage }

    var cropText: String {
        guard let rect = cropRect else { return "No image" }
        return "\(rect.width) \u{00D7} \(rect.height) at \(rect.x), \(rect.y)"
    }

    func setCrop(_ rect: TileRect) {
        cropX = rect.x
        cropY = rect.y
        cropWidth = rect.width
        cropHeight = rect.height
    }

    func toggleCropMode() {
        cropMode.toggle()
    }

    func clearCrop() {
        cropX = 0
        cropY = 0
        cropWidth = 0
        cropHeight = 0
    }

    func applyCrop() {
        guard canCrop, let rect = cropRect else { return }
        apply(.crop(rect))
        clearCrop()
    }

    var blurFilter: ImageFilter {
        let radius = Int(blurRadius.rounded())
        return blurDirect ? .blurDirect(radius: radius) : .blur(radius: radius)
    }

    var resizeTiledSize: (width: Int, height: Int) {
        let side = Int(resizeTileSide.rounded())
        return (grid.cols * side, grid.rows * side)
    }

    var resizeTiledText: String {
        let size = resizeTiledSize
        return "To \(size.width) \u{00D7} \(size.height) \u{00B7} \(gridText)"
    }

    var resizeFilter: ImageFilter {
        guard resizeDirect else {
            let size = resizeTiledSize
            return .resizeTiled(width: size.width, height: size.height)
        }
        let range = AppModel.resizeRange
        return .resizeDirect(
            width: min(max(resizeWidth, range.lowerBound), range.upperBound),
            height: min(max(resizeHeight, range.lowerBound), range.upperBound)
        )
    }

    func setResizeTarget(scale factor: Double) {
        guard let buffer = currentStep?.buffer else { return }
        let range = AppModel.resizeRange
        resizeWidth = min(max(Int((Double(buffer.width) * factor).rounded()), range.lowerBound), range.upperBound)
        resizeHeight = min(max(Int((Double(buffer.height) * factor).rounded()), range.lowerBound), range.upperBound)
    }

    var sharpenFilter: ImageFilter {
        .sharpen(
            amount: (sharpenAmount * 10).rounded() / 10,
            radius: (sharpenRadius * 10).rounded() / 10,
            threshold: Int(sharpenThreshold.rounded())
        )
    }

    var brightnessContrastFilter: ImageFilter {
        .brightnessContrast(brightness: Int(brightness.rounded()), contrast: (contrast * 100).rounded() / 100)
    }

    var brightnessContrastIsNeutral: Bool {
        brightnessContrastFilter == .brightnessContrast(brightness: 0, contrast: 1)
    }

    func resetBrightnessContrast() {
        brightness = 0
        contrast = 1
    }

    var sharpenUsesDefaults: Bool {
        sharpenFilter == .sharpen(
            amount: ImageFilter.defaultSharpenAmount,
            radius: ImageFilter.defaultSharpenRadius,
            threshold: ImageFilter.defaultSharpenThreshold
        )
    }

    func resetSharpen() {
        sharpenAmount = ImageFilter.defaultSharpenAmount
        sharpenRadius = ImageFilter.defaultSharpenRadius
        sharpenThreshold = Double(ImageFilter.defaultSharpenThreshold)
    }

    var tintFilter: ImageFilter {
        let srgb = NSColor(tintColor).usingColorSpace(.sRGB) ?? NSColor(AppModel.defaultTintColor)
        let red = Int((srgb.redComponent * 255).rounded())
        let green = Int((srgb.greenComponent * 255).rounded())
        let blue = Int((srgb.blueComponent * 255).rounded())
        return .tint(
            red: min(max(red, 0), 255),
            green: min(max(green, 0), 255),
            blue: min(max(blue, 0), 255),
            amount: (tintAmount * 100).rounded() / 100
        )
    }

    var tintUsesDefaults: Bool {
        tintFilter == {
            let srgb = NSColor(AppModel.defaultTintColor).usingColorSpace(.sRGB) ?? .systemBlue
            return .tint(
                red: Int((srgb.redComponent * 255).rounded()),
                green: Int((srgb.greenComponent * 255).rounded()),
                blue: Int((srgb.blueComponent * 255).rounded()),
                amount: ImageFilter.defaultTintAmount
            )
        }()
    }

    func resetTint() {
        tintColor = AppModel.defaultTintColor
        tintAmount = ImageFilter.defaultTintAmount
    }

    func openPanel() {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose one or more images to open"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            open(panel.urls)
        }
    }

    func open(_ url: URL) {
        open([url])
    }

    func open(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        activity = urls.count == 1
            ? "Opening \(urls[0].lastPathComponent)\u{2026}"
            : "Opening \(urls.count) images\u{2026}"

        Task {
            let results: [(Int, Result<DocumentTab, Error>)] = await withTaskGroup(
                of: (Int, Result<DocumentTab, Error>).self
            ) { group in
                for (index, url) in urls.enumerated() {
                    group.addTask(priority: .userInitiated) {
                        do {
                            let decoded = try ImageCodec.decode(url)
                            guard let image = ImageCodec.makeImage(from: decoded.buffer, colorSpace: decoded.colorSpace) else {
                                throw ImageCodecError.cannotCreateImage
                            }
                            let tab = DocumentTab(
                                url: url,
                                fileName: url.lastPathComponent,
                                steps: [
                                    HistoryStep(
                                        title: "Original",
                                        symbol: "photo",
                                        buffer: decoded.buffer,
                                        image: image,
                                        milliseconds: nil
                                    )
                                ],
                                colorSpace: decoded.colorSpace
                            )
                            return (index, .success(tab))
                        } catch {
                            return (index, .failure(error))
                        }
                    }
                }

                var collected: [(Int, Result<DocumentTab, Error>)] = []
                for await item in group {
                    collected.append(item)
                }
                return collected.sorted { $0.0 < $1.0 }
            }

            var openedID: UUID?
            var errors: [String] = []
            for (index, result) in results {
                switch result {
                case let .success(tab):
                    tabs.append(tab)
                    openedID = tab.id
                case let .failure(error):
                    errors.append("\(urls[index].lastPathComponent): \(error.localizedDescription)")
                }
            }
            if let openedID {
                activeTabID = openedID
            }
            if !errors.isEmpty {
                errorMessage = errors.joined(separator: "\n")
            }
            activity = nil
        }
    }

    func selectTab(_ id: UUID) {
        guard !isBusy, tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
    }

    func selectNextTab() {
        guard !isBusy, tabs.count > 1, let idx = activeIndex else { return }
        activeTabID = tabs[(idx + 1) % tabs.count].id
    }

    func selectPreviousTab() {
        guard !isBusy, tabs.count > 1, let idx = activeIndex else { return }
        activeTabID = tabs[(idx - 1 + tabs.count) % tabs.count].id
    }

    func closeTab(_ id: UUID) {
        guard !isBusy, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: idx)
        if activeTabID == id {
            if tabs.isEmpty {
                activeTabID = nil
            } else {
                activeTabID = tabs[min(idx, tabs.count - 1)].id
            }
        }
    }

    func closeActiveTab() {
        if let activeTabID {
            closeTab(activeTabID)
        }
    }

    func closeOtherTabs(keeping id: UUID) {
        guard !isBusy, let kept = tabs.first(where: { $0.id == id }) else { return }
        tabs = [kept]
        activeTabID = kept.id
    }

    func export() {
        guard !isBusy, let tab = activeTab, let step = tab.currentStep else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = tab.suggestedExportName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ImageCodec.write(step.image, to: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func apply(_ filter: ImageFilter) {
        guard !isBusy, let tabID = activeTabID, let step = currentStep else { return }
        activity = "Applying \(filter.title)\u{2026}"
        showOriginal = false

        let buffer = step.buffer
        let before = step.image
        let space = colorSpace
        let grid = grid(for: filter)

        let plan = ImageProcessor.plan(width: buffer.width, height: buffer.height, grid: grid)
        let rects = plan?.tiles.map(\.rect) ?? []
        var tiles = TilePlayback(
            title: filter.title,
            tint: filter.tint,
            rects: rects,
            workersUsed: filter.isDirect ? 0 : (plan?.workersUsed ?? 0),
            isDirect: filter.isDirect,
            before: before,
            cells: Array(repeating: TilePlayback.Cell(), count: rects.count)
        )
        let playbackID = tiles.id
        let animate = showWorkers
        if animate { playback = tiles }

        filterTask = Task {
            do {
                let result = try await ImageProcessor.shared.applyObserved(
                    filter, to: buffer, grid: grid, capturePixels: animate
                ) { [weak self] event in
                    let image = event.pixels.flatMap { ImageCodec.makeImage(from: $0, colorSpace: space) }
                    let update = TileUpdate(event: event, image: image)
                    Task { @MainActor in self?.record(update, playbackID: playbackID) }
                }
                guard let image = ImageCodec.makeImage(from: result.buffer, colorSpace: space) else {
                    throw ImageCodecError.cannotCreateImage
                }

                if playback?.id == playbackID {
                    tiles.load(result.tiles, result: image)
                    tiles.milliseconds = result.milliseconds
                    if result.milliseconds < AppModel.shortestVisibleCall {
                        await replay(tiles)
                    }
                }

                push(
                    HistoryStep(
                        title: filter.title,
                        symbol: filter.symbol,
                        buffer: result.buffer,
                        image: image,
                        milliseconds: result.milliseconds,
                        grid: result.grid,
                        tiles: result.tiles,
                        summary: result.summary,
                        isDirect: filter.isDirect,
                        before: before
                    ),
                    to: tabID
                )
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            playback = nil
            activity = nil
            filterTask = nil
        }
    }

    var canCancel: Bool { filterTask != nil && playback?.replay == nil && !(filterTask?.isCancelled ?? false) }

    func cancel() {
        if playback?.replay != nil {
            skipPlayback()
        } else if let filterTask {
            filterTask.cancel()
            playback = nil
            activity = "Cancelling\u{2026}"
        }
    }

    private struct TileUpdate: @unchecked Sendable {
        let event: TileEvent
        let image: CGImage?
    }

    private func record(_ update: TileUpdate, playbackID: UUID) {
        let event = update.event
        guard var tiles = playback, tiles.id == playbackID, tiles.replay == nil,
              tiles.cells.indices.contains(event.index)
        else { return }
        tiles.cells[event.index].worker = event.worker
        switch event.phase {
        case .started:
            tiles.cells[event.index].start = event.nanoseconds
        case .finished:
            tiles.cells[event.index].end = event.nanoseconds
            tiles.cells[event.index].image = update.image
        }
        playback = tiles
    }

    private func replay(_ finished: TilePlayback) async {
        var tiles = finished
        let duration = tiles.cells.count == 1 ? 0.8 : 1.6
        tiles.startReplay(duration: duration)
        playback = tiles

        let pause = Task {
            _ = try? await Task.sleep(nanoseconds: UInt64((duration + 0.35) * 1_000_000_000))
        }
        replayPause = pause
        await pause.value
        replayPause = nil
    }

    func skipPlayback() {
        replayPause?.cancel()
    }

    var canReplay: Bool { !isBusy && !showOriginal && (currentStep?.canReplay ?? false) }

    func replayCurrentStep() {
        guard canReplay, let step = currentStep, let before = step.before else { return }
        activity = "Replaying \(step.title)\u{2026}"

        var tiles = TilePlayback(
            title: step.title,
            tint: Theme.accent,
            rects: step.tiles.map(\.rect),
            workersUsed: step.summary?.workersUsed ?? 0,
            isDirect: step.isDirect,
            before: before,
            cells: Array(repeating: TilePlayback.Cell(), count: step.tiles.count)
        )
        tiles.load(step.tiles, result: step.image)
        tiles.milliseconds = step.milliseconds

        Task {
            await replay(tiles)
            playback = nil
            activity = nil
        }
    }

    private func push(_ step: HistoryStep, to tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[idx].push(step, maxSteps: AppModel.maxSteps)
    }

    func setZoom(_ scale: CGFloat) {
        zoom = min(max(scale, AppModel.zoomRange.lowerBound), AppModel.zoomRange.upperBound)
    }

    func zoomIn() { setZoom((zoom ?? fitScale) * 1.5) }
    func zoomOut() { setZoom((zoom ?? fitScale) / 1.5) }
    func zoomToFit() { zoom = nil }
    func zoomToActualSize() { zoom = 1 }

    var zoomText: String {
        guard let zoom else { return "Fit \u{00B7} \(Int((fitScale * 100).rounded()))%" }
        return "\(Int((zoom * 100).rounded()))%"
    }

    private func benchmarkFilter() -> ImageFilter {
        switch benchmarkOperation {
        case .blur: return .blur(radius: Int(blurRadius.rounded()))
        case .resize: return .resize
        case .grayscale: return .grayscale
        case .sharpen: return sharpenFilter
        case .composite: return .composite
        case .brightnessContrast: return brightnessContrastFilter
        case .invert: return .invert
        case .sepia: return .sepia
        case .sobel: return .sobel
        case .tint: return tintFilter
        }
    }

    func runBenchmark() {
        guard !isBusy, let buffer = currentStep?.buffer else { return }

        let filter = benchmarkFilter()
        let includeDirect = benchmarkOperation.hasDirectCall
        benchmarkRows = []
        benchmarkRunning = true

        benchmarkTask = Task {
            do {
                let entries = try await ImageProcessor.shared.benchmark(
                    filter, on: buffer, grids: BenchmarkRow.grids,
                    includeDirect: includeDirect, repeats: BenchmarkRow.repeats
                ) { [weak self] entries in
                    Task { @MainActor in self?.showBenchmark(entries, final: false) }
                }
                showBenchmark(entries, final: true)
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            benchmarkRunning = false
            benchmarkTask = nil
        }
    }

    private func showBenchmark(_ entries: [BenchmarkEntry], final: Bool) {
        guard final || benchmarkRunning else { return }
        benchmarkRows = entries.enumerated().map { BenchmarkRow(id: $0.offset, entry: $0.element) }
    }

    func stopBenchmark() {
        benchmarkTask?.cancel()
    }

    var fastestBenchmarkGrid: TileGrid? {
        benchmarkRows.first { $0.entry.isFastest }?.entry.grid
    }

    func adoptFastestGrid() {
        guard let grid = fastestBenchmarkGrid else { return }
        gridRows = Double(grid.rows)
        gridCols = Double(grid.cols)
    }

    func undo() {
        guard canUndo else { return }
        mutateActiveTab { $0.undo() }
    }

    func redo() {
        guard canRedo else { return }
        mutateActiveTab { $0.redo() }
    }

    func jump(to index: Int) {
        guard !isBusy else { return }
        mutateActiveTab { $0.jump(to: index) }
    }

    func revert() {
        jump(to: 0)
    }
}
