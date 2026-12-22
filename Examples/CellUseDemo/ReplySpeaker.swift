import AVFoundation

// Reads replies aloud with a voice installed on this iPhone. Nothing is sent
// anywhere. The microphone feed is replaced with silence while speaking, so
// Skydive never hears its own answers as new requests.
@MainActor final class ReplySpeaker: NSObject, AVSpeechSynthesizerDelegate {
    static let preference = "replies.speak"
    static var enabled: Bool { UserDefaults.standard.object(forKey:preference) as? Bool ?? true }

    var hold: ((Bool) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    private var pending: [ObjectIdentifier:AVSpeechUtterance] = [:]
    private var release: Task<Void,Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    private static func voice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "pt-BR" }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language:"pt-BR")
    }

    func speak(_ text: String) {
        // The microphone recovery route is record only and cannot play sound.
        guard Self.enabled, AVAudioSession.sharedInstance().category == .playAndRecord else { return }
        let spoken = String(text.prefix(400))
        let utterance = AVSpeechUtterance(string:spoken)
        utterance.voice = Self.voice()
        pending[ObjectIdentifier(utterance)] = utterance
        hold?(true)
        synthesizer.speak(utterance)
        // Never leave the microphone silenced if iOS drops the callbacks.
        let waiting = pending.values.reduce(0) { $0 + $1.speechString.count }
        releaseHold(after:.seconds(8 + waiting / 8))
    }

    func stop() {
        pending.removeAll()
        release?.cancel()
        release = nil
        synthesizer.stopSpeaking(at:.immediate)
        hold?(false)
    }

    private func releaseHold(after delay: Duration) {
        release?.cancel()
        release = Task { [weak self] in
            do { try await Task.sleep(for:delay) } catch { return }
            self?.stop()
        }
    }

    private func ended(_ id: ObjectIdentifier) {
        guard pending.removeValue(forKey:id) != nil, pending.isEmpty else { return }
        // Let the speaker's tail fade before listening again.
        releaseHold(after:.milliseconds(400))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.ended(id) }
    }
}
