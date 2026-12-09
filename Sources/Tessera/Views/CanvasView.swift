import ImageProcessingKit
import SwiftUI

struct CanvasView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isDropTargeted = false

    @State private var pinchStart: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            canvas(viewport: proxy.size)
                .onChange(of: fitScale(in: proxy.size), initial: true) { _, scale in
                    model.fitScale = scale
                }
        }
    }

    private func canvas(viewport: CGSize) -> some View {
        ZStack {
            LinearGradient(
                colors: [Theme.canvasTop, Theme.canvasBottom],
                startPoint: .top,
                endPoint: .bottom
            )

            if let playback = model.playback {
                stage(viewport: viewport) {
                    PlaybackStage(playback: playback, zoom: model.zoom)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.skipPlayback() }
            } else if let image = model.displayedImage {
                let shownImage = (!model.showOriginal ? model.previewImage : nil) ?? image
                stage(viewport: viewport) {
                    ImageStage(
                        image: shownImage,
                        tiles: model.showTiles ? tileMap : nil,
                        zoom: model.zoom,
                        before: model.compareImage,
                        split: $model.comparePosition
                    )
                }
                .id(model.zoom != nil ? "zoomed-\(model.activeTabID?.uuidString ?? "")" : (model.showOriginal ? "original-\(model.activeTabID?.uuidString ?? "")" : "step-\(model.activeTabID?.uuidString ?? "")-\(model.cursor)"))
                .transition(.opacity)
            } else {
                EmptyStateView(isTargeted: isDropTargeted)
                    .padding(40)
            }

            if model.hasImage, model.showOriginal {
                CanvasBadge(text: "ORIGINAL", tint: Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
            } else if model.hasImage, model.previewImage != nil, model.playback == nil {
                CanvasBadge(text: "LIVE PREVIEW", tint: Theme.tone)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
            }

            if model.hasImage, model.showTiles, model.playback == nil {
                CanvasBadge(text: tileBadge, tint: Theme.resize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(16)
            }

            if let playback = model.playback {
                PlaybackHUD(playback: playback)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 22)
            } else if let activity = model.activity {
                ActivityHUD(text: activity, onCancel: model.canCancel ? { model.cancel() } : nil)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 22)
                    .transition(.opacity)
            } else if model.hasImage, let hint = model.undoHint {
                UndoHintHUD(hint: hint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 22)
                    .transition(.opacity)
            }

            if isDropTargeted, model.hasImage {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [9, 7]))
                    .padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.18), value: model.cursor)
        .animation(.easeInOut(duration: 0.18), value: model.showOriginal)
        .animation(.easeInOut(duration: 0.18), value: model.isBusy)
        .animation(.easeInOut(duration: 0.18), value: model.undoHint)
        .gesture(
            MagnifyGesture()
                .onChanged { value in
                    guard model.hasImage else { return }
                    let start = pinchStart ?? (model.zoom ?? model.fitScale)
                    pinchStart = start
                    model.setZoom(start * value.magnification)
                }
                .onEnded { _ in pinchStart = nil }
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.open(url)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
    }

    @ViewBuilder
    private func stage<Content: View>(viewport: CGSize, @ViewBuilder content: () -> Content) -> some View {
        if model.zoom != nil {
            ScrollView([.horizontal, .vertical]) {
                content()
                    .padding(40)
                    .frame(minWidth: viewport.width, minHeight: viewport.height)
            }
        } else {
            content()
                .padding(40)
        }
    }

    private func fitScale(in viewport: CGSize) -> CGFloat {
        guard let image = model.playback?.before ?? model.displayedImage, image.width > 0, image.height > 0 else {
            return 1
        }
        let scale = min(
            1,
            (viewport.width - 80) / CGFloat(image.width),
            (viewport.height - 80) / CGFloat(image.height)
        )
        return max(scale, 0.01)
    }

    private var tileMap: TileMap {
        if !model.showOriginal, let step = model.currentStep, !step.tiles.isEmpty {
            return TileMap(rects: step.tiles.map(\.outputRect), runs: step.tiles, planned: [])
        }
        let planned = model.previewPlan?.tiles ?? []
        return TileMap(rects: planned.map(\.rect), runs: [], planned: planned)
    }

    private var tileBadge: String {
        if !model.showOriginal, let step = model.currentStep, let grid = step.grid, !step.tiles.isEmpty {
            if step.isDirect { return "DIRECT \u{00B7} CALLING THREAD" }
            let workers = step.summary?.workersUsed ?? 0
            return "\(grid.rows) \u{00D7} \(grid.cols) TILES \u{00B7} \(workers) \(workers == 1 ? "WORKER" : "WORKERS")"
        }
        return "NEXT: \(model.grid.rows) \u{00D7} \(model.grid.cols) TILES"
    }
}

