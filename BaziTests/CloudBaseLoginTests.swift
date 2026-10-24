import Foundation
import Testing
@testable import MyApp

@Suite("CloudBase 三种登录", .serialized)
@MainActor
struct CloudBaseLoginTests {
    @Test("手机号码采用 CloudBase 的 +86 空格格式")
    func phoneNormalization() throws {
        for input in ["13800138000", "+86 13800138000", " 138-0013-8000 "] {
            #expect(try CloudBasePhoneNumber.normalize(input) == "+86 13800138000")
        }
        for input in ["", "+1 6045551234", "12345678901", "１３８００１３８０００", "13800138000x"] {
            #expect(throws: CloudBaseError.invalidPhoneNumber) { try CloudBasePhoneNumber.normalize(input) }
        }
    }

    @Test("短信发送、验证、登录分三步，授权凭据只进入 Keychain")
    func phoneLoginAndRestore() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let paths = CloudBaseTestValue<[String]>([])
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            let path = request.url!.path
            paths.update { $0.append(path) }
            let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as? [String: String]
            switch path {
            case "/auth/v1/verification":
                #expect(body == ["phone_number": "+86 13800138000", "target": "USER"])
                return .init(data: Data(#"{"verification_id":"sms-challenge","expires_in":600,"is_user":true}"#.utf8))
            case "/auth/v1/verification/verify":
                #expect(body == ["verification_id": "sms-challenge", "verification_code": "123456"])
                return .init(data: Data(#"{"verification_token":"sms-token","expires_in":300}"#.utf8))
            case "/auth/v1/signin":
                #expect(body == ["verification_token": "sms-token"])
                return .init(data: cloudBaseTestToken())
            case "/auth/v1/user/signout": return .init(data: Data("{}".utf8))
            default: throw URLError(.badURL)
            }
        }
        let challenge = try await f.client.requestPhoneCode(phoneNumber: "13800138000")
        #expect(challenge.resendAfter.timeIntervalSinceNow > 55)
        #expect(challenge.expiresAt.timeIntervalSinceNow > 590)
        let session = try await f.client.signIn(phoneChallenge: challenge, code: "123456")
        #expect(session.signInMethod == .phone)
        #expect(paths.read() == ["/auth/v1/verification", "/auth/v1/verification/verify", "/auth/v1/signin"])
        let saved = String(data: try #require(f.keychain.data), encoding: .utf8)!
        #expect(!saved.contains("sms-token") && !saved.contains("sms-challenge") && !saved.contains("123456"))
        let restarted = CloudBaseClient(environmentID: f.environment, urlSession: f.session, sessionStore: f.keychain, defaults: f.defaults)
        #expect(try await restarted.restoreSession()?.signInMethod == .phone)
        await restarted.signOut()
        #expect(f.keychain.data == nil)
    }

    @Test("验证码过期或格式错误时不会向服务端请求")
    func invalidPhoneChallenges() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        CloudBaseTestURLProtocol.handle(host: f.host) { _ in
            Issue.record("无效输入不应发送请求")
            throw URLError(.badURL)
        }
        await #expect(throws: CloudBaseError.verificationExpired) {
            _ = try await f.client.signIn(phoneChallenge: challenge(expired: true), code: "123456")
        }
        for code in ["12345", "1234567", "１２３４５６", "abcdef"] {
            await #expect(throws: CloudBaseError.invalidVerificationCode) {
                _ = try await f.client.signIn(phoneChallenge: challenge(), code: code)
            }
        }
        #expect(f.client.currentSession == nil)
        #expect(f.keychain.data == nil)
    }

    @Test("错误短信不进入换取会话阶段")
    func wrongSMSCode() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            #expect(request.url?.path == "/auth/v1/verification/verify")
            return .init(status: 400, data: Data(#"{"error":"invalid_verification_code"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.remote(status: 400, code: "invalid_verification_code")) {
            _ = try await f.client.signIn(phoneChallenge: challenge(), code: "123456")
        }
        #expect(f.keychain.data == nil)
    }

