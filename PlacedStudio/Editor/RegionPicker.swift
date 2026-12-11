import SwiftUI

struct RegionPicker: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Region.allCases) { region in
                    RegionChip(
                        title: title(for: region),
                        isSelected: model.region == region,
                        isEdited: !model.edit[region].isNeutral,
                        isBusy: region != .photo && model.subjectStatus == .detecting
                    ) {
                        model.region = region
                    }
                    .disabled(region != .photo && !model.isSubjectReady)
                }
            }
            if let notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .sensoryFeedback(.selection, trigger: model.region)
    }

    private var notice: String? {
        switch model.subjectStatus {
        case .notFound: "На фото не нашлось ни человека, ни объекта"
        case .unavailable: "Выделение человека недоступно на этом устройстве"
        case .none, .detecting, .ready: nil
        }
    }

    private func title(for region: Region) -> String {
        switch region {
        case .photo: "Всё фото"
        case .subject: model.subjectTitle
        case .background: "Фон"
        }
    }
}

private struct RegionChip: View {
    let title: String
    let isSelected: Bool
    let isEdited: Bool
    let isBusy: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                }
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                if isEdited {
                    Circle()
                        .fill(isSelected ? Color.black : Color.white)
                        .frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(isSelected ? Color.black : Color.white)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(isSelected ? Color.white : Palette.chip, in: Capsule())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}
