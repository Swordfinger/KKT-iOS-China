import Foundation
import SwiftUI

enum AppTab: Hashable {
    case discover
    case incomingLikes
    case conversations
    case account
}

struct IncomingLikeRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let recipientUserID: String
    let senderCandidateID: UUID
    var likedAt: Date
    var isActive: Bool
}

struct IncomingLikePresentation: Identifiable {
    let record: IncomingLikeRecord
    let candidate: Candidate

    var id: UUID { record.id }
}

enum HomeSection: String, CaseIterable, Identifiable {
    case today = "今日缘分"
    case discover = "发现"
    case city = "同城"

    var id: Self { self }
}

enum RecommendationAction {
    case like
    case pass
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case day
    case night
    case heart

    var id: Self { self }

    var title: String {
        switch self {
        case .day: "日间模式"
        case .night: "夜间模式"
        case .heart: "心动模式"
        }
    }

    var systemImage: String {
        switch self {
        case .day: "sun.max.fill"
        case .night: "moon.stars.fill"
        case .heart: "heart.fill"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .day, .heart: .light
        case .night: .dark
        }
    }
}

enum OnboardingStep {
    case welcome
    case profile
    case birth
    case complete
}

enum CalendarInputKind: String, CaseIterable, Identifiable, Codable {
    case gregorian = "公历"
    case lunar = "农历"

    var id: Self { self }
}

enum DatingGoal: String, CaseIterable, Identifiable {
    case longTerm = "长期关系"
    case marriage = "以婚姻为目标"
    case friendshipFirst = "先从朋友开始"

    var id: Self { self }
}

struct Pillar: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let stemBranch: String
    let element: String
}

struct CulturalProfile {
    let pillars: [Pillar]
    let elements: [(name: String, value: Double)]
    let summary: String
    let isComplete: Bool
    var calculationIdentity: String? = nil

    static let pending = CulturalProfile(
        pillars: [],
        elements: [("木", 0), ("火", 0), ("土", 0), ("金", 0), ("水", 0)],
        summary: "完成并确认出生资料后生成文化档案。",
        isComplete: false
    )

    static let demo = CulturalProfile(
        pillars: [
            Pillar(title: "年柱", stemBranch: "甲子", element: "木・水"),
            Pillar(title: "月柱", stemBranch: "丙寅", element: "火・木"),
            Pillar(title: "日柱", stemBranch: "辛未", element: "金・土"),
            Pillar(title: "时柱", stemBranch: "癸巳", element: "水・火")
        ],
        elements: [("木", 0.28), ("火", 0.23), ("土", 0.18), ("金", 0.14), ("水", 0.17)],
        summary: "传统文化解读中，你的档案呈现木火较活跃、五行分布较均衡的特点。你可能更容易被有好奇心、愿意坦诚交流的人吸引。",
        isComplete: true
    )

    static let unknownHour = CulturalProfile(
        pillars: [
            Pillar(title: "年柱", stemBranch: "甲子", element: "木・水"),
            Pillar(title: "月柱", stemBranch: "丙寅", element: "火・木"),
            Pillar(title: "日柱", stemBranch: "辛未", element: "金・土")
        ],
        elements: [("木", 0.31), ("火", 0.19), ("土", 0.17), ("金", 0.16), ("水", 0.17)],
        summary: "由于出生时刻未知，本摘要仅使用年、月、日三柱。时柱相关内容未计算，匹配时会降低八字部分的置信度。",
        isComplete: false
    )
}

struct MatchExplanation {
    let cultural: [String]
    let shared: [String]
    let expectations: [String]
    let icebreakers: [String]
}

struct Candidate: Identifiable {
    let id: UUID
    let name: String
    let age: Int
    let city: String
    var cityID: String? = nil
    let intro: String
    let interests: [String]
    let goal: DatingGoal
    let score: Int
    let symbol: String
    var photoAssetNames: [String] = []
    var photoAssetName: String? = nil
    var photoCount: Int = 0
    var primaryPhotoIndex: Int = 0
    var hometownCityID: String? = nil
    var heightCentimeters: Int? = nil
    let explanation: MatchExplanation
    var isInterested: Bool
    var isSkipped: Bool

    var orderedPhotoAssetNames: [String] {
        photoAssetNames
    }

