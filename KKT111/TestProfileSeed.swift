import Foundation

struct TestBirthRecord {
    let candidateID: UUID
    let birthDate: Date
    let birthLocationID: String?
    let timeZoneID: String
    let birthTime: Date?
}

enum DemoGender: String, Codable {
    case woman = "女性"
    case man = "男性"
}

struct TestProfileMetadata {
    let candidateID: UUID
    let countryCode: String
    let gender: DemoGender
    let datingPreferences: [DemoGender]
    let birthDate: Date
    let birthLocationID: String?
    let timeZoneID: String
}

/// 仅用于 DEBUG 演示数据。Release 构建返回空数组，虚构账户不会进入生产推荐。
enum TestProfileSeed {
    static let datasetVersion = "demo-10x6-2026-10-10"

    #if DEBUG
    private struct Row {
        let id: String
        let assetKey: String
        let name: String
        let gender: DemoGender
        let preferences: [DemoGender]
        let currentCity: String
        let hometown: String
        let birthYear: Int
        let birthMonth: Int
        let birthDay: Int
        let birthHour: Int
        let birthMinute: Int
        let height: Int
        let intro: String
        let interests: [String]
        let goal: DatingGoal
        let symbol: String
    }

    private static let rows: [Row] = [
        Row(id: "30000000-0000-0000-0000-000000000001", assetKey: "lin_yue", name: "林悦", gender: .woman, preferences: [.man], currentCity: "Shanghai", hometown: "Hangzhou", birthYear: 1998, birthMonth: 4, birthDay: 18, birthHour: 9, birthMinute: 20, height: 165, intro: "品牌设计师，喜欢陶艺、旧书店和认真做一顿晚饭。希望认识愿意分享日常，也尊重彼此节奏的人。", interests: ["陶艺", "阅读", "烹饪"], goal: .longTerm, symbol: "paintpalette.fill"),
        Row(id: "30000000-0000-0000-0000-000000000002", assetKey: "chen_hai", name: "陈海", gender: .man, preferences: [.woman], currentCity: "Shenzhen", hometown: "Guangzhou", birthYear: 1995, birthMonth: 2, birthDay: 9, birthHour: 14, birthMinute: 10, height: 180, intro: "产品经理，周末会手冲咖啡或去海边徒步。期待一段坦诚、稳定，也保留好奇心的关系。", interests: ["咖啡", "徒步", "摄影"], goal: .marriage, symbol: "cup.and.saucer.fill"),
        Row(id: "30000000-0000-0000-0000-000000000003", assetKey: "maya_brooks", name: "Maya Brooks", gender: .woman, preferences: [.man, .woman], currentCity: "New York City", hometown: "San Francisco", birthYear: 1999, birthMonth: 6, birthDay: 24, birthHour: 18, birthMinute: 35, height: 170, intro: "艺术教育工作者，喜欢画画、现场音乐和沿海散步。希望从轻松真实的交流开始，慢慢建立信任。", interests: ["艺术", "音乐", "旅行"], goal: .friendshipFirst, symbol: "paintbrush.fill"),
        Row(id: "30000000-0000-0000-0000-000000000004", assetKey: "ethan_reed", name: "Ethan Reed", gender: .man, preferences: [.woman], currentCity: "Seattle", hometown: "New York City", birthYear: 1993, birthMonth: 9, birthDay: 12, birthHour: 7, birthMinute: 45, height: 184, intro: "声音设计师，会弹吉他，也常去山里走走。重视清楚表达和温柔可靠的陪伴。", interests: ["音乐", "徒步", "咖啡"], goal: .longTerm, symbol: "guitars.fill"),
        Row(id: "30000000-0000-0000-0000-000000000005", assetKey: "nora_chen", name: "Nora Chen", gender: .woman, preferences: [.man], currentCity: "Vancouver", hometown: "Toronto", birthYear: 1996, birthMonth: 3, birthDay: 5, birthHour: 11, birthMinute: 5, height: 168, intro: "空间设计师，喜欢花艺、博物馆和班夫的湖。希望遇见情绪稳定、愿意共同规划生活的人。", interests: ["花艺", "设计", "博物馆"], goal: .marriage, symbol: "camera.macro"),
        Row(id: "30000000-0000-0000-0000-000000000006", assetKey: "lucas_martin", name: "Lucas Martin", gender: .man, preferences: [.woman, .man], currentCity: "Toronto", hometown: "Vancouver", birthYear: 2000, birthMonth: 1, birthDay: 17, birthHour: 20, birthMinute: 15, height: 178, intro: "数据记者，喜欢做意面、划船和城市骑行。想认识有同理心、也愿意一起尝试新事物的人。", interests: ["烹饪", "划船", "骑行"], goal: .longTerm, symbol: "fork.knife"),
        Row(id: "30000000-0000-0000-0000-000000000007", assetKey: "amelia_hart", name: "Amelia Hart", gender: .woman, preferences: [.man], currentCity: "London", hometown: "Manchester", birthYear: 1994, birthMonth: 7, birthDay: 30, birthHour: 16, birthMinute: 40, height: 167, intro: "出版编辑，书店和海边都能让我放松。期待认真恋爱，也珍惜各自独立的空间。", interests: ["阅读", "旅行", "烹饪"], goal: .longTerm, symbol: "books.vertical.fill"),
        Row(id: "30000000-0000-0000-0000-000000000008", assetKey: "dev_patel", name: "Dev Patel", gender: .man, preferences: [.woman], currentCity: "Manchester", hometown: "London", birthYear: 1997, birthMonth: 5, birthDay: 14, birthHour: 10, birthMinute: 25, height: 181, intro: "纪录摄影师，喜欢街拍、足球和周末短途旅行。希望关系里既有幽默，也有直接真诚的沟通。", interests: ["摄影", "足球", "旅行"], goal: .marriage, symbol: "camera.fill"),
        Row(id: "30000000-0000-0000-0000-000000000009", assetKey: "sophie_nguyen", name: "Sophie Nguyen", gender: .woman, preferences: [.man, .woman], currentCity: "Melbourne", hometown: "Sydney", birthYear: 2001, birthMonth: 8, birthDay: 22, birthHour: 13, birthMinute: 50, height: 163, intro: "活动策划，休息时做陶艺、逛市集或去看海。希望先自在相处，再认真确认彼此的方向。", interests: ["陶艺", "市集", "旅行"], goal: .friendshipFirst, symbol: "mug.fill"),
        Row(id: "30000000-0000-0000-0000-000000000010", assetKey: "jack_wilson", name: "Jack Wilson", gender: .man, preferences: [.woman], currentCity: "Sydney", hometown: "Melbourne", birthYear: 1991, birthMonth: 11, birthDay: 3, birthHour: 6, birthMinute: 30, height: 186, intro: "景观设计师，喜欢海岸步道、烧烤和照顾阳台植物。期待成熟稳定、能一起享受平凡日常的关系。", interests: ["徒步", "烹饪", "植物"], goal: .longTerm, symbol: "sun.horizon.fill")
    ]

