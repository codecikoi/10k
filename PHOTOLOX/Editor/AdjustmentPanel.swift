import SwiftUI

struct SliderSpec: Identifiable {
    let title: String
    let keyPath: WritableKeyPath<Adjustments, Double>
    var range: ClosedRange<Double> = -100...100
    var format: SliderFormat = .integer
    var track: [Color] = []

    var id: String { title }
}

extension AdjustmentGroup {
    var sliders: [SliderSpec] {
        switch self {
        case .light:
            [
                SliderSpec(title: "Экспозиция", keyPath: \.exposure, range: -3...3, format: .exposure),
                SliderSpec(title: "Контраст", keyPath: \.contrast),
                SliderSpec(title: "Света", keyPath: \.highlights),
                SliderSpec(title: "Тени", keyPath: \.shadows),
                SliderSpec(title: "Белые", keyPath: \.whites),
                SliderSpec(title: "Чёрные", keyPath: \.blacks),
            ]
        case .color:
            [
                SliderSpec(title: "Температура", keyPath: \.temperature, track: [Palette.cool, Palette.warm]),
                SliderSpec(title: "Оттенок", keyPath: \.tint, track: [Palette.green, Palette.magenta]),
                SliderSpec(title: "Красочность", keyPath: \.vibrance),
                SliderSpec(title: "Насыщенность", keyPath: \.saturation),
            ]
        case .hsl:
            []
        }
    }
}

struct AdjustmentPanel: View {
    @Bindable var model: EditorModel

    /// Сколько видно от следующего ползунка в группе «Свет», которая не помещается целиком.
    private let peek: CGFloat = 22

    var body: some View {
        VStack(spacing: 4) {
            PanelHeader(model: model)
            // Высоту панели задают группы «Цвет» и HSL: они помещаются целиком. В «Свете»
            // ползунков больше, он прокручивается, а край следующего ползунка подсказывает,
            // что ниже есть ещё. Заготовка невидимая и с постоянными значениями.
            ZStack(alignment: .top) {
                GroupSliders(group: .color, adjustments: .constant(.neutral), band: .constant(.green), onCommit: {})
                GroupSliders(group: .hsl, adjustments: .constant(.neutral), band: .constant(.green), onCommit: {})
            }
            .padding(.bottom, peek)
            .hidden()
            .accessibilityHidden(true)
            .overlay(alignment: .top) {
                if model.isCurveOpen {
                    CurveGraph(curve: $model.adjustments.curve, channel: model.curveChannel, onCommit: model.commit)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                } else {
                    ScrollView {
                        if model.showsBrushControls {
                            BrushControls(model: model)
                        } else {
                            GroupSliders(
                                group: model.group,
                                adjustments: $model.adjustments,
                                band: $model.band,
                                onCommit: model.commit
                            )
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicatorsFlash(trigger: model.group)
                }
            }
        }
    }
}

private struct GroupSliders: View {
    let group: AdjustmentGroup
    @Binding var adjustments: Adjustments
    @Binding var band: HueBand
    let onCommit: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if group == .hsl {
                HSLPanel(adjustments: $adjustments, band: $band, onCommit: onCommit)
            } else {
                ForEach(group.sliders) { spec in
                    AdjustmentSlider(
                        title: spec.title,
                        value: $adjustments[dynamicMember: spec.keyPath],
                        range: spec.range,
                        format: spec.format,
                        track: spec.track,
                        onCommit: onCommit
                    )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
}

private struct PanelHeader: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if model.showsBrushControls {
                Button("Сбросить", action: model.clearBrush)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .disabled(model.brushMask.isEmpty)
            } else if model.isCurveOpen {
                Button("Сбросить", action: model.resetCurveChannel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .disabled(model.adjustments.curve.isNeutral(model.curveChannel))
            } else {
                if model.group == .light {
                    CurveButton(isEdited: !model.adjustments.curve.isNeutral, action: model.openCurve)
                }
                Button("Сбросить", action: model.resetGroup)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .disabled(model.adjustments.isNeutral(in: model.group))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 30)
    }

    private var title: String {
        if model.showsBrushControls { return "Кисть" }
        if model.isCurveOpen { return "Кривая · \(model.curveChannel.title)" }
        return model.group == .hsl ? "HSL · \(model.band.title)" : model.group.title
    }
}

/// Вкладки под панелью. У области первой идёт «Кисть»: сначала рисуют, потом настраивают.
struct GroupTabs: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            if model.tool == .area {
                Tab(title: "Кисть", isSelected: model.isBrushTab, isEdited: !model.brushMask.isEmpty) {
                    model.isBrushTab = true
                }
            }
            ForEach(AdjustmentGroup.allCases) { group in
                Tab(
                    title: group.title,
                    isSelected: !model.showsBrushControls && model.group == group,
                    isEdited: !model.adjustments.isNeutral(in: group)
                ) {
                    model.group = group
                    model.isBrushTab = false
                }
            }
        }
        // При правке маски настраивать нечего: вкладки скрыты, но место за ними остаётся,
        // чтобы фото не прыгало.
        .opacity(model.tool == .refine ? 0 : 1)
        .allowsHitTesting(model.tool != .refine)
        .sensoryFeedback(.selection, trigger: model.isBrushTab)
    }

    private struct Tab: View {
        let title: String
        let isSelected: Bool
        let isEdited: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                VStack(spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                    Circle()
                        .fill(isEdited ? Color.white : Color.clear)
                        .frame(width: 4, height: 4)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
