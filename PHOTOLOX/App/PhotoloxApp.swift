import SwiftUI

@main
struct PhotoloxApp: App {
    @State private var model = EditorModel()

    var body: some Scene {
        WindowGroup {
            EditorView(model: model)
                .preferredColorScheme(.dark)
                #if DEBUG
                .task { await DemoLaunch.apply(to: model) }
                #endif
        }
    }
}
