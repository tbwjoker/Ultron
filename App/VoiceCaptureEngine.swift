import Foundation
import Combine
import CoreGraphics
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(Speech)
import Speech
#endif
#if os(macOS)
import Security
#endif

// MARK: - On-Device Voice Capture Engine

/// 原生端侧语音速记引擎。
/// 严格坚持端侧语音转文字，绝不将音频流发送至任何外部云端服务。
@MainActor
final class VoiceCaptureEngine: ObservableObject {
    enum CaptureState: Equatable, Sendable {
        case idle
        case requesting
        case listening
        case error(String)
    }

    @Published private(set) var state: CaptureState = .idle
    @Published private(set) var transcript: String = ""
    @Published private(set) var audioLevel: CGFloat = 0 // 0...1 驱动波形动效
    @Published private(set) var elapsedSeconds: Int = 0

    let inMemory: Bool

    private var captureGeneration: UInt64 = 0
    private var timerTask: Task<Void, Never>?
    private let pipeline = VoiceAudioPipeline()

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
    }

    deinit {
        pipeline.teardown(cancelRecognition: true)
    }

    var isListening: Bool {
        state == .listening
    }

    var isAvailable: Bool {
        if inMemory {
            return true
        }
        #if os(macOS)
        guard Self.macSandboxPermitsAudioInput() else {
            return false
        }
        #endif
        #if canImport(Speech) && canImport(AVFoundation)
        guard let recognizer = Self.makeRecognizer(localeIdentifier: "zh-CN") else {
            return false
        }
        return recognizer.isAvailable || recognizer.supportsOnDeviceRecognition
        #else
        return false
        #endif
    }

    var supportsOnDeviceRecognition: Bool {
        if inMemory {
            return true
        }
        #if os(macOS)
        guard Self.macSandboxPermitsAudioInput() else {
            return false
        }
        #endif
        #if canImport(Speech) && canImport(AVFoundation)
        return Self.makeRecognizer(localeIdentifier: "zh-CN")?.supportsOnDeviceRecognition ?? false
        #else
        return false
        #endif
    }

    var formattedElapsed: String {
        let clamped = max(0, elapsedSeconds)
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    /// 供「端侧数据与能力中心」只读展示的诚实状态摘要（不触发系统权限弹窗）。
    var statusSummary: String {
        if inMemory {
            return "纯端侧中文听写就绪"
        }
        #if os(macOS)
        if !Self.macSandboxPermitsAudioInput() {
            return "Mac 沙盒未开启麦克风 · 建议使用 iPhone 端侧速记"
        }
        #endif
        #if canImport(AVFoundation) && canImport(Speech)
        if AVAudioApplication.shared.recordPermission == .denied {
            return "麦克风权限已关闭"
        }
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        if speechStatus == .denied || speechStatus == .restricted {
            return "系统语音识别权限已关闭"
        }
        if supportsOnDeviceRecognition {
            if AVAudioApplication.shared.recordPermission == .granted && speechStatus == .authorized {
                return "纯端侧中文听写已就绪"
            }
            return "支持纯端侧听写 · 首次录音时授权"
        }
        return isAvailable ? "待下载中文离线听写模型" : "当前设备暂不可用"
        #else
        return "当前平台暂不可用"
        #endif
    }

    /// 开始端侧实时语音听写。
    func start(localeIdentifier: String = "zh-CN") async {
        guard state != .listening && state != .requesting else { return }

        captureGeneration &+= 1
        let generation = captureGeneration

        cancelTimer()
        transcript = ""
        audioLevel = 0
        elapsedSeconds = 0

        if inMemory {
            state = .listening
            startElapsedTimer(generation: generation)
            return
        }

        #if os(macOS)
        guard Self.macSandboxPermitsAudioInput() else {
            state = .error("Mac 端当前未开通沙盒麦克风权限，请在 iPhone 上使用端侧语音速记，或在输入框直接使用系统听写。")
            return
        }
        #endif

        #if canImport(AVFoundation) && canImport(Speech)
        state = .requesting

        let micGranted = await Self.requestMicrophonePermission()
        guard captureGeneration == generation else { return }
        guard micGranted else {
            state = .error("未获得麦克风权限，请在系统「设置 → 隐私与安全性 → 麦克风」中允许 Ultron 访问。")
            return
        }

        let speechStatus = await Self.requestSpeechPermission()
        guard captureGeneration == generation else { return }
        switch speechStatus {
        case .authorized:
            break
        case .denied:
            state = .error("未获得语音识别权限，请在系统「设置 → 隐私与安全性 → 语音识别」中允许 Ultron 使用。")
            return
        case .restricted:
            state = .error("当前设备受限，无法启用系统端侧语音识别。")
            return
        case .notDetermined:
            state = .error("语音识别权限尚未确认，请稍后再试。")
            return
        @unknown default:
            state = .error("当前设备暂无法启用语音识别。")
            return
        }

        guard let recognizer = Self.makeRecognizer(localeIdentifier: localeIdentifier) else {
            state = .error("当前系统暂不支持该语言的端侧语音识别。")
            return
        }
        guard recognizer.isAvailable else {
            state = .error("系统端侧语音识别暂时不可用，请稍后再试。")
            return
        }
        // 严守隐私红线：仅在支持纯端侧识别时启动，绝不回落上传音频到外部云端
        guard recognizer.supportsOnDeviceRecognition else {
            state = .error("设备尚未就绪中文离线语音模型，为保护隐私 Ultron 不会上传音频到云端。请在系统「设置 → 通用 → 键盘 → 启用听写」中开启中文离线听写后重试。")
            return
        }

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true)
        } catch {
            state = .error("无法启动音频录制会话，请确认没有其他通话或录音占用麦克风。")
            return
        }
        #endif

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true

        do {
            try pipeline.start(
                recognizer: recognizer,
                request: request,
                onLevel: { [weak self] rawLevel in
                    Task { @MainActor [weak self] in
                        guard let self, self.captureGeneration == generation, self.state == .listening else { return }
                        let clamped = max(0, min(1, CGFloat(rawLevel)))
                        let alpha: CGFloat = clamped > self.audioLevel ? 0.55 : 0.30
                        self.audioLevel = self.audioLevel + (clamped - self.audioLevel) * alpha
                    }
                },
                onRecognition: { [weak self] text, isFinal, errorDescription in
                    Task { @MainActor [weak self] in
                        guard let self, self.captureGeneration == generation else { return }
                        if let text {
                            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty {
                                self.transcript = cleaned
                            }
                        }
                        if isFinal {
                            _ = self.stop()
                        } else if let errorDescription {
                            // 若已有有效转写且遇静默结束，温和收尾保留文本
                            if !self.transcript.isEmpty {
                                _ = self.stop()
                            } else {
                                self.captureGeneration &+= 1
                                self.cancelTimer()
                                self.teardownSession(cancelRecognition: true)
                                self.audioLevel = 0
                                self.elapsedSeconds = 0
                                self.state = .error(errorDescription)
                            }
                        }
                    }
                }
            )
        } catch {
            teardownSession(cancelRecognition: true)
            let message = (error as? VoicePipelineError)?.localizedDescription
                ?? "无法启动麦克风采集，请确认当前设备具备可用音频输入。"
            state = .error(message)
            return
        }

        guard captureGeneration == generation else {
            teardownSession(cancelRecognition: true)
            return
        }

        state = .listening
        startElapsedTimer(generation: generation)
        #else
        state = .error("当前平台暂不支持端侧语音速记。")
        #endif
    }

    /// 干净结束语音听写并反激活音频会话，返回最终转写文本。
    @discardableResult
    func stop() -> String {
        let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        captureGeneration &+= 1
        cancelTimer()
        if !inMemory {
            teardownSession(cancelRecognition: true)
        }
        transcript = finalText
        audioLevel = 0
        state = .idle
        return finalText
    }

    /// 取消当前听写并清空文本与状态。
    func cancel() {
        captureGeneration &+= 1
        cancelTimer()
        if !inMemory {
            teardownSession(cancelRecognition: true)
        }
        transcript = ""
        audioLevel = 0
        elapsedSeconds = 0
        state = .idle
    }

    /// 仅预览态（`inMemory == true`）生效的确定性状态注入。
    func seedPreview(
        listening: Bool,
        transcript: String,
        audioLevel: CGFloat = 0.58,
        elapsedSeconds: Int = 14
    ) {
        guard inMemory else { return }
        captureGeneration &+= 1
        cancelTimer()
        self.transcript = transcript
        self.audioLevel = max(0, min(1, audioLevel))
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.state = listening ? .listening : .idle
    }

    // MARK: - Private Helpers

    private func startElapsedTimer(generation: UInt64) {
        cancelTimer()
        let startedAt = Date()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                guard self.captureGeneration == generation, self.state == .listening else { return }
                self.elapsedSeconds = max(0, Int(Date().timeIntervalSince(startedAt)))
            }
        }
    }

    private func cancelTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    private func teardownSession(cancelRecognition: Bool) {
        pipeline.teardown(cancelRecognition: cancelRecognition)
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    #if canImport(Speech)
    private static func makeRecognizer(localeIdentifier: String) -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) ?? SFSpeechRecognizer()
    }

    private static func requestSpeechPermission() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }
    #endif

    #if canImport(AVFoundation)
    private static func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }
    #endif

    #if os(macOS)
    private static func macSandboxPermitsAudioInput() -> Bool {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else {
            return true
        }
        var dynamicCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &dynamicCode) == errSecSuccess, let dynamicCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(dynamicCode, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else {
            return false
        }
        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInfo
        ) == errSecSuccess,
              let infoDict = signingInfo as? [String: Any],
              let entitlements = infoDict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else {
            return false
        }
        return (entitlements["com.apple.security.device.audio-input"] as? Bool) == true
    }
    #endif
}

