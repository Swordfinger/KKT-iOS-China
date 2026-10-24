import Foundation
import Testing
@testable import MyApp

@Suite("CloudBase 账户在应用中的生命周期", .serialized)
@MainActor
struct CloudBaseAppStoreTests {
    @Test("完整云端资料恢复到本人账号，不混入演示候选、喜欢或聊天")
    func restoreCompleteAccount() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.installProfileResponses()
        await fixture.store.restoreCloudSessionIfNeeded()

        #expect(fixture.store.isSignedIn)
        #expect(fixture.store.isCloudAccount)
        #expect(fixture.store.currentUserID == fixture.userID)
        #expect(fixture.store.onboardingStep == .complete)
        #expect(fixture.store.selectedTab == .account)
        #expect(!fixture.store.demoMode)
        #expect(fixture.store.draft.nickname == "云端本人")
        #expect(fixture.store.draft.introduction == "仅来自本人云端资料")
        #expect(fixture.store.draft.goal == .marriage)
        #expect(fixture.store.draft.interests == ["阅读", "摄影"])
        #expect(!fixture.store.culturalProfile.pillars.isEmpty)
        #expect(fixture.store.candidates.isEmpty)
        #expect(fixture.store.conversations.isEmpty)
        #expect(fixture.store.incomingLikeRecords.isEmpty)
        #expect(!fixture.store.discoverHasMore)
        #expect(!fixture.store.incomingLikesHasMore)
        #expect(fixture.store.networkError == nil)
    }

    @Test("仅基本资料存在时保留已填内容并进入资料补全")
    func restorePartialAccount() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.installProfileResponses(birth: Data("[]".utf8))
        await fixture.store.restoreCloudSessionIfNeeded()

        #expect(fixture.store.isSignedIn)
        #expect(fixture.store.isCloudAccount)
        #expect(fixture.store.onboardingStep == .profile)
        #expect(fixture.store.draft.nickname == "云端本人")
        #expect(fixture.store.draft.introduction == "仅来自本人云端资料")
        #expect(fixture.store.culturalProfile.pillars.isEmpty)
        #expect(fixture.store.canCompleteProfile)
        #expect(fixture.store.candidates.isEmpty)
    }

    @Test("出生数据已存在但昵称或当前城市缺失时仍要求补全")
    func incompletePublicProfileCannotSkipOnboarding() async throws {
        for missingNickname in [true, false] {
            let fixture = try makeFixture()
            defer { fixture.cleanup() }
            var profile = try #require(JSONSerialization.jsonObject(with: fixture.profileData) as? [[String: Any]])
            if missingNickname { profile[0]["nickname"] = "   " }
            else { profile[0]["current_city_id"] = NSNull() }
            let data = try JSONSerialization.data(withJSONObject: profile)
            fixture.installProfileResponses(profile: data)
            await fixture.store.restoreCloudSessionIfNeeded()

            #expect(fixture.store.isSignedIn)
            #expect(fixture.store.onboardingStep == .profile)
            #expect(!fixture.store.canCompleteProfile)
            #expect(fixture.store.culturalProfile.pillars.isEmpty)
        }
    }

    @Test("读取云端资料期间退出，迟到的响应不会再次呈现账号")
    func signOutDuringProfileLoad() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        let profileData = fixture.profileData
        let birthData = fixture.birthData
        CloudBaseTestURLProtocol.handle(host: fixture.host) { request in
            switch request.url?.path {
            case "/v1/rdb/rest/public_profiles":
                continuation.yield(())
                return .init(data: profileData, delay: 0.1)
            case "/v1/rdb/rest/private_birth_data": return .init(data: birthData)
            default: return .init(data: Data("{}".utf8))
            }
        }
        let restore = Task { @MainActor in await fixture.store.restoreCloudSessionIfNeeded() }
        for await _ in stream { break }
        fixture.store.signOut()
        await restore.value
        await waitForSignOut(fixture.store)

        #expect(!fixture.store.isSignedIn)
        #expect(!fixture.store.isCloudAccount)
        #expect(fixture.store.currentUserID == "signed-out")
        #expect(fixture.store.onboardingStep == .welcome)
        #expect(fixture.store.publicProfile == .empty)
        #expect(fixture.store.culturalProfile.pillars.isEmpty)
        #expect(fixture.client.currentSession == nil)
        #expect(fixture.keychain.data == nil)
    }

    @Test("保存简介期间退出，迟到的保存响应不会修改已退出的界面")
    func signOutDuringProfileSave() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.installProfileResponses()
        await fixture.store.restoreCloudSessionIfNeeded()
        #expect(fixture.store.isCloudAccount)
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        defer { continuation.finish() }
        var profiles = try #require(JSONSerialization.jsonObject(with: fixture.profileData) as? [[String: Any]])
        profiles[0]["introduction"] = "稍后才返回的简介"
        let savedResponse = try JSONSerialization.data(withJSONObject: profiles)
        CloudBaseTestURLProtocol.handle(host: fixture.host) { request in
            if request.httpMethod == "PATCH" {
                continuation.yield(())
                return .init(data: savedResponse, delay: 0.1)
            }
            return .init(data: Data("{}".utf8))
        }
        let save = Task { @MainActor in
            await fixture.store.saveIntroductionToAccount("稍后才返回的简介")
        }
        for await _ in stream { break }
        fixture.store.signOut()
        #expect(await save.value == false)
        await waitForSignOut(fixture.store)

        #expect(!fixture.store.isSignedIn)
        #expect(fixture.store.onboardingStep == .welcome)
        #expect(fixture.store.publicProfile == .empty)
        #expect(fixture.store.draft.introduction != "稍后才返回的简介")
        #expect(fixture.store.toastMessage == nil)
        #expect(!fixture.store.isProfileSaving)
    }

    @Test("明确的会话失效回到登录并清除当前资料")
    func expiredSessionReturnsToLogin() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.installProfileResponses()
        await fixture.store.restoreCloudSessionIfNeeded()
        #expect(fixture.store.isSignedIn)
        CloudBaseTestURLProtocol.handle(host: fixture.host) { request in
            if request.url?.path == "/auth/v1/token" {
                return .init(status: 400, data: Data(#"{"error":"invalid_grant"}"#.utf8))
            }
            return .init(status: 401, data: Data(#"{"error":"invalid_token"}"#.utf8))
        }
        #expect(await fixture.store.saveIntroductionToAccount("不能保存的修改") == false)

        #expect(!fixture.store.isSignedIn)
        #expect(!fixture.store.isCloudAccount)
        #expect(fixture.store.currentUserID == "signed-out")
        #expect(fixture.store.onboardingStep == .welcome)
        #expect(fixture.store.publicProfile == .empty)
        #expect(fixture.store.culturalProfile.pillars.isEmpty)
        #expect(fixture.store.networkError?.contains("登录已过期") == true)
        #expect(fixture.client.currentSession == nil)
    }

    @Test("网络故障与403保留当前账号及已有资料，允许重试")
    func recoverableErrorsKeepAccount() async throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }
        fixture.installProfileResponses()
        await fixture.store.restoreCloudSessionIfNeeded()
        let originalIntroduction = fixture.store.draft.introduction
        CloudBaseTestURLProtocol.handle(host: fixture.host) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await fixture.store.saveIntroductionToAccount("暂时无法保存") == false)
        assertAccountUnchanged(fixture, introduction: originalIntroduction)

        CloudBaseTestURLProtocol.handle(host: fixture.host) { _ in
            .init(status: 403, data: Data(#"{"error":"permission_denied"}"#.utf8))
        }
        #expect(await fixture.store.saveIntroductionToAccount("权限拒绝的修改") == false)
        assertAccountUnchanged(fixture, introduction: originalIntroduction)
        #expect(fixture.store.toastMessage?.isEmpty == false)
    }

    private func assertAccountUnchanged(_ fixture: Fixture, introduction: String) {
        #expect(fixture.store.isSignedIn)
        #expect(fixture.store.isCloudAccount)
        #expect(fixture.store.currentUserID == fixture.userID)
        #expect(fixture.store.onboardingStep == .complete)
        #expect(fixture.store.draft.introduction == introduction)
        #expect(fixture.store.publicProfile.introduction == introduction)
        #expect(fixture.client.currentSession != nil)
        #expect(!fixture.store.isProfileSaving)
    }

    private func waitForSignOut(_ store: AppStore) async {
        for _ in 0..<100 {
            if !store.isLoading { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("模拟登出请求未在预期时间内结束")
    }

    private func makeFixture() throws -> Fixture {
        let suffix = UUID().uuidString.lowercased()
        let environmentID = "store-\(suffix)"
        let host = "\(environmentID).api.tcloudbasegateway.com"
        let userID = "cloud-user-\(suffix)"
        let suite = "CloudBaseAppStoreTests.\(suffix)"
        let defaults = UserDefaults(suiteName: suite)!
        let keychain = CloudBaseTestSessionStore()
        keychain.data = try JSONEncoder().encode(CloudBaseSession(
            userID: userID, accessToken: "synthetic-access", refreshToken: "synthetic-refresh",
            expiresAt: Date().addingTimeInterval(3600)
        ))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CloudBaseTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = CloudBaseClient(environmentID: environmentID, urlSession: session, sessionStore: keychain, defaults: defaults)
        let records = try CloudBaseProfileMapping.records(draft: completeDraft(), userID: userID)
        let profileData = try JSONEncoder().encode([records.profile])
        let birthData = try JSONEncoder().encode([records.birth])
        return Fixture(
            store: AppStore(cloudClient: client, defaults: defaults), client: client, keychain: keychain,
            session: session, defaults: defaults, suite: suite, host: host, userID: userID,
            profileData: profileData, birthData: birthData
        )
    }

    private func completeDraft() -> UserDraft {
        var draft = UserDraft()
        draft.nickname = "云端本人"
        draft.introduction = "仅来自本人云端资料"
        draft.cityID = "GN-1796236"
        draft.city = "上海"
        draft.birthCityID = "GN-1796236"
        draft.birthCity = "上海"
        draft.timeZoneID = "Asia/Shanghai"
        draft.interests = ["阅读", "摄影"]
        draft.goal = .marriage
        draft.birthYear = 1988
        draft.birthMonth = 2
        draft.birthDay = 15
        draft.birthHour = 10
        draft.birthMinute = 30
        draft.birthSecond = 0
        return draft
    }

    private struct Fixture {
        let store: AppStore
        let client: CloudBaseClient
        let keychain: CloudBaseTestSessionStore
        let session: URLSession
        let defaults: UserDefaults
        let suite: String
        let host: String
        let userID: String
        let profileData: Data
        let birthData: Data

        func installProfileResponses(profile: Data? = nil, birth: Data? = nil) {
            let profileData = profile ?? self.profileData
            let birthData = birth ?? self.birthData
            CloudBaseTestURLProtocol.handle(host: host) { request in
                switch request.url?.path {
                case "/v1/rdb/rest/public_profiles": return .init(data: profileData)
                case "/v1/rdb/rest/private_birth_data": return .init(data: birthData)
                default: return .init(data: Data("{}".utf8))
                }
            }
        }

        func cleanup() {
            session.invalidateAndCancel()
            CloudBaseTestURLProtocol.removeHandler(host: host)
            defaults.removePersistentDomain(forName: suite)
        }
    }
}
