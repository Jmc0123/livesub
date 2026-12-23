import SwiftUI

@main
struct LiveSubApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .task { await model.launch() }
        }
    }
}
