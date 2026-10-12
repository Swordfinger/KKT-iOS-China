import Foundation

enum CloudBaseProfileError: LocalizedError, Equatable {
    case notSignedIn
    case sessionChanged
    case invalidNickname
    case introductionTooLong
    case missingCity
    case invalidBirthData
    case underAge
    case unexpectedResponse
    case otherUserReturned
    case profileNotCreated

    var errorDescription: String? {
        switch self {
        case .notSignedIn: "请先登录，再读取或保存个人资料。"
        case .sessionChanged: "登录账号已改变，请在当前账号下重新操作。"
        case .invalidNickname: "昵称须为 1 至 40 个字符。"
        case .introductionTooLong: "个人介绍不能超过 500 个字符。"
        case .missingCity: "请从列表选择当前城市和出生城市。"
        case .invalidBirthData: "出生资料格式或历法不一致，请重新确认。"
        case .underAge: "知缘仅向年满 18 岁的用户开放。"
        case .unexpectedResponse: "服务器没有返回预期的个人资料，未确认保存成功。"
        case .otherUserReturned: "服务器返回的资料归属不符，已停止读取。"
        case .profileNotCreated: "请先完成基本资料，再保存个人介绍。"
        }
    }
}

struct CloudBaseLoadedProfile {
    let draft: UserDraft
    let publicProfile: CloudBasePublicProfile?
    let birthData: CloudBaseBirthData?

    var hasPublicProfile: Bool { publicProfile != nil }
    var hasBirthData: Bool { birthData != nil }
}

/// 此阶段仅同步已建表的文字资料和私密出生输入。照片仍由原来的本地仓库管理。
@MainActor
final class CloudBaseProfileRepository {
    private let client: CloudBaseClient

    init(client: CloudBaseClient) {
        self.client = client
    }

    func loadCurrentProfile() async throws -> CloudBaseLoadedProfile? {
        let context = try context()
        let query = ownerQuery(context.userID)
        let profileData = try await client.request(method: "GET", path: "/v1/rdb/rest/public_profiles", query: query)
        try validate(context)
        let profiles = try JSONDecoder().decode([CloudBasePublicProfile].self, from: profileData)
        try CloudBaseProfileMapping.validateOwners(profiles.map(\.userID), expected: context.userID)
        let birthData = try await client.request(method: "GET", path: "/v1/rdb/rest/private_birth_data", query: query)
        try validate(context)
        let births = try JSONDecoder().decode([CloudBaseBirthData].self, from: birthData)
        try CloudBaseProfileMapping.validateOwners(births.map(\.userID), expected: context.userID)
        guard !profiles.isEmpty || !births.isEmpty else { return nil }
        // 出生表有业务外键。出现孤立出生记录意味着响应异常，不把它当作新用户。
        guard births.isEmpty || !profiles.isEmpty else { throw CloudBaseProfileError.unexpectedResponse }
        return try CloudBaseProfileMapping.loadedProfile(profile: profiles.first, birth: births.first)
    }

    func save(draft: UserDraft) async throws {
        let context = try context()
        let records = try CloudBaseProfileMapping.records(draft: draft, userID: context.userID)
        let upsertQuery = [URLQueryItem(name: "on_conflict", value: "user_id")]
        let prefer = "return=representation,resolution=merge-duplicates"
        let profileResponse = try await client.request(
            method: "POST", path: "/v1/rdb/rest/public_profiles", query: upsertQuery,
            body: JSONEncoder().encode(records.profile), prefer: prefer
        )
        try validate(context)
        let profiles = try JSONDecoder().decode([CloudBasePublicProfile].self, from: profileResponse)
        try CloudBaseProfileMapping.validateOwners(profiles.map(\.userID), expected: context.userID, requiresRecord: true)
        // 两次 HTTP 写入不是事务。私密出生资料失败时，基本资料可能已保存；
        // 仅两次都返回本人记录才报告成功，重试同主键 upsert 可完成剩余步骤。
        let birthResponse = try await client.request(
            method: "POST", path: "/v1/rdb/rest/private_birth_data", query: upsertQuery,
            body: JSONEncoder().encode(records.birth), prefer: prefer
        )
        try validate(context)
        let births = try JSONDecoder().decode([CloudBaseBirthData].self, from: birthResponse)
        try CloudBaseProfileMapping.validateOwners(births.map(\.userID), expected: context.userID, requiresRecord: true)
    }

