import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppStore {
    var onboardingStep: OnboardingStep = .welcome {
        didSet { persistLocalAccount() }
    }
    var selectedTab: AppTab = .discover
    var selectedHomeSection: HomeSection = .today
    var draft = UserDraft()
    var culturalProfile = CulturalProfile.pending
    var candidates = Candidate.demoCandidates {
        didSet { persistLocalAccount() }
    }
    var conversations: [Conversation] = [] {
        didSet { persistLocalAccount() }
    }
    var toastMessage: String?
    var isLoading = false
    var networkError: String?
    var loginRequiresCaptcha = false
    var privacySummaryOnly = true
    #if DEBUG
    var demoMode = true
    #else
    var demoMode = false
    #endif
    var supportAddress = String(localized: "[Support email not configured]", defaultValue: "[待配置支持邮箱]", comment: "Placeholder support email")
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
    private var remarkRevision = 0

    @ObservationIgnored private let cloudClient: CloudBaseClient
    @ObservationIgnored private(set) var accountRevision = UUID()
    @ObservationIgnored private var attemptedSessionRestore = false
    @ObservationIgnored private let weChatAuthorizer: any WeChatAuthorizing
    @ObservationIgnored private var authenticationTask: Task<Void, Never>?

    var isCloudAccount: Bool { authenticatedProvider == .cloudBase }
    var authenticationLabel: String {
        switch authenticatedProvider {
        case .cloudBase:
            switch cloudClient.currentSession?.signInMethod ?? .username {
            case .username: String(localized: "Username and Password")
            case .phone: String(localized: "Phone Number")
            case .weChat: String(localized: "WeChat")
            }
        case .apple: "Apple"
        case .weChat: String(localized: "WeChat")
        case .development: String(localized: "Demo Account")
        case nil: String(localized: "Signed Out")
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let localAccountRepository: LocalAccountRepository
    @ObservationIgnored private let profileRepository: LocalProfileRepository
    @ObservationIgnored private let incomingLikeRepository: LocalIncomingLikeRepository
    @ObservationIgnored private let voiceMessageRepository: LocalVoiceMessageRepository
    @ObservationIgnored private var isRestoringLocalAccount = false
    private let imageMessageRepository = LocalImageMessageRepository()
    private let callService: any RealtimeCallService = UnconfiguredRealtimeCallService()

    var appearanceMode: AppearanceMode {
        didSet {
            defaults.set(appearanceMode.rawValue, forKey: "appearanceMode")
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
    var matchingPreferences = MatchingPreferences.defaultValue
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

    init(
        authenticationService: (any AuthenticationService)? = nil,
        aiInsightService: (any AIInsightService)? = nil,
        cloudClient: CloudBaseClient? = nil,
        defaults: UserDefaults = .standard,
        localAccountRepository: LocalAccountRepository? = nil,
        profileRepository: LocalProfileRepository? = nil,
        voiceMessageRepository: LocalVoiceMessageRepository? = nil,
        weChatAuthorizer: (any WeChatAuthorizing)? = nil
    ) {
        self.defaults = defaults
        self.localAccountRepository = localAccountRepository ?? LocalAccountRepository()
        self.profileRepository = profileRepository ?? LocalProfileRepository()
        self.voiceMessageRepository = voiceMessageRepository ?? LocalVoiceMessageRepository()
        self.incomingLikeRepository = LocalIncomingLikeRepository(defaults: defaults)
        self.cloudClient = cloudClient ?? CloudBaseClient()
        self.weChatAuthorizer = weChatAuthorizer ?? NativeWeChatAuthorizer.shared
        self.authenticationService = authenticationService ?? WeChatAuthenticationService(configuration: FeatureConfiguration.weChat)
        self.aiInsightService = aiInsightService ?? DisabledAIInsightService()
        appearanceMode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .day

        restoreBlocks()
        restoreMatchingPreferences()
        invalidateStaleBaziCache()
        if CommandLine.arguments.contains("--reset-test-data") {
            defaults.removeObject(forKey: "blockedCandidateIDs.\(currentUserID)")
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
        if CommandLine.arguments.contains("--ui-test-conversation"), let candidate = candidates.first {
            conversations = [
                Conversation(
                    id: UUID(uuidString: "F0000000-0000-0000-0000-000000000001") ?? UUID(),
                    candidateID: candidate.id,
                    name: candidate.name,
                    symbol: candidate.symbol,
                    messages: [
                        ChatMessage(
                            id: UUID(uuidString: "F0000000-0000-0000-0000-000000000002") ?? UUID(),
                            senderName: candidate.name,
                            text: "这是一条用于验证较小屏幕换行与头像顶边对齐的多行消息。",
                            timestamp: .now,
                            delivery: .sent,
                            isMine: false
                        )
                    ] + restoredMediaMessages(for: candidate.id),
                    unreadCount: 1,
                    isBlocked: false,
                    isMatched: true
                )
            ]
            selectedTab = .conversations
            if CommandLine.arguments.contains("--ui-test-chat-media") {
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 420))
                let image = renderer.image { context in
                    UIColor(red: 0.42, green: 0.45, blue: 0.36, alpha: 1).setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 640, height: 420))
                    UIColor(red: 0.72, green: 0.15, blue: 0.12, alpha: 1).setFill()
                    context.cgContext.fillEllipse(in: CGRect(x: 220, y: 110, width: 200, height: 200))
                }
                if let data = image.jpegData(compressionQuality: 0.82), let conversationID = conversations.first?.id {
                    sendImageMessages([data], in: conversationID)
                }
            }
        }
        #endif
    }

    var visibleCandidates: [Candidate] {
        candidates.filter {
            !$0.isSkipped
                && !blockedCandidateIDs.contains($0.id)
                && !blockedByCandidateIDs.contains($0.id)
                && matchingPreferences.minimumAge...matchingPreferences.maximumAge ~= $0.age
                && $0.heightCentimeters.map {
                    matchingPreferences.minimumHeight...matchingPreferences.maximumHeight ~= $0
                } != false
                && matchingPreferences.matchesHometown(cityID: $0.hometownCityID)
        }
    }

    func applyMatchingPreferences(_ preferences: MatchingPreferences) {
        var normalizedPreferences = preferences
        normalizedPreferences.normalizeHometownSelections()
        matchingPreferences = normalizedPreferences
        discoverPage = 1
        deckDismissedCandidateIDs = []
        if let data = try? JSONEncoder().encode(normalizedPreferences) {
            defaults.set(data, forKey: matchingPreferencesStorageKey)
        }
    }

    func resetMatchingPreferences() {
        applyMatchingPreferences(.defaultValue)
    }

    private var matchingPreferencesStorageKey: String {
        "matchingPreferences.\(currentUserID)"
    }

    private func restoreMatchingPreferences() {
        guard let data = defaults.data(forKey: matchingPreferencesStorageKey),
              let preferences = try? JSONDecoder().decode(MatchingPreferences.self, from: data) else {
            matchingPreferences = .defaultValue
            return
        }
        matchingPreferences = preferences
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

    func candidate(for id: UUID) -> Candidate? {
        candidates.first(where: { $0.id == id })
    }

    func conversationDisplayName(_ conversation: Conversation) -> String {
        _ = remarkRevision
        return savedRemark(for: conversation.candidateID) ?? conversation.name
    }

    func savedRemark(for candidateID: UUID) -> String? {
        _ = remarkRevision
        let value = remarkDictionary()[candidateID.uuidString]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    func saveRemark(_ remark: String, for candidateID: UUID) {
        let trimmed = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        var values = remarkDictionary()
        if trimmed.isEmpty {
            values.removeValue(forKey: candidateID.uuidString)
        } else {
            values[candidateID.uuidString] = trimmed
        }
        defaults.set(values, forKey: remarkStorageKey)
        remarkRevision += 1
    }

    private var remarkStorageKey: String {
        "conversationRemarks.\(currentUserID)"
    }

    private func remarkDictionary() -> [String: String] {
        defaults.dictionary(forKey: remarkStorageKey) as? [String: String] ?? [:]
    }

    func recordProfileView(_ candidateID: UUID) {
        viewedCandidateIDs.insert(candidateID)
        defaults.set(
            viewedCandidateIDs.map(\.uuidString).sorted(),
            forKey: "viewedCandidateIDs.\(currentUserID)"
        )
    }

    func candidateDistanceLabel(_ candidate: Candidate) -> String? {
        guard let myCityID = draft.cityID, let candidateCityID = candidate.cityID else { return nil }
        return myCityID == candidateCityID ? String(localized: "Same city", defaultValue: "同城（城市级）", comment: "City-level match badge") : nil
    }

    func candidateBaziSummary(_ candidate: Candidate) -> String {
        #if DEBUG
        guard let record = TestProfileSeed.privateBirthRecords.first(where: { $0.candidateID == candidate.id }),
              let timeZone = TimeZone(identifier: record.timeZoneID) else {
            return String(localized: "Complete your Bazi details", defaultValue: "八字属性待完善", comment: "Incomplete Bazi attribute")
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
              let dayPillar = result.profile.pillars.first(where: {
                  $0.title == String(localized: "Day Pillar", defaultValue: "日柱", comment: "Bazi pillar title")
              }) else {
            return String(localized: "Bazi calculation is currently unavailable", defaultValue: "八字属性计算暂不可用", comment: "Bazi calculation error")
        }
        let strongest = result.profile.elements.max(by: { $0.value < $1.value })?.name
        if let strongest {
            return String(localized: "Day master: \(dayPillar.stemBranch.prefix(1)); \(strongest) is prominent among the five elements")
        }
        return String(localized: "Day master: \(dayPillar.stemBranch.prefix(1))")
        #else
        return String(localized: "Complete your Bazi details", defaultValue: "八字属性待完善", comment: "Incomplete Bazi attribute")
        #endif
    }

    var canCompleteProfile: Bool {
        (1...40).contains(draft.nickname.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count)
            && draft.cityID != nil
    }

    var canCompleteBirth: Bool {
        draft.birthCityID != nil && TimeZone(identifier: draft.timeZoneID) != nil && isAdult
    }

    var isAdult: Bool { BirthInput.isAdult(draft) }

    var interestWeightExplanation: String {
        draft.interests.isEmpty
            ? String(localized: "You haven't provided interests, so KKT won't infer them. Matching rebalances the Bazi and relationship-goal components proportionally.", defaultValue: "你未提供兴趣资料，本版不会臆测兴趣；匹配会把八字与关系期待两项按原比例归一化。", comment: "Match scoring explanation when interests are absent")
            : String(localized: "Interests and lifestyle account for 25% under the matching rules.", defaultValue: "兴趣与生活方式按产品规则占 25%。", comment: "Match scoring explanation")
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
            presentDemoAccount()
            isLoading = false
        }
        #else
        toastMessage = "演示模式仅在开发构建中提供"
        #endif
    }

    func signInWithAccount(username: String, password: String, captchaToken: String? = nil) async -> Bool {
        await authenticateWithCloud { client in
            try await client.signIn(username: username, password: password, captchaToken: captchaToken)
        }
    }

    func requestPhoneCode(phoneNumber: String, captchaToken: String? = nil) async throws -> CloudBasePhoneChallenge {
        guard !isLoading, !isSignedIn else { throw CloudBaseError.sessionChanged }
        let revision = accountRevision
        let challenge = try await cloudClient.requestPhoneCode(phoneNumber: phoneNumber, captchaToken: captchaToken)
        guard accountRevision == revision else { throw CloudBaseError.sessionChanged }
        return challenge
    }

    func signInWithPhone(challenge: CloudBasePhoneChallenge, code: String, captchaToken: String? = nil) async -> Bool {
        await authenticateWithCloud { client in
            try await client.signIn(phoneChallenge: challenge, code: code, captchaToken: captchaToken)
        }
    }

    func requestLoginCaptcha() async throws -> CloudBaseCaptcha { try await cloudClient.requestCaptcha() }

    func verifyLoginCaptcha(_ captcha: CloudBaseCaptcha, answer: String) async throws -> String {
        try await cloudClient.verifyCaptcha(captcha, answer: answer)
    }

    private func authenticateWithCloud(_ operation: (CloudBaseClient) async throws -> CloudBaseSession) async -> Bool {
        guard !isLoading else { return false }
        accountRevision = UUID()
        let revision = accountRevision
        persistLocalAccount()
        defaults.set(false, forKey: LocalAccountStorage.demoSessionActive)
        clearAccountPresentation()
        currentUserID = "signed-out"
        isLoading = true
        networkError = nil
        loginRequiresCaptcha = false
        defer { if accountRevision == revision { isLoading = false } }
        do {
            let session = try await operation(cloudClient)
            guard accountRevision == revision else { return false }
            try await presentCloudAccount(userID: session.userID, revision: revision)
            return accountRevision == revision && isSignedIn
        } catch {
            guard accountRevision == revision else { return false }
            if error is CancellationError { return false }
            loginRequiresCaptcha = (error as? CloudBaseError)?.requiresCaptcha == true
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
            } else if accountRevision == revision, defaults.bool(forKey: LocalAccountStorage.demoSessionActive) {
                #if DEBUG
                presentDemoAccount()
                #endif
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
        restoreMatchingPreferences()
        defaults.set(false, forKey: LocalAccountStorage.demoSessionActive)
        restoreLocationSelections()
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
        demoMode = false
        matchingPreferences = .defaultValue
        privacySummaryOnly = true
        showDeleteConfirmation = false
        remarkRevision += 1
        selectedHomeSection = .today
        selectedTab = .discover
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
        currentCityCountry = "CA"
        currentCityRegion = "CA-BC"
        birthCityCountry = "CA"
        birthCityRegion = "CA-BC"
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
        authenticationTask?.cancel()
        weChatAuthorizer.cancel()
        persistLocalAccount()
        defaults.set(false, forKey: LocalAccountStorage.demoSessionActive)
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
        guard !isLoading else { return }
        authenticationTask = Task {
            _ = await authenticateWithCloud { client in
                let code = try await weChatAuthorizer.authorize()
                try Task.checkCancellation()
                return try await client.signIn(weChatCode: code)
            }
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
                toastMessage = String(localized: "WeChat account linked securely", defaultValue: "微信账号已安全绑定", comment: "Account link success")
            case .cancelled:
                toastMessage = String(localized: "Linking cancelled", defaultValue: "已取消绑定", comment: "Account link cancellation")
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
            toastMessage = String(localized: "WeChat sign-in cancelled", defaultValue: "已取消微信登录", comment: "Sign-in cancellation")
        case .unavailable(let message), .failed(let message):
            toastMessage = message
        }
    }

    func continueFromProfile() {
        guard canCompleteProfile else {
            toastMessage = String(localized: "Enter a nickname and select your current city from the list. You can add interests later.", defaultValue: "请填写昵称并从列表选择当前城市；兴趣可以稍后添加", comment: "Profile validation error")
            return
        }
        onboardingStep = .birth
    }

    func completeBirthSetup() {
        guard !isProfileSaving else { return }
        do {
            draft = try BirthInput.capture(draft)
        } catch {
            toastMessage = error.localizedDescription
            return
        }
        guard canCompleteBirth else {
            toastMessage = isAdult
                ? String(localized: "Select your birth city and confirm a valid time zone.", defaultValue: "请选择出生城市并确认有效时区", comment: "Birth details validation error")
                : String(localized: "KKT is available only to people age 18 or older.", defaultValue: "KKT 仅向年满 18 岁的用户开放", comment: "Minimum age validation error")
            return
        }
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

    func selectCurrentCity(_ city: CityOption) {
        draft.cityID = city.id
        draft.city = city.name
        currentCityCountry = city.countryCode
        currentCityRegion = city.regionID
        if browsingCityID == nil { browsingCityID = city.id }
    }

    private func restoreLocationSelections() {
        if let city = LocationCatalog.city(id: draft.cityID) {
            currentCityCountry = city.countryCode
            currentCityRegion = city.regionID
        }
        if let city = LocationCatalog.city(id: draft.birthCityID) {
            birthCityCountry = city.countryCode
            birthCityRegion = city.regionID
        }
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
                    messages: [welcome] + restoredMediaMessages(for: candidate.id),
                    unreadCount: 1,
                    isBlocked: false,
                    isMatched: true
                )
            )
            if showsFeedback {
                toastMessage = String(localized: "Demo match complete. You can start chatting now.", defaultValue: "演示匹配成功，现在可以开始聊天", comment: "Demo match success")
            }
        } else {
            if showsFeedback {
                toastMessage = String(localized: "Interest sent. You can chat after you both like each other.", defaultValue: "已表达兴趣；双方互相喜欢后才能聊天", comment: "Like confirmation")
            }
        }
    }

    @discardableResult
    func commitRecommendationAction(_ action: RecommendationAction, for candidate: Candidate) -> Bool {
        recommendationActionError = nil
        guard !deckDismissedCandidateIDs.contains(candidate.id) else {
            recommendationActionError = String(localized: "This action has already been submitted.", defaultValue: "该操作已经提交", comment: "Recommendation action error")
            return false
        }
        guard !simulatedRecommendationFailureIDs.contains(candidate.id) else {
            recommendationActionError = String(localized: "The action wasn't saved. Try again.", defaultValue: "操作未保存，请重试", comment: "Recommendation action error")
            return false
        }
        guard candidates.contains(where: { $0.id == candidate.id }),
              !blockedCandidateIDs.contains(candidate.id),
              !blockedByCandidateIDs.contains(candidate.id) else {
            recommendationActionError = String(localized: "This profile is no longer available. Recommendations have been refreshed.", defaultValue: "该资料当前不可操作，推荐已刷新", comment: "Recommendation action error")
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
            toastMessage = String(localized: "Only matched users who haven't blocked each other can send messages.", defaultValue: "仅互相喜欢且未拉黑的用户可以发送消息", comment: "Message access error")
            return
        }
        let message = ChatMessage(
            id: UUID(),
            senderName: draft.nickname.isEmpty ? String(localized: "Me", defaultValue: "我", comment: "Fallback current-user name") : draft.nickname,
            text: trimmed,
            timestamp: .now,
            delivery: .sending,
            isMine: true
        )
        conversations[index].messages.append(message)
        let deliveryRevision = accountRevision
        let deliveryOwner = currentUserID
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard accountRevision == deliveryRevision, currentUserID == deliveryOwner else { return }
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
        let deliveryRevision = accountRevision
        let deliveryOwner = currentUserID
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard accountRevision == deliveryRevision, currentUserID == deliveryOwner else { return }
            guard let updatedConversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                  let updatedMessageIndex = conversations[updatedConversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
            conversations[updatedConversationIndex].messages[updatedMessageIndex].delivery = .sent
        }
    }

    func sendVoiceMessage(_ recording: RecordedVoice, in conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[index].isMatched,
              !conversations[index].isBlocked else {
            try? FileManager.default.removeItem(at: recording.url)
            toastMessage = String(localized: "Only matched users who haven't blocked each other can send voice messages.", defaultValue: "仅互相喜欢且未拉黑的用户可以发送语音", comment: "Voice message access error")
            return
        }

        let messageID = UUID()
        do {
            let attachment = try voiceMessageRepository.saveRecording(
                recording.url,
                duration: recording.duration,
                messageID: messageID,
                candidateID: conversations[index].candidateID,
                senderName: draft.nickname.isEmpty ? String(localized: "Me", defaultValue: "我", comment: "Fallback current-user name") : draft.nickname,
                ownerUserID: currentUserID
            )
            let message = ChatMessage(
                id: messageID,
                senderName: draft.nickname.isEmpty ? String(localized: "Me", defaultValue: "我", comment: "Fallback current-user name") : draft.nickname,
                text: "",
                timestamp: .now,
                delivery: .sending,
                isMine: true,
                voiceAttachment: attachment
            )
            conversations[index].messages.append(message)
            let deliveryRevision = accountRevision
            let deliveryOwner = currentUserID
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard accountRevision == deliveryRevision, currentUserID == deliveryOwner else { return }
                guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                      let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
                do {
                    try voiceMessageRepository.updateDelivery(.sent, messageID: messageID, ownerUserID: currentUserID)
                    conversations[conversationIndex].messages[messageIndex].delivery = .sent
                } catch {
                    conversations[conversationIndex].messages[messageIndex].delivery = .failed
                    try? voiceMessageRepository.updateDelivery(.failed, messageID: messageID, ownerUserID: currentUserID)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: recording.url)
            toastMessage = String(localized: "Couldn't save the voice message. Try again. \(error.localizedDescription)")
        }
    }

    func retryVoiceMessage(_ messageID: UUID, in conversationID: UUID) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[conversationIndex].isMatched,
              !conversations[conversationIndex].isBlocked,
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: {
                  $0.id == messageID && $0.voiceAttachment != nil
              }) else { return }
        conversations[conversationIndex].messages[messageIndex].delivery = .sending
        try? voiceMessageRepository.updateDelivery(.sending, messageID: messageID, ownerUserID: currentUserID)
        let deliveryRevision = accountRevision
        let deliveryOwner = currentUserID
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard accountRevision == deliveryRevision, currentUserID == deliveryOwner else { return }
            guard let updatedConversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                  let updatedMessageIndex = conversations[updatedConversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
            do {
                try voiceMessageRepository.updateDelivery(.sent, messageID: messageID, ownerUserID: currentUserID)
                conversations[updatedConversationIndex].messages[updatedMessageIndex].delivery = .sent
            } catch {
                conversations[updatedConversationIndex].messages[updatedMessageIndex].delivery = .failed
            }
        }
    }

    func voiceAudioURL(for attachment: VoiceMessageAttachment) -> URL? {
        voiceMessageRepository.audioURL(for: attachment, ownerUserID: currentUserID)
    }

    func restoredVoiceMessages(for candidateID: UUID) -> [ChatMessage] {
        voiceMessageRepository.messages(candidateID: candidateID, ownerUserID: currentUserID)
    }

    func sendImageMessages(_ imageData: [Data], in conversationID: UUID) {
        guard !imageData.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[index].isMatched,
              !conversations[index].isBlocked else {
            toastMessage = String(localized: "Only matched users who haven't blocked each other can send photos.")
            return
        }

        let candidateID = conversations[index].candidateID
        let senderName = draft.nickname.isEmpty
            ? String(localized: "Me", defaultValue: "我", comment: "Fallback current-user name")
            : draft.nickname

        for data in imageData {
            let messageID = UUID()
            do {
                let attachment = try imageMessageRepository.save(
                    data: data,
                    messageID: messageID,
                    candidateID: candidateID,
                    senderName: senderName,
                    ownerUserID: currentUserID
                )
                conversations[index].messages.append(
                    ChatMessage(
                        id: messageID,
                        senderName: senderName,
                        text: "",
                        timestamp: .now,
                        delivery: .sending,
                        isMine: true,
                        imageAttachment: attachment
                    )
                )
                Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
                          let messageIndex = conversations[conversationIndex].messages.firstIndex(where: { $0.id == messageID }) else { return }
                    do {
                        try imageMessageRepository.updateDelivery(.sent, messageID: messageID, ownerUserID: currentUserID)
                        conversations[conversationIndex].messages[messageIndex].delivery = .sent
                    } catch {
                        conversations[conversationIndex].messages[messageIndex].delivery = .failed
                    }
                }
            } catch {
                toastMessage = error.localizedDescription
            }
        }
    }

    func retryImageMessage(_ messageID: UUID, in conversationID: UUID) {
        guard let conversationIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              conversations[conversationIndex].isMatched,
              !conversations[conversationIndex].isBlocked,
              let messageIndex = conversations[conversationIndex].messages.firstIndex(where: {
                  $0.id == messageID && $0.imageAttachment != nil
              }) else { return }
        conversations[conversationIndex].messages[messageIndex].delivery = .sending
        do {
            try imageMessageRepository.updateDelivery(.sent, messageID: messageID, ownerUserID: currentUserID)
            conversations[conversationIndex].messages[messageIndex].delivery = .sent
        } catch {
            conversations[conversationIndex].messages[messageIndex].delivery = .failed
        }
    }

    func imageURL(for attachment: ImageMessageAttachment) -> URL? {
        imageMessageRepository.imageURL(for: attachment, ownerUserID: currentUserID)
    }

    func restoredImageMessages(for candidateID: UUID) -> [ChatMessage] {
        imageMessageRepository.messages(candidateID: candidateID, ownerUserID: currentUserID)
    }

    func restoredMediaMessages(for candidateID: UUID) -> [ChatMessage] {
        (restoredVoiceMessages(for: candidateID) + restoredImageMessages(for: candidateID))
            .sorted { $0.timestamp < $1.timestamp }
    }

    func startCall(_ kind: CallKind, in conversationID: UUID) async -> CallConnectionState {
        guard let conversation = conversation(for: conversationID),
              conversation.isMatched,
              !conversation.isBlocked,
              !blockedCandidateIDs.contains(conversation.candidateID),
              !blockedByCandidateIDs.contains(conversation.candidateID) else {
            return .failed
        }
        return await callService.startCall(
            kind: kind,
            conversationID: conversationID,
            participantID: conversation.candidateID,
            authenticatedUserID: currentUserID
        )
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
        toastMessage = String(localized: "Blocked. You will no longer be recommended to each other or be able to exchange messages.", defaultValue: "已拉黑。双方将无法互相推荐或发送消息", comment: "Block confirmation")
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
        toastMessage = String(localized: "Blocked \(candidate.name). Recommendation caches have been updated.")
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
            ? String(localized: "You unblocked this person, but they still restrict interaction, so they won't appear in recommendations.", defaultValue: "已解除你的拉黑；对方仍限制互动，因此不会出现在推荐中", comment: "Unblock result")
            : String(localized: "Unblocked. This person may appear in future recommendations if other conditions are met.", defaultValue: "已解除拉黑，符合其他条件时可能再次进入后续推荐", comment: "Unblock result")
    }

    private func restoreBlocks() {
        let values = defaults.stringArray(forKey: "blockedCandidateIDs.\(currentUserID)") ?? []
        blockedCandidateIDs = Set(values.compactMap(UUID.init(uuidString:)))
        let viewedValues = defaults.stringArray(forKey: "viewedCandidateIDs.\(currentUserID)") ?? []
        viewedCandidateIDs = Set(viewedValues.compactMap(UUID.init(uuidString:)))
    }

    private func persistBlocks() {
        defaults.set(blockedCandidateIDs.map(\.uuidString).sorted(), forKey: "blockedCandidateIDs.\(currentUserID)")
    }

    private func invalidateStaleBaziCache() {
        let key = "baziCalculationSchemaVersion"
        if defaults.integer(forKey: key) != BaziEngine.schemaVersion {
            culturalProfile = .pending
            defaults.set(BaziEngine.schemaVersion, forKey: key)
        }
    }

    func unmatch(_ conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[index].isMatched = false
        toastMessage = String(localized: "Match removed. Messaging is now disabled.", defaultValue: "已解除匹配，消息发送已关闭", comment: "Unmatch confirmation")
    }

    func reportProfile(_ name: String) {
        toastMessage = String(localized: "Your report about \(name) was submitted to the demo review queue.")
    }

    func reportMessage() {
        toastMessage = String(localized: "Your message report was submitted to the demo review queue.", defaultValue: "已提交消息举报，演示审核队列已记录", comment: "Message report confirmation")
    }

    private func restorePublicProfile() {
        do {
            publicProfile = try profileRepository.load(ownerUserID: currentUserID)
            if !publicProfile.introduction.isEmpty {
                draft.introduction = publicProfile.introduction
            }
        } catch {
            toastMessage = String(localized: "Couldn't read the local profile: \(error.localizedDescription)")
        }
    }

    func beginProfileUpload(accountRevision expectedRevision: UUID) -> UUID? {
        guard isSignedIn, accountRevision == expectedRevision else { return nil }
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
            toastMessage = String(localized: "The original photo is no longer available. Select it again.", defaultValue: "原始照片已不可用，请重新选择", comment: "Photo unavailable error")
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
            toastMessage = String(localized: "Couldn't set the primary photo: \(error.localizedDescription)")
        }
    }

    @discardableResult
    func saveAvatar(data: Data) -> Bool {
        isProfileSaving = true
        defer { isProfileSaving = false }
        do {
            publicProfile = try profileRepository.importAvatar(
                data: data,
                ownerUserID: currentUserID,
                existing: publicProfile
            )
            toastMessage = String(localized: "Avatar saved", defaultValue: "头像已保存", comment: "Avatar save success")
            return true
        } catch {
            toastMessage = String(localized: "Couldn't save the avatar. Your previous avatar was kept. \(error.localizedDescription)")
            return false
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
            toastMessage = String(localized: "Couldn't reorder photos: \(error.localizedDescription)")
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
            toastMessage = String(localized: "Couldn't delete the photo. It was kept. \(error.localizedDescription)")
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
            persistLocalAccount()
            toastMessage = String(localized: "Introduction saved", defaultValue: "个人介绍已保存", comment: "Profile introduction save success")
            return true
        } catch {
            toastMessage = String(localized: "Couldn't save: \(error.localizedDescription)")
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
        let owner = currentUserID
        do {
            try profileRepository.deleteAll(ownerUserID: owner)
            try voiceMessageRepository.deleteAll(ownerUserID: owner)
            try localAccountRepository.deleteAll(ownerUserID: owner)
        } catch {
            toastMessage = String(localized: "Some local data could not be deleted. Please try again.")
            return
        }
        accountRevision = UUID()
        LocalAccountStorage.removePreferences(ownerUserID: owner, defaults: defaults)
        defaults.removeObject(forKey: remarkStorageKey)
        defaults.set(false, forKey: LocalAccountStorage.demoSessionActive)
        var likes = incomingLikeRepository.load()
        likes.removeAll { $0.recipientUserID == owner }
        incomingLikeRepository.save(likes)
        clearAccountPresentation()
        currentUserID = "signed-out"
        selectedTab = .discover
        toastMessage = String(localized: "The demo account and its related local data were deleted.", defaultValue: "演示账户及其本地关联数据已删除", comment: "Demo account deletion confirmation")
    }

    func persistLocalAccount() {
        guard isSignedIn, demoMode, !isCloudAccount, !isRestoringLocalAccount else { return }
        do {
            try localAccountRepository.save(LocalAccountSnapshot(
                schemaVersion: 1, ownerUserID: currentUserID, draft: draft,
                completedOnboarding: onboardingStep == .complete, isBirthStep: onboardingStep == .birth,
                conversations: conversations,
                interestedCandidateIDs: Set(candidates.filter(\.isInterested).map(\.id)),
                skippedCandidateIDs: Set(candidates.filter(\.isSkipped).map(\.id))
            ))
        } catch {
            toastMessage = String(localized: "Your local demo data could not be saved. Please try again.")
        }
    }

    private func presentDemoAccount() {
        #if DEBUG
        clearAccountPresentation()
        isRestoringLocalAccount = true
        defer { isRestoringLocalAccount = false }
        currentUserID = "demo-user"
        demoMode = true
        candidates = Candidate.demoCandidates
        discoverHasMore = true
        incomingLikesHasMore = true
        onboardingStep = .profile
        do {
            if let snapshot = try localAccountRepository.load(ownerUserID: currentUserID) {
                draft = snapshot.draft
                if snapshot.completedOnboarding {
                    BirthInput.restoreDisplayDates(&draft)
                    culturalProfile = try BaziEngine.calculate(draft: draft).profile
                    onboardingStep = .complete
                } else {
                    onboardingStep = snapshot.isBirthStep ? .birth : .profile
                }
                conversations = snapshot.conversations
                for index in candidates.indices {
                    candidates[index].isInterested = snapshot.interestedCandidateIDs.contains(candidates[index].id)
                    candidates[index].isSkipped = snapshot.skippedCandidateIDs.contains(candidates[index].id)
                }
            }
        } catch {
            toastMessage = String(localized: "Your saved demo data could not be restored. Please check your profile.")
        }
        restoreBlocks()
        restoreMatchingPreferences()
        restorePublicProfile()
        restoreIncomingLikes()
        // A previously saved conversation must not bypass a persisted block.
        restoreLocationSelections()
        for index in conversations.indices where blockedCandidateIDs.contains(conversations[index].candidateID) {
            conversations[index].isBlocked = true
            conversations[index].isMatched = false
        }
        authenticatedProvider = .development
        isSignedIn = true
        defaults.set(true, forKey: LocalAccountStorage.demoSessionActive)
        #endif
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