struct TileMap {
    let rects: [TileRect]
    let runs: [TileRun]
    let planned: [PlannedTile]
}

extension View {
    @ViewBuilder
    func stageFrame(pixelSize: CGSize, zoom: CGFloat?) -> some View {
        if let zoom {
            frame(width: pixelSize.width * zoom, height: pixelSize.height * zoom)
        } else {
            frame(maxWidth: pixelSize.width, maxHeight: pixelSize.height)
        }
    }
}

func stageInterpolation(zoom: CGFloat?) -> Image.Interpolation {
    (zoom ?? 1) >= 3 ? .none : .high
}

struct ImageStage: View {
    let image: CGImage
    var tiles: TileMap? = nil
    var zoom: CGFloat? = nil
    var before: CGImage? = nil
    var split: Binding<CGFloat> = .constant(0.5)

    var body: some View {
        let pixelSize = CGSize(width: image.width, height: image.height)
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)

        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(stageInterpolation(zoom: zoom))
            .aspectRatio(pixelSize, contentMode: .fit)
            .background(Checkerboard())
            .overlay {
                if let before {
                    Curtain(before: before, position: split, interpolation: stageInterpolation(zoom: zoom))
                }
            }
            .overlay {
                if let tiles {
                    TileOverlay(map: tiles, pixelWidth: image.width, pixelHeight: image.height)
                }
            }
            .overlay {
                CropOverlay(pixelWidth: image.width, pixelHeight: image.height)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.55), radius: 30, x: 0, y: 16)
            .stageFrame(pixelSize: pixelSize, zoom: zoom)
    }
}

struct CropOverlay: View {
    @EnvironmentObject private var model: AppModel
    let pixelWidth: Int
    let pixelHeight: Int

    private enum DragKind {
        case draw
        case move
        case resize(left: Bool, right: Bool, top: Bool, bottom: Bool)
    }

    @State private var drag: (kind: DragKind, start: TileRect)?

    private static let grip: CGFloat = 9

    private var isActive: Bool {
        guard model.cropMode, !model.isBusy, !model.showOriginal, model.compareImage == nil,
              let buffer = model.currentStep?.buffer
        else { return false }
        return buffer.width == pixelWidth && buffer.height == pixelHeight
    }

