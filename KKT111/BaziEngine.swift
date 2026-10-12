import Foundation

enum BaziCalculationError: LocalizedError, Equatable {
    case invalidTimeZone
    case nonexistentLocalTime
    case repeatedLocalTimeRequiresSelection
    case invalidLunarDate
    case unknownBirthTime

    var errorDescription: String? {
        switch self {
        case .invalidTimeZone: String(localized: "The selected birth-place time zone is invalid. Confirm it and try again.", defaultValue: "所选出生地时区无效，请重新确认", comment: "Bazi input error")
        case .nonexistentLocalTime: String(localized: "This local time doesn't exist because of daylight saving time. Change the birth time.", defaultValue: "该当地时间因夏令时调整而不存在，请修改出生时间", comment: "Bazi input error")
        case .repeatedLocalTimeRequiresSelection: String(localized: "This local time occurs twice when daylight saving time ends. Select the first or second occurrence.", defaultValue: "该当地时间在夏令时结束时出现两次，请选择第一次或第二次", comment: "Bazi input error")
        case .invalidLunarDate: String(localized: "The lunar date or leap-month setting is invalid. Confirm it and try again.", defaultValue: "农历日期或闰月标记无效，请重新确认", comment: "Bazi input error")
        case .unknownBirthTime: String(localized: "The hour pillar isn't calculated when the birth time is unknown.", defaultValue: "出生时辰未知时不会计算时柱", comment: "Bazi input information")
        }
    }
}

enum BaziTimeBasis: String, Codable, CaseIterable {
    case localCivil = "local-civil"
    case localMeanSolar = "local-mean-solar"
    case localApparentSolar = "local-apparent-solar"
}

enum BaziDayRolloverPolicy: String, Codable, CaseIterable {
    /// 23:00–23:59 的显示日柱仍属当日；时干依 LunarSwift/HKO 五鼠遁规则使用子时所属次日日干。
    case midnight = "00:00"
    /// 23:00 起显示日柱与时干均使用次日日干。
    case lateZi = "23:00"

    var lunarSwiftSect: Int { self == .lateZi ? 1 : 2 }
}

enum RepeatedTimeResolution: String, Codable, CaseIterable {
    case requireSelection
    case firstOccurrence
    case secondOccurrence
}

struct BaziCalculationPolicy: Codable, Equatable {
    static let defaultPolicy = BaziCalculationPolicy(
        timeBasis: .localCivil,
        dayRollover: .midnight,
        repeatedTimeResolution: .requireSelection
    )

    let timeBasis: BaziTimeBasis
    let dayRollover: BaziDayRolloverPolicy
    let repeatedTimeResolution: RepeatedTimeResolution
}

struct BaziCalculationIdentity: Codable, Equatable {
    let engine: String
    let engineCommit: String
    let policy: BaziCalculationPolicy
    let calendar: CalendarInputKind
    let lunarLeapMonth: Bool
    let timeZoneID: String

    var stableDescription: String {
        "\(engine)@\(engineCommit)|\(calendar.rawValue)|leap=\(lunarLeapMonth)|tz=\(timeZoneID)|basis=\(policy.timeBasis.rawValue)|rollover=\(policy.dayRollover.rawValue)|repeat=\(policy.repeatedTimeResolution.rawValue)"
    }
}

struct BaziDiagnostics: Equatable {
    let normalizedLocalTime: String
    let historicalOffsetSeconds: Int
    let effectiveDay: String
    let dayCycleIndex: Int
    let hourBranch: String?
    let hourStemBasisDay: String?
}

struct BaziCalculationResult {
    let profile: CulturalProfile
    let identity: BaziCalculationIdentity
    let diagnostics: BaziDiagnostics
}

private struct LocalBirthComponents {
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let second: Int
}

/// 唯一四柱入口。出生地时区只负责把记录的当地民用时间映射到真实时刻；
/// LunarSwift 接收的始终是归一化后的当地墙上时间，不读取设备当前时区。
enum BaziEngine {
    static let engineName = "LunarSwift"
    static let engineCommit = "a7ec0e9b29f84a5d98b09b9ffd31145f17470d56"
    static let schemaVersion = 2

