import AppKit
import ImageProcessingKit
import SwiftUI
import UniformTypeIdentifiers

enum CropAspect: String, CaseIterable, Identifiable {
    case free = "Free"
    case square = "1:1"
    case fourThree = "4:3"
    case sixteenNine = "16:9"
    case original = "Original"

    var id: String { rawValue }

    func ratio(imageWidth: Int, imageHeight: Int) -> Double? {
        switch self {
        case .free: return nil
        case .square: return 1.0
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        case .original: return Double(imageWidth) / Double(max(1, imageHeight))
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let maxSteps = 24
    static let gridRange = 1.0...16.0
    /// The app's starting grid. `TileGrid.standard` (4 × 8) stays the SDK default that the golden tests pin.
    static let defaultGrid = TileGrid(rows: 8, cols: 8)
    static let resizeRange = 1...8192
    static let zoomRange: ClosedRange<CGFloat> = 0.05...32
    private static let shortestVisibleCall = 600.0

    @Published private(set) var tabs: [DocumentTab] = []
    @Published private(set) var activeTabID: UUID? {
        // The hint belongs to the tab it was made on.
        didSet { if oldValue != activeTabID { dismissUndoHint() } }
    }
    @Published private(set) var activity: String?
    @Published var errorMessage: String?
    @Published var showTiles = false
    @Published var showWorkers = true
    @Published var showHistory = true
    @Published var showTimeline = false
    @Published var useSIMD = ImageProcessor.isSIMDEnabled {
        didSet { ImageProcessor.isSIMDEnabled = useSIMD }
    }
    @Published private(set) var playback: TilePlayback?

    /// Shown on the canvas for a few seconds after a change, with a one-click undo.
    struct UndoHint: Equatable {
        let text: String
        /// History steps the change added; a preset or the FX Stack adds several.
        let steps: Int
    }

    @Published private(set) var undoHint: UndoHint?
    private var undoHintTask: Task<Void, Never>?

    private func showUndoHint(_ text: String, steps: Int) {
        undoHintTask?.cancel()
        undoHint = UndoHint(text: text, steps: steps)
        undoHintTask = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { undoHint = nil }
        }
    }

    func dismissUndoHint() {
        undoHintTask?.cancel()
        undoHint = nil
    }

    /// Takes back everything the last change added, however many steps it was.
    func undoLastChange() {
        guard let hint = undoHint, !isBusy else { return }
        dismissUndoHint()
        jump(to: max(0, cursor - hint.steps))
    }

    var fitScale: CGFloat = 1

    @Published var showBenchmark = false
    @Published var benchmarkOperation = BenchmarkOperation.blur
    @Published private(set) var benchmarkRows: [BenchmarkRow] = []
    @Published private(set) var benchmarkRunning = false

    @Published var gridRows = Double(AppModel.defaultGrid.rows)
    @Published var gridCols = Double(AppModel.defaultGrid.cols)
    @Published var sharpenPerTile = true
    @Published var sharpenSeamless = true

    @Published var blurDirect = false
    @Published var blurSeamless = true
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
    @Published var sobelPerTile = true
    @Published var sobelSeamless = true
    @Published var tintColor = AppModel.defaultTintColor
    @Published var tintAmount = ImageFilter.defaultTintAmount
    @Published var tintPerTile = true

    @Published var hueDegrees = 0.0
    @Published var saturation = 1.0
    @Published var levelsBlack = 0.0
    @Published var levelsWhite = 255.0
    @Published var gammaValue = 1.0
    @Published var gaussianSigma = 3.0
    @Published var bilateralSpatialSigma = 4.0
    @Published var bilateralRangeSigma = 30.0
    @Published var vignetteStrength = 0.5
    @Published var vignetteRadius = 0.7
    @Published var filmGrainAmount = 0.25

    @Published var colorStack: [ColorStackLayer] = [.brightnessContrast, .tint]
    @Published var colorStackIncludeBlur = false
    @Published var colorStackBlurRadius = 8.0
    @Published var colorStackComparisonText: String?
    /// Starts with the two most common finishing touches, in the order they are normally applied.
    @Published var fxStack: [FXStackLayer] = [.sharpen, .vignette]

    @Published private(set) var histogram: ImageHistogram?
    private var histogramTask: Task<Void, Never>?

    private static let recipesDefaultsKey = "tessera.customRecipes"
    private static let recentFilesDefaultsKey = "tessera.recentFiles"
    static let maxRecentFiles = 8

    /// Images opened before, newest first. Kept across launches.
    @Published private(set) var recentFiles: [URL] = AppModel.loadRecentFiles()

    private static func loadRecentFiles() -> [URL] {
        (UserDefaults.standard.stringArray(forKey: recentFilesDefaultsKey) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .prefix(maxRecentFiles)
            .map { URL(fileURLWithPath: $0) }
    }

    private func setRecentFiles(_ urls: [URL]) {
        recentFiles = Array(urls.prefix(AppModel.maxRecentFiles))
        UserDefaults.standard.set(recentFiles.map(\.path), forKey: AppModel.recentFilesDefaultsKey)
    }

    private func noteRecentFile(_ url: URL) {
        let file = url.standardizedFileURL
        setRecentFiles([file] + recentFiles.filter { $0.standardizedFileURL != file })
    }

    private func forgetRecentFile(_ url: URL) {
        let file = url.standardizedFileURL
        setRecentFiles(recentFiles.filter { $0.standardizedFileURL != file })
    }

    func clearRecentFiles() {
        setRecentFiles([])
    }

    @Published var recipes: [FilterRecipe] = AppModel.loadRecipes()
    @Published var selectedRecipeID: UUID? = AppModel.loadRecipes().first(where: { !$0.isBuiltIn })?.id
    @Published var newRecipeName = ""
    @Published var cropMode = true
    @Published var cropAspect: CropAspect = .free
    @Published var cropX = 0
    @Published var cropY = 0
    @Published var cropWidth = 0
    @Published var cropHeight = 0

    @Published var livePreview = true
    @Published private(set) var previewImage: CGImage?
    private var previewTask: Task<Void, Never>?
    private var cachedPreviewProxy: (stepID: UUID, buffer: PixelBuffer)?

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

    var compareTarget: CompareTarget {
        get { activeTab?.compareTarget ?? .original }
        set { mutateActiveTab { $0.compareTarget = newValue } }
    }

    var pinnedCompareStepID: UUID? {
        activeTab?.pinnedCompareStepID
    }

    func pinCompareStep(_ stepID: UUID) {
        mutateActiveTab {
            $0.pinnedCompareStepID = stepID
            $0.compareTarget = .pinned
            $0.compare = true
            $0.showOriginal = false
        }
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

    var gridIsStandard: Bool { grid == AppModel.defaultGrid }

    func resetGrid() {
        gridRows = Double(AppModel.defaultGrid.rows)
        gridCols = Double(AppModel.defaultGrid.cols)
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
        case .blur, .blurSeamless, .sharpenSeamless, .sobelSeamless, .resize, .resizeTiled, .grayscale,
             .brightnessContrast, .invert, .sepia, .hueSaturation, .gaussianBlur,
             .bilateral, .levelsGamma, .vignette, .filmGrain, .colorMatrix, .colorMatrixBlur, .colorMatrixGamma: return grid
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
        if let buffer = currentStep?.buffer,
           let ratio = cropAspect.ratio(imageWidth: buffer.width, imageHeight: buffer.height),
           rect.width > 0, rect.height > 0 {
            let maxW = buffer.width - rect.x
            let maxH = buffer.height - rect.y
            var w = rect.width
            var h = Int((Double(w) / ratio).rounded())
            if h > maxH {
                h = maxH
                w = Int((Double(h) * ratio).rounded())
            }
            if w > maxW {
                w = maxW
                h = Int((Double(w) / ratio).rounded())
            }
            cropX = rect.x
            cropY = rect.y
            cropWidth = max(1, w)
            cropHeight = max(1, h)
            return
        }
        cropX = rect.x
        cropY = rect.y
        cropWidth = rect.width
        cropHeight = rect.height
    }

    func selectCropAspect(_ aspect: CropAspect) {
        cropAspect = aspect
        guard let buffer = currentStep?.buffer,
              let ratio = aspect.ratio(imageWidth: buffer.width, imageHeight: buffer.height)
        else { return }
        let maxW = Double(buffer.width) * 0.85
        let maxH = Double(buffer.height) * 0.85
        var w = maxW
        var h = w / ratio
        if h > maxH {
            h = maxH
            w = h * ratio
        }
        let rw = max(1, Int(w.rounded()))
        let rh = max(1, Int(h.rounded()))
        cropX = max(0, (buffer.width - rw) / 2)
        cropY = max(0, (buffer.height - rh) / 2)
        cropWidth = rw
        cropHeight = rh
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
        if blurDirect { return .blurDirect(radius: radius) }
        return blurSeamless ? .blurSeamless(radius: radius) : .blur(radius: radius)
    }

    var sobelFilter: ImageFilter {
        if !sobelPerTile { return .sobel }
        return sobelSeamless ? .sobelSeamless : .sobel
    }

    var hueSaturationFilter: ImageFilter {
        .hueSaturation(hue: (hueDegrees * 10).rounded() / 10, saturation: (saturation * 100).rounded() / 100)
    }

    var levelsGammaFilter: ImageFilter {
        let bp = min(max(Int(levelsBlack.rounded()), 0), 254)
        let wp = min(max(Int(levelsWhite.rounded()), bp + 1), 255)
        return .levelsGamma(blackPoint: bp, whitePoint: wp, gamma: (gammaValue * 100).rounded() / 100)
    }

    var gaussianFilter: ImageFilter {
        .gaussianBlur(sigma: (gaussianSigma * 10).rounded() / 10)
    }

    var bilateralFilter: ImageFilter {
        .bilateral(
            spatialSigma: (bilateralSpatialSigma * 10).rounded() / 10,
            rangeSigma: (bilateralRangeSigma * 10).rounded() / 10
        )
    }

    var vignetteFilter: ImageFilter {
        .vignette(
            strength: (vignetteStrength * 100).rounded() / 100,
            radius: (vignetteRadius * 100).rounded() / 100
        )
    }

    var filmGrainFilter: ImageFilter {
        .filmGrain(amount: (filmGrainAmount * 100).rounded() / 100, seed: 42)
    }

    func refreshHistogram() {
        histogramTask?.cancel()
        guard let buffer = (showOriginal ? steps.first?.buffer : currentStep?.buffer) else {
            histogram = nil
            return
        }
        let g = grid
        histogramTask = Task {
            if let hist = try? await ImageProcessor.shared.histogram(of: buffer, grid: g), !Task.isCancelled {
                histogram = hist
            }
        }
    }

    func applyAutoLevels() {
        guard canApply else { return }
        if let hist = histogram {
            let bounds = hist.autoLevelsBounds()
            levelsBlack = Double(bounds.blackPoint)
            levelsWhite = Double(bounds.whitePoint)
            apply(.levelsGamma(blackPoint: bounds.blackPoint, whitePoint: bounds.whitePoint, gamma: (gammaValue * 100).rounded() / 100))
        } else if let buffer = currentStep?.buffer {
            Task {
                if let hist = try? await ImageProcessor.shared.histogram(of: buffer, grid: grid) {
                    histogram = hist
                    let bounds = hist.autoLevelsBounds()
                    levelsBlack = Double(bounds.blackPoint)
                    levelsWhite = Double(bounds.whitePoint)
                    apply(.levelsGamma(blackPoint: bounds.blackPoint, whitePoint: bounds.whitePoint, gamma: (gammaValue * 100).rounded() / 100))
                }
            }
        }
    }

    func toggleColorStackLayer(_ layer: ColorStackLayer) {
        if let idx = colorStack.firstIndex(of: layer) {
            colorStack.remove(at: idx)
        } else {
            colorStack.append(layer)
        }
    }

    private func filter(for layer: ColorStackLayer) -> ImageFilter {
        switch layer {
        case .grayscale: return .grayscale
        case .sepia: return .sepia
        case .invert: return .invert
        case .brightnessContrast: return brightnessContrastFilter
        case .hueSaturation: return hueSaturationFilter
        case .tint: return tintFilter
        case .levels: return levelsGammaFilter
        }
    }

    /// The matrix a layer contributes. Levels gives only its black and white point here;
    /// its gamma is not linear and runs after the whole matrix (see `colorStackGamma`).
    private func matrix(for layer: ColorStackLayer) -> [Double]? {
        if layer == .levels, case let .levelsGamma(blackPoint, whitePoint, _) = levelsGammaFilter {
            return ImageProcessor.levelsMatrix(blackPoint: blackPoint, whitePoint: whitePoint)
        }
        return ImageProcessor.colorMatrix(for: filter(for: layer))
    }

    var fusedColorMatrix: [Double]? {
        guard !colorStack.isEmpty else { return nil }
        var acc: [Double]?
        for layer in colorStack {
            guard let m = matrix(for: layer) else { continue }
            acc = acc.map { ImageProcessor.multiplyColorMatrices(m, $0) } ?? m
        }
        return acc
    }

    /// Gamma from the Levels layer, when the layer is on and gamma is not neutral. Applied after the matrix.
    var colorStackGamma: Double? {
        guard colorStack.contains(.levels), case let .levelsGamma(_, _, gamma) = levelsGammaFilter, gamma != 1
        else { return nil }
        return gamma
    }

    /// The single filter the stack turns into.
    private func fusedColorStackFilter(_ matrix: [Double]) -> ImageFilter {
        let radius = colorStackIncludeBlur ? max(1, Int(colorStackBlurRadius.rounded())) : 0
        if let gamma = colorStackGamma {
            return .colorMatrixGamma(matrix, gamma: gamma, blurRadius: radius)
        }
        return radius > 0 ? .colorMatrixBlur(matrix, radius: radius) : .colorMatrix(matrix)
    }

    func applyColorStack() {
        guard canApply, let matrix = fusedColorMatrix else { return }
        var text = "Fused \(colorStack.count) layers"
        if let gamma = colorStackGamma { text += String(format: " + Gamma(%.2f)", gamma) }
        if colorStackIncludeBlur { text += " + Blur(\(max(1, Int(colorStackBlurRadius.rounded()))))" }
        colorStackComparisonText = text + (text.contains("+") ? " in 1 pass" : " into 1 pass")
        apply(fusedColorStackFilter(matrix))
    }

    func benchmarkColorStackVsSequential() {
        guard canApply, !colorStack.isEmpty, let buffer = currentStep?.buffer, let matrix = fusedColorMatrix else { return }
        let filters = colorStack.map { filter(for: $0) }
        let fused: ImageFilter = colorStackGamma.map { .colorMatrixGamma(matrix, gamma: $0, blurRadius: 0) } ?? .colorMatrix(matrix)
        let g = grid
        activity = "Comparing sequential vs fused\u{2026}"
        filterTask = Task {
            do {
                var seqMs = 0.0
                var cur = buffer
                for f in filters {
                    let res = try await ImageProcessor.shared.apply(f, to: cur, grid: g)
                    seqMs += res.milliseconds
                    cur = res.buffer
                }
                let fusedRes = try await ImageProcessor.shared.apply(fused, to: buffer, grid: g)
                let speedup = seqMs / max(0.001, fusedRes.milliseconds)
                colorStackComparisonText = String(
                    format: "%d passes: %.1f ms vs 1 fused: %.1f ms (%.1f\u{00D7})",
                    filters.count, seqMs, fusedRes.milliseconds, speedup
                )
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            activity = nil
            filterTask = nil
        }
    }

    var currentHistoryFilters: [ImageFilter] {
        steps.dropFirst().prefix(cursor).compactMap(\.filter)
    }

    private static func loadRecipes() -> [FilterRecipe] {
        guard let data = UserDefaults.standard.data(forKey: recipesDefaultsKey),
              let saved = try? JSONDecoder().decode([FilterRecipe].self, from: data)
        else { return FilterRecipe.builtIn }
        return FilterRecipe.builtIn + saved
    }

    private func persistCustomRecipes() {
        let custom = recipes.filter { !$0.isBuiltIn }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: AppModel.recipesDefaultsKey)
        }
    }

    func toggleFXStackLayer(_ layer: FXStackLayer) {
        if let idx = fxStack.firstIndex(of: layer) {
            fxStack.remove(at: idx)
        } else {
            fxStack.append(layer)
        }
    }

    func filter(for layer: FXStackLayer) -> ImageFilter {
        switch layer {
        case .blur: return blurFilter
        case .gaussianBlur: return gaussianFilter
        case .bilateral: return bilateralFilter
        case .sharpen: return sharpenFilter
        case .sobel: return sobelFilter
        case .vignette: return vignetteFilter
        case .filmGrain: return filmGrainFilter
        }
    }

    /// The current slider value of an effect, as the FX tab shows it.
    func valueText(for layer: FXStackLayer) -> String {
        switch layer {
        case .blur: return "\(Int(blurRadius.rounded())) px"
        case .gaussianBlur: return String(format: "%.1f", gaussianSigma)
        case .bilateral: return String(format: "%.1f / %.0f", bilateralSpatialSigma, bilateralRangeSigma)
        case .sharpen: return String(format: "%.1f", sharpenAmount)
        case .sobel: return ""
        case .vignette: return String(format: "%.2f", vignetteStrength)
        case .filmGrain: return String(format: "%.2f", filmGrainAmount)
        }
    }

    /// The stack as filters, in the order the effects were switched on.
    var fxStackFilters: [ImageFilter] { fxStack.map { filter(for: $0) } }

    func applyFXStack() {
        guard !fxStack.isEmpty else { return }
        applyRecipe(FilterRecipe(name: "FX Stack", filters: fxStackFilters))
    }

    func saveFXStackAsRecipe(named name: String) {
        saveRecipe(fxStackFilters, name: name, defaultPrefix: "FX Stack")
    }

    func saveCurrentAsRecipe() {
        saveRecipe(currentHistoryFilters, name: newRecipeName, defaultPrefix: "Custom Recipe")
        newRecipeName = ""
    }

    private func saveRecipe(_ filters: [ImageFilter], name: String, defaultPrefix: String) {
        guard !filters.isEmpty else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let customCount = recipes.filter { !$0.isBuiltIn }.count
        let name = trimmed.isEmpty ? "\(defaultPrefix) \(customCount + 1)" : trimmed
        let recipe = FilterRecipe(name: name, filters: filters, isBuiltIn: false)
        recipes.append(recipe)
        selectedRecipeID = recipe.id
        persistCustomRecipes()
    }

    var builtInRecipes: [FilterRecipe] {
        recipes.filter(\.isBuiltIn)
    }

    var customRecipes: [FilterRecipe] {
        recipes.filter { !$0.isBuiltIn }
    }

    func deleteRecipe(_ recipe: FilterRecipe) {
        guard !recipe.isBuiltIn else { return }
        recipes.removeAll { $0.id == recipe.id }
        if selectedRecipeID == recipe.id {
            selectedRecipeID = customRecipes.first?.id
        }
        persistCustomRecipes()
    }

    func applyRecipe(_ recipe: FilterRecipe) {
        let filters = ImageProcessor.fuseColorFilters(recipe.filters)
        guard canApply, !filters.isEmpty, let tabID = activeTabID, var buffer = currentStep?.buffer,
              var beforeImage = currentStep?.image
        else { return }
        clearPreview()
        dismissUndoHint()
        showOriginal = false
        let space = colorSpace

        filterTask = Task {
            var completed = 0
            do {
                for (index, filter) in filters.enumerated() {
                    try Task.checkCancellation()
                    let position = "\(recipe.name) \(index + 1)/\(filters.count)"
                    activity = "\(position): \(filter.title)\u{2026}"
                    (buffer, beforeImage) = try await runStep(
                        filter, on: buffer, before: beforeImage, colorSpace: space, tabID: tabID,
                        label: filters.count > 1 ? position : nil
                    )
                    completed += 1
                }
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            playback = nil
            activity = nil
            filterTask = nil
            if completed > 0 {
                // A cancelled or failed chain still leaves its finished steps in the history.
                let text = completed == filters.count
                    ? "\(recipe.name) applied"
                    : "\(recipe.name): \(completed) of \(filters.count) steps applied"
                showUndoHint(text, steps: completed)
            }
        }
    }

    func batchProcessFolder(using recipe: FilterRecipe? = nil) {
        let rawFilters = recipe?.filters ?? currentHistoryFilters
        let filters = ImageProcessor.fuseColorFilters(rawFilters)
        guard !isBusy, !filters.isEmpty else {
            errorMessage = "Apply at least one filter or choose a preset before batch processing."
            return
        }

        let inputPanel = NSOpenPanel()
        inputPanel.canChooseFiles = false
        inputPanel.canChooseDirectories = true
        inputPanel.allowsMultipleSelection = false
        inputPanel.message = "Choose a folder of images to process"
        guard inputPanel.runModal() == .OK, let inputDir = inputPanel.url else { return }

        let outputPanel = NSOpenPanel()
        outputPanel.canChooseFiles = false
        outputPanel.canChooseDirectories = true
        outputPanel.canCreateDirectories = true
        outputPanel.allowsMultipleSelection = false
        outputPanel.message = "Choose the output folder for processed images"
        guard outputPanel.runModal() == .OK, let outputDir = outputPanel.url else { return }

        let allowedExts = Set(["png", "jpg", "jpeg", "tiff", "tif", "heic", "bmp", "webp"])
        let urls = (try? FileManager.default.contentsOfDirectory(at: inputDir, includingPropertiesForKeys: nil))?
            .filter { allowedExts.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []

        guard !urls.isEmpty else {
            errorMessage = "No supported image files found in \(inputDir.lastPathComponent)."
            return
        }

        let g = grid
        let fmt = exportFormat
        let quality = exportQuality
        let preserveMeta = exportPreserveMetadata
        activity = "Batch processing 0/\(urls.count)\u{2026}"

        filterTask = Task {
            var processed = 0
            do {
                for url in urls {
                    try Task.checkCancellation()
                    let decoded = try ImageCodec.decode(url)
                    var buf = decoded.buffer
                    for filter in filters {
                        let res = try await ImageProcessor.shared.apply(filter, to: buf, grid: g)
                        buf = res.buffer
                    }
                    guard let outImg = ImageCodec.makeImage(from: buf, colorSpace: decoded.colorSpace) else {
                        continue
                    }
                    let stem = (url.lastPathComponent as NSString).deletingPathExtension
                    let outURL = outputDir.appendingPathComponent("\(stem)-processed.\(fmt.fileExtension)")
                    try ImageCodec.write(
                        outImg,
                        to: outURL,
                        format: fmt,
                        quality: quality,
                        metadata: preserveMeta ? decoded.metadata : nil
                    )
                    processed += 1
                    activity = "Batch processing \(processed)/\(urls.count)\u{2026}"
                }
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            activity = nil
            filterTask = nil
        }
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
        let amt = (sharpenAmount * 10).rounded() / 10
        let rad = (sharpenRadius * 10).rounded() / 10
        let thr = Int(sharpenThreshold.rounded())
        return (sharpenPerTile && sharpenSeamless)
            ? .sharpenSeamless(amount: amt, radius: rad, threshold: thr)
            : .sharpen(amount: amt, radius: rad, threshold: thr)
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
                                colorSpace: decoded.colorSpace,
                                metadata: decoded.metadata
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
                    noteRecentFile(urls[index])
                case let .failure(error):
                    forgetRecentFile(urls[index])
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
        dismissUndoHint()
        activeTabID = id
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectTab(tabs[index].id)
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

    @Published var exportFormat: ExportFormat = .png
    @Published var exportQuality: Double = 0.9
    @Published var exportPreserveMetadata = true

    func export() {
        guard !isBusy, let tab = activeTab, let step = tab.currentStep else { return }
        let panel = NSSavePanel()
        let formats = ExportFormat.availableFormats
        if !formats.contains(exportFormat), let first = formats.first {
            exportFormat = first
        }
        panel.allowedContentTypes = [exportFormat.utType]
        panel.canCreateDirectories = true
        let baseName = (tab.fileName as NSString).deletingPathExtension
        let stem = baseName.isEmpty ? "image" : baseName
        panel.nameFieldStringValue = "\(stem)-processed.\(exportFormat.fileExtension)"

        let accessory = NSHostingView(
            rootView: ExportAccessoryView(model: self, panel: panel, stem: stem, formats: formats)
        )
        accessory.frame = NSRect(x: 0, y: 0, width: 340, height: 92)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ImageCodec.write(
                step.image,
                to: url,
                format: exportFormat,
                quality: exportQuality,
                metadata: exportPreserveMetadata ? tab.metadata : nil
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewImage = nil
    }

    func schedulePreview(_ filter: ImageFilter) {
        previewTask?.cancel()
        guard livePreview, canApply, let step = currentStep else {
            previewImage = nil
            return
        }
        let stepID = step.id
        let sourceBuffer = step.buffer
        let space = colorSpace

        previewTask = Task {
            try? await Task.sleep(nanoseconds: 85_000_000)
            guard !Task.isCancelled else { return }

            do {
                let proxyBuffer: PixelBuffer
                if let cached = cachedPreviewProxy, cached.stepID == stepID {
                    proxyBuffer = cached.buffer
                } else if sourceBuffer.width > 640 {
                    let scale = 640.0 / Double(sourceBuffer.width)
                    let pw = 640
                    let ph = max(1, Int((Double(sourceBuffer.height) * scale).rounded()))
                    let resized = try await ImageProcessor.shared.apply(.resizeDirect(width: pw, height: ph), to: sourceBuffer)
                    cachedPreviewProxy = (stepID, resized.buffer)
                    proxyBuffer = resized.buffer
                } else {
                    proxyBuffer = sourceBuffer
                }

                guard !Task.isCancelled else { return }
                let result = try await ImageProcessor.shared.apply(filter, to: proxyBuffer, grid: .wholeImage)
                guard !Task.isCancelled else { return }
                if let img = ImageCodec.makeImage(from: result.buffer, colorSpace: space) {
                    previewImage = img
                }
            } catch {
                // Ignore cancelled or invalid preview attempts
            }
        }
    }

    func apply(_ filter: ImageFilter) {
        clearPreview()
        guard !isBusy, let tabID = activeTabID, let step = currentStep else { return }
        dismissUndoHint()
        activity = "Applying \(filter.title)\u{2026}"
        showOriginal = false

        let buffer = step.buffer
        let before = step.image
        let space = colorSpace

        filterTask = Task {
            var done = false
            do {
                _ = try await runStep(filter, on: buffer, before: before, colorSpace: space, tabID: tabID)
                done = true
            } catch is CancellationError {
            } catch {
                errorMessage = error.localizedDescription
            }
            playback = nil
            activity = nil
            filterTask = nil
            if done { showUndoHint("\(filter.title) applied", steps: 1) }
        }
    }

    /// Runs one filter with the tile animation and pushes the result to the history.
    /// Shared by single filters, presets and the FX Stack, so every step lights its tiles the same way.
    private func runStep(
        _ filter: ImageFilter, on buffer: PixelBuffer, before: CGImage, colorSpace space: CGColorSpace, tabID: UUID,
        label: String? = nil
    ) async throws -> (buffer: PixelBuffer, image: CGImage) {
        let grid = grid(for: filter)

        let plan = ImageProcessor.plan(width: buffer.width, height: buffer.height, grid: grid)
        let rects = plan?.tiles.map(\.rect) ?? []
        var tiles = TilePlayback(
            title: label.map { "\($0) \u{00B7} \(filter.title)" } ?? filter.title,
            tint: filter.tint,
            rects: rects,
            workersUsed: filter.isDirect ? 0 : (plan?.workersUsed ?? 0),
            isDirect: filter.isDirect,
            before: before,
            cells: Array(repeating: TilePlayback.Cell(), count: rects.count)
        )
        let playbackID = tiles.id
        let animate = showWorkers
        playback = animate ? tiles : nil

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
        // Cancelled while the tiles were being replayed: the result exists but must not be applied.
        try Task.checkCancellation()

        push(
            HistoryStep(
                title: filter.title,
                symbol: filter.symbol,
                buffer: result.buffer,
                image: image,
                milliseconds: result.milliseconds,
                filter: filter,
                grid: result.grid,
                tiles: result.tiles,
                summary: result.summary,
                isDirect: filter.isDirect,
                before: before
            ),
            to: tabID
        )
        return (result.buffer, image)
    }

    /// True whenever something is running that Cancel can stop: a filter, a preset or FX Stack,
    /// a batch, a comparison, or a replay of tiles.
    var canCancel: Bool {
        if let filterTask { return !filterTask.isCancelled }
        return playback?.replay != nil
    }

    /// One Cancel for the whole app. While a change is being made, in any phase, it means
    /// "do not apply this": the step being computed or replayed is dropped and nothing else starts.
    /// Steps of a preset or FX Stack that already finished stay in the history.
    func cancel() {
        guard let filterTask else {
            // Replay Tiles: nothing is being changed, so cancelling just ends the replay.
            skipPlayback()
            return
        }
        filterTask.cancel()
        if playback?.replay != nil {
            skipPlayback()
        } else {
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
        dismissUndoHint()
        mutateActiveTab { $0.undo() }
    }

    func redo() {
        guard canRedo else { return }
        dismissUndoHint()
        mutateActiveTab { $0.redo() }
    }

    func jump(to index: Int) {
        guard !isBusy else { return }
        dismissUndoHint()
        mutateActiveTab { $0.jump(to: index) }
    }

    func revert() {
        jump(to: 0)
    }
}
