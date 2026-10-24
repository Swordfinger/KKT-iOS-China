import Foundation
import Testing
import UIKit
@testable import MyApp

@Suite("整合后的入门、恢复与账号隔离", .serialized)
@MainActor
struct AccountIntegrationTests {
    @Test("农历闰二月在表单提交时转换，年龄不会使用旧公历日期")
    func lunarInputUsesConvertedDateForAge() throws {
        var draft = validDraft()
        draft.calendarKind = .lunar
        draft.lunarYear = 2023
        draft.lunarMonth = 2
        draft.lunarDay = 1
        draft.lunarLeapMonth = true
        let normalized = try BirthInput.capture(draft)
        #expect(normalized.birthYear == 2023)
        #expect(normalized.birthMonth == 3)
        #expect(normalized.birthDay == 22)
        #expect(!BirthInput.isAdult(normalized))
        #expect(normalized.lunarYear == 2023)
        draft.lunarMonth = 1
        #expect(throws: BaziCalculationError.invalidLunarDate) { try BirthInput.capture(draft) }
    }

    @Test("农历成年人可以通过实际AppStore入门流程")
    func lunarOnboardingCompletes() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.makeStore()
        store.draft = validDraft()
        store.draft.calendarKind = .lunar
        store.draft.lunarYear = 1990
        store.draft.lunarMonth = 1
        store.draft.lunarDay = 1
        store.onboardingStep = .birth
        store.completeBirthSetup()
        #expect(store.onboardingStep == .complete)
        #expect(store.culturalProfile.pillars.count == 4)
        #expect(store.toastMessage == nil)
    }

    @Test("重复出生时间可选择两次出现并继续入门")
    func repeatedBirthTimeCanBeResolved() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.makeStore()
        store.draft = validDraft(year: 2005, month: 10, day: 30, hour: 1, minute: 30)
        store.draft.timeZoneID = "America/New_York"
        store.onboardingStep = .birth
        store.completeBirthSetup()
        #expect(store.onboardingStep == .birth)
        #expect(store.toastMessage == BaziCalculationError.repeatedLocalTimeRequiresSelection.errorDescription)
        store.toastMessage = nil
        store.draft.repeatedTimeResolution = .firstOccurrence
        store.completeBirthSetup()
        #expect(store.onboardingStep == .complete)
        let first = try BaziEngine.calculate(draft: store.draft)
        store.draft.repeatedTimeResolution = .secondOccurrence
        let second = try BaziEngine.calculate(draft: store.draft)
        #expect(first.diagnostics.historicalOffsetSeconds - second.diagnostics.historicalOffsetSeconds == 3600)
    }

    @Test("演示资料、喜欢、文字会话重启恢复，主动退出后不会自动登录")
    func demoRelaunchAndExplicitSignOut() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.makeStore()
        store.signInForDemo()
        await waitUntil { !store.isLoading }
        store.draft = validDraft()
        store.completeBirthSetup()
        let candidate = try #require(store.candidates.first)
        store.upsertIncomingLike(from: candidate.id)
        store.expressInterest(in: candidate)
        let conversation = try #require(store.conversations.first)
        store.sendMessage("保留这条真实输入的本地文字", in: conversation.id)
        await waitUntil { store.conversations.first?.messages.last?.delivery == .sent }

        let relaunched = fixture.makeStore()
        await relaunched.restoreCloudSessionIfNeeded()
        #expect(relaunched.isSignedIn)
        #expect(relaunched.onboardingStep == .complete)
        #expect(relaunched.draft.nickname == "入门测试")
        #expect(relaunched.conversations.first?.id == conversation.id)
        #expect(relaunched.conversations.first?.messages.last?.text == "保留这条真实输入的本地文字")
        #expect(relaunched.candidates.first?.isInterested == true)
        relaunched.signOut()
        await waitUntil { !relaunched.isLoading }
        let signedOutRelaunch = fixture.makeStore()
        await signedOutRelaunch.restoreCloudSessionIfNeeded()
        #expect(!signedOutRelaunch.isSignedIn)
        signedOutRelaunch.signInForDemo()
        await waitUntil { !signedOutRelaunch.isLoading }
        #expect(signedOutRelaunch.conversations.first?.messages.last?.text == "保留这条真实输入的本地文字")
    }

    @Test("重启时未完成发送保留内容并转为可重试状态")
    func interruptedSendIsRecoverable() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let message = ChatMessage(id: UUID(), senderName: "我", text: "未完成发送", timestamp: .now, delivery: .sending, isMine: true)
        let conversation = Conversation(id: UUID(), candidateID: UUID(), name: "对方", symbol: "person", messages: [message], unreadCount: 0, isBlocked: false, isMatched: true)
        try fixture.local.save(snapshot(owner: "a", conversations: [conversation]))
        #expect(try fixture.local.load(ownerUserID: "a")?.conversations.first?.messages.first?.delivery == .failed)
        #expect(try fixture.local.load(ownerUserID: "a")?.conversations.first?.messages.first?.text == message.text)
        #expect(try fixture.local.load(ownerUserID: "b") == nil)
    }

    @Test("删号清理照片、录音、聊天、转写、翻译和偏好且保留其他账号")
    func deletionRemovesAllOwnedData() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.makeStore()
        store.signInForDemo()
        await waitUntil { !store.isLoading }
        store.draft = validDraft()
        store.completeBirthSetup()
        let owner = store.currentUserID
        let other = "unrelated-account"
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let data = try #require(image.pngData())
        _ = try fixture.profiles.importPhoto(data: data, ownerUserID: owner, existing: .empty)
        _ = try fixture.profiles.importPhoto(data: data, ownerUserID: other, existing: .empty)
        let candidate = try #require(store.candidates.first)
        store.upsertIncomingLike(from: candidate.id)
        store.expressInterest(in: candidate)
        let conversation = try #require(store.conversations.first)
        let recording = fixture.root.appending(path: "recording.m4a")
        try Data("audio fixture".utf8).write(to: recording)
        store.sendVoiceMessage(RecordedVoice(url: recording, duration: 2), in: conversation.id)
        let attachment = try #require(store.conversations.first?.messages.last?.voiceAttachment)
        let audioURL = try #require(fixture.voice.audioURL(for: attachment, ownerUserID: owner))
        try fixture.local.save(snapshot(owner: other))
        let keys = [LocalAccountStorage.transcriptKey(owner), LocalAccountStorage.translationKey(owner),
                    "viewedCandidateIDs.\(owner)", "matchingPreferences.\(owner)", "conversationRemarks.\(owner)"]
        keys.forEach { fixture.defaults.set(Data("private fixture".utf8), forKey: $0) }
        fixture.defaults.set("keep", forKey: LocalAccountStorage.translationKey(other))

        store.deleteAccount()
        #expect(!store.isSignedIn)
        #expect(!FileManager.default.fileExists(atPath: audioURL.path))
        #expect(try fixture.local.load(ownerUserID: owner) == nil)
        #expect(try fixture.profiles.load(ownerUserID: owner) == .empty)
        #expect(fixture.voice.messages(candidateID: candidate.id, ownerUserID: owner).isEmpty)
        #expect(keys.allSatisfy { fixture.defaults.object(forKey: $0) == nil })
        #expect(try fixture.local.load(ownerUserID: other) != nil)
        #expect(try fixture.profiles.load(ownerUserID: other).photos.count == 1)
        #expect(fixture.defaults.string(forKey: LocalAccountStorage.translationKey(other)) == "keep")
        // The pending delivery callback must not recreate deleted files.
        try await Task.sleep(for: .milliseconds(400))
        #expect(!FileManager.default.fileExists(atPath: audioURL.deletingLastPathComponent().path))
        #expect(try fixture.local.load(ownerUserID: owner) == nil)
    }

    @Test("录音文件删除失败时不宣称删号成功，保留重试入口")
    func deletionFailureDoesNotReportSuccess() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let refusingVoice = LocalVoiceMessageRepository(
            fileManager: RefusingRemovalFileManager(), rootURL: fixture.root.appending(path: "voice")
        )
        let store = fixture.makeStore(voiceRepository: refusingVoice)
        store.signInForDemo()
        await waitUntil { !store.isLoading }
        let recording = fixture.root.appending(path: "cannot-delete.m4a")
        try Data("audio fixture".utf8).write(to: recording)
        let attachment = try fixture.voice.saveRecording(recording, duration: 2, messageID: UUID(), candidateID: UUID(),
                                                          senderName: "我", ownerUserID: store.currentUserID)
        store.deleteAccount()
        #expect(store.isSignedIn)
        #expect(fixture.voice.audioURL(for: attachment, ownerUserID: store.currentUserID) != nil)
        #expect(store.toastMessage == String(localized: "Some local data could not be deleted. Please try again."))
    }

    @Test("退出再登录后旧批次不能继续导入照片")
    func stalePhotoSelectionCannotResumeAfterSignOut() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let store = fixture.makeStore()
        store.signInForDemo()
        await waitUntil { !store.isLoading }
        let revision = store.accountRevision
        let pendingID = try #require(store.beginProfileUpload(accountRevision: revision))
        store.signOut()
        await waitUntil { !store.isLoading }
        store.signInForDemo()
        await waitUntil { !store.isLoading }
        #expect(store.accountRevision != revision)
        #expect(store.beginProfileUpload(accountRevision: revision) == nil)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        await store.importProfilePhoto(data: try #require(image.pngData()), uploadID: pendingID)
        #expect(store.publicProfile.photos.isEmpty)
        #expect(store.pendingProfileUploads.isEmpty)
        #expect(try fixture.profiles.load(ownerUserID: store.currentUserID).photos.isEmpty)
        #expect(store.beginProfileUpload(accountRevision: store.accountRevision) != nil)
    }

    @Test("取消或账号不匹配的翻译响应不会写缓存，空结果允许重试")
    func staleTranslationDoesNotRecreateAccountCache() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let controller = MessageTranslationController(defaults: fixture.defaults)
        let messageID = UUID()
        controller.request(messageID: messageID, sourceText: "Hello world", target: .simplifiedChinese, ownerUserID: "a")
        let stale = try #require(controller.currentRequest)
        controller.cancelAll()
        controller.complete(stale, translatedText: "你好世界", ownerUserID: "a")
        controller.fail(stale, message: "Late failure")
        #expect(controller.states.isEmpty && controller.pendingRequests.isEmpty)
        #expect(fixture.defaults.object(forKey: LocalAccountStorage.translationKey("a")) == nil)

        controller.request(messageID: messageID, sourceText: "Hello world", target: .simplifiedChinese, ownerUserID: "b")
        let current = try #require(controller.currentRequest)
        controller.complete(current, translatedText: "你好世界", ownerUserID: "a")
        #expect(controller.currentRequest?.id == current.id)
        #expect(fixture.defaults.object(forKey: LocalAccountStorage.translationKey("a")) == nil)
        #expect(fixture.defaults.object(forKey: LocalAccountStorage.translationKey("b")) == nil)
        controller.complete(current, translatedText: "  ", ownerUserID: "b")
        #expect(controller.currentRequest == nil)
        #expect(controller.states[messageID]?.isTranslating == false)
        #expect(controller.states[messageID]?.errorMessage != nil)
        controller.request(messageID: messageID, sourceText: "Hello world", target: .simplifiedChinese, ownerUserID: "b")
        let retry = try #require(controller.currentRequest)
        controller.complete(retry, translatedText: "你好世界", ownerUserID: "b")
        #expect(fixture.defaults.object(forKey: LocalAccountStorage.translationKey("a")) == nil)
        #expect(fixture.defaults.object(forKey: LocalAccountStorage.translationKey("b")) != nil)
    }

    @Test("云端登录、两表保存、重启恢复和切换账号通过同一HTTP客户端")
    func cloudLifecycleThroughHTTP() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let rows = CloudBaseTestValue<[String: Data]>([:])
        CloudBaseTestURLProtocol.handle(host: fixture.host) { request in
            let path = request.url!.path
            if path == "/auth/v1/signin" {
                let body = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as! [String: String]
                let user = body["username"]!
                return .init(data: cloudBaseTestToken(sub: user, access: user, refresh: "refresh-\(user)"))
            }
            if path == "/auth/v1/user/signout" { return .init(data: Data("{}".utf8)) }
            let owner = request.value(forHTTPHeaderField: "Authorization")!.replacingOccurrences(of: "Bearer ", with: "")
            let key = owner + path
            if request.httpMethod == "POST" {
                let object = try JSONSerialization.jsonObject(with: cloudBaseTestRequestBody(request)) as! [String: Any]
                #expect(object["user_id"] as? String == owner)
                let data = try JSONSerialization.data(withJSONObject: [object])
                rows.update { $0[key] = data }
                return .init(data: data)
            }
            return .init(data: rows.read()[key] ?? Data("[]".utf8))
        }
        let store = fixture.makeStore()
        #expect(await store.signInWithAccount(username: "account-a", password: "synthetic") == true)
        store.draft = validDraft()
        store.continueFromProfile()
        store.completeBirthSetup()
        await waitUntil { !store.isProfileSaving }
        #expect(store.onboardingStep == .complete)
        var preferences = MatchingPreferences()
        preferences.minimumAge = 30
        store.applyMatchingPreferences(preferences)
        store.saveRemark("A的备注", for: UUID())

        let restarted = fixture.makeStore()
        await restarted.restoreCloudSessionIfNeeded()
        #expect(restarted.currentUserID == "account-a")
        #expect(restarted.onboardingStep == .complete)
        #expect(restarted.draft.nickname == "入门测试")
        #expect(restarted.draft.birthYear == 1990)
        #expect(restarted.currentCityCountry == "CN")
        #expect(restarted.birthCityCountry == "CN")
        #expect(restarted.matchingPreferences.minimumAge == 30)
        #expect(restarted.candidates.isEmpty && restarted.conversations.isEmpty)
        #expect(await restarted.signInWithAccount(username: "account-b", password: "synthetic") == true)
        #expect(restarted.currentUserID == "account-b")
        #expect(restarted.onboardingStep == .profile)
        #expect(restarted.draft.nickname.isEmpty)
        #expect(restarted.matchingPreferences == .defaultValue)
        #expect(restarted.currentCityCountry == "CA")
        #expect(restarted.birthCityCountry == "CA")
        #expect(restarted.publicProfile == .empty)
        #expect(restarted.culturalProfile.pillars.isEmpty)
        #expect(restarted.candidates.isEmpty && restarted.conversations.isEmpty)
        restarted.signOut()
        await waitUntil { !restarted.isLoading }
        #expect(fixture.keychain.data == nil)
        let signedOut = fixture.makeStore()
        await signedOut.restoreCloudSessionIfNeeded()
        #expect(!signedOut.isSignedIn)
    }

    private func validDraft(year: Int = 1990, month: Int = 1, day: Int = 1, hour: Int = 12, minute: Int = 0) -> UserDraft {
        var draft = UserDraft()
        draft.nickname = "入门测试"
        draft.introduction = "保存并恢复这份资料"
        draft.cityID = "GN-1796236"
        draft.birthCityID = "GN-1796236"
        draft.timeZoneID = "Asia/Shanghai"
        let calendar = BirthInput.displayCalendar()
        draft.birthDate = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        draft.birthTime = calendar.date(from: DateComponents(year: 2000, month: 1, day: 15, hour: hour, minute: minute))!
        draft.acceptedTerms = true
        draft.acceptedGuidelines = true
        return draft
    }

    private func snapshot(owner: String, conversations: [Conversation] = []) -> LocalAccountSnapshot {
        LocalAccountSnapshot(schemaVersion: 1, ownerUserID: owner, draft: validDraft(), completedOnboarding: false,
                             isBirthStep: false, conversations: conversations, interestedCandidateIDs: [], skippedCandidateIDs: [])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("异步操作未在预期时间内完成")
    }

    @MainActor
    private final class Fixture {
        let root: URL
        let suite = "AccountIntegrationTests.\(UUID().uuidString)"
        let environment = "integration-\(UUID().uuidString.lowercased())"
        let keychain = CloudBaseTestSessionStore()
        let defaults: UserDefaults
        let session: URLSession
        let local: LocalAccountRepository
        let voice: LocalVoiceMessageRepository
        let profiles: LocalProfileRepository
        var host: String { "\(environment).api.tcloudbasegateway.com" }

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "integration-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defaults = UserDefaults(suiteName: suite)!
            local = LocalAccountRepository(rootURL: root.appending(path: "accounts"))
            voice = LocalVoiceMessageRepository(rootURL: root.appending(path: "voice"))
            profiles = LocalProfileRepository(rootURL: root.appending(path: "profiles"))
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [CloudBaseTestURLProtocol.self]
            session = URLSession(configuration: configuration)
        }

        func makeStore(voiceRepository: LocalVoiceMessageRepository? = nil) -> AppStore {
            let client = CloudBaseClient(environmentID: environment, urlSession: session, sessionStore: keychain, defaults: defaults)
            return AppStore(cloudClient: client, defaults: defaults, localAccountRepository: local,
                            profileRepository: profiles, voiceMessageRepository: voiceRepository ?? voice)
        }

        func cleanup() {
            session.invalidateAndCancel()
            CloudBaseTestURLProtocol.removeHandler(host: host)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private final class RefusingRemovalFileManager: FileManager, @unchecked Sendable {
        override func removeItem(at URL: URL) throws { throw CocoaError(.fileWriteNoPermission) }
    }
}