    static let metadata: [TestProfileMetadata] = rows.compactMap { row in
        guard let id = UUID(uuidString: row.id),
              let birthCity = city(named: row.hometown, countryCode: countryCode(for: row)),
              let birthDate = localDate(row: row, city: birthCity) else { return nil }
        return TestProfileMetadata(
            candidateID: id,
            countryCode: birthCity.countryCode,
            gender: row.gender,
            datingPreferences: row.preferences,
            birthDate: birthDate,
            birthLocationID: birthCity.id,
            timeZoneID: birthCity.timeZoneID
        )
    }

    static let privateBirthRecords: [TestBirthRecord] = metadata.map { item in
        TestBirthRecord(
            candidateID: item.candidateID,
            birthDate: item.birthDate,
            birthLocationID: item.birthLocationID,
            timeZoneID: item.timeZoneID,
            birthTime: item.birthDate
        )
    }

    static let candidates: [Candidate] = rows.enumerated().compactMap { index, row in
        guard let id = UUID(uuidString: row.id),
              let currentCity = city(named: row.currentCity, countryCode: countryCode(for: row)),
              let hometown = city(named: row.hometown, countryCode: countryCode(for: row)),
              let birthDate = localDate(row: row, city: hometown) else { return nil }
        let age = Calendar(identifier: .gregorian)
            .dateComponents([.year], from: birthDate, to: .now).year ?? 0
        let assets = (1...6).map { String(format: "Demo2026_%@_%02d", row.assetKey, $0) }
        // Keep demo ordering and scores reproducible across processes. Swift hash values are
        // intentionally randomized and must never be used for persisted matching fixtures.
        let score = 68 + ((index * 11 + 5) % 21)
        return Candidate(
            id: id,
            name: row.name,
            age: age,
            city: currentCity.name,
            cityID: currentCity.id,
            intro: row.intro,
            interests: row.interests,
            goal: row.goal,
            score: score,
            symbol: row.symbol,
            photoAssetNames: assets,
            photoCount: assets.count,
            primaryPhotoIndex: 0,
            hometownCityID: hometown.id,
            heightCentimeters: row.height,
            explanation: MatchExplanation(
                cultural: ["由规范化出生资料和当前确定性四柱服务生成文化摘要；不代表关系成功概率。"],
                shared: ["可从“\(row.interests.first ?? "生活")”聊起"],
                expectations: [row.goal.rawValue],
                icebreakers: ["你最近为“\(row.interests.first ?? "生活")”留出的时间是什么样的？"]
            ),
            isInterested: false,
            isSkipped: false
        )
    }

    static func resetCandidates() -> [Candidate] {
        candidates
    }

    static func cleanupCandidateIDs() -> Set<UUID> {
        Set(candidates.map(\.id))
    }

    private static func countryCode(for row: Row) -> String {
        switch row.assetKey {
        case "lin_yue", "chen_hai": "CN"
        case "maya_brooks", "ethan_reed": "US"
        case "nora_chen", "lucas_martin": "CA"
        case "amelia_hart", "dev_patel": "GB"
        default: "AU"
        }
    }

    private static func city(named name: String, countryCode: String) -> CityOption? {
        LocationCatalog.cities.first {
            $0.countryCode == countryCode
                && ($0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                || $0.alternateNames.contains {
                    $0.localizedCaseInsensitiveCompare(name) == .orderedSame
                })
        }
    }

    private static func localDate(row: Row, city: CityOption) -> Date? {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: city.timeZoneID)
        components.year = row.birthYear
        components.month = row.birthMonth
        components.day = row.birthDay
        components.hour = row.birthHour
        components.minute = row.birthMinute
        return components.date
    }
    #else
    static let candidates: [Candidate] = []
    static let metadata: [TestProfileMetadata] = []
    static let privateBirthRecords: [TestBirthRecord] = []
    static func resetCandidates() -> [Candidate] { [] }
    static func cleanupCandidateIDs() -> Set<UUID> { [] }
    #endif
}
