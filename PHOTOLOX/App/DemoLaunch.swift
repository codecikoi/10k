#if DEBUG
import CoreGraphics
import Foundation

/// Отладочный запуск с готовым фото: в симуляторе PhotosPicker из терминала не нажать.
///
///     xcrun simctl launch booted com.codecikoi.tenk -demoPhoto /путь/к/фото.jpg -demoGroup hsl
///
/// - `-demoGroup` — light, color или hsl.
/// - `-demoTool area` — новая область с мазком `-demoStroke x,y;x,y;…` (в долях фото)
///   радиусом `-demoRadius` (в долях длинной стороны). `-demoErase x,y;x,y` стирает часть.
/// - `-demoTab light|color|hsl` — открыть вкладку настроек вместо кисти.
/// - `-demoSaturation -100` — насыщенность текущих ползунков.
/// - `-demoApply` — применить область.
/// - `-demoZoom 6 -demoFocus 0.5,0.4` — приближение к точке, `-demoTouch 0.5,0.4` — лупа.
/// - `-demoRegion background` — выбрать фон, `-demoExposure -2` — экспозиция выбранного.
/// - `-demoCurve 0,0;0.25,0.18;1,1` — точки кривой, `-demoCurveChannel red` — её канал,
///   `-demoOpenCurve` — открыть график кривой.
///
/// В Release этого кода нет.
enum DemoLaunch {
    @MainActor
    final class Canvas {
        var zoom: CGFloat?
        var focus: CGPoint?
        var touch: CGPoint?
        var isApplied = false
    }

    @MainActor
    static let canvas: Canvas? = {
        let canvas = Canvas()
        canvas.zoom = argument("-demoZoom").flatMap(Double.init).map { CGFloat($0) }
        canvas.focus = argument("-demoFocus").flatMap { points($0).first }
        canvas.touch = argument("-demoTouch").flatMap { points($0).first }
        return canvas.zoom == nil && canvas.touch == nil ? nil : canvas
    }()

    @MainActor
    static func apply(to model: EditorModel) async {
        guard
            let path = argument("-demoPhoto"),
            let data = FileManager.default.contents(atPath: path)
        else { return }
        await model.load { data }
        if let group = argument("-demoGroup").flatMap(group(named:)) {
            model.group = group
        }
        if argument("-demoTool") == "area" {
            model.startArea()
            let radius = argument("-demoRadius").flatMap(Double.init) ?? 0.04
            let stroke = argument("-demoStroke").map(points) ?? [
                CGPoint(x: 0.3, y: 0.35), CGPoint(x: 0.5, y: 0.3), CGPoint(x: 0.7, y: 0.4),
            ]
            draw(stroke, radius: radius, erases: false, on: model)
            if let erase = argument("-demoErase").map(points) {
                draw(erase, radius: radius / 2, erases: true, on: model)
            }
        }
        if let tab = argument("-demoTab").flatMap(group(named:)) {
            model.group = tab
            model.isBrushTab = false
        }
        if argument("-demoRegion") == "background" {
            model.region = .background
        }
        if let exposure = argument("-demoExposure").flatMap(Double.init) {
            model.adjustments.exposure = exposure
            model.commit()
        }
        if let curve = argument("-demoCurve").map(points) {
            let channel = argument("-demoCurveChannel").flatMap { name in CurveChannel.allCases.first { "\($0)" == name } } ?? .rgb
            model.adjustments.curve[channel] = curve.map { CurvePoint(x: $0.x, y: $0.y) }
            model.curveChannel = channel
            model.commit()
        }
        if ProcessInfo.processInfo.arguments.contains("-demoOpenCurve") {
            let channel = model.curveChannel
            model.openCurve()
            model.curveChannel = channel
        }
        if let saturation = argument("-demoSaturation").flatMap(Double.init) {
            model.adjustments.saturation = saturation
            model.commit()
        }
        if ProcessInfo.processInfo.arguments.contains("-demoApply") {
            model.applyArea()
        }
    }

    @MainActor
    private static func draw(_ stroke: [CGPoint], radius: Double, erases: Bool, on model: EditorModel) {
        guard let first = stroke.first else { return }
        model.brush.erases = erases
        model.beginStroke(at: first, radius: radius)
        for point in stroke.dropFirst() {
            model.continueStroke(to: point)
        }
        model.endStroke()
        model.brush.erases = false
    }

    private static func group(named name: String) -> AdjustmentGroup? {
        AdjustmentGroup.allCases.first { "\($0)" == name }
    }

    private static func points(_ text: String) -> [CGPoint] {
        text.split(separator: ";").compactMap { pair in
            let values = pair.split(separator: ",").compactMap { Double($0) }
            return values.count == 2 ? CGPoint(x: values[0], y: values[1]) : nil
        }
    }

    private static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}
#endif
