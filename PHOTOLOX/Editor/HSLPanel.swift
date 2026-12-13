import SwiftUI

struct HSLPanel: View {
    @Binding var adjustments: Adjustments
    @Binding var band: HueBand
    let onCommit: () -> Void

    var body: some View {
        let current = band
        VStack(spacing: 10) {
            BandSelector(selection: $band, adjustments: adjustments)
                .padding(.bottom, 4)
            AdjustmentSlider(
                title: "Тон",
                value: binding(\.[current].hue),
                track: [current.previous.swatch, current.swatch, current.next.swatch],
                onCommit: onCommit
            )
            AdjustmentSlider(
                title: "Насыщенность",
                value: binding(\.[current].saturation),
                track: [Color(white: 0.5), current.swatch],
                onCommit: onCommit
            )
            AdjustmentSlider(
                title: "Яркость",
                value: binding(\.[current].luminance),
                track: [.black, current.swatch, .white],
                onCommit: onCommit
            )
        }
    }

    private func binding(_ keyPath: WritableKeyPath<Adjustments, Double>) -> Binding<Double> {
        $adjustments[dynamicMember: keyPath]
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
