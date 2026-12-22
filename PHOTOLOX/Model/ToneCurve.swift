import Foundation

/// Канал кривой: общая RGB или отдельный цвет.
enum CurveChannel: Int, CaseIterable, Identifiable, Codable, Sendable {
    case rgb, red, green, blue

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .rgb: "RGB"
        case .red: "Красный"
        case .green: "Зелёный"
        case .blue: "Синий"
        }
    }
}

/// Точка кривой: вход и выход в долях (0…1), 0 — чёрный, 1 — белый.
struct CurvePoint: Equatable, Codable, Sendable {
    var x: Double
    var y: Double
}

/// Кривые света: общая RGB и по каналам.
///
/// В каждом канале точки идут по возрастанию `x`, крайние — чёрная и белая точки, их тоже
/// двигают. Между точками кривая — монотонный кубический сплайн (Fritsch–Carlson): она
/// плавная и не выскакивает выше или ниже соседних точек. Левее первой и правее последней
/// точки кривая ровная.
struct ToneCurve: Equatable, Codable, Sendable {
    static let line = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    static let maxPoints = 16
    /// Ближе по горизонтали точки не сходятся: иначе кривая между ними становится ступенькой.
    static let minGap = 0.02

    private var channels = Array(repeating: ToneCurve.line, count: CurveChannel.allCases.count)

    subscript(channel: CurveChannel) -> [CurvePoint] {
        get { channels[channel.rawValue] }
        set { channels[channel.rawValue] = newValue }
    }

    var isNeutral: Bool { channels.allSatisfy { $0 == ToneCurve.line } }

    func isNeutral(_ channel: CurveChannel) -> Bool { self[channel] == ToneCurve.line }

    /// Таблица для `CIColorCurves`: тройки RGB для входа 0, 1/(count−1), … 1.
    /// Сначала общая кривая, потом кривая канала.
    func table(count: Int = 1024) -> [Float] {
        let rgb = CurveSpline(self[.rgb])
        let red = CurveSpline(self[.red])
        let green = CurveSpline(self[.green])
        let blue = CurveSpline(self[.blue])
        var table: [Float] = []
        table.reserveCapacity(count * 3)
        for index in 0..<count {
            let tone = rgb.value(at: Double(index) / Double(count - 1))
            table.append(Float(red.value(at: tone)))
            table.append(Float(green.value(at: tone)))
            table.append(Float(blue.value(at: tone)))
        }
        return table
    }
}

/// Монотонный кубический сплайн Эрмита по точкам кривой.
struct CurveSpline {
    private let xs: [Double]
    private let ys: [Double]
    private let tangents: [Double]

    init(_ points: [CurvePoint]) {
        let sorted = points.sorted { $0.x < $1.x }
        xs = sorted.map(\.x)
        ys = sorted.map(\.y)
        let count = sorted.count
        guard count > 2 else {
            let slope = count == 2 && xs[1] > xs[0] ? (ys[1] - ys[0]) / (xs[1] - xs[0]) : 0
            tangents = Array(repeating: slope, count: count)
            return
        }
        var secants: [Double] = []
        for index in 0..<(count - 1) {
            let width = xs[index + 1] - xs[index]
            secants.append(width > 0 ? (ys[index + 1] - ys[index]) / width : 0)
        }
        var tangents = [Double](repeating: 0, count: count)
        tangents[0] = secants[0]
        tangents[count - 1] = secants[count - 2]
        for index in 1..<(count - 1) {
            let left = secants[index - 1]
            let right = secants[index]
            tangents[index] = left * right <= 0 ? 0 : (left + right) / 2
        }
        // Fritsch–Carlson: укоротить касательные там, где сплайн иначе вышел бы за соседние точки.
        for index in 0..<(count - 1) {
            let secant = secants[index]
            if secant == 0 {
                tangents[index] = 0
                tangents[index + 1] = 0
                continue
            }
            let alpha = tangents[index] / secant
            let beta = tangents[index + 1] / secant
            let length = alpha * alpha + beta * beta
            if length > 9 {
                let scale = 3 / length.squareRoot()
                tangents[index] = scale * alpha * secant
                tangents[index + 1] = scale * beta * secant
            }
        }
        self.tangents = tangents
    }

    func value(at x: Double) -> Double {
        guard let first = xs.first, let last = xs.last else { return x }
        if x <= first { return clamp(ys[0]) }
        if x >= last { return clamp(ys[ys.count - 1]) }
        var upper = 1
        while upper < xs.count - 1, xs[upper] < x { upper += 1 }
        let lower = upper - 1
        let width = xs[upper] - xs[lower]
        guard width > 0 else { return clamp(ys[upper]) }
        let t = (x - xs[lower]) / width
        let t2 = t * t
        let t3 = t2 * t
        let value = (2 * t3 - 3 * t2 + 1) * ys[lower]
            + (t3 - 2 * t2 + t) * width * tangents[lower]
            + (-2 * t3 + 3 * t2) * ys[upper]
            + (t3 - t2) * width * tangents[upper]
        return clamp(value)
    }

    private func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
