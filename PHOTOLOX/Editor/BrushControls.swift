import SwiftUI

/// Настройки кисти: рисовать или стирать, размер, мягкая или твёрдая.
struct BrushControls: View {
    @Bindable var model: EditorModel

    var body: some View {
        VStack(spacing: 12) {
            Picker("Действие кисти", selection: $model.brush.erases) {
                Text(isRefine ? "Добавить" : "Кисть").tag(false)
                Text(isRefine ? "Убрать" : "Ластик").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)

            AdjustmentSlider(
                title: "Размер",
                value: $model.brush.size,
                range: BrushSettings.sizeRange,
                format: .plain,
                neutral: BrushSettings.defaultSize,
                onCommit: {}
            )

            Picker("Край кисти", selection: $model.brush.isSoft) {
                Text("Мягкая").tag(true)
                Text("Твёрдая").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 10)

            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .sensoryFeedback(.selection, trigger: model.brush.erases)
        .sensoryFeedback(.selection, trigger: model.brush.isSoft)
    }

    private var isRefine: Bool { model.tool == .refine }

    private var hint: String {
        if isRefine {
            let subject = model.subjectTitle.lowercased()
            return "Красным подсвечен \(subject). «Добавить» дорисовывает, «Убрать» стирает лишнее. Двумя пальцами — приблизить."
        }
        return "Закрасьте область, затем настройте её во вкладках «Свет», «Цвет» и HSL. Двумя пальцами — приблизить."
    }
}
