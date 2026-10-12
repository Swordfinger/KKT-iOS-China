import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    var id: String { rawValue }
    var locale: Locale { Locale(identifier: rawValue) }

    var nativeDisplayName: String {
        switch self {
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}

@MainActor
@Observable
final class AppLanguagePreference {
    private static let storageKey = "appLanguage"

    var selectedLanguage: AppLanguage {
        didSet {
            guard selectedLanguage != oldValue else { return }
            UserDefaults.standard.set(selectedLanguage.rawValue, forKey: Self.storageKey)
        }
    }

    var locale: Locale { selectedLanguage.locale }

    init(defaults: UserDefaults = .standard) {
        if let rawValue = defaults.string(forKey: Self.storageKey),
           let stored = AppLanguage(rawValue: rawValue) {
            selectedLanguage = stored
        } else {
            let preferred = Locale.preferredLanguages.first ?? "en"
            selectedLanguage = preferred.lowercased().hasPrefix("zh")
                ? .simplifiedChinese
                : .english
        }
    }
}
