import SwiftUI

@main
struct CarWash: App {
    @State private var session = GameSession.live()

    var body: some Scene {
        WindowGroup {
            GameScreen(model: session) {
                if let metal = session.engine as? MetalGameEngine {
                    MetalSceneView(engine: metal)
                } else {
                    PlaceholderScene()
                }
            }
        }
    }
}
