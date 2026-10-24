import Foundation
import Observation
@preconcurrency import AVFoundation

struct RecordedVoice {
    let url: URL
    let duration: TimeInterval
}

enum VoicePermissionIssue: String, Identifiable {
    case denied
    case unavailable

    var id: String { rawValue }
    var title: String {
        String(localized: "Microphone Unavailable", defaultValue: "无法使用麦克风", comment: "Voice recording error title")
    }
    var message: String {
        switch self {
        case .denied:
            String(localized: "Allow KKT to use the microphone in Settings. Text messaging is still available.", defaultValue: "请在系统设置中允许 KKT 使用麦克风。文字消息仍可正常使用。", comment: "Microphone permission explanation")
        case .unavailable:
            String(localized: "This device can't start recording right now. Text messaging is still available.", defaultValue: "当前设备无法开始录音。文字消息仍可正常使用。", comment: "Microphone unavailable explanation")
        }
    }
    var canOpenSettings: Bool { self == .denied }
}

@MainActor
@Observable
final class VoiceRecorderController: @unchecked Sendable {
    private(set) var isRecording = false
    private(set) var isPreparing = false
    private(set) var isPressing = false
    private(set) var isCancelling = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var lastStartupLatency: Duration?
    var permissionIssue: VoicePermissionIssue?
    var statusMessage: String?

    private var recorder: AVAudioRecorder?
    private var elapsedTask: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private var activeGestureID: UUID?
    private var gestureStartedAt: ContinuousClock.Instant?

    init() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelRecording()
            }
        }
    }

    func startGesture() -> UUID? {
        guard activeGestureID == nil, !isRecording, !isPreparing else { return nil }
        let id = UUID()
        activeGestureID = id
        gestureStartedAt = .now
        isPressing = true
        isPreparing = true
        isCancelling = false
        statusMessage = nil
        return id
    }

    func beginGesture(_ gestureID: UUID) async {
        guard activeGestureID == gestureID else { return }
        guard !isRecording, isPreparing else { return }

        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            await startRecording(gestureID: gestureID)
        case .undetermined:
            let granted = await AVAudioApplication.requestRecordPermission()
            cancelPendingStart(for: gestureID)
            statusMessage = granted
                ? String(localized: "Microphone access granted. Hold to talk again.", defaultValue: "麦克风权限已允许，请再次按住说话", comment: "Microphone permission confirmation")
                : nil
            if !granted { permissionIssue = .denied }
        case .denied:
            cancelPendingStart(for: gestureID)
            permissionIssue = .denied
        @unknown default:
            cancelPendingStart(for: gestureID)
            permissionIssue = .unavailable
        }
    }

    func updateCancellation(translationHeight: CGFloat) {
        guard activeGestureID != nil else { return }
        isCancelling = translationHeight < -60
    }

    func finishGesture(_ gestureID: UUID) -> RecordedVoice? {
        guard activeGestureID == gestureID else { return nil }
        activeGestureID = nil
        isPressing = false
        if isCancelling {
            cancelRecording()
            statusMessage = String(localized: "Recording cancelled", defaultValue: "已取消录音", comment: "Voice recording status")
            return nil
        }

        guard isRecording else {
            isPreparing = false
            gestureStartedAt = nil
            statusMessage = String(localized: "Recording was too short. Hold the button while speaking.", defaultValue: "录音时间太短，请按住后再说话", comment: "Voice recording validation error")
            return nil
        }

        let duration = recorder?.currentTime ?? elapsed
        let url = recorder?.url
        recorder?.stop()
        recorder = nil
        stopElapsedUpdates()
        deactivateAudioSession()
        isRecording = false
        isPreparing = false
        isCancelling = false
        gestureStartedAt = nil

        guard let url else { return nil }
        guard duration >= 0.6 else {
            try? FileManager.default.removeItem(at: url)
            statusMessage = String(localized: "Recording was too short. Hold the button while speaking.", defaultValue: "录音时间太短，请按住后再说话", comment: "Voice recording validation error")
            return nil
        }
        return RecordedVoice(url: url, duration: duration)
    }

    func cancelRecording() {
        activeGestureID = nil
        isPressing = false
        isPreparing = false
        gestureStartedAt = nil
        let url = recorder?.url
        recorder?.stop()
        recorder = nil
        stopElapsedUpdates()
        deactivateAudioSession()
        if let url { try? FileManager.default.removeItem(at: url) }
        isRecording = false
        isCancelling = false
        activeGestureID = nil
        elapsed = 0
    }

    private func startRecording(gestureID: UUID) async {
        do {
            let recorder = try await Task.detached { () async throws -> AVAudioRecorder in
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP])
                try await Self.activateOffMain(session)
                let url = FileManager.default.temporaryDirectory
                    .appending(path: "kkt-voice-\(UUID().uuidString).m4a")
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
                ]
                let recorder = try AVAudioRecorder(url: url, settings: settings)
                recorder.prepareToRecord()
                guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
                return recorder
            }.value
            guard activeGestureID == gestureID else {
                let url = recorder.url
                recorder.stop()
                try? FileManager.default.removeItem(at: url)
                if activeGestureID == nil {
                    deactivateAudioSession()
                }
                return
            }
            self.recorder = recorder
            elapsed = 0
            isCancelling = false
            isPreparing = false
            isRecording = true
            if let gestureStartedAt {
                lastStartupLatency = gestureStartedAt.duration(to: .now)
            }
            statusMessage = nil
            elapsedTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard let self, self.isRecording else { return }
                    self.elapsed = self.recorder?.currentTime ?? 0
                }
            }
        } catch {
            if activeGestureID == gestureID {
                activeGestureID = nil
                isPressing = false
                isPreparing = false
                gestureStartedAt = nil
                permissionIssue = .unavailable
            }
            if activeGestureID == nil {
                deactivateAudioSession()
            }
        }
    }

    private func cancelPendingStart(for gestureID: UUID) {
        guard activeGestureID == gestureID else { return }
        activeGestureID = nil
        isPressing = false
        isPreparing = false
        isCancelling = false
        gestureStartedAt = nil
    }

    private func stopElapsedUpdates() {
        elapsedTask?.cancel()
        elapsedTask = nil
    }

    private func deactivateAudioSession() {
        AVAudioSession.sharedInstance().deactivate(options: .notifyOthersOnDeactivation) { _, _ in }
    }

    nonisolated private static func activateOffMain(_ session: AVAudioSession) async throws {
        try await withCheckedThrowingContinuation { continuation in
            session.activate { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
                }
            }
        }
    }
}

