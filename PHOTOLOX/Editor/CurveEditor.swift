import SwiftUI
import UIKit

extension CurveChannel {
    var color: Color {
        switch self {
        case .rgb: .white
        case .red: Color(red: 0.95, green: 0.3, blue: 0.3)
        case .green: Color(red: 0.35, green: 0.8, blue: 0.4)
        case .blue: Color(red: 0.35, green: 0.55, blue: 1)
        }
    }
}

/// Кнопка «Кривая» в заголовке группы «Свет».
struct CurveButton: View {
    let isEdited: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                CurveIcon()
                    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 13, height: 13)
                Text("Кривая")
                    .font(.footnote)
                Circle()
                    .fill(isEdited ? Color.white : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .foregroundStyle(isEdited ? .primary : .secondary)
            .padding(.leading, 10)
            .padding(.trailing, 7)
            .frame(height: 26)
            .background(Palette.chip, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("curveButton")
    }
}

/// Значок кривой: S-образная линия из угла в угол.
struct CurveIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.midX + rect.width * 0.15, y: rect.maxY),
            control2: CGPoint(x: rect.midX - rect.width * 0.15, y: rect.minY)
        )
        return path
    }
}

/// Каналы кривой и «Готово»: на месте вкладок, пока открыта кривая.
struct CurveChannelBar: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 10) {
            ForEach(CurveChannel.allCases) { channel in
                Button {
                    model.curveChannel = channel
                } label: {
                    VStack(spacing: 5) {
                        ChannelSwatch(channel: channel, isSelected: model.curveChannel == channel)
                        Circle()
                            .fill(model.adjustments.curve.isNeutral(channel) ? Color.clear : Color.white)
                            .frame(width: 4, height: 4)
                    }
                    .frame(width: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(channel.title)
            }
            Spacer()
            Button(action: model.closeCurve) {
                Text("Готово")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 20)
        .frame(maxWidth: .infinity, minHeight: 44)
        .sensoryFeedback(.selection, trigger: model.curveChannel)
    }

    private struct ChannelSwatch: View {
        let channel: CurveChannel
        let isSelected: Bool

        var body: some View {
            ZStack {
                if isSelected {
                    Circle().fill(channel.color)
                    Circle()
                        .fill(Color.black.opacity(0.6))
                        .frame(width: 7, height: 7)
                } else {
                    Circle().strokeBorder(channel.color, lineWidth: 2)
                }
            }
            .frame(width: 26, height: 26)
        }
    }
}

/// График кривой одного канала.
///
/// Точку тянут пальцем: она идёт за пальцем на столько же, на сколько он сдвинулся, а не
/// прыгает под него, поэтому палец не закрывает точку и её можно сдвинуть точно. Касание
/// мимо точек ставит новую точку на кривую, протягивание мимо точек — ставит и сразу тянет её.
/// Двойной тап по точке убирает её; крайние точки при этом возвращаются в углы.
struct CurveGraph: View {
    @Binding var curve: ToneCurve
    let channel: CurveChannel
    let onCommit: () -> Void

    /// Поля вокруг графика: крайние точки стоят в углах, их должно быть видно и удобно брать.
    private let inset: CGFloat = 14
    /// На таком расстоянии от точки касание берёт её.
    private let grabRadius: CGFloat = 26

    @State private var drag: Drag?
    @State private var lastTap: (date: Date, index: Int)?

    private struct Drag {
        var index: Int?
        var origin: CurvePoint?
        var moved = false
    }

    var body: some View {
        GeometryReader { proxy in
            let plot = CGRect(origin: .zero, size: proxy.size).insetBy(dx: inset, dy: inset)
            Canvas { context, _ in
                draw(in: &context, plot: plot)
            }
            .overlay {
                CurveTouchArea(
                    onChanged: { start, translation in changed(start: start, translation: translation, plot: plot) },
                    onEnded: { location in ended(at: location, plot: plot) }
                )
            }
        }
        .sensoryFeedback(.selection, trigger: drag?.index)
        .accessibilityElement()
        .accessibilityLabel("Кривая \(channel.title)")
        .accessibilityValue(curve[channel].map { String(format: "%.2f,%.2f", $0.x, $0.y) }.joined(separator: ";"))
        .accessibilityIdentifier("curveGraph")
    }

    // MARK: - Рисование

    private func draw(in context: inout GraphicsContext, plot: CGRect) {
        let frame = Path(roundedRect: plot.insetBy(dx: -inset / 2, dy: -inset / 2), cornerRadius: 10)
        context.fill(frame, with: .color(.white.opacity(0.04)))

        var grid = Path()
        for step in 1...3 {
            let fraction = CGFloat(step) / 4
            grid.move(to: CGPoint(x: plot.minX + plot.width * fraction, y: plot.minY))
            grid.addLine(to: CGPoint(x: plot.minX + plot.width * fraction, y: plot.maxY))
            grid.move(to: CGPoint(x: plot.minX, y: plot.minY + plot.height * fraction))
            grid.addLine(to: CGPoint(x: plot.maxX, y: plot.minY + plot.height * fraction))
        }
        context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
        context.stroke(Path(plot), with: .color(.white.opacity(0.14)), lineWidth: 1)

        var diagonal = Path()
        diagonal.move(to: CGPoint(x: plot.minX, y: plot.maxY))
        diagonal.addLine(to: CGPoint(x: plot.maxX, y: plot.minY))
        context.stroke(diagonal, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        // Другие изменённые каналы — бледно, чтобы помнить о них.
        for other in CurveChannel.allCases where other != channel && !curve.isNeutral(other) {
            context.stroke(line(for: curve[other], plot: plot), with: .color(other.color.opacity(0.3)), lineWidth: 1.5)
        }

        let points = curve[channel]
        context.stroke(line(for: points, plot: plot), with: .color(channel.color), lineWidth: 2)
        for (index, point) in points.enumerated() {
            let center = position(of: point, in: plot)
            let radius: CGFloat = drag?.index == index ? 8 : 6
            let dot = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.fill(dot, with: .color(channel.color))
            context.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1)
        }
    }