    var body: some View {
        if isActive, let rect = model.cropRect {
            GeometryReader { proxy in
                let size = proxy.size
                let frame = viewFrame(of: rect, in: size)
                let selected = !model.cropCoversImage

                ZStack(alignment: .topLeading) {
                    if selected {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: size))
                            path.addRect(frame)
                        }
                        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

                        Rectangle()
                            .strokeBorder(Theme.crop, lineWidth: 1.5)
                            .frame(width: max(frame.width, 1), height: max(frame.height, 1))
                            .offset(x: frame.minX, y: frame.minY)

                        ForEach(Array(handles(of: frame).enumerated()), id: \.offset) { _, point in
                            Rectangle()
                                .fill(Color.white)
                                .overlay(Rectangle().strokeBorder(Theme.crop, lineWidth: 1))
                                .frame(width: 8, height: 8)
                                .offset(x: point.x - 4, y: point.y - 4)
                        }

                        CanvasBadge(text: "\(rect.width) \u{00D7} \(rect.height)", tint: Theme.crop)
                            .offset(x: frame.minX + 8, y: frame.minY + 8)
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.clearCrop() }
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if drag == nil {
                                drag = (kind(at: value.startLocation, frame: frame, selected: selected), rect)
                            }
                            guard let drag else { return }
                            model.setCrop(updated(drag.kind, from: drag.start, value: value, in: size))
                        }
                        .onEnded { _ in drag = nil }
                )
            }
        }
    }

    private func viewFrame(of rect: TileRect, in size: CGSize) -> CGRect {
        let sx = size.width / CGFloat(pixelWidth)
        let sy = size.height / CGFloat(pixelHeight)
        return CGRect(
            x: CGFloat(rect.x) * sx,
            y: CGFloat(rect.y) * sy,
            width: CGFloat(rect.width) * sx,
            height: CGFloat(rect.height) * sy
        )
    }

    private func handles(of frame: CGRect) -> [CGPoint] {
        [
            CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.midX, y: frame.minY),
            CGPoint(x: frame.maxX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.midY),
            CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.midX, y: frame.maxY),
            CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.midY),
        ]
    }

    private func kind(at point: CGPoint, frame: CGRect, selected: Bool) -> DragKind {
        guard selected else { return .draw }
        let grip = CropOverlay.grip
        guard frame.insetBy(dx: -grip, dy: -grip).contains(point) else { return .draw }

        let left = abs(point.x - frame.minX) <= grip
        let right = !left && abs(point.x - frame.maxX) <= grip
        let top = abs(point.y - frame.minY) <= grip
        let bottom = !top && abs(point.y - frame.maxY) <= grip
        if left || right || top || bottom {
            return .resize(left: left, right: right, top: top, bottom: bottom)
        }
        return .move
    }

    private func updated(_ kind: DragKind, from start: TileRect, value: DragGesture.Value, in size: CGSize) -> TileRect {
        func pixels(_ length: CGFloat, _ extent: CGFloat, _ count: Int) -> Int {
            guard extent > 0 else { return 0 }
            return Int((length / extent * CGFloat(count)).rounded())
        }
        let dx = pixels(value.translation.width, size.width, pixelWidth)
        let dy = pixels(value.translation.height, size.height, pixelHeight)

        switch kind {
        case .draw:
            func position(_ value: CGFloat, _ extent: CGFloat, _ count: Int) -> Int {
                min(max(pixels(value, extent, count), 0), count)
            }
            let x0 = position(min(value.startLocation.x, value.location.x), size.width, pixelWidth)
            let x1 = position(max(value.startLocation.x, value.location.x), size.width, pixelWidth)
            let y0 = position(min(value.startLocation.y, value.location.y), size.height, pixelHeight)
            let y1 = position(max(value.startLocation.y, value.location.y), size.height, pixelHeight)
            let x = min(x0, pixelWidth - 1)
            let y = min(y0, pixelHeight - 1)
            return TileRect(x: x, y: y, width: max(x1 - x, 1), height: max(y1 - y, 1))

        case .move:
            let x = min(max(start.x + dx, 0), pixelWidth - start.width)
            let y = min(max(start.y + dy, 0), pixelHeight - start.height)
            return TileRect(x: x, y: y, width: start.width, height: start.height)

        case let .resize(left, right, top, bottom):
            var x0 = start.x
            var x1 = start.x + start.width
            var y0 = start.y
            var y1 = start.y + start.height
            if left { x0 = min(max(x0 + dx, 0), x1 - 1) }
            if right { x1 = max(min(x1 + dx, pixelWidth), x0 + 1) }
            if top { y0 = min(max(y0 + dy, 0), y1 - 1) }
            if bottom { y1 = max(min(y1 + dy, pixelHeight), y0 + 1) }
            return TileRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }
}

struct Curtain: View {
    let before: CGImage
    @Binding var position: CGFloat
    let interpolation: Image.Interpolation

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let x = size.width * min(max(position, 0), 1)