    static func calculate(draft: UserDraft) throws -> BaziCalculationResult {
        let policy = BaziCalculationPolicy(
            timeBasis: draft.timeBasis,
            dayRollover: draft.dayRolloverPolicy,
            repeatedTimeResolution: draft.repeatedTimeResolution
        )
        guard policy.timeBasis == .localCivil else {
            // 均太阳时与视太阳时需要经度及天文方程，本版本不静默近似。
            throw BaziCalculationError.invalidTimeZone
        }
        guard let timeZone = TimeZone(identifier: draft.timeZoneID) else {
            throw BaziCalculationError.invalidTimeZone
        }

        let local = try localComponents(from: draft, timeZone: timeZone)
        let resolvedInstant = try resolveInstant(local, timeZone: timeZone, resolution: policy.repeatedTimeResolution)
        let solar = Solar.fromYmdHms(
            year: local.year,
            month: local.month,
            day: local.day,
            hour: local.hour,
            minute: local.minute,
            second: local.second
        )
        let eightChar = solar.lunar.eightChar
        eightChar.sect = policy.dayRollover.lunarSwiftSect

        var values: [(String, String, String)] = [
            (String(localized: "Year Pillar", defaultValue: "年柱", comment: "Bazi pillar title"), eightChar.year, eightChar.yearWuXing),
            (String(localized: "Month Pillar", defaultValue: "月柱", comment: "Bazi pillar title"), eightChar.month, eightChar.monthWuXing),
            (String(localized: "Day Pillar", defaultValue: "日柱", comment: "Bazi pillar title"), eightChar.day, eightChar.dayWuXing)
        ]
        if !draft.unknownBirthTime {
            values.append((String(localized: "Hour Pillar", defaultValue: "时柱", comment: "Bazi pillar title"), eightChar.time, eightChar.timeWuXing))
        }

        let pillars = values.map {
            Pillar(title: $0.0, stemBranch: $0.1, element: formatElements($0.2))
        }
        let elements = elementDistribution(values.map(\.2))
        let identity = BaziCalculationIdentity(
            engine: engineName,
            engineCommit: engineCommit,
            policy: policy,
            calendar: draft.calendarKind,
            lunarLeapMonth: draft.calendarKind == .lunar && draft.lunarLeapMonth,
            timeZoneID: draft.timeZoneID
        )
        let normalized = String(format: "%04d-%02d-%02d %02d:%02d:%02d", local.year, local.month, local.day, local.hour, local.minute, local.second)
        let displayedDay = eightChar.day
        // LunarSwift 源码明确：23:00 的 timeGan 始终由 dayGanIndexExact（次日）推导；
        // sect 只控制显示日柱是否在 23:00 换日。
        let hourBasisDay = draft.unknownBirthTime ? nil : (
            local.hour == 23 && policy.dayRollover == .midnight
                ? Solar.fromYmdHms(year: local.year, month: local.month, day: local.day, hour: 23).lunar.dayInGanZhiExact
                : displayedDay
        )
        let diagnostics = BaziDiagnostics(
            normalizedLocalTime: normalized + " [" + timeZone.identifier + "]",
            historicalOffsetSeconds: timeZone.secondsFromGMT(for: resolvedInstant),
            effectiveDay: displayedDay,
            dayCycleIndex: LunarUtil.JIA_ZI.firstIndex(of: displayedDay) ?? -1,
            hourBranch: draft.unknownBirthTime ? nil : eightChar.timeZhi,
            hourStemBasisDay: hourBasisDay
        )
        let summary = draft.unknownBirthTime
            ? String(localized: "This result calculates only the year, month, and day pillars; no birth hour was inferred.", defaultValue: "本结果仅计算年、月、日三柱；未虚构出生时辰。", comment: "Bazi calculation disclosure")
            : String(localized: "The four pillars use a pinned calendar engine and the birth place's historical civil time. Cultural interpretations don't predict relationship outcomes.", defaultValue: "四柱由固定版本历法引擎按出生地历史民用时间计算；文化解释不代表关系结果。", comment: "Bazi calculation disclosure")

        return BaziCalculationResult(
            profile: CulturalProfile(
                pillars: pillars,
                elements: elements,
                summary: summary,
                isComplete: !draft.unknownBirthTime,
                calculationIdentity: identity.stableDescription
            ),
            identity: identity,
            diagnostics: diagnostics
        )
    }

