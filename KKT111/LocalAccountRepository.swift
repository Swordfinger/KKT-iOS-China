import Foundation

struct LocalAccountSnapshot: Codable {
    let schemaVersion: Int
    let ownerUserID: String
    let draft: UserDraft
    let completedOnboarding: Bool
    let isBirthStep: Bool
    var conversations: [Conversation]
    let interestedCandidateIDs: Set<UUID>
    let skippedCandidateIDs: Set<UUID>
}

enum LocalAccountStorage {
    static let demoSessionActive = "demoSessionActive.v1"
    static func transcriptKey(_ owner: String) -> String { "voiceTranscripts.\(owner)" }
    static func translationKey(_ owner: String) -> String { "messageTranslations.\(owner)" }

    static func removePreferences(ownerUserID: String, defaults: UserDefaults) {
        for key in [transcriptKey(ownerUserID), translationKey(ownerUserID),
                    "blockedCandidateIDs.\(ownerUserID)", "viewedCandidateIDs.\(ownerUserID)",
                    "matchingPreferences.\(ownerUserID)", "conversationRemarks.\(ownerUserID)"] {
            defaults.removeObject(forKey: key)
        }
    }
}

/// Demo history is local only. Production profile data remains authoritative in CloudBase.
struct LocalAccountRepository {
    private let rootURL: URL

    init(rootURL: URL? = nil) {
        self.rootURL = rootURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "KKTLocalAccounts", directoryHint: .isDirectory)
    }

    func save(_ snapshot: LocalAccountSnapshot) throws {
        guard !snapshot.ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        let directory = accountDirectory(snapshot.ownerUserID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: directory.appending(path: "account.json"), options: [.atomic, .completeFileProtection])
    }

    func load(ownerUserID: String) throws -> LocalAccountSnapshot? {
        let url = accountDirectory(ownerUserID).appending(path: "account.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var snapshot = try JSONDecoder().decode(LocalAccountSnapshot.self, from: Data(contentsOf: url))
        guard snapshot.schemaVersion == 1, snapshot.ownerUserID == ownerUserID else {
            throw ProfileStorageError.unauthorized
        }
        // A process may have exited before its local send simulation finished.
        // Preserve the message and offer retry instead of leaving it spinning forever.
        for conversation in snapshot.conversations.indices {
            for message in snapshot.conversations[conversation].messages.indices {
                if snapshot.conversations[conversation].messages[message].delivery == .sending {
                    snapshot.conversations[conversation].messages[message].delivery = .failed
                }
            }
        }
        return snapshot
    }

    func deleteAll(ownerUserID: String) throws {
        guard !ownerUserID.isEmpty else { throw ProfileStorageError.unauthorized }
        let directory = accountDirectory(ownerUserID)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func accountDirectory(_ owner: String) -> URL {
        rootURL.appending(path: owner.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "account",
                          directoryHint: .isDirectory)
    }
}
