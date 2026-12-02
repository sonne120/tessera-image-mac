import ImageProcessingKit
import SwiftUI

struct InspectorView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Tiles", trailing: "\(ImageProcessor.workerCount) workers")

                GridCard()

                SectionHeader(title: "Filters", trailing: nil)
                    .padding(.top, 12)

                FilterCard(
                    title: "Color Tint",
                    subtitle: model.tintPerTile ? "Colour matrix \u{00B7} \(model.gridText)" : "Colour matrix \u{00B7} whole image",
                    symbol: model.tintFilter.symbol,
                    tint: model.tintColor,
                    isEnabled: model.canApply,
                    action: { model.apply(model.tintFilter) }
                ) {
                    VStack(spacing: 10) {
                        HStack {
                            Text("Color")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer()
                            ColorPicker("", selection: $model.tintColor, supportsOpacity: false)
                                .labelsHidden()
                        }
                        ParameterSlider(
                            label: "Strength",
                            valueText: "\(Int((model.tintAmount * 100).rounded()))%",
                            value: $model.tintAmount,
                            range: 0...1,
                            step: 0.01,
                            tint: model.tintColor
                        )
                        Toggle(isOn: $model.tintPerTile) {
                            Text("Use the tile grid")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(model.tintColor)
                        .help("Off: the whole image is one tile. On: each tile is tinted on the worker pool.")
                        if !model.tintUsesDefaults {
                            Button("Reset") { model.resetTint() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(model.tintColor)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }

                FilterCard(
                    title: "Crop",
                    subtitle: model.cropCoversImage ? "Drag on the image to select" : model.cropText,
                    symbol: "crop",
                    tint: Theme.crop,
                    isEnabled: model.canCrop,
                    action: { model.applyCrop() }
                ) {
                    VStack(spacing: 10) {
                        Toggle(isOn: Binding(get: { model.cropMode }, set: { _ in model.toggleCropMode() })) {
                            Text("Select on the image")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(Theme.crop)
                        .help("Drag on the image to mark the part to keep. Drag inside the selection to move it, drag its edges or corners to resize it, double-click to clear it. Then press Apply.")
                        CropFields()
                        if !model.cropCoversImage {
                            Button("Clear selection") { model.clearCrop() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.crop)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }

                FilterCard(
                    title: "Blur",
                    subtitle: model.blurDirect ? "Box blur \u{00B7} one thread" : "Box blur \u{00B7} \(model.gridText)",
                    symbol: model.blurFilter.symbol,
                    tint: Theme.blur,
                    isEnabled: model.canApply,
                    action: { model.apply(model.blurFilter) }
                ) {
                    VStack(spacing: 10) {
                        ModePicker(selection: $model.blurDirect, tiled: "Tiled", direct: "Direct")
                            .help("Tiled: ipsdk_process_blur on the worker pool. Direct: ipsdk_blur_direct on one thread, without tile seams.")
                        ParameterSlider(
                            label: "Radius",
                            valueText: "\(Int(model.blurRadius.rounded())) px",
                            value: $model.blurRadius,
                            range: 1...100,
                            step: 1,
                            tint: Theme.blur
                        )
                    }
                }

                FilterCard(
                    title: "Resize",
                    subtitle: model.resizeDirect
                        ? "Any size \u{00B7} one thread"
                        : model.resizeTiledText,
                    symbol: ImageFilter.resize.symbol,
                    tint: Theme.resize,
                    isEnabled: model.canApply,
                    action: { model.apply(model.resizeFilter) }
                ) {
                    VStack(spacing: 10) {
                        ModePicker(
                            selection: $model.resizeDirect,
                            tiled: model.grid.tileCount == 1 ? "Tiled \u{00B7} 1 tile" : "Tiled \u{00B7} \(model.grid.tileCount) tiles",
                            direct: "Custom size"
                        )
                            .help("Tiled: ipsdk_process_resize_to. Every tile of the grid becomes a square block, so the output size is columns \u{00D7} block by rows \u{00D7} block. Custom size: ipsdk_resize_direct to the size below, on one thread.")
                        if model.resizeDirect {
                            ResizeTargetFields()
                        } else {
                            ParameterSlider(
                                label: "Tile size",
                                valueText: "\(Int(model.resizeTileSide.rounded())) px",
                                value: $model.resizeTileSide,
                                range: 10...400,
                                step: 5,
                                tint: Theme.resize
                            )
                        }
                    }
                }

                FilterCard(
                    title: "Grayscale",
                    subtitle: "Rec. 601 \u{00B7} \(model.gridText)",
                    symbol: ImageFilter.grayscale.symbol,
                    tint: Theme.grayscale,
                    isEnabled: model.canApply,
                    action: { model.apply(.grayscale) }
                )

                FilterCard(
                    title: "Sharpen",
                    subtitle: model.sharpenPerTile ? "Unsharp mask \u{00B7} \(model.gridText)" : "Unsharp mask \u{00B7} whole image",
                    symbol: model.sharpenFilter.symbol,
                    tint: Theme.sharpen,
                    isEnabled: model.canApply,
                    action: { model.apply(model.sharpenFilter) }
                ) {
                    VStack(spacing: 10) {
                        ParameterSlider(
                            label: "Amount",
                            valueText: String(format: "%.1f", model.sharpenAmount),
                            value: $model.sharpenAmount,
                            range: 0...10,
                            step: 0.1,
                            tint: Theme.sharpen
                        )
                        ParameterSlider(
                            label: "Radius",
                            valueText: String(format: "%.1f", model.sharpenRadius),
                            value: $model.sharpenRadius,
                            range: 0.1...50,
                            step: 0.1,
                            tint: Theme.sharpen
                        )
                        ParameterSlider(
                            label: "Threshold",
                            valueText: "\(Int(model.sharpenThreshold.rounded()))",
                            value: $model.sharpenThreshold,
                            range: 0...255,
                            step: 1,
                            tint: Theme.sharpen
                        )
                        Toggle(isOn: $model.sharpenPerTile) {
                            Text("Use the tile grid")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .tint(Theme.sharpen)
                        .help("Off, as in the Qt client: the whole image is one tile. On: each tile is sharpened on its own, which is faster and leaves seams.")
                        if !model.sharpenUsesDefaults {
                            Button("Reset to 2.2 / 6.0 / 12") { model.resetSharpen() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.sharpen)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }

                FilterCard(
                    title: "Composite",
                    subtitle: "Blur 20 \u{2192} 300 \u{00D7} 300 \u{00B7} \(model.gridText)",
                    symbol: ImageFilter.composite.symbol,
                    tint: Theme.composite,
                    isEnabled: model.canApply,
                    action: { model.apply(.composite) }
                )

                FilterCard(
                    title: "Brightness / Contrast",
                    subtitle: "Per pixel \u{00B7} \(model.gridText)",
                    symbol: model.brightnessContrastFilter.symbol,
                    tint: Theme.tone,
                    isEnabled: model.canApply,
                    action: { model.apply(model.brightnessContrastFilter) }
                ) {
                    VStack(spacing: 10) {
                        ParameterSlider(
                            label: "Brightness",
                            valueText: String(format: "%+d", Int(model.brightness.rounded())),
                            value: $model.brightness,
                            range: -100...100,
                            step: 1,
                            tint: Theme.tone
                        )
                        ParameterSlider(
                            label: "Contrast",
                            valueText: String(format: "%.2f\u{00D7}", model.contrast),
                            value: $model.contrast,
                            range: 0.2...3,
                            step: 0.05,
                            tint: Theme.tone
                        )
                        if !model.brightnessContrastIsNeutral {
                            Button("Reset to 0 / 1.00\u{00D7}") { model.resetBrightnessContrast() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.tone)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }

                FilterCard(
                    title: "Invert",
                    subtitle: "Negative \u{00B7} \(model.gridText)",
                    symbol: ImageFilter.invert.symbol,
                    tint: Theme.invert,
                    isEnabled: model.canApply,
                    action: { model.apply(.invert) }
                )

                FilterCard(
                    title: "Sepia",
                    subtitle: "Colour matrix \u{00B7} \(model.gridText)",
                    symbol: ImageFilter.sepia.symbol,
                    tint: Theme.sepia,
                    isEnabled: model.canApply,
                    action: { model.apply(.sepia) }
                )

                FilterCard(
                    title: "Sobel",
                    subtitle: model.sobelPerTile ? "Edges \u{00B7} \(model.gridText)" : "Edges \u{00B7} whole image",
                    symbol: ImageFilter.sobel.symbol,
                    tint: Theme.sobel,
                    isEnabled: model.canApply,
                    action: { model.apply(.sobel) }
                ) {
                    Toggle(isOn: $model.sobelPerTile) {
                        Text("Use the tile grid")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Theme.sobel)
                    .help("Off: the whole image is one tile. On: each tile is filtered on its own, which is faster and shows the tile borders as edges.")
                }

                TransformCard()

                SectionHeader(
                    title: "History",
                    trailing: model.steps.count > 1 ? "\(model.steps.count - 1) applied" : nil
                )
                .padding(.top, 12)

                HistoryList()
            }
            .padding(14)
        }
        .frame(maxHeight: .infinity)
        .background(Theme.panel)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 1)
        }
    }
}

struct SectionHeader: View {
    let title: String
    let trailing: String?

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(.secondary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }
}

struct FilterCard<Controls: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let isEnabled: Bool
    let action: () -> Void
    let controls: Controls

    @State private var isHovering = false

    init(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        isEnabled: Bool,
        action: @escaping () -> Void,
        @ViewBuilder controls: () -> Controls
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.isEnabled = isEnabled
        self.action = action
        self.controls = controls()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.17))
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Button("Apply", action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(tint.opacity(0.85))
                    .disabled(!isEnabled)
            }

            controls
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(isHovering ? Theme.cardHover : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .onHover { hovering in
            isHovering = hovering
        }
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

extension FilterCard where Controls == EmptyView {
    init(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            symbol: symbol,
            tint: tint,
            isEnabled: isEnabled,
            action: action,
            controls: { EmptyView() }
        )
    }
}

struct GridCard: View {
    @EnvironmentObject private var model: AppModel

    private var summary: String {
        guard let plan = model.previewPlan else { return model.gridText }
        return "\(model.gridText) \u{00B7} \(plan.workersUsed) \(plan.workersUsed == 1 ? "worker" : "workers") busy"
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(summary)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if !model.gridIsStandard {
                    Button("Reset to 4 \u{00D7} 8") { model.resetGrid() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.resize)
                }
            }
            ParameterSlider(
                label: "Rows",
                valueText: "\(model.grid.rows)",
                value: $model.gridRows,
                range: AppModel.gridRange,
                step: 1,
                tint: Theme.resize
            )
            ParameterSlider(
                label: "Columns",
                valueText: "\(model.grid.cols)",
                value: $model.gridCols,
                range: AppModel.gridRange,
                step: 1,
                tint: Theme.resize
            )
            HStack {
                Toggle(isOn: $model.showTiles) {
                    Text("Show on the image")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(Theme.resize)
                .help("Draw the grid on the image, each tile in the colour of the worker it will go to")
                Spacer()
                Button("Benchmark\u{2026}") { model.showBenchmark = true }
                    .controlSize(.small)
                    .disabled(!model.canApply)
                    .help("Time a filter over a range of grids")
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
        .disabled(model.isBusy)
    }
}

struct TransformCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.transform.opacity(0.17))
                    Image(systemName: "rotate.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.transform)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Rotate / Flip")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Whole image \u{00B7} one thread")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                ForEach(ImageTransform.displayOrder, id: \.self) { transform in
                    Button {
                        model.apply(.transform(transform))
                    } label: {
                        Image(systemName: transform.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .tint(Theme.transform)
                    .help(transform.title)
                    .accessibilityLabel(transform.title)
                    .disabled(!model.canApply)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1)
        )
    }
}

struct ModePicker: View {
    @Binding var selection: Bool
    let tiled: String
    let direct: String

    var body: some View {
        Picker("Mode", selection: $selection) {
            Text(tiled).tag(false)
            Text(direct).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
    }
}

struct ResizeTargetFields: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            field($model.resizeWidth)
            Text("\u{00D7}")
                .foregroundStyle(.secondary)
            field($model.resizeHeight)
            Text("px")
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("\u{00BD}") { model.setResizeTarget(scale: 0.5) }
                .help("Half the current image")
            Button("2\u{00D7}") { model.setResizeTarget(scale: 2) }
                .help("Twice the current image")
        }
        .font(.system(size: 11).monospacedDigit())
        .controlSize(.small)
        .disabled(!model.hasImage)
    }

    private func field(_ value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 58)
    }
}

