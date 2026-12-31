import Foundation

/// Supertone의 Supertonic 3으로 글을 사람 같은 목소리로 읽는다. 인터넷을 쓰지 않는다.
///
/// 순서: 글의 길이를 어림하고 → 그 길이만큼의 잡음에서 시작해 → 여러 번 다듬어 말소리의 밑그림을 만들고 → 소리로 바꾼다.
/// https://huggingface.co/Supertone/supertonic-3
public actor NaturalVoice {
    public static let languages: Set<String> = [
        "en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu", "id", "it", "lt", "lv",
        "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi",
    ]
    /// 다듬는 횟수. 많을수록 자연스럽고 느리다.
    private static let steps = 8

    private struct Settings: Decodable {
        struct Audio: Decodable { let sample_rate: Int; let base_chunk_size: Int }
        struct Latent: Decodable { let latent_dim: Int; let chunk_compress_factor: Int }
        let ae: Audio
        let ttl: Latent
    }

    private struct Style: Decodable {
        struct Part: Decodable {
            let data: [[[Float]]]
            let dims: [Int]
            var tensor: Tensor { Tensor(data.joined().joined().map { $0 }, dims) }
        }
        let style_ttl: Part
        let style_dp: Part
    }

    public nonisolated let sampleRate: Double
    private let folder: URL
    private let settings: Settings
    private let letters: [Int64]
    private let duration, text, denoiser, vocoder: Model
    private var styles: [String: Style] = [:]

    public init(folder: URL) throws {
        func json<T: Decodable>(_ path: String) throws -> T {
            try JSONDecoder().decode(T.self, from: Data(contentsOf: folder.appending(path: path)))
        }
        // 다른 앱이 버벅이지 않도록 코어를 다 쓰지 않는다.
        let threads = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))
        func model(_ name: String) throws -> Model { try Model(folder.appending(path: "onnx/\(name).onnx"), threads: threads) }
        self.folder = folder
        settings = try json("onnx/tts.json")
        letters = try json("onnx/unicode_indexer.json")
        sampleRate = Double(settings.ae.sample_rate)
        (duration, text) = (try model("duration_predictor"), try model("text_encoder"))
        (denoiser, vocoder) = (try model("vector_estimator"), try model("vocoder"))
    }

    public func speak(_ sentence: String, language: String, voice: String, speed: Float = 1.05) throws -> [Float] {
        let style = try style(voice)
        let scalars = VoiceText.prepared(sentence, language: language).unicodeScalars
        let ids = scalars.map { Int($0.value) < letters.count ? letters[Int($0.value)] : -1 }
        let textIDs = Tensor(ids, [1, ids.count])
        let textMask = Tensor([Float](repeating: 1, count: ids.count), [1, 1, ids.count])

        let predicted = try duration.run(
            [("text_ids", textIDs), ("style_dp", style.style_dp.tensor), ("text_mask", textMask)], output: "duration"
        ).floats.first ?? 0
        let seconds = predicted / speed
        guard seconds.isFinite, seconds > 0, seconds < 60 else { throw VoiceError(description: "길이를 어림하지 못했습니다: \(seconds)") }

        let meaning = try text.run(
            [("text_ids", textIDs), ("style_ttl", style.style_ttl.tensor), ("text_mask", textMask)], output: "text_emb"
        )
        let sampleCount = Int(seconds * Float(sampleRate))
        let chunk = settings.ae.base_chunk_size * settings.ttl.chunk_compress_factor
        let length = (sampleCount + chunk - 1) / chunk
        let channels = settings.ttl.latent_dim * settings.ttl.chunk_compress_factor
        var latent = Tensor((0..<channels * length).map { _ in Self.noise() }, [1, channels, length])
        let latentMask = Tensor([Float](repeating: 1, count: length), [1, 1, length])
        for step in 0..<Self.steps {
            try Task.checkCancellation()
            latent = try denoiser.run([
                ("noisy_latent", latent), ("text_emb", meaning), ("style_ttl", style.style_ttl.tensor),
                ("latent_mask", latentMask), ("text_mask", textMask),
                ("current_step", Tensor([Float(step)], [1])), ("total_step", Tensor([Float(Self.steps)], [1])),
            ], output: "denoised_latent")
        }
        let wave = try vocoder.run([("latent", latent)], output: "wav_tts").floats
        guard wave.count >= sampleCount, wave.allSatisfy(\.isFinite) else { throw VoiceError(description: "소리를 만들지 못했습니다") }
        return Array(wave.prefix(sampleCount))
    }

    private func style(_ voice: String) throws -> Style {
        if let style = styles[voice] { return style }
        let style = try JSONDecoder().decode(Style.self, from: Data(contentsOf: folder.appending(path: "voice_styles/\(voice).json")))
        styles[voice] = style
        return style
    }

    /// 평균 0, 표준편차 1인 난수.
    private static func noise() -> Float {
        let (a, b) = (Float.random(in: Float.leastNormalMagnitude..<1), Float.random(in: 0..<1))
        return (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
    }
}
