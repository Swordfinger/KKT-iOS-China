import Foundation
import Testing
@testable import MyApp

struct PillarFixture: CustomTestStringConvertible {
    let source: String
    let year: Int
    let month: Int
    let day: Int
    let hour: Int
    let minute: Int
    let timeZoneID: String
    let policy: BaziDayRolloverPolicy
    let expectedDay: String
    let expectedHour: String

    var testDescription: String {
        "\(year)-\(month)-\(day) \(hour):\(String(format: "%02d", minute)) \(policy.rawValue)"
    }
}

@Suite("四柱确定性回归", .serialized)
struct BaziRegressionTests {
    // 预期值由独立 sxtwl commit 7598b0601a76cfdaa9266257b1b5690720c1e2ce 生成并冻结。
    // 小时关系另与香港天文台“天干地支”五鼠遁和两小时区间表核对。
    static let fixtures: [PillarFixture] = [
        fixture(0, 59, "辛巳", "戊子"), fixture(1, 0, "辛巳", "己丑"),
        fixture(2, 59, "辛巳", "己丑"), fixture(3, 0, "辛巳", "庚寅"),
        fixture(4, 59, "辛巳", "庚寅"), fixture(5, 0, "辛巳", "辛卯"),
        fixture(6, 59, "辛巳", "辛卯"), fixture(7, 0, "辛巳", "壬辰"),
        fixture(8, 59, "辛巳", "壬辰"), fixture(9, 0, "辛巳", "癸巳"),
        fixture(10, 59, "辛巳", "癸巳"), fixture(11, 0, "辛巳", "甲午"),
        fixture(12, 59, "辛巳", "甲午"), fixture(13, 0, "辛巳", "乙未"),
        fixture(14, 59, "辛巳", "乙未"), fixture(15, 0, "辛巳", "丙申"),
        fixture(16, 59, "辛巳", "丙申"), fixture(17, 0, "辛巳", "丁酉"),
        fixture(18, 59, "辛巳", "丁酉"), fixture(19, 0, "辛巳", "戊戌"),
        fixture(20, 59, "辛巳", "戊戌"), fixture(21, 0, "辛巳", "己亥"),
        fixture(22, 59, "辛巳", "己亥"), fixture(23, 0, "辛巳", "庚子"),
        fixture(23, 59, "辛巳", "庚子"), fixture(0, 0, "辛巳", "戊子"),
        fixture(0, 59, "辛巳", "戊子"), fixture(1, 0, "辛巳", "己丑"),
        PillarFixture(source: "sxtwl-7598b060", year: 1988, month: 2, day: 15, hour: 23, minute: 30, timeZoneID: "Asia/Shanghai", policy: .midnight, expectedDay: "庚子", expectedHour: "戊子"),
        PillarFixture(source: "sxtwl-7598b060 + 23:00 rollover", year: 1988, month: 2, day: 15, hour: 23, minute: 30, timeZoneID: "Asia/Shanghai", policy: .lateZi, expectedDay: "辛丑", expectedHour: "戊子"),
        PillarFixture(source: "sxtwl-7598b060", year: 1982, month: 1, day: 29, hour: 6, minute: 0, timeZoneID: "Europe/London", policy: .midnight, expectedDay: "壬子", expectedHour: "癸卯"),
        PillarFixture(source: "sxtwl-7598b060", year: 2000, month: 1, day: 7, hour: 12, minute: 0, timeZoneID: "America/Vancouver", policy: .midnight, expectedDay: "甲子", expectedHour: "庚午"),
        PillarFixture(source: "sxtwl-7598b060", year: 2024, month: 2, day: 29, hour: 8, minute: 0, timeZoneID: "Australia/Adelaide", policy: .midnight, expectedDay: "癸亥", expectedHour: "丙辰")
    ]

    @Test("独立固定样例", arguments: fixtures)
    func externallyVerifiedFixtures(_ value: PillarFixture) throws {
        let result = try BaziEngine.calculate(draft: makeDraft(value))
        #expect(result.profile.pillars[2].stemBranch == value.expectedDay, Comment(rawValue: value.source))
        #expect(result.profile.pillars[3].stemBranch == value.expectedHour, Comment(rawValue: value.source))
    }

