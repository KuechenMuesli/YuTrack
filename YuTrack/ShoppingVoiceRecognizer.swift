import AVFoundation
import Foundation
import Observation
import Speech

@MainActor
@Observable
final class ShoppingVoiceRecognizer {
    enum State: Equatable {
        case idle
        case preparing
        case recording
        case finishing
        case unavailable(String)
    }

    private(set) var state: State = .idle
    private(set) var transcript = ""

    var vocabulary: [String] = []

    private static let maximumVocabularyEntries = 100

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: ShoppingVoiceLanguage.current.speechLocaleIdentifier))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    private var completedSegments: [String] = []
    private var currentSegment = ""
    private var sessionToken = UUID()
    private var isListening = false
    private var lastSpeechDate = Date()
    private var silenceMonitor: Task<Void, Never>?

    private static let segmentSilence: TimeInterval = 2.0
    private static let resetGap: TimeInterval = 1.0
    private static let minimumSegmentLength = 3
    private static let silenceTimeout: TimeInterval = 45
    private static let monitorInterval: Duration = .milliseconds(400)

    var isBusy: Bool {
        state == .preparing || state == .recording || state == .finishing
    }

    var errorMessage: String? {
        if case .unavailable(let message) = state {
            return message
        }
        return nil
    }

    func start() async {
        guard !isBusy else { return }

        commitCurrentSegment()
        state = .preparing

        guard let recognizer, recognizer.isAvailable else {
            state = .unavailable(String(localized: "Spracherkennung ist auf diesem Gerät gerade nicht verfügbar."))
            return
        }

        guard await isAuthorized() else {
            state = .unavailable(String(localized: "YuTrack darf Mikrofon oder Spracherkennung nicht verwenden. Erlaube den Zugriff in den iOS-Einstellungen."))
            return
        }

        isListening = true
        lastSpeechDate = Date()

        guard beginSession(with: recognizer) else {
            isListening = false
            stopAudio(deactivatingSession: true)
            state = .unavailable(String(localized: "Die Aufnahme konnte nicht gestartet werden."))
            return
        }

        state = .recording
        startSilenceMonitor()
    }

    func stop() async {
        isListening = false
        silenceMonitor?.cancel()
        silenceMonitor = nil

        guard state == .recording || state == .preparing else { return }

        state = .finishing
        request?.endAudio()
        stopAudio(deactivatingSession: false)

        try? await Task.sleep(for: .milliseconds(600))

        sessionToken = UUID()
        task = nil
        request = nil
        commitCurrentSegment()
        stopAudio(deactivatingSession: true)
        state = .idle
    }

    func cancel() {
        isListening = false
        silenceMonitor?.cancel()
        silenceMonitor = nil
        sessionToken = UUID()
        task?.cancel()
        task = nil
        request = nil
        stopAudio(deactivatingSession: true)
        completedSegments = []
        currentSegment = ""
        rebuildTranscript()
        state = .idle
    }

    private func startSilenceMonitor() {
        silenceMonitor?.cancel()
        silenceMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.monitorInterval)
                guard !Task.isCancelled, let self, self.isListening else { return }
                self.checkSilence()
            }
        }
    }

    private func checkSilence() {
        guard state == .recording else { return }
        let silence = Date().timeIntervalSince(lastSpeechDate)

        guard silence < Self.silenceTimeout else {
            finishListening(didFail: false)
            return
        }

        guard silence >= Self.segmentSilence,
              isCompleteEnoughToCommit(currentSegment),
              let recognizer else { return }

        rotateSegment(with: recognizer)
    }

    private func rotateSegment(with recognizer: SFSpeechRecognizer) {
        sessionToken = UUID()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil

        commitCurrentSegment()
        stopAudio(deactivatingSession: false)

        guard beginSession(with: recognizer) else {
            finishListening(didFail: true)
            return
        }

        state = .recording
    }

    private func isCompleteEnoughToCommit(_ segment: String) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard trimmed.contains(" ") else { return trimmed.count >= Self.minimumSegmentLength }
        return true
    }

    private func commitCurrentSegment() {
        let segment = currentSegment.trimmingCharacters(in: .whitespacesAndNewlines)
        if !segment.isEmpty {
            completedSegments.append(segment)
        }
        currentSegment = ""
        rebuildTranscript()
    }

    private func rebuildTranscript() {
        let liveSegment = currentSegment.trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = completedSegments + (liveSegment.isEmpty ? [] : [liveSegment])
        transcript = segments.joined(separator: "\n")
    }

    private func beginSession(with recognizer: SFSpeechRecognizer) -> Bool {
        let token = UUID()
        sessionToken = token
        currentSegment = ""

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            request.taskHint = .dictation
            request.contextualStrings = Array(vocabulary.prefix(Self.maximumVocabularyEntries))
            self.request = request

            let inputNode = audioEngine.inputNode
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: inputNode.outputFormat(forBus: 0)
            ) { buffer, _ in
                request.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()

            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let didFail = error != nil

                Task { @MainActor [weak self] in
                    guard let self, self.sessionToken == token else { return }

                    if let text, !text.isEmpty {
                        self.applyRecognizedText(text)
                    }

                    guard isFinal || didFail else { return }
                    self.handleSessionEnd(didFail: didFail)
                }
            }

            return true
        } catch {
            return false
        }
    }

    private func applyRecognizedText(_ text: String) {
        guard text != currentSegment else { return }

        if startsNewUtterance(text) {
            commitCurrentSegment()
        }

        currentSegment = text
        lastSpeechDate = Date()
        rebuildTranscript()
    }

    private func startsNewUtterance(_ text: String) -> Bool {
        guard !currentSegment.isEmpty else { return false }
        guard Date().timeIntervalSince(lastSpeechDate) >= Self.resetGap else { return false }

        let newOpening = text.split(separator: " ").first?.localizedLowercase
        let currentOpening = currentSegment.split(separator: " ").first?.localizedLowercase
        return newOpening != currentOpening
    }

    private func handleSessionEnd(didFail: Bool) {
        task = nil
        request = nil

        guard isListening else {
            commitCurrentSegment()
            return
        }

        commitCurrentSegment()

        guard Date().timeIntervalSince(lastSpeechDate) < Self.silenceTimeout,
              let recognizer,
              recognizer.isAvailable else {
            finishListening(didFail: didFail)
            return
        }

        stopAudio(deactivatingSession: false)

        guard beginSession(with: recognizer) else {
            finishListening(didFail: true)
            return
        }

        state = .recording
    }

    private func finishListening(didFail: Bool) {
        isListening = false
        silenceMonitor?.cancel()
        silenceMonitor = nil
        sessionToken = UUID()
        commitCurrentSegment()
        stopAudio(deactivatingSession: true)

        if didFail, transcript.isEmpty {
            state = .unavailable(String(localized: "Es wurde nichts verstanden. Versuch es noch einmal."))
        } else {
            state = .idle
        }
    }

    private func stopAudio(deactivatingSession: Bool) {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)

        guard deactivatingSession else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func isAuthorized() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }

        return await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
