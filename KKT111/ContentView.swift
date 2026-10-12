import AuthenticationServices
import SwiftUI

struct ContentView: View {
    @State private var store = AppStore()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: AppDesign {
        AppDesign(mode: store.appearanceMode)
    }

    var body: some View {
        ZStack {
            theme.canvas.ignoresSafeArea()

            switch store.onboardingStep {
            case .welcome:
                WelcomeView(store: store)
            case .profile:
                ProfileSetupView(store: store)
                    .transition(stepTransition)
            case .birth:
                BirthSetupView(store: store)
                    .transition(stepTransition)
            case .complete:
                MainTabView(store: store)
                    .transition(.opacity)
            }
        }
        .tint(theme.accent)
        .preferredColorScheme(store.appearanceMode.preferredColorScheme)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: store.onboardingStep)
        .sensoryFeedback(.success, trigger: store.conversations.count)
        .task { await store.restoreCloudSessionIfNeeded() }
        .alert(
            "知缘",
            isPresented: Binding(
                get: { store.toastMessage != nil },
                set: { if !$0 { store.toastMessage = nil } }
            )
        ) {
            Button("知道了") { store.toastMessage = nil }
        } message: {
            Text(store.toastMessage ?? "")
        }
    }

    private var stepTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }
}

private struct WelcomeView: View {
    let store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var threadProgress: CGFloat = 0
    @State private var contentVisible = false
    @State private var actionsVisible = false
    @State private var username = ""
    @State private var password = ""

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 64)

                BrandMark(color: theme.accent, progress: threadProgress)
                    .padding(.bottom, 20)

                VStack(spacing: 10) {
                    Text("知缘")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)
                    Text("从理解彼此开始，遇见认真关系")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .opacity(contentVisible ? 1 : 0)
                .offset(y: contentVisible || reduceMotion ? 0 : 10)

                Spacer(minLength: 54)

                VStack(spacing: 12) {
                    TextField("用户名", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                        .padding(14)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    Button("登录") {
                        let submittedPassword = password
                        password = ""
                        Task {
                            _ = await store.signInWithAccount(
                                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                password: submittedPassword
                            )
                        }
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                    .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    Text("使用已有账号登录。新账号暂由管理员创建。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                    #if DEBUG
                    Button("体验演示模式") {
                        store.signInForDemo()
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 4)
                    #endif
                }
                .opacity(actionsVisible ? 1 : 0)
                .offset(y: actionsVisible || reduceMotion ? 0 : 12)
                .disabled(store.isLoading)

                if store.isLoading {
                    ProgressView("正在安全登录…")
                        .padding(.top, 18)
                }
                if let message = store.networkError {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.top, 12)
                    Button("重试恢复登录") {
                        Task { await store.retryCloudSessionRestore() }
                    }
                    .disabled(store.isLoading)
                }

                Spacer(minLength: 36)

                VStack(spacing: 9) {
                    Text("八字内容仅供传统文化与娱乐参考，不预测关系结果。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 18) {
                        Button("隐私政策") {
                            store.toastMessage = "正式隐私政策 URL 待配置"
                        }
                        Button("服务条款") {
                            store.toastMessage = "正式服务条款 URL 待配置"
                        }
                    }
                    .font(.footnote.weight(.medium))
                    Text("演示模式中的人物与资料均为虚构")
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 680)
        }
        .background(theme.canvas)
        .task {
            if reduceMotion {
                threadProgress = 1
                contentVisible = true
                actionsVisible = true
            } else {
                withAnimation(.easeInOut(duration: 0.5)) { threadProgress = 1 }
                try? await Task.sleep(for: .milliseconds(280))
                withAnimation(.easeOut(duration: 0.32)) { contentVisible = true }
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeOut(duration: 0.3)) { actionsVisible = true }
            }
        }
    }
}

private struct OnboardingHeader: View {
    let step: Int
    let total: Int
    let title: String
    let subtitle: String
    let theme: AppDesign

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("第 \(step) 步，共 \(total) 步")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text("\(Int(Double(step) / Double(total) * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
            ProgressView(value: Double(step), total: Double(total))
                .tint(theme.accent)
            SectionHeader(eyebrow: nil, title: title, subtitle: subtitle, theme: theme)
        }
        .padding(.horizontal, AppDesign.pagePadding)
        .padding(.top, 12)
    }
}

private struct ProfileSetupView: View {
    @Bindable var store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppDesign.sectionSpacing) {
                    OnboardingHeader(
                        step: 1,
                        total: 2,
                        title: "先认识你",
                        subtitle: "公开资料帮助对方快速了解真实的你。",
                        theme: theme
                    )

                    VStack(spacing: 14) {
                        ProfilePlaceholder(symbol: "person.fill", theme: theme, height: 132)
                        TextField("昵称", text: $store.draft.nickname)
                            .textFieldStyle(PremiumTextFieldStyle(theme: theme))
                        TextField("用一两句话介绍自己", text: $store.draft.introduction, axis: .vertical)
                            .lineLimit(3...5)
                            .textFieldStyle(PremiumTextFieldStyle(theme: theme))

                        NavigationLink {
                            LocationPickerView(
                                title: "选择当前城市",
                                selectedCountry: $store.currentCityCountry,
                                selectedRegion: $store.currentCityRegion,
                                selectedCityID: $store.draft.cityID,
                                selection: store.selectCurrentCity
                            )
                        } label: {
                            SelectionRow(
                                title: "当前城市",
                                value: LocationCatalog.city(id: store.draft.cityID)?.displayName ?? "请选择",
                                icon: "mappin.and.ellipse",
                                theme: theme
                            )
                        }
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("关系期待")
                            .font(.headline)
                        Picker("关系期待", selection: $store.draft.goal) {
                            ForEach(DatingGoal.allCases) { goal in
                                Text(goal.rawValue).tag(goal)
                            }
                        }
                        .pickerStyle(.segmented)

                        Divider()
                        Text("兴趣（可选）")
                            .font(.headline)
                        InterestGrid(store: store)
                        Text("不填写也能继续，我们不会臆测你的兴趣。")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("我已阅读并接受服务条款与隐私政策", isOn: $store.draft.acceptedTerms)
                        Toggle("我会遵守社区规范", isOn: $store.draft.acceptedGuidelines)
                    }
                    .font(.subheadline)
                    .premiumCard(theme: theme)

                    Button("继续填写生辰信息") {
                        guard store.draft.acceptedTerms && store.draft.acceptedGuidelines else {
                            store.toastMessage = "请先阅读并接受协议与社区规范"
                            return
                        }
                        store.continueFromProfile()
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                }
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.bottom, 32)
            }
            .background(theme.canvas)
            .navigationTitle("建立资料")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct BirthSetupView: View {
    @Bindable var store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppDesign.sectionSpacing) {
                    OnboardingHeader(
                        step: 2,
                        total: 2,
                        title: "创建文化档案",
                        subtitle: "准确地点与时区有助于历法计算，原始资料仅本人可见。",
                        theme: theme
                    )

                    VStack(spacing: 16) {
                        Picker("历法", selection: $store.draft.calendarKind) {
                            ForEach(CalendarInputKind.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)

                        DatePicker("出生日期", selection: $store.draft.birthDate, in: ...Date.now, displayedComponents: .date)
                        Toggle("我不知道出生时刻", isOn: $store.draft.unknownBirthTime)
                        if !store.draft.unknownBirthTime {
                            DatePicker("出生时刻", selection: $store.draft.birthTime, displayedComponents: .hourAndMinute)
                        }
                    }
                    .premiumCard(theme: theme)

                    VStack(spacing: 2) {
                        NavigationLink {
                            LocationPickerView(
                                title: "选择出生城市",
                                selectedCountry: $store.birthCityCountry,
                                selectedRegion: $store.birthCityRegion,
                                selectedCityID: $store.draft.birthCityID,
                                selection: store.selectBirthCity
                            )
                        } label: {
                            SelectionRow(
                                title: "出生城市",
                                value: LocationCatalog.city(id: store.draft.birthCityID)?.displayName ?? "请选择",
                                icon: "building.2",
                                theme: theme
                            )
                        }

                        Divider().padding(.leading, 44)

                        NavigationLink {
                            TimeZonePickerView(selectedID: $store.draft.timeZoneID, mode: store.appearanceMode)
                        } label: {
                            SelectionRow(
                                title: "出生时区",
                                value: store.draft.timeZoneID.isEmpty ? "选择出生城市后自动建议" : TimeZoneOption(id: store.draft.timeZoneID).displayName,
                                icon: "globe.americas",
                                theme: theme
                            )
                        }
                    }
                    .premiumCard(theme: theme)

                    InlineNotice(
                        icon: "lock.shield.fill",
                        title: "你的隐私",
                        text: "准确日期、时刻和地点不会展示给其他用户。历史夏令时将按出生日期处理。",
                        theme: theme
                    )

                    if !store.isAdult {
                        InlineNotice(
                            icon: "exclamationmark.triangle.fill",
                            title: "年龄要求",
                            text: "知缘仅向年满 18 岁的用户开放。",
                            theme: theme
                        )
                    }

                    Button("生成我的文化档案") {
                        store.completeBirthSetup()
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                    .disabled(store.isProfileSaving)
                    if store.isProfileSaving {
                        ProgressView("正在保存资料…")
                    }
                }
                .disabled(store.isProfileSaving)
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.bottom, 32)
            }
            .background(theme.canvas)
            .navigationTitle("生辰资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { store.onboardingStep = .profile }
                        .disabled(store.isProfileSaving)
                }
            }
        }
    }
}