            ZStack(alignment: .topLeading) {
                Image(decorative: before, scale: 1)
                    .resizable()
                    .interpolation(interpolation)
                    .frame(width: size.width, height: size.height)
                    .background(Checkerboard())
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: x)
                    }

                if x > 70 {
                    CanvasBadge(text: "BEFORE", tint: .white)
                        .padding(8)
                }
                if size.width - x > 62 {
                    CanvasBadge(text: "AFTER", tint: .white)
                        .padding(8)
                        .frame(width: size.width, alignment: .trailing)
                }

                Rectangle()
                    .fill(Color.white)
                    .frame(width: 2, height: size.height)
                    .shadow(color: Color.black.opacity(0.6), radius: 2)
                    .offset(x: x - 1)

                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.75))
                    .frame(width: 28, height: 28)
                    .background(Color.white, in: Circle())
                    .shadow(color: Color.black.opacity(0.5), radius: 4, y: 1)
                    .position(x: x, y: size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard size.width > 0 else { return }
                        position = min(max(value.location.x / size.width, 0), 1)
                    }
            )
        }
    }
}

struct Checkerboard: View {
    var cell: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.20)))

            let columns = Int((size.width / cell).rounded(.up))
            let rows = Int((size.height / cell).rounded(.up))
            guard columns > 0, rows > 0 else { return }

            var light = Path()
            for row in 0..<rows {
                for column in 0..<columns where (row + column) % 2 == 0 {
                    light.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
                }
            }
            context.fill(light, with: .color(Color(white: 0.27)))
        }
    }
}

struct TileLayout {
    let rects: [TileRect]
    let pixelWidth: Int
    let pixelHeight: Int
    let size: CGSize

    func frame(of index: Int) -> CGRect? {
        guard rects.indices.contains(index), pixelWidth > 0, pixelHeight > 0 else { return nil }
        let rect = rects[index]
        guard !rect.isEmpty else { return nil }
        let sx = size.width / CGFloat(pixelWidth)
        let sy = size.height / CGFloat(pixelHeight)
        return CGRect(
            x: CGFloat(rect.x) * sx,
            y: CGFloat(rect.y) * sy,
            width: CGFloat(rect.width) * sx,
            height: CGFloat(rect.height) * sy
        )
    }

    var lines: Path {
        var path = Path()
        for index in rects.indices {
            guard let frame = frame(of: index) else { continue }
            let rect = rects[index]
            if rect.x + rect.width < pixelWidth {
                path.move(to: CGPoint(x: frame.maxX, y: frame.minY))
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            }
            if rect.y + rect.height < pixelHeight {
                path.move(to: CGPoint(x: frame.minX, y: frame.maxY))
                path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            }
        }
        return path
    }
}

extension GraphicsContext {
    func drawTileLabel(_ text: String, in frame: CGRect, color: Color = .white) {
        guard frame.width >= 34, frame.height >= 18 else { return }
        let label = Text(text).font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
        let center = CGPoint(x: frame.midX, y: frame.midY)
        for offset in [CGSize(width: 0, height: 1), CGSize(width: 0, height: -1), CGSize(width: 1, height: 0), CGSize(width: -1, height: 0)] {
            draw(
                label.foregroundColor(Color.black.opacity(0.6)),
                at: CGPoint(x: center.x + offset.width, y: center.y + offset.height)
            )
        }
        draw(label.foregroundColor(color), at: center)
    }
}

struct TileOverlay: View {
    let map: TileMap
    let pixelWidth: Int
    let pixelHeight: Int

    var body: some View {
        Canvas { context, size in
            let layout = TileLayout(rects: map.rects, pixelWidth: pixelWidth, pixelHeight: pixelHeight, size: size)

            for tile in map.planned where map.runs.isEmpty {
                guard let frame = layout.frame(of: tile.index) else { continue }
                context.fill(Path(frame), with: .color(Theme.worker(tile.worker).opacity(0.13)))
                context.drawTileLabel("W\(tile.worker + 1)", in: frame, color: Color.white.opacity(0.8))
            }

            for run in map.runs {
                guard let frame = layout.frame(of: run.index) else { continue }
                let color = Theme.worker(run.worker)
                context.fill(Path(frame), with: .color(color.opacity(0.20)))
                context.stroke(Path(frame.insetBy(dx: 1.5, dy: 1.5)), with: .color(color.opacity(0.75)), lineWidth: 1)
                let name = run.worker.map { "W\($0 + 1)" } ?? "direct"
                if frame.width >= 74 {
                    context.drawTileLabel("\(name) \u{00B7} \(TileOverlay.duration(run.milliseconds))", in: frame)
                } else {
                    context.drawTileLabel(name, in: frame)
                }
            }

            let lines = layout.lines
            context.stroke(lines, with: .color(Color.black.opacity(0.45)), lineWidth: 2)
            context.stroke(
                lines,
                with: .color(Color.white.opacity(0.85)),
                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
            )
        }
        .allowsHitTesting(false)
    }

