import SwiftUI

struct HSLPanel: View {
    @Bindable var model: EditorModel

    var body: some View {
        let band = model.band
        VStack(spacing: 10) {
            BandSelector(selection: $model.band, adjustments: model.adjustments)
                .padding(.bottom, 4)
            AdjustmentSlider(
                title: "Тон",
                value: binding(\.[band].hue),
                track: [band.previous.swatch, band.swatch, band.next.swatch],
                onCommit: model.commit
            )
            AdjustmentSlider(
                title: "Насыщенность",
                value: binding(\.[band].saturation),
                track: [Color(white: 0.5), band.swatch],
                onCommit: model.commit
            )
            AdjustmentSlider(
                title: "Яркость",
                value: binding(\.[band].luminance),
                track: [.black, band.swatch, .white],
                onCommit: model.commit
            )
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Adjustments, Double>) -> Binding<Double> {
        $model.adjustments[dynamicMember: keyPath]
    }
}

private struct BandSelector: View {
    @Binding var selection: HueBand
    let adjustments: Adjustments

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HueBand.allCases) { band in
                Button {
                    selection = band
                } label: {
                    VStack(spacing: 5) {
                        Circle()
                            .fill(band.swatch)
                            .frame(width: 26, height: 26)
                            .padding(3)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: selection == band ? 2 : 0)
                            }
                        Circle()
                            .fill(adjustments[band].isNeutral ? Color.clear : Color.white)
                            .frame(width: 4, height: 4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(band.title)
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
