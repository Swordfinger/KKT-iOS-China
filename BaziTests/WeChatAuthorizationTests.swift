import Foundation
import Testing
@testable import MyApp

@Suite("微信 SDK 回调与取消", .serialized)
@MainActor
struct WeChatAuthorizationTests {
    private let configuration = WeChatConfiguration(
        appID: "wx0123456789abcdef", universalLink: URL(string: "https://login.example.com/wechat/"))

    @Test("只有匹配 state 的成功回调可以兑换 code，重复回调无效")
    func validCallback() async throws {
        let driver = Driver()
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver)
        let login = Task { @MainActor in try await authorizer.authorize() }
        let state = try await waitForState(driver)
        #expect(!state.isEmpty)
        authorizer.receive(code: "one-time-code", state: state, errorCode: 0)
        #expect(try await login.value == "one-time-code")
        authorizer.receive(code: "duplicate", state: state, errorCode: 0)
        authorizer.cancel()
        #expect(driver.requestCount == 1)
    }

    @Test("state 不匹配时拒绝回调")
    func wrongState() async throws {
        let driver = Driver()
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver)
        let login = Task { @MainActor in try await authorizer.authorize() }
        _ = try await waitForState(driver)
        authorizer.receive(code: "injected-code", state: "different-state", errorCode: 0)
        await #expect(throws: WeChatAuthorizationError.invalidCallback) { _ = try await login.value }
    }

    @Test("取消之后，迟到的授权不会完成登录", arguments: [false, true])
    func cancelledAuthorization(cancelTask: Bool) async throws {
        let driver = Driver()
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver)
        let login = Task { @MainActor in try await authorizer.authorize() }
        let state = try await waitForState(driver)
        if cancelTask { login.cancel() } else { authorizer.cancel() }
        await #expect(throws: CancellationError.self) { _ = try await login.value }
        authorizer.receive(code: "late-code", state: state, errorCode: 0)
        #expect(driver.requestCount == 1)
    }

    @Test("拒绝或空 code 不会作为成功登录", arguments: [Int32(-4), Int32(0)])
    func refusedAuthorization(errorCode: Int32) async throws {
        let driver = Driver()
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver)
        let login = Task { @MainActor in try await authorizer.authorize() }
        let state = try await waitForState(driver)
        authorizer.receive(code: nil, state: state, errorCode: errorCode)
        await #expect(throws: errorCode == 0 ? WeChatAuthorizationError.invalidCallback : .denied) {
            _ = try await login.value
        }
    }

    @Test("配置缺失、未安装微信、SDK 打开失败和超时均有明确错误")
    func unavailableSDK() async throws {
        let driver = Driver()
        let unconfigured = NativeWeChatAuthorizer(configuration: .init(appID: "", universalLink: nil), driver: driver)
        await #expect(throws: WeChatAuthorizationError.configuration) { _ = try await unconfigured.authorize() }
        #expect(driver.requestCount == 0)
        driver.isInstalled = false
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver, timeout: .milliseconds(30))
        await #expect(throws: WeChatAuthorizationError.notInstalled) { _ = try await authorizer.authorize() }
        driver.isInstalled = true
        driver.isSupported = false
        await #expect(throws: WeChatAuthorizationError.unsupported) { _ = try await authorizer.authorize() }
        driver.isSupported = true
        driver.sendSucceeds = false
        await #expect(throws: WeChatAuthorizationError.launchFailed) { _ = try await authorizer.authorize() }
        driver.sendSucceeds = true
        await #expect(throws: WeChatAuthorizationError.timedOut) { _ = try await authorizer.authorize() }
    }

    @Test("待授权时不启动第二个微信请求")
    func concurrentAuthorization() async throws {
        let driver = Driver()
        let authorizer = NativeWeChatAuthorizer(configuration: configuration, driver: driver)
        let login = Task { @MainActor in try await authorizer.authorize() }
        _ = try await waitForState(driver)
        await #expect(throws: WeChatAuthorizationError.busy) { _ = try await authorizer.authorize() }
        authorizer.cancel()
        _ = try? await login.value
        #expect(driver.requestCount == 1)
    }

    @Test("Universal Link 必须是无查询参数的 HTTPS 地址")
    func configurationValidation() {
        #expect(configuration.isValid)
        for link in ["http://login.example.com/wechat/", "https://login.example.com/wechat", "https://user:secret@login.example.com/", "https://login.example.com/?code=1"] {
            #expect(!WeChatConfiguration(appID: configuration.appID, universalLink: URL(string: link)).isValid)
        }
    }

    private func waitForState(_ driver: Driver) async throws -> String {
        for _ in 0..<200 {
            if let state = driver.state { return state }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WeChatAuthorizationError.timedOut
    }

    private final class Driver: WeChatSDKDriving {
        var isInstalled = true
        var isSupported = true
        var sendSucceeds = true
        var state: String?
        var requestCount = 0
        func register(appID: String, universalLink: String) -> Bool { true }
        func sendAuthorization(state: String, completion: @escaping @MainActor (Bool) -> Void) {
            self.state = state
            requestCount += 1
            completion(sendSucceeds)
        }
    }
}
