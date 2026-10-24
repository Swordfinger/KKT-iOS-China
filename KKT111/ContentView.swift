import AuthenticationServices
import PhotosUI
import SwiftUI
import Translation
import UIKit

struct ContentView: View {
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase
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
                    .id(store.currentUserID)
                    .transition(.opacity)
            }
        }
        .tint(theme.accent)
        .preferredColorScheme(store.appearanceMode.preferredColorScheme)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: store.onboardingStep)
        .sensoryFeedback(.success, trigger: store.conversations.count)
        .task { await store.restoreCloudSessionIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.persistLocalAccount() }
        }
        .alert(
            "KKT",
            isPresented: Binding(
                get: { store.toastMessage != nil },
                set: { if !$0 { store.toastMessage = nil } }
            )
        ) {
            Button("OK") { store.toastMessage = nil }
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
    @State private var loginMethod: CloudBaseLoginMethod?

    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 64)

                BrandMark(color: theme.accent, progress: threadProgress)
                    .padding(.bottom, 20)

                VStack(spacing: 10) {
                    Text("KKT")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.primaryText)
                    Text("Meaningful relationships begin with understanding")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .opacity(contentVisible ? 1 : 0)
                .offset(y: contentVisible || reduceMotion ? 0 : 10)

                Spacer(minLength: 54)

                VStack(spacing: 12) {
                    Button {
                        store.signInWithWeChat()
                    } label: {
                        Label("Continue with WeChat", systemImage: "message.fill")
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                    .accessibilityHint("Requires WeChat and completed Open Platform configuration")

                    HStack(spacing: 12) {
                        Button { loginMethod = .username } label: {
                            Label("Username", systemImage: "person.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        Button { loginMethod = .phone } label: {
                            Label("Phone Number", systemImage: "phone.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(theme.accent)

                    #if DEBUG
                    Button("Try Demo Mode") {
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
                    ProgressView("Signing in securely…")
                        .padding(.top, 18)
                    Button("Cancel") { store.signOut() }
                        .padding(.top, 8)
                }
                if let error = store.networkError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(theme.accent)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                    Button("Retry Session Restore") {
                        Task { await store.retryCloudSessionRestore() }
                    }
                    .disabled(store.isLoading)
                }

                Spacer(minLength: 36)

                VStack(spacing: 9) {
                    Text("Bazi content is for cultural and entertainment reference only and does not predict relationship outcomes.")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 18) {
                        Button("Privacy Policy") {
                            store.toastMessage = String(localized: "The production privacy policy URL has not been configured.")
                        }
                        Button("Terms of Service") {
                            store.toastMessage = String(localized: "The production terms URL has not been configured.")
                        }
                    }
                    .font(.footnote.weight(.medium))
                    Text("People and profiles in demo mode are fictional")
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
        .sheet(item: $loginMethod) { method in
            CloudBaseLoginView(store: store, method: method)
        }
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
                Text("Step \(step) of \(total)")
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
                        title: String(localized: "Tell us about yourself"),
                        subtitle: String(localized: "Your public profile helps others get to know the real you."),
                        theme: theme
                    )

                    VStack(spacing: 14) {
                        ProfilePlaceholder(symbol: "person.fill", theme: theme, height: 132)
                        TextField("Nickname", text: $store.draft.nickname)
                            .textFieldStyle(PremiumTextFieldStyle(theme: theme))
                        TextField("Introduce yourself in a sentence or two", text: $store.draft.introduction, axis: .vertical)
                            .lineLimit(3...5)
                            .textFieldStyle(PremiumTextFieldStyle(theme: theme))

                        NavigationLink {
                            LocationPickerView(
                                title: String(localized: "Choose Current City"),
                                selectedCountry: $store.currentCityCountry,
                                selectedRegion: $store.currentCityRegion,
                                selectedCityID: $store.draft.cityID,
                                selection: store.selectCurrentCity
                            )
                        } label: {
                            SelectionRow(
                                title: String(localized: "Current City"),
                                value: LocationCatalog.city(id: store.draft.cityID)?.displayName ?? String(localized: "Choose"),
                                icon: "mappin.and.ellipse",
                                theme: theme
                            )
                        }
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Relationship Goal")
                            .font(.headline)
                        Picker("Relationship Goal", selection: $store.draft.goal) {
                            ForEach(DatingGoal.allCases) { goal in
                                Text(goal.rawValue).tag(goal)
                            }
                        }
                        .pickerStyle(.segmented)

                        Divider()
                        Text("Interests (Optional)")
                            .font(.headline)
                        InterestGrid(store: store)
                        Text("You can continue without adding any. We won't guess your interests.")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("I have read and accept the Terms of Service and Privacy Policy", isOn: $store.draft.acceptedTerms)
                        Toggle("I agree to follow the Community Guidelines", isOn: $store.draft.acceptedGuidelines)
                    }
                    .font(.subheadline)
                    .premiumCard(theme: theme)

                    Button("Continue to Birth Details") {
                        guard store.draft.acceptedTerms && store.draft.acceptedGuidelines else {
                            store.toastMessage = String(localized: "Please accept the terms and Community Guidelines first.")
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
            .navigationTitle("Create Profile")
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
                        title: String(localized: "Create Your Cultural Profile"),
                        subtitle: String(localized: "An accurate place and time zone help with calendar calculations. Your original details remain private."),
                        theme: theme
                    )

                    VStack(spacing: 16) {
                        Picker("Calendar", selection: $store.draft.calendarKind) {
                            ForEach(CalendarInputKind.allCases) { kind in
                                Text(kind.rawValue).tag(kind)
                            }
                        }
                        .pickerStyle(.segmented)

                        DatePicker("Date of Birth", selection: $store.draft.birthDate, in: ...Date.now, displayedComponents: .date)
                        Toggle("I don't know my birth time", isOn: $store.draft.unknownBirthTime)
                        if !store.draft.unknownBirthTime {
                            DatePicker("Time of Birth", selection: $store.draft.birthTime, displayedComponents: .hourAndMinute)
                        }
                    }
                    .premiumCard(theme: theme)

                    VStack(spacing: 2) {
                        NavigationLink {
                            LocationPickerView(
                                title: String(localized: "Choose Birth City"),
                                selectedCountry: $store.birthCityCountry,
                                selectedRegion: $store.birthCityRegion,
                                selectedCityID: $store.draft.birthCityID,
                                selection: store.selectBirthCity
                            )
                        } label: {
                            SelectionRow(
                                title: String(localized: "Birth City"),
                                value: LocationCatalog.city(id: store.draft.birthCityID)?.displayName ?? String(localized: "Choose"),
                                icon: "building.2",
                                theme: theme
                            )
                        }

                        Divider().padding(.leading, 44)

                        NavigationLink {
                            TimeZonePickerView(selectedID: $store.draft.timeZoneID, mode: store.appearanceMode)
                        } label: {
                            SelectionRow(
                                title: String(localized: "Birth Time Zone"),
                                value: store.draft.timeZoneID.isEmpty ? String(localized: "Suggested after choosing a birth city") : TimeZoneOption(id: store.draft.timeZoneID).displayName,
                                icon: "globe.americas",
                                theme: theme
                            )
                        }
                    }
                    .premiumCard(theme: theme)

                    InlineNotice(
                        icon: "lock.shield.fill",
                        title: String(localized: "Your Privacy"),
                        text: String(localized: "Your exact date, time, and place are never shown to other users. Historical daylight saving time is handled using your birth date."),
                        theme: theme
                    )

                    if !store.isAdult {
                        InlineNotice(
                            icon: "exclamationmark.triangle.fill",
                            title: String(localized: "Age Requirement"),
                            text: String(localized: "KKT is available only to people age 18 or older."),
                            theme: theme
                        )
                    }

                    Button("Create My Cultural Profile") {
                        store.completeBirthSetup()
                    }
                    .buttonStyle(PrimaryActionButtonStyle(theme: theme))
                }
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.bottom, 32)
            }
            .background(theme.canvas)
            .navigationTitle("Birth Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { store.onboardingStep = .profile }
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
            Section("Country or Region") {
                Picker("Country or Region", selection: $selectedCountry) {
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
            Section("State, Province, or Region") {
                Picker("State, Province, or Region", selection: $selectedRegion) {
                    ForEach(regions) { region in
                        Text(region.name).tag(region.id)
                    }
                }
            }
            Section("City") {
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
        .searchable(text: $query, prompt: "Search cities")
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
        .searchable(text: $query, prompt: "Search IANA time zones")
        .navigationTitle("Confirm Birth Time Zone")
    }
}

private struct MainTabView: View {
    @Bindable var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            Tab("Destiny", systemImage: "heart", value: AppTab.discover) {
                HomeView(store: store)
            }
            Tab("Likes You", systemImage: "heart.circle.fill", value: AppTab.incomingLikes) {
                IncomingLikesView(store: store)
            }
            Tab("Messages", systemImage: "bubble.left.and.bubble.right", value: AppTab.conversations) {
                ConversationListView(store: store)
            }
            .badge(store.unreadCount)
            Tab("Me", systemImage: "person", value: AppTab.account) {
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
    @State private var isFilterPresented = false
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var deckItems: [MatchDeckItem] {
        Array(store.deckCandidates.prefix(3).enumerated()).map { offset, candidate in
            MatchDeckItem(candidate: candidate, depth: offset)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DestinyHeader(
                theme: theme,
                showFilters: { isFilterPresented = true }
            )
            .padding(.horizontal, AppDesign.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 12)

            if store.isLoading {
                ProgressView("Finding compatible people…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.networkError {
                RetryState(title: String(localized: "Unable to Load Matches"), message: error, theme: theme) {
                    store.networkError = nil
                }
            } else if store.deckCandidates.isEmpty {
                EmptyState(
                    title: String(localized: "No New Matches Yet"),
                    message: String(localized: "No one currently meets both people's preferences and safety rules. Check back later."),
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
                        height: min(
                            max(
                                0,
                                proxy.size.height
                                    - proxy.safeAreaInsets.top
                                    - proxy.safeAreaInsets.bottom
                                    - 36
                            ),
                            max(
                                0,
                                proxy.size.width
                                    - proxy.safeAreaInsets.leading
                                    - proxy.safeAreaInsets.trailing
                                    - 20
                            ) * 1.34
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
                    .accessibilityLabel("Match recommendation card stack")
                    .accessibilityHint("Swipe right to like or left to pass. Tap the name to view the full profile.")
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
        .sheet(isPresented: $isFilterPresented) {
            MatchingPreferencesSheet(store: store)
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
                store.toastMessage = store.recommendationActionError ?? String(localized: "The action wasn't saved. Please try again.")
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
                    .accessibilityLabel("View \(candidate.name)'s public profile, age \(candidate.age)")
                    .accessibilityHint("Open the public profile and photos")

                    Label(
                        store.candidateDistanceLabel(candidate).map { "\(cityLabel) · \($0)" }
                            ?? String(localized: "\(cityLabel) · Distance unavailable"),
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
        .accessibilityAction(named: "Like") { onLike() }
        .accessibilityAction(named: "Pass") { onPass() }
    }
}

private struct DestinyHeader: View {
    let theme: AppDesign
    let showFilters: () -> Void

    var body: some View {
        ZStack {
            Image("KKTWordmark")
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
                .frame(width: 96)
                .accessibilityLabel("KKT")

            HStack {
                Button(action: showFilters) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Matching Preferences")

                Spacer()

                NavigationLink {
                    FeaturedUsersView(theme: theme)
                } label: {
                    Image(systemName: "crown")
                        .font(.body.weight(.semibold))
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityLabel("Featured Users")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

private struct MatchingPreferencesSheet: View {
    @Bindable var store: AppStore
    @State private var draft: MatchingPreferences
    @State private var isShowingHometownSelection = false
    @Environment(\.dismiss) private var dismiss
    @Environment(AppLanguagePreference.self) private var languagePreference
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    init(store: AppStore) {
        self.store = store
        _draft = State(initialValue: store.matchingPreferences)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Age Range") {
                    IntegerRangeSlider(
                        title: "Age Range",
                        lowerValue: $draft.minimumAge,
                        upperValue: $draft.maximumAge,
                        bounds: 18...80,
                        step: 1,
                        lowerAccessibilityLabel: "Minimum age",
                        upperAccessibilityLabel: "Maximum age",
                        valueDescription: { value in
                            String.localizedStringWithFormat(String(localized: "%lld years"), value)
                        },
                        theme: theme
                    )
                }
                Section("Height Range") {
                    IntegerRangeSlider(
                        title: "Height Range",
                        lowerValue: $draft.minimumHeight,
                        upperValue: $draft.maximumHeight,
                        bounds: 140...210,
                        step: 1,
                        lowerAccessibilityLabel: "Minimum height",
                        upperAccessibilityLabel: "Maximum height",
                        valueDescription: { value in
                            String.localizedStringWithFormat(String(localized: "%lld cm"), value)
                        },
                        theme: theme
                    )
                }
                Section {
                    Button {
                        isShowingHometownSelection = true
                    } label: {
                        cascadeRow(
                            label: String(localized: "Hometown"),
                            value: hometownSummary
                        )
                    }
                }
            }
            .navigationTitle("Matching Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        draft = .defaultValue
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        store.applyMatchingPreferences(draft)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isShowingHometownSelection) {
                HometownSelectionFlow(preferences: draft) { countryCode, regionID, cityID in
                    draft.clearHometownSelections()
                    draft.setHometownCountry(countryCode, selected: true)
                    draft.setHometownRegion(regionID, for: countryCode)
                    draft.setHometownCity(cityID, for: countryCode)
                }
            }
        }
    }

    private var selectedCountries: [CountryOption] {
        LocationCatalog.countries.filter { draft.hometownCountryCodes.contains($0.id) }
    }

    private var hometownSummary: String {
        guard let country = selectedCountries.first,
              let regionName = selectedRegionName(for: country.id),
              let cityName = selectedCityName(for: country.id) else {
            return String(localized: "Any Country")
        }
        return [localizedCountryName(country.id), regionName, cityName].joined(separator: " · ")
    }

    private func localizedCountryName(_ countryCode: String) -> String {
        languagePreference.locale.localizedString(forRegionCode: countryCode)
            ?? LocationCatalog.countryByID[countryCode]?.name
            ?? countryCode
    }

    private func selectedRegionName(for countryCode: String) -> String? {
        guard let regionID = draft.hometownRegionIDsByCountry[countryCode] else { return nil }
        return LocationCatalog.regionByID[regionID]?.name
    }

    private func selectedCityName(for countryCode: String) -> String? {
        guard let cityID = draft.hometownCityIDsByCountry[countryCode] else { return nil }
        return LocationCatalog.city(id: cityID)?.name
    }

    private func cascadeRow(label: String, value: String?) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(theme.primaryText)
            Spacer()
            Text(value ?? String(localized: "Any"))
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.trailing)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

}

private enum HometownSelectionStep: Hashable {
    case country
    case region(String)
    case city(countryCode: String, regionID: String)
}

private struct HometownSelectionFlow: View {
    let completion: (String, String, String) -> Void
    @State private var path: [HometownSelectionStep] = []
    @State private var countryCode: String?
    @State private var regionID: String?
    @State private var cityID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppLanguagePreference.self) private var languagePreference

    init(preferences: MatchingPreferences, completion: @escaping (String, String, String) -> Void) {
        self.completion = completion
        let selectedCountry = LocationCatalog.countries.first {
            preferences.hometownCountryCodes.contains($0.id)
                && preferences.hometownRegionIDsByCountry[$0.id] != nil
                && preferences.hometownCityIDsByCountry[$0.id] != nil
        }?.id
        _countryCode = State(initialValue: selectedCountry)
        _regionID = State(initialValue: selectedCountry.flatMap { preferences.hometownRegionIDsByCountry[$0] })
        _cityID = State(initialValue: selectedCountry.flatMap { preferences.hometownCityIDsByCountry[$0] })
    }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Button {
                    path.append(.country)
                } label: {
                    selectionRow(
                        title: String(localized: "Country"),
                        value: countryCode.map(localizedCountryName)
                    )
                }
            }
            .navigationTitle("Hometown")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(for: HometownSelectionStep.self) { step in
                switch step {
                case .country:
                    HometownCountryPicker(selectedCountryCode: countryCode) { selectedCountryCode in
                        if countryCode != selectedCountryCode {
                            countryCode = selectedCountryCode
                            regionID = nil
                            cityID = nil
                        }
                        path.append(.region(selectedCountryCode))
                    }
                case let .region(selectedCountryCode):
                    RegionFilterPicker(
                        countryCode: selectedCountryCode,
                        levelLabel: regionalLevelLabel(for: selectedCountryCode),
                        selectedRegionID: regionID,
                        includesUnrestrictedOption: false
                    ) { region in
                        guard let region else { return }
                        if regionID != region.id {
                            regionID = region.id
                            cityID = nil
                        }
                        path.append(.city(countryCode: selectedCountryCode, regionID: region.id))
                    }
                case let .city(selectedCountryCode, selectedRegionID):
                    CityFilterPicker(
                        regionID: selectedRegionID,
                        selectedCityID: cityID,
                        includesUnrestrictedOption: false
                    ) { city in
                        guard let city else { return }
                        countryCode = selectedCountryCode
                        regionID = selectedRegionID
                        cityID = city.id
                        completion(selectedCountryCode, selectedRegionID, city.id)
                        dismiss()
                    }
                }
            }
        }
    }

    private func selectionRow(title: String, value: String?) -> some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer()
            Text(value ?? String(localized: "Select"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private func localizedCountryName(_ code: String) -> String {
        languagePreference.locale.localizedString(forRegionCode: code)
            ?? LocationCatalog.countryByID[code]?.name
            ?? code
    }

    private func regionalLevelLabel(for code: String) -> String {
        switch code {
        case "CN": String(localized: "Province")
        case "US": String(localized: "State")
        case "CA": String(localized: "Province or Territory")
        case "GB": String(localized: "Country or Region")
        case "AU": String(localized: "State or Territory")
        default: String(localized: "Region")
        }
    }
}

private struct HometownCountryPicker: View {
    let selectedCountryCode: String?
    let selection: (String) -> Void
    @Environment(AppLanguagePreference.self) private var languagePreference

    var body: some View {
        List(LocationCatalog.countries) { country in
            Button {
                selection(country.id)
            } label: {
                HStack {
                    Text(localizedCountryName(country.id))
                    Spacer()
                    if selectedCountryCode == country.id {
                        Image(systemName: "checkmark.circle.fill")
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Country")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func localizedCountryName(_ code: String) -> String {
        languagePreference.locale.localizedString(forRegionCode: code)
            ?? LocationCatalog.countryByID[code]?.name
            ?? code
    }
}

private struct RegionFilterPicker: View {
    let countryCode: String
    let levelLabel: String
    let selectedRegionID: String?
    var includesUnrestrictedOption = true
    let selection: (RegionOption?) -> Void
    @State private var regions: [RegionOption] = []
    @State private var query = ""
    @State private var isLoading = true

    private var filteredRegions: [RegionOption] {
        guard !query.isEmpty else { return regions }
        return regions.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.alternateName.localizedCaseInsensitiveContains(query)
                || $0.id.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            if includesUnrestrictedOption {
                Button {
                    selection(nil)
                } label: {
                    optionRow(title: String(localized: "Any"), isSelected: selectedRegionID == nil)
                }
                .buttonStyle(.plain)
            }

            if isLoading {
                HStack {
                    Spacer()
                    ProgressView("Loading regions…")
                    Spacer()
                }
            } else if regions.isEmpty {
                ContentUnavailableView(
                    "Regions Unavailable",
                    systemImage: "map",
                    description: Text("No regional data is available for this country.")
                )
            } else if filteredRegions.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach(filteredRegions) { region in
                    Button {
                        selection(region)
                    } label: {
                        optionRow(title: region.name, isSelected: selectedRegionID == region.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $query, prompt: "Search regions")
        .navigationTitle(levelLabel)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: countryCode) {
            isLoading = true
            await Task.yield()
            regions = LocationCatalog.regions(countryCode: countryCode)
            isLoading = false
        }
    }

    private func optionRow(title: String, isSelected: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if isSelected { Image(systemName: "checkmark.circle.fill") }
        }
        .contentShape(Rectangle())
    }
}

private struct CityFilterPicker: View {
    let regionID: String
    let selectedCityID: String?
    var includesUnrestrictedOption = true
    let selection: (CityOption?) -> Void
    @State private var cities: [CityOption] = []
    @State private var query = ""
    @State private var isLoading = true

    private var filteredCities: [CityOption] {
        guard !query.isEmpty else { return cities }
        let normalized = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return cities.filter { $0.searchableText.contains(normalized) }
    }

    var body: some View {
        List {
            if includesUnrestrictedOption {
                Button {
                    selection(nil)
                } label: {
                    optionRow(title: String(localized: "Any City"), isSelected: selectedCityID == nil)
                }
                .buttonStyle(.plain)
            }

            if isLoading {
                HStack {
                    Spacer()
                    ProgressView("Loading cities…")
                    Spacer()
                }
            } else if cities.isEmpty {
                ContentUnavailableView(
                    "Cities Unavailable",
                    systemImage: "building.2",
                    description: Text("No city data is available for this region.")
                )
            } else if filteredCities.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach(filteredCities) { city in
                    Button {
                        selection(city)
                    } label: {
                        optionRow(title: city.name, isSelected: selectedCityID == city.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $query, prompt: "Search cities")
        .navigationTitle("City")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: regionID) {
            isLoading = true
            await Task.yield()
            cities = LocationCatalog.cities(regionID: regionID, pageSize: Int.max)
            isLoading = false
        }
    }

    private func optionRow(title: String, isSelected: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            if isSelected { Image(systemName: "checkmark.circle.fill") }
        }
        .contentShape(Rectangle())
    }
}

private struct IntegerRangeSlider: View {
    let title: LocalizedStringKey
    @Binding var lowerValue: Int
    @Binding var upperValue: Int
    let bounds: ClosedRange<Int>
    let step: Int
    let lowerAccessibilityLabel: LocalizedStringKey
    let upperAccessibilityLabel: LocalizedStringKey
    let valueDescription: (Int) -> String
    let theme: AppDesign

    @State private var lowerDragStart: Int?
    @State private var upperDragStart: Int?
    @State private var upperDragStartedOverlapping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(valueDescription(lowerValue)) – \(valueDescription(upperValue))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }

            GeometryReader { proxy in
                let usableWidth = max(proxy.size.width - 24, 1)
                let lowerX = position(for: lowerValue, width: usableWidth) + 12
                let upperX = position(for: upperValue, width: usableWidth) + 12

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(theme.separator)
                        .frame(height: 4)
                        .padding(.horizontal, 12)

                    Capsule()
                        .fill(theme.cultural)
                        .frame(width: max(upperX - lowerX, 0), height: 4)
                        .offset(x: lowerX)

                    sliderHandle(
                        value: lowerValue,
                        accessibilityLabel: lowerAccessibilityLabel,
                        adjust: adjustLower,
                        drag: DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if lowerDragStart == nil { lowerDragStart = lowerValue }
                                let start = lowerDragStart ?? lowerValue
                                lowerValue = clampedLower(start + delta(for: value.translation.width, width: usableWidth))
                            }
                            .onEnded { _ in lowerDragStart = nil }
                    )
                    .position(x: lowerX, y: 22)
                    .zIndex(lowerValue == upperValue ? 0 : 1)

                    sliderHandle(
                        value: upperValue,
                        accessibilityLabel: upperAccessibilityLabel,
                        adjust: adjustUpper,
                        drag: DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if upperDragStart == nil {
                                    upperDragStart = upperValue
                                    upperDragStartedOverlapping = lowerValue == upperValue
                                }
                                let start = upperDragStart ?? upperValue
                                let translatedValue = start + delta(for: value.translation.width, width: usableWidth)
                                if upperDragStartedOverlapping, value.translation.width < 0 {
                                    lowerValue = clampedLower(translatedValue)
                                } else {
                                    upperValue = clampedUpper(translatedValue)
                                }
                            }
                            .onEnded { _ in
                                upperDragStart = nil
                                upperDragStartedOverlapping = false
                            }
                    )
                    .position(x: upperX, y: 22)
                    .zIndex(lowerValue == upperValue ? 1 : 0)
                }
            }
            .frame(height: 44)
        }
        .padding(.vertical, 4)
    }

    private func sliderHandle<G: Gesture>(
        value: Int,
        accessibilityLabel: LocalizedStringKey,
        adjust: @escaping (AccessibilityAdjustmentDirection) -> Void,
        drag: G
    ) -> some View {
        ZStack {
            Color.clear
                .frame(width: 44, height: 44)
            Circle()
                .fill(theme.elevated)
                .frame(width: 24, height: 24)
                .overlay(Circle().stroke(theme.cultural, lineWidth: 3))
                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .accessibilityElement()
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(Text(valueDescription(value)))
        .accessibilityAdjustableAction(adjust)
    }

    private func position(for value: Int, width: CGFloat) -> CGFloat {
        let span = max(bounds.upperBound - bounds.lowerBound, 1)
        return CGFloat(value - bounds.lowerBound) / CGFloat(span) * width
    }

    private func delta(for translation: CGFloat, width: CGFloat) -> Int {
        let span = bounds.upperBound - bounds.lowerBound
        let raw = Int((translation / width * CGFloat(span)).rounded())
        return Int((Double(raw) / Double(step)).rounded()) * step
    }

    private func clampedLower(_ value: Int) -> Int {
        min(max(snapped(value), bounds.lowerBound), upperValue)
    }

    private func clampedUpper(_ value: Int) -> Int {
        max(min(snapped(value), bounds.upperBound), lowerValue)
    }

    private func snapped(_ value: Int) -> Int {
        let offset = value - bounds.lowerBound
        return bounds.lowerBound + Int((Double(offset) / Double(step)).rounded()) * step
    }

    private func adjustLower(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: lowerValue = clampedLower(lowerValue + step)
        case .decrement: lowerValue = clampedLower(lowerValue - step)
        @unknown default: break
        }
    }

    private func adjustUpper(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: upperValue = clampedUpper(upperValue + step)
        case .decrement: upperValue = clampedUpper(upperValue - step)
        @unknown default: break
        }
    }
}

private struct FeaturedUsersView: View {
    let theme: AppDesign

    var body: some View {
        ContentUnavailableView {
            Label("Featured Users", systemImage: "sparkles")
        } description: {
            Text("Premium access is not available yet. Subscription and entitlement integration will be connected here when billing is configured.")
        }
        .foregroundStyle(theme.primaryText)
        .background(theme.canvas)
        .navigationTitle("Featured Users")
        .navigationBarTitleDisplayMode(.inline)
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
                    .accessibilityLabel("\(candidate.name)'s primary photo")
            } else if let assetName = candidate.photoAssetName, candidate.photoCount > candidate.primaryPhotoIndex {
                ContactSheetPhoto(assetName: assetName, index: candidate.primaryPhotoIndex)
                    .accessibilityLabel("\(candidate.name)'s primary photo")
            } else {
                ZStack {
                    theme.cultural
                    BrandMark(color: .white.opacity(0.22))
                        .scaleEffect(2.2)
                    VStack(spacing: 10) {
                        Image(systemName: candidate.symbol)
                            .font(.system(size: 72, weight: .light))
                        Text("No Photo Yet")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                }
                .accessibilityLabel("\(candidate.name) has not uploaded a photo")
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
                        .accessibilityLabel("\(hiddenCount) more tags are available in the full profile")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Profile tags: \(interests.joined(separator: ", "))")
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
        let hometownText = hometown.map { String(localized: "From \($0)") } ?? String(localized: "Hometown not provided")
        let heightText = height ?? String(localized: "Height not provided")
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
                validScore.map { String(localized: "Bazi cultural compatibility score \($0) out of 100. This is not a prediction of relationship success.") }
                    ?? String(localized: "Bazi cultural compatibility score unavailable")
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
        distance.map { "\(city) · \($0)" } ?? String(localized: "\(city) · Distance unavailable")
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
                Text("No Tags Added")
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
                            .accessibilityLabel("\(hiddenCount) more tags are available in the full profile")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Profile tags: \(interests.joined(separator: ", "))")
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
            .accessibilityLabel("Relationship goal: \(goal)")
    }
}

private struct MatchSupportingDetails: View {
    let hometown: String?
    let height: String?
    let baziSummary: String
    let theme: AppDesign

    private var displayText: String {
        let hometownText = hometown.map { String(localized: "From \($0)") } ?? String(localized: "Hometown not provided")
        let heightText = height ?? String(localized: "Height not provided")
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
            RetryState(title: String(localized: "Recommendations Unavailable"), message: error, theme: theme) {
                store.networkError = nil
            }
        } else if let candidate = store.visibleCandidates.first {
            ScrollView {
                VStack(spacing: 16) {
                    if store.demoMode {
                        Text("Demo Profiles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HeroProfileCard(store: store, candidate: candidate, immersive: false)
                    Text("Up to 5 people daily · Filtered for age, bans, blocks, profile status, and mutual preferences")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.bottom, 24)
            }
        } else {
            EmptyState(title: String(localized: "That's All for Today"), message: String(localized: "No eligible people are available right now. Production recommendations are never filled with fictional accounts."), icon: "moon.stars", theme: theme)
        }
    }
}

private struct DiscoverView: View {
    let store: AppStore
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        if let error = store.discoverError {
            RetryState(title: String(localized: "Unable to Load Discover"), message: error, theme: theme) {
                store.discoverError = nil
            }
        } else if store.discoverCandidates.isEmpty {
            EmptyState(title: String(localized: "No Discover Recommendations"), message: String(localized: "Check back later for new connections."), icon: "sparkles", theme: theme)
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
                        ProgressView("Loading More…").padding()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .accessibilityLabel("Discover recommendations. Swipe vertically to change people.")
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
                    title: String(localized: "Choose a City to Browse"),
                    selectedCountry: $store.currentCityCountry,
                    selectedRegion: $store.currentCityRegion,
                    selectedCityID: $store.browsingCityID,
                    selection: store.selectBrowsingCity
                )
            } label: {
                SelectionRow(
                    title: String(localized: "Browsing"),
                    value: store.activeBrowsingCity?.displayName ?? String(localized: "Choose City"),
                    icon: "location.fill",
                    theme: theme
                )
                .padding(.horizontal, AppDesign.pagePadding)
                .padding(.vertical, 10)
            }

            if store.activeBrowsingCity == nil {
                EmptyState(title: String(localized: "Choose a City"), message: String(localized: "The browsing filter won't change your current city or birth city."), icon: "map", theme: theme)
            } else if store.cityCandidates.isEmpty {
                EmptyState(title: String(localized: "No Recommendations Here Yet"), message: String(localized: "No users currently meet the eligibility and mutual-preference criteria."), icon: "person.2.slash", theme: theme)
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
                    Button("Report Profile", systemImage: "exclamationmark.bubble") {
                        store.reportProfile(candidate.name)
                    }
                    Button("Block User", systemImage: "hand.raised.fill", role: .destructive) {
                        store.blockCandidate(candidate)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(theme.surface, in: Circle())
                }
                .accessibilityLabel("Safety and more actions")

                CircularActionButton(title: String(localized: "Pass"), systemImage: "xmark", color: theme.secondaryText) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        store.skip(candidate)
                    }
                }

                CircularActionButton(title: String(localized: "Like"), systemImage: liked || candidate.isInterested ? "heart.fill" : "heart", color: theme.accent) {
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
                .accessibilityLabel("View match explanation")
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
                                "Photo \(index + 1) of \(candidate.orderedPhotoAssetNames.count) for \(candidate.name)"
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
                            .accessibilityLabel("Photo \(index + 1) of 4 for \(candidate.name)")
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
                .accessibilityLabel("\(candidate.name) has no test photo")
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

                DetailSection(title: String(localized: "Cultural Interpretation"), icon: "circle.hexagongrid", lines: candidate.explanation.cultural, theme: theme)
                DetailSection(title: String(localized: "What You Share"), icon: "person.2", lines: candidate.explanation.shared, theme: theme)
                DetailSection(title: String(localized: "Relationship Expectations"), icon: "heart.text.clipboard", lines: candidate.explanation.expectations, theme: theme)
                DetailSection(title: String(localized: "Conversation Starters"), icon: "bubble.left", lines: candidate.explanation.icebreakers, theme: theme)

                Menu("Safety and Relationship Actions") {
                    Button("Report Profile", systemImage: "exclamationmark.bubble") { store.reportProfile(candidate.name) }
                    Button("Pass on This Person", systemImage: "eye.slash") { store.skip(candidate) }
                    Button("Block User", systemImage: "hand.raised.fill", role: .destructive) { store.blockCandidate(candidate) }
                }
                .buttonStyle(.bordered)
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("Profile")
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
                            "Photo \(selectedPhoto + 1) of \(availablePhotoIndices.count) for \(candidate.name)"
                        )
                } else if let assetName = candidate.photoAssetName,
                          availablePhotoIndices.contains(selectedPhoto) {
                    ContactSheetPhoto(assetName: assetName, index: selectedPhoto)
                        .accessibilityLabel(
                            "Photo \(selectedPhoto + 1) of \(availablePhotoIndices.count) for \(candidate.name)"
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
            .accessibilityHint(availablePhotoIndices.isEmpty ? "" : String(localized: "Tap to view the photo full screen"))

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
                            .accessibilityLabel("View photo \(index + 1)")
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
                                "Photo \(index + 1) of \(availablePhotoIndices.count) for \(candidate.name)"
                            )
                    }
                }
                .background(Color.black)
                .tabViewStyle(.page(indexDisplayMode: .always))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { isViewerPresented = false }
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
            .accessibilityLabel("Cultural compatibility score: \(candidate.score)")

            VStack(alignment: .leading, spacing: 5) {
                Text("Cultural Compatibility")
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
                    ProgressView("Updating people who like you…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = store.incomingLikesError {
                    RetryState(title: String(localized: "Unable to Load"), message: error, theme: theme) {
                        Task { await store.refreshIncomingLikes() }
                    }
                } else if store.incomingLikes.isEmpty {
                    EmptyState(
                        title: String(localized: "No Likes Yet"),
                        message: String(localized: "New likes will appear here. Withdrawn, blocked, or unavailable accounts won't be shown."),
                        icon: "heart",
                        theme: theme
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if store.demoMode {
                                Label("Development Demo Data", systemImage: "hammer.fill")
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
                                ProgressView("Loading More…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            } else if !store.incomingLikesHasMore {
                                Text("All Likes Shown")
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
            .navigationTitle("Likes You")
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
            .accessibilityLabel("View \(item.candidate.name)'s profile, age \(item.candidate.age), \(cityLabel)")
            .accessibilityIdentifier("incoming-like-profile-\(item.candidate.id.uuidString)")

            Button {
                store.expressInterest(in: item.candidate)
            } label: {
                Label(item.candidate.isInterested ? String(localized: "Liked") : String(localized: "Like Back"), systemImage: item.candidate.isInterested ? "heart.fill" : "heart")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.accent)
            .disabled(item.candidate.isInterested)
            .accessibilityHint(item.candidate.isInterested ? String(localized: "You have both expressed interest") : String(localized: "Liking them will create a mutual match"))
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
                        eyebrow: String(localized: "Traditional Culture · For Entertainment"),
                        title: String(localized: "My Cultural Profile"),
                        subtitle: store.culturalProfile.isComplete ? String(localized: "A concise cultural reading of the Four Pillars and Five Elements") : String(localized: "Birth time unknown; this profile currently uses three pillars"),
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
                        Text("Five Elements").font(.headline)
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
                        Text("Cultural Summary").font(.headline)
                        Text(store.culturalProfile.summary)
                        Divider()
                        Label("Other users can see only the summary you authorize", systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .premiumCard(theme: theme)

                    VStack(alignment: .leading, spacing: 12) {
                        Label("AI Cultural Insights", systemImage: "sparkles")
                            .font(.headline)
                            .foregroundStyle(theme.cultural)
                        Text("Coming Soon")
                            .font(.title3.bold())
                        Text("This feature is not enabled and does not call external AI or show fabricated analysis. We will ask for your separate consent before sending data in the future.")
                            .foregroundStyle(theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .premiumCard(theme: theme)
            }
            .padding(AppDesign.pagePadding)
        }
        .background(theme.canvas)
        .navigationTitle("Cultural Profile")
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
                    EmptyState(title: String(localized: "No Conversations Yet"), message: String(localized: "You can start chatting after you both express interest."), icon: "bubble.left.and.bubble.right", theme: theme)
                } else {
                    List(store.conversations) { conversation in
                        NavigationLink {
                            ConversationView(store: store, conversationID: conversation.id)
                        } label: {
                            HStack(spacing: 14) {
                                ProfileChatAvatar(
                                    store: store,
                                    candidate: store.candidate(for: conversation.candidateID),
                                    isCurrentUser: false,
                                    size: 52
                                )
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(store.conversationDisplayName(conversation)).font(.headline)
                                            .lineLimit(1)
                                        if conversation.isBlocked {
                                            Text("Blocked").font(.caption2).foregroundStyle(theme.accent)
                                        }
                                    }
                                    Text(conversation.messages.last.map(messagePreview) ?? String(localized: "Start a Conversation"))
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
            .navigationTitle("Messages")
        }
    }

    private func messagePreview(_ message: ChatMessage) -> String {
        if message.imageAttachment != nil { return String(localized: "Photo") }
        if message.voiceAttachment != nil { return String(localized: "Voice Message") }
        return message.text
    }
}

private struct ConversationView: View {
    let store: AppStore
    let conversationID: UUID
    @State private var draftMessage = ""
    @State private var remarkDraft = ""
    @State private var isRemarkEditorPresented = false
    @State private var isVoiceMode = false
    @State private var voiceRecorder = VoiceRecorderController()
    @State private var voicePlayback = VoicePlaybackController()
    @State private var voiceTranscription = VoiceTranscriptionController()
    @State private var messageTranslation = MessageTranslationController()
    @State private var translationConfiguration: TranslationSession.Configuration?
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var photoDrafts: [ChatPhotoDraft] = []
    @State private var isPhotoPickerPresented = false
    @State private var isPhotoPreviewPresented = false
    @State private var previewSourceIsCamera = false
    @State private var isCameraPresented = false
    @State private var cameraPermissionIssue: ChatCameraPermissionIssue?
    @State private var requestedCallKind: CallKind?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppLanguagePreference.self) private var languagePreference
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }
    private var conversation: Conversation? { store.conversation(for: conversationID) }

    var body: some View {
        VStack(spacing: 0) {
            if let conversation {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 16) {
                        Text("Communicate thoughtfully and respectfully")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryText)
                            .padding(.vertical, 8)

                            ForEach(conversation.messages) { message in
                                MessageBubble(
                                message: message,
                                store: store,
                                candidate: store.candidate(for: conversation.candidateID),
                                theme: theme,
                                playback: voicePlayback,
                                transcription: voiceTranscription,
                                translation: messageTranslation
                                ) {
                                    if message.imageAttachment != nil {
                                        store.retryImageMessage(message.id, in: conversationID)
                                    } else if message.voiceAttachment == nil {
                                        store.retryMessage(message.id, in: conversationID)
                                    } else {
                                        store.retryVoiceMessage(message.id, in: conversationID)
                                    }
                                }
                                .id(message.id)
                            }
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: messageTranslation.states) { oldStates, newStates in
                        guard let changedMessageID = newStates.first(where: {
                            oldStates[$0.key] != $0.value
                        })?.key else { return }
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(changedMessageID, anchor: .bottom)
                        }
                    }
                }

                if conversation.isMatched && !conversation.isBlocked {
                    HStack(alignment: .bottom, spacing: 10) {
                        Menu {
                            Button("Photo Library", systemImage: "photo.on.rectangle") {
                                isPhotoPickerPresented = true
                            }
                            Button("Take Photo", systemImage: "camera") {
                                requestCamera()
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(theme.cultural)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Add attachment")

                        Button {
                            voiceRecorder.cancelRecording()
                            isVoiceMode.toggle()
                        } label: {
                            Image(systemName: isVoiceMode ? "keyboard" : "mic.fill")
                                .font(.title3)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(isVoiceMode ? String(localized: "Switch to text input") : String(localized: "Switch to voice input"))

                        if isVoiceMode {
                            VoiceHoldControl(controller: voiceRecorder, theme: theme) { recording in
                                store.sendVoiceMessage(recording, in: conversationID)
                            }
                        } else {
                            TextField("Message", text: $draftMessage, axis: .vertical)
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
                            .accessibilityLabel("Send message")
                            .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding()
                    .background(theme.elevated)
                } else {
                    Text(conversation.isBlocked ? String(localized: "This user is blocked. You can no longer send messages.") : String(localized: "This match has ended. You can no longer send messages."))
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .padding()
                }
            }
        }
        .background(theme.canvas)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(conversation.map(store.conversationDisplayName) ?? String(localized: "Conversation"))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: 220)
                    .accessibilityAddTraits(.isHeader)
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 10) {
                    Button { requestedCallKind = .voice } label: {
                        Image(systemName: "phone.fill")
                    }
                    .accessibilityLabel("Voice Call")
                    .disabled(conversation?.isBlocked != false || conversation?.isMatched != true)

                    Button { requestedCallKind = .video } label: {
                        Image(systemName: "video.fill")
                    }
                    .accessibilityLabel("Video Call")
                    .disabled(conversation?.isBlocked != false || conversation?.isMatched != true)

                    Menu {
                        Button("Edit Remark", systemImage: "pencil") {
                            guard let conversation else { return }
                            remarkDraft = store.savedRemark(for: conversation.candidateID) ?? ""
                            isRemarkEditorPresented = true
                        }
                        Button("Report Message", systemImage: "exclamationmark.bubble") { store.reportMessage() }
                        Button("Unmatch", systemImage: "heart.slash") { store.unmatch(conversationID) }
                        Button("Block User", systemImage: "hand.raised.fill", role: .destructive) { store.block(conversationID) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoPickerItems,
            maxSelectionCount: 5,
            matching: .images
        )
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await loadPhotoDrafts(from: items) }
        }
        .sheet(isPresented: $isCameraPresented) {
            ChatCameraPicker(
                onCapture: { image in
                    isCameraPresented = false
                    if let draft = makePhotoDraft(from: image) {
                        photoDrafts = [draft]
                        previewSourceIsCamera = true
                        isPhotoPreviewPresented = true
                    } else {
                        store.toastMessage = ChatMediaError.invalidImage.localizedDescription
                    }
                },
                onCancel: { isCameraPresented = false }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $isPhotoPreviewPresented, onDismiss: clearPendingPhotos) {
            ChatPhotoPreview(
                drafts: $photoDrafts,
                allowsRetake: previewSourceIsCamera,
                onRetake: {
                    isPhotoPreviewPresented = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        requestCamera()
                    }
                },
                onSend: {
                    let data = photoDrafts.map(\.data)
                    isPhotoPreviewPresented = false
                    store.sendImageMessages(data, in: conversationID)
                }
            )
        }
        .sheet(item: $requestedCallKind) { kind in
            CallUnavailableView(
                kind: kind,
                participantName: conversation.map(store.conversationDisplayName) ?? String(localized: "Conversation"),
                theme: theme
            )
        }
        .sheet(item: $cameraPermissionIssue) { issue in
            ChatCameraPermissionView(issue: issue, theme: theme)
        }
        .alert("Edit Remark", isPresented: $isRemarkEditorPresented) {
            TextField("Enter a remark", text: $remarkDraft)
            Button("Save") {
                guard let conversation else { return }
                store.saveRemark(remarkDraft, for: conversation.candidateID)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only you can see this remark. Clear it to restore the person's original name.")
        }
        .alert(item: $voiceRecorder.permissionIssue) { issue in
            Alert(
                title: Text(issue.title),
                message: Text(issue.message),
                primaryButton: issue.canOpenSettings
                    ? .default(Text("Open Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    : .default(Text("OK")),
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .alert(item: $voiceTranscription.permissionIssue) { issue in
            Alert(
                title: Text(issue.title),
                message: Text(issue.message),
                primaryButton: issue.canOpenSettings
                    ? .default(Text("Open Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    : .default(Text("OK")),
                secondaryButton: .cancel(Text("Cancel"))
            )
        }
        .translationTask(translationConfiguration) { session in
            guard let request = messageTranslation.currentRequest else { return }
            let revision = store.accountRevision
            let owner = store.currentUserID
            guard request.ownerUserID == owner else { return }
            do {
                let availability = LanguageAvailability()
                let status = await availability.status(
                    from: request.target.sourceLanguage,
                    to: request.target.localeLanguage
                )
                guard store.accountRevision == revision, !Task.isCancelled else { return }
                guard status != .unsupported else {
                    messageTranslation.fail(request, message: String(localized: "This device doesn't support translation for this language pair."))
                    return
                }
                let response = try await session.translate(request.sourceText)
                guard store.accountRevision == revision, !Task.isCancelled else { return }
                messageTranslation.complete(
                    request,
                    translatedText: response.targetText,
                    ownerUserID: owner
                )
            } catch {
                guard store.accountRevision == revision, !Task.isCancelled else { return }
                messageTranslation.fail(request, message: String(localized: "Translation failed. Check your network connection or language download, then try again."))
            }
        }
        .onChange(of: messageTranslation.currentRequest) { _, request in
            guard let request else {
                translationConfiguration = nil
                return
            }
            let target = request.target.localeLanguage
            let source = request.target.sourceLanguage
            if translationConfiguration?.target == target,
               translationConfiguration?.source == source {
                translationConfiguration?.invalidate()
            } else {
                translationConfiguration = TranslationSession.Configuration(source: source, target: target)
            }
        }
        .onChange(of: languagePreference.selectedLanguage) { _, language in
            messageTranslation.languageDidChange(to: language, ownerUserID: store.currentUserID)
        }
        .onAppear { store.markRead(conversationID) }
        .onDisappear {
            voiceTranscription.cancelAll()
            messageTranslation.cancelAll()
            voiceRecorder.cancelRecording()
            voicePlayback.stop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                voiceRecorder.cancelRecording()
                voicePlayback.stop()
            }
        }
    }

    private func requestCamera() {
        Task {
            let issue = await ChatCameraAuthorization.request()
            // Let the attachment menu or system authorization sheet finish dismissing
            // before presenting the next sheet/alert.
            try? await Task.sleep(for: .milliseconds(250))
            if let issue {
                cameraPermissionIssue = issue
            } else {
                isCameraPresented = true
            }
        }
    }

    private func loadPhotoDrafts(from items: [PhotosPickerItem]) async {
        var loaded: [ChatPhotoDraft] = []
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data),
                      let draft = makePhotoDraft(from: image) else { continue }
                loaded.append(draft)
            } catch {
                store.toastMessage = String(localized: "One or more photos could not be loaded. Try again.")
            }
        }
        photoPickerItems = []
        guard !loaded.isEmpty else {
            if !items.isEmpty { store.toastMessage = String(localized: "No photos were selected or loaded.") }
            return
        }
        photoDrafts = loaded
        previewSourceIsCamera = false
        isPhotoPreviewPresented = true
    }

    private func makePhotoDraft(from image: UIImage) -> ChatPhotoDraft? {
        let maximumDimension: CGFloat = 2048
        let scale = min(1, maximumDimension / max(image.size.width, image.size.height))
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let data = normalized.jpegData(compressionQuality: 0.82) else { return nil }
        return ChatPhotoDraft(data: data, preview: normalized)
    }

    private func clearPendingPhotos() {
        photoPickerItems = []
        photoDrafts = []
    }
}

private struct ChatPhotoPreview: View {
    @Binding var drafts: [ChatPhotoDraft]
    let allowsRetake: Bool
    let onRetake: () -> Void
    let onSend: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                    ForEach(drafts) { draft in
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: draft.preview)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 190)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                            Button {
                                drafts.removeAll { $0.id == draft.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title2)
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.65))
                            }
                            .padding(8)
                            .accessibilityLabel("Remove Photo")
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Preview Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if allowsRetake {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Retake", action: onRetake)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: onSend)
                        .disabled(drafts.isEmpty)
                }
            }
        }
    }
}

private struct CallUnavailableView: View {
    let kind: CallKind
    let participantName: String
    let theme: AppDesign
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer()
                Image(systemName: kind.systemImage)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 86, height: 86)
                    .background(theme.cultural, in: Circle())
                Text(participantName)
                    .font(.title2.weight(.semibold))
                Text(kind.localizedTitle)
                    .font(.headline)
                    .foregroundStyle(theme.secondaryText)
                Text("Calling is unavailable in this build because the authenticated signaling server, RTC provider, and short-lived call credentials are not configured.")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.cultural)
                    .padding(.bottom, 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas)
            .navigationTitle(kind.localizedTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ChatCameraPermissionView: View {
    let issue: ChatCameraPermissionIssue
    let theme: AppDesign
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "camera.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 78, height: 78)
                    .background(theme.cultural, in: Circle())
                Text(issue.title)
                    .font(.title3.weight(.semibold))
                Text(issue.message)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                Spacer()
                if issue.canOpenSettings {
                    Button("Open Settings") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.cultural)
                }
                Button("Close") { dismiss() }
                    .padding(.bottom, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.canvas)
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}

private struct MessageBubble: View {
    @Environment(AppLanguagePreference.self) private var languagePreference
    let message: ChatMessage
    let store: AppStore
    let candidate: Candidate?
    let theme: AppDesign
    let playback: VoicePlaybackController
    let transcription: VoiceTranscriptionController
    let translation: MessageTranslationController
    let retry: () -> Void
    @State private var fullScreenImage: UIImage?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.isMine { Spacer(minLength: 48) }
            if !message.isMine {
                ProfileChatAvatar(store: store, candidate: candidate, isCurrentUser: false, size: 32)
            }
            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 0) {
                messageContent
                transcriptContent
                translationContent
                HStack(spacing: 6) {
                    Text(message.timestamp, format: .dateTime.hour().minute())
                    if message.isMine { Text(message.delivery.title) }
                }
                .padding(.top, 4)
                .font(.caption2)
                .foregroundStyle(theme.secondaryText)
                if message.delivery == .failed {
                    Button("Failed to Send · Tap to Retry", action: retry)
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
            }
            if message.isMine {
                ProfileChatAvatar(store: store, candidate: nil, isCurrentUser: true, size: 32)
            }
            if !message.isMine { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(message.senderName): \(message.text), \(message.delivery.title)")
        .onChange(of: transcription.state(for: message.id, ownerUserID: store.currentUserID).transcript) { _, transcript in
            guard let transcript else { return }
            translation.consumeTranscriptRequest(
                messageID: message.id,
                transcript: transcript,
                ownerUserID: store.currentUserID
            )
        }
        .fullScreenCover(isPresented: Binding(
            get: { fullScreenImage != nil },
            set: { if !$0 { fullScreenImage = nil } }
        )) {
            if let fullScreenImage {
                NavigationStack {
                    ZoomableChatImage(image: fullScreenImage)
                        .background(.black)
                        .ignoresSafeArea()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { self.fullScreenImage = nil }
                                    .foregroundStyle(.white)
                            }
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var messageContent: some View {
        if let attachment = message.imageAttachment {
            Button {
                guard let url = store.imageURL(for: attachment),
                      let image = UIImage(contentsOfFile: url.path) else {
                    store.toastMessage = ChatMediaError.missingFile.localizedDescription
                    return
                }
                fullScreenImage = image
            } label: {
                if let url = store.imageURL(for: attachment),
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 210, height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    ContentUnavailableView("Photo Unavailable", systemImage: "photo.badge.exclamationmark")
                        .frame(width: 210, height: 150)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Photo")
        } else if let attachment = message.voiceAttachment {
            HStack(spacing: 10) {
                Image(systemName: playback.activeMessageID == message.id && playback.isPlaying ? "pause.fill" : "play.fill")
                Image(systemName: "waveform")
                Text(voiceDuration(attachment.duration))
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .foregroundStyle(message.isMine ? .white : theme.primaryText)
            .background(message.isMine ? theme.cultural : theme.surface, in: RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .onTapGesture {
                playVoiceMessage(attachment)
            }
            .accessibilityLabel("Voice message, duration \(voiceDuration(attachment.duration))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { playVoiceMessage(attachment) }
            .contextMenu {
                let state = transcription.state(for: message.id, ownerUserID: store.currentUserID)
                if state.transcript != nil {
                    Button(state.isVisible ? String(localized: "Hide Text") : String(localized: "Show Text"), systemImage: state.isVisible ? "text.badge.minus" : "text.badge.plus") {
                        if state.isVisible {
                            transcription.hide(messageID: message.id, ownerUserID: store.currentUserID)
                        } else {
                            transcription.show(messageID: message.id, ownerUserID: store.currentUserID)
                        }
                    }
                    transcriptionLanguageRetryMenu(attachment)
                } else {
                    Button(state.errorMessage == nil ? String(localized: "Convert to Text") : String(localized: "Retry Transcription"), systemImage: "text.bubble") {
                        transcribe(attachment, language: .automatic)
                    }
                    .disabled(state.isTranscribing)
                    if state.errorMessage != nil {
                        transcriptionLanguageRetryMenu(attachment)
                    }
                }
                translationMenu(attachment: attachment)
            }
        } else {
            Text(message.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(message.isMine ? .white : theme.primaryText)
                .background(message.isMine ? theme.cultural : theme.surface, in: RoundedRectangle(cornerRadius: 18))
                .fixedSize(horizontal: false, vertical: true)
                .contextMenu {
                    translationMenu(sourceText: message.text)
                }
        }
    }

    private func playVoiceMessage(_ attachment: VoiceMessageAttachment) {
        guard let url = store.voiceAudioURL(for: attachment) else {
            store.toastMessage = String(localized: "The voice-message file is unavailable.")
            return
        }
        Task {
            do {
                try await playback.toggle(messageID: message.id, url: url)
            } catch {
                store.toastMessage = String(localized: "Voice playback failed: \(error.localizedDescription)")
            }
        }
    }

    @ViewBuilder
    private func transcriptionLanguageRetryMenu(_ attachment: VoiceMessageAttachment) -> some View {
        Menu("Retry in Another Language", systemImage: "character.bubble") {
            Button("中文（普通话）") {
                transcribe(attachment, language: .mandarin, replacingCached: true)
            }
            Button("English") {
                transcribe(attachment, language: .english, replacingCached: true)
            }
        }
    }

    private func transcribe(
        _ attachment: VoiceMessageAttachment,
        language: VoiceTranscriptionLanguage,
        replacingCached: Bool = false
    ) {
        transcription.transcribe(
            messageID: message.id,
            audioURL: store.voiceAudioURL(for: attachment),
            ownerUserID: store.currentUserID,
            language: language,
            replacingCached: replacingCached
        )
    }

    @ViewBuilder
    private func translationMenu(attachment: VoiceMessageAttachment) -> some View {
        if let transcript = transcription.state(for: message.id, ownerUserID: store.currentUserID).transcript {
            translationMenu(sourceText: transcript, voiceTranscript: true)
        } else {
            Button("Translate", systemImage: "character.book.closed") {
                requestTranslationAfterTranscription(
                    attachment,
                    target: MessageTranslationTarget(appLanguage: languagePreference.selectedLanguage)
                )
            }
        }
    }

    @ViewBuilder
    private func translationMenu(sourceText: String, voiceTranscript: Bool = false) -> some View {
        let preferredTarget = MessageTranslationTarget(appLanguage: languagePreference.selectedLanguage)
        let selectedTarget = translation.activeTarget(for: message.id, fallback: preferredTarget)
        let state = translation.state(
            for: message.id,
            sourceText: sourceText,
            target: selectedTarget,
            ownerUserID: store.currentUserID
        )
        if state.translatedText != nil || state.sourceAlreadyMatchesTarget {
            Button(state.isVisible ? String(localized: "Hide Translation") : String(localized: "Show Translation"), systemImage: state.isVisible ? "text.badge.minus" : "text.badge.plus") {
                if state.isVisible {
                    translation.hide(messageID: message.id, sourceText: sourceText, target: selectedTarget, ownerUserID: store.currentUserID)
                } else {
                    translation.show(messageID: message.id, sourceText: sourceText, target: selectedTarget, ownerUserID: store.currentUserID)
                }
            }
        } else {
            Button(state.errorMessage == nil ? String(localized: "Translate") : String(localized: "Retry Translation"), systemImage: "character.book.closed") {
                requestTranslation(sourceText, target: preferredTarget, voiceTranscript: voiceTranscript)
            }
            .disabled(state.isTranslating)
        }
    }

    private func requestTranslation(
        _ sourceText: String,
        target: MessageTranslationTarget,
        voiceTranscript: Bool
    ) {
        if voiceTranscript {
            transcription.show(messageID: message.id, ownerUserID: store.currentUserID)
        }
        translation.request(
            messageID: message.id,
            sourceText: sourceText,
            target: target,
            ownerUserID: store.currentUserID
        )
    }

    private func requestTranslationAfterTranscription(
        _ attachment: VoiceMessageAttachment,
        target: MessageTranslationTarget
    ) {
        translation.requestAfterTranscription(messageID: message.id, target: target)
        transcribe(attachment, language: .automatic)
    }

    @ViewBuilder
    private var transcriptContent: some View {
        if message.voiceAttachment != nil {
            let state = transcription.state(for: message.id, ownerUserID: store.currentUserID)
            if state.isTranscribing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Transcribing…")
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .padding(.top, 7)
            } else if let transcript = state.transcript, state.isVisible {
                VStack(alignment: message.isMine ? .trailing : .leading, spacing: 4) {
                    Text(transcript)
                        .font(.subheadline)
                        .foregroundStyle(theme.primaryText)
                        .multilineTextAlignment(message.isMine ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Hide Text") {
                        transcription.hide(messageID: message.id, ownerUserID: store.currentUserID)
                    }
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
                }
                .frame(maxWidth: 250, alignment: message.isMine ? .trailing : .leading)
                .padding(.top, 7)
            } else if let errorMessage = state.errorMessage {
                VStack(alignment: message.isMine ? .trailing : .leading, spacing: 4) {
                    Text(errorMessage)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry Transcription") {
                        guard let attachment = message.voiceAttachment else { return }
                        transcribe(attachment, language: .automatic)
                    }
                    .foregroundStyle(theme.accent)
                }
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .frame(maxWidth: 250, alignment: message.isMine ? .trailing : .leading)
                .padding(.top, 7)
            }
        }
    }

    @ViewBuilder
    private var translationContent: some View {
        if let sourceText = translationSourceText {
            let preferredTarget = MessageTranslationTarget(appLanguage: languagePreference.selectedLanguage)
            let selectedTarget = translation.activeTarget(for: message.id, fallback: preferredTarget)
            let state = translation.state(
                for: message.id,
                sourceText: sourceText,
                target: selectedTarget,
                ownerUserID: store.currentUserID
            )
            MessageTranslationContent(
                state: state,
                fallbackTarget: selectedTarget,
                isMine: message.isMine,
                theme: theme,
                onHide: {
                    translation.hide(messageID: message.id, sourceText: sourceText, target: state.target ?? selectedTarget, ownerUserID: store.currentUserID)
                },
                onRetry: {
                    requestTranslation(sourceText, target: state.target ?? selectedTarget, voiceTranscript: message.voiceAttachment != nil)
                }
            )
        }
    }

    private var translationSourceText: String? {
        if message.voiceAttachment != nil {
            return transcription.state(for: message.id, ownerUserID: store.currentUserID).transcript
        }
        return message.text
    }

    private func voiceDuration(_ duration: TimeInterval) -> String {
        let seconds = max(1, Int(duration.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct MessageTranslationContent: View {
    let state: MessageTranslationState
    let fallbackTarget: MessageTranslationTarget
    let isMine: Bool
    let theme: AppDesign
    let onHide: () -> Void
    let onRetry: () -> Void

    var body: some View {
        if state.isVisible || state.isTranslating || state.errorMessage != nil {
            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                Text("Translation · \((state.target ?? fallbackTarget).indicator)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                if state.isTranslating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Translating…")
                    }
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                } else if let translatedText = state.translatedText {
                    Text(translatedText)
                        .font(.subheadline)
                        .foregroundStyle(theme.primaryText)
                        .multilineTextAlignment(isMine ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Hide Translation", action: onHide)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                } else if state.sourceAlreadyMatchesTarget {
                    Text("The original is already in the selected language")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    Button("Hide Translation", action: onHide)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                } else if let errorMessage = state.errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry Translation", action: onRetry)
                        .font(.caption)
                        .foregroundStyle(theme.accent)
                }
            }
            .frame(maxWidth: 250, alignment: isMine ? .trailing : .leading)
            .padding(.top, 7)
        }
    }
}

private struct VoiceHoldControl: View {
    let controller: VoiceRecorderController
    let theme: AppDesign
    let onSend: (RecordedVoice) -> Void
    @State private var gestureID: UUID?

    var body: some View {
        VStack(spacing: 4) {
            Text(statusText)
                .font(.caption)
                .foregroundStyle(controller.isCancelling ? theme.accent : theme.secondaryText)
                .lineLimit(1)
            Text(controlTitle)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(controlBackground, in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(controller.isRecording ? .white : theme.primaryText)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if gestureID == nil {
                                guard let id = controller.startGesture() else { return }
                                gestureID = id
                                Task { await controller.beginGesture(id) }
                            }
                            controller.updateCancellation(translationHeight: value.translation.height)
                        }
                        .onEnded { _ in
                            guard let id = gestureID else { return }
                            gestureID = nil
                            if let recording = controller.finishGesture(id) {
                                onSend(recording)
                            }
                        }
                )
                .accessibilityLabel("Hold to talk")
        }
    }

    private var statusText: String {
        if controller.isCancelling { return String(localized: "Release to Cancel") }
        if controller.isRecording { return String(format: String(localized: "Recording %.1f seconds"), controller.elapsed) }
        if controller.isPreparing { return String(localized: "Preparing…") }
        return controller.statusMessage ?? String(localized: "Hold to record. Slide up to cancel.")
    }

    private var controlTitle: String {
        if controller.isRecording { return String(localized: "Release to Send · Slide Up to Cancel") }
        if controller.isPreparing { return String(localized: "Preparing…") }
        return String(localized: "Hold to Talk")
    }

    private var controlBackground: Color {
        if controller.isCancelling { return theme.accent }
        if controller.isRecording { return theme.cultural }
        if controller.isPressing { return theme.surface.opacity(0.72) }
        return theme.surface
    }
}

private struct ProfileChatAvatar: View {
    let store: AppStore
    let candidate: Candidate?
    let isCurrentUser: Bool
    let size: CGFloat
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        Group {
            if isCurrentUser {
                CurrentUserAvatar(store: store)
            } else if let candidate,
                      candidate.orderedPhotoAssetNames.indices.contains(candidate.primaryPhotoIndex) {
                Image(candidate.orderedPhotoAssetNames[candidate.primaryPhotoIndex])
                    .resizable()
                    .scaledToFill()
            } else if let candidate,
                      let assetName = candidate.photoAssetName,
                      candidate.photoCount > candidate.primaryPhotoIndex {
                ContactSheetPhoto(assetName: assetName, index: candidate.primaryPhotoIndex)
            } else {
                ZStack {
                    Circle().fill(theme.cultural)
                    Image(systemName: candidate?.symbol ?? "person.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: size * 0.38, weight: .semibold))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().stroke(theme.separator, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

private struct AccountView: View {
    @Bindable var store: AppStore
    @Environment(AppLanguagePreference.self) private var languagePreference
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AvatarEditorControl(store: store, showsDescription: false, avatarSize: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.draft.nickname.isEmpty ? String(localized: "Demo User") : store.draft.nickname)
                                .font(.headline)
                            Text(LocationCatalog.city(id: store.draft.cityID)?.displayName ?? String(localized: "No city selected"))
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section("My Profile") {
                    NavigationLink {
                        CulturalProfileView(store: store)
                    } label: {
                        Label("Cultural Profile", systemImage: "circle.hexagongrid")
                    }
                    .accessibilityIdentifier("account-cultural-profile")
                    NavigationLink {
                        EditPublicProfileView(store: store)
                    } label: {
                        LabeledContent("Edit Profile", value: "\(store.publicProfile.photos.count)/\(ProfileMediaConfiguration.maximumPhotoCount)")
                    }
                    if !store.publicProfile.introduction.isEmpty {
                        Text(store.publicProfile.introduction)
                            .font(.subheadline)
                            .foregroundStyle(theme.secondaryText)
                            .lineLimit(3)
                    }
                }

                Section("Appearance") {
                    Picker("Appearance", selection: $store.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage).tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                }

                Section {
                    NavigationLink {
                        SettingsView(preference: languagePreference, mode: store.appearanceMode)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }

                Section("Sign-In and Linked Accounts") {
                    LabeledContent("Signed In With", value: store.authenticationLabel)
                    Button(store.isWeChatLinked ? String(localized: "WeChat Linked") : String(localized: "Link WeChat Account")) { store.linkWeChat() }
                        .disabled(store.isWeChatLinked || store.isLoading)
                    Text("Both accounts are verified before linking. Accounts are never merged automatically based on a nickname or avatar.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }

                Section("Privacy and Safety") {
                    Toggle("Share Only Authorized Cultural Summaries", isOn: $store.privacySummaryOnly)
                    LabeledContent("Private Birth Details", value: String(localized: "Only You"))
                    NavigationLink {
                        BlockedUsersView(store: store)
                    } label: {
                        LabeledContent("Blocked Users", value: "\(store.blockedCandidates.count)")
                    }
                    NavigationLink("Privacy Policy") {
                        PolicyView(title: String(localized: "Privacy Policy"), text: String(localized: "[Privacy Policy URL]"), mode: store.appearanceMode)
                    }
                    NavigationLink("Terms of Service") {
                        PolicyView(title: String(localized: "Terms of Service"), text: String(localized: "[Terms of Service URL]"), mode: store.appearanceMode)
                    }
                    NavigationLink("Community Guidelines") {
                        PolicyView(title: String(localized: "Community Guidelines"), text: String(localized: "Harassment, discrimination, sexual content, fraud, and threats are prohibited. Reports will be reviewed."), mode: store.appearanceMode)
                    }
                }

                Section("Support") {
                    LabeledContent("Customer Support", value: store.supportAddress)
                }

                Section("Account") {
                    Button("Sign Out") {
                        store.signOut()
                    }
                    Button("Delete Account and Associated Data", role: .destructive) {
                        store.showDeleteConfirmation = true
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.canvas)
            .navigationTitle("Me")
            .confirmationDialog("Delete Your Account?", isPresented: $store.showDeleteConfirmation, titleVisibility: .visible) {
                Button("Delete Account and All Local Data", role: .destructive) { store.deleteAccount() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("In production, the server will also delete your public profile, private birth details, matches, and messages.")
            }
        }
    }
}

private struct SettingsView: View {
    @Bindable var preference: AppLanguagePreference
    let mode: AppearanceMode
    private var theme: AppDesign { AppDesign(mode: mode) }

    var body: some View {
        Form {
            Section {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        preference.selectedLanguage = language
                    } label: {
                        HStack {
                            Text(verbatim: language.nativeDisplayName)
                                .foregroundStyle(theme.primaryText)
                            Spacer()
                            if preference.selectedLanguage == language {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(preference.selectedLanguage == language ? .isSelected : [])
                }
            } header: {
                Text("Language")
            } footer: {
                Text("The selected language applies immediately throughout KKT and is used as the target for requested message translations.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.canvas)
        .navigationTitle("Settings")
    }
}

private struct BlockedUsersView: View {
    @Bindable var store: AppStore
    @State private var candidateToUnblock: Candidate?
    private var theme: AppDesign { AppDesign(mode: store.appearanceMode) }

    var body: some View {
        Group {
            if store.blockedCandidates.isEmpty {
                ContentUnavailableView("No Blocked Users", systemImage: "person.crop.circle.badge.checkmark", description: Text("Blocked users are immediately removed from today's matches, Discover, and nearby browsing."))
            } else {
                List(store.blockedCandidates) { candidate in
                    HStack(spacing: 12) {
                        MiniAvatar(symbol: candidate.symbol, theme: theme)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.name).font(.headline)
                            Text(candidate.city).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Button("Unblock") { candidateToUnblock = candidate }
                            .buttonStyle(.bordered)
                            .disabled(store.pendingBlockCandidateIDs.contains(candidate.id))
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(theme.canvas)
        .navigationTitle("Blocked Users")
        .confirmationDialog("Unblock This User?", isPresented: Binding(
            get: { candidateToUnblock != nil },
            set: { if !$0 { candidateToUnblock = nil } }
        ), titleVisibility: .visible) {
            Button("Unblock") {
                if let candidateToUnblock { store.unblock(candidateToUnblock) }
                candidateToUnblock = nil
            }
            Button("Cancel", role: .cancel) { candidateToUnblock = nil }
        } message: {
            Text("Previous matches and messaging access won't be restored automatically. If they still have you blocked, you will continue to be excluded from each other.")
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
                InlineNotice(icon: "exclamationmark.triangle.fill", title: String(localized: "Replace Before Release"), text: text, theme: theme)
                Text("This page validates navigation and accessibility only. It is not final legal text.")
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
        .accessibilityLabel("Profile photo placeholder")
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
            Button("Retry", action: retry)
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
