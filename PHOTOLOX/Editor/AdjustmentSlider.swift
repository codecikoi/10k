import SwiftUI

enum SliderFormat {
    case integer
    case exposure
    /// Целое без знака: для величин, у которых нет «минуса», как размер кисти.
    case plain

    func text(for value: Double) -> String {
        switch self {
        case .integer:
            let rounded = Int(value.rounded())
            return rounded > 0 ? "+\(rounded)" : "\(rounded)"
        case .exposure:
            guard value != 0 else { return "0.00" }
            return String(format: value > 0 ? "+%.2f" : "%.2f", value)
        case .plain:
            return "\(Int(value.rounded()))"
        }
    }

    func rounded(_ value: Double) -> Double {
        switch self {
        case .integer, .plain: value.rounded()
        case .exposure: (value * 100).rounded() / 100
        }
    }
}

struct AdjustmentSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var format: SliderFormat = .integer
    var track: [Color] = []
    /// Значение по умолчанию: к нему притягивает и возвращает двойной тап.
    var neutral: Double = 0
    let onCommit: () -> Void

    @State private var width: CGFloat = 0
    @State private var dragOrigin: Double?

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(format.text(for: value))
                    .monospacedDigit()
                    .foregroundStyle(value == neutral ? .secondary : .primary)
            }
            .font(.footnote)

            SliderTrack(value: value, range: range, track: track, neutral: neutral)
                .frame(height: 24)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .overlay {
            SliderGestureArea(onChanged: dragChanged, onEnded: dragEnded, onDoubleTap: reset)
        }
        .sensoryFeedback(.selection, trigger: value == neutral)
    }

    private func dragChanged(_ translation: CGFloat) {
        guard width > 0 else { return }
        let origin = dragOrigin ?? value
        dragOrigin = origin
        let span = range.upperBound - range.lowerBound
        let proposed = origin + Double(translation / width) * span
        let clamped = min(max(proposed, range.lowerBound), range.upperBound)
        value = abs(clamped - neutral) < span * 0.012 ? neutral : format.rounded(clamped)
    }

    private func dragEnded() {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        onCommit()
    }

    private func reset() {
        value = neutral
        onCommit()
    }
}

private struct SliderTrack: View {
    let value: Double
    let range: ClosedRange<Double>
    let track: [Color]
    let neutral: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = range.upperBound - range.lowerBound
            let thumbX = width * (value - range.lowerBound) / span
            let centerX = width * (neutral - range.lowerBound) / span

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackStyle)
                    .frame(height: 4)
                if track.isEmpty {
                    Capsule()
                        .fill(Color.white)
                        .frame(width: abs(thumbX - centerX), height: 4)
                        .offset(x: min(thumbX, centerX))
                }
                Rectangle()
                    .fill(Color.white.opacity(0.45))
                    .frame(width: 1, height: 10)
                    .offset(x: centerX - 0.5)
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .offset(x: thumbX - 10)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var trackStyle: AnyShapeStyle {
        track.isEmpty
            ? AnyShapeStyle(Color.white.opacity(0.16))
            : AnyShapeStyle(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing))
    }
}
