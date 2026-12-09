import ImageProcessingKit
import SwiftUI

struct HistogramCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Histogram")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                if model.histogram != nil {
                    Button("Auto-Levels") {
                        model.applyAutoLevels()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tone)
                    .disabled(!model.canApply)
                }
            }

            if let hist = model.histogram {
                HistogramPlot(histogram: hist)
                    .frame(height: 68)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black.opacity(0.28))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 1)
                    )
            } else {
                Text("Open an image to compute its parallel R/G/B histogram.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .onChange(of: model.currentStep?.id, initial: true) { _, _ in
            model.refreshHistogram()
        }
        .onChange(of: model.showOriginal) { _, _ in
            model.refreshHistogram()
        }
    }
}

private struct HistogramPlot: View {
    let histogram: ImageHistogram

    var body: some View {
        Canvas { context, size in
            let maxVal = max(
                1,
                histogram.red.dropFirst().dropLast().max() ?? 1,
                histogram.green.dropFirst().dropLast().max() ?? 1,
                histogram.blue.dropFirst().dropLast().max() ?? 1
            )
            let scaleY = size.height / CGFloat(maxVal)
            let stepX = size.width / 255.0

            drawChannel(histogram.red, color: Color.red.opacity(0.45), context: &context, size: size, stepX: stepX, scaleY: scaleY)
            drawChannel(histogram.green, color: Color.green.opacity(0.42), context: &context, size: size, stepX: stepX, scaleY: scaleY)
            drawChannel(histogram.blue, color: Color.blue.opacity(0.45), context: &context, size: size, stepX: stepX, scaleY: scaleY)
            drawStroke(histogram.luma, color: Color.white.opacity(0.75), context: &context, size: size, stepX: stepX, scaleY: scaleY)
        }
        .padding(4)
    }

