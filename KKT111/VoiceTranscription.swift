import Foundation
import Observation
@preconcurrency import Speech

enum VoiceTranscriptionLanguage: String, Codable, CaseIterable {
    case automatic
    case mandarin
    case english

    var localeIdentifier: String? {
        switch self {
        case .automatic: nil
        case .mandarin: "zh-CN"
        case .english: "en-US"
        }
    }

    var displayName: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .mandarin: String(localized: "Chinese (Mandarin)")
        case .english: String(localized: "English")
        }
    }
}

struct VoiceTranscriptState: Equatable {
    var transcript: String?
    var isVisible = false
    var isTranscribing = false
    var errorMessage: String?
    var recognizedLanguage: VoiceTranscriptionLanguage?
}

enum SpeechPermissionIssue: String, Identifiable {
    case denied
    case restricted

    var id: String { rawValue }
    var title: String { String(localized: "Speech Recognition Unavailable") }
    var message: String {
        switch self {
        case .denied:
            String(localized: "Allow KKT to use speech recognition in Settings. Voice messages remain playable.")
        case .restricted:
            String(localized: "Speech recognition is restricted on this device. Voice messages remain playable.")
        }
    }
    var canOpenSettings: Bool { self == .denied }
}

private struct CachedVoiceTranscript: Codable {
    let text: String
    var isVisible: Bool
    let language: VoiceTranscriptionLanguage?
}

private struct RecognitionCandidate {
    let text: String
    let language: VoiceTranscriptionLanguage
    let score: Float
}

private struct RecognitionProgress {
    let requestID: UUID
    let expectedCount: Int
    var completedLocales: Set<String> = []
    var candidates: [RecognitionCandidate] = []
}

@MainActor
@Observable
final class VoiceTranscriptionController {
    private(set) var states: [UUID: VoiceTranscriptState] = [:]
    var permissionIssue: SpeechPermissionIssue?

    private var recognitionTasks: [UUID: [SFSpeechRecognitionTask]] = [:]
    private var recognitionProgress: [UUID: RecognitionProgress] = [:]
    private let defaults: UserDefaults
    private var cancellationRevision = UUID()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func cancelAll() {
        cancellationRevision = UUID()
        recognitionTasks.values.flatMap { $0 }.forEach { $0.cancel() }
        recognitionTasks.removeAll()
        recognitionProgress.removeAll()
        states.removeAll()
    }

    func state(for messageID: UUID, ownerUserID: String) -> VoiceTranscriptState {
        if let state = states[messageID] {
            return state
        }
        guard let cached = cachedTranscript(for: messageID, ownerUserID: ownerUserID) else {
            return VoiceTranscriptState()
        }
        return VoiceTranscriptState(
            transcript: cached.text,
            isVisible: cached.isVisible,
            recognizedLanguage: cached.language
        )
    }

    func transcribe(
        messageID: UUID,
        audioURL: URL?,
        ownerUserID: String,
        language: VoiceTranscriptionLanguage = .automatic,
        replacingCached: Bool = false
    ) {
        var current = state(for: messageID, ownerUserID: ownerUserID)
        if let transcript = current.transcript, !replacingCached {
            current.isVisible = true
            current.errorMessage = nil
            states[messageID] = current
            persist(
                text: transcript,
                isVisible: true,
                language: current.recognizedLanguage,
                messageID: messageID,
                ownerUserID: ownerUserID
            )
            return
        }
        guard !current.isTranscribing, recognitionTasks[messageID] == nil else { return }
        guard let audioURL, FileManager.default.fileExists(atPath: audioURL.path) else {
            current.errorMessage = String(localized: "The audio file is unavailable. Please try again later.")
            states[messageID] = current
            return
        }

        current.isTranscribing = true
        current.errorMessage = nil
        states[messageID] = current

        let revision = cancellationRevision
        Task {
            let authorization = await requestAuthorization()
            guard cancellationRevision == revision else { return }
            guard authorization == .authorized else {
                var failed = state(for: messageID, ownerUserID: ownerUserID)
                failed.isTranscribing = false
                failed.errorMessage = authorization == .restricted
                    ? String(localized: "Speech recognition is restricted on this device.")
                    : String(localized: "Speech recognition permission was not granted.")
                states[messageID] = failed
                permissionIssue = authorization == .restricted ? .restricted : .denied
                return
            }
            startRecognition(
                messageID: messageID,
                audioURL: audioURL,
                ownerUserID: ownerUserID,
                language: language
            )
        }
    }