    private func line(for points: [CurvePoint], plot: CGRect) -> Path {
        let spline = CurveSpline(points)
        var path = Path()
        let steps = max(64, Int(plot.width / 2))
        for step in 0...steps {
            let x = Double(step) / Double(steps)
            let point = position(of: CurvePoint(x: x, y: spline.value(at: x)), in: plot)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func position(of point: CurvePoint, in plot: CGRect) -> CGPoint {
        CGPoint(x: plot.minX + point.x * plot.width, y: plot.maxY - point.y * plot.height)
    }

    // MARK: - Жест

    private func changed(start: CGPoint, translation: CGSize, plot: CGRect) {
        var state = drag ?? Drag(index: nearestPoint(to: start, plot: plot))
        if state.origin == nil, let index = state.index {
            state.origin = curve[channel][index]
        }
        if !state.moved, hypot(translation.width, translation.height) >= 4 {
            state.moved = true
            if state.index == nil, let index = insertPoint(at: start, plot: plot) {
                state.index = index
                state.origin = curve[channel][index]
            }
        }
        if state.moved, let index = state.index, let origin = state.origin {
            move(index, to: CurvePoint(
                x: origin.x + translation.width / plot.width,
                y: origin.y - translation.height / plot.height
            ))
        }
        drag = state
    }

    /// `location` — где отпустили палец; nil, если касание прервала система.
    private func ended(at location: CGPoint?, plot: CGRect) {
        let state = drag
        drag = nil
        guard let state, !state.moved, let location else {
            onCommit()
            return
        }
        // Касание без движения.
        if let index = state.index {
            if let lastTap, lastTap.index == index, Date().timeIntervalSince(lastTap.date) < 0.4 {
                self.lastTap = nil
                remove(index)
            } else {
                lastTap = (Date(), index)
            }
        } else if let index = insertPoint(at: location, plot: plot) {
            lastTap = (Date(), index)
        }
        onCommit()
    }

    private func nearestPoint(to location: CGPoint, plot: CGRect) -> Int? {
        let points = curve[channel]
        let distances = points.enumerated().map { index, point in
            let center = position(of: point, in: plot)
            return (index, hypot(center.x - location.x, center.y - location.y))
        }
        guard let nearest = distances.min(by: { $0.1 < $1.1 }), nearest.1 <= grabRadius else { return nil }
        return nearest.0
    }

    /// Новая точка на кривой под касанием, если там есть место.
    private func insertPoint(at location: CGPoint, plot: CGRect) -> Int? {
        var points = curve[channel]
        guard points.count < ToneCurve.maxPoints else { return nil }
        let x = Double((location.x - plot.minX) / plot.width)
        guard
            let upper = points.firstIndex(where: { $0.x > x }),
            upper > 0,
            x - points[upper - 1].x >= ToneCurve.minGap,
            points[upper].x - x >= ToneCurve.minGap
        else {
            return nil
        }
        points.insert(CurvePoint(x: x, y: CurveSpline(points).value(at: x)), at: upper)
        curve[channel] = points
        return upper
    }

    private func move(_ index: Int, to proposed: CurvePoint) {
        var points = curve[channel]
        guard points.indices.contains(index) else { return }
        let lower = index == 0 ? 0 : points[index - 1].x + ToneCurve.minGap
        let upper = index == points.count - 1 ? 1 : points[index + 1].x - ToneCurve.minGap
        points[index] = CurvePoint(
            x: min(max(proposed.x, lower), upper),
            y: min(max(proposed.y, 0), 1)
        )
        curve[channel] = points
    }

    private func remove(_ index: Int) {
        var points = curve[channel]
        guard points.indices.contains(index) else { return }
        if index == 0 {
            points[0] = ToneCurve.line[0]
            if points.count > 1, points[1].x < ToneCurve.minGap { return }
        } else if index == points.count - 1 {
            points[index] = ToneCurve.line[1]
            if points[index - 1].x > 1 - ToneCurve.minGap { return }
        } else {
            points.remove(at: index)
        }
        curve[channel] = points
    }
}

/// Касания графика кривой.
///
/// На UIKit, а не на `DragGesture`: жест SwiftUI теряет второе касание быстрого двойного тапа,
/// и точку нельзя было убрать. Нажатие без задержки срабатывает сразу при касании и сообщает
/// каждое касание отдельно.
private struct CurveTouchArea: UIViewRepresentable {
    /// Точка касания и сдвиг пальца от неё.
    var onChanged: (CGPoint, CGSize) -> Void
    /// Где палец отпустили; nil, если касание прервала система.
    var onEnded: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: CurveTouchArea
        private var start: CGPoint?

        init(_ parent: CurveTouchArea) {
            self.parent = parent
        }

        @objc func press(_ recognizer: UILongPressGestureRecognizer) {
            let location = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began:
                start = location
                parent.onChanged(location, .zero)
            case .changed:
                guard let start else { return }
                parent.onChanged(start, CGSize(width: location.x - start.x, height: location.y - start.y))
            case .ended:
                guard start != nil else { return }
                start = nil
                parent.onEnded(location)
            case .cancelled, .failed:
                guard start != nil else { return }
                start = nil
                parent.onEnded(nil)
            default:
                break
            }
        }
    }
}