private struct LocationPickerView: View {
    let title: String
    @Binding var selectedCountry: String
    @Binding var selectedRegion: String
    @Binding var selectedCityID: String?
    let selection: (CityOption) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var regions: [RegionOption] { LocationCatalog.regions(countryCode: selectedCountry) }
    private var cities: [CityOption] { LocationCatalog.cities(regionID: selectedRegion, query: query) }

    var body: some View {
        List {
            Section("国家或地区") {
                Picker("国家或地区", selection: $selectedCountry) {
                    ForEach(LocationCatalog.countries) { country in
                        Text(country.name).tag(country.id)
                    }
                }
                .onChange(of: selectedCountry) { _, country in
                    if let first = LocationCatalog.regions(countryCode: country).first {
                        selectedRegion = first.id
                    }
                }
            }
            Section("省、州或地区") {
                Picker("省、州或地区", selection: $selectedRegion) {
                    ForEach(regions) { region in
                        Text(region.name).tag(region.id)
                    }
                }
            }
            Section("城市") {
                ForEach(cities) { city in
                    Button {
                        selectedCityID = city.id
                        selection(city)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(city.name).font(.body.weight(.medium))
                                Text(city.displayName).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selectedCityID == city.id {
                                Image(systemName: "checkmark.circle.fill")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if cities.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .searchable(text: $query, prompt: "搜索目录中的城市")
        .navigationTitle(title)
    }
}

private struct TimeZonePickerView: View {
    @Binding var selectedID: String
    let mode: AppearanceMode
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(TimeZoneCatalog.search(query)) { zone in
            Button {
                selectedID = zone.id
                dismiss()
            } label: {
                HStack {
                    Text(zone.displayName)
                    Spacer()
                    if selectedID == zone.id { Image(systemName: "checkmark.circle.fill") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .searchable(text: $query, prompt: "搜索 IANA 时区")
        .navigationTitle("确认出生时区")
    }
}

private struct MainTabView: View {
    @Bindable var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            Tab("缘分", systemImage: "heart", value: AppTab.discover) {
                HomeView(store: store)
            }
            Tab("喜欢我的", systemImage: "heart.circle.fill", value: AppTab.incomingLikes) {
                IncomingLikesView(store: store)
            }
            Tab("消息", systemImage: "bubble.left.and.bubble.right", value: AppTab.conversations) {
                ConversationListView(store: store)
            }
            .badge(store.unreadCount)
            Tab("我的", systemImage: "person", value: AppTab.account) {
                AccountView(store: store)
            }
        }
        .toolbarBackground(AppDesign(mode: store.appearanceMode).elevated, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

private struct HomeView: View {
    @Bindable var store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            MatchResultsView(store: store)
                .foregroundStyle(theme.primaryText)
                .background(theme.canvas)
                .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct MatchResultsView: View {
    let store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero
    @State private var draggingCandidateID: UUID?
    @State private var isTransitioning = false
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var deckItems: [MatchDeckItem] {
        Array(store.deckCandidates.prefix(3).enumerated()).map { offset, candidate in
            MatchDeckItem(candidate: candidate, depth: offset)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isLoading {
                ProgressView("正在寻找合适的人…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.networkError {
                RetryState(title: "缘分加载失败", message: error, theme: theme) {
                    store.networkError = nil
                }
            } else if store.deckCandidates.isEmpty {
                EmptyState(
                    title: "暂时没有新的缘分",
                    message: "没有符合双方偏好与安全规则的用户，稍后再来看看。",
                    icon: "heart.slash",
                    theme: theme
                )
            } else {
                GeometryReader { proxy in
                    let cardSize = CGSize(
                        width: max(
                            0,
                            proxy.size.width
                                - proxy.safeAreaInsets.leading
                                - proxy.safeAreaInsets.trailing
                                - 20
                        ),
                        height: max(
                            0,
                            proxy.size.height
                                - proxy.safeAreaInsets.top
                                - proxy.safeAreaInsets.bottom
                                - 36
                        )
                    )

                    ZStack {
                        ForEach(deckItems.reversed()) { item in
                            MatchProfileCard(
                                store: store,
                                candidate: item.candidate,
                                cardSize: cardSize,
                                onPass: { commit(.pass, candidate: item.candidate, viewportWidth: proxy.size.width) },
                                onLike: { commit(.like, candidate: item.candidate, viewportWidth: proxy.size.width) }
                            )
                            .scaleEffect(item.depth == 0 ? 1 : 1 - CGFloat(item.depth) * 0.02)
                            .offset(
                                x: draggingCandidateID == item.id ? dragOffset.width : 0,
                                y: draggingCandidateID == item.id ? dragOffset.height * 0.08 : CGFloat(item.depth) * 14
                            )
                            .rotationEffect(.degrees(draggingCandidateID == item.id ? Double(dragOffset.width / 32) : 0))
                            .zIndex(Double(3 - item.depth))
                            .allowsHitTesting(item.depth == 0 && !isTransitioning)
                            .accessibilityHidden(item.depth != 0)
                            .gesture(item.depth == 0 ? dragGesture(for: item.candidate, viewportWidth: proxy.size.width) : nil)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .accessibilityLabel("缘分推荐卡片组")
                    .accessibilityHint("向右轻扫喜欢，向左轻扫略过；轻点姓名查看完整资料")
                }
                .onAppear {
                    resetSwipeState()
                    settleActiveCard()
                }
                .onChange(of: store.deckCandidates.first?.id) { _, _ in
                    resetSwipeState()
                    settleActiveCard()
                }
            }
        }
    }

    private func dragGesture(for candidate: Candidate, viewportWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isTransitioning,
                      abs(value.translation.width) > abs(value.translation.height) * 1.15 else { return }
                draggingCandidateID = candidate.id
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !isTransitioning else { return }
                let horizontalIntent = abs(value.translation.width) > abs(value.translation.height) * 1.15
                let projectedWidth = value.predictedEndTranslation.width
                let accepted = abs(value.translation.width) >= 105 || abs(projectedWidth) >= 180
                guard horizontalIntent, accepted else {
                    withAnimation(.spring(duration: 0.3, bounce: 0.22)) {
                        dragOffset = .zero
                        draggingCandidateID = nil
                    }
                    return
                }
                commit(value.translation.width > 0 ? .like : .pass, candidate: candidate, viewportWidth: viewportWidth)
            }
    }

    private func commit(_ action: RecommendationAction, candidate: Candidate, viewportWidth: CGFloat) {
        guard !isTransitioning, store.deckCandidates.first?.id == candidate.id else { return }
        isTransitioning = true
        draggingCandidateID = candidate.id
        let direction: CGFloat = action == .like ? 1 : -1
        let exitDuration = reduceMotion ? 0.08 : 0.26
        withAnimation(.easeIn(duration: exitDuration)) {
            dragOffset = CGSize(width: direction * max(viewportWidth * 1.35, 520), height: 0)
        }

        Task {
            try? await Task.sleep(for: .seconds(exitDuration))
            var succeeded = false
            withAnimation(reduceMotion ? .easeOut(duration: 0.1) : .spring(duration: 0.34, bounce: 0.16)) {
                succeeded = store.commitRecommendationAction(action, for: candidate)
            }
            if succeeded {
                dragOffset = .zero
                draggingCandidateID = nil
                let promotionDuration = reduceMotion ? 0.1 : 0.34
                try? await Task.sleep(for: .seconds(promotionDuration))
                isTransitioning = false
                settleActiveCard()
            } else {
                withAnimation(.spring(duration: 0.32, bounce: 0.2)) {
                    dragOffset = .zero
                    draggingCandidateID = nil
                }
                isTransitioning = false
                store.toastMessage = store.recommendationActionError ?? "操作未保存，请重试"
            }
        }
    }

    private func settleActiveCard() {
        guard let active = store.deckCandidates.first else { return }
        store.recordProfileView(active.id)
        if store.deckCandidates.count <= 2 {
            store.loadNextDiscoverPage()
        }
    }

    private func resetSwipeState() {
        dragOffset = .zero
        draggingCandidateID = nil
    }
}

private struct MatchDeckItem: Identifiable {
    let candidate: Candidate
    let depth: Int

    var id: UUID { candidate.id }
}

private struct MatchProfileCard: View {
    let store: AppStore
    let candidate: Candidate
    let cardSize: CGSize
    let onPass: () -> Void
    let onLike: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var cityLabel: String {
        LocationCatalog.city(id: candidate.cityID)?.displayName ?? candidate.city
    }
    private var hometownLabel: String? {
        LocationCatalog.city(id: candidate.hometownCityID)?.name
    }
    private var heightLabel: String? {
        candidate.heightCentimeters.map { "\($0) cm" }
    }
    var body: some View {
        ZStack {
            MatchCardPhoto(candidate: candidate, theme: theme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            LinearGradient(
                colors: [.clear, .black.opacity(0.18), .black.opacity(0.9)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack {
                HStack {
                    Spacer()
                    MatchCompatibilityBadge(score: candidate.score)
                }
                .padding(14)

                Spacer(minLength: dynamicTypeSize.isAccessibilitySize ? 80 : 140)

                VStack(alignment: .leading, spacing: dynamicTypeSize.isAccessibilitySize ? 7 : 9) {
                    NavigationLink {
                        CandidateDetailView(store: store, candidate: candidate)
                            .onAppear { store.recordProfileView(candidate.id) }
                    } label: {
                        HStack(spacing: 7) {
                            Text("\(candidate.name)，\(candidate.age)")
                                .font(.title2.bold())
                                .fixedSize(horizontal: false, vertical: true)
                                .lineLimit(2)
                                .layoutPriority(1)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看\(candidate.name)，\(candidate.age)岁的公开资料")
                    .accessibilityHint("打开公开资料和照片")

                    Label(
                        store.candidateDistanceLabel(candidate).map { "\(cityLabel) · \($0)" }
                            ?? "\(cityLabel) · 距离暂不可用",
                        systemImage: "location.fill"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    MatchOverlayTags(
                        interests: candidate.interests,
                        maximumVisible: dynamicTypeSize.isAccessibilitySize ? 2 : 5
                    )

                    Label(candidate.goal.rawValue, systemImage: "heart.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("关系期待：\(candidate.goal.rawValue)")

                    MatchOverlaySupportingDetails(
                        hometown: hometownLabel,
                        height: heightLabel,
                        baziSummary: store.candidateBaziSummary(candidate)
                    )

                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.bottom, dynamicTypeSize.isAccessibilitySize ? 12 : 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: cardSize.width, height: cardSize.height)
        }
        .frame(width: cardSize.width, height: cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(theme.separator, lineWidth: 1)
        }
        .shadow(color: .black.opacity(store.appearanceMode == .night ? 0.2 : 0.07), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "喜欢") { onLike() }
        .accessibilityAction(named: "略过") { onPass() }
    }
}

private struct MatchCardPhoto: View {
    let candidate: Candidate
    let theme: AppDesign

    var body: some View {
        ZStack {
            if candidate.orderedPhotoAssetNames.indices.contains(candidate.primaryPhotoIndex) {
                Image(candidate.orderedPhotoAssetNames[candidate.primaryPhotoIndex])
                    .resizable()
                    .scaledToFill()
                    .accessibilityLabel("\(candidate.name)的主照片")
            } else if let assetName = candidate.photoAssetName, candidate.photoCount > candidate.primaryPhotoIndex {
                ContactSheetPhoto(assetName: assetName, index: candidate.primaryPhotoIndex)
                    .accessibilityLabel("\(candidate.name)的主照片")
            } else {
                ZStack {
                    theme.cultural
                    BrandMark(color: .white.opacity(0.22))
                        .scaleEffect(2.2)
                    VStack(spacing: 10) {
                        Image(systemName: candidate.symbol)
                            .font(.system(size: 72, weight: .light))
                        Text("暂未上传照片")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                }
                .accessibilityLabel("\(candidate.name)暂未上传照片")
            }
        }
        .clipped()
    }
}

private struct MatchOverlayTags: View {
    let interests: [String]
    let maximumVisible: Int

    private var visibleInterests: [String] {
        Array(interests.prefix(maximumVisible))
    }

    private var hiddenCount: Int {
        max(0, interests.count - visibleInterests.count)
    }

    var body: some View {
        if !interests.isEmpty {
            MatchTagFlowLayout(spacing: 7) {
                ForEach(visibleInterests, id: \.self) { interest in
                    overlayChip(interest)
                }
                if hiddenCount > 0 {
                    overlayChip("+\(hiddenCount)")
                        .accessibilityLabel("另有\(hiddenCount)个标签，可在完整资料中查看")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("注册标签：\(interests.joined(separator: "、"))")
        }
    }

    private func overlayChip(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.32), in: Capsule())
            .overlay {
                Capsule().stroke(.white.opacity(0.22), lineWidth: 0.5)
            }
    }
}

private struct MatchOverlaySupportingDetails: View {
    let hometown: String?
    let height: String?
    let baziSummary: String

    private var displayText: String {
        let hometownText = hometown.map { "来自\($0)" } ?? "籍贯未填写"
        let heightText = height ?? "身高未填写"
        return [hometownText, heightText, baziSummary].joined(separator: " · ")
    }

    var body: some View {
        Text(displayText)
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.82))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(3)
            .accessibilityLabel(displayText)
    }
}

private struct MatchCompatibilityBadge: View {
    let score: Int

    private var validScore: Int? {
        (0...100).contains(score) ? score : nil
    }

    var body: some View {
        Text(validScore.map(String.init) ?? "—")
            .font(.headline.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.black.opacity(0.62), in: Capsule())
            .overlay {
                Capsule()
                    .stroke(.white.opacity(0.2), lineWidth: 0.5)
            }
            .accessibilityLabel(
                validScore.map { "八字文化契合指数 \($0)，满分一百，不代表关系成功概率" }
                    ?? "八字文化契合指数暂不可用"
            )
    }
}

private struct MatchIdentitySection: View {
    let name: String
    let age: Int

    var body: some View {
        Text("\(name)，\(age)")
            .font(.title2.bold())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHeading(.h2)
    }
}

private struct MatchLocationSection: View {
    let city: String
    let distance: String?
    let theme: AppDesign

    private var displayText: String {
        distance.map { "\(city) · \($0)" } ?? "\(city) · 距离暂不可用"
    }

    var body: some View {
        Label(displayText, systemImage: "location.fill")
            .font(.subheadline)
            .foregroundStyle(theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MatchTagSection: View {
    let interests: [String]
    var maximumVisible: Int? = nil
    let theme: AppDesign

    private var visibleInterests: [String] {
        guard let maximumVisible else { return interests }
        return Array(interests.prefix(maximumVisible))
    }

    private var hiddenCount: Int {
        max(0, interests.count - visibleInterests.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if interests.isEmpty {
                Text("标签未填写")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            } else {
                MatchTagFlowLayout(spacing: 7) {
                    ForEach(visibleInterests, id: \.self) { interest in
                        Text(interest)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(theme.cultural)
                            .background(theme.cultural.opacity(0.09), in: Capsule())
                    }
                    if hiddenCount > 0 {
                        Text("+\(hiddenCount)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(theme.secondaryText)
                            .background(theme.surface, in: Capsule())
                            .accessibilityLabel("另有\(hiddenCount)个标签，可在完整资料中查看")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("注册标签：\(interests.joined(separator: "、"))")
            }
        }
    }
}

private struct MatchRelationshipSection: View {
    let goal: String
    let theme: AppDesign

    var body: some View {
        Label(goal, systemImage: "heart.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.accent)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("关系期待：\(goal)")
    }
}

private struct MatchSupportingDetails: View {
    let hometown: String?
    let height: String?
    let baziSummary: String
    let theme: AppDesign

    private var displayText: String {
        let hometownText = hometown.map { "来自\($0)" } ?? "籍贯未填写"
        let heightText = height ?? "身高未填写"
        return [hometownText, heightText, baziSummary].joined(separator: " · ")
    }

    var body: some View {
        Text(displayText)
            .font(.footnote)
            .foregroundStyle(theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(3)
            .accessibilityLabel(displayText)
    }
}

private struct MatchTagFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > width {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            measuredWidth = max(measuredWidth, currentX + size.width)
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }

        return CGSize(width: min(width, measuredWidth), height: currentY + lineHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

private struct TodayView: View {
    let store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        if let error = store.networkError {
            RetryState(title: "暂时无法获取推荐", message: error, theme: theme) {
                store.networkError = nil
            }
        } else if let candidate = store.visibleCandidates.first {
            ScrollView {
                VStack(spacing: 16) {
                    if store.demoMode {
                        Text("演示资料")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HeroProfileCard(store: store, candidate: candidate, immersive: false)
                    Text("每日最多 5 人 · 已完成年龄、封禁、拉黑、资料与双方偏好过滤")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.bottom, 24)
            }
        } else {
            EmptyState(title: "今天先到这里", message: "暂时没有符合条件的人，我们不会用虚构账号填充生产推荐。", icon: "moon.stars", theme: theme)
        }
    }
}

private struct DiscoverView: View {
    let store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        if let error = store.discoverError {
            RetryState(title: "发现加载失败", message: error, theme: theme) {
                store.discoverError = nil
            }
        } else if store.discoverCandidates.isEmpty {
            EmptyState(title: "暂无发现推荐", message: "稍后再来看看新的缘分。", icon: "sparkles", theme: theme)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(store.discoverCandidates) { candidate in
                        HeroProfileCard(store: store, candidate: candidate, immersive: true)
                            .containerRelativeFrame(.vertical, count: 1, spacing: 0)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)
                            .onAppear {
                                if candidate.id == store.discoverCandidates.last?.id {
                                    store.loadNextDiscoverPage()
                                }
                            }
                    }
                    if store.discoverIsLoading {
                        ProgressView("正在加载更多…").padding()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .accessibilityLabel("发现推荐，上下滑动切换人物")
        }
    }
}

private struct CityView: View {
    @Bindable var store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink {
                LocationPickerView(
                    title: "选择浏览城市",
                    selectedCountry: $store.currentCityCountry,
                    selectedRegion: $store.currentCityRegion,
                    selectedCityID: $store.browsingCityID,
                    selection: store.selectBrowsingCity
                )
            } label: {
                SelectionRow(
                    title: "正在浏览",
                    value: store.activeBrowsingCity?.displayName ?? "选择城市",
                    icon: "location.fill",
                    theme: theme
                )
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.vertical, 10)
            }

            if store.activeBrowsingCity == nil {
                EmptyState(title: "选择一个城市", message: "浏览筛选不会修改你的当前城市或出生城市。", icon: "map", theme: theme)
            } else if store.cityCandidates.isEmpty {
                EmptyState(title: "这里暂时没有推荐", message: "没有符合资格与双方偏好的用户。", icon: "person.2.slash", theme: theme)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(store.cityCandidates) { candidate in
                            NavigationLink {
                                CandidateDetailView(store: store, candidate: candidate)
                            } label: {
                                CityProfileTile(candidate: candidate, theme: theme)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, AppDesign.pagePadding)
                    .padding(.bottom, 24)
                }
            }
        }
    }
}

private struct HeroProfileCard: View {
    let store: AppStore
    let candidate: Candidate
    let immersive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var liked = false

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottom) {
                ProfileArtwork(candidate: candidate, theme: theme)
                    .frame(minHeight: immersive ? 420 : 390)
                    .clipShape(RoundedRectangle(cornerRadius: 30))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .lastTextBaseline) {
                        Text(candidate.name)
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        Text("\(candidate.age)")
                            .font(.title2.weight(.medium))
                        Spacer()
                        Label("\(candidate.score)", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(.black.opacity(0.34), in: Capsule())
                    }
                    Label(candidate.city, systemImage: "mappin")
                        .font(.subheadline.weight(.medium))
                    Text(candidate.intro)
                        .font(.body)
                        .lineLimit(immersive ? 3 : 2)
                    if let highlight = candidate.explanation.shared.first {
                        Label(highlight, systemImage: "link")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                    }
                }
                .foregroundStyle(.white)
                .padding(20)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.76)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 30))
                }
            }

            HStack(spacing: 20) {
                Menu {
                    Button("举报资料", systemImage: "exclamationmark.bubble") {
                        store.reportProfile(candidate.name)
                    }
                    Button("拉黑用户", systemImage: "hand.raised.fill", role: .destructive) {
                        store.blockCandidate(candidate)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(theme.surface, in: Circle())
                }
                .accessibilityLabel("安全与更多操作")

                CircularActionButton(title: "略过", systemImage: "xmark", color: theme.secondaryText) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        store.skip(candidate)
                    }
                }

                CircularActionButton(title: "表达心动", systemImage: liked || candidate.isInterested ? "heart.fill" : "heart", color: theme.accent) {
                    liked = true
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.2)) {
                        store.expressInterest(in: candidate)
                    }
                }
                .scaleEffect(liked && !reduceMotion ? 1.06 : 1)

                NavigationLink {
                    CandidateDetailView(store: store, candidate: candidate)
                } label: {
                    Image(systemName: "text.magnifyingglass")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(theme.cultural)
                        .background(theme.surface, in: Circle())
                }
                .accessibilityLabel("查看匹配解释")
            }
        }
        .padding(.vertical, 8)
    }
}

private struct ProfileArtwork: View {
    let candidate: Candidate
    let theme: AppDesign
    @State private var selectedPhoto = 0

    var body: some View {
        Group {
            if !candidate.orderedPhotoAssetNames.isEmpty {
                TabView(selection: $selectedPhoto) {
                    ForEach(Array(candidate.orderedPhotoAssetNames.enumerated()), id: \.offset) { index, assetName in
                        Image(assetName)
                            .resizable()
                            .scaledToFill()
                            .tag(index)
                            .accessibilityLabel(
                                "\(candidate.name)的第 \(index + 1) 张照片，共 \(candidate.orderedPhotoAssetNames.count) 张"
                            )
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .onAppear {
                    selectedPhoto = candidate.orderedPhotoAssetNames.indices.contains(candidate.primaryPhotoIndex)
                        ? candidate.primaryPhotoIndex
                        : 0
                }
            } else if let assetName = candidate.photoAssetName, candidate.photoCount == 4 {
                TabView(selection: $selectedPhoto) {
                    ForEach(0..<4, id: \.self) { index in
                        ContactSheetPhoto(assetName: assetName, index: index)
                            .tag(index)
                            .accessibilityLabel("\(candidate.name)的第 \(index + 1) 张照片，共 4 张")
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
            } else {
                ZStack {
                    theme.cultural
                    Circle()
                        .fill(theme.accent.opacity(0.22))
                        .frame(width: 260, height: 260)
                        .offset(x: 88, y: -88)
                    BrandMark(color: .white.opacity(0.20))
                        .scaleEffect(2.4)
                        .offset(x: -80, y: 90)
                    Image(systemName: candidate.symbol)
                        .font(.system(size: 96, weight: .light))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .accessibilityLabel("\(candidate.name)暂无测试照片")
            }
        }
    }
}

private struct ContactSheetPhoto: View {
    let assetName: String
    let index: Int

    var body: some View {
        GeometryReader { proxy in
            let column = CGFloat(index % 2)
            let row = CGFloat(index / 2)
            Image(assetName)
                .resizable()
                .scaledToFill()
                .frame(width: proxy.size.width * 2, height: proxy.size.height * 2)
                .offset(x: -column * proxy.size.width, y: -row * proxy.size.height)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
        }
    }
}

private struct CityProfileTile: View {
    let candidate: Candidate
    let theme: AppDesign

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProfileArtwork(candidate: candidate, theme: theme)
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            Text("\(candidate.name)，\(candidate.age)")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text(candidate.city)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        }
        .padding(10)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).stroke(theme.separator) }
    }
}

private struct CandidateDetailView: View {
    let store: AppStore
    let candidate: Candidate
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var cityLabel: String {
        LocationCatalog.city(id: candidate.cityID)?.displayName ?? candidate.city
    }
    private var hometownLabel: String? {
        LocationCatalog.city(id: candidate.hometownCityID)?.name
    }
    private var heightLabel: String? {
        candidate.heightCentimeters.map { "\($0) cm" }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                PublicProfileGallery(candidate: candidate, theme: theme)

                SectionHeader(
                    eyebrow: cityLabel,
                    title: "\(candidate.name)，\(candidate.age)",
                    subtitle: candidate.intro,
                    theme: theme
                )

                VStack(alignment: .leading, spacing: 14) {
                    MatchLocationSection(
                        city: cityLabel,
                        distance: store.candidateDistanceLabel(candidate),
                        theme: theme
                    )
                    MatchTagSection(interests: candidate.interests, theme: theme)
                    MatchRelationshipSection(goal: candidate.goal.rawValue, theme: theme)
                    MatchSupportingDetails(
                        hometown: hometownLabel,
                        height: heightLabel,
                        baziSummary: store.candidateBaziSummary(candidate),
                        theme: theme
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .premiumCard(theme: theme)

                CompatibilitySummary(candidate: candidate, store: store, theme: theme)

                DetailSection(title: "文化解读", icon: "circle.hexagongrid", lines: candidate.explanation.cultural, theme: theme)
                DetailSection(title: "共同之处", icon: "person.2", lines: candidate.explanation.shared, theme: theme)
                DetailSection(title: "关系期待", icon: "heart.text.clipboard", lines: candidate.explanation.expectations, theme: theme)
                DetailSection(title: "可以聊聊", icon: "bubble.left", lines: candidate.explanation.icebreakers, theme: theme)

                Menu("安全与关系操作") {
                    Button("举报资料", systemImage: "exclamationmark.bubble") { store.reportProfile(candidate.name) }
                    Button("略过此人", systemImage: "eye.slash") { store.skip(candidate) }
                    Button("拉黑用户", systemImage: "hand.raised.fill", role: .destructive) { store.blockCandidate(candidate) }
                }
                .buttonStyle(.bordered)
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("人物资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

private struct PublicProfileGallery: View {
    let candidate: Candidate
    let theme: AppDesign
    @State private var selectedPhoto: Int
    @State private var isViewerPresented = false

    init(candidate: Candidate, theme: AppDesign) {
        self.candidate = candidate
        self.theme = theme
        let safePrimary = (0..<max(candidate.photoCount, 1)).contains(candidate.primaryPhotoIndex)
            ? candidate.primaryPhotoIndex
            : 0
        _selectedPhoto = State(initialValue: safePrimary)
    }

    private var availablePhotoIndices: [Int] {
        if !candidate.orderedPhotoAssetNames.isEmpty {
            return Array(candidate.orderedPhotoAssetNames.indices)
        }
        guard candidate.photoAssetName != nil else { return [] }
        return Array(0..<min(max(candidate.photoCount, 0), 4))
    }

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if candidate.orderedPhotoAssetNames.indices.contains(selectedPhoto) {
                    Image(candidate.orderedPhotoAssetNames[selectedPhoto])
                        .resizable()
                        .scaledToFill()
                        .accessibilityLabel(
                            "\(candidate.name)的第 \(selectedPhoto + 1) 张照片，共 \(availablePhotoIndices.count) 张"
                        )
                } else if let assetName = candidate.photoAssetName,
                          availablePhotoIndices.contains(selectedPhoto) {
                    ContactSheetPhoto(assetName: assetName, index: selectedPhoto)
                        .accessibilityLabel(
                            "\(candidate.name)的第 \(selectedPhoto + 1) 张照片，共 \(availablePhotoIndices.count) 张"
                        )
                } else {
                    ProfileArtwork(candidate: candidate, theme: theme)
                }
            }
            .frame(height: 390)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .onTapGesture {
                guard !availablePhotoIndices.isEmpty else { return }
                isViewerPresented = true
            }
            .accessibilityHint(availablePhotoIndices.isEmpty ? "" : "轻点全屏查看照片")

            if availablePhotoIndices.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(availablePhotoIndices, id: \.self) { index in
                            Button {
                                selectedPhoto = index
                            } label: {
                                galleryPhoto(at: index)
                                    .frame(width: 66, height: 82)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .stroke(
                                                selectedPhoto == index ? theme.accent : theme.separator,
                                                lineWidth: selectedPhoto == index ? 3 : 1
                                            )
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("查看第 \(index + 1) 张照片")
                            .accessibilityAddTraits(selectedPhoto == index ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
        .fullScreenCover(isPresented: $isViewerPresented) {
            NavigationStack {
                TabView(selection: $selectedPhoto) {
                    ForEach(availablePhotoIndices, id: \.self) { index in
                        galleryPhoto(at: index)
                            .tag(index)
                            .accessibilityLabel(
                                "\(candidate.name)的第 \(index + 1) 张照片，共 \(availablePhotoIndices.count) 张"
                            )
                    }
                }
                .background(Color.black)
                .tabViewStyle(.page(indexDisplayMode: .always))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { isViewerPresented = false }
                            .foregroundStyle(.white)
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder
    private func galleryPhoto(at index: Int) -> some View {
        if candidate.orderedPhotoAssetNames.indices.contains(index) {
            Image(candidate.orderedPhotoAssetNames[index])
                .resizable()
                .scaledToFill()
        } else if let assetName = candidate.photoAssetName {
            ContactSheetPhoto(assetName: assetName, index: index)
        }
    }
}

private struct CompatibilitySummary: View {
    let candidate: Candidate
    let store: AppStore
    let theme: AppDesign

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(theme.separator, lineWidth: 7)
                Circle()
                    .trim(from: 0, to: Double(candidate.score) / 100)
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(candidate.score)")
                    .font(.title2.bold())
            }
            .frame(width: 78, height: 78)
            .accessibilityLabel("文化契合指数 \(candidate.score)")

            VStack(alignment: .leading, spacing: 5) {
                Text("文化契合指数")
                    .font(.headline)
                Text(store.interestWeightExplanation)
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .premiumCard(theme: theme)
    }
}

private struct DetailSection: View {
    let title: String
    let icon: String
    let lines: [String]
    let theme: AppDesign

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(theme.cultural)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(theme.accent).frame(width: 5, height: 5).padding(.top, 8)
                    Text(line).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .premiumCard(theme: theme)
    }
}

private struct IncomingLikesView: View {
    let store: AppStore
    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            Group {
                if store.incomingLikesIsLoading && store.incomingLikes.isEmpty {
                    ProgressView("正在更新喜欢你的人…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = store.incomingLikesError {
                    RetryState(title: "暂时无法加载", message: error, theme: theme) {
                        Task { await store.refreshIncomingLikes() }
                    }
                } else if store.incomingLikes.isEmpty {
                    EmptyState(
                        title: "还没有收到喜欢",
                        message: "新的喜欢会出现在这里；已撤回、已拉黑或不可用的账号不会显示。",
                        icon: "heart",
                        theme: theme
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if store.demoMode {
                                Label("开发演示数据", systemImage: "hammer.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                            }

                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(store.incomingLikes) { like in
                                    IncomingLikeTile(store: store, item: like, theme: theme)
                                        .onAppear {
                                            if like.id == store.incomingLikes.last?.id {
                                                store.loadNextIncomingLikesPage()
                                            }
                                        }
                                }
                            }

                            if store.incomingLikesIsLoading {
                                ProgressView("正在加载更多…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            } else if !store.incomingLikesHasMore {
                                Text("已显示全部喜欢")
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryText)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                        }
                        .padding(AppDesign.pagePadding)
                    }
                    .refreshable { await store.refreshIncomingLikes() }
                }
            }
            .background(theme.canvas)
            .navigationTitle("喜欢我的")
        }
    }
}

private struct IncomingLikeTile: View {
    let store: AppStore
    let item: IncomingLikePresentation
    let theme: AppDesign

    private var cityLabel: String {
        LocationCatalog.city(id: item.candidate.cityID)?.displayName ?? item.candidate.city
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationLink {
                CandidateDetailView(store: store, candidate: item.candidate)
                    .onAppear { store.recordProfileView(item.candidate.id) }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    MatchCardPhoto(candidate: item.candidate, theme: theme)
                        .frame(height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(item.candidate.name)，\(item.candidate.age)")
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                            .lineLimit(1)
                        Text(cityLabel)
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.top, 9)
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .clipped()
            .accessibilityLabel("查看\(item.candidate.name)的资料，\(item.candidate.age)岁，\(cityLabel)")
            .accessibilityIdentifier("incoming-like-profile-\(item.candidate.id.uuidString)")

            Button {
                store.expressInterest(in: item.candidate)
            } label: {
                Label(item.candidate.isInterested ? "已喜欢" : "喜欢回去", systemImage: item.candidate.isInterested ? "heart.fill" : "heart")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accent)
            .disabled(item.candidate.isInterested)
            .accessibilityHint(item.candidate.isInterested ? "你们已经互相表达喜欢" : "表达喜欢后将形成互相喜欢")
            .accessibilityIdentifier("incoming-like-back-\(item.candidate.id.uuidString)")
        }
        .padding(6)
        .background(theme.elevated, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(theme.separator, lineWidth: 1)
        }
        .clipped()
    }
}

private struct CulturalProfileView: View {
    let store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                    SectionHeader(
                        eyebrow: "传统文化 · 娱乐参考",
                        title: "我的文化档案",
                        subtitle: store.culturalProfile.isComplete ? "四柱与五行的简明文化解读" : "出生时刻未知，当前为三柱档案",
                        theme: theme
                    )

                    HStack(spacing: 8) {
                        ForEach(store.culturalProfile.pillars) { pillar in
                            VStack(spacing: 8) {
                                Text(pillar.title).font(.caption).foregroundStyle(theme.secondaryText)
                                Text(pillar.stemBranch).font(.title3.bold())
                                Text(pillar.element).font(.caption2).foregroundStyle(theme.accent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
                        }
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        Text("五行分布").font(.headline)
                        ForEach(store.culturalProfile.elements, id: \.name) { element in
                            VStack(spacing: 5) {
                                HStack {
                                    Text(element.name)
                                    Spacer()
                                    Text(element.value, format: .percent).monospacedDigit()
                                }
                                ProgressView(value: element.value).tint(elementColor(element.name))
                            }
                        }
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("文化摘要").font(.headline)
                        Text(store.culturalProfile.summary)
                        Divider()
                        Label("其他用户只能看到你授权的摘要", systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 12) {
                        Label("AI 文化洞察", systemImage: "sparkles")
                            .font(.headline)
                            .foregroundStyle(theme.cultural)
                        Text("即将推出")
                            .font(.title3.bold())
                        Text("当前功能未启用，不会调用外部 AI 或显示虚构分析。未来发送资料前会单独征得你的同意。")
                            .foregroundStyle(theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .premiumCard(theme: theme)
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("文化档案")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func elementColor(_ element: String) -> Color {
        switch element {
        case "木": Color.green
        case "火": theme.accent
        case "土": Color.brown
        case "金": Color.gray
        default: Color.blue
        }
    }
}

private struct ConversationListView: View {
    let store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            Group {
                if store.conversations.isEmpty {
                    EmptyState(title: "还没有对话", message: "双方都表达兴趣后，才能开始聊天。", icon: "bubble.left.and.bubble.right", theme: theme)
                } else {
                    List(store.conversations) { conversation in
                        NavigationLink {
                            ConversationView(store: store, conversationID: conversation.id)
                        } label: {
                            HStack(spacing: 14) {
                                MiniAvatar(symbol: conversation.symbol, theme: theme)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(conversation.name).font(.headline)
                                        if conversation.isBlocked {
                                            Text("已拉黑").font(.caption2).foregroundStyle(theme.accent)
                                        }
                                    }
                                    Text(conversation.messages.last?.text ?? "开始聊天")
                                        .font(.subheadline)
                                        .foregroundStyle(theme.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if conversation.unreadCount > 0 {
                                    Text("\(conversation.unreadCount)")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .padding(7)
                                        .background(theme.accent, in: Circle())
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(theme.canvas)
            .navigationTitle("消息")
        }
    }
}

private struct ConversationView: View {
    let store: AppStore
    let conversationID: UUID
    @State private var draftMessage = ""
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var conversation: Conversation? { store.conversation(for: conversationID) }

    var body: some View {
        VStack(spacing: 0) {
            if let conversation {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Text("互相尊重，认真交流")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .padding(.vertical, 8)

                        ForEach(conversation.messages) { message in
                            MessageBubble(message: message, theme: theme) {
                                store.retryMessage(message.id, in: conversationID)
                            }
                        }
                    }
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)

                if conversation.isMatched && !conversation.isBlocked {
                    HStack(alignment: .bottom, spacing: 10) {
                        TextField("输入文字消息", text: $draftMessage, axis: .vertical)
                            .lineLimit(1...4)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
                        Button {
                            let text = draftMessage
                            draftMessage = ""
                            store.sendMessage(text, in: conversationID)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
                        }
                        .accessibilityLabel("发送消息")
                        .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding()
                    .background(theme.elevated)
                } else {
                    Text(conversation.isBlocked ? "已拉黑，无法继续发送消息" : "已解除匹配，无法继续发送消息")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .padding()
                }
            }
        }
        .background(theme.canvas)
        .navigationTitle(conversation?.name ?? "对话")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("举报消息", systemImage: "exclamationmark.bubble") { store.reportMessage() }
                    Button("解除匹配", systemImage: "heart.slash") { store.unmatch(conversationID) }
                    Button("拉黑用户", systemImage: "hand.raised.fill", role: .destructive) { store.block(conversationID) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear { store.markRead(conversationID) }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let theme: AppDesign
    let retry: () -> Void

    var body: some View {
        HStack {
            if message.isMine { Spacer(minLength: 48) }
            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 4) {
                Text(message.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .foregroundStyle(message.isMine ? .white : theme.primaryText)
                    .background(message.isMine ? theme.cultural : theme.surface, in: RoundedRectangle(cornerRadius: 18))
                HStack(spacing: 6) {
                    Text(message.timestamp, format: .dateTime.hour().minute())
                    if message.isMine { Text(message.delivery.rawValue) }
                }
                .font(.caption2)
                .foregroundStyle(theme.secondaryText)
                if message.delivery == .failed {
                    Button("发送失败，点按重试", action: retry)
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
            }
            if !message.isMine { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(message.senderName)：\(message.text)，\(message.delivery.rawValue)")
    }
}

private struct AccountView: View {
    @Bindable var store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        if let primary = store.publicProfile.photos.first(where: \.isPrimary) {
                            ManagedPhotoImage(store: store, photo: primary, thumbnail: true)
                                .frame(width: 48, height: 48)
                                .clipShape(Circle())
                        } else {
                            MiniAvatar(symbol: "person.fill", theme: theme)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.draft.nickname.isEmpty ? "演示用户" : store.draft.nickname)
                                .font(.headline)
                            Text(LocationCatalog.city(id: store.draft.cityID)?.displayName ?? "尚未选择城市")
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("我的资料") {
                    NavigationLink {
                        CulturalProfileView(store: store)
                    } label: {
                        Label("文化档案", systemImage: "circle.hexagongrid")
                    }
                    .accessibilityIdentifier("account-cultural-profile")
                    NavigationLink {
                        PhotoManagementView(store: store)
                    } label: {
                        LabeledContent("照片管理", value: store.publicProfile.photos.isEmpty ? "添加照片" : "\(store.publicProfile.photos.count) 张")
                    }
                    NavigationLink("编辑资料") {
                        EditPublicProfileView(store: store)
                    }
                    NavigationLink("公开资料预览") {
                        MyPublicProfileView(store: store)
                    }
                    if !store.publicProfile.introduction.isEmpty {
                        Text(store.publicProfile.introduction)
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(3)
                    }
                }

                Section("外观") {
                    Picker("外观模式", selection: $store.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section("登录与账号连接") {
                    LabeledContent("当前登录", value: store.authenticationLabel)
                    if store.isCloudAccount {
                        Text("个人介绍和出生资料已连接云端。照片暂存于此设备。")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                    }
                }

                Section("隐私与安全") {
                    Toggle("仅分享已授权的文化摘要", isOn: $store.privacySummaryOnly)
                    LabeledContent("私密生辰资料", value: "仅本人可见")
                    NavigationLink {
                        BlockedUsersView(store: store)
                    } label: {
                        LabeledContent("已拉黑用户", value: "\(store.blockedCandidates.count)")
                    }
                    NavigationLink("隐私政策") {
                        PolicyView(title: "隐私政策", text: "[隐私政策 URL]", mode: store.appearanceMode)
                    }
                    NavigationLink("服务条款") {
                        PolicyView(title: "服务条款", text: "[服务条款 URL]", mode: store.appearanceMode)
                    }
                    NavigationLink("社区规范") {
                        PolicyView(title: "社区规范", text: "禁止骚扰、歧视、色情、欺诈与威胁；举报将进入审核流程。", mode: store.appearanceMode)
                    }
                }

                Section("支持") {
                    LabeledContent("客户支持", value: store.supportAddress)
                }

                Section("账户") {
                    Button("退出登录") {
                        store.signOut()
                    }
                    if !store.isCloudAccount {
                        Button("删除演示账户与本地数据", role: .destructive) {
                            store.showDeleteConfirmation = true
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.canvas)
            .navigationTitle("我的")
            .confirmationDialog("确认删除账户？", isPresented: $store.showDeleteConfirmation, titleVisibility: .visible) {
                Button("删除账户与所有本地数据", role: .destructive) { store.deleteAccount() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("生产版会由服务器级联删除公开资料、私密生辰、匹配和消息。")
            }
        }
    }
}

private struct BlockedUsersView: View {
    @Bindable var store: AppStore
    @State private var candidateToUnblock: Candidate?
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        Group {
            if store.blockedCandidates.isEmpty {
                ContentUnavailableView("暂无已拉黑用户", systemImage: "person.crop.circle.badge.checkmark", description: Text("拉黑后，对方会立即从今日缘分、发现和同城中移除。"))
            } else {
                List(store.blockedCandidates) { candidate in
                    HStack(spacing: 12) {
                        MiniAvatar(symbol: candidate.symbol, theme: theme)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.name).font(.headline)
                            Text(candidate.city).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Button("解除拉黑") { candidateToUnblock = candidate }
                            .buttonStyle(.bordered)
                            .disabled(store.pendingBlockCandidateIDs.contains(candidate.id))
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(theme.canvas)
        .navigationTitle("已拉黑用户")
        .confirmationDialog("解除对方的拉黑？", isPresented: Binding(
            get: { candidateToUnblock != nil },
            set: { if !$0 { candidateToUnblock = nil } }
        ), titleVisibility: .visible) {
            Button("解除拉黑") {
                if let candidateToUnblock { store.unblock(candidateToUnblock) }
                candidateToUnblock = nil
            }
            Button("取消", role: .cancel) { candidateToUnblock = nil }
        } message: {
            Text("不会自动恢复以前的匹配或消息权限。若对方仍拉黑你，双方仍会互相排除。")
        }
    }
}

private struct PolicyView: View {
    let title: String
    let text: String
    let mode: AppearanceMode
    private var theme: AppDesign { AppDesign(mode: mode) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                InlineNotice(icon: "exclamationmark.triangle.fill", title: "发布前必须替换", text: text, theme: theme)
                Text("此页面用于验证导航和可访问性，不构成正式法律文本。")
                    .foregroundStyle(theme.secondaryText)
            }
            .padding()
        }
        .background(theme.canvas)
        .navigationTitle(title)
    }
}

private struct InterestGrid: View {
    let store: AppStore
    private let columns = [GridItem(.adaptive(minimum: 76), spacing: 8)]
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(store.availableInterests, id: \.self) { interest in
                Button {
                    store.toggleInterest(interest)
                } label: {
                    Text(interest)
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(store.draft.interests.contains(interest) ? .white : theme.primaryText)
                        .background(store.draft.interests.contains(interest) ? theme.cultural : theme.surface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(store.draft.interests.contains(interest) ? .isSelected : [])
            }
        }
    }
}

private struct ProfilePlaceholder: View {
    let symbol: String
    let theme: AppDesign
    let height: CGFloat

    var body: some View {
        ZStack {
            theme.cultural.opacity(0.12)
            BrandMark(color: theme.cultural.opacity(0.16)).scaleEffect(1.8)
            Image(systemName: symbol)
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(theme.cultural)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .accessibilityLabel("个人照片占位区域")
    }
}

private struct MiniAvatar: View {
    let symbol: String
    let theme: AppDesign

    var body: some View {
        ZStack {
            Circle().fill(theme.cultural)
            Image(systemName: symbol).foregroundStyle(.white).font(.title3)
        }
        .frame(width: 52, height: 52)
        .accessibilityHidden(true)
    }
}

private struct SelectionRow: View {
    let title: String
    let value: String
    let icon: String
    let theme: AppDesign

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 24)
                .foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(theme.secondaryText)
                Text(value).font(.body.weight(.medium)).foregroundStyle(theme.primaryText).lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(theme.secondaryText)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct InlineNotice: View {
    let icon: String
    let title: String
    let text: String
    let theme: AppDesign

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(theme.secondaryText)
            }
            Spacer()
        }
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

private struct EmptyState: View {
    let title: String
    let message: String
    let icon: String
    let theme: AppDesign

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(message)
        }
        .foregroundStyle(theme.primaryText)
    }
}

private struct RetryState: View {
    let title: String
    let message: String
    let theme: AppDesign
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("重试", action: retry)
                .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(theme.primaryText)
    }
}

private struct PremiumTextFieldStyle: TextFieldStyle {
    let theme: AppDesign

    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

#Preview {
    ContentView()
}

