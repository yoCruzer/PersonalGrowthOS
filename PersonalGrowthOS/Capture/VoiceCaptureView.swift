import AVFoundation
import Speech
import SwiftUI
import UIKit

enum VoiceCaptureFailure: Error, Equatable {
    case unavailable, permissionDenied, audioUnavailable, noSpeech, interrupted

    var message: LocalizedStringKey {
        switch self {
        case .unavailable: "On-device speech recognition is unavailable for this language or device. You can continue typing."
        case .permissionDenied: "Allow microphone and speech recognition access in Settings to use voice input."
        case .audioUnavailable: "Voice input could not start. Try again or continue typing."
        case .noSpeech: "No speech was recognized. Try again or continue typing."
        case .interrupted: "Voice input was interrupted. Try again or continue typing."
        }
    }
}

@MainActor
protocol VoiceCaptureInput {
    func start(receive: @escaping (VoiceCaptureEvent) -> Void) async throws
    func stopListening()
    func cancel()
}

enum VoiceCaptureEvent {
    case transcript(String, isFinal: Bool)
    case interrupted
}

@MainActor
final class VoiceCaptureSession: ObservableObject {
    enum Phase: Equatable {
        case preparing, listening, finishing, review, accepted, failed(VoiceCaptureFailure), idle
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = ""

    private let input: any VoiceCaptureInput
    private var attempt: UUID?
    private var preparation: Task<Void, Never>?
    private var timeLimit: Task<Void, Never>?

    init(input: any VoiceCaptureInput) {
        self.input = input
    }

    func start() {
        switch phase {
        case .idle, .failed:
            break
        default:
            return
        }
        transcript = ""
        let attempt = UUID()
        self.attempt = attempt
        phase = .preparing
        preparation = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                try await input.start { [weak self] event in
                    self?.receive(event, from: attempt)
                }
                guard self.attempt == attempt else { return }
                phase = .listening
                // Bound microphone use even if no result or interruption arrives.
                timeLimit = Task { [weak self] in
                    guard (try? await Task.sleep(for: .seconds(55))) != nil else { return }
                    self?.interrupt()
                }
            } catch {
                guard self.attempt == attempt else { return }
                endAttempt()
                phase = .failed(error as? VoiceCaptureFailure ?? .audioUnavailable)
            }
        }
    }

    func finish() {
        switch phase {
        case .listening:
            phase = .finishing
            timeLimit?.cancel()
            timeLimit = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                self?.finishTranscript()
            }
            input.stopListening()
        case .review:
            finishTranscript()
        default:
            break
        }
    }

    func interrupt() {
        guard attempt != nil else { return }
        if phase == .finishing {
            finishTranscript()
        } else {
            endAttempt()
            phase = transcript.isEmpty ? .failed(.interrupted) : .review
        }
    }

    func sceneDidChange(to scenePhase: ScenePhase) {
        if scenePhase == .background
            || (scenePhase == .inactive && (phase == .listening || phase == .finishing)) {
            interrupt()
        }
    }

    func cancel() {
        endAttempt()
        transcript = ""
        phase = .idle
    }

    private func receive(_ event: VoiceCaptureEvent, from attempt: UUID) {
        guard self.attempt == attempt else { return }
        switch event {
        case let .transcript(text, isFinal):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { transcript = text }
            guard isFinal else { return }
            if phase == .finishing {
                finishTranscript()
            } else {
                endAttempt()
                phase = transcript.isEmpty ? .failed(.noSpeech) : .review
            }
        case .interrupted:
            interrupt()
        }
    }

    private func finishTranscript() {
        endAttempt()
        phase = transcript.isEmpty ? .failed(.noSpeech) : .accepted
    }

    private func endAttempt() {
        guard attempt != nil else { return }
        attempt = nil
        preparation?.cancel()
        preparation = nil
        timeLimit?.cancel()
        timeLimit = nil
        input.cancel()
    }
}

@MainActor
private final class OnDeviceSpeechInput: VoiceCaptureInput {
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var audioInput: SpeechAudioInput?
    private var recognition: SFSpeechRecognitionTask?
    private var engineConfigurationObserver: NSObjectProtocol?
    private var hasTap = false
    private var isAudioSessionActive = false

    func start(receive: @escaping (VoiceCaptureEvent) -> Void) async throws {
        let locale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw VoiceCaptureFailure.unavailable
        }

