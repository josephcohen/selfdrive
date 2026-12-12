// "Give Feedback" as an App Shortcut (owner feedback on build 21: triple-tap the back of the phone
// to give feedback). Apps can't see back taps; iOS sends them to a shortcut. Settings →
// Accessibility → Touch → Back Tap → Triple Tap → "Give Feedback" (under MyApp) opens MyApp
// with a choice: record the screen, or write it.
import AppIntents
import Observation

/// Set by the shortcut; RootView shows the choice and clears it.
@MainActor
@Observable
final class FeedbackLaunch {
    static let shared = FeedbackLaunch()
    var requested = false
}

struct GiveFeedbackIntent: AppIntent {
    static let title: LocalizedStringResource = "Give Feedback"
    static let description = IntentDescription("Opens MyApp to record your screen or write feedback.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        FeedbackLaunch.shared.requested = true
        return .result()
    }
}

struct MyAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: GiveFeedbackIntent(),
                    phrases: ["Give \(.applicationName) feedback", "Send feedback in \(.applicationName)"],
                    shortTitle: "Give Feedback",
                    systemImageName: "bubble.left.and.text.bubble.right")
    }
}
