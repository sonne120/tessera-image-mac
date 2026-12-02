import SwiftUI

struct DocumentTabBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { tab in
                        DocumentTabItem(
                            tab: tab,
                            isActive: tab.id == model.activeTabID,
                            isDisabled: model.isBusy,
                            onSelect: { model.selectTab(tab.id) },
                            onClose: { model.closeTab(tab.id) },
                            onCloseOthers: { model.closeOtherTabs(keeping: tab.id) },
                            canCloseOthers: model.tabs.count > 1
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }

            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 1, height: 18)

            Button {
                model.openPanel()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open images in new tabs (\u{2318}O)")
            .disabled(model.isBusy)
            .padding(.horizontal, 4)
        }
        .frame(height: 34)
        .frame(maxWidth: .infinity)
        .background(Theme.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 1)
        }
    }
}

private struct DocumentTabItem: View {
    let tab: DocumentTab
    let isActive: Bool
    let isDisabled: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let canCloseOthers: Bool

    @State private var isHovered = false

    private var thumbnail: CGImage? {
        tab.currentStep?.image ?? tab.steps.first?.image
    }

    var body: some View {
        HStack(spacing: 6) {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 16, height: 16)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Text(tab.fileName)
                .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)

            if tab.cursor > 0 {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 5, height: 5)
            }

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isHovered || isActive ? .secondary : .tertiary)
                    .frame(width: 16, height: 16)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(isHovered ? 0.1 : 0))
                    )
            }
            .buttonStyle(.plain)
            .help("Close tab (\u{2318}W)")
            .disabled(isDisabled)
            .opacity(isActive || isHovered ? 1 : 0.45)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? Theme.cardHover : (isHovered ? Theme.card : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isActive ? Theme.stroke : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if !isDisabled { onSelect() }
        }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Close Tab", action: onClose)
                .disabled(isDisabled)
            Button("Close Other Tabs", action: onCloseOthers)
                .disabled(isDisabled || !canCloseOthers)
        }
    }
}