        let speechPermission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard speechPermission == .authorized, await AVAudioApplication.requestRecordPermission() else {
            throw VoiceCaptureFailure.permissionDenied
        }
        // System permission prompts may briefly take the app out of the foreground.
        if UIApplication.shared.applicationState != .active {
            let activation = NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification)
            if UIApplication.shared.applicationState != .active {
                for await _ in activation { break }
            }
        }
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else { throw VoiceCaptureFailure.interrupted }
        guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw VoiceCaptureFailure.unavailable
        }

        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement)
        try audioSession.setActive(true)
        isAudioSessionActive = true

        let engine = AVAudioEngine()
        self.engine = engine
        let microphone = engine.inputNode
        let format = microphone.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceCaptureFailure.audioUnavailable
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        let audioInput = SpeechAudioInput(request)
        self.audioInput = audioInput

        microphone.installTap(onBus: 0, bufferSize: 1024, format: format, block: audioInput.tap)
        hasTap = true
        engine.prepare()
        try engine.start()
        engineConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            // Audio hardware can stop the engine before Speech produces a terminal callback.
            DispatchQueue.main.async { receive(.interrupted) }
        }

        self.recognizer = recognizer
        recognition = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failed = error != nil && !isFinal
            DispatchQueue.main.async {
                if let text { receive(.transcript(text, isFinal: isFinal)) }
                if failed { receive(.interrupted) }
            }
        }
    }

    func stopListening() {
        if let engineConfigurationObserver {
            NotificationCenter.default.removeObserver(engineConfigurationObserver)
            self.engineConfigurationObserver = nil
        }
        if let engine, hasTap {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        hasTap = false
        engine = nil
        audioInput?.end()
        audioInput = nil
        if isAudioSessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            isAudioSessionActive = false
        }
    }

    func cancel() {
        stopListening()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
    }
}

// Serializes the audio-thread callback with finalization on the main thread.
private final class SpeechAudioInput {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    var tap: AVAudioNodeTapBlock {
        { [self] buffer, _ in
            guard lock.try() else { return }
            defer { lock.unlock() }
            request?.append(buffer)
        }
    }

    func end() {
        lock.lock()
        let request = self.request
        self.request = nil
        lock.unlock()
        request?.endAudio()
    }
}

struct VoiceCaptureView: View {
    let accept: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session: VoiceCaptureSession

    init(accept: @escaping (String) -> Void) {
        self.accept = accept
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-PGOSUITesting"), arguments.contains("-PGOSVoiceInputFixture") {
            _session = StateObject(wrappedValue: VoiceCaptureSession(
                input: FixtureVoiceInput(denied: arguments.contains("-PGOSVoiceInputDenied"))
            ))
            return
        }
        #endif
        _session = StateObject(wrappedValue: VoiceCaptureSession(input: OnDeviceSpeechInput()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    status
                    if scenePhase == .active, !session.transcript.isEmpty {
                        Text(verbatim: session.transcript)
                            .font(.body)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("voice-transcript")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Voice Input")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        session.cancel()
                        dismiss()
                    }
                    .accessibilityIdentifier("voice-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.finish() }
                        .disabled(session.phase != .listening && session.phase != .review)
                        .accessibilityIdentifier("voice-finish")
                }
            }
        }
        .task {
            if scenePhase == .background {
                dismiss()
            } else {
                session.start()
            }
        }
        .onDisappear { session.cancel() }
        .onChange(of: session.phase) { _, phase in
            if phase == .listening {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else if phase == .accepted {
                accept(session.transcript)
                session.cancel()
                dismiss()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            session.sceneDidChange(to: phase)
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue, session.phase == .listening {
                session.interrupt()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: RunLoop.main)) { _ in
            session.interrupt()
        }
    }

    @ViewBuilder
    private var status: some View {
        switch session.phase {
        case .preparing:
            ProgressView("Preparing voice input…")
        case .listening:
            Label("Listening…", systemImage: "mic.fill")
                .foregroundStyle(.tint)
                .accessibilityIdentifier("voice-listening")
        case .finishing:
            ProgressView("Finishing transcription…")
        case .review:
            Label("Listening stopped", systemImage: "mic.slash")
        case let .failed(failure):
            Text(failure.message)
                .accessibilityIdentifier("voice-unavailable")
            if failure == .permissionDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
            } else if failure != .unavailable {
                Button("Try Again") { session.start() }
            }
        case .accepted, .idle:
            EmptyView()
        }
    }
}

#if DEBUG
@MainActor
private final class FixtureVoiceInput: VoiceCaptureInput {
    let denied: Bool
    private var receive: ((VoiceCaptureEvent) -> Void)?

    init(denied: Bool) {
        self.denied = denied
    }

    func start(receive: @escaping (VoiceCaptureEvent) -> Void) async throws {
        if denied { throw VoiceCaptureFailure.permissionDenied }
        self.receive = receive
        DispatchQueue.main.async { receive(.transcript("A spoken", isFinal: false)) }
    }

    func stopListening() {
        receive?(.transcript("A spoken entry.", isFinal: true))
    }

    func cancel() {
        receive = nil
    }
}
#endif