    private func drawChannel(_ bins: [Int], color: Color, context: inout GraphicsContext, size: CGSize, stepX: CGFloat, scaleY: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for i in 0..<min(256, bins.count) {
            let h = min(size.height, CGFloat(bins[i]) * scaleY)
            path.addLine(to: CGPoint(x: CGFloat(i) * stepX, y: size.height - h))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }

    private func drawStroke(_ bins: [Int], color: Color, context: inout GraphicsContext, size: CGSize, stepX: CGFloat, scaleY: CGFloat) {
        var path = Path()
        for i in 0..<min(256, bins.count) {
            let h = min(size.height, CGFloat(bins[i]) * scaleY)
            let pt = CGPoint(x: CGFloat(i) * stepX, y: size.height - h)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        context.stroke(path, with: .color(color), lineWidth: 1)
    }
}

struct ColorStackCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        FilterCard(
            title: model.colorStackIncludeBlur ? "Color Stack + Blur (Fused)" : "Color Stack (Fused)",
            subtitle: "\(model.colorStack.count) layers"
                + (model.colorStackGamma == nil ? "" : " + gamma")
                + (model.colorStackIncludeBlur ? " + blur" : "")
                + " \u{2192} 1 pass \u{00B7} \(model.gridText)",
            symbol: model.colorStackIncludeBlur ? "drop.halffull" : "slider.horizontal.3",
            tint: Theme.accent,
            isEnabled: model.canApply && !model.colorStack.isEmpty,
            action: { model.applyColorStack() }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                CardCaption("Colour layers merge into one matrix: one pass, however many layers.")
                ForEach(ColorStackLayer.allCases) { layer in
                    Toggle(isOn: Binding(
                        get: { model.colorStack.contains(layer) },
                        set: { _ in model.toggleColorStackLayer(layer) }
                    )) {
                        Text(layer.rawValue)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                }

                if model.colorStack.contains(.levels) {
                    Text(
                        model.colorStackGamma.map {
                            String(format: "Levels uses the Levels / Gamma sliders. Gamma %.2f runs last, after all layers.", $0)
                        } ?? "Levels uses the Levels / Gamma sliders (black and white point)."
                    )
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(isOn: $model.colorStackIncludeBlur) {
                    Text("+ Seamless Blur (halo)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.blur)

                if model.colorStackIncludeBlur {
                    ParameterSlider(
                        label: "Blur radius",
                        valueText: "\(Int(model.colorStackBlurRadius.rounded())) px",
                        value: $model.colorStackBlurRadius,
                        range: 1...40,
                        step: 1,
                        tint: Theme.blur
                    )
                }

                HStack {
                    Button("Compare vs Sequential") {
                        model.benchmarkColorStackVsSequential()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.accent)
                    .disabled(!model.canApply || model.colorStack.isEmpty)
                    Spacer()
                }

                if let text = model.colorStackComparisonText {
                    Text(text)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// One short line under a card's heading saying what the card is for.
struct CardCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FXStackCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var presetName = ""

    private var subtitle: String {
        let n = model.fxStack.count
        guard n > 0 else { return "No effects selected" }
        return "\(n) \(n == 1 ? "effect" : "effects") \u{2192} \(n) \(n == 1 ? "pass" : "passes") \u{00B7} \(model.gridText)"
    }

    var body: some View {
        FilterCard(
            title: "FX Stack",
            subtitle: subtitle,
            symbol: "square.stack.3d.up",
            tint: Theme.sharpen,
            isEnabled: model.canApply && !model.fxStack.isEmpty,
            action: { model.applyFXStack() }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                CardCaption("Effects run one after another, in the order you tick them: one pass each. Values come from the FX tab.")
                ForEach(FXStackLayer.allCases) { layer in
                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { model.fxStack.contains(layer) },
                            set: { _ in model.toggleFXStackLayer(layer) }
                        )) {
                            Text(layer.rawValue)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        Spacer()
                        Text(model.valueText(for: layer))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.tertiary)
                        // Position in the run order, shown only for ticked effects.
                        Text(model.fxStack.firstIndex(of: layer).map { "\($0 + 1)" } ?? "")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.sharpen)
                            .frame(width: 12, alignment: .trailing)
                    }
                }

                if !model.fxStack.isEmpty {
                    HStack(spacing: 6) {
                        TextField("New preset name", text: $presetName)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                        Button("Save") {
                            model.saveFXStackAsRecipe(named: presetName)
                            presetName = ""
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Save these effects as a preset without applying them")
                    }
                }
            }
        }
    }
}

/// One small line under a preset naming the filters it runs, in order.
struct RecipeSteps: View {
    let recipe: FilterRecipe

    var body: some View {
        Text(recipe.stepsSummary)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, -4)
            .help(recipe.stepsSummary)
    }
}

struct PresetsAndBatchCard: View {
    @EnvironmentObject private var model: AppModel

    private var selectedCustomRecipe: FilterRecipe? {
        model.customRecipes.first { $0.id == model.selectedRecipeID } ?? model.customRecipes.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Presets & Batch")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Batch\u{2026}") {
                    model.batchProcessFolder()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.resize)
                .disabled(model.isBusy || model.currentHistoryFilters.isEmpty)
                .help("Apply the current history filters to all images in a folder")
            }
            CardCaption("Ready-made chains of filters. Batch runs your history on a folder.")

            ForEach(model.builtInRecipes) { recipe in
                let fusedCount = ImageProcessor.fuseColorFilters(recipe.filters).count
                HStack(spacing: 6) {
                    Text(recipe.name)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    Spacer()
                    Text(fusedCount < recipe.filters.count ? "\(recipe.filters.count)\u{2192}\(fusedCount) pass" : "\(recipe.filters.count) steps")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button("Apply") {
                        model.applyRecipe(recipe)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!model.canApply)
                }
                RecipeSteps(recipe: recipe)
            }

            if !model.customRecipes.isEmpty {
                Divider()
                    .opacity(0.4)

                HStack(spacing: 6) {
                    Picker("Saved", selection: Binding(
                        get: { selectedCustomRecipe?.id ?? model.customRecipes.first?.id ?? UUID() },
                        set: { model.selectedRecipeID = $0 }
                    )) {
                        ForEach(model.customRecipes) { recipe in
                            Text("\(recipe.name) (\(recipe.filters.count))").tag(recipe.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)

                    if let selected = selectedCustomRecipe {
                        Button("Apply") {
                            model.applyRecipe(selected)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(Theme.accent)
                        .disabled(!model.canApply)

                        Button {
                            model.deleteRecipe(selected)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Delete selected preset")
                    }
                }
                if let selected = selectedCustomRecipe {
                    RecipeSteps(recipe: selected)
                }
            }

            if !model.currentHistoryFilters.isEmpty {
                HStack(spacing: 6) {
                    TextField("New preset name", text: $model.newRecipeName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Button("Save") {
                        model.saveCurrentAsRecipe()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
    }
}
