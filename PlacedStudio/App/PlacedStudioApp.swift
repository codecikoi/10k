import SwiftUI

@main
struct PlacedStudioApp: App {
    @State private var model = EditorModel()

    var body: some Scene {
        WindowGroup {
            EditorView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}