    static func duration(_ milliseconds: Double) -> String {
        if milliseconds < 1 { return String(format: "%.0f \u{00B5}s", milliseconds * 1000) }
        if milliseconds < 100 { return String(format: "%.1f ms", milliseconds) }
        return String(format: "%.0f ms", milliseconds)
    }
}

struct PlaybackStage: View {
    let playback: TilePlayback
    var zoom: CGFloat? = nil

    var body: some View {
        let image = playback.before
        let pixelSize = CGSize(width: image.width, height: image.height)
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)

        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(stageInterpolation(zoom: zoom))
            .aspectRatio(pixelSize, contentMode: .fit)
            .background(Checkerboard())
            .overlay {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        draw(in: &context, size: size, date: timeline.date)
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.55), radius: 30, x: 0, y: 16)
            .stageFrame(pixelSize: pixelSize, zoom: zoom)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, date: Date) {
        let layout = TileLayout(
            rects: playback.rects,
            pixelWidth: playback.before.width,
            pixelHeight: playback.before.height,
            size: size
        )
        let playhead = playback.playhead(at: date)
        let pulse = 0.5 + 0.5 * sin(date.timeIntervalSinceReferenceDate * 9)

        var queued = Path()
        var withoutPixels = Path()
        var working: [(frame: CGRect, worker: Int?)] = []
        var flashes: [(frame: CGRect, worker: Int?, strength: Double)] = []

        for (index, cell) in playback.cells.enumerated() {
            guard let frame = layout.frame(of: index) else { continue }
            switch playback.state(of: cell, at: playhead) {
            case .queued:
                queued.addRect(frame)
            case .working:
                working.append((frame, cell.worker))
            case let .done(secondsAgo):
                if let image = cell.image {
                    context.draw(Image(decorative: image, scale: 1), in: frame)
                } else {
                    withoutPixels.addRect(frame)
                }
                let strength = 1 - secondsAgo / 0.3
                if strength > 0 { flashes.append((frame, cell.worker, strength)) }
            }
        }

        context.fill(withoutPixels, with: .color(Color.white.opacity(0.10)))
        context.fill(queued, with: .color(Color.black.opacity(0.50)))
        context.stroke(layout.lines, with: .color(Color.white.opacity(0.22)), lineWidth: 1)

        for flash in flashes {
            let color = Theme.worker(flash.worker)
            context.fill(Path(flash.frame), with: .color(Color.white.opacity(0.30 * flash.strength)))
            context.stroke(
                Path(flash.frame.insetBy(dx: 1, dy: 1)),
                with: .color(color.opacity(flash.strength)),
                lineWidth: 2
            )
        }

        for tile in working {
            let color = Theme.worker(tile.worker)
            context.fill(Path(tile.frame), with: .color(color.opacity(0.26 + 0.20 * pulse)))
            context.stroke(Path(tile.frame.insetBy(dx: 1.5, dy: 1.5)), with: .color(color), lineWidth: 3)
            context.drawTileLabel(tile.worker.map { "W\($0 + 1)" } ?? "direct", in: tile.frame)
        }
    }
}

struct PlaybackHUD: View {
    @EnvironmentObject private var model: AppModel
    let playback: TilePlayback

