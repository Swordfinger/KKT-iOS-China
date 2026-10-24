import CryptoKit
import Foundation
import Observation

enum MessageTranslationTarget: String, Codable, CaseIterable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var localeLanguage: Locale.Language {
        Locale.Language(identifier: rawValue)
    }

    var sourceLanguage: Locale.Language {
        switch self {
        case .simplifiedChinese: Locale.Language(identifier: "en")
        case .english: Locale.Language(identifier: "zh-Hans")
        }
    }

    var indicator: String {
        switch self {
        case .simplifiedChinese: "中文"
        case .english: "EN"
        }
    }

    static func suggested(for source: String) -> Self {
        let scalars = source.unicodeScalars
        let hanCount = scalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        return hanCount > 0 ? .english : .simplifiedChinese
    }

    init(appLanguage: AppLanguage) {
        switch appLanguage {
        case .english: self = .english
        case .simplifiedChinese: self = .simplifiedChinese
        }
    }
}

struct MessageTranslationState: Equatable {
    var translatedText: String?
    var isVisible = false
    var isTranslating = false
    var errorMessage: String?
    var target: MessageTranslationTarget?
    var sourceAlreadyMatchesTarget = false
}

struct PendingMessageTranslation: Equatable {
    let id: UUID
    let ownerUserID: String
    let messageID: UUID
    let sourceText: String
    let sourceVersion: String
    let target: MessageTranslationTarget
}

private struct CachedMessageTranslation: Codable {
    let messageID: UUID
    let sourceText: String
    let sourceVersion: String
    let target: MessageTranslationTarget
    let translatedText: String?
    var isVisible: Bool
    let sourceAlreadyMatchesTarget: Bool
}

@MainActor
@Observable
final class MessageTranslationController {
    private(set) var states: [UUID: MessageTranslationState] = [:]
    private(set) var pendingRequests: [PendingMessageTranslation] = []
    private(set) var transcriptRequests: [UUID: MessageTranslationTarget] = [:]

    private var activeCacheKeys: [UUID: String] = [:]
    private var activeSources: [UUID: String] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var currentRequest: PendingMessageTranslation? { pendingRequests.first }

    func cancelAll() {
        pendingRequests.removeAll()
        transcriptRequests.removeAll()
        activeCacheKeys.removeAll()
        activeSources.removeAll()
        states.removeAll()
    }

    func activeTarget(
        for messageID: UUID,
        fallback: MessageTranslationTarget
    ) -> MessageTranslationTarget {
        states[messageID]?.target ?? fallback
    }

    func state(
        for messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        ownerUserID: String
    ) -> MessageTranslationState {
        let key = cacheKey(messageID: messageID, sourceText: sourceText, target: target)
        if activeCacheKeys[messageID] == key, let state = states[messageID] {
            return state
        }
        guard let cached = cachedRecord(
            messageID: messageID,
            sourceText: sourceText,
            target: target,
            ownerUserID: ownerUserID
        ) else {
            return MessageTranslationState(target: target)
        }
        return MessageTranslationState(
            translatedText: cached.translatedText,
            isVisible: cached.isVisible,
            target: target,
            sourceAlreadyMatchesTarget: cached.sourceAlreadyMatchesTarget
        )
    }

    func request(
        messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        ownerUserID: String
    ) {
        let source = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        let key = cacheKey(messageID: messageID, sourceText: source, target: target)
        var current = state(
            for: messageID,
            sourceText: source,
            target: target,
            ownerUserID: ownerUserID
        )
        activeCacheKeys[messageID] = key
        activeSources[messageID] = source

        if current.translatedText != nil || current.sourceAlreadyMatchesTarget {
            current.isVisible = true
            current.errorMessage = nil
            states[messageID] = current
            persist(messageID: messageID, sourceText: source, target: target, state: current, ownerUserID: ownerUserID)
            return
        }
        guard !pendingRequests.contains(where: {
            $0.messageID == messageID && $0.sourceVersion == sourceVersion(source) && $0.target == target
        }) else { return }

        if sourceClearlyMatchesTarget(source, target: target) {
            current.isVisible = true
            current.sourceAlreadyMatchesTarget = true
            current.errorMessage = nil
            states[messageID] = current
            persist(messageID: messageID, sourceText: source, target: target, state: current, ownerUserID: ownerUserID)
            return
        }

        current.isVisible = true
        current.isTranslating = true
        current.errorMessage = nil
        current.sourceAlreadyMatchesTarget = false
        current.target = target
        states[messageID] = current
        pendingRequests.append(
            PendingMessageTranslation(
                id: UUID(),
                ownerUserID: ownerUserID,
                messageID: messageID,
                sourceText: source,
                sourceVersion: sourceVersion(source),
                target: target
            )
        )
    }

    func requestAfterTranscription(messageID: UUID, target: MessageTranslationTarget) {
        transcriptRequests[messageID] = target
    }

