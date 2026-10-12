import Foundation
import Security

struct CloudBaseSession: Codable, Equatable, Sendable {
    let userID: String
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date

    fileprivate var isValid: Bool {
        !userID.isEmpty && !accessToken.isEmpty && !refreshToken.isEmpty
            && expiresAt.timeIntervalSince1970.isFinite
    }
}

enum CloudBaseError: LocalizedError, Equatable, Sendable {
    case configuration
    case invalidCredentials
    case invalidResponse
    case networkUnavailable
    case sessionExpired
    case sessionChanged
    case credentialStorage
    case remote(status: Int, code: String?)

    var errorDescription: String? {
        switch self {
        case .configuration: "后端环境配置不正确。"
        case .invalidCredentials: "请输入用户名和密码。"
        case .invalidResponse: "服务器返回了无法识别的数据，请稍后重试。"
        case .networkUnavailable: "暂时无法连接服务器，请检查网络后重试。"
        case .sessionExpired: "登录已过期，请重新登录。"
        case .sessionChanged: "当前账号已变更，请重新操作。"
        case .credentialStorage: "无法安全保存登录状态，请重试。"
        case let .remote(status, code):
            switch code {
            case "invalid_username_or_password": "用户名或密码不正确。"
            case "captcha_required": "登录尝试过于频繁，请稍后再试。"
            case "invalid_status": "账号暂时不可登录，请稍后重试。"
            case "password_not_set": "账号尚未设置密码，请在云端完成设置。"
            case "invalid_grant": "登录已过期，请重新登录。"
            default:
                switch status {
                case 401: "登录已过期，请重新登录。"
                case 403: "当前账号没有执行此操作的权限。"
                case 409: "资料发生冲突，请刷新后重试。"
                case 429: "操作过于频繁，请稍后再试。"
                default: "服务器暂时无法完成请求，请稍后重试。"
                }
            }
        }
    }

    fileprivate var invalidatesSession: Bool {
        if case let .remote(status, code) = self {
            return status == 401 || code == "invalid_grant"
        }
        return self == .sessionExpired
    }
}

@MainActor
protocol CloudBaseSessionStore {
    func read() throws -> Data?
    func write(_ data: Data) throws
    func remove() throws
}

/// Tokens stay in the device's Keychain; no password is persisted.
@MainActor
private struct CloudBaseKeychainStore: CloudBaseSessionStore {
    let service: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "session"]
    }

    func read() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CloudBaseError.credentialStorage
        }
        return data
    }

    func write(_ data: Data) throws {
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CloudBaseError.credentialStorage }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CloudBaseError.credentialStorage
        }
    }
}

@MainActor
final class CloudBaseClient {
    static let defaultEnvironmentID = "kkt-ios-china-d5gzzdbf31b71256c"

    private(set) var currentSession: CloudBaseSession?
    /// Changes on account lifecycle events, but not on a same-user token refresh.
    private(set) var sessionRevision = UUID()

    private let environmentID: String
    private let urlSession: URLSession
    private let sessionStore: any CloudBaseSessionStore
    private let defaults: UserDefaults
    private let invalidatedKey: String
    private let deviceID: String
    private var refreshFlight: (id: UUID, revision: UUID, task: Task<CloudBaseSession, Error>)?

    init(
        environmentID: String? = nil,
        urlSession: URLSession = .shared,
        sessionStore: (any CloudBaseSessionStore)? = nil,
        defaults: UserDefaults = .standard
    ) {
        let configured = environmentID
            ?? Bundle.main.object(forInfoDictionaryKey: "CLOUD_BASE_ENV_ID") as? String
            ?? Self.defaultEnvironmentID
        self.environmentID = configured
        self.urlSession = urlSession
        self.defaults = defaults
        self.sessionStore = sessionStore ?? CloudBaseKeychainStore(
            service: "\(Bundle.main.bundleIdentifier ?? "zhiyuan").cloudbase.\(configured)"
        )
        self.invalidatedKey = "cloudbase.\(configured).sessionInvalidated"
        let deviceKey = "cloudbase.\(configured).deviceID"
        if let existing = defaults.string(forKey: deviceKey), !existing.isEmpty {
            self.deviceID = existing
        } else {
            let generated = UUID().uuidString
            defaults.set(generated, forKey: deviceKey)
            self.deviceID = generated
        }
    }