    var body: some View {
        TimelineView(.animation) { timeline in
            let playhead = playback.playhead(at: timeline.date)
            let status = status(at: playhead)

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    if playback.replay == nil {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Text(headline(done: status.done))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .lineLimit(1)
                    if playback.replay != nil {
                        Button("Skip") { model.skipPlayback() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Skip the slowed-down replay and keep the result")
                    }
                    // Same button in every phase and for every kind of change.
                    if model.canCancel {
                        CancelButton { model.cancel() }
                    }
                }

                if !playback.isDirect {
                    HStack(spacing: 4) {
                        ForEach(0..<lanes, id: \.self) { worker in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Theme.worker(worker).opacity(status.busy.contains(worker) ? 1 : 0.16))
                                .frame(width: 13, height: 13)
                        }
                    }
                }

                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 14, x: 0, y: 6)
        }
    }

    private var lanes: Int {
        min(playback.workersUsed, 32)
    }

    private func status(at playhead: Double) -> (done: Int, busy: Set<Int>) {
        var done = 0
        var busy = Set<Int>()
        for cell in playback.cells {
            switch playback.state(of: cell, at: playhead) {
            case .queued: break
            case .working: if let worker = cell.worker { busy.insert(worker) }
            case .done: done += 1
            }
        }
        return (done, busy)
    }

    private func headline(done: Int) -> String {
        let total = playback.cells.count
        if playback.isDirect {
            return "\(playback.title) \u{00B7} whole image on the calling thread"
        }
        return "\(playback.title) \u{00B7} \(done) of \(total) \(total == 1 ? "tile" : "tiles")"
    }

    private var detail: String? {
        guard let replay = playback.replay, let milliseconds = playback.milliseconds else { return nil }
        let slowdown = replay.slowdown >= 10
            ? String(format: "%.0f\u{00D7}", replay.slowdown)
            : String(format: "%.1f\u{00D7}", replay.slowdown)
        return "took \(TileOverlay.duration(milliseconds)) \u{00B7} replayed \(slowdown) slower \u{00B7} click to skip"
    }
}

struct EmptyStateView: View {
    @EnvironmentObject private var model: AppModel
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 52, weight: .thin))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Theme.accent, Theme.composite],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(.bottom, 4)

            Text(isTargeted ? "Release to open" : "Drop an image here")
                .font(.system(size: 22, weight: .semibold, design: .rounded))

            Text("PNG, JPEG, BMP, TIFF, HEIC and anything else macOS can read")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                model.openPanel()
            } label: {
                Text("Open Image\u{2026}")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Theme.accent)
            .padding(.top, 6)
            .disabled(model.isBusy)

            Text("\u{2318}O")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)

            if !model.recentFiles.isEmpty {
                RecentFilesList()
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 44)
        .frame(maxWidth: 440)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.white.opacity(isTargeted ? 0.06 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(
                    isTargeted ? Theme.accent : Color.white.opacity(0.16),
                    style: StrokeStyle(lineWidth: 1.5, dash: [8, 7])
                )
        )
        .animation(.easeInOut(duration: 0.15), value: isTargeted)
    }
}

/// Previously opened images, shown under the Open button on the empty canvas.
struct RecentFilesList: View {
    @EnvironmentObject private var model: AppModel
    @State private var hovered: URL?

    private static let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Recent")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") { model.clearRecentFiles() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            ForEach(model.recentFiles.prefix(Self.shown), id: \.self) { url in
                Button {
                    model.open(url)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                        Text(url.lastPathComponent)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(url.deletingLastPathComponent().lastPathComponent)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(hovered == url ? 0.07 : 0))
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
                .help(url.path)
                .disabled(model.isBusy)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct CanvasBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.45), lineWidth: 1))
    }
}

struct CancelButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text("Cancel")
                Text("esc")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .keyboardShortcut(.cancelAction)
        .help("Cancel this change: it is not applied, and nothing after it runs (Esc)")
    }
}

/// Appears for a few seconds after a change: what was applied and a one-click way back.
struct UndoHintHUD: View {
    @EnvironmentObject private var model: AppModel
    let hint: AppModel.UndoHint

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sobel)
            Text(hint.text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Button {
                model.undoLastChange()
            } label: {
                HStack(spacing: 5) {
                    Text(hint.steps > 1 ? "Undo all \(hint.steps)" : "Undo")
                    if hint.steps == 1 {
                        Text("\u{2318}Z")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(hint.steps > 1 ? "Take back all \(hint.steps) steps of this change" : "Take back this change (\u{2318}Z)")
            Button {
                model.dismissUndoHint()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.4), radius: 14, x: 0, y: 6)
    }
}

struct ActivityHUD: View {
    let text: String
    var onCancel: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            if let onCancel {
                CancelButton(action: onCancel)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.4), radius: 14, x: 0, y: 6)
    }
}