    @Test("重复时间必须显式选择")
    func repeatedTimeRequiresResolution() {
        var draft = makeDraft(PillarFixture(source: "IANA", year: 2021, month: 11, day: 7, hour: 1, minute: 30, timeZoneID: "America/New_York", policy: .midnight, expectedDay: "己未", expectedHour: "乙丑"))
        draft.repeatedTimeResolution = .requireSelection
        #expect(throws: BaziCalculationError.repeatedLocalTimeRequiresSelection) {
            try BaziEngine.calculate(draft: draft)
        }
    }

    @Test("夏令时缺失时间被拒绝", arguments: [
        ("America/New_York", 2021, 3, 14, 2, 30),
        ("America/Vancouver", 2021, 3, 14, 2, 30),
        ("Europe/London", 2021, 3, 28, 1, 30),
        ("Australia/Sydney", 2021, 10, 3, 2, 30)
    ])
    func dstGapsAreRejected(zone: String, year: Int, month: Int, day: Int, hour: Int, minute: Int) {
        let value = PillarFixture(source: "IANA", year: year, month: month, day: day, hour: hour, minute: minute, timeZoneID: zone, policy: .midnight, expectedDay: "", expectedHour: "")
        #expect(throws: BaziCalculationError.nonexistentLocalTime) {
            try BaziEngine.calculate(draft: makeDraft(value))
        }
    }

    @Test("中国历史夏令时偏移")
    func chinaHistoricalDST() throws {
        let value = PillarFixture(source: "IANA Asia/Shanghai", year: 1990, month: 7, day: 1, hour: 12, minute: 0, timeZoneID: "Asia/Shanghai", policy: .midnight, expectedDay: "丁卯", expectedHour: "丙午")
        let result = try BaziEngine.calculate(draft: makeDraft(value))
        #expect(result.diagnostics.historicalOffsetSeconds == 9 * 3_600)
    }

    @Test("半小时与四十五分钟时区")
    func fractionalOffsets() throws {
        let adelaide = try BaziEngine.calculate(draft: makeDraft(PillarFixture(source: "IANA", year: 2020, month: 6, day: 1, hour: 12, minute: 0, timeZoneID: "Australia/Adelaide", policy: .midnight, expectedDay: "", expectedHour: "")))
        let eucla = try BaziEngine.calculate(draft: makeDraft(PillarFixture(source: "IANA", year: 2020, month: 6, day: 1, hour: 12, minute: 0, timeZoneID: "Australia/Eucla", policy: .midnight, expectedDay: "", expectedHour: "")))
        #expect(adelaide.diagnostics.historicalOffsetSeconds == 34_200)
        #expect(eucla.diagnostics.historicalOffsetSeconds == 31_500)
    }

    @Test("设备默认时区不影响显式出生字段")
    @MainActor
    func deviceTimeZoneIndependence() throws {
        let fixture = PillarFixture(source: "IANA+sxtwl", year: 2000, month: 1, day: 7, hour: 23, minute: 30, timeZoneID: "America/Vancouver", policy: .midnight, expectedDay: "甲子", expectedHour: "壬子")
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        NSTimeZone.default = TimeZone(identifier: "Pacific/Auckland") ?? .gmt
        let first = try BaziEngine.calculate(draft: makeDraft(fixture))
        NSTimeZone.default = TimeZone(identifier: "America/New_York") ?? .gmt
        let second = try BaziEngine.calculate(draft: makeDraft(fixture))
        #expect(first.profile.pillars.map(\.stemBranch) == second.profile.pillars.map(\.stemBranch))
        #expect(first.identity == second.identity)
    }

    @Test("十日干覆盖十二时辰")
    func allDayStemsAcrossAllHourBranches() throws {
        // 2000-01-07 为甲子日（sxtwl 固定参考）；连续十日覆盖甲至癸。
        // 期望时干采用香港天文台 Table 5：日干分组对应子时起干 甲/丙/戊/庚/壬。
        let stems = ["甲", "乙", "丙", "丁", "戊", "己", "庚", "辛", "壬", "癸"]
        let branches = ["子", "丑", "寅", "卯", "辰", "巳", "午", "未", "申", "酉", "戌", "亥"]
        let representativeHours = [0, 1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21]
        for dayOffset in 0..<10 {
            for branchIndex in 0..<12 {
                let fixture = PillarFixture(source: "HKO Table 5", year: 2000, month: 1, day: 7 + dayOffset, hour: representativeHours[branchIndex], minute: 0, timeZoneID: "Asia/Shanghai", policy: .midnight, expectedDay: "", expectedHour: "")
                let result = try BaziEngine.calculate(draft: makeDraft(fixture))
                let expectedStemIndex = ((dayOffset % 5) * 2 + branchIndex) % 10
                #expect(result.profile.pillars[3].stemBranch == stems[expectedStemIndex] + branches[branchIndex])
            }
        }
    }

    @Test("农历闰月转换与公历结果一致")
    func lunarLeapMonthConversion() throws {
        var lunar = UserDraft()
        lunar.calendarKind = .lunar
        lunar.lunarYear = 2023
        lunar.lunarMonth = 2
        lunar.lunarDay = 1
        lunar.lunarLeapMonth = true
        lunar.birthHour = 12
        lunar.birthMinute = 0
        lunar.timeZoneID = "Asia/Shanghai"
        lunar.repeatedTimeResolution = .firstOccurrence

        var solar = UserDraft()
        solar.calendarKind = .gregorian
        solar.birthYear = 2023
        solar.birthMonth = 3
        solar.birthDay = 22
        solar.birthHour = 12
        solar.birthMinute = 0
        solar.timeZoneID = "Asia/Shanghai"
        solar.repeatedTimeResolution = .firstOccurrence
        #expect(try BaziEngine.calculate(draft: lunar).profile.pillars.map(\.stemBranch)
            == BaziEngine.calculate(draft: solar).profile.pillars.map(\.stemBranch))
    }

    @Test("五国代表性秋季重复时间要求选择", arguments: [
        ("America/New_York", 2021, 11, 7, 1, 30),
        ("America/Vancouver", 2021, 11, 7, 1, 30),
        ("Europe/London", 2021, 10, 31, 1, 30),
        ("Australia/Sydney", 2021, 4, 4, 2, 30)
    ])
    func repeatedTimesAcrossMarkets(zone: String, year: Int, month: Int, day: Int, hour: Int, minute: Int) {
        var draft = makeDraft(PillarFixture(source: "IANA", year: year, month: month, day: day, hour: hour, minute: minute, timeZoneID: zone, policy: .midnight, expectedDay: "", expectedHour: ""))
        draft.repeatedTimeResolution = .requireSelection
        #expect(throws: BaziCalculationError.repeatedLocalTimeRequiresSelection) {
            try BaziEngine.calculate(draft: draft)
        }
    }

    private static func fixture(_ hour: Int, _ minute: Int, _ day: String, _ time: String) -> PillarFixture {
        PillarFixture(source: "sxtwl-7598b060/HKO-hour-table", year: 2005, month: 12, day: 23, hour: hour, minute: minute, timeZoneID: "Asia/Shanghai", policy: .midnight, expectedDay: day, expectedHour: time)
    }

    private func makeDraft(_ value: PillarFixture) -> UserDraft {
        var draft = UserDraft()
        draft.calendarKind = .gregorian
        draft.timeZoneID = value.timeZoneID
        draft.birthYear = value.year
        draft.birthMonth = value.month
        draft.birthDay = value.day
        draft.birthHour = value.hour
        draft.birthMinute = value.minute
        draft.birthSecond = 0
        draft.dayRolloverPolicy = value.policy
        draft.repeatedTimeResolution = .firstOccurrence
        return draft
    }
}