// MARK: - Non-Isolated Audio & Speech Pipeline

private enum VoicePipelineError: LocalizedError {
    case invalidInputFormat

    var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "未检测到可用的麦克风音频输入格式，请检查系统音频输入设置。"
        }
    }
}

/// 隔离在 MainActor 之外的音频采集与 Speech 任务管线，避免 AVAudioEngine 实时音频线程触发并发断言。
private final class VoiceAudioPipeline: @unchecked Sendable {
    private let lock = NSLock()
    #if canImport(AVFoundation)
    private var audioEngine: AVAudioEngine?
    private var isTapInstalled = false
    #endif
    #if canImport(Speech)
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    #endif

    #if canImport(AVFoundation) && canImport(Speech)
    func start(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onLevel: @escaping @Sendable (Float) -> Void,
        onRecognition: @escaping @Sendable (String?, Bool, String?) -> Void
    ) throws {
        teardown(cancelRecognition: true)

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw VoicePipelineError.invalidInputFormat
        }

        let throttleState = LevelThrottleBox()
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            request.append(buffer)
            if let level = Self.computeNormalizedRMS(from: buffer), throttleState.shouldEmit() {
                onLevel(level)
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            throw error
        }

        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                onRecognition(result.bestTranscription.formattedString, result.isFinal, nil)
                return
            }
            if let error {
                let nsError = error as NSError
                // 静默未检测到语音或主动停止时的常见系统代码，交由上层温和收尾
                let friendly: String
                if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 1110 || nsError.code == 203) {
                    friendly = "未听到清晰人声，请靠近麦克风后再试。"
                } else {
                    friendly = "语音听写中断，请轻点麦克风重试。"
                }
                onRecognition(nil, false, friendly)
            }
        }

        lock.lock()
        audioEngine = engine
        isTapInstalled = true
        recognitionRequest = request
        recognitionTask = task
        lock.unlock()
    }
    #endif

    func teardown(cancelRecognition: Bool) {
        lock.lock()
        #if canImport(AVFoundation)
        let engine = audioEngine
        let hadTap = isTapInstalled
        audioEngine = nil
        isTapInstalled = false
        #endif
        #if canImport(Speech)
        let request = recognitionRequest
        let task = recognitionTask
        recognitionRequest = nil
        recognitionTask = nil
        #endif
        lock.unlock()

        #if canImport(AVFoundation)
        if let engine {
            if engine.isRunning {
                engine.stop()
            }
            if hadTap {
                engine.inputNode.removeTap(onBus: 0)
            }
            engine.reset()
        }
        #endif

        #if canImport(Speech)
        request?.endAudio()
        if cancelRecognition {
            task?.cancel()
        } else {
            task?.finish()
        }
        #endif
    }

    #if canImport(AVFoundation)
    private static func computeNormalizedRMS(from buffer: AVAudioPCMBuffer) -> Float? {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0, let channelData = buffer.floatChannelData else { return nil }
        let samples = channelData[0]
        var sumSquares: Float = 0
        for idx in 0..<frameLength {
            let sample = samples[idx]
            sumSquares += sample * sample
        }
        let rms = sqrt(sumSquares / Float(frameLength))
        let decibels = 20 * log10(max(rms, 1e-6))
        // 将典型人声范围 -50dB ... -8dB 映射至 0 ... 1
        let linear = max(0, min(1, (decibels + 50) / 42))
        return pow(linear, 0.85)
    }
    #endif
}

private final class LevelThrottleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lastEmitTime: CFAbsoluteTime = 0
    private let minInterval: CFAbsoluteTime = 0.04 // ~25fps 驱动柔和波形

    func shouldEmit() -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastEmitTime >= minInterval {
            lastEmitTime = now
            return true
        }
        return false
    }
}
