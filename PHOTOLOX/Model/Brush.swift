import Foundation

/// Мазок кисти. Точки хранятся в долях от размера фото (0…1, начало в левом верхнем углу),
/// поэтому один и тот же мазок одинаково ложится на превью, на приближенный кусок и на полное
/// разрешение при сохранении.
struct BrushStroke: Hashable, Codable, Sendable {
    var erases: Bool
    /// Радиус в долях от длинной стороны фото.
    var radius: Double
    var isSoft: Bool
    var points: [SIMD2<Double>]
}

/// Маска из мазков, по порядку: закрашивание добавляет к маске, ластик убирает из неё.
struct BrushMask: Hashable, Codable, Sendable {
    var strokes: [BrushStroke] = []

    var isEmpty: Bool { strokes.isEmpty }
}

/// Нарисованная область со своими настройками. После «Применить» она уже не меняется,
/// убрать её можно только через «Отменить».
struct AreaEdit: Equatable, Codable, Sendable {
    var mask = BrushMask()
    var adjustments = Adjustments()
}

/// Настройки кисти. Размер — диаметр в точках экрана: при приближении та же кисть закрашивает
/// меньший кусок фото, так и рисуют точные края.
struct BrushSettings: Equatable, Sendable {
    static let sizeRange: ClosedRange<Double> = 10...160
    static let defaultSize = 50.0

    var erases = false
    var size = defaultSize
    var isSoft = true
}
