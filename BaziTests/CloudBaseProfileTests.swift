import Foundation
import Testing
@testable import MyApp

@Suite("CloudBase 资料映射")
@MainActor
struct CloudBaseProfileTests {
    @Test("农历跨年保存换算后的公历，不保存农历数字作为公历")
    func lunarConversionAcrossYear() throws {
        var draft = fixture()
        draft.calendarKind = .lunar
        draft.lunarYear = 1999
        draft.lunarMonth = 12
        draft.lunarDay = 29
        let records = try CloudBaseProfileMapping.records(draft: draft, userID: "1900000000000000001", now: fixedNow)
        #expect(records.birth.localBirthDate == "2000-02-04")
        #expect(records.birth.lunarYear == 1999)
        #expect(records.birth.calendarKind == "lunar")
        #expect(records.profile.userID == "1900000000000000001")
        let restored = try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: records.birth)
        #expect(restored.draft.birthYear == 2000)
        #expect(restored.draft.lunarYear == 1999)
        #expect(restored.draft.calendarKind == .lunar)
    }

    @Test("未知时刻和退出农历模式发送显式 null，以清除已保存值")
    func explicitNullClearsPreviousMode() throws {
        var draft = fixture()
        draft.unknownBirthTime = true
        // UI can retain obsolete lunar inputs after changing calendar kind.
        draft.lunarYear = 1999
        draft.lunarMonth = 12
        draft.lunarDay = 29
        draft.lunarLeapMonth = true
        let records = try CloudBaseProfileMapping.records(draft: draft, userID: "owner", now: fixedNow)
        let encoded = try JSONEncoder().encode(records.birth)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["local_birth_time"] is NSNull)
        #expect(object["lunar_year"] is NSNull)
        #expect(object["lunar_month"] is NSNull)
        #expect(object["lunar_day"] is NSNull)
        #expect(object["lunar_leap_month"] as? Bool == false)
        let restored = try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: records.birth)
        #expect(restored.draft.unknownBirthTime)
        #expect(restored.draft.birthHour == nil)
        #expect(try BaziEngine.calculate(draft: restored.draft).profile.pillars.count == 3)
    }

    @Test("恢复后显式墙上时间不因设备时区改变，DatePicker仍显示原年月日")
    func deviceZoneDoesNotShiftCanonicalBirth() throws {
        let records = try CloudBaseProfileMapping.records(draft: fixture(), userID: "owner", now: fixedNow)
        let auckland = try #require(TimeZone(identifier: "Pacific/Auckland"))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let first = try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: records.birth, displayTimeZone: auckland)
        let second = try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: records.birth, displayTimeZone: newYork)
        for (restored, zone) in [(first, auckland), (second, newYork)] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let date = calendar.dateComponents([.year, .month, .day], from: restored.draft.birthDate)
            let time = calendar.dateComponents([.hour, .minute, .second], from: restored.draft.birthTime)
            #expect(date.year == 1988 && date.month == 2 && date.day == 15)
            #expect(time.hour == 23 && time.minute == 59 && time.second == 58)
            #expect(restored.draft.timeZoneID == "Asia/Shanghai")
        }
        #expect(try BaziEngine.calculate(draft: first.draft).profile.pillars.map(\.stemBranch)
                == BaziEngine.calculate(draft: second.draft).profile.pillars.map(\.stemBranch))
        #expect(first.draft.birthDate != second.draft.birthDate)
    }

    @Test("年龄按实际出生输入判断，不能用DatePicker默认日期绕过")
    func ageUsesCanonicalBirth() throws {
        var draft = fixture()
        draft.birthYear = 2009
        draft.birthMonth = 1
        draft.birthDay = 1
        // birthDate still contains the older fixture's DatePicker value.
        #expect(throws: CloudBaseProfileError.underAge) {
            try CloudBaseProfileMapping.records(draft: draft, userID: "owner", now: fixedNow)
        }
    }

    @Test("保存时拒绝出生地夏令时不存在的时间")
    func invalidCivilTimeIsNotSaved() {
        var draft = fixture()
        draft.timeZoneID = "America/New_York"
        draft.birthYear = 2000
        draft.birthMonth = 4
        draft.birthDay = 2
        draft.birthHour = 2
        draft.birthMinute = 30
        #expect(throws: BaziCalculationError.nonexistentLocalTime) {
            try CloudBaseProfileMapping.records(draft: draft, userID: "owner", now: fixedNow)
        }
    }

    @Test("部分基本资料允许恢复，服务器未有出生输入时继续填写")
    func partialOnboarding() throws {
        let records = try CloudBaseProfileMapping.records(draft: fixture(), userID: "owner", now: fixedNow)
        let loaded = try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: nil)
        #expect(loaded.hasPublicProfile)
        #expect(!loaded.hasBirthData)
        #expect(loaded.draft.nickname == "测试用户")
        #expect(loaded.draft.interests == ["摄影", "阅读"])
        #expect(loaded.draft.goal == .marriage)
    }

    @Test("任何混入其他账号的响应均拒绝，空写入和重复主键响应也不算成功")
    func responseOwnershipAndCardinality() throws {
        #expect(throws: CloudBaseProfileError.otherUserReturned) {
            try CloudBaseProfileMapping.validateOwners(["owner", "other"], expected: "owner")
        }
        #expect(throws: CloudBaseProfileError.unexpectedResponse) {
            try CloudBaseProfileMapping.validateOwners([], expected: "owner", requiresRecord: true)
        }
        #expect(throws: CloudBaseProfileError.unexpectedResponse) {
            try CloudBaseProfileMapping.validateOwners(["owner", "owner"], expected: "owner")
        }
        try CloudBaseProfileMapping.validateOwners([], expected: "owner")
        try CloudBaseProfileMapping.validateOwners(["owner"], expected: "owner", requiresRecord: true)
    }

    @Test("农历记录和保存的公历日期不一致时拒绝静默恢复")
    func inconsistentLunarDateIsRejected() throws {
        var draft = fixture()
        draft.calendarKind = .lunar
        draft.lunarYear = 1999
        draft.lunarMonth = 12
        draft.lunarDay = 29
        let records = try CloudBaseProfileMapping.records(draft: draft, userID: "owner", now: fixedNow)
        var payload = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(records.birth)) as? [String: Any])
        payload["local_birth_date"] = "1999-12-29"
        let altered = try JSONDecoder().decode(CloudBaseBirthData.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(throws: CloudBaseProfileError.invalidBirthData) {
            try CloudBaseProfileMapping.loadedProfile(profile: records.profile, birth: altered)
        }
    }

    @Test("Unicode 字符限制与PostgreSQL一致")
    func unicodeLengthMatchesSQL() throws {
        try CloudBaseProfileMapping.validateIntroduction(String(repeating: "知", count: 500))
        #expect(throws: CloudBaseProfileError.introductionTooLong) {
            try CloudBaseProfileMapping.validateIntroduction(String(repeating: "知", count: 501))
        }
        // Each displayed family emoji has multiple Unicode scalars.
        #expect(throws: CloudBaseProfileError.introductionTooLong) {
            try CloudBaseProfileMapping.validateIntroduction(String(repeating: "👨‍👩‍👧‍👦", count: 100))
        }
    }

    private var fixedNow: Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
    }

    private func fixture() -> UserDraft {
        var draft = UserDraft()
        draft.nickname = "测试用户"
        draft.introduction = "喜欢摄影和阅读"
        draft.cityID = "GN-1796236"
        draft.city = "上海"
        draft.birthCityID = "GN-1796236"
        draft.birthCity = "上海"
        draft.timeZoneID = "Asia/Shanghai"
        draft.interests = ["阅读", "摄影"]
        draft.goal = .marriage
        draft.birthYear = 1988
        draft.birthMonth = 2
        draft.birthDay = 15
        draft.birthHour = 23
        draft.birthMinute = 59
        draft.birthSecond = 58
        return draft
    }
}