@MainActor
@Observable
final class VoicePlaybackController: NSObject, AVAudioPlayerDelegate {
    private(set) var activeMessageID: UUID?
    private(set) var isPlaying = false
    private var player: AVAudioPlayer?

    func toggle(messageID: UUID, url: URL) async throws {
        if activeMessageID == messageID, let player {
            if player.isPlaying {
                player.pause()
                isPlaying = false
            } else {
                try await configurePlaybackSession()
                player.play()
                isPlaying = true
            }
            return
        }

        stop()
        try await configurePlaybackSession()
        let player = try await Task.detached { () throws -> AVAudioPlayer in
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.prepareToPlay(), player.play() else { throw CocoaError(.fileReadUnknown) }
            return player
        }.value
        player.delegate = self
        self.player = player
        activeMessageID = messageID
        isPlaying = true
    }

    func stop() {
        player?.stop()
        player = nil
        activeMessageID = nil
        isPlaying = false
        AVAudioSession.sharedInstance().deactivate(options: .notifyOthersOnDeactivation) { _, _ in }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.stop() }
    }

    private func configurePlaybackSession() async throws {
        try await Task.detached {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try await withCheckedThrowingContinuation { continuation in
                session.activate { success, error in
                    if success {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
                    }
                }
            }
        }.value
    }
}

private struct PersistedVoiceMessage: Codable {
    let id: UUID
    let candidateID: UUID
    let senderName: String
    let timestamp: Date
    var delivery: MessageDelivery
    let isMine: Bool
    let attachment: VoiceMessageAttachment
}

struct LocalVoiceMessageRepository {
    private let rootURL: URL
    private let fileManager: FileManager

    init(fileManager: FileManager = .default, rootURL: URL? = nil) {
        self.fileManager = fileManager
        self.rootURL = rootURL ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "KKTVoiceMessages", directoryHint: .isDirectory)
    }

    func saveRecording(
        _ recordingURL: URL,
        duration: TimeInterval,
        messageID: UUID,
        candidateID: UUID,
        senderName: String,
        ownerUserID: String
    ) throws -> VoiceMessageAttachment {
        let directory = accountDirectory(ownerUserID)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = "\(messageID.uuidString).m4a"
        let destination = directory.appending(path: fileName)
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        try fileManager.moveItem(at: recordingURL, to: destination)
        let attachment = VoiceMessageAttachment(storageReference: fileName, duration: duration)
        var records = loadRecords(ownerUserID)
        records.removeAll { $0.id == messageID }
        records.append(PersistedVoiceMessage(
            id: messageID,
            candidateID: candidateID,
            senderName: senderName,
            timestamp: .now,
            delivery: .sending,
            isMine: true,
            attachment: attachment
        ))
        try saveRecords(records, ownerUserID)
        return attachment
    }

    func updateDelivery(_ delivery: MessageDelivery, messageID: UUID, ownerUserID: String) throws {
        var records = loadRecords(ownerUserID)
        guard let index = records.firstIndex(where: { $0.id == messageID }) else { return }
        records[index].delivery = delivery
        try saveRecords(records, ownerUserID)
    }

    func messages(candidateID: UUID, ownerUserID: String) -> [ChatMessage] {
        loadRecords(ownerUserID)
            .filter { $0.candidateID == candidateID }
            .sorted { $0.timestamp < $1.timestamp }
            .map {
                ChatMessage(
                    id: $0.id,
                    senderName: $0.senderName,
                    text: "",
                    timestamp: $0.timestamp,
                    delivery: $0.delivery,
                    isMine: $0.isMine,
                    voiceAttachment: $0.attachment
                )
            }
    }

    func audioURL(for attachment: VoiceMessageAttachment, ownerUserID: String) -> URL? {
        guard attachment.storageReference == URL(filePath: attachment.storageReference).lastPathComponent else { return nil }
        let url = accountDirectory(ownerUserID).appending(path: attachment.storageReference)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func deleteAll(ownerUserID: String) throws {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        let directory = accountDirectory(ownerUserID)
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
    }

    private func accountDirectory(_ ownerUserID: String) -> URL {
        rootURL.appending(path: ownerUserID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account", directoryHint: .isDirectory)
    }

    private func metadataURL(_ ownerUserID: String) -> URL {
        accountDirectory(ownerUserID).appending(path: "messages.json")
    }

    private func loadRecords(_ ownerUserID: String) -> [PersistedVoiceMessage] {
        guard let data = try? Data(contentsOf: metadataURL(ownerUserID)) else { return [] }
        return (try? JSONDecoder().decode([PersistedVoiceMessage].self, from: data)) ?? []
    }

    private func saveRecords(_ records: [PersistedVoiceMessage], _ ownerUserID: String) throws {
        let directory = accountDirectory(ownerUserID)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: metadataURL(ownerUserID), options: .atomic)
    }
}