    func hide(messageID: UUID, ownerUserID: String) {
        var current = state(for: messageID, ownerUserID: ownerUserID)
        guard let transcript = current.transcript else { return }
        current.isVisible = false
        states[messageID] = current
        persist(
            text: transcript,
            isVisible: false,
            language: current.recognizedLanguage,
            messageID: messageID,
            ownerUserID: ownerUserID
        )
    }

    func show(messageID: UUID, ownerUserID: String) {
        var current = state(for: messageID, ownerUserID: ownerUserID)
        guard let transcript = current.transcript else { return }
        current.isVisible = true
        current.errorMessage = nil
        states[messageID] = current
        persist(
            text: transcript,
            isVisible: true,
            language: current.recognizedLanguage,
            messageID: messageID,
            ownerUserID: ownerUserID
        )
    }

    private func startRecognition(
        messageID: UUID,
        audioURL: URL,
        ownerUserID: String,
        language: VoiceTranscriptionLanguage
    ) {
        let languages: [VoiceTranscriptionLanguage] = language == .automatic
            ? [.mandarin, .english]
            : [language]
        let availableLanguages = languages.filter { item in
            guard let identifier = item.localeIdentifier else { return false }
            return SFSpeechRecognizer.supportedLocales().contains { locale in
                locale.identifier.replacingOccurrences(of: "_", with: "-")
                    .caseInsensitiveCompare(identifier) == .orderedSame
            }
        }
        guard !availableLanguages.isEmpty else {
            finishWithError(String(localized: "This device does not support the selected Chinese or English recognition."), messageID: messageID, ownerUserID: ownerUserID)
            return
        }

        let requestID = UUID()
        recognitionProgress[messageID] = RecognitionProgress(
            requestID: requestID,
            expectedCount: availableLanguages.count
        )
        recognitionTasks[messageID] = []

        for item in availableLanguages {
            startRecognitionTask(
                messageID: messageID,
                requestID: requestID,
                audioURL: audioURL,
                ownerUserID: ownerUserID,
                language: item
            )
        }
    }

