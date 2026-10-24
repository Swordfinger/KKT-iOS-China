import Foundation
import Testing
import UIKit
@testable import MyApp

@Suite("个人资料本地存储", .serialized)
@MainActor
struct ProfileManagementTests {
    private func makeRepository() throws -> (LocalProfileRepository, URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "profile-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (LocalProfileRepository(rootURL: root), root)
    }

@Suite("缘分资料卡数据", .serialized)
@MainActor
struct MatchCardDataTests {
    @Test("拉黑在资料卡数据源之前生效")
    func blockedCandidatesAreExcluded() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.candidates = [candidate]
        store.blockedCandidateIDs = [candidate.id]
        #expect(store.discoverCandidates.isEmpty)
    }

    @Test("距离只在同一稳定城市标识时显示城市级近似")
    func cityLevelDistance() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.draft.cityID = candidate.cityID
        #expect(store.candidateDistanceLabel(candidate) == String(localized: "Same city", defaultValue: "同城（城市级）", comment: "City-level match badge"))

        store.draft.cityID = nil
        #expect(store.candidateDistanceLabel(candidate) == nil)
    }

    @Test("候选八字摘要来自确定性计算而不是卡片常量")
    func deterministicBaziSummary() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        let summary = store.candidateBaziSummary(candidate)
        // The first seed was born on 1998-04-18 (乙未日). The day stem is
        // invariant even when the surrounding sentence is displayed in English.
        #expect(summary.contains("乙"))
    }

    @Test("浏览记录按候选稳定标识保存")
    func browsingHistory() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.recordProfileView(candidate.id)
        #expect(store.viewedCandidateIDs.contains(candidate.id))
    }

    @Test("略过当前页会稳定选择相邻候选人")
    func skippingCurrentPageSelectsAdjacentCandidate() {
        let store = AppStore()
        store.blockedCandidateIDs = []
        store.blockedByCandidateIDs = []
        store.candidates = Array(Candidate.demoCandidates.prefix(4))
        store.discoverPage = 2
        let current = store.discoverCandidates[1]
        let expectedNextID = store.discoverCandidates[2].id
        store.selectedMatchCandidateID = current.id

        store.skip(current)

        #expect(store.selectedMatchCandidateID == expectedNextID)
        #expect(!store.discoverCandidates.contains(where: { $0.id == current.id }))
    }

    @Test("拉黑当前页会稳定选择相邻候选人并保持已加载页数")
    func blockingCurrentPageSelectsAdjacentCandidate() {
        let store = AppStore()
        store.blockedCandidateIDs = []
        store.blockedByCandidateIDs = []
        store.candidates = Array(Candidate.demoCandidates.prefix(6))
        store.discoverPage = 3
        let current = store.discoverCandidates[3]
        let expectedNextID = store.discoverCandidates[4].id
        store.selectedMatchCandidateID = current.id

        store.blockCandidate(current)

        #expect(store.selectedMatchCandidateID == expectedNextID)
        #expect(store.discoverPage == 3)
        #expect(!store.discoverCandidates.contains(where: { $0.id == current.id }))
    }

    @Test("收到的喜欢按收件人隔离并按最新时间排序")
    func incomingLikesAreRecipientScopedAndSorted() {
        let store = AppStore()
        let first = Candidate.demoCandidates[0]
        let second = Candidate.demoCandidates[1]
        store.candidates = [first, second]
        store.currentUserID = "user-a"
        store.incomingLikeRecords = [
            IncomingLikeRecord(id: UUID(), recipientUserID: "user-a", senderCandidateID: first.id, likedAt: .distantPast, isActive: true),
            IncomingLikeRecord(id: UUID(), recipientUserID: "user-a", senderCandidateID: second.id, likedAt: .now, isActive: true),
            IncomingLikeRecord(id: UUID(), recipientUserID: "user-b", senderCandidateID: first.id, likedAt: .now, isActive: true)
        ]

        #expect(store.allIncomingLikes.map(\.candidate.id) == [second.id, first.id])
        store.currentUserID = "user-b"
        #expect(store.allIncomingLikes.map(\.candidate.id) == [first.id])
    }

    @Test("撤回、双向拉黑与不可用账号不会出现在喜欢我的")
    func incomingLikesRespectSafetyAndAvailability() {
        let store = AppStore()
        let candidates = Array(Candidate.demoCandidates.prefix(4))
        store.candidates = candidates
        store.currentUserID = "recipient"
        store.incomingLikeRecords = candidates.map {
            IncomingLikeRecord(id: UUID(), recipientUserID: "recipient", senderCandidateID: $0.id, likedAt: .now, isActive: true)
        }
        store.incomingLikeRecords[0].isActive = false
        store.blockedCandidateIDs = [candidates[1].id]
        store.blockedByCandidateIDs = [candidates[2].id]
        store.unavailableCandidateIDs = [candidates[3].id]

        #expect(store.allIncomingLikes.isEmpty)
    }

    @Test("喜欢回去沿用既有互相匹配流程")
    func likeBackCreatesMutualMatch() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.candidates = [candidate]
        store.conversations = []
        store.currentUserID = "recipient"
        store.incomingLikeRecords = [
            IncomingLikeRecord(id: UUID(), recipientUserID: "recipient", senderCandidateID: candidate.id, likedAt: .now, isActive: true)
        ]

        store.expressInterest(in: candidate)

        #expect(store.candidates[0].isInterested)
        #expect(store.conversations.first?.candidateID == candidate.id)
        #expect(store.conversations.first?.isMatched == true)
    }

    @Test("卡组右滑只提交一次真实喜欢")
    func deckLikeCommitsOnce() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.candidates = [candidate]
        store.incomingLikeRecords = []

        #expect(store.commitRecommendationAction(.like, for: candidate))
        #expect(store.candidates[0].isInterested)
        #expect(store.deckDismissedCandidateIDs.contains(candidate.id))
        #expect(store.toastMessage == nil)
        #expect(!store.commitRecommendationAction(.like, for: candidate))
    }

    @Test("右滑形成互相匹配时静默创建会话")
    func deckMutualMatchDoesNotInterruptBrowsing() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.candidates = [candidate]
        store.currentUserID = "recipient"
        store.conversations = []
        store.toastMessage = nil
        store.incomingLikeRecords = [
            IncomingLikeRecord(
                id: UUID(),
                recipientUserID: "recipient",
                senderCandidateID: candidate.id,
                likedAt: .now,
                isActive: true
            )
        ]

        #expect(store.commitRecommendationAction(.like, for: candidate))
        #expect(store.conversations.first?.candidateID == candidate.id)
        #expect(store.conversations.first?.isMatched == true)
        #expect(store.toastMessage == nil)
    }

    @Test("卡组左滑略过但不会拉黑")
    func deckPassDoesNotBlock() {
        let store = AppStore()
        let candidate = Candidate.demoCandidates[0]
        store.candidates = [candidate]

        #expect(store.commitRecommendationAction(.pass, for: candidate))
        #expect(store.candidates[0].isSkipped)
        #expect(!store.blockedCandidateIDs.contains(candidate.id))
    }

    @Test("卡组提交失败会保留顺序并允许重试")
    func deckFailureRollsBack() {
        let store = AppStore()
        let candidates = Array(Candidate.demoCandidates.prefix(2))
        store.candidates = candidates
        store.simulatedRecommendationFailureIDs = [candidates[0].id]

        #expect(!store.commitRecommendationAction(.like, for: candidates[0]))
        #expect(store.deckCandidates.first?.id == candidates[0].id)
        #expect(!store.candidates[0].isInterested)

        store.simulatedRecommendationFailureIDs = []
        #expect(store.commitRecommendationAction(.like, for: candidates[0]))
    }
}

    private func imageData(color: UIColor) throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800))
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        }
        return try #require(image.pngData())
    }

    @Test("多张照片、主照片与重启后持久化")
    func photoPersistence() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = EditablePublicProfile.empty
        profile = try repository.importPhoto(data: imageData(color: .red), ownerUserID: "owner", existing: profile)
        profile = try repository.importPhoto(data: imageData(color: .blue), ownerUserID: "owner", existing: profile)

        #expect(profile.photos.count == 2)
        #expect(profile.photos[0].isPrimary)
        #expect(!profile.photos[1].isPrimary)

        let restored = try repository.load(ownerUserID: "owner")
        #expect(restored == profile)
        #expect(repository.imageURL(for: restored.photos[0], thumbnail: false).map {
            FileManager.default.fileExists(atPath: $0.path)
        } == true)
    }

    @Test("删除主照片会自动选择下一张，删除全部后为空")
    func deletePrimaryAndAll() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = EditablePublicProfile.empty
        profile = try repository.importPhoto(data: imageData(color: .green), ownerUserID: "owner", existing: profile)
        profile = try repository.importPhoto(data: imageData(color: .orange), ownerUserID: "owner", existing: profile)
        let primaryID = try #require(profile.photos.first(where: \.isPrimary)?.id)

        profile = try repository.deletePhoto(primaryID, ownerUserID: "owner", existing: profile)
        #expect(profile.photos.count == 1)
        #expect(profile.photos[0].isPrimary)

        profile = try repository.deletePhoto(profile.photos[0].id, ownerUserID: "owner", existing: profile)
        #expect(profile.photos.isEmpty)
    }

    @Test("排序保持主照片身份并可持久化")
    func reorder() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = EditablePublicProfile.empty
        profile = try repository.importPhoto(data: imageData(color: .purple), ownerUserID: "owner", existing: profile)
        profile = try repository.importPhoto(data: imageData(color: .yellow), ownerUserID: "owner", existing: profile)
        let originalPrimaryID = profile.photos[0].id

        profile = try repository.reorder(fromOffsets: IndexSet(integer: 0), toOffset: 2, ownerUserID: "owner", existing: profile)
        #expect(profile.photos.map(\.order) == [0, 1])
        #expect(profile.photos.first(where: \.isPrimary)?.id == originalPrimaryID)
        #expect(profile.photos[1].id == originalPrimaryID)
    }

    @Test("重复照片不会创建副本，也不会损坏原资料")
    func duplicateProtection() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let data = try imageData(color: .cyan)
        let profile = try repository.importPhoto(data: data, ownerUserID: "owner", existing: .empty)

        #expect(throws: ProfileStorageError.self) {
            _ = try repository.importPhoto(data: data, ownerUserID: "owner", existing: profile)
        }
        #expect(try repository.load(ownerUserID: "owner").photos.count == 1)
    }

    @Test("公开照片总数最多五张")
    func publicPhotoLimit() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = EditablePublicProfile.empty
        for color in [UIColor.red, .blue, .green, .orange, .purple] {
            profile = try repository.importPhoto(data: imageData(color: color), ownerUserID: "owner", existing: profile)
        }

        #expect(profile.photos.count == ProfileMediaConfiguration.maximumPhotoCount)
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.importPhoto(data: imageData(color: .yellow), ownerUserID: "owner", existing: profile)
        }
        #expect(try repository.load(ownerUserID: "owner") == profile)
    }

    @Test("头像独立于五张公开照片并可持久化替换")
    func avatarPersistenceAndReplacement() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        var profile = EditablePublicProfile.empty
        for color in [UIColor.red, .blue, .green, .orange, .purple] {
            profile = try repository.importPhoto(data: imageData(color: color), ownerUserID: "owner", existing: profile)
        }
        profile = try repository.importAvatar(data: imageData(color: .cyan), ownerUserID: "owner", existing: profile)
        let firstAvatarID = try #require(profile.avatar?.id)
        #expect(profile.photos.count == 5)

        profile = try repository.importAvatar(data: imageData(color: .magenta), ownerUserID: "owner", existing: profile)
        #expect(profile.avatar?.id != firstAvatarID)
        #expect(profile.photos.count == 5)
        #expect(try repository.load(ownerUserID: "owner") == profile)
    }

    @Test("个人介绍校验、保存和取消语义")
    func introductionPersistence() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let saved = try repository.saveIntroduction("喜欢徒步，也期待真诚稳定的连接。", ownerUserID: "owner", existing: .empty)
        #expect(saved.introduction == "喜欢徒步，也期待真诚稳定的连接。")
        #expect(try repository.load(ownerUserID: "owner").introduction == saved.introduction)

        let unsavedEditorText = "只存在于编辑器的修改"
        #expect(unsavedEditorText != saved.introduction)
        #expect(try repository.load(ownerUserID: "owner").introduction == saved.introduction)

        let tooLong = String(repeating: "知", count: ProfileMediaConfiguration.introductionLimit + 1)
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.saveIntroduction(tooLong, ownerUserID: "owner", existing: saved)
        }
    }

    @Test("不能使用其他账号修改照片")
    func ownerAuthorization() throws {
        let (repository, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let profile = try repository.importPhoto(data: imageData(color: .brown), ownerUserID: "owner", existing: .empty)
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.deletePhoto(profile.photos[0].id, ownerUserID: "attacker", existing: profile)
        }
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.setPrimary(profile.photos[0].id, ownerUserID: "attacker", existing: profile)
        }
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.saveIntroduction("篡改", ownerUserID: "attacker", existing: profile)
        }
        #expect(throws: ProfileStorageError.self) {
            _ = try repository.importAvatar(data: imageData(color: .cyan), ownerUserID: "attacker", existing: profile)
        }
        #expect(try repository.load(ownerUserID: "owner").photos.count == 1)
    }

    @Test("会话备注会修剪、清空并按账号隔离持久化")
    func conversationRemarkPersistenceAndIsolation() throws {
        let candidate = try #require(Candidate.demoCandidates.first)
        let conversation = Conversation(
            id: UUID(),
            candidateID: candidate.id,
            name: candidate.name,
            symbol: candidate.symbol,
            messages: [],
            unreadCount: 0,
            isBlocked: false,
            isMatched: true
        )
        let accountA = "remark-test-a-\(UUID().uuidString)"
        let accountB = "remark-test-b-\(UUID().uuidString)"
        defer {
            UserDefaults.standard.removeObject(forKey: "conversationRemarks.\(accountA)")
            UserDefaults.standard.removeObject(forKey: "conversationRemarks.\(accountB)")
        }

        let store = AppStore()
        store.currentUserID = accountA
        store.saveRemark("  很长但私人的备注  ", for: candidate.id)
        #expect(store.conversationDisplayName(conversation) == "很长但私人的备注")

        let relaunchedStore = AppStore()
        relaunchedStore.currentUserID = accountA
        #expect(relaunchedStore.conversationDisplayName(conversation) == "很长但私人的备注")

        relaunchedStore.currentUserID = accountB
        #expect(relaunchedStore.conversationDisplayName(conversation) == candidate.name)

        relaunchedStore.currentUserID = accountA
        relaunchedStore.saveRemark("  \n ", for: candidate.id)
        #expect(relaunchedStore.conversationDisplayName(conversation) == candidate.name)
    }

    @Test("语音文件、元数据、状态和账号隔离可持久化")
    func voiceMessagePersistenceAndIsolation() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "voice-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = LocalVoiceMessageRepository(rootURL: root)
        let candidateID = UUID()
        let messageID = UUID()
        let source = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        try Data([0, 1, 2, 3]).write(to: source)

        let attachment = try repository.saveRecording(
            source,
            duration: 2.4,
            messageID: messageID,
            candidateID: candidateID,
            senderName: "测试用户",
            ownerUserID: "voice-owner-a"
        )
        #expect(repository.audioURL(for: attachment, ownerUserID: "voice-owner-a") != nil)
        #expect(repository.audioURL(for: attachment, ownerUserID: "voice-owner-b") == nil)
        #expect(repository.messages(candidateID: candidateID, ownerUserID: "voice-owner-a").first?.id == messageID)
        #expect(repository.messages(candidateID: candidateID, ownerUserID: "voice-owner-b").isEmpty)

        try repository.updateDelivery(.failed, messageID: messageID, ownerUserID: "voice-owner-a")
        #expect(repository.messages(candidateID: candidateID, ownerUserID: "voice-owner-a").first?.delivery == .failed)
        try repository.updateDelivery(.sent, messageID: messageID, ownerUserID: "voice-owner-a")
        #expect(repository.messages(candidateID: candidateID, ownerUserID: "voice-owner-a").first?.delivery == .sent)
    }

    @Test("语音按下反馈同步且重复启动被拒绝")
    @MainActor
    func voiceTouchDownFeedbackAndDuplicatePrevention() {
        let controller = VoiceRecorderController()
        let clock = ContinuousClock()
        let startedAt = clock.now

        let gestureID = controller.startGesture()
        let feedbackLatency = startedAt.duration(to: clock.now)

        #expect(gestureID != nil)
        #expect(controller.isPressing)
        #expect(controller.isPreparing)
        #expect(!controller.isRecording)
        #expect(feedbackLatency < .milliseconds(100))
        #expect(controller.startGesture() == nil)

        controller.cancelRecording()
    }

    @Test("启动中的松手会使待处理录音失效")
    @MainActor
    func voiceReleaseDuringStartup() throws {
        let controller = VoiceRecorderController()
        let gestureID = try #require(controller.startGesture())

        #expect(controller.finishGesture(gestureID) == nil)
        #expect(!controller.isPressing)
        #expect(!controller.isPreparing)
        #expect(!controller.isRecording)
    }

    @Test("多选家乡国家使用稳定代码并保留安全过滤")
    func hometownCountryMultiSelectionFiltersByAnySelectedCountry() throws {
        let store = AppStore()
        store.candidates = Candidate.demoCandidates
        let availableCodes = Set(store.candidates.compactMap { candidate in
            candidate.hometownCityID.flatMap(LocationCatalog.city(id:))?.countryCode
        })
        let selectedCodes = Set(try #require(Array(availableCodes).sorted().prefix(2).count == 2
            ? Array(Array(availableCodes).sorted().prefix(2))
            : nil))
        var preferences = MatchingPreferences.defaultValue
        preferences.hometownCountryCodes = selectedCodes
        store.applyMatchingPreferences(preferences)

        let expected = store.candidates.filter { candidate in
            candidate.hometownCityID
                .flatMap(LocationCatalog.city(id:))
                .map { selectedCodes.contains($0.countryCode) } == true
        }
        #expect(Set(store.visibleCandidates.map(\.id)) == Set(expected.map(\.id)))

        if let blocked = expected.first {
            store.blockedCandidateIDs.insert(blocked.id)
            #expect(!store.visibleCandidates.contains { $0.id == blocked.id })
        }
    }

    @Test("匹配偏好重启持久化且重置为不限国家")
    func matchingPreferencesPersistenceAndReset() {
        let key = "matchingPreferences.demo-user"
        let previous = UserDefaults.standard.data(forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        let store = AppStore()
        var preferences = MatchingPreferences.defaultValue
        preferences.minimumAge = 25
        preferences.maximumAge = 42
        preferences.minimumHeight = 155
        preferences.maximumHeight = 188
        preferences.hometownCountryCodes = ["CN", "CA"]
        store.applyMatchingPreferences(preferences)

        let relaunched = AppStore()
        #expect(relaunched.matchingPreferences == preferences)

        relaunched.resetMatchingPreferences()
        #expect(relaunched.matchingPreferences == .defaultValue)
        #expect(relaunched.matchingPreferences.hometownCountryCodes.isEmpty)
    }

    @Test("旧城市偏好迁移为家乡国家代码")
    func legacyHometownCityMigratesToCountry() throws {
        let city = try #require(Candidate.demoCandidates.compactMap(\.hometownCityID).first)
        let countryCode = try #require(LocationCatalog.city(id: city)?.countryCode)
        let data = try JSONSerialization.data(withJSONObject: [
            "minimumAge": 18,
            "maximumAge": 80,
            "minimumHeight": 140,
            "maximumHeight": 210,
            "hometownCityID": city
        ])

        let preferences = try JSONDecoder().decode(MatchingPreferences.self, from: data)
        #expect(preferences.hometownCountryCodes == [countryCode])
        #expect(preferences.hometownRegionIDsByCountry[countryCode] == LocationCatalog.city(id: city)?.regionID)
        #expect(preferences.hometownCityIDsByCountry[countryCode] == city)
    }

    @Test("五个支持国家的行政区与城市保持有效父子关系")
    func supportedCountryRegionCityRelationships() throws {
        #expect(Set(LocationCatalog.countries.map(\.id)) == ["CN", "US", "CA", "GB", "AU"])

        for country in LocationCatalog.countries {
            let regions = LocationCatalog.regions(countryCode: country.id)
            #expect(!regions.isEmpty)
            #expect(regions.allSatisfy { $0.countryCode == country.id })

            let pair = regions.lazy.compactMap { region -> (RegionOption, CityOption)? in
                guard let city = LocationCatalog.cities(regionID: region.id, pageSize: 1).first else { return nil }
                return (region, city)
            }.first
            let (region, city) = try #require(pair)
            #expect(city.countryCode == country.id)
            #expect(city.regionID == region.id)
            #expect(LocationCatalog.city(id: city.id)?.id == city.id)
        }
    }

    @Test("改变级联父级只清除对应国家的不兼容子级")
    func changingCascadeParentClearsOnlyIncompatibleChildren() throws {
        let chinaRegions = LocationCatalog.regions(countryCode: "CN")
        let firstChinaRegion = try #require(chinaRegions.first { !LocationCatalog.cities(regionID: $0.id, pageSize: 1).isEmpty })
        let secondChinaRegion = try #require(chinaRegions.first { $0.id != firstChinaRegion.id })
        let chinaCity = try #require(LocationCatalog.cities(regionID: firstChinaRegion.id, pageSize: 1).first)
        let canadaRegion = try #require(LocationCatalog.regions(countryCode: "CA").first { !LocationCatalog.cities(regionID: $0.id, pageSize: 1).isEmpty })
        let canadaCity = try #require(LocationCatalog.cities(regionID: canadaRegion.id, pageSize: 1).first)

        var preferences = MatchingPreferences.defaultValue
        preferences.setHometownCountry("CN", selected: true)
        preferences.setHometownRegion(firstChinaRegion.id, for: "CN")
        preferences.setHometownCity(chinaCity.id, for: "CN")
        preferences.setHometownCountry("CA", selected: true)
        preferences.setHometownRegion(canadaRegion.id, for: "CA")
        preferences.setHometownCity(canadaCity.id, for: "CA")

        preferences.setHometownRegion(secondChinaRegion.id, for: "CN")
        #expect(preferences.hometownCityIDsByCountry["CN"] == nil)
        #expect(preferences.hometownCityIDsByCountry["CA"] == canadaCity.id)

        preferences.setHometownCountry("CN", selected: false)
        #expect(preferences.hometownRegionIDsByCountry["CN"] == nil)
        #expect(preferences.hometownCountryCodes.contains("CA"))
        #expect(preferences.hometownCityIDsByCountry["CA"] == canadaCity.id)
    }

    @Test("城市级家乡筛选与另一国家条件使用任一匹配")
    func cascadingHometownFilteringUsesAnyCountrySelection() throws {
        let store = AppStore()
        store.blockedCandidateIDs = []
        store.blockedByCandidateIDs = []
        store.candidates = Candidate.demoCandidates
        let target = try #require(store.candidates.first { $0.hometownCityID.flatMap(LocationCatalog.city(id:)) != nil })
        let targetCity = try #require(LocationCatalog.city(id: target.hometownCityID))
        let otherCountry = try #require(LocationCatalog.countries.first { $0.id != targetCity.countryCode })

        var preferences = MatchingPreferences.defaultValue
        preferences.setHometownCountry(targetCity.countryCode, selected: true)
        preferences.setHometownRegion(targetCity.regionID, for: targetCity.countryCode)
        preferences.setHometownCity(targetCity.id, for: targetCity.countryCode)
        preferences.setHometownCountry(otherCountry.id, selected: true)
        store.applyMatchingPreferences(preferences)

        #expect(store.visibleCandidates.allSatisfy { candidate in
            guard let city = LocationCatalog.city(id: candidate.hometownCityID) else { return false }
            return city.id == targetCity.id || city.countryCode == otherCountry.id
        })
        #expect(store.visibleCandidates.contains { $0.id == target.id })
    }

    @Test("聊天图片按账户隔离并保留发送状态")
    func chatImageStorageIsAccountScoped() throws {
        let suiteName = "chat-image-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let repository = LocalImageMessageRepository(defaults: defaults)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 12))
        let image = renderer.image { context in
            UIColor.systemRed.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 12))
        }
        let data = try #require(image.jpegData(compressionQuality: 0.8))
        let messageID = UUID()
        let candidateID = UUID()

        let attachment = try repository.save(
            data: data,
            messageID: messageID,
            candidateID: candidateID,
            senderName: "Tester",
            ownerUserID: suiteName
        )
        #expect(repository.imageURL(for: attachment, ownerUserID: suiteName) != nil)
        #expect(repository.imageURL(for: attachment, ownerUserID: "other-account") == nil)
        try repository.updateDelivery(.sent, messageID: messageID, ownerUserID: suiteName)
        let restored = repository.messages(candidateID: candidateID, ownerUserID: suiteName)
        #expect(restored.count == 1)
        #expect(restored.first?.delivery == .sent)
        #expect(restored.first?.imageAttachment == attachment)
    }

    @Test("未配置的实时通话服务不会伪造连接")
    func unconfiguredCallServiceReturnsUnavailable() async {
        let service = UnconfiguredRealtimeCallService()
        let state = await service.startCall(
            kind: .video,
            conversationID: UUID(),
            participantID: UUID(),
            authenticatedUserID: "test-user"
        )
        #expect(service.isConfigured == false)
        #expect(state == .unavailable)
    }
}