    func saveIntroduction(_ text: String) async throws {
        let context = try context()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try CloudBaseProfileMapping.validateIntroduction(trimmed)
        let response = try await client.request(
            method: "PATCH", path: "/v1/rdb/rest/public_profiles", query: ownerQuery(context.userID),
            body: JSONEncoder().encode(IntroductionUpdate(introduction: trimmed))
        )
        try validate(context)
        let profiles = try JSONDecoder().decode([CloudBasePublicProfile].self, from: response)
        if profiles.isEmpty { throw CloudBaseProfileError.profileNotCreated }
        try CloudBaseProfileMapping.validateOwners(profiles.map(\.userID), expected: context.userID, requiresRecord: true)
        guard profiles[0].introduction == trimmed else { throw CloudBaseProfileError.unexpectedResponse }
    }

    private struct IntroductionUpdate: Encodable { let introduction: String }
    private struct Context { let userID: String; let revision: UUID }

    private func context() throws -> Context {
        guard let session = client.currentSession, !session.userID.isEmpty else { throw CloudBaseProfileError.notSignedIn }
        return Context(userID: session.userID, revision: client.sessionRevision)
    }

    private func validate(_ context: Context) throws {
        guard client.currentSession?.userID == context.userID, client.sessionRevision == context.revision else {
            throw CloudBaseProfileError.sessionChanged
        }
    }

    private func ownerQuery(_ userID: String) -> [URLQueryItem] {
        [URLQueryItem(name: "user_id", value: "eq.\(userID)"), URLQueryItem(name: "select", value: "*")]
    }
}

struct CloudBasePublicProfile: Codable {
    let userID: String
    let nickname: String
    let introduction: String
    let currentCityID: String?
    let currentCityName: String
    let interests: [String]
    let datingGoal: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", nickname, introduction, interests
        case currentCityID = "current_city_id", currentCityName = "current_city_name", datingGoal = "dating_goal"
    }
}

struct CloudBaseBirthData: Codable {
    let userID: String
    let calendarKind: String
    let localBirthDate: String
    let localBirthTime: String?
    let unknownBirthTime: Bool
    let birthCityID: String
    let birthCityName: String
    let ianaTimeZone: String
    let lunarYear: Int?
    let lunarMonth: Int?
    let lunarDay: Int?
    let lunarLeapMonth: Bool
    let timeBasis: String
    let dayRolloverPolicy: String
    let repeatedTimeResolution: String

    enum CodingKeys: String, CodingKey {
        case userID = "user_id", calendarKind = "calendar_kind", localBirthDate = "local_birth_date"
        case localBirthTime = "local_birth_time", unknownBirthTime = "unknown_birth_time"
        case birthCityID = "birth_city_id", birthCityName = "birth_city_name", ianaTimeZone = "iana_time_zone"
        case lunarYear = "lunar_year", lunarMonth = "lunar_month", lunarDay = "lunar_day", lunarLeapMonth = "lunar_leap_month"
        case timeBasis = "time_basis", dayRolloverPolicy = "day_rollover_policy", repeatedTimeResolution = "repeated_time_resolution"
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(userID, forKey: .userID)
        try values.encode(calendarKind, forKey: .calendarKind)
        try values.encode(localBirthDate, forKey: .localBirthDate)
        // Nullable columns must be explicit JSON null: merge-duplicates otherwise keeps
        // the previous known time / lunar fields when the user changes input mode.
        if let localBirthTime { try values.encode(localBirthTime, forKey: .localBirthTime) }
        else { try values.encodeNil(forKey: .localBirthTime) }
        if let lunarYear { try values.encode(lunarYear, forKey: .lunarYear) }
        else { try values.encodeNil(forKey: .lunarYear) }
        if let lunarMonth { try values.encode(lunarMonth, forKey: .lunarMonth) }
        else { try values.encodeNil(forKey: .lunarMonth) }
        if let lunarDay { try values.encode(lunarDay, forKey: .lunarDay) }
        else { try values.encodeNil(forKey: .lunarDay) }
        try values.encode(unknownBirthTime, forKey: .unknownBirthTime)
        try values.encode(birthCityID, forKey: .birthCityID)
        try values.encode(birthCityName, forKey: .birthCityName)
        try values.encode(ianaTimeZone, forKey: .ianaTimeZone)
        try values.encode(lunarLeapMonth, forKey: .lunarLeapMonth)
        try values.encode(timeBasis, forKey: .timeBasis)
        try values.encode(dayRolloverPolicy, forKey: .dayRolloverPolicy)
        try values.encode(repeatedTimeResolution, forKey: .repeatedTimeResolution)
    }
}

