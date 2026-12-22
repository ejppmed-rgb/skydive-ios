import AppIntents
import Foundation
import Observation

// Handoff survives a cold launch in memory only. Never start sharing later
// from an old shortcut request or resume an explicitly paused session.
@MainActor @Observable final class SkydiveLaunch {
    static let shared = SkydiveLaunch()
    private(set) var pending: Date?

    // True only for the request that asked for it.
    private(set) var watch = false

    func request(watch: Bool = false) { pending = Date(); self.watch = watch }
    func consume() -> Bool {
        guard let pending else { return false }
        self.pending = nil
        return (0...10).contains(-pending.timeIntervalSinceNow)
    }
}

struct StartSkydiveIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Skydive"
    static let description = IntentDescription("Open Skydive and start sharing your screen and microphone with OpenAI using your sharing preferences.")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        SkydiveLaunch.shared.request()
        return .result()
    }
}

struct StartWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Skydive watch"
    static let description = IntentDescription("Open Skydive, start sharing your screen and microphone with OpenAI, and read new notifications aloud.")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        SkydiveLaunch.shared.request(watch:true)
        return .result()
    }
}

struct SkydiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSkydiveIntent(), phrases: [
            "Start \(.applicationName)",
            "Start a session in \(.applicationName)"
        ], shortTitle: "Start Skydive", systemImageName: "waveform")
        AppShortcut(intent: StartWatchIntent(), phrases: [
            "Start watch in \(.applicationName)"
        ], shortTitle: "Start Skydive watch", systemImageName: "bell.badge")
    }
}
