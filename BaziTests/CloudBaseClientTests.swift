import Foundation
import Testing
@testable import MyApp

@Suite("CloudBase 原生会话与请求", .serialized)
@MainActor
struct CloudBaseClientTests {
    @Test("用户名登录安全保存会话并保留大整数标识字符串")
    func signInAndExactUserID() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let exactID = "9876543210123456789"
        CloudBaseTestURLProtocol.handle { request in
            #expect(request.url?.path == "/auth/v1/signin")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "apikey") == nil)
            #expect(request.value(forHTTPHeaderField: "Prefer") == nil)
            #expect(request.value(forHTTPHeaderField: "x-device-id")?.isEmpty == false)
            let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as? [String: String]
            #expect(body?["username"] == "test_a")
            #expect(body?["password"] == "synthetic-test-password")
            return .init(data: cloudBaseTestToken(sub: exactID))
        }
        let session = try await fixture.client.signIn(username: " test_a ", password: "synthetic-test-password")
        #expect(session.userID == exactID)
        let saved = try JSONDecoder().decode(CloudBaseSession.self, from: #require(fixture.store.data))
        #expect(saved == session)
        #expect(String(data: try #require(fixture.store.data), encoding: .utf8)?.contains("synthetic-test-password") == false)
    }

    @Test("数字形式的sub不会被转换为可能丢失精度的身份")
    func numericSubjectIsRejected() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        CloudBaseTestURLProtocol.handle { _ in
            .init(data: Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600,"sub":9876543210123456789}"#.utf8))
        }
        await #expect(throws: CloudBaseError.invalidResponse) {
            _ = try await fixture.client.signIn(username: "test_a", password: "synthetic")
        }
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.store.data == nil)
    }

    @Test("安全存储失败不会把账号标记为已登录")
    func failedPersistenceDoesNotAuthenticate() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.store.failWrites = true
        CloudBaseTestURLProtocol.handle { _ in .init(data: cloudBaseTestToken()) }
        await #expect(throws: CloudBaseError.credentialStorage) {
            _ = try await fixture.client.signIn(username: "test_a", password: "synthetic")
        }
        #expect(fixture.client.currentSession == nil)
    }

    @Test("SQL REST使用普通用户Bearer且允许明确的upsert偏好")
    func requestHeaders() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession())
        defer { fixture.cleanup() }
        _ = try await fixture.client.restoreSession()
        CloudBaseTestURLProtocol.handle { request in
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer old-access")
            #expect(request.value(forHTTPHeaderField: "apikey") == nil)
            #expect(request.value(forHTTPHeaderField: "Prefer") == "return=representation,resolution=merge-duplicates")
            #expect(request.url?.host == "test-env.api.tcloudbasegateway.com")
            #expect(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "on_conflict", value: "user_id")])
            return .init(data: Data("[]".utf8))
        }
        _ = try await fixture.client.request(
            method: "POST", path: "/v1/rdb/rest/public_profiles",
            query: [URLQueryItem(name: "on_conflict", value: "user_id")],
            body: Data("{}".utf8), prefer: "return=representation,resolution=merge-duplicates"
        )
    }

    @Test("并行请求共用一次刷新且持久化轮换后的refresh token")
    func refreshIsSingleFlight() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let refreshCount = CloudBaseTestValue(0)
        CloudBaseTestURLProtocol.handle { request in
            switch request.url?.path {
            case "/auth/v1/signin": return .init(data: cloudBaseTestToken(expiresIn: 1))
            case "/auth/v1/token":
                refreshCount.update { $0 += 1 }
                let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as? [String: String]
                #expect(body?["grant_type"] == "refresh_token")
                #expect(body?["refresh_token"] == "refresh-1")
                return .init(data: cloudBaseTestToken(access: "rotated-access", refresh: "rotated-refresh"), delay: 0.05)
            default:
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer rotated-access")
                return .init(data: Data("[]".utf8))
            }
        }
        _ = try await fixture.client.signIn(username: "test_a", password: "synthetic")
        let revision = fixture.client.sessionRevision
        async let first = fixture.client.request(method: "GET", path: "/v1/rdb/rest/public_profiles")
        async let second = fixture.client.request(method: "GET", path: "/v1/rdb/rest/private_birth_data")
        _ = try await (first, second)
        #expect(refreshCount.read() == 1)
        #expect(fixture.client.sessionRevision == revision)
        let saved = try JSONDecoder().decode(CloudBaseSession.self, from: #require(fixture.store.data))
        #expect(saved.refreshToken == "rotated-refresh")
    }

    @Test("401只刷新并重试一次；403不会刷新")
    func boundedUnauthorizedRetry() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession())
        defer { fixture.cleanup() }
        _ = try await fixture.client.restoreSession()
        let requestCount = CloudBaseTestValue(0)
        let refreshCount = CloudBaseTestValue(0)
        CloudBaseTestURLProtocol.handle { request in
            if request.url?.path == "/auth/v1/token" {
                refreshCount.update { $0 += 1 }
                return .init(data: cloudBaseTestToken())
            }
            requestCount.update { $0 += 1 }
            return .init(status: 401, data: Data(#"{"error":"invalid_token"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.sessionExpired) {
            _ = try await fixture.client.request(method: "GET", path: "/v1/rdb/rest/public_profiles")
        }
        #expect(refreshCount.read() == 1)
        #expect(requestCount.read() == 2)
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.store.data == nil)

        fixture.store.data = try JSONEncoder().encode(cloudBaseTestSavedSession())
        fixture.defaults.set(false, forKey: "cloudbase.test-env.sessionInvalidated")
        _ = try await fixture.client.restoreSession()
        CloudBaseTestURLProtocol.handle { _ in
            .init(status: 403, data: Data(#"{"error":"permission_denied"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.remote(status: 403, code: "permission_denied")) {
            _ = try await fixture.client.request(method: "GET", path: "/v1/rdb/rest/public_profiles")
        }
        #expect(refreshCount.read() == 1)
        #expect(fixture.client.currentSession != nil)
    }

    @Test("恢复期间网络故障保留Keychain，明确无效refresh token才清除")
    func restoreFailurePreservesCredentials() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession(expired: true))
        defer { fixture.cleanup() }
        let original = fixture.store.data
        CloudBaseTestURLProtocol.handle { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: CloudBaseError.networkUnavailable) {
            _ = try await fixture.client.restoreSession()
        }
        #expect(fixture.store.data == original)
        #expect(fixture.client.currentSession == nil)
        CloudBaseTestURLProtocol.handle { _ in
            .init(status: 400, data: Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.sessionExpired) {
            _ = try await fixture.client.restoreSession()
        }
        #expect(fixture.store.data == nil)
    }

    @Test("刷新返回其他用户时拒绝覆盖原始会话")
    func refreshMustKeepSubject() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession(expired: true))
        defer { fixture.cleanup() }
        let original = fixture.store.data
        CloudBaseTestURLProtocol.handle { _ in .init(data: cloudBaseTestToken(sub: "other-user")) }
        await #expect(throws: CloudBaseError.invalidResponse) {
            _ = try await fixture.client.restoreSession()
        }
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.store.data == original)
    }

    @Test("登出时迟到的刷新不得重新写入会话")
    func signOutWinsOverRefresh() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession(expired: true))
        defer { fixture.cleanup() }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        CloudBaseTestURLProtocol.handle { request in
            if request.url?.path == "/auth/v1/token" {
                continuation.yield(())
                return .init(data: cloudBaseTestToken(), delay: 0.1)
            }
            return .init(data: Data("{}".utf8))
        }
        let restore = Task { @MainActor in try await fixture.client.restoreSession() }
        for await _ in stream { break }
        let revision = fixture.client.sessionRevision
        await fixture.client.signOut()
        #expect(fixture.client.sessionRevision != revision)
        do {
            _ = try await restore.value
            Issue.record("已注销的恢复操作不应成功")
        } catch {
            #expect(error as? CloudBaseError == .sessionChanged)
        }
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.store.data == nil)
        #expect(try await fixture.client.restoreSession() == nil)
        continuation.finish()
    }

    @Test("账号切换后旧用户请求的响应被拒绝")
    func accountSwitchRejectsOldResponse() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession())
        defer { fixture.cleanup() }
        _ = try await fixture.client.restoreSession()
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        CloudBaseTestURLProtocol.handle { request in
            if request.url?.path == "/auth/v1/signin" {
                return .init(data: cloudBaseTestToken(sub: "user-b"))
            }
            continuation.yield(())
            return .init(data: Data("[]".utf8), delay: 0.1)
        }
        let oldRequest = Task { @MainActor in
            try await fixture.client.request(method: "GET", path: "/v1/rdb/rest/public_profiles")
        }
        for await _ in stream { break }
        _ = try await fixture.client.signIn(username: "test_b", password: "synthetic")
        do {
            _ = try await oldRequest.value
            Issue.record("旧账号响应不应作为当前账号数据返回")
        } catch {
            #expect(error as? CloudBaseError == .sessionChanged)
        }
        #expect(fixture.client.currentSession?.userID == "user-b")
        continuation.finish()
    }

    @Test("即使Keychain删除失败也不会恢复已主动退出的会话")
    func failedDeletionCannotRestoreSignedOutSession() async throws {
        let fixture = makeFixture(saved: cloudBaseTestSavedSession())
        defer { fixture.cleanup() }
        _ = try await fixture.client.restoreSession()
        fixture.store.failDeletes = true
        CloudBaseTestURLProtocol.handle { request in
            #expect(request.url?.path == "/auth/v1/user/signout")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer old-access")
            throw URLError(.notConnectedToInternet)
        }
        await fixture.client.signOut()
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.store.data != nil)
        #expect(try await fixture.client.restoreSession() == nil)
    }

    private func makeFixture(saved: CloudBaseSession? = nil) -> Fixture {
        let suite = "CloudBaseClientTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = CloudBaseTestSessionStore()
        if let saved { store.data = try? JSONEncoder().encode(saved) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CloudBaseTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return Fixture(
            client: CloudBaseClient(environmentID: "test-env", urlSession: session, sessionStore: store, defaults: defaults),
            store: store, defaults: defaults, suite: suite, session: session
        )
    }

    private struct Fixture {
        let client: CloudBaseClient
        let store: CloudBaseTestSessionStore
        let defaults: UserDefaults
        let suite: String
        let session: URLSession

        func cleanup() {
            session.invalidateAndCancel()
            defaults.removePersistentDomain(forName: suite)
        }
    }
}

