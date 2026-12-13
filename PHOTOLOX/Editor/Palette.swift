import SwiftUI

enum Palette {
    static let panel = Color(white: 0.07)
    static let chip = Color(white: 0.14)
    static let cool = Color(red: 0.25, green: 0.5, blue: 0.95)
    static let warm = Color(red: 0.98, green: 0.82, blue: 0.3)
    static let green = Color(red: 0.3, green: 0.78, blue: 0.35)
    static let magenta = Color(red: 0.86, green: 0.3, blue: 0.8)
}

extension HueBand {
    var swatch: Color {
        switch self {
        case .red: Color(red: 0.92, green: 0.25, blue: 0.24)
        case .orange: Color(red: 0.96, green: 0.56, blue: 0.2)
        case .yellow: Color(red: 0.95, green: 0.84, blue: 0.22)
        case .green: Color(red: 0.42, green: 0.7, blue: 0.24)
        case .aqua: Color(red: 0.2, green: 0.76, blue: 0.8)
        case .blue: Color(red: 0.22, green: 0.42, blue: 0.92)
        case .purple: Color(red: 0.56, green: 0.32, blue: 0.88)
        case .magenta: Color(red: 0.86, green: 0.28, blue: 0.7)
        }
    }
}
