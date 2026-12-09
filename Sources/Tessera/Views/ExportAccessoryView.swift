import AppKit
import SwiftUI

struct ExportAccessoryView: View {
    @ObservedObject var model: AppModel
    weak var panel: NSSavePanel?
    let stem: String
    let formats: [ExportFormat]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Format")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
                Picker("", selection: $model.exportFormat) {
                    ForEach(formats) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .onChange(of: model.exportFormat) { _, fmt in
                    panel?.allowedContentTypes = [fmt.utType]
                    let current = panel?.nameFieldStringValue ?? "\(stem)-processed"
                    let base = (current as NSString).deletingPathExtension
                    panel?.nameFieldStringValue = "\(base.isEmpty ? stem : base).\(fmt.fileExtension)"
                }
            }

            if model.exportFormat.supportsQuality {
                HStack {
                    Text("Quality")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .leading)
                    Slider(value: $model.exportQuality, in: 0.1...1.0, step: 0.05)
                    Text("\(Int((model.exportQuality * 100).rounded()))%")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }

            Toggle("Preserve EXIF & image metadata", isOn: $model.exportPreserveMetadata)
                .font(.system(size: 12))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