struct CropFields: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                field("X", \.x)
                field("Y", \.y)
            }
            HStack(spacing: 6) {
                field("W", \.width)
                field("H", \.height)
            }
        }
        .font(.system(size: 11).monospacedDigit())
        .controlSize(.small)
        .disabled(!model.hasImage)
    }

    private func binding(_ part: KeyPath<TileRect, Int>) -> Binding<Int> {
        Binding(
            get: { model.cropRect?[keyPath: part] ?? 0 },
            set: { value in
                guard let rect = model.cropRect else { return }
                model.setCrop(
                    TileRect(
                        x: part == \TileRect.x ? value : rect.x,
                        y: part == \TileRect.y ? value : rect.y,
                        width: part == \TileRect.width ? value : rect.width,
                        height: part == \TileRect.height ? value : rect.height
                    )
                )
            }
        )
    }

    private func field(_ label: String, _ part: KeyPath<TileRect, Int>) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 12, alignment: .leading)
            TextField("", value: binding(part), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ParameterSlider: View {
    let label: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .fontWeight(.medium)
            }
            .font(.system(size: 11).monospacedDigit())

            Slider(value: snapped, in: range)
                .controlSize(.small)
                .tint(tint)
        }
    }

    private var snapped: Binding<Double> {
        Binding(
            get: { value },
            set: { newValue in
                let rounded = (newValue / step).rounded() * step
                value = min(max(rounded, range.lowerBound), range.upperBound)
            }
        )
    }
}

struct HistoryList: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.steps.isEmpty {
            Text("Applied filters appear here. Click a step to go back to it.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        } else {
            VStack(spacing: 2) {
                ForEach(Array(model.steps.enumerated()), id: \.element.id) { index, step in
                    HistoryRow(
                        step: step,
                        isCurrent: index == model.cursor,
                        isAhead: index > model.cursor
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.jump(to: index)
                    }
                }
            }
        }
    }
}

struct HistoryRow: View {
    let step: HistoryStep
    let isCurrent: Bool
    let isAhead: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: step.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isCurrent ? Theme.accent : Color.secondary)
                .frame(width: 18)

            Text(step.title)
                .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))

            Spacer(minLength: 6)

            Text(detail)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isCurrent ? Theme.accent.opacity(0.16) : Color.clear)
        )
        .opacity(isAhead ? 0.45 : 1)
    }

    private var detail: String {
        if let timing = step.timingText {
            return "\(step.sizeText) \u{00B7} \(timing)"
        }
        return step.sizeText
    }
}
