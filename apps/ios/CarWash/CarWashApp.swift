import SwiftUI

@main
struct CarWash: App {
    @State private var session = GameSession.live()

    init() {
        // AirFeedback crash reports (MetricKit); the public App Key only ingests.
        AirCrashReports.start(
            apiKey: FeedbackConfig.appKey,
            endpoint: "https://apps.air.build/v1/ingest/crashes",
            teamID: FeedbackConfig.teamID
        )
        // AirTraffic, anonymous.
        Analytics.start()
    }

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