@MainActor
final class CloudBaseTestSessionStore: CloudBaseSessionStore {
    var data: Data?
    var failWrites = false
    var failDeletes = false
    func read() throws -> Data? { data }
    func write(_ data: Data) throws {
        if failWrites { throw CloudBaseError.credentialStorage }
        self.data = data
    }
    func remove() throws {
        if failDeletes { throw CloudBaseError.credentialStorage }
        data = nil
    }
}

func cloudBaseTestSavedSession(expired: Bool = false) -> CloudBaseSession {
    CloudBaseSession(
        userID: "9876543210123456789", accessToken: "old-access", refreshToken: "old-refresh",
        expiresAt: Date().addingTimeInterval(expired ? -60 : 3600)
    )
}

func cloudBaseTestToken(
    sub: String = "9876543210123456789", access: String = "access-1",
    refresh: String = "refresh-1", expiresIn: Int = 3600
) -> Data {
    try! JSONSerialization.data(withJSONObject: [
        "token_type": "Bearer", "access_token": access, "refresh_token": refresh,
        "expires_in": expiresIn, "sub": sub
    ])
}

func cloudBaseTestRequestBody(_ request: URLRequest) -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(contentsOf: buffer.prefix(count))
    }
    return data
}

final class CloudBaseTestValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func read() -> Value { lock.withLock { value } }
    func update(_ body: (inout Value) -> Void) { lock.withLock { body(&value) } }
}

final class CloudBaseTestURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status = 200
        var data: Data
        var delay: TimeInterval = 0
    }
    private static let handlers = CloudBaseTestValue<[String: @Sendable (URLRequest) throws -> Response]>([:])
    private let stopped = CloudBaseTestValue(false)
    static func handle(host: String = "test-env.api.tcloudbasegateway.com", _ action: @escaping @Sendable (URLRequest) throws -> Response) {
        handlers.update { $0[host] = action }
    }
    static func removeHandler(host: String) {
        handlers.update { _ = $0.removeValue(forKey: host) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let host = request.url?.host, let action = Self.handlers.read()[host] else { throw URLError(.badServerResponse) }
            let result = try action(request)
            DispatchQueue.global().asyncAfter(deadline: .now() + result.delay) { [self] in
                guard !stopped.read() else { return }
                let response = HTTPURLResponse(url: request.url!, statusCode: result.status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: result.data)
                client?.urlProtocolDidFinishLoading(self)
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() { stopped.update { $0 = true } }
}
