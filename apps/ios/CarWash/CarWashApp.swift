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
                // The integrator replaces this with the MTKView wrapper.
                PlaceholderScene()
            }
        }
    }
}