    private func startRecognitionTask(
        messageID: UUID,
        requestID: UUID,
        audioURL: URL,
        ownerUserID: String,
        language: VoiceTranscriptionLanguage
    ) {
        guard let identifier = language.localeIdentifier,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: identifier)),
              recognizer.isAvailable else {
            completeCandidate(
                nil,
                localeIdentifier: identifierFor(language),
                messageID: messageID,
                requestID: requestID,
                ownerUserID: ownerUserID
            )
            return
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.shouldReportPartialResults = false
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result, result.isFinal {
                    let text = result.bestTranscription.formattedString
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let candidate = text.isEmpty ? nil : RecognitionCandidate(
                        text: text,
                        language: language,
                        score: self.score(result.bestTranscription, text: text, language: language)
                    )
                    self.completeCandidate(
                        candidate,
                        localeIdentifier: identifier,
                        messageID: messageID,
                        requestID: requestID,
                        ownerUserID: ownerUserID
                    )
                } else if error != nil {
                    self.completeCandidate(
                        nil,
                        localeIdentifier: identifier,
                        messageID: messageID,
                        requestID: requestID,
                        ownerUserID: ownerUserID
                    )
                }
            }
        }
        recognitionTasks[messageID, default: []].append(task)
    }

    private func completeCandidate(
        _ candidate: RecognitionCandidate?,
        localeIdentifier: String,
        messageID: UUID,
        requestID: UUID,
        ownerUserID: String
    ) {
        guard var progress = recognitionProgress[messageID],
              progress.requestID == requestID,
              !progress.completedLocales.contains(localeIdentifier) else { return }
        progress.completedLocales.insert(localeIdentifier)
        if let candidate {
            progress.candidates.append(candidate)
        }
        recognitionProgress[messageID] = progress

        guard progress.completedLocales.count == progress.expectedCount else { return }
        recognitionTasks[messageID] = nil
        recognitionProgress[messageID] = nil

        guard let best = progress.candidates.max(by: candidateRanksBefore) else {
            finishWithError(String(localized: "No clear Chinese or English speech was recognized. Choose a language and try again."), messageID: messageID, ownerUserID: ownerUserID)
            return
        }
        states[messageID] = VoiceTranscriptState(
            transcript: best.text,
            isVisible: true,
            isTranscribing: false,
            errorMessage: nil,
            recognizedLanguage: best.language
        )
        persist(
            text: best.text,
            isVisible: true,
            language: best.language,
            messageID: messageID,
            ownerUserID: ownerUserID
        )
    }

    private func candidateRanksBefore(_ lhs: RecognitionCandidate, _ rhs: RecognitionCandidate) -> Bool {
        if abs(lhs.score - rhs.score) > 0.02 {
            return lhs.score < rhs.score
        }
        return lhs.language != .mandarin && rhs.language == .mandarin
    }

    private func score(
        _ transcription: SFTranscription,
        text: String,
        language: VoiceTranscriptionLanguage
    ) -> Float {
        let confidences = transcription.segments.map(\.confidence).filter { $0 > 0 }
        let confidence = confidences.isEmpty
            ? 0
            : confidences.reduce(0, +) / Float(confidences.count)
        let scalars = text.unicodeScalars
        let hanCount = scalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let latinCount = scalars.filter {
            (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
        }.count
        let scriptBonus: Float
        switch language {
        case .mandarin:
            scriptBonus = hanCount > 0 ? 0.12 : 0
        case .english:
            scriptBonus = latinCount > 0 ? 0.08 : 0
        case .automatic:
            scriptBonus = 0
        }
        return confidence + scriptBonus
    }

    private func finishWithError(_ message: String, messageID: UUID, ownerUserID: String) {
        recognitionTasks[messageID]?.forEach { $0.cancel() }
        recognitionTasks[messageID] = nil
        recognitionProgress[messageID] = nil
        var failed = state(for: messageID, ownerUserID: ownerUserID)
        failed.isTranscribing = false
        failed.errorMessage = message
        states[messageID] = failed
    }

    private func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func identifierFor(_ language: VoiceTranscriptionLanguage) -> String {
        language.localeIdentifier ?? language.rawValue
    }

    private func cacheKey(ownerUserID: String) -> String {
        LocalAccountStorage.transcriptKey(ownerUserID)
    }

    private func cachedTranscript(for messageID: UUID, ownerUserID: String) -> CachedVoiceTranscript? {
        guard let data = defaults.data(forKey: cacheKey(ownerUserID: ownerUserID)),
              let values = try? JSONDecoder().decode([String: CachedVoiceTranscript].self, from: data) else {
            return nil
        }
        return values[messageID.uuidString]
    }

    private func persist(
        text: String,
        isVisible: Bool,
        language: VoiceTranscriptionLanguage?,
        messageID: UUID,
        ownerUserID: String
    ) {
        let key = cacheKey(ownerUserID: ownerUserID)
        var values = (defaults.data(forKey: key))
            .flatMap { try? JSONDecoder().decode([String: CachedVoiceTranscript].self, from: $0) } ?? [:]
        values[messageID.uuidString] = CachedVoiceTranscript(
            text: text,
            isVisible: isVisible,
            language: language
        )
        if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: key)
        }
    }
}