    @Test("微信 code 只交给 wx_open，由 CloudBase 换取会话")
    func weChatExchangeAndRefresh() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let paths = CloudBaseTestValue<[String]>([])
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            let path = request.url!.path
            paths.update { $0.append(path) }
            let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as? [String: Any]
            switch path {
            case "/auth/v1/provider/token":
                #expect(body?["provider_id"] as? String == "wx_open")
                #expect(body?["provider_code"] as? String == "wechat-one-time-code")
                #expect(body?["openid"] == nil && body?["app_secret"] == nil)
                return .init(data: Data(#"{"provider_token":"provider-temporary","expires_in":300}"#.utf8))
            case "/auth/v1/signin/with/provider":
                #expect(body?["provider_token"] as? String == "provider-temporary")
                #expect(body?["force_disable_sign_up"] as? Bool == false)
                #expect(body?["sync_profile"] as? Bool == false)
                return .init(data: cloudBaseTestToken(expiresIn: 1))
            case "/auth/v1/token": return .init(data: cloudBaseTestToken(access: "refreshed"))
            default:
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer refreshed")
                return .init(data: Data("[]".utf8))
            }
        }
        let session = try await f.client.signIn(weChatCode: "wechat-one-time-code")
        #expect(session.signInMethod == .weChat)
        #expect(paths.read() == ["/auth/v1/provider/token", "/auth/v1/signin/with/provider"])
        let saved = String(data: try #require(f.keychain.data), encoding: .utf8)!
        #expect(!saved.contains("wechat-one-time-code") && !saved.contains("provider-temporary"))
        _ = try await f.client.request(method: "GET", path: "/v1/rdb/rest/public_profiles")
        #expect(f.client.currentSession?.signInMethod == .weChat)
    }

    @Test("微信服务端任一步骤失败都不会产生登录", arguments: [false, true])
    func failedWeChatExchange(failSecondStep: Bool) async throws {
        let f = Fixture()
        defer { f.cleanup() }
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            if failSecondStep, request.url?.path == "/auth/v1/provider/token" {
                return .init(data: Data(#"{"provider_token":"provider-temp","expires_in":300}"#.utf8))
            }
            return .init(status: 400, data: Data(#"{"error":"provider_not_enabled"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.remote(status: 400, code: "provider_not_enabled")) {
            _ = try await f.client.signIn(weChatCode: "code")
        }
        #expect(f.client.currentSession == nil && f.keychain.data == nil)
    }

    @Test("退出阻断短信和微信的两步登录", arguments: [false, true])
    func signOutStopsTwoStepLogin(weChat: Bool) async throws {
        let f = Fixture()
        defer { f.cleanup() }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            #expect(request.url?.path == (weChat ? "/auth/v1/provider/token" : "/auth/v1/verification/verify"))
            continuation.yield(())
            let response = weChat ? #"{"provider_token":"provider-temp","expires_in":300}"# : #"{"verification_token":"sms-temp","expires_in":300}"#
            return .init(data: Data(response.utf8), delay: 0.1)
        }
        let login = Task { @MainActor in
            if weChat { return try await f.client.signIn(weChatCode: "code") }
            return try await f.client.signIn(phoneChallenge: challenge(), code: "123456")
        }
        for await _ in stream { break }
        await f.client.signOut()
        await #expect(throws: CloudBaseError.sessionChanged) { _ = try await login.value }
        #expect(f.client.currentSession == nil && f.keychain.data == nil)
    }

    @Test("验证码图片由用户输入，验证后令牌放在请求头")
    func captchaExchange() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            switch request.url?.path {
            case "/auth/v1/captcha/data":
                return .init(data: Data(#"{"type":"image","data":"data:image/png;base64,aW1hZ2U=","token":"image-token","expires_in":300}"#.utf8))
            case "/auth/v1/captcha/data/verify":
                let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as? [String: String]
                #expect(body == ["token": "image-token", "key": "ABCD"])
                return .init(data: Data(#"{"captcha_token":"human-token","expires_in":60}"#.utf8))
            case "/auth/v1/verification":
                #expect(request.value(forHTTPHeaderField: "x-captcha-token") == "human-token")
                return .init(data: Data(#"{"verification_id":"sms","expires_in":600}"#.utf8))
            default:
                #expect(request.url?.path == "/auth/v1/signin")
                #expect(request.value(forHTTPHeaderField: "x-captcha-token") == "human-token")
                return .init(data: cloudBaseTestToken())
            }
        }
        let captcha = try await f.client.requestCaptcha()
        #expect(captcha.imageData == Data("image".utf8))
        let token = try await f.client.verifyCaptcha(captcha, answer: " ABCD ")
        _ = try await f.client.requestPhoneCode(phoneNumber: "13800138000", captchaToken: token)
        _ = try await f.client.signIn(username: "test", password: "synthetic", captchaToken: token)
    }

    @Test("人机验证过期不得继续请求")
    func expiredCaptcha() async throws {
        let f = Fixture()
        defer { f.cleanup() }
        await #expect(throws: CloudBaseError.verificationExpired) {
            _ = try await f.client.verifyCaptcha(.init(token: "expired", imageData: Data(), expiresAt: .distantPast), answer: "ABCD")
        }
        #expect(CloudBaseError.remote(status: 400, code: "captcha_required").requiresCaptcha)
    }

    @Test("三种方式都呈现真实云账号并清除演示数据", arguments: CloudBaseSignInMethod.allLoginMethods)
    func appStoreLogin(method: CloudBaseSignInMethod) async throws {
        let f = Fixture()
        defer { f.cleanup() }
        CloudBaseTestURLProtocol.handle(host: f.host) { request in
            switch request.url?.path {
            case "/auth/v1/provider/token": return .init(data: Data(#"{"provider_token":"wx","expires_in":300}"#.utf8))
            case "/auth/v1/verification/verify": return .init(data: Data(#"{"verification_token":"sms","expires_in":300}"#.utf8))
            case "/auth/v1/signin", "/auth/v1/signin/with/provider": return .init(data: cloudBaseTestToken())
            default: return .init(data: Data("[]".utf8))
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(cloudClient: f.client, defaults: f.defaults,
                             profileRepository: LocalProfileRepository(rootURL: root),
                             weChatAuthorizer: ImmediateWeChatAuthorizer())
        switch method {
        case .username: #expect(await store.signInWithAccount(username: "test", password: "synthetic"))
        case .phone: #expect(await store.signInWithPhone(challenge: challenge(), code: "123456"))
        case .weChat:
            store.signInWithWeChat()
            for _ in 0..<200 {
                if store.isSignedIn || store.networkError != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        #expect(store.isSignedIn && store.isCloudAccount && !store.demoMode)
        #expect(store.onboardingStep == .profile)
        #expect(store.candidates.isEmpty && store.conversations.isEmpty)
        #expect(f.client.currentSession?.signInMethod == method)
        store.signOut()
        for _ in 0..<200 {
            if !store.isLoading { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!store.isSignedIn && f.keychain.data == nil)
    }

    private func challenge(expired: Bool = false) -> CloudBasePhoneChallenge {
        .init(phoneNumber: "+86 13800138000", verificationID: "sms-challenge",
              expiresAt: Date().addingTimeInterval(expired ? -1 : 600), resendAfter: .distantPast)
    }

    @MainActor
    private struct Fixture {
        let environment = "login-tests-\(UUID().uuidString.lowercased())"
        let suite = "CloudBaseLoginTests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let keychain = CloudBaseTestSessionStore()
        let session: URLSession
        let client: CloudBaseClient
        var host: String { "\(environment).api.tcloudbasegateway.com" }
        init() {
            defaults = UserDefaults(suiteName: suite)!
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [CloudBaseTestURLProtocol.self]
            session = URLSession(configuration: configuration)
            client = CloudBaseClient(environmentID: environment, urlSession: session, sessionStore: keychain, defaults: defaults)
        }
        func cleanup() {
            session.invalidateAndCancel()
            defaults.removePersistentDomain(forName: suite)
            CloudBaseTestURLProtocol.removeHandler(host: host)
        }
    }
}

private extension CloudBaseSignInMethod {
    static var allLoginMethods: [Self] { [.username, .phone, .weChat] }
}

@MainActor
private struct ImmediateWeChatAuthorizer: WeChatAuthorizing {
    func authorize() async throws -> String { "synthetic-sdk-code" }
    func cancel() {}
}
