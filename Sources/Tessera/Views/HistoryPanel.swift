import ImageProcessingKit
import SwiftUI

struct HistoryPanel: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("HISTORY")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.1)
                    .foregroundStyle(.secondary)
                if model.steps.count > 1 {
                    Text("\(model.steps.count - 1) applied")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                if model.compare && model.canCompare {
                    Picker("Compare against", selection: $model.compareTarget) {
                        ForEach(CompareTarget.allCases) { target in
                            Text(target.rawValue).tag(target)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .frame(width: 190)
                }
                Spacer()
                Button {
                    model.showHistory = false
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Hide the history (\u{2318}Y)")
                .accessibilityLabel("Hide History")
            }

            if model.steps.isEmpty {
                Text("Applied filters appear here. Click a step to go back to it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(model.steps.enumerated()), id: \.element.id) { index, step in
                                HistoryChip(
                                    number: index,
                                    step: step,
                                    isCurrent: index == model.cursor,
                                    isAhead: index > model.cursor,
                                    isPinned: model.pinnedCompareStepID == step.id
                                )
                                .id(step.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.jump(to: index)
                                }
                                .contextMenu {
                                    Button("Compare Against This Step") {
                                        model.pinCompareStep(step.id)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .onChange(of: model.cursor) { _, _ in
                        scrollToCurrent(proxy)
                    }
                    .onChange(of: model.steps.count) { _, _ in
                        scrollToCurrent(proxy)
                    }
                }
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
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard model.steps.indices.contains(model.cursor) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(model.steps[model.cursor].id, anchor: .center)
        }
    }
}

struct HistoryChip: View {
    let number: Int
    let step: HistoryStep
    let isCurrent: Bool
    let isAhead: Bool
    var isPinned: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isPinned ? "pin.fill" : step.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isPinned ? Theme.tone : (isCurrent ? Theme.accent : Color.secondary))
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(number == 0 ? step.title : "\(number). \(step.title)")
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isCurrent ? Theme.accent.opacity(0.16) : Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isCurrent ? Theme.accent.opacity(0.5) : Theme.stroke, lineWidth: 1)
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