    func consumeTranscriptRequest(
        messageID: UUID,
        transcript: String,
        ownerUserID: String
    ) {
        guard let target = transcriptRequests.removeValue(forKey: messageID) else { return }
        request(messageID: messageID, sourceText: transcript, target: target, ownerUserID: ownerUserID)
    }

    func complete(
        _ request: PendingMessageTranslation,
        translatedText: String,
        ownerUserID: String
    ) {
        guard currentRequest?.id == request.id, request.ownerUserID == ownerUserID else { return }
        guard activeCacheKeys[request.messageID] == cacheKey(
            messageID: request.messageID,
            sourceText: request.sourceText,
            target: request.target
        ) else { return }
        let result = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else {
            fail(request, message: String(localized: "No translation was returned. Please try again."))
            return
        }
        pendingRequests.removeFirst()
        let state = MessageTranslationState(
            translatedText: result,
            isVisible: true,
            isTranslating: false,
            target: request.target
        )
        states[request.messageID] = state
        persist(
            messageID: request.messageID,
            sourceText: request.sourceText,
            target: request.target,
            state: state,
            ownerUserID: ownerUserID
        )
    }

    func fail(_ request: PendingMessageTranslation, message: String) {
        guard pendingRequests.contains(where: { $0.id == request.id }) else { return }
        if currentRequest?.id == request.id {
            pendingRequests.removeFirst()
        } else {
            pendingRequests.removeAll { $0.id == request.id }
        }
        var state = states[request.messageID] ?? MessageTranslationState(target: request.target)
        state.isTranslating = false
        state.isVisible = true
        state.errorMessage = message
        state.target = request.target
        states[request.messageID] = state
    }

    func hide(
        messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        ownerUserID: String
    ) {
        var current = state(for: messageID, sourceText: sourceText, target: target, ownerUserID: ownerUserID)
        current.isVisible = false
        activeCacheKeys[messageID] = cacheKey(messageID: messageID, sourceText: sourceText, target: target)
        states[messageID] = current
        persist(messageID: messageID, sourceText: sourceText, target: target, state: current, ownerUserID: ownerUserID)
    }

    func show(
        messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        ownerUserID: String
    ) {
        request(messageID: messageID, sourceText: sourceText, target: target, ownerUserID: ownerUserID)
    }

    func languageDidChange(to appLanguage: AppLanguage, ownerUserID: String) {
        let target = MessageTranslationTarget(appLanguage: appLanguage)
        pendingRequests.removeAll()
        transcriptRequests = transcriptRequests.mapValues { _ in target }
        let visibleMessageIDs = states.compactMap { messageID, state in
            state.isVisible || state.isTranslating ? messageID : nil
        }
        for messageID in visibleMessageIDs {
            guard let sourceText = activeSources[messageID] else { continue }
            request(
                messageID: messageID,
                sourceText: sourceText,
                target: target,
                ownerUserID: ownerUserID
            )
        }
    }

    private func sourceClearlyMatchesTarget(_ text: String, target: MessageTranslationTarget) -> Bool {
        let scalars = text.unicodeScalars
        let han = scalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        let latin = scalars.filter {
            (0x41...0x5A).contains($0.value) || (0x61...0x7A).contains($0.value)
        }.count
        switch target {
        case .simplifiedChinese:
            return han >= 2 && latin == 0
        case .english:
            return latin >= 2 && han == 0
        }
    }

    private func sourceVersion(_ source: String) -> String {
        SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func cacheKey(messageID: UUID, sourceText: String, target: MessageTranslationTarget) -> String {
        "\(messageID.uuidString)|\(sourceVersion(sourceText))|\(target.rawValue)"
    }

    private func storageKey(ownerUserID: String) -> String {
        LocalAccountStorage.translationKey(ownerUserID)
    }

    private func cachedRecord(
        messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        ownerUserID: String
    ) -> CachedMessageTranslation? {
        let version = sourceVersion(sourceText)
        return load(ownerUserID: ownerUserID).first {
            $0.messageID == messageID && $0.sourceVersion == version && $0.target == target
        }
    }

    private func persist(
        messageID: UUID,
        sourceText: String,
        target: MessageTranslationTarget,
        state: MessageTranslationState,
        ownerUserID: String
    ) {
        var records = load(ownerUserID: ownerUserID)
        let version = sourceVersion(sourceText)
        records.removeAll {
            $0.messageID == messageID && $0.sourceVersion == version && $0.target == target
        }
        records.append(
            CachedMessageTranslation(
                messageID: messageID,
                sourceText: sourceText,
                sourceVersion: version,
                target: target,
                translatedText: state.translatedText,
                isVisible: state.isVisible,
                sourceAlreadyMatchesTarget: state.sourceAlreadyMatchesTarget
            )
        )
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: storageKey(ownerUserID: ownerUserID))
        }
    }

    private func load(ownerUserID: String) -> [CachedMessageTranslation] {
        guard let data = defaults.data(forKey: storageKey(ownerUserID: ownerUserID)),
              let records = try? JSONDecoder().decode([CachedMessageTranslation].self, from: data) else {
            return []
        }
        return records
    }
}
