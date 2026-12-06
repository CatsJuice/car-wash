import Foundation
import PostHog

/// AirTraffic (PostHog protocol) analytics. Anonymous: the app has no accounts,
/// so `identify`/`alias` and person properties are never used.
///
/// Every event the app sends is named here, and only shapes go out: a screen
/// name, a wash step id, durations and a score. Never what someone typed, car
/// names, file names or error messages.
///
/// Analytics must never crash or block the app: setup is skipped under tests,
/// every call is a no-op until setup ran, and the SDK queues and sends on its
/// own background queue (a failed send is retried later or dropped).
enum Analytics {
    /// The custom events, lowercase snake_case.
    enum Event: String {
        case appLaunched = "app_launched"
        case washStepCompleted = "wash_step_completed"
        case washFinished = "wash_finished"
    }

    /// Screen names sent as `$screen` events.
    enum Screen: String, Equatable, Sendable {
        case play
        case steps
        case showcase
        case garage
        case about
        case feedback
    }

    /// AirTraffic's host for this app (`workers app-key` → `trafficHost`).
    /// The project key is the same public App Key AirFeedback uses.
    private static let host = "https://apps.air.build/traffic"

    @MainActor private static var started = false

    /// Called once from the App's `init()`.
    @MainActor
    static func start() {
        guard !started else { return }
        // Unit tests host the app; keep them off the network.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let key = FeedbackConfig.appKey
        guard !key.isEmpty, URL(string: host) != nil else { return }

        let config = PostHogConfig(projectToken: key, host: host)
        config.captureApplicationLifecycleEvents = true // Installed / Updated / Opened / Backgrounded
        config.captureScreenViews = false // SwiftUI: screens are named below
        config.sessionReplay = false
        config.surveys = false
        config.preloadFeatureFlags = false
        config.sendFeatureFlagEvent = false
        config.personProfiles = .never
        config.errorTrackingConfig.autoCapture = false // crashes go to AirFeedback
        PostHogSDK.shared.setup(config)
        started = true

        capture(.appLaunched)
    }

    @MainActor
    static func capture(_ event: Event, _ properties: [String: Any] = [:]) {
        guard started else { return }
        PostHogSDK.shared.capture(event.rawValue, properties: properties.isEmpty ? nil : properties)
    }

    @MainActor
    static func screen(_ screen: Screen) {
        guard started else { return }
        PostHogSDK.shared.screen(screen.rawValue)
    }

    // MARK: Event helpers

    /// `seconds` is how long this step took since the previous one finished
    /// (or since the wash started, for the first).
    @MainActor
    static func stepCompleted(_ step: WashStepID, index: Int, seconds: TimeInterval) {
        capture(.washStepCompleted, [
            "step": step.rawValue,
            "step_index": index,
            "duration_s": wholeSeconds(seconds),
        ])
    }

    @MainActor
    static func washFinished(seconds: TimeInterval, score: Int, scratchRisk: Int) {
        capture(.washFinished, [
            "duration_s": wholeSeconds(seconds),
            "score": score,
            "scratch_risk": scratchRisk,
        ])
    }

    private static func wholeSeconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite else { return 0 }
        return Int(min(max(0, seconds.rounded()), 86_400))
    }
}
