import AVFoundation
import AssistantChat
import Speech

/// 말을 듣고 글로 바꾼다.
@MainActor
protocol Hearing: AnyObject {
    var level: Float { get }
    /// 듣기 시작한다. 들은 말이 바뀔 때마다 지금까지의 전체 글을 알린다.
    func start(language: Locale, onText: @escaping @MainActor (String) -> Void) async throws
    /// 그만 듣고 마지막 글을 돌려준다.
    func finish() async -> String
    func cancel()
}

enum HearingError: Error {
    case justAllowed, noMicrophonePermission, noSpeechPermission, languageUnavailable, dictationOff, noMicrophone

    var message: String {
        switch self {
        case .justAllowed: "준비됐습니다. \(HotKey.title)를 누른 채로 다시 말해 보세요."
        case .noMicrophonePermission: "마이크를 쓸 수 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 오브를 켜 주세요."
        case .noSpeechPermission: "말을 알아들을 수 없습니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 오브를 켜 주세요."
        case .languageUnavailable: "지금은 이 언어의 음성 인식을 쓸 수 없습니다. 인터넷 연결이나 설정의 언어를 확인해 주세요."
        case .dictationOff: "음성 인식이 꺼져 있습니다. 시스템 설정 > 키보드에서 받아쓰기를 켜 주세요."
        case .noMicrophone: "마이크를 찾지 못했습니다."
        }
    }
}

/// Mac의 마이크와 Apple 음성 인식.
@MainActor
final class Listener: Hearing {
    private let meter = LevelMeter()
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var transcript = Transcript()
    private var isDone = false

    var level: Float { meter.level }

    func start(language: Locale, onText: @escaping @MainActor (String) -> Void) async throws {
        try await Self.checkPermissions()
        try Task.checkCancellation()
        guard let recognizer = SFSpeechRecognizer(locale: language), recognizer.isAvailable else {
            throw HearingError.languageUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // 할 수 있으면 소리를 Mac 밖으로 보내지 않는다. 안 되는 언어는 Apple 서버에서 알아듣는다.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw HearingError.noMicrophone }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(request, meter))
        do { try engine.start() } catch { throw HearingError.noMicrophone }

        (self.engine, self.request, transcript, isDone) = (engine, request, Transcript(), false)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // 결과는 recognizer.queue로 오고, 바꾸지 않으면 메인 큐다.
            MainActor.assumeIsolated {
                guard let self, self.request === request else { return }
                if let result {
                    self.transcript.update(result.bestTranscription.formattedString)
                    onText(self.transcript.text)
                }
                if error != nil || result?.isFinal == true { self.isDone = true }
            }
        }
    }

    func finish() async -> String {
        guard let request else { return "" }
        stopMicrophone()
        request.endAudio()
        // 마지막 말이 정리될 때까지 잠깐 기다린다. 늦으면 그때까지 들은 말을 쓴다.
        for _ in 0..<30 where !isDone { try? await Task.sleep(for: .milliseconds(50)) }
        guard self.request === request else { return "" }
        let text = transcript.text
        cancel()
        return text
    }

    func cancel() {
        stopMicrophone()
        task?.cancel()
        (task, request) = (nil, nil)
    }

    private func stopMicrophone() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        meter.reset()
    }

    /// 소리 스레드에서 불리므로 메인 액터에 묶이지 않게 따로 만든다.
    private nonisolated static func tap(_ request: SFSpeechAudioBufferRecognitionRequest, _ meter: LevelMeter) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            meter.measure(buffer)
        }
    }

    private nonisolated static func checkPermissions() async throws {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        let speech = SFSpeechRecognizer.authorizationStatus()
        if microphone == .denied || microphone == .restricted { throw HearingError.noMicrophonePermission }
        if speech == .denied || speech == .restricted { throw HearingError.noSpeechPermission }
        if microphone == .authorized && speech == .authorized { return }

        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw HearingError.noMicrophonePermission }
        let answer = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0) } }
        guard answer == .authorized else { throw HearingError.noSpeechPermission }
        // 허락하는 동안 누르고 있던 단축키를 놓았을 테니 처음부터 다시 말하게 한다.
        throw HearingError.justAllowed
    }
}
