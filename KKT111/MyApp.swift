import SwiftUI

@main struct KKTApp: App {
    @State private var languagePreference = AppLanguagePreference()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(languagePreference)
                .environment(\.locale, languagePreference.locale)
                .onOpenURL { NativeWeChatAuthorizer.shared.handleURL($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) {
                    NativeWeChatAuthorizer.shared.handleUniversalLink($0)
                }
        }
    }
}