    func signIn(username: String, password: String) async throws -> CloudBaseSession {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !password.isEmpty else { throw CloudBaseError.invalidCredentials }
        clearLocalSession()
        let revision = sessionRevision
        let body = try JSONEncoder().encode(SignInBody(username: username, password: password))
        do {
            let data = try await send(method: "POST", path: "/auth/v1/signin", body: body)
            try checkRevision(revision)
            let session = try decodeSession(data)
            try persist(session)
            currentSession = session
            return session
        } catch {
            try checkRevision(revision)
            throw error
        }
    }

    /// A transient restore error keeps Keychain data available for the next retry.
    func restoreSession() async throws -> CloudBaseSession? {
        if let currentSession { return currentSession }
        beginNewRevision()
        let revision = sessionRevision
        guard !defaults.bool(forKey: invalidatedKey), let data = try sessionStore.read() else { return nil }
        guard let saved = try? JSONDecoder().decode(CloudBaseSession.self, from: data), saved.isValid else {
            throw CloudBaseError.invalidResponse
        }
        if saved.expiresAt > Date().addingTimeInterval(30) {
            currentSession = saved
            return saved
        }
        do {
            return try await refreshSession(saved, revision: revision)
        } catch {
            // clearLocalSession changes the revision after an explicit invalid-token response.
            if (error as? CloudBaseError) == .sessionExpired { throw error }
            try checkRevision(revision)
            throw error
        }
    }

    func signOut() async {
        let previous = currentSession
        clearLocalSession()
        guard let previous else { return }
        // The local account is already gone before this best-effort network operation.
        _ = try? await send(
            method: "POST", path: "/auth/v1/user/signout",
            body: Data("{}".utf8), accessToken: previous.accessToken
        )
    }

    func request(
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        prefer: String = "return=representation"
    ) async throws -> Data {
        let revision = sessionRevision
        guard var session = currentSession else { throw CloudBaseError.sessionExpired }
        let owner = session.userID
        if session.expiresAt <= Date().addingTimeInterval(30) {
            session = try await refreshSession(session, revision: revision)
        }
        try checkOwner(owner, revision: revision)
        do {
            let data = try await send(
                method: method, path: path, query: query, body: body,
                accessToken: session.accessToken, prefer: prefer
            )
            try checkOwner(owner, revision: revision)
            return data
        } catch {
            try checkOwner(owner, revision: revision)
            guard let cloudError = error as? CloudBaseError,
                  case let .remote(status, _) = cloudError, status == 401 else { throw error }
        }

        // Another request may already have rotated the rejected access token.
        if let newer = currentSession, newer.accessToken != session.accessToken {
            session = newer
        } else {
            session = try await refreshSession(session, revision: revision)
        }
        try checkOwner(owner, revision: revision)
        do {
            let data = try await send(
                method: method, path: path, query: query, body: body,
                accessToken: session.accessToken, prefer: prefer
            )
            try checkOwner(owner, revision: revision)
            return data
        } catch {
            try checkOwner(owner, revision: revision)
            if (error as? CloudBaseError)?.invalidatesSession == true {
                clearLocalSession()
                throw CloudBaseError.sessionExpired
            }
            throw error
        }
    }

    private func refreshSession(_ previous: CloudBaseSession, revision: UUID) async throws -> CloudBaseSession {
        try checkRevision(revision)
        let flight: (id: UUID, revision: UUID, task: Task<CloudBaseSession, Error>)
        if let existing = refreshFlight, existing.revision == revision {
            flight = existing
        } else {
            let id = UUID()
            let task = Task { @MainActor in
                try await self.performRefresh(previous, revision: revision)
            }
            flight = (id, revision, task)
            refreshFlight = flight
        }
        do {
            let result = try await flight.task.value
            try checkRevision(revision)
            if refreshFlight?.id == flight.id { refreshFlight = nil }
            return result
        } catch {
            if refreshFlight?.id == flight.id { refreshFlight = nil }
            try checkRevision(revision)
            if (error as? CloudBaseError)?.invalidatesSession == true {
                clearLocalSession()
                throw CloudBaseError.sessionExpired
            }
            throw error
        }
    }

