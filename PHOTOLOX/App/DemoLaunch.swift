#if DEBUG
import Foundation

/// Отладочный запуск с готовым фото: в симуляторе PhotosPicker из терминала не нажать.
///
///     xcrun simctl launch booted com.codecikoi.tenk -demoPhoto /путь/к/фото.jpg -demoGroup hsl
///
/// `-demoGroup` — light, color или hsl. В Release этого кода нет.
enum DemoLaunch {
    @MainActor
    static func apply(to model: EditorModel) async {
        guard
            let path = argument("-demoPhoto"),
            let data = FileManager.default.contents(atPath: path)
        else { return }
        await model.load { data }
        if let name = argument("-demoGroup"),
           let group = AdjustmentGroup.allCases.first(where: { "\($0)" == name }) {
            model.group = group
        }
    }

    private static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
}
#endif
