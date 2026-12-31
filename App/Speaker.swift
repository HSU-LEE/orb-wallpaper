import AVFoundation
import NaturalLanguage

/// 문장을 차례로 소리 내어 읽는다.
///
/// 읽어 주는 소리를 바로 스피커로 보내지 않고 직접 재생한다. 그래야 소리 크기를 재서 구체를 움직일 수 있다.
@MainActor
final class Speaker {
    /// 읽을 것이 모두 끝났을 때.
    var onFinish: () -> Void = {}
    /// 첫 소리가 재생되기 시작했을 때.
    var onFirstSound: () -> Void = {}

    private let meter = LevelMeter()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var waiting: [String] = []
    private var reading: Task<Void, Never>?
    private var voices: [String: AVSpeechSynthesisVoice] = [:]

    var level: Float { meter.level }
    var isSpeaking: Bool { reading != nil }

    private let library: VoiceLibrary
    private let preferences: Preferences

    init(library: VoiceLibrary, preferences: Preferences) {
        (self.library, self.preferences) = (library, preferences)
        engine.attach(player)
    }

    /// 곧 말하게 될 것 같을 때 불러 첫 소리를 앞당긴다.
    func warmUp() { if preferences.usesNaturalVoice { library.warmUp() } }

    func say(_ sentence: String) {
        waiting.append(sentence)
        guard reading == nil else { return }
        reading = Task {
            await readAll()
            guard !Task.isCancelled else { return }
            meter.reset()
            reading = nil
            onFinish()
        }
    }

    func stop() {
        reading?.cancel()
        reading = nil
        waiting = []
        player.stop()
        meter.reset()
    }

    private func readAll() async {
        var lastSound: Task<Void, Never>?
        var isFirst = true
        while !waiting.isEmpty {
            // 앞 문장이 재생되는 동안 다음 문장을 미리 만들어 문장 사이가 비지 않게 한다.
            let sentence = waiting.removeFirst()
            for await sound in await sounds(for: sentence) {
                // 목소리가 바뀌면 소리의 모양도 바뀐다. 앞의 것이 다 나온 뒤에 바꿔야 잘리지 않는다.
                if let format, format != sound.buffer.format { await lastSound?.value }
                guard !Task.isCancelled, prepare(sound.buffer.format) else { return }
                lastSound = Task { [player] in await player.scheduleBuffer(sound.buffer, completionCallbackType: .dataPlayedBack) }
                await Task.yield() // 넣은 순서대로 재생되게 한다
                if isFirst {
                    isFirst = false
                    onFirstSound()
                }
            }
            // 재생이 끝나기 전에 새 문장이 도착하면 이어서 읽는다.
            if waiting.isEmpty { await lastSound?.value }
            if Task.isCancelled { return }
        }
    }

    private func prepare(_ newFormat: AVAudioFormat) -> Bool {
        if format != newFormat {
            engine.connect(player, to: engine.mainMixerNode, format: newFormat)
            if format == nil {
                engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil, block: Self.tap(meter))
            }
            format = newFormat
        }
        // 이어폰을 꽂거나 빼면 엔진이 멈추므로 매번 확인한다.
        if !engine.isRunning {
            do { try engine.start() } catch {
                NSLog("소리를 낼 수 없습니다: \(error)")
                return false
            }
        }
        if !player.isPlaying { player.play() }
        return true
    }

    private nonisolated static func tap(_ meter: LevelMeter) -> AVAudioNodeTapBlock {
        { buffer, _ in meter.measure(buffer) }
    }

    private func sounds(for sentence: String) async -> AsyncStream<SpeechMaker.Sound> {
        let language = String((NLLanguageRecognizer.dominantLanguage(for: sentence)?.rawValue ?? Locale.preferredLanguages.first ?? "ko").prefix(2))
        if preferences.usesNaturalVoice, let buffer = await library.sound(for: sentence, language: language, voice: preferences.voice) {
            return AsyncStream { output in
                output.yield(SpeechMaker.Sound(buffer: buffer))
                output.finish()
            }
        }
        // 아직 내려받지 않았거나 모르는 언어면 Mac의 기본 목소리로 읽는다.
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.voice = voice(for: language)
        return SpeechMaker.sounds(for: utterance)
    }

    /// 그 언어의 목소리 가운데 설치된 가장 좋은 것.
    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let voice = voices[language] { return voice }
        let best = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .max { $0.quality.rawValue < $1.quality.rawValue }
        // 품질이 모두 기본이면 시스템이 그 언어의 대표로 정한 목소리가 낫다.
        let voice = best?.quality == .default ? AVSpeechSynthesisVoice(language: best!.language) ?? best : best
        voices[language] = voice
        return voice
    }
}

/// 문장 하나를 소리 조각들로 만든다.
private final class SpeechMaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    struct Sound: @unchecked Sendable { let buffer: AVAudioPCMBuffer }

    private let synthesizer = AVSpeechSynthesizer()
    private let output: AsyncStream<Sound>.Continuation

    static func sounds(for utterance: AVSpeechUtterance) -> AsyncStream<Sound> {
        AsyncStream { output in
            let maker = SpeechMaker(output)
            output.onTermination = { _ in maker.synthesizer.stopSpeaking(at: .immediate) }
            maker.synthesizer.write(utterance) { buffer in
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                    output.finish() // 빈 조각은 끝났다는 뜻이다
                    return
                }
                if let sound = playable(buffer) { output.yield(Sound(buffer: sound)) }
            }
        }
    }

    private init(_ output: AsyncStream<Sound>.Continuation) {
        self.output = output
        super.init()
        synthesizer.delegate = self
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { output.finish() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { output.finish() }

    /// 목소리에 따라 정수로 된 소리가 오는데, 재생 엔진은 실수로 된 소리만 받는다.
    private static func playable(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format.commonFormat == .pcmFormatFloat32 && !buffer.format.isInterleaved { return buffer }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: buffer.format.channelCount),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let converter = AVAudioConverter(from: buffer.format, to: format)
        else { return nil }
        do { try converter.convert(to: converted, from: buffer) } catch { return nil }
        return converted
    }
}
