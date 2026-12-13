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
                // Не часть фото, а новая область: её рисуют пальцем.
                RegionChip(
                    title: "Кисть",
                    systemImage: "paintbrush.pointed",
                    isSelected: false,
                    isEdited: !model.edit.areas.isEmpty,
                    isBusy: false,
                    action: model.startArea
                )
                .accessibilityLabel("Нарисовать область кистью")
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
    var systemImage: String?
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
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.footnote)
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

/// Шапка режима кисти вместо выбора части фото: отменить или применить.
struct ToolHeader: View {
    @Bindable var model: EditorModel

    var body: some View {
        ZStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
            HStack {
                Button("Отмена", action: cancel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 36)
                Spacer()
                Button(action: confirm) {
                    Text(model.tool == .refine ? "Готово" : "Применить")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Color.white, in: Capsule())
                        .opacity(canConfirm ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!canConfirm)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
    }

    private var title: String {
        model.tool == .refine ? "Маска: \(model.subjectTitle.lowercased())" : "Новая область"
    }

    /// Пустую область применять нечего.
    private var canConfirm: Bool {
        model.tool == .refine || !model.brushMask.isEmpty
    }

    private func cancel() {
        model.tool == .refine ? model.cancelRefine() : model.cancelArea()
    }

    private func confirm() {
        model.tool == .refine ? model.finishRefine() : model.applyArea()
    }
}