    static let legacyDemoCandidates: [Candidate] = [
        Candidate(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001") ?? UUID(),
            name: "若岚",
            age: 29,
            city: "温哥华",
            cityID: "CA-BC-VANCOUVER",
            intro: "建筑设计师，喜欢沿海步道，也在认真学习做粤菜。",
            interests: ["徒步", "粤菜", "建筑", "黑胶唱片"],
            goal: .longTerm,
            score: 86,
            symbol: "山.2.fill",
            explanation: MatchExplanation(
                cultural: [
                    "五行分布呈现互补：你的木火倾向与对方较稳定的土金倾向形成平衡。",
                    "双方文化档案都强调直接沟通与稳定节奏。"
                ],
                shared: ["你们都选择了徒步", "都希望从稳定相处开始"],
                expectations: ["同城", "长期关系", "愿意线下见面"],
                icebreakers: ["如果周末去一条步道，你会选海边还是森林？", "最近做过最满意的一道菜是什么？"]
            ),
            isInterested: false,
            isSkipped: false
        ),
        Candidate(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002") ?? UUID(),
            name: "景澄",
            age: 31,
            city: "温哥华",
            cityID: "CA-BC-VANCOUVER",
            intro: "产品研究员，周末常去博物馆，正在练习胶片摄影。",
            interests: ["摄影", "博物馆", "咖啡", "阅读"],
            goal: .marriage,
            score: 79,
            symbol: "camera.aperture",
            explanation: MatchExplanation(
                cultural: [
                    "日主关系在本版规则中被解释为节奏互补，而非关系结果预测。",
                    "双方元素都包含较明显的水，模板将其解释为对感受与表达的重视。"
                ],
                shared: ["你们都选择了阅读", "都偏好安静的周末安排"],
                expectations: ["认真交往", "重视沟通"],
                icebreakers: ["你最近看过最想推荐的展览是什么？", "一张照片里你最看重光线还是故事？"]
            ),
            isInterested: false,
            isSkipped: false
        )
    ]

    static var demoCandidates: [Candidate] { TestProfileSeed.candidates }
}

enum MessageDelivery: String {
    case sending = "发送中"
    case sent = "已送达"
    case failed = "发送失败"
}

struct ChatMessage: Identifiable {
    let id: UUID
    let senderName: String
    let text: String
    let timestamp: Date
    var delivery: MessageDelivery
    let isMine: Bool
}

struct Conversation: Identifiable {
    let id: UUID
    let candidateID: UUID
    let name: String
    let symbol: String
    var messages: [ChatMessage]
    var unreadCount: Int
    var isBlocked: Bool
    var isMatched: Bool
}

struct UserDraft {
    var nickname = ""
    var introduction = ""

    // 保留旧版自由文本用于迁移提示，但只有 cityID 对应目录值时才视为有效地点。
    var city = ""
    var cityID: String?
    var birthCity = ""
    var birthCityID: String?

    var interests: Set<String> = []
    var goal: DatingGoal = .longTerm
    var calendarKind: CalendarInputKind = .gregorian
    var lunarYear: Int?
    var lunarMonth: Int?
    var lunarDay: Int?
    var lunarLeapMonth = false
    var birthDate = Calendar.current.date(byAdding: .year, value: -28, to: .now) ?? .now
    var birthTime = Date.now
    // 规范化的“墙上时间”字段是计算输入；Date 仅供 DatePicker 展示，避免设备时区改变出生日期。
    var birthYear: Int?
    var birthMonth: Int?
    var birthDay: Int?
    var birthHour: Int?
    var birthMinute: Int?
    var birthSecond: Int?
    var timeZoneID = ""
    var timeBasis: BaziTimeBasis = .localCivil
    var dayRolloverPolicy: BaziDayRolloverPolicy = .midnight
    var repeatedTimeResolution: RepeatedTimeResolution = .requireSelection
    var unknownBirthTime = false
    var acceptedTerms = false
    var acceptedGuidelines = false
}

enum ZhiyuanTheme {
    private static var mode: AppearanceMode {
        AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "") ?? .day
    }

    static var background: Color {
        switch mode {
        case .day: .white
        case .night: Color(red: 0.055, green: 0.065, blue: 0.06)
        case .heart: Color(red: 1.0, green: 0.965, blue: 0.965)
        }
    }

    static var deepGreen: Color {
        switch mode {
        case .heart: Color(red: 0.55, green: 0.16, blue: 0.25)
        default: Color(red: 0.08, green: 0.24, blue: 0.19)
        }
    }

    static var vermilion: Color {
        mode == .heart ? Color(red: 0.78, green: 0.22, blue: 0.38) : Color(red: 0.72, green: 0.20, blue: 0.14)
    }

    static var jade: Color {
        mode == .heart ? Color(red: 0.88, green: 0.48, blue: 0.58) : Color(red: 0.35, green: 0.56, blue: 0.46)
    }

    static var gold: Color {
        mode == .heart ? Color(red: 0.86, green: 0.55, blue: 0.61) : Color(red: 0.72, green: 0.57, blue: 0.29)
    }
}