    private static func localComponents(from draft: UserDraft, timeZone: TimeZone) throws -> LocalBirthComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let legacyTime = calendar.dateComponents([.hour, .minute, .second], from: draft.birthTime)
        let hour = draft.unknownBirthTime ? 12 : draft.birthHour ?? legacyTime.hour ?? 0
        let minute = draft.unknownBirthTime ? 0 : draft.birthMinute ?? legacyTime.minute ?? 0
        let second = draft.unknownBirthTime ? 0 : draft.birthSecond ?? legacyTime.second ?? 0

        switch draft.calendarKind {
        case .gregorian:
            let legacyDate = calendar.dateComponents([.year, .month, .day], from: draft.birthDate)
            return LocalBirthComponents(
                year: draft.birthYear ?? legacyDate.year ?? 2000,
                month: draft.birthMonth ?? legacyDate.month ?? 1,
                day: draft.birthDay ?? legacyDate.day ?? 1,
                hour: hour,
                minute: minute,
                second: second
            )
        case .lunar:
            guard let year = draft.lunarYear,
                  let month = draft.lunarMonth,
                  let day = draft.lunarDay else {
                throw BaziCalculationError.invalidLunarDate
            }
            let signedMonth = draft.lunarLeapMonth ? -abs(month) : abs(month)
            guard let lunarMonth = LunarYear.fromYear(lunarYear: year).getMonth(lunarMonth: signedMonth),
                  day > 0, day <= lunarMonth.dayCount else {
                throw BaziCalculationError.invalidLunarDate
            }
            let converted = Lunar.fromYmdHms(
                lunarYear: year,
                lunarMonth: signedMonth,
                lunarDay: day,
                hour: hour,
                minute: minute,
                second: second
            ).solar
            return LocalBirthComponents(
                year: converted.year,
                month: converted.month,
                day: converted.day,
                hour: hour,
                minute: minute,
                second: second
            )
        }
    }

    private static func resolveInstant(
        _ local: LocalBirthComponents,
        timeZone: TimeZone,
        resolution: RepeatedTimeResolution
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var target = DateComponents()
        target.timeZone = timeZone
        target.year = local.year
        target.month = local.month
        target.day = local.day
        target.hour = local.hour
        target.minute = local.minute
        target.second = local.second

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var anchorParts = target
        anchorParts.timeZone = utc.timeZone
        guard let nominal = utc.date(from: anchorParts) else { throw BaziCalculationError.nonexistentLocalTime }
        let anchor = nominal.addingTimeInterval(-18 * 3_600)
        let first = calendar.nextDate(after: anchor, matching: target, matchingPolicy: .strict, repeatedTimePolicy: .first, direction: .forward)
        let last = calendar.nextDate(after: anchor, matching: target, matchingPolicy: .strict, repeatedTimePolicy: .last, direction: .forward)

        guard let first, let last,
              matches(first, target: target, calendar: calendar),
              matches(last, target: target, calendar: calendar) else {
            throw BaziCalculationError.nonexistentLocalTime
        }
        let repeated = abs(first.timeIntervalSince(last)) > 1
        if repeated {
            switch resolution {
            case .requireSelection: throw BaziCalculationError.repeatedLocalTimeRequiresSelection
            case .firstOccurrence: return first
            case .secondOccurrence: return last
            }
        }
        return first
    }

    private static func matches(_ date: Date, target: DateComponents, calendar: Calendar) -> Bool {
        let value = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return value.year == target.year && value.month == target.month && value.day == target.day
            && value.hour == target.hour && value.minute == target.minute && value.second == target.second
    }

    private static func formatElements(_ value: String) -> String {
        value.map(String.init).joined(separator: "・")
    }

    private static func elementDistribution(_ values: [String]) -> [(name: String, value: Double)] {
        let names = ["木", "火", "土", "金", "水"]
        let all = values.flatMap { $0.map(String.init) }
        let total = Double(max(1, all.count))
        return names.map { name in (name, Double(all.filter { $0 == name }.count) / total) }
    }
}
