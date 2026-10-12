import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppStore {
    var onboardingStep: OnboardingStep = .welcome
    var selectedTab: AppTab = .discover
    var selectedHomeSection: HomeSection = .today
    var draft = UserDraft()
    var culturalProfile = CulturalProfile.pending
    var candidates = Candidate.demoCandidates
    var conversations: [Conversation] = []
    var toastMessage: String?
    var isLoading = false
    var networkError: String?
    var privacySummaryOnly = true
    #if DEBUG
    var demoMode = true
    #else
    var demoMode = false
    #endif
    var supportAddress = "[待配置支持邮箱]"
    var showDeleteConfirmation = false
    var isSignedIn = false
    var authenticatedProvider: AuthenticationProvider?
    var currentUserID = "demo-user"
    var isWeChatLinked = false
    var blockedCandidateIDs: Set<UUID> = []
    var blockedByCandidateIDs: Set<UUID> = []
    var pendingBlockCandidateIDs: Set<UUID> = []
    var viewedCandidateIDs: Set<UUID> = []
    var publicProfile: EditablePublicProfile = .empty
    var pendingProfileUploads: [PendingProfileUpload] = []
    var isProfileSaving = false

    @ObservationIgnored private let cloudClient: CloudBaseClient
    @ObservationIgnored private var accountRevision = UUID()
    @ObservationIgnored private var attemptedSessionRestore = false

    var isCloudAccount: Bool { authenticatedProvider == .cloudBase }
    var authenticationLabel: String {
        switch authenticatedProvider {
        case .cloudBase: "账号密码"
        case .apple: "Apple"
        case .weChat: "微信"
        case .development: "演示账户"
        case nil: "未登录"
        }
    }

    private let profileRepository = LocalProfileRepository()
    private let incomingLikeRepository = LocalIncomingLikeRepository()

    var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode")
        }
    }

    var currentCityCountry = "CA"
    var currentCityRegion = "CA-BC"
    var birthCityCountry = "CA"
    var birthCityRegion = "CA-BC"
    var locationSearch = ""
    var timeZoneSearch = ""
    var browsingCityID: String?
    var cityBrowserPresented = false

    var discoverPage = 1
    var discoverIsLoading = false
    var discoverError: String?
    var discoverHasMore = true
    var selectedMatchCandidateID: UUID?
    var deckDismissedCandidateIDs: Set<UUID> = []
    var recommendationActionError: String?
    var simulatedRecommendationFailureIDs: Set<UUID> = []
    var incomingLikeRecords: [IncomingLikeRecord] = []
    var incomingLikesPage = 1
    var incomingLikesIsLoading = false
    var incomingLikesError: String?
    var incomingLikesHasMore = true
    var unavailableCandidateIDs: Set<UUID> = []

    let availableInterests = ["徒步", "阅读", "摄影", "烹饪", "博物馆", "音乐", "茶", "旅行"]
    private let authenticationService: any AuthenticationService
    let aiInsightService: any AIInsightService

    init(cloudClient: CloudBaseClient? = nil) {
        self.cloudClient = cloudClient ?? CloudBaseClient()
        authenticationService = WeChatAuthenticationService(configuration: FeatureConfiguration.weChat)
        aiInsightService = DisabledAIInsightService()
        appearanceMode = AppearanceMode(
            rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? ""
        ) ?? .day

        restoreBlocks()
        invalidateStaleBaziCache()

        if CommandLine.arguments.contains("--reset-test-data") {
            UserDefaults.standard.removeObject(forKey: "blockedCandidateIDs.\(currentUserID)")
            blockedCandidateIDs = []
            candidates = Candidate.demoCandidates
        }

        if CommandLine.arguments.contains("--cleanup-demo-profiles") {
            cleanupDemoProfiles()
        } else if CommandLine.arguments.contains("--seed-demo-profiles") {
            seedDemoProfiles()
        }

        migrateLegacyLocations()
        restorePublicProfile()
        configureUITestHomeIfRequested()
        restoreIncomingLikes()
    }

    init(authenticationService: any AuthenticationService, aiInsightService: any AIInsightService, cloudClient: CloudBaseClient? = nil) {
        self.cloudClient = cloudClient ?? CloudBaseClient()
        self.authenticationService = authenticationService
        self.aiInsightService = aiInsightService
        appearanceMode = AppearanceMode(
            rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? ""
        ) ?? .day

        restoreBlocks()
        invalidateStaleBaziCache()

        migrateLegacyLocations()
        restorePublicProfile()
        configureUITestHomeIfRequested()
        restoreIncomingLikes()
    }

    private func configureUITestHomeIfRequested() {
        #if DEBUG
        guard CommandLine.arguments.contains("--ui-test-match-cards") else { return }
        isSignedIn = true
        authenticatedProvider = .development
        onboardingStep = .complete
        selectedTab = .discover
        draft.nickname = "界面测试用户"
        if let city = LocationCatalog.cities.first(where: {
            $0.name.localizedCaseInsensitiveCompare("Vancouver") == .orderedSame
        }) {
            selectCurrentCity(city)
        }
        culturalProfile = .demo
        #endif
    }

    var visibleCandidates: [Candidate] {
        candidates.filter {
            !$0.isSkipped
                && !blockedCandidateIDs.contains($0.id)
                && !blockedByCandidateIDs.contains($0.id)
        }
    }

    var blockedCandidates: [Candidate] {
        candidates.filter { blockedCandidateIDs.contains($0.id) }
    }

    var discoverCandidates: [Candidate] {
        Array(visibleCandidates.prefix(discoverPage * 2))
    }

    var deckCandidates: [Candidate] {
        discoverCandidates.filter { !deckDismissedCandidateIDs.contains($0.id) }
    }

    var allIncomingLikes: [IncomingLikePresentation] {
        incomingLikeRecords
            .filter { record in
                record.recipientUserID == currentUserID
                    && record.isActive
                    && !blockedCandidateIDs.contains(record.senderCandidateID)
                    && !blockedByCandidateIDs.contains(record.senderCandidateID)
                    && !unavailableCandidateIDs.contains(record.senderCandidateID)
            }
            .sorted { $0.likedAt > $1.likedAt }
            .compactMap { record in
                guard let candidate = candidates.first(where: { $0.id == record.senderCandidateID }) else { return nil }
                return IncomingLikePresentation(record: record, candidate: candidate)
            }
    }

    var incomingLikes: [IncomingLikePresentation] {
        Array(allIncomingLikes.prefix(incomingLikesPage * 8))
    }

    var activeBrowsingCity: CityOption? {
        LocationCatalog.city(id: browsingCityID ?? draft.cityID)
    }

    var cityCandidates: [Candidate] {
        guard let city = activeBrowsingCity else { return [] }
        return visibleCandidates.filter {
            $0.cityID == city.id || ($0.cityID == nil && $0.city == city.name)
        }
    }

    var unreadCount: Int {
        conversations.reduce(0) { $0 + $1.unreadCount }
    }

    func recordProfileView(_ candidateID: UUID) {
        viewedCandidateIDs.insert(candidateID)
        UserDefaults.standard.set(
            viewedCandidateIDs.map(\.uuidString).sorted(),
            forKey: "viewedCandidateIDs.\(currentUserID)"
        )
    }

    func candidateDistanceLabel(_ candidate: Candidate) -> String? {
        guard let myCityID = draft.cityID, let candidateCityID = candidate.cityID else { return nil }
        return myCityID == candidateCityID ? "同城（城市级）" : nil
    }

    func candidateBaziSummary(_ candidate: Candidate) -> String {
        #if DEBUG
        guard let record = TestProfileSeed.privateBirthRecords.first(where: { $0.candidateID == candidate.id }),
              let timeZone = TimeZone(identifier: record.timeZoneID) else {
            return "八字属性待完善"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: record.birthDate)
        var candidateDraft = UserDraft()
        candidateDraft.calendarKind = .gregorian
        candidateDraft.birthYear = components.year
        candidateDraft.birthMonth = components.month
        candidateDraft.birthDay = components.day
        candidateDraft.birthHour = record.birthTime == nil ? nil : components.hour
        candidateDraft.birthMinute = record.birthTime == nil ? nil : components.minute
        candidateDraft.birthSecond = record.birthTime == nil ? nil : components.second
        candidateDraft.birthCityID = record.birthLocationID
        candidateDraft.timeZoneID = record.timeZoneID
        candidateDraft.unknownBirthTime = record.birthTime == nil
        candidateDraft.timeBasis = .localCivil
        candidateDraft.dayRolloverPolicy = .midnight

        guard let result = try? BaziEngine.calculate(draft: candidateDraft),
              let dayPillar = result.profile.pillars.first(where: { $0.title == "日柱" }) else {
            return "八字属性计算暂不可用"
        }
        let strongest = result.profile.elements.max(by: { $0.value < $1.value })?.name
        if let strongest {
            return "日主 \(dayPillar.stemBranch.prefix(1))，五行中\(strongest)较显"
        }
        return "日主 \(dayPillar.stemBranch.prefix(1))"
        #else
        return "八字属性待完善"
        #endif
    }

    var canCompleteProfile: Bool {
        (1...40).contains(draft.nickname.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
            && draft.cityID != nil
    }

    var canCompleteBirth: Bool {
        draft.birthCityID != nil && TimeZone(identifier: draft.timeZoneID) != nil && isAdult
    }

    var isAdult: Bool {
        guard let cutoff = Calendar.current.date(byAdding: .year, value: -18, to: .now) else {
            return false
        }
        return draft.birthDate <= cutoff
    }

    var interestWeightExplanation: String {
        draft.interests.isEmpty
            ? "你未提供兴趣资料，本版不会臆测兴趣；匹配会把八字与关系期待两项按原比例归一化。"
            : "兴趣与生活方式按产品规则占 25%。"
    }

    func signInForDemo(provider: AuthenticationProvider = .development) {
        #if DEBUG
        guard !isLoading else { return }
        accountRevision = UUID()
        let revision = accountRevision
        isLoading = true
        networkError = nil
        Task {
            await cloudClient.signOut()
            guard accountRevision == revision else { return }
            clearAccountPresentation()
            currentUserID = "demo-user"
            demoMode = true
            candidates = Candidate.demoCandidates
            discoverHasMore = true
            incomingLikesHasMore = true
            restoreBlocks()
            restorePublicProfile()
            restoreIncomingLikes()
            isLoading = false
            isSignedIn = true
            authenticatedProvider = provider
            onboardingStep = .profile
        }
        #else
        toastMessage = "演示模式仅在开发构建中提供"
        #endif
    }

    func signInWithAccount(username: String, password: String) async -> Bool {
        guard !isLoading else { return false }
        accountRevision = UUID()
        let revision = accountRevision
        isLoading = true
        networkError = nil
        defer { if accountRevision == revision { isLoading = false } }
        do {
            let session = try await cloudClient.signIn(username: username, password: password)
            guard accountRevision == revision else { return false }
            try await presentCloudAccount(userID: session.userID, revision: revision)
            return accountRevision == revision && isSignedIn
        } catch {
            guard accountRevision == revision else { return false }
            handleCloudFailure(error, message: error.localizedDescription)
            return false
        }
    }

    func restoreCloudSessionIfNeeded() async {
        guard !attemptedSessionRestore, !isSignedIn, !isLoading else { return }
        attemptedSessionRestore = true
        accountRevision = UUID()
        let revision = accountRevision
        isLoading = true
        defer { if accountRevision == revision { isLoading = false } }
        do {
            if let session = try await cloudClient.restoreSession() {
                guard accountRevision == revision else { return }
                try await presentCloudAccount(userID: session.userID, revision: revision)
            }
        } catch {
            guard accountRevision == revision else { return }
            handleCloudFailure(error, message: "未能恢复登录：\(error.localizedDescription)")
        }
    }

    func retryCloudSessionRestore() async {
        attemptedSessionRestore = false
        await restoreCloudSessionIfNeeded()
    }

    private func presentCloudAccount(userID: String, revision: UUID) async throws {
        clearAccountPresentation()
        currentUserID = userID
        demoMode = false
        let loaded = try await CloudBaseProfileRepository(client: cloudClient).loadCurrentProfile()
        guard accountRevision == revision, cloudClient.currentSession?.userID == userID else { return }
        if let loaded {
            draft = loaded.draft
            if loaded.hasPublicProfile && loaded.hasBirthData && canCompleteProfile {
                culturalProfile = try BaziEngine.calculate(draft: draft).profile
                onboardingStep = .complete
            } else {
                onboardingStep = .profile
            }
        } else {
            onboardingStep = .profile
        }
        // CloudBase is authoritative for text; photos remain scoped to this device/account.
        publicProfile = (try? profileRepository.load(ownerUserID: userID)) ?? .empty
        publicProfile.introduction = draft.introduction
        restoreBlocks()
        authenticatedProvider = .cloudBase
        isSignedIn = true
        selectedTab = .account
    }

    private func handleCloudFailure(_ error: Error, message: String) {
        if (error as? CloudBaseError) == .sessionExpired || (isCloudAccount && cloudClient.currentSession == nil) {
            clearAccountPresentation()
            currentUserID = "signed-out"
            isLoading = false
            networkError = "登录已过期，请重新登录。"
        } else if isSignedIn {
            toastMessage = message
        } else {
            networkError = message
        }
    }

    private func clearAccountPresentation() {
        isSignedIn = false
        authenticatedProvider = nil
        onboardingStep = .welcome
        draft = UserDraft()
        culturalProfile = .pending
        publicProfile = .empty
        pendingProfileUploads = []
        conversations = []
        candidates = []
        incomingLikeRecords = []
        blockedCandidateIDs = []
        blockedByCandidateIDs = []
        pendingBlockCandidateIDs = []
        viewedCandidateIDs = []
        deckDismissedCandidateIDs = []
        unavailableCandidateIDs = []
        browsingCityID = nil
        cityBrowserPresented = false
        locationSearch = ""
        timeZoneSearch = ""
        selectedMatchCandidateID = nil
        isWeChatLinked = false
        isProfileSaving = false
        discoverPage = 1
        discoverIsLoading = false
        discoverError = nil
        discoverHasMore = false
        recommendationActionError = nil
        simulatedRecommendationFailureIDs = []
        incomingLikesPage = 1
        incomingLikesIsLoading = false
        incomingLikesError = nil
        incomingLikesHasMore = false
        networkError = nil
        toastMessage = nil
    }

    func signOut() {
        accountRevision = UUID()
        clearAccountPresentation()
        currentUserID = "signed-out"
        isLoading = true
        let revision = accountRevision
        Task {
            await cloudClient.signOut()
            if accountRevision == revision { isLoading = false }
        }
    }

    func signInWithWeChat() {
        isLoading = true
        Task {
            let outcome = await authenticationService.signInWithWeChat()
            isLoading = false
            handleAuthentication(outcome)
        }
    }

    func linkWeChat() {
        isLoading = true
        Task {
            let outcome = await authenticationService.linkWeChat(toAuthenticatedUserID: currentUserID)
            isLoading = false
            switch outcome {
            case .authenticated:
                isWeChatLinked = true
                toastMessage = "微信账号已安全绑定"
            case .cancelled:
                toastMessage = "已取消绑定"
            case .unavailable(let message), .failed(let message):
                toastMessage = message
            }
        }
    }

    private func handleAuthentication(_ outcome: AuthenticationOutcome) {
        switch outcome {
        case .authenticated(let provider):
            // An SDK authorization is not a CloudBase session; never turn it into a demo login.
            toastMessage = "\(provider == .weChat ? "微信" : "第三方")登录尚未接入账号验证"
        case .cancelled:
            toastMessage = "已取消微信登录"
        case .unavailable(let message), .failed(let message):
            toastMessage = message
        }
    }

    func continueFromProfile() {
        guard canCompleteProfile else {
            toastMessage = "请填写昵称并从列表选择当前城市；兴趣可以稍后添加"
            return
        }
        onboardingStep = .birth
    }

    func completeBirthSetup() {
        guard !isProfileSaving else { return }
        guard canCompleteBirth else {
            toastMessage = isAdult ? "请选择出生城市并确认有效时区" : "知缘仅向年满 18 岁的用户开放"
            return
        }
        captureBirthWallTimeFromUI()
        do {
            let calculated = try BaziEngine.calculate(draft: draft).profile
            if isCloudAccount {
                let savedDraft = draft
                let revision = accountRevision
                let userID = currentUserID
                isProfileSaving = true
                Task {
                    defer { if accountRevision == revision { isProfileSaving = false } }
                    do {
                        try await CloudBaseProfileRepository(client: cloudClient).save(draft: savedDraft)
                        guard accountRevision == revision, currentUserID == userID, isCloudAccount else { return }
                        publicProfile.introduction = savedDraft.introduction
                        culturalProfile = calculated
                        onboardingStep = .complete
                        selectedTab = .account
                    } catch {
                        guard accountRevision == revision else { return }
                        handleCloudFailure(error, message: "资料未完整保存，请重试：\(error.localizedDescription)")
                    }
                }
            } else {
                culturalProfile = calculated
                onboardingStep = .complete
                selectedTab = .discover
            }
        } catch {
            toastMessage = error.localizedDescription
        }
    }

    private func captureBirthWallTimeFromUI() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.dateComponents([.year, .month, .day], from: draft.birthDate)
        let time = calendar.dateComponents([.hour, .minute, .second], from: draft.birthTime)
        draft.birthYear = date.year
        draft.birthMonth = date.month
        draft.birthDay = date.day
        draft.birthHour = time.hour
        draft.birthMinute = time.minute
        draft.birthSecond = time.second
    }

    func selectCurrentCity(_ city: CityOption) {
        draft.cityID = city.id
        draft.city = city.name
        currentCityCountry = city.countryCode
        currentCityRegion = city.regionID
        if browsingCityID == nil { browsingCityID = city.id }
    }

    func selectBirthCity(_ city: CityOption) {
        draft.birthCityID = city.id
        draft.birthCity = city.name
        birthCityCountry = city.countryCode
        birthCityRegion = city.regionID
        draft.timeZoneID = city.timeZoneID
    }

    func selectBrowsingCity(_ city: CityOption) {
        browsingCityID = city.id
    }

    func migrateLegacyLocations() {
        // 旧字符串有且只有一次精确匹配时可迁移；模糊或重名值保持原文并要求用户重新选择。
        if draft.cityID == nil, !draft.city.isEmpty {
            let matches = LocationCatalog.cities.filter { $0.name == draft.city }
            if matches.count == 1 { selectCurrentCity(matches[0]) }
        }
        if draft.birthCityID == nil, !draft.birthCity.isEmpty {
            let matches = LocationCatalog.cities.filter { $0.name == draft.birthCity }
            if matches.count == 1 { selectBirthCity(matches[0]) }
        }
    }

    func toggleInterest(_ interest: String) {
        if draft.interests.contains(interest) {
            draft.interests.remove(interest)
        } else {
            draft.interests.insert(interest)
        }
    }

    func loadNextDiscoverPage() {
        guard !discoverIsLoading, discoverHasMore else { return }
        discoverIsLoading = true
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            discoverPage += 1
            discoverHasMore = discoverPage * 2 < visibleCandidates.count
            discoverIsLoading = false
        }
    }

    func refreshIncomingLikes() async {
        guard demoMode else {
            incomingLikeRecords = []
            incomingLikesHasMore = false
            return
        }
        incomingLikesIsLoading = true
        incomingLikesError = nil
        await Task.yield()
        incomingLikeRecords = incomingLikeRepository.load()
        incomingLikesPage = 1
        incomingLikesHasMore = incomingLikes.count < allIncomingLikes.count
        incomingLikesIsLoading = false
    }

    func loadNextIncomingLikesPage() {
        guard !incomingLikesIsLoading, incomingLikesHasMore else { return }
        incomingLikesIsLoading = true
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            incomingLikesPage += 1
            incomingLikesHasMore = incomingLikes.count < allIncomingLikes.count
            incomingLikesIsLoading = false
        }
    }

    func hasActiveIncomingLike(from candidateID: UUID) -> Bool {
        incomingLikeRecords.contains {
            $0.recipientUserID == currentUserID
                && $0.senderCandidateID == candidateID
                && $0.isActive
        }
    }

    func upsertIncomingLike(from candidateID: UUID, at date: Date = .now) {
        if let index = incomingLikeRecords.firstIndex(where: {
            $0.recipientUserID == currentUserID && $0.senderCandidateID == candidateID
        }) {
            incomingLikeRecords[index].likedAt = date
            incomingLikeRecords[index].isActive = true
        } else {
            incomingLikeRecords.append(
                IncomingLikeRecord(
                    id: UUID(),
                    recipientUserID: currentUserID,
                    senderCandidateID: candidateID,
                    likedAt: date,
                    isActive: true
                )
            )
        }
        incomingLikeRepository.save(incomingLikeRecords)
    }

    func withdrawIncomingLike(from candidateID: UUID) {
        guard let index = incomingLikeRecords.firstIndex(where: {
            $0.recipientUserID == currentUserID && $0.senderCandidateID == candidateID
        }) else { return }
        incomingLikeRecords[index].isActive = false
        incomingLikeRepository.save(incomingLikeRecords)
    }

    func expressInterest(in candidate: Candidate, showsFeedback: Bool = true) {
        guard let index = candidates.firstIndex(where: { $0.id == candidate.id }) else { return }
        candidates[index].isInterested = true
        if demoMode,
           hasActiveIncomingLike(from: candidate.id),
           !conversations.contains(where: { $0.candidateID == candidate.id }) {
            let welcome = ChatMessage(
                id: UUID(),
                senderName: candidate.name,
                text: "很高兴认识你！我们可以从文化档案里的共同话题开始聊聊。",
                timestamp: .now,
                delivery: .sent,
                isMine: false
            )
            conversations.append(
                Conversation(
                    id: UUID(),
                    candidateID: candidate.id,
                    name: candidate.name,
                    symbol: candidate.symbol,
                    messages: [welcome],
                    unreadCount: 1,
                    isBlocked: false,
                    isMatched: true
                )
            )
            if showsFeedback {
                toastMessage = "演示匹配成功，现在可以开始聊天"
            }
        } else {
            if showsFeedback {
                toastMessage = "已表达兴趣；双方互相喜欢后才能聊天"
            }
        }
    }

    @discardableResult
    func commitRecommendationAction(_ action: RecommendationAction, for candidate: Candidate) -> Bool {
        recommendationActionError = nil
        guard !deckDismissedCandidateIDs.contains(candidate.id) else {
            recommendationActionError = "该操作已经提交"
            return false
        }
        guard !simulatedRecommendationFailureIDs.contains(candidate.id) else {
            recommendationActionError = "操作未保存，请重试"
            return false
        }
        guard candidates.contains(where: { $0.id == candidate.id }),
              !blockedCandidateIDs.contains(candidate.id),
              !blockedByCandidateIDs.contains(candidate.id) else {
            recommendationActionError = "该资料当前不可操作，推荐已刷新"
            deckDismissedCandidateIDs.insert(candidate.id)
            return false
        }

        switch action {
        case .like:
            expressInterest(in: candidate, showsFeedback: false)
        case .pass:
            guard let index = candidates.firstIndex(where: { $0.id == candidate.id }) else { return false }
            candidates[index].isSkipped = true
        }
        deckDismissedCandidateIDs.insert(candidate.id)
        return true
    }

    func skip(_ candidate: Candidate) {
        selectAdjacentMatch(beforeRemoving: candidate.id)
        guard let index = candidates.firstIndex(where: { $0.id == candidate.id }) else { return }
        candidates[index].isSkipped = true
    }

    private func selectAdjacentMatch(beforeRemoving candidateID: UUID) {
        let page = discoverCandidates
        guard let index = page.firstIndex(where: { $0.id == candidateID }) else { return }
        if index + 1 < page.count {
            selectedMatchCandidateID = page[index + 1].id
        } else if index > 0 {
            selectedMatchCandidateID = page[index - 1].id
        } else {
            selectedMatchCandidateID = nil
        }
    }

    func conversation(for id: UUID) -> Conversation? {
        conversations.first(where: { $0.id == id })
    }

    func markRead(_ conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].unreadCount = 0
    }

    func sendMessage(_ text: String, in conversationID: UUID) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[index].isMatched,
              !conversations[index].isBlocked else {
            toastMessage = "仅互相喜欢且未拉黑的用户可以发送消息"
            return
        }
        let message = ChatMessage(
            id: UUID(),
            senderName: draft.nickname.isEmpty ? "我" : draft.nickname,
            text: trimmed,
            timestamp: .now,
            delivery: .sending,
            isMine: true
        )
        conversations[index].messages.append(message)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                  let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == message.id }) else { return }
            conversations[conversationIndex].messages[messageIndex].delivery = .sent
        }
    }

    func retryMessage(_ messageID: UUID, in conversationID: UUID) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              !conversations[conversationIndex].isBlocked,
              conversations[conversationIndex].isMatched,
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[conversationIndex].messages[messageIndex].delivery = .sending
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard let updatedConversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                  let updatedMessageIndex = conversations[updatedConversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
            conversations[updatedConversationIndex].messages[updatedMessageIndex].delivery = .sent
        }
    }

    func block(_ conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let blockedID = conversations[index].candidateID
        pendingBlockCandidateIDs.insert(blockedID)
        conversations[index].isBlocked = true
        conversations[index].isMatched = false
        blockedCandidateIDs.insert(blockedID)
        persistBlocks()
        pendingBlockCandidateIDs.remove(blockedID)
        discoverPage = 1
        toastMessage = "已拉黑。双方将无法互相推荐或发送消息"
    }

    func blockCandidate(_ candidate: Candidate) {
        selectAdjacentMatch(beforeRemoving: candidate.id)
        pendingBlockCandidateIDs.insert(candidate.id)
        blockedCandidateIDs.insert(candidate.id)
        if let index = conversations.firstIndex(where: { $0.candidateID == candidate.id }) {
            conversations[index].isBlocked = true
            conversations[index].isMatched = false
        }
        persistBlocks()
        pendingBlockCandidateIDs.remove(candidate.id)
        toastMessage = "已拉黑 \(candidate.name)，所有推荐缓存已更新"
    }

    func unblock(_ candidate: Candidate) {
        blockedCandidateIDs.remove(candidate.id)
        persistBlocks()
        // 解除的是当前用户自己的拉黑；不会恢复历史匹配或会话权限。
        if let index = conversations.firstIndex(where: { $0.candidateID == candidate.id }) {
            conversations[index].isBlocked = false
            conversations[index].isMatched = false
        }
        toastMessage = blockedByCandidateIDs.contains(candidate.id)
            ? "已解除你的拉黑；对方仍限制互动，因此不会出现在推荐中"
            : "已解除拉黑，符合其他条件时可能再次进入后续推荐"
    }

    private func restoreBlocks() {
        let values = UserDefaults.standard.stringArray(forKey: "blockedCandidateIDs.\(currentUserID)") ?? []
        blockedCandidateIDs = Set(values.compactMap(UUID.init(uuidString:)))
        let viewedValues = UserDefaults.standard.stringArray(forKey: "viewedCandidateIDs.\(currentUserID)") ?? []
        viewedCandidateIDs = Set(viewedValues.compactMap(UUID.init(uuidString:)))
    }

    private func persistBlocks() {
        UserDefaults.standard.set(blockedCandidateIDs.map(\.uuidString).sorted(), forKey: "blockedCandidateIDs.\(currentUserID)")
    }

    private func invalidateStaleBaziCache() {
        let key = "baziCalculationSchemaVersion"
        if UserDefaults.standard.integer(forKey: key) != BaziEngine.schemaVersion {
            culturalProfile = .pending
            UserDefaults.standard.set(BaziEngine.schemaVersion, forKey: key)
        }
    }

    func unmatch(_ conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].isMatched = false
        toastMessage = "已解除匹配，消息发送已关闭"
    }

    func reportProfile(_ name: String) {
        toastMessage = "已提交对 \(name) 的举报，演示审核队列已记录"
    }

    func reportMessage() {
        toastMessage = "已提交消息举报，演示审核队列已记录"
    }

    private func restorePublicProfile() {
        do {
            publicProfile = try profileRepository.load(ownerUserID: currentUserID)
            if !publicProfile.introduction.isEmpty {
                draft.introduction = publicProfile.introduction
            }
        } catch {
            toastMessage = "未能读取本地个人资料：\(error.localizedDescription)"
        }
    }

    func beginProfileUpload() -> UUID {
        let uploadID = UUID()
        pendingProfileUploads.append(PendingProfileUpload(id: uploadID, data: Data(), progress: 0.08, errorMessage: nil))
        return uploadID
    }

    func importProfilePhoto(data: Data, uploadID: UUID) async {
        guard let index = pendingProfileUploads.firstIndex(where: { $0.id == uploadID }) else { return }
        pendingProfileUploads[index] = PendingProfileUpload(id: uploadID, data: data, progress: 0.55, errorMessage: nil)
        do {
            publicProfile = try profileRepository.importPhoto(
                data: data,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
            if let currentIndex = pendingProfileUploads.firstIndex(where: { $0.id == uploadID }) {
                pendingProfileUploads[currentIndex].progress = 1
            }
            try? await Task.sleep(for: .milliseconds(250))
            pendingProfileUploads.removeAll { $0.id == uploadID }
        } catch {
            failProfileUpload(uploadID, error: error)
        }
    }

    func failProfileUpload(_ uploadID: UUID, error: Error) {
        if let index = pendingProfileUploads.firstIndex(where: { $0.id == uploadID }) {
            pendingProfileUploads[index].errorMessage = error.localizedDescription
        }
    }

    func retryUpload(_ uploadID: UUID) {
        guard let upload = pendingProfileUploads.first(where: { $0.id == uploadID }), !upload.data.isEmpty else {
            toastMessage = "原始照片已不可用，请重新选择"
            return
        }
        if let index = pendingProfileUploads.firstIndex(where: { $0.id == uploadID }) {
            pendingProfileUploads[index].progress = 0.4
            pendingProfileUploads[index].errorMessage = nil
        }
        do {
            publicProfile = try profileRepository.importPhoto(
                data: upload.data,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
            pendingProfileUploads.removeAll { $0.id == uploadID }
        } catch {
            if let index = pendingProfileUploads.firstIndex(where: { $0.id == uploadID }) {
                pendingProfileUploads[index].errorMessage = error.localizedDescription
            }
        }
    }

    func setPrimaryPhoto(_ photoID: UUID) {
        do {
            publicProfile = try profileRepository.setPrimary(photoID, ownerUserID: currentUserID, existing: publicProfile)
        } catch {
            toastMessage = "设置主照片失败：\(error.localizedDescription)"
        }
    }

    func moveProfilePhotos(fromOffsets: IndexSet, toOffset: Int) {
        do {
            publicProfile = try profileRepository.reorder(
                fromOffsets: fromOffsets,
                toOffset: toOffset,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
        } catch {
            toastMessage = "调整顺序失败：\(error.localizedDescription)"
            restorePublicProfile()
        }
    }

    func deleteProfilePhoto(_ photoID: UUID) {
        do {
            publicProfile = try profileRepository.deletePhoto(
                photoID,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
        } catch {
            toastMessage = "删除失败，原照片已保留：\(error.localizedDescription)"
            restorePublicProfile()
        }
    }

    @discardableResult
    func saveIntroduction(_ text: String) -> Bool {
        guard !isCloudAccount else { return false }
        isProfileSaving = true
        defer { isProfileSaving = false }
        do {
            publicProfile = try profileRepository.saveIntroduction(
                text,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
            draft.introduction = publicProfile.introduction
            toastMessage = "个人介绍已保存"
            return true
        } catch {
            toastMessage = "保存失败：\(error.localizedDescription)"
            return false
        }
    }

    func saveIntroductionToAccount(_ text: String) async -> Bool {
        guard isCloudAccount else { return saveIntroduction(text) }
        guard !isProfileSaving else { return false }
        let revision = accountRevision
        let userID = currentUserID
        isProfileSaving = true
        defer { if accountRevision == revision { isProfileSaving = false } }
        do {
            try await CloudBaseProfileRepository(client: cloudClient).saveIntroduction(text)
            guard accountRevision == revision, currentUserID == userID, isCloudAccount else { return false }
            let savedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            publicProfile.introduction = savedText
            draft.introduction = savedText
            toastMessage = "个人介绍已保存"
            return true
        } catch {
            guard accountRevision == revision else { return false }
            handleCloudFailure(error, message: "保存失败：\(error.localizedDescription)")
            return false
        }
    }

    func profileImage(for photo: ManagedProfilePhoto, thumbnail: Bool) -> UIImage? {
        guard photo.ownerUserID == currentUserID,
              let url = profileRepository.imageURL(for: photo, thumbnail: thumbnail) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private func restoreIncomingLikes() {
        incomingLikeRecords = incomingLikeRepository.load()
        #if DEBUG
        if demoMode, !incomingLikeRecords.contains(where: { $0.recipientUserID == currentUserID }) {
            let demoSenders = Array(candidates.prefix(6))
            incomingLikeRecords.append(contentsOf: demoSenders.enumerated().map { offset, candidate in
                IncomingLikeRecord(
                    id: UUID(),
                    recipientUserID: currentUserID,
                    senderCandidateID: candidate.id,
                    likedAt: Date.now.addingTimeInterval(TimeInterval(-offset * 1800)),
                    isActive: true
                )
            })
            incomingLikeRepository.save(incomingLikeRecords)
        }
        #endif
        incomingLikesHasMore = incomingLikes.count < allIncomingLikes.count
    }

    func deleteAccount() {
        guard !isCloudAccount else {
            toastMessage = "账号注销功能尚未开放，请联系支持人员处理"
            return
        }
        try? profileRepository.deleteAll(ownerUserID: currentUserID)
        publicProfile = .empty
        pendingProfileUploads = []
        draft = UserDraft()
        candidates = []
        conversations = []
        blockedCandidateIDs = []
        blockedByCandidateIDs = []
        incomingLikeRecords.removeAll { $0.recipientUserID == currentUserID }
        incomingLikeRepository.save(incomingLikeRecords)
        UserDefaults.standard.removeObject(forKey: "blockedCandidateIDs.\(currentUserID)")
        isSignedIn = false
        authenticatedProvider = nil
        isWeChatLinked = false
        onboardingStep = .welcome
        selectedTab = .discover
        toastMessage = "演示账户及其本地关联数据已删除"
    }

    func resetDemo() {
        draft = UserDraft()
        culturalProfile = .pending
        candidates = Candidate.demoCandidates
        conversations = []
        browsingCityID = nil
        discoverPage = 1
        isSignedIn = false
        authenticatedProvider = nil
        onboardingStep = .welcome
        selectedTab = .discover
        toastMessage = nil
    }

    /// Idempotently reloads only the isolated 10-profile demo fixture.
    func seedDemoProfiles() {
        #if DEBUG
        let demoIDs = TestProfileSeed.cleanupCandidateIDs()
        candidates.removeAll { demoIDs.contains($0.id) }
        candidates.append(contentsOf: TestProfileSeed.resetCandidates())
        deckDismissedCandidateIDs.subtract(demoIDs)
        unavailableCandidateIDs.subtract(demoIDs)
        #endif
    }

    /// Removes only this fixture and its transient discovery state.
    func cleanupDemoProfiles() {
        #if DEBUG
        let demoIDs = TestProfileSeed.cleanupCandidateIDs()
        candidates.removeAll { demoIDs.contains($0.id) }
        blockedCandidateIDs.subtract(demoIDs)
        blockedByCandidateIDs.subtract(demoIDs)
        pendingBlockCandidateIDs.subtract(demoIDs)
        viewedCandidateIDs.subtract(demoIDs)
        deckDismissedCandidateIDs.subtract(demoIDs)
        unavailableCandidateIDs.subtract(demoIDs)
        incomingLikeRecords.removeAll { demoIDs.contains($0.senderCandidateID) }
        incomingLikeRepository.save(incomingLikeRecords)
        #endif
    }
}

