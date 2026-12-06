import AVFoundation
import Foundation
import Speech

/// 语音输入：系统本地识别，识别到的文字交给输入框。
@MainActor
final class VoiceInput: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var partial = ""
    @Published private(set) var error: String?

    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()

    func toggle(_ locale: String = "zh-CN", onText: @escaping (String) -> Void) {
        if recording {
            finish(onText: onText)
        } else {
            Task { await start(locale, onText: onText) }
        }
    }

    private func start(_ locale: String, onText: @escaping (String) -> Void) async {
        error = nil
        guard await authorised() else {
            error = "没有语音识别权限。到「设置 → CC Desk」里打开麦克风和语音识别。"
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            error = "这台设备暂时用不了语音识别。"
            return
        }
        self.recognizer = recognizer

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            self.error = "麦克风打不开：\(error.localizedDescription)"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            self.error = "录音启动失败：\(error.localizedDescription)"
            return
        }
        recording = true
        partial = ""

        task = recognizer.recognitionTask(with: request) { [weak self] result, failure in
            Task { @MainActor in
                guard let self else { return }
                if let result {
                    self.partial = result.bestTranscription.formattedString
                    if result.isFinal {
                        onText(self.partial)
                        self.stopEngine()
                    }
                }
                if let failure, self.recording {
                    self.error = failure.localizedDescription
                    self.stopEngine()
                }
            }
        }
    }

    private func finish(onText: @escaping (String) -> Void) {
        if !partial.isEmpty { onText(partial) }
        stopEngine()
    }

    func stop() { stopEngine() }

    private func stopEngine() {
        guard recording else { return }
        recording = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func authorised() async -> Bool {
        let speech: Bool = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speech else { return false }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

/// 让回复出声（设置里默认关）。
@MainActor
final class Speaker {
    private let synthesiser = AVSpeechSynthesizer()

    var speaking: Bool { synthesiser.isSpeaking }

    func speak(_ text: String, stop: Bool = false) {
        if stop {
            synthesiser.stopSpeaking(at: .immediate)
            return
        }
        guard !text.isEmpty else { return }
        if synthesiser.isSpeaking { synthesiser.stopSpeaking(at: .immediate) }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio,
                                                        options: [.duckOthers, .mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: String(text.prefix(4000)))
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        synthesiser.speak(utterance)
    }
}
