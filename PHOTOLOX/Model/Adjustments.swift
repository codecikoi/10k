import Foundation

enum HueBand: Int, CaseIterable, Identifiable, Codable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .red: "Красный"
        case .orange: "Оранжевый"
        case .yellow: "Жёлтый"
        case .green: "Зелёный"
        case .aqua: "Голубой"
        case .blue: "Синий"
        case .purple: "Фиолетовый"
        case .magenta: "Пурпурный"
        }
    }

    var previous: HueBand {
        HueBand(rawValue: (rawValue + HueBand.allCases.count - 1) % HueBand.allCases.count)!
    }

    var next: HueBand {
        HueBand(rawValue: (rawValue + 1) % HueBand.allCases.count)!
    }
}

struct BandAdjustment: Equatable, Codable, Sendable {
    var hue = 0.0
    var saturation = 0.0
    var luminance = 0.0

    var isNeutral: Bool { self == BandAdjustment() }
}

struct Adjustments: Equatable, Codable, Sendable {
    var exposure = 0.0
    var contrast = 0.0
    var highlights = 0.0
    var shadows = 0.0
    var whites = 0.0
    var blacks = 0.0
    var temperature = 0.0
    var tint = 0.0
    var vibrance = 0.0
    var saturation = 0.0
    var bands = Array(repeating: BandAdjustment(), count: HueBand.allCases.count)
    /// Кривые света, в группе «Свет».
    var curve = ToneCurve()

    static let neutral = Adjustments()

    var isNeutral: Bool { self == .neutral }

    subscript(band: HueBand) -> BandAdjustment {
        get { bands[band.rawValue] }
        set { bands[band.rawValue] = newValue }
    }

    func isNeutral(in group: AdjustmentGroup) -> Bool {
        resetting(group) == self
    }

    func resetting(_ group: AdjustmentGroup) -> Adjustments {
        var result = self
        switch group {
        case .light:
            result.exposure = 0
            result.contrast = 0
            result.highlights = 0
            result.shadows = 0
            result.whites = 0
            result.blacks = 0
            result.curve = ToneCurve()
        case .color:
            result.temperature = 0
            result.tint = 0
            result.vibrance = 0
            result.saturation = 0
        case .hsl:
            result.bands = Adjustments.neutral.bands
        }
        return result
    }
}

enum AdjustmentGroup: Int, CaseIterable, Identifiable, Sendable {
    case light, color, hsl

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .light: "Свет"
        case .color: "Цвет"
        case .hsl: "HSL"
        }
    }
}

enum Region: Int, CaseIterable, Identifiable, Codable, Sendable {
    case photo, subject, background

    var id: Int { rawValue }
}

struct Edit: Equatable, Codable, Sendable {
    var photo = Adjustments()
    var subject = Adjustments()
    var background = Adjustments()
    /// Ручная правка маски человека: закрашенное добавляется к человеку, стёртое уходит в фон.
    var subjectCorrection = BrushMask()
    /// Применённые области, по порядку: каждая ложится поверх всего, что было до неё.
    var areas: [AreaEdit] = []

    var isNeutral: Bool { self == Edit() }

    var separatesSubject: Bool { !subject.isNeutral || !background.isNeutral }

    subscript(region: Region) -> Adjustments {
        get {
            switch region {
            case .photo: photo
            case .subject: subject
            case .background: background
            }
        }
        set {
            switch region {
            case .photo: photo = newValue
            case .subject: subject = newValue
            case .background: background = newValue
            }
        }
    }
}