/// 与 HTTP 解耦，便于检查日期语义。日期字符串一直是当地墙上时间，不是 UTC 时刻。
enum CloudBaseProfileMapping {
    static func records(draft: UserDraft, userID: String, now: Date = .now) throws
        -> (profile: CloudBasePublicProfile, birth: CloudBaseBirthData) {
        guard !userID.isEmpty else { throw CloudBaseProfileError.notSignedIn }
        let nickname = draft.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(nickname.unicodeScalars.count) else { throw CloudBaseProfileError.invalidNickname }
        let introduction = draft.introduction.trimmingCharacters(in: .whitespacesAndNewlines)
        try validateIntroduction(introduction)
        guard let cityID = draft.cityID, !cityID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let birthCityID = draft.birthCityID, !birthCityID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CloudBaseProfileError.missingCity
        }
        let calculated = try BaziEngine.calculate(draft: draft)
        // The engine resolves lunar input and validates DST gaps/repetitions. Use its
        // normalized result instead of treating a lunar year/month/day as Gregorian.
        let components = calculated.diagnostics.normalizedLocalTime.split(separator: " ")
        guard components.count >= 2 else { throw CloudBaseProfileError.invalidBirthData }
        let dateText = String(components[0])
        let timeText = String(components[1])
        let date = try parseDate(dateText)
        try validateAdult(date: date, now: now)
        let profile = CloudBasePublicProfile(
            userID: userID, nickname: nickname, introduction: introduction,
            currentCityID: cityID, currentCityName: draft.city, interests: draft.interests.sorted(), datingGoal: goalValue(draft.goal)
        )
        let lunar = draft.calendarKind == .lunar
        let birth = CloudBaseBirthData(
            userID: userID, calendarKind: lunar ? "lunar" : "gregorian", localBirthDate: dateText,
            localBirthTime: draft.unknownBirthTime ? nil : timeText, unknownBirthTime: draft.unknownBirthTime,
            birthCityID: birthCityID, birthCityName: draft.birthCity, ianaTimeZone: draft.timeZoneID,
            lunarYear: lunar ? draft.lunarYear : nil, lunarMonth: lunar ? draft.lunarMonth : nil,
            lunarDay: lunar ? draft.lunarDay : nil, lunarLeapMonth: lunar && draft.lunarLeapMonth,
            timeBasis: draft.timeBasis.rawValue, dayRolloverPolicy: draft.dayRolloverPolicy.rawValue,
            repeatedTimeResolution: draft.repeatedTimeResolution.rawValue
        )
        return (profile, birth)
    }

    static func loadedProfile(profile: CloudBasePublicProfile?, birth: CloudBaseBirthData?, displayTimeZone: TimeZone = .current) throws -> CloudBaseLoadedProfile {
        var draft = UserDraft()
        if let profile {
            guard let goal = goal(profile.datingGoal) else { throw CloudBaseProfileError.unexpectedResponse }
            draft.nickname = profile.nickname
            draft.introduction = profile.introduction
            draft.cityID = profile.currentCityID
            draft.city = profile.currentCityName
            draft.interests = Set(profile.interests)
            draft.goal = goal
        }
        if let birth {
            let date = try parseDate(birth.localBirthDate)
            let time: DateComponents?
            if let savedTime = birth.localBirthTime {
                time = try parseTime(savedTime)
            } else {
                time = nil
            }
            guard birth.unknownBirthTime == (time == nil),
                  let basis = BaziTimeBasis(rawValue: birth.timeBasis), basis == .localCivil,
                  let rollover = BaziDayRolloverPolicy(rawValue: birth.dayRolloverPolicy),
                  let repetition = RepeatedTimeResolution(rawValue: birth.repeatedTimeResolution) else {
                throw CloudBaseProfileError.invalidBirthData
            }
            switch birth.calendarKind {
            case "gregorian":
                guard birth.lunarYear == nil, birth.lunarMonth == nil, birth.lunarDay == nil, !birth.lunarLeapMonth else {
                    throw CloudBaseProfileError.invalidBirthData
                }
                draft.calendarKind = .gregorian
            case "lunar":
                draft.calendarKind = .lunar
                draft.lunarYear = birth.lunarYear
                draft.lunarMonth = birth.lunarMonth
                draft.lunarDay = birth.lunarDay
                draft.lunarLeapMonth = birth.lunarLeapMonth
            default: throw CloudBaseProfileError.invalidBirthData
            }
            draft.birthCityID = birth.birthCityID
            draft.birthCity = birth.birthCityName
            draft.timeZoneID = birth.ianaTimeZone
            draft.timeBasis = basis
            draft.dayRolloverPolicy = rollover
            draft.repeatedTimeResolution = repetition
            draft.unknownBirthTime = birth.unknownBirthTime
            draft.birthYear = date.year
            draft.birthMonth = date.month
            draft.birthDay = date.day
            draft.birthHour = time?.hour
            draft.birthMinute = time?.minute
            draft.birthSecond = time?.second
            // DatePicker renders in the device zone. Construct its Date from the same
            // wall fields in that zone; the canonical fields above remain authoritative.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = displayTimeZone
            var pickerDate = date
            pickerDate.hour = 12
            guard let birthDate = calendar.date(from: pickerDate) else { throw CloudBaseProfileError.invalidBirthData }
            draft.birthDate = birthDate
            var pickerTime = DateComponents(year: 2000, month: 1, day: 15)
            pickerTime.hour = time?.hour ?? 12
            pickerTime.minute = time?.minute ?? 0
            pickerTime.second = time?.second ?? 0
            guard let birthTime = calendar.date(from: pickerTime) else { throw CloudBaseProfileError.invalidBirthData }
            draft.birthTime = birthTime
            let calculation = try BaziEngine.calculate(draft: draft)
            guard calculation.diagnostics.normalizedLocalTime.hasPrefix(birth.localBirthDate + " ") else {
                throw CloudBaseProfileError.invalidBirthData
            }
        }
        return CloudBaseLoadedProfile(draft: draft, publicProfile: profile, birthData: birth)
    }

    static func validateOwners(_ userIDs: [String], expected: String, requiresRecord: Bool = false) throws {
        guard userIDs.allSatisfy({ $0 == expected }) else { throw CloudBaseProfileError.otherUserReturned }
        guard userIDs.count <= 1, !requiresRecord || userIDs.count == 1 else { throw CloudBaseProfileError.unexpectedResponse }
    }

    static func validateIntroduction(_ text: String) throws {
        // PostgreSQL char_length counts Unicode scalars; using grapheme count alone
        // lets long emoji / combining-character strings exceed the SQL constraint.
        guard text.unicodeScalars.count <= 500 else { throw CloudBaseProfileError.introductionTooLong }
    }

    private static func goalValue(_ goal: DatingGoal) -> String {
        switch goal {
        case .longTerm: "long_term"
        case .marriage: "marriage"
        case .friendshipFirst: "friendship_first"
        }
    }

    private static func goal(_ value: String) -> DatingGoal? {
        switch value {
        case "long_term": .longTerm
        case "marriage": .marriage
        case "friendship_first": .friendshipFirst
        default: nil
        }
    }

    private static func parseDate(_ text: String) throws -> DateComponents {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]), year > 0 else {
            throw CloudBaseProfileError.invalidBirthData
        }
        let values = DateComponents(year: year, month: month, day: day)
        let calendar = utcCalendar()
        guard let date = calendar.date(from: values) else {
            throw CloudBaseProfileError.invalidBirthData
        }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
            throw CloudBaseProfileError.invalidBirthData
        }
        return values
    }

    private static func parseTime(_ text: String) throws -> DateComponents {
        let fractions = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !fractions.isEmpty, fractions.count <= 2,
              fractions.count == 1 || (!fractions[1].isEmpty && fractions[1].allSatisfy({ $0 == "0" })) else {
            throw CloudBaseProfileError.invalidBirthData
        }
        let parts = fractions[0].split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ $0.count == 2 }),
              let hour = Int(parts[0]), (0...23).contains(hour),
              let minute = Int(parts[1]), (0...59).contains(minute),
              let second = Int(parts[2]), (0...59).contains(second) else {
            throw CloudBaseProfileError.invalidBirthData
        }
        return DateComponents(hour: hour, minute: minute, second: second)
    }

    private static func validateAdult(date: DateComponents, now: Date) throws {
        let calendar = utcCalendar()
        guard let birth = calendar.date(from: date),
              let cutoff = calendar.date(byAdding: .year, value: -18, to: calendar.startOfDay(for: now)), birth <= cutoff else {
            throw CloudBaseProfileError.underAge
        }
        // The database repeats this validation using current_date; its constraint
        // remains authoritative when a device clock or day boundary differs.
    }

    private static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
}