@Suite("CloudBase 资料 HTTP 请求", .serialized)
@MainActor
struct CloudBaseProfileHTTPTests {
    @Test("真实仓库按基本资料再出生输入顺序upsert，始终携带当前用户身份")
    func orderedOwnerUpsert() async throws {
        let fixture = try await fixture()
        defer { fixture.cleanup() }
        let paths = ProfileLockedValue<[String]>([])
        ProfileURLProtocol.handle { request in
            let path = request.url!.path
            paths.update { $0.append(path) }
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer profile-access")
            #expect(request.value(forHTTPHeaderField: "apikey") == nil)
            #expect(request.value(forHTTPHeaderField: "Prefer") == "return=representation,resolution=merge-duplicates")
            #expect(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
                    == [URLQueryItem(name: "on_conflict", value: "user_id")])
            let body = try #require(JSONSerialization.jsonObject(with: profileRequestBody(request)) as? [String: Any])
            #expect(body["user_id"] as? String == "9876543210123456789")
            return .init(data: try JSONSerialization.data(withJSONObject: [body]))
        }
        try await fixture.repository.save(draft: draft())
        #expect(paths.read() == ["/v1/rdb/rest/public_profiles", "/v1/rdb/rest/private_birth_data"])
    }

    @Test("出生输入写入失败不会把部分保存视为完整成功")
    func secondWriteFailurePropagates() async throws {
        let fixture = try await fixture()
        defer { fixture.cleanup() }
        let paths = ProfileLockedValue<[String]>([])
        ProfileURLProtocol.handle { request in
            let path = request.url!.path
            paths.update { $0.append(path) }
            if path.hasSuffix("private_birth_data") {
                return .init(status: 400, data: Data(#"{"error":"constraint_failed"}"#.utf8))
            }
            let body = try JSONSerialization.jsonObject(with: profileRequestBody(request))
            return .init(data: try JSONSerialization.data(withJSONObject: [body]))
        }
        await #expect(throws: CloudBaseError.remote(status: 400, code: "constraint_failed")) {
            try await fixture.repository.save(draft: draft())
        }
        #expect(paths.read() == ["/v1/rdb/rest/public_profiles", "/v1/rdb/rest/private_birth_data"])
    }

    @Test("GET权限拒绝不会当成没有资料，简介PATCH空响应不会声称保存成功")
    func deniedReadAndEmptyPatchAreErrors() async throws {
        let fixture = try await fixture()
        defer { fixture.cleanup() }
        ProfileURLProtocol.handle { request in
            #expect(request.httpMethod == "GET")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            #expect(query?.contains(URLQueryItem(name: "user_id", value: "eq.9876543210123456789")) == true)
            return .init(status: 403, data: Data(#"{"error":"permission_denied"}"#.utf8))
        }
        await #expect(throws: CloudBaseError.remote(status: 403, code: "permission_denied")) {
            _ = try await fixture.repository.loadCurrentProfile()
        }
        ProfileURLProtocol.handle { request in
            #expect(request.httpMethod == "PATCH")
            let body = try JSONSerialization.jsonObject(with: profileRequestBody(request)) as? [String: String]
            #expect(body == ["introduction": "新的介绍"])
            return .init(data: Data("[]".utf8))
        }
        await #expect(throws: CloudBaseProfileError.profileNotCreated) {
            try await fixture.repository.saveIntroduction(" 新的介绍 ")
        }
    }

    private func fixture() async throws -> ProfileFixture {
        let suite = "CloudBaseProfileHTTPTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = ProfileMemorySessionStore()
        store.data = try JSONEncoder().encode(CloudBaseSession(
            userID: "9876543210123456789", accessToken: "profile-access", refreshToken: "profile-refresh",
            expiresAt: .now.addingTimeInterval(3600)
        ))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProfileURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = CloudBaseClient(environmentID: "test-env", urlSession: session, sessionStore: store, defaults: defaults)
        _ = try await client.restoreSession()
        return ProfileFixture(repository: CloudBaseProfileRepository(client: client), session: session, defaults: defaults, suite: suite)
    }

    private func draft() -> UserDraft {
        var draft = UserDraft()
        draft.nickname = "测试用户"
        draft.cityID = "GN-1796236"
        draft.city = "上海"
        draft.birthCityID = "GN-1796236"
        draft.birthCity = "上海"
        draft.timeZoneID = "Asia/Shanghai"
        draft.birthYear = 1988
        draft.birthMonth = 2
        draft.birthDay = 15
        draft.birthHour = 23
        draft.birthMinute = 59
        draft.birthSecond = 58
        return draft
    }

    private struct ProfileFixture {
        let repository: CloudBaseProfileRepository
        let session: URLSession
        let defaults: UserDefaults
        let suite: String

        func cleanup() {
            session.invalidateAndCancel()
            defaults.removePersistentDomain(forName: suite)
        }
    }
}

@MainActor
private final class ProfileMemorySessionStore: CloudBaseSessionStore {
    var data: Data?
    func read() throws -> Data? { data }
    func write(_ data: Data) throws { self.data = data }
    func remove() throws { data = nil }
}

private func profileRequestBody(_ request: URLRequest) -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(contentsOf: buffer.prefix(count))
    }
    return data
}

private final class ProfileLockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func read() -> Value { lock.withLock { value } }
    func update(_ action: (inout Value) -> Void) { lock.withLock { action(&value) } }
}

private final class ProfileURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        var status = 200
        var data: Data
    }
    private static let handler = ProfileLockedValue<(@Sendable (URLRequest) throws -> Response)?>(nil)

    static func handle(_ action: @escaping @Sendable (URLRequest) throws -> Response) {
        handler.update { $0 = action }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let action = Self.handler.read() else { throw URLError(.badServerResponse) }
            let result = try action(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: result.status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}