    private func performRefresh(_ previous: CloudBaseSession, revision: UUID) async throws -> CloudBaseSession {
        try checkRevision(revision)
        let body = try JSONEncoder().encode(RefreshBody(refreshToken: previous.refreshToken))
        let data = try await send(method: "POST", path: "/auth/v1/token", body: body)
        try checkRevision(revision)
        let replacement = try decodeSession(data)
        guard replacement.userID == previous.userID else { throw CloudBaseError.invalidResponse }
        try persist(replacement)
        currentSession = replacement
        return replacement
    }

    private func persist(_ session: CloudBaseSession) throws {
        do { try sessionStore.write(JSONEncoder().encode(session)) }
        catch { throw CloudBaseError.credentialStorage }
        defaults.set(false, forKey: invalidatedKey)
    }

    private func beginNewRevision() {
        sessionRevision = UUID()
        refreshFlight?.task.cancel()
        refreshFlight = nil
        currentSession = nil
    }

    private func clearLocalSession() {
        beginNewRevision()
        // Prevent a failed Keychain delete from restoring a session explicitly signed out.
        defaults.set(true, forKey: invalidatedKey)
        try? sessionStore.remove()
    }

    private func checkRevision(_ revision: UUID) throws {
        guard sessionRevision == revision else { throw CloudBaseError.sessionChanged }
    }

    private func checkOwner(_ userID: String, revision: UUID) throws {
        try checkRevision(revision)
        guard currentSession?.userID == userID else { throw CloudBaseError.sessionChanged }
    }

    private func send(
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        accessToken: String? = nil,
        prefer: String? = nil
    ) async throws -> Data {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard !environmentID.isEmpty,
              environmentID.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              path.hasPrefix("/"), !path.hasPrefix("//") else { throw CloudBaseError.configuration }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(environmentID).api.tcloudbasegateway.com"
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw CloudBaseError.configuration }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(deviceID, forHTTPHeaderField: "x-device-id")
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        if let prefer, path.hasPrefix("/v1/rdb/rest/") {
            request.setValue(prefer, forHTTPHeaderField: "Prefer")
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await urlSession.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw CloudBaseError.networkUnavailable }
        guard let http = response as? HTTPURLResponse else { throw CloudBaseError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            throw CloudBaseError.remote(status: http.statusCode, code: envelope?.error)
        }
        return data
    }

    private func decodeSession(_ data: Data) throws -> CloudBaseSession {
        guard let token = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !token.accessToken.isEmpty, !token.refreshToken.isEmpty,
              token.expiresIn > 0, token.tokenType?.lowercased() == "bearer" || token.tokenType == nil,
              let userID = token.sub ?? subjectFromJWT(token.accessToken), !userID.isEmpty else {
            throw CloudBaseError.invalidResponse
        }
        return CloudBaseSession(
            userID: userID, accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(token.expiresIn))
        )
    }

    // This reads the server-issued identity only; authorization is enforced by CloudBase/RLS.
    // IDs remain Strings, including those larger than JavaScript's exact integer range.
    private func subjectFromJWT(_ token: String) -> String? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return nil }
        var payload = String(segments[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return (try? JSONDecoder().decode(JWTSubject.self, from: data))?.sub
    }

    private struct SignInBody: Encodable, Sendable {
        let username: String
        let password: String
    }

    private struct RefreshBody: Encodable, Sendable {
        let grantType = "refresh_token"
        let refreshToken: String
        enum CodingKeys: String, CodingKey {
            case grantType = "grant_type"
            case refreshToken = "refresh_token"
        }
    }

    private struct TokenResponse: Decodable, Sendable {
        let tokenType: String?
        let accessToken: String
        let refreshToken: String
        let expiresIn: Int
        let sub: String?
        enum CodingKeys: String, CodingKey {
            case tokenType = "token_type"
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
            case sub
        }
    }

    private struct JWTSubject: Decodable, Sendable { let sub: String }
    private struct ErrorEnvelope: Decodable, Sendable { let error: String? }
}
