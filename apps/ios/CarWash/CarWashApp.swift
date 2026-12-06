import SwiftUI

@main
struct CarWash: App {
    @State private var session = GameSession.live()

    var body: some Scene {
        WindowGroup {
            GameScreen(model: session) {
                // The integrator replaces this with the MTKView wrapper.
                PlaceholderScene()
            }
        }
    }
}
