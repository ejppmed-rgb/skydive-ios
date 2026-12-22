import AVFoundation

// Reads replies aloud like a phone call. Audio is mixed into the call's own
// output so iOS can cancel its echo and the user can talk over it. The voice is
// one installed on this iPhone or, if configured, a server the user runs.
@MainActor final class ReplySpeaker {
    static let preference = "replies.speak"
    static let voicePreference = "replies.voice"
    static let serverPreference = "replies.server"
    static let serverKeyPreference = "replies.serverKey"
    static var enabled: Bool { UserDefaults.standard.object(forKey:preference) as? Bool ?? true }

    weak var output: SkydiveAudio?
    private let synthesizer = AVSpeechSynthesizer()
    private var queue: [String] = []
    private var worker: Task<Void,Never>?
    private var serverFailedAt = -Double.infinity

    static func voices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "pt-BR" }.sorted {
            if $0.quality != $1.quality { return $0.quality.rawValue > $1.quality.rawValue }
            return ($0.gender == .male ? 0 : 1, $0.name) < ($1.gender == .male ? 0 : 1, $1.name)
        }
    }

    // A natural male voice first, then any natural voice, then a male one.
    private static func voice() -> AVSpeechSynthesisVoice? {
        let all = voices()
        if let id = UserDefaults.standard.string(forKey:voicePreference), !id.isEmpty,
           let chosen = all.first(where:{ $0.identifier == id }) { return chosen }
        return all.first { $0.quality != .default && $0.gender == .male }
            ?? all.first { $0.quality != .default }
            ?? all.first { $0.gender == .male }
            ?? all.first ?? AVSpeechSynthesisVoice(language:"pt-BR")
    }

    // Short pieces start sooner and stop sooner.
    nonisolated static func pieces(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text.prefix(3000) {
            let newline = character.isNewline
            current.append(newline ? " " : character)
            // Only at a space, so "1.500" and "10.30" stay whole.
            let sentence = character == " " && current.count >= 25 && ".!?…".contains(current.dropLast().last ?? " ")
            if newline || sentence || (current.count >= 220 && character == " ") {
                let clean = current.trimmingCharacters(in:.whitespaces)
                if !clean.isEmpty { result.append(clean) }
                current = ""
            }
        }
        let clean = current.trimmingCharacters(in:.whitespaces)
        if !clean.isEmpty { result.append(clean) }
        return result
    }

    func speak(_ text: String) {
        // The microphone recovery route is record only and cannot play sound.
        guard Self.enabled, let output, AVAudioSession.sharedInstance().category == .playAndRecord else { return }
        if output.interrupted { stop() }
        queue += Self.pieces(text)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.drain(output)
            if !Task.isCancelled { self?.worker = nil }
        }
    }

    // True until the last sample has left the speaker.
    var busy: Bool { worker != nil || !queue.isEmpty || (output?.speaking ?? false) }

    func stop() {
        worker?.cancel()
        worker = nil
        queue.removeAll()
        synthesizer.stopSpeaking(at:.immediate)
        output?.clearSpeech()
    }

    private func drain(_ output: SkydiveAudio) async {
        while !Task.isCancelled && !output.interrupted && !queue.isEmpty {
            let text = queue.removeFirst()
            var spoken = false
            if ProcessInfo.processInfo.systemUptime - serverFailedAt > 60, let request = Self.request(text) {
                do {
                    let samples = try await Self.fetch(request)
                    guard !Task.isCancelled else { return }
                    spoken = await write(samples,output)
                } catch {
                    guard !Task.isCancelled else { return }
                    serverFailedAt = ProcessInfo.processInfo.systemUptime
                }
            }
            if !spoken && !output.interrupted {
                for await samples in local(text) {
                    guard !Task.isCancelled else { return }
                    guard await write(samples,output) else { break }
                }
            }
        }
        guard !Task.isCancelled else { return }
        if output.interrupted { queue.removeAll(); synthesizer.stopSpeaking(at:.immediate); output.clearSpeech() }
    }

    // False when the user started talking.
    private func write(_ samples: [Int16], _ output: SkydiveAudio) async -> Bool {
        var offset = 0
        while offset < samples.count {
            guard !Task.isCancelled, !output.interrupted else { return false }
            let start = offset
            offset += samples.withUnsafeBufferPointer { buffer in
                Int(output.writeSpeech(buffer.baseAddress! + start,count:UInt(samples.count - start)))
            }
            if offset < samples.count { try? await Task.sleep(for:.milliseconds(100)) }
        }
        return true
    }

    private func local(_ text: String) -> AsyncStream<[Int16]> {
        let utterance = AVSpeechUtterance(string:text)
        utterance.voice = Self.voice()
        // A calm, slightly deeper butler. Strong shifts sound artificial.
        utterance.pitchMultiplier = utterance.voice?.gender == .male ? 0.92 : 0.96
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        let (stream,sink) = AsyncStream<[Int16]>.makeStream()
        synthesizer.write(utterance,toBufferCallback:Self.receiver(sink))
        // Never leave the queue waiting if iOS drops the final callback.
        let limit = 6 + text.count / 10
        let watchdog = Task { try? await Task.sleep(for:.seconds(limit)); sink.finish() }
        sink.onTermination = { _ in watchdog.cancel() }
        return stream
    }

    private nonisolated static func receiver(_ sink: AsyncStream<[Int16]>.Continuation) -> @Sendable (AVAudioBuffer) -> Void {
        { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { sink.finish(); return }
            let count = Int(pcm.frameLength), step = pcm.stride
            var mono = [Float](repeating:0,count:count)
            if let data = pcm.floatChannelData?[0] { for i in 0..<count { mono[i] = data[i*step] } }
            else if let data = pcm.int16ChannelData?[0] { for i in 0..<count { mono[i] = Float(data[i*step])/32768 } }
            else if let data = pcm.int32ChannelData?[0] { for i in 0..<count { mono[i] = Float(data[i*step])/2147483648 } }
            sink.yield(resample(mono,from:pcm.format.sampleRate))
        }
    }

    nonisolated static func resample(_ input: [Float], from rate: Double) -> [Int16] {
        guard !input.isEmpty, rate > 0 else { return [] }
        let count = Int(Double(input.count)*48000/rate), step = rate/48000
        return (0..<count).map { i in
            let position = Double(i)*step, index = min(Int(position),input.count-1)
            let next = min(index+1,input.count-1), part = Float(position-Double(index))
            let value = input[index] + (input[next]-input[index])*part
            return Int16(max(-1,min(1,value))*32767)
        }
    }

    // OpenAI-compatible speech endpoint returning 24 kHz mono 16-bit PCM.
    private static func request(_ text: String) -> URLRequest? {
        let settings = UserDefaults.standard
        guard let raw = settings.string(forKey:serverPreference)?.trimmingCharacters(in:.whitespaces), !raw.isEmpty,
              let base = URL(string:raw), base.scheme == "https" || base.scheme == "http" else { return nil }
        var request = URLRequest(url:base.appending(path:"v1/audio/speech"),timeoutInterval:6)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if let key = settings.string(forKey:serverKeyPreference), !key.isEmpty {
            request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject:["model":"tts-1","voice":"jarvis","input":text,"response_format":"pcm"])
        return request
    }

    private nonisolated static func fetch(_ request: URLRequest) async throws -> [Int16] {
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count > 480 else { throw URLError(.badServerResponse) }
        let bytes = [UInt8](data)
        let input = (0..<bytes.count/2).map { Float(Int16(bitPattern:UInt16(bytes[$0*2]) | UInt16(bytes[$0*2+1]) << 8))/32768 }
        return resample(input,from:24000)
    }
}
